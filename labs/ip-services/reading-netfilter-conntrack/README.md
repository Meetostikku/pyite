# Inside a Linux router: hooks, NAT and connection tracking

## Introduction

**What it is.** Most of the routers in this module's labs are FRR on Linux. FRR works out routes; the Linux kernel
underneath forwards the packets, and it's the kernel that translates addresses and filters traffic.
The same kernel machinery runs on any Linux host that routes, translates addresses or filters
traffic, so it's worth knowing how it fits together. This lesson has no commands; the labs have plenty.

**Where it came from.** Linux's early filters matched each packet on its own, with no memory of the
conversation it belonged to. The rewrite for Linux 2.4, netfilter, gave the kernel one table of
conversations that address translation and filters both use. "Why one table", in the first section,
tells that story with its sources, because the rest of the lesson builds on the decision it describes.

**Where this lesson fits.** It follows `services-primer`, which introduced Network Address
Translation (NAT), port translation and the difference between stateless and stateful filters.
This lesson opens the machinery underneath them, so that in the next labs, `services-nat` and
`services-acls`, you can read what the kernel is doing.

## Before you start

- The IP services primer: what NAT and PAT do, and how stateless and stateful filters differ.
- From the Basics and TCP modules: IP addresses, ports, and the flags that open and close a TCP
  connection.

## A router that remembers

```play
zoom: next
say: >-
  A plain router has no memory. Each packet arrives, the router looks up the destination, sends it on, and
  forgets it. That's enough to forward, but not enough for two things offices need.
mark: [forget it, [packet arrives, look up the destination, send it on, forget it], send it on]
```

A plain router has no memory. Each packet arrives, the router looks up the destination, sends it on
and forgets it:

```mermaid
flowchart LR
  A["packet arrives"] --> L["look up the destination"] --> S["send it on"] --> F["forget it"]
```

That's enough to forward, but not enough for two things offices need:

- **Translation.** If the router rewrote a laptop's private address on the way out, it has to
  remember doing it, or the reply can't be rewritten back.
- **Filtering by conversation.** "Let the server room answer staff, but never start a conversation
  with them" needs the router to know whether a packet is an answer.

```play
zoom: next
say: >-
  The first is translation. If the router rewrote a laptop's private address on the way out, it has to
  remember doing it, or the reply can't be rewritten back. The second is filtering by conversation. "Let the
  server room answer staff, but never start a conversation with them" needs the router to know whether a
  packet is an answer. Both need the same memory: a list of every conversation passing through. Linux keeps
  exactly one such list, the connection tracking table, conntrack for short. Network Address Translation,
  NAT, and stateful filtering are both built on it.
mark: ["Translation (NAT): remember the rewrite, so the reply can be rewritten back", ~,
  "Filtering by conversation (stateful filtering): know whether a packet is an answer", ~,
  "conntrack: one list of every conversation passing through", ~,
  ["conntrack: one list of every conversation passing through", "Translation (NAT): remember the rewrite, so the reply can be rewritten back", "Filtering by conversation (stateful filtering): know whether a packet is an answer"]]
```

Both need the same memory: a list of every conversation passing through. Linux keeps exactly one
such list, the **connection tracking** table (**conntrack**), and both Network Address Translation
(NAT) and stateful filtering are built on it.

```mermaid
flowchart LR
  CT["conntrack: one list of every conversation passing through"] --> T["Translation (NAT): remember the rewrite, so the reply can be rewritten back"]
  CT --> F["Filtering by conversation (stateful filtering): know whether a packet is an answer"]
```

### Why one table

Linux didn't always have this memory. Before Linux 2.4, its filters, ipfwadm and then ipchains,
matched each packet against the rules on its own. To let staff reach a web server outside but stop
that server connecting in, the trick was to drop only the packet that asks for a connection: a TCP
packet with the synchronize (SYN) flag set and no acknowledgment (ACK). Every other packet passed,
whether or not a real conversation stood behind it.

Protocols that open extra connections on ports
chosen on the fly were worse: a 2001 article on the new code says there was no alternative to
poking holes in the firewall for those ports ([Day, 2001](https://linuxsecurity.com/features/linux-kernel-24-firewalling-matures-netfilter)).

```play
show: next
say: >-
  Linux didn't always have this memory. Before Linux 2.4, its filters judged each packet on its own. To stop
  an outside server from connecting in, the rule dropped only the packet that asks for a connection, the
  synchronize packet, SYN. But every packet without SYN passed, even an acknowledgment, an ACK, for a
  conversation that never happened. Linux 2.4 brought connection tracking: when the staff PC opens a
  connection, the router writes a row, and the server's reply matches it. Now the same lone ACK finds no row.
  It's new, not established, and the router drops it.
card: [{still: 0}, ~, 1, 2, 3, 4, ~]
mark: [(none), router, ["drop SYN from outside", outside server], staff pc, [router, "accept established only", "pc → server", established], [outside server, router], [outside server, router]]
```

```show
title: A filter with no memory, and one with a table
text: An outside server tries to reach a staff PC, first through a rule that sees one packet at a time, then through conntrack.
simplifies: One rule stands for a whole rule set, and the handshake is drawn as a SYN and its reply.
stage:
  nodes:
    pc: {at: [40, 130], kind: host, label: staff pc}
    rtr: {at: [300, 130], label: router}
    out: {at: [560, 130], kind: host, label: outside server}
  links: [pc-rtr, rtr-out]
start:
  ports: {rtr:out: {text: drop SYN from outside, tone: info}}
tables:
  "router: conntrack":
    columns: [conversation, state]
    rows: []
simulate:
  - caption: "Before Linux 2.4: the rule drops a SYN coming in, so the outside server can't open a connection."
    send:
      - {path: [out, rtr], label: SYN, color: "#c92a2a", drop: SYN from outside}
  - caption: "Any packet without SYN passes, even an ACK for a conversation that never happened."
    send:
      - {path: [out, rtr, pc], label: lone ACK, color: "#c92a2a"}
  - caption: "Linux 2.4 adds connection tracking. The staff PC's SYN writes a row, and the server's reply matches it."
    ports: {rtr:out: {text: accept established only, tone: info}}
    send:
      - {path: [pc, rtr, out], label: SYN, color: "#1c7ed6"}
      - {path: [out, rtr, pc], label: SYN-ACK, color: "#2b8a3e", at: 1.5}
    tables: {"router: conntrack": {set: [[pc → server, established]]}}
  - caption: "The same lone ACK finds no row: it's new, not established, so it's dropped. nftables still uses this table today."
    send:
      - {path: [out, rtr], label: lone ACK, color: "#c92a2a", drop: "no row: new"}
```

The old code also mixed two jobs. Linux's NAT then, called **masquerading**, was built into the
same code as filtering, which netfilter developer Harald Welte called "way too complex" in 2000 ([Welte](https://koeln.ccc.de/archiv/congress/17c3-2000/netfilter-lk2000/presentation.html)).
In mid-1999 Rusty Russell, who had written ipchains, rewrote it all for Linux 2.4: netfilter,
with the `iptables` tool ([Russell, §3.2](https://www.netfilter.org/documentation/HOWTO/packet-filtering-HOWTO.txt)).

Its key decision: **connection tracking became a module of its own, which
NAT is built on and any filter can ask**. Russell's guide notes that asking it costs a filter nothing
extra, since NAT needs connection tracking anyway. nftables later replaced the front end, but the
table stayed, and the rest of this lesson takes it apart.

```play
zoom: next
say: >-
  The old code also mixed two jobs. Linux's address translation then, called masquerading, was built into
  the same code as filtering, which netfilter developer Harald Welte called way too complex, in 2000. In
  mid-1999 Rusty Russell, who had written ipchains, rewrote it all for Linux 2.4: netfilter, with the
  iptables tool. Its key decision: connection tracking became a module of its own, which NAT is built on and
  any filter can ask. Asking it costs a filter nothing extra, since NAT needs connection tracking anyway.
  nftables later replaced the front end, but the table stayed.
mark: ["before 2.4: masquerading built into the filtering code", "before 2.4: masquerading built into the filtering code", "Linux 2.4: netfilter, a rewrite", ["conntrack: a module of its own", "NAT: built on it", "filters: ask it (ct state)"], "filters: ask it (ct state)", "conntrack: a module of its own"]
```

```mermaid
flowchart LR
  O["before 2.4: masquerading built into the filtering code"] --> N["Linux 2.4: netfilter, a rewrite"]
  N --> C["conntrack: a module of its own"]
  C --> T["NAT: built on it"]
  C --> F["filters: ask it (ct state)"]
```

```quiz
question: "Why do NAT and stateful filtering both need the conntrack table?"
choices:
  - text: "Both must recognize a reply as belonging to a conversation that went out earlier"
    correct: true
    why: "NAT needs the row to undo its rewrite on the reply; a stateful filter needs it to know the packet is an answer."
  - text: "Both need to know the routing table"
    why: "Routing is separate. What they share is memory of conversations."
  - text: "conntrack makes packets faster"
    why: "It costs a little processing; its job is memory, not speed."
```

## Five places to stop a packet

```play
zoom: next
say: >-
  Netfilter is the part of the Linux kernel that lets rules see packets. It offers five hooks: fixed points
  on a packet's path where rules can run. Prerouting comes just after a packet arrives, before the routing
  decision, and it's the place for destination NAT. Input comes after routing, if the packet is for the
  router itself, and protects the router. Forward comes after routing, if the packet is passing through, and
  filters traffic between networks. Output is where the router sends a packet of its own, and filters the
  router's own traffic. Postrouting comes just before the packet leaves by an interface, and it's the place
  for source NAT.
mark: ["(none)", [prerouting, input, forward, output, postrouting],
  [prerouting, "just after it arrives, before the routing decision", destination NAT],
  [input, "after routing, if the packet is for the router itself", protecting the router],
  [forward, "after routing, if the packet is passing through", filtering traffic between networks],
  [output, when the router sends a packet of its own, filtering the router's own traffic],
  [postrouting, just before it leaves by an interface, source NAT]]
```

**Netfilter** is the part of the Linux kernel that lets rules see packets. It offers five **hooks**,
fixed points on a packet's path where rules can run:

| Hook | When a packet reaches it | Typical use |
|---|---|---|
| **prerouting** | just after it arrives, before the routing decision | destination NAT |
| **input** | after routing, if the packet is for the router itself | protecting the router |
| **forward** | after routing, if the packet is passing through | filtering traffic between networks |
| **output** | when the router sends a packet of its own | filtering the router's own traffic |
| **postrouting** | just before it leaves by an interface | source NAT |

```play
zoom: next
say: >-
  Here is the path those hooks sit on. A packet arrives on an interface and meets prerouting. Then comes the
  routing decision: for me, or onward? A packet for the router goes to input, then to the router's own
  programs. A packet passing through goes to forward, then postrouting, and leaves by an interface. The
  router's own packets start at output, take their own routing decision, and leave through postrouting
  too.
mark: ["(none)", prerouting, routing decision,
  [for me, input, own programs], [onward, forward, postrouting],
  [output, own routing decision, postrouting]]
```

```mermaid
flowchart LR
  PRE["prerouting"] --> RD{"routing decision"}
  RD -- "for me" --> INP["input"] --> LOCAL["own programs"]
  RD -- "onward" --> FWD["forward"] --> POST["postrouting"]
  LOCAL --> OUTP["output"] -- "own routing decision" --> POST
```

The order explains where each kind of rule must go. **Destination NAT** (DNAT) changes where a
packet is going, so it must happen in prerouting, before the routing decision reads the destination.
**Source NAT** (SNAT) needs to know which interface the packet will leave by, which only the routing
decision can say, so it waits until postrouting. A filter for traffic *through* the router goes on
forward; a filter protecting the router's own services, such as Secure Shell (SSH), goes on input.

```play
zoom: prev
say: >-
  The order explains where each kind of rule must go. Destination NAT changes where a packet is going, so it
  must happen in prerouting, before the routing decision reads the destination. Source NAT needs to know
  which interface the packet will leave by. Only the routing decision can say that, so source NAT waits
  until postrouting. A filter for traffic through the router goes on forward. A filter protecting the
  router's own services, such as SSH, goes on input.
mark: ["(none)", [prerouting, routing decision],
  postrouting, [routing decision, postrouting],
  forward, input]
```

```play
show: next
say: >-
  Here are three packets reaching a Linux router, edge, in a run of the services-nat lab, solved. A trace
  printed each hook a packet passed. pc1 fetches web's page on port 8000. Its SYN meets prerouting, the
  routing decision says onward, so it goes to forward, then postrouting. There the rule snat to 203.0.113.2
  rewrites the source. web answers: you are 203.0.113.2, port 50248. The port was kept. Later packets of
  that flow pass the same hooks, but the NAT chains aren't asked again: conntrack already holds the
  rewrite. web's reply to 203.0.113.2 reaches forward already addressed to 192.168.1.10. Now web connects
  to 203.0.113.2, port 8080, which the rule dnat to 192.168.1.10, port 80, sends to pc1. The rewrite
  happens in prerouting, before the routing decision reads the destination. So forward already sees
  192.168.1.10, port 80. Last, pc1 pings the router itself, 192.168.1.1. The routing decision says for me,
  so the packet goes to input. edge's echo reply starts at output, then postrouting.
card: [0, ~, 1, ~, ~, ~, ~, 2, ~, 3, ~, ~, 4, ~, ~]
mark: [edge, (none), [pc1, web], ["pc1 → web :8000", "prerouting, forward, postrouting"], SNAT at postrouting,
  web, ~, ["pc1 → web :8000", "prerouting, forward, postrouting"],
  ["web → pc1, the reply", "undone by conntrack"], (none),
  ["web → :8080", "prerouting (DNAT), forward, postrouting", DNAT at prerouting], ~, (none),
  ["pc1 → edge, ping", "prerouting, input"], ["edge → pc1, reply", "output, postrouting"]]
```

```show
title: Which hooks a packet passes
text: "Three packets reach the Linux router edge in a run of services-nat, solved. nft monitor trace printed each hook a packet passed, from trace chains added at every hook."
simplifies: "Only the first packet of each flow; the trace chains themselves and a second NAT table on the node are left out. conntrack's own lookup at prerouting isn't printed by the trace, so it is only mentioned."
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: 192.168.1.10}
    edge: {at: [260, 130], label: edge (Linux)}
    web: {at: [480, 130], kind: host, label: 198.51.100.10}
  links:
    - {a: pc1, b: edge, b_if: eth1}
    - {a: edge, b: web, a_if: eth2, label: 203.0.113.2}
tables:
  "hooks passed":
    columns: [packet, hooks, NAT done]
    rows: []
simulate:
  - caption: "pc1 fetches web's page on port 8000. Its SYN meets prerouting, the routing decision says onward (oif eth2), so forward, then postrouting, where the rule 'snat to 203.0.113.2' rewrites the source. web answers 'you are 203.0.113.2 port 50248': the port was kept."
    send:
      - {from: pc1, to: edge, label: "src .1.10", pdu: {proto: TCP SYN, Source: "192.168.1.10:50248", Destination: "198.51.100.10:8000"}}
      - {from: edge, to: web, label: "src 203.0.113.2", at: 0.8, pdu: {proto: TCP SYN, Source: "203.0.113.2:50248", Destination: "198.51.100.10:8000"}, new: [Source]}
    tables: {"hooks passed": {set: [["pc1 → web :8000", "prerouting, forward, postrouting", SNAT at postrouting]]}}
  - caption: "Later packets of that flow pass the same hooks, but the NAT chains aren't asked again: conntrack already holds the rewrite. web's reply to 203.0.113.2 reaches forward already addressed to 192.168.1.10."
    tables: {"hooks passed": {set: [["web → pc1, the reply", "prerouting, forward, postrouting", "undone by conntrack"]]}}
  - caption: "web connects to 203.0.113.2 port 8080, which the rule 'dnat to 192.168.1.10:80' sends to pc1. The rewrite happens in prerouting, before the routing decision reads the destination: forward already sees 192.168.1.10 port 80."
    send: [{from: web, to: edge, label: "dst 203.0.113.2:8080", pdu: {proto: TCP SYN, Source: "198.51.100.10:57022", Destination: "203.0.113.2:8080"}}]
    tables: {"hooks passed": {set: [["web → :8080", "prerouting (DNAT), forward, postrouting", DNAT at prerouting]]}}
  - caption: "pc1 pings the router itself, 192.168.1.1. The routing decision says 'for me', so the packet goes to input, the place for rules protecting the router's own services. edge's echo reply starts at output, then postrouting."
    send: [{from: pc1, to: edge, label: "ping 192.168.1.1", pdu: {proto: ICMP echo request, Destination: "192.168.1.1"}}]
    tables: {"hooks passed": {set: [["pc1 → edge, ping", "prerouting, input", none], ["edge → pc1, reply", "output, postrouting", none]]}}
```

```quiz
question: "Why must source NAT wait until postrouting?"
choices:
  - text: "It needs the egress interface, which only the routing decision can tell it"
    correct: true
    why: "SNAT (or masquerade) uses the address of the interface the packet leaves by, known only after routing."
  - text: "Because prerouting is reserved for filters"
    why: "Prerouting is where DNAT runs; filters mostly sit on input and forward."
  - text: "Because conntrack runs at postrouting"
    why: "conntrack looks packets up at prerouting (priority -200); SNAT waits for the routing decision."
```

```quiz
question: "You want to stop outsiders reaching SSH on the router itself. Which hook should the rule use?"
choices:
  - text: "input"
    correct: true
    why: "Packets addressed to the router go prerouting → input. Forward only sees traffic passing through."
  - text: "forward"
    why: "SSH to the router never reaches forward; it isn't passing through."
  - text: "postrouting"
    why: "Postrouting is for packets leaving by an interface; incoming SSH never gets there."
```

### Tables, chains and priorities

You don't write rules into a hook directly. With **nftables**, the tool these labs use, rules live
in chains and chains live in tables. Each table belongs to a **family**: `ip` (Internet Protocol
version 4, IPv4), `ip6` (IPv6) or `inet` (both).

```play
zoom: next
say: >-
  You don't write rules into a hook directly. With nftables, the tool these labs use, a table is a named
  container for your rules, in a family: ip for IPv4, ip6 for IPv6, or inet for both. A chain inside it is
  attached to one hook, with a type, filter or nat, and a priority. The priority is a number that orders
  chains on the same hook, and lower runs first. Rules in a chain run top to bottom. A rule whose verdict
  is final, such as accept, drop, or a NAT action, ends the chain for that packet.
mark: ["(none)", [table, "a named container for your rules, in a family: ip, ip6 or inet"],
  [chain, "inside a table, attached to one hook, with a type (filter or nat) and a priority"],
  [priority, "a number that orders chains on the same hook: lower runs first"],
  [rules, "in a chain, run top to bottom; a final verdict (accept, drop, a NAT action) ends the chain"], ~]
```

| Piece | What it is |
|---|---|
| **table** | a named container for your rules, in a family: `ip`, `ip6` or `inet` |
| **chain** | inside a table, attached to one hook, with a type (`filter` or `nat`) and a priority |
| **priority** | a number that orders chains on the same hook: lower runs first |
| **rules** | in a chain, run top to bottom; a final verdict (`accept`, `drop`, a NAT action) ends the chain |

```play
zoom: next
say: >-
  The priority names you'll meet are fixed numbers. Conntrack itself runs at -200, dstnat is -100, filter
  is 0, and srcnat is 100. So on prerouting, conntrack looks the packet up first, and then your
  destination NAT chain runs.
mark: ["(none)", [conntrack, "-200", dstnat, "-100", filter, "0", srcnat, "100"],
  [conntrack, "-200", dstnat, "-100"]]
```

The priority names you'll meet are fixed numbers: conntrack itself runs at `-200`, `dstnat` is
`-100`, `filter` is `0` and `srcnat` is `100`. So on prerouting, conntrack looks the packet up
first, then your DNAT chain runs. Several tables can hook the same point: in the labs, the
container runtime keeps a table `ip nat` of its own next to yours, and both run.

| Priority name | Number |
|---|---|
| conntrack | `-200` |
| `dstnat` | `-100` |
| `filter` | `0` |
| `srcnat` | `100` |

```play
zoom: next
say: >-
  Several tables can hook the same point. In the labs, the container runtime keeps a table, ip nat, of its
  own next to yours, and both run. So an accept ends only your chain. Another chain on the same hook still
  gets its turn, and any of them can drop the packet. A drop is final everywhere.
mark: ["(none)", ["the container runtime's ip nat table", "still gets its turn, and can drop the packet"],
  [your chain says accept, ends only your chain],
  ["the container runtime's ip nat table", "still gets its turn, and can drop the packet"],
  [any chain says drop, final everywhere]]
```

An `accept` ends only *your* chain. Another chain on the same hook still gets its turn, and any of
them can drop the packet. A `drop` is final everywhere.

| On one hook | What happens |
|---|---|
| your chain says `accept` | ends only your chain |
| the container runtime's `ip nat` table | still gets its turn, and can drop the packet |
| any chain says `drop` | final everywhere |

<details class="deeper"><summary>Going deeper: nftables, iptables and what a rule compiles to</summary>

Linux has had several front ends over the same hooks. **iptables** (Linux 2.4) has fixed tables
(such as `filter`, `nat`, `mangle` and `raw`, [iptables(8)](https://man7.org/linux/man-pages/man8/iptables.8.html)) and fixed chains (`INPUT`, `FORWARD`, `PREROUTING` and so on),
one program per address family. **nftables** (kernel 3.13, 2014) lets you create your own tables
and chains, handles IPv4 and IPv6 in one `inet` table, and compiles each rule into bytecode for a
small virtual machine in the kernel.

A compatibility layer, iptables-nft, accepts the
old syntax but writes nftables rules underneath ([netfilter.org](https://www.netfilter.org/projects/nftables/index.html)), so both views show the same hooks.

The full set of priority names, for reference: `raw` −300, conntrack −200, `mangle` −150,
`dstnat` −100, `filter` 0, `security` 50, `srcnat` 100. Conntrack's *confirmation* of a new row
runs last of all, at the very end of postrouting or input, so a packet dropped by any earlier
chain never leaves a confirmed row behind.

**Sets and maps.** A rule can match against a **set**, a hash table of addresses or ports, in one
lookup: `ip saddr @blocklist drop` costs about the same with ten entries or a million. That's how nftables
avoids the "long list, slow router" problem of rule-by-rule matching.

</details>

## The conntrack table

### A conversation, written twice

```play
zoom: next
say: >-
  Conntrack names each conversation by its 5-tuple: source and destination address, protocol, and source and
  destination port. ICMP messages have no ports, so their identifier, type and code stand in.
mark: [[source address, destination address, protocol, source port, destination port], [identifier, type and code]]
```

Conntrack names each conversation by its **5-tuple**: source and destination address, protocol, and
source and destination port. Internet Control Message Protocol (ICMP) messages have no ports, so
their identifier, type and code stand in ([Linux nf_conntrack_tuple.h](https://github.com/torvalds/linux/blob/master/include/net/netfilter/nf_conntrack_tuple.h)).

| 5-tuple | For ICMP |
|---|---|
| source address | same |
| destination address | same |
| protocol | same |
| source port | identifier |
| destination port | type and code |

Every row stores two tuples:

- the **original** tuple, as the first packet looked when it arrived;
- the **reply** tuple, what the answers are expected to look like.

With no NAT, the reply tuple is just the original turned round. When NAT is involved, the reply
tuple is where the translation lives:

```play
zoom: next
say: >-
  Every row stores two tuples. The original tuple is the first packet as it arrived. The reply tuple is
  what the answers are expected to look like. With no NAT, the reply tuple is just the original turned
  round. When NAT is involved, the reply tuple is where the translation lives. Here its destination is
  203.0.113.2, not 192.168.1.10. An answer arriving for 203.0.113.2, port 40000, matches the reply tuple.
  So the router knows it belongs to this conversation, and rewrites its destination back to 192.168.1.10.
mark: [["original:", "reply:"], "original: src=192.168.1.10 dst=198.51.100.10 sport=40000 dport=8000",
  "reply:    src=198.51.100.10 dst=203.0.113.2  sport=8000  dport=40000",
  [src=198.51.100.10, dst=198.51.100.10, sport=8000, dport=8000], dst=203.0.113.2,
  [dst=203.0.113.2, src=192.168.1.10], [dst=203.0.113.2, dport=40000], src=192.168.1.10]
```

```text
original: src=192.168.1.10 dst=198.51.100.10 sport=40000 dport=8000
reply:    src=198.51.100.10 dst=203.0.113.2  sport=8000  dport=40000
```

An answer arriving for `203.0.113.2:40000` matches the reply tuple, so the router knows it belongs
to this conversation and rewrites its destination back to `192.168.1.10`. A row also holds:

- a **timer**: seconds until the row is forgotten if nothing else is seen;
- flags such as `[ASSURED]` (seen both ways) or `[UNREPLIED]` (nothing back yet);
- for the Transmission Control Protocol (TCP), the connection's state.

<details class="deeper"><summary>Going deeper: reading a full conntrack row, field by field</summary>

The labs list rows with `conntrack -L`. A translated TCP row looks like this (one line, wrapped
here):

```text
tcp      6 431999 ESTABLISHED src=192.168.1.10 dst=198.51.100.10 sport=40000 dport=8000
         src=198.51.100.10 dst=203.0.113.2 sport=8000 dport=40000 [ASSURED] mark=0 use=1
```

| Field | Meaning |
|---|---|
| `tcp 6` | the protocol name and its Internet Protocol (IP) protocol number |
| `431999` | seconds left on the timer; it resets to the state's full value on every packet |
| `ESTABLISHED` | the TCP state conntrack has followed (only for TCP) |
| first `src= dst= sport= dport=` | the original tuple |
| second `src= dst= sport= dport=` | the reply tuple; here `dst=203.0.113.2` shows source NAT |
| `[ASSURED]` | seen both ways; an assured row is skipped when the kernel looks for a row to evict from a full table |
| `[UNREPLIED]` | (not here) only one direction seen so far |
| `mark=0` | a 32-bit label rules can set and match (`ct mark`), used for policy routing |
| `use=1` | how many kernel references hold the row; you can ignore it |

**How you spot NAT in a row:** with no NAT, the reply tuple is the original turned round exactly.
Any difference is a translation. If the reply's *destination* differs from the original's source,
it's source NAT; if the reply's *source* differs from the original's destination, it's destination
NAT.

The table itself is a hash table keyed on the tuples, with `nf_conntrack_buckets` slots. Unless you
set it, the kernel sizes the bucket count from the machine's random access memory (RAM) at boot
(never fewer than 1,024; 262,144 on a 64-bit machine with more than 4 gigabytes), and `nf_conntrack_max`
defaults to the same number.

</details>

```play
zoom: next
say: >-
  Follow one connection through edge. pc1 sends from 192.168.1.10, port 40000, to web on port 8000. edge
  makes a new row with both tuples, and the reply tuple expects destination 203.0.113.2, port 40000. The
  packet leaves translated, from 203.0.113.2. web's answer to 203.0.113.2 matches the reply tuple, so edge
  rewrites the destination back to 192.168.1.10. A row also holds flags, such as ASSURED, set once traffic
  is seen both ways. Later packets are rewritten from the row, and each
  one refreshes its timer: the seconds until the row is forgotten if nothing else is seen.
mark: [(none), ".1.10:40000 → .100.10:8000", "New row, reply expects dst 203.0.113.2:40000",
  "203.0.113.2:40000 → .100.10:8000", [".100.10:8000 → 203.0.113.2:40000", "Matches reply tuple: dst → .1.10, ASSURED", ".100.10:8000 → .1.10:40000"],
  "Matches reply tuple: dst → .1.10, ASSURED", [Later packets, "Rewrite from row, refresh timer", "203.0.113.2:40000 → .100.10:8000, from the row"]]
```

```mermaid
sequenceDiagram
  participant P as pc1 (.1.10)
  participant E as edge (conntrack)
  participant W as web (.100.10)
  P->>E: .1.10:40000 → .100.10:8000
  Note over E,W: New row, reply expects dst 203.0.113.2:40000
  E->>W: 203.0.113.2:40000 → .100.10:8000
  W->>E: .100.10:8000 → 203.0.113.2:40000
  Note over E,W: Matches reply tuple: dst → .1.10, ASSURED
  E->>P: .100.10:8000 → .1.10:40000
  P->>E: Later packets
  Note over E,W: Rewrite from row, refresh timer
  E->>W: 203.0.113.2:40000 → .100.10:8000, from the row
```

### Where rows come from

Every packet that reaches prerouting (or output, for the router's own) is looked up in the table:

1. **A row exists.** The packet belongs to a known conversation. If the row records a translation,
   the packet is rewritten from the row. NAT rules are **not** read again.
2. **No row.** This is a new conversation. A provisional row is made, the NAT chains run (if any),
   and their decision is written into the reply tuple. The row becomes permanent, "confirmed", as
   the packet leaves the router. A packet dropped on the way never confirms its row.

That first point surprises people. NAT rules run for a connection's **first packet only**. Change a
NAT rule, and connections already open keep the old translation until their rows expire or are
deleted (`conntrack -D`). The troubleshooting labs lean on this.

```play
show: next
say: >-
  Where do rows come from? Every packet that reaches prerouting, or output for the router's own packets, is
  looked up in the table. pc1's first packet finds no row, so a provisional row is made. The nat chain
  runs, snat to 203.0.113.2, and its decision is written into the reply tuple. The
  row becomes permanent, confirmed, as the packet leaves the router. A packet dropped on the way never
  confirms its row. The answer arrives for 203.0.113.2, port 40000. A row exists, so it belongs to a known
  conversation, and edge rewrites its destination back to 192.168.1.10. Now an engineer changes the NAT
  rule to snat to 203.0.113.9. pc1's next packet matches the existing row, so the NAT rules aren't read at
  all. It still leaves as 203.0.113.2. That surprises people: NAT rules run for a connection's first packet
  only. Connections already open keep the old translation until their rows expire or are deleted, and the
  troubleshooting labs lean on this. Only a new conversation, or this one after its row is deleted with
  conntrack -D, gets the new address.
card: [0, ~, 1, ~, ~, ~, 2, ~, 3, ~, ~, ~, ~, 4]
mark: [edge, edge, pc1, [reply, "203.0.113.2"], [original, reply], edge, [web, "203.0.113.2"], [pc1, reply],
  edge, [pc1, original], [old translation, "203.0.113.2"], old translation, old translation, "new rows: .9"]
```

```show
title: One row, two tuples, and a NAT rule that runs once
text: pc1 opens a connection to web through edge, which does source NAT. Then the NAT rule is changed mid-conversation.
simplifies: The handshake is cut to its first packet and the reply; timers and TCP states are left out (next cards).
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: 192.168.1.10}
    edge: {at: [260, 130], label: edge (conntrack)}
    web: {at: [480, 130], kind: host, label: 198.51.100.10}
  links:
    - {a: pc1, b: edge, b_if: inside}
    - {a: edge, b: web, a_if: outside}
tables:
  "edge: conntrack row":
    columns: [tuple, src, dst, sport, dport]
    rows: []
simulate:
  - caption: The first packet finds no row. A provisional row is made, the nat chain runs (snat to 203.0.113.2), and its decision goes into the reply tuple. The row is confirmed as the packet leaves.
    send:
      - {from: pc1, to: edge, label: first packet, color: "#e8590c", pdu: {proto: TCP SYN, Source: "192.168.1.10:40000", Destination: "198.51.100.10:8000"}}
      - {from: edge, to: web, label: translated, color: "#e8590c", at: 0.8, pdu: {proto: TCP SYN, Source: "203.0.113.2:40000", Destination: "198.51.100.10:8000"}, new: [Source]}
    tables: {"edge: conntrack row": {set: [[original, 192.168.1.10, 198.51.100.10, 40000, 8000], [reply, 198.51.100.10, 203.0.113.2, 8000, 40000]]}}
  - caption: The answer arrives for 203.0.113.2:40000. It matches the reply tuple, so edge rewrites its destination back to 192.168.1.10 and the row is marked ASSURED.
    send:
      - {from: web, to: edge, label: reply, color: "#c2255c", pdu: {proto: TCP SYN-ACK, Source: "198.51.100.10:8000", Destination: "203.0.113.2:40000"}}
      - {from: edge, to: pc1, label: un-translated, color: "#c2255c", at: 0.8, pdu: {proto: TCP SYN-ACK, Source: "198.51.100.10:8000", Destination: "192.168.1.10:40000"}, new: [Destination]}
  - caption: An engineer changes the NAT rule to snat to 203.0.113.9. pc1's next packet matches the existing row, so the NAT rules aren't read at all. It still leaves as 203.0.113.2.
    send:
      - {from: pc1, to: edge, label: later packet, color: "#e8590c"}
      - {from: edge, to: web, label: "still src 203.0.113.2", color: "#e8590c", at: 0.8}
    ports: {edge:outside: {text: old translation, tone: warn}}
  - caption: Only a new conversation, or this one after its row is deleted with conntrack -D, gets the new address.
    ports: {edge:outside: {text: "new rows: .9", tone: ok}}
```

```quiz
question: "A row reads original src=10.1.1.5 dst=192.0.2.9 sport=5000 dport=53, reply src=192.0.2.9 dst=203.0.113.7 sport=53 dport=5000. A UDP packet arrives from 192.0.2.9:53 to 203.0.113.7:5000. What happens?"
choices:
  - text: "It matches the reply tuple, so the router rewrites the destination to 10.1.1.5:5000 and forwards it"
    correct: true
    why: "The reply tuple is what answers are expected to look like; it also records the translation to undo."
  - text: "It's dropped as new, because nobody inside sent to 203.0.113.7"
    why: "203.0.113.7 is the router's own public address in the reply tuple, so the packet is expected."
  - text: "The NAT rules run again to decide"
    why: "NAT rules run only for a conversation's first packet; later packets are rewritten from the row."
```

### Each packet gets a state

Filters can ask conntrack how a packet relates to the table, with `ct state`:

```play
zoom: next
say: >-
  Filters can ask conntrack how a packet relates to the table, with ct state. New means the packet started
  a row: the table had no conversation for it, like a laptop's first SYN to a web server. Established means
  it belongs to a row that has seen traffic both ways, like the server's answer, with SYN and ACK set, and
  everything after. Related is a new flow tied to an existing row, like an ICMP port unreachable about a UDP
  packet you sent. Invalid means conntrack can't make sense of it, like a TCP segment far outside the
  connection's window. A stateful filter is then one short rule: accept established and related, and drop
  the rest. It lets every answer in, for TCP and the flag-less UDP alike, and nothing that starts from
  outside.
mark: ["(none)",
  [new, "the packet started a row: the table had no conversation for it", "a laptop's first synchronize (SYN) packet to a web server"],
  [established, it belongs to a row that has seen traffic both ways, "the server's answer, with SYN and acknowledgment (ACK) set, and everything after"],
  [related, a new flow tied to an existing row, "an ICMP \"port unreachable\" about a User Datagram Protocol (UDP) packet you sent"],
  [invalid, "conntrack can't make sense of it", "a TCP segment far outside the connection's window"],
  [established, related], ~]
```

| State | Meaning | Example |
|---|---|---|
| `new` | the packet started a row: the table had no conversation for it | a laptop's first synchronize (SYN) packet to a web server |
| `established` | it belongs to a row that has seen traffic both ways | the server's answer, with SYN and acknowledgment (ACK) set, and everything after |
| `related` | a new flow tied to an existing row | an ICMP "port unreachable" about a User Datagram Protocol (UDP) packet you sent |
| `invalid` | conntrack can't make sense of it | a TCP segment far outside the connection's window |

A **stateful filter** is then one short rule: accept `established` and `related`, drop the rest. It
lets every answer in, for TCP and the flag-less UDP alike, and nothing that starts from outside.

Two details catch people out:

- **A stray TCP ACK is `new`, not `invalid`.** By default Linux sets `nf_conntrack_tcp_loose` to
  `1`, which lets conntrack pick up a connection it joined halfway, after a reboot or a route
  change. So a lone ACK starts a fresh row. A filter that only drops `invalid` lets it through; one
  that only accepts `established` drops it.
- **`related` needs to know the protocol.** For an ICMP error, the kernel reads the original packet
  quoted inside the error and finds its row. For protocols that open a second connection, such as
  the File Transfer Protocol (FTP), a **helper** module must read the first connection's payload to
  expect the second. Since Linux 4.7, helpers are no longer attached automatically; you assign them
  with a rule ([kernel commit](https://github.com/torvalds/linux/commit/3bb398d925ec73e42b778cf823c8f4aecae359ea)).

<details class="deeper"><summary>Going deeper: what makes a packet invalid, and how related is found</summary>

`invalid` means conntrack's protocol tracker rejected the packet. For TCP, the tracker keeps each
direction's sequence-number window. That is the receive window of Request for Comments (RFC) 793,
now RFC 9293. It calls a packet invalid in three cases:

- its sequence or acknowledgment number is far outside the window;
- its flag combination is impossible (SYN together with FIN, the finish flag);
- its checksum is bad.

A middle box that silently changes sequence numbers can produce invalid packets. One workaround is setting
`nf_conntrack_tcp_be_liberal = 1`, which makes the tracker mark only out-of-window reset (RST) segments invalid ([kernel sysctl guide](https://docs.kernel.org/networking/nf_conntrack-sysctl.html)).

For ICMP errors, `related` is found by reading the copy of the offending packet's IP header and
first 8 bytes that every ICMP error carries (RFC 792). Those bytes hold the ports, so the kernel can
rebuild the tuple and find the row. That's also how NAT rewrites the *inner* addresses of the error,
so the inside host recognizes the error as being about its own packet.

For a protocol with a helper, the helper creates an **expectation**: a half-filled tuple ("a TCP
connection from 198.51.100.10 to 192.168.1.10 port 51000 is coming"). The first packet matching it
is `related` rather than `new`. You can list expectations with `conntrack -L expect`.

</details>

```play
show: next
say: >-
  Here's a stateful filter in a throwaway run of the services-acls lab: from the server side, accept
  established and related, and drop the rest. r2 is the filter, pc1 is inside, and srv is outside it. pc1
  fetches srv's web page. Its SYN found no row, so it was new, and wrote one. srv's SYN and ACK matched
  that row in reverse: established, so the first rule let it in. Next, pc1 sends UDP to port 9999, where
  nothing listens. A row is written, but no UDP answer ever comes, so it stays UNREPLIED. An ICMP port
  unreachable about it would be related, and the first rule would let it in. Now srv sends a lone ACK
  that belongs to nothing. By default, Linux turns on a setting called TCP loose, which lets conntrack
  pick up a connection it joined halfway, after a reboot or a route change. So a stray ACK isn't invalid: it's
  new, and starts a fresh row. Here the drop rule counts it, with srv's own SYN to pc1: 10 packets. A
  filter that only drops invalid would let it through, while one that only accepts established drops it.
  Last, a UDP question to port 53 is answered, and its row loses UNREPLIED. One question and one answer
  keep the short UDP timer: 20 seconds left here.
card: [0, ~, 1, ~, ~, 2, ~, ~, 3, ~, ~, ~, ~, 4, ~]
mark: [["from eth2: established, related", accept, "from eth2: anything else", "drop, packets 0"], ~,
  (none), [".1.10:55626 → .2.10:80", tcp, "115", "TIME_WAIT [ASSURED]"],
  [".1.10:55626 → .2.10:80", tcp, "115", "TIME_WAIT [ASSURED]", "from eth2: established, related", accept],
  (none), [".1.10:33259 → .2.10:9999", udp, "4", "[UNREPLIED]"],
  ["from eth2: established, related", accept], (none), ~, ~,
  ["from eth2: anything else", "drop, packets 10"], ~, (none), [".1.10:37170 → .2.10:53", "(no [UNREPLIED])"]]
```

```show
title: Four packets, four ct states
text: "A stateful filter, 'from the server side, accept established and related; drop the rest', in a throwaway run of services-acls: r2 is the filter, pc1 is inside, srv outside it."
simplifies: "conntrack -L rows trimmed to protocol, seconds left, state and the original tuple, with addresses cut to their last two bytes (.1.10 is 192.168.1.10). The packet's own state isn't printed by conntrack -L; the captions name it from the rule and what happened."
scene:
  type: table
  from: "throwaway run of services-acls, conntrack 1.4.8 and nft on r2 (pyite/frr)"
tables:
  "r2: conntrack -L":
    columns: [original direction, proto, seconds left, state]
    rows: []
  "r2: filter rules":
    columns: [rule, counter]
    rows:
      - ["from eth2: established, related", accept]
      - ["from eth2: anything else", "drop, packets 0"]
simulate:
  - caption: "pc1 fetches srv's web page. Its SYN found no row, so it was new (the first packet of a connection), and wrote one. srv's SYN+ACK matched that row in reverse: established (seen both ways)."
    tables: {"r2: conntrack -L": {set: [[".1.10:55626 → .2.10:80", tcp, "115", "TIME_WAIT [ASSURED]"]]}}
    mark: {"r2: conntrack -L": {".1.10:55626 → .2.10:80": ok}, "r2: filter rules": {"from eth2: established, related": ok}}
  - caption: "pc1 sends UDP to port 9999, where nothing listens. A row is written; no UDP answer ever comes, so it stays [UNREPLIED] (no answer seen). An ICMP port unreachable about it would be related, and the first rule would let it in."
    tables: {"r2: conntrack -L": {set: [[".1.10:33259 → .2.10:9999", udp, "4", "[UNREPLIED]"]]}}
    mark: {"r2: conntrack -L": {".1.10:33259 → .2.10:9999": warn}}
  - caption: "srv sends a lone ACK that belongs to nothing (and tries its own SYN to pc1). No row matches, so each is new, not established, and the drop rule counts them: 10 packets."
    tables: {"r2: filter rules": {set: [["from eth2: anything else", "drop, packets 10"]]}}
    mark: {"r2: filter rules": {"from eth2: anything else": bad}}
  - caption: "A UDP question to port 53 that is answered: the row loses [UNREPLIED]. One question and one answer keep the short UDP timer, 20 s left here."
    tables: {"r2: conntrack -L": {set: [[".1.10:37170 → .2.10:53", udp, "20", "(no [UNREPLIED])"]]}}
    mark: {"r2: conntrack -L": {".1.10:37170 → .2.10:53": ok}}
```

```play
zoom: next
say: >-
  Related needs to know the protocol. For an ICMP error, the kernel reads the original packet quoted
  inside the error, and finds its row. For protocols that open a second connection, such as FTP, a helper
  module must read the first connection's payload to expect the second. Since Linux 4.7, helpers are no
  longer attached automatically: you assign them with a rule.
mark: [(none), [an ICMP error, the kernel reads the original packet quoted inside the error],
  ["a second connection, as FTP opens", "a helper module reads the first connection's payload; since Linux 4.7, you assign it with a rule"], ~]
```

| A `related` flow | How conntrack ties it to its row |
|---|---|
| an ICMP error | the kernel reads the original packet quoted inside the error |
| a second connection, as FTP opens | a helper module reads the first connection's payload; since Linux 4.7, you assign it with a rule |

```quiz
question: "A filter drops only ct state invalid from outside. What happens to a crafted lone TCP ACK?"
choices:
  - text: "It gets through: with tcp_loose on, conntrack calls it new, not invalid"
    correct: true
    why: "Linux picks up connections halfway by default, so a lone ACK starts a row. Only a rule that accepts established and drops the rest stops it."
  - text: "It's dropped as invalid"
    why: "That's the trap: it isn't invalid by default."
  - text: "It's accepted as established"
    why: "It's the first packet of its row, so it can't be established yet."
```

### TCP inside conntrack

For TCP, conntrack follows the handshake and the close, so it knows how long to keep each row:

```play
show: A TCP row's state and timer
say: >-
  For TCP, conntrack follows the handshake and the close, so it knows how long to keep each row. Watch
  edge's row for one TCP connection, from open to close. The SYN is seen. The row is syn-sent, with a
  120-second timer: if nothing answers, it's forgotten after that. Next, web's SYN and ACK come back
  through edge, and then pc1's ACK follows them out: together, these complete the handshake. The row is
  ESTABLISHED, with a timer of five days. Then both ends send FIN, one after the other, and each end
  acknowledges the other's FIN, so the connection is closed. The row is time-wait for 120 seconds, and then it's forgotten.
card: [0, ~, 1, ~, 2, ~, 3, ~]
mark: [edge, edge, pc1, "pc1 → web", web, "pc1 → web", [pc1, web], "pc1 → web"]
```

```mermaid
stateDiagram-v2
  direction LR
  [*] --> SYN_SENT: SYN seen
  SYN_SENT --> SYN_RECV: SYN+ACK seen
  SYN_RECV --> ESTABLISHED: ACK seen
  ESTABLISHED --> FIN_WAIT: FIN seen
  FIN_WAIT --> TIME_WAIT: both FINs acknowledged
  ESTABLISHED --> CLOSE: RST seen
  TIME_WAIT --> [*]: timer expires
  CLOSE --> [*]: timer expires
```

The diagram leaves out a few side states (`CLOSE_WAIT`, `LAST_ACK`) that depend on which end
closes first. Each state has its own timer. The defaults on a current kernel:

```play
zoom: next
say: >-
  The diagram leaves out a few side states, close-wait and last-ack, that depend on which end closes first.
  Each state has its own timer. On a current kernel, three rows get 120 seconds: TCP syn-sent, with no
  answer yet, TCP time-wait, and UDP once it was seen both ways. Two get 30 seconds: UDP that saw one
  direction only, and ICMP. TCP close, after a reset, gets 10 seconds. And TCP established lasts 432,000
  seconds: five days. The timer resets on every packet, so these are idle timeouts. A five-day-old busy
  connection is fine; one silent for five days is forgotten.
mark: ["(none)", "(none)", ["TCP SYN_SENT (no answer yet)", "TCP TIME_WAIT", "UDP, seen both ways", "120 s"],
  ["UDP, one direction only", ICMP, "30 s"], ["TCP CLOSE (after a reset)", "10 s"],
  ["TCP ESTABLISHED", "432,000 s (five days)"], ~, ~]
```

| Row | Default timer |
|---|---|
| TCP `SYN_SENT` (no answer yet) | 120 s |
| TCP `ESTABLISHED` | 432,000 s (five days) |
| TCP `TIME_WAIT` | 120 s |
| TCP `CLOSE` (after a reset) | 10 s |
| UDP, one direction only | 30 s |
| UDP, seen both ways | 120 s |
| ICMP | 30 s |

UDP has no handshake and no close, so conntrack can only guess from silence. That's why a UDP
conversation that goes quiet loses its row after 30 or 120 seconds (see the table). It's also why an
application behind NAT sends small **keepalives**: an outbound packet refreshes the mapping's timer ([RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.3)).

The timer resets on every packet, so these are *idle* timeouts: a five-day-old busy connection is
fine; one silent for five days is forgotten. A row stays `UNREPLIED` with the 30-second UDP timer
until a packet comes back. It moves to the 120-second "stream" timer only once traffic is still
flowing both ways more than two seconds after the row was created; a single question and answer
keeps the 30-second timer.

```play
zoom: next
say: >-
  UDP has no handshake and no close, so conntrack can only guess from silence. That's why a UDP conversation
  that goes quiet loses its row after 30 or 120 seconds, and why an application behind NAT sends small
  keepalives. A UDP row stays UNREPLIED, with the 30-second timer, until a packet comes back. It moves to the
  120-second stream timer only once traffic is still flowing both ways more than two seconds after the row was
  created. A single question and answer keeps the 30-second timer.
mark: ["(none)", [goes quiet, "forgets the row, so an application behind NAT sends keepalives"],
  ["UNREPLIED: nothing back yet", "30-second timer"],
  [still flowing both ways more than two seconds after the row was created, moves it to the 120-second stream timer],
  [one question and one answer, keeps the 30-second timer]]
```

| UDP row | What conntrack does |
|---|---|
| `UNREPLIED`: nothing back yet | 30-second timer |
| one question and one answer | keeps the 30-second timer |
| still flowing both ways more than two seconds after the row was created | moves it to the 120-second stream timer |
| goes quiet | forgets the row, so an application behind NAT sends keepalives |

```play
show: Three TCP rows on a real edge
say: >-
  Here are three real TCP rows on edge, in a throwaway run of the services-nat lab, with edge's timeout
  settings below them. pc1 sends a SYN to 198.51.100.99, where no host answers. The row is syn-sent and
  UNREPLIED, counting down from 120: 112 seconds left when listed. Next, pc1 opens a connection to web, and
  keeps it open. The handshake completed, so the row is ESTABLISHED and ASSURED, with a five-day timer:
  431,993 seconds left. Last, pc1 fetches a page with curl, which closes the connection. Both FINs were
  seen: time-wait, with 116 of 120 seconds left, and then the row is forgotten.
card: [0, 1, ~, 2, ~, 3, ~]
mark: [[syn_sent, established, time_wait], (none), [SYN_SENT, syn_sent], (none), [ESTABLISHED, established],
  (none), [TIME_WAIT, time_wait]]
```

```show
title: A TCP row's state and timer
text: Watch edge's conntrack row for one TCP connection from open to close.
simplifies: The FIN exchange is shortened to two packets; CLOSE_WAIT and LAST_ACK aren't shown.
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: 192.168.1.10}
    edge: {at: [260, 130], label: edge (conntrack)}
    web: {at: [480, 130], kind: host, label: 198.51.100.10}
  links: [pc1-edge, edge-web]
tables:
  "edge: the row":
    columns: [row, TCP state, timer]
    rows: []
simulate:
  - caption: The SYN is seen. The row is SYN_SENT with a 120-second timer; if nothing answers, it's forgotten after that.
    send: [{path: [pc1, edge, web], label: SYN, color: "#1c7ed6", pdu: {proto: TCP SYN, Flags: SYN}}]
    tables: {"edge: the row": {set: [[pc1 → web, SYN_SENT, 120 s]]}}
  - caption: The SYN-ACK and ACK complete the handshake. The row is ESTABLISHED, with a timer of five days.
    send:
      - {path: [web, edge, pc1], label: SYN-ACK, color: "#1c7ed6", pdu: {proto: TCP SYN-ACK, Flags: "SYN, ACK"}}
      - {path: [pc1, edge, web], label: ACK, color: "#1c7ed6", at: 1.4, pdu: {proto: TCP ACK, Flags: ACK}}
    tables: {"edge: the row": {set: [[pc1 → web, ESTABLISHED, "432,000 s"]]}}
  - caption: Both ends send FIN and acknowledge each other's. The row is TIME_WAIT for 120 seconds, then forgotten.
    send:
      - {path: [pc1, edge, web], label: FIN, color: "#c92a2a", pdu: {proto: TCP FIN, Flags: "FIN, ACK"}}
      - {path: [web, edge, pc1], label: FIN, color: "#c92a2a", at: 1.4, pdu: {proto: TCP FIN, Flags: "FIN, ACK"}}
    tables: {"edge: the row": {set: [[pc1 → web, TIME_WAIT, 120 s]]}}
  - caption: A UDP conversation has no handshake or close. Its row lives 30 seconds if only one way was seen, 120 once both were, and silence is the only end.
    tables: {"edge: the row": {set: [[pc1 → dns (UDP), seen both ways, 120 s]]}}
```

```show
title: Three TCP rows on a real edge
text: "conntrack -L -p tcp on edge in a throwaway run of services-nat: one connection nobody answers, one held open, one finished."
simplifies: "Three rows from one run, read a few seconds apart; each row trimmed to its state, the seconds left, pc1's (192.168.1.10) port and the far end."
scene:
  type: table
  from: "throwaway run of services-nat, conntrack 1.4.8 and sysctl on edge (pyite/frr)"
tables:
  "edge: rows":
    columns: [state, seconds left, pc1 port, to]
    rows: []
  "edge: sysctl timeouts":
    columns: [state, timeout]
    rows:
      - [syn_sent, "120"]
      - [established, "432000"]
      - [time_wait, "120"]
simulate:
  - caption: "pc1 sends a SYN to 198.51.100.99, where no host answers. The row is SYN_SENT [UNREPLIED], counting down from 120: 112 left when listed."
    tables: {"edge: rows": {set: [[SYN_SENT, "112", "56564", "198.51.100.99:8000"]]}}
    mark: {"edge: rows": {SYN_SENT: warn}, "edge: sysctl timeouts": {syn_sent: info}}
  - caption: "pc1 opens a connection to web and keeps it open. The handshake completed, so the row is ESTABLISHED [ASSURED] with a five-day timer: 431993 s left."
    tables: {"edge: rows": {set: [[ESTABLISHED, "431993", "37057", "198.51.100.10:8000"]]}}
    mark: {"edge: rows": {ESTABLISHED: ok}, "edge: sysctl timeouts": {established: info}}
  - caption: "pc1 fetches a page with curl, which closes the connection. Both FINs were seen: TIME_WAIT, 116 of 120 s left, then the row is forgotten."
    tables: {"edge: rows": {set: [[TIME_WAIT, "116", "44008", "198.51.100.10:8000"]]}}
    mark: {"edge: rows": {TIME_WAIT: muted}, "edge: sysctl timeouts": {time_wait: info}}
```

```quiz
question: "A phone behind NAT uses UDP and goes quiet for three minutes. Why does an incoming call then fail to reach it?"
choices:
  - text: "Its UDP row expired after 120 seconds of silence, so the incoming packet finds no row to translate"
    correct: true
    why: "UDP rows only live as long as traffic keeps them fresh; that's why an application behind NAT sends keepalives."
  - text: "UDP rows never exist"
    why: "conntrack tracks UDP too, with short timers because UDP has no close."
  - text: "The phone's address changed"
    why: "The address stayed; the NAT router just forgot the conversation."
```

## NAT on top of the table

With the table in place, NAT is small. On a conversation's first packet, a `nat` chain chooses the
new address (and port, if needed) and conntrack records it in the reply tuple. Everything else
follows from the row.

```play
zoom: next
say: >-
  With the table in place, NAT is small. On a conversation's first packet, a nat chain chooses the new
  address, and port if needed, and conntrack records it in the reply tuple. Everything else follows from
  the row. snat to 203.0.113.2 runs at postrouting: replies will arrive for 203.0.113.2, so the row rewrites
  their destination back. masquerade also runs at postrouting, and does the same, using whatever address
  the outgoing interface has. dnat to 192.168.1.20 runs at prerouting: replies will come from 192.168.1.20,
  so the row rewrites their source to the public address.
mark: ["(none)", What the row records, ~,
  ["snat to 203.0.113.2", postrouting, "replies will arrive for 203.0.113.2; rewrite their destination back"],
  [masquerade, postrouting, "the same, using whatever address the outgoing interface has"],
  ["dnat to 192.168.1.20", prerouting, "replies will come from 192.168.1.20; rewrite their source to the public address"]]
```

| You write | Hook | What the row records |
|---|---|---|
| `snat to 203.0.113.2` | postrouting | replies will arrive for `203.0.113.2`; rewrite their destination back |
| `masquerade` | postrouting | the same, using whatever address the outgoing interface has |
| `dnat to 192.168.1.20` | prerouting | replies will come from `192.168.1.20`; rewrite their source to the public address |

Follow one connection through `snat to 203.0.113.2` on edge and both directions are visible.
Only the inside address changes; the ports here stay as pc1 chose them (port preservation,
below). On the way back, conntrack finds the row from the reply tuple and undoes the rewrite, with
no `nat` rule consulted again:

```play
zoom: next
say: >-
  Follow one connection through snat to 203.0.113.2 on edge, and both directions are visible. From pc1 to
  edge, it runs from 192.168.1.10, port 40000, to 198.51.100.10, port 8000. From edge to web, only the
  inside address has changed, to 203.0.113.2. The ports stay as pc1 chose them. web answers to 203.0.113.2.
  On the way back, conntrack finds the row from the reply tuple, and undoes the rewrite, with no nat rule
  consulted again. So from edge to pc1, the answer goes to 192.168.1.10. The difference between the two
  tuples in the row is the translation.
mark: ["(none)", ["pc1 → edge", "192.168.1.10 → 198.51.100.10"], ["edge → web", "203.0.113.2 → 198.51.100.10"],
  "40000 → 8000", ["web → edge", "198.51.100.10 → 203.0.113.2"], ~, ["edge → pc1", "198.51.100.10 → 192.168.1.10"],
  ["192.168.1.10 → 198.51.100.10", "203.0.113.2 → 198.51.100.10"]]
```

```figure
type: stack
title: One TCP connection through source NAT on edge, both directions
layers:
  - {name: IPv4, bytes: 20, about: "source and destination address"}
  - {name: TCP, bytes: 20, about: "source and destination port"}
hops:
  - {at: "pc1 → edge", values: {IPv4: "192.168.1.10 → 198.51.100.10", TCP: "40000 → 8000"}}
  - {at: "edge → web", values: {IPv4: "203.0.113.2 → 198.51.100.10", TCP: "40000 → 8000"}}
  - {at: "web → edge", values: {IPv4: "198.51.100.10 → 203.0.113.2", TCP: "8000 → 40000"}}
  - {at: "edge → pc1", values: {IPv4: "198.51.100.10 → 192.168.1.10", TCP: "8000 → 40000"}}
```

The conntrack row for it holds two tuples: the original direction as pc1 sent it
(`192.168.1.10:40000 → 198.51.100.10:8000`) and the reply direction as web will send it
(`198.51.100.10:8000 → 203.0.113.2:40000`). The difference between the two is the translation.

**Port Address Translation** (PAT) falls out of the reply tuple too. Two inside hosts using the
same source port to the same server would produce identical reply tuples. Conntrack refuses to
make two rows with the same reply tuple, so the second connection gets another source port. Linux
keeps the inside port when it can ("port preservation") and picks a free one when it can't.

<details class="deeper"><summary>Going deeper: how Linux picks the new port</summary>

When port preservation fails, Linux searches for a free port in the same class as the original:
1–511, 600–1023, or 1024–65535. It starts from a pseudo-random point in that range and walks
forward until the resulting reply tuple is unused. You can narrow the search with a range
(`masquerade to :20000-29999`), or make the choice pseudo-random with the random flag (nft(8)).

Since the reply tuple includes the remote address and port, the same public port can be reused for
conversations to *different* servers. A Linux NAT therefore runs out of ports only toward one busy
destination, not overall: about 64,000 concurrent connections from one public address to one
server's port 443.

</details>

```play
show: next
say: >-
  Port Address Translation, PAT, falls out of the reply tuple too. Two inside hosts using the same source
  port to the same server would produce identical reply tuples. Here pc1 and pc2 both use source port
  40000 to web, through edge's masquerade. pc1's connection keeps its port. Its reply tuple expects answers
  at 203.0.113.2, port 40000. Now pc2 uses port 40000 too. Keeping it would give the same reply tuple as
  pc1's row, and conntrack refuses to make two rows with the same reply tuple. So pc2's connection gets a
  free port instead. Linux keeps the inside port when it can, which is called port preservation, and picks
  a free one when it can't.
card: [0, ~, ~, 1, ~, 2, ~, ~, ~]
mark: [edge, [pc1, pc2], [pc1, pc2, web], pc1, ["192.168.1.10:40000", "203.0.113.2:40000"], pc2,
  ["192.168.1.10:40000", "203.0.113.2:40000"], ["192.168.1.11:40000", "203.0.113.2:38367"],
  ["192.168.1.10:40000", "192.168.1.11:40000"]]
```

```show
title: Port preservation, and when it can't
text: Two inside hosts both use source port 40000 to the same web server through edge's masquerade.
simplifies: Only the SYNs and rows are shown; replies are rewritten from the rows as before.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host, label: 192.168.1.10}
    pc2: {at: [40, 220], kind: host, label: 192.168.1.11}
    edge: {at: [260, 130], label: edge}
    web: {at: [480, 130], kind: host, label: 198.51.100.10}
  links: [pc1-edge, pc2-edge, edge-web]
tables:
  "edge: reply tuples":
    columns: [inside, reply expected at]
    rows: []
simulate:
  - caption: pc1's connection keeps its port. Its reply tuple expects answers at 203.0.113.2:40000.
    send:
      - {from: pc1, to: edge, label: "src .10:40000", color: "#e8590c"}
      - {from: edge, to: web, label: "src 203.0.113.2:40000", color: "#e8590c", at: 0.8, pdu: {proto: TCP SYN, Source: "203.0.113.2:40000", Destination: "198.51.100.10:8000"}}
    tables: {"edge: reply tuples": {set: [["192.168.1.10:40000", "203.0.113.2:40000"]]}}
  - caption: pc2 uses port 40000 too. Keeping it would give the same reply tuple as pc1's row, which conntrack refuses, so pc2's connection gets a free port instead.
    send:
      - {from: pc2, to: edge, label: "src .11:40000", color: "#e8590c"}
      - {from: edge, to: web, label: "src 203.0.113.2:38367", color: "#e8590c", at: 0.8, pdu: {proto: TCP SYN, Source: "203.0.113.2:38367", Destination: "198.51.100.10:8000"}, new: [Source]}
    tables: {"edge: reply tuples": {set: [["192.168.1.11:40000", "203.0.113.2:38367"]]}}
```

```play
show: next
say: >-
  In a throwaway run of the services-nat lab, pc1 and pc2 both connected to web from port 40000. pc1's
  connection kept its port: replies were expected at 203.0.113.2, port 40000. pc2's would have had the
  same reply tuple, so Linux picked a free port at random: 38367. web answered pc2: you are 203.0.113.2,
  port 38367.
card: [0, 1, 2, ~]
mark: [(none), "192.168.1.10:40000", "192.168.1.11:40000", "203.0.113.2:38367"]
```

```show
title: Port preservation in a real run
text: "conntrack -L -p tcp --orig-port-src 40000 on edge after pc1 and pc2 both connected to web from port 40000 (throwaway run of services-nat)."
simplifies: "Two rows trimmed to the inside source and the port in the reply tuple; both were TIME_WAIT [ASSURED]."
scene:
  type: table
  from: "throwaway run of services-nat, conntrack 1.4.8 on edge, curl --local-port 40000"
tables:
  "edge: reply tuples":
    columns: [inside, reply expected at]
    rows: []
simulate:
  - caption: "pc1's connection keeps its port: replies are expected at 203.0.113.2:40000."
    tables: {"edge: reply tuples": {set: [["192.168.1.10:40000", "203.0.113.2:40000"]]}}
    mark: {"edge: reply tuples": {"192.168.1.10:40000": ok}}
  - caption: "pc2's would have had the same reply tuple, so Linux picked a free port at random: 38367. web answered pc2 'you are 203.0.113.2 port 38367'."
    tables: {"edge: reply tuples": {set: [["192.168.1.11:40000", "203.0.113.2:38367"]]}}
    mark: {"edge: reply tuples": {"192.168.1.11:40000": warn}}
```

```quiz
question: "Which NAT action belongs in prerouting?"
choices:
  - text: "dnat, because it changes the destination the routing decision is about to read"
    correct: true
    why: "Rewriting the destination after routing would leave the packet already headed the wrong way."
  - text: "masquerade"
    why: "Masquerade uses the egress interface's address, known only at postrouting."
  - text: "snat"
    why: "Source NAT runs at postrouting too, for the same reason."
```

```play
zoom: next
say: >-
  When an address or port changes, the kernel also recalculates the IPv4 header checksum, and the TCP or
  UDP checksum, which covers both addresses through its pseudo-header. You never see it, but it's why NAT
  costs some processor time on every packet.
mark: [[an address or port changes, the IPv4 header checksum, "the TCP or UDP checksum, which covers both addresses through its pseudo-header"],
  some processor time on every packet]
```

When an address or port changes, the kernel also recalculates the IPv4 header checksum and the TCP
or UDP checksum, which covers both addresses through its "pseudo-header". You never see it, but it's
why NAT costs some processor time on every packet.

```mermaid
flowchart LR
  A["an address or port changes"] --> B["the IPv4 header checksum"]
  A --> C["the TCP or UDP checksum, which covers both addresses through its pseudo-header"]
  B --> D["some processor time on every packet"]
  C --> D
```

## What goes wrong

**The table fills.** It has a size limit, `nf_conntrack_max`, set from the machine's memory. A flood
of new connections, or millions of idle UDP rows, can reach it. New conversations are then dropped,
and the kernel logs `nf_conntrack: table full, dropping packet`. Existing ones carry on, so the
symptom is "some things work, new things don't".

**A timer expires under a live conversation.** An SSH session idle behind a firewall with a short TCP
timer loses its row. The next keystroke arrives at the outside as a packet nobody expects, and is
dropped or reset. Keepalives, or longer timers, fix it.

```play
zoom: next
say: >-
  Things go wrong in a few typical ways. First, the table fills. It has a size limit, nf conntrack max, set
  from the machine's memory. A flood of new connections, or millions of idle UDP rows, can reach it. New
  conversations are then dropped, and the kernel logs table full, dropping packet. Existing ones carry on,
  so the symptom is: some things work, new things don't. Second, a timer expires under a live
  conversation. An SSH session idle behind a firewall with a short TCP timer loses its row. The next
  keystroke arrives at the outside as a packet nobody expects, and is dropped or reset. Keepalives, or
  longer timers, fix it.
mark: ["(none)", "The table fills: nf_conntrack_max reached", ~, ~,
  "new conversations are dropped: nf_conntrack: table full, dropping packet",
  "existing ones carry on: some things work, new things don't",
  "A timer expires under a live conversation: an idle SSH session loses its row", ~,
  "its next keystroke is a packet nobody expects: dropped or reset", "keepalives, or longer timers, fix it"]
```

```mermaid
flowchart LR
  F["The table fills: nf_conntrack_max reached"] --> D["new conversations are dropped: nf_conntrack: table full, dropping packet"]
  F --> E["existing ones carry on: some things work, new things don't"]
  T["A timer expires under a live conversation: an idle SSH session loses its row"] --> K["its next keystroke is a packet nobody expects: dropped or reset"]
  K --> X["keepalives, or longer timers, fix it"]
```

**The two directions take different paths.** Conntrack only sees packets that pass through *this*
router. If the request leaves by one firewall and the reply returns by another, each sees half a
conversation. The reply alone looks `new` to the second firewall, and a stateful rule drops it.
This **asymmetric routing** can happen with two firewalls and equal-cost routes, and it's why
firewall pairs share their tables, or why traffic is steered so each conversation stays on one ([conntrack-tools manual](https://conntrack-tools.netfilter.org/manual.html)).

<details class="deeper"><summary>Going deeper: table-full drops, and sharing a table between two firewalls</summary>

When the table is full, the kernel first tries to evict an *unassured* row, one not yet marked
`[ASSURED]`. It looks in the new row's hash bucket and the next few (eight buckets in all). Only if
it finds none does it drop the new packet. So a SYN flood fills the table with unassured rows that
get evicted, while real, assured conversations survive. Watch `conntrack -S` for the `drop` and
`early_drop` counters. Compare `/proc/sys/net/netfilter/nf_conntrack_count` against
`nf_conntrack_max`.

Firewall pairs share their tables with **conntrackd**, which sends row updates to the peer over a
dedicated link. Then the peer already has the row when the reply (or a failover) arrives.
Synchronization is asynchronous, so a reply that overtakes its own update can still be dropped;
designs that avoid asymmetry by routing are more robust.

</details>

```play
show: next
say: >-
  Third, the two directions take different paths. Conntrack only sees packets that pass through this router.
  Here fw1 and fw2 both run: accept established and related, drop the rest. pc1's SYN leaves by fw1, on its way
  to web. fw1 makes a row for the conversation: syn-sent. web's SYN and ACK comes back by fw2. fw2 never saw the
  SYN, so for it this packet is new, and its stateful rule drops it. Each firewall sees half a conversation.
  This asymmetric routing can happen with two firewalls and equal-cost routes. It's why firewall pairs share
  their tables, or why traffic is steered so each conversation stays on one.
card: [0, ~, ~, 1, ~, 2, ~, ~, ~, ~]
mark: [[fw1, fw2], ~, [fw1, fw2], [pc1, fw1], fw1, [web, fw2], fw2, [fw1, fw2], ~, ~]
```

```show
title: Asymmetric routing through two firewalls
text: fw1 and fw2 both run "accept established, related; drop the rest". The request leaves by fw1; the reply comes back by fw2.
simplifies: The routers that split the paths aren't drawn; one request and one reply.
stage:
  nodes:
    pc1: {at: [40, 130], kind: host, label: inside}
    fw1: {at: [260, 40], label: fw1}
    fw2: {at: [260, 220], label: fw2}
    web: {at: [480, 130], kind: host, label: web}
  links: [pc1-fw1, pc1-fw2, fw1-web, fw2-web]
tables:
  "conntrack rows":
    columns: [firewall, row for pc1 → web]
    rows: [[fw1, none], [fw2, none]]
simulate:
  - caption: pc1's SYN leaves by fw1, which makes a row for the conversation.
    send: [{path: [pc1, fw1, web], label: SYN, color: "#1c7ed6", pdu: {proto: TCP SYN, Flags: SYN}}]
    tables: {"conntrack rows": {set: [[fw1, SYN_SENT]]}}
  - caption: web's SYN-ACK comes back by fw2. fw2 never saw the SYN, so for it this packet is new, and its stateful rule drops it.
    send: [{path: [web, fw2, pc1], label: SYN-ACK, color: "#c92a2a", drop: "new at fw2", pdu: {proto: TCP SYN-ACK, Flags: "SYN, ACK"}}]
    tables: {"conntrack rows": {set: [[fw2, "none: reply looks new"]]}}
```

**A rule change doesn't take.** Because NAT reads its rules only for a first packet, a fix to a NAT
rule seems to do nothing for a conversation that's already open. Deleting its row (or waiting) makes
the next packet start afresh.

**The order is wrong.** In a `nat` chain, as in any chain, the first matching rule decides. A broad
"everything in `192.168.0.0/16`" rule above a specific one for a single server **shadows** it.

```play
zoom: next
say: >-
  Fourth, a rule change doesn't take. Because NAT reads its rules only for a first packet, a fix to a NAT
  rule seems to do nothing for a conversation that's already open. Deleting its row, or waiting, makes the
  next packet start afresh. Fifth, the order is wrong. In a nat chain, as in any chain, the first matching
  rule decides. A broad rule for everything in 192.168.0.0/16, above a specific one for a single server,
  shadows it.
mark: ["A rule change doesn't take: NAT reads its rules only for a first packet", "an open conversation keeps the old translation",
  "delete its row, or wait: the next packet starts afresh", "The order is wrong: in a nat chain, the first matching rule decides", ~,
  "a broad 192.168.0.0/16 rule above a specific one for a single server shadows it"]
```

```mermaid
flowchart LR
  R["A rule change doesn't take: NAT reads its rules only for a first packet"] --> O["an open conversation keeps the old translation"]
  O --> W["delete its row, or wait: the next packet starts afresh"]
  B["The order is wrong: in a nat chain, the first matching rule decides"] --> S["a broad 192.168.0.0/16 rule above a specific one for a single server shadows it"]
```

```quiz
question: "Some new connections through a Linux firewall fail while existing ones carry on, and the kernel logs 'table full, dropping packet'. What happened?"
choices:
  - text: "The conntrack table reached nf_conntrack_max, so new conversations can't get a row"
    correct: true
    why: "Existing rows keep working; only new ones are dropped, which gives the 'old works, new doesn't' symptom."
  - text: "The NAT rules were deleted"
    why: "Then existing translated conversations would also be affected over time, and the log message would differ."
  - text: "A routing loop"
    why: "A loop would break existing traffic too, and says nothing about a full table."
```

## Seen in a running lab

In `services-nat`, once edge translates the office's source addresses to its public `203.0.113.2`
(the lab's first task, an SNAT rule), the conntrack row for a connection from pc1 to
web shows both tuples, with the translated address in the reply tuple (the row is one line,
wrapped here):

```play
zoom: next
say: >-
  In the services-nat lab, the first task is a source NAT rule: edge translates the office's source
  addresses to its public 203.0.113.2. Then pc1 fetches web's page with curl. The web server reports the
  address it saw, 203.0.113.2: the translation worked. On edge, conntrack -L lists the row for that
  connection, wrapped here onto two lines. It reads left to right: protocol tcp, number 6, and 119 seconds
  left on its timer. The TCP state is time-wait, because curl's short connection had already closed: the
  120-second time-wait timer, one second in. Then come the two tuples. The original tuple is the packet as
  pc1 sent it, from 192.168.1.10. The reply tuple is what edge expects back: from the web server to
  203.0.113.2, edge's public address, on the same port 34208. That difference between the tuples is the
  NAT. edge kept the source port, since nothing else was using it. And ASSURED shows traffic was seen in
  both directions.
mark: ["(none)", "pc1# curl -s -m 3 http://198.51.100.10:8000/", "you are 203.0.113.2 port 34208",
  ["edge# conntrack -L -p tcp", "tcp      6 119 TIME_WAIT"], "tcp      6 119", TIME_WAIT,
  ["src=192.168.1.10 dst=198.51.100.10 sport=34208 dport=8000", "src=198.51.100.10 dst=203.0.113.2 sport=8000 dport=34208"],
  "src=192.168.1.10 dst=198.51.100.10 sport=34208 dport=8000", "src=198.51.100.10 dst=203.0.113.2 sport=8000 dport=34208",
  [src=192.168.1.10, dst=203.0.113.2], [sport=34208, dport=34208], "[ASSURED]"]
```

```text
pc1# curl -s -m 3 http://198.51.100.10:8000/
you are 203.0.113.2 port 34208
edge# conntrack -L -p tcp
tcp      6 119 TIME_WAIT src=192.168.1.10 dst=198.51.100.10 sport=34208 dport=8000
         src=198.51.100.10 dst=203.0.113.2 sport=8000 dport=34208 [ASSURED] mark=0 use=1
conntrack v1.4.8 (conntrack-tools): 1 flow entries have been shown.
```

The web server reports the address it saw, `203.0.113.2`: the translation worked. The row reads left
to right: protocol `tcp` (number 6), 119 seconds left on its timer, and the TCP state `TIME_WAIT`,
because curl's short connection had already closed (the 120-second `TIME_WAIT` timer from the table
above, one second in).

Then come the two tuples. The original tuple is the packet as pc1 sent it,
from `192.168.1.10`. The reply tuple is what edge expects back: from the web server to `203.0.113.2`,
edge's public address, on the same port 34208. That difference between the tuples is the NAT. edge kept
the source port, since nothing else was using it. `[ASSURED]` shows traffic was seen in both
directions.

## Summary

- A plain router forgets each packet. NAT and stateful filtering both need a memory of
  conversations, and Linux keeps one for both, the conntrack table.
- Netfilter offers five hooks on a packet's path. Destination NAT belongs in prerouting, source NAT
  in postrouting, and filters on input or forward.
- Rules live in chains, and a chain's priority sets its turn on a hook. An accept ends only that
  chain, while a drop is final.
- Each row stores an original and a reply tuple. When the reply tuple isn't the original turned
  round, the difference is the translation.
- NAT rules run only for a conversation's first packet, so a changed rule doesn't affect
  connections that are already open.
- Filters ask conntrack for a packet's state. A lone ACK is new, not invalid, so accept established
  and related and drop the rest.
- Rows expire after silence, and UDP rows expire far sooner than established TCP rows.
- A full table drops new conversations while existing ones carry on, and a reply that returns
  through another firewall finds no row there.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Netfilter | The part of the Linux kernel that lets rules see packets | Five places to stop a packet |
| Hook | A fixed point on a packet's path where rules can run | Five places to stop a packet |
| Chain | A list of rules in a table, attached to one hook with a type and a priority | Tables, chains and priorities |
| Priority | A number that orders chains on the same hook; lower runs first | Tables, chains and priorities |
| Connection tracking (conntrack) | The kernel's one list of every conversation passing through | A router that remembers |
| Original and reply tuple | The first packet as it arrived, and what the answers should look like | A conversation, written twice |
| Assured | A row that has seen traffic both ways | A conversation, written twice |
| Established and related | Part of a row seen both ways; a new flow tied to an existing row | Each packet gets a state |
| Helper | A module that reads a connection's payload to expect a second one | Each packet gets a state |
| Port preservation | Keeping the inside port when it is free | NAT on top of the table |
| Asymmetric routing | The two directions of a conversation take different paths | What goes wrong |

## Check your understanding

1. You add a DNAT rule in a chain hooked to postrouting. Will it work? Why or why not?

   <details class="deeper"><summary>Answer</summary>

   No. By postrouting the routing decision has been made using the old destination, so the packet
   is already headed the wrong way. Linux won't even accept it: `nft` answers `Could not process
   rule: Operation not supported`. DNAT belongs in prerouting (or output, for the router's own packets).

   </details>

2. A conntrack row reads `src=10.1.1.5 dst=192.0.2.9 sport=5000 dport=53` then
   `src=192.0.2.9 dst=203.0.113.7 sport=53 dport=5000`. What does the router do with a UDP packet
   from `192.0.2.9:53` to `203.0.113.7:5000`?

   <details class="deeper"><summary>Answer</summary>

   It matches the reply tuple, so it's an answer to `10.1.1.5`'s Domain Name System (DNS) question.
   The router rewrites the destination to `10.1.1.5:5000` and forwards it. The packet is
   `established`.

   </details>

3. A firewall accepts `established,related` and drops everything else from outside. A web server
   outside sends a crafted packet with only ACK set to an inside host. What state is it, and what
   happens?

   <details class="deeper"><summary>Answer</summary>

   `new`: with the default `nf_conntrack_tcp_loose = 1`, a lone ACK starts a row. It isn't
   `established`, so the firewall drops it. A rule that dropped only `invalid` would have let it in.

   </details>

4. You fix a wrong SNAT rule, but a long download that started before the fix still leaves with the
   old address. Why, and what are your two options?

   <details class="deeper"><summary>Answer</summary>

   NAT rules run only for a connection's first packet; the download is translated from its existing
   row. Delete the row (`conntrack -D` with a filter) so the next packet starts a new one, or let the
   download finish.

   </details>

5. Why does a UDP-based phone behind NAT stop receiving calls after a quiet minute, while an idle
   SSH session survives the night?

   <details class="deeper"><summary>Answer</summary>

   UDP rows last 30 seconds one way, 120 seconds once both directions were seen, so a quiet phone
   loses its row and incoming packets find nothing. An established TCP row lasts five days by
   default.

   </details>

## Where you'll see this

- `services-nat`: source NAT, PAT and port preservation, static NAT, a port forward, and reading
  conntrack rows.
- `services-acls`: a stateless list against a stateful nftables filter, and the crafted ACK.
- `services-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.
- `tshoot-asymmetry-ecmp`: two firewalls, two paths.

## Reference

- Rusty Russell, ["Linux 2.4 Packet Filtering HOWTO"](https://www.netfilter.org/documentation/HOWTO/packet-filtering-HOWTO.txt), netfilter.org 2000: ipfwadm, ipchains and the mid-1999 rewrite for Linux 2.4, blocking only SYN packets to stop connections one way, ipchains' `-y` flag (§7, §10), the state match costing nothing extra because NAT needs connection tracking anyway (Why one table)
- Harald Welte, ["The netfilter framework in Linux 2.4"](https://koeln.ccc.de/archiv/congress/17c3-2000/netfilter-lk2000/presentation.html), Linux-Kongress 2000: masquerading and filtering as one part in ipchains, "way too complex"; connection tracking as a separate module, fundamental to NAT and used for stateful firewalling (Why one table)
- [netfilter.org, About the netfilter/iptables project](https://www.netfilter.org/about.html): founded by Rusty Russell to redesign ipchains and ipfwadm; Harald Welte on the core team (Why one table)
- Brittany Day, ["Linux Kernel 2.4 Firewalling Matures: netfilter"](https://linuxsecurity.com/features/linux-kernel-24-firewalling-matures-netfilter), LinuxSecurity 2001: before connection tracking, no alternative to poking holes for arbitrary ports (Why one table)
- [netfilter.org, nftables](https://www.netfilter.org/projects/nftables/index.html): replaces iptables, ip6tables, arptables and ebtables, the virtual machine, the `iptables-nft` compatibility layer, upstream since Linux 3.13 (tables, chains and priorities fold)
- [Linux nf_conntrack_tuple.h](https://github.com/torvalds/linux/blob/master/include/net/netfilter/nf_conntrack_tuple.h): the ICMP identifier in the source part, type and code in the destination part (The conntrack table)
- [Linux nft_nat.c](https://github.com/torvalds/linux/blob/master/net/netfilter/nft_nat.c): `dnat` is valid only in prerouting and output chains (Check your understanding)
- [Linux nf_conntrack_proto_tcp.c](https://github.com/torvalds/linux/blob/master/net/netfilter/nf_conntrack_proto_tcp.c): the TCP timeouts, the valid flag combinations and the checksum check (TCP, invalid fold)
- [RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.3): NAT UDP mapping timers and outbound refresh (TCP inside conntrack)
- [Linux nf_conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): timers, `nf_conntrack_max`, `nf_conntrack_tcp_loose`
- [conntrack(8)](https://manpages.debian.org/testing/conntrack/conntrack.8.en.html): listing, events and deleting rows
- [RFC 3022](https://www.rfc-editor.org/rfc/rfc3022.html) and [RFC 4787](https://www.rfc-editor.org/rfc/rfc4787.html): NAT, NAPT and port preservation
- [Linux commit 3bb398d925ec, "netfilter: nf_ct_helper: disable automatic helper assignment"](https://github.com/torvalds/linux/commit/3bb398d925ec73e42b778cf823c8f4aecae359ea): why helpers stopped being automatic (explicit rules are the secure way to assign them); the default changed between the [v4.6](https://github.com/torvalds/linux/blob/v4.6/net/netfilter/nf_conntrack_helper.c) and [v4.7](https://github.com/torvalds/linux/blob/v4.7/net/netfilter/nf_conntrack_helper.c) sources
- [Linux nf_conntrack_core.c](https://github.com/torvalds/linux/blob/master/net/netfilter/nf_conntrack_core.c): default table size from RAM, early drop over eight buckets
- [Linux nf_conntrack_proto_udp.c](https://github.com/torvalds/linux/blob/master/net/netfilter/nf_conntrack_proto_udp.c): the two-second rule before the UDP stream timer
- [Linux nf_nat_core.c](https://github.com/torvalds/linux/blob/master/net/netfilter/nf_nat_core.c): port classes and the random starting point of the port search
- [iptables(8)](https://man7.org/linux/man-pages/man8/iptables.8.html): the built-in tables filter, nat, mangle and raw (tables and chains)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): the five hooks, hook priority names, sets, the NAT statements `snat`, dnat and `masquerade`, `masquerade to` ranges, the `random` flag, and accept ending only the current base chain
- [Kernel Newbies, Linux 3.13](https://kernelnewbies.org/Linux_3.13): nftables merged (January 2014)
- [conntrack-tools user manual](https://conntrack-tools.netfilter.org/manual.html): `conntrackd` state sync over a dedicated link
