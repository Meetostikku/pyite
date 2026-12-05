# Filtering traffic: ACLs

## Before you start

Read `services-primer` for the ideas, and finish `routing-static`: you should be able to follow a
packet through two routers and back.

## Scenario

A small office has staff (`pc1`), a guest Wi-Fi network (`guest`) and a server room (`srv`). Today
every machine can reach every other one on any port: a visitor's laptop can try to log in to the
server, and a compromised server could reach into the staff network. You'll write the rules that
say who may talk to whom.

`r1` is the office router, a Linux router running FRR, where you'll write stateless Access Control
Lists (ACLs). `r2`, another FRR router in front of the server room, is where you'll add a stateful
filter. `srv`
listens on Transmission Control Protocol (TCP) ports 22, 80 and 443 and User Datagram Protocol
(UDP) port 53, like a real server.

| Node | Role | Interfaces |
|---|---|---|
| `pc1` | staff PC | eth1 `192.168.1.10/24`, gateway `.1` |
| `guest` | visitor's laptop | eth1 `192.168.3.10/24`, gateway `.1` |
| `r1` | office router (FRR + nftables) | eth1 `192.168.1.1/24` staff; eth3 `192.168.3.1/24` guest; eth2 `10.0.1.0/31` → r2 |
| `r2` | server-room router (FRR + nftables) | eth1 `10.0.1.1/31` → r1; eth2 `192.168.2.1/24` server room |
| `srv` | server | eth1 `192.168.2.10/24`; tcp 22, 80, 443 and udp 53 |

Static routes connect the three Local Area Networks (LANs). The **Tests** panel has one button for each probe the
workbook asks you to run.

## Concepts for this lab

Everything the tasks use is here. `services-reading-netfilter-conntrack` goes deeper into stateful
filtering, and into the Network Address Translation (NAT) the earlier lab used, and `services-primer` has the short version.

### What a filter can see

A router filtering traffic looks only at the headers of each packet, never at what the user meant.
The fields it can match on are:

| Field | Where it lives | Examples in this lab |
|---|---|---|
| source and destination address | Internet Protocol (IP) header | `192.168.3.0/24` (guests), `192.168.2.10` (srv) |
| protocol number | IP header | `6` TCP, `17` UDP, `1` Internet Control Message Protocol (ICMP) |
| source and destination port | TCP or UDP header | `80` web, `443` secure web, `22` Secure Shell (SSH), `53` Domain Name System (DNS) |
| TCP flags | TCP header | `SYN` (synchronise), `ACK` (acknowledgement), `RST` (reset) |
| ICMP type | ICMP header | `8` echo request (ping), `0` echo reply |

```figure
type: header
title: TCP header (RFC 9293 §3.1), the fields an ACL can match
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
  - {name: SYN, bits: 1, highlight: true, about: "Synchronise: opens a connection"}
  - {name: FIN, bits: 1, about: "Finish: the sender is done"}
  - {name: Window, bits: 16, about: "How many more bytes the receiver can take"}
  - {name: Checksum, bits: 16, about: "Over the header, data and a pseudo-header"}
  - {name: Urgent Pointer, short: Urgent Ptr, bits: 16, about: "Rarely used"}
  - {name: Options, bits: var, about: "Such as Maximum Segment Size, when Data Offset is over 5"}
```

The **destination port** says which service a packet is for, so "TCP to srv port 80" means "srv's
web server" and nothing else on that machine. The client's own source port is a random high number,
which is why filters on the way *out* match the destination port, and filters on replies match the
source port.

### How a TCP conversation looks on the wire

Every TCP connection opens with a **three-way handshake** and the flags tell you where in it a
packet is (Request for Comments, RFC, 9293 §3.5):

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
doesn't have answers with **RST** (reset), and a closed port answers a SYN with RST too. UDP has
no handshake and no flags at all: a DNS question and its answer are two unrelated-looking datagrams,
linked only by their addresses and ports.

### Entries, order and the default

An **ACL** is a numbered list of entries, each a match plus an action. The router walks the list in
order and stops at the **first** match. Two rules follow from that:

- A broad entry above a narrow one **shadows** it: the narrow one never runs.
- Something has to decide what happens when nothing matches. Most vendors end every list with an
  invisible **implicit deny**. The nftables chain you build here has the policy **accept** (so does
  SR Linux), so you write the final drop entry yourself.

An ACL does nothing until it's **applied** to an interface in one **direction**: **input** filters
packets as they arrive on that interface, **output** as they leave. A good habit is to filter as
close to the source as you can, on the input side, so unwanted packets are dropped before they use
any more of the network.

### Stateless versus stateful

A **stateless** filter judges each packet on its own headers. It can't know whether an incoming
packet is an answer to something you sent, so the classic trick is to accept TCP with ACK or RST
set, because a brand-new connection always starts with a bare SYN. The weakness: anyone can set a
flag, and UDP has none to check.

A **stateful** filter keeps the **connection tracking** table (conntrack) the NAT lab used. Every
packet is placed in a **state** relative to that table:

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

The four states are `new` (starts a row), `established` (belongs to a row that has seen traffic
both ways), `related` (a new flow tied to an existing one, such as an ICMP error about it) and
`invalid` (conntrack can't make sense of it). A stateful rule "accept `established` and `related`
from the server room, drop the rest" lets every answer in and nothing else, for TCP and UDP alike.
Part 3 shows each state on `r2`.

### Two ways to write rules here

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

A port tells the server which service a packet is for: 80 is web, 443 is secure web, 22 is Secure
Shell (SSH). So "TCP to `192.168.2.10` port 80" means "the web page on srv", and nothing else on
that machine.

What happens to a packet that matches no entry at all? On most routers it's dropped by an
invisible last rule, the **implicit deny**. An nftables list is different: when a packet runs off
the end of `guest-in`, it goes back to the chain that jumped there, and that chain's **policy**
decides. Here the policy is **accept** (SR Linux's ACLs default to accept too). So you write the
deny yourself, as the last entry. Entry 1000 above has an empty match, so it matches everything
that reaches it.

An ACL does nothing until it's **applied**: to one interface, in one direction. Traffic from the
guest network enters `r1` on eth3, so the list is applied to packets arriving on eth3
(`iifname eth3`), **input**.

**Predict:** you apply only entries 10 and 20, with no entry 1000. Does the visitor still reach SSH
on srv?

Try it: add the two accept entries and apply them, then run **guest tries web, SSH and ping to srv**
in **Tests**.

```bash on:r1
nft add table inet acl
nft add chain inet acl forward '{ type filter hook forward priority filter; policy accept; }'
nft add chain inet acl guest-in
nft add rule inet acl guest-in ip daddr 192.168.2.10 tcp dport 80 accept comment '"entry 10"'
nft add rule inet acl guest-in ip daddr 192.168.2.10 tcp dport 443 accept comment '"entry 20"'
nft add rule inet acl forward iifname eth3 jump guest-in
```

SSH and ping still work. Nothing in `guest-in` matched them, so they went back to `forward`, whose
policy let them through.

**Task 1.** Finish `guest-in` so that guests reach only srv's web pages (TCP 80 and 443): add entry
1000 with no match and the action `drop`.

```bash on:r1
nft add rule inet acl guest-in counter drop comment '"entry 1000"'
nft list chain inet acl guest-in
```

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
  doc: https://www.juniper.net/documentation/en_US/junos12.3/topics/example/firewall-filter-stateless-example-match-port-and-protocol.html
```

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

Run **guest tries web, SSH and ping to srv** again.

### What happened

The web page still loads; SSH and ping are now blocked. They fall past entries 10 and 20 and meet
entry 1000. On Cisco or Juniper gear you'd get the same result without entry 1000, because their
lists end in an implicit deny. Writing the deny out is good practice anywhere: the next engineer can
read what the list does.

### What if a broad rule sits on top?

Someone adds "guests may reach anything on TCP" as entry 5, meaning it for a different server.

**Predict:** with entry 5 in place, is SSH to srv blocked or open?

```bash on:r1
nft insert rule inet acl guest-in meta l4proto tcp accept comment '"entry 5"'
```

Run the guest test again: SSH is open. Entry 5 matches every TCP packet first, so entries 10 to
1000 never see them: entry 5 **shadows** them. That's the most common ACL mistake, and the reason
lists are numbered with gaps, so a specific rule can go above a broad one. (In nftables, `insert`
put it at the top; `nft insert rule … position <handle>` places a rule before a given one.)
Remove it. nftables deletes a rule by its **handle**, a number `nft -a list` shows at the end of
each line; this finds the handle of the rule commented "entry 5":

```bash on:r1
nft -a list chain inet acl guest-in
nft delete rule inet acl guest-in handle $(nft -a list chain inet acl guest-in | awk '/"entry 5"/ {print $NF}')
```

## Part 2 — Where to filter, and the return-traffic problem

### Close to the source

The guest list went on the interface where guest traffic **enters** `r1`, in the input direction.
Filtering at the first router a packet meets means a dropped packet costs nothing further along the
path. You could have applied the same entries to packets leaving on eth2 (`oifname eth2`, the *output*
direction), but then they'd also
filter staff traffic, and you'd have to list both LANs.

```mermaid
flowchart TD
  G["guest"] -->|"in on eth3:<br/>guest-in"| R1["r1"]
  R1 -->|"out on eth2"| R2["r2"]
  R2 --> S["srv"]
  S -->|"replies"| R2
  R2 -->|"in on eth2:<br/>from-servers"| R1
```

### Answers, not questions

The next rule protects the staff: the server room may **answer** staff, never **start** a
conversation with them. A compromised server shouldn't be able to reach into the office.

The trouble is that an ACL is **stateless**: it judges each packet alone, with no memory of what
came before. Every reply from srv also comes *from* the server room, so a list that drops
everything from srv breaks the staff's web browsing too.

The classic way out uses the TCP flags. The first packet of a TCP connection carries only the synchronise flag, SYN ("let's
talk"). Every later packet, in both directions, has the acknowledgement flag, ACK, set. So "accept TCP from the
server room only if ACK or the reset flag, RST, is set" lets replies in and keeps new connections out. Cisco calls it the `established`
keyword.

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

**Predict:** srv sends a single packet with ACK set to `pc1` port 22, out of nowhere. There's no
connection. What does r1's list do with it?

**Task 2.** On `r1`, create `from-servers` and apply it to packets arriving on eth2: accept TCP with ACK or RST
set, accept ping replies, drop everything else.

```bash on:r1
nft add chain inet acl from-servers
nft add rule inet acl from-servers 'tcp flags & (ack | rst) != 0 accept' comment '"entry 10"'
nft add rule inet acl from-servers icmp type echo-reply accept comment '"entry 20"'
nft add rule inet acl from-servers counter drop comment '"entry 1000"'
nft add rule inet acl forward iifname eth2 jump from-servers
nft list chain inet acl from-servers
```

```vendors
ios-xe:
  cmd: |
    ip access-list extended FROM-SERVERS
     permit tcp any any established
     permit icmp any any echo-reply
     deny ip any any
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-17/configuration_guide/sec/b_1717_sec_9500_cg/configuring_ipv4_acls.html
```

`tcp flags & (ack | rst) != 0` reads "ACK or RST, or both, is set". `nft list` prints it back in a
shorter form, `tcp flags rst,ack`, which means the same.

Check both directions: `pc1` still opens the page, and srv can't connect to pc1 (**srv tries to
connect to pc1** in **Tests**).

```bash on:pc1
curl -s -m 3 http://192.168.2.10/
```

```bash on:srv
timeout 3 bash -c "</dev/tcp/192.168.1.10/22" && echo connected || echo blocked
```

Now play the attacker. `fake-ack`, a short scapy script on srv (`cat $(which fake-ack)`), sends
one crafted TCP packet with only ACK set:

```bash on:srv
fake-ack 192.168.1.10 22
```

### What happened

The web page works, and srv's own connection attempt is blocked: its SYN has no ACK. But the
crafted ACK **got through**: `pc1` answered it with a reset (flags `R`), which proves it arrived. A
stateless list can only ask "does this packet *look* like a reply?", and anyone can set a flag.
Attackers use exactly this to map hosts behind such filters (an "ACK scan").

There's a second gap. UDP has no flags at all. Run **pc1 asks srv a UDP question** in **Tests**:
no answer comes back, because entry 1000 drops srv's UDP reply. To let it in, you'd have to accept
"UDP from source port 53", and anyone can pick that port too.

## Part 3 — Filtering with memory

### Stateful filtering

A **stateful** filter keeps a table of the connections it has seen leave, the same connection
tracking table the Network Address Translation (NAT) lab used (`services-nat`). A packet coming back is accepted only if it
belongs to a row. An ACK with no row is just noise, and it's dropped. UDP replies match their row
too, with no guessing about ports.

Linux sorts each packet into a **state** against that table:

| State | Meaning | Example |
|---|---|---|
| `new` | a packet that starts a row: the table has no connection for it yet | pc1's SYN to srv, and also the lone crafted ACK |
| `established` | part of a connection already seen both ways | srv's SYN+ACK and everything after |
| `related` | a new flow tied to an existing one | an Internet Control Message Protocol (ICMP) "port unreachable" about pc1's UDP packet |
| `invalid` | conntrack can't make sense of it | a TCP segment far outside the connection's window, a truncated header |

You might expect the lone ACK to be `invalid`. On Linux it's `new`: by default
(`nf_conntrack_tcp_loose = 1`) conntrack is willing to pick up a TCP connection it joined halfway,
for example after a reboot, so a stray ACK starts a fresh row instead of being rejected. That's
fine for this filter, because what matters is that it isn't `established`. A rule that only dropped
`invalid` would let it through.

On `r2`, the rule is: from the server room (`eth2`), forward only `established` or `related`
packets, and drop the rest.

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
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-security-flow-session.html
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

`r1`'s stateless list is still in place, so the UDP reply is still dropped there. On a real network
you'd keep the stateful filter and retire the guesswork: delete `from-servers` and UDP replies work.
Try it if you like, and run the UDP test again.

The trade-off is memory. A stateful filter must keep a row per connection, and an attacker who opens
millions of them can fill the table. That's why routers in the core use fast stateless lists, and
firewalls with big tables sit at the edges.

> **Think about it:** you have a stateful filter on `r2` and a stateless one on `r1`. If `r2` loses
> its connection table (a reboot), what happens to every open session through it?

## Implementation notes

- **Default action.** A packet that runs off the end of an nftables chain it jumped to returns to
  the base chain, whose `policy` decides; here it is `accept`. SR Linux ACLs also default to
  accept; Cisco and Juniper filters end with an implicit deny. Always write the final drop.
- **Traffic to the router.** A rule hooked at `forward` only sees packets *passing through* `r1`.
  Packets addressed to `r1` itself (a ping to `192.168.3.1`, a routing protocol, SSH to the
  router) go through the **input** hook instead, so `guest-in` never sees them. Protecting the
  router's own control plane is a separate chain at `hook input`, as SR Linux has a separate `cpm`
  filter and Cisco a control-plane policy.
- **Stateless on Linux.** Linux tracks connections whether or not you ask: nothing in `r1`'s rules
  consults that table, so they behave exactly like a stateless router ACL.
- **Counters.** `counter` on a rule counts the packets that matched it; `nft list` shows the
  numbers. A real router's ACL counters do the same in hardware.
- **Linux state.** `nf_conntrack_tcp_loose` is 1 by default on Linux: conntrack can pick up a
  connection mid-stream. A lone ACK with no matching connection is classed `new` (checked on this
  lab: a `ct state new` counter on `r2` counts the `fake-ack` packet, a `ct state invalid` counter
  doesn't), never `established`, which is why the drop works.
- **Traffic** is single connections, pings and one crafted packet.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check services-acls-frr
```

## Further consideration

1. An ACL with 3,000 entries is checked top to bottom. How do routers make that fast in hardware,
   and what does a "TCAM entry" (ternary content-addressable memory, the switch chip's match table)
   per rule suggest about the cost of each one? (nftables answers part of this in software with
   sets and maps: one lookup instead of a long list.)
2. You must allow active-mode File Transfer Protocol (FTP), where the server opens a second
   connection back to the client. Why is that hard for a stateless list, and how does `related`
   help?
3. Where would you apply each of today's filters if the office had ten routers and three server
   rooms? What changes when you filter at the destination instead of the source?
4. A stateful filter is a table an attacker can fill. How would you notice it filling, and what
   would you do about it?

## Reference

- [RFC 9293 §3.1 and §3.5](https://www.rfc-editor.org/rfc/rfc9293#section-3.1): TCP header flags and the three-way handshake (Parts 2 and 3)
- [RFC 3511](https://www.rfc-editor.org/rfc/rfc3511): firewall performance terms, connection-oriented and stateful inspection (Part 3)
- [nftables wiki: Simple rule management](https://wiki.nftables.org/wiki-nftables/index.php/Simple_rule_management): `add`, `insert`, handles and `delete` (Part 1)
- [nftables wiki: Configuring chains](https://wiki.nftables.org/wiki-nftables/index.php/Configuring_chains): base chains, hooks and the default policy (Parts 1 and 2)
- [nftables wiki: Matching connection tracking stateful metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation): `ct state` new, established, related, invalid (Part 3)
- [conntrack(8)](https://manpages.debian.org/testing/conntrack/conntrack.8.en.html): listing the connection table (Part 3)
- [RFC 9293 §3.1, §3.5](https://www.rfc-editor.org/rfc/rfc9293#section-3.5): the TCP header, flags and the three-way handshake (Concepts)
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792): ICMP echo request (type 8) and echo reply (type 0) (Concepts)
- [Linux nf_conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_tcp_loose` (Implementation notes)
- [Cisco IOS XE 17 IPv4 ACLs](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9500/software/release/17-17/configuration_guide/sec/b_1717_sec_9500_cg/configuring_ipv4_acls.html): the `established` keyword matches ACK or RST (Part 2)
