# Scope: from one alert to the whole incident

## Introduction

**The problem.** An escalated alert says that an attacker probably got in. The first urge is to act: block the address, wipe the server, reboot it. Acting before you know the edges of the incident is how responders warn an intruder without stopping them, or clean one machine while the attacker sits on another. **Scoping** comes first: which account the attacker had, since when, what they did with it, and which machines are involved.

**Where it came from.** `soc-reading-incident-response` tells how response teams began, after the Internet worm of 1988, and why the process is written down before any incident. This lab reads the traces the intruder left, and the clearest of them comes from sudo, the program that lets an account run commands as root. Bob Coggeshall and Cliff Spencer first wrote sudo around 1980 in the Department of Computer Science at the State University of New York at Buffalo, and Todd C. Miller has maintained public releases since 1994 ([Sudo: A brief history](https://www.sudo.ws/about/history/)). Concepts tells what it was designed to record, one command at a time.

**Where this lab fits.** This is the first of five labs in the `soc-incident` series of the Detect and respond module, and it starts where `soc-triage-queue` ends. The incident record IR-1 that you open here carries through `soc-incident-contain`, `soc-incident-evidence` and `soc-incident-eradicate-recover` to `soc-incident-lessons`.

## Before you start

- `soc-reading-incident-response`: events, alerts and incidents, the Respond categories of the Cybersecurity Framework (CSF) 2.0, severity and playbooks.
- `soc-triage-queue` ends where this lab starts: a Secure Shell (SSH) brute-force alert escalated as a suspected success.
- Basics assumed: what administrator (root) rights are, and that systemd starts services and timers.

## Scenario

The triage queue escalated one alert, SSHBruteForce for 203.0.113.66 against `srv1`, the company's public
web server. The note says the failures stopped, and a success is suspected. You are now the incident
handler. Before anyone blocks, wipes or reboots anything, you need the facts: which account, since when,
what the intruder did, and which machines are involved. You write them in the incident record IR-1.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the public web server in the demilitarized zone (DMZ): nginx, SSH; accounts `deploy` (the build pipeline) and `analyst` (the security team) | `eth1` `192.168.20.10/24` |
| `fw1` | Linux (Alpine) | the firewall and router; copies the DMZ link to `ids` | `br0` `203.0.113.1/24` (Internet), `eth2` `192.168.20.1/24` (DMZ), `eth4` `192.168.40.1/24` (the Security Operations Center (SOC) Local Area Network (LAN)) |
| `ids` | Linux (Alpine) | Suricata, an intrusion detection system (IDS), on fw1's copy of the DMZ link | `eth1` no address (sensor), `eth2` `192.168.40.20/24` |
| `siem` | Linux (Alpine) | the analyst's workstation: rsyslog, Loki, Alertmanager, Grafana; the playbook and the cases | `eth1` `192.168.40.10/24` |
| `mon1` | Linux (Alpine) | uptime monitoring: fetches srv1's home page every 30 seconds | `eth1` `192.168.40.30/24` |
| `sw1` | Linux bridge | the switch of the SOC LAN | none |
| `mallory` | Linux (Debian 13) | an attacker on the Internet | `eth1` `203.0.113.66/24` |
| `c2` | Linux (Alpine) | the attacker's server, waiting for calls on Transmission Control Protocol (TCP) port 8080 | `eth1` `203.0.113.99/24` |

> **What's real here.** The intrusion really happens when the lab starts, about a minute after deploy:
> `mallory` guesses `deploy`'s password over SSH, installs its foothold, the means to stay in, with `sudo` and keeps a session
> open. So every log line and time stamp you read is real. Two things are made safe: the "malware" is a
> renamed copy of `curl`, and `c2` is a small Python listener inside the lab.

## Concepts for this lab

### Scope: the questions before any action

**Scoping** finds the edges of an incident: what the attacker had, where and since when. It comes first
because every later step depends on it. Block one address when the attacker uses two, and you have warned
them without stopping them. The National Institute of Standards and Technology (NIST) puts it in CSF 2.0's
Respond (RS) Function as Incident Analysis (RS.AN): establish what has taken
place, and estimate the incident's magnitude (RS.AN-03, RS.AN-08).

NIST's incident response guide, Special Publication (SP) 800-61 Rev. 3, is frank about the second of
these. Determining an incident's magnitude is "often one of the most challenging aspects of incident
response", and it means looking for indicators of compromise and signs of persistence on the assets
known to be targeted and on other potential targets too. Skip it, or do it superficially, and the guide
warns that the incident may continue indefinitely on other targets without anyone knowing ([SP 800-61r3
§3.2, Table 3, RS.AN-08](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf)).

That is why the last question below asks about every host, not only the one that raised the alert.

Four questions make the scope:

| Question | Where to look on this network |
|---|---|
| which account? | srv1's journal: `sshd` writes every accepted and failed login |
| since when? | the first "Accepted" line for that account and address |
| what did it do? | `sudo` writes every command it runs as root to the journal; `systemctl` lists new timers |
| which hosts? | every log source in Loki, searched for the attacker's addresses |

### The journal and what sshd and sudo write

The systemd **journal** holds every service's log lines with precise times. `journalctl` reads it. `sshd`
logs one line per login attempt; `sudo` logs one line per command, saying who ran it, where and what:

```text
srv1 sudo[460]:   deploy : PWD=/home/deploy ; USER=root ; COMMAND=/usr/bin/install -m 755 /usr/bin/curl /usr/local/sbin/dbus-helper
```

Read it as: account `deploy`, in its home folder, ran `install` as `root`. This one line is the
intruder copying a program into a system folder under an innocent name.

That one-line-per-command record is part of what sudo is for. Its project describes it as letting an
administrator give certain users the ability to run some or all commands as root "while providing an
audit trail of the commands and their arguments", one command at a time rather than as a root shell
([Sudo: Introduction](https://www.sudo.ws/about/intro/)). On srv1 that design is what makes the
intruder's steps readable: they used deploy's own sudo rights, and sudo wrote each command down.

### Loki and LogQL

`srv1`, `fw1` and `ids` send their logs to `siem`, where Grafana Alloy ships them to **Loki**, a log store.
Each line carries labels: `job` (auth, syslog, firewall, suricata) and `host`. You query it with LogQL,
Loki's query language, from the command line with `logcli` or in Grafana's Explore view. Two shapes are
enough here:

| Query | Meaning |
|---|---|
| `{job="auth"} \|= "Accepted password"` | the lines of the stream `job="auth"` that contain the text |
| `count_over_time({...} [1h])` | how many matching lines in the last hour, per stream; `sum by (label)` adds streams up per label |

### Severity from a playbook

The team's playbook, `/root/playbooks/incident.md` on `siem`, has a severity table. You read it top to
bottom and take the **first row that is true**. That makes the severity a fact about the evidence, not a
mood, and the escalation that follows from it (who is called, how fast) is the same for every handler.

## Part 1 — Which account, since when, doing what

### See it

The intruder's program calls `c2` every 20 seconds. Watch it cross the DMZ link before you read a single
log line: it is still happening, which already says this is an incident.

```show
title: srv1 calling the attacker's server
text: "Each poll is an HTTP request to 203.0.113.99:8080 that c2 holds open for 15 seconds. Press Live and wait up to 20 seconds."
live:
  link: srv1:eth1
  filter: tcp port 8080
  label: poll to c2
  color: "#c92a2a"
```

```show
title: Which account, since when, from where
text: "Step through the logins in srv1's journal, as Task 1 reads them."
simplifies: "Six lines from this lab's run, with the source port, ssh2 and the key's fingerprint cut; the sudo lines and who are described in the text below."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "soc-incident-scope, Task 1 on srv1 (journalctl)"}
simulate:
  - caption: "journalctl -u ssh keeps only the SSH service's lines; -g keeps the Failed and Accepted ones. Four wrong passwords for deploy, all from 203.0.113.66."
    run:
      cmd: journalctl -u ssh -g "Accepted|Failed" -o short-iso --no-pager | head -12
      out: |
        2026-12-18T05:01:14+00:00 srv1 sshd-session[372]: Failed password for deploy from 203.0.113.66
        2026-12-18T05:01:21+00:00 srv1 sshd-session[375]: Failed password for deploy from 203.0.113.66
        2026-12-18T05:01:26+00:00 srv1 sshd-session[378]: Failed password for deploy from 203.0.113.66
        2026-12-18T05:01:32+00:00 srv1 sshd-session[381]: Failed password for deploy from 203.0.113.66
      hl: {"Failed password for deploy from 203.0.113.66": warn}
  - caption: "The fifth try is right: the first successful login, at 05:01:36. This is the most important time in the record; everything after it is what you investigate and undo."
    run:
      out: "2026-12-18T05:01:36+00:00 srv1 sshd-session[384]: Accepted password for deploy from 203.0.113.66"
      hl: {"Accepted password for deploy": bad, "2026-12-18T05:01:36+00:00": info}
  - caption: "Three seconds later the same address logs in with a public key. deploy had none: the intruder added its own, so it no longer needs the password. The line ends with the key's fingerprint, SHA256:W0VG…."
    run:
      out: "2026-12-18T05:01:39+00:00 srv1 sshd-session[452]: Accepted publickey for deploy from 203.0.113.66"
      hl: {"Accepted publickey for deploy": bad}
```

### Do it

**Task 1.** Find the account, the source address and the first successful login on `srv1`, and what the
account ran. Write them in `/root/cases/IR-1.md` on `siem`.

Start on `srv1` with the logins:

```bash on:srv1
journalctl -u ssh -g "Accepted|Failed" -o short-iso --no-pager | head -12
```

| Part | Meaning |
|---|---|
| `-u ssh` | only the SSH service's lines (Debian calls the unit `ssh`) |
| `-g "Accepted\|Failed"` | only lines matching this pattern (a regular expression; `\|` is "or") |
| `-o short-iso` | time stamps in International Organization for Standardization (ISO) 8601 form, with date and offset |
| `--no-pager`, `head -12` | print straight out, first 12 lines |

```text
2026-12-18T05:01:14+00:00 srv1 sshd-session[372]: Failed password for deploy from 203.0.113.66 port 45432 ssh2
2026-12-18T05:01:21+00:00 srv1 sshd-session[375]: Failed password for deploy from 203.0.113.66 port 45448 ssh2
2026-12-18T05:01:26+00:00 srv1 sshd-session[378]: Failed password for deploy from 203.0.113.66 port 43186 ssh2
2026-12-18T05:01:32+00:00 srv1 sshd-session[381]: Failed password for deploy from 203.0.113.66 port 43198 ssh2
2026-12-18T05:01:36+00:00 srv1 sshd-session[384]: Accepted password for deploy from 203.0.113.66 port 59638 ssh2
2026-12-18T05:01:39+00:00 srv1 sshd-session[452]: Accepted publickey for deploy from 203.0.113.66 port 59662 ssh2: ED25519 SHA256:W0VGHqdpJm9nwj9sT/P58bo7P8YFHf4Yxv0k0Xbj9tI
```

Your times are the ones from your lab's start. Four wrong passwords, then the fifth is right. Three
seconds later the same address logs in with a **public key**: the intruder has added its own key, so it
no longer needs the password. Note the key's fingerprint (`SHA256:W0VG…`); you will match it in
`soc-incident-eradicate-recover`.

Now what the account did as root:

```bash on:srv1
journalctl _COMM=sudo -o short-iso --no-pager | grep COMMAND
who
```

`_COMM=sudo` selects lines written by the program `sudo`. You will see `install` of `/usr/bin/curl` as
`/usr/local/sbin/dbus-helper`, two `tee` commands writing `dbus-helper.service` and `dbus-helper.timer`,
`daemon-reload` and `enable --now dbus-helper.timer`. `who` shows `deploy` still logged in from
203.0.113.66.

Open the record on `siem` with your own times (Coordinated Universal Time (UTC), to the second, ending in `Z`):

```bash on:siem
cat > /root/cases/IR-1.md <<'MD'
# IR-1: srv1 compromised through the deploy account

- Opened from: SOC-1 (SSHBruteForce, escalated)
- Account: deploy
- Source: 203.0.113.66
- First login: 2026-12-18T05:01:36Z
- What it ran: added an SSH key, installed /usr/local/sbin/dbus-helper and dbus-helper.timer with sudo
MD
```

### What happened

The guesser needed five tries, about 22 seconds in this lab. OpenSSH 10 also has a per-address penalty
(`PerSourcePenalties`) that refuses an address for a while after failures; spaced a few seconds apart,
four failures stayed under it here. Once in, the intruder did what intruders usually do first:
**persistence**, a way back in that doesn't depend on the stolen password (the key), and a way to run
code on a schedule (a systemd timer). MITRE's `ATT&CK` knowledge base names these steps `T1110` Brute Force, `T1098.004`
SSH Authorized Keys and `T1053.006` Systemd Timers.

The first successful login is the most important time in the record. Everything before it is an attempt;
everything after it is what you must investigate and undo.

```quiz
question: "srv1's journal shows 'Accepted publickey for deploy' three seconds after the password success. What does it tell you?"
choices:
  - text: "The intruder added a key and now logs in without the password"
    correct: true
    why: "deploy had no key before; a key login from the same address seconds later means one was added. Changing the password won't stop it."
  - text: "The real owner of deploy logged in at the same time"
    why: "From 203.0.113.66, the guessing address, three seconds later? The source address ties it to the intruder."
  - text: "sshd retried the password login with a key automatically"
    why: "sshd doesn't invent keys; a public key login means a matching key is in authorized_keys."
```

## Part 2 — Which hosts, and how bad

### The idea

One server compromised is one problem; the same intruder on three servers is a different incident. Search
every log source for the attacker's two addresses, 203.0.113.66 (logins) and 203.0.113.99 (the calls out).

```show
title: Widening the scope, one source at a time
text: Step through the searches that decide which hosts are in the incident.
start:
  ports:
    srv1:eth1: {text: compromised, tone: bad}
tables:
  "IR-1 hosts":
    columns: [host, evidence, in scope]
    rows:
      - [srv1, "deploy login from .66", "yes"]
simulate:
  - caption: "srv1's own journal put srv1 in scope: deploy logged in from 203.0.113.66."
  - caption: "ids sees the DMZ link. Its events show 203.0.113.66 talking only to 192.168.20.10, srv1."
    send: [{path: [mallory, fw1, srv1], label: "SSH from .66", color: "#c92a2a"}]
    tables: {"IR-1 hosts": {set: [[ids view, ".66 → srv1 only", "-"]]}}
  - caption: "And 203.0.113.99 talks only with srv1: no other DMZ host calls the C2 server."
    send: [{path: [srv1, fw1, c2], label: "poll .99", color: "#c92a2a"}]
    tables: {"IR-1 hosts": {set: [[ids view 2, ".99 ↔ srv1 only", "-"]]}}
  - caption: "The SOC LAN hosts send their traffic through fw1, but ids watches only the DMZ link, so for them the IDS can't say. That gap goes in the record, not under the carpet."
    tables: {"IR-1 hosts": {set: [[siem, mon1, "not seen by ids"]]}}
  - caption: "Result: srv1 is the only host with evidence. The record says so, with what was searched."
    tables: {"IR-1 hosts": {del: [ids view, ids view 2, siem], set: [[srv1, "login, sudo, C2 polls", "yes"]]}}
```

### Do it

**Task 2.** Search Loki for both attacker addresses, set the scope and the severity, and add them to the
record.

On `siem`, count every line that mentions either address, per source:

```bash on:siem
logcli instant-query --quiet 'sum by (job, host) (count_over_time({job=~".+"} |~ "203.0.113.(66|99)" [1h]))' | jq -c '.[] | [.metric, .value[1]]'
```

| Part | Meaning |
|---|---|
| `instant-query` | one answer for now, not a series over time |
| `{job=~".+"}` | every stream whose job label matches "anything": all sources |
| `\|~ "203.0.113.(66\|99)"` | keep lines matching this regular expression |
| `[1h]`, `count_over_time` | count those lines over the last hour |
| `sum by (job, host)` | one total per source |
| `jq -c` | print each result on one line |

Then ask the IDS who talked to whom:

```bash on:siem
logcli instant-query --quiet 'sum by (src_ip, dest_ip) (count_over_time({job="suricata"} | json | src_ip=~"203.0.113.(66|99)" or dest_ip=~"203.0.113.(66|99)" [1h]))' | jq -c '.[] | [.metric, .value[1]]'
```

```text
[{"dest_ip":"192.168.20.10","src_ip":"203.0.113.66"},"21"]
[{"dest_ip":"192.168.20.10","src_ip":"203.0.113.99"},"2"]
[{"dest_ip":"203.0.113.99","src_ip":"192.168.20.10"},"4"]
```

`| json` turns each Suricata event's fields into labels, so you can filter on `src_ip` and `dest_ip`. Every
pair has `192.168.20.10` on one side. The counts are events (flows, alerts, Hypertext Transfer Protocol (HTTP) requests), not packets.

Now read the playbook and take the first true row:

```bash on:siem
cat /root/playbooks/incident.md
```

Row 1 needs data confirmed stolen or more than one server: neither is shown. Row 2: "an administrator
(root or sudo) account used by the attacker, or an active command-and-control channel". Both are true.
Add the scope and the severity:

```bash on:siem
echo '- Hosts: srv1' >> /root/cases/IR-1.md
echo '- Severity: 2 (High)' >> /root/cases/IR-1.md
cat /root/cases/IR-1.md
```

### What happened

You turned an alert about one address into an incident with edges: one account, one host, one external
server, a start time and a severity. Severity 2 tells you, from the playbook, what happens next: call the
incident manager and contain within an hour, without powering off. In [Alertmanager](web:siem:9093) you
can also see the IDSAlert for srv1's polls, the second alert this incident produced.

```quiz
question: "The IDS shows only srv1 talking to 203.0.113.99. Why should the record still say what the IDS can't see?"
choices:
  - text: "The IDS watches only the DMZ link; a SOC LAN host calling the same address wouldn't appear there"
    correct: true
    why: "No evidence is not evidence of absence when the sensor doesn't cover that path. Saying so tells the next person where to look."
  - text: "Because Loki keeps only an hour of logs"
    why: "The query asked for one hour; the limit is the sensor's position, not the store."
  - text: "It shouldn't: the IDS sees everything that crosses fw1"
    why: "It sees fw1's copy of eth2, the DMZ link, only."
```

## Summary

- Scoping comes before any action, because every later step depends on knowing which account, since
  when, what was done and which hosts.
- The journal answers the first three questions: the SSH service writes every login, and sudo writes
  every command it ran as root.
- You found four wrong passwords, a fifth that worked, and three seconds later a login with a key the
  intruder had added.
- The first successful login splits the record: what came before is an attempt, and what came after must
  be investigated and undone.
- The intruder left two kinds of persistence: a key that outlives a password change, and a timer that
  runs a program every 20 seconds.
- You searched every log source for both attacker addresses, and only one server talked to them.
- Severity is the first true row of the playbook's table, so it is a fact about the evidence and not a
  mood.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Scoping | Finding the edges of an incident: what the attacker had, where and since when | Concepts for this lab |
| Journal | systemd's store of every service's log lines, with precise times | Concepts for this lab |
| LogQL | Loki's query language | Concepts for this lab |
| Severity | The first true row of the playbook's table, which also sets the escalation | Concepts for this lab |
| Persistence | A way back in, or a way to keep running, that doesn't depend on the stolen password | Part 1 |
| Fingerprint | A short identifier of a key, used to match it later | Part 1 |
| Command-and-control channel | The intruder's program calling a server the attacker runs | Part 2 |
| Incident record | The file with the account, source, first login, scope and severity | Part 1 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check soc-incident-scope
```

## Security lens

- The intruder's first moves, a key and a timer, are exactly what lets it survive a password change. Watch
  `journalctl -u ssh -g "Accepted publickey"` for accounts that never used keys before.
- Every `sudo` command is in the journal; an intruder with root can also delete journal lines. That is why
  `srv1` sends its logs to `siem` as they happen: `grep sudo /var/log/remote/srv1/auth.log` on `siem` still has them.
- Scoping reads only; it never logs in as the attacker's account or runs the dropped program. Running it
  could tell the attacker you are there.

## Further consideration

1. The playbook's first true row decides the severity. What would you do if the evidence later showed a
   second server: who changes the severity, and who must be told?
2. The intruder could see you investigating: your `analyst` login is in `who` too. When does the risk of
   tipping the attacker off outweigh the value of more scoping before containment?

## Reference

- [NIST CSWP 29, CSF 2.0](https://nvlpubs.nist.gov/nistpubs/CSWP/NIST.CSWP.29.pdf): RS.AN-03, RS.AN-08, RS.MA-03 and RS.MA-04 (Concepts, Part 2)
- [NIST SP 800-61 Rev. 3](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf): incidents, severity guidelines in policy, playbooks (§1, §2.3)
- [journalctl(1)](https://manpages.debian.org/trixie/systemd/journalctl.1.en.html) and [systemd.journal-fields(7)](https://manpages.debian.org/trixie/systemd/systemd.journal-fields.7.en.html): `-u`, `-g`, `-o short-iso`, `_COMM=` (Part 1)
- [NIST SP 800-61 Rev. 3, PDF](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf), §3.2, Table 3, RS.AN-08: magnitude as one of the most challenging aspects, looking on known and other potential targets, and the risk of underestimating it (Concepts)
- [Sudo, Introduction](https://www.sudo.ws/about/intro/): delegating root to certain users while providing an audit trail of commands and arguments, per command (Concepts)
- [Sudo, A brief history of sudo](https://www.sudo.ws/about/history/): Bob Coggeshall and Cliff Spencer,
  around 1980, SUNY/Buffalo; Todd C. Miller's public release in 1994 (Introduction)
- [sudo(8) and sudoers(5), logging](https://www.sudo.ws/docs/man/sudoers.man/#Log_format): the log line's fields (Concepts)
- [sshd_config(5), PerSourcePenalties](https://manpages.debian.org/trixie/openssh-server/sshd_config.5.en.html): the per-address penalty (Part 1)
- [Grafana Loki, LogQL log queries](https://grafana.com/docs/loki/v2.9.x/query/log_queries/) and [metric queries](https://grafana.com/docs/loki/v2.9.x/query/metric_queries/): `|=`, `|~`, `| json`, `count_over_time`, `sum by` (Part 2)
- [logcli](https://grafana.com/docs/loki/v2.9.x/query/logcli/): `instant-query` (Part 2)
- [MITRE ATT&CK T1110 Brute Force](https://attack.mitre.org/techniques/T1110/), [T1098.004 SSH
  Authorized Keys](https://attack.mitre.org/techniques/T1098/004/), [T1053.006 Systemd
  Timers](https://attack.mitre.org/techniques/T1053/006/): the intruder's steps (Part 1)
