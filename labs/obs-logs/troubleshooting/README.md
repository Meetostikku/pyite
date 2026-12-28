# Logs troubleshooting: the silent router, the session that never came back and the alert that never fired

## Before you start

- The `syslog-pipeline` series, all four steps: the relay, its forward to `logs` over the Transmission Control Protocol (TCP), Loki's labels and LogQL, and Loki's rules. This lab's network is that series' network after its last step, with three things broken.
- `services-logging-snmp`: a router's first syslog message, from an SR Linux router. Its FRR version, services-logging-snmp-frr, teaches the `log syslog` command of FRRouting (FRR).

## Scenario

The site's log path has been running for a week. Three tickets are open:

1. **"No logs from r3."** r3 was rebuilt yesterday. Its routing works, but nobody can find a line from it in Loki since.
2. **"srl1 says its Border Gateway Protocol (BGP) session to r3 is down."** Loki shows srl1's session to r3 going down this morning, and nothing after. `show network-instance default protocols bgp neighbor` on srl1 says the session is established.
3. **"The flapping alert doesn't work."** A tester took a session down three times in five minutes to try the new `BGPSessionFlapping` alert. Nothing reached Alertmanager.

| Node | Role |
|---|---|
| `r1`, `r2`, `r3` | FRR routers, each with BusyBox syslogd forwarding to `relay` over the User Datagram Protocol (UDP) |
| `srl1` | a router that runs Nokia's SR Linux, sending its BGP messages to `relay` itself |
| `relay` | rsyslog: listens on UDP 514, archives each sender in `/var/log/senders/`, forwards to `logs` over TCP with a disk-assisted queue |
| `logs` | rsyslog (archive in `/var/log/remote/`), Promtail, Loki with its ruler (the part that runs rules on a schedule), Prometheus, Alertmanager and Grafana |

Each ticket is closed when the line or the alert that's missing is where the team looks for it, and the fix is in the place that was wrong: don't route around the relay, and don't loosen a filter or a rule further than it needs.

## Concepts for this lab

### Follow the line one hop at a time

A log pipeline is a chain of separate programs: routing daemon, local syslog daemon, relay, collector, log store and rule engine. A missing alert in Alertmanager can stem from a problem at any hop, all the way back to the router.

Every log line in this network takes the same path, and each hop has its own evidence:

| Hop | Where to look |
|---|---|
| the program logs it | FRR: `show running-config \| include log`; SR Linux: `info from running / system logging` |
| the router's syslog daemon sends it | `tr '\0' ' ' < /proc/$(pidof syslogd)/cmdline` in the shell (its `-R` says where); on SR Linux, the remote server's `transport`, `remote-port` and filters |
| the relay receives it | `ss -lnu` (what the relay listens on), `tcpdump -ni eth3 udp` (what arrives), `ls -l /var/log/senders/` |
| the relay forwards it | `/etc/rsyslog.d/forward/*.conf`, the queue's files in `/var/spool/rsyslog/` |
| logs archives it | `/var/log/remote/<host>.log` |
| Loki stores it | `lq '{host="..."}'`, `logcli series '{}'` for the labels that exist |
| a rule finds it | the rule's `expr`, run by hand with `lq` |

Start where the ticket says the line is missing, and walk back towards the router until you find it. The fault is between the last hop where you saw it and the first where you didn't.

```show
title: "A line's path, and where each ticket says it's missing"
text: "The hops one log line takes in this network. Each ticket says the line is missing at the right-hand end; finding the hop where it stops is the ticket."
simplifies: "Where each line goes missing is not shown: finding it is the ticket."
scene:
  type: lanes
  from: "syslog-troubleshooting: the path of one log line, after the syslog-pipeline series"
  lanes: [{line: one log line}]
  slots: [{rtr: router}, {rly: relay}, {col: logs}, {loki: Loki}, {rule: rules}]
simulate:
  - caption: "The router's program logs a line, and its syslog daemon sends it to the relay over UDP."
    pins: {now: rtr}
    mark: {line.rtr: {text: "logged, sent over UDP", tone: info}}
  - caption: "The relay archives it per sender and forwards it over TCP, through its queue."
    pins: {now: rly}
    mark: {line.rly: {text: "archived, forwarded", tone: info}}
  - caption: "logs archives it and Promtail pushes it to Loki with its labels."
    pins: {now: loki}
    mark: {line.col: {text: archived, tone: info}, line.loki: {text: "stored, labeled", tone: info}}
  - caption: "Every 30 s Loki's ruler runs its queries over the stored lines; what matches becomes a metric or an alert."
    pins: {now: rule}
    mark: {line.rule: {text: "matched?", tone: warn}}
```

### Not sent, sent but dropped, stored but not matched

Before changing any configuration, classify which failure mode you are facing.

Tweaking a query when a line never left the router, or editing a relay when the line is already stored under a different label, wastes time and risks breaking working parts of the pipeline.

A line missing from a query can be missing for three different reasons, and each needs different evidence:

- **Not sent.** The program didn't log it, or the daemon sent it somewhere else. Evidence: the router's own copy (`/var/log/messages`), and a capture on the path.
- **Sent but dropped.** A filter on the way, at the sender, the relay or the collector, threw it away on purpose. Evidence: lines of some kinds arrive and others never do; the filter's settings against the kinds that are missing.
- **Stored but not matched.** The line is in Loki, but the query or rule asks for something it doesn't have. Evidence: a broader query finds it; the labels it has (`logcli series`) against the ones the query asks for.

## Part 1 — Ticket 1: no logs from r3

### Where to look

1. On `logs`: is there anything from r3 at all? `lq '{host="r3"}' --since=1h`, and `ls -l /var/log/remote/`.
2. On `relay`: `ls -l /var/log/senders/`. When did `r3.log` last change?
3. On `r3`: is FRR logging (`show running-config | include log`)? Is the router keeping its own copy (`tail /var/log/messages` in the shell)? Where is its syslog daemon sending? BusyBox's `pgrep -a` shows no arguments, so read them from `/proc`: `tr '\0' ' ' < /proc/$(pidof syslogd)/cmdline`.
4. On `relay`: what does it listen on (`ss -lnu`), and what arrives from r3 (`tcpdump -ni eth3 udp or icmp`, while you clear a session on r3)?

```show
title: What arrives at the relay from r3
text: "Watch r3's log LAN while you clear one of r3's sessions: which packets come from r3, where they are addressed, and whether the relay answers."
live:
  link: relay:eth3
  filter: udp or icmp
  label: syslog and ICMP
  color: "#e8590c"
```

When a UDP datagram reaches a port where nothing listens, the receiving host should answer ([Request for Comments (RFC) 1122 §3.2.2.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.2.2.1) says SHOULD), and Linux does, with an Internet Control Message Protocol (ICMP) "port unreachable" message, and the datagram is gone.

The sender's syslog daemon doesn't retry: syslog has no acknowledgement ([RFC 5426 §3.2](https://www.rfc-editor.org/rfc/rfc5426.html#section-3.2)).

**Task 1.** Get r3's lines into Loki again, through the relay, as the other routers' lines get there. Then make r3 log something new, for example `clear bgp 10.0.23.0` on r3.


## Part 2 — Ticket 2: the session that never came back

### Where to look

1. In Loki: what does srl1 send at all? `lq '{host="srl1"}' --since=1h`, and its streams: `logcli --addr=http://127.0.0.1:3100 series '{host="srl1"}'`. Which labels and values do its lines carry, and which session changes do they show?
2. In `syslog-pipeline-collect` you saw srl1's BGP manager log a session change. Its line for the session going down, from that lab's measured run:

```text
<180>1 2026-12-24T00:14:50.628712+00:00 srl1 sr_bgp_mgr … Peer 10.0.34.0 … IDLE … RECVNOTIFY
```

3. Decode that line's priority value (below). Then find srl1's line for the same session coming back up, in that lab's Task 4 on `relay`, and decode its priority value the same way.
4. On `srl1`: `info from running / system logging remote-server 192.168.14.1`. What does each filter let through, and which of the lines you decoded would pass it?
5. On `relay`: `tail /var/log/senders/srl1.log`. Are the same kinds missing there too? Then the line was dropped before the relay.

A syslog line's **priority value** (PRI), the number in angle brackets, is the facility times 8 plus the severity. To take one apart, divide it by 8: the whole part is the facility, the remainder the severity. The facilities this network uses are local6 (22) and local7 (23). The severities, from most to least severe: emergency 0, alert 1, critical 2, error 3, warning 4, notice 5, informational 6, debug 7.

```show
title: "What in a line a filter can match"
text: "Step through decoding the priority value of srl1's line for a session going down, from syslog-pipeline-collect."
simplifies: "One line from a measured run; every syslog line's PRI comes apart the same way."
scene: {type: table, from: "syslog-pipeline-collect, Task 4: SR Linux sr_bgp_mgr"}
tables:
  "srl1's line for the session going down":
    columns: [event, PRI, facility, severity]
    rows:
      - [session down, "180", "local6 (22)", "warning (4)"]
simulate:
  - caption: "The number in angle brackets is the PRI: 180."
    mark: {"srl1's line for the session going down": {session down: {PRI: info}}}
  - caption: "180 divided by 8 is 22, remainder 4: 22 × 8 + 4 = 180."
    mark: {"srl1's line for the session going down": {session down: {facility: info, severity: info}}}
  - caption: "Facility 22 is local6 and severity 4 is warning. Decode any other line, or a filter's threshold, the same way and compare."
    mark: {"srl1's line for the session going down": {session down: {severity: warn}}}
```

**Task 2.** Get srl1's line for its session to r3 coming back up into Loki, without sending more of srl1's subsystems than BGP. Then restart the session from r3 (`neighbor 10.0.34.1 shutdown`, then `no neighbor 10.0.34.1 shutdown`, under `router bgp 65003`).


## Part 3 — Ticket 3: the alert that never fired

### Where to look

1. In Alertmanager: `amtool --alertmanager.url=http://127.0.0.1:9093 alert query`. In Loki's ruler: `wget -qO- http://127.0.0.1:3100/prometheus/api/v1/alerts`. Is the alert there at all, even as pending?
2. Is the rule loaded? `wget -qO- http://127.0.0.1:3100/loki/api/v1/rules`. The recording rule in the same group: does Prometheus have `bgp:session_changes:count5m`?
3. Run the alert's `expr` by hand, without `>= 3`, as a query: in Grafana's **Explore** with the Loki data source, or with `lq`. Then take parts off it until it returns lines.
4. Compare each label the rule asks for with the labels the lines have: `logcli --addr=http://127.0.0.1:3100 series '{app="bgpd"}'`.

A Loki rule whose query matches no lines isn't an error: the query is valid, and it returns nothing, so the rule loads, runs every 30 seconds and never has a value.

```show
title: "Taking a rule's query apart"
text: "Step through testing a rule by hand: the whole expression, then its parts, until one returns lines."
simplifies: "The order to try the parts in; this card doesn't show what each returns here, which is the ticket."
scene: {type: table, from: "syslog-troubleshooting, Ticket 3: the method"}
tables:
  "the alert's expression, piece by piece":
    columns: [piece, try it as]
    rows:
      - [stream selector, "lq '{…}'"]
      - [line filters, "lq '{…} |= …'"]
      - [regexp parser, "lq '{…} |= … | regexp …'"]
      - [count and threshold, "the rule's expr without >= 3"]
simulate:
  - caption: "Start with the selector alone. If it returns nothing, nothing after it can: the fault is in the selector, or the lines' labels."
    mark: {"the alert's expression, piece by piece": {stream selector: {piece: info}}}
  - caption: "Add each line filter and the parser in turn. The piece that turns lines into nothing is the one to read closely."
    mark: {"the alert's expression, piece by piece": {line filters: {piece: info}, regexp parser: {piece: info}}}
  - caption: "Only when the lines are right does the count matter: is it 3 or more for one host and peer?"
    mark: {"the alert's expression, piece by piece": {count and threshold: {piece: ok}}}
```

**Task 3.** Make `BGPSessionFlapping` fire when one session goes down three times within 10 minutes, without changing what it counts or its threshold. Then flap r2's session to r1 three times, about 15 seconds apart (`neighbor 10.0.12.0 shutdown`, a few seconds, `no neighbor 10.0.12.0 shutdown`, under `router bgp 65002`).


## Summary

- Every line here takes the same path: the program, the router's syslog daemon, the relay, the collector, Loki and the rules.
- Each hop keeps evidence of its own, so you can look for the line there instead of guessing.
- Start where the ticket says the line is missing and walk back towards the router. The fault is between the last hop where you saw the line and the first where you didn't.
- A missing line was either not sent, sent but dropped, or stored but not matched, and each needs different evidence.
- Decide which of the three you face before you change any configuration.
- Make the fix in the place that was wrong, and don't route around the relay.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hop | One program a line passes through between the router and the rules | Follow the line one hop at a time |
| Router's own copy | The log file the router's syslog daemon keeps locally | Not sent, sent but dropped, stored but not matched |
| Archive | The files in which the relay and the collector keep each sender's lines | Follow the line one hop at a time |
| Not sent | The program didn't log the line, or the daemon sent it somewhere else | Not sent, sent but dropped, stored but not matched |
| Sent but dropped | A filter on the way threw the line away on purpose | Not sent, sent but dropped, stored but not matched |
| Stored but not matched | The line is in Loki, but the query asks for something it doesn't have | Not sent, sent but dropped, stored but not matched |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check syslog-troubleshooting
```

## Security lens

- **A silent source is a finding.** A router that stops logging looks like a quiet router. Someone covering their tracks would want exactly that, so a source that goes silent deserves a look before it deserves trust. Loki can alert on it: LogQL's `absent_over_time({host="r3"}[15m])` has a value only when the stream had no lines in the last 15 minutes.
- **Filters are configuration.** A filter at a sender or the relay, or a rule in Loki, can hide events as well as a deleted log would. Keep sender filters and rule files under review like any other configuration.
- **Fix it at the hop that broke.** Routing a sender straight to the collector to get around a broken relay works, and leaves a path the site's controls (the relay's sender table, its queue) don't cover.

## Further consideration

1. What would make a loss of log lines visible on the day it begins, rather than a day later?
2. A site might want warning and above from most subsystems, and everything from BGP. How would you write that on SR Linux, and how would you prove it lets through what you meant?
3. How would you test a new rule or filter before trusting it, every time, so that a mistake in it can't reach production?

## Reference

- [RFC 5424, The Syslog Protocol](https://www.rfc-editor.org/rfc/rfc5424.html): PRI, facilities and severities (Part 2).
- [RFC 5426, Transmission of Syslog Messages over UDP](https://www.rfc-editor.org/rfc/rfc5426.html): syslog has no acknowledgement, so no retransmission (Part 1).
- [RFC 1122, Requirements for Internet Hosts](https://www.rfc-editor.org/rfc/rfc1122.html): a host should answer a datagram to a port with no listener with ICMP port unreachable (Part 1).
- [BusyBox, syslogd](https://busybox.net/downloads/BusyBox.html): `-R` and `-L` (Part 1).
- [Nokia SR Linux, Logging](https://documentation.nokia.com/srlinux/25-7/books/config-basics/logg.html): remote servers, subsystems and their filters (Part 2).
- [Grafana Loki 2.9, Alerting and recording rules](https://grafana.com/docs/loki/v2.9.x/alert/): the ruler and its rules (Part 3).
- [Grafana Loki 2.9, Log queries](https://grafana.com/docs/loki/v2.9.x/query/log_queries/): stream selectors, line filters and parsers (Part 3).
- [Grafana Loki 2.9, LogCLI](https://grafana.com/docs/loki/v2.9.x/query/logcli/): `logcli series` (Part 3).
- [Grafana Loki 2.9, Metric queries](https://grafana.com/docs/loki/v2.9.x/query/metric_queries/): `count_over_time` and `absent_over_time` (Part 3, Security lens).
