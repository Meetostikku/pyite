# Auditing a host: who did what with auditd

## Introduction

**What it is, and the problem it solves.** A server's logs say what programs chose to report. Sometimes that is not enough. After a break-in, or before an assessor signs off a system, you need a record that answers harder questions. Who changed `/etc/shadow`? Was it a person who logged in, or a service? Did they use `sudo` first? Did the change succeed?

The **Linux audit system** answers them. The kernel itself watches for the events you choose and writes a record, or a few, for each. Each record carries the identity of the person who originally logged in, even after they became root. A daemon called `auditd` writes those records to disk, and two tools, `ausearch` and `aureport`, find and summarize them.

The audit system doesn't stop anything. The security guide from SUSE, a Linux distributor, is blunt about it: audit "does not, however, provide additional security itself". It is a camera, not a lock. Access controls such as file permissions, `sudo` policy and AppArmor (kernel rules that confine a program) are the locks. The audit trail proves later what got through them, and who tried.

**Where it came from.** The need is older than Linux. In 1983 the United States Department of Defense issued criteria for judging how trustworthy a computer system is, known as the Orange Book. One of its requirements was accountability: audit information must be kept and protected so that actions affecting security can be traced to the responsible party ([Trusted Computer System Evaluation Criteria, December 1985 edition, which replaced the 1983 text](https://csrc.nist.gov/files/pubs/conference/1998/10/08/proceedings-of-the-21st-nissc-1998/final/docs/early-cs-papers/dod85.pdf)).

**Linux's version.** Rik Faith wrote it; the source file carries a Red Hat copyright. LWN described it in April 2004 as a "lightweight" framework, meant to get audit information to user space without slowing things down when auditing is unused, and to complement SELinux, the kernel's system of mandatory access rules. The patch changed SELinux to report through the audit functions instead of the kernel's plain message log ([LWN, April 2004](https://lwn.net/Articles/79326/)).

**Where it's used today.** The audit project says its system is designed to make Linux meet security standards such as the Common Criteria and the payment card industry's PCI DSS ([audit-userspace README](https://raw.githubusercontent.com/linux-audit/audit-userspace/master/README.md)); the first section, "Why an audit trail is not just another log", explains what that did to its character.

**Where this lesson fits.** The `logs-journal` series showed what programs report about themselves. This reading adds the kernel's own record of chosen events, and the next lab, `logs-audit-guest`, puts it to work on a virtual machine with its own kernel. After that the module turns to a host's resources, in `logs-performance`.

## Before you start

Read these lessons first, by lab id:

- `logs-primer`: the journal, syslog, priorities, and the trusted journal fields that a program can't change.
- `logs-journal-journalctl`: reading and filtering the journal.
- `users-accounts-sudo`: how `su` and `sudo` switch a user to root.

This is a reading, not a lab. The Linux audit system lives in the kernel, and almost every PYITE lab node is a container that shares the kernel of the PYITE virtual machine (VM). The kernel has one audit system for the whole machine, not one per container.

In `compliance-controls-audit-events` the course tried it: `auditctl -s` failed with "Operation not permitted", even in a privileged container. So the commands below are shown, explained, and meant for your own Debian or Red Hat Enterprise Linux (RHEL) machine or VM, run as root. The next lab in this module, "Auditing a real server with auditd", runs a virtual machine with its own kernel, so you can practice there.

## Concepts for this lesson

- **Audit event**: one thing the kernel decided to record, such as one system call by one process. An event is written as one or more **records** (lines) that share one serial number.
- **System call (syscall)**: a request a program makes to the kernel, such as "open this file" or "change this file's owner". Almost everything a program does to files, users or the clock goes through one.
- **Audit rule**: an instruction loaded into the kernel that says which events to record, such as "writes to `/etc/shadow`".
- **Key**: a short label you attach to a rule, written into every record the rule produces, so you can find them later.
- **Login user ID (auid)**: the user ID a person logged in with. The kernel keeps it on every process they start, and `sudo` or `su` don't change it.
- **Session ID (ses)**: a number for one login session, so two logins by the same person can be told apart.
- **Immutable mode**: a locked state in which the loaded rules can't be changed until the machine reboots.

## Why an audit trail is not just another log

**The plain idea.** An ordinary log line is a program describing itself. An audit record is the kernel describing the program. Think of a building: the visitors' book holds what each visitor wrote, while the security camera holds what actually walked past. Where the picture stops: the camera only films the doors you pointed it at. The audit system records only the events your rules (and a few built-in events) select.

**What it was built for.** The audit project says that its system is designed to make Linux meet the Common Criteria (an international standard for judging the security of computer products), PCI DSS (the payment card industry's data security standard) and other security standards ([audit-userspace README](https://raw.githubusercontent.com/linux-audit/audit-userspace/master/README.md)). That explains a lot of its character. It was built for an assessor's questions first, and for an administrator's comfort second.

**Who writes it.** The audit project's record dictionary marks the main record types by origin. `SYSCALL`, `PATH`, `CWD` and `PROCTITLE` records come from the kernel. A program doesn't build them, so it can't word them in its favor. Programs can add their own records too: login programs send `USER_LOGIN` and `USER_AUTH` records through the Pluggable Authentication Modules (PAM). But auditctl(8) says a program needs the `CAP_AUDIT_WRITE` capability for that. A capability is one piece of root's power, and normally only root has this one. An ordinary user's process can't invent an audit record.

**Who it names.** `logs-primer` showed that journald adds trusted fields such as `_UID=`, the user ID of the sending process. That tells you the process ran as root. It can't tell you which person became root. The audit system keeps a second identity on every process, the **login user ID**. The audit project's guide on writing events explains why: "users can change accounts sometimes", through `sudo` or `su`, so the record keeps "the account used to login with".

**What makes a record useful.** The project's guide for writing events puts the aim as one question: "who did what to whom and what was the result" ([Writing Good Events](https://github.com/linux-audit/audit-documentation/wiki/SPEC-Writing-Good-Events)). Then it shows how quickly simple answers fail. The user number can change with sudo or su. The process number alone is not enough to reconstruct events. The program's file may be just the interpreter that ran a script. So a record carries several answers to "who" side by side. It looks cluttered when you first read one, but each extra field settles something the others leave open.

**What it was designed to cost.** The goals are written at the top of the kernel's source file ([kernel/audit.c](https://github.com/torvalds/linux/blob/master/kernel/audit.c)): very little cost when auditing is off, a small cost when it is on but no rule matches, and filtering inside the kernel so that only wanted events leave it.

**What it costs.** Every rule is checked inside the kernel while programs run. audit.rules(7) warns that syscall rules "affect performance" and that "the more rules, the bigger the performance hit". That is why audit rules are chosen with care, and why the trail is a deliberate record, not a full log of everything.

**The other cost is reading it.** A rule that catches too much does more than slow the machine. It buries the one line that matters, fills the disk, and teaches people to ignore the log. A good rule has a reader in mind: who will look for this, and what would they do about it? (This is the lesson's own advice.)

```quiz
question: "After an incident, the journal shows `_UID=0` on the process that changed a file. What does the audit system add that settles who did it?"
choices:
  - text: "Nothing: UID 0 is root, so root did it"
    why: "UID 0 is the account the process ran as. Many people can become root through sudo, so it doesn't name a person."
  - text: "The login user ID, which still holds the account that logged in before sudo"
    correct: true
    why: "The kernel sets the login user ID at login and keeps it through sudo and su, so the record names the person behind root."
  - text: "The program's own message, which says which user asked for the change"
    why: "A program's message is a claim by the program. The point of the audit record is that the kernel writes it."
```

## The pieces, and one event's path

**The plain idea.** The audit system splits the work like a newsroom. The kernel is the reporter on the spot: it sees the event and writes it down. `auditd` is the archivist who files every report. `auditctl` is the editor who tells the reporter what to cover. `ausearch` and `aureport` are the researchers who dig through the archive later. Where the picture stops: the reporter never waits for permission. If the archive falls behind, the kernel's own rules decide what happens next (see the protection section below).

The pieces, as auditd(8), auditctl(8), augenrules(8) and auditd-plugins(5) describe them:

- **The kernel's audit subsystem** holds the rules, checks events against them, and queues the records. Its queue is the **backlog**.
- **`auditd`**, the audit daemon, is "responsible for writing audit records to the disk". By default that is `/var/log/audit/audit.log` (auditd.conf(5)). Its own settings are in `/etc/audit/auditd.conf`.
- **`auditctl`** sets the kernel's audit options, shows their status and loads rules.
- **`/etc/audit/rules.d/`** holds rule files, each ending in `.rules`. **`augenrules`** merges them in natural sort order into one file, `/etc/audit/audit.rules`, which is loaded when `auditd` starts.
- **`ausearch`** finds events in the log, and **`aureport`** summarizes them.
- **Plugins** receive every event in real time from `auditd`, configured in `/etc/audit/plugins.d/`. One of them, `audisp-remote`, sends events to another machine's `auditd`.

**Why the kernel and the daemon are two things.** The kernel must notice an event at the moment it happens, and it can't stop to manage files, rotate them or send mail about a full disk. A program can do all of that, but it can be late. The queue between them lets each work at its own speed (the lesson's own explanation). It is also the weak spot, which is why so many settings below are about it. If no daemon is running, the kernel sends its records to its ordinary message log instead ([LWN, April 2004](https://lwn.net/Articles/79326/)).

```mermaid
flowchart TD
  P["a program<br/>makes a syscall"] --> K["kernel audit<br/>rules match"]
  R["/etc/audit/rules.d"] -->|augenrules| AR["audit.rules"]
  AR -->|auditctl loads| K
  K -->|backlog queue| D["auditd"]
  D --> L["/var/log/audit/audit.log"]
  D --> PL["plugins<br/>e.g. audisp-remote"]
  L --> S["ausearch<br/>aureport"]
```

```show
title: One audited file open, from the program to the search
text: "Root runs less /var/log/audit/audit.log on a host with a rule keyed doc_log. Follow that one open from start to finish."
simplifies: "Values are SUSE's documented example event (serial 5207). The rule itself isn't shown in the guide, so only its key is given; queueing detail is left out."
scene:
  type: lanes
  from: "SUSE SLES 15 SP6 Security Guide, Example 44.8; auditctl(8); auditd(8)"
  lanes: [{prog: "less, PID 25616"}, {kernel: kernel audit}, {daemon: auditd}, {log: audit.log}, {tool: ausearch}]
  slots: [{call: 1 system call}, {match: 2 rule check}, {queue: 3 queued}, {disk: 4 written}, {query: 5 searched}]
simulate:
  - caption: "less asks the kernel to open /var/log/audit/audit.log. On x86_64 that is the open system call, number 2."
    pins: {now: call}
    mark: {prog.call: {text: "open(audit.log)", tone: info}}
  - caption: "When the call exits, the kernel checks its exit-list rules. One matches, so it builds an event with serial 5207 and the rule's key, doc_log."
    pins: {now: match}
    send: [{from: prog.call, to: kernel.match, label: open}]
    mark: {kernel.match: {text: "match: doc_log", tone: ok}, prog.call: {text: "exit=4 (success)", tone: ok}}
  - caption: "The event's records wait in the kernel's backlog queue until auditd reads them."
    pins: {now: queue}
    mark: {kernel.queue: {text: in backlog, tone: warn}}
  - caption: "auditd receives the event and appends its three records, SYSCALL, CWD and PATH, to the log, all marked 5207."
    pins: {now: disk}
    send: [{from: kernel.queue, to: daemon.disk, label: "event 5207"}]
    mark: {daemon.disk: {text: received, tone: info}, log.disk: {text: "3 records, :5207", tone: ok}}
  - caption: "Later, ausearch -k doc_log finds the event by its key and prints all three records together. The open was recorded, filed and found."
    pins: {now: query}
    send: [{from: log.disk, to: tool.query, label: "-k doc_log"}]
    mark: {tool.query: {text: event found, tone: ok}}
```

```quiz
question: "You add a rule file to `/etc/audit/rules.d/`, but `auditctl -l` doesn't list the new rule. Where in the chain is the gap most likely?"
choices:
  - text: "auditd hasn't written the rule to audit.log yet"
    why: "audit.log holds events, not rules. Rules live in the kernel once loaded."
  - text: "The files were never merged and loaded, for example augenrules hasn't run, or the file doesn't end in .rules"
    correct: true
    why: "augenrules only merges files ending in .rules into audit.rules, and the rules reach the kernel only when that file is loaded."
  - text: "ausearch needs the new key before the rule becomes active"
    why: "ausearch only reads the log afterward; it plays no part in loading rules."
```

## Writing rules: control, file watches and system calls

**The plain idea.** A rule is a sentence the kernel can check quickly: "when *this kind* of call, made *by these people*, touches *this thing*, write it down and label it *so*." Think of an alarm company's instruction sheet: "ring if anyone opens the back door after hours." Where the picture stops: the kernel checks syscall rules on every system call of every program, so a vague rule costs time on the whole machine.

audit.rules(7) sorts rules into three kinds.

**Control rules** set up the audit system itself. They usually sit at the top of the rule file. The upstream base file `10-base-config.rules` starts with these:

```text
-D
-b 8192
--backlog_wait_time 60000
-f 1
--loginuid-immutable
```

| Rule | What it does (auditctl(8)) |
|---|---|
| `-D` | Delete all rules and watches already loaded, so the file starts clean. |
| `-b 8192` | Allow up to 8192 outstanding audit buffers in the kernel's backlog. The kernel default is 64; the file says "make this bigger for busy systems". |
| `--backlog_wait_time 60000` | How long the kernel waits when the backlog is full before queuing more. |
| `-f 1` | The failure mode: 1 means log a kernel message (`printk`). The protection section covers 0 and 2. |
| `--loginuid-immutable` | Once a process's login user ID is set, it can't be changed. |

**File system rules**, also called **watches**, record access to a file or directory. Many guides still write the old short form:

```text
-w /etc/shadow -p wa -k identity
```

- `-w /etc/shadow`: place a watch on this path.
- `-p wa`: trigger on writes (`w`) and attribute changes (`a`); `r` is read and `x` is execute.
- `-k identity`: attach the key `identity` to each record.

The current auditctl(8) page calls this form "deprecated due to poor system performance" and asks you to write the syscall form instead. Here is the same watch from the audit package's `30-stig.rules`, a sample rule file that follows a Security Technical Implementation Guide (STIG), a published security baseline:

```text
-a always,exit -F arch=b64 -F path=/etc/shadow -F perm=wa -F key=identity
```

| Part | Meaning |
|---|---|
| `-a always,exit` | Append the rule to the **exit** list, checked as each system call returns, with the action `always` (create an event). The other action, `never`, suppresses events. |
| `-F arch=b64` | Only 64-bit system calls. With an `arch`, the kernel picks just the calls that can do the `perm` kinds of access; without one, audit.rules(7) says "all system calls will be evaluated". |
| `-F path=/etc/shadow` | The object: this one file. `-F dir=` would watch a directory and everything below it, stopping at mount points. |
| `-F perm=wa` | Which kinds of access. These are "not the standard file permissions" but kinds of system call; for reads and writes the kernel looks at the flags the file was opened with. |
| `-F key=identity` | The key, up to 31 bytes, written into each record. Several rules that meet one requirement share one key. |

**What was wrong with the short form.** It is easy to write. But it gives no architecture field, and audit.rules(7) says that without one "all system calls will be evaluated", which affects performance ([audit.rules(7)](https://manpages.debian.org/trixie/auditd/audit.rules.7.en.html)). The long form gives the kernel a short list to look at. The man page says the old form is kept for backwards compatibility, so existing files still work and there is no emergency. Write new rules the long way.

**System call rules** record a kind of call, wherever it happens. This one, also from `30-stig.rules`, records permission changes by real users:

```text
-a always,exit -F arch=b64 -S chmod,fchmod,fchmodat -F auid>=1000 -F auid!=unset -F key=perm_mod
```

| Part | Meaning |
|---|---|
| `-S chmod,fchmod,fchmodat` | The system calls to match (the file lists a few more variants). Several calls in one rule share one check, which audit.rules(7) calls "very efficient". |
| `-F auid>=1000` | Only processes whose login user ID is 1000 or more, the first regular account where `UID_MIN` in `/etc/login.defs` is 1000. |
| `-F auid!=unset` | And not processes with no login user ID at all, such as services started at boot (next section). |

All `-F` conditions are joined by "and". The kernel also stops at the first rule that matches, which is why auditctl(8) says suppressions (`never`) go at the top of the list.

**Why the exit list, and not the entrance?** The lesson's own reasoning: checking when a call begins would be earlier, but then nobody knows how it ends, and a record that says "tried to open this file" without "and was refused" is worth little. What the man page states is that the kernel once had a separate list for the entrance; it is gone, and the tool moves old rules of that kind to the exit list with a warning ([audit.rules(7)](https://manpages.debian.org/trixie/auditd/audit.rules.7.en.html)).

<details class="deeper"><summary>Going deeper: why most rules come in pairs, b32 and b64</summary>

On a machine that runs both 32-bit and 64-bit programs, such as x86_64, the same system call can have different numbers in the two tables. auditctl(8) explains that a rule without `arch` is looked up in the native table and then applied to both, so on one of them you may be auditing the wrong call. That is why the sample files write every rule twice, once with `-F arch=b32` and once with `-F arch=b64`, and why `arch` must come before `-S`. auditctl warns "32/64 bit syscall mismatch" when it spots the problem. The package's README adds that not every architecture has the same calls: aarch64 has no `open`, so remove it from the rules there.

</details>

```quiz
question: "A teammate wants to know whenever anyone changes `/etc/sudoers`, and proposes `-a always,exit -S all -F key=sudoers`. What is wrong with it?"
choices:
  - text: "Nothing: -S all makes sure no change is missed"
    why: "It has no path, so it records every system call of every program, flooding the log and slowing the whole machine."
  - text: "It needs a path and the kinds of access: -F path=/etc/sudoers -F perm=wa, with an arch"
    correct: true
    why: "A path plus perm and arch lets the kernel check only the file calls that can write to that file, which is what the STIG sample rules do."
  - text: "Keys can't contain the word sudoers"
    why: "A key is free text up to 31 bytes; the problem is what the rule matches, not its label."
```

## The login user ID and the session

**The plain idea.** When a person logs in, the system stamps their user ID on their first process as the **login user ID**, and every process they start inherits the stamp. Running `sudo` changes which account the process runs as. It doesn't change the stamp. Think of a visitor's badge clipped on at reception: you may borrow a master key later, but the badge still says who you are. Where the picture stops: services started at boot never passed reception, so they have no badge at all.

**Who sets it.** PAM does, at login. The pam_loginuid(8) module "sets the loginuid process attribute for the process that was authenticated". It belongs in the PAM stacks of entry points such as `login`, `sshd`, `gdm` and `crond`. The page warns against using it for `sudo` or `su`, as that "defeats the purpose by changing the loginuid to the account they just switched to". In records the field is `auid`. Next to it, `ses` is the **session ID**, which SUSE's guide says "can tie any process to a particular user login".

**Why the stamp belongs at the door.** Only the programs at the entrance know that a real login has just happened. If a tool that switches users set the stamp too, it would erase the one fact it exists to keep. The rule also shows how fragile the chain is. One new way into the machine whose login settings lack the module, and everything done through it has no name attached (the lesson's own reading of the design). So when you add a way in, test it: log in, do something your rules catch, and look for your own name.

**Unset.** A process that never logged in, such as a daemon started at boot, has no login user ID. audit.rules(7) explains that the audit system stores this as -1, but treats user IDs as unsigned numbers, so it prints as `4294967295`. In rules you may write `unset`, `-1` or `4294967295`; all three mean the same. That huge number is why `auid>=1000` alone isn't enough: unset would pass it. So rules aimed at people add `auid!=unset`.

SUSE's guide shows the moment a login sets both values. In this record from a Secure Shell (SSH) login, the old values are unset and the new ones belong to the session:

```text
type=LOGIN msg=audit(1234877011.799:7734): login pid=26125 uid=0
old auid=4294967295 new auid=0 old ses=4294967295 new ses=1172
```

- `old auid=4294967295 new auid=0`: before the login, `sshd`'s process had no login user ID; now it has user ID 0. That guide's example logs in as root.
- `old ses=4294967295 new ses=1172`: the session went from unset to session 1172. Every later record from this login carries `ses=1172`.

**Protecting the stamp.** Changing a login user ID needs the `CAP_AUDIT_CONTROL` capability. With `--loginuid-immutable` it can't be changed at all once set. auditctl(8) notes the setting "can cause some problems in certain kinds of containers".

```show
title: alice logs in, runs sudo and edits /etc/shadow
text: Watch three identity fields as alice logs in, becomes root with sudo, and a root process writes /etc/shadow.
simplifies: "alice's UID 1000 assumes UID_MIN 1000, as 30-stig.rules does. S stands for her session's number; real records show a number. The sudo prompt is left out."
scene:
  type: table
  from: "pam_loginuid(8); audit.rules(7); SUSE Security Guide 44.5; 30-stig.rules (identity key)"
tables:
  "one login, step by step":
    columns: [process, "uid (runs as)", "auid (logged in as)", "ses (session)", "identity rule?"]
    rows: []
simulate:
  - caption: "Before alice logs in, sshd's process runs as root and has no login user ID or session: both print as 4294967295."
    tables: {"one login, step by step": {set: [["sshd, before login", "0", "4294967295 (unset)", "4294967295 (unset)", "-"]]}}
    mark: {"one login, step by step": {"sshd, before login": {"auid (logged in as)": muted}}}
  - caption: "PAM authenticates alice, and pam_loginuid sets her login user ID to 1000. Her shell runs as 1000 in a new session, S."
    tables: {"one login, step by step": {set: [["alice's shell", "1000", "1000", "S", "-"]]}}
    mark: {"one login, step by step": {"alice's shell": {"auid (logged in as)": ok}}}
  - caption: "She runs sudo. The process now runs as root, uid 0. pam_loginuid doesn't belong in sudo's PAM stack, so auid stays 1000 and ses stays S."
    tables: {"one login, step by step": {set: [["command run by sudo", "0", "1000", "S", "-"]]}}
    mark: {"one login, step by step": {"command run by sudo": {"uid (runs as)": warn, "auid (logged in as)": ok}}}
  - caption: "The root process opens /etc/shadow for writing. The STIG identity rule (path=/etc/shadow, perm=wa) matches and records it."
    tables: {"one login, step by step": {set: [["write to /etc/shadow", "0", "1000", "S", "yes: key identity"]]}}
    mark: {"one login, step by step": {"write to /etc/shadow": {"identity rule?": ok}}}
  - caption: "The record says uid=0 but auid=1000 and ses=S: root wrote the file, and the person behind root was alice, in that one session."
    mark: {"one login, step by step": {"write to /etc/shadow": ok}}
```

```quiz
question: "A rule says `-F auid>=1000` but no `auid!=unset`. Which processes slip into its records that the author didn't mean to catch?"
choices:
  - text: "None: services have UIDs below 1000"
    why: "The rule tests the login user ID, not the UID. A service has no login user ID, which prints as 4294967295."
  - text: "Processes with no login user ID, such as daemons started at boot, because unset is 4294967295"
    correct: true
    why: "Stored as -1 but compared as an unsigned number, unset is larger than 1000, so it passes auid>=1000."
  - text: "Root's own logins, because root's UID is 0"
    why: "A root login has auid 0, which fails auid>=1000; root logins are left out, not added."
```

## Reading one event, and finding the ones you need

**The plain idea.** One event is usually several lines in `audit.log`, like one hospital visit producing a triage note, an X-ray report and a bill. To make sense of any of them you gather them by the visit number. In audit records that number is the **serial** in `msg=audit(time:serial)`. Where the picture stops: nothing in a line says how many others belong with it, except `items=` for `PATH` records, so you gather by the number.

SUSE's guide documents this event, caused by `less /var/log/audit/audit.log` (lines joined as in the log):

```text
type=SYSCALL msg=audit(1234874638.599:5207): arch=c000003e syscall=2 success=yes exit=4 a0=62fb60 a1=0 a2=31 a3=0 items=1 ppid=25400 pid=25616 auid=0 uid=0 gid=0 euid=0 suid=0 fsuid=0 egid=0 sgid=0 fsgid=0 tty=pts1 ses=1164 comm="less" exe="/usr/bin/less" key="doc_log"
type=CWD msg=audit(1234874638.599:5207):  cwd="/root"
type=PATH msg=audit(1234874638.599:5207): item=0 name="/var/log/audit/audit.log" inode=1219041 dev=08:06 mode=0100644 ouid=0 ogid=0 rdev=00:00
```

Read it field by field, using the guide and the audit project's field dictionary:

- `type=`: the record type. `SYSCALL` describes the call, `CWD` the current working directory, `PATH` one path the call used.
- `msg=audit(1234874638.599:5207)`: before the colon, the time in seconds since 1970 (Unix time); after it, the serial, 5207. All three records share it.
- `arch=c000003e`: the processor architecture, as a number; `ausearch -i` turns it into a name.
- `syscall=2`: the system call number, `open` on x86_64.
- `success=yes exit=4`: the call worked and returned 4, here the new file descriptor.
- `a0` to `a3`: the call's first four arguments, as numbers.
- `items=1`: the number of `PATH` records in the event.
- `ppid`, `pid`: the parent's and the process's ID.
- `auid=0 uid=0 euid=0`: logged in as 0, running as 0 (the other `*id` fields are variants of the same).
- `tty=pts1 ses=1164`: the terminal and the login session.
- `comm="less" exe="/usr/bin/less"`: the program's name and the binary's path.
- `key="doc_log"`: the key of the rule that matched.
- `cwd="/root"`: needed because a `PATH` name can be relative.
- `name=`, `inode=`, `mode=`, `ouid=`, `ogid=`: the file, its inode (the file's number in its file system), its permissions and its owner.

An event can also carry a `PROCTITLE` record, the "process title and command line parameters" in the field dictionary. The dictionary lists that value as encoded: the audit project's guide hex-encodes any value a user controls when it contains characters with a special meaning to the parser.

**How a record defends itself.** Look at the odd long strings of digits and letters you will sometimes meet in place of a name. A user can call a file almost anything, including a name with a space and text that looks like another field. So when a value comes from user space and contains characters that mean something to the record parser, all of it is converted to hexadecimal code, so that parsing the field is unmistakable. That doubles the bytes needed ([Writing Good Events](https://github.com/linux-audit/audit-documentation/wiki/SPEC-Writing-Good-Events)). It is ugly, but the lesson's reading is that it removes the ambiguity.

```show
title: Three records, one event
text: Gather the records of event 5207 by serial and answer the investigator's questions one at a time.
simplifies: "Only the fields that answer the questions are shown; the gid variants, a0 to a3 and the device numbers are left out."
scene:
  type: table
  from: "SUSE SLES 15 SP6 Security Guide, Example 44.8 (audit event 5207)"
tables:
  "event 5207":
    columns: [field, value, record, answers]
    rows: []
simulate:
  - caption: "All three lines carry audit(1234874638.599:5207), so they are one event. The SYSCALL record says what happened: syscall 2, open."
    tables: {"event 5207": {set: [[serial, "5207", "all three", which event], [syscall, "2 (open)", SYSCALL, what]]}}
  - caption: "Did it work? success=yes, and exit=4 is the file descriptor open returned."
    tables: {"event 5207": {set: [[success, "yes", SYSCALL, did it work], [exit, "4", SYSCALL, did it work]]}}
    mark: {"event 5207": {success: ok}}
  - caption: "Who? auid=0 is the login account, uid=0 the account the process ran as, ses=1164 the session."
    tables: {"event 5207": {set: [[auid, "0", SYSCALL, who logged in], [uid, "0", SYSCALL, runs as], [ses, "1164", SYSCALL, which session]]}}
    mark: {"event 5207": {auid: info}}
  - caption: "With what program? comm and exe name less, /usr/bin/less."
    tables: {"event 5207": {set: [[exe, /usr/bin/less, SYSCALL, which program]]}}
  - caption: "On what? The PATH record names /var/log/audit/audit.log, and CWD gives /root in case the name had been relative."
    tables: {"event 5207": {set: [[name, /var/log/audit/audit.log, PATH, which file], [cwd, /root, CWD, from where]]}}
  - caption: "Why was it recorded? key=doc_log names the rule. Root read the audit log with less, and it succeeded."
    tables: {"event 5207": {set: [[key, doc_log, SYSCALL, which rule]]}}
    mark: {"event 5207": {key: ok}}
```

**Finding events with `ausearch`.** Searching the raw file with `grep` splits events apart; `ausearch` keeps them whole. ausearch(8) says it "will present all records that make up one event together". A typical first question, on your own machine as root:

```text
ausearch -k identity -i --start today
```

- `-k identity`: events whose rule key is `identity`.
- `-i`: interpret numbers as text, such as user IDs as account names and `arch` as a name.
- `--start today`: from midnight. It also takes words such as `recent` (10 minutes ago), `boot`, `this-week`, or a date and time in your locale's format.

Every option is joined by "and". Other useful filters: `-a 5207` for one event by serial, `-ul alice` for one login user ID, and `-f /etc/shadow` for one file. The `-ul` search is only accurate if every entry program uses `pam_loginuid`, ausearch(8) notes.

**Summaries with `aureport`.** audit.rules(7) suggests starting an investigation wide, with the summary report, and then listing which rule keys have been firing:

```text
aureport --start this-week --key --summary
```

- `--start this-week`: events since the start of this week.
- `--key`: a report about rule keys.
- `--summary`: totals per key instead of one line per event.

Other reports include `-l` (logins), `-au` (authentication attempts), `-m` (account changes), `-n` (anomalies) and `--failed` (failed events only). Each line carries an event number for a follow-up `ausearch -a`. You can also pipe `ausearch --raw` into `aureport`, as in `ausearch --start this-week -k access --raw | aureport --file --summary`: `--raw` keeps the records unformatted so `aureport` can read them, and `--file --summary` totals the files involved.

```quiz
question: "An investigator greps audit.log for `/etc/shadow` and gets one PATH line, but it has no auid. How should they find out who it was?"
choices:
  - text: "Conclude the record is broken, since PATH records should carry the user"
    why: "ausearch(8) notes a PATH record has no loginuid; the who is in another record of the same event."
  - text: "Take the serial from the PATH line's msg=audit(...) and run ausearch -a with it, using -i to read the SYSCALL record"
    correct: true
    why: "All records of an event share the serial; the SYSCALL record in the same event holds auid, uid and ses."
  - text: "Search the journal for /etc/shadow at the same second"
    why: "That finds what programs logged, which is the weaker evidence; the audit event already has the answer."
```

## Protecting the trail: immutable rules, failure modes and the backlog

**The plain idea.** An attacker who gets root will want to switch the camera off or erase the tape. The audit system has three defenses: lock the rules, decide what happens when records can't be kept, and keep the log from silently running out of room. Think of a flight recorder: sealed, crash-proof, and built to keep recording. Where the picture stops: root can still stop a machine. Locking makes tampering visible and forces a reboot; it doesn't make root powerless.

**Immutable mode.** `-e 2` locks the configuration. Per auditctl(8), "any attempt to change the configuration in this mode will be audited and denied", and only a reboot unlocks it. It belongs as the last rule. augenrules(8) helps: it always moves the last `-e` it finds to the end of the merged file. The upstream `99-finalize.rules` holds it, commented out, so you turn it on deliberately. `-e 0` turns auditing off for a while, and `-e 1` turns it on.

**The failure mode.** Sometimes the kernel can't keep a record: the backlog is full, memory runs out, or the rate limit (`-r`, messages per second, 0 for none) is exceeded. `-f` decides what happens then: `0` silent, `1` a kernel message (the default), `2` a kernel panic, which stops the whole machine. auditctl(8) says "secure environments will probably want to set this to 2": a system that can't keep its audit trail stops rather than run unrecorded.

**A choice about what the machine is for.** Stopping a server because it can't write a log sounds mad for a web shop, and it would be. For a system that handles secrets, the order is reversed: work that nobody can account for is worse than no work. The manual's notes describe such places, where access must be denied if no trail can be made ([auditd.conf(5)](https://manpages.debian.org/trixie/auditd/auditd.conf.5.en.html)). The same setting can be a gift to an attacker, though: if anything can make the audit queue overflow, it could stop the machine (the lesson's own reasoning). Decide it with the people who own the service, not alone at a keyboard.

**The backlog.** Records wait in the kernel's backlog until `auditd` reads them. `auditctl -s` shows the in-kernel settings and counters: `enabled`, `failure`, `pid` (`auditd`'s process ID, where 0 means it isn't running), `backlog` (records waiting now) and `lost` (records discarded because the queue overflowed).

A rising `lost` count means gaps in the trail. Raise `-b`, as `10-base-config.rules` does.

**A longer queue or a longer wait.** Both help with a burst, and each has its price. A longer queue uses kernel memory. A longer wait slows down the very programs that cause the events, since they stand still until there is room (the lesson's own reasoning). Neither helps if records arrive faster than the disk can take them all day long. Then only fewer events will do, which means better rules.

**Before auditd starts.** Processes that run before the daemon aren't properly auditable unless the kernel was booted with `audit=1`, auditd(8) notes. With it, the kernel holds at most `audit_backlog_limit` messages in memory until `auditd` takes over (kernel parameters documentation).

**When the disk fills.** `auditd.conf` decides what `auditd` does as the log's partition fills: `space_left_action` first, then `admin_space_left_action`, then `disk_full_action`, plus `disk_error_action` for write errors. Choices include `syslog`, `email`, `rotate`, `suspend`, `single` (single-user mode) and `halt`. Its notes section suggests `email` for the first warning, `single` when space is nearly gone, and `single` or `halt` when the disk is full, "since no more audit capability exists".

**Give the log a place of its own.** All these actions depend on knowing how much space is left. If other programs write to the same partition, the figure can change under the daemon, and somebody else's mistake can stop your auditing. The manual suggests a partition for the audit log alone, for just that reason ([auditd.conf(5)](https://manpages.debian.org/trixie/auditd/auditd.conf.5.en.html)). It also says the first space warning should give the admin enough time to react to an alert and free up space.

<details class="deeper"><summary>Going deeper: keeping log rotation and plugins from losing events</summary>

`auditd` rotates its own logs. `max_log_file_action` says what to do when a file reaches `max_log_file`, and `num_logs` how many to keep; its default, 0, means no rotation, and values below 2 don't rotate. auditd.conf(5) warns that with more rotated files you may need a larger backlog, since rotation takes time. Plugins get events from an internal queue of `q_depth` entries, 2000 by default; `overflow_action` decides what happens when a slow plugin lets it fill. `auditd` writes with `flush = incremental_async` by default; `data` and `sync` trade speed for a safer disk write.

**The dispatcher.** The program that passes events to plugins was once separate, `audispd`; SUSE notes that its code "has been merged into auditd".

</details>

```quiz
question: "A server handles card payments, and its policy says no activity may happen unrecorded. Which settings fit that policy best?"
choices:
  - text: "-f 0, so the audit system never disturbs the payment service"
    why: "Silent mode drops records without a trace, which is the opposite of the policy."
  - text: "-f 2 and -e 2 as the last rule, with disk_full_action set to single or halt"
    correct: true
    why: "The machine stops rather than run unaudited, the rules can't be changed without a reboot, and a full disk stops activity too."
  - text: "-e 0 during busy hours, to keep the backlog from filling"
    why: "-e 0 turns auditing off, which leaves exactly the gap the policy forbids; raise -b instead."
```

## What to watch on a server, and where audit fits

**The plain idea.** Don't write your audit policy from scratch. Published baselines already list the events assessors ask about, and the audit package ships them as rule files. Think of a building code: you follow it, then add what your building needs. Where the picture stops: a baseline describes a typical server, so you still adjust it for your machine's architecture, accounts and services.

**Why not simply record everything?** Because someone has to keep it, and someone has to read it. The sample rules' own comments expect this: if they produce too much for your taste, they say, narrow them to a folder ([30-stig.rules](https://raw.githubusercontent.com/linux-audit/audit-userspace/master/rules/30-stig.rules)). A baseline is a starting point written by others. What it doesn't know is which of your folders matter most.

**The sample rule files.** The audit-userspace project's `rules/` folder holds numbered pieces of a policy.

Its README explains the numbers:

- 10: kernel and auditctl configuration.
- 20: rules that override later general ones.
- 30: main rules.
- 40: optional rules.
- 50: server-specific rules.
- 70: local rules.
- 90: finalize (immutable).

The pieces are "not meant to be used all at once". For a STIG setup it suggests copying `10-base-config`, `30-stig`, `31-privileged` and `99-finalize` into `/etc/audit/rules.d/`, then running `augenrules --load`.

Other main sets follow the Operating System Protection Profile (OSPP) version 4.2 and PCI DSS version 3.1.

What `30-stig.rules` watches, by key:

| Key | What it records |
|---|---|
| `time-change` | Clock changes (`adjtimex`, `settimeofday`, `clock_settime`) and writes to `/etc/localtime` |
| `identity` | Writes to `/etc/passwd`, `/etc/shadow`, `/etc/group`, `/etc/gshadow`, `/etc/security/opasswd` |
| `system-locale` | Host name changes and writes to `/etc/hosts`, `/etc/hostname`, `/etc/issue` |
| `MAC-policy` | Writes under `/etc/selinux/` |
| `perm_mod` | Permission, owner and extended attribute changes by real users |
| `access` | File opens and truncates refused with `EACCES` or `EPERM` (the "permission denied" and "operation not permitted" errors) |
| `delete` | Deletes and renames by real users |
| `actions` | Writes to `/etc/sudoers` and `/etc/sudoers.d/` |

Kernel module loading and unloading is a separate file, `43-module-load.rules`, with the keys `module-load` and `module-unload`. Logins need no rules: the STIG file notes they are "handled by pam, sshd, login, and gdm", which send their own records. The upstream files don't watch `/etc/ssh/sshd_config`. If your site wants that, write it in the same style in your local rules file (`40-local.rules` is the example), with a key of your own.

The Center for Internet Security (CIS) Benchmarks, met in `compliance-reading-stigs`, are another published baseline.

```text
augenrules --check
augenrules --load
```

- `--check`: say whether the merged rules differ from `audit.rules`, without overwriting it.
- `--load`: load the merged rules into the kernel.

**Next to the journal and remote logs.** The journal and the audit log answer different questions, and a hardened server keeps both. The journal holds what services report; `logs-primer` noted journald can also collect audit records when its audit socket is enabled. The audit log holds the kernel's record of chosen events, tied to logins. Both belong on another machine, where an intruder on this one can't erase them. For syslog that is `rsyslog` forwarding, in `logs-journal-syslog`. For audit records it is the `audisp-remote` plugin, sending to an `auditd` that listens for remote clients.

**Why a copy elsewhere is the strongest protection.** In the lesson's own reasoning, everything on this machine is within reach of whoever controls it. Locked rules and careful permissions slow an intruder down, but only a record that has already left can't be taken back. The cost is a second machine to look after, one that needs better protection than the ones it watches.

```quiz
question: "You are setting up audit on a new aarch64 server that must meet the STIG. What is the best way to build its rules?"
choices:
  - text: "Write a rule for every file under /etc, so nothing is missed"
    why: "That floods the log and slows every file call, and it still misses clock changes and module loads."
  - text: "Copy the README's STIG set into rules.d, delete calls aarch64 lacks such as open, add site rules in a local file, and run augenrules --load"
    correct: true
    why: "It follows the published baseline, fixes it for the architecture as the README says, and keeps local rules separate."
  - text: "Load 30-stig.rules alone with auditctl -R"
    why: "30-stig.rules says it depends on 10-base-config.rules and 99-finalize.rules, which set the buffers, failure mode and lock."
```

## What goes wrong and how you'd see it

**The plain idea.** Audit fails quietly. A missing record looks just like nothing happening. So check the trail before you need it: do something your rules should catch, and make sure you can find it.

- **No events at all from your rules.** Many systems ship a rule that turns syscall auditing off, `-a never,task` (the file `10-no-audit.rules`). auditctl(8) says "check auditctl -l to make sure there is no never,task rule there". Replace that file with `10-base-config.rules`.
- **A rule never fires.** It may name the wrong system call. aarch64, for example, has no `open` at all, so a rule that names only `open` can't fire there. audit.rules(7) suggests running a test program under `strace`, which lists a program's system calls, to see the calls it really makes. A `never` rule earlier in the list also wins, because the first match decides.
- **Rules won't change.** `auditctl` refuses, and the refusal is itself audited: the rules are immutable (`-e 2`). Plan a reboot. That is the feature working.
- **The service won't stop.** On Arch Linux, the Arch Wiki notes `systemctl stop auditd` is refused by design (`RefuseManualStop=yes`). Use `auditctl --signal` to reload, rotate or resume.
- **Gaps in the trail.** `auditctl -s` shows a growing `lost` count, or `pid 0` (no daemon). Raise the backlog, check that `auditd` runs, and check `auditd`'s disk settings if it suspended logging; `auditctl --signal resume` restarts logging once space is free.
- **auid is unset on a person's actions.** An entry program's PAM stack lacks `pam_loginuid`, so searches by login user ID miss that person. Inside a user namespace (a container's own set of user IDs) the module may return `PAM_IGNORE`, so containers show this too.
- **Names in `-i` output are wrong.** With raw logs, `ausearch -i` looks names up on the machine where you run it. If accounts were renamed or the logs moved to another machine, the names can mislead. `log_format = ENRICHED` in `auditd.conf` stores the names when the event is written.
- **The machine is slow.** Too many syscall rules, or watches written without `arch`. Combine calls into fewer rules and use `path=` and `dir=` rules, as auditctl(8)'s performance tips advise.

```quiz
question: "You loaded a rule to record writes to `/etc/passwd`, ran `useradd`, and ausearch finds nothing. What should you check first?"
choices:
  - text: "Whether auditctl -l shows the rule, and no never,task rule ahead of it"
    correct: true
    why: "Many systems ship a never,task rule that stops all syscall auditing, and the first matching rule decides."
  - text: "Whether useradd is allowed to write /etc/passwd"
    why: "The rule records the attempt either way; a refused write would be an event with success=no, not no event."
  - text: "Whether the journal saw useradd"
    why: "The journal shows what useradd reported; it says nothing about whether the kernel rule is loaded."
```

## Summary

- The kernel writes audit records about programs, so a program can't word them in its own favor, and an ordinary user's process can't invent one.
- Every process carries a login user ID set at login. Running sudo or su doesn't change it, so a record still names the person behind root.
- The audit system is a camera, not a lock: it records what happened and who tried, and stops nothing.
- Rules live in the kernel. They are written in files under /etc/audit/rules.d, merged by augenrules and loaded when auditd starts.
- Write a watch in the system call form, with a path, the kinds of access and an architecture. auditctl(8) calls the old short form deprecated because of poor system performance.
- One event is one or more records that share a serial number. ausearch gathers them by event, and aureport totals them.
- Immutable mode locks the rules until a reboot, the failure mode decides what happens when a record can't be kept, and a rising count of lost records means gaps in the trail.
- Start from a published baseline and the audit package's sample files, and send a copy of the trail to another machine.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Audit event | One thing the kernel decided to record, written as one or more records | Concepts for this lesson |
| Serial | The number shared by all records of one event | Reading one event, and finding the ones you need |
| Login user ID (auid) | The user ID a person logged in with, kept through sudo and su | The login user ID and the session |
| Unset | The state of a process that never logged in, printed as 4294967295 | The login user ID and the session |
| Session ID (ses) | The number of one login session | The login user ID and the session |
| Watch | A rule that records access to a file or directory | Writing rules: control, file watches and system calls |
| System call rule | A rule that records a kind of system call, wherever it happens | Writing rules: control, file watches and system calls |
| Key | A label attached to a rule and written into every record it produces | Writing rules: control, file watches and system calls |
| Exit list | The rules the kernel checks as each system call returns | Writing rules: control, file watches and system calls |
| Backlog | The kernel's queue of records waiting for auditd | The pieces, and one event's path |
| Immutable mode | A locked state in which rules can't change until a reboot | Protecting the trail: immutable rules, failure modes and the backlog |
| Failure mode | What the kernel does when it can't keep a record: nothing, a message, or a panic | Protecting the trail: immutable rules, failure modes and the backlog |

## Check your understanding

1. A colleague says "we already have the journal, so we don't need auditd". What can the audit trail show that the journal can't?

   <details class="deeper"><summary>Answer</summary>

   The kernel writes audit records for events you select, such as a write to `/etc/shadow`, even when the program logs nothing. Each record carries the login user ID and session, so after `sudo` it still names the person who logged in, not just root.

   </details>

2. You find `auid=4294967295` on a record of a file change. What does that tell you, and where would you look next?

   <details class="deeper"><summary>Answer</summary>

   The process had no login user ID: it was started by the system, not by a login, or an entry program lacks `pam_loginuid`. Look at `exe`, `comm` and `ppid` in the same event to find which service it was.

   </details>

3. How would you find every change to the identity files this week, and see each one with names instead of numbers?

   <details class="deeper"><summary>Answer</summary>

   Use the rule key: `ausearch -k identity --start this-week -i`. `-i` interprets the IDs, and each event's records come together by serial, so the `SYSCALL` record gives who and whether it worked, and the `PATH` record gives which file.

   </details>

4. Why does a hardened rule set end with `-e 2`, and what must an administrator do to change a rule afterward?

   <details class="deeper"><summary>Answer</summary>

   It locks the rules so even root can't quietly disable auditing; every attempt is audited and denied. To change a rule, edit the files in `/etc/audit/rules.d/` and reboot.

   </details>

5. `auditctl -s` shows `lost` climbing on a busy server. What does that mean, and what do you change?

   <details class="deeper"><summary>Answer</summary>

   Records were discarded because the kernel's backlog overflowed, so the trail has gaps. Raise the backlog limit with `-b`, cut or combine noisy syscall rules, and decide with `-f` whether the machine should panic instead of losing records.

   </details>

## Where you'll see this

- `logs-primer`: the journal's trusted fields, and the audit transport journald can collect.
- `logs-audit-guest`: `auditd` on a virtual machine with its own kernel, with the rules and searches from this reading.
- `logs-journal-journalctl`: searching the journal, the program side of the same story.
- `logs-journal-syslog`: forwarding logs to a log server, as `audisp-remote` does for audit records.
- `users-accounts-sudo`: `su` and `sudo`, the switches the login user ID survives.
- `hardening-primer`: securing a host, where the audit trail is the evidence.
- `hardening-mac`: AppArmor denials, which reach the kernel log when no audit daemon runs.
- `compliance-controls-audit-events`: the audit (AU) controls met with the journal and syslog, and why `auditd` can't run in a lab container.
- `compliance-reading-stigs`: STIGs and CIS Benchmarks, the baselines behind the sample rules.
- `baseline-reading-what-a-container-cant-show`: the 86 STIG audit rules a container scan marks not applicable.

## Reference

- [auditd(8)](https://man7.org/linux/man-pages/man8/auditd.8.html): writing records to disk, `audit.rules` and `augenrules` at startup, signals, `audit=1`, the remote plugin (The pieces, Protecting the trail)
- [auditctl(8)](https://man7.org/linux/man-pages/man8/auditctl.8.html): `-b`, `-e`, `-f`, `-r`, `-s` fields, `--loginuid-immutable`, `CAP_AUDIT_WRITE`, rule lists and actions, every `-F` field, key length, deprecated `-w`/`-p`/`-k`, first match, performance tips, the `never,task` default (Why an audit trail, Writing rules, The login user ID, Protecting the trail, What goes wrong)
- [audit.rules(7)](https://man7.org/linux/man-pages/man7/audit.rules.7.html): the three kinds of rule, perm letters, arch and performance, `unset` and 4294967295, keys and investigation with `aureport` and `ausearch`, strace and the 32/64-bit warning (Writing rules, The login user ID, Reading one event, What goes wrong)
- [augenrules(8)](https://man7.org/linux/man-pages/man8/augenrules.8.html): merging `rules.d` files ending in `.rules`, natural sort, the last `-e` moved to the end, `--check`, `--load` (The pieces, Protecting the trail, What to watch)
- [auditd.conf(5)](https://man7.org/linux/man-pages/man5/auditd.conf.5.html): `log_file` default, `log_format` raw and enriched, `flush`, `num_logs`, the disk actions and the advice in its notes, `q_depth`, `overflow_action` (The pieces, Protecting the trail, What goes wrong)
- [auditd-plugins(5)](https://man7.org/linux/man-pages/man5/auditd-plugins.5.html): real-time distribution to plugins in `/etc/audit/plugins.d` (The pieces)
- [ausearch(8)](https://man7.org/linux/man-pages/man8/ausearch.8.html): events kept whole, the event ID, `-k`, `-i`, `-a`, `-ul` and `pam_loginuid`, `-f`, `--start` words, `--raw`, PATH has no loginuid (Reading one event)
- [aureport(8)](https://man7.org/linux/man-pages/man8/aureport.8.html): summary, key, login, authentication, account and anomaly reports, `--failed`, event numbers (Reading one event)
- [pam_loginuid(8)](https://man7.org/linux/man-pages/man8/pam_loginuid.8.html): setting the login user ID at entry points, not for `sudo` or `su`, `PAM_IGNORE` in user namespaces (The login user ID, What goes wrong)
- [linux-audit/audit-userspace, rules/](https://github.com/linux-audit/audit-userspace/tree/master/rules): `README-rules` (numbering, the STIG set, aarch64), `10-base-config.rules`, `10-no-audit.rules`, `30-stig.rules`, `30-pci-dss-v31.rules`, `40-local.rules`, `43-module-load.rules`, `99-finalize.rules` (Writing rules, Protecting the trail, What to watch, What goes wrong)
- [linux-audit/audit-documentation, message and field dictionaries](https://github.com/linux-audit/audit-documentation/tree/main/specs): record types and their kernel or user origin, `auid`, `ses`, `proctitle` (Why an audit trail, Reading one event)
- [audit-documentation wiki, Writing Good Events](https://github.com/linux-audit/audit-documentation/wiki/SPEC-Writing-Good-Events): why records carry the login user ID and session, hex encoding of untrusted values (Why an audit trail, Reading one event)
- [SUSE SLES 15 SP6 Security and Hardening Guide, Understanding Linux audit](https://documentation.suse.com/sles/15-SP6/html/SLES-all/cha-audit-comp.html): audit adds no protection itself, the components, audispd merged into auditd, Example 44.8 field by field, the SSH login records (Introduction, The pieces, The login user ID, Reading one event, Protecting the trail)
- [Arch Wiki, Audit framework](https://wiki.archlinux.org/title/Audit_framework): rules.d and `augenrules`, b32 and b64 rules, `audisp-remote` and remote listening, `RefuseManualStop` (Writing rules, What to watch, What goes wrong)
- [The kernel's command-line parameters](https://docs.kernel.org/admin-guide/kernel-parameters.html): `audit=` and `audit_backlog_limit=` (Protecting the trail)
- U.S. Department of Defense, [Trusted Computer System Evaluation Criteria (DoD 5200.28-STD)](https://csrc.nist.gov/files/pubs/conference/1998/10/08/proceedings-of-the-21st-nissc-1998/final/docs/early-cs-papers/dod85.pdf), December 1985, NIST copy: Requirement 4, Accountability; supersedes CSC-STD-001-83 of 15 August 1983 (Introduction)
- J. Corbet, ["The lightweight auditing framework"](https://lwn.net/Articles/79326/), LWN, 7 April 2004: Rik Faith's patch, its aims, SELinux, what happens without a daemon (Introduction, The pieces)
- The Linux kernel, [kernel/audit.c](https://github.com/torvalds/linux/blob/master/kernel/audit.c): the author and the design goals in the file's header (Why an audit trail, Introduction)
- [audit-userspace README](https://raw.githubusercontent.com/linux-audit/audit-userspace/master/README.md): the standards the audit system is designed to help meet (Introduction, Why an audit trail)
