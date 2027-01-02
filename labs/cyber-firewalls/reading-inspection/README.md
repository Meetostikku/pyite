# Inspection: what a stateful firewall really checks

## Introduction

**What inspection is, and the problem it solves.** A stateful firewall judges the first packet of a
connection against its rules and lets the rest through on its memory of that connection. That
memory is what the whole policy rests on, so it has to be right: a packet that claims to belong to a
connection must really fit it, and the memory itself must survive someone trying to fill it. Some
protocols also need more than memory to get through at all, and some threats only show in the
content of packets, not in their headers.

**Where it came from.** `firewall-primer` tells how firewalls began, with a gateway that rejects
everything unless someone permits it. The attacks on what a filter checks are nearly as old. In
October 1995 RFC 1858 described two fragment attacks that slip past a filter judging fragments one
by one. In September 1996 a flood of forged SYNs took a New York provider's mail service down, and
the answer, the SYN cookie, came within weeks; "SYN floods and SYN proxies" tells that story, step by
step.

**Where this lesson fits.** `security-firewalls-stateful` taught the four connection states, `new`, `established`, `related`
and `invalid`, and `services-reading-netfilter-conntrack` showed where connection tracking
(conntrack) sits in the Linux kernel. This lesson goes underneath those words: what conntrack
checks before it calls a packet established, what attackers do to that memory, the protocols that
need help to get through, and what changes when a firewall starts reading the content of packets
as well as their headers. The labs in `firewall-inspection` try each idea on Linux, with nftables
and Suricata.

## Before you start

- The four states and how a rule uses them, and what a conntrack entry looks like: the two lessons named above.
- How a TCP connection opens with SYN, SYN-ACK and ACK, and that TCP numbers its bytes.
- That nftables rules live in chains, and each chain attaches to a hook at a priority.

## The order of the checks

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

Three stages in the picture have parts of their own later. A **SYN proxy** answers the opening of a
connection for a server ("SYN floods and SYN proxies"). A **helper** reads protocols that announce a
second connection ("Helpers and Application Layer Gateways"). An **intrusion prevention system (IPS)**
reads the content of packets ("IDS and IPS").

## Beyond "established"

### Window tracking

A Transmission Control Protocol (TCP) connection numbers every byte it sends. Each side tells the
other which byte it expects next (the acknowledgment number) and how many more it may send (the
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

What does the check defend against? A blind attacker, who can't see the traffic but knows, or
guesses, both addresses and ports. Such an attacker can try to reset a connection or slip data into
it, and only needs a sequence number somewhere inside the window, not the exact one. Long-lived
connections are the most exposed ([RFC 5961 §1.2](https://www.rfc-editor.org/rfc/rfc5961.html#section-1.2)).
The firewall's check stops the segments that miss, before they reach a server that may handle them
badly.

Notice the word in the table: invalid, not dropped. The author of a 2019 netfilter patch states the
principle that connection tracking should not drop packets, so that users can do it through policy
([kernel
commit 3c171f496ef5](https://github.com/torvalds/linux/commit/3c171f496ef57774f8e5d509923372549734877f)).
The design keeps judgment and punishment apart. It also leaves a trap: without a rule for invalid
packets, the judgment has no effect.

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
simplifies: One direction only; real windows scale and move with every acknowledgment.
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
the server's backlog of half-open connections fills, so real clients are refused.

A stateful
firewall in front of the server has the same weakness: every SYN it forwards becomes an entry, held
120 seconds in `SYN_SENT`, or 60 in `SYN_RECV` once it sees the server's reply. In
`firewall-inspection-synproxy`, 2,000 spoofed SYNs in 12 seconds left fw1 holding 2,000 entries in
`SYN_SENT`; with the SYN proxy, the same flood left none.

One defense rests on an idea from 1996 (the end of this section tells the story).
**The server keeps no state for a half-open connection: it encodes what it needs in its SYN-ACK's
sequence number, a SYN cookie, and rebuilds the connection only when a real client's ACK brings the
cookie back.** The nftables SYN proxy below is the same idea, moved from the server
to the firewall.

RFC 4987 §3 lists the defenses: filtering, a bigger backlog, shorter timers, recycling the oldest
half-open connection, a SYN cache, SYN cookies, hybrids of those, and firewalls and proxies. Two
matter for firewalls:

- **SYN cookies** (§3.6): instead of remembering the half-open connection, the server encodes it in
  the initial sequence number of its SYN-ACK and rebuilds it when the ACK returns. The cost: the
  cookie has little room, so TCP options are lost or squeezed (the RFC mentions the maximum segment
  size, selective acknowledgment and timestamps).
- **Firewalls and proxies** (§3.8): something in front of the server finishes the handshake first
  and only then opens one to the server. RFC 4987 notes this may cause problems by altering TCP's
  end-to-end semantics.

The nftables `synproxy` statement is the second built from the first: fw1 answers SYNs with cookies
of its own, keeps nothing, and connects to the server only when a valid ACK proves a real client.
Its options (`mss`, `wscale`, `timestamp`, `sack-perm`) state what the server would have offered.

```show
title: A spoofed SYN against a SYN proxy
text: "The firewall answers the client itself, with a cookie, and keeps nothing for a SYN that never comes back. From a throwaway run of firewall-inspection-synproxy."
simplifies: "Sequence numbers in full, options cut; the proxy's handshake with the server is one step."
scene:
  type: ladder
  parties: [{atk: "attacker, spoofing"}, {cli: client}, {fw: fw1 (synproxy)}, {srv: server}]
  from: "throwaway run of firewall-inspection-synproxy: tcpdump on both sides of fw1, conntrack -L"
simulate:
  - caption: "A spoofed SYN arrives. The raw-priority rule marks it notrack, so conntrack makes no entry, and synproxy takes it. The server never sees it."
    send:
      - {from: atk, to: fw, label: "SYN from 198.51.100.7", color: "#c92a2a"}
    mark: {fw: {text: no entry, tone: ok}}
  - caption: "The client's SYN gets a SYN-ACK from the firewall, not the server. Its sequence number, 2086752500, is the cookie."
    send:
      - {from: cli, to: fw, label: SYN}
      - {from: fw, to: cli, label: "SYN-ACK, cookie 2086752500", at: 0.8}
  - caption: "The client's ACK returns the cookie plus one. It checks out, and only now does the firewall open a connection to the server and track it."
    send:
      - {from: cli, to: fw, label: "ACK 2086752501"}
      - {from: fw, to: srv, label: "SYN, then ACK", color: "#2b8a3e", at: 0.8}
    mark: {fw: {text: tracked, tone: ok}}
```

### The flood that produced the cookie, 1996

Picture an Internet service provider's mail server in September 1996. Its customers' mail programs
connect, and every connection starts with a SYN that the server must remember until the handshake
ends. Then a stream of SYNs arrives from forged addresses that will never finish the handshake. The
server's short list of half-open connections fills, and its real customers can't connect at all.

That happened to Panix, a New York provider: a SYN flood starting on 6 September 1996 shut down its
mail service, and a week later the story was in the national papers. The weakness wasn't new. RFC 4987
§2.1 says Bill Cheswick and Steve Bellovin had found it as early as 1994, and that a description and
a tool were published in *Phrack* magazine in 1996. Experts thought it couldn't be solved: a longer
list, or dropping entries at random, only made a flood cost more, because a forged flood can fill
any fixed limit.

On 16 September 1996 Daniel J. Bernstein pointed out an easy way out: the server needn't remember anything.
His idea was the SYN cookie. He and Eric Schenk worked out the details over the next few weeks, Jeff Weisberg
released an implementation for SunOS in October 1996, and Schenk's for Linux followed in February
1997.

```show
title: The 1996 SYN flood, and the cookie that answered it
text: Step through a mail server whose half-open list fills with forged SYNs, then the same flood against SYN cookies.
simplifies: One forged address stands for thousands, and the server's list of half-open connections is a single chip; the cookie's fields are left out.
stage:
  nodes:
    atk: {at: [40, 40], label: "flood source", kind: host}
    fake: {at: [40, 220], label: "forged address, no host", kind: host}
    srv: {at: [300, 130], label: "mail server", kind: server}
    cli: {at: [560, 130], label: customer, kind: host}
  links: [atk-srv, fake-srv, srv-cli]
start:
  ports: {srv:cli: {text: half-open list empty, tone: ok}}
simulate:
  - caption: SYNs arrive with a forged source address. The server remembers each one and answers the forged address, where nobody will ever reply.
    send:
      - {path: [atk, srv], label: "SYN, forged source", color: "#c92a2a"}
      - {path: [srv, fake], label: SYN-ACK, color: "#868e96", drop: no one there, at: 1.2}
    ports: {srv:cli: {text: half-open list full, tone: bad}}
  - caption: "A customer's SYN finds the list full and is turned away. In September 1996, Panix's mail service was down."
    send:
      - {path: [cli, srv], label: SYN, color: "#1c7ed6", drop: list full}
  - caption: "With SYN cookies the server keeps nothing for a SYN. Its SYN-ACK's sequence number is the cookie."
    send:
      - {path: [atk, srv], label: "SYN, forged source", color: "#c92a2a"}
      - {path: [cli, srv], label: SYN, color: "#1c7ed6", at: 1.2}
      - {path: [srv, cli], label: "SYN-ACK, cookie", color: "#2b8a3e", at: 2.4}
    ports: {srv:cli: {text: nothing kept, tone: ok}}
  - caption: The customer's ACK brings the cookie back, the server rebuilds the connection from it, and the mail gets through while the flood goes on. By 1997 Linux had SYN cookies.
    send:
      - {path: [cli, srv], label: "ACK, cookie + 1", color: "#2b8a3e"}
    ports: {srv:cli: {text: connection open, tone: ok}}
```

## Fragments

An IP packet bigger than a link carries is split into fragments, and only the first carries the TCP
or UDP header. A filter that judges fragments one by one has two old problems (RFC 1858, 1995):
the **tiny fragment attack** makes the first fragment so small that the TCP flags land in
the second, where the filter doesn't look for them, and the **overlapping fragment attack** sends a later
fragment that overwrites header fields of an earlier, harmless-looking one.

Why did filters judge fragments one by one? RFC 1858 gives the reasoning: if the first fragment is
dropped, the destination can never rebuild the packet, so letting the others pass does no harm. It
also explains why remembering the first fragment's verdict isn't a full answer: fragments can arrive out of order,
or travel over a parallel path the filter never sees ([RFC 1858
§2](https://www.rfc-editor.org/rfc/rfc1858.html#section-2)).

The smallest legal first fragment shows how little is needed. It holds eight bytes of TCP header:
enough for both port numbers, but not for the flags. A rule that blocks incoming connection requests
looks for the SYN flag, and in that fragment there is none to find ([RFC 1858
§3.1](https://www.rfc-editor.org/rfc/rfc1858.html#section-3.1)).

Linux avoids both by reassembling before it tracks. The kernel's hook priorities put
defragmentation at -400, ahead of the raw table (-300) and conntrack (-200)
(`include/uapi/linux/netfilter_ipv4.h`), so rules and conntrack see whole packets. The firewall pays
in memory for fragments waiting for their siblings, and a stream of first fragments that never
complete is a way to spend it.

<details class="deeper"><summary>Going deeper: who described the fragment attacks</summary>

G. Paul Ziemba, Darren Reed and Paul Traina described the two attacks in October 1995
([RFC 1858](https://www.rfc-editor.org/rfc/rfc1858.html)).

</details>

```show
title: Two fragment attacks, and why reassembly stops them
text: Step through the two attacks of RFC 1858 against a filter that judges fragments one by one, then the same fragments on Linux.
simplifies: "Two fragments per packet; offsets, sizes and the reassembly timer are left out."
scene:
  type: lanes
  from: "RFC 1858 (1995); Linux include/uapi/linux/netfilter_ipv4.h hook priorities"
  lanes: [{tiny: tiny fragment}, {over: overlapping}]
  slots: [{f1: first fragment}, {f2: later fragment}, {naive: "one-by-one filter"}, {linux: "Linux: defrag at -400"}]
simulate:
  - caption: "Tiny fragment: the first fragment is made so small that it holds the ports but not the TCP flags; they land in the second."
    pins: {now: f1}
    mark: {tiny.f1: {text: "part of TCP header", tone: warn}, tiny.f2: {text: "rest of header", tone: warn}}
  - caption: "A filter that judges fragments one by one looks for the SYN flag in the first fragment only, so its rule against connection requests never sees it."
    pins: {now: naive}
    mark: {tiny.naive: {text: "flags unseen", tone: bad}}
  - caption: "Overlapping fragment: the first fragment looks harmless, and a later one overwrites header fields of it."
    pins: {now: f2}
    mark: {over.f1: {text: "harmless header", tone: info}, over.f2: {text: "overwrites fields", tone: warn}}
  - caption: "The one-by-one filter passed the harmless first fragment; what the receiver rebuilds is a different packet."
    pins: {now: naive}
    mark: {over.naive: {text: "judged the wrong header", tone: bad}}
  - caption: "Linux defragments at priority -400, ahead of the raw table (-300) and conntrack (-200), so rules and conntrack see whole packets. The cost is memory for fragments waiting for their siblings."
    pins: {now: linux}
    mark: {tiny.linux: {text: "whole packet judged", tone: ok}, over.linux: {text: "whole packet judged", tone: ok}}
```

## Both directions, or nothing

conntrack can only judge a conversation it sees in full. If a server's replies take a different path
from its requests, the firewall sees a SYN, never the SYN-ACK, and then an ACK it can't place: the
ACK is invalid, and strict filtering drops the connection. `tshoot-reading-ecmp-and-asymmetry`
explains how paths split; `firewall-inspection-asymmetry` shows the firewall's view: an entry stuck
in `SYN_SENT` with `[UNREPLIED]` and an invalid counter that rises with every retry. Fix the path
(or share state between firewalls), not the firewall: loosening tracking to "fix" asymmetry removes
the window check described above.

Asymmetry isn't a fault of the Internet that someone forgot to repair. When the authors of BCP 38
considered having routers check that a packet's source is reachable back through the interface it
came from, they decided against it, because the number of asymmetric routes would make it
problematic ([RFC 2827 §4](https://www.rfc-editor.org/rfc/rfc2827.html#section-4)). Routing promises that
a packet arrives, not which way its answer returns. Any device that needs both directions has to
arrange that itself.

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

```show
title: A reply that goes around the firewall
text: Step through a connection whose requests cross the firewall while its replies take another path.
simplifies: "One firewall and one other router; the routing that split the paths is not shown (tshoot-reading-ecmp-and-asymmetry)."
stage:
  nodes:
    cli: {at: [40, 130], label: client, kind: host}
    fw: {at: [260, 40], label: firewall}
    rtr: {at: [260, 230], label: "other path"}
    srv: {at: [480, 130], label: server, kind: server}
  links:
    - cli-fw
    - fw-srv
    - srv-rtr
    - rtr-cli
simulate:
  - caption: "The client's SYN crosses the firewall. conntrack makes an entry and waits in SYN_SENT for the reply."
    send:
      - {path: [cli, fw, srv], label: SYN, color: "#e8590c"}
    ports: {fw:srv: {text: SYN_SENT, tone: info}}
  - caption: "The server answers, but its SYN-ACK takes the other path. The firewall never sees it, and its entry stays [UNREPLIED]."
    send:
      - {path: [srv, rtr, cli], label: SYN-ACK, color: "#c2255c"}
    ports: {fw:srv: {text: "[UNREPLIED]", tone: warn}}
  - caption: "The client's ACK reaches the firewall, which can't place it in any state it saw. The ACK is invalid, and strict filtering drops it."
    send:
      - {from: cli, to: fw, label: ACK, color: "#c92a2a", drop: "ct state invalid"}
  - caption: "Every retry raises the invalid counter. Loosening tracking would only remove the window check; the fix is the path, or shared state between firewalls."
    send:
      - {from: cli, to: fw, label: "ACK (retry)", color: "#c92a2a", drop: "invalid +1"}
    ports: {fw:cli: {text: "invalid rising", tone: bad}}
  - caption: "With the path fixed, the SYN-ACK comes back through the firewall, which now sees both directions and tracks the connection as established."
    links: {srv:rtr: down}
    send:
      - {path: [srv, fw, cli], label: SYN-ACK, color: "#2b8a3e"}
    ports: {fw:srv: {text: established, tone: ok}, fw:cli: null}
```

## Helpers and Application Layer Gateways

Some protocols put addresses and ports inside their messages and then open a second connection to
them:

- **File Transfer Protocol (FTP).** The control session on port 21 carries the data connection's
  address and port: `PORT` (active: the server connects back to the client) or the reply to `PASV`
  (passive: the client connects to a port the server names) (RFC 959).
- **Trivial File Transfer Protocol (TFTP).** The client asks on UDP port 69; the server answers from
  a new port (RFC 1350).
- **Session Initiation Protocol (SIP).** Call signaling carries, in its Session Description Protocol
  (SDP) body, the address and port where each phone wants the voice (`voip-reading-sdp-and-rtp`).

A firewall that reads only ports has two bad choices: open wide ranges, or break the protocol. A
**conntrack helper** (an Application Layer Gateway, ALG, in most vendors' words) reads the control
traffic and creates an **expectation**: "a connection from this client to that port is coming".
When it arrives it is `related`, and an `established,related` rule lets it in. The helper's
expectation is narrow: one source, one destination, one port, for a few minutes.

Some clashes need no helper. An FTP client can use passive mode, which turns the data connection into an
outgoing call that the client's firewall allows ([RFC
1579](https://www.rfc-editor.org/rfc/rfc1579.html); the fold below has the story). That is the best kind of fix, one that removes the
need for a helper on the client's side. The server's side still needs one, or a fixed range of
ports.

<details class="deeper"><summary>Going deeper: firewall-friendly FTP</summary>

FTP is older than the firewalls that struggle with it. Its specification, by Jon Postel and Joyce
Reynolds (RFC 959, October 1985), has the server open the data connection back to the client by
default. In February 1994 Steven Bellovin of AT&T Bell Laboratories described the clash:
packet filters in general can't permit incoming calls to random ports. He asked for no protocol
change. The PASV command already existed, so vendors only had to make clients use it, and the data
connection became an outgoing call ([RFC 1579](https://www.rfc-editor.org/rfc/rfc1579.html)).

</details>

A helper is a small parser inside the kernel that acts on what strangers write. A 2011 guide by
netfilter developers and others is plain about it: the system relies on parsing data from the user
or the server, is therefore vulnerable to attack, and must be used with great care ([Leblond and
others, 2011](https://home.regit.org/netfilter-en/secure-use-of-helpers/)).

### Why Linux made helpers explicit

Linux used to attach a helper to every connection on the helper's well-known port. That meant any
traffic to port 21 anywhere, including a server an attacker controls, could ask the firewall to
open related flows. The kernel history:

| Change | Commit | First release |
|---|---|---|
| Automatic helper assignment off by default; the `nf_conntrack_helper` sysctl can still turn it on | 3bb398d925ec (April 2016) | Linux 4.7 |
| A warning logged when a connection would have had a helper under the old behavior | dfe75ff8ca74 | Linux 4.11 |
| The sysctl and module parameter removed: helpers only by explicit rule | b118509076b3 (August 2022) | Linux 6.0 |

The 2016 commit's message points to the "secure way" of explicit rules. In nftables that's a
`ct helper` object and a rule that assigns it, as narrowly as you can write it:

```text
ct helper ftp-standard { type "ftp" protocol tcp }
iifname "eth1" ip daddr 192.168.21.10 tcp dport 21 ct helper set "ftp-standard"
```

```show
title: An FTP helper opens one port, for one client
text: "One passive FTP download through a firewall with an FTP helper, from a throwaway run of firewall-inspection-state."
simplifies: "Login, directory and transfer commands are left out; the client was told to use PASV (curl's default, EPSV, works the same way)."
scene:
  type: ladder
  parties: [{cli: client}, {fw: fw1 (FTP helper)}, {ftp: ftp server}]
  from: "throwaway run of firewall-inspection-state, Task 3: curl -v, conntrack -E expect on fw1"
simulate:
  - caption: "The client logs in on port 21. A rule naming this server gave the connection the FTP helper (helper=ftp)."
    send:
      - {from: cli, to: ftp, label: "login on :21, then PASV"}
    mark: {fw: {text: helper=ftp, tone: info}}
  - caption: "The server replies 227 with its address and port: 117 × 256 + 50 = 30002. The helper reads the reply and expects one connection, from this client only, to port 30002, for 300 seconds."
    send:
      - {from: ftp, to: cli, label: "227 Passive Mode (…,117,50)", pdu: {proto: FTP 227, address: "192,168,21,10", port: "117,50 = 30002"}}
    mark: {fw: {text: "expects :30002, 300 s", tone: warn}}
  - caption: "The client connects to port 30002. It matches the expectation, so it is related; no rule names port 30002. The expectation is gone the moment it is used."
    send:
      - {from: cli, to: ftp, label: "SYN :30002 (related)", color: "#2b8a3e"}
    mark: {fw: {text: "related, used up", tone: ok}}
```

### Why SIP ALGs are often turned off

SIP is the protocol where ALGs are most often the problem. RFC 6314 §3, on NAT traversal for SIP,
says "experience shows they can have an adverse impact on the functionality of SIP". Its reasons:
an ALG can't read signaling sent over Transport Layer Security (TLS), and it needs the signaling
and the media to cross the same device. Voice networks instead put a Session Border Controller
(SBC) at the edge, a device that terminates signaling and rewrites its headers on purpose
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

The table's second row hides an old argument: what can a passive sensor really know? It sees a packet, but not whether the server accepted
it: the server may be out of memory, or treat an odd checksum or an overlapping fragment
differently. An attacker can use the difference, sending the sensor something the server ignores, or
the server something the sensor misses
([Ptacek and Newsham, 1998](https://insecure.org/stf/secnet_ids/secnet_ids.html)).

Standing in the path helps, because the device can refuse what it can't interpret instead of
guessing. It doesn't end the problem: the IPS still has to read a request the way the server will.
The path-traversal example later in this section shows why.

<details class="deeper"><summary>Going deeper: testing what a sensor can miss</summary>

The question of what a passive sensor can know was put by Thomas Ptacek and Timothy Newsham in January 1998.
They tested four popular products, and all were vulnerable
to every attack in the paper ([Ptacek and Newsham,
1998](https://insecure.org/stf/secnet_ids/secnet_ids.html)).

</details>

Suricata does both. As an IPS on Linux it can sit behind nftables' `queue` statement (NFQUEUE: the
kernel hands each packet to Suricata and waits for a verdict) or between two interfaces with
AF_PACKET in IPS copy mode, forwarding only the frames it accepts (Suricata 8.0.8 documentation,
"Setting up IPS/inline for Linux"). `firewall-inspection-ips` does the first, for one zone, after
the firewall policy has run, so Suricata spends its time only on traffic the policy allows.

Content rules must match what the attacker sent, not a cleaned-up version. Suricata keeps both: the
`http.uri` buffer is normalized, `http.uri.raw` is as sent. In the lab, a rule looking for `../` in
`http.uri` missed a path-traversal request that the same rule on `http.uri.raw` dropped.

### Fail open or fail closed

When the IPS stops, what happens to the traffic it was inspecting?

- **Fail closed**: nothing passes until it's back. With NFQUEUE, a queue without a listener drops
  every packet sent to it; AF_PACKET copy mode has no path at all without Suricata.
- **Fail open**: traffic passes uninspected. With NFQUEUE, the `bypass` flag makes the kernel accept
  packets when nobody reads the queue (Suricata's documentation: with bypass it "behaves like
  ACCEPT").

The words come from firewalls, where a device that fails open stops protecting when it crashes. An
attacker who can crash it can then go straight through, so good firewalls are designed to fail
closed ([Ptacek and Newsham, 1998, §2.2](https://insecure.org/stf/secnet_ids/secnet_ids.html)). An
IPS behind a firewall is a softer case: when it fails open, the firewall's own policy still holds,
and only the reading of content is lost.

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

<details class="deeper"><summary>Going deeper: the bridge emulation layer</summary>

The emulation deserves a word, since you will meet it on older systems. The bridge-netfilter code
let the ordinary IP tools process packets that were only being bridged ([ebtables
project](https://ebtables.netfilter.org/)). The effect was that one rule language covered both
cases, and also that rules written for routed traffic could apply to frames that were never routed.

</details>

What a transparent firewall gives up: it sees only traffic that crosses the bridge, so two hosts on the same side never
meet it; it's managed out of band, on an interface of its own; and a misplaced one is as invisible
to traceroute as it is to attackers. `firewall-inspection-transparent` builds one in front of a
server and adds Suricata in AF_PACKET IPS mode on the same wire.

```show
title: A firewall with no address on the wire
text: Step through a transparent firewall placed in front of servers, what it reads and what it never meets.
simplifies: "One bridge firewall and one switch; the nftables rules and the Suricata IPS on the same wire are not drawn."
stage:
  nodes:
    cli: {at: [40, 130], label: client, kind: host}
    rtr: {at: [200, 130], label: gateway}
    tfw: {at: [380, 130], label: "transparent fw"}
    sw: {at: [560, 130], kind: switch}
    srv1: {at: [740, 50], label: server, kind: server}
    srv2: {at: [740, 220], label: "server 2", kind: server}
    mgmt: {at: [380, 270], label: management, kind: host}
  links:
    - cli-rtr
    - rtr-tfw
    - tfw-sw
    - sw-srv1
    - sw-srv2
    - {tfw-mgmt: out of band}
simulate:
  - caption: "The firewall goes into the cable between the gateway and the servers' switch. It has no address on the data path, so no address, route or gateway changes."
    ports: {tfw:rtr: {text: no address, tone: info}, tfw:sw: {text: no address, tone: info}}
  - caption: "It forwards frames like a switch but reads the IP and TCP inside each one. The nftables bridge family filters them, with native connection tracking since Linux 5.3."
    send:
      - {path: [cli, rtr, tfw, sw, srv1], label: "allowed flow", color: "#2b8a3e"}
  - caption: "A frame the policy doesn't allow stops at the bridge. Nobody can reach the firewall itself by address."
    send:
      - {path: [cli, rtr, tfw], label: "denied flow", color: "#c92a2a", drop: "bridge filter"}
  - caption: "Two hosts on the same side never meet it: traffic between the servers stays on the switch."
    send:
      - {path: [srv1, sw, srv2], label: "server to server", color: "#e8590c"}
  - caption: "It is managed out of band, on an interface of its own. It ends invisible to traceroute and to attackers alike, so a misplaced one is hard to find too."
    send:
      - {path: [mgmt, tfw], label: "management", color: "#1c7ed6"}
```

## Summary

- Conntrack checks more than the state. It compares each TCP segment with the sequence numbers and windows it has seen, and it only labels a bad one invalid, so without a rule for invalid packets the check has no effect.
- Every entry has a timer and the table has a maximum size. When it is full, new connections are dropped, which makes the table itself a target.
- A SYN flood fills a server's list of half-open connections, or a firewall's table. SYN cookies and SYN proxies answer without remembering anything.
- A filter that judges fragments one by one can be fooled. Linux reassembles packets before it tracks them or applies rules.
- A stateful firewall needs both directions of a connection. When a reply takes another path, fix the path, not the tracking.
- Helpers read control traffic and expect one narrow connection. Linux now runs them only where a rule assigns them, because they act on what strangers write.
- An IDS watches a copy of the traffic; an IPS stands in the path and can drop. Whether an IPS fails open or closed is a decision for each zone.
- A transparent firewall filters frames without an address, and sees only what crosses it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Window tracking | Checking every segment against the numbers seen in each direction | Window tracking |
| Invalid | Conntrack's label for a segment that doesn't fit; a rule must act on it | Window tracking |
| Timer | The time after which an entry with no matching packets is removed | Timers and the table |
| Half-open connection | A connection whose server is still waiting for the final ACK | SYN floods and SYN proxies |
| SYN cookie | The connection encoded in the SYN-ACK's sequence number, so nothing is remembered | SYN floods and SYN proxies |
| Tiny fragment attack | A first fragment so small that the TCP flags land in the second | Fragments |
| Asymmetric path | Replies that take a different path from the requests | Both directions, or nothing |
| Conntrack helper | A reader of control traffic; most vendors call it an Application Layer Gateway | Helpers and Application Layer Gateways |
| Expectation | A helper's note that one connection is coming, which then counts as related | Helpers and Application Layer Gateways |
| IDS and IPS | Readers of content: one beside the path that alerts, one in the path that can also drop | IDS and IPS |
| Fail open, fail closed | When inspection stops, traffic passes uninspected, or nothing passes | Fail open or fail closed |
| Transparent firewall | Forwards frames like a switch, with no address on the data path | Transparent firewalls |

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
- [RFC 4987](https://www.rfc-editor.org/rfc/rfc4987.html): TCP SYN flooding attacks and common mitigations (§2, §2.1 history: Cheswick and Bellovin 1994, *Phrack* 1996, an ISP's mail servers in September 1996, §3, §3.6, §3.8)
- D. J. Bernstein, ["SYN cookies"](https://cr.yp.to/syncookies.html), the author's page: Panix's mail service shut down by a SYN flood from 6 September 1996 and the press a week later, the problem thought insoluble, large queues and random drops not a solution, 16 September 1996, Eric Schenk, Jeff Weisberg's SunOS implementation (October 1996) and Schenk's Linux one (February 1997), what a SYN cookie encodes (Introduction; SYN floods and SYN proxies)
- [RFC 1858](https://www.rfc-editor.org/rfc/rfc1858.html): security considerations for IP fragment filtering (tiny and overlapping fragments)
- Linux `include/uapi/linux/netfilter_ipv4.h`, `enum nf_ip_hook_priorities`: defragmentation -400, raw -300, conntrack -200 (read from the kernel 6.8 headers in the lab image)
- [Commit 3bb398d925ec, "netfilter: nf_ct_helper: disable automatic helper assignment"](https://github.com/torvalds/linux/commit/3bb398d925ec73e42b778cf823c8f4aecae359ea): first in Linux 4.7
- [Commit dfe75ff8ca74, "netfilter: nf_ct_helper: warn when not applying default helper assignment"](https://github.com/torvalds/linux/commit/dfe75ff8ca74f54b0fa5a326a1aa9afa485ed802): first in Linux 4.11
- [Commit b118509076b3, "netfilter: remove nf_conntrack_helper sysctl and modparam toggles"](https://github.com/torvalds/linux/commit/b118509076b39cc5e616c0680312b5caaca535fe): first in Linux 6.0
- [RFC 959](https://www.rfc-editor.org/rfc/rfc959.html), J. Postel and J. Reynolds, October 1985: FTP, `PORT` and `PASV`
- [RFC 1350](https://www.rfc-editor.org/rfc/rfc1350.html): TFTP
- [RFC 6314 §3](https://www.rfc-editor.org/rfc/rfc6314.html#section-3): NAT traversal practices for SIP, on ALGs
- [RFC 5853](https://www.rfc-editor.org/rfc/rfc5853.html): requirements from SIP Session Border Control deployments
- [NIST SP 800-94, Guide to Intrusion Detection and Prevention Systems (IDPS)](https://csrc.nist.gov/pubs/sp/800/94/final): February 2007
- [Suricata 8.0.8: Setting up IPS/inline for Linux](https://docs.suricata.io/en/suricata-8.0.8/ips/setting-up-ipsinline-for-linux.html): NFQUEUE, `bypass`, AF_PACKET IPS mode
- [Suricata 8.0.8: HTTP keywords](https://docs.suricata.io/en/suricata-8.0.8/rules/http-keywords.html): `http.uri` and `http.uri.raw`
- [Kernel Newbies, Linux 5.3](https://kernelnewbies.org/Linux_5.3#Networking): native connection tracking for the bridge
- [RFC 5961 §1 and §1.2](https://www.rfc-editor.org/rfc/rfc5961.html#section-1): blind attacks on TCP connections, and why the attacker needs only a sequence number inside the window
- [Kernel commit 3c171f496ef5, "netfilter: bridge: add connection tracking system"](https://github.com/torvalds/linux/commit/3c171f496ef57774f8e5d509923372549734877f), Pablo Neira Ayuso, May 2019: conntrack should not drop packets; native bridge tracking, reassembly and refragmentation
- [RFC 1858 §2 and §3.1](https://www.rfc-editor.org/rfc/rfc1858.html#section-2), G. Paul Ziemba, D. Reed and P. Traina, October 1995: why filters looked only at first fragments, and the eight-byte example (Fragments); its authors and date (Introduction, Going deeper: who described the fragment attacks)
- [RFC 2827 §4](https://www.rfc-editor.org/rfc/rfc2827.html#section-4): asymmetric routes and checking the return path
- [RFC 1579](https://www.rfc-editor.org/rfc/rfc1579.html), S. Bellovin, "Firewall-Friendly FTP", February 1994: active FTP against packet filters, and PASV
- Eric Leblond, Pablo Neira Ayuso, Patrick McHardy, Jan Engelhardt and Mr Dash Four, ["Secure use of iptables and connection tracking helpers"](https://home.regit.org/netfilter-en/secure-use-of-helpers/), November 2011: what helpers do and why they need care
- Thomas H. Ptacek and Timothy N. Newsham, ["Insertion, Evasion, and Denial of Service: Eluding Network Intrusion Detection"](https://insecure.org/stf/secnet_ids/secnet_ids.html), Secure Networks, Inc., January 1998: insertion and evasion, the four products tested, §2.2 on failing open and closed
- [ebtables project page](https://ebtables.netfilter.org/): the bridge-netfilter code
