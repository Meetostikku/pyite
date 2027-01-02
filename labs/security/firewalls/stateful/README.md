# Stateless rules and connection tracking

## Introduction

**What a firewall is and the problem it solves.** A firewall is a router that refuses to forward
some packets. The useful version of that sentence is a policy: *who may start a conversation with
whom, on which service*. "Staff may open web pages on the Internet" is a policy. "Anyone on the
Internet may reach pc1" is the thing it prevents. The hard part is the word *start*: once pc1 opens
a page, the web server's answers have to come back in, through the same firewall that blocks the
Internet from coming in. This lab is about how a firewall tells a reply from a packet that only looks like one.

**Where it came from.** Network firewalls grew out of routers. In the 1980s routers already
separated networks, so they were the natural place to filter the packets crossing them, and the
first paper on packet-filter firewalls came from engineers at Digital Equipment Corporation (DEC) in
1987. Filters that remember conversations came next: from 1989 to 1990, Dave Presotto, Janardan
Sharma and Kshitij Nigam at AT&T Bell Laboratories built what they called circuit-level gateways,
which keep track of the ports two addresses are using for their conversation
([Wikipedia: Firewall (computing)](https://en.wikipedia.org/wiki/Firewall_(computing)#History)).

Linux's version is netfilter. Rusty Russell posted its first design to the netdev mailing list on
July 20, 1998, released version 0.1 on January 29, 1999, and saw it merged into kernel 2.3.15 on
August 26, 1999. WatchGuard paid him to redesign the Linux firewall, and his v0.1 announcement
called it one framework for firewalling, Network Address Translation (NAT), masquerading and port
forwarding ([Welte, 2017](https://netdevconf.info/2.2/slides/welte-netfilterhistory-keynote.pdf)).
The same framework still provides both the filter and the NAT in this module.

nftables, the rule language used here, was first presented by Patrick McHardy at the Netfilter
Workshop 2008 and in the kernel since Linux 3.13, released on January 19, 2014
([Wikipedia: nftables](https://en.wikipedia.org/wiki/Nftables#History)).

**Where it's used today.** Microsoft's Windows Firewall is a host-based firewall included with the operating system and enabled by default on all Windows
editions, and by default it blocks incoming traffic unless it was solicited or matches a rule
([Microsoft: Windows Firewall](https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/)).
"Solicited" is the same idea as this lab's connection tracking: a reply is let in because the
conversation was started from inside.

**Where this lab fits.** This is the first hands-on lab of the Network security module, after the
`security-reading-threat-model` lesson, and the first of four in the firewall series. You replace a
stateless rule set with connection tracking. `security-firewalls-zones` turns it into a zone policy,
`security-firewalls-nat` publishes a server behind it, and `security-firewalls-logging` records what
it drops.

## Before you start

- `services-acls`: ordered permit and deny rules, and the first look at stateless versus stateful.
- `services-reading-netfilter-conntrack`: the five netfilter hooks (the points in the kernel where
  rules can judge a packet, [Netfilter hacking HOWTO §3](https://www.netfilter.org/documentation/HOWTO/netfilter-hacking-HOWTO-3.html))
  and the conntrack table.

You should also know how a Transmission Control Protocol (TCP) connection opens (a synchronize
packet or SYN, a SYN-ACK, then an acknowledgment or ACK; Request for Comments (RFC) [9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5)) and what a source port and a
destination port are.

## Scenario

A small company has one Linux router, `fw`, between three networks: the staff network (the
**inside** zone), a demilitarized zone (DMZ) with the public web server, and the Internet (the
**outside** zone). Staff can browse, and nobody outside should be able to start anything inside.
`fw` already filters, but with **stateless** rules that guess which packets are replies. Today you
show the guess is wrong, with one crafted packet from `inet`, and replace it with connection
tracking.

| Node | Zone | Interface | Address | Role |
|---|---|---|---|---|
| `pc1` | inside | eth1 | `192.168.1.10/24` | a staff PC, gateway `192.168.1.1` |
| `fw` | all three | eth1 / eth2 / eth3 | `192.168.1.1` / `192.168.2.1` / `203.0.113.1` | the firewall (FRRouting (FRR), nftables) |
| `web` | DMZ | eth1 | `192.168.2.10/24` | the public web server, on TCP ports 22, 80 and 443 |
| `inet` | outside | eth1 | `203.0.113.10/24` | "the Internet", where the attacker lives |

`inet` has no route to the private ranges, like any real Internet host. `fw` hides the inside
behind its own outside address. That is source Network Address Translation (NAT), in the form
called masquerade. `security-firewalls-nat`, the third lab in this series, takes NAT apart.

## Concepts for this lab

### Stateless: every packet judged alone

The first firewalls were routers that filtered packets. A second generation then learned to judge a
packet by the conversation it belongs to, not by its headers alone, and that is the idea this lab
builds. On Linux both kinds are written for **netfilter**, the packet-filtering framework in the
kernel, in the rule language **nftables**. The Introduction tells where each came from.

A **stateless** filter looks at one packet at a time and remembers nothing. To let replies in, it
needs a rule that recognizes a reply by its headers alone. The usual guess is the source port: a web
server answers *from* port 80 or 443, so "accept TCP from source port 80 or 443" lets the replies in.
That is fw's starting rule set:

```text
table inet fw {
	chain forward {
		type filter hook forward priority filter; policy drop;
		iifname "eth1" oifname "eth3" tcp dport { 80, 443 } accept
		iifname "eth3" oifname "eth1" tcp sport { 80, 443 } accept
		iifname "eth1" oifname "eth3" icmp type echo-request accept
		iifname "eth3" oifname "eth1" icmp type echo-reply accept
	}
}
```

Read it top to bottom. `table inet fw` holds rules for both Internet Protocol versions, IPv4 and
IPv6 (`inet`). The `forward` chain
hangs on the **forward hook**, so it sees every packet fw routes from one interface to another, but
not packets addressed to fw itself. `policy drop` is what happens to a packet no rule accepts.
`iifname` and `oifname` are the input and output interface. The second rule is the guess.

The source port is a number the sender writes. Anyone can write 80. A packet *from* the Internet with
source port 80 matches the second rule whether or not anyone inside asked for it.

<details class="deeper"><summary>Going deeper: where the forward chain sits among the netfilter hooks</summary>

Every packet fw handles passes up to five hooks in the kernel (see `services-reading-netfilter-conntrack`).
A routed packet visits three: **prerouting** as it arrives, **forward** after the routing
decision, and **postrouting** as it leaves. Packets for fw itself take **input** instead of forward,
and packets fw sends take **output**.

Within a hook, chains run in order of their priority number, lowest first. The named priorities
nftables accepts are fixed numbers:

| Name | Value | What usually runs there |
|---|---|---|
| `raw` | -300 | `notrack`, before conntrack looks at the packet |
| (conntrack) | -200 | the kernel looks the packet up and sets its `ct state` |
| `mangle` | -150 | marks and header changes |
| `dstnat` | -100 | destination NAT (port forwarding) |
| `filter` | 0 | this lab's chain |
| `security` | 50 | not used in this module |
| `srcnat` | 100 | source NAT, masquerade (postrouting) |

So by the time fw's `forward` chain at priority `filter` sees a packet, conntrack has already
classified it, and destination NAT has already rewritten it. Source NAT happens after filtering,
which is why rules on the forward chain still see pc1's real address `192.168.1.10`.
</details>

### Stateful: the firewall remembers conversations

**Connection tracking** (conntrack) is the Linux kernel's memory of every flow it has seen. The first
packet of a flow creates an entry with two directions: the **original** direction (what the first
packet looked like) and the **reply** direction (what an answer must look like). Each later packet
is looked up and given a state:

| State | Meaning | Example in this lab |
|---|---|---|
| `new` | the first packet of a flow, no entry yet | pc1's SYN packet to `inet` port 80 |
| `established` | the flow has been seen in both directions | `inet`'s SYN-ACK and every later packet |
| `related` | a new flow that belongs to an existing one | an Internet Control Message Protocol (ICMP) error about a tracked flow |
| `invalid` | fits no flow, or breaks the protocol's rules | a SYN-ACK that answers a SYN nobody sent |

A **stateful** rule set accepts `established,related` first, then decides only about `new` packets.
The firewall no longer guesses what a reply looks like: a packet is a reply because conntrack saw
the question.

The National Institute of Standards and Technology (NIST) firewall guide, Special Publication (SP)
800-41, gives an attack like this lab's as its example of what stateful inspection checks: an
attacker can write a header that claims the packet belongs to an established connection, and a
stateful firewall first checks that the connection is really in its state table
([NIST SP 800-41 Rev. 1 §2.1.2](https://csrc.nist.gov/pubs/sp/800/41/r1/final)).

That buys protection against a packet that only claims to belong to a connection. The cost is the
table itself. Every flow takes memory, and an entry has to be forgotten after a period of
inactivity, since a connection can go quiet without ever closing. That is why each state in the fold
below has a timer, and why a long-idle session can find its permission gone.

```mermaid
stateDiagram-v2
  direction LR
  [*] --> new: first packet
  new --> established: a packet seen in the reply direction
  established --> [*]: close (FIN) or reset (RST), then a timer
  new --> [*]: no reply before the timer
```

```show
title: A connection in the conntrack table
text: "How fw's table follows one web request. Run pc1 browses inet to watch the real handshake leave fw."
live: {link: "fw:eth3", filter: "HTTP"}
start:
  ports:
    fw:eth1: {text: "no entry", tone: muted}
simulate:
  - caption: pc1's SYN to inet port 80 is the first packet conntrack has seen for these addresses and ports, so its state is new, and an entry is created.
    ports: {fw:eth1: {text: "SYN_SENT · new", tone: info}}
    send:
      - {path: [pc1, fw, inet], label: "SYN :80", color: "#e8590c", pdu: {proto: TCP SYN, Source: 192.168.1.10, Destination: "203.0.113.10:80", Flags: S, conntrack: new}}
  - caption: inet's SYN-ACK matches the entry's expected reply direction. Its state is established, and the rule for established packets accepts it.
    ports: {fw:eth1: {text: "ESTABLISHED", tone: ok}}
    send:
      - {path: [inet, fw, pc1], label: "SYN-ACK", color: "#c2255c", pdu: {proto: TCP SYN-ACK, Source: "203.0.113.10:80", Destination: 192.168.1.10, Flags: SA, conntrack: established}}
  - caption: A SYN-ACK that matches no entry, from the attacker, has no conversation to belong to. A stateful rule set never accepts it as established.
    send:
      - {from: inet, to: fw, label: "SYN-ACK, no entry", color: "#c92a2a", drop: "no conversation"}
```

```show
title: One entry, event by event
text: "Step through what conntrack -E printed on fw while pc1 fetched inet's page: one entry, six events."
simplifies: "The six events of one real fetch, with the addresses and ports left out of the table (src 192.168.1.10:56726, dst 203.0.113.10:80, reply to fw's 203.0.113.1). The timer is the entry's seconds to live when each event was printed."
scene: {type: table, from: "security-firewalls-stateful, throwaway run: conntrack -E on fw during pc1 browses inet"}
tables:
  "conntrack -E -p tcp on fw":
    columns: [connection, event, "TCP state (conntrack's copy)", timer (s), flags, rules see (ct state)]
    rows:
      - ["pc1 → inet :80", "", "", "", "", ""]
simulate:
  - caption: "pc1's SYN is the first packet for these addresses and ports, so conntrack creates the entry: NEW, SYN_SENT, 120 seconds, and [UNREPLIED] because nothing has come back. Rules see this packet as ct state new."
    tables: {"conntrack -E -p tcp on fw": {set: [["pc1 → inet :80", NEW, SYN_SENT, "120", "[UNREPLIED]", new]]}}
    mark: {"conntrack -E -p tcp on fw": {"pc1 → inet :80": {event: info, rules see (ct state): info}}}
  - caption: "inet's SYN-ACK matches the reply direction: the entry becomes SYN_RECV with a 60-second timer, and the [UNREPLIED] mark goes. From here on, rules see the flow's packets as established."
    tables: {"conntrack -E -p tcp on fw": {set: [["pc1 → inet :80", UPDATE, SYN_RECV, "60", "", established]]}}
    mark: {"conntrack -E -p tcp on fw": {"pc1 → inet :80": {"TCP state (conntrack's copy)": info, rules see (ct state): ok}}}
  - caption: "pc1's final ACK completes the handshake: ESTABLISHED, a timer of 432,000 seconds (five days), and [ASSURED], so the entry is kept even if the table fills."
    tables: {"conntrack -E -p tcp on fw": {set: [["pc1 → inet :80", UPDATE, ESTABLISHED, "432000", "[ASSURED]", established]]}}
    mark: {"conntrack -E -p tcp on fw": {"pc1 → inet :80": {"TCP state (conntrack's copy)": ok, timer (s): ok}}}
  - caption: "The page is sent and one side closes: FIN_WAIT, back to 120 seconds."
    tables: {"conntrack -E -p tcp on fw": {set: [["pc1 → inet :80", UPDATE, FIN_WAIT, "120", "[ASSURED]", established]]}}
    mark: {"conntrack -E -p tcp on fw": {"pc1 → inet :80": {"TCP state (conntrack's copy)": warn}}}
  - caption: "The other side closes too: LAST_ACK, 30 seconds."
    tables: {"conntrack -E -p tcp on fw": {set: [["pc1 → inet :80", UPDATE, LAST_ACK, "30", "[ASSURED]", established]]}}
  - caption: "The last ACK: TIME_WAIT, 120 seconds, the state conntrack -L showed right after. When the timer runs out, the entry is gone, and so is the permission for this conversation's packets."
    tables: {"conntrack -E -p tcp on fw": {set: [["pc1 → inet :80", UPDATE, TIME_WAIT, "120", "[ASSURED]", established]]}}
    mark: {"conntrack -E -p tcp on fw": {"pc1 → inet :80": {"TCP state (conntrack's copy)": muted, timer (s): warn}}}
```

<details class="deeper"><summary>Going deeper: conntrack's TCP state machine, window checks and timers</summary>

For TCP, conntrack keeps its own copy of the connection's state, following the flags it sees in
both directions, and gives each state a timeout. The defaults (from the kernel's
`nf_conntrack_tcp_timeout_*` sysctls) are:

| conntrack state | Entered when | Default timeout |
|---|---|---|
| `SYN_SENT` | a SYN went out | 120 s |
| `SYN_RECV` | the SYN-ACK came back | 60 s |
| `ESTABLISHED` | the handshake's final ACK | 432,000 s (5 days) |
| `FIN_WAIT` | one side sent a Finish (FIN) | 120 s |
| `CLOSE_WAIT` | the FIN was acknowledged | 60 s |
| `LAST_ACK` | the second FIN | 30 s |
| `TIME_WAIT` | both FINs acknowledged | 120 s |
| `CLOSE` | a reset | 10 s |

The gap between an idle established Secure Shell (SSH) session (five days) and a half-open
handshake (a minute) means the entries that cost a sender the least to create expire the fastest.
The kernel documentation lists the values but doesn't say why they were chosen.

conntrack also checks TCP sequence numbers against the window each end advertised, and marks
out-of-window packets `invalid`. Setting `nf_conntrack_tcp_be_liberal=1` relaxes this so that only
out-of-window resets are marked invalid; it is off by default.

Other protocols are simpler: User Datagram Protocol (UDP) entries live 30 s, or 120 s once conntrack
has detected a stream (`nf_conntrack_udp_timeout_stream`), and ICMP entries 30 s.
</details>

### Reading a conntrack entry

`conntrack -L` lists the table. One line is one flow:

```text
tcp      6 110 TIME_WAIT src=192.168.1.10 dst=203.0.113.10 sport=36792 dport=80 src=203.0.113.10 dst=203.0.113.1 sport=80 dport=36792 [ASSURED] mark=0 use=1
```

Read it left to right:

- `tcp 6` is the protocol and its number.
- `110` is the seconds left before the entry is forgotten.
- `TIME_WAIT` is conntrack's own copy of the TCP state.
- The first `src= dst= sport= dport=` group is the original direction: pc1 to `inet` port 80.
- The second group is the reply direction. `inet` answers `203.0.113.1`, fw's outside address,
  because masquerade rewrote the source.
- `[ASSURED]` means traffic went both ways, so the entry is kept even when the table is full.

## Part 1 — A packet that walks through a guess

### The problem

The attacker on `inet` can't route to `192.168.1.10`, but fw can, and fw is on the same link. So the
attacker hands fw an Ethernet frame addressed to fw's own Media Access Control (MAC) address with an
Internet Protocol (IP) packet inside for pc1. fw routes whatever it is given. The only question is
whether the filter lets it through.

```show
title: A SYN dressed as a reply
text: "The second rule matches source port 80, so a SYN from the Internet gets in. Run Test your defense: Crafted SYN to pc1 to watch whether the real SYN reaches pc1, before and after your fix."
live: {link: "fw:eth1", filter: "tcp port 22", color: "#c92a2a"}
start:
  ports:
    fw:eth3: {text: "stateless", tone: warn}
simulate:
  - caption: inet sends one TCP SYN to pc1 port 22, from source port 80, inside a frame for fw's MAC address.
    send:
      - {from: inet, to: fw, label: "SYN sport 80 → pc1:22", color: "#c92a2a"}
  - caption: fw routes it out of eth1. The rule "eth3 to eth1, tcp sport 80" accepts it. No rule asks whether pc1 ever opened anything.
    send:
      - {from: fw, to: pc1, label: "SYN sport 80", color: "#c92a2a"}
  - caption: pc1's SSH server answers with a SYN-ACK. It leaves through the "eth1 to eth3, tcp dport 80" rule, back to the attacker.
    send:
      - {path: [pc1, fw, inet], label: "SYN-ACK", color: "#c2255c"}
```

**Predict.** pc1 runs a Secure Shell (SSH) server on TCP port 22. Will the crafted SYN get an
answer? What would the answer prove?

Run **Test your defense: Crafted SYN to pc1** in **Tests**. It's red because it sends from inet, the
outside, as an attacker would. It uses a fresh sequence number each time and reports only pc1's
answer to that SYN, so what you read is what fw let through just now.

```text
REACHED pc1: it answered with flags SA
```

`SA` is SYN-ACK: pc1's SSH server said "yes, let's talk" to the Internet. An attacker who can get a
SYN-ACK back can map every open port inside. With a full connection, they reach the service itself.

Run it again within a minute and it prints `flags A` instead. pc1 still holds the half-open
connection from the first SYN. So it answers the new SYN, which has a different sequence number,
with a bare ACK for the old one. That is still pc1 answering through the firewall.

Now look at fw's table:

```bash on:fw
conntrack -L -p tcp
```

```vendors
junos:
  cmd: show security flow session
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.1x47/topics/reference/command-summary/show-security-flow-session.html
ios-xe:
  cmd: show policy-map type inspect zone-pair session
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/sec-vpn/b-security-vpn/m_sec-zone-pol-fw-xe.html
```

```text
tcp      6 51 SYN_RECV src=203.0.113.10 dst=192.168.1.10 sport=80 dport=22 src=192.168.1.10 dst=203.0.113.10 sport=22 dport=80 mark=0 use=1
```

conntrack tracked the flow all along: original direction from `inet`, reply from pc1. The stateless
rules simply never asked it.

### Stateful rules

**Task 1.** Replace fw's forward chain with a stateful one: accept `established,related` first,
then only the new flows staff start (web and ping toward the Internet). Load it as one file: `nft -f`
applies the whole file or nothing, so the firewall is never half-configured. Then forget the
connections `inet` opened toward pc1, because a new rule set doesn't touch entries conntrack already
has:

```bash on:fw
nft -f - <<'NFT'
table inet fw
delete table inet fw
table inet fw {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state established,related accept
    iifname "eth1" oifname "eth3" tcp dport { 80, 443 } accept
    iifname "eth1" oifname "eth3" icmp type echo-request accept
  }
}
NFT
conntrack -D -s 203.0.113.10 -d 192.168.1.10
nft list chain inet fw forward
```

```vendors
ios-xe:
  cmd: |
    zone security inside
    zone security outside
    class-map type inspect match-any web-out
     match protocol http
     match protocol icmp
    policy-map type inspect web-out
     class type inspect web-out
      inspect
    zone-pair security in-out source inside destination outside
     service-policy type inspect web-out
    # each interface joins its zone with zone-member security inside (or outside)
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/sec-vpn/b-security-vpn/m_sec-zone-pol-fw-xe.html
```

The first two lines (`table inet fw`, then `delete table inet fw`) make the file safe to load twice:
the table exists, so the delete always works, and the new table replaces it in one step.

Run **pc1 browses inet**, then **Test your defense: Crafted SYN to pc1** again.

### What happened

pc1 still browses: its SYN is `new` and matches the dport rule, and `inet`'s answers are
`established` because conntrack saw pc1's SYN first. The crafted SYN is `new` too, but from eth3 to
eth1 no rule accepts a new flow, so the policy drops it:

```text
BLOCKED: no answer
```

If you ran the attack less than about a minute ago, pc1 is still retransmitting its SYN-ACK to that
first SYN. `net.ipv4.tcp_synack_retries` is 5: it retries after about 1, 3, 7, 15 and 31 seconds.

A capture on fw's eth3 shows those SYN-ACKs still leaving. After `conntrack -D` they belong to no
flow, so they are `invalid`. But the rule
`iifname "eth1" oifname "eth3" tcp dport { 80, 443 }
accept` doesn't ask about state. It only checks
the destination port, which is 80. Part 2 closes that gap. The test ignores these SYN-ACKs because
their acknowledgment number doesn't match its new SYN.

The firewall now asks "did someone inside start this?" instead of "does this look like a reply?".
The answer comes from the kernel's own record, which the attacker can't write.

### What if you skip the conntrack -D?

If you ran the attack before Task 1, its entry (`SYN_RECV`, 60 seconds) still exists. A repeat of the
same packet then matches it, already seen in both directions, so it is `established` and gets in.
That's why changing a firewall's policy is often followed by flushing the affected entries: rules
judge new flows, the table remembers old ones.

```quiz
question: "Under the stateless rules, why did the crafted SYN with source port 80 reach pc1?"
choices:
  - text: "The rule for eth3 to eth1 accepts any TCP packet with source port 80, and the sender chose that port"
    correct: true
    why: "A stateless rule only sees the headers, and the source port is a number the sender writes."
  - text: "conntrack marked it established, so it was accepted"
    why: "The stateless rules never asked conntrack; the entry it made was a brand-new flow, not an established one."
  - text: "Masquerade translated it into a reply"
    why: "Masquerade only rewrites the source address of flows leaving on eth3; it doesn't admit anything."
```

```quiz
question: "After Task 1, why do inet's web answers to pc1 still get in?"
choices:
  - text: "conntrack saw pc1's SYN first, so every packet of the answer is established"
    correct: true
    why: "The first rule accepts established packets; the answer belongs to a flow pc1 started."
  - text: "They come from source port 80"
    why: "There is no longer any rule that matches a source port."
  - text: "The policy accepts replies by default"
    why: "The forward policy is drop; it accepts nothing on its own."
```

## Part 2 — Packets that fit no conversation

### The problem

Some packets are neither new nor part of anything: a SYN-ACK nobody asked for, a reset for a
connection that never existed. Attackers send them to probe how a firewall reacts, and broken
devices send them by mistake. conntrack calls them `invalid`. A stateful rule set should drop them
before anything else, and count them, because a rising count is worth knowing about.

```show
title: An answer to a question nobody asked
text: "conntrack has no SYN for this SYN-ACK, so it is invalid and the first rule drops it. Run Test your defense: Crafted SYN-ACK to pc1 to watch the real SYN-ACK arrive at fw."
live: {link: "fw:eth3", filter: "TCP", match: "SYN, ACK", color: "#c92a2a"}
start:
  ports:
    fw:eth3: {text: "stateful", tone: ok}
simulate:
  - caption: inet sends a SYN-ACK to pc1 port 40000. pc1 never sent a SYN, so fw has no entry for it.
    send:
      - {from: inet, to: fw, label: "SYN-ACK, no SYN", color: "#c92a2a", drop: "ct state invalid"}
  - caption: The first rule matches ct state invalid, adds one to its counter and drops the packet. pc1 never sees it.
    ports: {fw:eth3: {text: "invalid: 1", tone: warn}}
```

How conntrack decides: a TCP flow may only *start* with a SYN. That is the three-way handshake of
Request for Comments (RFC) 9293, section 3.5. A SYN-ACK as the first packet of a flow breaks that
rule, so it is `invalid`, not `new`.

```mermaid
sequenceDiagram
  participant I as inet
  participant F as fw (conntrack)
  participant P as pc1
  I->>F: SYN-ACK to pc1:40000
  Note over F: no entry, and a flow can't start with SYN-ACK
  F--xP: invalid: dropped and counted
```

**Predict.** With Task 1's rules and no invalid rule, would the SYN-ACK reach pc1? Which rule would
deal with it?

**Task 2.** Put `ct state invalid counter drop` first in the forward chain:

```bash on:fw
nft -f - <<'NFT'
table inet fw
delete table inet fw
table inet fw {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ct state invalid counter drop
    ct state established,related accept
    iifname "eth1" oifname "eth3" tcp dport { 80, 443 } accept
    iifname "eth1" oifname "eth3" icmp type echo-request accept
  }
}
NFT
```

Run **Test your defense: Crafted SYN-ACK to pc1**, then read the counter:

```bash on:fw
nft list chain inet fw forward
```

```text
table inet fw {
	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state invalid counter packets 1 bytes 40 drop
		ct state established,related accept
		iifname "eth1" oifname "eth3" tcp dport { 80, 443 } accept
		iifname "eth1" oifname "eth3" icmp type echo-request accept
	}
}
```

### What happened

Without the rule, the packet was dropped anyway: by the policy, after being compared with every
rule. So the answer to the Predict is "the policy, silently". With the rule, the packet stops at the
first rule, and the counter records that someone sent it. `packets 1 bytes 40` is one 40-byte
packet: a 20-byte IP header and a 20-byte TCP header.

If you do Task 2 within a minute of Part 1's crafted SYN, the counter can show more. pc1 keeps
retransmitting its SYN-ACK to that SYN for a while (`net.ipv4.tcp_synack_retries`). Since
`conntrack -D` removed the flow, each retransmission is invalid too. Putting `invalid` first also
means later rules never see packets conntrack can't explain.

<details class="deeper"><summary>Going deeper: lone ACKs and nf_conntrack_tcp_loose</summary>

A lone ACK (not a SYN-ACK) is *not* invalid on Linux by default. The sysctl
`net.netfilter.nf_conntrack_tcp_loose` is `1`, so conntrack picks up a flow from the middle, as if
it had missed the handshake (useful after a firewall restart). That ACK is `new`, not `established`,
so the rule set above still drops it by policy. Setting the sysctl to `0` makes such packets invalid.

</details>

```quiz
question: "Why is a SYN-ACK that answers no SYN marked invalid rather than new?"
choices:
  - text: "A TCP flow can only start with a SYN, so a SYN-ACK can't be the first packet of a flow"
    correct: true
    why: "conntrack follows the TCP handshake; a flow that starts with SYN-ACK breaks it."
  - text: "Because it arrived on the outside interface"
    why: "A packet's conntrack state doesn't depend on which interface it arrived on."
  - text: "Because nothing listens on port 40000"
    why: "conntrack doesn't know which ports are open on pc1; it judges only the packets it sees."
```

<details class="deeper"><summary>Going deeper: the conntrack table under load</summary>

The table is a hash table in kernel memory. `nf_conntrack_buckets` sets the number of hash buckets.
Unless it is set when the module loads, the kernel works it out in `nf_conntrack_init_start()`:

- It divides the memory in bytes by 16384, then by the size of one bucket pointer (8 bytes on a
  64-bit machine). The kernel's sysctl documentation leaves out the pointer size.
- It uses 65536 on a machine with more than 1 gigabyte (GB), and 262144 with more than 4 GB.
- It never goes below 1024.

`net.netfilter.nf_conntrack_max` caps the number of entries and defaults to the bucket count. The
lab's virtual machine shows 262144 for both. Both scale with memory, so two firewalls with
different memory have different limits.

When the table is full, new flows can't get an entry and are dropped, with the kernel's "table full"
log line (Security lens). That's why a flood of spoofed SYNs is dangerous to a stateful firewall
even when the server behind it is fine: every SYN that passes the rules asks for an entry.

Three tools help:

- **Shorter timeouts** for states attackers can create cheaply (`SYN_SENT`, `SYN_RECV`, UDP).
- **`synproxy`**: netfilter completes the TCP three-way handshake itself, on behalf of the server
  behind it; the server must use the same maximum segment size and window-scale options.
- **`notrack`** for traffic that needs no state, such as a busy authoritative Domain Name System (DNS)
  server. It must run before the conntrack lookup, at `raw` priority (−300), in prerouting or output.

`conntrack -S` prints the table's statistics per processor, including its drop counters, so pressure shows
before users notice.
</details>

## Summary

- A firewall policy says who may start a conversation with whom, on which service. The answers must
  come back through the same firewall.
- A stateless filter judges each packet alone, so it has to guess which packets are replies. The
  usual guess, the source port, is a number the sender writes.
- You sent one crafted SYN from source port 80 and got an answer from pc1's SSH server, through a
  firewall meant to stop it.
- Connection tracking remembers each flow in both directions. A stateful rule set accepts
  established and related packets first, then decides only about new ones.
- A rule set judges new flows, and the table remembers old ones. That is why a policy change is often
  followed by deleting the affected entries.
- A SYN-ACK that answers no SYN fits no flow, so conntrack calls it invalid. A drop rule placed first
  stops such packets and counts them.
- The protection costs memory: every flow takes an entry with a timer, and a full table drops new
  flows.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Stateless filter | judges one packet at a time by its headers and remembers nothing | Stateless: every packet judged alone |
| Stateful filter | accepts packets of flows it has already recorded, then decides about new ones | Stateful: the firewall remembers conversations |
| Netfilter, nftables | the packet-filtering framework in the Linux kernel, and the language its rules are written in | Stateless: every packet judged alone |
| Forward hook | the point where the kernel judges packets routed through fw, not packets addressed to fw | Stateless: every packet judged alone |
| Policy | what a chain does with a packet that no rule accepts | Stateless: every packet judged alone |
| Connection tracking (conntrack) | the kernel's memory of every flow it has seen | Stateful: the firewall remembers conversations |
| Original and reply direction | what the first packet looked like, and what an answer must look like | Stateful: the firewall remembers conversations |
| New, established, related, invalid | first packet of a flow; seen both ways; belongs to an existing flow; fits no flow | Stateful: the firewall remembers conversations |
| Assured | a flow with traffic both ways, kept even when the table is full | Reading a conntrack entry |
| Masquerade | source NAT that hides the inside behind the firewall's own outside address | Scenario |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-firewalls-stateful
```

## Security lens

- An attacker who can reach a stateless filter can map ports behind it by choosing a "reply"
  source port, as you did with one SYN.
- A stateful firewall is only as good as its table: a full table (`net.netfilter.nf_conntrack_max`)
  drops new flows, which is a denial of service. Notice it with `conntrack -C` (the count) and the
  kernel's "table full" log.
- Stop scans and invalid packets early and count them; `security-firewalls-logging`, the fourth lab
  in this series, logs them.

## Further consideration

1. conntrack keeps an `established` TCP entry for 5 days (`nf_conntrack_tcp_timeout_established`).
   What does that cost on a firewall with a million clients, and what would you lower?
2. Two firewalls share the load and a flow's packets go through both. What breaks, and how do
   `conntrackd` or a symmetric design fix it?

## Reference

- [nftables wiki: Matching connection tracking stateful metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation): `ct state` (Parts 1–2)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): tables, chains, `policy`, `nft -f` atomic loading (Task 1); named priorities and their values, `synproxy`, `notrack` (folds)
- [conntrack(8)](https://manpages.debian.org/stable/conntrack/conntrack.8.en.html): `-L` and `-D` (Part 1)
- [Linux kernel: nf_conntrack sysctl](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_tcp_loose`, timeouts, `nf_conntrack_max` (Part 2, Security lens)
- [netfilter hooks and priorities, nftables wiki](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): hook order and named priorities (Concepts fold)
- [Linux net/netfilter/nf_conntrack_core.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/netfilter/nf_conntrack_core.c): `nf_conntrack_init_start()`, default bucket count and `nf_conntrack_max` (conntrack fold)
- [Linux kernel: IP sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_synack_retries`, default 5 (Part 1)
- [RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5): the three-way handshake (Before you start, Part 2)
- [Netfilter hacking HOWTO §3](https://www.netfilter.org/documentation/HOWTO/netfilter-hacking-HOWTO-3.html): netfilter as a series of hooks at points in the protocol stack (Before you start)
- [Wikipedia: Firewall (computing)](https://en.wikipedia.org/wiki/Firewall_(computing)), History and Connection tracking sections: routers as the first filters, DEC's 1987 packet-filter paper, the AT&T Bell Laboratories circuit-level gateways of 1989–1990 (Introduction)
- Harald Welte, "netfilter archeology: 18 years from 2.3 to 4.x", Netdev 2.2, 2017 ([slides](https://netdevconf.info/2.2/slides/welte-netfilterhistory-keynote.pdf)): netfilter's timeline, WatchGuard, the v0.1 announcement (Introduction)
- [Wikipedia: nftables](https://en.wikipedia.org/wiki/Nftables), History: Netfilter Workshop 2008, Linux 3.13 released 19 January 2014 (Introduction)
- [Microsoft: Windows Firewall](https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/): a host-based firewall included with the operating system and enabled by default on all Windows editions; blocks incoming traffic unless solicited or matching a rule (Introduction)
- [NIST SP 800-41 Rev. 1, Guidelines on Firewalls and Firewall Policy (September 2009), §2.1.2](https://csrc.nist.gov/pubs/sp/800/41/r1/final): stateful inspection, its state table and timeout, and the forged "established" packet as an example (Concepts)
