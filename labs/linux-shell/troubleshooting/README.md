# Shell and files troubleshooting

## Introduction

**What it is, and the problem.** On a working server, problems arrive as tickets: a user's own words about what they saw. Those words describe a symptom, and they are not always what is wrong. Troubleshooting one computer is therefore a method more than a list of fixes: read the error exactly, make it happen again as the user who reported it, find the cause, change only that, and confirm with the user's own command. This lab practices that method on four tickets, each caused by one small fault that you find yourself.

**Where it came from.** The module's primer, `shell-primer`, tells how Unix and its shell began, and every tool you need here comes from the labs before this one. One of them you use on every ticket: you play each user with `su`. The su on srv1 is part of the util-linux package. Its manual says it was derived from the coreutils su, which was based on an implementation by David MacKenzie, and was refactored by Karel Zak ([su(1)](https://man7.org/linux/man-pages/man1/su.1.html)).

**Where this lab fits.** This is the module's troubleshooting lab and its last lesson, after the reading `shell-reading-backups`. It draws on the whole module, from `shell-files-tree` to `shell-environment-startup-files`; "Before you start" lists the labs to revisit if a tool is new. After it, the modules `linux-users` and `linux-systemd` build on these skills.

## Before you start

This lab uses what the earlier labs of this module taught. If a tool below is new to you, do that lab first:

- `shell-files-tree`, `shell-files-find`: long listings, file types and searching by size, with `ls -la`, `file`, `find -size`.
- `shell-text-streams`: file descriptors 1 and 2 and redirection.
- `shell-environment-variables`, `shell-environment-startup-files`: `PATH`, login shells and their start-up files.

## Scenario

A week after you tidied up `srv1`, four tickets are waiting. A ticket is a user's written report of a problem. Each ticket here comes from a single small fault. Each user describes it in their own words, and that is not always what is wrong.

Work the tickets one at a time:

1. read the error exactly;
2. reproduce it (make it happen again yourself);
3. find the cause;
4. fix only that;
5. confirm with the user's own command.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

| Ticket | From | What they wrote |
|---|---|---|
| 1 | alice | "`tally` works for everyone but me. I get *command not found*." |
| 2 | bob | "My `backup-report` script is right there in `/usr/local/bin`, but it says it can't find a file." |
| 3 | the web team | "Every morning we run `sitecheck > /srv/reports/sites.txt`. The results flash on the screen and the file stays empty." |
| 4 | the office manager | "`/srv/backup` has grown by 20 megabytes (MB) this week, but the seven daily backups are only 40 kilobytes (KB) each." |

Open a terminal on `srv1`; you are `root`, the administrator account. The **Tests** panel has one button per ticket. Each button runs the user's own command on `srv1` and shows you what they see, so you can try it before and after your fix.

> **What's real here.** bash, `su`, `du`, `file`, `od` and the other tools are the real Debian programs, and they behave as on any Linux server. The office around them is staged: when the lab starts, it creates the users `alice` and `bob`, their programs and the four tickets' starting state. The seven daily backups are placeholder files of the stated size, not real backups of anything. No one else logs in; you play each user with `su` (see Concepts).

## Concepts for this lab

### A method for every ticket

On a single computer, faults hide in a few places:

- the user's **environment**, the settings their shell starts with, such as `PATH`, the list of folders searched for programs;
- the **file itself**;
- **where a program's output goes**;
- **what the file system holds**.

The method is the same for all four tickets. Follow the arrows; when a change doesn't fix it, go back to comparing:

```mermaid
flowchart TD
  A["Read the exact error, word for word"] --> B["Reproduce it as the user, with their command"]
  B --> C["Compare with a case that works"]
  C --> D["Look at the thing the error names, not at its name"]
  D --> E["Change one thing, then run the user's command again"]
  E -->|still broken| C
```

**Read the exact error.** `command not found`, `No such file or directory`, `Permission denied` and `cannot execute: required file not found` come from different places and mean different things. The message is evidence; the user's summary of it is not.

The exit status is evidence too, and it is shorter. Every command ends with a number between 0 and 255, and 0 means success. bash reserves some values for its own verdicts: 127 when a command is not found, 126 when it is found but is not executable, and 128 plus N when a command ends on fatal signal N ([bash(1), EXIT STATUS](https://man7.org/linux/man-pages/man1/bash.1.html)). The status of the last command is kept in the special parameter written dollar-question-mark, so echoing it right after a failure gives you a second piece of evidence next to the message.

**Reproduce it as the user.** Each user's shell can be set up differently, so a command can work for `root` and fail for someone else. A **login shell** is the shell you get when you log in. It builds its environment from start-up files, such as `/etc/profile` for everyone and `~/.profile` in the user's home (`shell-environment-startup-files`).

`su` (switch user) lets root act as another user:

- `su - USER` starts that user's login shell. The `-` makes it a login shell, reading the same start-up files as their real login. Type `exit` to come back to your own shell.
- `su - USER -c 'CMD'` runs one command, `CMD`, in that login shell and comes straight back. The single quotes keep your own shell from touching `CMD`, so it reaches the user's shell as written.

Why the dash matters: without it, su keeps most of your own environment. Its manual says that, for backward compatibility, plain su does not change the current directory and sets only `HOME` and `SHELL` (plus `USER` and `LOGNAME` when the target is not root), and it recommends the login form "to avoid side effects caused by mixing environments" ([su(1)](https://man7.org/linux/man-pages/man1/su.1.html)).

With the dash, su clears the environment apart from a few terminal variables such as TERM, sets the basic account variables afresh, changes to the user's home directory, and starts the shell with a name beginning with a dash, which is how a shell knows it is a login shell.

A test run without the dash therefore mixes your environment with the user's identity, so it can pass or fail for reasons the user never sees.



**Compare with a case that works.** Another user, another file of the same kind, yesterday's backup: the difference between a working case and a broken one is usually the fault.

**Look at the thing itself.** Names and listings can mislead. A file's name says nothing about its content (`shell-files-tree`). `ls` skips names that start with a dot. An editor won't show every byte. These tools show what is really there:

| Question | Tools |
|---|---|
| what will the shell run for this name? | `type -a NAME`, `command -v NAME`, `echo "$PATH"` |
| what is this file, byte by byte? | `file FILE`, `head -c 64 FILE \| od -c`, `cat -A FILE` |
| which stream does this output use? | `CMD > /tmp/out` then `cat /tmp/out`; `CMD 2> /tmp/err` |
| where does the space go? | `du -sh DIR`, `du -sh DIR/* DIR/.[!.]*`, `ls -la`, `find DIR -size +1M` |

<details class="deeper"><summary>Going deeper: what each tool in the table does</summary>

- `type -a NAME`: every way bash could run `NAME` (alias, function, builtin, or a file in a `PATH` folder), in the order it would try them. `command -v NAME` prints just the one it would use.
- `echo "$PATH"`: prints the `PATH` variable, folders separated by `:`, searched left to right.
- `file FILE`: what kind of data the file holds, judged from its content.
- `head -c 64 FILE | od -c`: `head -c 64` takes the first 64 bytes; `od -c` prints each byte as a character, with escapes such as `\n` (newline) and `\t` (tab) for bytes you can't see. `cat -A FILE` marks the same hidden bytes inline, with `$` at each line's end.
- `CMD > /tmp/out`: sends file descriptor 1, standard output, into a file. `CMD 2> /tmp/err` does the same for file descriptor 2, standard error. Whatever is not redirected still shows on the screen.
- `du -sh DIR`: the total space `DIR` uses (`-s` one summary line, `-h` human units such as `K` and `M`). `du -sh DIR/* DIR/.[!.]*` gives one line per entry: `*` matches names that don't start with a dot, and `.[!.]*` matches names that do (but not `.` and `..`).
- `ls -la`: the long listing (`-l`) of all names (`-a`), dot names included.
- `find DIR -size +1M`: every file under `DIR` larger than one mebibyte (MiB, 1024 × 1024 bytes); add `-ls` to list each like `ls -l`.

</details>

Each of these tools answers its question in a particular way, and knowing how tells you when to trust it.

- **type and command -v.** Historically, three shells answered "what will run?" three ways: type in the System V shell, whence in the KornShell and which in the C shell. The Portable Operating System Interface (POSIX) standard added the -v and -V options of command to cover all three, and its rationale notes that the C shell's which "merely conducts a path search" ([POSIX, command, Rationale](https://pubs.opengroup.org/onlinepubs/9699919799/utilities/command.html)). A plain path search cannot see what the shell itself defines, such as aliases, functions and builtins; asking the shell, with type, can.

- **file.** It runs three sets of tests, in this order: file system tests (is this a directory, a link, an empty file?), magic tests that look for data in known fixed formats, and language tests on text. The first test that succeeds decides what it prints, so the order of the tests matters ([file(1)](https://manpages.debian.org/trixie/file/file.1.en.html)).

- **du.** It reports the space a file takes on the device, recursively for directories. Its manual describes the apparent size as the other view: usually smaller than device usage, but possibly larger because of holes in sparse files (files with stretches that were never written), internal fragmentation (the unused end of a block) and indirect blocks (blocks that only point to other blocks) ([du(1)](https://man7.org/linux/man-pages/man1/du.1.html)).

<details class="deeper"><summary>Going deeper: where file and du come from</summary>

The file manual says there has been a file command "in every UNIX since at least Research Version 4", with a manual page dated November 1973. The version on Debian was written by Ian Darwin, based on the System V version, and Christos Zoulas has led its development since 1990 ([file(1)](https://manpages.debian.org/trixie/file/file.1.en.html)).

The du manual names its authors as Torbjorn Granlund, David MacKenzie, Paul Eggert and Jim Meyering. Its option for the other view of size is the apparent-size option, which prints apparent sizes rather than device usage ([du(1)](https://man7.org/linux/man-pages/man1/du.1.html)).

</details>

**Change one thing.** Then run the user's command, not your own test. If two changes are made at once and it works, you don't know which one fixed it, or what the other broke.

## Part 1 — Ticket 1: tally isn't found for alice

### Where to look

"Command not found" is bash's message when none of the directories in `PATH` has a program of that name. It says nothing about the program; it is about the search. So the questions are: where is `tally`, which directories does alice's shell search, and where did her list come from?

```show
title: "How a shell finds a command"
text: "Step through bash looking up a name with no slash in it, in a healthy shell: the report program from shell-environment-variables."
simplifies: "Aliases and functions share one column; PATH's last four folders share one too. The example is another lab's, not one of this lab's tickets."
scene:
  type: lanes
  from: "shell-environment-variables, bash 5.2 on srv1 (echo $PATH, type -a, hash; README output)"
  lanes: [{first: "first run"}, {again: "next run"}]
  slots: [{fn: "alias or function?"}, {bi: "built into bash?"}, {hash: "remembered (hash)?"}, {lsbin: /usr/local/sbin}, {lbin: /usr/local/bin}, {rest: "/usr/sbin … /bin"}]
simulate:
  - caption: "bash checks its own names first: aliases, functions, then commands built into bash (builtins). type -a report listed only files, so report is none of these."
    pins: {now: bi}
    mark: {first.fn: {text: no, tone: muted}, first.bi: {text: no, tone: muted}}
  - caption: "Nothing is remembered for report yet, so bash searches the folders in PATH, left to right."
    pins: {now: hash}
    mark: {first.hash: {text: "nothing yet", tone: muted}}
  - caption: "/usr/local/sbin has no report. /usr/local/bin has one that may be run (the x in ls -l), so the search stops there."
    pins: {now: lbin}
    mark: {first.lsbin: {text: "no report", tone: muted}, first.lbin: {text: "found: runs", tone: ok}, first.rest: {text: "not looked at", tone: muted}}
  - caption: "bash remembers the path in its hash table: hash prints 1 hit for /usr/local/bin/report."
    pins: {now: hash}
    mark: {again.hash: {text: "/usr/local/bin/report", tone: info}}
  - caption: "The next run uses that remembered path without searching. If no folder had held report, bash would print command not found, exit status 127."
    mark: {again.fn: {text: no, tone: muted}, again.bi: {text: no, tone: muted}, again.lsbin: {text: skipped, tone: muted}, again.lbin: {text: skipped, tone: muted}, again.rest: {text: skipped, tone: muted}}
```

Reproduce it as alice, then compare with root:

```bash on:srv1
su - alice -c 'type tally; echo "$PATH"'
type tally
echo "$PATH"
```

- The first line runs two commands in alice's login shell, separated by `;`: `type tally` (what her shell would run for `tally`) and `echo "$PATH"` (her search list). The single quotes matter: they make `$PATH` expand in alice's shell, not in yours.
- The next two lines ask the same two questions in your own root shell.

The second `PATH` is the one a Debian login shell gets from `/etc/profile`. Then ask where alice's differs and which of her start-up files a login shell reads, in order.

**Predict.** root's shell finds `tally` and alice's doesn't. Is the difference more likely in the program, in the directory it is in, or in the shells?

**Task 1.** Make `tally` work in alice's login shell, without taking away the folder she added for her own programs. Test it with **Run tally as alice** in **Tests**.

## Part 2 — Ticket 2: backup-report can't find a file

### Where to look

Bob's script exists; `ls -l /usr/local/bin/backup-report` shows it, executable. So which file is missing? Starting a script is a two-step job, and the second step needs a file the error doesn't name.

```show
title: "How the kernel starts a script"
text: "Step through running a file that starts with #!."
simplifies: "Permission checks and the dynamic linker are left out; only the interpreter lookup is shown."
stage:
  nodes:
    bash: {at: [40, 130], kind: server, label: "bash"}
    kernel: {at: [240, 130], kind: server, label: "kernel"}
    script: {at: [440, 40], icon: "📄", label: "the script"}
    interp: {at: [440, 230], icon: "⚙", label: "interpreter"}
  links:
    - bash-kernel
    - kernel-script
    - kernel-interp
tables:
  "execve()":
    columns: [step, result]
    rows: []
simulate:
  - caption: "bash asks the kernel to run /usr/local/bin/backup-report with the execve system call."
    send: [{from: bash, to: kernel, label: "execve(script)", color: "#1c7ed6"}]
  - caption: "The kernel reads the first line. #! means: this is a script; the rest of the line, up to the end of the line, is the path of the program that runs it."
    send: [{from: kernel, to: script, label: "read line 1", color: "#1c7ed6"}]
    tables: {"execve()": {set: [["read #! line", "the interpreter's path, byte for byte"]]}}
  - caption: "The kernel opens that path. If no file has exactly that name, execve fails with ENOENT, and bash reports it as cannot execute: required file not found, naming the script, not the missing file."
    send: [{from: kernel, to: interp, label: "open path", color: "#c92a2a"}]
    tables: {"execve()": {set: [["open interpreter", "found, or ENOENT"]]}}
```

Reproduce it, then look at the first line as bytes rather than as text, and compare with a script that works, such as `tally`:

```bash on:srv1
backup-report
file /usr/local/bin/backup-report /usr/local/bin/tally
head -1 /usr/local/bin/backup-report | od -c
head -1 /usr/local/bin/tally | od -c
```

- `backup-report` runs the script as bob would, by name, through the `PATH` search.
- `file A B` says what kind of file each one is.
- `head -1 FILE | od -c` takes the first line of the file and prints it one byte at a time. `od -c` shows ordinary characters as themselves and writes invisible bytes as escapes, with `\n` for the newline that ends a line.

The card names two terms. A **system call** is a request a program makes to the kernel; `execve` is the one that starts a program. When it fails, the kernel answers with an error code: `ENOENT` is the code for "No such file or directory" (errno(3)).

**Predict.** `tally` and `backup-report` both start with `#!/bin/sh` when you `cat` them. If `/bin/sh` exists, what could still make the kernel fail to find the interpreter?

**Task 2.** Make `backup-report` run, so it prints `backups: 7` (and the space used). Test it with **Run the backup report**.

## Part 3 — Ticket 3: the morning report is empty

### Where to look

The web team sees the results, so `sitecheck` works. The file stays empty, so the lines on the screen went somewhere other than the file. Find out where, and why.

```show
title: "Where each stream goes with > file"
text: "Step through the morning command's two output streams."
simplifies: "Standard input is left out; nothing reads from it here."
stage:
  nodes:
    prog: {at: [40, 130], icon: "⚙", label: "sitecheck"}
    file: {at: [340, 40], icon: "📄", label: "sites.txt"}
    term: {at: [340, 230], icon: "🖥", label: "terminal"}
  links:
    - {prog-file: "fd 1"}
    - {prog-term: "fd 2"}
start:
  links: {prog:file: down}
tables:
  "file descriptors":
    columns: [fd, name, goes to]
    rows:
      - ["1", standard output, terminal]
      - ["2", standard error, terminal]
simulate:
  - caption: "Before the redirect, both of sitecheck's output streams, fd 1 and fd 2, lead to the terminal."
  - caption: "> /srv/reports/sites.txt reconnects fd 1, standard output, to the file. fd 2 still leads to the terminal."
    links: {prog:file: up}
    tables: {"file descriptors": {set: [["1", standard output, sites.txt]]}}
  - caption: "A line written to fd 1 lands in the file; a line written to fd 2 shows on the screen. The screen alone can't tell you which is which."
    send: [{from: prog, to: file, label: "fd 1 lines", color: "#2b8a3e"}, {from: prog, to: term, label: "fd 2 lines", color: "#c2255c", at: 0.4}]
```

Separate the two streams and see which one carries the results:

```bash on:srv1
sitecheck > /tmp/out
cat /tmp/out
sitecheck 2> /tmp/err
cat /tmp/err
```

- `sitecheck > /tmp/out` reconnects standard output (file descriptor 1) to `/tmp/out`; `cat /tmp/out` shows what landed there.
- `sitecheck 2> /tmp/err` does the same for standard error (file descriptor 2), and `cat /tmp/err` shows it.

In each run, whatever is not redirected still appears on the screen. Then read the script itself: `cat /usr/local/bin/sitecheck`.

**Predict.** If the lines went into `/tmp/err` and not `/tmp/out`, which file descriptor did `sitecheck` write them to, and where would you change that?

**Task 3.** Make the morning command, exactly as the web team runs it, put the three results into `/srv/reports/sites.txt`. Leave their command alone. Test it with **Write the morning site report**.

## Part 4 — Ticket 4: the backup folder keeps growing

### Where to look

Seven backups of 40 KB is under 300 KB, but `du` (disk usage) says about 21 MB. `ls` and `du` are answering different questions: `ls` lists the names it shows you, `du` adds up the space of everything in the folder, and in every folder inside it.

```show
title: "What du counts and ls shows"
text: "Step through du adding up /srv/backup, and what a plain ls would have listed."
simplifies: "Three of the seven daily files are drawn; du also counts each directory's own small block."
stage:
  nodes:
    du: {at: [40, 130], icon: "🔎", label: "du"}
    dir: {at: [220, 130], icon: "📁", label: "/srv/backup"}
    a: {at: [430, 20], icon: "📄", label: "daily backup"}
    b: {at: [430, 100], icon: "📄", label: "daily backup"}
    c: {at: [430, 180], icon: "📄", label: "daily backup"}
    x: {at: [430, 260], icon: "❓", label: "every other entry"}
  links:
    - du-dir
    - dir-a
    - dir-b
    - dir-c
    - dir-x
tables:
  "du's running total":
    columns: [entry, counted by du, listed by ls]
    rows: []
simulate:
  - caption: "du opens /srv/backup and reads every entry, whatever its name."
    send: [{from: du, to: dir, label: "read all", color: "#1c7ed6"}]
  - caption: "The daily backups: 40 KB each, counted by du and listed by ls."
    send: [{from: dir, to: a, label: 40K, color: "#2b8a3e"}, {from: dir, to: b, label: 40K, color: "#2b8a3e"}, {from: dir, to: c, label: 40K, color: "#2b8a3e"}]
    tables: {"du's running total": {set: [[daily backups, "yes", "yes"]]}}
  - caption: "du also walks into any other entry, files and folders alike, and adds them up. ls leaves some names out unless asked. Where the two totals differ is where to look."
    send: [{from: dir, to: x, label: "?", color: "#e8590c"}]
    tables: {"du's running total": {set: [[every other entry, "yes", "not always"]]}}
```

```bash on:srv1
du -sh /srv/backup
ls -l /srv/backup
```

- `du -sh /srv/backup`: one line, the total space the folder uses, in human units (`-h`).
- `ls -l /srv/backup`: the long listing of what `ls` shows in it.

Then narrow it down with `ls -la`, `du -sh /srv/backup/* /srv/backup/.[!.]*` or `find /srv/backup -size +1M -ls` (each is explained in the Concepts fold). Before you remove anything, make sure what you found is not one of the seven backups and is not in use: read its name and its date, and compare it with the daily file of the same day.

**Predict.** `du` and `ls -l` disagree by about 20 MB. Which of the two is more likely to be leaving something out?

**Task 4.** Bring `/srv/backup` back under 1 MiB (one mebibyte), keeping all seven daily backups. Test it with **How big is /srv/backup?**

## Summary

- Read the exact error first. Each message comes from a particular place and means a particular thing, and the user's summary of it is not evidence.
- The exit status is a second piece of evidence: 0 is success, 127 is command not found, 126 is found but not executable.
- Reproduce a problem as the user who reported it, in their own login shell, because each user's shell can be set up differently.
- Compare the broken case with one that works. The difference between them is usually the fault.
- Look at the thing itself, not at its name, and know which question each tool answers before you trust it.
- Change one thing at a time, then run the user's own command. The ticket is closed when that command works.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Ticket | A user's written report of a problem | Scenario |
| Reproduce | Make the problem happen again yourself, with the user's own command | A method for every ticket |
| Environment | The settings a user's shell starts with | A method for every ticket |
| Login shell | The shell you get when you log in, which builds its environment from start-up files | A method for every ticket |
| Exit status | The number from 0 to 255 that every command ends with; 0 means success | A method for every ticket |
| System call | A request a program makes to the kernel | Part 2 |

## Verify

```console
labctl check shell-troubleshooting
```

For each ticket, also run the user's own command from **Tests** once more: the ticket is closed when *their* command works.

## Further consideration

1. Tickets 1 and 2 both started with a message about something not being found. What, in each case, was actually being looked for, and by which program?
2. The fix for ticket 3 could have been made in two places. Why is changing the program better than asking every user to add something to their command?
3. A backup folder can grow in ways a plain listing doesn't show. What would you add to the backup job so that growth like ticket 4's can't build up unnoticed?
4. Which of these four faults would `set -x`, `type -a` or `file` each have found fastest, and which would none of them have found?

## Reference

- [GNU Bash manual, §3.7.2 Command Search and Execution](https://www.gnu.org/software/bash/manual/bash.html#Command-Search-and-Execution): the `PATH` search, "command not found" and exit status 127
- [GNU Bash manual, §6.2 Bash Startup Files](https://www.gnu.org/software/bash/manual/bash.html#Bash-Startup-Files): what a login shell reads, in order
- [su(1)](https://man7.org/linux/man-pages/man1/su.1.html): `su -` starts a login shell as the user; also what plain su keeps for backward compatibility, what the login form clears and sets, and the history of this su in util-linux (Introduction)
- [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): interpreter scripts, the `#!` line and `ENOENT` when the interpreter isn't found
- [errno(3)](https://man7.org/linux/man-pages/man3/errno.3.html): `ENOENT`, "No such file or directory"
- [od(1)](https://man7.org/linux/man-pages/man1/od.1.html) and [GNU Coreutils manual, `cat` invocation](https://www.gnu.org/software/coreutils/manual/html_node/cat-invocation.html): showing every byte (`od -c`, `cat -A`)
- [stdin(3)](https://man7.org/linux/man-pages/man3/stdin.3.html) and [GNU Bash manual, §3.6 Redirections](https://www.gnu.org/software/bash/manual/bash.html#Redirections): file descriptors 1 and 2, `>` and `2>`
- [GNU Coreutils manual, `du` invocation](https://www.gnu.org/software/coreutils/manual/html_node/du-invocation.html): what `du` adds up
- [GNU Findutils manual](https://www.gnu.org/software/findutils/manual/html_mono/find.html): `-size`, `-ls`
- [bash(1), EXIT STATUS](https://man7.org/linux/man-pages/man1/bash.1.html): exit statuses 0 to 255, 127, 126 and 128 plus N, and the special parameter holding the last status
- [The Open Group Base Specifications Issue 7, command, Rationale](https://pubs.opengroup.org/onlinepubs/9699919799/utilities/command.html): why the -v and -V options exist, the historical type, whence and which
- [file(1), Debian trixie](https://manpages.debian.org/trixie/file/file.1.en.html): the three sets of tests and their order, and the HISTORY section (Research Version 4, Ian Darwin, Christos Zoulas)
- [du(1)](https://man7.org/linux/man-pages/man1/du.1.html): device usage against apparent size, and du's authors
- [lseek(2)](https://man7.org/linux/man-pages/man2/lseek.2.html): holes, the unwritten gaps in a file
