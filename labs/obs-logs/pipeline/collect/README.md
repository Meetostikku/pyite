# Collect four routers' logs through a relay

## Introduction

**What this lab builds, and the problem.** A router's log lines help only once they leave the router and reach one store, beside every other device's lines from the same moment. The `syslog-primer` lesson tells why, and where syslog came from; `syslog-reading-formats` takes one message apart. This lab builds the path itself: four routers send their lines to a relay, the relay forwards them to a collector, and the collector keeps them in Loki, the log store, where a single query finds both ends of one failure.

**Where the relay's software came from.** The relay and the collector both run rsyslog. Rainer Gerhards, who also wrote Request for Comments (RFC) 5424 at the company Adiscon, started it in 2004 as a fork of sysklogd, then the standard syslog daemon on Linux; `syslog-primer` tells why he forked it. Two of the gaps rsyslog set out to close matter to a relay: transport over the Transmission Control Protocol (TCP), and more say in how each line is written ([rsyslog: History](https://docs.rsyslog.com/doc/about/history.html)).

**Where it's used today.** Fedora 8 chose rsyslog as its default syslog daemon in 2007 ([rsyslog: History](https://docs.rsyslog.com/doc/about/history.html)). Not every system keeps one by default now: since Debian's Bookworm release, rsyslog is no longer installed in a base Debian system, because systemd's journal already writes most messages to disk, but the package still works as usual when installed ([Debian Wiki: Rsyslog](https://wiki.debian.org/Rsyslog)). This lab's relay is a Debian machine with rsyslog installed for the job.

**Where this lab fits.** This is the first of four labs in the `syslog-pipeline` series of the module *Logs from a network*, after the two readings `syslog-primer` and `syslog-reading-formats`. The next labs keep this network: `syslog-pipeline-transport` compares the User Datagram Protocol (UDP), TCP and Transport Layer Security (TLS) and rides out an outage, `syslog-pipeline-parse` turns lines into fields, and `syslog-pipeline-metrics` counts them into a metric and an alert. `syslog-troubleshooting` then works tickets on a log path like it.

## Before you start
<!-- only: frr -->

**This is the FRR version of `syslog-pipeline-collect`.** All four routers run FRRouting (FRR) with BusyBox syslogd. What an FRR-only learner doesn't see: a router that sends Request for Comments (RFC) 5424 itself, with its own host name and microseconds; a router that picks what to send by **subsystem and priority** (FRR can't pick a daemon for its syslog output, so here the relay does that job); and **two vendors' words** for one event, joined by labels. The SR Linux version, `syslog-pipeline-collect`, has a Nokia SR Linux router in `r4`'s place and shows all three.
<!-- /only -->

- `syslog-primer`: senders, a relay and a collector, and why logs need labels to be found again.
- `syslog-reading-formats`: the priority value (PRI), the Request for Comments (RFC) 5424 header fields and the older RFC 3164 layout. This lab shows both on the wire.
- `logs-journal-syslog` (Linux): rsyslog's configuration, modules and actions on one host. This lab uses rsyslog again, now as a relay.

## Scenario

<!-- only: srl -->
A small provider runs four routers in a line: three FRRouting (FRR) routers, `r1`, `r2` and `r3`, and one Nokia SR Linux router, `srl1`, each in its own autonomous system and joined by external Border Gateway Protocol (BGP) sessions. Each router has a second port on a log local area network (LAN) to `relay`, the site's syslog relay. Behind the relay sits `logs`, the collector: rsyslog receives, keeps an archive per host, and hands every line to Grafana Alloy, which labels it and pushes it into Loki, the log store.
<!-- /only -->
<!-- only: frr -->
Four FRR routers, `r1` to `r4`, run in a line, each in its own autonomous system and joined by external Border Gateway Protocol (BGP) sessions. Each router has a second port on a log local area network (LAN) to `relay`, the site's syslog relay. Behind the relay sits `logs`, the collector: rsyslog receives, keeps an archive per host, and hands every line to Grafana Alloy, which labels it and pushes it into Loki, the log store.
<!-- /only -->

<!-- only: srl -->
Half of this is working. `r2` and `r3` already send their logs to the relay, and the relay already keeps a copy per sender. But the relay forwards nothing to `logs`, `r1` logs only to itself, and `srl1` sends nothing at all. Your job: finish the path, then find one failure from both ends in a single query.
<!-- /only -->
<!-- only: frr -->
Half of this is working. `r2` and `r3` already send their logs to the relay, and the relay already keeps a copy per sender. But the relay forwards nothing to `logs`, `r1` logs only to itself, and `r4`, the newest router, has a syslog daemon that forwards but an FRR that doesn't log to it yet. Your job: finish the path, then find one failure from both ends in a single query.
<!-- /only -->

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| r1 | FRR, AS 65001 | 10.255.0.1 | eth1 10.0.12.0/31 → r2, eth3 192.168.11.2/24 → relay |
| r2 | FRR, AS 65002 | 10.255.0.2 | eth1 10.0.12.1/31 → r1, eth2 10.0.23.0/31 → r3, eth3 192.168.12.2/24 → relay |
<!-- only: srl -->
| r3 | FRR, AS 65003 | 10.255.0.3 | eth1 10.0.23.1/31 → r2, eth2 10.0.34.0/31 → srl1, eth3 192.168.13.2/24 → relay |
| srl1 | SR Linux, AS 65004 | 10.255.0.4 | e1-1 10.0.34.1/31 → r3, e1-2 192.168.14.2/24 → relay |
<!-- /only -->
<!-- only: frr -->
| r3 | FRR, AS 65003 | 10.255.0.3 | eth1 10.0.23.1/31 → r2, eth2 10.0.34.0/31 → r4, eth3 192.168.13.2/24 → relay |
| r4 | FRR, AS 65004 | 10.255.0.4 | eth1 10.0.34.1/31 → r3, eth3 192.168.14.2/24 → relay |
<!-- /only -->
| relay | Debian, rsyslog | | eth1–eth4 192.168.11.1, .12.1, .13.1, .14.1 (one per router), eth5 192.168.20.1/24 → logs |
| logs | rsyslog, Grafana Alloy, Loki, Prometheus, Alertmanager, Grafana | | eth1 192.168.20.10/24 |

Every node keeps Coordinated Universal Time (UTC). The routers' BGP timers are 3 seconds keepalive and 9 seconds hold, so a session comes back within seconds of a reset.

## Concepts for this lab

**The path, hop by hop.** A log line from an FRR router makes five hops before you can ask for it:

```mermaid
flowchart LR
  A["bgpd writes a line"] -->|"/dev/log"| B["BusyBox syslogd on the router"]
  B -->|"UDP 514, RFC 3164"| C["rsyslog on relay"]
  C -->|"TCP 514, RFC 5424"| D["rsyslog on logs"]
  D -->|"TCP, local"| E["Grafana Alloy"]
  E -->|"HTTP push"| F["Loki"]
```

FRR's daemons don't send syslog over the network themselves. With `log syslog`, each daemon hands its lines to the local system logger through the `/dev/log` socket. On these routers that logger is **BusyBox syslogd**, the small one in the router's image. It can keep a local file and forward over the User Datagram Protocol (UDP), and that is all. It sends the older RFC 3164 layout, and it leaves out the host name, so a collector that reads the line alone cannot tell which router wrote it.

**Why a relay.** A relay is a syslog server that receives and sends on. RFC 5426 §4.3 says UDP lacks congestion control, and allows UDP syslog only on managed networks whose path has been provisioned for it, with Transport Layer Security (TLS) to be used elsewhere ([RFC 5426 §4.3](https://www.rfc-editor.org/rfc/rfc5426.html#section-4.3)).

<!-- only: srl -->
Sites put a relay close to the devices for three reasons:
<!-- /only -->
<!-- only: frr -->
Sites put a relay close to the devices for four reasons:
<!-- /only -->

<!-- only: srl -->
- **One place to fix the format.** Devices send what they can: here, RFC 3164 without a host name from FRR, and RFC 5424 from SR Linux. The relay names each sender and writes everything out in one format, RFC 5424.
<!-- /only -->
<!-- only: frr -->
- **One place to fix the format.** Devices send what they can: here, RFC 3164 without a host name, from all four routers (a mixed network adds other vendors' formats, such as SR Linux's RFC 5424). The relay names each sender and writes everything out in one format, RFC 5424.
- **One place to choose what goes on.** The relay keeps everything it receives, and can forward less: Part 3 forwards only `r4`'s BGP lines.
<!-- /only -->
- **One path to protect.** The devices send UDP on a short local link. The relay sends on to the collector over the Transmission Control Protocol (TCP), and in the next lab over TLS, with a queue that holds messages while the collector is away.
- **One copy close to the source.** `relay` keeps every line it receives in `/var/log/senders/<router>.log`, before any forwarding.

The cost: one more machine to run and watch. If the relay stops, every device behind it goes quiet at once.

**rsyslog's relay rules.** `relay`'s configuration is in `/etc/rsyslog.d/10-relay.conf`. It loads the UDP input (`imudp`) on port 514, and sends everything that arrives there through one **ruleset**, `from-routers`: a named list of steps, kept apart from the relay's own logs. Its steps, in order:

| Step | What it does |
|---|---|
| `set $.host = lookup("senders", $fromhost-ip)` | looks up the sender's address in `/etc/rsyslog.d/senders.json` and keeps the router's name in a variable, `$.host` |
| `action(type="mmrm1stspace")` | removes the space an RFC 3164 message keeps at the start of its text, after the tag (the program's name) |
| `action(type="omfile" dynaFile="per-sender" ...)` | writes the line to `/var/log/senders/<host>.log` (a **dynamic file**: its name is built per message) |
| `include(file="/etc/rsyslog.d/forward/*.conf")` | the forwarding rules, one file each. The folder is empty: Task 1 fills it |

Every line is written with the template `pyite-5424`, which puts the fields in RFC 5424 order: the PRI and version 1, the time the sender reported, the name from the table, the program, a hyphen each for the process ID, the message ID and the structured data (none given), and the text.

**What `logs` does with a line.** rsyslog on `logs` listens on UDP 514 and TCP 514. It writes each line to `/var/log/remote/<host>.log`, the **archive**, named by the HOSTNAME field the relay filled in. Then it passes the line, over TCP to 127.0.0.1:1514, to Grafana Alloy on the same machine. Alloy reads the RFC 5424 header and turns four of its fields into Loki **labels**: `host` (HOSTNAME), `app` (APP-NAME), `severity` and `facility` (both from the PRI). The rest of the line stays text. You'll query by those labels in Part 4.

**The program that labels the lines.** On `logs` that's Grafana Alloy, which Grafana describes as an open source telemetry collector ([Alloy introduction](https://grafana.com/docs/alloy/latest/introduction/)). It took over from Promtail, the program earlier versions of this lab ran: Grafana's Promtail page says Promtail reached end of life on March 2, 2026, and that new work goes into Alloy ([Promtail](https://grafana.com/docs/loki/latest/send-data/promtail/)). Alloy's configuration, `/etc/alloy/config.alloy` on `logs`, is a set of **components**, small blocks that each do one job, wired into a pipeline by naming each other ([Alloy components](https://grafana.com/docs/alloy/latest/get-started/components/)). Here there are three in a line:

| Component | Its job here |
|---|---|
| `loki.source.syslog "from_rsyslog"` | listens on 127.0.0.1:1514 for RFC 5424 over TCP, and keeps the time the sender wrote (`use_incoming_timestamp = true`) |
| `loki.relabel "syslog_header"` | its rules copy the header fields the listener offers as `__syslog_message_hostname`, `__syslog_message_app_name`, `__syslog_message_severity` and `__syslog_message_facility` into `host`, `app`, `severity` and `facility` |
| `loki.write "local_loki"` | pushes each line to Loki on 127.0.0.1:3100 |

The listener's `forward_to = [loki.write.local_loki.receiver]` is the wiring: a component's name and label, then the value it offers, here its receiver. The relabel rules matter because the listener drops every label that starts with `__` unless a rule copies it to one of its own ([`loki.source.syslog`](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.syslog/)).

## Part 1 — From the relay to the collector

Look at what the relay has so far, with the test **relay: newest line from each sender**. `r2` and `r3` are there, already in RFC 5424 with their names filled in. On `logs`, `/var/log/remote/` is empty: nothing leaves the relay yet.

**Forwarding with omfwd.** rsyslog's network output is `omfwd`. Over TCP, the messages follow one another as a continuous byte stream rather than separate datagrams, so the receiver must know where each ends.

RFC 6587 §3.4 describes two ways. **Non-transparent framing** ends each message with a line feed (LF), which breaks if a message contains one because the trailer is never escaped. **Octet counting** puts the message's length in bytes, then a space, in front of it, so the receiver reads exactly that many bytes regardless of what characters sit inside ([RFC 6587 §3.4](https://www.rfc-editor.org/rfc/rfc6587.html#section-3.4)). This relay uses octet counting.

TCP alone doesn't keep messages while the collector is away. rsyslog's **action queue**, the queue in front of one output, does. Its documentation describes queues as a way to de-couple slow or unreliable actions from the rest of the rules ([rsyslog queues](https://www.rsyslog.com/doc/concepts/queues.html)). Here `queue.type="LinkedList"` holds up to `queue.size` messages in memory for this action, and `action.resumeRetryCount="-1"` retries the connection forever instead of giving up.

```show
title: The relay's forward to logs, over TCP 514
text: "After Task 1, clear r2's BGP sessions. Each line r2 and r3 log arrives on UDP at the relay and leaves on this one TCP connection, its length in front."
live:
  link: relay:eth5
  filter: tcp port 514
  label: syslog
  color: "#1c7ed6"
simulate:
  - caption: "r2 and r3 already send each line to the relay as one UDP datagram, and the relay keeps it in RFC 5424 with the sender's name."
    send:
      - {path: [r2, relay], label: syslog, color: "#e8590c"}
      - {path: [r3, relay], label: syslog, color: "#e8590c", at: 0.5}
  - caption: "Nothing leaves the relay yet: /var/log/remote/ on logs is empty."
    ports: {relay:eth5: {text: no forward, tone: warn}}
  - caption: "Task 1 adds an omfwd action: one TCP connection to logs on port 514, with octet counting, each message's length in bytes and a space in front of it."
    ports: {relay:eth5: {text: TCP 514, tone: ok}}
  - caption: "When r2's cleared sessions come back, its %ADJCHANGE lines reach the relay on UDP and go on to logs inside the one TCP stream."
    send:
      - {path: [r2, relay], label: "%ADJCHANGE Up", color: "#e8590c"}
      - {path: [relay, logs], label: "length + line", color: "#1c7ed6", at: 0.9}
```

**Task 1.** On `relay`, add the forwarding rule, then restart rsyslog:

```bash on:relay
cat > /etc/rsyslog.d/forward/logs.conf <<'CONF'
action(type="omfwd" target="192.168.20.10" port="514" protocol="tcp" TCP_Framing="octet-counted"
       template="pyite-5424"
       queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
CONF
systemctl restart rsyslog
```

| Setting | Meaning |
|---|---|
| `target`, `port`, `protocol="tcp"` | send to `logs` on TCP 514 |
| `TCP_Framing="octet-counted"` | put each message's length in front of it (RFC 6587 §3.4.1) |
| `template="pyite-5424"` | write each message in the relay's RFC 5424 layout, with the name from the table |
| `queue.type="LinkedList"`, `queue.size="10000"` | an in-memory queue of up to 10,000 messages for this action |
| `action.resumeRetryCount="-1"` | keep retrying while `logs` doesn't answer |

The rule goes inside the `from-routers` ruleset (through the `include`), so it forwards only what the routers sent, not the relay's own logs.

Nothing has been logged since you added it, so make something happen. On `r2`, restart its BGP sessions:

```text on:r2
clear bgp *
```

Within a few seconds, both sessions come back, and `logs` archives what `r2` said. On `logs`, `tail /var/log/remote/r2.log`:

<!-- only: srl -->
```text
<190>1 2026-12-24T00:14:49+00:00 r2 bgpd - - - [N9HHH-F8H1M] %ADJCHANGE: neighbor 10.0.12.0(r1) in vrf default Up
<190>1 2026-12-24T00:14:49+00:00 r2 bgpd - - - [N9HHH-F8H1M] %ADJCHANGE: neighbor 10.0.23.1(r3) in vrf default Up
```
<!-- /only -->
<!-- only: frr -->
```text
<190>1 2026-12-25T22:33:45+00:00 r2 bgpd - - - [N9HHH-F8H1M] %ADJCHANGE: neighbor 10.0.23.1(r3) in vrf default Up
<190>1 2026-12-25T22:33:45+00:00 r2 bgpd - - - [N9HHH-F8H1M] %ADJCHANGE: neighbor 10.0.12.0(r1) in vrf default Up
```

`<190>` is local7 at informational, `r2` is the name the relay gave it, `bgpd` the program, and the rest the text: the session to 10.0.12.0 has come up.

<details class="deeper"><summary>Going deeper: the archived line, field by field</summary>
<!-- /only -->

Read it from the left, as in `syslog-reading-formats`:

- `<190>` is the PRI: 190 = 23 × 8 + 6, facility 23 (`local7`) and severity 6 (informational). `r2`'s FRR logs to `local7` at informational, from its `log facility local7` and `log syslog informational`.
- `1` is the RFC 5424 version, then the time `r2` reported, with its offset (`+00:00`, UTC).
- `r2` is the host name. `r2` didn't send it: BusyBox left it out, and the relay filled it in from its table.
- `bgpd` is the program, then three hyphens: no process ID, no message ID, no structured data.
<!-- only: srl -->
- `[N9HHH-F8H1M]` is FRR's unique ID for this message, generated from FRR's source code: the same message carries the same ID on every router running this FRR, as the session-up lines from `r2` and `r3` show. It's a handy thing to search for.
<!-- /only -->
<!-- only: frr -->
- `[N9HHH-F8H1M]` is FRR's unique ID for this message, generated from the source file name, the format string (before its variables are filled in) and the severity, with the letters I, L, O and U left out: the same message carries the same ID on every router running this FRR, as the two session-up lines show, one per peer. It's a handy thing to search for because the format string is taken before peer addresses or reasons are filled in.
<!-- /only -->
- `%ADJCHANGE: neighbor 10.0.12.0(r1) in vrf default Up` is the text: the session to 10.0.12.0 has come up. The name in brackets is the host name the peer announced in BGP.
<!-- only: srl -->

<details class="deeper"><summary>Going deeper: how FRR builds unique message IDs</summary>

Searching free-text logs across a fleet is fragile when different peers or reasons change the wording. FRR's message IDs are generated from the source file name, the message's format string (before variables like peer addresses are filled in) and its severity, and the letters I, L, O and U are left out (FRR Basic commands documentation, the log unique-id command). Because the format string is taken before runtime values are filled in, the ID does not change with them. The FRR documentation also says IDs do not change randomly, but cleanup work may change many of them between releases ([FRR, Basic commands](https://docs.frrouting.org/en/latest/basic.html)).
<!-- /only -->

</details>

**What happened.** `clear bgp *` closed both of `r2`'s sessions and opened them again. bgpd logged each change through `/dev/log`. BusyBox syslogd kept a copy in `/var/log/messages` and sent one UDP datagram per line to the relay. The relay looked up 192.168.12.2, found `r2`, wrote the line to its own file, and, with your new rule, queued it for `logs`.

The queue sent it on the TCP connection to `logs`, whose rsyslog read the length, then the message, and filed it under `r2`.

```quiz
question: "The relay forwards with octet counting. A router logs a message whose text contains a line feed. What happens at logs?"
choices:
  - text: "It arrives as one message: the receiver reads exactly the number of bytes the length says"
    correct: true
    why: "With octet counting the length decides where the message ends, so a line feed inside the text is just another byte."
  - text: "It arrives as two messages, split at the line feed"
    why: "That is the risk with non-transparent framing, where a line feed ends a message. It's why this relay counts octets."
  - text: "The relay drops it: TCP can't carry line feeds"
    why: "TCP carries any bytes. The question is only how the receiver finds the end of each message."
```

## Part 2 — r1 joins

`r1` has the same FRR and the same BusyBox syslogd as `r2`, but two things are missing. Its FRR doesn't log to syslog at all, and its syslogd keeps everything to itself. Compare the two on the routers:

```text on:r1
show running-config
```

`r2`'s configuration starts with `log syslog informational` and `log facility local7`. `r1`'s has neither.

**FRR's log outputs.** FRR can write to several places at once, each with its own lowest severity: `log stdout`, `log file`, `log monitor` and `log syslog`. `log syslog informational` sends every message at severity informational (6) or more severe to the system logger; `debugging` (7) would add the debug messages. `log facility local7` sets the facility FRR uses on that output. The facilities `local0` to `local7` are free for a site's own use, so a site can give its routers one and its servers another.

**BusyBox syslogd's options.** In the router's shell, `tr '\0' ' ' < /proc/$(pidof syslogd)/cmdline` shows how each one runs (BusyBox's `pgrep -a` prints only the process number and name):

| Option | Meaning |
|---|---|
| `-O /var/log/messages` | write to this file |
| `-R 192.168.11.1:514` | forward every line to this host and port over UDP |
| `-L` | with `-R`, keep logging locally too |

On `r1` the daemon has only `-O`.

```show
title: r1's syslog, on the wire to the relay
text: "After Task 2, restart r1's session from r2. Each line r1 logs leaves as one UDP datagram, in RFC 3164, with no host name."
live:
  link: r1:eth3
  filter: udp port 514
  label: syslog
  color: "#e8590c"
tables:
  "r1":
    columns: [piece, now]
    rows:
      - [FRR log syslog, not set]
      - [BusyBox syslogd, "-O only: keeps it local"]
simulate:
  - caption: "Before Task 2, r1's FRR doesn't log to syslog, and its syslogd keeps everything in its own file: nothing goes to the relay."
    ports: {r1:eth3: {text: silent, tone: warn}}
  - caption: "Task 2 turns on log syslog informational and log facility local7, and starts syslogd with -R 192.168.11.1:514, the relay."
    tables: {"r1": {set: [[FRR log syslog, "informational, local7"], [BusyBox syslogd, "-R 192.168.11.1:514"]]}}
    ports: {r1:eth3: null}
  - caption: "Each line r1 logs now leaves as one UDP datagram in RFC 3164, the older format, with no host name in it."
    send: [{path: [r1, relay], label: RFC 3164 line, color: "#e8590c"}]
  - caption: "The relay rewrites it into RFC 5424, with r1's name filled in, before it forwards it to logs."
    send: [{path: [relay, logs], label: RFC 5424 line, color: "#1c7ed6"}]
```

**Task 2.** On `r1`, turn on FRR's syslog output:

```text on:r1
configure terminal
log syslog informational
log facility local7
end
```

Then, in `r1`'s shell, start syslogd again with forwarding to the relay:

```bash on:r1
pkill -x syslogd; for i in $(seq 50); do pgrep -x syslogd >/dev/null || break; sleep 0.2; done
syslogd -O /var/log/messages -L -R 192.168.11.1:514
```

The `for` loop waits, for up to 10 seconds, until the old `syslogd` has exited, so the new one does not start while the old one still holds its port or socket.

<!-- only: srl -->
Now make `r1` log something: on `r2`, restart its session to `r1` with `clear bgp 10.0.12.0`. To see the old format before the relay rewrites it, capture on the relay's port to `r1` and log a line by hand on `r1`, with `logger -t pyite-test -p local7.notice 'capture marker'`. The datagram reads:
<!-- /only -->
<!-- only: frr -->
Now make `r1` log something: on `r2`, restart its session to `r1` with `clear bgp 10.0.12.0`. To see the old format before the relay rewrites it, watch the card above while you log a line by hand on `r1`, with `logger -t pyite-test -p local7.notice 'capture marker'`.
<!-- /only -->

<!-- only: srl -->
```text
<189>Dec 24 00:15:41 pyite-test: capture marker
```

That is RFC 3164 as BusyBox writes it: the PRI (189 = 23 × 8 + 5, `local7` and notice), the time without a year or a time zone, the tag and the text. There is no host name, so the relay's table is the only thing that knows this came from `r1`.
<!-- /only -->
<!-- only: frr -->
What leaves is RFC 3164 as BusyBox writes it: the PRI (189 = 23 × 8 + 5, `local7` and notice), the time without a year or a time zone, the tag and the text. No host name: only the relay's table knows this came from `r1`.
<!-- /only -->

**What happened.** FRR's daemons on `r1` now hand their messages to syslogd, which keeps them and forwards them. The relay looked up 192.168.11.2, wrote `r1`'s first file in `/var/log/senders/`, and forwarded through your Task 1 rule. On `logs`, Alloy gave the lines the labels `host="r1"` and `app="bgpd"`, which is what the check asks Loki for.

```quiz
question: "r1 sends with BusyBox syslogd and no host name. You remove r1's address from the relay's senders.json. What host name does logs see for r1's lines?"
choices:
  - text: "unknown, the table's nomatch value"
    correct: true
    why: "The lookup returns the table's nomatch value for an address it doesn't list, and the template writes whatever $.host holds."
  - text: "r1, because the router's configuration says hostname r1"
    why: "FRR's hostname is in FRR, not in the syslog message: BusyBox doesn't put a host name in what it sends."
  - text: "192.168.11.2, the sender's address"
    why: "That would happen with a template that wrote $fromhost-ip. This one writes the name from the table."
```

<!-- only: srl -->
## Part 3 — SR Linux sends its own
<!-- /only -->
<!-- only: frr -->
## Part 3 — r4 joins, and only its BGP lines go on
<!-- /only -->

<!-- only: srl -->
SR Linux has its own logging service, configured under `/ system logging`. Unlike BusyBox, it sends RFC 5424 itself, host name included, and it can pick what to send by **subsystem**: the part of the router a message comes from, such as `bgp`, `aaa` or `acl`.
<!-- /only -->
<!-- only: frr -->
`r4` is the newest router. Its syslogd already runs with `-L -R 192.168.14.1:514`, but its FRR doesn't log to syslog yet. The team wants every line `r4` sends kept at the relay, and only its BGP lines passed on to `logs`.
<!-- /only -->

<!-- only: srl -->
Filtering at the sender cuts noise before it ever crosses the log LAN or consumes relay processing, at the trade-off that the relay's local archive never sees subsystems you chose not to send. Its subsystems log to the facility `local6` unless told otherwise ([SR Linux 25.7, Logging](https://documentation.nokia.com/srlinux/25-7/books/config-basics/logg.html)).
<!-- /only -->
<!-- only: frr -->
**What FRR can choose on the router.** FRR's `log syslog <level>` sets one lowest severity for the syslog output. FRR can give a single daemon its own log file (`log daemon <daemon> file`), but not its own syslog output.
<!-- /only -->

<!-- only: srl -->
**Task 3.** On `srl1`, send BGP messages at informational and above to the relay over UDP:
<!-- /only -->
<!-- only: frr -->
So "send BGP and nothing else" can't be said on an FRR router: every daemon's lines at the level go to syslogd, which sends them all on, with anything a program logs with `logger`. (SR Linux can, by subsystem.)
<!-- /only -->

<!-- only: srl -->
```text on:srl1
enter candidate
set / system logging network-instance default
set / system logging remote-server 192.168.14.1 transport udp
set / system logging remote-server 192.168.14.1 remote-port 514
set / system logging remote-server 192.168.14.1 subsystem bgp priority match-above informational
commit now
```
<!-- /only -->
<!-- only: frr -->
**Choosing at the relay.** rsyslog's configuration language, RainerScript, can test any property of a message and stop it:
<!-- /only -->

<!-- only: srl -->
| Line | Meaning |
<!-- /only -->
<!-- only: frr -->
```text
if $.host == "r4" and $programname != "bgpd" then stop
```

| Piece | Meaning |
<!-- /only -->
|---|---|
<!-- only: srl -->
| `network-instance default` | run SR Linux's log sender (an rsyslogd) in the default network instance, where the log LAN port `ethernet-1/2.0` is. Nokia's own example uses `mgmt`, the management network |
| `remote-server 192.168.14.1 transport udp`, `remote-port 514` | the relay, over UDP 514 |
| `subsystem bgp priority match-above informational` | only the BGP subsystem's messages, at informational and above |
<!-- /only -->
<!-- only: frr -->
| `$.host == "r4"` | the name the relay's sender table gave this message (Concepts) |
| `$programname != "bgpd"` | the program that logged it is not FRR's BGP daemon |
| `stop` | discard the message: nothing later in the configuration processes it |
<!-- /only -->

<!-- only: srl -->
Check it with `info from running / system logging remote-server 192.168.14.1`. Nothing arrives yet: BGP on `srl1` has nothing to say while its session is up. Part 4 changes that.
<!-- /only -->
<!-- only: frr -->
Where the rule goes matters, and it reveals the trade-off of filtering at the relay instead of at the router. In `from-routers`, the relay writes its own copy (`omfile`) before the `include` of the forwarding rules, so a `stop` there drops the line from the forward only: the relay's local archive keeps everything, even lines you chose not to pay to store in Loki, at the cost of carrying those lines across the local log LAN first.
<!-- /only -->

<!-- only: srl -->
```show
title: srl1's own syslog, on the wire to the relay
text: "After Task 3, run Task 4's reset. srl1 sends each BGP message as one UDP datagram, already in RFC 5424, its host name included."
live:
  link: srl1:e1-2
  filter: udp port 514
  label: syslog
  color: "#e8590c"
simulate:
  - caption: "SR Linux's logging service picks what to send by subsystem. After Task 3, srl1 sends only bgp, at informational and above, to the relay over UDP."
    ports: {srl1:e1-2: {text: bgp only, tone: info}}
  - caption: "A BGP message leaves as one UDP datagram, already in RFC 5424, srl1's host name included."
    send: [{path: [srl1, relay], label: bgp message, color: "#e8590c"}]
  - caption: "A message from another subsystem, such as aaa, is never sent: the relay's own archive won't see it either, the price of filtering at the sender."
    send: [{path: [srl1, relay], label: aaa message, color: "#868e96", drop: not sent}]
```
<!-- /only -->
<!-- only: frr -->
And rsyslog includes the files of a wildcard in file-name order, so a file called `00-r4-bgp.conf` comes before `logs.conf`, and its `stop` before the forward.
<!-- /only -->

<!-- only: frr -->
```show
title: r4's syslog, on the wire to the relay
text: "After Task 3, log a test line on r4 and clear its session. Every line r4 logs arrives at the relay, BGP or not: the choice is made after it arrives."
live:
  link: r4:eth3
  filter: udp port 514
  label: syslog
  color: "#e8590c"
simulate:
  - caption: "Once r4's FRR logs to syslog, its syslogd sends every line to the relay, whatever daemon or program wrote it."
    send:
      - {path: [r4, relay], label: bgpd line, color: "#e8590c"}
      - {path: [r4, relay], label: logger line, color: "#868e96", at: 0.7}
  - caption: "FRR can't say \"BGP and nothing else\" for its syslog output, so the choice is made at the relay."
  - caption: "The relay keeps every line in its archive and passes only the BGP lines on to logs."
    send:
      - {path: [relay, logs], label: bgpd line, color: "#1c7ed6"}
      - {path: [relay, logs], label: logger line, color: "#868e96", drop: not BGP, at: 0.7}
```

**Task 3.** First the relay's filter, so nothing unwanted from `r4` goes on while you turn it on. On `relay`:

```bash on:relay
cat > /etc/rsyslog.d/forward/00-r4-bgp.conf <<'CONF'
if $.host == "r4" and $programname != "bgpd" then stop
CONF
systemctl restart rsyslog
```

Then, on `r4`, turn on FRR's syslog output, as on `r1`:

```text on:r4
configure terminal
log syslog informational
log facility local7
end
```

`show logging` on `r4` now shows the setting in every daemon. Cut to two lines per daemon, from this lab's measured run:

```text
Logging configuration for mgmtd:
Syslog logging: level informational, facility local7, ident mgmtd
Logging configuration for zebra:
Syslog logging: level informational, facility local7, ident zebra
Logging configuration for bgpd:
Syslog logging: level informational, facility local7, ident bgpd
Logging configuration for staticd:
Syslog logging: level informational, facility local7, ident staticd
```

One command, one level, four daemons: that's why the choice by program has to happen further on.

Test the filter. In `r4`'s shell, log one line from another program, `logger -t pyite-test -p local7.notice 'filter test'`, and in vtysh, FRR's command shell, restart the session to `r3`, `clear bgp 10.0.34.0`, so `bgpd` has something to say. Then compare the two ends. On `relay`, `tail -n 5 /var/log/senders/r4.log`; in the measured run:

```text
<189>1 2026-12-25T22:41:12+00:00 r4 pyite-test - - - filter test
<190>1 2026-12-25T22:41:12+00:00 r4 bgpd - - - [H7QV4-WR3ZD] %NOTIFICATION(Hard Reset): sent to neighbor 10.0.34.0 6/4 (Cease/Administrative Reset) ""
<190>1 2026-12-25T22:41:12+00:00 r4 bgpd - - - [PXVXG-TFNNT] %ADJCHANGE: neighbor 10.0.34.0(r3) in vrf default Down User reset
<190>1 2026-12-25T22:41:14+00:00 r4 bgpd - - - [N9HHH-F8H1M] %ADJCHANGE: neighbor 10.0.34.0(r3) in vrf default Up
<190>1 2026-12-25T22:41:15+00:00 r4 bgpd - - - [M59KS-A3ZXZ] bgp_update_receive: rcvd End-of-RIB for IPv4 Unicast from 10.0.34.0 in vrf default
```

and on `logs`, `tail -n 4 /var/log/remote/r4.log`: the same four `bgpd` lines, and no `filter test`.

**What happened.** `logger` and `bgpd` both handed their lines to `r4`'s syslogd, which sent each one to the relay, `<189>` (local7, notice) and `<190>` (local7, informational). The relay named them `r4`, wrote all five to its own copy, then reached the include: for the `pyite-test` line `$programname` wasn't `bgpd`, so `stop` ended it there; the four `bgpd` lines went on to `logs.conf` and the forward.

```quiz
question: "Why does this lab filter r4's lines at the relay and not on r4?"
choices:
  - text: "FRR's log syslog takes a severity, not a daemon: on the router, BGP and the other daemons' lines can't be told apart"
    correct: true
    why: "log syslog informational covers every daemon's lines at informational and above. Per-daemon logging in FRR exists only for files (log daemon ... file)."
  - text: "BusyBox syslogd can't forward lines from bgpd"
    why: "It forwards everything it receives on /dev/log, bgpd's lines included. It just has no way to pick some of them."
  - text: "Filtering at the relay is the only place a filter is allowed in syslog"
    why: "A filter can sit anywhere on the path: the sender, the relay or the collector. SR Linux filters at the sender; here the sender can't."
```

```quiz
question: "You rename the relay's filter file to zz-r4-bgp.conf. What changes?"
choices:
  - text: "r4's other lines reach logs again: the forward in logs.conf now runs before the stop"
    correct: true
    why: "Files from the wildcard are included in file-name order. With the stop after the forward, the line has already been sent when the filter stops it."
  - text: "Nothing: rsyslog reads every file before it runs any rule"
    why: "It reads every file at start, but the rules run in the order they were included, and order decides which action sees a line first."
  - text: "The relay's own copy loses r4's other lines"
    why: "The copy is written before the include, so neither name changes it."
```
<!-- /only -->

## Part 4 — One query, four routers

Everything now arrives in Loki. Ask it which **streams** it holds: a stream is all the lines that share one set of labels, kept in time order. On `logs`:

```bash on:logs
logcli --addr=http://127.0.0.1:3100 --quiet series --since=10m '{job="syslog"}'
```

<!-- only: srl -->
```text
{app="sr_bgp_mgr", facility="local6", host="srl1", job="syslog", service_name="sr_bgp_mgr", severity="notice"}
{app="sr_bgp_mgr", facility="local6", host="srl1", job="syslog", service_name="sr_bgp_mgr", severity="warning"}
{app="bgpd", facility="local7", host="r3", job="syslog", service_name="bgpd", severity="informational"}
{app="bgpd", facility="local7", host="r2", job="syslog", service_name="bgpd", severity="informational"}
{app="bgpd", facility="local7", host="r1", job="syslog", service_name="bgpd", severity="informational"}
```
<!-- /only -->
<!-- only: frr -->
From this lab's measured run (one more line there came from a test of the lab's own checks):
<!-- /only -->

<!-- only: srl -->
Five streams: one per FRR router, and two for `srl1`, because its lines came at two severities. Every label but one came from the RFC 5424 header the relay wrote, which is why fixing the format at the relay pays off here. The one more, `service_name`, Loki 3 adds by itself: it looks for a service name among a stream's labels, finds `app`, and copies it ([Loki 3.0 upgrade notes](https://grafana.com/docs/loki/latest/setup/upgrade/)). It never adds a stream, because it always has the same value as `app`.
<!-- /only -->
<!-- only: frr -->
```text
{app="bgpd", facility="local7", host="r4", job="syslog", service_name="bgpd", severity="error"}
{app="zebra", facility="local7", host="r1", job="syslog", service_name="zebra", severity="informational"}
{app="bgpd", facility="local7", host="r4", job="syslog", service_name="bgpd", severity="informational"}
{app="bgpd", facility="local7", host="r1", job="syslog", service_name="bgpd", severity="informational"}
{app="bgpd", facility="local7", host="r3", job="syslog", service_name="bgpd", severity="warning"}
{app="bgpd", facility="local7", host="r1", job="syslog", service_name="bgpd", severity="error"}
{app="bgpd", facility="local7", host="r2", job="syslog", service_name="bgpd", severity="informational"}
{app="bgpd", facility="local7", host="r3", job="syslog", service_name="bgpd", severity="error"}
{app="staticd", facility="local7", host="r1", job="syslog", service_name="staticd", severity="informational"}
{app="bgpd", facility="local7", host="r3", job="syslog", service_name="bgpd", severity="informational"}
{app="pyite-test", facility="local7", host="r1", job="syslog", service_name="pyite-test", severity="notice"}
{app="mgmtd", facility="local7", host="r1", job="syslog", service_name="mgmtd", severity="informational"}
{app="bgpd", facility="local7", host="r2", job="syslog", service_name="bgpd", severity="error"}
```

One stream for each set of values: every router's `bgpd` at each severity it used, `r1`'s other daemons, and the Part 2 test line. From `r4` there is only `bgpd`: the relay's filter at work. Every label but one came from the RFC 5424 header the relay wrote, which is why fixing the format at the relay pays off here. The one more, `service_name`, Loki 3 adds by itself: it looks for a service name among a stream's labels, finds `app`, and copies it ([Loki 3.0 upgrade notes](https://grafana.com/docs/loki/latest/setup/upgrade/)). It never adds a stream, because it always has the same value as `app`.
<!-- /only -->

**Asking with LogQL.** LogQL is Loki's query language. Because Loki indexes only labels and compresses the raw lines into chunks, every query is a two-stage pipeline.

<!-- only: srl -->
A query starts with a **stream selector** in braces, which picks streams by their labels: `{host="r3"}`, or with a regular expression, `{host=~"r3|srl1"}`. A **line filter** after it keeps only the lines that contain some text: `|= "Down"` keeps lines that contain `Down`, `|~` takes a regular expression, and `!=` drops lines.
<!-- /only -->
<!-- only: frr -->
A query starts with a **stream selector** in braces, which picks streams by their labels: `{host="r3"}`, or with a regular expression, `{host=~"r3|r4"}`. A **line filter** after it keeps only the lines that contain some text: `|= "Down"` keeps lines that contain `Down`, `|~` takes a regular expression, and `!=` drops lines.
<!-- /only -->

Narrowing the stream selector first keeps queries fast, because the selector uses the index while the line filter has to decompress and scan the chunks it selected.

The lab has a helper, `lq`, that runs `logcli query` against the local Loki: `lq '<query>' [options]`.

<!-- only: srl -->
**Task 4.** Make the session between `r3` and `srl1` fail, then come back. On `r3`:
<!-- /only -->
<!-- only: frr -->
**Task 4.** Make the session between `r3` and `r4` fail, then come back. On `r3`:
<!-- /only -->

```text on:r3
configure terminal
router bgp 65003
neighbor 10.0.34.1 shutdown
```

Wait about five seconds, then:

```text on:r3
no neighbor 10.0.34.1 shutdown
end
```

Then, on `logs`, ask for both ends at once:

<!-- only: srl -->
```bash on:logs
lq '{host=~"r3|srl1"} |~ "10\\.0\\.34\\.[01]" |~ "Down|lower state|ESTABLISHED| Up"' --since=10m
```
<!-- /only -->
<!-- only: frr -->
```bash on:logs
lq '{host=~"r3|r4"} |~ "10\\.0\\.34\\.[01]" |~ "Down|NOTIFICATION| Up"' --since=10m
```
<!-- /only -->

<!-- only: srl -->
Each answer line has the time Loki stored, the labels that differ between the lines, and the line itself. `logcli` prints the newest first, and the lines from `r3` and from `srl1` interleave by time. Read from the bottom up: the shutdown at `r3`, `srl1`'s view of it in the same second, then both sides back up. In the measured run the shutdown was logged at 00:14:50 and the session came back at 00:15:05, 15 seconds later; your timing will differ.
<!-- /only -->
<!-- only: frr -->
The newest six lines of the answer, from the measured run:

```text
2026-12-25T22:45:25Z {host="r4"} [N9HHH-F8H1M] %ADJCHANGE: neighbor 10.0.34.0(r3) in vrf default Up
2026-12-25T22:45:25Z {host="r3"} [N9HHH-F8H1M] %ADJCHANGE: neighbor 10.0.34.1(r4) in vrf default Up
2026-12-25T22:45:19Z {host="r3"} [PXVXG-TFNNT] %ADJCHANGE: neighbor 10.0.34.1(r4) in vrf default Down Admin. shutdown
2026-12-25T22:45:19Z {host="r3"} [H7QV4-WR3ZD] %NOTIFICATION(Hard Reset): sent to neighbor 10.0.34.1 6/2 (Cease/Administrative Shutdown) ""
2026-12-25T22:45:19Z {host="r4"} [H7QV4-WR3ZD] %NOTIFICATION(Hard Reset): received from neighbor 10.0.34.0 6/2 (Cease/Administrative Shutdown) ""
2026-12-25T22:45:19Z {host="r4"} [PXVXG-TFNNT] %ADJCHANGE: neighbor 10.0.34.0(r3) in vrf default Down BGP Notification received
```

Each line has the time, the labels that differ, and the line, newest first. From the bottom up: `r3` sends the NOTIFICATION, the BGP message that closes a session (6/2, Cease, administrative shutdown) and `r4` receives it in the same second; each logs Down with its own reason (`Admin. shutdown`, `BGP Notification received`); six seconds later both log Up.
<!-- /only -->

In Grafana (**Open Grafana**, user `admin`, password `pyite-lab`, a lab-only test credential), **Explore** with the **Loki** data source takes the same query.

<!-- only: srl -->
```show
title: "srl1's lines and r3's, side by side at the relay"
text: "Step through the lines the relay wrote for one reset of the r3–srl1 session, from both routers."
simplifies: "Three of srl1's four lines and two of r3's, from this lab's measured run, shortened: … stands for the words left out."
scene: {type: terminal, host: "root@relay", prompt: "#", from: "syslog-pipeline-collect, Task 4 on relay (/var/log/senders)"}
simulate:
  - caption: "r3 shut its session to srl1. bgpd logs it once, in FRR's words, at local7.informational (PRI 190)."
    run:
      cmd: "grep -h 10.0.34 /var/log/senders/r3.log | tail -n 2"
      out: |
        <190>1 2026-12-24T00:14:50+00:00 r3 bgpd - - - … neighbor 10.0.34.1(Unknown) … Down Admin. shutdown
        <190>1 2026-12-24T00:15:05+00:00 r3 bgpd - - - … neighbor 10.0.34.1(Unknown) in vrf default Up
      hl: {"Down Admin. shutdown": warn, "<190>": info}
  - caption: "srl1 saw the same event from the other side: a NOTIFICATION from r3, then the TCP connection closed. Its BGP manager logs at local6, severity warning (PRI 180), with microseconds."
    run:
      cmd: "tail -n 4 /var/log/senders/srl1.log"
      out: |
        <180>1 2026-12-24T00:14:50.628712+00:00 srl1 sr_bgp_mgr … Peer 10.0.34.0 … IDLE … RECVNOTIFY
        <180>1 2026-12-24T00:14:50.633475+00:00 srl1 sr_bgp_mgr … neighbor closed the TCP connection.
      hl: {"<180>": info, "RECVNOTIFY": warn}
  - caption: "When r3 re-enabled the neighbor, the session came back: severity notice (PRI 181). Two vendors, one event, two different texts: labels are what bring them together."
    run:
      out: "<181>1 2026-12-24T00:15:05.752821+00:00 srl1 sr_bgp_mgr … Peer 10.0.34.0 moved into … ESTABLISHED"
      hl: {"<181>": ok, "ESTABLISHED": ok}
```
<!-- /only -->
<!-- only: frr -->
```show
title: The session between r3 and r4, going down and up
text: "During Task 4: r3 sends r4 a BGP NOTIFICATION and closes the session; a few seconds later it opens it again."
live:
  link: r3:eth2
  filter: tcp port 179
  match: NOTIFICATION
  label: NOTIFICATION
  color: "#e8590c"
```
<!-- /only -->

<!-- only: srl -->
**What happened.** `neighbor 10.0.34.1 shutdown` made `r3` send a BGP NOTIFICATION, the message that closes a session (Cease, administrative shutdown) and close the session. `r3`'s bgpd logged it; `srl1`'s BGP manager logged the NOTIFICATION it received and the closed connection.
<!-- /only -->
<!-- only: frr -->
**What happened.** Both routers' bgpd logged the event from its own side, and both lines took the same path, past `r4`'s filter (they are `bgpd`'s). One selector over `host` and one filter over the peer addresses found both ends.
<!-- /only -->

<!-- only: srl -->
Both lines took different paths to the relay, one RFC 3164 and one RFC 5424, came out of it in one format, and were labeled the same way by Alloy. One selector over the `host` label and one filter over the peer addresses found the event from both sides.

```quiz
question: "You want every BGP line from all four routers, nothing else. Which query does that with the index alone, without reading any line?"
choices:
  - text: "{app=~\"bgpd|sr_bgp_mgr\"}"
    correct: true
    why: "app is a label, so the selector picks the BGP streams from the index. Each vendor names its BGP program differently, so both names are needed."
  - text: "{job=\"syslog\"} |= \"BGP\""
    why: "That reads every line and keeps those containing BGP in capitals: FRR's ADJCHANGE lines don't contain it."
  - text: "{host=~\"r.*|srl1\", facility=\"local7\"}"
    why: "local7 is FRR's facility here; srl1's lines are local6, so they'd be missing."
```
<!-- /only -->
<!-- only: frr -->
```quiz
question: "You want every BGP line from all four routers, nothing else. Which query does that with the index alone, without reading any line?"
choices:
  - text: "{app=\"bgpd\"}"
    correct: true
    why: "app is a label, so the selector picks the BGP streams from the index. Every router here runs FRR, so one program name covers them all; a second vendor would add its own name."
  - text: "{job=\"syslog\"} |= \"BGP\""
    why: "That reads every line and keeps those containing BGP in capitals: FRR's ADJCHANGE lines don't contain it."
  - text: "{host=~\"r.*\", facility=\"local7\"}"
    why: "That picks every program that logs to local7 on the routers, not only bgpd, and it does it by facility, which says nothing about the program."
```
<!-- /only -->

## Summary

- You completed the path from four routers through the relay to the collector and into Loki, and found one BGP failure from both ends with one query.
- FRR's daemons don't send syslog over the network. They hand lines to the router's syslog daemon, which forwards them over UDP in the old RFC 3164 format, without a host name.
- The relay names each sender from its address, writes every line as RFC 5424 and keeps a copy per sender before it forwards.
- The forward to the collector runs over TCP with octet counting, and an action queue holds messages in memory while the collector is away.
<!-- only: srl -->
- SR Linux sends RFC 5424 itself, host name included, and can choose what to send by subsystem and priority.
- Filtering at the sender saves traffic, but the relay's archive never sees what was left out.
- Grafana Alloy turns host, program, severity and facility into Loki labels, so two vendors' lines can be picked with one selector.
<!-- /only -->
<!-- only: frr -->
- FRR's syslog output has one lowest severity for all its daemons, so a choice by program has to be made further on, here at the relay.
- A filter at the relay keeps the line in the relay's own copy and drops it only from the forward. Its place in the order of the rules decides that.
- Grafana Alloy turns host, program, severity and facility into Loki labels, so every router's lines can be picked with one selector.
<!-- /only -->
- A selector uses the index; a line filter has to read the lines it selected.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Relay | A syslog server that receives lines and sends them on | Concepts for this lab |
| Ruleset | A named list of steps in rsyslog's configuration | Concepts for this lab |
| Archive | The collector's file for each host, named by the HOSTNAME field | Concepts for this lab |
| Octet counting | Framing that puts each message's length in front of it | Part 1 |
| Action queue | Where rsyslog keeps messages for one output while the other end is away | Part 1 |
| Facility | A number in the PRI; local0 to local7 are free for a site's own use | Part 2 |
<!-- only: srl -->
| Subsystem | The part of an SR Linux router a message comes from, used to choose what is sent | Part 3 |
<!-- /only -->
<!-- only: frr -->
| Stop | The rsyslog statement that discards a message, so nothing later processes it | Part 3 |
<!-- /only -->
| Stream | All the lines that share one set of labels, kept in time order | Part 4 |
| Stream selector | The part of a LogQL query in braces, which picks streams by their labels | Part 4 |
| Line filter | The part of a LogQL query that keeps only lines containing some text | Part 4 |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check syslog-pipeline-collect
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check syslog-pipeline-collect-frr
```
<!-- /only -->

## Security lens

- **What an attacker could do:** syslog over UDP has no sender authentication. Anything on a log LAN can send a datagram from a forged address, and the relay will name it after whichever router owns that address. Over TCP to `logs`, anything that reaches port 514 can send lines claiming any host name.
- **How you'd notice:** a router's lines that don't match what the router itself holds (compare `/var/log/messages` on the router with the relay's copy), or lines from a sender at an hour it logs nothing.
- **How you'd stop it:** keep the log LANs to the devices and the relay only, as here (one port per router), let only `relay` reach `logs` on 514, and move the relay-to-collector hop to TLS with certificates (RFC 5425, the next lab).
<!-- only: srl -->
- **Quiet is a signal:** an attacker on a router can stop its syslogd, and the router goes silent. Count lines per host over time and alert when a host that always talks stops (`syslog-pipeline-metrics`).
<!-- /only -->
<!-- only: frr -->
- **Quiet is a signal:** an attacker on a router can stop its syslogd, and the router goes silent. Count lines per host over time and alert when a host that always talks stops (`syslog-pipeline-metrics-frr`).
<!-- /only -->

## Further consideration

1. The relay names senders from a table of addresses. What happens to the names when a router's log LAN address changes, and what would you give up by naming them from the message instead?
2. `r1` to `r3` use one facility for everything FRR logs. When would you give BGP and the interior routing protocol different facilities, or different severities on different outputs?
3. FRR's `log syslog informational` also sends lines such as `bgp_update_receive: rcvd End-of-RIB`. Where would you drop those: on the router, at the relay or in the query?


## Reference

<!-- only: srl -->
- [FRR, Basic commands](https://docs.frrouting.org/en/latest/basic.html): `log syslog [LEVEL]`, `log facility`, the other outputs and `log unique-id` (Parts 1 and 2).
<!-- /only -->
<!-- only: frr -->
- [FRR, Basic commands](https://docs.frrouting.org/en/latest/basic.html): `log syslog [LEVEL]`, `log facility`, the other outputs, `log daemon` (file logging only) and `log unique-id` (Parts 1 to 3).
<!-- /only -->
- [FRR, BGP](https://docs.frrouting.org/en/latest/bgp.html): `clear bgp`, `neighbor PEER shutdown` and the peer's host name (Parts 1 and 4).
- [BusyBox, command help](https://busybox.net/downloads/BusyBox.html), `syslogd`: `-O`, `-R` and `-L` (Part 2).
- [rsyslog, omfwd](https://www.rsyslog.com/doc/configuration/modules/omfwd.html): `target`, `protocol`, `TCP_Framing` and templates (Part 1).
- [rsyslog, queues](https://www.rsyslog.com/doc/concepts/queues.html) and [actions](https://www.rsyslog.com/doc/configuration/actions.html): action queues, `queue.type`, `queue.size` and `action.resumeRetryCount` (Part 1).
- [rsyslog, lookup tables](https://www.rsyslog.com/doc/configuration/lookup_tables.html) and [mmrm1stspace](https://www.rsyslog.com/doc/configuration/modules/mmrm1stspace.html): the senders table and the leading space (Concepts).
- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html) and [RFC 3164](https://www.rfc-editor.org/rfc/rfc3164.html): the two message formats (Parts 1 and 2), and RFC 5424's author (Introduction).
- [Rainer Gerhards, "why does the world need another syslogd?"](https://rainer.gerhards.net/2007/08/why-doesworld-need-another-syslogd.html), 2007: rsyslog's author, who forked it from sysklogd (Introduction).
- [rsyslog: History of rsyslog](https://docs.rsyslog.com/doc/about/history.html): the start in 2004, what sysklogd lacked, and Fedora 8 choosing rsyslog as its default in 2007 (Introduction).
- [Debian Wiki: Rsyslog](https://wiki.debian.org/Rsyslog): rsyslog no longer installed by default in a base Debian system since Bookworm, and why (Introduction).
- [RFC 5426 §4.3](https://www.rfc-editor.org/rfc/rfc5426.html#section-4.3): why UDP syslog, which lacks congestion control, is restricted to managed networks (Concepts).
- [RFC 6587 §3.4](https://www.rfc-editor.org/rfc/rfc6587.html#section-3.4): octet counting and non-transparent framing over TCP (Part 1).
<!-- only: srl -->
- [Nokia SR Linux 25.7, Logging](https://documentation.nokia.com/srlinux/25-7/books/config-basics/logg.html): remote servers and their network instance, subsystems, priorities and the default facility `local6` (Part 3).
<!-- /only -->
<!-- only: frr -->
- [rsyslog, RainerScript include()](https://docs.rsyslog.com/doc/rainerscript/include.html): files from a wildcard are included in file-name order (Part 3).
- [rsyslog, RainerScript control structures](https://docs.rsyslog.com/doc/rainerscript/control_structures.html) and [properties](https://docs.rsyslog.com/doc/configuration/properties.html): `if ... then` and `$programname`; [actions, Discard / Stop](https://docs.rsyslog.com/doc/configuration/actions.html#discard-stop): `stop` (Part 3).
- [Nokia SR Linux 25.7, Logging](https://documentation.nokia.com/srlinux/25-7/books/config-basics/logg.html): the SR Linux version's per-subsystem priority filter, which FRR doesn't have (Part 3).
<!-- /only -->
- [Grafana Alloy, `loki.source.syslog`](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.syslog/): the listener's settings, the `__syslog_message_*` fields, and `__` labels dropped unless relabeled (Concepts).
- [Grafana Alloy, Components](https://grafana.com/docs/alloy/latest/get-started/components/) and [introduction](https://grafana.com/docs/alloy/latest/introduction/): components, their labels and exports, and how one names another (Concepts).
- [Grafana Loki, Promtail](https://grafana.com/docs/loki/latest/send-data/promtail/): Promtail's end of life on March 2, 2026, and the move to Alloy (Concepts).
- [Grafana Loki, Upgrade notes for 3.0](https://grafana.com/docs/loki/latest/setup/upgrade/): the `service_name` label Loki 3 adds (Part 4).
- [Grafana Loki, Log queries](https://grafana.com/docs/loki/latest/query/log_queries/): stream selectors and line filters (Part 4).
- [Grafana Loki, LogCLI](https://grafana.com/docs/loki/latest/query/logcli/): `logcli query` and `logcli series` (Part 4).
