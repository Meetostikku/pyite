# Conntrack beyond states: windows, limits and helpers

## Introduction

**What the problem is.** A stateful firewall lets a packet through because it belongs to a
connection it already allowed. That only protects anything if the firewall checks the belonging:
that a segment really fits the connection's sequence numbers, that one machine can't fill the
connection table, and that protocols which open a second connection get exactly that one, not
thousands of open ports. Connection tracking (conntrack) does all three on Linux, and this lab
looks at each.

**Where it came from.** `firewall-reading-inspection` tells how the attacks on a firewall's memory
began. The checks behind "established" have their own source: the kernel's Transmission Control
Protocol (TCP) tracking credits a paper by Guido van Rooij on real stateful TCP packet filtering
(the kernel's `nf_conntrack_proto_tcp.c`). A Going deeper fold in
Part 1 lists what it checks.

**Where this lab fits.** This is the first lab of the `inspection` series, stage 2 of the module.
It starts from a firewall that is already stateful and default deny. The next labs keep its
topology: `firewall-inspection-asymmetry` breaks the return path, `firewall-inspection-synproxy`
floods it, `firewall-inspection-ips` adds an inline intrusion prevention system, and
`firewall-inspection-transparent` filters on a bridge.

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

Why does conntrack only call a bad segment invalid, and leave the dropping to you? The author of a
2019 netfilter patch states the principle: connection tracking should not drop packets, so that
users can do it through policy, by matching the invalid state ([kernel commit
3c171f496ef5](https://github.com/torvalds/linux/commit/3c171f496ef57774f8e5d509923372549734877f)).
That buys flexibility: you can log, count or allow such packets while you investigate. It also means
a rule set that never mentions the invalid state gets no protection from all this checking. Part 1
shows exactly that.

### Timers and the table's size

A timer is a guess about silence. The firewall isn't told when a computer is switched off or a cable
is pulled, so it must decide how long a quiet connection still counts as alive. Too short, and idle
sessions die while their users are at lunch. Too long, and dead entries fill the table. The right
guess depends on how much of the conversation the firewall has already seen.

Each conntrack state has its own timer (kernel `nf_conntrack-sysctl` documentation):

| State | Timer | Why that long |
|---|---|---|
| `SYN_SENT` | 120 s | a synchronize (SYN) segment nobody answered costs memory and proves nothing |
| `SYN_RECV` | 60 s | half-open: the cheapest state for an attacker to create |
| `ESTABLISHED` | 432,000 s | an idle Secure Shell (SSH) session must not die over lunch |
| `TIME_WAIT` | 120 s | late segments of a closed connection still match |
| User Datagram Protocol (UDP) | 30 s, 120 s once a stream is seen | no handshake to follow |

The table has a ceiling, `nf_conntrack_max`. In the virtual machine (VM) that runs the labs it is
262,144, shared by every lab, and read-only inside a container. When it is full, new flows are dropped. So whoever can create entries fastest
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

The guess is easier than it sounds, though. The attacker doesn't need the exact number, only one
inside the receiver's window, so the attack is to send a segment into every possible window until
one lands. Long-lived connections with predictable ports, such as Border Gateway Protocol (BGP)
routing sessions, are the most exposed, because their ports are easy to guess and they last long
enough to keep trying ([Request for Comments (RFC) 5961
§1.2](https://www.rfc-editor.org/rfc/rfc5961.html#section-1.2)).

The RFC adds that a window estimate
that is too small only means more segments before the attacker succeeds. The effect of a bigger
window is the reverse: fewer guesses are needed, so it is speed for the user and a larger target.

### How conntrack decides

For each segment, `tcp_in_window()` in `nf_conntrack_proto_tcp.c` (Linux 6.8) asks where its
sequence and acknowledgment numbers fall:

| The segment is | conntrack says | What happens |
|---|---|---|
| inside the window | accept | state updated |
| ahead of the window ("SEQ is over upper bound") | `invalid` | your rule decides; usually dropped |
| behind it, like an old retransmission ("SEQ is under lower bound") | ignore | passes, state untouched; the receiver discards it |
| a RST that doesn't match | `invalid` | always checked, even in liberal mode |

<details class="deeper"><summary>Going deeper: the four limits conntrack checks</summary>

A firewall in the middle never sees the receiver's buffer. It has to work out from passing segments
what each end is willing to accept. The comment above the kernel's function credits the method to
Guido van Rooij's paper on stateful TCP filtering and lists four limits ([nf_conntrack_proto_tcp.c,
v6.8](https://github.com/torvalds/linux/blob/v6.8/net/netfilter/nf_conntrack_proto_tcp.c)):

- **Newest data allowed.** A segment may not start beyond what the other side has offered to receive.
- **Oldest data allowed.** It may not end further back than one full window before the newest data already sent.
- **Newest acknowledgment allowed.** Nobody can acknowledge data that hasn't been sent.
- **Oldest acknowledgment allowed.** An acknowledgment may lag, but only so far: at least 66,000 bytes of lag are tolerated.

The kernel changes the paper's boundaries. Its comment says they follow the original TCP
specification (RFC 793): the packet only has to overlap the window, so a segment that sticks out at
one edge still passes. The effect of being stricter than the endpoints would be to reject segments
the endpoints themselves accept.

</details>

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

The filter keeps only resets and segments whose data starts with `ATTA` (hex 41 54 54 41), the attacker's payload, so client's own feed doesn't show. Every one of the 16 reaches web. web's TCP
throws them away itself, which is why the feed survives, but fw1 did nothing.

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

In our run, with strict checking, 4 of the 8 data segments and all 8 resets were counted as invalid. The other 4 data segments fell "behind" the window, so conntrack let them pass as old
retransmissions and web discarded them. Which 4 depends on where the real sequence number is, but
evenly spread guesses split about half and half.

With liberal mode on, no data segment was invalid
and 4 of the 8 resets still were. The resets that passed were the ones liberal mode no longer
checks against the window; the older-than-acknowledged check, which the kernel applies to every
RST, still caught the rest.

```show
title: "What happened: 16 blind segments, three times"
text: Step through our three attack runs, spoofed as client, from the attacker to web.
tables:
  "fw1: counted invalid, of 8 data + 8 resets":
    columns: [run, data, resets]
    rows: []
simulate:
  - caption: Before Task 1, the attacker sends 8 data segments and 8 resets with client's addresses and ports. All 16 reach web, and web's own TCP throws them away.
    send:
      - {path: [attacker, ra, fw1, web], label: 8 × data "ATTA", color: "#c92a2a"}
      - {path: [attacker, ra, fw1, web], label: 8 × RST, color: "#c92a2a", at: 1}
    tables: {"fw1: counted invalid, of 8 data + 8 resets": {set: [[before Task 1, "0 (none dropped)", "0 (none dropped)"]]}}
  - caption: With Task 1's chain and strict checking, all 8 resets and the 4 data segments ahead of the window are invalid, and fw1 drops them.
    send:
      - {path: [attacker, ra, fw1], label: 8 × RST, color: "#c92a2a", drop: ct state invalid}
      - {path: [attacker, ra, fw1], label: 4 × data, color: "#c92a2a", drop: ct state invalid, at: 1}
    tables: {"fw1: counted invalid, of 8 data + 8 resets": {set: [[strict, 4, 8]]}}
  - caption: The other 4 data segments fall behind the window. conntrack lets them pass as old retransmissions, and web discards them.
    send: [{path: [attacker, ra, fw1, web], label: 4 × data, color: "#e8590c"}]
  - caption: With liberal mode on, no data segment is invalid, so all 8 pass. Resets are still checked, and 4 of the 8 are dropped.
    send:
      - {path: [attacker, ra, fw1, web], label: 8 × data, color: "#e8590c"}
      - {path: [attacker, ra, fw1], label: 4 × RST, color: "#c92a2a", drop: ct state invalid, at: 1}
      - {path: [attacker, ra, fw1, web], label: 4 × RST, color: "#e8590c", at: 1}
    tables: {"fw1: counted invalid, of 8 data + 8 resets": {set: [[liberal, 0, 4]]}}
```

Liberal mode trades a firewall check for tolerance of broken paths, and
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

Passive mode itself is a help to one firewall. By default an FTP server opens the data connection back to the
client, which the client's firewall can't permit, so clients use passive mode and open it themselves
(how that came about is told in `firewall-reading-inspection`, Going deeper: firewall-friendly FTP). The server's firewall then has the same problem in reverse: it must admit connections to ports the server picks.
That is fw1's position here.

A helper solves it by believing what it reads, and that is its weakness too. A guide written by
netfilter developers and others warns that helpers parse data coming from the user or the server, so
the system is open to attack and needs great care ([Leblond and others,
2011](https://home.regit.org/netfilter-en/secure-use-of-helpers/)). Hence the narrow rule in Task 3:
the fewer connections a helper reads, the fewer people can talk to it.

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
the inside. TFTP's reply came from a fresh port, so it fitted no entry.

After the task the events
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

## Summary

- Behind the word established, conntrack checks every TCP segment against the sequence numbers and windows it has seen. It only labels a bad segment invalid; dropping it is your rule's job.
- You dropped and counted invalid packets in a chain that runs ahead of the policy. All 8 injected resets and 4 of the 8 data segments were caught; the other 4 fell behind the window and passed, and the server discarded them.
- Liberal mode turns the window check off for everything but resets. In our run it caught no data segment and only 4 of the 8 resets.
- Each conntrack state has its own timer, and the table has a maximum size. When the table is full, new flows are dropped.
- You limited each inside source to 8 HTTPS connections at once. Of a flood of 20, 8 passed and 12 were refused.
- FTP and TFTP open a second connection on a port that no rule names. A helper reads the control traffic and expects that one connection, which then passes as related.
- A helper believes what it reads, so you assigned the two helpers to one server only.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Conntrack entry | What the firewall remembers about one connection: its state, its timer and both directions | What "established" hides |
| Assured | Marks an entry that has seen traffic both ways, so it survives a full table | What "established" hides |
| Invalid | Conntrack's label for a segment that doesn't fit; your rule decides what happens to it | How conntrack decides |
| Window tracking | Checking each segment's sequence and acknowledgment numbers against what the two ends have offered | How conntrack decides |
| Liberal mode | A setting that turns the window check off for everything but resets | How conntrack decides |
| Timer | How long a quiet entry stays in the table; each state has its own | Timers and the table's size |
| Dynamic set | A set the rules fill themselves, here with one element per source | Part 2 — Limits per source |
| Connection count | How many live entries one key, here a source address, holds | Part 2 — Limits per source |
| Conntrack helper | A reader of control traffic that tells conntrack which data connection to expect | Part 3 — Helpers: FTP and TFTP |
| Expectation | The note a helper makes that one named connection is coming and should count as related | Part 3 — Helpers: FTP and TFTP |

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
- [Linux v6.8 `net/netfilter/nf_conntrack_proto_tcp.c`](https://github.com/torvalds/linux/blob/v6.8/net/netfilter/nf_conntrack_proto_tcp.c): `tcp_in_window()` and its upper and lower bound cases, the RST check, liberal mode (Part 1); the comment crediting Guido van Rooij's paper (Introduction)
- [nft(8) manual](https://www.netfilter.org/projects/nftables/manpage.html): sets, `ct count`, `ct helper` objects and assignment, base chain priorities (Parts 1–3)
- [conntrack(8)](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html): `-L`, `-E`, `-S`, the expect table (Concepts, Part 3)
- [Kernel commit 3bb398d925ec, "netfilter: nf_ct_helper: disable automatic helper assignment"](https://github.com/torvalds/linux/commit/3bb398d925ec73e42b778cf823c8f4aecae359ea): first in Linux 4.7 (Part 3)
- [Kernel commit b118509076b3, "netfilter: remove nf_conntrack_helper sysctl and modparam toggles"](https://github.com/torvalds/linux/commit/b118509076b39cc5e616c0680312b5caaca535fe): first in Linux 6.0 (Part 3)
- [RFC 959 §4.1.2](https://www.rfc-editor.org/rfc/rfc959.html#section-4.1.2): PASV and the 227 reply's address and port (Part 3)
- [RFC 1350](https://www.rfc-editor.org/rfc/rfc1350.html): TFTP's transfer from a new port (Part 3)
- [RFC 9293 §3.10.7.4](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.10.7.4): how a TCP endpoint checks segments and resets against its window (Part 1)
- [Kernel commit 3c171f496ef5, "netfilter: bridge: add connection tracking system"](https://github.com/torvalds/linux/commit/3c171f496ef57774f8e5d509923372549734877f), Pablo Neira Ayuso, May 2019: the principle that conntrack should not drop packets (Concepts)
- [RFC 5961 §1 and §1.2](https://www.rfc-editor.org/rfc/rfc5961.html#section-1): blind reset and data injection, why long-lived connections are most exposed, and the window guessing (Part 1)
- Eric Leblond, Pablo Neira Ayuso, Patrick McHardy, Jan Engelhardt and Mr Dash Four, ["Secure use of iptables and connection tracking helpers"](https://home.regit.org/netfilter-en/secure-use-of-helpers/), November 2011: why helpers need care (Part 3)
