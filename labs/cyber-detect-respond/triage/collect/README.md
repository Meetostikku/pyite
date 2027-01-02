# Collect three log sources in one place

## Introduction

**The problem.** A firewall, an intrusion detection system and a web server each keep a log, on their own disk. Left there, the logs can't be read side by side, and an intruder who gets onto a device can change or erase its log. Log collection sends every line, as it is written, to one server that the devices don't control, where it is stored and can be searched together.

Collecting everything onto one machine is not just convenient. The incident response guide of the National Institute of Standards and Technology (NIST), Special Publication (SP) 800-61 Rev. 3, recommends exactly this shape for correlating information from multiple sources: constantly transfer the log data from other sources to a relatively small number of log servers, then use correlation tools there ([SP 800-61r3 §3.2, Table 3, DE.AE-03](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf)). The cost is that the log server becomes the one place an outage or an intruder can blind you, which is why its own logs and health matter.

**Where it came from.** `soc-primer` tells how one laboratory learned in 1986 to keep its records where an intruder couldn't reach them. The transport this lab uses for that is syslog; its origin story is in `security-detection-central-logging`, Introduction. The standards for sending it over the network came later still, and Concepts tells their story where it teaches them.

**Where it's used today.** Central collection is current government advice. In August 2024 the Australian Signals Directorate's Australian Cyber Security Centre, with the US Cybersecurity and Infrastructure Security Agency (CISA) and partner agencies in the US and other countries, published Best practices for event logging and threat detection, a baseline for event logging to mitigate cyber threats ([CISA: Best practices for event logging and threat detection](https://www.cisa.gov/resources-tools/resources/best-practices-event-logging-and-threat-detection)).

**Where this lab fits.** This is the first hands-on lab of the Detect and respond module, and the first of five in the `soc-triage` series. It builds the pipeline that the rest of the series reads from: `soc-triage-time` fixes each line's time, `soc-triage-timeline` follows one attacker through the three sources, `soc-triage-rules` turns the search into alerts, and `soc-triage-queue` works them. `soc-reading-correlation` is the reading behind it.

## Before you start

- `soc-reading-correlation`: what a firewall, an intrusion detection system and a server's log each see, and why they must be brought together.
- `security-detection-central-logging` (security): rsyslog as a collector, `imfile` and `omfwd`. This lab uses both again.
- Basics assumed: reading a simple nftables rule set, and what the first packet of a Transmission Control Protocol (TCP) connection is.

## Scenario

You've joined the small security operations center (SOC) of a company with one web server, `srv1`, in a demilitarized zone (DMZ), a network between the internet and the inside, behind the firewall `fw1`. An intrusion detection system (IDS), `ids`, runs Suricata, an open-source IDS program, on a copy of the DMZ link. The security information and event management (SIEM) server, `siem`, is installed: rsyslog listens as a collector, Loki (the log store) and Grafana are running. But nothing feeds it yet. The firewall logs nothing, and the IDS and the web server keep their logs to themselves.

On the internet, `mallory` will attack `srv1`, and `scan1`, a research scanner, knocks on its ports every two minutes. On the SOC's local area network (LAN), `mon1` checks `srv1` every 15 seconds. Every device's clock follows Coordinated Universal Time (UTC) except `fw1` and `srv1`, which are set to Chicago time, as an office's servers often are. Your job in this lab: get three sources, the firewall's drops, the IDS's alerts and the server's logins, into Loki, each line labeled with where it came from.

| Node | Role | Interfaces | Clock |
|---|---|---|---|
| mallory | attacker on the internet | eth1 203.0.113.66/24 → fw1 | UTC |
| scan1 | research scanner on the internet | eth1 203.0.113.50/24 → fw1 | UTC |
| fw1 | firewall, nftables | br-out 203.0.113.1/24 (eth1, eth5), eth2 192.168.20.1/24 (DMZ), eth3 sensor copy → ids, br-soc 192.168.40.1/24 (eth4, eth6, eth7) | America/Chicago |
| srv1 | web server: nginx, sshd, rsyslog | eth1 192.168.20.10/24 | America/Chicago |
| ids | Suricata | eth1 sensor (no address), eth2 192.168.40.20/24 | UTC |
| mon1 | monitoring server | eth1 192.168.40.30/24 | UTC |
| siem | rsyslog collector, Grafana Alloy, Loki, Alertmanager, Grafana | eth1 192.168.40.10/24 | UTC |

The addresses on the internet side, 203.0.113.0/24, are a block reserved for documentation by Request for Comments (RFC) 5737, so nothing here can reach a real network.

## Concepts for this lab

**A log pipeline.** Every source in this lab follows the same path, in four hops:

```mermaid
flowchart LR
  A["a program writes a line: ulogd, Suricata, sshd"] --> B["rsyslog on the device reads it"]
  B -->|"syslog over TCP 514"| C["rsyslog on siem files it per host"]
  C --> D["Alloy reads the file"]
  D -->|"HTTP push"| E["Loki stores it with labels"]
```

Each hop does one job. The program on the device writes what it knows. The device's rsyslog takes each new line and sends it over the network. The collector on `siem` writes it to a file per host, so nothing is lost if Loki is down. **Grafana Alloy**, Grafana Labs' open source collector, reads those files and pushes each line into Loki. You could skip hops (Alloy can run on each device), but keeping syslog as the transport is what most sites already have, and the files on `siem` stay readable with plain tools.

**Syslog over TCP.** Syslog started over the User Datagram Protocol (UDP), port 514: each message one datagram, sent and forgotten. Over TCP, the messages travel one after another on one connection, and a lost packet is resent. RFC 6587 describes how; it notes that TCP has no standard port for syslog and that 514, the port most seen, is officially assigned to another protocol.

This lab uses TCP 514 as `security-detection-central-logging` did. TCP alone doesn't keep messages while the collector is down. rsyslog's **action queue** does: `queue.type="LinkedList"` holds up to `queue.size` messages in memory, and `action.resumeRetryCount="-1"` retries forever.

Why not stay on UDP? RFC 5426, which standardized syslog over UDP, lists the costs plainly. The transport has no way to detect or correct a lost datagram; UDP has no congestion control, though syslog can produce unlimited amounts of data; and datagrams may arrive out of order, so only the time inside each message gives a rough sequence ([RFC 5426 §4](https://www.rfc-editor.org/rfc/rfc5426.html#section-4)). For security logs, a silently lost line is a gap in the evidence.

TCP fixes loss on the wire, but no standard ever defined syslog over it. RFC 6587 only records how it is done in practice (the fold below). It describes two ways senders mark where one message ends, and warns that one of them, ending each message with a trailer character such as a line feed, breaks when that character appears unescaped inside a message. Its note from the Internet Engineering Steering Group (IESG) recommends syslog over Transport Layer Security (TLS) instead, because plain TCP can't offer strong security ([RFC 6587 §1 and IESG Note](https://www.rfc-editor.org/rfc/rfc6587.html#section-1)).

<details class="deeper"><summary>Going deeper: syslog's two standards documents</summary>

RFC 5426 was written by Anton Okmianski and published in March 2009. RFC 6587, by Rainer Gerhards and Chris Lonvick, followed in April 2012 and is published as Historic: it records how syslog over TCP grew up in practice without a standard.

</details>

**What `siem`'s collector does with each message.** Its configuration, `/etc/rsyslog.d/collector.conf`, is already in place. It looks at each message's program name and syslog facility:

| Message | Where it lands on siem | Written as |
|---|---|---|
| program `firewall` | `/var/log/remote/fw1/firewall.json` | the message only: one JavaScript Object Notation (JSON) object a line |
| program `suricata` | `/var/log/remote/ids/suricata.json` | the message only |
| facility `auth` or `authpriv` | `/var/log/remote/srv1/auth.log` | the traditional syslog format |
| anything else | `/var/log/remote/<host>/messages.log` | the traditional syslog format |

So the device side has two things to get right: tag the firewall's and the IDS's lines with the right program name, and send `srv1`'s logins with the auth facility.

**Loki's labels.** Loki stores each line in a **stream**: all the lines that share one set of labels, in time order. Labels are short `name="value"` pairs, and they are the only thing Loki indexes; the line itself is searched when you ask. So labels answer "which pile", not "what's in it". This lab gives every line two: `job` (which source: `firewall`, `suricata`, `auth`) and `host` (which device sent it).

That design is deliberate: it keeps the store cheap to run, at the price of reading lines when you ask (the fold below tells the reasoning). The effect is that every question about a line's contents is answered by reading the lines in the chosen streams, so a good stream selector is what keeps a query fast.

<details class="deeper"><summary>Going deeper: why Loki indexes only labels</summary>

In a Grafana Labs post from December 2018, written while Loki was still alpha software, Goutham Veeramachaneni wrote that the team wanted logs to be cheap, so that nobody should be asked to log less, and summed up the goal as "Keep it simple. Just support grep!" They also wanted logs to carry the same labels as the team's Prometheus metrics, so that one could jump from an alert to the matching logs; Promtail was built to use Prometheus's relabeling rules for that reason ([Grafana Labs blog, 13 December 2018](https://grafana.com/blog/2018/12/12/loki-prometheus-inspired-open-source-logging-for-cloud-natives/)).

The post says the data sits in an object store, so it should be cheap to run, but you can only grep through it.

</details>

## Part 1 — The firewall's view

`fw1`'s rules let only Secure Shell (SSH) and the website through from the internet to `srv1`, and drop everything else. Run **Test your defense: scan and SSH guesses from mallory** from **Tests** now and look at `fw1`: nothing in any log says what it dropped. A firewall that drops silently protects you, but it also hides the knock on the door. The firewall is often the first device to see an attacker, during the scan, before any login.

**How a Linux firewall logs.** An nftables rule can carry a `log` statement as well as its verdict. With `log group 1`, the kernel doesn't write the packet anywhere itself: it hands a copy to **NFLOG** (netfilter log) group 1, a numbered channel that a program in user space reads. That program here is **ulogd**, netfilter's logging daemon. ulogd works as a **stack** of plugins, each passing fields to the next:

| Plugin | What it does |
|---|---|
| `NFLOG` | reads packets from NFLOG group 1, with the rule's prefix and the interfaces |
| `BASE` | decodes the Internet Protocol (IP) and TCP headers into fields (`ip.ttl`, `dest_port`, `tcp.syn` ...) |
| `IFINDEX` | turns interface numbers into names (`oob.in: "br-out"`) |
| `IP2STR` | writes addresses as text (`src_ip: "203.0.113.66"`) |
| `JSON` | writes all the fields of one packet as one JSON line |

```show
title: A dropped probe and an allowed SSH connection, as they cross fw1
text: "Run the defense test with mallory's scan and SSH guesses: dropped probes to closed ports, then SYNs to port 22 that fw1 lets through."
live:
  link: fw1:eth1
  filter: tcp and host 203.0.113.66
  match: SYN
  label: SYN
  color: "#e8590c"
tables:
  "fw1: forward chain":
    columns: [rule, action]
    rows:
      - [established, accept]
      - ["new SSH to srv1", accept]
      - ["web to srv1", accept]
      - ["anything else from br-out", drop]
simulate:
  - caption: "mallory's scan sends a TCP synchronize (SYN) packet to port 3389 on srv1. No rule allows that port, so the last rule drops it at fw1."
    send: [{path: [mallory, fw1, srv1], label: "SYN :3389", color: "#e8590c", drop: "no rule: drop"}]
  - caption: "A dropped packet gets no answer at all, so the scanner waits out its timeout on every closed port before it tries the next."
  - caption: "Then the guesses start: a SYN to port 22. The SSH rule accepts it, and srv1 answers."
    send:
      - {path: [mallory, fw1, srv1], label: "SYN :22", color: "#e8590c"}
      - {path: [srv1, fw1, mallory], label: SYN-ACK, color: "#2b8a3e", at: 1.6}
  - caption: "Every guess is a new connection, and fw1 lets each one in. So far it writes down nothing about either kind of packet: Task 1 adds the log statements."
    ports: {fw1:eth1: {text: no log yet, tone: warn}}
```

**Task 1.** On `fw1`, log what the firewall drops from the internet with the prefix `DROP-IN `, and new SSH connections it lets in with `SSH-NEW `, both to NFLOG group 1. Start ulogd with a JSON stack, and send its file to `siem` with rsyslog under the program name `firewall`:

```bash on:fw1
nft -f - <<'NFT'
flush ruleset
table inet filter {
  chain forward {
    type filter hook forward priority 0; policy drop;
    ct state established,related accept
    iifname "br-out" oifname "eth2" ip daddr 192.168.20.10 tcp dport 22 ct state new log group 1 prefix "SSH-NEW " accept
    iifname "br-out" oifname "eth2" ip daddr 192.168.20.10 tcp dport 80 accept
    iifname "br-soc" oifname "eth2" accept
    iifname "eth2" oifname "br-soc" ip daddr 192.168.40.10 tcp dport 514 accept
    iifname "br-out" log group 1 prefix "DROP-IN " drop
  }
}
NFT
cat > /etc/ulogd.conf <<'CONF'
[global]
logfile="/var/log/ulogd/ulogd.log"
loglevel=3
plugin="/usr/lib/ulogd/ulogd_inppkt_NFLOG.so"
plugin="/usr/lib/ulogd/ulogd_raw2packet_BASE.so"
plugin="/usr/lib/ulogd/ulogd_filter_IFINDEX.so"
plugin="/usr/lib/ulogd/ulogd_filter_IP2STR.so"
plugin="/usr/lib/ulogd/ulogd_output_JSON.so"
stack=log1:NFLOG,base1:BASE,ifi1:IFINDEX,ip2str1:IP2STR,json1:JSON
[log1]
group=1
[json1]
file="/var/log/ulogd/firewall.json"
sync=1
CONF
pkill -x ulogd; for i in $(seq 50); do pgrep -x ulogd >/dev/null || break; sleep 0.2; done; ulogd -d
cat > /etc/rsyslog.d/forward.conf <<'CONF'
module(load="imfile" statefile.directory="/var/spool/rsyslog")
input(type="imfile" File="/var/log/ulogd/firewall.json" Tag="firewall" Facility="local6" Severity="info"
      ruleset="to-siem")
ruleset(name="to-siem") {
  action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
         queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
}
CONF
pkill -x rsyslogd; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid; rsyslogd
```

The `for` loop waits, for up to 10 seconds, until the old `ulogd` has exited, so the new one does not start while the old one still holds its port or socket.

What changed in the rules, and what each new part means:

- `ct state new log group 1 prefix "SSH-NEW " accept`: on the first packet of a new SSH connection only (`ct state new`, connection tracking), hand a copy to group 1 with the prefix, then accept. Later packets of the connection match `established` above and aren't logged.
- `iifname "br-out" log group 1 prefix "DROP-IN " drop`: everything from the internet that no rule above allowed is logged, then dropped. The prefix is how you tell the two kinds apart later.
- In `ulogd.conf`, `stack=` lists the plugins in order, each with an instance name (`log1`, `json1`) whose settings follow in its own `[section]`. `sync=1` writes each line at once instead of buffering.
- `ulogd -d` starts it in the background.
- In `forward.conf`, `imfile` reads new lines from a file and remembers how far it got in `statefile.directory`. `Tag="firewall"` sets the program name the collector routes on. `omfwd` forwards over TCP with the queue described above.

Run **Test your defense: scan and SSH guesses from mallory** again, then look at the newest drop on `fw1` (`grep DROP-IN /var/log/ulogd/firewall.json | tail -n 1`). A dropped probe from the scan looks like this (shortened: `...` stands for fields left out):

```text
{"timestamp": "2026-12-17T23:23:38.673427-0600", "dvc": "Netfilter", "raw.pktlen": 60, ..., "oob.prefix": "DROP-IN ",
 ..., "ip.protocol": 6, ..., "ip.ttl": 63, ..., "src_port": 47010, "dest_port": 3389, ..., "tcp.ack": 0, ...,
 "tcp.syn": 1, ..., "oob.in": "br-out", "oob.out": "eth2", "src_ip": "203.0.113.66", "dest_ip": "192.168.20.10"}
```

Read it field by field: `timestamp` is `fw1`'s local time with its offset from UTC (`-0600`, Chicago in December); `oob.prefix` is the rule's prefix; `oob.in` and `oob.out` are the interfaces it came in on and would have left by; `src_ip`, `dest_ip`, `src_port` and `dest_port` are the addresses and ports; `tcp.syn: 1` with `tcp.ack: 0` is the first packet of a connection attempt. On `siem`, the same line is now in `/var/log/remote/fw1/firewall.json`.

**What happened.** The kernel matched the packet against the forward chain, found no accept for that port, and reached the last rule. Its `log` statement copied the packet's headers to group 1; then `drop` threw it away. ulogd decoded the copy into fields and wrote one line; rsyslog saw the new line within moments and sent it to `siem`, where the collector filed it by host and program.

The attacker saw nothing at all: a dropped packet gets no answer, which is why `nc` waited its full second on each closed port. Notice what the firewall did not record: anything inside the allowed SSH connections. To it, the right password and a wrong one look the same.

```quiz
question: "mallory makes 10 SSH connections to srv1. How many SSH-NEW lines does fw1 write, and why not more?"
choices:
  - text: "10: one for the first packet of each new connection"
    correct: true
    why: "ct state new matches only a connection's first packet. Everything after it matches ct state established and is accepted by the rule above, without logging."
  - text: "One per packet of every connection, hundreds"
    why: "That's what a log statement without ct state new on an accept rule would do; this rule logs only new connections."
  - text: "None: accepted packets are never logged"
    why: "Any rule can carry a log statement, whatever its verdict. Here the accept rule for SSH has one."
```

## Part 2 — The IDS and the server

The firewall saw who knocked and which doors were open. Two other witnesses know more: the IDS, which sees the traffic that got through, and `srv1`, which knows whether a login worked.

**The IDS's alerts.** Suricata on `ids` already runs with the site's rule `sid:1000101`, five new SSH connections from one address within 60 seconds, and writes each alert as one JSON line in `/var/log/suricata/eve.json` (the format is from `security-detection-mirroring`). It has no address on its sensor port, so its alerts leave through `eth2`, its address on the SOC LAN.

**The server's logins.** On `srv1`, sshd hands every login attempt to the system log with the **facility** `auth` or `authpriv` (syslog's word for "which part of the system"), and rsyslog writes them to `/var/log/auth.log`. An rsyslog rule that starts with a **selector**, `auth,authpriv.*`, picks those facilities at every severity. The forward uses `template="RSYSLOG_TraditionalForwardFormat"`, the classic syslog layout, which you'll read closely in the next lab.

```show
title: mallory's SSH connections, on the copy the IDS hears
text: "Run the defense test with mallory's scan and SSH guesses. Each guess is a new SSH connection; the IDS sees every one on its sensor port."
live:
  link: ids:eth1
  filter: SSH
  match: SYN
  label: new SSH
  color: "#e8590c"
tables:
  "where each record is written":
    columns: [host, file, what]
    rows: []
simulate:
  - caption: "mallory opens a new SSH connection to srv1, and fw1 lets it through."
    send: [{path: [mallory, fw1, srv1], label: "SYN :22", color: "#e8590c"}]
  - caption: "The IDS gets a copy of the traffic on its sensor port. It has no address there: it only listens."
    send: [{from: fw1, to: ids, label: copy, color: "#868e96"}]
  - caption: "The fifth new SSH connection from one address within 60 seconds matches the site's rule sid:1000101, and Suricata writes an alert as one JSON line."
    ports: {ids:eth1: {text: alert 1000101, tone: bad}}
    tables: {"where each record is written": {set: [[ids, /var/log/suricata/eve.json, the alert]]}}
  - caption: "On srv1, sshd hands each login attempt to the system log with the facility auth or authpriv, and rsyslog writes it to /var/log/auth.log: Failed password, then Accepted password."
    tables: {"where each record is written": {set: [[srv1, /var/log/auth.log, each login attempt]]}}
  - caption: "Both records stay on the host that wrote them. Nothing reaches siem until Task 2 forwards them."
```

**Task 2.** Send the IDS's `eve.json` to `siem` under the program name `suricata`, and `srv1`'s auth and authpriv messages to `siem` in the traditional format:

```bash on:ids
cat > /etc/rsyslog.d/forward.conf <<'CONF'
module(load="imfile" statefile.directory="/var/spool/rsyslog")
input(type="imfile" File="/var/log/suricata/eve.json" Tag="suricata" Facility="local5" Severity="warning"
      ruleset="to-siem")
ruleset(name="to-siem") {
  action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
         queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
}
CONF
pkill -x rsyslogd; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid; rsyslogd
```

```bash on:srv1
cat > /etc/rsyslog.d/60-siem.conf <<'CONF'
auth,authpriv.*  action(type="omfwd" target="192.168.40.10" port="514" protocol="tcp"
                        template="RSYSLOG_TraditionalForwardFormat"
                        queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1")
CONF
systemctl restart rsyslog
```

`srv1` runs Debian with systemd, so rsyslog is a service you restart; `ids` runs Alpine without it, so rsyslogd is started by hand.

Run **Test your defense: scan and SSH guesses from mallory**, then **siem: newest lines per source**. On `siem`, the end of `/var/log/remote/srv1/auth.log` reads:

```text
Dec 17 23:24:15 srv1 sshd-session[592]: Failed password for deploy from 203.0.113.66 port 48186 ssh2
Dec 17 23:24:17 srv1 sshd-session[595]: Accepted password for deploy from 203.0.113.66 port 48188 ssh2
```

Read a line from the left: the time on `srv1`'s clock, the host name, the program and its process number in brackets, then sshd's own message: what happened, the account, the address and port it came from, and the protocol (`ssh2`).

**What happened.** On `ids`, rsyslog's `imfile` noticed each new line Suricata wrote and sent it on, tagged `suricata`. On `srv1`, sshd's messages went to the local rsyslog, the selector matched their facility, and the forward sent a copy to `siem` while the local file kept its own.

You now hold what no single device knew. The firewall saw the scan's knock on port 22 and ten SSH connections after it; the IDS saw a burst and alerted; only `srv1` knew that nine guesses failed and the tenth worked. You'll also see `mon1`'s failed logins as account `monitor`, about every 18 seconds: remember them for `soc-triage-queue`.

A note on `srv1`'s SSH settings. OpenSSH 10 has **PerSourcePenalties**: after failed logins it refuses the address for a while (by default 5 seconds of penalty per failure, enforced once 15 seconds have built up). This site set `PerSourcePenalties authfail:1` in `/etc/ssh/sshd_config.d/20-site.conf`, so `mallory`'s guesses, each more than a second after the last, never build up a refusal. Real attackers pace themselves the same way to stay under such limits, which is why a SOC watches the log and doesn't rely on the penalty alone.

```quiz
question: "The IDS alerts on mallory's SSH burst. Why can't it tell you whether mallory got in?"
choices:
  - text: "The SSH session is encrypted, and only srv1 knows the result of a login"
    correct: true
    why: "Suricata sees the connection and its handshake, but the password and the server's answer are inside the encryption. sshd's Accepted password line is the evidence."
  - text: "The IDS only sees traffic the firewall dropped"
    why: "It's the other way round: the IDS hears a copy of the DMZ link, so it sees only what the firewall let through."
  - text: "Suricata can't decode SSH at all"
    why: "Suricata recognizes SSH and its handshake; it just can't read inside the encrypted part."
```

## Part 3 — Into Loki

Three sources now land as three files on `siem`. You could search them with `grep`, but you'd need to know each file's name and format, and you couldn't ask "everything about this address, in time order" across them. That is what Loki is for.

**Alloy's configuration** is a set of **components**, each a small block that does one job. A component has a type and a name you choose, such as `loki.source.file "auth"`; its settings go between the braces; and what it makes, such as a place to send lines (its `receiver`), is passed to the next one by name. Chained together, they form the pipeline. Two types are enough here:

- `loki.source.file`: reads files. Each entry in `targets` is one file: the special label `__path__` is the file to read, and the other labels (`job`, `host`) go with every line. `__path__` itself isn't stored: Alloy keeps the file's name as the label `filename` instead. The `file_match` block makes it look for the file again every 10 seconds, so a file that doesn't exist yet is read as soon as it appears.
- `loki.write`: pushes what it receives to Loki, here Loki's push address on `siem` itself.

One `loki.source.file` per source keeps each source's settings apart; the next lab gives each one steps of its own. Each also remembers how far it has read its file, in a **positions** file under Alloy's storage directory (`--storage.path`), so a restart doesn't send lines twice.

Alloy took over from **Promtail**, Loki's first shipping agent, which many older guides still show: Promtail reached its end of life on 2 March 2026, and Grafana Labs puts all new work into Alloy. `alloy convert --source-format=promtail` turns an old Promtail file into an Alloy one.

```show
title: Syslog arriving at the collector
text: "Lines from fw1, ids and srv1 travel to siem over TCP 514. Run the defense test with mallory's scan and SSH guesses to see a burst."
live:
  link: siem:eth1
  filter: Syslog TCP
  label: syslog
  color: "#1c7ed6"
```

```show
title: "Asking Loki for the auth job's newest lines"
text: "Step through Task 3's logcli query: what the answer says about itself, then the lines."
simplifies: "The output of this lab's measured run, cut where … stands: the rest of the query URL, the folder of the file name and the end of each log line."
scene: {type: terminal, host: "root@siem", prompt: "#", from: "soc-triage-collect, Task 3 on siem (logcli; the labels as Loki 3.7 prints them)"}
simulate:
  - caption: "logcli first prints the address it asked: Loki's query_range API, newest first (direction=BACKWARD), at most 2 lines."
    run:
      cmd: "logcli --addr=http://127.0.0.1:3100 query --since=10m --limit=2 '{job=\"auth\"}'"
      out: "2026/12/18 05:24:30 http://127.0.0.1:3100/loki/api/v1/query_range?direction=BACKWARD&…"
      hl: {direction=BACKWARD: info}
  - caption: "Then the common labels, shared by every line in the answer: job and host from the target, filename, which Alloy adds by itself, and service_name, which Loki adds."
    run:
      out: '… Common labels: {filename="…/auth.log", host="srv1", job="auth", service_name="auth"}'
      hl: {'job="auth"': ok, 'filename="…/auth.log"': info, 'service_name="auth"': info}
  - caption: "Then one line per log line: the time Loki stored (05:24:17Z, when Alloy read it), the labels that differ ({}: none), and the line as srv1 wrote it, on its Chicago clock."
    run:
      out: |
        2026-12-18T05:24:17Z {} Dec 17 23:24:17 srv1 sshd-session[631]: Received disconnect …
        2026-12-18T05:24:17Z {} Dec 17 23:24:17 srv1 sshd-session[631]: Disconnected from user deploy …
      hl: {"2026-12-18T05:24:17Z": warn, "Dec 17 23:24:17": warn}
```

**Task 3.** On `siem`, have Alloy ship the three files to Loki, with `job` and `host` labels:

```bash on:siem
mkdir -p /etc/alloy /var/lib/alloy
cat > /etc/alloy/config.alloy <<'ALLOY'
// Alloy on siem: tail the three files the collector writes and push every line to Loki.
// One loki.source.file per source. In each target, __path__ is the file to read (it isn't stored);
// job and host become the labels of the line's stream. file_match checks for the file every 10 s, so a
// file the collector hasn't written yet is read as soon as it appears.
loki.source.file "firewall" {
  targets    = [{__path__ = "/var/log/remote/fw1/firewall.json", job = "firewall", host = "fw1"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.write.siem.receiver]
}

loki.source.file "suricata" {
  targets    = [{__path__ = "/var/log/remote/ids/suricata.json", job = "suricata", host = "ids"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.write.siem.receiver]
}

loki.source.file "auth" {
  targets    = [{__path__ = "/var/log/remote/srv1/auth.log", job = "auth", host = "srv1"}]
  file_match {
    enabled = true
  }
  forward_to = [loki.write.siem.receiver]
}

// Where to push: Loki's push address on siem itself
loki.write "siem" {
  endpoint {
    url = "http://127.0.0.1:3100/loki/api/v1/push"
  }
}
ALLOY
pkill -x alloy; for i in $(seq 50); do pgrep -x alloy >/dev/null || break; sleep 0.2; done
nohup alloy run --server.http.listen-addr=127.0.0.1:12345 --storage.path=/var/lib/alloy --disable-reporting \
  /etc/alloy/config.alloy >/var/log/alloy.log 2>&1 &
```

| Part of the command | Meaning |
|---|---|
| `alloy run` | run Alloy in the foreground with this configuration file (`nohup ... &` keeps it running in the background) |
| `--server.http.listen-addr=127.0.0.1:12345` | Alloy's own small web server, for its status page and its metrics, on `siem` itself only |
| `--storage.path=/var/lib/alloy` | where components keep their state, such as the positions files |
| `--disable-reporting` | send no usage reports to Grafana Labs: nothing in this lab leaves it |

Ask Loki for the newest two lines from the `auth` job with `logcli`, Loki's command line client:

```bash on:siem
logcli --addr=http://127.0.0.1:3100 query --since=10m --limit=2 '{job="auth"}'
```

| Argument | Meaning |
|---|---|
| `--addr=http://127.0.0.1:3100` | the Loki to ask (on `siem` itself) |
| `query` | a log query: return lines, newest first |
| `--since=10m` | look back 10 minutes |
| `--limit=2` | at most two lines |
| `'{job="auth"}'` | the stream selector: lines whose `job` label is `auth` |

The answer starts with two lines about the query: the address `logcli` asked, and the **common labels**, the ones every line in the answer shares. Then one line per log line: the time Loki stored, the labels that differ between the lines (none here, `{}`), and the line:

```text
2026/12/18 05:24:30 http://127.0.0.1:3100/loki/api/v1/query_range?direction=BACKWARD&end=...&limit=2&query=...
2026/12/18 05:24:30 Common labels: {filename="/var/log/remote/srv1/auth.log", host="srv1", job="auth", service_name="auth"}
2026-12-18T05:24:17Z {} Dec 17 23:24:17 srv1 sshd-session[631]: Received disconnect from 203.0.113.66 port 48188:11: disconnected by user
2026-12-18T05:24:17Z {} Dec 17 23:24:17 srv1 sshd-session[631]: Disconnected from user deploy 203.0.113.66 port 48188
```

`filename` is a label Alloy adds by itself: the file the line came from. `service_name` is one Loki 3 adds to every stream that has none: it copies the first label it finds from a list that includes `job`, so here it repeats the job.

**In the browser.** [Open Grafana](web:siem:3000) (user `admin`, password `pyite-lab`, a lab-only test credential), choose **Explore**, pick the **Loki** data source and type `{host="fw1"}`. The **siem: what Loki holds, per job** test counts the lines in each job.

**What happened.** Each `loki.source.file` found its file, read it from the start, and passed every line to `loki.write`, which pushed it to Loki with the target's labels. Loki made one stream per label set: three here.

Look at the first column of the answer above: it says `05:24:17Z`, the moment Alloy read the line, while the line itself says `23:24:17` on `srv1`'s Chicago clock. Here they agree because the line was read at once. A line read late, after a backlog, would be stored at the wrong time. That is the next lab.

```quiz
question: "Alloy is stopped for an hour, then started. What does Loki get, and what is wrong with it?"
choices:
  - text: "Every line from that hour, all stored at about the moment Alloy started"
    correct: true
    why: "The positions file lets Alloy catch up without losing lines, but with no timestamp stage each line is stored at the time it was read, so an hour of events lands as one burst."
  - text: "Nothing from that hour: Alloy only reads lines written while it runs"
    why: "Alloy reads on from the offset in its positions file, so the lines aren't lost."
  - text: "The lines, each at its correct time, because rsyslog kept them"
    why: "rsyslog kept the lines, but the time Loki stores comes from Alloy, which uses the read time unless told to read the line's own."
```

## Summary

- A log line travels four hops in this lab: the program that writes it, the device's rsyslog, the collector on the SIEM server, and Grafana Alloy, which pushes it into Loki.
- You made the firewall log what it drops and which new SSH connections it lets in, each with its own prefix, through ulogd and as JSON.
- You sent the IDS's alerts and the web server's logins to the same collector, tagged so that each lands in its own file.
- TCP resends lost packets, but only an rsyslog action queue keeps messages while the collector is down.
- Loki indexes labels and nothing else. A label says which pile a line is in, and the text is searched when you ask.
- Each source knows something the others don't: the firewall saw the connections, the IDS saw the burst, and only the server knew that a guess worked.
- Without further instructions, Alloy stores a line at the moment it read it, which can be later than the moment it was written.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Collector | The server that receives every device's log lines and files them | Concepts for this lab |
| Action queue | rsyslog's store of messages waiting for a destination that is down | Concepts for this lab |
| Grafana Alloy | Grafana Labs' collector: here it reads files and pushes each line to Loki | Concepts for this lab |
| Component | One block of an Alloy configuration that does one job, such as reading a file or pushing to Loki | Part 3 |
| Stream | All the lines that share one set of labels, in time order | Concepts for this lab |
| Label | A short name and value that Loki indexes, such as the job or the host | Concepts for this lab |
| NFLOG | A numbered kernel channel that hands copies of packets to a program | Part 1 |
| ulogd | Netfilter's logging daemon, built from a stack of plugins | Part 1 |
| Facility | Syslog's word for which part of the system a message comes from | Part 2 |
| Selector | The start of an rsyslog rule: which facilities and severities it picks | Part 2 |
| Common labels | The labels every line in a query's answer shares | Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check soc-triage-collect
```

Each check runs **Test your defense: scan and SSH guesses from mallory** first, so it takes about a minute.

## Security lens

- **What an attacker could do:** the log path is a target. An attacker on `srv1` with root can stop rsyslog, or fill the disk, and the SIEM goes quiet exactly when it matters. Silence from a source is itself a signal.
- **How you'd notice:** count lines per source and alert when one stops: `logcli --addr=http://127.0.0.1:3100 instant-query 'sum by (job) (count_over_time({job=~".+"}[10m]))'` shows each job's last 10 minutes.
- **Spoofed lines:** syslog over plain TCP has no sender authentication; anything on the SOC LAN can connect to port 514 and send lines that claim to come from `srv1`. fw1 lets only `srv1` reach port 514 from the DMZ, which helps; Transport Layer Security (TLS) with client certificates (RFC 5425) closes it.
- **How you'd stop it:** keep logs off the device as soon as they're written (done here), protect the collector's network and disk, and treat a quiet source as an incident until it is explained.

## Further consideration

1. You mirror the DMZ link to the IDS. Where else could the sensor sit, and what would it see or miss there: on the outside of `fw1`, or on the SOC LAN?
2. The collector writes files and Alloy reads them. What do you gain and lose compared with Alloy on each device pushing straight to Loki?

## Reference

- [nftables wiki, Logging traffic](https://wiki.nftables.org/wiki-nftables/index.php/Logging_traffic): the `log` statement, `prefix` and `group` for NFLOG (Part 1).
- [netfilter, ulogd](https://www.netfilter.org/projects/ulogd/): the userspace logging daemon and its plugin stacks (Part 1).
- [rsyslog, imfile](https://www.rsyslog.com/doc/configuration/modules/imfile.html): reading a text file, `Tag`, `Facility`, the state file (Parts 1 and 2).
- [rsyslog, omfwd](https://www.rsyslog.com/doc/configuration/modules/omfwd.html): forwarding over TCP, templates, and action queues (Parts 1 and 2).
- [RFC 6587 §3.3](https://www.rfc-editor.org/rfc/rfc6587.html#section-3.3): syslog over TCP, no standard port, TCP 514 assigned to the shell protocol (Concepts). [RFC 6587 §1, §3.4 and the IESG Note](https://www.rfc-editor.org/rfc/rfc6587.html#section-1), R. Gerhards and C. Lonvick, April 2012, Historic: legacy practice recorded, octet-counting and non-transparent framing, the unescaped trailer problem, TLS recommended (Concepts, and its going-deeper fold).
- [RFC 5426 §4](https://www.rfc-editor.org/rfc/rfc5426.html#section-4), A. Okmianski, March 2009: lost datagrams, no congestion control, no sequenced delivery (Concepts); the author and date (Concepts, going deeper).
- [NIST SP 800-61 Rev. 3](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf), §3.2, Table 3, DE.AE-03: transfer log data to a relatively small number of log servers and correlate there (Introduction).
- [CISA, Best practices for event logging and threat detection](https://www.cisa.gov/resources-tools/resources/best-practices-event-logging-and-threat-detection), 21 August 2024: developed by the Australian Signals Directorate's Australian Cyber Security Centre with CISA and international partners; a baseline for event logging best practices to mitigate cyber threats (Introduction).
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): 203.0.113.0/24 reserved for documentation (Scenario).
- [Suricata 8.0.8, EVE JSON format](https://docs.suricata.io/en/suricata-8.0.8/output/eve/eve-json-format.html#event-type-alert) and [thresholding](https://docs.suricata.io/en/suricata-8.0.8/rules/thresholding.html): the alert record, and `threshold: type both, track by_src` (Part 2).
- [sshd_config(5), PerSourcePenalties](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html): the per-address penalty, `authfail` 5 s and `min` 15 s by default (Part 2).
- [Grafana Alloy, Components](https://grafana.com/docs/alloy/latest/get-started/components/): components, their names and labels, arguments and exports, and `forward_to` linking them into a pipeline (Part 3).
- [Grafana Alloy, loki.source.file](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.file/): `targets` with an absolute `__path__`, the `file_match` block (a new look every 10 s by default), the `filename` label, labels starting with `__` dropped, positions under `--storage.path` (Part 3).
- [Grafana Alloy, alloy run](https://grafana.com/docs/alloy/latest/reference/cli/run/): `--server.http.listen-addr` (127.0.0.1:12345 by default), `--storage.path`, `--disable-reporting` (Part 3).
- [Grafana Loki, Promtail](https://grafana.com/docs/loki/latest/send-data/promtail/) and [Grafana Alloy, Migrate from Promtail](https://grafana.com/docs/alloy/latest/set-up/migrate/from-promtail/): Promtail's end of life on 2 March 2026, future work in Alloy, `alloy convert --source-format=promtail` (Part 3).
- [Grafana Loki, Upgrade to 3.0](https://grafana.com/docs/loki/latest/setup/upgrade/): the `service_name` label Loki 3 assigns, from a list of labels, or `unknown_service` (Part 3).
- [Grafana Loki 2.9, Labels](https://grafana.com/docs/loki/v2.9.x/get-started/labels/): labels, streams and the index (Concepts).
- Goutham Veeramachaneni, ["Loki: Prometheus-inspired, open source logging for cloud natives"](https://grafana.com/blog/2018/12/12/loki-prometheus-inspired-open-source-logging-for-cloud-natives/), Grafana Labs blog, 13 December 2018: cheap logs, "just support grep", shared metadata with Prometheus, Promtail using Prometheus's relabeling configuration, the querier grepping the matching chunks (Concepts, going deeper).
- [Grafana Loki 2.9, LogCLI](https://grafana.com/docs/loki/v2.9.x/query/logcli/): `logcli query` and its options (Part 3).
- [Grafana 11.0, Explore](https://grafana.com/docs/grafana/v11.0/explore/): querying a data source in the browser (Part 3).
- [RFC 5425](https://www.rfc-editor.org/rfc/rfc5425.html): syslog over TLS (Security lens).
