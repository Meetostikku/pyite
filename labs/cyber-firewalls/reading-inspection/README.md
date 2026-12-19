# Inspection: what a stateful firewall really checks

`security-firewalls-stateful` taught the four connection states, `new`, `established`, `related`
and `invalid`, and `services-reading-netfilter-conntrack` showed where connection tracking
(conntrack) sits in the Linux kernel. This lesson goes underneath those words: what conntrack
checks before it calls a packet established, what attackers do to that memory, the protocols that
need help to get through, and what changes when a firewall starts reading the content of packets
as well as their headers. The labs in `firewall-inspection` try each idea on Linux, with nftables
and Suricata.

The checks in this lesson run in a fixed order on every forwarded packet. The numbers are nftables
chain priorities; lower runs first (the kernel's `enum nf_ip_hook_priorities`):

```mermaid
flowchart LR
  IN["packet arrives"] --> DF["defragment<br/>-400"]
  DF --> RAW["raw: notrack<br/>(SYN proxy) -300"]
  RAW --> CT["conntrack lookup:<br/>state, window -200"]
  CT --> HELP["helpers read<br/>control traffic"]
  HELP --> POL["filter: your policy<br/>0"]
  POL --> Q["queue to the IPS<br/>filter + 10"]
  Q --> OUT["forwarded"]
```

## Beyond "established"

### Window tracking

A Transmission Control Protocol (TCP) connection numbers every byte it sends. Each side tells the
other which byte it expects next (the acknowledgement number) and how many more it may send (the
window). A segment far outside that range is either very late, corrupted, or written by someone who
doesn't know the numbers: an attacker guessing.

Linux conntrack keeps, for each direction of every TCP connection, the highest sequence number sent,
the highest acknowledged and the largest window advertised. Its function `tcp_in_window()` checks
every segment against them:

| The segment is | conntrack says |
|---|---|
| inside the window | fine; the entry is updated |
| ahead of the window ("SEQ is over upper bound" in the kernel's log message) | `invalid` |
| behind it, like an old retransmission ("SEQ is under lower bound") | ignored: passed on, entry untouched |
| a reset (RST) that doesn't match what was acknowledged | `invalid` |

Two switches change this (kernel documentation, "Netfilter conntrack sysctl variables"):

- `nf_conntrack_tcp_be_liberal` (default 0). When non-zero, the kernel marks only out-of-window RST
  segments as invalid. It exists for paths where the firewall misses packets, but it also lets blind
  data segments through.
- `nf_conntrack_tcp_loose` (default 1). When on, a segment for a connection conntrack has no entry
  for, a lone ACK in the middle of a stream, starts a new entry instead of being invalid. That's
  what lets connections survive a firewall restart. When off, nothing is picked up mid-stream.

A third, `nf_conntrack_tcp_ignore_invalid_rst` (default 0), would stop resets from being marked
invalid at all.

In `firewall-inspection-state` an attacker on the inside sent 8 data segments and 8 resets into a
staff PC's live session, sequence numbers spread across the 32-bit range. With strict tracking,
fw1 counted 4 data segments and all 8 resets as invalid; the other 4 data segments fell "behind" the
window and passed, to be thrown away by the server. With `nf_conntrack_tcp_be_liberal=1`, no data
segment was invalid and 4 of the 8 resets still were.

```show
title: Three segments against one window
text: The receiver expects bytes starting near 1,000,000 and allows 64,000 more. conntrack sorts each segment before any rule sees it.
simplifies: One direction only; real windows scale and move with every acknowledgement.
stage:
  nodes:
    pc: {at: [40, 130], kind: host, label: attacker (spoofing pc)}
    fw: {at: [260, 130], label: fw (conntrack)}
    srv: {at: [480, 130], kind: host, label: server}
  links: [pc-fw, fw-srv]
tables:
  "fw: verdict per segment":
    columns: [segment, sequence, conntrack, result]
    rows: []
simulate:
  - caption: A segment inside the window. conntrack updates the entry and calls it established.
    send: [{path: [pc, fw, srv], label: "seq 1,010,000", color: "#2b8a3e", pdu: {proto: TCP, Flags: "PSH, ACK", Sequence: "1,010,000"}}]
    tables: {"fw: verdict per segment": {set: [[data, "1,010,000", established, forwarded]]}}
  - caption: A guess far ahead of the window. conntrack calls it invalid, and a rule that drops invalid stops it.
    send: [{path: [pc, fw], label: "seq 3,000,000,000", color: "#c92a2a", drop: invalid, pdu: {proto: TCP, Flags: "PSH, ACK", Sequence: "3,000,000,000"}}]
    tables: {"fw: verdict per segment": {set: [[data, "3,000,000,000", invalid, dropped]]}}
  - caption: A guess behind the window looks like an old retransmission. conntrack ignores it and lets it pass; the server's own TCP discards it.
    send: [{path: [pc, fw, srv], label: "seq 500,000", color: "#e8590c", pdu: {proto: TCP, Flags: "PSH, ACK", Sequence: "500,000"}}]
    tables: {"fw: verdict per segment": {set: [[data, "500,000", ignored, "forwarded, then discarded"]]}}
```

### Timers and the table

Every conntrack entry has a timer, reset by each packet that matches it. The kernel's defaults
(same documentation):

| Entry | Default timer |
|---|---|
| TCP `SYN_SENT` | 120 s |
| TCP `SYN_RECV` | 60 s |
| TCP `ESTABLISHED` | 432,000 s (5 days) |
| TCP `TIME_WAIT` | 120 s |
| TCP, after 3 retransmissions without an answer | 300 s |
| User Datagram Protocol (UDP), one way / both ways | 30 s / 120 s |
| Internet Control Message Protocol (ICMP) | 30 s |

When a timer runs out, the entry is gone, and both ends don't know. With `tcp_loose` on, the next
segment starts a new entry and the policy decides again; with it off, the connection is dead. A
long idle session through a firewall with a short timer is the classic "it drops my SSH every hour"
ticket. nftables can give one service its own timers with a `ct timeout` object.

The table also has a size, `nf_conntrack_max`. By default it equals the hash table's bucket count,
which the kernel sizes from memory (between 1,024 and 262,144). When it's full, new connections are
dropped. That makes the table itself a target: anyone who can create entries faster than they
expire can stop all new traffic through the firewall. Two counters tell you where you are:

```text
fw1# conntrack -C
56
fw1# conntrack -S
cpu=0   	found=0 invalid=3 insert=0 insert_failed=0 drop=0 early_drop=0 error=0 ...
```

`conntrack -C` is the number of entries now; `-S` gives per-processor statistics, where `drop` and
`early_drop` climb when the table is full. nftables can also limit entries per source: `ct count
over 8` in a dynamic set keyed by source address refused the 9th to 20th of 20 simultaneous
connections from one host in `firewall-inspection-state`.

```quiz
question: "A firewall has nf_conntrack_tcp_loose=0. It reboots. What happens to the staff's open SSH sessions?"
choices:
  - text: "They die: the next segment of each finds no entry and is invalid"
    correct: true
    why: "With loose off, nothing is picked up mid-stream. With the default 1 they would be picked up as new and judged by the policy again."
  - text: "They continue, because the firewall rebuilds the table from the policy"
    why: "The policy says what may start, not what was open."
  - text: "They continue for five days, the established timer"
    why: "The timers were in the table that the reboot wiped."
```

## SYN floods and SYN proxies

A TCP server that receives a SYN keeps a half-open connection while it waits for the final ACK.
RFC 4987 (2007) describes the attack on that memory: send SYNs from addresses that never answer, and
the server's backlog of half-open connections fills, so real clients are refused. A stateful
firewall in front of the server has the same weakness: every SYN it forwards becomes an entry, held
120 seconds in `SYN_SENT`, or 60 in `SYN_RECV` once it sees the server's reply. In
`firewall-inspection-synproxy`, 2,000 spoofed SYNs in 12 seconds left fw1 holding 2,000 entries in
`SYN_SENT`; with the SYN proxy, the same flood left none.

RFC 4987 §3 lists the defences: filtering, a bigger backlog, shorter timers, recycling the oldest
half-open connection, a SYN cache, SYN cookies, hybrids of those, and firewalls and proxies. Two
matter for firewalls:

- **SYN cookies** (§3.6): instead of remembering the half-open connection, the server encodes it in
  the initial sequence number of its SYN-ACK and rebuilds it when the ACK returns. The cost: the
  cookie has little room, so TCP options are lost or squeezed (the RFC mentions the maximum segment
  size, selective acknowledgement and timestamps).
- **Firewalls and proxies** (§3.8): something in front of the server finishes the handshake first
  and only then opens one to the server. RFC 4987 notes this may cause problems by altering TCP's
  end-to-end semantics.

The nftables `synproxy` statement is the second built from the first: fw1 answers SYNs with cookies
of its own, keeps nothing, and connects to the server only when a valid ACK proves a real client.
Its options (`mss`, `wscale`, `timestamp`, `sack-perm`) state what the server would have offered.

```show
title: A spoofed SYN against a SYN proxy
text: The firewall answers the SYN itself, with a cookie, and remembers nothing until a valid ACK comes back.
simplifies: The proxy's connection to the server and the joining of the two halves are one step.
stage:
  nodes:
    atk: {at: [40, 70], kind: host, label: "attacker as 198.51.100.7"}
    cli: {at: [40, 200], kind: host, label: client}
    fw: {at: [260, 130], label: fw (synproxy)}
    srv: {at: [480, 130], kind: host, label: server}
  links: [atk-fw, cli-fw, fw-srv]
tables:
  "fw: conntrack entries for the server":
    columns: [from, state]
    rows: []
simulate:
  - caption: A spoofed SYN arrives. The raw-priority rule marks it notrack, so no entry is made, and synproxy answers with a SYN-ACK carrying a cookie. The answer goes to an address that doesn't exist.
    send:
      - {path: [atk, fw], label: SYN, color: "#c92a2a"}
      - {path: [fw, atk], label: "SYN-ACK (cookie)", color: "#868e96", at: 0.8}
  - caption: The client does the same handshake and answers the SYN-ACK with an ACK that returns the cookie.
    send:
      - {path: [cli, fw], label: "SYN · ACK", color: "#1c7ed6"}
  - caption: The cookie checks out. Only now does fw open a connection to the server and track it.
    send:
      - {path: [fw, srv], label: SYN, color: "#2b8a3e"}
    tables: {"fw: conntrack entries for the server": {set: [[client, ESTABLISHED]]}}
```

## Fragments

An IP packet bigger than a link carries is split into fragments, and only the first carries the TCP
or UDP header. A filter that judges fragments one by one has two old problems (RFC 1858, 1995):
the **tiny fragment attack** makes the first fragment so small that part of the TCP header lands in
the second, where port rules don't look, and the **overlapping fragment attack** sends a later
fragment that overwrites header fields of an earlier, harmless-looking one.

Linux avoids both by reassembling before it tracks. The kernel's hook priorities put
defragmentation at -400, ahead of the raw table (-300) and conntrack (-200)
(`include/uapi/linux/netfilter_ipv4.h`), so rules and conntrack see whole packets. The firewall pays
in memory for fragments waiting for their siblings, and a stream of first fragments that never
complete is a way to spend it.

## Both directions, or nothing

conntrack can only judge a conversation it sees in full. If a server's replies take a different path
from its requests, the firewall sees a SYN, never the SYN-ACK, and then an ACK it can't place: the
ACK is invalid, and strict filtering drops the connection. `tshoot-reading-ecmp-and-asymmetry`
explains how paths split; `firewall-inspection-asymmetry` shows the firewall's view: an entry stuck
in `SYN_SENT` with `[UNREPLIED]` and an invalid counter that rises with every retry. Fix the path
(or share state between firewalls), not the firewall: loosening tracking to "fix" asymmetry removes
the window check described above.

```quiz
question: "Which pair of observations on a firewall points to asymmetric routing?"
choices:
  - text: "An entry stuck in SYN_SENT [UNREPLIED] for a server that says it answered, and a rising invalid counter"
    correct: true
    why: "The reply went around the firewall, and the client's next segments fit no state."
  - text: "Many entries in TIME_WAIT"
    why: "That's normal after many short connections."
  - text: "conntrack -S shows early_drop climbing"
    why: "That's a full table, not a missing direction."
```

## Helpers and Application Layer Gateways

Some protocols put addresses and ports inside their messages and then open a second connection to
them:

- **File Transfer Protocol (FTP).** The control session on port 21 carries the data connection's
  address and port: `PORT` (active: the server connects back to the client) or the reply to `PASV`
  (passive: the client connects to a port the server names) (RFC 959).
- **Trivial File Transfer Protocol (TFTP).** The client asks on UDP port 69; the server answers from
  a new port (RFC 1350).
- **Session Initiation Protocol (SIP).** Call signalling carries, in its Session Description Protocol
  (SDP) body, the address and port where each phone wants the voice (`voip-reading-sdp-and-rtp`).

A firewall that reads only ports has two bad choices: open wide ranges, or break the protocol. A
**conntrack helper** (an Application Layer Gateway, ALG, in most vendors' words) reads the control
traffic and creates an **expectation**: "a connection from this client to that port is coming".
When it arrives it is `related`, and an `established,related` rule lets it in. The helper's
expectation is narrow: one source, one destination, one port, for a few minutes.

### Why Linux made helpers explicit

Linux used to attach a helper to every connection on the helper's well-known port. That meant any
traffic to port 21 anywhere, including a server an attacker controls, could ask the firewall to
open related flows. The kernel history:

| Change | Commit | First release |
|---|---|---|
| Automatic helper assignment off by default; the `nf_conntrack_helper` sysctl can still turn it on | 3bb398d925ec (April 2016) | Linux 4.7 |
| A warning logged when a connection would have had a helper under the old behaviour | dfe75ff8ca74 | Linux 4.11 |
| The sysctl and module parameter removed: helpers only by explicit rule | b118509076b3 (August 2022) | Linux 6.0 |

The 2016 commit's message points to the "secure way" of explicit rules. In nftables that's a
`ct helper` object and a rule that assigns it, as narrowly as you can write it:

```text
ct helper ftp-standard { type "ftp" protocol tcp }
iifname "eth1" ip daddr 192.168.21.10 tcp dport 21 ct helper set "ftp-standard"
```

```show
title: An FTP helper opens one port, for one client
text: The helper reads the server's PASV reply and expects exactly one connection.
simplifies: The data connection's handshake is one arrow; timers are left out.
stage:
  nodes:
    cli: {at: [40, 130], kind: host, label: client}
    fw: {at: [260, 130], label: fw (ftp helper)}
    ftp: {at: [480, 130], kind: host, label: ftp server}
  links: [cli-fw, fw-ftp]
tables:
  "fw: expectations":
    columns: [from, to, port, related to]
    rows: []
simulate:
  - caption: The client logs in on port 21. A rule naming this server assigns the FTP helper to the connection.
    send: [{path: [cli, fw, ftp], label: "USER, PASV", color: "#1c7ed6"}]
  - caption: The server replies 227 with its address and port 117×256+52 = 30004. The helper reads it and creates an expectation.
    send: [{path: [ftp, fw, cli], label: "227 (…,117,52)", color: "#1c7ed6"}]
    tables: {"fw: expectations": {set: [[client, ftp server, "30004", "the port 21 session"]]}}
  - caption: The client connects to port 30004. It matches the expectation, so it's related; no rule names port 30004.
    send: [{path: [cli, fw, ftp], label: "SYN :30004 (related)", color: "#2b8a3e"}]
    tables: {"fw: expectations": {set: []}}
```

### Why SIP ALGs are often turned off

SIP is the protocol where ALGs are most often the problem. RFC 6314 §3, on NAT traversal for SIP,
says "experience shows they can have an adverse impact on the functionality of SIP". Its reasons:
an ALG can't read signalling sent over Transport Layer Security (TLS), and it needs the signalling
and the media to cross the same device. Voice networks instead put a Session Border Controller
(SBC) at the edge, a device that terminates signalling and rewrites its headers on purpose
(RFC 5853). See `voip-reading-nat-traversal` and `voip-nat-signalling`; the Linux SIP helper exists
(`nf_conntrack_sip`) but the labs don't use it.

```quiz
question: "Why is a helper rule that names the server's address safer than one matching any destination on port 21?"
choices:
  - text: "The helper believes what the control session says; naming your server limits whose replies can open related flows"
    correct: true
    why: "An attacker's FTP-like server on port 21 could otherwise ask the firewall to expect connections of its choosing."
  - text: "Helpers are faster when they name an address"
    why: "Speed isn't the point; trust is."
  - text: "Without an address the helper doesn't work"
    why: "It works for every matching flow, which is the risk."
```

## IDS and IPS

A stateful firewall reads headers: addresses, ports, flags, and conntrack's verdict. An intrusion
detection system (IDS) reads content: it reassembles streams, parses protocols such as HTTP and TLS
and matches rules against them. NIST Special Publication 800-94, "Guide to Intrusion Detection and
Prevention Systems (IDPS)" (February 2007), is the standard reference for the terms.

| | IDS | IPS (intrusion prevention system) |
|---|---|---|
| Where | beside the path: a mirror port or tap (`security-detection-mirroring`) | in the path |
| Sees | a copy of the traffic | the traffic itself |
| Can | alert | alert, and drop before the packet arrives |
| If it fails | nothing happens to traffic | traffic stops or passes uninspected: its fail mode |
| Cost to the path | none | latency, memory, and its own bugs |

Suricata does both. As an IPS on Linux it can sit behind nftables' `queue` statement (NFQUEUE: the
kernel hands each packet to Suricata and waits for a verdict) or between two interfaces with
AF_PACKET in IPS copy mode, forwarding only the frames it accepts (Suricata 7.0.7 documentation,
"Setting up IPS/inline for Linux"). `firewall-inspection-ips` does the first, for one zone, after
the firewall policy has run, so Suricata spends its time only on traffic the policy allows.

Content rules must match what the attacker sent, not a cleaned-up version. Suricata keeps both: the
`http.uri` buffer is normalised, `http.uri.raw` is as sent. In the lab, a rule looking for `../` in
`http.uri` missed a path-traversal request that the same rule on `http.uri.raw` dropped.

### Fail open or fail closed

When the IPS stops, what happens to the traffic it was inspecting?

- **Fail closed**: nothing passes until it's back. With NFQUEUE, a queue without a listener drops
  every packet sent to it; AF_PACKET copy mode has no path at all without Suricata.
- **Fail open**: traffic passes uninspected. With NFQUEUE, the `bypass` flag makes the kernel accept
  packets when nobody reads the queue (Suricata's documentation: with bypass it "behaves like
  ACCEPT").

In the labs, both were measured: with `bypass`, a page from the web server loaded with Suricata
stopped; without it, the request got no answer, and Suricata stopped on the bridge took the server
off the network.

Neither is always right. A public web site may prefer to stay up with the firewall's policy still in
place; a payroll database may prefer to be unreachable than uninspected. Decide per zone, write the
reason down, and test it.

```show
title: The IPS stops, two zones, two choices
text: One firewall, two queues. When Suricata stops, the kernel follows each queue's flag.
simplifies: Both zones on one firewall; Suricata's restart time is left out.
stage:
  nodes:
    cli: {at: [40, 130], kind: host, label: client}
    fw: {at: [260, 130], label: fw + Suricata}
    web: {at: [480, 60], kind: host, label: "web (DMZ: open)"}
    db: {at: [480, 200], kind: host, label: "db (servers: closed)"}
  links: [cli-fw, fw-web, fw-db]
tables:
  "fw: Suricata stopped":
    columns: [zone, queue flag, result]
    rows: []
simulate:
  - caption: Suricata is running. Both zones' packets are queued, inspected and returned with a verdict.
    send:
      - {path: [cli, fw, web], label: "GET /", color: "#2b8a3e"}
      - {path: [cli, fw, db], label: "query", color: "#2b8a3e", at: 0.5}
  - caption: Suricata crashes. The DMZ's queue has bypass, so the kernel accepts the web request uninspected. The servers' queue has none, so the database query is dropped.
    send:
      - {path: [cli, fw, web], label: "GET / (uninspected)", color: "#e8590c"}
      - {path: [cli, fw], label: "query", color: "#c92a2a", drop: "no reader", at: 0.5}
    tables: {"fw: Suricata stopped": {set: [[DMZ, bypass, "passes, uninspected"], [servers, none, dropped]]}}
```

### What inspection costs

Every inspected packet waits. In `firewall-inspection-ips`, a small web page through Suricata's
queue took about 0.7–1.5 ms end to end against 0.4–0.8 ms without the queue, and Suricata used about
100 MB of memory with the image's default configuration (about 106 MB in the bridge lab's
AF_PACKET setup). Those numbers are from a lab container on a laptop with almost no traffic; they show that
the cost is real, not what it is on your hardware. Measure yours with your traffic.

```quiz
question: "An IPS is added in front of a zone with no fail-mode decision. Which question settles it?"
choices:
  - text: "Is an outage of this zone's service worse than this zone's traffic going uninspected for a while?"
    correct: true
    why: "That's the trade: availability against inspection. The answer differs per zone."
  - text: "Which is faster, NFQUEUE or AF_PACKET?"
    why: "Speed is a separate question; both can fail either way with the right design."
  - text: "Does the IPS have enough rules?"
    why: "The fail mode is about what happens when it isn't running at all."
```

## Transparent firewalls

A transparent (bridging, "bump in the wire") firewall forwards frames like a switch. It has no
address on the data path, so it's inserted by moving cables, without changing any address, route or
gateway, and nobody can reach it by address. It still reads the IP and TCP inside each frame. On
Linux, the nftables `bridge` family filters frames crossing a bridge with the same hooks as `inet`,
and since Linux 5.3 it has native connection tracking (Kernel Newbies, Linux 5.3); before, stateful
bridge filtering needed the `br_netfilter` emulation layer.

What it gives up: it sees only traffic that crosses the bridge, so two hosts on the same side never
meet it; it's managed out of band, on an interface of its own; and a misplaced one is as invisible
to traceroute as it is to attackers. `firewall-inspection-transparent` builds one in front of a
server and adds Suricata in AF_PACKET IPS mode on the same wire.

## Check your understanding

1. Why does `nf_conntrack_tcp_be_liberal=1` not fix connections broken by asymmetric routing?

   <details class="deeper"><summary>Answer</summary>

   Liberal mode turns off the window check, but the asymmetric connection's ACK is invalid because of
   its state: conntrack never saw the SYN-ACK, so the entry is still in `SYN_SENT`. The fix is the
   path.

   </details>

2. A firewall's `conntrack -S` shows `early_drop` climbing and new connections failing, while old
   ones work. What's happening, and name two things that help?

   <details class="deeper"><summary>Answer</summary>

   The table is full. Per-source limits (`ct count`), a SYN proxy for flooded services, shorter
   timers for half-open states, and a larger `nf_conntrack_max` where memory allows.

   </details>

3. Passive FTP works through a firewall that has only an `established,related` rule and a rule for
   port 21. What makes the data connection related?

   <details class="deeper"><summary>Answer</summary>

   A rule assigned the FTP helper to the control connection. The helper read the server's `227`
   reply and created an expectation for that client and port; the data connection matched it.

   </details>

4. An IPS on NFQUEUE has `bypass` on every queue. What has been decided, maybe without anyone
   deciding it?

   <details class="deeper"><summary>Answer</summary>

   That every zone fails open: if Suricata stops, all queued traffic passes uninspected. That may be
   right for some zones; it should be a written choice per zone.

   </details>

5. Why does a filter that judges IP fragments one by one miss attacks that Linux conntrack doesn't?

   <details class="deeper"><summary>Answer</summary>

   Only the first fragment carries the transport header, and later fragments can overwrite parts of
   it (RFC 1858). Linux reassembles at priority -400, before conntrack and rules, so they see the
   whole packet.

   </details>

## Where you'll see this

- `firewall-inspection-state`: window tracking, invalid packets, `ct count`, FTP and TFTP helpers.
- `firewall-inspection-asymmetry`: a reply around the firewall, found and fixed in routing.
- `firewall-inspection-synproxy`: a SYN flood and the nftables SYN proxy.
- `firewall-inspection-ips`: Suricata inline on NFQUEUE, a pass rule, fail modes, TLS by name and JA4.
- `firewall-inspection-transparent`: a bridge filter and Suricata in AF_PACKET IPS mode.
- `firewall-reading-next-generation`: what "next-generation" firewalls add on top of all this.

## Reference

- [Linux kernel: Netfilter conntrack sysctl variables](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_tcp_be_liberal`, `nf_conntrack_tcp_loose`, `nf_conntrack_tcp_ignore_invalid_rst`, timers, `nf_conntrack_max` and buckets
- [Linux v6.8 `net/netfilter/nf_conntrack_proto_tcp.c`](https://github.com/torvalds/linux/blob/v6.8/net/netfilter/nf_conntrack_proto_tcp.c): `tcp_in_window()`, the upper and lower bound cases and the RST check
- [conntrack(8)](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html): `-C`, `-S`, `-L`, `-E`
- [nft(8) manual](https://www.netfilter.org/projects/nftables/manpage.html): `ct count`, `ct timeout`, `ct helper`, `synproxy`, `queue`, the bridge family
- [RFC 4987](https://www.rfc-editor.org/rfc/rfc4987): TCP SYN flooding attacks and common mitigations (§2, §3, §3.6, §3.8)
- [RFC 1858](https://www.rfc-editor.org/rfc/rfc1858): security considerations for IP fragment filtering (tiny and overlapping fragments)
- Linux `include/uapi/linux/netfilter_ipv4.h`, `enum nf_ip_hook_priorities`: defragmentation -400, raw -300, conntrack -200 (read from the kernel 6.8 headers in the lab image)
- [Commit 3bb398d925ec, "netfilter: nf_ct_helper: disable automatic helper assignment"](https://github.com/torvalds/linux/commit/3bb398d925ec73e42b778cf823c8f4aecae359ea): first in Linux 4.7
- [Commit dfe75ff8ca74, "netfilter: nf_ct_helper: warn when not applying default helper assignment"](https://github.com/torvalds/linux/commit/dfe75ff8ca74f54b0fa5a326a1aa9afa485ed802): first in Linux 4.11
- [Commit b118509076b3, "netfilter: remove nf_conntrack_helper sysctl and modparam toggles"](https://github.com/torvalds/linux/commit/b118509076b39cc5e616c0680312b5caaca535fe): first in Linux 6.0
- [RFC 959](https://www.rfc-editor.org/rfc/rfc959): FTP, `PORT` and `PASV`
- [RFC 1350](https://www.rfc-editor.org/rfc/rfc1350): TFTP
- [RFC 6314 §3](https://www.rfc-editor.org/rfc/rfc6314#section-3): NAT traversal practices for SIP, on ALGs
- [RFC 5853](https://www.rfc-editor.org/rfc/rfc5853): requirements from SIP Session Border Control deployments
- [NIST SP 800-94, Guide to Intrusion Detection and Prevention Systems (IDPS)](https://csrc.nist.gov/pubs/sp/800/94/final): February 2007
- [Suricata 7.0.7: Setting up IPS/inline for Linux](https://docs.suricata.io/en/suricata-7.0.7/setting-up-ipsinline-for-linux.html): NFQUEUE, `bypass`, AF_PACKET IPS mode
- [Suricata 7.0.7: HTTP keywords](https://docs.suricata.io/en/suricata-7.0.7/rules/http-keywords.html): `http.uri` and `http.uri.raw`
- [Kernel Newbies, Linux 5.3](https://kernelnewbies.org/Linux_5.3#Networking): native connection tracking for the bridge
