# Sharing addresses: NAT and PAT

## Before you start

Read `services-primer` for the ideas, and finish `routing-static`: you should be able to read a
routing table and follow a packet hop by hop.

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

A router that translates has to tell conversations apart, and it does it with five values from each
packet, the **5-tuple**: source Internet Protocol (IP) address, destination address, protocol
(Transmission Control Protocol, TCP, is `6`; User Datagram Protocol, UDP, is `17`),
source port and destination port. Two packets with the same 5-tuple belong to the same
conversation. A laptop opening a web page picks a random **ephemeral** source port, usually from
32768–60999 on Linux, and the server answers to that port.

```figure
type: header
title: IPv4 header (RFC 791), with fields rewritten by NAT highlighted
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
title: TCP header (RFC 9293), with fields rewritten by NAT highlighted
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
  - {name: Synchronize, short: SYN, bits: 1, about: "Synchronise sequence numbers"}
  - {name: Finish, short: FIN, bits: 1, about: "No more data from sender"}
  - {name: Window, bits: 16, about: "Receive buffer space available, in bytes"}
  - {name: Checksum, bits: 16, highlight: true, about: "Covers TCP header, payload and IP pseudo-header; recalculated after NAT"}
  - {name: Urgent Pointer, bits: 16, about: "Offset to urgent data when URG is set"}
```

When Network Address Translation (NAT) rewrites an address or a port, it also fixes the **checksums**. The IPv4 header checksum
covers the header, and the TCP and UDP checksums cover a "pseudo-header" that includes both
addresses, so changing an address changes both sums. The kernel recalculates them; you never see it,
but a box that forgot would produce packets every receiver throws away.

### Four kinds of translation

| Kind | Rewrites | Who starts the conversation | In this lab |
|---|---|---|---|
| Source NAT (SNAT) | the source address, as packets leave | inside | Task 1 |
| Port Address Translation (PAT), also Network Address and Port Translation (NAPT), Request for Comments (RFC) 3022 §2.2 | the source address, and the port when it must | inside | Task 1 |
| Destination NAT (DNAT) | the destination address, as packets arrive | outside | Task 2 |
| Static NAT | both, one address for one address, always | either side | Task 2 |
| Port forward | the destination address and port, for one port only | outside | Task 3 |

Every kind writes the reverse rewrite for the reply automatically; you only ever write the rule for
the direction the conversation starts in.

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
postrouting because only then does the router know which interface the packet leaves by, which is
what `oifname eth2` tests. In nftables you make a **table** (a named box for your rules), then
**chains** in it, each attached to one hook with a type (`nat`) and a **priority** (`dstnat`,
`srcnat`) that orders it against other chains on the same hook.

### The translation table: conntrack

The rules decide; **connection tracking** (conntrack) remembers. The first packet of a new
conversation is looked up, finds no row, and runs through the NAT chains. Whatever they decide is
written into a new conntrack row, and every later packet in either direction is translated from the
row, without reading the rules again.

Each row stores the conversation twice: the **original** tuple as the first packet looked, and the
**reply** tuple the router expects back. If the reply tuple doesn't simply mirror the original, a
translation is in place. A row from this lab, before and after Task 1:

```text
tcp 6 102 SYN_SENT src=192.168.1.10 dst=198.51.100.10 sport=36548 dport=8000 [UNREPLIED] src=198.51.100.10 dst=192.168.1.10 sport=8000 dport=36548 mark=0 use=1
tcp 6 111 TIME_WAIT src=192.168.1.10 dst=198.51.100.10 sport=40000 dport=8000 src=198.51.100.10 dst=203.0.113.2 sport=8000 dport=40000 [ASSURED] mark=0 use=1
```

| Field | Meaning |
|---|---|
| `tcp 6` | the protocol, by name and number |
| `102`, `111` | seconds until the row is deleted if nothing more is seen |
| `SYN_SENT`, `TIME_WAIT` | the TCP state conntrack has followed: the first saw only a synchronise (SYN) packet, the second a whole connection, now closed |
| first `src= dst= sport= dport=` | the original tuple |
| second `src= dst= sport= dport=` | the reply tuple: in the second row `dst=203.0.113.2`, so replies are translated back |
| `[UNREPLIED]` | nothing has come back yet. In the first row the reply tuple is the plain mirror, `dst=192.168.1.10`: no NAT, and no reply ever arrived |
| `[ASSURED]` | traffic was seen both ways; the kernel won't evict it early when the table fills |
| `mark=0 use=1` | a tag rules can set (unused here) and a reference count |

Rows age out on timers: on this kernel 30 seconds for UDP seen one way, 120 seconds once it has
seen both ways, and 432,000 seconds (five days) for an established TCP connection. A row that
expires while the conversation is still alive breaks it: the next packet from outside finds nothing.

### Why the outside can't get in

A PAT row only exists after someone inside sends the first packet. A connection that starts outside
reaches `edge` addressed to `edge`'s own public address, finds no row and no DNAT rule, and is
delivered to `edge` itself, which refuses it if nothing listens on that port. Opening a door means
writing a DNAT rule ahead of time: static NAT opens every port of one address, and a port forward
opens one port.

## Part 1 — Why private addresses need translating

### The problem

Internet Protocol (IP) version 4 has about four billion addresses, and there are far more devices
than that. Request for Comments (RFC) 1918 set aside three blocks, such as `192.168.0.0/16`, that
anyone may use inside their own network. The catch: because everyone uses them, no router on the
Internet carries routes to them. A packet from `192.168.1.10` can get *out*, but the reply has
nowhere to go.

See it for yourself first:

```bash on:pc1
curl -s -m 3 http://198.51.100.10:8000/; echo "exit code $?"
```

```on:isp
show ip route 192.168.1.10
```

`isp` has no route to the office LAN, and it never will: a real ISP drops those addresses at its
border. The request reached `web`; the reply died at `isp`.

### The fix: borrow the router's address

**Network Address Translation (NAT)** rewrites the private source address to a public one as each
packet leaves, and writes down what it did. **PAT**, also called Network Address and Port
Translation (NAPT) in RFC 3022 §2.2, also rewrites the source port when it must, so a whole office
can share one address. It's what every home router does.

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
  - {path: [pc1, sw1, edge], label: "from 192.168.1.10", color: "#e8590c", at: 0}
  - {path: [edge, isp, web], label: "from 203.0.113.2", color: "#e8590c", at: 1.6}
  - {path: [web, isp, edge], label: "to 203.0.113.2", color: "#c2255c", at: 3.6}
  - {path: [edge, sw1, pc1], label: "to 192.168.1.10", color: "#c2255c", at: 5.2}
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
  doc: https://www.juniper.net/documentation/us/en/software/junos/nat/nat.pdf
```

```show
title: The translated request on the outside link
text: "Live on edge eth2, the outside link. Run the curl below: every packet here carries 203.0.113.2, never 192.168.1.x."
live:
  link: edge:eth2
  filter: tcp port 8000
```

Now ask `web` again, from both PCs (or use **pc1 asks web** and **pc2 asks web** in **Tests**):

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

> **Think about it:** the rule names `eth2`, not an address on the far side. What would happen to
> traffic between two office PCs if the rule had no `oifname`?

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
the Transmission Control Protocol (TCP) connection, then the two views. In the reply view, `dst=203.0.113.2` is the translation:
replies to that address and port go back to `192.168.1.10:50526`. `[ASSURED]` means traffic was
seen both ways.

An important detail: the nftables NAT rules run only for the **first** packet of a connection.
Every later packet is translated from the row, without reading the rules again. That's why changing
a NAT rule doesn't affect connections that are already open.

```bash on:edge
conntrack -L -p tcp
```

```vendors
ios-xe:
  cmd: show ip nat translations
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-addressing/b-ip-addressing/m_iadnat-addr-consv-xe.html
junos:
  cmd: show security nat source summary
  doc: https://www.juniper.net/documentation/us/en/software/junos/nat/nat.pdf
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
server, which is how one address can serve a large office. RFC 4787 §4.2.1 forbids the shortcut
of giving both the same port ("port overloading"), because the router could no longer tell their
replies apart.

### Rows don't last forever

A row is deleted after a quiet period, so the table doesn't fill up. Linux forgets an idle User Datagram Protocol (UDP) row
after 30 seconds (120 once it has seen traffic both ways), and an established TCP row after five
days:

```bash on:edge
sysctl net.netfilter.nf_conntrack_udp_timeout net.netfilter.nf_conntrack_tcp_timeout_established
```

When a row expires, the next reply from outside finds nothing and is dropped. That's why chat apps
and Voice over IP (VoIP) phones behind NAT send small keepalives: to keep their row alive.

<details class="deeper"><summary>Going deeper: what the RFCs ask of a NAT</summary>

RFC 4787 (UDP) and RFC 5382 (TCP) are the "behavioural requirements" every NAT should meet so
applications can work through it. Two that matter here: a UDP mapping must last at least two
minutes (RFC 4787 REQ-5), and an established TCP mapping at least 2 hours and 4 minutes (RFC 5382
REQ-5). RFC 4787 also asks for **endpoint-independent mapping** (REQ-1): one inside address and
port keeps the same outside port whoever it talks to, which peer-to-peer apps rely on. Linux
doesn't promise that; it chooses per connection and only keeps the port when it can.

</details>

## Part 3 — Coming in from outside: static NAT

### What PAT can't do

A row is written only when someone inside starts a conversation. When a connection arrives from
the Internet first, there's no row, and `edge` has no idea which inside host it's for.

**Predict:** `web` connects to `203.0.113.2` port 80. Which machine answers?

```bash on:web
curl -s -m 3 http://203.0.113.2/; echo "exit code $?"
```

Nobody in the office: `edge` itself gets the packet, has nothing listening on port 80, and refuses
it (exit code 7). That's PAT's accidental security benefit: inside hosts can't be reached unless
someone opens a door. But a server *must* be reachable.

### A permanent row

**Static NAT** is a fixed one-to-one mapping: `203.0.113.20` always means `192.168.1.20`, in both
directions. It needs two rules, one for each direction:

| Direction | Hook | Rule |
|---|---|---|
| in: someone connects to `203.0.113.20` | prerouting, **before** routing | rewrite the destination to `192.168.1.20` (DNAT) |
| out: `srv` starts a connection | postrouting, after routing | rewrite the source to `203.0.113.20` (SNAT) |

Destination NAT (DNAT) has to happen before the routing decision, because it changes where the
packet goes.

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
  doc: https://www.juniper.net/documentation/us/en/software/junos/nat/nat.pdf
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

## Part 4 — Port forwarding, and what NAT breaks

### One address, many doors

Static NAT costs one public address per server, and public IPv4 addresses are scarce and sold by
the block. A **port forward** shares the PAT address instead: "connections to `203.0.113.2` port
8080 go to `pc1` port 80". The address and port pair is the door; everything else on
`203.0.113.2` stays closed. Home routers call it "port forwarding" or "virtual server".

```show
title: A port forward
text: "Simulated. Port 8080 on the public address leads to pc1's port 80; nothing else gets in."
simulate:
  - {path: [web, isp, edge], label: "to 203.0.113.2:8080", color: "#e8590c", at: 0}
  - {path: [edge, sw1, pc1], label: "to 192.168.1.10:80", color: "#e8590c", at: 1.6}
  - {path: [pc1, sw1, edge], label: "from 192.168.1.10:80", color: "#c2255c", at: 3.6}
  - {path: [edge, isp, web], label: "from 203.0.113.2:8080", color: "#c2255c", at: 5.2}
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

### What NAT breaks

NAT works by keeping state in the middle of the network, so anything that assumes the addresses
are real end to end is hurt:

- **Inbound connections** need a door opened by hand, as you just did. Peer-to-peer apps, games
  and phones work around it with tricks that punch through.
- **Protocols that write addresses inside the payload**, such as the File Transfer Protocol (FTP)
  and the Session Initiation Protocol (SIP) for phone calls, send an inside address the far end
  can't use. NAT devices carry an **Application Layer Gateway (ALG)** to rewrite those too.
- **Knowing who did what.** A complaint about `203.0.113.2` at 14:02 could be anyone in the office.
  Only the translation table knows, and its rows disappear.

That last one matters to real investigations. Mobile and broadband providers now put thousands of
customers behind one address with Carrier-Grade NAT (CGN). In 2017 Europol called on providers to
stop, saying investigations had stalled because an address and a time no longer identified one
user. RFC 6302 asks servers to log the **source port** and an exact time with every address, and NAT
operators log their translations. `conntrack` can print each new row as it's made:

```bash on:edge
timeout 20 conntrack -E -e NEW -o timestamp
```

Run a curl from `pc2` while it watches: one line per new translation, with the time. Point that at
a log server (`services-logging-snmp`) and keep the clocks right (`services-device-management`),
and the question "who was `203.0.113.2:51234` at 14:02?" has an answer.

> **Think about it:** IPv6 has enough addresses for every device. Which of the problems above go
> away without NAT, and what does the office lose?

## Implementation notes

- **FRR doesn't do NAT.** On an FRR router the Linux kernel forwards packets, so NAT is Linux's
  nftables and conntrack, as on most Linux-based firewalls and home routers. SR Linux 25.10 has no
  NAT in its models, which is why this lab uses FRR.
- **Docker's own NAT table.** `nft list ruleset` on `edge` also shows a table `ip nat` with
  `DOCKER_OUTPUT` chains: the container runtime uses it for its internal name server. Leave it
  alone and work in your own table, `ip edge`.
- **Rules run once per connection.** Only a connection's first packet reads the NAT chains; the
  rest are translated from the conntrack row. After you change a rule, old rows keep their old
  translation until they expire, or until you remove them with `conntrack -D`.
- **Port choice.** Linux keeps the inside source port if it's free on the outside address, and
  otherwise picks a random free one. Cisco's PAT also tries to keep the port. Neither
  promises RFC 4787's endpoint-independent mapping for every case.
- **Traffic** is a handful of `curl` requests.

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

- [RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918#section-3): the private address blocks, and why they aren't routed on the Internet (Part 1)
- [RFC 3022 §2](https://www.rfc-editor.org/rfc/rfc3022#section-2): traditional NAT, basic NAT and NAPT (Parts 1 and 3)
- [RFC 2663](https://www.rfc-editor.org/rfc/rfc2663): NAT terminology, static and dynamic mappings, ALGs (Parts 3 and 4)
- [RFC 4787 §4.1–4.3](https://www.rfc-editor.org/rfc/rfc4787#section-4.1): UDP mapping behaviour, port preservation, no port overloading, mapping timers (Part 2)
- [RFC 5382 §5](https://www.rfc-editor.org/rfc/rfc5382#section-5): TCP requirements, the established idle timeout (Part 2)
- [RFC 1071](https://www.rfc-editor.org/rfc/rfc1071) and [RFC 1624](https://www.rfc-editor.org/rfc/rfc1624): the Internet checksum, and updating it when a field changes (Concepts)
- [Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): prerouting, input, forward, output, postrouting (Concepts)
- [RFC 6302](https://www.rfc-editor.org/rfc/rfc6302): logging source ports and accurate times for servers behind NAT (Part 4)
- [nftables wiki: Performing Network Address Translation](https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_(NAT)): `snat`, `dnat`, hooks and priorities (Parts 1, 3, 4)
- [conntrack(8)](https://manpages.debian.org/testing/conntrack/conntrack.8.en.html): `-L`, `-E` and the filters (Parts 2 and 4)
- [Linux nf_conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): the UDP and TCP timeouts (Part 2)
- [The Register, 18 October 2017](https://www.theregister.com/2017/10/18/europol_cgnat/): Europol's call to end CGN (Part 4)
