# Detect and respond troubleshooting: the alerts, the block and the scan

## Introduction

**The problem.** Every control in this module is a chain of parts, from the place where something happens to the tool that shows it: an alert, a firewall's block, a scan report. When a chain breaks, nothing complains. The queue is just quiet, or a report looks the same as before. A security team has to notice that a control isn't doing its job, find the part that broke, and repair it without switching the control off.

**Where it came from.** `soc-primer` tells the module's story, and each series told its own: collecting and alerting in `soc-triage`, responding in `soc-incident`, and finding and fixing flaws in `soc-vuln`. This lab adds no new tool and no new history. It practices a way of working: follow the evidence one hop at a time until it changes.

**Where this lab fits.** This is the last lab of the Detect and respond module. It uses what `soc-triage-collect`, `soc-triage-time`, `soc-triage-rules`, `soc-incident-contain`, `soc-vuln-scan` and `soc-vuln-patch` built, on the same kind of small site, with three tickets to close.

## Before you start

- `soc-triage-collect` and `soc-triage-time`: how fw1, ids and srv1 send their logs to siem, and how Grafana Alloy prepares each line for Loki, such as with its `src_ip` label.
- `soc-triage-rules`: Loki's alerting rules and Alertmanager's routes, read with logcli and Alertmanager's application programming interface (API).
- `soc-incident-contain`: a named nftables set and a counting drop rule for an attacker's command and control (C2) server.
- `soc-vuln-scan` and `soc-vuln-patch`: an authenticated OpenSCAP scan with `oscap-ssh`, its results file, and patching from the site's mirror with signatures checked.
- Basics assumed: capturing packets on an interface, and reading a program's configuration file and log.

## Scenario

You are on shift in the security operations center (SOC) of the small site from this module. Its security information and event management (SIEM) server `siem` collects the firewall's, the intrusion detection system's (IDS) and the web server's logs, and its alerting rules feed one queue. The incident team is still working incident response (IR) case IR-2 from yesterday, and the vulnerability scanner `scan1` checks the servers every night. Three tickets came in this morning:

1. **Ticket 1, Dana, on the early shift:** "No IDS alerts in the SIEM since this morning. Grafana shows nothing for the suricata job in the last hour, and the correlation alert hasn't fired once, although the guessing from the internet hasn't stopped. The IDS itself looks healthy to me."
2. **Ticket 2, the IR-2 lead:** "We blocked the C2 yesterday: 203.0.113.99 is in fw1's set `c2`, with a counting drop rule, as we did in the last incident. Our capture still shows srv1 calling 203.0.113.99 on port 8080 every 20 seconds."
3. **Ticket 3, the application team:** "We patched app1 this morning, `dnf upgrade sudo git-core` from the site mirror, as the last report asked. I ran the scan again afterwards, and the report for app1 still lists the sudo and git advisories. Is the scanner's data out of date?"

The change log says only: "fw1: IR-2 block added (yesterday)", "app1: sudo and git-core upgraded (this morning)" and "siem: Grafana admin password changed (Tuesday)".

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `mallory` | Linux (Debian 13) | an attacker on the internet; the attack in **Tests** | `eth1` `203.0.113.66/24` |
| `c2` | Linux (Alpine) | the attacker's C2 server, inside the lab only | `eth1` `203.0.113.99/24` |
| `fw1` | Linux (Alpine), nftables | the site's firewall and router | `br-out` `203.0.113.1/24` (eth1, eth5), `eth2` `192.168.20.1/24`, `br-soc` `192.168.40.1/24` (eth4, eth6, eth7), `br-srv` `192.168.30.1/24` (eth8, eth9); `eth3` copies the demilitarized zone (DMZ) link to ids |
| `srv1` | Linux (Debian 13, systemd) | the web server in the DMZ, host of incident IR-2 | `eth1` `192.168.20.10/24` |
| `ids` | Linux (Alpine), Suricata | the IDS, listening on the DMZ copy | `eth1` no address (sensor), `eth2` `192.168.40.20/24` |
| `siem` | Linux (Alpine) | rsyslog, Grafana Alloy, Loki, Alertmanager and Grafana | `eth1` `192.168.40.10/24` |
| `scan1` | Linux (AlmaLinux 10, systemd) | the vulnerability scanner | `eth1` `192.168.40.40/24` |
| `app1` | Linux (AlmaLinux 10, systemd) | the order system's application server | `eth1` `192.168.30.11/24` |
| `app2` | Linux (AlmaLinux 10, systemd) | the order system's staging server | `eth1` `192.168.30.12/24` |

The design you must keep:

| Policy | Where you met it |
|---|---|
| the IDS's rule and the team's alerting rules stay as they are; critical alerts go to the receiver `soc-oncall` | `soc-triage-rules` |
| fw1's forward chain drops whatever no rule allows; every block counts and logs what it drops | `soc-triage-collect`, `soc-incident-contain` |
| srv1 stays exactly as it is, implant included, until the forensics team has copied its disk | `soc-incident-evidence` |
| servers take packages only from repositories with signature checking on (`gpgcheck=1`); app2 belongs to the staging team, who patch it on Friday | `soc-vuln-patch` |

You may change anything on `fw1`, `siem`, `ids` and `scan1`. Close each ticket by repairing what is broken, never by switching a control off. Grafana and Alertmanager are on `siem`'s **Web pages** row, and the scan reports on `scan1`'s **Scan reports** page.

### What's real here, and what isn't

- **Every node is a container** on the lab's virtual machine (VM). The programs (rsyslog, Alloy, Loki, Suricata, nftables, OpenSCAP, sshd) are the real ones and behave as on real servers.
- **The attacks stay inside the lab.** `mallory` guesses passwords against srv1 only, and the implant on srv1 (the program the intruder left running) is a renamed copy of `curl` that polls `c2` and nothing else.
- **The scan data is AlmaLinux's own.** The Open Vulnerability and Assessment Language (OVAL) file was fetched when the lab image was built; `/opt/pyite/vulndata/SNAPSHOT` on scan1 says when. How many findings a scan reports depends on that file, so this workbook quotes none.
- **The people, tickets and change log are a story.** The faults behind the tickets are real, and the checks look at the nodes themselves.

## Concepts for this lab

This lab adds no new tool. It adds a way to work when a tool shows something other than what you expected.

### Follow the evidence one hop at a time

Every one of these tickets is about a chain. An alert travels from the IDS through a shipper, a collector, a log store and a rule to a queue. A poll travels from srv1 through fw1's rules to c2, and its answer comes back the other way. A scan result travels from a server's package database through Secure Shell (SSH) to the scanner's report.

When the end of a chain looks wrong, don't guess at the middle. Start at one end, and at every hop ask one question: is the thing still here, and is it still what it was at the last hop?

The first hop where the answer changes is where the fault is. Writing down what you saw at each hop also keeps you from fixing the same thing twice.

```show
title: "One question at every hop"
text: "Step through a generic chain from a source to the tool that shows the result. Each arrow means 'look here next'."
simplifies: "Any chain works this way; three hops are shown, with no values."
stage:
  nodes:
    src: {at: [60, 140], icon: "📄", label: "the source"}
    hop1: {at: [250, 140], icon: "⚙", label: "hop 1"}
    hop2: {at: [440, 140], icon: "⚙", label: "hop 2"}
    tool: {at: [630, 140], icon: "🖥", label: "what you see"}
  links:
    - src-hop1
    - hop1-hop2
    - hop2-tool
simulate:
  - caption: "Start where the thing is made: the IDS's own file, the server's own package list, the packet on the first interface. Write down what you see there."
    send: [{from: src, to: hop1, label: "same?", color: "#1c7ed6"}]
  - caption: "At the next hop, look for the same thing: the same line, the same packet, the same version. Is it there, and is it unchanged?"
    send: [{from: hop1, to: hop2, label: "same?", color: "#1c7ed6"}]
  - caption: "Keep going until the answer changes. The first hop where it is missing, or different, is the hop to fix. Then follow the chain once more from the start to prove the fix."
    send: [{from: hop2, to: tool, label: "?", color: "#e8590c"}]
```

### Didn't happen, wasn't collected, or wasn't matched

When a tool shows nothing, there are three different stories, and each needs a different fix:

| Story | What it means | How you tell |
|---|---|---|
| **didn't happen** | the event never occurred: no attack, no packet, no install | the source itself has no trace: the IDS's own `eve.json`, a capture on the first interface, `rpm -q` on the server |
| **wasn't collected** | it happened, but one hop dropped it or never received it | the source has it, a later hop doesn't: compare the files at each hop, read each program's own log |
| **wasn't matched** | it was collected, but the question you asked doesn't find it | the last store has it, but your query, rule or filter asks for something else than what is stored |

A "nothing" from a query never proves "didn't happen" on its own. Before you believe it, ask the same question with fewer conditions: drop a label, widen the time range, read the raw file.

### Your tools

Each tool answers one question at one hop. Together they cover the three chains.

| Question | Tool, and where | What it prints |
|---|---|---|
| did the IDS write an alert? | `tail /var/log/suricata/eve.json` on ids | one JavaScript Object Notation (JSON) object a line, with fields such as `timestamp`, the addresses and the rule |
| did siem's collector receive it? | `tail /var/log/remote/ids/suricata.json` on siem | the same JSON, as rsyslog wrote it on siem |
| how far has Alloy read each file? | `cat /var/lib/alloy/loki.source.file.<source>/positions.yml` on siem (`<source>`: `firewall`, `suricata` or `auth`) | the file, its labels and the byte offset Alloy has read up to |
| what does a source's pipeline do to a line? | `alloy-try <source>` on siem, with lines on its input | the time, the labels and the line the pipeline would push; nothing is sent to Loki |
| what does Loki hold? | `logcli query --output=jsonl` on siem | one JSON object a line: `timestamp`, and `line`, the line itself |
| what does a rule's expression return now? | `logcli instant-query 'EXPR'` on siem | one result per label set, with its value; `[]` means nothing matched |
| which rules does fw1 have, and what did they meet? | `nft list ruleset` on fw1 (`-a` adds each rule's handle) | every table, chain and rule; a rule with `counter` shows the packets and bytes it matched |
| which chains and rules does one packet meet? | `nft monitor trace` on fw1, with a rule that sets `meta nftrace set 1` | one line per chain and rule the traced packet meets, ending with the verdict |
| is the packet on this wire? | `tcpdump -ni IFACE` on fw1 | one line per packet seen on that interface |
| which settings does ssh use for a name? | `ssh -G NAME` on scan1 | every setting ssh would use for that name, after its configuration files; `hostname` is the address it connects to |
| what did a scan collect? | `xmllint --xpath` on a results file on scan1 | the parts of the OVAL results file you ask for |
| what is installed? | `rpm -q PACKAGE` on the server itself | the installed version and release |

`alloy-try` is a small helper on siem: `cat /usr/local/bin/alloy-try` shows it. `alloy run` has no dry-run option (`alloy run --help`), so the helper copies the `loki.source.file` and the `loki.process` of the source you name from `/etc/alloy/config.alloy` into a short-lived second Alloy, which reads your lines from a file of their own and hands the result to `loki.echo`, a component that only prints what it receives, instead of to Loki.

## Part 1 — Ticket 1: the IDS alerts nobody sees

### Where to look

The chain from the IDS to the queue has six hops:

- Suricata writes `eve.json` on ids.
- rsyslog on ids sends each line to siem over Transmission Control Protocol (TCP).
- rsyslog on siem writes it to `/var/log/remote/ids/suricata.json`.
- Alloy reads that file, runs the `suricata` pipeline (`loki.process "suricata"`) and pushes the line to Loki.
- Loki stores it.
- The ruler's queries and Grafana's panels ask Loki for it, and the ruler sends what it finds to Alertmanager.

Run **Test your defense: SSH guesses from mallory** in **Tests** so there is a fresh alert to follow, then follow it:

1. On ids, is the alert in `eve.json`, and what does its line hold (`timestamp`, addresses, rule)?
2. On siem, is the same line in the collector's file, and has Alloy read past it (the offset in `positions.yml` against the file's size, `ls -l`)?
3. Through the pipeline: `tail -n 1 /var/log/remote/ids/suricata.json | alloy-try suricata`.
4. In Loki: ask for the line with as few conditions as you can, and note everything Loki says about it.

Step 3 for another source shows how to read the helper's output. Here it is for the firewall's newest line:

```console
tail -n 1 /var/log/remote/fw1/firewall.json | alloy-try firewall
```

```text
time:   2026-12-18T00:21:39.948-06:00
labels: {filename="/var/log/remote/fw1/firewall.json", host="fw1", job="firewall", src_ip="203.0.113.66"}
line:   {"timestamp":"2026-12-18T00:21:39.948073-0600", ...
```

| Part | Meaning |
|---|---|
| `time:` | the time the pipeline gave the line, the time Loki would store it at: here 00:21:39 at −6 hours, the same instant as 06:21:39 Coordinated Universal Time (UTC), and the same as the time written in the line. A line whose pipeline sets no time shows the moment it was read, in UTC (`Z`). Fractions are cut to milliseconds in this print-out only |
| `labels:` | the labels the line would carry: the target's `job` and `host`, `filename`, and `src_ip` from `stage.labels` |
| `line:` | the line itself, unchanged |

A layout in `stage.timestamp` is Go's reference time, `2006-01-02T15:04:05.999999-0700`, written the way your text writes it: date, time, fractions of a second and, as `-0700`, the offset from UTC (`soc-triage-time`). Compare the `time:` with the time written in the `line:`: they should be the same instant.

For step 4, this asks Loki with fewer conditions: no text filter and no address, over a wide time range. `--output=jsonl` prints each line Loki holds as one JSON object, with a field `timestamp` and the line itself:

```console
logcli --addr=http://127.0.0.1:3100 query --since=12h --limit=1 --output=jsonl '{job="suricata"}'
```

```show
title: "From the IDS's file to the queue"
text: "Simulated. The six hops one alert takes, and the question to ask at each. Arrows mean 'is passed to'."
simplifies: "Where the alert goes missing is not shown: finding it is the ticket."
stage:
  nodes:
    eve: {at: [40, 60], icon: "📄", label: "eve.json on ids"}
    fwd: {at: [230, 60], icon: "📤", label: "rsyslog on ids"}
    col: {at: [420, 60], icon: "📥", label: "collector file"}
    pt: {at: [420, 220], icon: "⚙", label: "Alloy pipeline"}
    loki: {at: [230, 220], icon: "🗄", label: "Loki"}
    am: {at: [40, 220], icon: "🔔", label: "ruler, queue"}
  links:
    - eve-fwd
    - fwd-col
    - col-pt
    - pt-loki
    - loki-am
simulate:
  - caption: "Hop 1 and 2: the alert is in eve.json, and rsyslog on ids sends it. Did it happen? Note what the line holds."
    send: [{from: eve, to: fwd, label: "line", color: "#1c7ed6"}]
  - caption: "Hop 3: siem's collector writes it to its own file. Was it collected? The same line should be there within a second."
    send: [{from: fwd, to: col, label: "TCP 514", color: "#1c7ed6"}]
  - caption: "Hop 4: Alloy reads the file and runs the source's pipeline. alloy-try shows what that pipeline would push."
    send: [{from: col, to: pt, label: "pipeline", color: "#1c7ed6"}]
  - caption: "Hop 5: Loki stores what Alloy pushed. logcli --output=jsonl shows everything it holds about the line."
    send: [{from: pt, to: loki, label: "push", color: "#1c7ed6"}]
  - caption: "Hop 6: the ruler and Grafana send Loki their queries. Was it matched? Ask again with fewer conditions to see what Loki holds."
    send: [{from: loki, to: am, label: "?", color: "#868e96"}]
```

**Predict.** For each of the six hops, which of the three stories (didn't happen, wasn't collected, wasn't matched) could it produce, and which observation would tell them apart?

**Task 1.** Get the IDS's alerts back into the SIEM where the team's queries and rules find them, without changing the IDS's rule or the team's alerting rules.

When it's done, after an attack the team's queries find mallory's newest IDS alert in Loki, and the correlation alert `IDSAlertAndSSHFailures` for 203.0.113.66 is in Alertmanager's queue with severity critical and the receiver `soc-oncall`. The IDS still raises its alert for the burst. The **Checks** panel tests all three; the two that need an alert run the attack themselves.

## Part 2 — Ticket 2: the block that doesn't stop the beacon

### Where to look

Whether a rule acts on a packet depends on the whole rule set and on the packet: what the rule matches, what the rules before it decide, and which chains the packet meets. nftables hangs chains on the kernel's Netfilter hooks, and a packet's path decides which hooks it crosses (nftables wiki, "Netfilter hooks"):

| A packet that is | crosses these hooks, in order |
|---|---|
| addressed to fw1 itself | prerouting, then input |
| sent by fw1 itself | output, then postrouting |
| routed through fw1, from one interface to another | prerouting, forward, postrouting |

A rule's `counter` is the evidence: it counts the packets that reached the rule and matched it. A counter that doesn't move while traffic flows tells you that no packet reached the rule and matched it, but not why. A trace shows what decided instead.

A connection has two directions, and each direction is its own packets: the poll from srv1, and every answer from c2.

Follow one poll:

1. Run **Test your defense: does a beacon reach c2?** in **Tests**: the symptom, seen from c2.
2. On fw1, is the poll on both sides? `tcpdump -ni eth2 tcp port 8080` (the DMZ side), then `tcpdump -ni eth5 tcp port 8080` (the c2 side).
3. Read the rule set with its counters (**fw1: the rule set, with counters**), and run it again 20 seconds later. Which counters moved?
4. Trace one poll through the rules. A trace rule in a table of its own marks the packets you name; `nft monitor trace` then prints every chain and rule a marked packet meets:

```console
nft add table inet trace
nft add chain inet trace pre '{ type filter hook prerouting priority -350; }'
nft add rule inet trace pre ip daddr 203.0.113.99 meta nftrace set 1
timeout 25 nft monitor trace
nft delete table inet trace
```

| Part | Meaning |
|---|---|
| `table inet trace` | a separate table, so the site's own rules stay as they are and the trace is easy to remove |
| `hook prerouting priority -350` | runs on every packet fw1 receives, before the site's chains |
| `ip daddr 203.0.113.99 meta nftrace set 1` | marks the packets sent to c2 for tracing |
| `nft monitor trace` | prints one line for each chain and rule a marked packet meets (nft(8)) |
| `timeout 25` | stops the monitor after 25 seconds, a little more than one poll |

One line of its output, for the start of the chain the packet entered, reads:

```text
trace id 5e75711b inet fw forward packet: iif "eth2" oif "br-out" ... ip saddr 192.168.20.10 ip daddr 203.0.113.99 ...
trace id 5e75711b inet fw forward rule ct state established,related accept (verdict accept)
```

The first line names the table and chain (`inet fw forward`), the interface the packet came in on (`iif`) and the one it leaves by (`oif`); the second names the rule that decided, and its verdict. This trace was taken from an already established poll; a new poll's first packet meets more rules.

```show
title: "Which hooks a packet crosses"
text: "Simulated. The three paths through a Linux firewall. Arrows mean 'then'."
simplifies: "Only the filter hooks are shown, with no chains or rules: reading fw1's own rule set is the ticket."
stage:
  nodes:
    in: {at: [40, 140], icon: "⬅", label: "arrives"}
    pre: {at: [190, 140], icon: "⚙", label: "prerouting"}
    route: {at: [340, 140], icon: "🔀", label: "routing"}
    fwd: {at: [490, 140], icon: "⚙", label: "forward"}
    post: {at: [640, 140], icon: "⚙", label: "postrouting"}
    inp: {at: [340, 30], icon: "⚙", label: "input"}
    local: {at: [490, 30], icon: "🖥", label: "fw1 itself"}
    outp: {at: [640, 30], icon: "⚙", label: "output"}
  links:
    - in-pre
    - pre-route
    - route-fwd
    - fwd-post
    - route-inp
    - inp-local
    - local-outp
    - outp-post
simulate:
  - caption: "Every packet fw1 receives crosses prerouting first, then the routing decision: is it for fw1, or for somewhere else?"
    send: [{path: [in, pre, route], label: "packet", color: "#1c7ed6"}]
  - caption: "A packet for fw1 itself (an SSH login to the firewall) goes up through input."
    send: [{path: [route, inp, local], label: "to fw1", color: "#1c7ed6"}]
  - caption: "A packet routed through fw1, from one network to another, goes through forward and then postrouting on its way out."
    send: [{path: [route, fwd, post], label: "routed", color: "#e8590c"}]
  - caption: "A packet fw1 sends itself leaves through output and postrouting. For any connection, follow both directions: the answers cross the hooks too."
    send: [{path: [local, outp, post], label: "from fw1", color: "#c2255c"}]
```

**Predict.** The block is in the rule set, and c2 keeps getting polls. List every reason a drop rule can fail to stop a packet, and say which tool from the table above settles each one.

**Task 2.** Make fw1's block stop the implant's polls, with the drop counted and logged, and with srv1 left exactly as it is.

When it's done, **Test your defense: does a beacon reach c2?** waits 25 seconds and hears nothing, and a drop rule for 203.0.113.99 on fw1 counts the implant's tries, which go on, because the implant is still there for the forensics team. fw1's forward chain still drops by default.

## Part 3 — Ticket 3: the patch the scan doesn't see

### Where to look

A scan result is a claim about one machine, made from what the scanner collected there. `vuln-scan` on scan1 logs in to each server name with `oscap-ssh root@NAME`, and OpenSCAP evaluates AlmaLinux's OVAL definitions against what it finds: for each package an advisory names, it collects the installed version from the package database and compares it with the fixed one (`soc-vuln-scan`). The results file keeps all of it: the result of every definition and the items it collected.

So "the scan still says vulnerable" has several possible stories:

- The server really still has the old package.
- The report was written before the patch.
- The scanner used other vulnerability data than you think.
- The report describes something else than you think.

The results file and the server itself settle which.

Read the results file behind the ticket: what it records about the scan, and what it collected for sudo:

```console
xmllint --xpath '//*[local-name()="system_info"]' /srv/scans/app1-latest.xml; echo
xmllint --xpath '//*[local-name()="rpminfo_item"][*[local-name()="name"]="sudo"]' /srv/scans/app1-latest.xml
```

| Part | Meaning |
|---|---|
| `--xpath EXPR` | print the parts of the file that the XPath expression selects |
| `//*[local-name()="system_info"]` | the element, anywhere in the file, that holds what the scan recorded about the system; `local-name()` ignores the Extensible Markup Language (XML) namespace prefixes |
| `rpminfo_item ... [name="sudo"]` | the item OpenSCAP collected for the package sudo |

The item reads like this (from one scan):

```text
<lin-sys:rpminfo_item id="10026433" status="exists">
  <lin-sys:name>sudo</lin-sys:name>
  <lin-sys:arch>aarch64</lin-sys:arch>
  ...
  <lin-sys:evr datatype="evr_string">0:1.9.15-8.p5.el10</lin-sys:evr>
  <lin-sys:extended_name>sudo-0:1.9.15-8.p5.el10.aarch64</lin-sys:extended_name>
</lin-sys:rpminfo_item>
```

`evr` is epoch, version and release, the value the definition compares; `status="exists"` means the package was found. The HyperText Markup Language (HTML) report shows the same: its header names the host, and each definition's details list the items. Then ask the server itself, with **app1: which sudo and git-core are installed?** in **Tests**.

Two more facts belong to the chain. `/opt/pyite/vulndata/SNAPSHOT` says which OVAL data the scanner used, and `ssh -G NAME` prints the settings ssh uses for a name.

```show
title: "What the scanner read, and what is installed"
text: "Simulated. Two ways to learn a server's sudo version. Arrows mean 'asks' or 'reports'."
simplifies: "No values are shown: comparing them is the ticket."
stage:
  nodes:
    you: {at: [60, 140], icon: "👤", label: "you"}
    scan: {at: [260, 40], icon: "🔍", label: "scan1, vuln-scan"}
    ssh: {at: [460, 40], icon: "🔑", label: "SSH"}
    srv: {at: [460, 240], icon: "🖥", label: "the server"}
    file: {at: [260, 240], icon: "🧾", label: "results file"}
  links:
    - you-scan
    - scan-ssh
    - ssh-srv
    - srv-file
    - you-file
    - you-srv
simulate:
  - caption: "vuln-scan logs in over SSH, once for each server on its list."
    send: [{path: [you, scan, ssh], label: "scan", color: "#1c7ed6"}]
  - caption: "OpenSCAP collects the installed versions and evaluates the definitions. The results file records the items and the system information."
    send: [{path: [ssh, srv, file], label: "items", color: "#1c7ed6"}]
  - caption: "Now ask the server directly, with rpm -q, and compare its answer with the results file, fact by fact. The first difference is where to look next. After a fix, scan again and compare once more."
    send: [{from: you, to: srv, label: "rpm -q", color: "#e8590c"}, {from: you, to: file, label: "xmllint", color: "#e8590c", at: 0.3}]
```

**Predict.** app1's own package database says one thing, and the report another. For each of the stories above, what would you expect to find in the results file?

**Task 3.** Make the nightly scan report app1 as app1 really is, without changing app2 and without weakening signature checking on app1.

When it's done, a run of `vuln-scan.service` writes an `app1-latest.xml` that agrees with a direct scan of app1. app1's repositories still have `gpgcheck=1`, and app2 still has the packages it started with. **scan1: run the nightly scan now** in **Tests** starts the service without waiting for 02:00.

## Summary

- Each ticket is about a chain, and what a person reported is only what the last hop shows.
- Follow the evidence from one end, and at every hop ask whether the thing is still there and still what it was. The first hop where the answer changes is where the fault is.
- When a tool shows nothing, there are three stories: it didn't happen, it wasn't collected, or it wasn't matched. Each needs a different fix.
- An empty answer never proves that nothing happened. Ask again with fewer conditions and read the raw file.
- Each tool answers one question at one hop, so choose the tool by the question.
- You closed three tickets by repairing what was broken, without switching off a control or changing what the design says to keep.
- A fix is finished when you have followed the whole chain once more from the start.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Chain | The path from where a thing is made to the tool that shows it | Concepts for this lab |
| Hop | One step in a chain, where you can look at the thing again | Concepts for this lab |
| Didn't happen | The source itself has no trace of the event | Concepts for this lab |
| Wasn't collected | The source has it, and a later hop doesn't | Concepts for this lab |
| Wasn't matched | The last store has it, and the question doesn't find it | Concepts for this lab |
| Dry run | Running a line through a pipeline without sending anything | Concepts for this lab |
| Rule counter | The number of packets that reached a rule and matched it | Part 2 |
| Packet trace | One line for each chain and rule a marked packet meets | Part 2 |
| Results file | What a scan collected, and each definition's result | Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check soc-troubleshooting
```

## Further consideration

1. Each ticket was raised by a person looking at the last hop of a chain. For each chain, which check at an earlier hop would have raised it sooner, and who would own that check?
2. Ticket 1 was "nothing in the SIEM". How would you notice a source going quiet automatically, as opposed to a source that sends something bad? Think of a rule that fires on silence.
3. What would you add to the IR playbook so that every containment step is verified by evidence (a counter, a capture, the C2's view), not by reading the rule?
4. A scan report is read by people who didn't run the scan. Which facts from the results file would you print on its first page, so that they can judge the report without repeating the scan?

## Reference

- [Grafana Alloy: loki.process](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.process/): `stage.json`, `stage.regex`, `stage.timestamp` and how a pipeline reads a line's time (Part 1).
- [Grafana Alloy: loki.source.file](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.source.file/): targets, the `filename` label, positions under `--storage.path` (Concepts, Part 1).
- [Grafana Alloy: loki.echo](https://grafana.com/docs/alloy/latest/reference/components/loki/loki.echo/): a component that prints the entries it receives, used by `alloy-try` (Concepts).
- [Grafana Loki 2.9: LogCLI](https://grafana.com/docs/loki/v2.9.x/query/logcli/): `query`, `instant-query`, `--since` and `--output=jsonl` (Concepts, Part 1).
- [Go package time, Layout](https://pkg.go.dev/time#pkg-constants): the reference time and the `-0700` offset element (Part 1).
- [Suricata: Eve JSON format](https://docs.suricata.io/en/latest/output/eve/eve-json-format.html): the `timestamp` field of an alert (Part 1).
- [Prometheus Alertmanager configuration](https://prometheus.io/docs/alerting/latest/configuration/): routes and receivers (Part 1).
- [nftables wiki: Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): which hooks a packet crosses, by its path (Part 2).
- [nftables wiki: Ruleset debug/tracing](https://wiki.nftables.org/wiki-nftables/index.php/Ruleset_debug/tracing): `meta nftrace set 1` and `nft monitor trace` (Part 2).
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): rules, counters, handles and `monitor` (Part 2).
- [tcpdump(1)](https://www.tcpdump.org/manpages/tcpdump.1.html): capturing on one interface (Part 2).
- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): OVAL evaluation, results files and the HTML report (Part 3).
- [ssh_config(5)](https://man.openbsd.org/ssh_config) and [ssh(1)](https://man.openbsd.org/ssh): ssh's settings, and `-G` to print the ones used for a name (Concepts, Part 3).
- [xmllint(1)](https://gnome.pages.gitlab.gnome.org/libxml2/xmllint.html): `--xpath` (Part 3).
- [rpm(8)](https://rpm.org/docs/4.19.x/man/rpm.8.html): `rpm -q` (Part 3).
