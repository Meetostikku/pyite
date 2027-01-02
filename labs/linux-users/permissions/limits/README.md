# Resource limits and login profiles

## Introduction

**What it is, and the problem it solves.** Permissions answer "may you?". They can't stop one runaway program from opening files until the server runs short, or a crash from leaving a large core dump full of data. **Resource limits** answer "how much?": the kernel keeps a set of caps for every process, and a login sets them for each user. This lab also uses the other thing a login sets up, the profile files every login shell reads.

**Where it came from.** The limits are older than Linux and come partly from Berkeley's version of Unix, the Berkeley Software Distribution (BSD): getrlimit(2) lists the calls in 4.3BSD and System V Release 4, and notes that the per-user process limit derives from BSD rather than from the Portable Operating System Interface (POSIX) standard ([getrlimit(2), Standards and History](https://man7.org/linux/man-pages/man2/getrlimit.2.html)).

**Where this lab fits.** This is the last lab of the series `users-permissions`, after `users-permissions-acls`. The primer `users-primer` gives the short idea in its section on limits. The readings `users-reading-directory` and `users-reading-pam` come next, and the second of them shows where a login applies these limits.

## Before you start

- `users-permissions-umask-special`: the umask in `~/.profile`.
- `shell-environment-startup-files`: login against interactive shells.
- **Users and groups**: membership in a group, and root's power to skip checks (the labs on accounts).

## Scenario

Three things went wrong on the office server this month:

- A runaway script of the alpha team opened files until the server ran short.
- A crashed program left a core dump, with customer data in it, in a home folder.
- The office wants idle logins closed after 15 minutes.

In this lab you read the limits every process carries, set limits for a group and for everyone at login, and give every login shell one more setting from `/etc/profile.d`.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

**What's real here.** `srv1` is a container, not a whole machine. It runs on the kernel of the lab's virtual machine (VM), and so do the other labs' containers. The limits themselves are real: the same kernel enforces them, per process, just as on a server of its own. Three things differ from a real server, and the lab points each out where you meet it:

- **Your terminal is not a login.** The container runtime started it, so no login step ever set its limits or read the profile files. To see what a person who logs in gets, the lab starts a real login with `su -`.
- **The process limit is shared.** The kernel counts processes per user number across the whole VM, all containers included, so this lab doesn't set one.
- **Nothing crashes on purpose.** Part 2 sets and reads the core-dump limit; it doesn't crash a program to make a dump.

## Concepts for this lab

The module's primer, section "Limits: how much, not only what", gives the short idea. This section gives what the tasks use.

### Limits travel with each process

Permissions answer "may you?". Limits answer "how much?". The kernel keeps a set of **resource limits** for every process (getrlimit(2)). Each one caps something the process uses:

- how many files it may have open at once;
- how big a file it may write;
- how large a core dump it may leave when it crashes;
- how much central processing unit (CPU) time it may use, and more.

A child process starts with a copy of its parent's limits. So a limit set in a login shell holds for everything started from that shell: think of it as an allowance that each child inherits.

Each limit has two values:

| Value | Who may change it | Meaning |
|---|---|---|
| **soft** | the process itself, anywhere up to the hard value | the limit the kernel actually enforces |
| **hard** | lowered by anyone; raised only with root's power (`CAP_SYS_RESOURCE`) | the ceiling for the soft value |

So a user may lower their own limits. They may raise the soft one again, up to the hard one. They can't go past what root set. The scheme is older than Linux (see Introduction).

**Why two values, and why the soft one is low.** The open-files limit shows what the split buys. Lennart Poettering explained on his blog in 2021 why systemd (the program that starts and supervises a server's services), from version 240, keeps the soft value at 1024: the old select() call only handles file descriptor numbers from 0 to 1023, and a higher soft limit could hand such a program a number it can't use.

The hard value was raised a long way, to 512K, so that a program that doesn't use select() can raise its own soft limit without any privilege ([Poettering, "File Descriptor Limits", 2021](https://0pointer.net/blog/file-descriptor-limits.html)). Old programs stay safe, and new ones opt in.

Two commands read and set limits:

- bash's built-in `ulimit` shows and sets the shell's own limits. `-S` picks the soft value and `-H` the hard one (bash(1)).
- `prlimit --pid N` shows those of any process, by its process number (prlimit(1)).

### Which items matter most

Each limit has a name in three places: a `ulimit` option, an item name in the configuration files, and the message you see when a program hits it.

| `ulimit` | limits.conf item | Limits | Example of hitting it |
|---|---|---|---|
| `-n` | `nofile` | open file descriptors (files, sockets, pipes) | "Too many open files" from a busy server |
| `-c` | `core` | the size of a core dump, the memory image a crashing program writes | a 0 means no dump at all |
| `-u` | `nproc` | processes for this user | a fork bomb stopped short |
| `-f` | `fsize` | the size of any one file the process writes | a runaway log stops growing |

`nproc` is the odd one out. It counts *all* processes of the user's real user identifier (UID) across the whole system, not per session (getrlimit(2)). On `srv1` that includes the same UID's processes in the other containers on the VM, since they share one kernel. That is why this lab doesn't set it.

### Who applies limits at login: pam_limits

A login doesn't set limits by itself. A module of the Pluggable Authentication Modules (PAM) does it: `pam_limits`, in the session step of the login (pam_limits(8)). The reading `users-reading-directory` explains PAM's steps.

`pam_limits` reads `/etc/security/limits.conf` first, then each `*.conf` file in `/etc/security/limits.d`, in order. On Debian, `/etc/pam.d/login`, `su`, `runuser`, `sudo` and `sudo-i` each include it. Each line has four fields (limits.conf(5)):

```text
<domain>  <type>  <item>    <value>
@alpha    soft    nofile    512
```

| Field | Means | Values |
|---|---|---|
| domain | whom the line is for | a user name, `@group`, or `*` for everyone |
| type | which of the two values | `soft`, `hard`, or `-` for both |
| item | which limit | `nofile`, `core`, `nproc`, … (table above) |
| value | the number | `0`, `512`, or `unlimited` / `infinity` |

So the example line reads: "members of the group `alpha` get a soft limit of 512 open files".

One exception matters in Part 2. Group and `*` lines are *not* applied to root: a limit for root needs the literal name `root` (limits.conf(5)).

<details class="deeper"><summary>Going deeper: services don't get these limits</summary>

Services started by systemd open no PAM session unless their unit sets `PAMName=` (systemd.exec(5)). So `pam_limits` never runs for them. They take their limits from systemd instead: `LimitNOFILE=` in the unit, or the manager's default, 1024 soft and 524288 hard (systemd-system.conf(5); the systemd module).

</details>

### Profiles: what every login shell runs

A login shell runs `/etc/profile` first, then the user's own `~/.profile` (bash(1), "INVOCATION"). Debian's `/etc/profile` ends by reading every file in `/etc/profile.d` whose name ends in `.sh`. So a file dropped there reaches every login shell, without editing anyone's own files. A package can add one, too, without touching `/etc/profile`.

## Part 1 — Reading limits

### The idea

Before you set a limit, find out what processes get today, and from where. Your own shell, a fresh login and a running service can all have different limits.

### See it

The first three lines ask three different processes for their open-files limit (`n`) and core-dump limit (`c`); the last reads the file Debian ships for core dumps:

```bash on:srv1
ulimit -Sn; ulimit -Hn
su - bob -c 'ulimit -Sn; ulimit -Hn; ulimit -Sc; ulimit -Hc'
prlimit --pid 1 --nofile --core
grep -v '^#' /etc/security/limits.d/10-coredump-debian.conf
```

| Part of the command | What it does |
|---|---|
| `ulimit -Sn`, `ulimit -Hn` | print this shell's soft and hard open-files limit |
| `su - bob` | start a login as bob; the `-` makes it a full login, with PAM's session step |
| `-c '…'` | run these commands in bob's login shell, then end it |
| `ulimit -Sc`, `ulimit -Hc` | print the soft and hard core-dump limit |
| `prlimit --pid 1` | read the limits of process 1, systemd |
| `--nofile --core` | only these two limits |
| `grep -v '^#' FILE` | print the file without its comment lines (`-v` inverts the match; `^#` is "starts with #") |

```text
1048576
1048576
1024
1048576
0
unlimited
RESOURCE DESCRIPTION              SOFT       HARD UNITS
NOFILE   max number of open files 1073741816 1073741816 files
CORE     max core file size       unlimited  unlimited bytes
*               soft    core            0
root            soft    core            0
*               hard    core            infinity
root            hard    core            infinity
```

Read it in four blocks:

1. **Your terminal** (first two lines): 1048576 open files, soft and hard. The container runtime started this shell, not a login, so these are the runtime's limits.
2. **Bob's fresh login** (next four lines): soft 1024 open files under a hard 1048576 (measured on `srv1`). For core dumps, soft 0 under an unlimited hard value.
3. **Process 1, systemd** (the `prlimit` table): its own limits, unlike either shell. Each row is one limit, with its soft and hard value and the unit.
4. **Debian's own file**: four lines, in the format from Concepts. They give everyone, and root by name, a soft core limit of 0 and a hard one of `infinity`. This is where bob's 0 and `unlimited` came from. None of these lines sets open files.

So three processes on one server have three different sets of limits. What a process has depends on who started it.

**Predict.** After Task 1, Bob logs in and runs `ulimit -n 2048`. What will bash answer?

**Task 1.** Give the group `alpha` a soft limit of 512 open files and a hard limit of 1024. Put the lines in a file of their own in `/etc/security/limits.d`. Then log in as Bob, who is in `alpha`, and try to go past the limit:

```bash on:srv1
printf '@alpha soft nofile 512\n@alpha hard nofile 1024\n' > /etc/security/limits.d/90-alpha.conf
su - bob -c 'ulimit -Sn; ulimit -Hn; ulimit -n 1024; ulimit -n; ulimit -n 2048'
su - carol -c 'ulimit -Sn; ulimit -Hn'
```

| Part of the command | What it does |
|---|---|
| `printf '…\n…\n' > FILE` | write two lines (`\n` ends each one) into a new file, replacing any old one |
| `ulimit -n 1024` | with no `-S` or `-H`, set both soft and hard to 1024 (bash(1)) |
| `ulimit -n` | print the soft value |
| `ulimit -n 2048` | try to set both to 2048 |
| `su - carol -c …` | the same reading for Carol, also in `alpha` |

### What happened

```text
512
1024
1024
-bash: line 1: ulimit: open files: cannot modify limit: Operation not permitted
512
1024
```

Line by line:

- **512 and 1024**: Bob's new soft and hard limit. During `su`'s session step, `pam_limits` read the new file and lowered both before bash started.
- **1024**: Bob set his limit to 1024 himself. That was allowed, because the hard value was already 1024: nothing went above the ceiling.
- **The error**: `ulimit -n 2048` tries to raise the hard value too, and only root may do that.
- **512 and 1024 again**: Carol, also in `alpha`, got the same limits. That is the point of a group domain: one line covers the whole team.

```show
title: "Soft and hard: what bob may change"
text: "Step through bob's open-files limit (nofile): his login before Task 1, his login after it, and what he may change himself."
simplifies: "Only the open-files limit is followed; the core-dump values in the first output come back in Part 2. Every other limit works the same way."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "users-permissions-limits Part 1 and Task 1 on srv1, Debian 13"}
simulate:
  - caption: "Before Task 1, a fresh login of bob gets a working limit (soft) of 1024 open files, under a ceiling (hard) of 1048576."
    run:
      cmd: su - bob -c 'ulimit -Sn; ulimit -Hn; ulimit -Sc; ulimit -Hc'
      out: |
        1024
        1048576
        0
        unlimited
      hl: {"1024": info, "1048576": info}
  - caption: "Task 1's file gives the group alpha soft 512 and hard 1024. pam_limits, the login step that sets limits, reads it, so bob's next login starts there."
    run:
      cmd: su - bob -c 'ulimit -Sn; ulimit -Hn; ulimit -n 1024; ulimit -n; ulimit -n 2048'
      out: |
        512
        1024
      hl: {"512": ok, "1024": ok}
  - caption: "ulimit -n 1024 sets both values to 1024. That is allowed: nothing goes above the ceiling. ulimit -n prints the soft value, now 1024."
    run:
      cmd: ""
      out: "1024"
      hl: {"1024": ok}
  - caption: "ulimit -n 2048 would raise the ceiling too. Only root may raise a hard limit, so bash refuses."
    run:
      cmd: ""
      out: "-bash: line 1: ulimit: open files: cannot modify limit: Operation not permitted"
      hl: {"cannot modify limit: Operation not permitted": bad}
```

Nothing restarted. Limits are read at each new login, so sessions that were open before keep their old limits until those users log in again.

```quiz
question: "A user's hard nofile limit is 1024 and soft is 512. Which can the user do without root?"
choices:
  - text: "Raise the soft limit to 1024, or lower either"
    correct: true
    why: "The soft value may move freely up to the hard one; the hard one may only go down."
  - text: "Raise the hard limit to 2048"
    why: "Raising a hard limit needs CAP_SYS_RESOURCE, root's power."
  - text: "Nothing: limits are fixed at login"
    why: "The shell's ulimit may change them within the hard ceiling at any time."
```

## Part 2 — A limit for everyone, and root

### The idea

A core dump is a copy of a crashed program's memory, written to a file (core(5)). That memory may hold passwords, keys or customer data. Debian already sets the soft core size to 0, as you saw in Part 1. But the hard one is unlimited, so any user may raise the soft one again and get dumps back. A hard limit of 0 for everyone closes that.

When several lines in the files cover the same user and limit, `pam_limits` has to pick one. The card shows how it decides for Carol and for root.

```show
title: "Which lines apply to whom"
text: "Step through pam_limits, the login step that sets limits, reading the hard core-dump lines for a login of carol and of root, file by file in name order."
simplifies: "Only the hard core lines are shown; Debian's file also sets the soft core value to 0 for * and root, and limits.conf itself has no active lines here."
scene: {type: table, from: "users-permissions-limits Part 1 and Task 2 on srv1 (grep, su - … ulimit -Hc), Debian 13"}
tables:
  "hard core lines":
    columns: [line, file, "for carol", "for root"]
    rows: []
  "core-dump ceiling at login (ulimit -Hc)":
    columns: [user, value]
    rows: []
simulate:
  - caption: "10-coredump-debian.conf comes first by name. Its * line covers carol. Wildcard and group lines are never applied to root, so Debian adds a line that names root."
    tables: {"hard core lines": {set: [["* hard core infinity", 10-coredump-debian.conf, applies, "skipped: root"], ["root hard core infinity", 10-coredump-debian.conf, "-", applies]]}}
    mark: {"hard core lines": {"* hard core infinity": {"for root": muted}, "root hard core infinity": {"for root": ok}}}
  - caption: "90-nocore.conf, your file from Task 2, comes later. Its * line covers carol for the same type and item, so the later line wins. Root is skipped again."
    tables: {"hard core lines": {set: [["* hard core infinity", 10-coredump-debian.conf, "replaced", "skipped: root"], ["* hard core 0", 90-nocore.conf, applies, "skipped: root"]]}}
    mark: {"hard core lines": {"* hard core infinity": {"for carol": muted}, "* hard core 0": {"for carol": ok, "for root": muted}}}
  - caption: "A fresh login of each, asked with ulimit -Hc: carol gets 0 and can't raise it, so no program she runs writes a core dump, a copy of its memory when it crashes. root keeps the line that names it."
    tables: {"core-dump ceiling at login (ulimit -Hc)": {set: [[carol, "0"], [root, unlimited]]}}
    mark: {"core-dump ceiling at login (ulimit -Hc)": {carol: ok, root: info}}
```

**Predict.** After Task 2, what will `ulimit -Hc` say in a fresh login of `carol`, and in a fresh login of `root`?

**Task 2.** Forbid core dumps for every login except root's:

```bash on:srv1
printf '* hard core 0\n' > /etc/security/limits.d/90-nocore.conf
su - carol -c 'ulimit -Hc; ulimit -Sc'
su - root -c 'ulimit -Hc'
```

The line reads: for everyone (`*`), the hard (`hard`) core-dump limit (`core`) is 0. The two `su -` logins then read the result as Carol and as root.

### What happened

```text
0
0
unlimited
```

- **0 and 0**: Carol's login got a hard core limit of 0; the soft one is 0 too, from Debian's file. No program she runs can write a core dump, and she can't raise the limit back.
- **unlimited**: root's login kept its hard value. limits.conf(5) says group and wildcard lines are not applied to root. That is why Debian's own file names `root` explicitly, and you would too if root should be limited.

The files are read in name order, which is why their names start with numbers like `10-` and `90-`. A later file's line for the same domain, type and item wins.

```quiz
question: "/etc/security/limits.d/90-x.conf says * hard nofile 4096. Does it change root's login?"
choices:
  - text: "No: * and @group lines are not applied to root"
    correct: true
    why: "A limit for root needs a line with the name root."
  - text: "Yes: * means everyone"
    why: "limits.conf makes an exception for root."
  - text: "Only for root's services"
    why: "Services started by systemd don't use pam_limits at all."
```

## Part 3 — A setting for every login shell

### The idea

Some settings belong to every login: a `PATH` addition, a proxy, a timeout for idle shells. You could edit each user's `~/.profile`, but that misses new users, and users can undo it. A file in `/etc/profile.d` reaches every login shell at once.

### How bash's `TMOUT` closes a shell

`TMOUT` is a shell variable that holds a number of seconds. If it is set in an interactive bash, bash exits when a prompt waits longer than that with no input (bash(1), "Shell Variables"). Marking it `readonly` stops the user from simply unsetting or changing it in their session.

```show
title: "What a login shell reads"
text: "Step through bash starting as carol's login shell, and where TMOUT comes from. The lines show the order bash goes through at start."
simplifies: "Other files /etc/profile reads (bash.bashrc for the prompt) are left out."
stage:
  nodes:
    login: {at: [60, 130], icon: "🧑", label: "su - carol"}
    profile: {at: [260, 40], icon: "📄", label: "/etc/profile"}
    pd: {at: [460, 40], icon: "📁", label: "/etc/profile.d/*.sh"}
    home: {at: [260, 220], icon: "📄", label: "~/.profile"}
    shell: {at: [460, 220], icon: "💻", label: "prompt"}
  links:
    - login-profile
    - profile-pd
    - login-home
    - home-shell
tables:
  "carol's shell":
    columns: [step, set]
    rows: []
simulate:
  - caption: "A login shell reads /etc/profile first."
    send: [{from: login, to: profile, label: "read", color: "#1c7ed6"}]
  - caption: "/etc/profile runs every file in /etc/profile.d whose name ends in .sh: office-timeout.sh sets TMOUT=900, readonly."
    send: [{from: profile, to: pd, label: "office-timeout.sh", color: "#2b8a3e"}]
    tables: {"carol's shell": {set: [["/etc/profile.d", "TMOUT=900 (readonly)"]]}}
  - caption: "Then carol's own ~/.profile runs. A line there that changes TMOUT now fails, because it is readonly."
    send: [{from: login, to: home, label: "read", color: "#1c7ed6"}]
  - caption: "At the prompt, 900 seconds without input and bash exits. Every login shell ends up with the same timeout, whatever its user's own files say."
    send: [{from: home, to: shell, label: "prompt", color: "#1c7ed6"}]
```

**Predict.** Root's terminal on `srv1` is not a login shell. Will it get `TMOUT` from the new file?

**Task 3.** Make every login shell close itself after 15 minutes idle, with a file in `/etc/profile.d`:

```bash on:srv1
printf '# Close idle login shells after 15 minutes.\nTMOUT=900\nreadonly TMOUT\nexport TMOUT\n' > /etc/profile.d/office-timeout.sh
su - carol -c 'echo $TMOUT; TMOUT=0'
echo "root's terminal: '$TMOUT'"
```

| Part of the command | What it does |
|---|---|
| `printf '…' > /etc/profile.d/office-timeout.sh` | write a four-line file: a comment, then the three lines below |
| `TMOUT=900` | 900 seconds, which is 15 minutes |
| `readonly TMOUT` | no later assignment may change or unset it |
| `export TMOUT` | hand it on to programs the shell starts |
| `su - carol -c 'echo $TMOUT; TMOUT=0'` | in Carol's login shell, print `TMOUT`, then try to switch the timeout off; the single quotes make Carol's shell, not yours, read `$TMOUT` |
| `echo "root's terminal: '$TMOUT'"` | print your own terminal's `TMOUT` between quote marks, so an empty value is visible |

### What happened

```text
900
-bash: line 1: TMOUT: readonly variable
root's terminal: ''
```

- **900**: Carol's login shell read `/etc/profile`, which read the new file.
- **readonly variable**: her attempt to set `TMOUT=0` was refused.
- **`''`**: your own terminal has no `TMOUT`. It isn't a login shell, so it never read `/etc/profile`.

That is the limit of profiles. They reach login shells (`su -`, `ssh`, a console login), not every program. A program run by `cron` or a systemd service reads no profile at all, which is why such settings go in their own configuration (the systemd module).

```quiz
question: "You add a file /etc/profile.d/proxy to set a proxy for everyone, but logins don't get it. Why?"
choices:
  - text: "/etc/profile reads only names ending in .sh"
    correct: true
    why: "Debian's /etc/profile runs /etc/profile.d/*.sh; a name without .sh is skipped."
  - text: "Files in /etc/profile.d need a reboot"
    why: "Each login shell reads them as it starts."
  - text: "Only root's logins read /etc/profile.d"
    why: "Every login shell reads /etc/profile, whoever logs in."
```

## Summary

- Every process carries resource limits and hands a copy to its children. What a process has depends on who started it.
- The kernel enforces the soft limit. A user may move it up to the hard limit, and only root may raise the hard one.
- pam_limits sets limits in the session step of a login, from the limits files. Services started by systemd don't pass through it.
- You gave a whole team a limit on open files with a group line, and saw Bob refused when he tried to go past the hard value.
- Group and * lines never apply to root. A limit for root needs a line that names root.
- You set a hard core-dump limit of 0, so an ordinary user's crashed programs leave no copy of their memory on disk.
- Limits are read at login, so sessions that were already open keep their old ones.
- A file in /etc/profile.d reaches every login shell, and only login shells. You used one to close idle logins after 15 minutes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Resource limit | A cap the kernel keeps for each process | Limits travel with each process |
| Soft limit | The value the kernel enforces | Limits travel with each process |
| Hard limit | The ceiling for the soft value; only root may raise it | Limits travel with each process |
| Core dump | A copy of a crashed program's memory, written to a file | Part 2 |
| File descriptor | A process's number for an open file, socket or pipe | Which items matter most |
| pam_limits | The PAM module that sets limits at login | Who applies limits at login: pam_limits |
| Domain | The part of a limits line that says whom it is for | Who applies limits at login: pam_limits |
| Login shell | A shell that reads the profile files when it starts | Profiles: what every login shell runs |
| `TMOUT` | The bash variable that closes a shell left idle too long | Part 3 |

## Verify

```console
labctl check users-permissions-limits
```

## Security lens

- Without a limit on processes, one user's fork bomb can fill the process table and stop everyone. Remember that `nproc` counts per UID across the whole host, so set it with margin.
- Core dumps copy a program's memory, secrets included, into a file. A hard core limit of 0 and `fs.suid_dumpable=0` (proc_sys_fs(5)) keep them off disk.
- Limits from `pam_limits` bind only logins through PAM. A service escapes them unless its unit sets them, and a process started before the change keeps its old limits. Notice it: `prlimit --pid N`.
- Anything in `/etc/profile.d` runs in every login shell, root's included. It must be writable by root only: `ls -l /etc/profile.d`.

## Further consideration

1. A web server needs 65536 open files. Would you raise it in limits.conf or in the service's unit file, and why?
2. `TMOUT` closes idle shells but not an idle `vim` or a `less` waiting for input. What would you use if idle sessions must be closed whatever runs in them?

## Reference

- [getrlimit(2)](https://man7.org/linux/man-pages/man2/getrlimit.2.html): soft and hard limits, inheritance, `CAP_SYS_RESOURCE`, `EINVAL` for a soft value above the hard one, `RLIMIT_NOFILE`, `RLIMIT_CORE` and `RLIMIT_NPROC` counted per real UID, and the Standards and History sections (4.3BSD, SVr4; the process limit from BSD) (Introduction, Concepts, Parts 1 and 2)
- [bash(1)](https://man7.org/linux/man-pages/man1/bash.1.html): `ulimit` and its `-S`, `-H`, `-n` and `-c`, the files a login shell reads, `readonly` and `TMOUT` (Concepts, Parts 1 and 3)
- [prlimit(1)](https://man7.org/linux/man-pages/man1/prlimit.1.html): another process's limits (Part 1)
- Lennart Poettering, ["File Descriptor Limits"](https://0pointer.net/blog/file-descriptor-limits.html), Pid Eins blog, 19 May 2021: why the soft open-files limit stays at 1024 (select()), the hard limit raised to 512K, and programs raising their own soft limit (Concepts)
- [su(1)](https://man7.org/linux/man-pages/man1/su.1.html): `-` for a login shell and `-c` for a command (Parts 1 to 3)
- [pam_limits(8)](https://man7.org/linux/man-pages/man8/pam_limits.8.html): reading limits.conf and then `limits.d/*.conf` in order (Concepts, Part 2)
- [limits.conf(5)](https://man7.org/linux/man-pages/man5/limits.conf.5.html): the line format, `@group`, `*`, soft, hard and `-`, the items, and group and wildcard lines not applying to root (Concepts, Part 2)
- [core(5)](https://man7.org/linux/man-pages/man5/core.5.html): what a core dump is and `RLIMIT_CORE` 0 preventing one (Part 2)
- [proc_sys_fs(5)](https://man7.org/linux/man-pages/man5/proc_sys_fs.5.html): `suid_dumpable` (Security lens)
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html) and [systemd-system.conf(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd-system.conf.html): `LimitNOFILE=`, no PAM session without `PAMName=`, and `DefaultLimitNOFILE=` 1024:524288 (Concepts)
- srv1's `/etc/profile` and `/etc/pam.d/{login,su,runuser,sudo,sudo-i}`: Debian 13's profile.d loop and where pam_limits is called (Concepts)
