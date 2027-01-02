# One outage, from the page back to the first cause

## Introduction

**Where this picks up.** `noc-reading-correlation` showed that records from different signals join on time and labels, and that a timeline from the page back tells the first cause from its consequences. `noc-stack` built the network that lesson talks about and checked every pipeline with an event you caused. This lab puts both to work on one outage you don't know in advance.

**What a drill is for.** A page says that users are feeling something, not why. The work after it, asking each source what it saw and when, and walking back to the cause, is a skill, and like any skill it is best practiced before it's needed: here, in a drill you start yourself, on a network you already know, with every source in place.

**Where the approach came from.** The page itself is a burn-rate rule from Google's Site Reliability Engineering (SRE) workbook, whose chapter on alerting on service level objectives (SLOs) is by Steven Thurgood, with Jess Frame, Anthony Lenton, Carmela Quinito, Anton Tolchanov and Nejc Trdin ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/)). The Concepts explain where the rule's numbers come from, and why it pages on what users feel. The routing protocol whose sessions the drill watches, the Border Gateway Protocol (BGP), goes back to Request for Comments (RFC) 1105 (Lougheed of cisco and Rekhter of International Business Machines (IBM), June 1989), and still runs over the Transmission Control Protocol (TCP) ([RFC 1105](https://www.rfc-editor.org/rfc/rfc1105.html)).

**Where this lab fits.** This is the third of four lessons in "One outage, every signal", the Observability module that joins every earlier signal on one network. It comes after `noc-stack`, on the same network, and before `noc-troubleshooting`, which hands you three tickets, each needing two signals to agree.

## Before you start

- `noc-stack`: the same network and the same `noc` host, with every pipeline checked. This lab starts with `r4` already in the inventory.
- `noc-reading-correlation`: the two join keys (time and labels), whose clock stamps each signal, and how a timeline tells the first cause from what follows it.
- `slo-burn-rate` ideas, in short: a service level objective (SLO) gives an error budget, and the burn rate says how fast it's being spent. The page in this lab is a burn-rate alert.
- Basic Border Gateway Protocol (BGP): a session between two routers, and local preference as a way to prefer one path. The hold timer is explained in the Concepts.

## Scenario

It's a quiet afternoon at the network operations center (NOC). `web1` is the service everyone uses, `probe1` fetches its page every 5 seconds the way a user would, and the team's one page-worthy alert is `SLOFastBurn`: `web1` is failing so often that it would spend its error budget far too fast. Everything else (queue drops, BGP sessions, links) is an alert too, but those are tickets, not pages.

Today is drill day. You start the drill, wait for the page, and then do what an on-call engineer does: start from the page, ask each source what it saw and when, and walk back to the first cause. Then you mute the alerts that are only consequences, fix the cause, and run the same drill again to see what the pager says the second time.

The network is the one from `noc-stack`:

| Node | Role | Interfaces that matter here |
|---|---|---|
| `r1` | FRRouting (FRR), AS 65001 (autonomous system), the site router; exports flow records | eth4 → r2 (10.0.12.0/31), eth5 → r3 (10.0.13.0/31) |
| `r2` | FRR, AS 65002, the primary path | eth1 → r1, eth2 → r4 (10.0.24.0/31) |
| `r3` | FRR, AS 65003, the backup path, 20 ms each way to `r4` | eth1 → r1, eth2 → r4 (10.0.34.0/31) |
| `r4` | FRR, AS 65004, `web1`'s router | eth1 → r2 (10.0.24.1/31), eth2 → r3, eth3 → web1 (203.0.113.1/24) |
| `cli1`, `cli2` | users, each sending a steady stream of the User Datagram Protocol (UDP) to `web1` (2 and 3 Mbit/s) | 192.168.1.10, 192.168.2.10 |
| `probe1` | blackbox_exporter: fetches `http://203.0.113.10/` every 5 s, gives up after 1 s | 192.168.3.10 |
| `web1` | nginx | 203.0.113.10 |
| `noc` | every collector, Prometheus, Alertmanager, `pager` (a stand-in for a paging service), Grafana, and `timeline` | one port to each router and to `probe1` |

`r1` and `r4` prefer routes learned from `r2` (local preference 200), so traffic both ways uses `r2` while that path works. The BGP timers are 3 seconds for keepalives and 9 for the hold time. Every node keeps Coordinated Universal Time (UTC). Grafana's login is `admin` / `pyite-lab`, this lab's test credential.

## Concepts for this lab

### The page is where you start, not where the cause is

A good page fires on what users feel. `SLOFastBurn` is built from the probe alone: the share of `probe1`'s fetches that failed, over two windows. It doesn't know about routers, so it can't say why. That's on purpose: it fires for any cause, including ones nobody thought of. The work after the page is to find which of the many other signals explains it.

That design comes from Google's Site Reliability Engineering (SRE) book. In its chapter on monitoring, Rob Ewaschuk calls black-box monitoring, testing from outside the way a user would, symptom-oriented: it shows problems that are happening now, not ones predicted. For paging, the chapter says, that is its key benefit: a person is woken only for a problem that is already ongoing and already causing real symptoms. The cost comes in the next sentence: for problems that haven't started yet, black-box monitoring is fairly useless ([Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/)). The queue-drop and BGP alerts here are white-box, read from inside the routers. They don't page, but they're what you'll debug with.

The rule, from Google's Site Reliability Engineering (SRE) workbook, pages when the error budget burns 14.4 times faster than allowed, over a long window and a short one. The workbook's windows are 1 hour and 5 minutes; this lab keeps the same 12 to 1 ratio, scaled down to 5 minutes and 25 seconds so a drill pages in about a minute. The objective here is 99% of fetches succeeding, so 14.4 times the budget is an error ratio of 14.4%.

```promql
slo:probe_errors:ratio_rate5m  > (14.4 * 0.01)
and
slo:probe_errors:ratio_rate25s > (14.4 * 0.01)
```

The long window keeps one bad fetch from paging; the short one makes the page stop soon after the service recovers.

Why 14.4, and why a twelfth? The workbook's chapter on alerting on SLOs starts from how much budget a page should stand for. It recommends 2% of the error budget in one hour as a starting point for paging, and 14.4 is the burn rate that does that.

For the short window, its guideline is one-twelfth of the long one, so the alert stops about five minutes after the errors do, not an hour ([Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/), Tables 5-6 and 5-8).

Scaling the windows down keeps that shape, but not the budget: the same burn rate held for 5 minutes spends a twelfth as much as for an hour. A page here means a short burst, which is what a drill needs.

### Each source answers one question

| Source | Question it answers | Where on `noc` |
|---|---|---|
| the probe (metrics) | is the service failing for users, and since when? | `prom 'probe_success'` |
| flow records | which way is the traffic going, and how much of it? | `/var/log/noc/flows.log`, Loki `{job="flows"}` |
| interface metrics | is a link up, and is it dropping packets? | `prom 'rate(node_qdisc_drops_total[30s])'` |
| BGP metrics and traps | which sessions went down, and why? | `prom 'frr_bgp_peer_state'`, Loki `{job="traps"}` |
| log lines | what did the routers say about it, in their own words? | Loki `{job="syslog"}`, `/var/log/remote/` |
| alerts and pages | what did the system decide to tell people? | Alertmanager, `/var/log/pager.jsonl` |

No source answers all of them. The walk back from the page is asking each in turn, and writing down the time each one gives with whose clock it is.

### Cause, consequence, and inhibition

Some alerts are causes and some are consequences of others. A link dropping a third of its packets can take a BGP session down with it: the session's keepalives are dropped too, and after the hold time without one, the session ends. Both alerts are true, but only one needs a person.

Alertmanager's inhibition rules mute a set of alerts while another set fires (its documentation: inhibition "allows muting a set of alerts based on the presence of another set of alerts"). A rule names the source alert (the cause), the targets (the consequences) and the labels they must share, so a drop on `r2` mutes only `r2`'s session alerts. The source here is this lab's alert on a router's queue drops, and the targets are its alerts on a BGP session or a link going down:

```yaml
inhibit_rules:
  - source_matchers: ['alertname="LinkOutputDrops"']
    target_matchers: ['alertname=~"BGPPeerDown|LinkDown"']
    equal: [host]
```

A muted alert still exists: Alertmanager shows it as inhibited, and Prometheus still has it. It just doesn't reach the pager.

How does BGP notice a dead peer? BGP runs over the Transmission Control Protocol (TCP). Request for Comments (RFC) 4271 says it doesn't use TCP's keep-alive to tell whether a peer is reachable, and doesn't say why. Instead the peers send KEEPALIVE messages often enough that the Hold Timer doesn't expire, with one-third of the hold time a reasonable maximum gap ([RFC 4271 §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4)).

If nothing arrives for the whole hold time, the router sends a NOTIFICATION with the Hold Timer Expired error and closes the connection (§6.5). The suggested default hold time is 90 seconds (§10), and a hold time must be zero or at least 3 seconds (§4.2). This lab's 9 seconds trades tolerance for speed: about three keepalives lost in a row end the session.

### Packet loss shows where the queue is

The drill's fault is packet loss on a link. On Linux a queueing discipline (qdisc) is the queue the kernel puts a packet in before the interface sends it ([tc(8)](https://man7.org/linux/man-pages/man8/tc.8.html)). Linux shows loss added there on the sending side, in that queue's own counter: `tc -s qdisc show dev <if>` on the router, and `node_qdisc_drops_total` from node_exporter (its `qdisc` collector, which is off unless asked for). The interface's own counters (`ip -s link`) don't count them. So the metric to read is the queue's, on the side of the link that sends.

## Part 1 — The page

Start the drill on `noc`, and watch the pager:

**Task 1.** Start the drill, then wait for the page:

```bash on:noc
drill start
tail -f /var/log/pager.jsonl
```

Within a couple of minutes a line like this arrives (Ctrl-C to stop watching):

```json
{"received": "2026-12-24T16:44:07.091924Z", "status": "firing", "alertname": "SLOFastBurn", "labels": {"alertname": "SLOFastBurn", "host": "probe1", "instance": "web1", ...}, ...}
```

That's all the page says: `web1` is failing for users. Write down the time the drill started and the time of the page. In this lab's test run (Dec 24, through PYITE's lab tester) the drill started at 16:43:44, under a minute after the lab's BGP sessions came up, and `pager` got the page at 16:44:07, 23 seconds later.

That was quick because the 5-minute window held less than a minute of good fetches to outweigh. On a lab that has run for longer, the long window holds minutes of successes and takes longer to cross the line: in an earlier test run, a drill started 7 minutes in paged after 111 seconds.

Before you look further, predict: of the sources in the table above, which one will show the trouble first, and which one last?

```show
title: "Two windows have to agree before the page fires"
text: "Step through the error ratio in both windows from the drill's start to the page."
simplifies: "The two windows' shapes only; the test run's times are in the text, not here."
scene:
  type: lanes
  from: "SRE workbook Table 5-8 (14.4 at 1 h and 5 min), scaled 12:1 to 5 min and 25 s"
  lanes: [{short: "25 s window"}, {long: "5 min window"}, {page: "SLOFastBurn"}]
  slots: [{s0: "drill"}, {s1: "+20 s"}, {s2: "+40 s"}, {s3: "+60 s"}, {s4: "+70 s"}]
simulate:
  - caption: "The drill starts. Some of probe1's fetches start to fail."
    pins: {now: s0}
    mark: {short.s0: {text: "0%", tone: muted}, long.s0: {text: "0%", tone: muted}}
  - caption: "The 25-second window fills fast: within seconds most of it is the bad stretch, well over 14.4%."
    pins: {now: s1}
    mark: {short.s1: {text: "over 14.4%", tone: bad}, long.s1: {text: "low", tone: ok}}
  - caption: "The 5-minute window still holds minutes of good fetches, so its ratio climbs slowly. No page yet."
    pins: {now: s2}
    mark: {short.s2: {text: "over", tone: bad}, long.s2: {text: "rising", tone: warn}}
  - caption: "Once the long window is over 14.4% too, both agree and the alert fires: the page."
    pins: {now: s4}
    mark: {long.s4: {text: "over 14.4%", tone: bad}, page.s4: {text: "page", tone: bad}}
```

```quiz
question: "Why does the page wait for the 5-minute window, when the 25-second one is over the line within seconds?"
choices:
  - text: "So that a short burst of failures doesn't page anyone: the long window says the budget is really being spent"
    correct: true
    why: "The long window gives the page its meaning (a real share of the budget), the short one makes it stop soon after recovery."
  - text: "Because Prometheus only evaluates rules every 5 minutes"
    why: "Here it evaluates them every 5 seconds. The wait is in the data, not the evaluation."
  - text: "Because the probe sends one fetch every 5 minutes"
    why: "probe1 fetches every 5 seconds."
```

## Part 2 — Walk back, one source at a time

Now ask each source, from the users' view inward. For each, note the time it gives and whose clock that is.

**1. The probe: since when?**

```bash on:noc
prom 'probe_success{instance="web1"}'
prom 'slo:probe_errors:ratio_rate25s'
prom 'probe_http_duration_seconds{instance="web1"}'
```

`probe_success` flips between 1 and 0: some fetches work, some time out after 1 second. In the test run it flipped every 5 to 20 seconds during this stage. A link that's down fails every fetch; one that fails some of them is losing packets.

**2. Flow records: which way is the traffic going?**

```bash on:noc
tail -n 6 /var/log/noc/flows.log
```

During this stage every record still names `r1-eth4 (to r2)`: the traffic hasn't moved. Whatever is wrong is on the path through `r2`, and BGP hasn't noticed, because no session has gone down.

**3. Interface metrics: is a link dropping?**

```bash on:noc
prom 'rate(node_qdisc_drops_total[30s]) > 0'
```

Both ends of one link are dropping: `r2`'s eth2 (towards `r4`) and `r4`'s eth1 (towards `r2`). Compare the two rates. Each side counts what it sends: `r2` sends the users' 5 Mbit/s of UDP towards `web1`, `r4` sends back only the probe's replies and BGP's keepalives, so the same share of loss is many more packets on the busy side.

In the test run, Prometheus saw `LinkOutputDrops` for both at the same evaluation as `SLOFastBurn`, and `pager` got them at 16:44:04, 3 seconds before the page: the drops started with the loss, at 16:43:46, and an alert on a 30-second rate needs a few scrapes to see them.

**4. BGP: the consequence.** About three minutes in, the drill gets worse. Watch the sessions:

```bash on:noc
prom 'frr_bgp_peer_state{host=~"r2|r4"}'
lq '{job="traps", host=~"r2|r4"}' --since=10m
lq '{job="syslog", host=~"r2|r4", app="bgpd"}' --since=10m
```

In the test run the loss went to every packet at 16:46:46; the `bgpBackwardTransition` traps from `r2` and `r4` came at 16:46:53, and `pager` got `BGPPeerDown` for both at 16:47:04. (In an earlier run the session had also dropped once during the 30% stage, and come back 2 seconds later.)

The traps say why: `bgpBackwardTransition` with `last_error="04 00"`, error code 4, the Hold Timer Expired notification (Request for Comments (RFC) 4271, the BGP standard). No keepalive got through for 9 seconds, so each side gave up. The routers' log lines say the same in words, stamped with each router's own clock.

The two bytes come straight from the MIB (Management Information Base) that defines the trap: bgpBackwardTransition carries the peer's bgpPeerLastError, the last error code and subcode seen on the connection, one byte each ([RFC 4273](https://www.rfc-editor.org/rfc/rfc4273.html), bgpPeerLastError). So 04 00 reads as error 4, subcode 0, which RFC 4271 calls Unspecific: used where no more specific subcode is defined (§4.5). A trap that names its own cause is rare and worth having; most of the other records in this walk only show an effect. (RFC 4273 lists that trap as deprecated, replaced by bgpBackwardTransNotification.)

**5. Flow records again: the network healed itself.** Once the session to `r4` was down, `r1` lost the path through `r2`, chose `r3`'s, and in the test run the flow records named `r1-eth5 (to r3)` from the 10-second bucket of 16:47:10 on. `probe_success` went back to 1: the users were fine again, over the longer path, and `pager` got `SLOFastBurn` resolved at 16:47:44. The BGP and drop alerts are still there, because the link is still broken.

**Task 2.** Run the timeline, then add the inhibition rule from the Concepts to Alertmanager's configuration, check it and load it:

```bash on:noc
timeline 10
```

```bash on:noc
cat >> /etc/alertmanager/alertmanager.yml <<'YML'
inhibit_rules:
  - source_matchers: ['alertname="LinkOutputDrops"']
    target_matchers: ['alertname=~"BGPPeerDown|LinkDown"']
    equal: [host]
YML
amtool check-config /etc/alertmanager/alertmanager.yml
curl -s -X POST http://127.0.0.1:9093/-/reload
curl -s 'http://127.0.0.1:9093/api/v2/alerts?inhibited=true' | jq -r '.[] | "\(.labels.alertname) \(.labels.host // .labels.service) inhibited by \(.status.inhibitedBy | length)"'
```

`timeline` puts every source's records into one list, ordered by each record's time, with whose clock it is. The test run's, in short:

| Time (UTC) | Source | Clock | What | After the drill |
|---|---|---|---|---|
| 16:43:44 | the drill | `noc` | `drill start` | 0 s |
| 16:43:46 | the drill | `r2` | loss starts on the `r2`–`r4` link (`/var/lib/drill-ran`) | 2 s |
| by 16:43:47 | metric | Prometheus | `probe1`'s probe of `web1` fails | 3 s |
| 16:44:04 | page | `noc` (`pager`) | `LinkOutputDrops`, `r2` eth2 and `r4` eth1 | 20 s |
| 16:44:07 | page | `noc` (`pager`) | `SLOFastBurn` | 23 s |
| 16:46:46 | the drill | `r2` | the link loses every packet | 3 min 2 s |
| 16:46:53 | trap | `noc` | `bgpBackwardTransition` from `r2` and `r4`, hold timer expired | 3 min 9 s |
| 16:47:04 | page | `noc` (`pager`) | `BGPPeerDown`, `r2` and `r4` | 3 min 20 s |
| 16:47:10 | flow | `r1` | most bytes now on `r1-eth5 (to r3)` | 3 min 26 s |

("By" means the first scrape that showed it; pages are the times `pager` received them. Yours will differ.)

The first cause is the earliest record that explains the others: the loss on the `r2`–`r4` link, whose queue drops began with it, at 16:43:46. Its alert reached the pager just before the page; the BGP alerts came minutes later and are consequences. That is the rule the inhibition writes down: while `r2` drops packets on output, its session alerts don't page.

```show
title: "From the page back to the first cause"
text: "Step back through the sources, from the page to the earliest record that explains it."
simplifies: "The test run's times, rounded to the second."
scene: {type: table, from: "noc-incident test run (Dec 24): timeline and pager.jsonl on noc"}
tables:
  "the drill, as each source saw it":
    columns: [source, first shows it, what it says]
    rows:
      - [page, "+23 s", "web1 fails for users"]
      - [probe, "+3 s", "some fetches time out"]
      - [flows, "no change", "traffic still via r2"]
      - [queue drops, "+2 s", "r2 eth2 drops packets"]
      - [BGP, "+3 min 9 s", "hold timer expired"]
simulate:
  - caption: "The page only says users are failing. It reached the pager 23 s after the drill started."
    mark: {"the drill, as each source saw it": {page: {"first shows it": bad}}}
  - caption: "The probe agrees, and adds a clue: some fetches work. A dead link would fail them all."
    mark: {"the drill, as each source saw it": {probe: {"what it says": warn}}}
  - caption: "The flow records say the traffic hasn't moved: the trouble is on the path through r2."
    mark: {"the drill, as each source saw it": {flows: {"what it says": info}}}
  - caption: "The queue drops on r2's link to r4 started with the loss, 2 s in: the earliest record that explains the page."
    mark: {"the drill, as each source saw it": {queue drops: {"first shows it": ok}}}
  - caption: "BGP went down minutes later, because of the same loss: a consequence, which the inhibition rule mutes."
    mark: {"the drill, as each source saw it": {BGP: {"first shows it": muted}}}
```

```quiz
question: "The queue drops started 21 s before the page. Why isn't LinkOutputDrops the page?"
choices:
  - text: "It says a link drops packets, not that users are failing; plenty of drops never hurt anyone"
    correct: true
    why: "A page is for what users feel. The drop alert is a cause to look at once the page says something hurts."
  - text: "Because Alertmanager only pages for alerts from blackbox_exporter"
    why: "Alertmanager routes on labels, not on where an alert came from. Here only SLOFastBurn carries severity=page."
  - text: "Because node_exporter's metrics are stamped with the router's clock"
    why: "Prometheus stamps scraped samples with its own time. The difference is what the alert means, not its clock."
```

## Part 3 — Fix the cause

The cause is on one link, at both ends. Look at the queues there:

```bash on:r2
tc -s qdisc show dev eth2
```

```bash on:r4
tc -s qdisc show dev eth1
```

A `netem` queue with `loss` sits on each side, and its `dropped` counter matches what node_exporter reported. On a real network this would be a failing optic, a dirty fiber or an overloaded port; here, the drill put it there.

netem exists for exactly this kind of rehearsal. Its manual describes it as network emulation for testing protocols, adding delay, loss, duplication and corruption to packets ([tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html), Description). Because it is a queueing discipline, its drops are counted where any queue's are, which is why node_exporter's qdisc counter saw them and the interface counters didn't.

<details class="deeper"><summary>Going deeper: where netem came from</summary>

**netem.** Its manual says Stephen Hemminger wrote it at the Linux Foundation, inspired by NISTnet ([tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html), Author).

</details>

**Task 3.** Remove the queue on both ends, then watch every signal go back to normal:

```bash on:r2
tc qdisc del dev eth2 root
```

```bash on:r4
tc qdisc del dev eth1 root
```

```bash on:noc
sleep 30
prom 'frr_bgp_peer_state{host=~"r2|r4"}'
tail -n 4 /var/log/noc/flows.log
prom 'ALERTS{alertstate="firing"}'
```

In the test run, the fix brought the `r2`–`r4` session back within seconds (traps at 16:50:45), and from the 10-second bucket of 16:51:00 the flow records named `r1-eth4 (to r2)` again: `r1` chose the path through `r2` again (local preference 200).

```show
title: "The users' traffic, back on the primary path"
text: "After Task 3: cli1's and cli2's streams cross r1's link to r2 again."
live:
  link: r1:eth4
  filter: udp and dst host 203.0.113.10
  label: UDP
  color: "#2b8a3e"
start:
  ports:
    r2:eth2: {text: netem loss, tone: bad}
    r4:eth1: {text: netem loss, tone: bad}
simulate:
  - caption: "Before Task 3, a netem queue drops packets at both ends of the r2–r4 link, the r2–r4 BGP session is down, and r1 sends the users' streams through r3."
    send:
      - {path: [cli1, r1, r3, r4, web1], label: UDP, color: "#e8590c"}
      - {path: [cli2, r1, r3, r4, web1], label: UDP, color: "#e8590c", at: 0.5}
  - caption: "You delete the queue on both ends."
    ports: {r2:eth2: null, r4:eth1: null}
  - caption: "The r2–r4 session comes back within seconds, and r2 has web1's prefix again, which it passes on to r1."
    send: [{path: [r4, r2, r1], label: UPDATE, color: "#1c7ed6"}]
  - caption: "r1 gives routes from r2 a local preference of 200, so the path through r2 wins again, and the streams cross r1's link to r2."
    send:
      - {path: [cli1, r1, r2, r4, web1], label: UDP, color: "#2b8a3e"}
      - {path: [cli2, r1, r2, r4, web1], label: UDP, color: "#2b8a3e", at: 0.5}
```

```quiz
question: "After the fix, r1 moves the traffic back from r3 to r2. Why does it move back at all?"
choices:
  - text: "r1 gives routes from r2 a local preference of 200, so once r2 has web1's prefix again, it's the better path"
    correct: true
    why: "BGP picks the highest local preference first. Without that setting, the shorter AS path would decide, and here both paths are two ASes long."
  - text: "Because r3's path has 20 ms more delay, and BGP measures it"
    why: "BGP doesn't measure delay. The choice comes from the attributes on the routes."
  - text: "Because the drill tells r1 to"
    why: "The drill only acts on the r2–r4 link. r1's choice is its own BGP decision."
```

## Part 4 — The same outage, run again

One run tells you what happened; a second run of the same fault tells you what your change did. Now the inhibition rule is in place. What will the pager receive this time?

**Task 4.** Start the drill again and watch the pager. Wait for the page (30 seconds after the start in the test run, whose 5-minute window still held run A's failures; up to a couple of minutes if it doesn't), and then for BGP to go down (the drill loses every packet from 3 minutes in), then Ctrl-C:

```bash on:noc
drill start
tail -f /var/log/pager.jsonl | cut -c1-110
```

Fix the link as in Task 3, on `r2` and on `r4`. Then compare what `pager` received in each run:

```bash on:noc
cut -c1-110 /var/log/pager.jsonl
```

| Run | Inhibition rule | What reaches the pager |
|---|---|---|
| A (Task 1) | none | `LinkOutputDrops`, `SLOFastBurn`, `BGPPeerDown` for `r2` and `r4` |
| B (Task 4) | `LinkOutputDrops` mutes `BGPPeerDown` and `LinkDown` on the same host | `LinkOutputDrops`, `SLOFastBurn`; `BGPPeerDown` shows in Alertmanager as inhibited |

The table is what the rule predicts; read your two runs from `pager.jsonl` against it. In this lab's test run, run B's new lines held `SLOFastBurn` only: no `BGPPeerDown`, and no second `LinkOutputDrops` either. Alertmanager sends a firing alert again only when its group changes or `repeat_interval` (4 hours here) has passed, so check in Alertmanager whether `LinkOutputDrops` had ever stopped firing between your runs.

The cause and the page still arrive; the consequences wait in Alertmanager in case someone wants them.

One question to keep: if `r2` lost a BGP session for another reason while its link also dropped a few packets, the rule would mute that too. That's the cost of every inhibition: the wider the rule, the more it can hide.

```show
title: "What the pager received, run A and run B"
text: "Step through the two runs of the same drill, without and with the inhibition rule."
simplifies: "Alert names only; each run's times are in pager.jsonl. Run B shows what the rule predicts; the test run sent no second LinkOutputDrops."
scene: {type: table, from: "noc-incident: /var/log/pager.jsonl after Tasks 1 and 4"}
tables:
  "notifications":
    columns: [alert, run A, run B]
    rows:
      - [LinkOutputDrops, sent, sent]
      - [SLOFastBurn, sent, sent]
      - [BGPPeerDown r2, sent, inhibited]
      - [BGPPeerDown r4, sent, inhibited]
simulate:
  - caption: "Run A, no rule: the cause, the page and both consequences reach the pager."
    mark: {notifications: {BGPPeerDown r2: {run A: warn}, BGPPeerDown r4: {run A: warn}}}
  - caption: "Run B, with the rule: the same cause and page, but r2's and r4's BGPPeerDown wait in Alertmanager while each host's LinkOutputDrops fires."
    mark: {notifications: {BGPPeerDown r2: {run B: ok}, BGPPeerDown r4: {run B: ok}}}
```

```quiz
question: "The rule says equal: [host]. What would change without it?"
choices:
  - text: "Drops on any router would mute BGPPeerDown on every router, including sessions down for unrelated reasons"
    correct: true
    why: "equal ties the cause to consequences on the same host. Without it, one drop alert anywhere hides every session alert."
  - text: "Nothing: Alertmanager matches hosts by itself"
    why: "It only compares the labels that equal lists."
  - text: "The rule would stop working at all"
    why: "It would work, and mute far more than meant."
```

## Implementation notes

- The drill runs on the routers: each one asks `noc` for its drill number every 3 seconds, and a new number starts the fault once. Don't read it before you've worked the incident: what it does is what you're asked to find.
- The page's windows are scaled down from the SRE workbook's (5 minutes and 25 seconds for 1 hour and 5 minutes) so a drill pages in about a minute. A real service would use the workbook's.
- Prometheus stamps every scraped value and every alert with its own clock, at the scrape or evaluation, so its times are "by", within 5 seconds of the event. Flow records carry `r1`'s times; log lines each router's; traps and pages `noc`'s receive time.
- `r3`'s backup path has 20 ms of delay added each way on its link to `r4`, so the two paths are not the same; the probe's phases show it once traffic moves.

## Summary

- A page fires on what users feel, so it says that something is wrong, not why. The work after it is to find the signal that explains it.
- The burn-rate page needs a long and a short window over the line together. The long one keeps one bad fetch from paging, and the short one ends the page soon after recovery.
- Each source answers one question: the probe says since when, the flow records say which way the traffic goes, the interface metrics say where packets are lost, and the BGP traps say which sessions ended and why.
- You walked back from the page to the first cause, packet loss on the r2–r4 link. The probe failed only some fetches, the traffic hadn't moved, and the queues at both ends of that link were dropping.
- The BGP sessions ended minutes later, when no keepalive had got through for the whole hold time: a consequence of the same loss.
- Loss added by a queue is counted in that queue's own counter on the sending side, not in the interface's counters.
- You wrote an inhibition rule that mutes a router's session and link alerts while its queue-drop alert fires. A muted alert still exists; it only doesn't reach the pager.
- You removed the cause and ran the same drill again, which showed what the rule changed. The wider an inhibition rule is, the more it can hide.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Black-box monitoring | Testing a service from outside, the way a user would | The page is where you start, not where the cause is |
| White-box monitoring | Reading signals from inside the systems, here the routers | The page is where you start, not where the cause is |
| Burn rate | How fast a service spends its error budget | Before you start |
| Long and short window | The two spans an error ratio must exceed together before the page fires | The page is where you start, not where the cause is |
| Inhibition rule | An Alertmanager rule that mutes target alerts while a source alert with the same chosen labels fires | Cause, consequence, and inhibition |
| Hold time | How long BGP waits without hearing from a peer before it ends the session | Cause, consequence, and inhibition |
| Hold Timer Expired | The BGP error, code 4, sent when the hold time runs out | Part 2 |
| Queueing discipline (qdisc) | The queue the kernel puts a packet in before the interface sends it | Packet loss shows where the queue is |
| netem | A queueing discipline that adds delay, loss, duplication or corruption, for testing | Part 3 |
| First cause | The earliest record that explains the others | Part 2 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check noc-incident
```

## Further consideration

1. `SLOFastBurn` paged 21 seconds after the first cause was visible in the test run, and 111 seconds in an earlier one. What would a page on `LinkOutputDrops` gain, and what would it cost the people on call?
2. The network healed itself by moving traffic to `r3`, and the users were fine again. Should the page keep firing until the link is fixed? What does your answer say about what a page is for?
3. The inhibition rule here matches on `host`. Which label would you need to mute a BGP alert on `r1` caused by a drop on `r2`?
4. The timeline mixes four clocks. Which records would move if `r2`'s clock were 30 seconds slow, and how would you see it?

## Reference

- [Google SRE workbook: Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/): Table 5-8, burn rates and windows (Concepts, Part 1).
- [Prometheus Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/): `inhibit_rules`, `source_matchers`, `target_matchers`, `equal` (Part 2).
- [node_exporter](https://github.com/prometheus/node_exporter): the `qdisc` collector, off by default (Concepts).
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): `loss` (Part 3).
- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html): BGP hold timer and the Hold Timer Expired error, code 4 (Part 2).
- [RFC 4273](https://www.rfc-editor.org/rfc/rfc4273.html): BGP4-MIB, `bgpBackwardTransition` (Part 2).
- Rob Ewaschuk, [Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/), Google SRE book, chapter 6: black-box monitoring is symptom-oriented, its benefit for paging and its blind spot (Concepts).
- Steven Thurgood et al., [Alerting on SLOs](https://sre.google/workbook/alerting-on-slos/), Google SRE workbook, chapter 5: 2% of a 30-day budget in one hour as burn rate 14.4 (Tables 5-6 and 5-8), the short window at one-twelfth of the long one (Concepts); the authors (Introduction).
- [RFC 1105](https://www.rfc-editor.org/rfc/rfc1105.html), BGP, K. Lougheed and Y. Rekhter, June 1989 (Introduction).
- RFC 4271, §2 (TCP as transport), §4.2 (hold time zero or at least 3 s), §4.4 (no TCP keep-alive; KEEPALIVE at a third of the hold time), §4.5 (subcode 0, Unspecific), §6.5 (Hold Timer Expired), §10 (90 s suggested default); link in the RFC 4271 entry above (Concepts, Part 2).
- RFC 4273, bgpBackwardTransition carries bgpPeerLastError, the last error code and subcode (Part 2); link in the RFC 4273 entry above.
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): what netem is for (Part 3), and its author, Stephen Hemminger, inspired by NISTnet (Part 3).
- [tc(8)](https://man7.org/linux/man-pages/man8/tc.8.html): what a qdisc is, the queue a packet enters before its interface (Concepts).
