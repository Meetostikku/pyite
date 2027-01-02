# Host troubleshooting

## Introduction

**What it is, and the problem it solves.** A ticket on a server rarely names its cause. It says what a person saw. Troubleshooting a host means turning that into a question about one resource, finding the evidence for one cause, and fixing it where it stays fixed. Experience helps, and it can also mislead, which is why this lab works every ticket with the same method.

**Why a method, when experience is faster?** Experience *is* faster, when the problem is one you've met before. The danger is that it feels the same when it isn't. Google's book on Site Reliability Engineering (SRE) lists the common ways to go wrong: looking at symptoms that don't matter, holding on to the cause of the last problem, and being misled by two things that merely happened together. Its advice borrows from doctors: when you hear hoofbeats, think of horses, not zebras ([SRE book, ch. 12](https://sre.google/sre-book/effective-troubleshooting/)). A method won't make you clever. It makes you check.

The same chapter says that troubleshooting can be learned and taught, although people often take it for a gift. It describes a loop: look, form an idea that could be wrong, and test it. A test that proves you wrong isn't a waste. It crosses out a whole branch that you never have to visit again.

**Where this lab fits.** This is the last lab of the module. It puts together the `logs-journal` series (the journal, rsyslog and rotation), the `logs-performance` series (processor, memory, disk space, and the disk's input and output) and `systemd-troubleshooting`, and works three tickets with the triage method below. The primer, `logs-primer`, explains the method in more depth.

## Before you start

This lab puts together what two earlier series and one earlier lab taught. If a command below is new to you, the lab named on its line explains it.

- `logs-journal`: `journalctl` by unit, priority, tag and time; rsyslog, `logger` and forwarding to another host; logrotate.
- `logs-performance`: load average, `top`, `vmstat`, `free`; `df`, `du` and `lsof`; `iostat` and `pidstat`.
- `systemd-troubleshooting`: reading `systemctl status` and a unit's journal, one question at a time.

## Scenario

You look after `srv1`, the office web server, and `ws1`, the log server every other host sends its messages to. Three tickets are waiting:

1. **Ticket 1, the marketing team:** "Uploads fail with 'No space left on device'. Someone cleaned up the server yesterday and it still fails."
2. **Ticket 2, everyone:** "srv1 is slow, but not all the time. It feels like it comes and goes about once a minute. We restarted the slow program twice; it came back both times."
3. **Ticket 3, the security team:** "srv1 was set up to send its logs to the log server `ws1`, and nothing from srv1 has ever shown up there. srv1 logs a heartbeat line every 10 seconds, so there should be plenty."

Your job is to fix each ticket at its cause. A fix counts when it stays fixed after a restart and the next day, and when the server still does the work it is there for.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the web server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | the log server, running rsyslog | `eth1` `192.168.1.20/24` |

**What's real here.** The tools are the real thing: systemd, journald, rsyslog, cron, `top`, `df`, `lsof`, `ss` and `tcpdump` are the versions Debian 13 ships, and they behave as they would on a real server. The *programs* the tickets are about are stand-ins. Every program, service and schedule in this lab was made for the lab: small shell scripts in `/usr/local/bin` and `/usr/local/sbin`, with their unit files in `/etc/systemd/system`. Three more things differ from a real server:

- `srv1` and `ws1` are containers: small Linux systems that share one virtual machine's kernel. `top`'s summary lines, the load average and `free` count the whole virtual machine, which other labs share. The process list is the container's own. `journalctl -k` shows that shared kernel's messages, from every lab. On a real server all of these numbers belong to one machine.
- The web app's file system is a 20 megabyte (MB) `tmpfs`, a file system kept in memory, so that it can fill up without touching the virtual machine's disk. A real web server would usually keep its uploads on a disk.
- The busy process of Ticket 2 keeps one processor busy only, so it can't slow the other labs down. On a real server nothing would hold it back like that.

## Concepts for this lab

A slow or failing server always has a cause you can see, if you look in the right place. The trap is fixing the first thing that looks odd. A **triage method** keeps you honest. It turns a vague complaint into a question about one resource. It finds the evidence for one cause. Only then do you change something. The primer `logs-primer` explains the method in more depth, with Brendan Gregg's USE method (utilization, saturation, errors) behind it.

### The programs you will meet

Four programs on these hosts keep the logs and the schedules. The primer explains each one in depth; this is the short version.

- **journald** (`systemd-journald`) is systemd's log service. Every program's messages go to it first, and it keeps them in the **journal**, which you read with `journalctl`.
- **rsyslog** is a syslog daemon. It receives a copy of each message from journald, writes it to text files such as `/var/log/syslog`, and can send it on to another host. On `ws1` it also receives other hosts' messages.
- **logger** is a small command that writes one message to the log, with a **tag** (a short label for who wrote it) that you can search for later with `journalctl -t TAG`.
- **cron** is the daemon that runs commands on a schedule. Each line of a schedule (a **crontab**) says on which minutes, hours and days to run which command.

**Why the messages take this route.** The journal comes first because it can note who really sent each message, which plain text can't prove. rsyslog comes second because other machines and older tools speak its language. (Both reasons are the lesson's own, drawn from the primer.)

### A triage method for a host ticket

The method has seven steps. You will use all of them on each ticket.

1. **Restate the ticket as a question about one resource.** Every symptom on a host comes down to one of a few resources: the processor, memory, disk space, disk input/output (I/O, how fast the disk reads and writes), the network, or a service and its logs. "Uploads fail" is a disk-space or a permission question. "Slow, about once a minute" is a processor or I/O question with a time pattern in it. "Messages never arrive" is a question about a path with several hops (a hop is one step of the way, from one program or host to the next).
2. **Take the first look, in about a minute.** Run the same handful of commands every time, before you have any theory. Each answers one question:

| Command | What it answers |
|---|---|
| `uptime` | how long since the start, and the load average over 1, 5 and 15 minutes |
| `top` (then `P` or `M` to sort) | which processes use the processor and memory right now |
| `free -h` | memory used, cached and available |
| `df -h` | how full each mounted file system is |
| `systemctl --failed` | units that failed |
| `journalctl -p warning --since -1h` | warnings and errors from the last hour |
| `ss -tulpn` | which programs listen on which Transmission Control Protocol (TCP) and User Datagram Protocol (UDP) ports |

3. **Narrow to one thing**: one process, one file system, one service, one hop. Get its name, its process identifier (PID, the number the kernel gives each running program), its file, its unit.
4. **Ask who or what made it so.** A process has a parent (`ps -o ppid= -p PID`). A service has a unit (`systemctl status PID` finds it) and a journal. A file has a writer (`lsof FILE`). A setting lives in a file. A problem that comes back has something that brings it back.
5. **Compare with a known-good state**: the same command on a healthy host, the other end of a connection, the package's default file, yesterday's journal.
6. **Change one thing, at the cause, in the place that persists.** A command alone is gone after a restart; a file isn't.
7. **Prove it from the user's side.** For a problem that repeats, wait at least one more cycle before calling it fixed.

**Help first, explain later.** In a serious outage the order changes. The first duty is to get people working again as well as possible, even before you know the cause. The SRE book compares it to flying: a pilot in trouble flies the airplane first and looks for the fault second. It adds a condition that is easy to forget under stress: save the evidence, such as the logs, before you change things ([SRE book, ch. 12](https://sre.google/sre-book/effective-troubleshooting/)). A restart may help the users and wipe out the only traces. Take a minute to copy what you see.

**Why only one change at a time.** If you change three things and the problem goes away, you don't know which one did it. You will keep all three, and one of them may be the start of the next ticket. If a change doesn't help, take it back before you try another. (This is the lesson's own advice.)

<details class="deeper"><summary>Going deeper: the options in the first-look commands</summary>

- `uptime`: the **load average** is how many tasks were running or waiting to run, plus those waiting on the disk, averaged over the last 1, 5 and 15 minutes. It isn't a percentage: read it next to the number of processors (`nproc`). `logs-performance-cpu-memory` explains it.
- `top`: press `P` to sort by processor use, `M` by memory, `q` to quit.
- `free -h` and `df -h`: `-h` prints sizes in human units (K, M, G) instead of raw counts.
- `systemctl --failed`: lists only the units in the `failed` state.
- `journalctl -p warning --since -1h`: `-p warning` shows messages of priority `warning` and everything more serious; `--since -1h` starts one hour ago.
- `ss -tulpn`: `-t` TCP sockets, `-u` UDP sockets, `-l` only those listening, `-p` the program that owns each one, `-n` numbers instead of names for addresses and ports (ss(8)).

</details>

```show
title: "Triage: from a ticket to one resource to one cause"
text: "Step through the method's seven steps as a tree: the ticket at the top, the resources it can point at, and the steps that narrow one of them to a cause."
simplifies: "The method's own words from the Concepts section above, as labels only: no ticket, reading or fault is shown. Real tickets can have two causes; work them one at a time."
scene:
  type: tree
  from: "logs-troubleshooting, Concepts: the seven-step triage method (this README)"
  nodes:
    - {id: ticket, label: "1. ticket as a question"}
    - {id: cpu, parent: ticket, label: processor}
    - {id: mem, parent: ticket, label: memory}
    - {id: space, parent: ticket, label: disk space}
    - {id: io, parent: ticket, label: disk input/output}
    - {id: net, parent: ticket, label: network}
    - {id: svc, parent: ticket, label: a service and its logs}
    - {id: narrow, parent: svc, label: "3. narrow to one thing", hidden: true}
    - {id: why, parent: narrow, label: "4. who made it so?", hidden: true}
    - {id: good, parent: why, label: "5. compare: known-good", hidden: true}
    - {id: fix, parent: good, label: "6. one change, persisted", hidden: true}
    - {id: prove, parent: fix, label: "7. prove it, user's side", hidden: true}
simulate:
  - caption: "Restate the ticket as a question about one resource. Every host symptom comes down to one of these six. The user's words often hold a clue: a time pattern, an error message, a 'since yesterday'."
    mark: {ticket: {text: one question, tone: info}}
  - caption: "Step 2, the first look: the same handful of commands every time, before any theory, about a minute in all. Each asks one resource, so a second problem can't hide behind the first."
    mark: {cpu: top, mem: free -h, space: df -h, io: uptime (load), net: ss -tulpn, svc: "systemctl --failed"}
  - caption: "Steps 3 and 4: one resource stands out. Here it is drawn under 'a service', but any of the six could be it. Narrow it to one process, file system, unit or hop, then ask who or what made it so: a parent, a unit, a writer, a setting."
    add: [narrow, why]
    mark: {narrow: {text: "name, PID, unit", tone: info}, why: {text: "ps -o ppid=, lsof", tone: info}}
  - caption: "Step 5: compare with a known-good state: a healthy host, the other end, the package's default file, yesterday's journal."
    add: [good]
  - caption: "Steps 6 and 7: change one thing, at the cause, in a file that persists. Then prove it the way the user sees it, and wait one more cycle if the problem repeats. You end with a fix that holds and the evidence for it."
    add: [fix, prove]
    mark: {prove: {text: the ticket's answer, tone: ok}}
```

### Three numbers that disagree

Many host tickets are solved at the moment two tools disagree. Each tool counts something different, so a mismatch tells you where to look:

- `df` asks the file system how many blocks are in use, whoever uses them. `du` walks the folders and adds up the files it finds there (df(1), du(1)). When the two don't match, something holds space that isn't a file in a folder.
- `top` shows what is running *now*. The load average and the journal show what ran *before*. A problem that comes and goes needs both.
- The sender keeps a log of what it sent; the receiver keeps a log of what arrived. A message that left and never arrived was lost on a hop in between.

**Neither tool is wrong.** It is tempting to pick the number you trust and ignore the other. Resist it. Each tool gives a true answer to its own question, so when two of them disagree, the useful question is: what would have to be true for both to be right? The answer is often a short list, and each item on it can be checked with one command.

## How to work a ticket

For each ticket, follow the method: write the symptom down as a question, take the first look, narrow down, find the cause and what keeps it in place, fix it, and confirm. Keep a note of each command and what it told you; it is the start of the ticket's answer.

The **Tests** panel has three helpers: **Save a test upload on srv1**, **srv1's busiest processes** and **What has reached the log server**.

## Part 1 — Ticket 1: uploads fail

**Why start here.** The user's error, "No space left on device", is the kernel's message for a write that found no free room on a file system. Its short code name is `ENOSPC`. The error doesn't say which file system, so the first job is to find it and see how full it is.

```bash on:srv1
df -h
```

`df` prints one line per mounted file system. `-h` gives sizes in human units (K, M, G). The columns:

| Column | What it means |
|---|---|
| `Filesystem` | the device or name the file system was mounted from |
| `Size` | its total size |
| `Used` | the space in use |
| `Avail` | the space still free for writing |
| `Use%` | `Used` as a share of the size |
| `Mounted on` | the folder where it appears in the directory tree |

> **Predict:** if `df` says a file system is full, what would you expect `du` to find in its folders? And what would it mean if `du` found much less?

Questions to answer before you change anything:

- Which file system is the upload folder on? `df -h /srv/webapp/uploads` names the one that holds a given folder.
- What fills it? `du -xsh /srv/webapp/*` adds up its folders. `-s` prints one total per argument, `-h` uses human units, and `-x` stays on that one file system. Do `df` and `du` agree?
- If they disagree, which process holds the difference? `lsof` lists every file a process has open, and `lsof +L1` lists only open files that have no name left in any folder (lsof(8)).
- Is it still growing? Run `df` twice, a few seconds apart.
- Why does the program write what it writes? Read the program, its unit (`systemctl cat UNIT`) and its settings. The cause of a ticket is often one step behind the file you found.

```show
title: "Following 'No space left on device' to its owner"
text: "Step through the questions that lead from a write error to the process and the setting behind it."
simplifies: "Space held under a mount point, quotas and inodes running out are left out; df -i shows the last of those."
stage:
  nodes:
    app: {at: [40, 130], icon: "⚙", label: "the program writing"}
    fs: {at: [260, 130], icon: "🖴", label: "the file system"}
    dirs: {at: [480, 50], icon: "📁", label: "its folders (du)"}
    procs: {at: [480, 210], icon: "📋", label: "open files (lsof)"}
  links:
    - app-fs
    - fs-dirs
    - fs-procs
tables:
  "evidence":
    columns: [question, command]
    rows: []
simulate:
  - caption: "A write fails with ENOSPC, 'No space left on device'. The error names no file system: find the one under the folder."
    send: [{from: app, to: fs, label: "write()", color: "#c92a2a"}]
    tables: {"evidence": {set: [["which file system?", "df -h FOLDER"]]}}
  - caption: "du walks the folders and adds up the files it finds. If it explains the space, the biggest folder is your lead."
    send: [{from: fs, to: dirs, label: "du -xsh"}]
    tables: {"evidence": {set: [["what do the folders hold?", "du -xsh MOUNT/*"]]}}
  - caption: "If df and du disagree, the difference is space the folders can't show you. lsof can: it lists the files each process holds open."
    send: [{from: fs, to: procs, label: "lsof", color: "#1c7ed6"}]
    tables: {"evidence": {set: [["who holds the rest?", "lsof +L1, lsof MOUNT"]]}}
  - caption: "A process is a lead, not yet a cause. Its program, unit and settings say why it writes what it writes, and whether it will do it again. When you can answer all four questions, you know what to change, and where."
    tables: {"evidence": {set: [["why, and will it recur?", "systemctl cat UNIT, the program's settings, df twice"]]}}
```

**Task 1.** Make uploads work again on `srv1`, without stopping the web app for good, so that its file system has at least 10 megabytes (MB) free and doesn't fill up again.

Confirm as the marketing team would see it, with the **Save a test upload on srv1** test or by hand:

```bash on:srv1
head -c 2M /dev/zero > /srv/webapp/uploads/test-upload && echo saved; rm -f /srv/webapp/uploads/test-upload
df -h /srv/webapp; sleep 5; df -h /srv/webapp
systemctl status webapp --no-pager
```

What each line does:

- `head -c 2M /dev/zero > …/test-upload` writes a test file into the upload folder, as an upload would. `/dev/zero` is an endless stream of zero bytes, and `-c 2M` keeps the first 2 × 1024 × 1024 bytes (head(1)). `&& echo saved` prints `saved` only if the write succeeded. `rm -f` deletes the test file again.
- `df -h /srv/webapp; sleep 5; df -h /srv/webapp` shows the web app's file system twice, 5 seconds apart.
- `systemctl status webapp --no-pager` shows the web app's service. `--no-pager` prints straight to the terminal instead of opening a scrolling viewer.

**What happened.** If the first line printed `saved`, a 2 MB write found room, which is exactly what failed for the users. Without room, `head` prints "No space left on device" and `saved` doesn't appear. Compare the `Used` column in the two `df` lines. The same number twice means nothing is filling the file system now, so it will still have room tomorrow. In the status output, `Active: active (running)` means the web app still runs, which the task requires. Room now, room later, and the service still up: together those close the ticket.

## Part 2 — Ticket 2: slow about once a minute

**Why both views.** A problem that comes and goes may not be happening at the moment you look. So you need the *now* (what runs at this second) and the *before* (what the logs say ran earlier). Look at the now first, for a little over a minute, so that at least one full cycle passes in front of you:

```bash on:srv1
top
```

`top` refreshes its screen every few seconds until you press `q`. The top five lines are a summary: the load average, how many tasks exist, how busy the processors are, and memory (remember they count the whole virtual machine). Below is one line per process, busiest first. The columns to watch:

| Column | What it means |
|---|---|
| `PID` | the process identifier |
| `USER` | who the process runs as |
| `%CPU` | its share of one central processing unit (CPU, a processor) since the last refresh; 100 means one processor fully busy |
| `%MEM` | its share of memory |
| `TIME+` | the processor time it has used in total |
| `COMMAND` | the program's name |

> **Predict:** the busy process disappears and then comes back. If something starts it again each time, would you expect the same PID or a new one? Which command would tell you who started it?

Questions to answer:

- Which process uses the processor when the server is slow? Note its PID, its command line and how long it has run (`ps -o pid,ppid,etimes,args -p PID`: `etimes` is the seconds since it started, `args` its full command line).
- Does it come back after it ends, or after you end it? With the same PID or a new one? A new PID means something starts it again.
- Who is its parent? `ps -o ppid= -p PID` gives the parent's PID; `ps -ef --forest` draws the whole family tree. A process started by a person's shell, by a service, by a timer and by a schedule each has a different parent.
- What does the parent's journal say about it? `journalctl -u UNIT --since -10min` for the parent's unit, or `journalctl -t TAG` for the tag it logs with.
- What else runs on a schedule on this host? `systemctl list-timers --all` lists systemd's timers. `crontab -l` shows one user's crontab; run it for each user. The system schedules live in `/etc/crontab` and `/etc/cron.d/` (crontab(5)).

On this server, cron writes a line to the log whenever it starts a job, tagged `CRON` with the PID of cron's own child. It writes another when the job's session closes. These two lines, captured on `srv1`, are the start of the hourly job folder and the close of a session 40 seconds later (your times and PIDs differ):

```text
Dec 15 17:17:01 srv1 CRON[501]: (root) CMD (cd / && run-parts --report /etc/cron.hourly)
Dec 15 17:17:41 srv1 CRON[498]: pam_unix(cron:session): session closed for user root
```

Read each line left to right: the date and time, the host, the tag with a PID in brackets, then the message. In the first, `(root)` is the user the job runs as and `CMD (…)` the command line from the schedule. Here, `run-parts` runs every script in the hourly folder. The second comes from Pluggable Authentication Modules (PAM), the part of Linux that opens and closes a login session; cron opens a session for each job and closes it when the job ends.

```show
title: "Who started this process?"
text: "Step through the ways a busy process can come to life, and the trace each one leaves."
simplifies: "Each starter is shown on its own; in a real process tree they sit side by side under PID 1."
stage:
  nodes:
    pid1: {at: [40, 150], icon: "①", label: "systemd, PID 1"}
    shell: {at: [260, 30], icon: "⌨", label: "a person's shell"}
    unit: {at: [260, 110], icon: "⚙", label: "a service"}
    timer: {at: [260, 190], icon: "⏱", label: "a systemd timer"}
    cron: {at: [260, 270], icon: "🗓", label: "cron"}
    hog: {at: [520, 150], icon: "🔥", label: "the busy process"}
  links:
    - pid1-shell
    - pid1-unit
    - pid1-timer
    - pid1-cron
    - shell-hog
    - unit-hog
    - timer-hog
    - cron-hog
tables:
  "the trace":
    columns: [started by, its parent, where it is written down]
    rows: []
simulate:
  - caption: "A person ran it in a shell. Its parent is that shell; it ends when they stop it, and comes back only if they run it again."
    send: [{from: shell, to: hog, label: "runs", color: "#1c7ed6"}]
    tables: {"the trace": {set: [["a shell", "bash, under a terminal", "the shell's history"]]}}
  - caption: "A service's process lives in the unit's control group. With Restart= set, systemd starts it again when it ends."
    send: [{from: unit, to: hog, label: "ExecStart", color: "#1c7ed6"}]
    tables: {"the trace": {set: [["a service", "systemd (PID 1)", "systemctl status PID, journalctl -u UNIT"]]}}
  - caption: "A timer starts its service when its schedule matches: the process belongs to that service, and list-timers shows LAST and NEXT."
    send: [{from: timer, to: hog, label: "starts the unit", color: "#1c7ed6"}]
    tables: {"the trace": {set: [["a timer", "systemd (PID 1)", "systemctl list-timers --all"]]}}
  - caption: "cron forks a child for each job whose minute matches, and the child runs the command line from the schedule through a shell (/bin/sh unless the schedule sets SHELL=). That is why the parent column says 'cron, then sh'."
    send: [{from: cron, to: hog, label: "fork + run", color: "#1c7ed6"}]
    tables: {"the trace": {set: [["cron", "cron, then sh", "journalctl -t CRON, crontab -l, /etc/cron.d"]]}}
  - caption: "Each starter leaves a different parent and a different trace. Find the parent, and you know which of the four brings the process back, and so where the lasting fix goes."
```

**Task 2.** Stop whatever slows `srv1` down about once a minute, so that it doesn't come back, without stopping cron for the server's other jobs.

Confirm across at least one full minute, the way the users would notice:

```bash on:srv1
date; top -b -n 1 -o %CPU | head -n 12
sleep 65; date; top -b -n 1 -o %CPU | head -n 12
```

What the options do: `-b` runs `top` in batch mode, which prints instead of drawing a screen; `-n 1` stops after one refresh; `-o %CPU` sorts by processor use (top(1)). `head -n 12` keeps the five summary lines, the column header and the busiest few processes. `date` stamps each snapshot, and `sleep 65` waits a little over a minute between them.

**What happened.** You took two snapshots of the busiest processes, 65 seconds apart, so at least one full minute passed between them. If neither shows a process near the top of `%CPU` that has no reason to be there, the once-a-minute load didn't come back during that minute. Read the process lines, not the summary: the load average and `%Cpu(s)` include every other lab on the virtual machine. Cron itself should still run, because the server's other jobs depend on it; `systemctl status cron --no-pager` shows it.

## Part 3 — Ticket 3: logs never reach the log server

**Why hop by hop.** A log message from `srv1` to `ws1` crosses several hops, each run by a different program. It is like a parcel that passes through several depots: if it never arrives, you find the last depot that scanned it, and the fault is on the next leg. Find the last hop the message reaches, and you have found the broken one. Start at the beginning, on `srv1`:

```bash on:srv1
journalctl -t heartbeat -n 3 --no-pager
tail -n 3 /var/log/syslog
```

- `journalctl -t heartbeat -n 3 --no-pager` shows the last three journal messages with the tag `heartbeat`: `-t` picks the tag, `-n 3` the number of lines, `--no-pager` prints straight to the terminal.
- `tail -n 3 /var/log/syslog` shows the last three lines of rsyslog's main file on `srv1`.

Each line starts with the date and time, the host name and the tag, then the message. If the heartbeat appears in both, the first two hops worked.

> **Predict:** if the heartbeat is in both places on `srv1` and nothing is in `/var/log/remote` on `ws1`, which hops are left to check?

Questions to answer, one hop at a time:

- Does the message exist on `srv1`, in the journal and in rsyslog's own file? Then the program and journald did their part.
- What does rsyslog on `srv1` say about itself? `journalctl -u rsyslog` holds its own messages, and rsyslog explains its errors there.
- Where is rsyslog on `srv1` told to send its messages? `grep -rn . /etc/rsyslog.d/` prints every line there that isn't empty, with its file name and line number: `-r` reads every file in the folder, `-n` adds line numbers, and the pattern `.` matches any line with at least one character, comments included. Read the target: address, port and protocol.
- Does anything leave `srv1`? `tcpdump -ni eth1 port 514` shows every packet to or from port 514, in either protocol. `-n` prints addresses as numbers, `-i eth1` listens on that interface, and it runs until you press Ctrl-C.
- On `ws1`, what is listening, on which port and which protocol? `ss -tulpn` lists it, and `/etc/rsyslog.d/` on `ws1` says what rsyslog was told to receive. Do the two ends agree?
- Does `ws1` write anything? `ls -l /var/log/remote` and the **What has reached the log server** test.

```show
title: "A log message's hops from srv1 to the log server"
text: "Step through one message's path, with the question to ask at each hop."
simplifies: "One message and one forwarding rule; queues, retries and rate limits are left out."
stage:
  nodes:
    prog: {at: [30, 100], icon: "⚙", label: "logger on srv1"}
    jd: {at: [180, 100], icon: "📜", label: "journald (srv1)"}
    rs1: {at: [330, 100], icon: "📜", label: "rsyslog (srv1)"}
    rs2: {at: [500, 100], icon: "📜", label: "rsyslog (ws1)"}
    file: {at: [500, 230], icon: "📄", label: "/var/log/remote"}
  links:
    - prog-jd
    - jd-rs1
    - rs1-rs2
    - rs2-file
tables:
  "check this hop":
    columns: [hop, how you check it]
    rows: []
simulate:
  - caption: "logger hands the line to journald, which stores it in the journal."
    send: [{from: prog, to: jd, label: "the message"}]
    tables: {"check this hop": {set: [["into the journal", "journalctl -t TAG on srv1"]]}}
  - caption: "journald passes a copy to rsyslog (ForwardToSyslog=yes), which writes its files and runs its rules."
    send: [{from: jd, to: rs1, label: "a copy"}]
    tables: {"check this hop": {set: [["into rsyslog", "/var/log/syslog; journalctl -u rsyslog for its own errors"]]}}
  - caption: "A forwarding rule sends the message to the log server, to the address, port and protocol the rule names."
    send: [{from: rs1, to: rs2, label: "address, port, protocol", color: "#1c7ed6"}]
    tables: {"check this hop": {set: [["onto the wire", "the rule in /etc/rsyslog.d; tcpdump on srv1"]]}}
  - caption: "The log server accepts it only on the port and protocol it listens on, and files it by the sender's host name."
    send: [{from: rs2, to: file, label: "write"}]
    tables: {"check this hop": {set: [["into the log server", "ss -tulpn and /etc/rsyslog.d on ws1; ls /var/log/remote"]]}}
  - caption: "Four hops, four checks. The last hop where the message still shows up is the last one that worked; the fault is on the leg after it."
```

**Task 3.** Make `srv1`'s messages, heartbeat included, arrive in `ws1`'s file for `srv1` under `/var/log/remote`, so that it survives a restart of rsyslog on both hosts.

Confirm on the log server; a new heartbeat should arrive within 10 seconds:

```bash on:ws1
tail -n 3 /var/log/remote/srv1.log
```

`ws1` keeps one file per sending host, named after the host, so `srv1.log` holds what arrived from `srv1`. `tail -n 3` shows its last three lines.

**What happened.** Each line is one message `ws1` received from `srv1`: a date and time, the sending host's name, the tag and the message text. A heartbeat line less than 10 seconds old means every hop worked, from `logger` on `srv1` to the file on `ws1`. Run the command again after 10 seconds and a new heartbeat should be at the bottom. That is the security team's test: srv1's messages now reach the log server.

## Implementation notes

- The stand-ins and the shared kernel are described under **What's real here** in the Scenario.
- Both hosts' journals are persistent, so `journalctl` shows everything since the lab started.

## Summary

- A slow or failing server has a cause you can see. A method keeps you from fixing the first thing that looks odd.
- Restate a ticket as a question about one resource, and take the same quick first look every time, before you have a theory.
- Narrow the problem to one thing, ask who or what made it so, and compare it with a known-good state.
- When two tools disagree, each one gives a true answer to its own question. Ask what would have to be true for both to be right.
- Change one thing at a time, at the cause, in a place that persists. If a change doesn't help, take it back before the next one.
- In a serious outage, help the users first, but save the evidence before you change anything.
- Prove a fix from the user's side, and wait at least one more cycle if the problem repeats.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Triage method | A fixed order of steps from a vague complaint to the evidence for one cause | Concepts for this lab |
| USE method | Checking utilization, saturation and errors for each resource | Concepts for this lab |
| First look | The same handful of commands, run before you have any theory | A triage method for a host ticket |
| Known-good state | Something healthy to compare with, such as another host or yesterday's journal | A triage method for a host ticket |
| Hop | One step of a path, from one program or host to the next | A triage method for a host ticket |
| Tag | A short label for who wrote a log message | The programs you will meet |

## Verify

```console
labctl check logs-troubleshooting
```

The **Checks** panel runs the same checks. The Ticket 1 check watches the web app's file system for 4 seconds, so it takes a moment.

## Further consideration

1. Each of these tickets was found by a person. What would you set up on a real server so that a file system at 90 %, a process busy for most of every minute, or a host whose logs stop arriving raises an alert first?
2. Ticket 2's users restarted the slow program twice. Which step of the triage method would have told them, before the second restart, that a restart couldn't help?
3. In Ticket 3, how would you notice on `ws1` that a host which *used to* send its logs has gone quiet? What is the difference between a host with no problems and a host whose messages are lost?

## Reference

- [df(1)](https://man7.org/linux/man-pages/man1/df.1.html) and [du(1)](https://man7.org/linux/man-pages/man1/du.1.html): space in use by the file system against the files in its folders, `-h`, `-x`, `-s`, `-i` (Concepts, Part 1)
- [head(1)](https://man7.org/linux/man-pages/man1/head.1.html): `-c` and its `M` suffix, 1024 × 1024 bytes (Part 1)
- [lsof(8)](https://man7.org/linux/man-pages/man8/lsof.8.html): open files per process, `+L1` for open files with no link left (Part 1)
- [tmpfs(5)](https://man7.org/linux/man-pages/man5/tmpfs.5.html): a file system in memory, `size=` (Scenario)
- [top(1)](https://man7.org/linux/man-pages/man1/top.1.html), [ps(1)](https://man7.org/linux/man-pages/man1/ps.1.html), [uptime(1)](https://man7.org/linux/man-pages/man1/uptime.1.html), [free(1)](https://man7.org/linux/man-pages/man1/free.1.html): processes, their parents (`ppid`, `--forest`), `etimes`, top's `-b`, `-n`, `-o`, load average and memory (Concepts, Part 2)
- [crontab(5)](https://manpages.debian.org/trixie/cron/crontab.5.en.html) and [cron(8)](https://manpages.debian.org/trixie/cron/cron.8.en.html): user crontabs, `/etc/crontab` and `/etc/cron.d`, the schedule fields, `SHELL` (Part 2)
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html) and [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): `status PID`, `--failed`, `list-timers`, `cat`; `-u`, `-t`, `-p`, `-n`, `--since`, `-k` (Concepts, Parts 1–3)
- [journald.conf(5)](https://www.freedesktop.org/software/systemd/man/latest/journald.conf.html): `ForwardToSyslog=` (Part 3)
- [logger(1)](https://man7.org/linux/man-pages/man1/logger.1.html): writing a message to the log with a tag (Concepts, Part 3)
- [rsyslog: omfwd](https://www.rsyslog.com/doc/configuration/modules/omfwd.html), [imudp](https://www.rsyslog.com/doc/configuration/modules/imudp.html) and [imtcp](https://www.rsyslog.com/doc/configuration/modules/imtcp.html): forwarding messages to another host, and receiving them over UDP or TCP (Part 3)
- [ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html) and [tcpdump(8)](https://www.tcpdump.org/manpages/tcpdump.1.html): listening sockets and the `-t -u -l -p -n` options, and the packets on an interface, `-n`, `-i` (Concepts, Part 3)
- [Google SRE book, chapter 12: Effective Troubleshooting](https://sre.google/sre-book/effective-troubleshooting/): troubleshooting as a loop that can be taught, the common pitfalls, helping users first, keeping evidence (Introduction, Concepts)
