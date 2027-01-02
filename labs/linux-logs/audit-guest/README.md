# Auditing a real server with auditd

## Introduction

**Where we are.** The reading `logs-reading-audit` tells what the Linux audit system is and where it came from: a record written by the kernel itself, not by the programs it describes, that names the person who logged in even after they became root. It could only show the commands, because a PYITE lab container can't run an audit daemon of its own.

**What this lab adds.** Here the audit system runs for real, on a server with its own kernel. You start where a freshly installed server starts: `auditd` is running, but the kernel has almost no rules, so it records almost nothing about people. Then you write the rules, make them last, cause the events, and read what the kernel wrote.

**Why it needs a whole virtual machine.** The kernel accepts an audit daemon only from the machine's first, or initial, process identifier (PID) namespace, and a container has a namespace of its own. The first section of Concepts explains that wall and why it is hard to remove.

**Where this lab fits.** This is the module's only hands-on lab on the audit system, right after `logs-reading-audit`. Next the module turns to a host's resources, in the `logs-performance` series, starting with `logs-performance-cpu-memory`.

## Before you start

- `logs-reading-audit`: the audit system's pieces, rules, the login user ID, reading an event, and protecting the trail. This lab puts that reading to work on a live server.
- `users-accounts-sudo`: how `sudo` runs a command as root, what the file of sudo's rules is for, and why the person behind it still matters.
- `hardening-selinux-guest` (optional): the first lab on a guest virtual machine; its Concepts explain the node kind `vm` in more depth.

## Scenario

`srv1` is an AlmaLinux 9.9 server that is about to go into service. Before it does, the security team asks for two things to be recorded, as their baseline requires:

1. every change to `/etc/sudoers`, the file that says who may become root, and
2. every time a logged-in person tries to open a file they are not allowed to read.

The audit daemon, `auditd`, runs as AlmaLinux ships it, but nobody has given the kernel a single rule yet, so today it records almost nothing about people. In this lab you read the audit system's state, add the two rules, make them survive a restart, then cause the events yourself and show the team that the trail names you, even when you used `sudo`.

| Node | Platform | Role |
|---|---|---|
| `srv1` | AlmaLinux 9.9, a virtual machine with its own kernel (node kind `vm`) | the server being prepared |

`srv1` has no lab network: it is one server on its own.

Open a terminal on `srv1` from the topology with **CLI** (the command-line interface button): you are the user `learner` on the server, with `sudo` for root. The commands below start with `sudo` where they need root.

**What's real here.** Everything. `srv1` is not a container. It is a whole virtual machine (VM) that PYITE boots inside the lab node: its own Linux kernel (AlmaLinux's), its own boot through systemd, and the audit system and `auditd` as AlmaLinux ships them. The rules, the records and the tools are the real thing. The animated cards are drawings of output captured on this lab.

## Concepts for this lab

### Why this lab needs a whole VM

Almost every other lab node in PYITE is a container (the exceptions are guest virtual machines, such as the one in the earlier guest lab). A container is a group of processes with its own view of files, processes and network, but it **shares the kernel** of the machine it runs on, here the PYITE VM. The Linux audit system lives in that kernel, and there is one of it per machine, not one per container. The kernel takes audit commands (from `auditd` and `auditctl`) only from processes in the machine's first, or *initial*, process identifier (PID) namespace. A container has a PID namespace of its own, so the kernel answers its `auditctl` with "Operation not permitted".

The kernel's source says so plainly: it supports `auditd` and `auditctl` "in initial pid namespace" only, "for now" (`kernel/audit.c`, `audit_netlink_ok`). The reading `logs-reading-audit` and the lab `compliance-controls-audit-events` both ran into that wall.

**Why is this hard to change?** One trouble is a question the kernel can't answer: which container did this? To the kernel, a container isn't one thing, only a set of processes with separate views. A proposal to give every container an audit number was disputed (see the fold below).

<details class="deeper"><summary>Going deeper: the audit container number</summary>

**The audit container number.** The idea of giving every container an audit number, set once from outside and passed on to every process inside, was floated in late 2017, and Richard Guy Briggs posted an implementation in March 2018 ([LWN, March 2018](https://lwn.net/Articles/750313/)). LWN noted that, if merged, it would be the first time the idea of a container entered the kernel, and that the kernel community has resisted that in the past. That resistance is one reason the "for now" in the source is hard to remove.

</details>

So `srv1` is built differently. The lab node runs QEMU (Quick Emulator), a machine emulator, which boots a complete AlmaLinux server from a disk image:

```mermaid
flowchart TB
  Mac["your computer"] --> VM["the PYITE VM (Ubuntu kernel)"]
  VM --> Node["lab node srv1: a container running QEMU"]
  Node --> Guest["the guest: AlmaLinux 9.9, its own kernel, its own audit system, auditd"]
```

- The **guest** is the virtual machine QEMU runs. It has its own kernel, and `auditd` runs in that kernel's initial PID namespace, so the kernel accepts it as its audit daemon. Everything this lab does happens there.
- When the PYITE VM offers **KVM** (Kernel-based Virtual Machine, Linux's hardware virtualization), the guest's code runs directly on the processor at nearly full speed. Without it, QEMU translates every instruction in software (**TCG**, its Tiny Code Generator), which works the same but much more slowly. Either way the guest takes a few minutes to boot on a busy computer.
- Your **CLI** reaches the guest over SSH (Secure Shell) from inside the node, and logs you in as `learner`. That login matters in this lab: it is where your **login user ID** is set (Part 6).

### The pieces you use

The reading `logs-reading-audit` walked one event from a program to the log. Here is the short version, with the tool you use for each piece:

| Piece | Where it runs | What it does | Tool in this lab |
|---|---|---|---|
| the kernel's audit system | in the kernel | holds the rules, checks every matching system call and file access against them, and queues a record for each match | `auditctl` reads and changes it |
| `auditd` | a service (daemon) | reads the kernel's queue and writes the records to `/var/log/audit/audit.log` | `systemctl status auditd` |
| the rule files | `/etc/audit/rules.d/*.rules` | the rules the server loads at every start | `augenrules` merges and loads them |
| the log | `/var/log/audit/audit.log` | one line per record, several records per event | `ausearch` finds events, `aureport` counts them |

Three ideas carry the whole lab:

- **The kernel decides what is recorded, not `auditd`.** A rule lives in the kernel. `auditctl` puts it there and takes it away, at once and only until the next restart. `auditd` only writes what the kernel hands it.
- **A rule with a key.** Each rule can carry a short name, its **key** (`-k`), which is copied into every record the rule causes. You search by key afterwards: "show me everything the `sudoers-change` rule caught" (audit.rules(7) advises a key on every rule).
- **Who logged in, not only who ran it.** Every record carries a **login user ID**, `auid`, set once when a person logs in (by `pam_loginuid` in the SSH or console login) and kept through `sudo` and `su`. So when you run `sudo chmod`, the record says the program ran as root (`uid=0`) and that `learner` is the person behind it (`auid=1000`). That is what makes an audit trail useful after the fact (pam_loginuid(8); auditctl(8), `auid`).

**Why the two programs are so separate.** Remember this split when something looks wrong. If a rule is missing, the daemon can't help you; ask the kernel. If a rule is loaded and the log is silent, look at the daemon, the queue and the disk. If both look right, the event may never have happened the way you think, for instance through a different system call.

## Part 1 — The audit system on a real server

### The idea

Before you write rules, check that the audit system is really there and who is listening to it. A rule loaded into a kernel with no daemon behind it would fill a queue that nobody empties. So the first questions are: is auditing on, is `auditd` running, and how much room does the kernel have to hold records while `auditd` catches up?

### See it

The service first:

```bash on:srv1
systemctl is-active auditd
systemctl show -p RefuseManualStop auditd
```

```text
active
RefuseManualStop=yes
```

`RefuseManualStop=yes` means `systemctl stop auditd` is refused: AlmaLinux's unit file keeps an administrator from stopping the trail by accident or on purpose (systemd.unit(5), `RefuseManualStop=`).

**Is that rude?** It surprises people, because every other service can be stopped. But a trail that anyone with root can pause for five minutes, and then start again, proves nothing about those five minutes. Refusing the ordinary command doesn't make it impossible. It makes it deliberate, and hard to pass off as an accident.

Now the kernel's side. `auditctl -s` asks the kernel for its audit settings and counters (auditctl(8)):

```bash on:srv1
sudo auditctl -s
```

```text
enabled 1
failure 1
pid 592
rate_limit 0
backlog_limit 8192
lost 0
backlog 0
backlog_wait_time 60000
backlog_wait_time_actual 0
loginuid_immutable 0 unlocked
```

Line by line:

| Line | Here | Meaning (auditctl(8)) |
|---|---|---|
| `enabled` | `1` | auditing is on. `0` is off, and `2` is on and **locked**: no rule can change until a reboot (Part 4). |
| `failure` | `1` | what the kernel does when it can't record (the backlog is full, memory runs out): `0` silent, `1` print a kernel message, `2` panic, that is, stop the machine. |
| `pid` | `592` | the process ID of the audit daemon the kernel hands records to. `0` would mean no `auditd` is running. Yours will differ. |
| `rate_limit` | `0` | the most records a second the kernel sends; `0` is no limit. |
| `backlog_limit` | `8192` | how many records the kernel may hold in its queue, waiting for `auditd`. AlmaLinux's rule file sets it with `-b 8192`; the kernel's own default is 64. |
| `lost` | `0` | records thrown away because the queue overflowed. On a busy server, a number that grows here is a gap in the trail. |
| `backlog` | `0` | records queued right now. |
| `backlog_wait_time` | `60000` | how long the kernel waits for room when the queue is full, before it stops waiting; set with `--backlog_wait_time`. `backlog_wait_time_actual` below it counts the time actually spent waiting. |
| `loginuid_immutable` | `0 unlocked` | whether a process may change its login user ID once it is set. `unlocked` here; `--loginuid-immutable` locks it (Part 6). |

Where do `8192` and `60000` come from? From the one rule file AlmaLinux ships:

```bash on:srv1
sudo cat /etc/audit/rules.d/audit.rules
sudo auditctl -l
```

```text
## First rule - delete all
-D

## Increase the buffers to survive stress events.
## Make this bigger for busy systems
-b 8192

## This determine how long to wait in burst of events
--backlog_wait_time 60000

## Set failure mode to syslog
-f 1
No rules
```

The file only sets up the audit system: `-D` deletes every rule, then `-b`, `--backlog_wait_time` and `-f` set the numbers you just read. It adds no rule, so `auditctl -l` (list the rules) says `No rules`. The server records logins, `sudo` and other events that programs report on their own, but nothing about files or system calls.

```show
title: "What auditctl -s says about srv1"
text: "Step through the kernel's audit status on srv1 before any rule is added."
simplifies: "Output as printed on srv1; the rate limit and the wait time are left out of the highlights."
scene: {type: terminal, host: "learner@srv1: ~", prompt: "$", from: "logs-audit-guest, audit 3.1.5 on AlmaLinux 9.9 aarch64 (capture run on a Mac, Dec 25)"}
simulate:
  - caption: "auditd is running, and its unit refuses a manual stop."
    run:
      cmd: "systemctl is-active auditd; systemctl show -p RefuseManualStop auditd"
      out: |
        active
        RefuseManualStop=yes
      hl: {"active": ok, "RefuseManualStop=yes": info}
  - caption: "The kernel's view: auditing is enabled, and records go to the daemon with process ID 592."
    run:
      cmd: "sudo auditctl -s"
      out: |
        enabled 1
        failure 1
        pid 592
        rate_limit 0
        backlog_limit 8192
        lost 0
        backlog 0
        backlog_wait_time 60000
        backlog_wait_time_actual 0
        loginuid_immutable 0 unlocked
      hl: {"enabled 1": ok, "pid 592": ok}
  - caption: "The kernel may queue 8192 records for auditd. None are queued now, and none have been lost."
    run:
      hl: {"backlog_limit 8192": info, "lost 0": ok, "backlog 0": ok}
  - caption: "failure 1: if the kernel ever can't record, it prints a kernel message and carries on."
    run:
      hl: {"failure 1": warn}
  - caption: "And no rules yet: nothing about files or system calls is being recorded."
    run:
      cmd: "sudo auditctl -l"
      out: "No rules"
      hl: {"No rules": bad}
```

**Predict.** `lost` counts records the kernel threw away. What two numbers in this output would you raise on a server where `lost` keeps growing?

**Task 1.** Make a folder for your answers, and write the kernel's backlog limit into `~/answers/backlog-limit`:

```bash on:srv1
mkdir -p ~/answers
sudo auditctl -s | awk '$1 == "backlog_limit" {print $2}' > ~/answers/backlog-limit
cat ~/answers/backlog-limit
```

- `awk '$1 == "backlog_limit" {print $2}'` reads each line as fields split at spaces, and prints the second field of the line whose first field is `backlog_limit`.
- `> ~/answers/backlog-limit` writes it into the file. The redirection is done by your own shell, as `learner`, which owns `~/answers`; only `auditctl` runs as root.

### What happened

You read the audit system from the kernel itself. `pid 592` is the link between the two halves: the kernel knows which process collects its records, and `systemctl` showed that service running. If `auditd` stopped, `pid` would drop to `0`, and records would pile up in the backlog until `backlog_limit`, then be lost (`lost` grows) or, with `-f 2`, stop the machine.

That is the answer to the prediction: raise `backlog_limit` (`-b`), so bursts fit in the queue, and look at `backlog_wait_time`, how long a busy process waits for room before a record is dropped. Both are trade-offs. A bigger queue costs kernel memory; a longer wait slows the programs that cause the records.

**What the trade-off feels like.** Imagine a script that opens thousands of forbidden files in a second. With a short queue, some records are lost, and nobody can say later which. With a long wait, the script itself is slowed, along with anything else that causes a record. The setting decides who carries the burden of a burst: the trail or the programs.

```quiz
question: "auditctl -s on a server prints pid 0 and a backlog close to backlog_limit. What does that mean?"
choices:
  - text: "No audit daemon is collecting records, so the kernel's queue is filling up and records will soon be lost"
    correct: true
    why: "pid is the daemon the kernel sends to; 0 means none (auditctl(8)). The backlog fills until the limit, then lost grows."
  - text: "Auditing is switched off"
    why: "That is enabled 0. The kernel is still auditing; nobody is reading."
  - text: "The rules are locked until a reboot"
    why: "That is enabled 2."
```

## Part 2 — A file watch on sudo's policy

### The idea

`/etc/sudoers` decides who may become root. One added line, `mallory ALL=(ALL) NOPASSWD: ALL`, gives an account the whole server. Permissions keep ordinary users out of the file, but an administrator, or anyone who has become one, can still change it. The audit trail's job is to make every such change visible afterwards: who, when, with which program, and whether it worked.

**Why watch a file that's already protected?** Permissions answer "may this account write here?". They can't answer "should it have?". For root the file's permission bits hardly ever say no, so the interesting question only begins afterwards. That is the gap a watch fills. It doesn't judge. It makes sure that there is something to judge by.

### How

A **file watch** asks the kernel to record access to one path. It has three parts (auditctl(8)):

| Option | Here | Meaning |
|---|---|---|
| `-w /etc/sudoers` | the path | the file (or folder) to watch |
| `-p wa` | the kinds of access | `w` write, `a` attribute change (owner, mode, extended attributes, times); also `r` read and `x` execute |
| `-k sudoers-change` | the key | a name written into every record this rule causes, up to 31 characters |

`-p` is not about the file's permission bits. The kernel turns the letters into a set of system calls that can do that kind of access, and records those calls when they touch the watched file (audit.rules(7)). A watch on writes and attribute changes covers editing the file, replacing it, and `chmod` or `chown` on it, but not reading it.

`auditctl` changes the kernel's rules **now, until the next restart of the rules**. Part 4 makes them permanent.

**The kernel holds the truth, the files hold the intention.** That difference will come back in Part 4. When you type a rule, it works at once, which is perfect for trying something out. It also means a server can look right while its files are wrong, and nobody notices until the next restart. A careful check always looks at both.

### Do it

**Predict.** Your watch will record attribute changes. Will a command that sets `/etc/sudoers` to the mode it already has (`chmod 0440`, it is `-r--r-----` now) be recorded?

**Task 2.** Add the watch, then list the kernel's rules:

```bash on:srv1
sudo auditctl -w /etc/sudoers -p wa -k sudoers-change
sudo auditctl -l
```

```text
Old style watch rules are slower
-w /etc/sudoers -p wa -k sudoers-change
```

```show
title: "A watch on /etc/sudoers"
text: "Step through adding the watch and reading it back from the kernel."
simplifies: "Output as printed on srv1. The syscall form of the same watch is in the text, not on the card."
scene: {type: terminal, host: "learner@srv1: ~", prompt: "$", from: "logs-audit-guest, audit 3.1.5 on AlmaLinux 9.9 aarch64 (capture run on a Mac, Dec 25)"}
simulate:
  - caption: "Before: the kernel holds no rules."
    run:
      cmd: "sudo auditctl -l"
      out: "No rules"
      hl: {"No rules": muted}
  - caption: "auditctl adds the watch. It works, and auditctl warns that this old form is slower."
    run:
      cmd: "sudo auditctl -w /etc/sudoers -p wa -k sudoers-change"
      out: "Old style watch rules are slower"
      hl: {"Old style watch rules are slower": warn}
  - caption: "The kernel lists it back: the path, the kinds of access (write, attribute change) and the key."
    run:
      cmd: "sudo auditctl -l"
      out: "-w /etc/sudoers -p wa -k sudoers-change"
      hl: {"-p wa": info, "-k sudoers-change": ok}
```

### What happened

The kernel now checks every write-like or attribute-changing system call against the path `/etc/sudoers`, and records a match with the key `sudoers-change`. Adding the rule is itself recorded: the audit log already has a `CONFIG_CHANGE` record with `op=add_rule key=sudoers-change` and your login name (`auid=learner`), so even changes to the audit rules leave a trace.

**Why log the change of a rule?** Someone who wants to do harm unseen would start by removing the rule that would see it. If removing a rule is an event of its own, the trail has a last entry that says who switched it off. Your own name is in this server's trail now for a good reason: you changed what it records.

The warning is auditctl(8)'s advice: `-w` is the old form, kept because many guides still use it. The current form of the same watch is a system call rule on the exit list, and the audit package's sample files write it this way:

```text
-a always,exit -F arch=b64 -F path=/etc/sudoers -F perm=wa -F key=sudoers-change
```

It does the same job; Part 3 explains each piece of that form. For one watch on one file the difference in speed is small, and this lab keeps `-w` because it reads more simply.

The prediction: yes. `chmod` to the same mode is still a `fchmodat` system call on the watched file, and the kernel records the call, not whether anything changed. Part 5 shows it.

```quiz
question: "A watch says -w /etc/sudoers -p wa. An administrator runs sudo cat /etc/sudoers. Is it recorded?"
choices:
  - text: "No: -p wa records writes and attribute changes, and cat only reads"
    correct: true
    why: "Reading is r. Watching reads of sudoers would record every sudo run, since sudo reads it each time."
  - text: "Yes: every access to a watched file is recorded"
    why: "Only the kinds of access in -p are recorded (auditctl(8))."
  - text: "Yes, because cat ran as root"
    why: "A watch doesn't care who; the user is a field in the record, not part of this rule."
```

## Part 3 — A system call rule for refused opens

### The idea

The second thing the team asked for has no single file: "a logged-in person tried to open a file they may not read", anywhere on the server. That is a **kind of system call with a kind of result**, so it needs a system call rule. It is one of the baseline rules published for servers: the audit package's `30-stig.rules`, which follows a Security Technical Implementation Guide (STIG), records unsuccessful file access by real users, under the key `access`.

**Why failures tell you more than successes.** People open thousands of files a day that they're allowed to open, and a list of those says little. A refusal means that somebody, or some program, tried something outside its limits. One is a typing mistake. A long row, across folders, under one name, is someone trying doors. You can only see the row if each refusal was written down. (This is the lesson's own reasoning about why baselines ask for it.)

### How

The rule, piece by piece:

```text
-a always,exit -F arch=b64 -S openat -F exit=-EACCES -F auid>=1000 -F auid!=unset -k access-denied
```

| Piece | Meaning (auditctl(8), audit.rules(7)) |
|---|---|
| `-a always,exit` | append to the **exit** list, checked as each system call returns (so the result is known), and `always` record a match |
| `-F arch=b64` | the 64-bit system call table of this machine (below) |
| `-S openat` | the system call to match: `openat`, which opens a file |
| `-F exit=-EACCES` | only when the call failed with `EACCES`, "Permission denied". A system call reports an error as a negative number, so the rule says `-EACCES` |
| `-F auid>=1000` | only for processes whose **login user ID** is 1000 or more: people with accounts, since `UID_MIN` in `/etc/login.defs` is 1000 here |
| `-F auid!=unset` | and not for processes with no login user ID at all, such as services started at boot |
| `-k access-denied` | the key |

All `-F` conditions must hold together. The baseline file pairs this rule with one for `-F exit=-EPERM`, "Operation not permitted", because a file access can fail with either code (audit.rules(7)); this lab keeps one, to read one result.

**Why `arch=b64`, and why it is right on every PYITE computer.** A system call is a number, and each processor family numbers them differently: `openat` is 56 on aarch64 (Apple silicon Macs, where this guest runs as `aarch64`) and 257 on x86_64 (most PCs). `-F arch=` tells `auditctl` which table to look the name up in (auditctl(8): the architecture as `uname -m` prints it). `b64` means "the 64-bit table of the machine I'm on", and `b32` the 32-bit one, so the same line is right on both of the guests PYITE builds.

On x86_64, which can also run 32-bit programs, the baseline files add a second rule with `arch=b32`; audit.rules(7) explains that the two tables don't line up, so a rule must say which one it means. aarch64 runs no 32-bit programs in this guest, so one rule is enough here. A rule without `arch` also loads, but the kernel then checks it against every system call, which audit.rules(7) says costs performance.

The tables really differ. On this aarch64 guest, `chmod` doesn't exist as a system call at all (only `fchmodat` does), so a rule copied from an x86_64 guide fails:

```text
$ sudo auditctl -a always,exit -F arch=b64 -S chmod -k test-chmod
Syscall name unknown: chmod
There was an error while processing parameters
```

The audit package's own README says the same: aarch64 has no `open`, so remove it from the sample rules there.

**One shell trap.** In your shell, `>` sends output to a file. Typed bare, `-F auid>=1000` becomes `-F auid` with its output sent to a file named `=1000`, and `auditctl` complains about the half it got:

```text
$ sudo auditctl -a always,exit -F arch=b64 -S openat -F exit=-EACCES -F auid>=1000 -F auid!=unset -k access-denied
-F missing operation for auid
There was an error while processing parameters
```

Quote the fields that hold `>`, `<` or `!` on the command line. In a rule file (Part 4) no shell reads the line, so the quotes stay out.

**It fails safely here, but not always.** This mistake announced itself, because half a condition isn't a valid rule. The more dangerous version is a rule that is valid and means something else. So always list the rules after loading them, and read what came back, rather than trusting what you typed.

### Do it

**Predict.** `auditctl -l` prints what the kernel holds. Will it print `auid!=unset` as you typed it?

**Task 3.** Add the rule, with the quotes, and list the rules:

```bash on:srv1
sudo auditctl -a always,exit -F arch=b64 -S openat -F exit=-EACCES -F 'auid>=1000' -F 'auid!=unset' -k access-denied
sudo auditctl -l
```

```text
-w /etc/sudoers -p wa -k sudoers-change
-a always,exit -F arch=b64 -S openat -F exit=-EACCES -F auid>=1000 -F auid!=-1 -F key=access-denied
```

```show
title: "The same name, different system call tables"
text: "Step through the rules auditctl takes and refuses on srv1's aarch64 kernel."
simplifies: "Output as printed on srv1 (aarch64); on an x86_64 guest the chmod rule loads, and the record's arch says x86_64."
scene: {type: terminal, host: "learner@srv1: ~", prompt: "$", from: "logs-audit-guest, audit 3.1.5, AlmaLinux 9.9: Mac aarch64 and yoga x86_64 captures, Dec 25"}
simulate:
  - caption: "A rule copied from an x86_64 guide: aarch64 has no chmod system call, only fchmodat, so auditctl refuses it."
    run:
      cmd: "sudo auditctl -a always,exit -F arch=b64 -S chmod -k test-chmod"
      out: |
        Syscall name unknown: chmod
        There was an error while processing parameters
      hl: {"Syscall name unknown: chmod": bad}
  - caption: "The refused-open rule typed bare: the shell takes >=1000 as a redirection, so auditctl gets -F auid with nothing after it."
    run:
      cmd: "sudo auditctl -a always,exit -F arch=b64 -S openat -F exit=-EACCES -F auid>=1000 -k demo"
      out: |
        -F missing operation for auid
        There was an error while processing parameters
      hl: {"-F missing operation for auid": bad}
  - caption: "Quoted (the middle of the line is shortened here), the shell passes the fields whole and the rule loads."
    run:
      cmd: "sudo auditctl -a always,exit … -F exit=-EACCES -F 'auid>=1000' -F 'auid!=unset' -k access-denied"
      out: ""
  - caption: "The kernel lists both rules. It writes unset as -1, and the system call rule's key as -F key=."
    run:
      cmd: "sudo auditctl -l"
      out: |
        -w /etc/sudoers -p wa -k sudoers-change
        -a always,exit -F arch=b64 -S openat -F exit=-EACCES -F auid>=1000 -F auid!=-1 -F key=access-denied
      hl: {"auid!=-1": info, "arch=b64": ok}
```

### What happened

The kernel holds two rules now. It printed your rule back in its own words: `auid!=unset` came back as `auid!=-1`, because "unset" is stored as the number −1 (audit.rules(7): `unset`, `-1` and `4294967295` all mean "no login user ID"), and the key as `-F key=access-denied`, the system call form of `-k`. That is the answer to the prediction.

Every `openat` on srv1 that returns `EACCES` to a process with a login user ID of 1000 or more is now recorded, whoever the process runs as. That last part matters, and Part 5 shows why: the login user ID follows a person through `sudo`, so the rule also records a refused open by a program that a person started as root.

```quiz
question: "You copy a rule with -F arch=b64 -S open,openat from an x86_64 guide to an aarch64 server, and auditctl refuses it. Why, and what is the fix?"
choices:
  - text: "aarch64 has no open system call; remove it from the rule and keep openat"
    correct: true
    why: "The tables differ by architecture; the audit package's README says to delete calls an architecture lacks."
  - text: "arch=b64 is only for x86_64; write arch=aarch64 instead"
    why: "b64 means the 64-bit table of the machine you are on, aarch64 included (auditctl(8))."
  - text: "A rule may name only one system call"
    why: "Several calls in one rule are normal and checked together (audit.rules(7))."
```

## Part 4 — Rules that last: rules.d and augenrules

### The idea

Everything you added lives in the kernel's memory. When the audit rules are loaded again, at the next boot or when someone reloads them, the kernel starts from the files on disk, and the first line of AlmaLinux's file is `-D`: delete all rules. A rule that exists only because someone typed `auditctl` is gone after a restart, and an assessor who reboots the server finds no trail.

**Why start by deleting everything?** It looks brutal, but it makes the result predictable. After a load, the kernel holds what the files say and nothing else, whatever was there before. Without that first line, the outcome would depend on the server's history, and two servers with the same files could end up with different rules.

### How

The permanent rules live in files in `/etc/audit/rules.d/`. `augenrules` builds the one file the system loads, `/etc/audit/audit.rules`, from them (augenrules(8)):

- It reads only files whose names end in `.rules`, in natural sort order (as `ls -v` sorts), and drops comments and blank lines.
- The last `-D` goes first, the last `-b` second, the last `-f` third, and the last `-e` at the very end, wherever they were written.
- `augenrules --check` says whether `audit.rules` would change; `augenrules --load` builds it if needed and loads it into the kernel.

The numbers in file names are a convention from the audit package's README: 10 for the audit system's own settings, 30 for the main baseline rules, 50 for server-specific rules, 70 for local rules, 90 to finalize (lock). So a site's own rules go in a file like `70-local.rules`.

**What the numbers are for.** Order matters, since the kernel stops at the first rule that matches. The numbers make the order visible and leave gaps, so an exception can be placed before the general rule it belongs to. They also show ownership at a glance: what came from the published baseline, and what this site added. When the baseline is updated, you can replace its files and leave yours alone.

See what happens to rules typed with `auditctl` when the rules are loaded again. With your two rules in the kernel and no new file yet:

```bash on:srv1
sudo augenrules --load
sudo auditctl -l
```

```text
/sbin/augenrules: No change
No rules
enabled 1
failure 1
pid 592
…
No rules
```

`augenrules` found nothing new to build (`No change`) and loaded `audit.rules` as it is. Loading prints a few lines of its own, the audit status among them (shortened to `…` here: it printed it three times). The last line, from `auditctl -l`, is `No rules`: the file's `-D` deleted your rules. So write the rules in a file first.

### Do it

**Predict.** Your file will hold only the two rules. Where in the built `audit.rules` will they land: before or after the `-D`?

**Task 4.** Add both rules again, this time in `/etc/audit/rules.d/70-local.rules`, and load them:

```bash on:srv1
sudo tee /etc/audit/rules.d/70-local.rules > /dev/null <<'EOF'
# site rules: changes to sudo's policy, and files a logged-in user was refused
-w /etc/sudoers -p wa -k sudoers-change
-a always,exit -F arch=b64 -S openat -F exit=-EACCES -F auid>=1000 -F auid!=unset -k access-denied
EOF
sudo augenrules --load
```

- `sudo tee <file> > /dev/null` writes what comes in on its input to the file as root; `> /dev/null` throws away the copy `tee` would print.
- `<<'EOF'` … `EOF` is a *here document*: the lines between are the input. The quotes around `EOF` keep the shell from changing anything inside, so `>=` and `!=` arrive as written, no quotes needed.

`augenrules --load` prints the audit status again when it is done. Now read what it built, and what the kernel holds:

```bash on:srv1
sudo cat /etc/audit/audit.rules
sudo augenrules --check
sudo auditctl -l
```

```text
## This file is automatically generated from /etc/audit/rules.d
-D
-b 8192
-f 1
-w /etc/sudoers -p wa -k sudoers-change
-a always,exit -F arch=b64 -S openat -F exit=-EACCES -F auid>=1000 -F auid!=unset -k access-denied
--backlog_wait_time 60000
/sbin/augenrules: No change
-w /etc/sudoers -p wa -k sudoers-change
-a always,exit -F arch=b64 -S openat -F exit=-EACCES -F auid>=1000 -F auid!=-1 -F key=access-denied
```

```show
title: "From rules.d to the kernel"
text: "Step through augenrules building audit.rules from the files and loading it."
simplifies: "Output as printed on srv1; augenrules' status lines after --load are left out."
scene: {type: terminal, host: "learner@srv1: ~", prompt: "$", from: "logs-audit-guest, audit 3.1.5 on AlmaLinux 9.9 aarch64 (capture run on a Mac, Dec 25)"}
simulate:
  - caption: "Rules typed with auditctl live in the kernel only. Loading the files again starts with -D, and they are gone."
    run:
      cmd: "sudo augenrules --load; sudo auditctl -l"
      out: |
        /sbin/augenrules: No change
        No rules
        enabled 1
        …
        No rules
      hl: {"No change": info}
  - caption: "So the rules go in a file of their own. Inside the file no shell reads the line: no quotes."
    run:
      cmd: "sudo cat /etc/audit/rules.d/70-local.rules"
      out: |
        # site rules: changes to sudo's policy, and files a logged-in user was refused
        -w /etc/sudoers -p wa -k sudoers-change
        -a always,exit -F arch=b64 -S openat -F exit=-EACCES -F auid>=1000 -F auid!=unset -k access-denied
      hl: {"-k sudoers-change": info, "-k access-denied": info}
  - caption: "augenrules merged audit.rules and 70-local.rules: -D, -b and -f went to the top, and the rules follow."
    run:
      cmd: "sudo cat /etc/audit/audit.rules"
      out: |
        ## This file is automatically generated from /etc/audit/rules.d
        -D
        -b 8192
        -f 1
        -w /etc/sudoers -p wa -k sudoers-change
        -a always,exit -F arch=b64 -S openat -F exit=-EACCES -F auid>=1000 -F auid!=unset -k access-denied
        --backlog_wait_time 60000
      hl: {"-D": warn, "-w /etc/sudoers": ok}
  - caption: "The file on disk matches what was loaded, and the kernel holds both rules."
    run:
      cmd: "sudo augenrules --check; sudo auditctl -l"
      out: |
        /sbin/augenrules: No change
        -w /etc/sudoers -p wa -k sudoers-change
        -a always,exit -F arch=b64 -S openat -F exit=-EACCES -F auid>=1000 -F auid!=-1 -F key=access-denied
      hl: {"No change": ok}
```

### What happened

`augenrules` read `audit.rules` (AlmaLinux's settings) and `70-local.rules` (yours) from `rules.d` and wrote `/etc/audit/audit.rules`, the file loaded at every boot. The `-D` landed first, as augenrules(8) promises, so a load always starts clean and then adds your rules: the answer to the prediction. `--backlog_wait_time` kept its place after the rules; only `-D`, `-b`, `-f` and `-e` are moved. `--check` then said the built file matches the parts, and `auditctl -l` shows the kernel loaded them.

Don't edit `/etc/audit/audit.rules` by hand: its first line says it is generated, and the next `augenrules` run overwrites it.

**Locking the rules: `-e 2`.** A baseline usually ends with a file such as `99-finalize.rules` that holds one line, `-e 2`. augenrules moves it to the very end, so the rules load first and then the kernel locks them: `auditctl -s` shows `enabled 2`, and every attempt to add, delete or change a rule, or to switch auditing off, is refused until the machine reboots (auditctl(8)).

It protects the trail from someone who has become root, because the change they would need is a reboot, which is noisy and is recorded. It also means a mistake in the rules can only be fixed by fixing the file and rebooting. This lab doesn't lock srv1: the checks and **Reset** need to change rules while the server runs.

**When to lock.** Late. Locking a rule set that is still changing means a restart for every correction, and people soon learn to leave the lock off. Run unlocked until the rules have been quiet for a while and you've read some of what they produce. Then lock, and make changing them a planned event.

```quiz
question: "A colleague adds a rule with auditctl on Friday. On Monday, after a reboot, it is gone. Why?"
choices:
  - text: "auditctl changes the kernel only; at boot the rules are loaded from audit.rules, built from rules.d, and its -D deletes the rest"
    correct: true
    why: "Permanent rules go in /etc/audit/rules.d/*.rules and are loaded with augenrules --load."
  - text: "Rules expire after 48 hours"
    why: "Rules have no lifetime; they last until they are deleted or the kernel restarts."
  - text: "The server was in immutable mode"
    why: "-e 2 refuses new rules at once; it doesn't remove them later."
```

## Part 5 — Causing the events, and finding them

### The idea

A rule is only proven by an event. The team wants to see, from the log, the two things they asked about: a change to `/etc/sudoers`, and a refused open, both made by a person. So you make them yourself, as an administrator and as an ordinary user would, and then find them with `ausearch`.

**Test the camera, not only the wiring.** A loaded rule proves that the kernel accepted a sentence. It doesn't prove that the sentence says what you meant. Causing the event and finding it again tests the whole chain at once: rule, kernel, queue, daemon, disk and your own search. Do this after every change of the rules, and again after an upgrade of the system.

### How

`ausearch` reads the audit log and prints whole events, all the records of each together (ausearch(8)). The options this Part uses:

| Option | Matches | Here |
|---|---|---|
| `-k sudoers-change` | the rule key | everything one rule recorded |
| `-ua 1000` | user ID, effective user ID **or** login user ID | anything you did, as yourself or through `sudo` |
| `-ui 1000` | the user ID only | what ran with your own user ID, not through `sudo` |
| `-x /usr/bin/cat` | the program (executable) | one program's events |
| `-sv no` | whether the system call succeeded (`yes` or `no`) | refused calls |
| `-f /etc/shadow` | a file name | events about one file |
| `-i` | turns numbers into names | `auid=1000` becomes `auid=learner` |

### Do it

**Predict.** You will run `chmod` through `sudo`. Which user will the record say ran it, and which user logged in?

**Task 5.** Cause the two events. First an administrator's change to sudoers, with `sudo`; it sets the mode the file already has, so nothing really changes. Then, as yourself, try to read the password hashes:

```bash on:srv1
sudo chmod 0440 /etc/sudoers
cat /etc/shadow
```

```text
cat: /etc/shadow: Permission denied
```

Now find them. The sudoers change, by key and program:

```bash on:srv1
sudo ausearch -k sudoers-change -x /usr/bin/chmod -i | tail -n 5
```

```text
----
type=PROCTITLE msg=audit(12/26/2026 03:51:56.261:976) : proctitle=chmod 0440 /etc/sudoers
type=PATH msg=audit(12/26/2026 03:51:56.261:976) : item=0 name=/etc/sudoers inode=17097381 dev=fc:04 mode=file,440 ouid=root ogid=root rdev=00:00 obj=system_u:object_r:etc_t:s0 nametype=NORMAL cap_fp=none cap_fi=none cap_fe=0 cap_fver=0 cap_frootid=0
type=CWD msg=audit(12/26/2026 03:51:56.261:976) : cwd=/home/learner
type=SYSCALL msg=audit(12/26/2026 03:51:56.261:976) : arch=x86_64 syscall=fchmodat success=yes exit=0 a0=AT_FDCWD a1=0x55e1807e7660 a2=0440 a3=0x0 items=1 ppid=2093 pid=2094 auid=learner uid=root gid=root euid=root suid=root fsuid=root egid=root sgid=root fsgid=root tty=(none) ses=42 comm=chmod exe=/usr/bin/chmod subj=unconfined_u:unconfined_r:unconfined_t:s0-s0:c0.c1023 key=sudoers-change
```

And your refused read, by key, your own user ID and program:

```bash on:srv1
sudo ausearch -k access-denied -ui 1000 -x /usr/bin/cat -i | tail -n 5
```

```text
----
type=PROCTITLE msg=audit(12/26/2026 03:51:56.333:979) : proctitle=cat /etc/shadow
type=PATH msg=audit(12/26/2026 03:51:56.333:979) : item=0 name=/etc/shadow inode=16961994 dev=fc:04 mode=file,000 ouid=root ogid=root rdev=00:00 obj=system_u:object_r:shadow_t:s0 nametype=NORMAL cap_fp=none cap_fi=none cap_fe=0 cap_fver=0 cap_frootid=0
type=CWD msg=audit(12/26/2026 03:51:56.333:979) : cwd=/home/learner
type=SYSCALL msg=audit(12/26/2026 03:51:56.333:979) : arch=x86_64 syscall=openat success=no exit=EACCES(Permission denied) a0=AT_FDCWD a1=0x7ffe30dc5ebc a2=O_RDONLY a3=0x0 items=1 ppid=2095 pid=2096 auid=learner uid=learner gid=learner euid=learner suid=learner fsuid=learner egid=learner sgid=learner fsgid=learner tty=(none) ses=42 comm=cat exe=/usr/bin/cat subj=unconfined_u:unconfined_r:unconfined_t:s0-s0:c0.c1023 key=access-denied
```

These records come from an x86_64 guest: on a Mac with Apple silicon `arch=` says `aarch64`, but the names are the same. Your times, serial numbers and process IDs will differ.

Search by key without naming the program, and you will see more than your `cat`. `--format text` prints each event as one plain sentence (Part 6):

```bash on:srv1
sudo ausearch -k access-denied -x sshd-session --format text | tail -n 2
sudo ausearch -k access-denied -ui 1000 --format text | tail -n 2
```

```text
At 03:53:14 12/26/2026 learner, acting as root, unsuccessfully opened-file /etc/shadow using /usr/libexec/openssh/sshd-session
At 03:53:30 12/26/2026 learner, acting as root, unsuccessfully opened-file /etc/shadow using /usr/libexec/openssh/sshd-session
At 03:53:15 12/26/2026 learner unsuccessfully opened-file /proc/1/environ using /usr/bin/systemd-tmpfiles
At 03:53:15 12/26/2026 learner unsuccessfully opened-file /proc/1/environ using /usr/bin/systemctl
```

```show
title: "One refused open, from cat to audit.log"
text: "Step through what happens between your cat and the record ausearch finds."
simplifies: "One event is drawn; the PROCTITLE, PATH and CWD records of the same event are counted, not shown. The permission check before the audit rule is drawn as one step."
scene:
  type: ladder
  parties: [{shell: "learner's shell"}, {kernel: "srv1's kernel"}, {auditd: auditd}, {log: audit.log}]
  from: "logs-audit-guest, audit 3.1.5 on AlmaLinux 9.9 x86_64 (capture run on yoga, Dec 25)"
simulate:
  - caption: "cat asks the kernel to open /etc/shadow for reading: the openat system call, as uid 1000, with login user ID 1000."
    send: [{from: shell, to: kernel, label: "openat /etc/shadow O_RDONLY"}]
  - caption: "The file's mode is 000 and you are not root, so the call fails with EACCES (Permission denied)."
    send: [{from: kernel, to: shell, label: "EACCES", drop: "Permission denied"}]
  - caption: "As the call returns, the exit list is checked: openat, arch b64, exit -EACCES, auid 1000. The access-denied rule matches."
    mark: {kernel: "rule matches"}
  - caption: "The kernel queues the event's records with the key access-denied, and auditd reads them."
    send: [{from: kernel, to: auditd, label: "SYSCALL + PATH + CWD + PROCTITLE"}]
  - caption: "auditd writes them to /var/log/audit/audit.log, one line each, sharing one serial number."
    send: [{from: auditd, to: log, label: "4 records, key=access-denied"}]
```

### What happened

Both events are there, and each was found from a different direction: by the rule's key, narrowed by user, program and result. The `chmod` record answers the prediction: `uid=root` ran the program, because `sudo` made it root, and `auid=learner` is the person who logged in and typed `sudo`. Part 6 reads the record field by field.

The searches without the program show the cost of a broad rule: most `access-denied` events on srv1 are not your `cat`.

- `sshd-session`, the SSH server's process for one login, tries to open `/etc/shadow` as each session starts. It runs as root and is still refused, and the login works anyway: whatever it wanted from the file, it could do without. By that point the SSH server has already set the login user ID to the person logging in (its Pluggable Authentication Modules (PAM) stack runs `pam_loginuid` in the session phase), so every one of these records says `auid=learner` and `acting as root`.
- Programs of your own login session, such as `systemctl` and `systemd-tmpfiles` started by systemd's per-user service manager, try to read `/proc/1/environ`, the environment of process 1, which only root may read. They run as you (`uid=learner`), so `-ui 1000` alone doesn't separate them from your `cat`.

Every **CLI** session, and every run of the **Checks**, logs in over SSH and adds a few. None of them is an attack: a refused open is often just a program trying something it can live without. That is why a good search starts from the key and then narrows by the fields that matter: `-x` for the program, `-ui` to tell what you ran as yourself from what ran as root under your login, `-sv` for the result.

The rule itself is what the baseline asks for; a site that wants less noise can put a `never` rule for one known program above it (the first matching rule wins, auditctl(8)), and audit.rules(7) reminds you that every rule costs time on every system call.

```quiz
question: "ausearch -k access-denied -ua 1000 lists hundreds of events, but you only ran cat once. Which search finds just yours?"
choices:
  - text: "Add -ui 1000 -x /usr/bin/cat: your user ID and the program, not only your login user ID"
    correct: true
    why: "-ua matches uid, euid or auid, so root processes started under your login match too (ausearch(8))."
  - text: "Add -i"
    why: "-i only turns numbers into names; it doesn't filter."
  - text: "There is no way: the rule must be changed"
    why: "The records carry exe, uid and success; ausearch can filter on each."
```

## Part 6 — Reading one event, field by field

### The idea

An investigator doesn't read audit logs like a story; they read records like forms, one field at a time, and each field answers one question. Read the `chmod` event as the team will.

**Why so many fields for "who".** The audit project's guide explains it with a few examples. The current user isn't enough, because of sudo. The process number alone probably isn't enough to reconstruct events, so the program's name is recorded as well. The program's file isn't enough, because for a script it's only the interpreter. And one person may be logged in twice, so the session is needed as well ([Writing Good Events](https://github.com/linux-audit/audit-documentation/wiki/SPEC-Writing-Good-Events)). Each field closes a gap that another leaves open.

### How

`--format text` (ausearch(8)) turns an event into one plain sentence, which is the quickest way to see what an event is about:

```bash on:srv1
sudo ausearch -k sudoers-change -x /usr/bin/chmod --format text | tail -n 1
```

```text
At 03:51:56 12/26/2026 learner, acting as root, successfully changed-file-permissions-of /etc/sudoers to 0440 using /usr/bin/chmod
```

Now the same event as the kernel wrote it, without `-i`:

```bash on:srv1
sudo ausearch -k sudoers-change -x /usr/bin/chmod | tail -n 5
```

```text
time->Sat Dec 26 03:51:56 2026
type=PROCTITLE msg=audit(1798257116.261:976): proctitle=63686D6F640030343430002F6574632F7375646F657273
type=PATH msg=audit(1798257116.261:976): item=0 name="/etc/sudoers" inode=17097381 dev=fc:04 mode=0100440 ouid=0 ogid=0 rdev=00:00 obj=system_u:object_r:etc_t:s0 nametype=NORMAL cap_fp=0 cap_fi=0 cap_fe=0 cap_fver=0 cap_frootid=0
type=CWD msg=audit(1798257116.261:976): cwd="/home/learner"
type=SYSCALL msg=audit(1798257116.261:976): arch=c000003e syscall=268 success=yes exit=0 a0=ffffff9c a1=55e1807e7660 a2=120 a3=0 items=1 ppid=2093 pid=2094 auid=1000 uid=0 gid=0 euid=0 suid=0 fsuid=0 egid=0 sgid=0 fsgid=0 tty=(none) ses=42 comm="chmod" exe="/usr/bin/chmod" subj=unconfined_u:unconfined_r:unconfined_t:s0-s0:c0.c1023 key="sudoers-change"
```

Read the `SYSCALL` record (the last line) field by field:

| Field | Raw | With `-i` | It answers |
|---|---|---|---|
| `type=SYSCALL` | | | what kind of record: the system call that caused the event. The event's other records (`PATH`, `CWD`, `PROCTITLE`) add the file, the folder it ran in, and the full command line |
| `msg=audit(1798257116.261:976)` | seconds since 1970, then `:` and a serial number | `12/26/2026 03:51:56.261:976` | **when**, and **which event**: every record with serial `976` belongs to this event (ausearch(8), the event ID) |
| `arch=c000003e` | the kernel's code for the architecture | `x86_64` (on aarch64: `c00000b7`) | which system call table the number below is from |
| `syscall=268` | the number (53 on aarch64) | `fchmodat` | **what** was done: change a file's mode |
| `success=yes` `exit=0` | | | **did it work**: the call returned 0, so yes. A refused call shows `success=no exit=-13` (`EACCES`) |
| `auid=1000` | the login user ID | `learner` | **who logged in**: set by SSH at login, kept through `sudo` |
| `uid=0` | the user ID | `root` | **who the program ran as**: root, because of `sudo` |
| `ses=42` | the login session | | which login: two SSH sessions of the same person have different numbers |
| `comm="chmod"` `exe="/usr/bin/chmod"` | | | **with which program**: the command name, and the full path of the program file |
| `key="sudoers-change"` | | | **which rule** recorded it |

The `PATH` record adds the object: `name="/etc/sudoers"` and its mode after the call, `0100440` (a regular file, mode 440).

`proctitle=` in the raw log is written in hexadecimal: `63686D6F64…` is `chmod 0440 /etc/sudoers`. Audit hex-encodes values that a user could fill with spaces or tricks, so a value can never pose as another field; `-i` decodes them.

```show
title: "The sudoers change, field by field"
text: "Step through the SYSCALL record of the chmod event and what each field answers."
simplifies: "Twelve of the record's fields; the register values (a0–a3), group IDs, terminal and SELinux context are left out."
scene:
  type: table
  from: "logs-audit-guest, audit 3.1.5 on AlmaLinux 9.9 x86_64 (capture run on yoga, Dec 25), event 976"
tables:
  "SYSCALL record, event 976":
    columns: [field, raw, "-i", answers]
    rows: []
simulate:
  - caption: "When, and which event: the time in seconds since 1970, and the serial number every record of this event shares."
    tables: {"SYSCALL record, event 976": {set: [["msg", "1798257116.261:976", "12/26/2026 03:51:56", "when; event 976"]]}}
  - caption: "What was done: system call 268 in the x86_64 table, which -i names fchmodat (53 on aarch64)."
    tables: {"SYSCALL record, event 976": {set: [["arch", "c000003e", "x86_64", "which table"], ["syscall", "268", "fchmodat", "what"]]}}
  - caption: "Did it work: success=yes, exit 0. A refused call would say success=no exit=-13."
    tables: {"SYSCALL record, event 976": {set: [["success / exit", "yes / 0", "yes / 0", "it worked"]]}}
    mark: {"SYSCALL record, event 976": {"success / exit": ok}}
  - caption: "Who: the program ran as root (uid 0), but the person who logged in is learner (auid 1000), in session 42."
    tables: {"SYSCALL record, event 976": {set: [["uid", "0", "root", "ran as"], ["auid", "1000", "learner", "logged in as"], ["ses", "42", "42", "which login"]]}}
    mark: {"SYSCALL record, event 976": {"uid": warn, "auid": ok}}
  - caption: "With which program, and which rule recorded it."
    tables: {"SYSCALL record, event 976": {set: [["exe", "/usr/bin/chmod", "/usr/bin/chmod", "program"], ["key", "sudoers-change", "sudoers-change", "rule"]]}}
```

**Predict.** If you had run `sudo -i` first and then `chmod` in the root shell, would `auid` change?

**Task 6.** Write the login name audit recorded for the change to `/etc/sudoers` (the `auid` of the `chmod` event, as `-i` prints it) into `~/answers/changed-by`:

```bash on:srv1
sudo ausearch -k sudoers-change -x /usr/bin/chmod -i | grep -o ' auid=[^ ]*' | tail -n 1
```

Then write just the name, for example with `echo <name> > ~/answers/changed-by`.

- `grep -o ' auid=[^ ]*'` prints only the matching part: a space, `auid=`, and everything up to the next space. The space in front keeps it from matching `fsuid=` or `suid=`.
- `tail -n 1` keeps the latest.

### What happened

The record named two users, and only one of them is the answer to "who changed sudoers": `uid=root` says what the program could do, and `auid=learner` says who did it. That is the whole point of the login user ID: `pam_loginuid` sets it when a person logs in (in the SSH server's and the console's PAM stacks), and nothing in `sudo` or `su` changes it (pam_loginuid(8)). The answer to the prediction is no: `sudo -i` starts a root shell, but the shell, and every program you start from it, keeps `auid=learner`.

**What it still doesn't prove.** The record names an account, not a human being. If the password was shared or stolen, or somebody sat down at an unlocked screen, the trail points to the wrong person with perfect confidence. That is why shared accounts and audit trails don't go together, and why an investigator asks next where the session came from.

On srv1, `auditctl -s` showed `loginuid_immutable 0 unlocked`: a process with the right capability could still change its login user ID. `--loginuid-immutable` (in the audit package's `10-base-config.rules`) locks it once set, which makes the field harder to fake. auditctl(8) notes it can cause problems in some kinds of containers.

```quiz
question: "A record shows uid=root auid=unset. What does it tell you?"
choices:
  - text: "A process no person logged in to start, such as a service started at boot, ran as root"
    correct: true
    why: "auid is unset (-1) for processes not descended from a login (audit.rules(7))."
  - text: "Someone hid their identity with sudo"
    why: "sudo keeps the login user ID; it doesn't unset it."
  - text: "root logged in on the console"
    why: "A root login sets auid=root (0), not unset."
```

## Part 7 — A report with aureport

### The idea

`ausearch` answers "show me this event". A reviewer's first question is wider: "how many, of what kind, and by whom?" `aureport` reads the same log and counts (aureport(8)). A report is also what you hand to someone who will never log in to the server.

**Two tools for two moods.** With one tool you follow a suspicion; with the other you look for one. A summary also has a use on days when nothing is wrong. If you know that a normal week shows about a hundred refused opens, a week with ten thousand stands out at once. Without that memory, both are just numbers.

### How

| Option | Report |
|---|---|
| (none) | the summary report: totals of every kind of event in the log |
| `-k` | by rule key |
| `-f` | file events |
| `-x` | by program |
| `-u` | by user |
| `--failed` / `--success` | only events that failed, or worked |
| `--summary` | totals for the chosen report, instead of one line per event |
| `-i` | names instead of numbers |

### Do it

How many events each rule has recorded so far:

```bash on:srv1
sudo aureport -k --summary -i
```

```text
Key Summary Report
===========================
total  key
===========================
125  access-denied
4  sudoers-change
```

Failed file accesses, by program:

```bash on:srv1
sudo aureport -x --summary -i --failed
```

```text
Failed Executable Summary Report
=================================
total  file
=================================
80  /usr/lib/systemd/systemd
24  /usr/libexec/openssh/sshd-session
13  /usr/lib/systemd/user-environment-generators/30-systemd-environment-d-generator
13  /usr/lib/systemd/user-generators/systemd-xdg-autostart-generator
13  /usr/bin/systemctl
13  /usr/bin/systemd-tmpfiles
1  /usr/bin/cat
```

**Predict.** The report of failed file events by file will list `/etc/shadow`. Will the count match the number of times you ran `cat`?

**Task 7.** Write aureport's report of failed file accesses, with names, into `~/answers/failed-files.txt`, and read it:

```bash on:srv1
sudo aureport -f -i --failed > ~/answers/failed-files.txt
head -n 12 ~/answers/failed-files.txt
```

```text
File Report
===============================================
# date time file syscall success exe auid event
===============================================
1. 12/26/2026 03:50:27 /etc/shadow openat no /usr/libexec/openssh/sshd-session learner 634
2. 12/26/2026 03:50:28 /etc/shadow openat no /usr/lib/systemd/systemd learner 640
3. 12/26/2026 03:50:28 /proc/1/environ openat no /usr/lib/systemd/systemd learner 642
4. 12/26/2026 03:50:28 /proc/1/environ openat no /usr/lib/systemd/user-environment-generators/30-systemd-environment-d-generator learner 643
5. 12/26/2026 03:50:28 /proc/1/environ openat no /usr/lib/systemd/user-generators/systemd-xdg-autostart-generator learner 644
6. 12/26/2026 03:50:28 /sys/module/fuse/uevent openat no /usr/lib/systemd/systemd learner 645
7. 12/26/2026 03:50:28 /sys/module/configfs/uevent openat no /usr/lib/systemd/systemd learner 646
```

The columns: a running number, date and time, the file, the system call, whether it worked, the program, the login user (`auid`) and the event's serial number, which you can give to `ausearch -a <serial>` to see the whole event.

```show
title: "What srv1's log holds, counted"
text: "Step through aureport's reports, from the rule keys to the programs behind the refused opens."
simplifies: "Totals from one capture run; yours grow with every CLI login and every Check."
scene:
  type: table
  from: "logs-audit-guest, audit 3.1.5 on AlmaLinux 9.9 (capture run, Dec 25)"
tables:
  "aureport -k --summary":
    columns: [key, total]
    rows: []
  "aureport -x --summary --failed":
    columns: [program, total]
    rows: []
simulate:
  - caption: "By key: the refused-open rule has caught 125 events, the sudoers watch 4."
    tables: {"aureport -k --summary": {set: [["access-denied", "125"], ["sudoers-change", "4"]]}}
  - caption: "By program, failed events only: systemd for your login tops the list, then the SSH server's session process."
    tables: {"aureport -x --summary --failed": {set: [["systemd", "80"], ["sshd-session", "24"], ["systemctl", "13"], ["systemd-tmpfiles", "13"]]}}
    mark: {"aureport -x --summary --failed": {"systemd": warn, "sshd-session": warn}}
  - caption: "And your cat, the one refused read you made on purpose: 1."
    tables: {"aureport -x --summary --failed": {set: [["cat", "1"]]}}
    mark: {"aureport -x --summary --failed": {"cat": ok}}
```

### What happened

The reports count what the rules caught, and they are honest about the noise. `/etc/shadow` is on the list of failed files 40 times in this run, while the report by program shows one refused `cat`: the rest came from the SSH server's session process and from systemd as your logins started. So the count is far bigger than the times you ran `cat`, which answers the prediction. A report is a starting point: it tells you where to look, and `ausearch -a <serial>` shows what each line really was.

**Noise is a finding too.** Programs that fail again and again are telling you something: a wrong permission, a leftover setting, or simply a habit of trying. Look into the biggest one once, write down why it is harmless, and only then consider an exception for it. An exception that nobody understood at the time is a blind spot with a date on it.

For a reviewer, the pair is the method: `aureport` to see the shape of the log (which keys, which programs, which users), then `ausearch` by key, user and program to read the events behind the numbers.

```quiz
question: "aureport -k --summary shows 4 events for sudoers-change, but you ran chmod on sudoers once. Where do the others come from?"
choices:
  - text: "Adding and removing the rule are recorded under its key too"
    correct: true
    why: "auditctl's add_rule and remove_rule are CONFIG_CHANGE events with the rule's key: adding it (Task 2), -D removing it and augenrules adding it again (Task 4)."
  - text: "aureport counts each record, not each event"
    why: "It counts events; the records of one event share one serial number."
  - text: "Somebody else changed it"
    why: "Possible on a real server, and the auid in each event would say who: that is what ausearch -k sudoers-change -i is for."
```

> **Think about it:** the trail is on the same disk as the server it records. What would an attacker who became root do to it, and how do `-e 2`, sending records to another machine (auditd's remote plugin, `audisp-remote`) and auditd's disk-full actions each make that harder?

## Summary

- You proved that auditing works on srv1: the kernel reported auditing on, a daemon collecting its records, and no records lost.
- This lab needs a virtual machine because the kernel takes audit commands only from its initial PID namespace, and a container has a namespace of its own.
- You added two rules: a watch for writes and attribute changes on the sudoers file, and a system call rule for opens refused to logged-in people.
- A rule typed with auditctl lasts only until the rules are loaded again. You made yours permanent in a file under /etc/audit/rules.d and loaded it with augenrules.
- System call tables differ between processor families, so a rule must name its architecture and only calls that exist there.
- You caused both events and found them by key, program and user. A broad rule also records harmless refusals, so a search starts from the key and then narrows.
- In the record of your sudo command, the user ID says root and the login user ID says learner. The trail names the account that logged in, not the human being behind it.
- aureport shows the shape of the log in totals, and ausearch shows the events behind a number.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Guest | The virtual machine that runs inside the lab node, with its own kernel | Why this lab needs a whole VM |
| Key | A short name on a rule, copied into every record the rule causes | The pieces you use |
| Login user ID (auid) | The user ID set when a person logs in and kept through sudo and su | The pieces you use |
| Backlog limit | How many records the kernel may hold while they wait for auditd | Part 1 |
| Lost | The count of records thrown away because the queue overflowed | Part 1 |
| File watch | A rule that records chosen kinds of access to one path | Part 2 |
| System call rule | A rule that records a kind of system call, here one with a certain result | Part 3 |
| Exit list | The rules checked as each system call returns, when the result is known | Part 3 |
| augenrules | The tool that builds one rule file from the files in rules.d and loads it | Part 4 |
| Immutable (locked) rules | Rules the kernel refuses to change until a reboot | Part 4 |
| Serial number | The number shared by every record of one event | Part 6 |
| aureport | The tool that counts and summarizes the events in the audit log | Part 7 |

## Verify

```console
labctl check logs-audit-guest
```

The **Checks** panel runs the same checks, in the guest as root. They read your answer files, the rules the kernel holds (`auditctl -l`), the files in `/etc/audit/rules.d` and `augenrules --check`, and they search the audit log for your own two events with `ausearch`.

## Security lens

- Audit records; it doesn't prevent. File permissions, `sudo` policy and SELinux are the locks; the audit trail is how you prove later what got through them and who tried.
- Keep rules in `/etc/audit/rules.d`, loaded with `augenrules`, and put a key on every rule. Start from the audit package's published baseline files rather than a list of your own, then add the site's rules in a numbered file such as `70-local.rules`.
- Write rules for the architecture you run: `-F arch=b64` (and `b32` where 32-bit programs can run), and only the system calls that exist there.
- Watch the counters: `lost` in `auditctl -s` growing means gaps in the trail. Size `-b` for bursts.
- On a server whose rules are settled, end with `-e 2` so nobody can change them without a reboot, and send the records off the server so a root on it can't erase them.

## Further consideration

- `ausearch --format csv` writes events as comma-separated values, for a spreadsheet or another tool; `--format text` writes the one-line sentences shown in Part 6.
- A guest VM node costs far more than a container: about 1 gigabyte (GB) of memory, and a boot of a few minutes. That is why PYITE uses one only where a container can't show the real thing, as here, where the kernel accepts an audit daemon only from its initial PID namespace.

## Reference

- auditctl(8): `-s` and its fields, `-l`, `-w`/`-p`/`-k` and "deprecated", `-a`, `-S`, `-F arch=` (`uname -m`, `b32`, `b64`), `exit=`, `success`, `auid`, `-D`, `-e 0/1/2`, `--loginuid-immutable` ([manpages.debian.org, trixie](https://manpages.debian.org/trixie/auditd/auditctl.8.en.html); the same pages are on `srv1`: `man auditctl`)
- audit.rules(7): the kinds of rule, perm letters turned into system calls, arch and performance, the 32/64-bit tables, `unset`, `-1` and `4294967295`, `UID_MIN`, keys, the `EACCES`/`EPERM` pair ([manpages.debian.org](https://manpages.debian.org/trixie/auditd/audit.rules.7.en.html))
- augenrules(8): `.rules` files, natural sort order, `-D`, `-b`, `-f` and `-e` moved, `--check`, `--load` ([manpages.debian.org](https://manpages.debian.org/trixie/auditd/augenrules.8.en.html))
- ausearch(8): `-k`, `-ua`, `-ui`, `-ul`, `-x`, `-f`, `-sv`, `-i`, `--input-logs`, `--format`, the event ID and events kept whole ([manpages.debian.org](https://manpages.debian.org/trixie/auditd/ausearch.8.en.html))
- aureport(8): `-k`, `-f`, `-x`, `-u`, `--failed`, `--summary`, `-i` ([manpages.debian.org](https://manpages.debian.org/trixie/auditd/aureport.8.en.html))
- pam_loginuid(8): the login user ID set at login, not by `sudo` or `su` ([man7.org](https://man7.org/linux/man-pages/man8/pam_loginuid.8.html))
- systemd.unit(5): `RefuseManualStop=` ([man7.org](https://man7.org/linux/man-pages/man5/systemd.unit.5.html))
- linux-audit/audit-userspace, [rules/README-rules](https://github.com/linux-audit/audit-userspace/blob/master/rules/README-rules): the numbering groups (10 … 90), aarch64 has no `open`; `30-stig.rules`, `10-base-config.rules`, `99-finalize.rules` in the same folder
- The Linux kernel, [kernel/audit.c](https://github.com/torvalds/linux/blob/master/kernel/audit.c), `audit_netlink_ok()`: auditd and auditctl only in the initial PID namespace ("for now"), `-EPERM` otherwise
- [The kernel's command-line parameters](https://docs.kernel.org/admin-guide/kernel-parameters.html): `audit_backlog_limit=`, default 64
- J. Corbet, ["An audit container ID proposal"](https://lwn.net/Articles/750313/), LWN, March 2018: Richard Guy Briggs's proposal and why it was disputed (Concepts)
- linux-audit wiki, [Writing Good Events](https://github.com/linux-audit/audit-documentation/wiki/SPEC-Writing-Good-Events): why one field isn't enough to say who acted (Part 6)
- PYITE's guest-VM lab nodes: the node kind `vm` (docs/INSTALL.md, "Guest VMs").
