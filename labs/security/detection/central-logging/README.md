# Central logging with rsyslog

## Introduction

**Recap.** The detection series began in `security-detection-mirroring`, with where intrusion
detection came from. Its sensor now alerts (`security-detection-rules`) without the noise
(`security-detection-tuning`), but the alerts stay on the sensor.

**The problem.** Every device keeps its own logs. In an incident you need them all, lined up by
time, and you need them even if an intruder deleted a device's copy. A central log server keeps a
copy that has already left the device.

**Where it came from.** Eric Allman, who wrote sendmail at the University of California at
Berkeley, also created syslog, and it became the de facto standard logging mechanism in nearly all
open systems and peripherals
([Internet Hall of Fame: Eric Allman](https://www.internethalloffame.org/inductees/eric-allman)). It
was originally developed on Berkeley Software Distribution (BSD) systems that spoke the Internet
protocols and then ported to many other operating systems and embedded in networked devices.

When Chris Lonvick of Cisco wrote Request for Comments (RFC) 3164 in August 2001, it described the
observed behavior of the protocol, and credited Eric Allman as "the original inventor and author of
the syslog daemon and protocol" ([abstract and Acknowledgements](https://www.rfc-editor.org/rfc/rfc3164.html)). RFC
5424, by Rainer Gerhards of Adiscon in March 2009, replaced it
([RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html)).

Gerhards also started rsyslog, in 2004 ([Wikipedia: Rsyslog](https://en.wikipedia.org/wiki/Rsyslog)).
He wrote that he wanted a second full-featured syslog daemon so the Unix world would not depend on a
single one ([Gerhards, 2007](https://rainer.gerhards.net/2007/08/why-doesworld-need-another-syslogd.html)).
rsyslog's own history dates BSD syslogd to 1983, and says rsyslog began as a fork of sysklogd, to fix
limits such as unreliable transport and imprecise time stamps
([rsyslog, History of rsyslog](https://docs.rsyslog.com/doc/about/history.html); [Origins of rsyslog](https://docs.rsyslog.com/doc/about/origins.html)).

**Where this lab fits.** The fourth of five labs in the detection series. You turn `log` into a
collector and ship Suricata's alerts to it as they happen. `security-detection-flows`, next, sends
flow records to the same server.

## Before you start

- "Writing Suricata rules", earlier in this series: the scan rule, and the file where Suricata writes
  one line per alert. This lab ships that file.
- The difference between a connection, where the sender learns that delivery failed, and a datagram,
  where it doesn't.

## Scenario

Every device keeps its own logs:

- Suricata's alerts live in a file on ids.
- The firewall's drops live on the firewall.
- The Remote Authentication Dial-In User Service (RADIUS) server's logins live on the RADIUS server.

In an incident you need all three, lined up by time. And you need them even if the attacker got onto
one of those devices and deleted its logs. In this lab you turn `log` into a central collector, and
make ids send its alerts there as they happen.

| Node | Role | Address |
|---|---|---|
| `ids` | Suricata, writes alerts to `/var/log/suricata/fast.log` | management `192.168.30.20` |
| `log` | central log server, rsyslog | `192.168.40.10` |
| `pc2` | staff laptop, compromised (runs the scan) | `192.168.10.20` |
| `r1` | routes between the management networks | `192.168.30.1`, `192.168.40.1` |

## Concepts for this lab

### Why central

| Problem with logs on each device | What a collector fixes |
|---|---|
| an attacker with root deletes or edits them | they've already left the device |
| a crashed or wiped device loses them | the copy survives |
| ten devices, ten places to search, ten clocks | one place, one search, timestamps side by side |
| small disks rotate logs away in days | the collector keeps them for months |

A collector is also the first step to a Security Information and Event Management (SIEM) system,
which adds search, correlation and alerting on top of the stored logs.

### Syslog on the wire

**Syslog** is the oldest and most common way to send a log line: a priority (facility and
severity), a timestamp, the sending host's name, a tag (usually the program), and the message.

Why does syslog forward messages across the network at all? Request for Comments (RFC) 3164 gives
the reason: operators of many systems would not have time to log in to each one to read its messages
([RFC 3164 §1](https://www.rfc-editor.org/rfc/rfc3164.html#section-1)). That is this lab's argument
for a collector, made over twenty years ago.

The same section states the design that makes syslog cheap and fragile at once: the sender sends,
and no acknowledgment of receipt is made. Nothing is assumed about a message's format or contents
either, since every program wrote its own. That buys a protocol any device can speak, and costs the
lost lines that the cards below show.

RFC 3164 only described what devices already did. RFC 5424 replaced it with a structured, standard
format ([RFC 5424](https://www.rfc-editor.org/rfc/rfc5424.html)). The Introduction has the people
behind both.

```figure
type: header
title: "A syslog message as sent: <172>Dec  7 04:49:30 ids suricata: 12/07/2026-04:48:21 [**] [1:1000002:1] LAB SYN scan ..."
note: "Format in the style of RFC 3164."
fields:
  - {name: Priority, short: PRI, bits: 16, value: "<172>", highlight: true, about: "facility × 8 + severity: local5 (21) × 8 + warning (4) = 172; a collector can file or filter by it"}
  - {name: Timestamp, bits: 32, value: "Dec  7 04:49:30", about: "When the sender logged it, in the sender's clock"}
  - {name: Hostname, bits: 24, value: "ids", highlight: true, about: "The sender's name; the collector's per-host file name comes from here"}
  - {name: Tag, bits: 24, value: "suricata:", about: "The program, or the tag imfile was told to use"}
  - {name: Message, bits: 64, value: "the alert line", about: "Free text"}
```

Three transports, each with a different promise:

| Transport | Port | Promise |
|---|---|---|
| User Datagram Protocol (UDP) | 514 | none: a lost packet is a lost log line, silently |
| Transmission Control Protocol (TCP) | 514 (by convention) | delivered in order while the connection is up; the sender can queue while it's down |
| Transport Layer Security (TLS) over TCP | 6514 | as TCP, plus nobody on the path can read or change it |

Syslog over TLS is defined in RFC 5425. This lab uses TCP. Use TLS whenever
logs cross a network you don't fully trust.

```show
title: A collector that's briefly down
text: Simulated. Three log lines while log restarts, over UDP and over TCP.
simulate:
  - caption: Over UDP, ids sends each line and forgets it. While log restarts, the lines arrive at a closed port and are lost; nobody is told.
    send:
      - {path: [ids, r1, log], label: "UDP line 1", color: "#c92a2a", drop: "collector down: lost"}
  - caption: Over TCP, the connection to log fails, so omfwd keeps the lines in its queue on ids and retries.
    send:
      - {path: [ids, r1, log], label: "TCP connect", color: "#e8590c", drop: "refused: queue and retry"}
  - caption: log is back. The connection succeeds and the queued lines are delivered, in order.
    send:
      - {path: [ids, r1, log], label: "lines 1, 2, 3", color: "#2b8a3e"}
```

```show
title: Four lines, one restart, two transports
text: "Step through a run where ids sent four test lines to log over UDP and over TCP at once, and log's rsyslog was stopped for nine seconds in the middle."
simplifies: "A throwaway run of this lab: log also listened on UDP 514, and ids forwarded one test file both ways (UDP, and TCP with the lab's queue). The times are each line's send time, from the line itself."
scene:
  type: lanes
  from: "security-detection-central-logging, throwaway run: imudp added, collector stopped 12:35:31-12:35:40"
  lanes: [{udp: over UDP}, {tcp: over TCP}]
  slots: [{l1: "line 1, 12:35:24"}, {l2: "line 2, 12:35:33"}, {l3: "line 3, 12:35:35"}, {l4: "line 4, 12:36:30"}]
simulate:
  - caption: "Line 1, with the collector up: it arrives both ways."
    pins: {now: l1}
    mark: {udp.l1: {text: arrived, tone: ok}, tcp.l1: {text: arrived, tone: ok}}
  - caption: "At 12:35:31 log's rsyslog stops. Lines 2 and 3 go out over UDP to a port nobody listens on, and are gone; ids is not told."
    pins: {now: l3}
    mark: {udp.l2: {text: lost, tone: bad}, udp.l3: {text: lost, tone: bad}}
  - caption: "Over TCP the connection fails, so omfwd keeps lines 2 and 3 in its queue on ids and retries."
    mark: {tcp.l2: {text: queued on ids, tone: warn}, tcp.l3: {text: queued on ids, tone: warn}}
  - caption: "At 12:35:40 rsyslog starts again. The queued lines are delivered, in order, still stamped 12:35:33 and 12:35:35, the times they were sent."
    mark: {tcp.l2: {text: delivered late, tone: ok}, tcp.l3: {text: delivered late, tone: ok}}
  - caption: "Line 4 arrives both ways. On log, the TCP file holds lines 1 to 4; the UDP file holds lines 1 and 4 only, with no sign that anything is missing."
    pins: {now: l4}
    mark: {udp.l4: {text: arrived, tone: ok}, tcp.l4: {text: arrived, tone: ok}}
```

<details class="deeper"><summary>Going deeper: RFC 5424, severities, and framing over TCP</summary>

The message in the figure uses the older RFC 3164 layout, which most devices still send. RFC 5424
defines a stricter one: a header of `PRI`, `VERSION`, `TIMESTAMP`, `HOSTNAME`, `APP-NAME`, `PROCID`
and `MSGID`, then `STRUCTURED-DATA` (named key-value elements, or `-` for none), then the free-text message. Its
timestamp follows RFC 3339 with a required `T`, so it carries the date, the year and the time zone,
which the 3164 `Dec  7 04:49:30` lacks. That makes events from devices in different time zones
much easier to line up.

The priority (`PRI`) is the facility number times 8 plus the severity. Facilities 16–23 are `local0`–`local7`, left
for local use; severities run from most to least urgent:

| 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|---|---|---|---|---|---|---|
| Emergency | Alert | Critical | Error | Warning | Notice | Informational | Debug |

Over TCP the receiver also has to know where one message ends. RFC 6587 describes two methods:
**octet counting**, where each message is prefixed with its length, and **non-transparent framing**,
where each ends with a trailer character, usually a line feed. The second is the traditional one,
and it breaks on messages that contain a line feed, which the receiver reads as two messages.
</details>

### rsyslog: inputs, rulesets, actions

rsyslog, the syslog daemon on most Linux systems, is a pipeline: **inputs** (`imtcp` listens on a
port, `imfile` follows a file, `imuxsock` takes local programs' messages) feed **rulesets**, whose
**actions** write them somewhere (`omfile` a file, `omfwd` another server). A **template** builds a
file name or a line format from a message's properties, such as `%HOSTNAME%`.

```mermaid
flowchart LR
  F[/var/log/suricata/fast.log/] --> IF[imfile on ids] --> RS1[ruleset to-collector] --> FWD[omfwd TCP to 192.168.40.10:514]
  FWD --> IT[imtcp on log, port 514] --> RS2[ruleset remote] --> OF["omfile: /var/log/remote/%HOSTNAME%/messages.log"]
```

## Part 1 — The collector

In this Part `log` becomes the place every device sends its log lines. Step through one line arriving and being filed:

```show
title: The collector files by host
text: "One collector, a file per sender. After Task 1, run ids sends log one syslog line to watch a real line arrive at log over TCP."
live: {link: "log:eth1", filter: "tcp port 514", label: "syslog", color: "#1c7ed6", after: 1}   # log's own hand-sent line stays on loopback (Gitea #1516)
simulate:
  - caption: A device sends a syslog line over TCP to log:514. imtcp receives it and hands it to the remote ruleset.
    send:
      - {path: [ids, r1, log], label: "syslog: ids suricata ...", color: "#1c7ed6"}
  - caption: The template takes the HOSTNAME field from the message, so the line is written to /var/log/remote/ids/messages.log.
    send:
      - {path: [srv1, r1, log], label: "syslog: srv1 ...", color: "#1c7ed6"}
```

```show
title: The folders the collector made
text: "Step through /var/log/remote on log, from this lab's runs: empty after Task 1's setup, one folder after the hand-written test line, a second once ids ships its alerts in Task 2."
simplifies: "The file list is what the test log: what the collector received printed after Task 2. Each folder holds only messages.log, so that is all there is to show."
scene:
  type: tree
  layout: outline
  from: "security-detection-central-logging, Tasks 1 and 2 on log (README sample output)"
  nodes:
    - {id: remote, label: /var/log/remote/}
    - {id: d_log, label: "log/  (host name: log)", parent: remote, hidden: true}
    - {id: f_log, label: messages.log, parent: d_log, hidden: true}
    - {id: d_ids, label: "ids/  (host name: ids)", parent: remote, hidden: true}
    - {id: f_ids, label: messages.log, parent: d_ids, hidden: true}
simulate:
  - caption: "After Task 1's setup, rsyslog listens on TCP 514 and the folder is empty. The PerHost template will name each folder from the HOSTNAME field of the message, not from the sender's address."
    mark: {remote: {text: "listening: TCP 514", tone: info}}
  - caption: "The hand-written line says it comes from host log, tag labcheck. rsyslog makes a folder of that name and writes the line to its messages.log."
    add: [d_log, f_log]
    mark: {f_log: {text: "labcheck: check 42", tone: ok}}
  - caption: "In Task 2, ids forwards Suricata's alerts. Its messages carry host name ids, so they land in a folder of their own, next to the first."
    add: [d_ids, f_ids]
    mark: {f_ids: {text: "suricata [1:1000002:1]", tone: warn}}
  - caption: "A file per sender, and the name comes from the sender's own claim. A sender that writes a false host name gets a folder of that name; only the connection's address, %FROMHOST-IP%, can't be chosen."
    mark: {d_log: info, d_ids: info}
```

**Predict.** The per-host file name comes from the HOSTNAME in each message. Where would a message
go whose sender wrote a false host name?

**Task 1.** Make `log` a collector: listen on TCP 514 and write each sender's messages to its own
file.

```bash on:log
mkdir -p /etc/rsyslog.d /var/log/remote
cat > /etc/rsyslog.d/collector.conf <<'CONF'
module(load="imtcp")
template(name="PerHost" type="string" string="/var/log/remote/%HOSTNAME%/messages.log")
ruleset(name="remote") {
  action(type="omfile" dynaFile="PerHost")
}
input(type="imtcp" port="514" ruleset="remote")
CONF
pkill -x rsyslogd; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid
rsyslogd
ss -ltn | grep 514
```

The `for` loop waits, for up to 10 seconds, until the old `rsyslogd` has exited, so the new one does not start while the old one still holds its port or socket.

Send it a line by hand, the way any device would (busybox's `logger` can't send to a server, so
`socat` carries a hand-written message):

```bash on:log
printf '<13>Dec  7 04:50:00 log labcheck: check 42\n' | socat -t1 - TCP:192.168.40.10:514
sleep 1; grep -rh labcheck /var/log/remote/
```

```text
LISTEN 0      25           0.0.0.0:514        0.0.0.0:*
LISTEN 0      25              [::]:514           [::]:*
2026-12-07T04:50:00+00:00 log labcheck: check 42
```

### What happened

rsyslog parsed the hand-written message: priority `<13>` (user.notice), the timestamp, the host
name `log`, the tag `labcheck`. The template put it in `/var/log/remote/log/messages.log`, named from
the message's own HOSTNAME field.

That answers the Predict: a sender can claim any name, so a false one lands in a file of that name.
The source Internet Protocol (IP) address of the connection is the only part a sender can't choose.
rsyslog has it as `%FROMHOST-IP%`, and a careful collector files by that, or at least records it.

```quiz
question: "Why does the collector use TCP rather than UDP for syslog here?"
choices:
  - text: "TCP delivers in order and tells the sender when the collector is unreachable, so it can queue; UDP loses lines silently"
    correct: true
    why: "Over UDP a lost datagram is gone without anyone knowing; over TCP the sender's queue holds messages until the connection is back."
  - text: "UDP syslog is encrypted and needs certificates"
    why: "Plain UDP syslog has no encryption at all; TLS syslog runs over TCP on port 6514."
  - text: "rsyslog can't receive UDP"
    why: "rsyslog's imudp module receives UDP; this lab just doesn't load it."
```

## Part 2 — Ship the alerts

In this Part the sensor sends its alerts to `log` as well. Step through one alert leaving `ids`:

```show
title: Alerts leave the sensor as they're written
text: Watch for real in Task 2, or step through it here.
live: {link: "log:eth1", filter: "tcp port 514", label: "syslog", color: "#1c7ed6"}
simulate:
  - caption: pc2 scans srv1. Suricata, reading the mirror, writes a scan alert to fast.log on ids.
    send:
      - {path: [pc2, sw1, r1, srv1], label: "SYN ×12", color: "#c92a2a"}
      - {from: sw1, to: ids, label: "copy", color: "#7048e8", at: 0.7}
  - caption: imfile on ids notices the new line and hands it, tagged suricata, to the to-collector ruleset. omfwd sends it over TCP to log.
    send:
      - {path: [ids, r1, log], label: "suricata: [1:1000002:1] ...", color: "#1c7ed6", pdu: {proto: syslog over TCP, Destination: "192.168.40.10:514", PRI: "<172> local5.warning", Hostname: ids, Tag: suricata, Message: "[1:1000002:1] LAB SYN scan…"}}
```

**Predict.** If `log` is down when the scan happens, is the alert lost?

**Task 2.** On ids, follow Suricata's fast.log and forward each new line to the collector over TCP,
with a memory queue that keeps retrying:

```bash on:ids
mkdir -p /etc/rsyslog.d /var/spool/rsyslog
cat > /etc/rsyslog.d/forward.conf <<'CONF'
ruleset(name="to-collector") {
  action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
         queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
}
module(load="imfile" statefile.directory="/var/spool/rsyslog")
input(type="imfile" File="/var/log/suricata/fast.log" Tag="suricata" Severity="warning"
      Facility="local5" ruleset="to-collector")
CONF
pkill -x rsyslogd; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid
rsyslogd
```

```vendors
junos:
  cmd: set system syslog host 192.168.40.10 any info
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/network-mgmt/topics/topic-map/system-logging-on-a-single-chassis-system.html
ios-xe:
  cmd: |
    logging host 192.168.40.10
    # syslog servers get informational (level 6) and above by default
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/sys_mgmt/b_1715_sys_mgmt_9300_cg/configuring_system_message_logs.html
```

Run **Test your defense: pc2 scans srv1** in **Tests**, then **log: what the collector received**:

```text
/var/log/remote/log/messages.log
/var/log/remote/ids/messages.log
==> /var/log/remote/ids/messages.log <==
2026-12-07T16:39:39+00:00 ids suricata 12/07/2026-16:39:39.485270  [**] [1:1000002:1] LAB SYN scan of the server network [**] [Classification: Attempted Information Leak] [Priority: 2] {TCP} 192.168.10.20:40002 -> 192.168.20.10:443
```

### What happened

The alert line arrived on `log` inside a syslog message from host `ids`, tag `suricata`, in its own
file. There are two timestamps now:

- the syslog timestamp at the start of the line (`16:39:39`), from when rsyslog on ids read the line;
- Suricata's own, inside the message (`16:39:39.485270`), from when the packet was seen.

Here they agree to the second. The output above is trimmed to the scan alert. The first time
`imfile` sees fast.log, it reads it from the start, so the alerts from the earlier labs arrive too.
Each has the time it was shipped and, inside, the older time Suricata wrote it.

In an investigation, use the event's own time. And keep every device's clock synchronized with the
Network Time Protocol (NTP), or lining events up is guesswork.

`imfile` remembers how far it has read in a state file (the `statefile.directory`), so a restart
doesn't send the file again from the start.

The answer to the Predict: not while ids keeps running. `omfwd` with a queue and
`action.resumeRetryCount="-1"` holds messages in memory and retries for ever. But a memory queue is
lost if ids itself restarts, which is why production senders use a disk queue.

```quiz
question: "An attacker gets root on ids an hour after the scan and deletes /var/log/suricata. What evidence of the scan is left?"
choices:
  - text: "The copy on log, sent within seconds of the alert"
    correct: true
    why: "That's the point of shipping logs: the record left the device before the attacker arrived."
  - text: "Nothing: the collector deletes its copy when the source file is deleted"
    why: "rsyslog sends new lines; it never mirrors deletions to the collector."
  - text: "The scan's packets, still stored on the sensor port"
    why: "A sensor port stores nothing; only what Suricata wrote, and what was shipped, exists."
```

## Summary

- Logs on the device that made them can be deleted by an attacker, lost in a crash or rotated away. A
  copy that has already left the device survives all three.
- A syslog message carries a priority, a timestamp, the sender's name, a tag and the text.
- Over UDP a lost line is lost silently. Over TCP the sender notices and can queue. TLS adds that
  nobody on the path can read or change the line.
- You built a collector that files each message by the host name inside it. The sender writes that
  name, so it can be false; the connection's address can't be chosen.
- You made ids follow Suricata's alert file and forward each new line, with a queue that retries
  while the collector is down.
- A memory queue is lost if the sender restarts, which is why production senders use a disk queue.
- A shipped alert has two times: when Suricata saw the packet and when the line was read. Use the
  event's own time, and keep the clocks synchronized.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Syslog | the common way to send a log line: priority, timestamp, host name, tag and message | Syslog on the wire |
| Priority | facility times 8 plus severity, in one number | Syslog on the wire (figure) |
| Collector | a server that receives and keeps other devices' logs | Why central |
| SIEM | a system that adds search, correlation and alerting on top of stored logs | Why central |
| Input, ruleset, action | rsyslog's pipeline: where a message comes from, which rules it meets, where it goes | rsyslog: inputs, rulesets, actions |
| Template | builds a file name or a line format from a message's properties | rsyslog: inputs, rulesets, actions |
| Queue | messages the sender holds while the collector can't be reached | Part 2 — Ship the alerts |
| State file | where rsyslog remembers how far it has read in a followed file | Part 2 — Ship the alerts |
| Framing | how a receiver on TCP finds where one message ends | RFC 5424, severities, and framing over TCP (fold) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-detection-central-logging
```

## Security lens

- The collector is the most valuable box for an attacker covering tracks. Accept only syslog on it,
  allow only the senders you expect, and keep administrator access separate from the network's.
- Plain TCP syslog can be read and forged on the path. Use TLS (port 6514) with certificates, so
  the collector knows who's talking.
- Watch for silence: a device that stops sending logs is an alert in itself.

## Further consideration

1. Which of this module's devices would you ship logs from first, and which single log line from each
   would you most want in an incident?
2. How long should you keep logs? Name one reason for months and one reason against.
3. The collector files by the HOSTNAME each sender writes. How would you change the template so a
   lying sender can't hide in another host's file?

## Reference

- [RFC 5424: The Syslog Protocol](https://www.rfc-editor.org/rfc/rfc5424.html): priority, facilities, severities, header fields, timestamp format (Concepts, fold); Gerhards, March 2009, obsoletes RFC 3164 (Concepts, Introduction)
- [RFC 3164: The BSD syslog Protocol](https://www.rfc-editor.org/rfc/rfc3164.html): the older format most devices still send (Concepts); Lonvick, August 2001: abstract (observed behavior, BSD origin) and Acknowledgements (Eric Allman, original inventor and author; Introduction) and §1 (why syslog forwards, no acknowledgment, no assumed format) (Concepts, Introduction)
- [Internet Hall of Fame: Eric Allman](https://www.internethalloffame.org/inductees/eric-allman): Allman created syslog (Introduction)
- [Wikipedia: Rsyslog](https://en.wikipedia.org/wiki/Rsyslog): the project began in 2004, by Rainer Gerhards at Adiscon (Introduction)
- [rsyslog documentation, History of rsyslog](https://docs.rsyslog.com/doc/about/history.html) and [Origins of rsyslog (1983–2003)](https://docs.rsyslog.com/doc/about/origins.html): BSD syslogd (1983); rsyslog begun as a fork of sysklogd, and the limits it set out to fix (Introduction)
- Rainer Gerhards, ["Why does the world need another syslogd?"](https://rainer.gerhards.net/2007/08/why-doesworld-need-another-syslogd.html), his blog, August 12, 2007: more than one full-featured syslog daemon (Introduction)
- [RFC 6587](https://www.rfc-editor.org/rfc/rfc6587.html): syslog over TCP, octet counting and non-transparent framing (fold)
- [RFC 5425: TLS Transport Mapping for Syslog](https://www.rfc-editor.org/rfc/rfc5425.html): port 6514 (Concepts)
- [rsyslog: imfile](https://www.rsyslog.com/doc/configuration/modules/imfile.html): following a file, state files (Part 2)
- [rsyslog: omfwd](https://www.rsyslog.com/doc/configuration/modules/omfwd.html): forwarding, queues (Part 2)
- [rsyslog: imtcp](https://www.rsyslog.com/doc/configuration/modules/imtcp.html): the TCP listener (Part 1)
