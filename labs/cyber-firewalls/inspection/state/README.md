# Conntrack beyond states: windows, limits and helpers

## Before you start

- `security-firewalls-stateful`: `ct state` (new, established, related, invalid) and reading a conntrack entry.
- `services-reading-netfilter-conntrack`: the netfilter hooks, chain priorities and the conntrack table.
- `firewall-reading-inspection`: the reading behind this series.

## Scenario

fw1 is the inside firewall of a small company. It already does what `security-firewalls` ended
with: stateful, default deny, one rule per allowed service. Today you look at what conntrack really
checks under "established", let fw1 drop what it can't place, cap how many connections one guest
machine may hold, and make passive File Transfer Protocol (FTP) work without opening thousands of
ports.

The demilitarized zone (DMZ) is fw1's eth2 and eth4, where the public servers live; the guest
local area network (LAN) and the staff LAN are both "inside".

| Node | Zone at fw1 | Interface | Address | Role |
|---|---|---|---|---|
| `client` | inside | eth1 | `192.168.10.10/24` | a staff PC; keeps a status feed open to web on Transmission Control Protocol (TCP) port 9000 |
| `attacker` | inside (guest LAN) | eth1 | `192.168.11.10/24` | a guest machine someone has taken over |
| `ra` | — | eth1 / eth2 / eth3 / eth4 | `.1` on both LANs, `10.0.1.0/31`, `10.0.3.0/31` | the users' router (FRRouting, FRR) |
| `fw1` | all | eth1 / eth2 / eth4 / eth3 | `10.0.1.1/31`, `192.168.20.1`, `192.168.21.1`, `10.0.2.0/31` | the firewall: nftables and conntrack on Linux |
| `web` | DMZ | eth1 | `192.168.20.10/24` | web server: Hypertext Transfer Protocol (HTTP) on 80, HTTP Secure (HTTPS) on 443, the feed on 9000 |
| `ftp1` | DMZ | eth1 | `192.168.21.10/24` | file server: FTP and Trivial File Transfer Protocol (TFTP) |
| `rb`, `br1`, `srv1` | servers | — | `192.168.30.0/24` | the servers side; used from the next lab on |

`ra` routes both user LANs to fw1's eth1, so
the guest LAN is "inside" too: fw1 can't tell a guest from staff except by address.

## Concepts for this lab

### What "established" hides

`ct state established` sounds like one fact. Behind it, for every TCP connection, conntrack keeps
a copy of the connection's state machine and, for each direction, the highest sequence number sent,
the highest acknowledged and the largest window advertised. Every segment is checked against those
numbers before it is called established (the tracking follows Rooij's "Real stateful TCP packet
filtering", referenced in the kernel source). You can watch the table change as it happens:

```bash on:fw1
conntrack -L | grep 40100
```

```text
tcp      6 431998 ESTABLISHED src=192.168.10.10 dst=192.168.20.10 sport=40100 dport=9000 src=192.168.20.10 dst=192.168.10.10 sport=9000 dport=40100 [ASSURED] mark=0 use=1
```

That is client's status feed: protocol 6, 431,998 seconds left of the 432,000-second (5-day)
`nf_conntrack_tcp_timeout_established`, the original direction, the reply direction, and
`[ASSURED]` (traffic seen both ways, so the entry survives a full table). `conntrack -E` prints
the same table as a stream of events: `[NEW]`, `[UPDATE]` as the state moves, `[DESTROY]` when
the timer ends.

### Timers and the table's size

Each conntrack state has its own timer (kernel `nf_conntrack-sysctl` documentation):

| State | Timer | Why that long |
|---|---|---|
| `SYN_SENT` | 120 s | a synchronize (SYN) segment nobody answered costs memory and proves nothing |
| `SYN_RECV` | 60 s | half-open: the cheapest state for an attacker to create |
| `ESTABLISHED` | 432,000 s | an idle Secure Shell (SSH) session must not die over lunch |
| `TIME_WAIT` | 120 s | late segments of a closed connection still match |
| User Datagram Protocol (UDP) | 30 s, 120 s once a stream is seen | no handshake to follow |

The table has a ceiling, `nf_conntrack_max` (262,144 in the virtual machine (VM) that runs the labs, shared by every lab, and read-only
inside a container). When it is full, new flows are dropped. So whoever can create entries fastest
can stop the firewall: the reason for the per-source limit in Part 2 and the SYN proxy later.

```show
title: An idle entry runs out of time
text: Simulated. conntrack forgets what it doesn't see; the endpoints don't know it forgot.
start:
  ports:
    fw1:eth1: {text: "ESTABLISHED 432000", tone: ok}
simulate:
  - caption: client's session is busy. Each segment fw1 forwards resets the entry's timer to 432,000 seconds.
    send:
      - {path: [client, ra, fw1, web], label: "data", color: "#e8590c"}
  - caption: The user goes home. Nothing crosses fw1, and the timer counts down.
    ports: {fw1:eth1: {text: "idle · counting", tone: warn}}
  - caption: Five days later the timer reaches zero and conntrack destroys the entry. client and web still think the connection is open.
    ports: {fw1:eth1: {text: "no entry", tone: muted}}
  - caption: client sends again. With nf_conntrack_tcp_loose at its default (1), fw1 picks the flow up as new and the policy decides again; with it set to 0, the segment is invalid and dropped.
    send:
      - {path: [client, ra, fw1], label: "data, no entry", color: "#c92a2a", drop: "not tracked"}
```

## Part 1 — Segments that don't fit the window

### The problem

An attacker who knows a session's addresses and ports, but can't see its packets, can still inject
segments: a reset (RST) to kill the session, or data to corrupt it. What the attacker can't know is
the 32-bit sequence number. A firewall that checks sequence numbers turns a blind injection into a
guessing game it almost always wins.

### How conntrack decides

For each segment, `tcp_in_window()` in `nf_conntrack_proto_tcp.c` (Linux 6.8) asks where its
sequence and acknowledgment numbers fall:

| The segment is | conntrack says | What happens |
|---|---|---|
| inside the window | accept | state updated |
| ahead of the window ("SEQ is over upper bound") | `invalid` | your rule decides; usually dropped |
| behind it, like an old retransmission ("SEQ is under lower bound") | ignore | passes, state untouched; the receiver discards it |
| a RST that doesn't match | `invalid` | always checked, even in liberal mode |

`nf_conntrack_tcp_be_liberal=1` turns the window check off for everything but resets. Its own
documentation: "we mark only out of window RST segments as INVALID".

```show
title: Blind segments into client's session
text: "Run ‘Test your defense: blind segments into the status feed’ from Tests while this card is live."
live:
  link: ra:eth3
  filter: tcp port 9000
```

The starting rule set accepts `established,related`, then services by port. An `invalid` segment
for port 9000 matches the port rule and is accepted: rules without `ct state new` take whatever
conntrack couldn't place.

**Predict.** The attack sends 8 data segments and 8 resets, sequence numbers spread across the whole
32-bit range. How many does fw1 let through today?

Run **Test your defense: blind segments into the status feed** from **Tests**, and watch web:

```bash on:web
timeout 20 tcpdump -lni eth1 'tcp dst port 9000 and src host 192.168.10.10 and (tcp[tcpflags] & tcp-rst != 0 or tcp[20:4] = 0x41545441)'
```

The filter keeps only resets and segments whose data starts with `ATTA` (hex 41 54 54 41), the
attacker's payload, so client's own feed doesn't show. Every one of the 16 reaches web. web's TCP throws them away itself, which is why the feed survives,
but fw1 did nothing.

**Task 1.** Drop and count invalid packets in a chain of their own, ahead of the policy (priority
`filter - 10` runs before `filter`). A drop in any base chain is final, so this one rule covers
every zone:

```bash on:fw1
cat > /etc/fw1/sanity.nft <<'NFT'
table inet fw1_sanity
delete table inet fw1_sanity
table inet fw1_sanity {
  chain forward {
    type filter hook forward priority filter - 10; policy accept;
    ct state invalid counter drop
  }
}
NFT
nft -f /etc/fw1/sanity.nft
```

Run the attack again, then read the counter:

```bash on:fw1
nft list table inet fw1_sanity
```

Now try the "fix" people reach for, then put it back:

```bash on:fw1
sysctl -w net.netfilter.nf_conntrack_tcp_be_liberal=1
```

Run the attack once more, read the counter, then:

```bash on:fw1
sysctl -w net.netfilter.nf_conntrack_tcp_be_liberal=0
```

### What happened

In our run, with strict checking, 4 of the 8 data segments and all 8 resets were counted as
invalid. The other 4 data segments fell "behind" the window, so conntrack let them pass as old
retransmissions and web discarded them. Which 4 depends on where the real sequence number is, but
evenly spread guesses split about half and half. With liberal mode on, no data segment was invalid
and 4 of the 8 resets still were. The resets that passed were the ones liberal mode no longer
checks against the window; the older-than-acknowledged check, which the kernel applies to every
RST, still caught the rest. Liberal mode trades a firewall check for tolerance of broken paths, and
asymmetric routing is the usual reason someone turns it on (`firewall-inspection-asymmetry`).

```quiz
question: "Before Task 1, why did fw1 forward segments that conntrack called invalid?"
choices:
  - text: "The port rule for TCP 9000 doesn't ask about state, so it accepted them"
    correct: true
    why: "invalid isn't established, so the first rule skipped them, and the next rule matches only interfaces and ports."
  - text: "conntrack treats any segment for a known connection as established"
    why: "It checks sequence and acknowledgment numbers first; a segment ahead of the window is invalid."
  - text: "The policy accepts invalid packets by default"
    why: "The policy is drop. The packets were accepted by an explicit rule, not by the policy."
```

## Part 2 — Limits per source

### The problem

Each connection costs an entry on fw1 and work on web: a Transport Layer Security (TLS) handshake
costs web real processor time. One guest machine opening hundreds of connections to HTTPS can tie up
both. A rate limit counts packets per second; what you want here is a limit on how many connections
one address holds at once.

### How it works

`ct count` counts a key's live conntrack entries. Put it in a dynamic set keyed by source address,
and each new connection adds itself under its source and is counted:

| Piece | Meaning |
|---|---|
| `set https_per_source { type ipv4_addr; flags dynamic; }` | a set the rules fill, one element per source |
| `ct state new` | only the first packet of a connection is counted |
| `add @https_per_source { ip saddr ct count over 8 }` | add the source; match when it already holds more than 8 |
| `reject with tcp reset` | refuse at once, so the client doesn't wait for a timeout |

```show
title: The ninth connection is refused
text: Simulated. One source, one counter; other sources are counted separately.
start:
  ports:
    fw1:eth2: {text: "attacker: 0", tone: info}
simulate:
  - caption: attacker opens connections to web's port 443. Each SYN adds one to attacker's count in the set.
    send:
      - {path: [attacker, ra, fw1, web], label: "SYN :443 (1..8)", color: "#e8590c"}
    ports: {fw1:eth2: {text: "attacker: 8", tone: warn}}
  - caption: The ninth SYN finds the count over 8. fw1 answers with a reset and web never sees it.
    send:
      - {path: [attacker, ra, fw1], label: "SYN :443 (9)", color: "#c92a2a", drop: "ct count over 8"}
  - caption: client's own count is separate, so staff are untouched.
    send:
      - {path: [client, ra, fw1, web], label: "SYN :443", color: "#e8590c"}
```

**Task 2.** Cap HTTPS connections to web at 8 per inside source:

```bash on:fw1
cat > /etc/fw1/limits.nft <<'NFT'
table inet fw1_limits
delete table inet fw1_limits
table inet fw1_limits {
  set https_per_source {
    type ipv4_addr
    flags dynamic
  }
  chain forward {
    type filter hook forward priority filter - 5; policy accept;
    iifname "eth1" ip daddr 192.168.20.10 tcp dport 443 ct state new add @https_per_source { ip saddr ct count over 8 } counter reject with tcp reset
  }
}
NFT
nft -f /etc/fw1/limits.nft
```

Run **Test your defense: connection flood to web's HTTPS** (20 connections at once), then look at the set:

```text
8 connections open, 12 refused
```

```bash on:fw1
nft list set inet fw1_limits https_per_source
```

```text
		elements = { 192.168.11.10 ct count over 8 }
```

### What happened

The set holds one element, the attacker's address, with its own counter. The first 8 SYNs were
counted and passed; the other 12 matched `over 8` and got resets. When the attacker's connections
close and their entries leave the table, the count drops and it may connect again: `ct count`
counts entries that exist, not attempts. A source behind a Network Address Translation (NAT)
gateway is many users with one address, so pick the number for the busiest legitimate one.

```quiz
question: "The attacker closes all 8 connections. What does its next SYN to port 443 meet?"
choices:
  - text: "It passes: the count follows live entries, and they are gone"
    correct: true
    why: "ct count looks up the source's current conntrack entries; closed connections leave the table."
  - text: "It's refused until the set element times out"
    why: "The element carries a live count, not a ban; there is no timeout to wait for."
  - text: "It's refused forever: the source is now in the set"
    why: "Being in the set only means being counted. The rule matches only when the count is over 8."
```

## Part 3 — Helpers: FTP and TFTP

### The problem

Passive FTP opens a second connection for the data, to a port the server names inside the control
session: `227 Entering Passive Mode (192,168,21,10,117,52)` means port 117 × 256 + 52 = 30004.
TFTP answers from a new port. A firewall that sees only ports has two bad choices: open
1024–65535 to ftp1, or break FTP. A **conntrack helper** (an Application Layer Gateway, ALG, in
vendor words) reads the control traffic and creates an **expectation**: "a connection from client
to ftp1 port 30004 is coming; call it related".

```show
title: Passive FTP through fw1's helper
text: Simulated. The helper reads the control session; the data flow arrives as related.
start:
  ports:
    fw1:eth4: {text: "helper ftp", tone: info}
simulate:
  - caption: client opens the control session to ftp1 port 21. The rule with ct helper set attaches the FTP helper to this one connection.
    send:
      - {path: [client, ra, fw1, ftp1], label: "SYN :21", color: "#1c7ed6"}
  - caption: ftp1 answers PASV with its address and port 30004. The helper reads the reply and creates an expectation.
    send:
      - {path: [ftp1, fw1, ra, client], label: "227 … (117,52)", color: "#1c7ed6"}
    ports: {fw1:eth4: {text: "expect :30004", tone: warn}}
  - caption: client connects to port 30004. The connection matches the expectation, so it is related, and the established,related rule accepts it.
    send:
      - {path: [client, ra, fw1, ftp1], label: "SYN :30004 related", color: "#2b8a3e"}
    ports: {fw1:eth4: {text: "helper ftp", tone: info}}
```

```show
title: "The helper at work, from a real download"
text: "One passive FTP download from client after Task 3, as curl -v and fw1's conntrack -E showed it."
simplifies: "curl asks EPSV by default (229, port only); this run used --disable-epsv to show the 227 reply. PWD, CWD, TYPE and SIZE are left out."
scene:
  - type: ladder
    parties: [{client: curl on client}, {fw1: fw1 (FTP helper)}, {ftp1: vsftpd on ftp1}]
    from: "throwaway run of firewall-inspection-state, Task 3: curl -v, conntrack -E and -E expect on fw1"
  - type: table
tables:
  "fw1: expectations":
    columns: [expected connection, from, timeout, made by]
    rows: []
simulate:
  - caption: "client opens the control session to ftp1 port 21. Task 3's rule names ftp1, so the new connection gets the FTP helper: conntrack's NEW line ends helper=ftp."
    send:
      - {from: client, to: ftp1, label: "SYN :21 (control)"}
      - {from: ftp1, to: client, label: "220 (vsFTPd 3.0.5)", at: 0.8}
    mark: {fw1: {text: helper=ftp, tone: info}}
  - caption: "client logs in and asks for passive mode. ftp1 answers with its address and port: 117 × 256 + 50 = 30002."
    send:
      - {from: client, to: ftp1, label: "USER, PASS, then PASV"}
      - {from: ftp1, to: client, label: "227 Passive Mode (…,117,50)", at: 0.8, pdu: {proto: FTP 227, address: "192,168,21,10", port: "117,50 = 30002"}}
  - caption: "The helper read that reply on its way through fw1 and made an expectation: one connection, from client only, to port 30002, for 300 seconds."
    tables: {"fw1: expectations": {set: [["tcp to ftp1:30002", 192.168.10.10, "300 s", "client:58792 → ftp1:21"]]}}
    mark: {"fw1: expectations": {"tcp to ftp1:30002": info}, fw1: {text: expects :30002, tone: warn}}
  - caption: "client connects to port 30002. It matches the expectation, so conntrack calls it related and established,related accepts it; no rule names 30002. The expectation is used up."
    send:
      - {from: client, to: ftp1, label: "SYN :30002 (data)", color: "#2b8a3e"}
    tables: {"fw1: expectations": {del: ["tcp to ftp1:30002"]}}
    mark: {fw1: {text: related, tone: ok}}
  - caption: "The file comes over the data connection, and the control session reports the end."
    send:
      - {from: client, to: ftp1, label: "RETR firmware.txt"}
      - {from: ftp1, to: client, label: "data: 36 bytes, then 226 complete", at: 0.8}
```

Linux once attached helpers automatically to any connection on the helper's port. That let an
attacker steer a helper on any port 21 flow into opening holes, so the kernel turned automatic
assignment off by default in Linux 4.7 and removed the switch to turn it back on in Linux 6.0
(kernel commits below). Today a helper works only where a rule assigns it.

**Predict.** Run **Downloads from ftp1** from **Tests**. Which of the three fails, and which
direction does each failed data connection go?

**Task 3.** Assign the helpers to ftp1 only, one rule per service:

```bash on:fw1
cat > /etc/fw1/helpers.nft <<'NFT'
table inet fw1_helpers
delete table inet fw1_helpers
table inet fw1_helpers {
  ct helper ftp-standard {
    type "ftp" protocol tcp
  }
  ct helper tftp-standard {
    type "tftp" protocol udp
  }
  chain forward {
    type filter hook forward priority filter - 1; policy accept;
    iifname "eth1" ip daddr 192.168.21.10 tcp dport 21 ct helper set "ftp-standard"
    iifname "eth1" ip daddr 192.168.21.10 udp dport 69 ct helper set "tftp-standard"
  }
}
NFT
nft -f /etc/fw1/helpers.nft
```

The `ct helper` objects name the kernel helper (`type "ftp"`) and protocol; `ct helper set`
attaches one to the connection the rule matches. The rule must run after the conntrack lookup
(priority -200), so any filter priority works.

Run the downloads again with `conntrack -E` running on fw1 (**fw1: conntrack events for 10 s**). To
see an expectation itself, run `conntrack -L expect` while a session waits:

```text
295 proto=6 src=192.168.10.10 dst=192.168.21.10 sport=0 dport=30009 ... master-src=192.168.10.10 master-dst=192.168.21.10 sport=54772 dport=21 class=0 helper=ftp
```

### What happened

Before the task all three failed. Passive FTP's data connection went client → ftp1 port 3000x, which
no rule allows. Active FTP's went the other way, ftp1 port 20 → client, a new flow from the DMZ to
the inside. TFTP's reply came from a fresh port, so it fitted no entry. After the task the events
show `helper=ftp` on the control connection and plain `[NEW]` entries for the data flows. They have
no rule of their own and were accepted as related. The expectation above names one port, from one
client, for 295 seconds. That is far narrower than any range you'd write by hand.

```quiz
question: "Why is `iifname \"eth1\" tcp dport 21 ct helper set \"ftp-standard\"`, with no address, a worse rule than Task 3's?"
choices:
  - text: "Any TCP 21 flow through eth1, to any host, would get a helper that opens related flows for it"
    correct: true
    why: "The helper believes the control session; scoping it to ftp1 limits whose words can open holes."
  - text: "It would stop working once a second FTP server exists"
    why: "It would keep working, for every server: that's the problem."
  - text: "Helpers ignore rules that have no address"
    why: "nftables applies the helper to whatever the rule matches, address or not."
```

## Security lens

- A helper trusts the control session it reads. On a server you don't control, an attacker's
  "PASV" reply can ask fw1 to expect a connection to any port; scope every `ct helper set` to the
  servers you run, as Task 3 does.
- Injected segments that fall behind the window pass as "ignored". The receiver drops them, so this
  is safe for TCP, but it means fw1's invalid counter shows only part of an injection attempt. Watch
  the trend: `nft list table inet fw1_sanity`.
- `ct count` limits one address. Many machines at once (a botnet, or spoofed SYNs that never finish)
  need a different defense: `firewall-inspection-synproxy`.
- `nf_conntrack_max` is shared by the whole host. A flood that fills it stops every flow, not just
  the attacked one; `conntrack -S` shows `drop` and `early_drop` climbing when that happens.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check firewall-inspection-state
```

## Further consideration

1. Some networks set `nf_conntrack_tcp_loose=0` so that no flow is ever picked up mid-stream. What
   breaks after a firewall reboot, and what does a firewall pair with state sync change about it?
2. FTP over TLS encrypts the control session. What can a helper read then, and what would you put
   in its place?

## Reference

- [Linux kernel: Netfilter conntrack sysctl variables](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `tcp_be_liberal`, `tcp_loose`, `tcp_ignore_invalid_rst`, timeouts, `nf_conntrack_max` (Concepts, Part 1)
- [Linux v6.8 `net/netfilter/nf_conntrack_proto_tcp.c`](https://github.com/torvalds/linux/blob/v6.8/net/netfilter/nf_conntrack_proto_tcp.c): `tcp_in_window()` and its upper and lower bound cases, the RST check, liberal mode (Part 1)
- [nft(8) manual](https://www.netfilter.org/projects/nftables/manpage.html): sets, `ct count`, `ct helper` objects and assignment, base chain priorities (Parts 1–3)
- [conntrack(8)](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html): `-L`, `-E`, `-S`, the expect table (Concepts, Part 3)
- [Kernel commit 3bb398d925ec, "netfilter: nf_ct_helper: disable automatic helper assignment"](https://github.com/torvalds/linux/commit/3bb398d925ec73e42b778cf823c8f4aecae359ea): first in Linux 4.7 (Part 3)
- [Kernel commit b118509076b3, "netfilter: remove nf_conntrack_helper sysctl and modparam toggles"](https://github.com/torvalds/linux/commit/b118509076b39cc5e616c0680312b5caaca535fe): first in Linux 6.0 (Part 3)
- [RFC 959 §4.1.2](https://www.rfc-editor.org/rfc/rfc959#section-4.1.2): PASV and the 227 reply's address and port (Part 3)
- [RFC 1350](https://www.rfc-editor.org/rfc/rfc1350): TFTP's transfer from a new port (Part 3)
- [RFC 9293 §3.10.7.4](https://www.rfc-editor.org/rfc/rfc9293#section-3.10.7.4): how a TCP endpoint checks segments and resets against its window (Part 1)
