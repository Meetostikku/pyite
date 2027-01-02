# Firewall troubleshooting

## Introduction

**What the problem is.** On a site with several firewalls, a broken flow can fail at any of them,
and a flow that passes when it shouldn't can slip through any of them too. A firewall's
verdict depends on more than its rule base, so the cause can sit in any part of it. Troubleshooting
is following the flow until you find the firewall, and the part of it, that made the difference,
then fixing it without weakening the design.

**Where it came from.** `firewall-primer` tells how firewalls began, with one gateway that rejects
everything unless someone permits it. A site grows many such decisions, in layers, and this lab
works with all of them at once.

**Where this lab fits.** This is the last lab of the module. It runs a trimmed copy of the site from
the `site` series (`firewall-site-edge` to `firewall-site-evidence`), some months later, and brings
together what the `policy` and `inspection` series taught. Four tickets wait in the Scenario.

## Before you start

- `firewall-site-edge`, `firewall-site-pair` and `firewall-site-internal`: the site, its zones, the edge pair with keepalived and conntrackd, and `fw-core`. This lab runs a trimmed copy of that site.
- `firewall-inspection-state` and `firewall-inspection-ips`: connection tracking, the File Transfer Protocol (FTP) helper, and Suricata inline on a netfilter queue with its fail mode.
- `firewall-policy-ipv6`: one rule base for both Internet Protocol (IP) versions, and what a table family is.
- `firewall-policy-review`: hit counters, and what a counter of zero does and doesn't prove.

## Scenario

The site from the `firewall-site` series has been running for a few months. It grew a file server, `ftp1`, and a direct link to a partner company, and the team cleaned up the rule bases after a review. This week four tickets came in. The change log says only: "Monday: edge pair configuration files tidied up", "Tuesday: partner link CHG-2207 live", "Wednesday: `fw-core` rule-base clean-up after the review (finding F-07 closed)".

1. **Ticket 1, the service desk:** "We tested a failover of the edge pair on Tuesday. Every long download the staff had running died and started again from zero. The pair is supposed to make a failover invisible."
2. **Ticket 2, the staff:** "Since Wednesday the FTP client logs in to `ftp1`, but listing a folder or downloading a file just hangs."
3. **Ticket 3, the partner's security team:** "Our penetration test from 2001:db8:50::10 connected to your database server on port 5432 over IPv6. We were told we could reach your orders interface only."
4. **Ticket 4, the web team:** "Every night at 02:00 the outside monitoring loses the public web site for a while, then it comes back. Nobody is working at that time."

| Zone | Hosts | Addresses | Firewall |
|---|---|---|---|
| outside | `inet` (the provider's router), `ext1` (a customer) | `ext1` 198.51.100.10, 2001:db8:e1::10 | the edge pair `fw-a`, `fw-b` |
| demilitarized zone (DMZ) | `web1` (the public web site) | 172.16.20.10, 2001:db8:1:20::10; published as 192.0.2.80 | the edge pair |
| transit | none | 10.0.0.0/24, 2001:db8:1::/64; the pair's gateway address is .1 / ::1 | between the pair and `fw-core` |
| staff | `staff1` | 10.1.10.10, 2001:db8:1:110::10 | `fw-core` |
| partner | `partner1` (the partner company) | 192.168.50.10, 2001:db8:50::10 | `fw-core` |
| app, db | `app1` (the orders interface, tcp/8080), `db1` (the database, tcp/5432) | 10.2.10.10, 10.2.20.10 and 2001:db8:1:210::10, 2001:db8:1:220::10 | `fw-core` |
| files | `ftp1` (FTP, IPv4 only) | 10.2.30.10 | `fw-core` |
| mgmt | `admin1` (the jump host) | 10.9.10.10, 2001:db8:1:910::10 | `fw-core` |

`fw-a` and `fw-b` share the gateway addresses on the outside, DMZ and transit segments with the Virtual Router Redundancy Protocol (VRRP), from keepalived. `fw-a` normally holds them. conntrackd copies connection state between the two over their own link, `eth9`. Suricata, an intrusion prevention system (IPS), inspects the traffic between the Internet and the DMZ on both. The addresses are documentation ranges (Request for Comments (RFC) 5737 and RFC 3849) and private networks.

The design you must keep is the site's written plan, `/root/plan/README.txt` and `flows.txt` on `admin1` (a copy is in `/opt/assess/plan` on every host). You may change anything on the three firewalls. You may not close a ticket by weakening the plan:

- The state sync stays on the pair link, and neither firewall adopts a session it has no state for.
- No port range is opened for FTP.
- The partner keeps its access to `app1`, over IPv4 and IPv6, and nothing more.
- The IPS stays inline on the DMZ path of both firewalls.

### What's real here, and what isn't

- **Everything on the firewalls is real.** nftables, connection tracking, keepalived, conntrackd and Suricata run on the lab virtual machine's (VM's) kernel, as in the series. The faults behind the tickets are real, and the lab's checks test the running site.
- **The servers are small stand-ins.** `web1` is a Python web server, `db1`'s port 5432 is a listener that only accepts the connection, and tcp/22 on most nodes is a stand-in that echoes or prints the node's name.
- **"Every night" is a cron job.** The IPS rule update runs from root's crontab at 02:00 on `fw-a` and `fw-b`. You don't have to wait: **The nightly IPS rule update** in **Tests** runs the same job now. The lab has no Internet, so a fixed 20-second pause in the job stands in for fetching the rule archive.
- **The tickets and the change log are a story.** The people and the dates are invented.

## Concepts for this lab

This lab teaches no new tool. It adds a way to work when a flow through several firewalls breaks, or passes when it shouldn't.

### Follow the flow, zone by zone

A flow from `staff1` to `web1` crosses two firewalls: `fw-core`, then whichever of `fw-a` and `fw-b` holds the gateway address. The reply comes back the same way. Each firewall makes its own decision, from its own rules and its own connection-tracking table. So the first question is never "what's wrong with the rules?". It is "which firewall, on which interface, decides this packet?".

Write the path down before you look at any rule. For every hop, name the zone the packet comes from and the zone it goes to. Then go hop by hop and ask three things: did the packet arrive, which base chain and rule matched it, and did it leave on the other side?

```show
title: "Follow one flow, firewall by firewall"
text: "Step through the questions to ask at each firewall a flow crosses. The arrows mean 'ask here next'."
simplifies: "One generic flow through two firewalls; the questions are the same for any flow, in either direction."
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: client}
    fw1: {at: [250, 130], icon: "🧱", label: first firewall}
    fw2: {at: [460, 130], icon: "🧱", label: second firewall}
    server: {at: [670, 130], kind: server, label: server}
  links:
    - client-fw1
    - fw1-fw2
    - fw2-server
simulate:
  - caption: "Write the path first: the client's zone, each firewall on the way, the server's zone. The plan says which pairs of zones may talk."
    send: [{from: client, to: fw1, label: "path?", color: "#1c7ed6"}]
  - caption: "At the first firewall: did the packet arrive (a capture on the inside interface), which chain and rule matched (the counters), did it leave (a capture on the far side)?"
    send: [{from: fw1, to: fw2, label: "1", color: "#1c7ed6"}]
  - caption: "The same three questions at the second firewall. The first hop where the answer differs from the plan is where the ticket lives."
    send: [{from: fw2, to: server, label: "2", color: "#1c7ed6"}]
  - caption: "Then follow the reply back. A reply takes the same firewalls only if the routing says so, and each one must find the session in its table."
    send: [{from: server, to: fw2, label: "reply", color: "#e8590c"}, {from: fw2, to: fw1, label: "reply", color: "#e8590c", at: 0.4}]
```

### Counters before rules

Reading a rule base from the top tells you what someone meant. The counters tell you what happened. Every firewall here counts the two ways nftables throws a packet away without saying so:

| Counter | In which chain | What a rise means |
|---|---|---|
| `ct state invalid counter ... drop` | `forward` and `input` | connection tracking judged the packet impossible for any session it knows, for example a mid-session Transmission Control Protocol (TCP) segment with no session in the table (`firewall-inspection-state`) |
| `counter ... comment "dropped by policy"` | last rule of `forward` and `input` | the packet matched no accept rule, and the chain's `policy drop` takes it |

And there is a third case, the packet that **never arrived**: no counter moves, and a capture on the incoming interface stays empty. Then the problem is before this firewall, in the routing or on another firewall.

So the habit is: reset nothing, note the counters, send one test, read the counters again. The counter that moved tells you which kind of drop you have, and a capture tells you whether the packet arrived. Only then read the rules around the counter that moved. A counter of zero proves only that nothing reached that rule since the rule set was loaded; it proves nothing about traffic that was dropped earlier, by another chain (`firewall-policy-review`).

```show
title: "Three ways a packet goes missing"
text: "Simulated. Step through how to tell an invalid drop, a policy drop and a packet that never arrived apart."
simplifies: "One firewall and one test packet; a real investigation repeats this at every firewall on the path."
stage:
  nodes:
    test: {at: [40, 130], kind: host, label: one test}
    fw: {at: [280, 130], icon: "🧱", label: firewall}
    inv: {at: [520, 30], icon: "⚠", label: invalid counter}
    pol: {at: [520, 130], icon: "⛔", label: policy counter}
    cap: {at: [520, 230], icon: "🔍", label: capture}
  links:
    - test-fw
    - fw-inv
    - fw-pol
    - fw-cap
simulate:
  - caption: "Note both counters, start a capture on the interface the packet should arrive on, then send one test."
    send: [{from: test, to: fw, label: "test", color: "#1c7ed6"}]
  - caption: "The invalid counter rose: connection tracking found no session this packet could belong to. Ask where the session's state should have come from."
    send: [{from: fw, to: inv, label: "+1?", color: "#e8590c"}]
  - caption: "The policy counter rose: the packet is new and no accept rule matched it. Read the chain for its zone pair."
    send: [{from: fw, to: pol, label: "+1?", color: "#e8590c"}]
  - caption: "Neither rose and the capture is empty: the packet never got here. Go back one hop. If the capture shows it but neither counter rose, another base chain or table took it: list them all."
    send: [{from: fw, to: cap, label: "seen?", color: "#2b8a3e"}]
```

### Both firewalls, both IP versions

Two habits belong to every test in a site like this one, whatever the ticket says.

- **Both firewalls of a pair.** `fw-a` and `fw-b` run the same rule set from the same files, but each has its own kernel, its own connection-tracking table and its own daemons. A test that passed through one says nothing about the other.
- **IPv4 and IPv6, separately.** A rule written for one IP version says nothing about the other. nftables puts each rule in a table of a *family*: `ip` sees IPv4 only, `ip6` IPv6 only, `inet` both. Every base chain on a hook gets the packet, in priority order, and the packet passes only if none of them drops it (nft(8)). So an answer you got over one version is not an answer for the other.

```show
title: "Every base chain on the hook gets the packet"
text: "Simulated. How to work out which nftables chains an IPv4 packet and an IPv6 packet meet at the forward hook."
simplifies: "Two generic tables of different families at one hook; priorities and rules are left out."
stage:
  nodes:
    pkt: {at: [40, 130], icon: "📦", label: a forwarded packet}
    inet: {at: [300, 50], icon: "🧾", label: "inet table: v4 and v6"}
    ip: {at: [300, 210], icon: "🧾", label: "ip table: v4 only"}
    out: {at: [560, 130], kind: host, label: next hop}
  links:
    - pkt-inet
    - pkt-ip
    - inet-out
    - ip-out
simulate:
  - caption: "List the tables with nft list tables: each line names its family. A base chain is one with a type and a hook, such as type filter hook forward."
    send: [{from: pkt, to: inet, label: "IPv4", color: "#1c7ed6"}, {from: pkt, to: ip, label: "IPv4", color: "#1c7ed6", at: 0.3}]
  - caption: "An IPv4 packet meets every base chain on the hook in the inet and ip families, in priority order. It leaves only if none of them drops it."
    send: [{from: inet, to: out, label: "v4", color: "#2b8a3e"}]
  - caption: "An IPv6 packet meets the base chains of the inet and ip6 families."
    send: [{from: pkt, to: inet, label: "IPv6", color: "#e8590c"}]
```

### What the IPS did

An inline IPS adds two more places a packet can stop. nftables hands the packet to a queue with the `queue` statement, and Suricata, reading that queue, gives it a verdict: accept, or drop if a rule says so.

If no program is reading the queue at that moment, the kernel decides by the queue rule's flags: without `bypass` the packet is dropped, with `bypass` it is accepted uninspected (Suricata's guide to IPS mode on Linux; nft(8)). Which one is right is not a technical question: it is the fail mode the plan chose for that zone, fail open for availability or fail closed for protection (`firewall-inspection-ips`).

So on the IPS path there is one more question to ask at each hop: what did the IPS do with this packet? The drops its rules make are in its own log (`fast.log`).

### Your tools

| Question | Tool | Where | What it prints |
|---|---|---|---|
| does the site match the plan from here? | `assess grid [-4\|-6]` | any host | every service of every host in another zone, open or closed, against `flows.txt`; `DIFFERS` lines for mismatches |
| does a session survive a failover? | `assess hatest --save` | `admin1` | one session to `web1` through the pair, who held the gateway address when, and PASS or FAIL |
| which rules, sets and counters? | `nft list ruleset`, `nft -a list chain inet site forward` | firewalls | the rule set with counters; `-a` adds each rule's handle |
| which tables and base chains are there? | `nft list tables` | firewalls | one line per table, with its family |
| which sessions does the kernel track? | `conntrack -L` | firewalls | one line per session: protocol, state, both directions' addresses and ports, flags such as `[ASSURED]` and `helper=` |
| what happens to sessions right now? | `conntrack -E` | firewalls | an event per change: `[NEW]`, `[UPDATE]`, `[DESTROY]` (Ctrl-C to stop) |
| which connections does a helper expect? | `conntrack -L expect` | firewalls | one line per expected connection, with its timeout and helper |
| what has conntrackd got? | `conntrackd -s`, `conntrackd -i`, `conntrackd -e` | `fw-a`, `fw-b` | the sizes of its two caches; the internal cache (this firewall's own sessions); the external cache (the sessions the peer sent) |
| who holds the gateway addresses? | `cat /run/ha-state`, `ip -br addr` | `fw-a`, `fw-b` | `primary` or `backup` (written by the notify script), and the addresses on each interface |
| did the packet arrive? | `tcpdump -ni eth2 host 10.2.30.10` | any node | one line per packet on that interface |
| what did the IPS do? | `tail /var/log/suricata/fast.log`, `/var/log/ips-update.log` | `fw-a`, `fw-b` | Suricata's alerts and drops; the rule update's log |

In a container, `nft list ruleset` also prints Docker's own `table ip nat`, with a warning that iptables-nft manages it. It isn't part of the site: leave it alone. The site's tables are `inet site` and `ip site_nat` on the edge, and whatever `nft list tables` shows on `fw-core`.

## Part 1 — Ticket 1: downloads that die at a failover

### Where to look

A session survives a failover only if the backup firewall already knows it when it takes over. In the `firewall-site-pair` lab you followed that state from one firewall to the other. Its stages are the method here: at each one, ask whether the session is there.

1. Reproduce it with the high-availability (HA) test: run **HA test from admin1 (30 s)** in **Tests**, and while it runs, on `fw-a` stop keepalived (`pkill -x keepalived`); start it again afterwards (`keepalived -D`). `staff1`'s own long downloads are in **staff1: the long downloads**.
2. While `fw-a` forwards a session, look for it on both firewalls: in `fw-a`'s kernel table (`conntrack -L`), in conntrackd's internal cache on `fw-a` (`conntrackd -i`), and in the external cache on `fw-b` (`conntrackd -e`, or **fw-b: the sessions it holds for fw-a** in **Tests**).
3. After a failover, read `fw-b`'s counters: which kind of drop took the session's packets?

```show
title: "Where a session's state lives in a pair"
text: "Simulated. The stages a session's state passes through, from the firewall that forwards it to the one that takes over. At each, ask: is my session here?"
simplifies: "One session and two firewalls; the sync's own acknowledgments and resends are not shown."
stage:
  nodes:
    ka: {at: [60, 60], icon: "📋", label: "fw-a kernel table"}
    ia: {at: [60, 220], icon: "🗂", label: "fw-a internal cache"}
    eb: {at: [460, 220], icon: "🗂", label: "fw-b external cache"}
    kb: {at: [460, 60], icon: "📋", label: "fw-b kernel table"}
  links:
    - ka-ia
    - {ia-eb: eth9}
    - eb-kb
simulate:
  - caption: "fw-a forwards the session, and its kernel tracks it: conntrack -L on fw-a shows it."
    send: [{from: ka, to: ia, label: "event", color: "#1c7ed6"}]
  - caption: "conntrackd on fw-a reads the kernel's events and keeps the sessions in its internal cache: conntrackd -i."
    send: [{from: ia, to: eb, label: "sync", color: "#1c7ed6"}]
  - caption: "It sends them over the pair link, and conntrackd on fw-b keeps them in its external cache: conntrackd -e on fw-b."
    send: [{from: eb, to: kb, label: "commit", color: "#e8590c"}]
  - caption: "At a failover, keepalived runs the notify script on fw-b, which commits the external cache to fw-b's kernel. From then on fw-b's table holds the session and its packets are 'established'. At every stage the question is the same: is my session here?"
```

**Predict.** `nf_conntrack_tcp_loose` is 0 on both firewalls. A session `fw-b` has never heard of reaches it mid-stream after a failover. Which of the two counters rises?

**Task 1.** Make sessions from the inside survive a failover of the pair, in both directions of the pair (`fw-a` to `fw-b`, and back), with the sync still on `eth9` and `nf_conntrack_tcp_loose` still 0.

When it's done, **HA test from admin1 (30 s)**, run while you fail `fw-a`, ends with `result: PASS: the address moved and the session survived` and saves its result for the **Checks** panel. In the run that passed when this lab was built, the gateway address moved to `fw-b` 7.8 s into the test and back to `fw-a` at 22.7 s, and none of the 148 probes waited for its echo. Before the fix the same test ended `session: DIED`, and `fw-b`'s invalid counter had risen by 9 packets.

## Part 2 — Ticket 2: FTP that logs in and then hangs

### Where to look

FTP uses two connections (RFC 959). The control connection, to tcp/21, carries the commands and replies: the login works, so it gets through. Each listing or file then needs a data connection.

In passive mode the client asks with `EPSV` (RFC 2428) or `PASV`, the server answers with a port, and the client opens a second connection to that port. A stateful firewall that allows only tcp/21 must recognize that second connection as part of the first. That is the job of the FTP helper: it reads the control connection, sees the port in the reply, and creates an *expectation*, so the data connection arrives as `related` (`firewall-inspection-state`). Since Linux 4.7 the kernel no longer attaches helpers by itself by default: a rule assigns one to the control connection (`ct helper set`).

1. Reproduce it with **Passive FTP from staff1** in **Tests**. Note the last command and reply before it hangs.
2. On `fw-core`, watch `conntrack -E` while you repeat it. How many sessions do you see for one download? What does each line tell you?
3. Look at the expectations, `conntrack -L expect`, during a download. Compare what you see, step by step, with the way a data connection is supposed to get through.

```show
title: "One download, two connections"
text: "Simulated. How a passive FTP download gets its data connection through a firewall that allows only tcp/21, and where to look at each step."
simplifies: "Anonymous login and the other commands are left out; the port is an example from ftp1's passive range."
stage:
  nodes:
    staff1: {at: [40, 130], kind: host, label: client}
    fwc: {at: [290, 130], icon: "🧱", label: firewall}
    ftp1: {at: [540, 130], kind: server, label: FTP server}
  links:
    - staff1-fwc
    - fwc-ftp1
simulate:
  - caption: "The client opens the control connection to tcp/21 and logs in. conntrack -E shows one new session."
    send: [{from: staff1, to: ftp1, path: [staff1, fwc, ftp1], label: "USER, PASS", color: "#1c7ed6"}]
  - caption: "The client sends EPSV; the server replies 229 with the port it will listen on for the data. A helper assigned to this session reads that reply and creates an expectation: conntrack -L expect."
    send: [{from: ftp1, to: staff1, path: [ftp1, fwc, staff1], label: "229 port", color: "#e8590c"}]
  - caption: "The client opens the data connection to that port. If an expectation matches, the firewall marks it related and lets it in; if none does, it is a new connection that no rule allows, and the policy counter rises."
    send: [{from: staff1, to: ftp1, path: [staff1, fwc, ftp1], label: "data SYN", color: "#2b8a3e"}]
```

**Predict.** The plan says no port range is opened for FTP. If the data connection were allowed by a range instead of a helper, which hosts in the staff zone could then reach `ftp1` on those ports, and when?

**Task 2.** Make passive FTP from `staff1` to `ftp1` work again, with no port range opened for the data connections.

When it's done, **Passive FTP from staff1** prints `price list 2026-12, for staff`. On `fw-core`, `conntrack -L` shows the control session and the data session to a port from 30000 to 30009 next to it, and `tcp/22` on `ftp1` is still closed to `staff1`. Active mode (**Active FTP from staff1**, where `ftp1` connects back) works through the same helper.

## Part 3 — Ticket 3: the partner reaches the database

### Where to look

The plan lets the partner reach `app1`'s interface on tcp/8080, and nothing else, over both IP versions. Start from the outside, the way the partner's tester did, and only then read rules.

1. Run **Grid from partner1** in **Tests**. It probes every server from `partner1` over IPv4 and IPv6 and compares each answer with `flows.txt`.
2. Take one probe that differs and follow it through `fw-core`, the way Concepts describes.
3. Note the counters, run the grid again, and read which counters moved.

```show
title: "What one grid probe tells you"
text: "Simulated. Step through what a grid line says, and what it leaves for you to find out."
simplifies: "One probe through one firewall; the timing is left out."
stage:
  nodes:
    client: {at: [40, 130], kind: host, label: the host that asks}
    fw: {at: [300, 130], icon: "🧱", label: firewall}
    server: {at: [560, 130], kind: server, label: the server}
  links:
    - client-fw
    - fw-server
simulate:
  - caption: "The grid makes one connection attempt for each service, as any client would."
    send: [{from: client, to: fw, label: "probe", color: "#1c7ed6"}]
  - caption: "An answer means the packet got through the firewall and back. The grid prints open."
    send: [{from: fw, to: server, label: "probe", color: "#1c7ed6"}, {from: server, to: fw, label: "answer", color: "#2b8a3e", at: 0.6}]
  - caption: "The grid compares that with the plan and prints DIFFERS if they disagree. It says what happened, not which rule did it: that is what the counters and the rules are for."
    send: [{from: fw, to: client, label: "answer", color: "#2b8a3e"}]
```

**Predict.** From the grid alone, before reading any rule, write down what the partner can reach that the plan doesn't allow. What would you expect the counters to show for one of those probes?

**Task 3.** Make the partner's access match the plan over both IP versions: `app1` on tcp/8080, and nothing else, from the partner network.

When it's done, **Grid from partner1** ends `summary: 28 probes, 28 as planned, 0 differ` (14 probes per IP version), and `partner1` still gets `app1`'s status page over both versions.

## Part 4 — Ticket 4: the web site goes down at night

### Where to look

Nothing changed on `web1` at 02:00, so look at the path to it. What runs by the clock on a firewall is in its crontab (`cat /etc/crontabs/root` on `fw-a`).

1. Reproduce it. Start **ext1: the web site, once a second for 40 s** in **Tests**, and while it runs, start **The nightly IPS rule update** on `fw-a`. Read the job's log in `/var/log/ips-update.log` and line its times up with ext1's answers.
2. While the job runs, read `fw-a`'s counters. Which of the three kinds of missing packet is this? What do the programs on the path do in the meantime?
3. Follow the web site's packets through `fw-a`, chain by chain, and compare each step with the plan. `fw-b` carries the same traffic whenever it holds the addresses.

```show
title: "Where a packet goes on the IPS path"
text: "Simulated. The path of a packet from the Internet to the DMZ through the firewall and its inline IPS, and the questions to ask at each stop."
simplifies: "One packet and one queue; Suricata's own processing (flows, streams, rules) is a single box."
stage:
  nodes:
    ext: {at: [40, 130], kind: host, label: client}
    filt: {at: [260, 130], icon: "🧱", label: filter chains}
    q: {at: [480, 130], icon: "📥", label: queue 0}
    sur: {at: [480, 260], icon: "🔍", label: Suricata}
    web: {at: [700, 130], kind: server, label: web server}
  links:
    - ext-filt
    - filt-q
    - q-sur
    - q-web
simulate:
  - caption: "The filter chains accept the packet: the outside may reach the web site. Their counters show it."
    send: [{from: ext, to: filt, label: "SYN", color: "#1c7ed6"}]
  - caption: "The ips chain, at a later priority, hands it to queue 0."
    send: [{from: filt, to: q, label: "queue", color: "#1c7ed6"}]
  - caption: "Suricata reads the queue and gives each packet a verdict: accept, or drop when a rule matches. fast.log records those drops."
    send: [{from: q, to: sur, label: "verdict?", color: "#e8590c"}]
  - caption: "A packet that was accepted leaves on the DMZ side. At each stop ask the same two things: did the packet get here, and did it leave?"
    send: [{from: q, to: web, label: "?", color: "#2b8a3e"}]
```

**Predict.** The job runs on `fw-a` and on `fw-b`. Which of the two runs can the outside monitoring notice, and when does that change?

**Task 4.** Make the DMZ path behave as the plan says all through the nightly job, on both firewalls of the pair, with Suricata still inline and still blocking the path traversal attack.

When it's done, ext1's answers stay `200` through a run of **The nightly IPS rule update**, and **Path traversal from ext1** still shows `200`, `000`, `200`, `000` (clean request and attack, over IPv4 and IPv6) while Suricata runs. In the runs measured when this lab was built, 11 of 32 one-second probes from `ext1` got no answer during the job before the fix, for about 22 seconds; after it, one probe was lost.

## Implementation notes

- **conntrackd and its file.** conntrackd reads `/etc/conntrackd/conntrackd.conf` when it starts, and only then. After you change the file, restart it (`conntrackd -k`, then `conntrackd -d` once the old one has gone) on that firewall. Its external cache on the other firewall is refilled as the sessions change; `conntrackd -n` on the backup asks the primary for a full copy now (conntrackd(8)).
- **keepalived's priorities.** `fw-a` has priority 150 and `fw-b` 100, and keepalived preempts by default. So after you start keepalived on `fw-a` again, it takes the addresses back: one test with `assess hatest` covers a failover in both directions.
- **How nft prints a queue rule.** nft prints some rules in other words than you typed them: `nft list` shows `queue num 0 bypass`, for example, as `queue flags bypass to 0`. The rules of the `ips` chain have no counters.
- **`ftp1` is IPv4 only,** as many old file servers are. The grids leave it out of their IPv6 probes.
- **This lab's own measurements** (above) come from one run each in the lab VM; your times will differ a little.

## Summary

- You worked four tickets on one site the same way: write the path down, follow the flow hop by hop, and compare each answer with the plan.
- At each firewall three questions come first: did the packet arrive, which chain and rule matched it, and did it leave?
- Counters come before rules. They show what happened, while the rules show only what someone meant.
- A counter of zero proves only that nothing reached that rule since the rule set was loaded.
- You closed each ticket without weakening the plan, and the baseline checks showed that what already worked still does.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Path | Every zone and firewall a flow crosses, written down before you read any rule | Follow the flow, zone by zone |
| Invalid drop | Connection tracking found no session the packet could belong to | Counters before rules |
| Policy drop | The packet matched no accept rule, and the chain's policy takes it | Counters before rules |
| Never arrived | No counter moves, and a capture on the incoming interface stays empty | Counters before rules |
| Hop | One firewall on the path, where the same three questions are asked | Follow the flow, zone by zone |
| Counter | A number on a rule that rises each time a packet matches it | Counters before rules |
| Capture | A recording of the packets that cross an interface, which shows whether a packet arrived | Counters before rules |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check firewall-troubleshooting
```

## Further consideration

1. Each ticket came from a change that looked tidy to the person who made it. For each, which test from this lab, run straight after the change, would have caught it?
2. Ticket 1 showed only when the pair failed over, and Ticket 4 only at night. How would you test the parts of a firewall that only matter when something else fails, without waiting for the failure?
3. The partner found Ticket 3, not the site. What would the site have needed to find it first: a test, a log, or a review step?
4. Who should decide what happens to a zone's traffic while an inspecting program is away, how would you record it, and what would you watch while it is away?

## Reference

- [conntrackd.conf(5)](https://manpages.debian.org/bookworm/conntrackd/conntrackd.conf.5.en.html): the `Sync`, `General` and `Filter` sections (Part 1)
- [conntrackd(8)](https://manpages.debian.org/bookworm/conntrackd/conntrackd.8.en.html): `-s`, `-i`, `-e`, `-c`, `-n`, `-k` (Part 1, Implementation notes)
- [conntrack-tools user manual](https://conntrack-tools.netfilter.org/manual.html): state synchronization, FT-FW, the keepalived integration and its `primary-backup.sh` script, which `ha-notify` follows (Part 1)
- [keepalived](https://www.keepalived.org/) and its [configuration documentation](https://github.com/acassen/keepalived/tree/master/doc): `vrrp_sync_group`, `notify_master`, priorities and preemption (Part 1, Implementation notes)
- [RFC 5798](https://www.rfc-editor.org/rfc/rfc5798.html): VRRP version 3, preemption (Scenario, Part 1)
- [Linux kernel: Netfilter conntrack sysctl variables](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_tcp_loose` (Concepts, Part 1)
- [conntrack(8)](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html): `-L`, `-E`, the expect table (Concepts, Part 2)
- [RFC 959 §4.1.2](https://www.rfc-editor.org/rfc/rfc959.html#section-4.1.2): FTP's control and data connections, `PASV` (Part 2)
- [RFC 2428](https://www.rfc-editor.org/rfc/rfc2428.html): `EPSV` and its 229 reply (Part 2)
- [Kernel commit 3bb398d925ec, "netfilter: nf_ct_helper: disable automatic helper assignment"](https://github.com/torvalds/linux/commit/3bb398d925ec73e42b778cf823c8f4aecae359ea): first in Linux 4.7 (Part 2)
- [vsftpd.conf(5)](https://manpages.debian.org/bookworm/vsftpd/vsftpd.conf.5.en.html): `pasv_min_port`, `pasv_max_port` (Part 2)
- [nft(8) manual](https://www.netfilter.org/projects/nftables/manpage.html): address families, base chains, hooks and priorities, `ct helper` objects and assignment, sets, the `queue` statement and `bypass` (Concepts, Parts 2–4)
- [Suricata 8.0.8: Setting up IPS/inline for Linux](https://docs.suricata.io/en/suricata-8.0.8/ips/setting-up-ipsinline-for-linux.html): NFQUEUE with nftables, and what happens to queued packets without a listener, with and without `bypass` (Concepts, Part 4)
- [Suricata 8.0.8: Command line options](https://docs.suricata.io/en/suricata-8.0.8/command-line-options.html): `-q`, `-S`, `-T`, `-D` (Part 4)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html) and [RFC 3849](https://www.rfc-editor.org/rfc/rfc3849.html): the documentation address ranges (Scenario)
