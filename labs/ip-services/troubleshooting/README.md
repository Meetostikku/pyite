# IP services troubleshooting

## Introduction

**What it is.** In this lab nothing new is built. The Internet Protocol (IP) services from the
module's earlier labs are already running on one small network, and users report what they see
going wrong. Your job is to find each cause from evidence, fix it with the smallest change, and
prove the fix from the user's side.

**Where it came from.** Each service here has its own history, told where the module first
introduces it: `services-primer` for the module as a whole, `services-reading-management-plane` for
logins and central accounts, and `services-reading-network-time` for the clocks. What this lab adds
is the troubleshooting loop from `inet-troubleshooting`: reproduce, gather evidence, change one
thing, and test again.

**Where this lab fits.** This is the module's final lab. It draws on `services-nat`,
`services-acls`, `services-device-management` and `services-ptp`, and Part 1 gives the method
before the tickets.

## Before you start

Do the module's earlier labs first: each ticket builds on one of them (see the design table at the
end of the Scenario). You should be able to explain:

- from the Network Address Translation (NAT) lab: source NAT, static NAT and the connection tracking table;
- from the Access Control List (ACL) lab: how a filter is read, and where it is applied;
- from the device management lab: logins through a Remote Authentication Dial-In User Service
  (RADIUS) server, with local accounts as a fallback;
- from the Precision Time Protocol (PTP) lab: the grandmaster, the offset and the path delay.

The troubleshooting loop is the one from `inet-troubleshooting`, if you've done it.

## Scenario

You're on call for a small trading office. Everything here was built in the earlier labs of this
module: the Network Address Translation (NAT) edge, the guest filter, the router logins and the
clocks. Four tickets are waiting, and the change log is empty.

1. **Ticket 1, the trading desk:** "Since last week the partner's market-data service,
   `http://203.0.113.10:8443/`, refuses `tick`. The partner says our agreed address is
   `203.0.113.20`, and they've changed nothing."
2. **Ticket 2, the security audit:** "From the guest Wi-Fi, the auditor opened noc's web page at
   `192.168.2.10`. Guests must reach the Internet and nothing internal. Ping to noc is blocked, so
   the filter looks right to us."
3. **Ticket 3, security operations:** "Someone logged in to r1 as `emergency` this afternoon.
   Remote Authentication Dial-In User Service (RADIUS) was up all day, and that account is only
   for RADIUS outages."
4. **Ticket 4, compliance:** "tick's clock reads about 3 ms ahead of the grandmaster. Our trading
   rules allow 100 µs."

The tickets are independent: work them in any order.

| Node | Role | Addresses |
|---|---|---|
| `pc1` | staff laptop, with `try-login` for password logins to r1 | `192.168.1.10/24` |
| `guest` | a visitor on the guest Wi-Fi | `192.168.3.10/24` |
<!-- only: srl -->
| `r1` | site router (SR Linux): routing, the guest filter, logins | e1-1 `192.168.1.1/24`; e1-2 `10.0.1.0/31` → edge; e1-3 `192.168.3.1/24`; e1-4 `192.168.2.1/24` → sw1 |
<!-- /only -->
<!-- only: frr -->
| `r1` | site router (FRR on Linux): routing, the guest filter (nftables), logins (OpenSSH with Pluggable Authentication Modules, PAM) | eth1 `192.168.1.1/24`; eth2 `10.0.1.0/31` → edge; eth3 `192.168.3.1/24`; eth4 `192.168.2.1/24` → sw1 |
<!-- /only -->
| `edge` | NAT to the Internet (FRR, nftables) | eth1 `10.0.1.1/31`; eth2 `203.0.113.2/24` and `203.0.113.20/32` |
| `web` | the partner, on the Internet | `203.0.113.10/24`: port 8000 "what is my address?", port 8443 market data |
| `sw1` | operations switch (Linux bridge) | — |
| `noc` | RADIUS server and Precision Time Protocol (PTP) grandmaster | `192.168.2.10/24` |
| `tick` | trading server, a PTP slave | `192.168.2.20/24` |

<!-- only: srl -->
The test accounts: `bob` / `bob-lab-pass` on RADIUS (role `viewer`), and the local `emergency` /
`emergency-lab-pass` on r1.
<!-- /only -->
<!-- only: frr -->
The test accounts: `bob` / `bob-lab-pass` on RADIUS (on r1 his login shell gives him the `viewer`
role), and the local `emergency` / `emergency-lab-pass` on r1.
<!-- /only -->

Your design, from the earlier labs:

| Policy | Where you met it |
|---|---|
| The office shares `203.0.113.2`; tick alone has `203.0.113.20`, both ways | `services-nat` |
<!-- only: srl -->
| Guests reach the Internet only (filter `guest-in` on r1 e1-3) | `services-acls` |
| Logins go to RADIUS on noc; the local `emergency` account works only when RADIUS is down | `services-device-management` |
<!-- /only -->
<!-- only: frr -->
| Guests reach the Internet only (chain `guest-in` on r1, for traffic in on eth3) | `services-acls-frr` |
| Logins go to RADIUS on noc; the local `emergency` account works only when RADIUS is down | `services-device-management-frr` |
<!-- /only -->
| tick follows noc, the grandmaster, by PTP | `services-ptp` |

You may change any device, but you may **not** close a ticket by switching a policy off: the
filter stays, the emergency account stays, and so does the shared address.

## Concepts for this lab

This lab teaches no new protocol. It uses the four from the module's earlier labs, and adds a
way to work. `services-reading-netfilter-conntrack`, `services-reading-management-plane` and
`services-reading-network-time` hold the protocol detail if you need a refresher.

### What a failure looks like from outside

The first clue is the exact way something fails. Three outcomes mean three different things:

| What the user sees | What happened on the wire | Where to look |
|---|---|---|
| **refused** at once (`curl` exit 7, "Connection refused") | something answered with a Transmission Control Protocol (TCP) reset, or an Internet Control Message Protocol (ICMP) "unreachable" | a device that received the packet and actively said no: a server, a filter set to reject, or the far end |
| **timeout** (`curl` exit 28, nothing comes back) | the packet, or its answer, was dropped silently | any device on the path in either direction: routes, filters that drop, a missing translation for the reply |
| **wrong answer** (it works, but not as designed) | every device did what it was told | a rule that matched when you didn't expect it to |

A wrong answer is easy to miss, because no device reports an error. Every device believes it did
the right thing.

<details class="deeper"><summary>Going deeper: reading a failure precisely</summary>

**curl's exit codes** name the stage that failed, which is often the whole first clue:

| Exit code | Meaning | What it rules out |
|---|---|---|
| 6 | couldn't resolve the host name | the server itself hasn't been tried yet |
| 7 | couldn't connect to the host and port; a reset or an ICMP unreachable is one way this happens | the path to *something* works; that something said no |
| 28 | operation timed out | the time limit passed before the operation finished |
| 52 | empty reply: the connection opened, then closed with no data | the network delivered both ways; the application didn't answer |
| 56 | failure receiving network data, such as a reset mid-transfer | the connection worked for a while |

`curl -v` prints each stage as it happens (connecting, connected, request sent, response headers),
so the last line before the error says how far the conversation got.

**Where you capture decides what you can prove.** A capture on one interface shows only what
crossed that interface. To tell "dropped on the way out" from "dropped on the way back", capture
at two points, such as the ingress and egress interfaces of the device in the middle, and compare.

Use `-n` so tcpdump doesn't look up names (its own Domain Name System queries can change what
you're measuring), `-c` to stop after a few packets, and a filter tight enough to show only the
conversation you're testing.

**A test is a sample, not a proof.** One protocol, one source and one destination test exactly
that combination. A policy covers many; reproduce the user's own traffic first, then vary one
thing at a time (protocol, port, source) to map where the behavior changes.

</details>

### Every service here decides by reading a list

| Service | The list | How it's read | When it's read |
|---|---|---|---|
| NAT (nftables) | rules in a chain | top to bottom, first match decides | once, for a connection's first packet; later packets follow the connection's row |
<!-- only: srl -->
| filter (SR Linux Access Control List, ACL) | numbered entries | lowest number first, first match decides; no match means the default action | for every packet |
| logins (Authentication, Authorization and Accounting, AAA) | authentication methods, and the settings around them | in order, as configured | for every login |
<!-- /only -->
<!-- only: frr -->
| filter (an Access Control List, ACL, as an nftables chain) | rules in a chain | top to bottom, first match decides; no match means the chain's policy | for every packet |
| logins (Authentication, Authorization and Accounting, AAA, through PAM) | the lines of a PAM file | top to bottom, each line's control word saying what its answer means | for every login |
<!-- /only -->
| PTP (Best Master Clock Algorithm, BMCA) | the fields of each Announce heard | field by field, first difference decides | as Announce messages arrive |

So for a "wrong answer", don't ask "is the right line there?". Ask "which line decided?", and read
the list exactly as the device does, from the top, including what it does when nothing matches.

### Measurements you can trust

Each service leaves evidence of what it decided:

- **NAT:** the conntrack row is the translation that was really applied. Its reply tuple shows the
  address the outside world sees. Rules run once per connection, so a fix only changes *new*
  connections. Old rows keep the old translation until they expire or are deleted.
- **Filters:** a test from the right source, to the right destination and port. "Ping is blocked"
  says nothing about TCP port 80: test the traffic the policy is about.
<!-- only: srl -->
- **Logins:** the RADIUS server's log says whether it answered, and with what. The router's session list says which method let someone in.
<!-- /only -->
<!-- only: frr -->
- **Logins:** the RADIUS server's log says whether it answered, and with what. r1's own
  log, `/var/log/messages`, says whom `sshd` let in and how.
<!-- /only -->
- **Time:** an offset number is a measurement, and measurements have causes besides a wrong clock.
  A PTP offset can come from following an unexpected grandmaster, from timestamping noise, from a
  clock that isn't being steered, or from a path that isn't the same length both ways. Read who
  the parent and grandmaster are, and how the offset and delay behave over time.

### One change at a time

Change one thing, then repeat the user's test. If it didn't help, undo it before you try the next
idea, or you'll end with three changes and no idea which one mattered. And close a ticket only when
the user's own test passes **and** the design still holds: a fix that switches a policy off has
moved the problem, not solved it.

## Part 1 — Rules, order and evidence

### The idea

Every service in this module decides by reading a list in order: NAT rules, filter entries,
login methods, the best master clock algorithm's comparison. So reproduce the symptom first,
from the user's side. Then read the list the way the device reads it, top to bottom, including
what it does when no line says anything, and find the line that actually decided.

It's like checking a train timetable: the question isn't whether your train is listed, it's which
train you'd actually catch from where you stand.

```mermaid
flowchart TD
  A["Reproduce from the user's side"] --> B["What did the device decide?"]
  B --> C["Read its list top to bottom"]
  C --> D["Which line matched first?"]
  D --> E["Change one thing, retest"]
  E --> A
```

| Question | Where | Command |
|---|---|---|
| Which address does the far end see? | any host | `curl -s http://203.0.113.10:8000/` |
| What did edge translate, and how? | `edge` | `nft -a list table ip edge`, `conntrack -L` |
<!-- only: srl -->
| What does the guest filter say? | `r1` | `info / acl acl-filter guest-in type ipv4` |
<!-- /only -->
<!-- only: frr -->
| What does the guest filter say? | `r1` | `nft -a list table inet acl` |
<!-- /only -->
| What did RADIUS answer? | `noc` | `tail /var/log/radius/radius.log` |
<!-- only: srl -->
| How are logins set up? | `r1` | `info / system aaa authentication` |
<!-- /only -->
<!-- only: frr -->
| How are logins set up? | `r1` | `cat /etc/pam.d/sshd`, `cat /etc/pam_radius_auth.conf` |
| Whom did r1 let in? | `r1` | `grep sshd /var/log/messages` |
<!-- /only -->
| What does PTP measure? | `tick` | `pmc -u -b 0 'GET CURRENT_DATA_SET'`, `/var/log/ptp4l.log` |
| Does the packet arrive at all? | any node | `tcpdump -lni <iface> -c 5 <filter>` |

**Predict:** for each ticket, before you look: is the cause more likely on the device the user
complains about, or somewhere between?

<!-- only: srl -->
```show
title: Four services, four places a decision is made
text: Simulated. One normal exchange per service, and where each one leaves its evidence.
tables:
  "Where each decision is recorded":
    columns: [service, decides when, evidence]
    rows: []
simulate:
  - caption: "Start from the user's side. tick asks web's port 8000 which address it sees; that answer is the translation really applied; compare it with the design."
    send:
      - {path: [tick, sw1, r1, edge, web], label: "GET :8000", color: "#e8590c"}
      - {path: [web, edge, r1, sw1, tick], label: "your address is …", color: "#c2255c", at: 2.6}
    tables: {"Where each decision is recorded": {set: [["NAT on edge", "a connection's 1st packet", "conntrack row, reply tuple"]]}}
  - caption: "The guest filter on r1 e1-3 reads its entries for every packet a guest sends. A test proves only the protocol, port and destination it used."
    send:
      - {path: [guest, r1, edge, web], label: "TCP to 203.0.113.10", color: "#e8590c"}
    tables: {"Where each decision is recorded": {set: [["guest-in on r1", "every packet", "a test per kind of traffic"]]}}
  - caption: "A normal login: bob signs in to r1, r1 asks noc by RADIUS, and noc accepts him. noc's log records its answer; r1's session list records which method let him in."
    send:
      - {from: pc1, to: r1, label: "SSH login: bob", color: "#e8590c"}
      - {path: [r1, sw1, noc], label: "Access-Request", color: "#1c7ed6", at: 0.9}
      - {path: [noc, sw1, r1], label: "Access-Accept", color: "#2b8a3e", at: 2.4}
    tables: {"Where each decision is recorded": {set: [["logins on r1", "every login", "radius.log + session list"]]}}
  - caption: "noc, the grandmaster, sends Announce messages; tick compares the fields of each one it hears and follows the best. Its data sets say whom it follows and what it measures."
    send:
      - {path: [noc, sw1, tick], label: "PTP Announce", color: "#1c7ed6"}
    tables: {"Where each decision is recorded": {set: [["PTP on tick", "every Announce", "parent, offset, delay over time"]]}}
  - caption: "The loop for every ticket: reproduce, find the device that decided, read its evidence, change one thing, and repeat the user's own test."
```

```show
title: Where each decision shows, on a healthy run
text: "The same four places, read on the solved lab: what each command printed when everything works as designed."
simplifies: "One line of evidence per service, trimmed; this is the healthy baseline to compare against, not any ticket's answer."
scene:
  type: table
  from: "services-troubleshooting, solved run: curl, conntrack, radius.log and pmc"
tables:
  "healthy evidence":
    columns: [service, read with, healthy run printed]
    rows: []
simulate:
  - caption: "NAT: tick asks web who it is, and edge's row agrees. Compare the reply tuple's address with the design table."
    tables: {"healthy evidence": {set: [["NAT on edge", "curl :8000 on tick", "you are 203.0.113.20 port 54652"]]}}
  - caption: "The guest filter: one test per kind of traffic. Each internal test is its own sample."
    tables: {"healthy evidence": {set: [["guest-in on r1", "TCP tests from guest", "192.168.2.10 port 80: blocked"]]}}
  - caption: "Logins: noc's log says what it answered, and r1's session list which method let someone in."
    tables: {"healthy evidence": {set: [["logins on r1", "radius.log on noc", "Login OK: [bob]"]]}}
  - caption: "PTP: who tick follows, and what it measures. Read the offset and the delay together, and over time."
    tables: {"healthy evidence": {set: [["PTP on tick", "pmc CURRENT_DATA_SET", "offset 1990 ns, delay 18281 ns"]]}}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Four services, four places a decision is made
text: Simulated. One normal exchange per service, and where each one leaves its evidence.
tables:
  "Where each decision is recorded":
    columns: [service, decides when, evidence]
    rows: []
simulate:
  - caption: "Start from the user's side. tick asks web's port 8000 which address it sees; that answer is the translation really applied; compare it with the design."
    send:
      - {path: [tick, sw1, r1, edge, web], label: "GET :8000", color: "#e8590c"}
      - {path: [web, edge, r1, sw1, tick], label: "your address is …", color: "#c2255c", at: 2.6}
    tables: {"Where each decision is recorded": {set: [["NAT on edge", "a connection's 1st packet", "conntrack row, reply tuple"]]}}
  - caption: "The guest filter on r1 reads chain guest-in for every packet that comes in on eth3. A test proves only the protocol, port and destination it used."
    send:
      - {path: [guest, r1, edge, web], label: "TCP to 203.0.113.10", color: "#e8590c"}
    tables: {"Where each decision is recorded": {set: [["guest-in on r1", "every packet", "a test per kind of traffic"]]}}
  - caption: "A normal login: bob signs in to r1, r1's PAM asks noc by RADIUS, and noc accepts him. noc's log records its answer; r1's /var/log/messages records whom sshd let in, and how."
    send:
      - {from: pc1, to: r1, label: "SSH login: bob", color: "#e8590c"}
      - {path: [r1, sw1, noc], label: "Access-Request", color: "#1c7ed6", at: 0.9}
      - {path: [noc, sw1, r1], label: "Access-Accept", color: "#2b8a3e", at: 2.4}
    tables: {"Where each decision is recorded": {set: [["logins on r1", "every login", "radius.log + /var/log/messages"]]}}
  - caption: "noc, the grandmaster, sends Announce messages; tick compares the fields of each one it hears and follows the best. Its data sets say whom it follows and what it measures."
    send:
      - {path: [noc, sw1, tick], label: "PTP Announce", color: "#1c7ed6"}
    tables: {"Where each decision is recorded": {set: [["PTP on tick", "every Announce", "parent, offset, delay over time"]]}}
  - caption: "The loop for every ticket: reproduce, find the device that decided, read its evidence, change one thing, and repeat the user's own test."
```
<!-- /only -->

## Part 2 — Ticket 1: the partner refuses tick

```show
title: How tick should reach the partner
text: "Simulated. tick's request should leave edge as 203.0.113.20, the address the partner allows."
simulate:
  - {path: [tick, sw1, r1, edge, web], label: "GET from 203.0.113.20", color: "#e8590c", at: 0}
  - {path: [web, edge, r1, sw1, tick], label: "welcome: market data", color: "#c2255c", at: 4}
```

Reproduce it, or press **tick asks the partner for market data** in **Tests**:

```bash on:tick
curl -s -m 3 http://203.0.113.10:8443/
curl -s -m 3 http://203.0.113.10:8000/
```

```show
title: tick's request, leaving edge
text: "Live on edge eth2. Run the curl again and look at the source address."
live:
  link: edge:eth2
  filter: tcp port 8443
```

**Predict:** edge has a rule for tick's address. Name two reasons a rule that exists might never
be used.

```bash on:edge
nft -a list table ip edge
conntrack -L -p tcp 2>/dev/null | grep 8443
```

```vendors
junos:
  cmd: show security nat source rule all
  doc: https://networkingdocs.hpe.com/documentation/software/junos-es/junos-es93/junos-es-swcmdref/show-security-nat-source-rule.html
```

**Task 1.** Get `tick` its market data, without changing how the rest of the office reaches the
Internet.

**Close the ticket:** one sentence for the trading desk, and one for your team. Then answer: what
would have caught this before the partner did?

## Part 3 — Ticket 2: guests on the inside

```show
title: What the guest filter should do
text: "Simulated. The policy: the Internet yes, the inside no."
simulate:
  - caption: A guest opens a page on the Internet. r1's filter lets it through to edge and on to web.
    send:
      - {path: [guest, r1, edge, web], label: "TCP to 203.0.113.10", color: "#e8590c"}
  - caption: A guest tries noc's web page. r1 drops it at the guest port, before it's routed.
    send:
      - {path: [guest, r1], label: "TCP to 192.168.2.10", color: "#e8590c", drop: "guest-in"}
```

Reproduce what the auditor did, with every kind of traffic, not just one (also **guest tries the
Internet and the internal networks** in **Tests**):

```bash on:guest
ping -c1 -W1 192.168.2.10
curl -s -m 3 http://192.168.2.10/ ; echo "curl exit $?"
curl -s -m 3 http://203.0.113.10:8000/
```

<!-- only: srl -->
```show
title: Guest traffic at r1
text: "Live on r1 e1-3. Everything guest sends, before the filter decides."
live:
  link: r1:e1-3
  filter: tcp or icmp
```
<!-- /only -->
<!-- only: frr -->
```show
title: Guest traffic at r1
text: "Live on r1 eth3. Everything guest sends, before the filter decides."
live:
  link: r1:eth3
  filter: tcp or icmp
```
<!-- /only -->

**Predict:** ping is blocked but TCP gets through. What does that tell you about *which* entry
each one matched?

<!-- only: srl -->
```on:r1
info / acl acl-filter guest-in type ipv4
info / acl interface ethernet-1/3.0
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
nft -a list table inet acl
```
<!-- /only -->

**Task 2.** Make the guest Wi-Fi reach the Internet and nothing on the internal networks, with
<!-- only: srl -->
`guest-in` still applied to r1 e1-3.
<!-- /only -->
<!-- only: frr -->
`guest-in` still checking everything that arrives on r1's eth3.
<!-- /only -->

**Close the ticket:** one sentence for the auditor, and one for your team. Then answer: why was
"ping is blocked" a misleading test?

## Part 4 — Ticket 3: the emergency account works every day

```show
title: A login while RADIUS is up
text: "Simulated. r1 asks noc first; the local accounts are only for when noc is silent."
simulate:
  - {from: pc1, to: r1, label: "SSH login: emergency", color: "#e8590c", at: 0}
  - {from: r1, to: sw1, label: "Access-Request", color: "#1c7ed6", at: 1.2}
  - {from: sw1, to: noc, label: "Access-Request", color: "#1c7ed6", at: 1.9}
  - {from: noc, to: sw1, label: "Access-Reject", color: "#c92a2a", at: 3.1}
  - {from: sw1, to: r1, label: "Access-Reject", color: "#c92a2a", at: 3.8}
```

<!-- only: srl -->
```show
title: bob and emergency log in, RADIUS up, on a healthy run
text: "tcpdump on noc during two logins from pc1, on the solved lab."
simplifies: "Each RADIUS packet trimmed to its code, id and the attributes that matter; the authenticators and hidden passwords are left out."
scene:
  type: ladder
  from: "services-troubleshooting, solved run: try-login on pc1, tcpdump 4.99 on noc eth1"
  parties: [{pc1: pc1}, {r1: r1}, {noc: "noc (RADIUS)"}]
simulate:
  - caption: "bob logs in. r1 asks noc: an Access-Request on UDP 1812 with his name and the address he came from."
    send:
      - {from: pc1, to: r1, label: "SSH login: bob"}
      - from: r1
        to: noc
        label: "may bob log in? (Access-Request 0x1b)"
        at: 0.6
        pdu: {proto: RADIUS Access-Request, Dest port: "1812", User-Name: bob, Calling-Station: 192.168.1.10}
        tag: [User-Name]
  - caption: "noc answers about a millisecond later: Access-Accept with Nokia's vendor attribute (6527), viewer. noc's log: Login OK: [bob]."
    send:
      - from: noc
        to: r1
        label: "yes, as viewer (Access-Accept 0x1b)"
        pdu: {proto: RADIUS Access-Accept, Vendor: "6527", Attribute 4: viewer}
        tag: [Attribute 4]
    mark: {r1: "bob: method noc, viewer"}
  - caption: "emergency logs in. noc has no such user and answers Access-Reject; ssh tries its second method and gets the same answer."
    send:
      - {from: pc1, to: r1, label: "SSH login: emergency"}
      - {from: r1, to: noc, label: "emergency? (Access-Request 0x1e)", at: 0.6}
      - {from: noc, to: r1, label: "no (Access-Reject 0x1e)", at: 1.2}
      - {from: r1, to: noc, label: "emergency? (Access-Request 0x1f)", at: 1.8}
      - {from: noc, to: r1, label: "no (Access-Reject 0x1f)", at: 2.4}
  - caption: "On the healthy lab the reject is final: pc1 is told Permission denied."
    send:
      - {from: r1, to: pc1, label: "Permission denied"}
    mark: {r1: "emergency refused"}
```

<!-- /only -->
Reproduce it: press **emergency logs in to r1** and **bob logs in to r1** in **Tests**, then
**noc's RADIUS log**. Or:

<!-- only: srl -->
```bash on:pc1
try-login emergency emergency-lab-pass
try-login bob bob-lab-pass "show system aaa authentication session"
```
<!-- /only -->
<!-- only: frr -->
```bash on:pc1
try-login emergency emergency-lab-pass
try-login bob bob-lab-pass "show version"
```
<!-- /only -->

```bash on:noc
tail -n 4 /var/log/radius/radius.log
```

<!-- only: srl -->
```show
title: RADIUS on the wire
text: "Live on r1 e1-4. Access-Request and the answer for each login, on udp 1812."
live:
  link: r1:e1-4
  filter: udp port 1812 or udp port 1813
```
<!-- /only -->
<!-- only: frr -->
```show
title: RADIUS on the wire
text: "Live on r1 eth4. Access-Request and the answer for each login, on udp 1812."
live:
  link: r1:eth4
  filter: udp port 1812 or udp port 1813
```
<!-- /only -->

**Predict:** noc's log says it rejected emergency, and pc1 says emergency got in. Which device
decided to let emergency in, and when?

<!-- only: srl -->
```on:r1
info / system aaa authentication
```
<!-- /only -->
<!-- only: frr -->
```bash on:r1
cat /etc/pam.d/sshd
grep sshd /var/log/messages | tail -n 6
```
<!-- /only -->

**Task 3.** Make r1 refuse the local accounts while RADIUS answers, and still accept them when it
doesn't. bob must keep logging in through RADIUS.

**Close the ticket:** one sentence for security operations, and one for your team. Then answer:
how would you test the fallback without waiting for a real outage?

## Part 5 — Ticket 4: tick's clock is off

```show
title: PTP between noc and tick
text: "Simulated. Sync from the grandmaster, Delay_Req back: the four timestamps."
simulate:
  - {path: [noc, sw1, tick], label: "Sync · t1", color: "#1c7ed6", at: 0}
  - {path: [noc, sw1, tick], label: "Follow_Up (t1)", color: "#1c7ed6", at: 1.2}
  - {path: [tick, sw1, noc], label: "Delay_Req · t3", color: "#e8590c", at: 2.6}
  - {path: [noc, sw1, tick], label: "Delay_Resp (t4)", color: "#c2255c", at: 3.8}
```
<!-- only: srl -->

```show
title: One healthy PTP exchange on tick's cable
text: "tcpdump on tick eth1 in the solved lab: one Sync, its Follow_Up, tick's Delay_Req and noc's Delay_Resp, with the times tcpdump stamped."
simplifies: "Times are tcpdump's, in seconds after the Sync; each message is named from its UDP port and length (IEEE 1588-2008 §13), because tcpdump here doesn't decode PTP."
scene:
  type: ladder
  from: "services-troubleshooting, solved run: tcpdump 4.99 and ptp4l/pmc on tick"
  parties: [{noc: "noc (master clock)"}, {tick: "tick (follows noc)"}]
simulate:
  - caption: "noc multicasts a Sync to 224.0.1.129 port 319, and 75 µs later the Follow_Up on port 320 carrying when the Sync left."
    send:
      - {from: noc, to: tick, label: "the time is now (Sync) :319, 0 µs", pdu: {proto: PTP Sync, Destination IP: 224.0.1.129, Dest port: "319", IP length: "72"}}
      - {from: noc, to: tick, label: "it left at (Follow_Up) :320, +75 µs", at: 0.8}
  - caption: "tick sends its Delay_Req to port 319; noc's Delay_Resp, 82 bytes, comes back 128 µs later with the time it arrived."
    send:
      - {from: tick, to: noc, label: "time me (Delay_Req) :319 +1.051719 s"}
      - {from: noc, to: tick, label: "it came at (Delay_Resp) :320 +1.051847 s", at: 0.8}
  - caption: "tick's ptp4l line: offset 9157 ns, path delay 17760 ns, servo locked (s2). After its first ping, tick to noc measures 0.06 to 0.09 ms round trip on the same cable."
    mark: {tick: "offset 9157 ns, s2"}
  - caption: "pmc: tick's parent is noc, stepsRemoved 1. This is the baseline to hold a measurement up against."
    mark: {noc: "grandmaster, p1 100"}
```
<!-- /only -->

Reproduce it with **tick's PTP state** in **Tests**, or:

```bash on:tick
tail -n 4 /var/log/ptp4l.log
pmc -u -b 0 'GET PARENT_DATA_SET' 'GET CURRENT_DATA_SET'
```

```vendors
junos:
  cmd: show ptp clock
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos13.1/topics/reference/command-summary/show-ptp-clock.html
```

```show
title: PTP on tick's cable
text: "Live on tick eth1. Sync and Follow_Up from noc, Delay_Req from tick."
live:
  link: tick:eth1
  filter: udp port 319 or udp port 320
```

**Predict:** in this lab every node shares one Linux clock, so tick's real offset is zero. What
must be true of the path for PTP to report +3 ms anyway?

Compare PTP's path delay with what ping measures (**tick pings noc** in **Tests**), then look at
every device between noc and tick, including the ones that don't run PTP.

```bash on:tick
ping -c 5 -i 0.2 192.168.2.10
```

```vendors
junos:
  cmd: show ptp port
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/reference/command-summary/show-ptp-port.html
```

**Task 4.** Bring tick's PTP offset back under 100 µs, without changing tick's or noc's PTP
settings.

**Close the ticket:** one sentence for compliance, and one for your team. Then answer: why can't
PTP correct this by itself, however long it runs?

## Implementation notes

- **One shared clock.** All the nodes run on one Linux kernel. `ptp4l` is a wrapper that measures
  and never steers the clock (`services-ptp` explains it). On a healthy path, tick's offset is
<!-- only: srl -->
  software timestamp noise (in one run, 20 readings ranged from 0.2 to 41 µs).
<!-- /only -->
<!-- only: frr -->
  software timestamp noise (in one run, readings ranged from 1 to 13 µs).
<!-- /only -->
- **Logins.** `try-login` on pc1 makes one non-interactive password login over Secure Shell (SSH). In a terminal, just
  type `ssh emergency@192.168.1.1`.
<!-- only: srl -->
- **SR Linux filter counters** stay at zero in the container, so judge the filter by what gets
  through, not by its statistics.
<!-- /only -->
<!-- only: frr -->
- **r1's services.** OpenSSH's `sshd` (the PAM build), the `pam_radius` module from the
  FreeRADIUS project, nftables and BusyBox `syslogd`, set up as in `services-device-management-frr`
  and `services-acls-frr`. bob's `viewer` role is his login shell on r1
  (`/usr/local/bin/vtysh-viewer`, made for these labs); RADIUS only checks his password.
- **Filter counters.** r1's rules have none; add the word `counter` to a rule if you want to see
  how many packets it matched. Judge the filter first by what gets through.
<!-- /only -->
- **Traffic** is a few `curl` requests, logins, pings and PTP's few messages a second.

## Summary

- The exact way something fails is the first clue: refused, a timeout and a wrong answer mean three
  different things.
- A wrong answer is easy to miss, because every device did what it was told and none reports an
  error.
- The services in this module decide by reading a list. Ask which line decided, not whether the
  right line is there.
- Every service leaves evidence of what it decided. Read that evidence before you form a theory.
- A test is a sample, not a proof. Reproduce the user's own traffic first, then vary one thing at a
  time.
- Change one thing, repeat the user's test, and undo the change if it didn't help.
- Close a ticket only when the user's test passes and the design still holds.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Refused | Something received the packet and actively said no | What a failure looks like from outside |
| Timeout | The packet or its answer was dropped silently | What a failure looks like from outside |
| Wrong answer | It works, but not as designed, and no device reports an error | What a failure looks like from outside |
| Exit code | The number curl returns, which names the stage that failed | What a failure looks like from outside |
| Deciding line | The line of a list that settled what the device did | Every service here decides by reading a list |
| Evidence | What a service leaves behind that shows what it decided, such as a row, a log or a state | Measurements you can trust |
| Capture point | The interface you capture on, which limits what the capture can prove | What a failure looks like from outside |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check services-troubleshooting
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check services-troubleshooting-frr
```
<!-- /only -->

## Further consideration

1. Each ticket here passed a quick test that someone ran at the time. What tests, run before a
   change goes live, would show the result from the user's side instead?
2. A partner allowlists one address of yours. What else in your network depends on addresses other
   people have written down, and how would you find out before you change them?
3. Break-glass accounts must work on the worst day of the year. How do you prove they work, and
   prove nobody uses them on an ordinary day?
4. Your clocks must stay within 100 µs. What would you monitor, and where, to know that before an
   auditor tells you?

## Reference

- [RFC 3022 §2 and §4](https://www.rfc-editor.org/rfc/rfc3022.html#section-2): NAT and NAPT operation (Ticket 1)
- [nftables wiki: Performing Network Address Translation](https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_(NAT)): snat, dnat and rule order (Ticket 1)
<!-- only: srl -->
- [SR Linux 25.7 ACL and policy-based routing guide](https://documentation.nokia.com/srlinux/25-7/books/acl-policy-based-routing/access-control-lists.html): ACL entries, sequence order and interface binding (Ticket 2)
<!-- /only -->
<!-- only: frr -->
- [nftables wiki: Simple rule management](https://wiki.nftables.org/wiki-nftables/index.php/Simple_rule_management): listing rules with handles, inserting and deleting them (Ticket 2)
<!-- /only -->
- [RFC 2865 §4](https://www.rfc-editor.org/rfc/rfc2865.html#section-4): RADIUS Access-Request, Accept and Reject (Ticket 3)
<!-- only: srl -->
- [SR Linux 25.7 Configuration Basics: Securing access](https://documentation.nokia.com/srlinux/25-7/books/config-basics/secur-access.html): authentication methods and server groups (Ticket 3)
<!-- /only -->
<!-- only: frr -->
- [pam.conf(5)](https://man7.org/linux/man-pages/man5/pam.conf.5.html): the format of PAM files (Ticket 3)
- [pam_radius](https://github.com/FreeRADIUS/pam_radius): the RADIUS module for PAM and its configuration file (Ticket 3)
<!-- /only -->
- [Wikipedia, Precision Time Protocol](https://en.wikipedia.org/wiki/Precision_Time_Protocol): the best master clock comparison order (priority 1, class, accuracy, variance, priority 2, identity), the equal-transit-time assumption, and that the algorithm ignores link quality (Ticket 4, Concepts)
- [Commission Delegated Regulation (EU) 2017/574](https://www.legislation.gov.uk/eur/2017/574): Annex Table 2, maximum divergence from UTC of 100 µs for members engaged in high-frequency algorithmic trading (Ticket 4); this is the retained UK text, and later EU rules may differ
- [linuxptp ptp4l documentation](https://linuxptp.nwtime.org/documentation/ptp4l/): `ptp4l` and `pmc` (Ticket 4); the default delay request-response (E2E) mechanism and delayAsymmetry
- [Everything curl, exit codes](https://everything.curl.dev/cmdline/exitcode.html): what each exit code means (Concepts fold)
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): -n (no name conversion) and -c (stop after a count) (Concepts fold)
- [nft(8) manual](https://www.netfilter.org/projects/nftables/manpage.html): once a NAT rule matches, all future packets of the connection are translated without re-examining the rules (Concepts)
