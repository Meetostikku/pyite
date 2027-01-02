# Logging what the firewall drops

## Introduction

**Recap.** The firewall series began in `security-firewalls-stateful`, with where packet filters and
netfilter came from. By now fw has a zone policy with a default deny (`security-firewalls-zones`)
and a published web server (`security-firewalls-nat`).

**The problem.** A drop is evidence: a scan, a misconfigured application, a compromised host trying
to reach somewhere it shouldn't. A firewall that drops silently hides all three. Logging answers
"what did we block, from whom, when", which is the first question in an incident and the first one a
help desk asks when "the network blocks my app". Whether to log every drop is a real trade-off,
and Concepts gives what the firewall guidance says about it.

**Where this lab fits.** The last of four labs in the firewall series. You log what fw's policy
drops, at a limited rate, and record each new connection to the published server. The detection
series, from `security-detection-mirroring`, watches the traffic a firewall allows, and
`security-detection-central-logging` collects logs in one place.

## Before you start

- "Zones and default deny", the second lab in this series: fw's forward chain, the zones map and the
  drop policy at its end.
- The third lab, on Network Address Translation (NAT) and the firewall: the published web server, and why the filter sees its
  translated address.

## Scenario

fw has a zone policy, a published web server and a default deny. It drops packets all day, and
nobody knows which. In this lab you make fw report what its policy drops, at a rate that can't
flood the firewall or the person reading, and record each new connection to the published server.

| Node | Zone | Address |
|---|---|---|
| `pc1` | inside | `192.168.1.10` |
| `web` | demilitarized zone (DMZ) | `192.168.2.10`, published by Destination Network Address Translation (DNAT) as `203.0.113.1` port 80 and 2222 |
| `fw` | all | `192.168.1.1`, `192.168.2.1`, `203.0.113.1` |
| `inet` | outside | `203.0.113.10` (the attacker) |

## Concepts for this lab

### Why log drops

Whether to log every drop is a real trade-off, and the National Institute of Standards and
Technology (NIST) firewall guide, Special Publication (SP) 800-41, says so plainly. Some
administrators don't log all denied inbound traffic, because scans and probes are so many and need
no action. Others log them to spot a pattern that warns of a coming attack.

SP 800-41 leaves the choice to each network, and recommends keeping logs both on the firewall and in
a central log management system
([NIST SP 800-41 Rev. 1 §5.2.3](https://csrc.nist.gov/pubs/sp/800/41/r1/final)).

This lab takes the middle road: log drops, but at a limited rate, and log only the start of each
published connection rather than every packet.

### The log statement

In nftables, `log` is a statement inside a rule, not a verdict: it records the packet and the rule
carries on (to `drop`, `accept`, or the next rule). Its options:

| Option | What it does | Here |
|---|---|---|
| `prefix "..."` | a label at the start of each log line, to tell rules apart | `"fw-drop "`, `"dmz-new "` |
| `group N` | send the packet to netfilter log (NFLOG) group N, a queue a program reads, instead of the kernel log | `1`, `2` |
| `level` | syslog level when logging to the kernel log | not used with `group` |

Why a group, not the kernel log? The kernel log in a container is the shared host's log. A lab
node can't read it and shouldn't fill it. A group is delivered to whichever program listens. Here
that is `tcpdump -i nflog:1`. On a real firewall it is often `ulogd`, which writes files or sends
syslog.

<details class="deeper"><summary>Going deeper: kernel log lines, NFLOG and ulogd</summary>

Without `group`, `log` writes a text line to the kernel log, at the syslog level given by `level`
(default `warn`). In a lab node that log also stays empty for a second reason. By default only the
host's own network namespace may log packets to the kernel log, unless
`net.netfilter.nf_log_all_netns` is `1`. The kernel documentation gives the reason: to stop
containers flooding the host's log.

With `group N`, the packet is sent over netlink to whichever program has bound that group. Two
options tune the cost: `snaplen` sets how many bytes of each packet are copied, and
`queue-threshold` how many packets the kernel queues before passing them up.

On a real firewall the listener is often **ulogd**, the netfilter project's logging daemon. It reads
packets from NFLOG and flows from conntrack, and writes them to text formats (comma-separated values,
Extensible Markup Language (XML), the kernel's log line format) or to an SQLite, MySQL or PostgreSQL
database, from where a collector can pick them up.
</details>

### Rate limits

A log rule in front of a default deny sees every dropped packet. A port scan or a flood is thousands
of drops a second, and logging each one costs the firewall Central Processing Unit (CPU) time, disk,
and the reader's attention.

`limit rate 10/minute burst 5 packets` is a **token bucket**. It holds up to 5 tokens and refills
one every 6 seconds. Each logged packet spends one. Packets over the limit skip the log statement
but still meet the drop policy.

```mermaid
flowchart TD
  P[packet nobody accepted] --> L{token left in the bucket?}
  L -- yes --> G[count, log to group 1, spend a token]
  L -- no --> S[skip the log]
  G --> D[policy drop]
  S --> D
```

<details class="deeper"><summary>Going deeper: the token bucket in numbers, and per-source limits</summary>

`limit rate 10/minute burst 5 packets` keeps one bucket for the rule. A token is added every
60 / 10 = 6 seconds, and the bucket never holds more than 5. A packet that finds a token takes it
and matches; one that doesn't, doesn't match. So a quiet minute refills the bucket, a burst of 5 gets
logged at once, and a long scan is logged at a steady 10 a minute.

One bucket for the whole rule means one noisy source can use up the log for everyone (the Security
lens returns to this). nftables can keep a bucket *per source address* with a dynamic set:

```text
set logsrc { type ipv4_addr; timeout 60s; flags dynamic; }
update @logsrc { ip saddr limit rate 2/minute } log prefix "fw-drop " group 1
```

Each matching packet adds (or refreshes) an element for its source address, with its own limiter.
So a scan from one address can't use up the allowance of another. `limit rate over …` matches the
traffic *above* a rate instead. Followed by `drop`, it turns a log limit into a flood limit.
</details>

## Part 1 — Log the default deny

In this Part you log what the default deny drops, with a rate limit so a scan can't flood the log. Step through a scan meeting that limit:

```show
title: A scan meets a rate-limited log
text: "Eight SYNs arrive; five are logged, all eight are dropped. Run Test your defense: Port scan of pc1 to watch the real SYNs arrive at fw from inet."
live: {link: "fw:eth3", filter: "TCP", match: "SYN", color: "#c92a2a"}
start:
  ports:
    fw:eth3: {text: "bucket: 5", tone: ok}
simulate:
  - caption: inet sends a SYN to pc1 port 21. No zone pair accepts it; the log rule has a token, so it logs to group 1, then the policy drops it.
    send:
      - {from: inet, to: fw, label: "SYN → pc1:21", color: "#c92a2a", drop: "logged, dropped"}
    ports: {fw:eth3: {text: "bucket: 4", tone: ok}}
  - caption: Four more SYNs spend the other four tokens. Each one is logged and dropped.
    send:
      - {from: inet, to: fw, label: "SYN → pc1:22", color: "#c92a2a", drop: "logged, dropped"}
      - {from: inet, to: fw, label: "SYN → pc1:23", color: "#c92a2a", at: 0.4, drop: "logged, dropped"}
    ports: {fw:eth3: {text: "bucket: 0", tone: warn}}
  - caption: The bucket is empty. The remaining SYNs are dropped without a log line until a token refills, 6 seconds later.
    send:
      - {from: inet, to: fw, label: "SYN → pc1:3389", color: "#c92a2a", drop: "dropped, not logged"}
```

```show
title: What group 1 received during the scan
text: "Step through this lab's own run of Task 1: the listener on fw, then the lines it printed while the scan's eight SYNs arrived."
simplifies: "The real tcpdump output from this lab's test run, unchanged. The counter on the log rule and the five SYNs that were not logged print nothing here, so they are in the captions."
scene: {type: terminal, host: "root@fw", prompt: "#", from: "security-firewalls-logging, Task 1 on fw (README sample output)"}
simulate:
  - caption: "tcpdump listens on nflog:1, the group the log rule sends to. Each packet it gets is a whole packet that the policy is about to drop."
    run:
      cmd: timeout 20 tcpdump -lni nflog:1
      out: |
        listening on nflog:1, link-type NFLOG (Linux netfilter log messages), snapshot length 262144 bytes
      hl: {"nflog:1": info}
  - caption: "The scan's first SYNs, to pc1's ports 21, 22 and 23, each logged with its addresses, ports and flags. All three came within a fraction of a millisecond."
    run:
      cmd: ""
      out: |
        04:09:36.414443 IP 203.0.113.10.40001 > 192.168.1.10.21: Flags [S], seq 0, win 8192, length 0
        04:09:36.414589 IP 203.0.113.10.40001 > 192.168.1.10.22: Flags [S], seq 0, win 8192, length 0
        04:09:36.414592 IP 203.0.113.10.40001 > 192.168.1.10.23: Flags [S], seq 0, win 8192, length 0
      hl: {"192.168.1.10.21": warn, "192.168.1.10.22": warn, "192.168.1.10.23": warn}
  - caption: "Nothing more: the bucket had only three tokens left, because packets just before had spent the other two. The other five SYNs, to ports 25 to 8080, met the drop policy without a log line. Every one of the eight was dropped."
```

**Predict.** The scan in **Tests** sends eight synchronize (SYN) packets in under a second. The card
started with a full bucket of five tokens. In your own run, could you see fewer than five log lines?
Why?

**Task 1.** Append a rate-limited, counted log rule to the end of fw's forward chain, so it sees
exactly the packets the policy is about to drop:

```bash on:fw
nft add rule inet fw forward limit rate 10/minute burst 5 packets counter log prefix '"fw-drop "' group 1
nft list chain inet fw forward
```

```vendors
junos:
  cmd: |
    # SRX: a deny policy logs its denied connections with log on session-init
    set security policies from-zone untrust to-zone trust policy deny-all match source-address any
    set security policies from-zone untrust to-zone trust policy deny-all match destination-address any
    set security policies from-zone untrust to-zone trust policy deny-all match application any
    set security policies from-zone untrust to-zone trust policy deny-all then deny
    set security policies from-zone untrust to-zone trust policy deny-all then log session-init
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/security-policies/security-policies.pdf
```

Listen on group 1 in one terminal on fw, then run **Test your defense: Port scan of pc1** in **Tests**:

```bash on:fw
timeout 20 tcpdump -lni nflog:1
```

```vendors
junos:
  cmd: show security log
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.1x47/topics/reference/command-summary/show-security-log.html
```

```text
listening on nflog:1, link-type NFLOG (Linux netfilter log messages), snapshot length 262144 bytes
04:09:36.414443 IP 203.0.113.10.40001 > 192.168.1.10.21: Flags [S], seq 0, win 8192, length 0
04:09:36.414589 IP 203.0.113.10.40001 > 192.168.1.10.22: Flags [S], seq 0, win 8192, length 0
04:09:36.414592 IP 203.0.113.10.40001 > 192.168.1.10.23: Flags [S], seq 0, win 8192, length 0
```

### What happened

Each line is a whole packet, as tcpdump would show it from a capture. NFLOG hands the listener the
packet itself: source and destination address, ports, flags.

All eight SYNs were dropped, but only as many were logged as the bucket had tokens. That is five on
a fresh bucket, and fewer if something spent tokens just before (here, three). `nft list chain inet
fw forward` shows the counter on the log rule, which counts the packets that were logged.

The order matters. The log rule is last, after the zone map, so accepted traffic never reaches it. If
it were first, it would log everything, accepted or not.

```quiz
question: "Eight SYNs arrive in under a second and the rule is limit rate 10/minute burst 5 packets. How many are dropped?"
choices:
  - text: "All eight; the limit only decides how many get logged"
    correct: true
    why: "Packets over the limit skip the log statement but still meet the drop policy."
  - text: "Five; the other three get through"
    why: "The limit doesn't accept anything; nothing in the chain accepts these SYNs."
  - text: "Three, the ones over the limit"
    why: "Every one of them reaches the drop policy, logged or not."
```

## Part 2 — Log the start of each published connection

### The problem

Drops tell you what was stopped. For the published server you also want what was *allowed*: who
opened a connection, and when. Logging every packet is far too much. Logging the first packet of
each connection (`ct state new`) gives one line per connection. That is what session logs on
commercial firewalls record.

```show
title: One log line per connection
text: "Only the first packet of the flow is new. Run inet fetches the published page to watch every real packet of the connection arrive at fw."
live: {link: "fw:eth3", filter: "HTTP"}
simulate:
  - caption: inet's SYN to 203.0.113.1:80 is DNATed, enters outside_to_dmz as new, is logged to group 2, and accepted.
    send:
      - {path: [inet, fw, web], label: "SYN (new: logged)", color: "#1c7ed6"}
  - caption: Every later packet of the connection is established; the forward chain accepts it before the zone map, so nothing more is logged.
    send:
      - {path: [web, fw, inet], label: "SYN-ACK (established)", color: "#c2255c"}
      - {path: [inet, fw, web], label: "GET / (established)", color: "#e8590c", at: 0.8}
```

**Predict.** Which destination address will the logged packet show, `203.0.113.1` or
`192.168.2.10`?

**Task 2.** Rebuild the outside-to-DMZ chain with a session-start log rule first:

```bash on:fw
nft flush chain inet fw outside_to_dmz
nft add rule inet fw outside_to_dmz ct state new counter log prefix '"dmz-new "' group 2
nft add rule inet fw outside_to_dmz ip daddr 192.168.2.10 tcp dport 80 accept
nft add rule inet fw outside_to_dmz ip saddr 203.0.113.10 ip daddr 192.168.2.10 tcp dport 22 ct status dnat accept
```

Listen with `timeout 20 tcpdump -lni nflog:2` on fw and run **inet fetches the published page**.

```text
04:09:46.331579 IP 203.0.113.10.53370 > 192.168.2.10.80: Flags [S], seq 4069102595, win 56760, options [mss 9460,sackOK,TS val 4035764564 ecr 0,nop,wscale 7], length 0
```

### What happened

One line for one connection, and the destination is `192.168.2.10`. The log statement sits in the
forward chain, after prerouting's DNAT, so it sees the translated packet.

That is useful: you see which server got the connection. It is also a trap: to match a log line
with what the client saw, you need the conntrack entry or the NAT rules. The SYN carries the
client's Transmission Control Protocol (TCP) options too. They are sometimes enough to tell an
operating system or a scanning tool apart.

```quiz
question: "Why does the dmz-new rule log once per connection, not once per packet?"
choices:
  - text: "Only the first packet is new; later packets are established and accepted before the zones map sends anything to outside_to_dmz"
    correct: true
    why: "The established rule comes first in the forward chain."
  - text: "The log statement removes duplicates"
    why: "The log statement records every packet that reaches it; it has no memory."
  - text: "The rate limit stops the repeats"
    why: "This rule has no limit; it simply never sees the later packets."
```

<details class="deeper"><summary>Going deeper: logging the end of a connection with conntrack events</summary>

A packet log can only describe the packet it sees. conntrack knows more: when a flow starts, how it
changes and when it ends. The kernel reports these as **events**: `conntrack -E` displays them as they
happen, and `-e NEW,UPDATES,DESTROY` chooses which kinds. ulogd can record them too.

Two sysctls make the end-of-flow event useful. `net.netfilter.nf_conntrack_acct=1` adds packet and
byte counters for each direction, and `net.netfilter.nf_conntrack_timestamp=1` adds start and stop
times. Both are off by default. With them on, the end-of-flow event becomes a flow record: both
directions' addresses and ports (before and after NAT, as in `conntrack -L`), duration, and packets
and bytes each way.

Routers export similar flow records with Internet Protocol (IP) Flow Information Export (IPFIX),
defined in Request for Comments (RFC) 7011.
</details>

## Summary

- A drop is evidence of a scan, a misconfigured application or a compromised host. A firewall that
  drops silently hides all three.
- In nftables, logging is a statement, not a verdict: the packet is recorded and the rule carries on.
- A log group sends packets to whichever program listens on it, instead of filling the kernel log.
- A rate limit is a token bucket. Packets over the limit skip the log line but still meet the drop
  policy, so the limit changes what is logged and never what is dropped.
- You put a limited, counted log rule at the end of the forward chain, where only packets about to be
  dropped reach it, and watched a scan arrive.
- You logged only the first packet of each published connection, which gives one line per connection.
  It shows the translated address, because the filter runs after destination NAT.
- One bucket for the whole rule means one noisy source can use up the log for everyone.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Log statement | the part of a rule that records the packet and lets the rule carry on | The log statement |
| Prefix | a label at the start of a log line that tells rules apart | The log statement |
| NFLOG group | a numbered queue of packets that a program reads, instead of the kernel log | The log statement |
| Token bucket | a limit that spends one token per logged packet and refills at a fixed rate | Rate limits |
| Burst | how many tokens the bucket holds, so how many packets can be logged at once | Rate limits |
| Session-start log | one line for the first packet of each connection | Part 2 — Log the start of each published connection |
| ulogd | the netfilter project's logging daemon, which writes packets from a group to files or a database | Kernel log lines, NFLOG and ulogd (fold) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-firewalls-logging
```

## Security lens

- An attacker who knows you log drops at 10 a minute can spend your bucket with noise, then do the
  real thing unlogged. Counters (`counter` on the policy path) still count every packet.
- Logs on the firewall itself are lost when the firewall is; ship them to a collector the attacker
  can't reach. `security-detection-central-logging` sets one up with rsyslog.
- Notice a scan by the pattern: one source, many destination ports, in seconds. An intrusion
  detection system does this matching for you; `security-detection-rules` writes a rule for a SYN
  scan.

## Further consideration

1. Which drops are worth a log line on a busy Internet-facing firewall, and which would you only count?
2. Session-start or session-end logging: which one tells you how much data left the network, and why?

## Reference

- [nftables wiki: Logging traffic](https://wiki.nftables.org/wiki-nftables/index.php/Logging_traffic): `log prefix`, `group`, levels (Parts 1–2)
- [nftables wiki: Rate limiting matchings](https://wiki.nftables.org/wiki-nftables/index.php/Rate_limiting_matchings): `limit rate … burst` (Part 1)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html) and [pcap-linktype(7)](https://www.tcpdump.org/linktypes.html): reading `nflog:N` (LINKTYPE_NFLOG) (Part 1)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `log` options `level`, `group`, `snaplen`, `queue-threshold`; `limit … over` (folds)
- [conntrack(8)](https://manpages.debian.org/trixie/conntrack/conntrack.8.en.html): `-E`, `-e` event mask (fold)
- [Linux kernel: netfilter sysctl](https://docs.kernel.org/networking/netfilter-sysctl.html): `nf_log_all_netns` (fold)
- [Linux kernel: nf_conntrack sysctl](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_acct`, `nf_conntrack_timestamp` (fold)
- [nftables wiki: Meters](https://wiki.nftables.org/wiki-nftables/index.php/Meters): per-key limits with dynamic sets (fold)
- [RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html): IPFIX (fold)
- [ulogd](https://www.netfilter.org/projects/ulogd/): the NFLOG daemon real firewalls use (Concepts)
- [NIST SP 800-41 Rev. 1, Guidelines on Firewalls and Firewall Policy (September 2009), §5.2.3](https://csrc.nist.gov/pubs/sp/800/41/r1/final): what to log, logging denied scans or not, local and central logs (Concepts)
