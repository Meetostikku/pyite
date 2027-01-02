# Every signal on one network, provisioned from one inventory

## Introduction

**What this lab builds.** `noc-reading-correlation`, the lesson before this one, showed that records from different signals can be joined on only two keys, time and labels, and walked a recorded outage from the page back to its first cause. This lab builds the network that lesson talks about: one network operations center (NOC) host that runs every pipeline of this area side by side, and one inventory file from which every collector's list of devices is written.

**The problem it solves.** Each monitoring program keeps its own list of what to watch, and lists kept by hand drift apart. A device missing from a list raises no alarm: it is simply silent, and silence looks like health. Writing every program's list from one source gives each pipeline the same devices under the same names, which is the `host` label the reading lesson joins on.

**Where the pipelines came from.** The five pipelines were designed by different people, years apart, for different jobs; the Concepts show how that shaped the way each one delivers, stamps and names its records.

**Syslog.** Eric Allman, the author of sendmail, created syslog ([Internet Hall of Fame](https://www.internethalloffame.org/inductees/eric-allman)), and it grew up on the Berkeley Software Distribution (BSD). Request for Comments (RFC) 3164 (Lonvick, August 2001) wrote down its observed behavior after many years of use ([RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html)).

**SNMP and AgentX.** RFC 1157, the Simple Network Management Protocol (SNMP) specification quoted in the Concepts, is by Case, Fedor, Schoffstall and Davin, May 1990 ([RFC 1157](https://www.rfc-editor.org/rfc/rfc1157.html)). The Agent Extensibility (AgentX) protocol, RFC 2741, dates from January 2000 ([RFC 2741](https://www.rfc-editor.org/rfc/rfc2741.html)).

**Prometheus.** Prometheus was started at SoundCloud in 2012 and joined the Cloud Native Computing Foundation (CNCF) in 2016 ([Prometheus overview](https://prometheus.io/docs/introduction/overview/)).

**softflowd.** Its manual lists Damien Miller as author and Hitoshi Irino as current maintainer ([softflowd 1.1.0 manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8), the authors).

**Where they're used today.** Prometheus's own overview says that since 2012 many companies and organizations have adopted it, and that it is now a standalone open-source project, maintained independently of any company ([Prometheus overview](https://prometheus.io/docs/introduction/overview/)).

**Where this lab fits.** This is the first hands-on lab of "One outage, every signal", the Observability module that joins every earlier signal on one network. It builds and checks the network; `noc-incident` runs an outage on it, and `noc-troubleshooting` hands you tickets on the same stack.

## Before you start

- `noc-reading-correlation`: time and labels as the two join keys, whose clock stamps each signal, and a timeline from a page back to the first cause. This lab builds the network that lesson talks about.
- `snmp-scale` (traps and AgentX), `syslog-pipeline` (rsyslog, a log shipper and Loki), `flow-edge` (softflowd and nfcapd) and `auto-observability` (Prometheus, Alertmanager and Grafana): each pipeline here is one you've set up before. This lab puts them side by side.
- Basic Border Gateway Protocol (BGP): a session between two routers, its keepalive and hold timers, and local preference as a way to prefer one path. You read BGP's state here; you don't configure it.

## Scenario

A small company runs one site, `r1`, with two ways to reach the service everyone uses, `web1`: a primary path through `r2` and a backup through `r3`, a longer route. Until now each team watched its own tool: the network team read traps, the server team read logs, someone looked at flow records when a bill went up. Today they get one network operations center (NOC) host, `noc`, that runs every pipeline of this area at once, and one rule: what `noc` watches comes from one file, the inventory, and every collector's configuration is written from it.

The stack is running, but `r4` was added to the network last week and never made it into the inventory. Each router runs FRRouting (FRR) and is its own autonomous system (AS); the users send the User Datagram Protocol (UDP) to `web1` all the time, and the Simple Network Management Protocol (SNMP) agents on the routers send traps. By the end of this lab `r4` is in it, you've checked every source with an event you caused yourself, and you know how late each signal shows up.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `r1` | FRR, AS 65001, the site router; exports flow records | 10.255.0.1 | eth1 192.168.1.1/24 → cli1, eth2 192.168.2.1/24 → cli2, eth3 192.168.3.1/24 → probe1, eth4 10.0.12.0/31 → r2, eth5 10.0.13.0/31 → r3, eth6 192.168.101.1/24 → noc |
| `r2` | FRR, AS 65002, the primary path | 10.255.0.2 | eth1 10.0.12.1/31 → r1, eth2 10.0.24.0/31 → r4, eth3 192.168.102.1/24 → noc |
| `r3` | FRR, AS 65003, the backup path (20 ms each way to `r4`) | 10.255.0.3 | eth1 10.0.13.1/31 → r1, eth2 10.0.34.0/31 → r4, eth3 192.168.103.1/24 → noc |
| `r4` | FRR, AS 65004, `web1`'s router | 10.255.0.4 | eth1 10.0.24.1/31 → r2, eth2 10.0.34.1/31 → r3, eth3 203.0.113.1/24 → web1, eth4 192.168.104.1/24 → noc |
| `cli1`, `cli2` | users; each sends a steady stream of UDP to `web1` (2 and 3 Mbit/s) | | eth1 192.168.1.10/24, 192.168.2.10/24 |
| `probe1` | blackbox_exporter: fetches `web1`'s page the way a user would | | eth1 192.168.3.10/24, eth2 192.168.105.1/24 → noc |
| `web1` | nginx, and iperf3 servers on ports 5201–5203 | | eth1 203.0.113.10/24 |
| `noc` | every collector, store and alerting program | | eth1–eth5 192.168.101.10 – 192.168.105.10 |

The four routers run external BGP with each other. `r1` and `r4` give routes learned from `r2` a local preference of 200, so traffic between the site and `web1` takes `r2` both ways while that path is up. The routers' timers are 3 seconds for keepalives and 9 for the hold time, so a dead session is noticed in seconds. Every node keeps Coordinated Universal Time (UTC). The test secrets in this lab are the SNMP communities `lab-ro` and `lab-trap` and Grafana's `admin` / `pyite-lab`.

## Concepts for this lab

### A management network, and five pipelines into one host

Each router has a port of its own to `noc`, on a management local area network (LAN) that carries nothing but monitoring. That's out-of-band management: when the routed links fail, the evidence still gets out. Five pipelines cross it:

| Signal | Sent by | Over | Received by | Stored in | Whose clock stamps it |
|---|---|---|---|---|---|
| log lines | BusyBox `syslogd` on each router | Syslog, Request for Comments (RFC) 3164, UDP 514 | rsyslog | Loki (`job="syslog"`) and `/var/log/remote/` | the router's |
| traps | `snmpd`, and FRR's `bgpd` through AgentX (explained below) | SNMP v2c traps, UDP 162 | `snmptrapd` and its handler | Loki (`job="traps"`) | `noc`'s, on arrival |
| flow records | `softflowd` on `r1`'s two uplinks | IPFIX (Internet Protocol (IP) Flow Information Export), UDP 4739 | `nfcapd`, then `flow2loki` | `/var/lib/flows/`, and Loki (`job="flows"`) | `r1`'s (the flow's first and last packet) |
| interface and BGP state | `node_exporter` and `frr_exporter` on each router | Hypertext Transfer Protocol (HTTP), scraped every 5 s | Prometheus | Prometheus | `noc`'s, at the scrape |
| the users' view | `blackbox_exporter` on `probe1`, fetching `http://203.0.113.10/` | HTTP, every 5 s | Prometheus | Prometheus | `noc`'s, at the scrape |

On top sit Alertmanager, which groups alerts and sends them to `pager` (a stand-in for a paging service: it writes each notification to `/var/log/pager.jsonl`), and Grafana, with one dashboard that shows one router at a time.

```mermaid
flowchart LR
  subgraph routers["r1 – r4 (management ports)"]
    S["syslogd"]; T["snmpd + bgpd"]; F["softflowd (r1)"]; E["node_exporter, frr_exporter"]
  end
  B["probe1: blackbox_exporter"]
  S -->|"UDP 514"| RS["rsyslog"] --> PT["Alloy"]
  T -->|"UDP 162"| TD["snmptrapd → traps.log"] --> PT
  F -->|"UDP 4739"| NF["nfcapd → flow2loki"] --> PT
  PT --> L["Loki"]
  E -->|"scrape, 5 s"| P["Prometheus"]
  B -->|"scrape, 5 s"| P
  P -->|"alerts"| AM["Alertmanager"] --> PG["pager"]
  L --> G["Grafana: NOC: one router"]
  P --> G
```

### Why each pipeline works the way it does

The five pipelines were designed by different people, years apart, for different jobs. That's why they deliver, stamp and name things so differently, and most of what you'll measure in Part 2 follows from how each one was meant to work. Who built them, and when, is in the Introduction.

Syslog is the oldest. RFC 3164 names simplicity as a fundamental tenet: a device can send messages with no receiver configured, and no acknowledgement of receipt is made ([RFC 3164 §1](https://www.rfc-editor.org/rfc/rfc3164.html#section-1)). The cost is in §6.4: over UDP, with no delivery mechanism, a lost message is simply gone.

Its timestamp is the sender's local time, as month, day and hours:minutes:seconds, with no year, no time zone and nothing finer than a second (§4.1.2). That's why r4's log lines in Part 2 carry whole seconds.

SNMP starts from polling. RFC 1157 minimizes the number and complexity of the functions the agent on each device has to realize (§3.1). Monitoring is done mainly by polling, and a limited number of unsolicited traps guide the timing and focus of that polling, which the RFC calls consistent with its goal of simplicity and with minimizing management traffic ([RFC 1157 §3.2.3](https://www.rfc-editor.org/rfc/rfc1157.html#section-3.2.3)).

An SNMPv2 trap is still unconfirmed: the sender never learns whether it arrived ([RFC 3416 §4.2.6](https://www.rfc-editor.org/rfc/rfc3416.html#section-4.2.6)). The InformRequest is the confirmed kind, answered by the receiver, at the cost of a reply for every notification (§4.2.7). This lab's routers send traps, so a trap lost on the management LAN leaves no trace, and the metrics are the cross-check.

FRR's BGP daemon isn't the SNMP agent, yet its BGP traps leave through the agent. That's the Agent Extensibility (AgentX) protocol, RFC 2741: one master agent owns the SNMP port, and subagents, each with the instrumentation for its own Management Information Base (MIB) modules, connect to it. The RFC's motivation is that a device is a collection of independently installed components (§3), and that without a standard, a vendor might have to support several different subagent interfaces ([RFC 2741 §3.1](https://www.rfc-editor.org/rfc/rfc2741.html#section-3.1)). FRR uses it this way: it has no SNMP agent of its own, and makes its routing MIBs available through one over AgentX ([FRR SNMP support](https://docs.frrouting.org/en/latest/snmp.html)).

The metrics come the other way: Prometheus asks. The project's blog says it was inspired by Google's Borgmon, which also pulls ([Volz, 2016](https://prometheus.io/blog/2016/07/23/pull-does-not-scale-or-does-it/)). The project's answers to frequently asked questions give its reasons for pulling: you can start extra monitoring when you need it, you can more easily and reliably tell that a target is down, and you can open a target in a browser to inspect it ([Prometheus questions and answers](https://prometheus.io/docs/introduction/faq/#why-do-you-pull-rather-than-push)). The cost is that Prometheus has to know every target in advance. That list is the subject of the next two sections, and r4's problem.

### Labels that join: host everywhere

The reading lesson's second join key is labels. Here every pipeline labels its records with the same `host`, the router's name from the inventory: Prometheus adds it to each scrape target, rsyslog looks the sender's address up in a table, the trap handler and `flow2loki` look it up in the inventory itself. So `{host="r2"}` selects `r2`'s log lines and traps in Loki, and `up{host="r2"}` its exporters in Prometheus, and the dashboard's one variable, `host`, drives every panel.

Grafana Alloy, the shipper on `noc`, sets those labels on the Loki side: for syslog it copies three fields of the message header into `host`, `app` and `severity` (a `loki.relabel` rule each, in `/etc/alloy/config.alloy`), and for traps and flows it reads them out of each logfmt line (`stage.logfmt`, then `stage.labels`). Loki adds one label of its own. When a stream has no `service_name`, Loki copies the value of one label from a set list (`app` and `job` are on it), or writes `unknown_service`. So a router's `bgpd` lines carry `service_name="bgpd"`, and trap lines `service_name="traps"`: you'll see it in label lists, and you can leave it out of your queries.

### One inventory, written into every program

Each program has its own idea of a target list: Prometheus reads JavaScript Object Notation (JSON) files, rsyslog a lookup table, Loki rule files. Keep five lists by hand and they drift apart, which is how `r4` came to be scraped by nobody. Instead, `/etc/noc/inventory` lists each device once, and `noc-render` writes each program's file from it and tells the program to read it again. That's provisioning as code: the inventory is the source of truth, and the programs' files are its output.

Why keep a list at all? A pull system can't scrape what it doesn't know about, and the Prometheus blog argues that serious monitoring can't escape the list anyway: if the monitoring system doesn't know which instances should exist, it can't tell one that never reports in from one that is down, or one that was retired ([Volz, 2016](https://prometheus.io/blog/2016/07/23/pull-does-not-scale-or-does-it/)).

Prometheus's file-based discovery is built as the place to plug such a list in: its documentation calls it an interface for custom service discovery mechanisms ([file_sd_config](https://prometheus.io/docs/prometheus/latest/configuration/configuration/#file_sd_config)). noc-render is one, with a text file as its source. The flip side is what Part 1 shows: a device missing from the list raises no alarm. It's simply silent, and silence looks like health.

| `noc-render` writes | For | How the program picks it up |
|---|---|---|
| `/etc/prometheus/targets/node.json`, `frr.json` | Prometheus's scrape targets, each with its `host` label | file-based discovery: Prometheus watches the files and applies changes at once |
| `/etc/rsyslog.d/senders.json` | rsyslog's sender table: management address → name | `noc-render` sends rsyslog a HUP (hangup) signal, and rsyslog reloads its lookup tables |
| `/etc/loki/rules/fake/router-logs.yaml` | one `RouterLogsQuiet` alert rule per router: it fires when the router's heartbeat, a log line sent every 30 s, hasn't arrived for a minute | Loki's ruler, the part that runs alert rules, reads its rule files every 10 s |

### What a known event is for

A pipeline that shows nothing might be broken, or there might be nothing to show. The only way to tell is to cause something you know about, at a time you know, and look for it at the far end. In this lab that's a link you take down for 15 seconds (traps, logs, metrics) and a transfer of an exact size (flow records). Write down when you did it: every source's view of the event is measured against that time.

## Part 1 — The inventory

`noc` starts every program from `/etc/noc/inventory`. Read it first, and see what it says about `r4`. (Two short commands on noc ask the stores for you in this lab: prom sends a query to Prometheus, and lq sends one to Loki.)

```bash on:noc
cat /etc/noc/inventory
curl -s http://127.0.0.1:9090/api/v1/targets | jq -r '.data.activeTargets[] | "\(.labels.job)  \(.labels.host)  \(.health)"'
ls /var/log/remote/
```

```text
# name    management address   roles
r1        192.168.101.1        router flows
r2        192.168.102.1        router
r3        192.168.103.1        router
probe1    192.168.105.1        probe
```

Prometheus scrapes `node` and `frr` on `r1`, `r2` and `r3`, and the probe, and nothing on `r4`. rsyslog still receives `r4`'s log lines (its `syslogd` sends them anyway), but has no name for its address, so it files them under `unknown.log`, and Loki labels them `host="unknown"`. Nothing is broken; `r4` is simply unknown to the noc.

```show
title: "What the noc knows about each router, before Task 1"
text: "Step through the three lists noc-render writes from the inventory, and where r4 falls through each one."
simplifies: "The three lists as noc-render writes them; the probe's own target is left out."
scene: {type: table, from: "noc-stack configs: noc-render's outputs before Task 1"}
tables:
  "the noc's lists":
    columns: [router, Prometheus targets, rsyslog name, Loki rule]
    rows:
      - [r1, "node, frr", r1, RouterLogsQuiet]
      - [r2, "node, frr", r2, RouterLogsQuiet]
      - [r3, "node, frr", r3, RouterLogsQuiet]
      - [r4, "none", unknown, "none"]
simulate:
  - caption: "Prometheus scrapes only what the target files list, so r4's interfaces and BGP sessions are in no graph."
    mark: {"the noc's lists": {r4: {"Prometheus targets": bad}}}
  - caption: "rsyslog names a sender by its address. 192.168.104.1 isn't in the table, so r4's lines arrive as host=unknown."
    mark: {"the noc's lists": {r4: {"rsyslog name": warn}}}
  - caption: "No rule watches r4's heartbeat, so if r4 went silent nobody would hear about it."
    mark: {"the noc's lists": {r4: {"Loki rule": bad}}}
```

**Task 1.** Add `r4` to the inventory, with its management address and the role `router`, then have `noc-render` write every program's list again:

```bash on:noc
echo 'r4        192.168.104.1        router' >> /etc/noc/inventory
cat /etc/noc/inventory
noc-render
```

```text
inventory: r1, r2, r3, r4, probe1
written: Prometheus targets (node, frr), rsyslog senders, Loki RouterLogsQuiet rules for r1, r2, r3, r4
```

Within a scrape or two, `r4` is a target, and its next heartbeat (every 30 s) arrives as `host="r4"`:

```bash on:noc
sleep 30
prom 'up{host="r4"}'
lq '{job="syslog", host="r4"}' --since=1m --limit=3
```

You changed one file, and three programs changed what they do. Prometheus's file-based discovery noticed the new JSON file by itself (its documentation: changes "are detected via disk watches and applied immediately"); rsyslog read its table again on the HUP; Loki's ruler found a fourth rule on its next look. None of them restarted, so nothing was lost in between.

```quiz
question: "A colleague adds r5 to Prometheus's node.json by hand, and it's scraped. What's wrong with that?"
choices:
  - text: "rsyslog and Loki's rules don't know r5, and the next noc-render overwrites node.json without it"
    correct: true
    why: "The inventory is the source of truth. A hand edit in one program's file leaves the others behind, and disappears at the next render."
  - text: "Nothing: Prometheus is where the graphs come from"
    why: "r5's log lines would arrive as host=unknown and no rule would watch its heartbeat; and the edit is lost at the next render."
  - text: "Prometheus can't read a file that noc-render wrote"
    why: "It can; it watches the file. The problem is that only one of three lists changed."
```

## Part 2 — One event, every source

Now cause something you know about and find it everywhere. Take `r4`'s link to `r3`, the backup path, down for 15 seconds. Traffic doesn't use it, so nobody notices but the noc.

Before you do, predict: which source shows it first, and which last? The trap is sent when `snmpd` notices the link state, the log lines when `bgpd` notices its session, the metric when Prometheus next scrapes.

```show
title: "The known event's traps, on r4's management link"
text: "After Task 2: the traps cross r4's port to noc, UDP 162, as the link goes down and comes back."
live:
  link: noc:eth4
  filter: udp port 162
  label: trap
  color: "#e8590c"
```

**Task 2.** On `r4`, take eth2 down for 15 seconds and bring it back. Note the time:

```bash on:r4
date -u +%T; ip link set eth2 down; sleep 15; ip link set eth2 up; date -u +%T
```

Then, on `noc`, look in each store:

```bash on:noc
lq '{job="traps", host="r4"}' --since=5m --limit=10
lq '{job="syslog", host=~"r3|r4", app="bgpd"}' --since=5m --limit=10
timeline 5
```

`timeline` is a small program on `noc` (`/usr/local/bin/timeline`, read it): it asks Loki and Prometheus for the last minutes, turns metric series into the moments they changed, and prints everything in one list ordered by the time in each record, with whose clock that time is. In this lab's test run (Dec 24, through PYITE's lab tester), taking the link down at 15:42:42.93 and up at 15:42:57.99 gave, on `noc`:

| Time (UTC) | Source | Clock | What | After the cause |
|---|---|---|---|---|
| 15:42:42.97 | log line from `r4` | `noc` received it | `bgpd`: `%ADJCHANGE: neighbor 10.0.34.0(r3) ... Down Interface down` | 0.03 s |
| 15:42:42.99 | trap from `r4` | `noc` | `bgpBackwardTransition`, peer 10.0.34.0 | 0.06 s |
| by 15:42:49.31 | metric and alert | Prometheus | `node_network_up{host="r4", device="eth2"}` 1 → 0, `LinkDown` firing | 6.4 s |
| 15:42:50.25 | trap from `r4` | `noc` | `linkDown`, eth2 | 7.3 s |
| 15:42:58.14 | log line from `r4` | `noc` received it | `bgpd`: `%ADJCHANGE: ... Up` | 0.15 s after the link came up |
| 15:42:58.17 | trap from `r4` | `noc` | `bgpEstablished` | 0.18 s after |
| 15:43:05.25 | trap from `r4` | `noc` | `linkUp`, eth2 | 7.3 s after |

(The times of one run; yours will differ.) Each delay has its own reason:

- **BGP is first.** `bgpd` notices when the session's interface goes down. FRR drops the session at once, without waiting for the hold timer, logs it and sends its notification through AgentX, all within a tenth of a second.
- **The link trap waits for a poll.** The `linkDown` trap isn't sent on the change itself: it comes from `snmpd`'s link monitor, which polls the interfaces every 5 seconds (`monitor -r 5` in `/etc/snmp/snmpd.conf` on each router). In our runs it came about 7 seconds after the link went down (7.3 s in this one, both ways).
- **The metric waits for a scrape.** It changes only when Prometheus next scrapes, every 5 seconds, and carries Prometheus's own time.
- **The log line has two times.** `r4` wrote `15:42:42` in it (whole seconds, its own clock), and `noc` received it at 15:42:42.97.

Why would a link trap wait for a poll? The agent's monitor directive is net-snmp's implementation of the Event MIB, from the IETF's Distributed Management (DisMan) working group: the agent evaluates an expression over its own MIB on a timer and sends a notification when the expression holds ([snmpd.conf(5)](https://www.net-snmp.org/docs/man/snmpd.conf.html), DisMan Event MIB). The manual's default is every 600 seconds, and its shortcut for link traps, linkUpDownNotifications, checks every 60. This lab's 5 seconds is the same lever turned far down: a trap within seconds, for an expression evaluated twelve times a minute on every router.

The BGP daemon is fast for the opposite reason: it reacts to the interface itself. FRR's fast external failover, on by default, takes external BGP sessions down at once when a link flaps ([FRR BGP](https://docs.frrouting.org/en/latest/bgp.html)), so on a link-down the router doesn't wait for the hold timer.

```show
title: "The same 15 seconds, as each source saw it"
text: "Step through when each source showed Task 2's link going down, in this lab's test run."
simplifies: "Times from one run; the metric's place depends on where in its 5 s the scrape fell."
scene: {type: table, from: "noc-stack test run (Dec 24): r4 eth2 down at 15:42:42.93, as noc logged it"}
tables:
  "r4 eth2 goes down":
    columns: [source, shows it at, delay, why]
    rows:
      - [log line, "15:42:42.97", "0.03 s", "bgpd logs the drop"]
      - [BGP trap, "15:42:42.99", "0.06 s", "session drops with link"]
      - [metric, "by 15:42:49.31", "6.4 s", "scraped every 5 s"]
      - [linkDown trap, "15:42:50.25", "7.3 s", "from snmpd's 5 s link poll"]
simulate:
  - caption: "bgpd notices first: the session's interface is gone, so it drops the session at once, logs it and sends its trap."
    mark: {"r4 eth2 goes down": {log line: ok, BGP trap: ok}}
  - caption: "The metric only changes when Prometheus scrapes, and carries Prometheus's time, not the router's."
    mark: {"r4 eth2 goes down": {metric: warn}}
  - caption: "The linkDown trap comes from snmpd's link poll, not the change itself. It came last: 7.3 s after the link went down in this run."
    mark: {"r4 eth2 goes down": {linkDown trap: warn}}
```

Open the dashboard: [Open Grafana](web:noc:3000) (`admin` / `pyite-lab`), pick `r4` in **host**, and set the time to the last 15 minutes. The link-state change, the BGP session to `r3` dropping to 0, the BGP log lines and the traps are all on one time axis. That's the reading's first join key at work: one time range, every store.

```quiz
question: "The linkDown trap arrived 7.3 s after the link went down, the BGP trap 0.06 s after. Why the order?"
choices:
  - text: "bgpd drops the session as soon as the interface goes down; snmpd only checks link state every 5 s"
    correct: true
    why: "The BGP notification is sent on the state change itself. The link trap comes from snmpd's link poll, so it isn't sent until a poll has seen the change."
  - text: "Traps over AgentX travel faster than snmpd's own"
    why: "Both leave from the same snmpd on the same port. The difference is when each one is sent."
  - text: "The hold timer expired first"
    why: "With the interface down, FRR doesn't wait for the 9 s hold timer: the session drops at once."
```

## Part 3 — A transfer of known size

Flow records are the one source that counts traffic by conversation, and the easiest to get subtly wrong: a record only leaves `r1` when its flow ends or the active timeout cuts it, then waits for `nfcapd`'s next file. Check it the way `flow-edge-export` did: send a known number of bytes and add up what the records say.

**Task 3.** On `cli1`, send 20 MiB to `web1`'s free iperf3 port, paced at 10 Mbit/s:

```bash on:cli1
iperf3 -c 203.0.113.10 -p 5203 -b 10M -n 20M
```

Then, about 30 seconds later, on `noc`:

```bash on:noc
grep 'dport=5203' /var/log/noc/flows.log
grep 'dport=5203' /var/log/noc/flows.log | sed 's/.*bytes=//' | awk '{s += $1} END {print s}'
```

`-n 20M` asks for 20,971,520 bytes, but with `-b` iperf3 can send a little more than `-n`. In this lab's test run (Dec 31, iperf3 3.22.2), it sent 21,364,736 bytes, three 128 KiB blocks (1.9%) more, and `web1` received all of them. So compare the records with what iperf3 says it sent, not with `-n`: the sender line of its summary shows the amount. The transfer came back as one record of 21,483,705 bytes in 2,287 packets, plus iperf3's small control connection (1,367 bytes). That's 0.6% more than iperf3 sent: the IP and Transmission Control Protocol (TCP) headers, which the record counts and iperf3 doesn't. The packet count is low for that many bytes because the kernel hands softflowd large merged packets on these virtual links (`flow-edge-export` shows the same).

Each line names the link it crossed, `r1-eth4 (to r2)`: `softflowd` was started as `-i 4:eth4`, and puts that 4 in each record as the interface, so `flow2loki` can name the path. Without it, a router's records from two interfaces can't be told apart.

```show
title: "The transfer's records, on r1's management link"
text: "During Task 3: softflowd's IPFIX messages to noc on UDP 4739."
live:
  link: noc:eth1
  filter: udp port 4739
  label: IPFIX
  color: "#1c7ed6"
simulate:
  - caption: "cli1 sends about 20 MiB to web1 on port 5203, out of r1's link to r2."
    send: [{path: [cli1, r1, r2, r4, web1], label: iperf3 20 MiB, color: "#e8590c"}]
  - caption: "softflowd on r1 counts the flow's packets and bytes while it lasts, but exports nothing until the flow ends or the active timeout cuts it."
    ports: {r1:eth4: {text: flow open, tone: info}}
  - caption: "The transfer ends. r1 sends the record to noc as IPFIX on UDP 4739, with interface 4 in it, so the record names r1-eth4 (to r2)."
    send: [{from: r1, to: noc, label: IPFIX record, color: "#1c7ed6"}]
    ports: {r1:eth4: null}
  - caption: "On noc, the record waits for nfcapd's next file before flow2loki reads it. In the test run it counted 21,483,705 bytes: 0.6% more than the 21,364,736 iperf3 sent, because the record includes the IP and TCP headers."
```

## Part 4 — How late each signal arrives, and the lever on the slowest

Every signal reaches the noc a little after the event: the link trap about 7 seconds later in our runs, the metric within a scrape interval. Flow records are the slow ones. `softflowd` sends a record when a flow ends, or when it has been open for the active timeout, `maxlife`, whichever comes first. For a long flow, such as `cli1`'s steady stream, that timeout decides how often the noc hears about it. On this network `r1` runs with `maxlife=60`.

```bash on:r1
for p in $(pgrep -x softflowd); do tr '\0' ' ' < /proc/$p/cmdline; echo; done
```

Predict: with a 60-second active timeout, how long after a long transfer starts does the flow panel first show it? And with 10?

**Task 4.** First a run with the timeout as it is. On `cli1`, a 40-second transfer at 4 Mbit/s, noting the start:

```bash on:cli1
date -u +%T; iperf3 -c 203.0.113.10 -p 5203 -b 4M -t 40
```

On `noc`, watch for its records (Ctrl-C to stop):

```bash on:noc
tail -f /var/log/noc/flows.log | grep --line-buffered 'dport=5203'
```

Then move the lever: start both `softflowd` processes on `r1` again with a 10-second active timeout, and repeat the same transfer.

```bash on:r1
for i in 4 5; do
  kill "$(cat /run/softflowd-eth$i.pid)"; sleep 1
  softflowd -i $i:eth$i -n 192.168.101.10:4739 -v 10 -t maxlife=10 -t tcp.fin=1 -t udp=10 -t expint=5 \
    -p /run/softflowd-eth$i.pid -c /run/softflowd-eth$i.ctl
done
```

Compare the two runs in the dashboard's **Flow records from r1** panel, and in the times of the records. What to expect, from how `softflowd` works rather than from a measured run: a record leaves when the flow ends or when it is `maxlife` old, and `softflowd` checks for expired flows every `expint` seconds (5 here).

| Run | `maxlife` | Expect the first record of the transfer | Expect, for 40 s |
|---|---|---|---|
| A | 60 s | only when the transfer ends, so 40 s or later | one record, for the whole transfer |
| B | 10 s | once the flow is 10 s old, at the next 5 s check | a record about every 10 s, so about four |

Read your own runs' times against this reasoning. With 60 seconds, a 40-second transfer is invisible until it ends: the panel shows nothing, then all of it at once. With 10, the noc sees it within a record or two, at the cost of about four times as many records and messages for every long flow. That's the trade on every collector: fresher data for more of it. Prometheus's 5-second scrape interval and `snmpd`'s 5-second link monitor are the same lever on their own pipelines.

softflowd's own manual names the trade from the other side. It describes expint as the interval between expiry checks, and says that raising it groups more flows into each export packet ([softflowd 1.1.0 manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8), timeouts). Fewer, fuller packets on the wire; records that wait longer before they leave.

```show
title: "The active timeout cuts a long flow into records"
text: "Step through one 40-second transfer seen by softflowd with maxlife 60, then 10."
simplifies: "The mechanism only; the exact times depend on where softflowd's 5-second expiry check falls."
scene:
  type: lanes
  from: "softflowd 1.1.0 manual: maxlife, the maximum lifetime of a flow; expint, the expiry check"
  lanes: [{a: "maxlife 60"}, {b: "maxlife 10"}]
  slots: [{t10: "10 s"}, {t20: "20 s"}, {t30: "30 s"}, {t40: "40 s"}, {end: "after"}]
simulate:
  - caption: "With maxlife 60, the flow is younger than the timeout for the whole transfer: no record leaves r1 while it runs."
    pins: {now: t30}
    mark: {a.t10: {text: "in cache", tone: muted}, a.t20: {text: "in cache", tone: muted}, a.t30: {text: "in cache", tone: muted}}
  - caption: "It ends, and one record for all 40 s goes out: the noc learns about the transfer after it's over."
    pins: {now: end}
    mark: {a.end: {text: "one record", tone: warn}}
  - caption: "With maxlife 10, softflowd cuts the flow every 10 s and sends what it has counted so far."
    pins: {now: t40}
    mark: {b.t10: {text: record, tone: ok}, b.t20: {text: record, tone: ok}, b.t30: {text: record, tone: ok}, b.t40: {text: record, tone: ok}}
```

```quiz
question: "Why not set maxlife to 1 second, so the flow panel is as fresh as the metrics?"
choices:
  - text: "Every long flow would then make a record every second: far more records for the exporter, the network and the collector"
    correct: true
    why: "The active timeout trades freshness for volume. Interface counters already give the total rate; flow records are for who and what, which rarely needs second-by-second freshness."
  - text: "softflowd refuses timeouts under 10 seconds"
    why: "The manual sets no such floor; the cost is the number of records."
  - text: "nfcapd can only store one record per flow"
    why: "It stores as many as arrive; nfdump's -A adds them back together."
```

## Implementation notes

- FRR runs here on PYITE's `pyite/frr-snmp` image: FRR 10.4.1 with its AgentX modules, so `bgpd`'s own BGP4-MIB notifications (`bgpEstablished`, `bgpBackwardTransition`, RFC 4273) go through `snmpd` to the noc. The stock FRR image has no SNMP modules.
- This network has no SR Linux router, so its telemetry is pulled, not streamed: Prometheus scrapes `node_exporter` and `frr_exporter` every 5 seconds and stamps each sample itself. A router streaming over gNMI (gRPC Network Management Interface) would stamp each update with its own clock instead, in nanoseconds; `noc-reading-correlation` compares the two.
- `snmpd`'s link monitor (`monitor -r 5 ... ifOperStatus`) sends a `linkUp` trap for every interface when it starts, so the first minute of traps after a lab starts is a burst of them. A real NOC filters those out, or alerts only on changes. The manual's -S option to the monitor directive skips that first evaluation at start-up ([snmpd.conf(5)](https://www.net-snmp.org/docs/man/snmpd.conf.html)).
- The steady streams are UDP, so their flow records end at `softflowd`'s UDP idle timeout or its active timeout, and iperf3's counted payloads are 1,200 bytes each.

## Summary

- One host, noc, runs five pipelines for this network: log lines, traps, flow records, router metrics and the probe. They cross a separate management network, so the evidence still gets out when the routed links fail.
- Every pipeline labels its records with the same host name, taken from the inventory, so one label finds a router in every store.
- You added r4 to the inventory once, and noc-render wrote the lists that Prometheus, rsyslog and Loki's rules read.
- A device missing from the inventory raises no alarm. It is silent, and silence looks like health.
- You checked each source with an event you caused yourself, because a pipeline that shows nothing may be broken or may have nothing to show.
- In the test run the BGP log line and trap came within a tenth of a second of the link going down, the metric at the next scrape, and the link trap about 7 seconds later, after the agent's own poll.
- Flow records count a little more than iperf3 reports, because they include the IP and TCP headers.
- The active timeout decides how soon a long flow shows up. A shorter one gives fresher data at the cost of more records.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Out-of-band management | A separate network for monitoring, which still works when the routed links fail | A management network, and five pipelines into one host |
| Trap | An SNMP notification the agent sends unasked and the receiver never confirms | Why each pipeline works the way it does |
| InformRequest | The confirmed kind of SNMP notification, answered by the receiver | Why each pipeline works the way it does |
| AgentX | The protocol that lets a subagent, such as FRR's BGP daemon, report through one master SNMP agent | Why each pipeline works the way it does |
| Pull | Collection in which Prometheus asks each target, so it must know every target in advance | Why each pipeline works the way it does |
| Inventory | The one file that lists each device, and the source of truth for every program's list | One inventory, written into every program |
| Provisioning as code | Writing every program's configuration from one source instead of by hand | One inventory, written into every program |
| File-based discovery | Prometheus watching target files and applying changes at once | One inventory, written into every program |
| Known event | Something you cause at a time you know, to check that a pipeline shows it | What a known event is for |
| Fast external failover | FRR dropping an external BGP session at once when its link goes down | Part 2 |
| Active timeout | How long a flow may stay open before the exporter sends a record for it anyway | Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check noc-stack
```

## Further consideration

1. The inventory is a text file on `noc`. What would change if it came from a source of truth such as NetBox, and what new way of failing would that add?
2. rsyslog names a sender by the address the packet came from. What happens to `r2`'s log lines if `r2` sends them from another interface one day, and how would you notice?
3. `r1` exports flows only from its two uplinks. Which conversations on this network does the noc never see a flow record for?
4. Every pipeline crosses the management LAN. What should the noc alert on so that a broken management link isn't mistaken for a quiet router?

## Reference

- [Prometheus configuration: file_sd_config](https://prometheus.io/docs/prometheus/latest/configuration/configuration/#file_sd_config): target files watched and applied at once (Part 1).
- [rsyslog properties](https://docs.rsyslog.com/doc/configuration/properties.html): `timereported` and `timegenerated` (Concepts).
- [RFC 4273](https://www.rfc-editor.org/rfc/rfc4273.html): BGP4-MIB, `bgpEstablished` and `bgpBackwardTransition` (Part 2).
- [FRR SNMP support](https://docs.frrouting.org/en/latest/snmp.html): AgentX and `agentx` in FRR (Part 2).
- [net-snmp snmpd.conf](https://www.net-snmp.org/docs/man/snmpd.conf.html): `monitor`, `notificationEvent`, `trap2sink` (Part 2).
- [softflowd 1.1.0 manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8): `-i [if_ndx:]interface`, `maxlife` (Parts 3 and 4).
- [RFC 7011](https://www.rfc-editor.org/rfc/rfc7011.html): IPFIX (Part 3).
- [Grafana Alloy: loki.source.syslog](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.syslog/) and [loki.process](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.process/): the shipper's syslog listener, its `__syslog_message_*` labels, and the logfmt, labels and timestamp stages (Concepts).
- [Loki configuration: discover_service_name](https://grafana.com/docs/loki/latest/configure/): the `service_name` label and its default list (Concepts).
- [Loki metric queries](https://grafana.com/docs/loki/latest/query/metric_queries/): `unwrap`, `sum_over_time` and `absent_over_time` (the dashboard's flow panel, the RouterLogsQuiet rules).
- [Internet Hall of Fame: Eric Allman](https://www.internethalloffame.org/inductees/eric-allman): Allman created sendmail and syslog (Introduction).
- [RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html), The BSD syslog Protocol, C. Lonvick, August 2001: BSD origin (Abstract), simplicity and no acknowledgement (§1), UDP 514 (§2), the TIMESTAMP format (§4.1.2), no delivery guarantee (§6.4) (Concepts, Introduction).
- [RFC 1157](https://www.rfc-editor.org/rfc/rfc1157.html), SNMP, J. Case, M. Fedor, M. Schoffstall and J. Davin, May 1990: the agent kept minimal (§3.1), polling as the main mechanism, traps to guide it (§3.2.3) (Concepts, Introduction).
- [RFC 3416](https://www.rfc-editor.org/rfc/rfc3416.html): the SNMPv2 trap is unconfirmed (§4.2.6), the InformRequest confirmed (§4.2.7) (Concepts).
- [RFC 2741](https://www.rfc-editor.org/rfc/rfc2741.html), AgentX, January 2000: master agents and subagents, and the motivation for a standard (§3, §3.1) (Concepts, Introduction).
- [Prometheus overview](https://prometheus.io/docs/introduction/overview/): built at SoundCloud from 2012, joined the CNCF in 2016, adopted widely and now independent of any company (Introduction).
- [Prometheus questions and answers: why do you pull rather than push?](https://prometheus.io/docs/introduction/faq/#why-do-you-pull-rather-than-push): the reasons for pulling (Concepts).
- Julius Volz, [Pull doesn't scale - or does it?](https://prometheus.io/blog/2016/07/23/pull-does-not-scale-or-does-it/), Prometheus blog, July 23, 2016: monitoring must know what should exist; inspired by Borgmon (Concepts).
- [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html): fast external failover, the default, takes external BGP sessions down at once when a link flaps (Part 2).
- [net-snmp snmpd.conf(5)](https://www.net-snmp.org/docs/man/snmpd.conf.html), DisMan Event MIB section: the monitor directive's default interval (600 s), the 60 s of linkUpDownNotifications, and -S (Part 2, Implementation notes).
- [softflowd 1.1.0 manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8): expint and grouping flows into export packets (Part 4); the authors (Introduction).
