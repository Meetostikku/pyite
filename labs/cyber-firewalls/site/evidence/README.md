# Evidence: deny logs, an inline IPS and the checklist

## Introduction

**What the problem is.** A firewall that enforces its plan is only half of what an assessor asks
for. The other half is proof: a record of every denied attempt, kept where an attacker who breaks
into the firewall can't erase it, and for each requirement of the plan a verdict with its evidence.
Without the record, nobody would know that someone tried what the plan forbids.

**Where it came from.** `firewall-primer` tells how firewalls began. The firewall's records travel
by syslog. The User Datagram Protocol (UDP) is how syslog has long been carried. The Internet Hall of Fame credits Eric Allman, the author of sendmail, with creating syslog ([Internet Hall of Fame](https://www.internethalloffame.org/inductees/eric-allman/)). It began on Berkeley Unix, and the Internet Engineering Task Force (IETF) only described its observed behavior in 2001, in a Request for Comments (RFC), with UDP as its transport ([RFC 3164, abstract and §2](https://www.rfc-editor.org/rfc/rfc3164.html#section-2)). ulogd was written almost entirely by Harald Welte and has been around since 2000 ([ulogd project](https://www.netfilter.org/projects/ulogd/)).

**Where this lab fits.** This is the last lab of the `site` series. All three firewalls enforce the
plan since `firewall-site-internal`; this lab logs every deny to `log1`, puts an intrusion
prevention system (IPS) in front of the demilitarized zone (DMZ) as `firewall-inspection-ips` did,
and fills in the checklist. `firewall-site-assess` then assesses a site like this one.

## Before you start

- `firewall-site-internal`: the previous lab of this series. All three firewalls now enforce the plan.
- `firewall-inspection-ips`: Suricata inline behind nftables, and failing open or closed.
- `compliance-reading-stigs`: the Security Technical Implementation Guide (STIG) checklist's fields, statuses and severities.

## Scenario

The site matches its plan. An assessor will ask two more things: show me that you would *know* if someone tried what the plan forbids, and show me each requirement met, with its evidence. Three lines of the plan are still unbuilt:

- every denied packet is logged with time, source, destination and action, and sent to `log1` over the Transmission Control Protocol (TCP);
- traffic from the Internet to the demilitarized zone (DMZ) passes an intrusion prevention system (IPS) that fails closed;
- `/root/plan/checklist.txt` on `admin1` has a verdict and evidence for each of its 16 requirements.

`log1` already runs rsyslog, listening on port 514 over TCP (written to `/var/log/fw/tcp.log`) and over the User Datagram Protocol (UDP) (`/var/log/fw/udp.log`).

> **What's real here.** The firewalls log with the kernel's own logging (`log group`), ulogd 2.0.9 and rsyslog 8.2610; `log1` is a real syslog server. Suricata 8.0.8 is the real IPS, with one rule written for the lab, since the lab has no Internet to download a rule set from.

## Concepts for this lab

### What the log requirements ask

The Firewall Security Requirements Guide (SRG) splits "log the denies" into pieces, each its own requirement:

| Vul ID | Asks for |
|---|---|
| V-206713 | a log record "when traffic is denied, restricted, or discarded" |
| V-206678, V-206679, V-206681 | in each record: what happened, when (date and time), and the source |
| V-206699 | sent to a central audit server |
| V-206685 | "use TCP when sending log records to the central audit server" |

TCP because a UDP syslog message that is lost is lost silently; TCP retransmits, and rsyslog queues messages while the server is away. The plan adds the destination, and a deadline of 5 s.

UDP is how syslog has long been carried, and Request for Comments (RFC) 3164, which describes that practice, is frank about the weakness. Nothing in syslog ensures delivery, so messages may be lost to congestion, or intercepted and discarded by an attacker to hide what they did ([RFC 3164 §6.4](https://www.rfc-editor.org/rfc/rfc3164.html#section-6.4)). For status messages that is a nuisance. For evidence it is worse, because the gap leaves no trace: a quiet hour and an hour of lost records look the same on log1.

### From a drop to a line on log1

Four programs pass each record along:

```mermaid
flowchart LR
  K["nftables rule<br/>log group 1"] --> U["ulogd<br/>NFLOG → text"]
  U --> R["rsyslog on the firewall<br/>local1 → TCP"]
  R --> L["rsyslog on log1<br/>/var/log/fw/tcp.log"]
```

The kernel hands each logged packet to a netlink log group, the netfilter log (NFLOG). ulogd reads group 1 and prints it as one line in the classic `SRC=… DST=… PROTO=… SPT=… DPT=…` form, then hands it to syslog with facility `local1`. The firewall's rsyslog forwards `local1` to `log1`. Every line carries the firewall's name and the time it was logged.

Each program does one job, which helps when something breaks. The kernel only hands the packet over. ulogd turns packets into text. rsyslog knows about files, queues and servers.

When a line is missing on log1, walk the chain in order: did the rule's counter rise, did ulogd print the line, did the firewall's rsyslog send it?

### The log checker

`assess logcheck`, on `log1`, sends forbidden connection attempts to three hosts over IPv4 and IPv6, from known source ports. It then reads `/var/log/fw/tcp.log` for 6 s. For each attempt it prints the firewall that logged it, the delay, and the four fields, or `MISSING`. `--from ADDRESS --ports 22,3389` looks instead for lines about another node's attempts, such as an attacker's.

## Part 1 — Log every deny to log1 over TCP

### The idea

The last rule of each `input` and `forward` chain logs what is about to hit the policy. A `limit` keeps a flood of drops from becoming a flood of logs: 20 lines a second, bursts of 40.

```show
title: "One forbidden flow, one log line"
text: "Live: the log link from fw-core to log1, syslog over TCP, while you run the log check. Each dot is one log message."
live:
  link: log1:eth1
  filter: Syslog TCP
  label: "log line"
  color: "#2b8a3e"
simulate:
  - caption: "log1 opens app1's tcp/22. No rule allows it, so the packet reaches fw-core's last forward rule: log group 1."
    send: [{from: log1, to: fw-core, label: "SYN tcp/22", color: "#e8590c", drop: "log, then policy drop"}]
  - caption: "ulogd prints SRC, DST, the ports and the prefix 'DROP forward'; rsyslog sends it to log1 over TCP."
    send: [{from: fw-core, to: log1, label: "fw-core ulogd: DROP forward SRC=10.9.20.10 DST=10.2.10.10", color: "#2b8a3e"}]
  - caption: "log1 writes it to /var/log/fw/tcp.log with the time it arrived and the time fw-core logged it; the checker compares the two."
    ports: {log1:eth1: {text: "within 5 s", tone: ok}}
```

**Predict.** Today, does `log1` receive anything when a forbidden flow is dropped?

```bash on:log1
assess logcheck
```

Every line is `MISSING`.

**Task 1.** On `fw-a`, `fw-b` and `fw-core`, start ulogd and the forwarding, and add the log rules:

```bash on:fw-a
# ulogd reads the firewall's log group 1 and writes each packet as one syslog line (facility local1)
cat > /etc/fw/ulogd.conf <<'U'
[global]
logfile="/var/log/ulogd.log"
loglevel=5
plugin="/usr/lib/ulogd/ulogd_inppkt_NFLOG.so"
plugin="/usr/lib/ulogd/ulogd_raw2packet_BASE.so"
plugin="/usr/lib/ulogd/ulogd_filter_IFINDEX.so"
plugin="/usr/lib/ulogd/ulogd_filter_IP2STR.so"
plugin="/usr/lib/ulogd/ulogd_filter_PRINTPKT.so"
plugin="/usr/lib/ulogd/ulogd_output_SYSLOG.so"
stack=log1:NFLOG,base1:BASE,ifi1:IFINDEX,ip2str1:IP2STR,print1:PRINTPKT,sys1:SYSLOG
[log1]
group=1
[sys1]
facility=LOG_LOCAL1
level=LOG_NOTICE
U
# rsyslog sends those lines to log1 over TCP, and queues them in memory while log1 can't be reached
mkdir -p /etc/rsyslog.d
cat > /etc/rsyslog.d/to-log1.conf <<'R'
local1.* action(type="omfwd" target="10.9.20.10" port="514" protocol="tcp"
                queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1" action.resumeInterval="1")
R
pkill -x rsyslogd; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid; rsyslogd
pgrep -x ulogd >/dev/null || ulogd -d -c /etc/fw/ulogd.conf
# The last rule of input and forward: whatever reaches it is about to be dropped by the policy
cat > /etc/fw/site.d/50-log.nft <<'NFT'
table inet site {
  chain input {
    limit rate 20/second burst 40 packets log prefix "DROP input " group 1
  }
  chain forward {
    limit rate 20/second burst 40 packets log prefix "DROP forward " group 1
  }
}
NFT
nft -f /etc/fw/site.nft
```

The `for` loop waits, for up to 10 seconds, until the old `rsyslogd` has exited, so the new one does not start while the old one still holds its port or socket.

```bash on:fw-b
# ulogd reads the firewall's log group 1 and writes each packet as one syslog line (facility local1)
cat > /etc/fw/ulogd.conf <<'U'
[global]
logfile="/var/log/ulogd.log"
loglevel=5
plugin="/usr/lib/ulogd/ulogd_inppkt_NFLOG.so"
plugin="/usr/lib/ulogd/ulogd_raw2packet_BASE.so"
plugin="/usr/lib/ulogd/ulogd_filter_IFINDEX.so"
plugin="/usr/lib/ulogd/ulogd_filter_IP2STR.so"
plugin="/usr/lib/ulogd/ulogd_filter_PRINTPKT.so"
plugin="/usr/lib/ulogd/ulogd_output_SYSLOG.so"
stack=log1:NFLOG,base1:BASE,ifi1:IFINDEX,ip2str1:IP2STR,print1:PRINTPKT,sys1:SYSLOG
[log1]
group=1
[sys1]
facility=LOG_LOCAL1
level=LOG_NOTICE
U
# rsyslog sends those lines to log1 over TCP, and queues them in memory while log1 can't be reached
mkdir -p /etc/rsyslog.d
cat > /etc/rsyslog.d/to-log1.conf <<'R'
local1.* action(type="omfwd" target="10.9.20.10" port="514" protocol="tcp"
                queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1" action.resumeInterval="1")
R
pkill -x rsyslogd; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid; rsyslogd
pgrep -x ulogd >/dev/null || ulogd -d -c /etc/fw/ulogd.conf
# The last rule of input and forward: whatever reaches it is about to be dropped by the policy
cat > /etc/fw/site.d/50-log.nft <<'NFT'
table inet site {
  chain input {
    limit rate 20/second burst 40 packets log prefix "DROP input " group 1
  }
  chain forward {
    limit rate 20/second burst 40 packets log prefix "DROP forward " group 1
  }
}
NFT
nft -f /etc/fw/site.nft
```

```bash on:fw-core
# ulogd reads the firewall's log group 1 and writes each packet as one syslog line (facility local1)
cat > /etc/fw/ulogd.conf <<'U'
[global]
logfile="/var/log/ulogd.log"
loglevel=5
plugin="/usr/lib/ulogd/ulogd_inppkt_NFLOG.so"
plugin="/usr/lib/ulogd/ulogd_raw2packet_BASE.so"
plugin="/usr/lib/ulogd/ulogd_filter_IFINDEX.so"
plugin="/usr/lib/ulogd/ulogd_filter_IP2STR.so"
plugin="/usr/lib/ulogd/ulogd_filter_PRINTPKT.so"
plugin="/usr/lib/ulogd/ulogd_output_SYSLOG.so"
stack=log1:NFLOG,base1:BASE,ifi1:IFINDEX,ip2str1:IP2STR,print1:PRINTPKT,sys1:SYSLOG
[log1]
group=1
[sys1]
facility=LOG_LOCAL1
level=LOG_NOTICE
U
# rsyslog sends those lines to log1 over TCP, and queues them in memory while log1 can't be reached
mkdir -p /etc/rsyslog.d
cat > /etc/rsyslog.d/to-log1.conf <<'R'
local1.* action(type="omfwd" target="10.9.20.10" port="514" protocol="tcp"
                queue.type="LinkedList" queue.size="10000" action.resumeRetryCount="-1" action.resumeInterval="1")
R
pkill -x rsyslogd; for i in $(seq 50); do pgrep -x rsyslogd >/dev/null || break; sleep 0.2; done; rm -f /var/run/rsyslogd.pid; rsyslogd
pgrep -x ulogd >/dev/null || ulogd -d -c /etc/fw/ulogd.conf
cat > /etc/fw/core.d/50-log.nft <<'NFT'
table inet core {
  chain input {
    limit rate 20/second burst 40 packets log prefix "DROP input " group 1
  }
  chain forward {
    limit rate 20/second burst 40 packets log prefix "DROP forward " group 1
  }
}
NFT
nft -f /etc/fw/core.nft
```

| Piece | Meaning |
|---|---|
| `stack=log1:NFLOG,base1:BASE,…,sys1:SYSLOG` | ulogd's pipeline: read NFLOG, decode the headers, name the interfaces, print addresses as text, format the line, hand it to syslog |
| `group=1` | the NFLOG group the rules send to |
| `facility=LOG_LOCAL1` | marks the lines so rsyslog can pick them out |
| `local1.* action(type="omfwd" … protocol="tcp")` | forward every `local1` line to `log1`, port 514, over TCP |
| `queue.type="LinkedList"`, `action.resumeRetryCount="-1"` | keep lines in memory while `log1` is unreachable, and retry forever |
| `action.resumeInterval="1"` | after a failed connection, try `log1` again 1 s later. The default is 30 s, and the wait grows after every 10 failed tries, so one refused connection right after a restart would hold back the deny lines for half a minute |
| `limit rate 20/second burst 40 packets` | at most 20 log lines a second, after a burst of 40 |
| `log prefix "DROP forward " group 1` | send the packet to NFLOG group 1, with the prefix as the action |

Run **Log check on log1** in **Tests**, then **Test your defense: forbidden probes from the Internet** and the check that reads them.

### What happened

```text
probe                                  sent by  logged by  delay  time / source / destination / action
app1 10.2.10.10 tcp/22                 log1     fw-core    0.8 s  2026-12-18T06:09:50+00:00 10.9.20.10 10.2.10.10 DROP
```

Each forbidden flow from `log1` is logged by `fw-core`, in well under a second here. The attacker's probes from the Internet are logged by whichever edge firewall holds the addresses. A line logged with the same time twice is fine: the checker matches each attempt by its source port.

```quiz
question: "rsyslog on fw-a can't reach log1 for a minute. What happens to the deny lines of that minute?"
choices:
  - text: "rsyslog keeps them in its memory queue and sends them when log1 is back"
    correct: true
    why: "That is what the LinkedList queue and retrying forever are for; over UDP they would be gone."
  - text: "The kernel stops dropping packets"
    why: "Logging and filtering are separate; the drop happens either way."
  - text: "ulogd writes them to log1's disk directly"
    why: "Only rsyslog talks to log1."
```

## Part 2 — An inline IPS on the DMZ path

### The idea

The rule set decides by addresses and ports. A request for `web1`'s `tcp/80` is allowed, whatever it asks for. Requirement V-223011 wants inspection "at the application layer", and V-206864 of the Intrusion Detection and Prevention System (IDPS) SRG wants the IPS to block "harmful or suspicious communications traffic".

nftables hands each packet between `eth1` and `eth2` to netfilter queue 0. Suricata reads the queue, reassembles the stream, runs its rules and gives each packet a verdict. One rule here: drop a Hypertext Transfer Protocol (HTTP) request whose raw Uniform Resource Identifier (URI) holds `../`, the classic path traversal.

The queue has no `bypass` flag. If nothing reads the queue, the kernel drops what is sent to it: fail closed, as V-206884 requires. With `bypass` the traffic would pass uninspected.

Failing closed sounds severe, but consider who chooses the moment. If inspection fails open, an attacker who can crash or overload the IPS switches it off and then walks past it.

That argument is old: a 1998 paper on evading intrusion detection notes that good firewalls are designed to fail closed for this reason ([Ptacek and Newsham, 1998, §2.2](https://insecure.org/stf/secnet_ids/secnet_ids.html)). The price is real too. Suricata is now part of the path, so when it stops, the public web site stops. A site that chooses this must monitor the IPS as closely as it monitors the firewall.

```show
title: "Queue to user space and back"
text: "Step through a clean request and an attack after Task 2."
simulate:
  - caption: "inet-scan asks web1 for /. The filter accepts tcp/80; the ips chain sends the packet to queue 0; Suricata finds nothing and accepts it."
    send: [{path: [inet-scan, inet, sw-out, fw-a, sw-dmz, web1], label: "GET /", color: "#e8590c"}]
  - caption: "The same with /../../etc/passwd. Suricata's rule 1000001 matches the raw URI: the verdict is drop, and web1 never sees the request."
    send: [{path: [inet-scan, inet, sw-out, fw-a], label: "GET /../../etc/passwd", color: "#c92a2a", drop: "Suricata drop"}]
  - caption: "If Suricata stops, the queue has no reader. Without bypass the kernel drops what it queues, and the DMZ path stops."
    send: [{path: [inet-scan, inet, sw-out, fw-a], label: "GET /", color: "#e8590c", drop: "no reader: fail closed"}]
    ports: {fw-a:eth2: {text: "fail closed", tone: warn}}
```

**Predict.** Before Task 2, what does `web1` answer to the traversal request?

Run **Test your defense: path traversal on web1** in **Tests**. Both requests are answered `404`: `web1` received them and found no such file. A less careful server would have sent `/etc/passwd`.

**Task 2.** Start Suricata on `fw-a` and `fw-b`, and queue the DMZ path to it:

```bash on:fw-a
# netfilter queue 0 and gives each a verdict. No bypass: if Suricata stops, that traffic stops (fail closed).
mkdir -p /etc/suricata/site /var/log/suricata
cat > /etc/suricata/site/site.rules <<'R'
# The site's own IPS rules (no downloaded rule sets: the lab has no Internet)
drop http any any -> any any (msg:"SITE path traversal in a URI"; flow:to_server,established; http.uri.raw; content:"../"; sid:1000001; rev:1;)
R
if ! pgrep -x suricata >/dev/null; then
  rm -f /var/run/suricata.pid
  suricata -D -q 0 -S /etc/suricata/site/site.rules -l /var/log/suricata --pidfile /var/run/suricata.pid
fi
for i in $(seq 1 60); do grep -q "Engine started" /var/log/suricata/suricata.log 2>/dev/null && break; sleep 0.5; done
cat > /etc/fw/site.d/60-ips.nft <<'NFT'
# After the filter (priority + 10): what the filter accepted between outside and the DMZ goes to queue 0
table inet site {
  chain ips {
    type filter hook forward priority filter + 10; policy accept;
    iifname "eth1" oifname "eth2" queue num 0
    iifname "eth2" oifname "eth1" queue num 0
  }
}
NFT
nft -f /etc/fw/site.nft
```

```bash on:fw-b
# netfilter queue 0 and gives each a verdict. No bypass: if Suricata stops, that traffic stops (fail closed).
mkdir -p /etc/suricata/site /var/log/suricata
cat > /etc/suricata/site/site.rules <<'R'
# The site's own IPS rules (no downloaded rule sets: the lab has no Internet)
drop http any any -> any any (msg:"SITE path traversal in a URI"; flow:to_server,established; http.uri.raw; content:"../"; sid:1000001; rev:1;)
R
if ! pgrep -x suricata >/dev/null; then
  rm -f /var/run/suricata.pid
  suricata -D -q 0 -S /etc/suricata/site/site.rules -l /var/log/suricata --pidfile /var/run/suricata.pid
fi
for i in $(seq 1 60); do grep -q "Engine started" /var/log/suricata/suricata.log 2>/dev/null && break; sleep 0.5; done
cat > /etc/fw/site.d/60-ips.nft <<'NFT'
# After the filter (priority + 10): what the filter accepted between outside and the DMZ goes to queue 0
table inet site {
  chain ips {
    type filter hook forward priority filter + 10; policy accept;
    iifname "eth1" oifname "eth2" queue num 0
    iifname "eth2" oifname "eth1" queue num 0
  }
}
NFT
nft -f /etc/fw/site.nft
```

| Piece | Meaning |
|---|---|
| `drop http … http.uri.raw; content:"../"` | in an HTTP request to a server, if the URI as sent contains `../`, drop. The normalized `http.uri` would no longer contain `../` |
| `suricata -D -q 0 -S … -l …` | run as a daemon, read netfilter queue 0, load only this rule file, log to `/var/log/suricata` |
| `priority filter + 10` | after the filter chains, so only what the rule set accepted is inspected |
| `queue num 0` | hand the packet to user space; no `bypass` |

Run the attack test again, and **fw-a: what the IPS dropped**. Then show that it fails closed: stop Suricata, try a clean request from `ext-assessor`, and start it again.

```bash on:fw-a
pkill -x suricata; sleep 2
```

```bash on:ext-assessor
curl -s -o /dev/null -w "%{http_code}\n" -m 3 http://192.0.2.80/
```

Then run Task 2's `fw-a` block once more to restart it.

### What happened

The traversal gets no answer over IPv4 or IPv6, and `fast.log` shows `[Drop]` with the rule's message. Clean requests get `200`. With Suricata stopped, the clean request printed `000`: no answer at all.

Measured here: Suricata was ready about 1 s after starting and used about 97 megabytes (MB) of memory (resident set size).

```quiz
question: "An IPS that fails open keeps the site reachable when it crashes. Why does the plan want it closed?"
choices:
  - text: "An attacker who can crash the IPS would otherwise switch the inspection off"
    correct: true
    why: "Failing closed trades availability for the guarantee that nothing passes uninspected (V-206884)."
  - text: "Because closed is faster"
    why: "It is about security, not speed."
  - text: "Because Suricata can't run without bypass"
    why: "It runs either way; bypass only matters when it isn't running."
```

## Part 3 — The checklist, with its evidence

### The idea

A checklist row is only as good as its evidence. For each requirement the plan gives the test; you run it, keep the output, and write what you found and where the output is, as the STIG checklist does (`compliance-reading-stigs`): status `Not a Finding`, `Open`, `Not Applicable` or `Not Reviewed`.

```show
title: "From a test to a checklist row"
text: "Step through one requirement, V-206685, from test to verdict."
tables:
  "checklist.txt":
    columns: [Vul ID, status, finding details]
    rows: [["V-206685", "Not Reviewed", ""]]
simulate:
  - caption: "The test the plan names: assess logcheck --save on log1. It reads only tcp.log, so a line counts only if it came over TCP."
    send: [{from: fw-core, to: log1, label: "syslog over TCP", color: "#2b8a3e"}]
  - caption: "The output is kept in log1:/root/evidence/logcheck-log1.txt: 6 forbidden flows, 6 logged."
    ports: {log1:eth1: {text: "evidence saved", tone: ok}}
  - caption: "On admin1, assess mark records the verdict and points at the evidence."
    tables: {"checklist.txt": {set: [["V-206685", "Not a Finding", "log1:/root/evidence/logcheck-log1.txt"]]}}
```

```show
title: "V-206685, from the test's own output"
text: "Task 3 in our run: the log check saved on log1, and the checklist row that points at it on admin1."
simplifies: "The log check's time and address columns are cut; four of its six probe lines are shown. The checklist row's details are shortened to the file."
scene:
  type: table
  refs: {"checklist.txt": {evidence: "saved on log1"}}
  from: "throwaway run of firewall-site-evidence, Task 3: assess logcheck --save, assess checklist"
tables:
  "logcheck-log1.txt":
    columns: [probe, logged by, delay, action]
    rows: []
  "saved on log1":
    columns: [file, says]
    rows: []
  "checklist.txt":
    columns: [Vul ID, severity, status, evidence]
    rows: [["V-206685", "medium (CAT II)", "Not Reviewed", ""]]
simulate:
  - caption: "The requirement: the firewall must send its log records to the central server over TCP. Its test, in the plan: assess logcheck, which reads only what log1 received over TCP."
    mark: {"checklist.txt": {"V-206685": info}}
  - caption: "assess logcheck --save on log1 sends forbidden flows and waits for each one's line. Each arrived from fw-core in 0.3 s, with the action DROP."
    tables:
      "logcheck-log1.txt":
        set:
          - ["app1 10.2.10.10 tcp/22", fw-core, "0.3 s", DROP]
          - ["app1 2001:db8:1:210::10 tcp/22", fw-core, "0.3 s", DROP]
          - ["db1 10.2.20.10 tcp/22", fw-core, "0.3 s", DROP]
          - ["db1 2001:db8:1:220::10 tcp/22", fw-core, "0.3 s", DROP]
  - caption: "Its summary line is the result, and the file stays on log1 as the evidence."
    tables: {"saved on log1": {set: [["logcheck-log1.txt", "6 forbidden flows, 6 logged"]]}}
    mark: {"saved on log1": {"logcheck-log1.txt": ok}}
  - caption: "On admin1, assess mark records the verdict and points at the file. assess checklist then ends: 16 requirements, 16 reviewed with details, 0 to do."
    tables: {"checklist.txt": {set: [["V-206685", "medium (CAT II)", "Not a Finding", "logcheck-log1.txt"]]}}
    mark: {"checklist.txt": {"V-206685": ok}}
```

**Task 3.** Keep the outside grid and the log check as evidence:

```bash on:ext-assessor
assess grid --save
```

```bash on:log1
assess logcheck --save
```

Then, on `admin1`, save its own grid and record a verdict for each row. `assess mark ID STATUS DETAILS` fills one block; `assess checklist` prints the summary:

```bash on:admin1
assess grid --save
e=/root/evidence
assess mark V-206694 "Not a Finding" "assess grid from every zone matches flows.txt: ext-assessor:$e/grid-ext-assessor.txt, admin1:$e/grid-admin1.txt"
assess mark V-206703 "Not a Finding" "spoofed inside sources from inet-scan never reached web1's sensor (firewall-site-edge Task 3); fw-a antispoof counters"
assess mark V-206704 "Not a Finding" "grids from staff1, guest1 and web1 to the outside zone: only proxy1 and dns1 leave; ext-assessor:$e/grid-ext-assessor.txt"
assess mark V-206707 "Not a Finding" "admin1:$e/grid-admin1.txt: tcp/22 to ext-assessor is closed"
assess mark V-264304 "Not a Finding" "admin1:$e/grid-admin1.txt: tcp/22 open on every firewall from admin1; closed from int-assessor and staff1 (their grids)"
assess mark V-223012 "Not a Finding" "assess rh0 app1 8080 from staff1: no answer, a plain SYN answered (firewall-site-internal Task 1)"
assess mark V-206713 "Not a Finding" "log1:$e/logcheck-log1.txt: every forbidden flow logged"
assess mark V-206678 "Not a Finding" "log1:$e/logcheck-log1.txt: each line carries the action (DROP)"
assess mark V-206679 "Not a Finding" "log1:$e/logcheck-log1.txt: each line carries the time the firewall logged it"
assess mark V-206681 "Not a Finding" "log1:$e/logcheck-log1.txt: each line carries SRC= and DST="
assess mark V-206699 "Not a Finding" "log1:$e/logcheck-log1.txt: lines arrive on log1 within 5 s"
assess mark V-206685 "Not a Finding" "log1:$e/logcheck-log1.txt reads /var/log/fw/tcp.log, what log1 received over TCP"
assess mark V-206696 "Not a Finding" "admin1:$e/hatest-admin1.txt: fw-a failed, fw-b held the addresses, the session survived, admin1's grid matched"
assess mark V-223011 "Not a Finding" "the traversal attack from inet-scan is blocked over IPv4 and IPv6 (Suricata fast.log on fw-a: Drop)"
assess mark V-206864 "Not a Finding" "the same test: the attack is blocked, clean requests answered 200"
assess mark V-206884 "Not a Finding" "fw-a queues the DMZ path without bypass; with Suricata stopped, ext-assessor got no answer from 192.0.2.80 (Task 2)"
assess checklist
```

### What happened

`assess checklist` ends with `summary: 16 requirements, 16 reviewed with details, 0 to do`. Each row now says what was tested and where the output is, on the node where the test ran. If a test had failed, the honest entry would be `Open`, with the same details: a finding is evidence too.

```quiz
question: "Why does the V-206685 row point at the log check rather than at fw-a's rsyslog file?"
choices:
  - text: "The log check shows lines arriving over TCP; the file only shows what is configured"
    correct: true
    why: "Test beats examine when both are possible: a correct file that doesn't work is still a finding."
  - text: "Because rsyslog files can't be read"
    why: "They can; the file is supporting evidence, not proof."
  - text: "Because the checklist forbids file names"
    why: "Details may name any evidence file."
```

## Summary

- Every denied packet now leaves a line on the central log server, with its time, source, destination and action.
- Four programs pass each line along. When one is missing, walk the chain in order: the rule's counter, the text line, the forwarding.
- The lines travel over TCP and wait in a queue while the server is away. A message lost over UDP leaves no trace.
- The log rule is limited, so a flood of drops doesn't become a flood of logs. The packets beyond the limit are still dropped, but not all are logged.
- Suricata now reads every packet between the Internet and the DMZ, and it blocked a path traversal that the address-and-port rules had to allow.
- The IPS fails closed: with Suricata stopped, even a clean request got no answer. That denies an attacker the choice, and it ties the web site to the IPS.
- The checklist has a verdict for each of its 16 requirements, with what was tested and where the output is.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Central audit server | The host that collects the log records of every firewall | What the log requirements ask |
| Netfilter log (NFLOG) | The channel through which the kernel hands logged packets to a program | From a drop to a line on log1 |
| ulogd | The program that turns logged packets into lines of text | From a drop to a line on log1 |
| Facility | The syslog label that lets the forwarder pick these lines out | From a drop to a line on log1 |
| Queue | Lines kept in memory while the log server can't be reached | Part 1 — Log every deny to log1 over TCP |
| Inline IPS | A program in the path that gives each packet a verdict after reading its content | Part 2 — An inline IPS on the DMZ path |
| Path traversal | A web request whose address holds parent-directory steps | Part 2 — An inline IPS on the DMZ path |
| Fail closed | If nothing reads the queue, the kernel drops what is sent to it | Part 2 — An inline IPS on the DMZ path |
| Evidence | The kept output of the test behind a checklist row | Part 3 — The checklist, with its evidence |

## Verify

```console
labctl check firewall-site-evidence
```

## Security lens

- An attacker's scan of the site is now on record: every drop at every firewall, with time and addresses, on a host the attacker can't reach from the Internet.
- The logs travel in clear over TCP. RFC 6587, which describes this practice, is Historic, and the Internet Engineering Steering Group (IESG) points to syslog over Transport Layer Security (TLS), RFC 5425. On a real site, use it.
- One IPS rule blocks one attack. Real rule sets hold tens of thousands, and need updating: on a site with no Internet that is a process, not a command.
- `limit` caps logging at 20 lines a second per chain. A flood beyond that is still dropped, but not every packet of it is logged.

## Further consideration

1. Requirement V-206700, not in this plan, asks for an alert when the central audit server is unreachable. Where in this chain would you detect that?
2. The IPS inspects only the Internet–DMZ path. What would you need to inspect staff traffic to the Internet through `proxy1`, and what would it cost?

## Reference

- [Firewall SRG](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206713) V-206713, [V-206678](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206678), [V-206679](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206679), [V-206681](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206681), [V-206699](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206699), [V-206685](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206685), [V-223011](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-223011), [V-206700](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206700): the requirements quoted in Concepts and Part 2
- [IDPS SRG V-206864](https://stigviewer.com/stigs/intrusion_detection_and_prevention_systems_security_requirements_guide/2025-09-22/finding/V-206864), [V-206884](https://stigviewer.com/stigs/intrusion_detection_and_prevention_systems_security_requirements_guide/2025-09-22/finding/V-206884): block harmful traffic, fail to a secure state (Part 2)
- [nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html): `log … group`, `limit rate`, `queue num` and its `bypass` flag (Parts 1 and 2)
- [ulogd](https://www.netfilter.org/projects/ulogd/): the NFLOG input and the SYSLOG output (Part 1)
- [rsyslog omfwd](https://www.rsyslog.com/doc/configuration/modules/omfwd.html) and [queues](https://www.rsyslog.com/doc/concepts/queues.html): forwarding over TCP and the memory queue (Part 1)
- [rsyslog actions](https://www.rsyslog.com/doc/configuration/actions.html): `action.resumeRetryCount` and `action.resumeInterval` (default 30 s, extended after every 10 retries) (Part 1)
- [RFC 6587](https://www.rfc-editor.org/rfc/rfc6587.html): syslog over TCP, Historic; [RFC 5425](https://www.rfc-editor.org/rfc/rfc5425.html): syslog over TLS (Security lens)
- [Suricata: Setting up IPS/inline for Linux](https://docs.suricata.io/en/latest/ips/setting-up-ipsinline-for-linux.html): the netfilter queue, `-q`, packets dropped when no reader and no bypass (Part 2)
- [Suricata HTTP keywords](https://docs.suricata.io/en/latest/rules/http-keywords.html): `http.uri.raw` against the normalized `http.uri` (Part 2)
- [Internet Hall of Fame: Eric Allman](https://www.internethalloffame.org/inductees/eric-allman/): sendmail, and the creation of syslog (Introduction)
- [RFC 3164 §2 and §6.4](https://www.rfc-editor.org/rfc/rfc3164.html#section-6.4), C. Lonvick, August 2001: BSD origin, observed behavior and UDP transport; syslog has no reliable delivery, and what lost messages mean (Concepts, Introduction)
- [ulogd project page](https://www.netfilter.org/projects/ulogd/): its author and its age (Introduction)
- Thomas H. Ptacek and Timothy N. Newsham, ["Insertion, Evasion, and Denial of Service: Eluding Network Intrusion Detection"](https://insecure.org/stf/secnet_ids/secnet_ids.html), Secure Networks, Inc., January 1998: §2.2, failing open and failing closed (Part 2)
