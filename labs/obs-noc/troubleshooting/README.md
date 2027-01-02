# Troubleshooting the NOC: three tickets, two signals each

## Introduction

**Where this picks up.** `noc-reading-correlation` showed that records from different signals join on time and labels, and `noc-stack` built one network operations center (NOC) host that runs every pipeline of this area. `noc-incident` then walked one outage from the page back to its first cause. This lab keeps the same network and the same method, and changes what arrives: not a page, but tickets.

**Why two signals.** A ticket is a complaint from a person, and a complaint names a symptom, not a cause. Any one signal can mislead on its own, so the habit this lab builds is to find a second, independent source that tells the same story before you change anything. The Concepts give the case for that habit from Google's Site Reliability Engineering (SRE) book, and the few mechanisms you'll need to read the evidence.

**Where this lab fits.** This is the last of four lessons in "One outage, every signal", the Observability module that joins every earlier signal on one network. The next module, `obs-tracing`, follows a single request through the services it crosses, starting with `trace-primer`.

## Before you start

- `noc-stack` and `noc-incident`: the same network and the same `noc` host, with every pipeline, `timeline`, and the walk from a symptom back to its first cause.
- `noc-reading-correlation`: whose clock stamps each signal, and why two signals that agree are worth more than one that shouts.
- Basic Border Gateway Protocol (BGP): how a router picks one best path from the attributes on its routes.

## Scenario

The network operations center (NOC) has been running for a month. Three tickets are open, and each one came with a complaint, not a cause:

1. **"web1 is slow."** Users at the site say pages from `web1` take longer than they used to. No link is down, no BGP session has dropped, and no alert has fired.
2. **"RouterLogsQuiet keeps flapping for r3."** The alert that says a router has gone silent fires and resolves, over and over, for `r3`. Someone checked: `r3` logs its heartbeat every 30 seconds, like the others.
3. **"cli2 can't reach web1."** The user on `cli2` says nothing works. There is no alert at all, and every interface on the path is up.

| Node | Role |
|---|---|
| `r1` | FRRouting (FRR), autonomous system (AS) 65001, the site router; exports flow records from its two uplinks |
| `r2` | FRR, AS 65002, the primary path to `web1` |
| `r3` | FRR, AS 65003, the backup path, a longer route (20 ms each way to `r4`) |
| `r4` | FRR, AS 65004, `web1`'s router |
| `cli1`, `cli2` | users, each sending a steady stream of the User Datagram Protocol (UDP) to `web1` |
| `probe1` | blackbox_exporter: fetches `web1`'s page every 5 s the way a user would |
| `web1` | nginx |
| `noc` | every collector, Prometheus, Alertmanager, `pager`, Grafana, `timeline` |

The design, as the team wrote it down: `r1` and `r4` prefer routes learned from `r2` (local preference 200), so traffic both ways takes the primary path while it works. Every node keeps Coordinated Universal Time (UTC). Grafana's login is `admin` / `pyite-lab`, this lab's test credential.

Each ticket is closed when its symptom is gone and the fix is at the place that was wrong. Don't fix a ticket by changing what the noc watches: the noc is telling the truth in all three.

## Concepts for this lab

### Two signals that agree

A single signal can mislead: a metric that is late, a log line with a wrong time, a missing record that only means the exporter stopped. The habit to build is to find a second, independent signal that tells the same story before you change anything. In each ticket here, one source shows the symptom and another explains it; the sources that show nothing are evidence too.

Google's Site Reliability Engineering (SRE) book makes the case for this habit in its chapter on monitoring, by Rob Ewaschuk: if web servers seem slow on database-heavy requests, you need both how fast the web server sees the database and how fast the database thinks it is. Without both views, the chapter says, you can't tell a slow database server from a network problem between the two ([Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/)). One signal tells you something is wrong; a second, taken from somewhere else, tells you where.

| If the ticket says... | First look at | Then ask, to confirm or rule out |
|---|---|---|
| slow, nothing down | the probe's phases (`probe_http_duration_seconds` by `phase`) | the flow records' `link`: which way is the traffic going? Then the routers' route choice |
| an alert flaps | the alert's own expression and the data it reads | the two times on each log line: when the router wrote it, when `noc` received it |
| traffic stopped, no alert | the flow records: whose conversations are missing? | the interface counters on the way in, and the router's forwarding decision for that source |

### What each probe phase measures

blackbox_exporter splits each fetch into phases, as the label `phase` of `probe_http_duration_seconds`: `resolve` (looking up the name), `connect` (the Transmission Control Protocol (TCP) handshake), `tls` (none here: the page is plain Hypertext Transfer Protocol (HTTP)), `processing` (from the request sent to the first byte back) and `transfer` (reading the reply). A phase that grows tells you where the time went: a slower network path grows `connect`, since the handshake is one round trip, while a slow server grows `processing`.

### Two times on every log line

Every line in `/var/log/remote/<router>.log` on `noc` starts with two times: when rsyslog received it (`timegenerated`, `noc`'s clock), then `reported=`, the time the router wrote in the line (`timereported`, the router's clock). Alloy passes the router's time on to Loki (`use_incoming_timestamp = true`), so a Loki query over "the last minute" asks about the router's clock, not `noc`'s. The two times should be within a fraction of a second on a local network; a steady gap between them is a clock problem at the sender.

The containers in this lab share one kernel clock, so no router can really keep a wrong time. To make clocks teachable, each router's log lines are stamped by a small relay, `logclock`, that adds the offset in `/etc/pyite/clock` (`offset_seconds=`) to the kernel's time. On a real router this would be its clock, set by hand or by the Network Time Protocol (NTP).

### What the kernel decides, besides the routes

FRR chooses routes and hands them to the Linux kernel, but the kernel forwards each packet, and it reads more than one routing table to do so. Its policy rules (`ip rule show`) come first: each rule, lowest number first, can send a packet to a table, or drop it, and the main table, where FRR puts its routes, is just the rule numbered 32766 ([ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html)). So `show ip route` can show a perfect route that a packet never uses.

To see the whole decision for one packet, ask the kernel rather than FRR: `ip route get <destination> from <source> iif <interface>` asks what it does with one packet from that source arriving on that interface ([ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html)). Compare its answer with FRR's.

## Part 1 — Ticket 1: web1 is slow

### Where to look

1. On `noc`: `prom 'probe_http_duration_seconds'`. Which phase is larger than you'd expect for a network of four routers? Compare it with `probe_duration_seconds` over the last hour in Grafana's **Explore**.
2. On `noc`: `tail -n 8 /var/log/noc/flows.log`. Which of `r1`'s links does each record name?
3. On `r1`: `show ip route 203.0.113.10`, then `show ip bgp 203.0.113.10`. Which path is chosen, and which attribute decided it?
4. Compare what you find with the design in the Scenario. Where is each attribute set (`show running-config`)?

```show
title: "The probe's phases, and the question each answers"
text: "Step through the phases of one fetch of web1's page, and what a larger value in each would point to."
simplifies: "The method only; this card doesn't show this lab's values, which are the ticket."
scene: {type: table, from: "blackbox_exporter prober/http.go: phase label of probe_http_duration_seconds"}
tables:
  "one fetch, phase by phase":
    columns: [phase, what it times, a larger value points to]
    rows:
      - [resolve, "the name lookup", "the name server"]
      - [connect, "the TCP handshake", "the network path"]
      - [processing, "request to first byte", "the server"]
      - [transfer, "reading the reply", "path or server"]
simulate:
  - caption: "connect is one round trip: the first TCP packet out and its answer back. A longer path makes it longer, whatever the server does."
    mark: {"one fetch, phase by phase": {connect: {"a larger value points to": info}}}
  - caption: "processing is the server's time to answer, plus one more round trip. If only it grows, look at web1 before the network."
    mark: {"one fetch, phase by phase": {processing: {"a larger value points to": info}}}
  - caption: "The flow records then say which way the traffic goes. Two signals that agree before you touch a router."
    mark: {"one fetch, phase by phase": {connect: {phase: ok}}}
```

**Task 1.** Make the site's traffic to `web1` take the path the design says, by fixing the policy where it is wrong. The check passes when `r1`'s route to `web1`'s network goes through `r2`.

## Part 2 — Ticket 2: RouterLogsQuiet flaps for r3

### Where to look

1. On `noc`: the rule, `cat /etc/loki/rules/fake/router-logs.yaml`. What does `absent_over_time(...[1m])` ask, and over whose clock?
2. On `noc`: run the rule's expression yourself, `lq 'absent_over_time({job="syslog", host="r3", app="heartbeat"}[1m])'`, a few times, 10 seconds apart. Then the same for `r2`.
3. On `noc`: `for f in /var/log/remote/r*.log; do grep heartbeat "$f" | tail -n 1; done`. Compare the two times on each line, router by router.
4. On the router whose times disagree: where does its clock come from? (The Concepts, "Two times on every log line".)

```show
title: "The two times on each router's heartbeat"
text: "Step through reading the received and reported times on each router's last heartbeat line."
simplifies: "The method only; this card doesn't show this lab's gaps, which are the ticket."
scene: {type: table, from: "noc-troubleshooting: /var/log/remote/<router>.log, rsyslog's archive template"}
tables:
  "a heartbeat line, per router":
    columns: [router, received (noc's clock), reported (router's clock), gap]
    rows:
      - [r1, "timegenerated", "timereported", "?"]
      - [r2, "timegenerated", "timereported", "?"]
      - [r3, "timegenerated", "timereported", "?"]
      - [r4, "timegenerated", "timereported", "?"]
simulate:
  - caption: "The first time on each line is noc's: when rsyslog received the message. It is the same clock for every router."
    mark: {"a heartbeat line, per router": {r1: {"received (noc's clock)": info}, r2: {"received (noc's clock)": info}, r3: {"received (noc's clock)": info}, r4: {"received (noc's clock)": info}}}
  - caption: "The second is the router's own. Loki files the line under that time, so a rule over the last minute reads the router's clock."
    mark: {"a heartbeat line, per router": {r1: {"reported (router's clock)": warn}, r2: {"reported (router's clock)": warn}, r3: {"reported (router's clock)": warn}, r4: {"reported (router's clock)": warn}}}
  - caption: "On a local network the gap should be well under a second. Work out each router's gap yourself."
    mark: {"a heartbeat line, per router": {r1: {gap: muted}, r2: {gap: muted}, r3: {gap: muted}, r4: {gap: muted}}}
```

**Task 2.** Stop the flapping by fixing its cause at the sender, without changing the rule. The check passes when the newest heartbeat from `r3` carries a reported time within 5 seconds of the time `noc` received it.

## Part 3 — Ticket 3: cli2 can't reach web1

### Where to look

1. On `noc`: `tail -n 20 /var/log/noc/flows.log`. Which source addresses send to `web1`? Whose conversations are missing?
2. On `noc`: `prom 'rate(node_network_receive_bytes_total{host="r1"}[30s])'`. Does `r1` still receive on the interface towards that user? Then the traffic reaches the router and goes no further.
3. On `r1`: `show ip route 203.0.113.10` says where the routes point. In the shell, ask the kernel what it does with one packet from that source: `ip route get 203.0.113.10 from <source> iif <interface>`.
4. If the kernel's answer and FRR's route disagree, find what in the kernel's lookup made the difference. (The Concepts, "What the kernel decides, besides the routes".)

```show
title: "cli2's stream, arriving at r1"
text: "Watch what reaches r1 from cli2's LAN, and compare it with the flow records r1 exports for its uplinks."
live:
  link: r1:eth2
  filter: udp
  label: cli2 UDP
  color: "#e8590c"
```

**Task 3.** Get `cli2`'s traffic to `web1` again, by removing what stops it, and nothing else. The check passes when `cli2` pings `203.0.113.10`.

## Summary

- One signal can mislead. Find a second, independent signal that tells the same story before you change anything.
- One source shows the symptom and another explains it, and a source that shows nothing is evidence too.
- The probe splits each fetch into phases, and the phase that grows tells you where the time went.
- Every line in noc's log archive starts with two times: when noc received it, and the time the router wrote in it. On a local network they should be within a fraction of a second.
- Loki files these lines under the router's time, so a query over the last minute asks about the router's clock.
- FRR chooses the routes, but the kernel forwards each packet, and it reads its policy rules before the main table that holds FRR's routes. Ask the kernel as well as FRR.
- You can ask the kernel what it would do with one packet from a given source and interface, and compare that with FRR's route.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Independent signal | A signal taken from somewhere else, which can confirm or rule out what the first one says | Two signals that agree |
| Probe phase | One timed part of a fetch: resolve, connect, tls, processing or transfer | What each probe phase measures |
| Received time | When rsyslog on noc got the line, by noc's clock | Two times on every log line |
| Reported time | The time the router wrote in the line, by the router's clock | Two times on every log line |
| Policy rule | A kernel rule, read lowest number first, that selects the routing table for a packet | What the kernel decides, besides the routes |
| Main table | The kernel routing table where FRR puts its routes | What the kernel decides, besides the routes |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check noc-troubleshooting
```

## Further consideration

1. Ticket 1 broke no link and fired no alert. Which signal would you alert on to catch it the day it happened, and at what threshold? What would that alert cost in false pages?
2. In Ticket 2, Loki filed the lines under the router's time. What would change if Alloy used the time it received them instead, and what would you lose?
3. Ticket 3's traffic was dropped without a counter on any interface showing it. Which other signals on this network could have shown it, and which ones can't by design?

## Implementation notes

- The routers' clocks are simulated: the containers share one kernel clock, so `logclock` on each router stamps its syslog lines with the kernel's time plus `offset_seconds` from `/etc/pyite/clock`. Only syslog lines use it; FRR, the exporters and the traps use the kernel's clock.
- `r3`'s link to `r4` has 20 ms of delay added each way (`netem`), so the backup path is measurably longer than the primary one.

## Reference

- Rob Ewaschuk, [Monitoring Distributed Systems](https://sre.google/sre-book/monitoring-distributed-systems/), Google SRE book, chapter 6, Black-Box Versus White-Box: telling a slow database from a network problem needs both views (Concepts).
- [blackbox_exporter, prober/http.go](https://github.com/prometheus/blackbox_exporter/blob/master/prober/http.go): the `phase` label of `probe_http_duration_seconds` (Part 1).
- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html): BGP route selection, local preference first (Part 1).
- [rsyslog properties](https://docs.rsyslog.com/doc/configuration/properties.html): `timereported` and `timegenerated` (Part 2).
- [Grafana Alloy: loki.source.syslog](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.syslog/): `use_incoming_timestamp` in the syslog listener (Part 2).
- [Loki metric queries](https://grafana.com/docs/loki/latest/query/metric_queries/): `absent_over_time` (Part 2).
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): the routing policy database and the order its rules are read in (Concepts).
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `ip route get`, a lookup for one packet, with `from` and `iif` (Concepts, Part 3).
