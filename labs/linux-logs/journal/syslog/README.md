# Syslog files and a log server with rsyslog

## Before you start

- `logs-journal-journalctl`: priorities, facilities and `logger`.
- `systemd-units-services`: `enable`, `start` and `--now`.

## Scenario

Two requests reach you:

- The accounting team's old reporting tool reads billing's messages from a plain text file, `/var/log/billing.log`. Nobody wants to rewrite the tool.
- The auditors want every server's logs copied to the log server, `ws1`, as they happen. Then a problem on `srv1`, or an intruder deleting its logs, can't erase the record.

Both are jobs for **rsyslog**, the syslog daemon Debian packages. (A daemon is a program that runs in the background as a service.) It is installed on `srv1` but turned off.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation, and the office's log server (rsyslog on User Datagram Protocol (UDP) port 514) | `eth1` `192.168.1.20/24` |

> **What's real here.** rsyslog, journald and the network between `srv1` and `ws1` are real: the messages you forward cross the link as real packets, and **Capture** shows them. Three things are staged or changed for the lab:
>
> - `billing` is a small script the lab installed. Every 10 seconds it sends one made-up line, "invoice … sent", the way many older programs log.
> - `ws1` was set up as a log server when the lab started: its rsyslog already listens on UDP port 514. On a real network you would configure that yourself.
> - Two lines of `srv1`'s `/etc/rsyslog.conf` differ from Debian's, because `srv1` is a container on the lab's shared virtual machine (VM). The module that reads the kernel's messages is off, because the kernel is the VM's, shared by every lab. And log files belong to the group `root` instead of `adm`, because the VM's security profile for `rsyslogd` doesn't let it change a file's group. A real Debian server keeps both.

## Concepts for this lab

The primer, `logs-primer`, explains syslog, rsyslog's rules and how journald hands messages on. This lab needs three ideas from it.

### Syslog: an older, simpler way

**The plain idea.** Before the journal, Unix programs logged through **syslog**. A program hands a line of text to a daemon, labeled with two things: a **facility**, saying which part of the system it comes from, and a **priority**, saying how serious it is. The daemon writes the line to text files or sends it on to another machine.

**Facilities.** Request for Comments (RFC) 5424 (§6.2.1) fixes the facility numbers and describes each in words. The short names rsyslog's rules use come from the C library's `<syslog.h>`, as syslog(3) lists them (`LOG_KERN`, `LOG_AUTH` and so on). The ones you'll meet:

| Number | Name | For |
|---|---|---|
| 0 | `kern` | the kernel |
| 1 | `user` | ordinary programs |
| 2 | `mail` | the mail system |
| 3 | `daemon` | system daemons |
| 4 | `auth` | security and logins |
| 9 | `cron` | the clock daemon |
| 16–23 | `local0`–`local7` | whatever you choose |

**One number for both.** When a message travels to the daemon or across the network, it starts with a **priority value** in angle brackets: facility × 8 + priority. For example `daemon.info` is 3 × 8 + 6 = `<30>`.

### The journal and rsyslog together

**The plain idea.** On Debian 13 you don't choose between them. journald takes in every message first and stores it. It can then hand a copy to rsyslog, which writes text files.

**How the copy travels.** Programs still write syslog messages to `/dev/log`. On `srv1`, `/dev/log` is a link to `/run/systemd/journal/dev-log`, a socket journald reads: a socket is a mailbox one program writes into and another reads from. journald stores the message. Debian sets `ForwardToSyslog=yes` (in `/usr/lib/systemd/journald.conf.d/syslog.conf`), so journald also passes a copy to a second socket, `/run/systemd/journal/syslog`, for a syslog daemon to read (journald.conf(5)).

**Who starts rsyslog.** systemd opens that second socket itself, as the unit `syslog.socket`. When a message arrives, the socket starts `syslog.service`. That name is an alias: each syslog daemon claims it when it is enabled (systemd: "Writing syslog daemons which cooperate nicely with systemd"). Part 1 shows what happens when nobody has claimed it.

**Why rsyslog at all.** Debian 12 stopped installing rsyslog by default, because the journal does the job on most systems (Debian 12 release notes, 5.1.7). You install it when you need text files that other tools read, or forwarding to a log server.

### rsyslog's rules

**The plain idea.** rsyslog's rules are a sorting list: "messages like this go there". `/etc/rsyslog.conf` and the files in `/etc/rsyslog.d/*.conf` hold them.

Each rule is a **selector**, then an **action** (rsyslog.conf(5)). The selector is `facility.priority`:

| Selector | Matches |
|---|---|
| `local3.*` | every priority of `local3` |
| `mail.err` | `mail` at `err` or more serious |
| `*.*;auth,authpriv.none` | everything, except the facilities `auth` and `authpriv` |

The action says where a matching message goes:

| Action | Means |
|---|---|
| `/var/log/billing.log` | append it to that file |
| `@host:port` | send it over UDP |
| `@@host:port` | send it over the Transmission Control Protocol (TCP) |

rsyslog checks a message against every rule, so it may land in several files.

## Part 1 — Turning rsyslog on

### The idea

**Why.** While rsyslog is off, journald's copies go to a socket nobody reads, and no text file is written. Turning rsyslog on gives the copies a reader.

**How.** The card follows one `billing` message before and after rsyslog runs. Its label, `<158>`, is the priority value: `local3` is facility 19, `info` is priority 6, and 19 × 8 + 6 = 158.

```show
title: "From a program to /var/log/syslog"
text: "Step through a message's path once rsyslog runs."
simplifies: "The socket activation by syslog.socket is one hop."
stage:
  nodes:
    prog: {at: [40, 140], icon: "⚙", label: "billing"}
    journald: {at: [230, 140], kind: server, label: "systemd-journald"}
    rsyslog: {at: [430, 140], kind: server, label: "rsyslogd"}
    files: {at: [600, 140], icon: "▤", label: "/var/log/syslog"}
  links:
    - prog-journald
    - journald-rsyslog
    - rsyslog-files
start:
  ports:
    journald:rsyslog: {text: "no listener", tone: warn}
simulate:
  - caption: "billing writes to /dev/log. journald stores the message in the journal, as it always does. <158> is local3.info: 19 × 8 + 6."
    send: [{from: prog, to: journald, label: "<158> billing: invoice …"}]
  - caption: "journald forwards a copy to /run/systemd/journal/syslog. While rsyslog is off, nobody reads it."
    send: [{from: journald, to: rsyslog, label: "copy", color: "#868e96"}]
  - caption: "Enabled and started, rsyslogd reads the socket and writes each line to the files its rules name."
    ports: {journald:rsyslog: {text: "rsyslog reads", tone: ok}}
    send: [{from: journald, to: rsyslog, label: "copy"}, {from: rsyslog, to: files, label: "append", at: 0.5, color: "#2b8a3e"}]
```

Look before you change anything:

```bash on:srv1
ls /var/log/
systemctl status rsyslog --no-pager | head -3
systemctl start rsyslog
journalctl -u syslog.socket -n 2 -o cat --no-pager
```

1. `ls /var/log/`: the log files and folders that exist now.
2. `systemctl status rsyslog --no-pager | head -3`: rsyslog's state. `head -3` keeps the first three lines.
3. `systemctl start rsyslog`: try to start it without enabling it.
4. `journalctl -u syslog.socket -n 2 -o cat`: the socket unit's two newest messages, text only.

```text
README  alternatives.log  apt  btmp  dpkg.log  journal  lastlog  nginx  orders  private  runit  sysstat  wtmp
○ rsyslog.service - System Logging Service
     Loaded: loaded (/usr/lib/systemd/system/rsyslog.service; disabled; preset: enabled)
     Active: inactive (dead)
A dependency job for rsyslog.service failed. See 'journalctl -xe' for details.
syslog.socket: Socket service syslog.service not loaded, refusing.
Failed to listen on syslog.socket - Syslog Socket.
```

(`ls` prints the names in columns; they are on one line here.) Read it in order:

- **The `ls` line** has no `syslog` file. On a modern Debian server you read logs with `journalctl`, and nothing writes `/var/log/syslog` until rsyslog runs.
- **`Loaded: … disabled`** means rsyslog won't start at boot. `preset: enabled` is only the distribution's suggested default (systemd.preset(5)); the actual state is `disabled`.
- **`Active: inactive (dead)`** means it isn't running now.
- **"A dependency job … failed"** is the plain `start` failing.
- **The two `syslog.socket` lines** say why. `rsyslog.service` needs `syslog.socket`, and the socket wants to start `syslog.service`, which doesn't exist: no syslog daemon has claimed the name.

**Predict.** What will `systemctl enable rsyslog` create, besides the usual link in `multi-user.target.wants`?

**Task 1.** Enable and start rsyslog, then send a test line and find it:

```bash on:srv1
systemctl enable --now rsyslog
logger -t probe "rsyslog is on"
tail -3 /var/log/syslog
```

1. `systemctl enable --now rsyslog`: enable rsyslog for every boot, and with `--now` start it straight away.
2. `logger -t probe "rsyslog is on"`: send a test line tagged `probe`.
3. `tail -3 /var/log/syslog`: the file's last three lines.

### What happened

```text
Created symlink '/etc/systemd/system/syslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/rsyslog.service' → '/usr/lib/systemd/system/rsyslog.service'.
2026-12-15T17:25:29.732554+00:00 srv1 ledger[186]: batch 4476 posted
2026-12-15T17:25:29.875804+00:00 srv1 billing: invoice 884 sent
2026-12-15T17:25:30.002832+00:00 srv1 probe: rsyslog is on
```

**The two links.** `enable` made two symbolic links (names that point at another file). The first is the alias: `syslog.service` now points at rsyslog's unit. The second is the usual link that starts rsyslog at boot. From now on the socket and the daemon start together.

**The file.** Each line of `/var/log/syslog` has four parts. Take the last one:

| Part | Here | Means |
|---|---|---|
| time | `2026-12-15T17:25:30.002832+00:00` | date, `T`, the time to the microsecond, and the offset from Coordinated Universal Time (UTC), here none |
| host | `srv1` | the machine that logged it |
| tag | `probe:` | the program's tag, with its process number in brackets when it sent one, as `ledger[186]` did |
| message | `rsyslog is on` | the text |

The file holds every service's lines, `ledger`'s output and `billing`'s syslog messages alike, because journald forwards all of them. If your test line is missing, send another after a few seconds: a message sent while the daemon is still starting can be lost.

```quiz
question: "journalctl already has every message. What does running rsyslog add on this server?"
choices:
  - text: "Plain text files for tools that read them, and a way to send messages to another machine"
    correct: true
    why: "Those are the two reasons this lab turns it on."
  - text: "It stops journald from storing anything"
    why: "journald keeps storing everything; rsyslog gets copies."
  - text: "Messages that journald would otherwise miss"
    why: "Programs log to journald's /dev/log; rsyslog sees only what journald forwards."
```

## Part 2 — A file of its own for one facility

### The idea

**Why.** `billing` logs with facility `local3`, which no rule of Debian's names. So its lines only reach the catch-all, `/var/log/syslog`, mixed with everything else. The accounting tool wants them in a file of their own.

**How.** A rule of your own in `/etc/rsyslog.d/` gives them one. The card shows rsyslog checking one `local3` message against the rules.

```show
title: "One message, two rules"
text: "Step through Part 2 on srv1: one billing message, the rules rsyslog checks it against, and the files it lands in."
simplifies: "From this lab's run; Debian's other rules (auth.log, cron.log, kern.log, mail.log, user.log) don't match local3 and are left out."
scene: {type: table, from: "logs-journal-syslog Part 2 on srv1: journalctl -o verbose, rsyslog.d, billing.log (this lab's run)"}
tables:
  "billing's message":
    columns: [field, value, means]
    rows:
      - [MESSAGE, invoice 884 sent, the text]
      - [SYSLOG_FACILITY, "19", local3]
      - [PRIORITY, "6", info]
  "rsyslog's rules":
    columns: [selector, writes to, "matches local3.info?"]
    rows:
      - ["*.*;auth,authpriv.none", /var/log/syslog, "…"]
simulate:
  - caption: "journalctl -o verbose shows billing's facility and priority as numbers: 19 is local3, 6 is info. So rsyslog sees a local3.info message."
    mark: {"billing's message": {SYSLOG_FACILITY: info, PRIORITY: info}}
  - caption: "Debian's catch-all rule: every facility and priority (*.*) except auth and authpriv. local3.info matches, so every billing line lands in /var/log/syslog."
    tables: {"rsyslog's rules": {set: [["*.*;auth,authpriv.none", /var/log/syslog, "yes"]]}}
    mark: {"billing's message": {SYSLOG_FACILITY: null, PRIORITY: null}, "rsyslog's rules": {"*.*;auth,authpriv.none": ok}}
  - caption: "Task 2 adds local3.* in /etc/rsyslog.d/50-billing.conf: every local3 message, whatever its priority. After a restart, billing.log gets its first line: invoice 885 sent."
    tables: {"rsyslog's rules": {set: [["local3.*", /var/log/billing.log, "yes"]]}}
    mark: {"rsyslog's rules": {"local3.*": ok}}
  - caption: "The catch-all still matches too: grep -c billing /var/log/syslog counts 2 lines. rsyslog doesn't stop at the first rule that matches; every matching rule writes its own copy."
    mark: {"rsyslog's rules": {"*.*;auth,authpriv.none": ok, "local3.*": ok}}
```

Check the facility first, in the journal:

```bash on:srv1
journalctl -t billing -n 1 -o verbose --no-pager | grep -E 'PRIORITY|SYSLOG_FACILITY|MESSAGE'
```

This prints every field of `billing`'s newest entry (`-t billing -n 1 -o verbose`) and keeps three of them (`grep -E`, where `|` means "or").

```text
    PRIORITY=6
    SYSLOG_FACILITY=19
    MESSAGE=invoice 884 sent
```

Facility 19 is `local3` (16 + 3), and priority 6 is `info`. So the selector to use is `local3`.

**Predict.** `/var/log/billing.log` doesn't exist yet. After you add the rule and restart rsyslog, who creates the file, and how long might you wait for its first line?

**Task 2.** Send `local3` to `/var/log/billing.log`, restart rsyslog, and wait for `billing`'s next line (it writes every 10 seconds):

```bash on:srv1
echo 'local3.*    /var/log/billing.log' > /etc/rsyslog.d/50-billing.conf
systemctl restart rsyslog
sleep 11; cat /var/log/billing.log
grep -c billing /var/log/syslog
```

1. `echo 'local3.*    /var/log/billing.log' > …50-billing.conf`: write the rule into a new file. The spaces between selector and action are only for reading.
2. `systemctl restart rsyslog`: rsyslog reads its rules only when it starts.
3. `sleep 11; cat /var/log/billing.log`: wait 11 seconds, a little more than `billing`'s 10, then print the file.
4. `grep -c billing /var/log/syslog`: count the lines in the catch-all that mention `billing`. `-c` prints a count instead of the lines.

### What happened

```text
2026-12-15T17:25:39.877936+00:00 srv1 billing: invoice 885 sent
2
```

rsyslog created `billing.log` itself and wrote the line. The line came within `billing`'s 10 seconds, which is why the task waits 11.

The `2` says `billing`'s lines are still in `/var/log/syslog` too: every rule that matches gets the message.

To keep them out of other files, use `stop` as an action. It discards a message, so no later rule sees it (rsyslog.conf(5), "Discard"). A second line, `local3.* stop`, after yours would do it. That works because `rsyslog.conf` includes `/etc/rsyslog.d/*.conf` before its own rules, so your file comes before Debian's catch-all.

```quiz
question: "Which selector sends mail messages at warning or worse to a file, but not mail's info and debug lines?"
choices:
  - text: "mail.warning"
    correct: true
    why: "A priority in a selector means that priority and every more serious one."
  - text: "mail.*"
    why: "That is every priority, info and debug included."
  - text: "*.warning"
    why: "That is warning or worse from every facility, not just mail."
```

## Part 3 — Copies to the log server

### The idea

**Why.** A log kept only on `srv1` can be lost with `srv1`, or edited by whoever breaks in. A copy on another machine, made as each line is written, survives both.

**How.** `ws1` already runs rsyslog listening on UDP port 514 (the `imudp` input module, set up in its `/etc/rsyslog.d/10-receive.conf`). `srv1` only needs a rule that sends everything there.

UDP sends each line as one packet and never hears back whether it arrived. That makes it simple and cheap, and the live card shows the cost.

```show
title: "Syslog over UDP, from srv1 to ws1, live"
text: "Live: after Task 3, every line srv1 logs crosses this link. Simulate shows two kinds of message on their way; UDP has no acknowledgment, so a lost packet is a lost line."
live:
  link: srv1:eth1
  filter: Syslog
simulate:
  - {from: srv1, to: ws1, label: "<30> ledger: batch … posted", color: "#1c7ed6", every: 2, count: 3}
  - {from: srv1, to: ws1, label: "<158> billing: invoice … sent", color: "#2b8a3e", at: 1, count: 1}
```

**Predict.** How will `ws1` know that a line came from `srv1` and not from itself?

**Task 3.** Forward everything from `srv1` to `ws1` over UDP, then look on `ws1`. In the **Capture** panel, the **Syslog** preset on `srv1:eth1` shows the packets:

```bash on:srv1
echo '*.*    @192.168.1.20:514' > /etc/rsyslog.d/90-forward.conf
systemctl restart rsyslog
```

- `*.*`: every facility, every priority.
- `@192.168.1.20:514`: send over UDP (one `@`) to `ws1`'s address, port 514.

```bash on:ws1
grep ' srv1 ' /var/log/syslog | tail -3
```

This keeps the lines of `ws1`'s own syslog file that contain ` srv1 ` (with a space on each side, so only the host-name column matches) and shows the last three.

### What happened

```text
2026-12-15T17:25:53+00:00 srv1 ledger[186]: batch 4467 posted
2026-12-15T17:25:55+00:00 srv1 ledger[186]: batch 4468 posted
2026-12-15T17:25:57+00:00 srv1 ledger[186]: batch 4469 posted
```

Each line carries the sender's host name, `srv1`. That is how one file on the log server keeps many servers apart. A capture on `srv1`'s link showed what travels:

```text
17:25:47.752243 IP 192.168.1.10.55062 > 192.168.1.20.514: SYSLOG daemon.info, length: 55
        <30>Dec 15 17:25:47 srv1 ledger[186]: batch 4464 posted
```

| Part | Here | Means |
|---|---|---|
| time | `17:25:47.752243` | when the packet crossed the link |
| from | `192.168.1.10.55062` | `srv1`'s address, then the port it sent from |
| to | `192.168.1.20.514` | `ws1`'s address, port 514 |
| decoded | `SYSLOG daemon.info` | the capture tool read the priority value: facility `daemon`, priority `info` |
| length | `55` | the size of the syslog text in bytes: the second line, 55 characters |
| text | `<30>Dec 15 17:25:47 srv1 …` | the priority value, the time, the host, the tag and the message |

`<30>` is `daemon.info` (3 × 8 + 6): a service's printed output gets facility `daemon`.

The time has no fractions of a second. The forwarded line uses syslog's older, traditional format, and `ws1` writes the time it was given, so the lines on `ws1` show whole seconds.

The batch numbers follow on: 4464 crossed at 17:25:47, and `ledger` logs every 2 seconds, so 4467 arrived at 17:25:53.

UDP (RFC 5426) is simple and cheap, but a full queue or a lost packet loses the line without a trace. `@@` uses TCP, which notices losses, and rsyslog can encrypt TCP with TLS (Transport Layer Security).

```quiz
question: "srv1 forwards with @192.168.1.20:514, and ws1 is down for ten minutes. What happens to those ten minutes of messages on ws1?"
choices:
  - text: "They are lost there: UDP sends without knowing whether anyone receives"
    correct: true
    why: "Nothing acknowledges UDP datagrams; srv1 keeps its own copies in its journal and files."
  - text: "rsyslog on srv1 keeps them and sends them when ws1 comes back"
    why: "A queued, retrying action is possible, but over TCP with queue settings, not with plain @."
  - text: "srv1 stops logging until ws1 answers"
    why: "Local logging goes on; only the copy for ws1 is lost."
```

## Verify

```console
labctl check logs-journal-syslog
```

The **Checks** panel runs the same checks.

## Security lens

- A log server is the copy an intruder on `srv1` can't edit. Make sure only the log server's administrators can change it, and that its clock is right.
- Plain syslog, UDP or TCP, has no authentication: anyone who can reach port 514 on `ws1` can write lines that claim to come from `srv1`. Limit who may send with a firewall, or use TLS with certificates.
- Logs cross the network in clear text with `@` and `@@`. If they hold anything private, encrypt the transport.
- A log server that anyone can flood fills its disk. Size its storage, and rotate its files (lab 4).

## Further consideration

1. `ws1` writes `srv1`'s lines into its own `/var/log/syslog`, mixed with its own. How would you give each sending server its own file on the log server, and why might you want that?
2. The journal can also be sent to another machine with systemd's own tools, keeping every field. What would you gain, and what would you lose against syslog, which every network device and appliance speaks?

## Reference

- [RFC 5424](https://www.rfc-editor.org/rfc/rfc5424): facility numbers, the priority value facility × 8 + severity (Concepts, Parts 1–3)
- [syslog(3)](https://man7.org/linux/man-pages/man3/syslog.3.html): the facility names (`LOG_KERN`, `LOG_AUTH`, `LOG_CRON`, …) from `<syslog.h>` (Concepts)
- [RFC 5426](https://www.rfc-editor.org/rfc/rfc5426): syslog over UDP, port 514, no acknowledgment (Part 3)
- [journald.conf(5)](https://www.freedesktop.org/software/systemd/man/latest/journald.conf.html): `ForwardToSyslog=`, the `/run/systemd/journal/syslog` socket (Concepts)
- [systemd: Writing syslog daemons which cooperate nicely with systemd](https://systemd.io/SYSLOG/): `syslog.socket` and the `syslog.service` alias (Concepts, Part 1)
- [Debian 12 release notes, 5.1.7](https://www.debian.org/releases/bookworm/amd64/release-notes/ch-information.en.html): rsyslog no longer installed by default (Concepts)
- [rsyslog.conf(5)](https://manpages.debian.org/trixie/rsyslog/rsyslog.conf.5.en.html): selectors, facilities and priorities, file actions, `@` UDP and `@@` TCP forwarding, `stop` under Discard (Concepts, Parts 2–3)
- [rsyslog documentation: imudp](https://docs.rsyslog.com/doc/configuration/modules/imudp.html): receiving on UDP (Part 3)
- [logger(1)](https://man7.org/linux/man-pages/man1/logger.1.html): `-t`, `-p facility.priority` (Parts 1–2)
- [systemd.preset(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.preset.html): what `preset:` in `systemctl status` means (Part 1)
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): `SyslogFacility=`, a service's output at facility `daemon` by default (Part 3)
