# The file tree and what ls -l tells you

## Introduction

**What it is, and the problem.** Every file on a Linux server, on every disk, sits in one tree of folders that starts at `/`, and the tree is laid out by purpose: settings in one place, logs in another, programs in a third. Without that map, every new server is a search. This lab gives you the map, then the two readings you need at each stop: what one line of `ls -l` says about a file, and what a file really contains, whatever its name claims.

**Where it came from.** The module's primer, `shell-primer`, tells how Unix and Linux began. The tree is old. Dennis Ritchie's 1979 history says that in 1969 Ken Thompson, R. H. Canaday and Ritchie worked out the basic design of the file system on blackboards, that most of the design was Thompson's, and that Thompson then began implementing it on a PDP-7 computer ([Ritchie, The Evolution of the Unix Time-sharing System](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).

**Where this lab fits.** This is lab 1 of four in the series `shell-files`, on the server `srv1`. After it, `shell-files-expansion` lets bash write file names for you, `shell-files-links` looks under every name at the inode, and `shell-files-find` searches the whole tree. The primer's section "The map: where things live" introduced the layout; here you walk it on a live host.

## Before you start

- `shell-first-steps-commands`: the prompt, `cd`, `ls`, `pwd`, options and `--help`.
- `shell-first-steps-files-and-pipes`: `cat`, `less`, `grep` and `>` into a file.
- shell-first-steps-users-processes: root and ordinary users, groups, and the permission letters r, w and x.

This is lab 1 of a series of four on the server srv1. Below, "lab 2" is shell-files-expansion, "lab 3" is shell-files-links and "lab 4" is shell-files-find.

## Scenario

You have just been given root on `srv1`, the office's Linux server. Someone installed a small visitor-counting program called `tally` by hand and put one of its files in the wrong place, and the office inbox folder holds a file nobody trusts. In this lab you find your way around the server's file tree, read what `ls -l` says about each file, and find out what a file really contains.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

Open a terminal on `srv1` from the topology. You are `root`, the user who may do anything.

> **What's real here.** `srv1` and `ws1` are containers, not separate computers. Each runs a real Debian 13 system: the file tree, the files, the users and every command in this lab are the same as on a Debian server. Each even runs systemd, the program that starts and watches a server's services, as its first process, the way a real server does. What a container doesn't have is its own kernel (the core of Linux that runs programs and keeps the files): both share the kernel of the PYITE virtual machine (VM) they run in. So nothing in this lab boots: the kernel was already running before `srv1` started, and there is no boot loader or kernel of `srv1`'s own to look at. The lab also put one file of its own at the top of the tree, `pyite-init.sh` (Part 1).

## Concepts for this lab

### One tree, many disks

Windows gives each disk a letter: `C:`, `D:`. Linux has a single tree of folders, called **directories**, that starts at `/` (say "root"). Every disk, every Universal Serial Bus (USB) stick and even the kernel's own live tables are attached somewhere inside it.

A **path** is a walk from the top, like a street address read from country down to house number. `/var/log/tally/tally.log` says: start at `/`, go into `var`, then `log`, then `tally`; the last name is the file.

A path that starts with `/` is **absolute**: it means the same file whoever types it, wherever they are. A path without the leading `/` is **relative**: it starts from your current directory, which `pwd` (print working directory) prints. Two special names exist in every directory: `.` is the directory itself and `..` is its parent, the one above.

What the single tree buys you is that a program never needs to know which disk holds a file. It asks for a path, and the kernel finds the disk. The cost is that a disk must first be attached at some directory before its files have any path at all.

<details class="deeper"><summary>Going deeper: how the kernel walks a path</summary>

The kernel resolves a path one name at a time. An absolute path starts at the process's root directory and a relative one at its current directory. For every directory on the way, the process needs search permission (the execute letter, x, on a directory), or the walk stops with an error. You can't climb above the top: "/.." is the same as "/". If a name on the way is a symbolic link (lab 3), the kernel follows it, but at most 40 links per lookup; one more and the call fails with the error `ELOOP`. A path that is too long fails with ENAMETOOLONG ([path_resolution(7)](https://man7.org/linux/man-pages/man7/path_resolution.7.html)).

</details>

### Where things go: the Filesystem Hierarchy Standard

Programs and administrators agree where files belong, so that you can find any program's settings without reading its source code. The agreement is the **Filesystem Hierarchy Standard (FHS)**, version 3.0, which is now published by the FreeDesktop project (the Linux Foundation held the copyright on its earlier editions; [FHS 3.0](https://specifications.freedesktop.org/fhs/latest/)). The primer (`shell-primer`) walks through the whole map.

The standard's stated purpose is the one you need at 3 a.m.: that both software and users can predict where installed files and directories are. It also says what it won't do: placing local files is a local matter, so it doesn't try to override the administrator ([FHS, Purpose](https://specifications.freedesktop.org/fhs/latest/introduction.html)). The directories you use most are:

| Directory | Holds | Example on `srv1` |
|---|---|---|
| `/etc` | this host's configuration: small text files a person edits | `/etc/hosts`, `/etc/tally/tally.conf` |
| `/var` | data that changes while the system runs | `/var/log` (logs), `/var/lib` (programs' state), `/var/spool` (queues) |
| `/usr` | programs and their read-only files, shared by every user | `/usr/bin/ls`, `/usr/share/man` |
| `/usr/local` | programs installed by hand on this host, outside the package manager | `/usr/local/bin/tally` |
| `/home`, `/root` | users' own files; root's home is separate | `/home/alice` |
| `/srv` | data this server serves to others | `/srv/inbox` |
| `/tmp`, `/run` | temporary files; run-time state that disappears at reboot | `/run/systemd` |
| `/proc`, `/sys`, `/dev` | not files on disk at all: the kernel's view of processes, hardware and devices | `/proc/1`, `/dev/null` |

The split that matters most is **static against variable**. `/etc` and `/usr` change only when someone changes the system. So they can be backed up once, and even attached ("mounted") read-only so nothing can change them by accident. `/var` grows by itself, so it is where a full disk usually starts.

The standard gives its reasons for this split, which is rare for a layout rule. Static files, unlike variable ones, can sit on read-only media and don't need backing up on the same schedule. Older Unix-like systems mixed both kinds under /usr and /etc. To get those advantages, the authors created the /var hierarchy and moved the variable files out of /usr into it, so that /usr can now be mounted read-only. Variable files left /etc more slowly, "as technology has permitted" ([FHS, The Filesystem](https://specifications.freedesktop.org/fhs/latest/filesystem.html)).

A second split runs across the first: **shareable** files can live on one host and be used by others, like /usr; **unshareable** ones belong to one host, like the lock files in /var/lock. Keeping the two kinds in different directories lets an administrator put each kind on the file system (the way one disk, or part of a disk, stores its files) that suits it ([FHS, The Filesystem](https://specifications.freedesktop.org/fhs/latest/filesystem.html)).

<details class="deeper"><summary>Going deeper: why /usr/bin exists at all</summary>

The split between /bin and /usr/bin began as a disk-size accident, when /bin outgrew its small disk in the third edition (v3); `shell-first-steps-commands` tells the story. In the earliest versions, /usr itself held the users' directories, on a large but slow disk, while the other files were on the small, fast fixed-head disk ([Ritchie, Unix Notes from 1972](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/notes.html)). Debian's merged /usr, in Part 1, is the latest turn of the same story.

</details>

### What a directory listing knows

`ls -l` (list, long format) prints one line per file. Every field in that line comes from the file's **inode**: the record the file system keeps about each file, like a library's index card for a book. It holds the file's type, permissions, owner, size and times, but not its name; the name lives in the directory. (Lab 3 of this series is all about inodes.)

Why keep the name apart from everything else? The lesson's own reading: the split is what lets one file have two names (lab 3), and it should make a rename cheap, since only the directory entry needs to change. The cost is an extra step, since finding a file's details means reading the directory entry first, then the inode. Not every file system pays it: the kernel's ext4 documentation notes that the File Allocation Table (FAT) format stores all of a file's information in the directory entry, and does not support hard links ([Linux kernel, ext4 Index Nodes](https://docs.kernel.org/filesystems/ext4/inodes.html)).

Names starting with a dot are **hidden**. `ls` leaves them out unless you add `-a` (all, including `.` and `..`) or `-A` (all except those two).

## Part 1 — The tree by purpose

### The idea

When `tally` misbehaves, you want to read its settings, then its log, then the state it keeps. If every program put its files wherever its author liked, each one would be a treasure hunt. The FHS makes it a habit: settings in `/etc`, logs in `/var/log`, state in `/var/lib`, hand-installed programs in `/usr/local`.

Each of those places has a stated job. /usr/local is for software the administrator installs by hand, and it "needs to be safe from being overwritten" when the system software is updated. The standard adds that software placed in / or /usr may be overwritten by system upgrades, which is why local software must stay out of them ([FHS, /usr/local](https://specifications.freedesktop.org/fhs/latest/usrLocal.html)). /var exists so that /usr can be mounted read-only: everything once kept in /usr that is written while the system runs must be in /var ([FHS, /var](https://specifications.freedesktop.org/fhs/latest/varHierarchy.html)).

The top of the tree is kept small on purpose. The root file system must hold enough to boot, restore, recover and repair the system. The standard's rationale adds that a small root is less prone to corruption in a crash, and that applications must never create special files or directories in the root directory ([FHS, The Root Filesystem](https://specifications.freedesktop.org/fhs/latest/rootFilesystem.html)). So the lab's own start-up script at the top would be out of place on a real server.

### See it

List the top of the tree on `srv1`. `ls` with a directory name lists the names inside it:

```bash on:srv1
ls /
```

```text
bin   dev  home  media  opt   pyite-init.sh  run   srv  tmp  var
boot  etc  lib   mnt    proc  root           sbin  sys  usr
```

Each name is a directory, most of them from the table in Concepts, except `pyite-init.sh`: the lab's own start-up script, not part of a normal server.

Some names are not what they seem. Ask `ls` about three of them. `-l` asks for the long format, and `-d` asks about each directory itself rather than the names inside it:

```bash on:srv1
ls -ld /bin /etc /tmp
```

```text
lrwxrwxrwx 1 root root    7 Nov  8 20:20 /bin -> usr/bin
drwxr-xr-x 1 root root 4096 Dec 15 16:12 /etc
drwxrwxrwt 7 root root  140 Dec 15 16:12 /tmp
```

Part 2 reads every column of these lines. For now, look at the first letter and the end of each line:

- `/bin` starts with `l`, a **link**: only a pointer, and `-> usr/bin` says where it points. Debian moved every program under `/usr` and left links behind so old paths still work (the "merged `/usr`"). Lab 3 explains links.
- `/etc` and `/tmp` start with `d`: real directories.

The merged /usr is a Debian policy decision, not a quirk of this lab: Debian 12 "bookworm" was set to support only this layout, and Debian 13, on srv1, inherits it ([Debian wiki, UsrMerge](https://wiki.debian.org/UsrMerge)). The lesson's own reading of the trade: one place for every program, with the old paths still working through links; the cost is that a script which assumes /bin is a real directory now sees a link.

Now look for `tally`'s pieces where the FHS says they should be, then run the program by its name:

```bash on:srv1
ls -l /usr/local/bin/tally /etc/tally /var/lib/tally
tally
```

```text
-rwxr-xr-x 1 root root 168 Dec 15 16:12 /usr/local/bin/tally

/etc/tally:
total 8
-rw-r--r-- 1 root root  45 Dec 15 16:12 tally.conf
-rw-r--r-- 1 root root 252 Dec 15 16:12 tally.log

/var/lib/tally:
total 4
-rw-r--r-- 1 root root 30 Dec 15 16:12 counts.db
tally 1.0: 3 visitors counted
```

`ls -l` printed the program file's line first, then the contents of each directory under its name (`total` is explained in Part 2). So the program is in `/usr/local/bin` and its saved counts in `/var/lib/tally`, as the FHS says. But `/etc/tally` holds two files: the settings, `tally.conf`, and the log, `tally.log`, which belongs under `/var/log`.

You could type `tally` without its path because `/usr/local/bin` is one of the directories the shell searches for commands (series lab `shell-environment-variables` shows how).

**Predict.** `tally.conf` says `log = /var/log/tally/tally.log`, but the log is in `/etc/tally`. What will `ls /var/log/tally` say right now?

```show
title: "The kernel walks a path one name at a time"
text: "Step through how /var/log/tally/tally.log is found: each directory is a list of names, and each name leads to the next."
simplifies: "Only the directories on this one path, plus etc to show a branch not taken; the kernel's name cache, the permission check at each step and mount points are left out."
scene:
  type: tree
  from: "shell-files-tree, ls /var/log/tally and ls -l /etc/tally on srv1 (Task 1)"
  nodes:
    - {id: top, label: "/"}
    - {id: etc, parent: top, label: "etc/ (settings)"}
    - {id: etctally, parent: etc, label: "tally/"}
    - {id: oldlog, parent: etctally, label: "tally.log (252 bytes)"}
    - {id: var, parent: top, label: "var/ (changing data)"}
    - {id: log, parent: var, label: "log/"}
    - {id: logtally, parent: log, label: "tally/", hidden: true}
    - {id: newlog, parent: logtally, label: "tally.log (252 bytes)", hidden: true}
simulate:
  - caption: "A path that starts with / starts at the root directory, whoever asks and wherever they are. The root lists var, so the kernel moves into it."
    mark: {top: {text: "1: look up var", tone: info}}
  - caption: "/var lists log. The kernel moves on and looks up the next name, tally."
    mark: {top: {text: "1: var", tone: muted}, var: {text: "2: look up log", tone: info}, log: {text: "3: look up tally", tone: info}}
  - caption: "Before Task 1, /var/log has no tally, so the walk stops here. ls /var/log/tally says No such file or directory. The log is still in /etc/tally."
    mark: {log: {text: "3: no tally", tone: bad}, oldlog: {text: "here instead", tone: warn}}
  - caption: "mkdir -p /var/log/tally makes the missing directory, and mv moves the log into it. mv changes only the name and place: still 252 bytes."
    add: [logtally, newlog]
    mark: {log: {text: "3: tally", tone: muted}, oldlog: {text: "moved away", tone: muted}, logtally: {text: "4: look up tally.log", tone: info}}
  - caption: "Now the walk reaches the last name, the file itself, next to every other program's log and away from the settings in /etc."
    mark: {newlog: {text: found, tone: ok}}
```

**Task 1.** Put `tally`'s log where the FHS says logs belong. Make the folder `/var/log/tally`, then move the log into it:

| Command | What it does |
|---|---|
| `ls /var/log/tally` | checks whether the folder exists yet (your Predict) |
| `mkdir -p /var/log/tally` | makes the directory (`mkdir`: make directory); `-p` also makes any missing parents, and doesn't complain if it already exists |
| `mv /etc/tally/tally.log /var/log/tally/` | moves the file; the trailing `/` says "into this directory", keeping the file's name |
| `ls -l /etc/tally /var/log/tally` | lists both folders, to check the result |

```bash on:srv1
ls /var/log/tally
mkdir -p /var/log/tally
mv /etc/tally/tally.log /var/log/tally/
ls -l /etc/tally /var/log/tally
```

### What happened

The first `ls /var/log/tally` said `No such file or directory`: the walk in the card stopped at the missing name `tally`. `mkdir -p` made the folder. `mv` changed only the file's name and place, not its content: `ls -l` shows the same size, 252 bytes, now under `/var/log/tally`.

So `/etc/tally` now holds only settings, which a backup can copy once, and the log can grow without touching `/etc`. It is also where `tally.conf` said it would be.

Think about what the misplaced log would have cost. The FHS names /var/log among the parts of /var that are not shareable between systems, while /etc holds one host's configuration ([FHS, /var](https://specifications.freedesktop.org/fhs/latest/varHierarchy.html)). A log in /etc grows inside the directory you most want to keep small, read-only and backed up on its own schedule. And anyone looking for the log in /var/log, as the settings file promised, finds nothing; your own first ls showed exactly that.

```quiz
question: "A program writes a new line into its file every minute. By the FHS, where should that file live?"
choices:
  - text: "Under /var, for example /var/log or /var/lib"
    correct: true
    why: "/var holds data that changes while the system runs."
  - text: "Under /etc, next to its settings"
    why: "/etc is for configuration a person changes; a growing file there makes /etc hard to back up and to keep read-only."
  - text: "Under /usr/bin, next to the program"
    why: "/usr holds programs and read-only files; it changes only when software is installed."
```

<details class="deeper"><summary>Going deeper: where the FHS and the merged /usr came from</summary>

**The Filesystem Hierarchy Standard (FHS).** The standard grew out of a real mess. Its own background section says the work began in August 1993, as an effort to restructure the file and directory layout of Linux. The first result, a Linux-only standard called FSSTND (the Filesystem Standard), came out on February 14, 1994, with revisions on October 9, 1994 and March 28, 1995. In early 1995 the goal widened to other Unix-like systems, with help from members of the Berkeley Software Distribution (BSD) community, and the name became the FHS ([FHS, Background](https://specifications.freedesktop.org/fhs/latest/backgroundOfTheFhs.html)).

**The merged /usr.** In February 2021, Debian's Technical Committee resolved that Debian 12 "bookworm" should support only the merged-usr layout, dropping support for the non-merged layout ([Debian wiki, UsrMerge](https://wiki.debian.org/UsrMerge)).

</details>

## Part 2 — Reading a line of ls -l

### The idea

"Who owns this file, when did it change, and how big is it?" are the first questions in almost every investigation. `ls -l` answers all three on one line, once you know which column is which.

Every one of those answers comes from a single request to the kernel, the stat system call, which returns the inode's fields.

### See it

```bash on:srv1
ls -l /srv/inbox
```

```text
total 20
-rw-r--r-- 1 alice alice 56 Dec 12 16:12 agenda.txt
-rw-r--r-- 1 alice alice 34 Dec  5 16:12 budget.csv
-rw-r--r-- 1 bob   bob   69 Dec  9 16:12 invoice-0412.pdf
-rw-r--r-- 1 alice alice 23 Dec  9 16:12 meeting notes (draft).txt
-rw-r--r-- 1 bob   bob   20 Dec  7 16:12 photo.jpg
```

Take the first line apart:

| Field | Value | Meaning |
|---|---|---|
| type | `-` | a regular file (`d` directory, `l` symbolic link, `c` and `b` character and block devices, `s` socket, `p` named pipe) |
| permissions | `rw-r--r--` | read and write for the owner, read only for the group and for everyone else (users-permissions-modes teaches them) |
| links | `1` | how many names this file has (lab 3) |
| owner, group | `alice alice` | the user and group the file belongs to |
| size | `56` | bytes |
| time | `Dec 12 16:12` | when the content last changed, its **modification time** |
| name | `agenda.txt` | the name in this directory |

`total 20` is the disk space the listed files use, in 1024-byte blocks. GNU `ls` (the version Debian uses) shows the time of day for a file changed in the last six months, and the year instead for an older one.

Every type in that list exists on `srv1`. Here are three unusual ones; `-d` again asks about `/proc/1` itself, not what's inside it:

```bash on:srv1
ls -ld /dev/null /run/systemd/journal/socket /proc/1
```

```text
crw-rw-rw- 1 root root 1, 3 Dec 15 16:12 /dev/null
srw-rw-rw- 1 root root    0 Dec 15 16:12 /run/systemd/journal/socket
dr-xr-xr-x 9 root root    0 Dec 15 16:12 /proc/1
```

- `/dev/null` (`c`) is a character device that throws away whatever is written to it. Instead of a size, `ls` shows its two device numbers, `1, 3`.
- `/run/systemd/journal/socket` (`s`) is a socket, where programs hand their log lines to the journal, systemd's log collector.
- `/proc/1` (`d`) is a directory the kernel makes up on the spot to describe process 1. Its size shows as 0.

`ls -l` shows a selection. `stat` prints the whole inode, including all the times `ls` chooses between. The inode stores the owner as a number, the user identifier (UID); `stat` and `ls` look up its name in `/etc/passwd`:

```bash on:srv1
stat /srv/inbox/agenda.txt
```

```text
  File: /srv/inbox/agenda.txt
  Size: 56        	Blocks: 8          IO Block: 4096   regular file
Device: 0,217	Inode: 3460092     Links: 1
Access: (0644/-rw-r--r--)  Uid: ( 1000/   alice)   Gid: ( 1000/   alice)
Access: 2026-12-12 16:12:27.765971136 +0000
Modify: 2026-12-12 16:12:27.765971136 +0000
Change: 2026-12-15 16:12:27.765014469 +0000
 Birth: 2026-12-15 16:12:27.762014469 +0000
```

Read it line by line:

| Line | Meaning |
|---|---|
| `Size`, `Blocks`, `IO Block` | 56 bytes of content; the disk space used, in blocks; the size of piece the file system prefers to read and write, in bytes |
| `Device`, `Inode`, `Links` | which file system it's on, the inode's number there, and how many names the file has (lab 3) |
| `Access: (0644/-rw-r--r--)` | the permissions, as a number (0644) and as the letters `ls` prints |
| `Uid`, `Gid` | the owner and group, as number and name |
| `Access:` (with a date) | the last time the content was read |
| `Modify:` | the last time the content changed: the time `ls -l` shows |
| `Change:` | the last time the inode changed: a new owner, new permissions, a rename's new link |
| `Birth:` | when the file was created |

Your dates will differ: the lab set these files' times relative to when it started. That is also why **Change** shows the lab's start: setting the file's owner and times at start-up changed the inode.

The four times exist because "when did this change?" has four honest answers, and an investigation needs to tell them apart. The rules come from inode(7):

- **Modify** moves when the content is written. On a directory, it also moves when a file inside is created or deleted. It does not move for a new owner, group, link count or mode (the permissions).
- **Change** moves on any write and whenever inode information is set: owner, group, link count, mode. So a permission change that leaves Modify alone still shows up here.
- **Access** moves on reads, but a file system can be mounted with options (noatime, relatime) that skip some of those updates. Treat it as a hint, not a log.
- **Birth** is set when the file is made and never changes, but the page notes most Linux file systems do not currently support it ([inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html)). srv1's does, which is why stat printed one.

```show
title: "Where ls -l gets its line"
text: "Step through one ls -l line and the file record (inode) behind it. ls asks the kernel for that record with a call of the stat family, then turns its numbers into text."
simplifies: "One file; stat's Access, Change and Birth times and the device numbers are left out of the table. ls also reads the directory first."
scene:
  - {type: terminal, host: "root@srv1: /", prompt: "#", from: "shell-files-tree, ls -l and stat /srv/inbox/agenda.txt on srv1"}
  - type: table
tables:
  "agenda.txt":
    columns: [field, the record holds, ls -l prints]
    rows:
      - [type and permissions, "", ""]
      - [owner, "", ""]
      - [size, "", ""]
      - [modified, "", ""]
simulate:
  - caption: "The line you read: type and permissions, links, owner, group, size, time, name."
    run:
      cmd: ls -l /srv/inbox/agenda.txt
      out: "-rw-r--r-- 1 alice alice 56 Dec 12 16:12 /srv/inbox/agenda.txt"
      hl: {"-rw-r--r--": info}
  - caption: "stat prints the record itself. It holds the permissions as a number, 0644; ls prints them as -rw-r--r--, after the - for a regular file."
    run:
      cmd: stat /srv/inbox/agenda.txt
      out: |2
          File: /srv/inbox/agenda.txt
          Size: 56        	Blocks: 8          IO Block: 4096   regular file
        Access: (0644/-rw-r--r--)  Uid: ( 1000/   alice)   Gid: ( 1000/   alice)
      hl: {"0644": info, "regular file": info}
    tables: {"agenda.txt": {set: [[type and permissions, "regular file, 0644", "-rw-r--r--"]]}}
    mark: {"agenda.txt": {type and permissions: info}}
  - caption: "The owner is stored as a number, the user ID (UID) 1000. ls looks the number up in /etc/passwd and prints the name, alice."
    tables: {"agenda.txt": {set: [[owner, "user ID 1000", alice]]}}
    mark: {"agenda.txt": {type and permissions: null, owner: info}}
  - caption: "The size is the length in bytes, 56, printed as it is."
    tables: {"agenda.txt": {set: [[size, "56 bytes", "56"]]}}
    mark: {"agenda.txt": {owner: null, size: info}}
  - caption: "The record keeps several times. ls -l shows Modify, the last change to the content, shortened to Dec 12 16:12 because it is less than six months old."
    run:
      cmd: ""
      out: "Modify: 2026-12-12 16:12:27.765971136 +0000"
      hl: {"2026-12-12 16:12:27": ok}
    tables: {"agenda.txt": {set: [[modified, "2026-12-12 16:12:27", "Dec 12 16:12"]]}}
    mark: {"agenda.txt": {size: null, modified: ok}}
```

**Predict.** `ls -lt` sorts newest first. Is the file at the top of `ls -lt /srv/inbox` really the newest file in that folder?

**Task 2.** Find the most recently changed file in `/srv/inbox`, hidden files included, and write the name of its owner into `/root/answers/newest-owner`.

- `ls -lt` is the long list sorted by modification time (`-t`), newest first.
- `ls -lat` adds `-a`, so hidden names are listed too. Short options can be written together: `-lat` is `-l -a -t`.
- `echo OWNER > FILE` writes a word into a file. Replace `OWNER` with the user name you found.

```bash on:srv1
ls -lt /srv/inbox
ls -lat /srv/inbox
```

Type your answer line yourself, your answer in place of `OWNER`: `echo OWNER > /root/answers/newest-owner`

### What happened

Without `-a`, `ls -lt` put `agenda.txt` at the top. With `-a`, a hidden file, `.reply-to`, turns out newer still:

```text
-rw-r--r-- 1 bob   bob     31 Dec 14 16:12 .reply-to
-rw-r--r-- 1 alice alice   56 Dec 12 16:12 agenda.txt
```

`-a` also printed `.` and `..`, the inbox directory itself and its parent, and they may sort above `.reply-to`. They are directories, not files in the inbox, so skip them when you look for the newest file; `-A` would leave them out. The owner of `.reply-to` is your answer.

Hiding is only a naming habit: `ls` skips names that start with a dot, and so does the shell's `*` (lab 2). Nothing protects the file. Settings files in home directories (`~/.bashrc`, `~/.ssh`) are hidden this way to keep listings short. That is also why someone who wants a file overlooked gives it a dot.

```quiz
question: "stat shows Modify: Dec 12 but Change: Dec 15. What happened on Dec 15?"
choices:
  - text: "Something about the inode changed, such as the owner or permissions, but not the content"
    correct: true
    why: "Change is the inode's change time; Modify only moves when the content is written."
  - text: "Someone read the file"
    why: "A read updates Access, not Change."
  - text: "The content was rewritten"
    why: "That would have moved Modify too."
```

```quiz
question: "ls -l shows crw-rw-rw- for /dev/null. What does the c tell you?"
choices:
  - text: "It is a character device, not a regular file"
    correct: true
    why: "The first character is the file type; c is a character device."
  - text: "It is compressed"
    why: "ls never shows compression; the first character is the type."
  - text: "It can be changed by anyone"
    why: "The permission bits say that (rw-rw-rw-); c is the type."
```

<details class="deeper"><summary>Going deeper: the "i" in inode, stat, and hidden names</summary>

**The "i" in inode.** Dennis Ritchie, asked in 2002 what the "i" in inode stands for, said he didn't know either, and that "index" was his best guess. The early file system stored the access information of files as a flat array on the disk, with all the directory information living apart from it. The i-number was an index into that array, and the i-node the element it selected ([Ritchie, 2002](https://lkml.indiana.edu/hypermail/linux/kernel/0207.2/1182.html)).

**stat.** Doug McIlroy of Bell Labs notes that stat is one of very few original system calls to have changed at all, because through it user programs glimpse the system's own tables. In the fourth edition (v4), group permissions appeared and file sizes grew from 16 to 24 bits; McIlroy calls the size change tough, since it meant rebuilding every existing file system ([McIlroy, A Research UNIX Reader](https://www.cs.dartmouth.edu/~doug/reader.pdf)).

**Hidden names.** The habit of hiding names that start with a dot is old. The Portable Operating System Interface (POSIX) rationale for the shell says that file names beginning with a period "historically have been specially protected from view on UNIX systems". A proposal to let a bracket pattern match that leading dot was considered and left as an optional extension that portable scripts can't rely on ([POSIX.1-2024 Rationale, C.2.14.3](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html)). The rationale does not present hiding as security, and it is not: a dot changes what ls shows, not who may read the file.

</details>

## Part 3 — What a file really is

### The idea

Linux doesn't care what a file is called. `.pdf` and `.jpg` are habits for people and desktop programs; the kernel opens a file the same way whatever its name. An attacker who names a script `invoice.pdf` is counting on a person trusting the name. The `file` command doesn't: it looks inside.

The kernel works the same way when it runs a program. The execve system call, which starts every program, accepts only a binary executable or a script whose first line has the form #! followed by an interpreter's path ([execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html)). The page describes the script case by its first line and mentions no test of the file name. So if the impostor in this lab had execute permission, running it would start the shell it names on its first line, whatever its name ends in.

### How file decides

`file` runs three kinds of test in order and reports the first that succeeds (file(1)). The middle one uses **magic numbers**: fixed bytes that each kind of file starts with, like a stamp on its first page.

1. **File system tests:** is it a directory, a link, a device, an empty file?
2. **Magic tests:** do the first bytes match a known pattern from its database, magic(5)? A Joint Photographic Experts Group (JPEG) photo starts with the bytes `FF D8 FF`, a Portable Document Format (PDF) file with the text `%PDF-`, a script with `#!`.
3. **Language tests:** is it text, and in which character set?

The order is deliberate, and the manual says why: the language tests are less reliable than the other two groups, so they run last. The magic database itself is a design choice with a trade-off. The System V version of file introduced an external list of magic types, which slowed the program down slightly but made it a lot more flexible; the lesson's own reading is that a new format then needs only a new list entry ([file(1)](https://man7.org/linux/man-pages/man1/file.1.html)).

**Predict.** One file in `/srv/inbox` is not what its name says. Which would you guess, and what do you think it really is?

```show
title: "file reads the first bytes, not the name"
text: "Step through the first bytes of a real photo, and what file makes of them and of a plain text file."
simplifies: "Two lines of file's output for the whole inbox are shown, the photo's cut short; the other files are left for Task 3. od prints only the first 16 bytes."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "shell-files-tree on srv1, file 5.46 and GNU od (run Dec 21)"}
simulate:
  - caption: "od -tx1 prints bytes as hexadecimal numbers. photo.jpg starts with FF D8 FF, the magic number of a JPEG photo; bytes 7 to 10 spell JFIF."
    run:
      cmd: head -c 16 /srv/inbox/photo.jpg | od -An -tx1
      out: " ff d8 ff e0 00 10 4a 46 49 46 00 01 01 00 00 01"
      hl: {"ff d8 ff": ok, "4a 46 49 46": info}
  - caption: "file finds those bytes in its magic database, magic(5), and says what the content is. The .jpg in the name played no part."
    run:
      cmd: file /srv/inbox/* /srv/inbox/.reply-to
      out: |
        /srv/inbox/agenda.txt:                ASCII text
        /srv/inbox/photo.jpg:                 JPEG image data, JFIF standard 1.01, aspect ratio, …
      hl: {"JPEG image data": ok, "ASCII text": info}
  - caption: "agenda.txt matches no magic pattern. The last kind of test, the language test, finds only plain characters: ASCII text."
  - caption: "One name in the inbox doesn't match its first bytes. Task 3 runs this same command and shows every verdict."
```

**Task 3.** Ask `file` about every file in `/srv/inbox`, hidden one included, and write the name of the impostor into `/root/answers/impostor`. In the command, `/srv/inbox/*` means "every name in `/srv/inbox`": the shell replaces the `*` with the names before `file` starts (lab 2 shows how). It skips hidden names, so `.reply-to` is named separately. Replace `NAME` with the impostor's name:

```bash on:srv1
file /srv/inbox/* /srv/inbox/.reply-to
```

Type your answer line yourself, your answer in place of `NAME`: `echo NAME > /root/answers/impostor`

### What happened

```text
/srv/inbox/invoice-0412.pdf:          POSIX shell script, ASCII text executable
/srv/inbox/photo.jpg:                 JPEG image data, JFIF standard 1.01, aspect ratio, density 1x1, segment length 16
```

`file` prints one line per file: the name, a colon, then what the content is. Two of the lines matter:

- `photo.jpg` is what it says: its first bytes are a JPEG's. (JFIF, the JPEG File Interchange Format, is the usual way a JPEG photo is stored; the rest of the line describes the picture.)
- `invoice-0412.pdf` starts with `#!/bin/sh`, so it is a shell script: a list of commands for the shell. `POSIX shell script` means a script for `sh`, the standard Portable Operating System Interface (POSIX) shell. `ASCII text` means plain text (ASCII, the American Standard Code for Information Interchange, is the basic set of letters, digits and symbols).

`cat` the impostor, which is safe because `cat` only prints, and you will see it downloads something and runs it. Notice `*` left out `.reply-to`; that is why the command named it separately. `file` only guesses from patterns, so a file built to fool it can, but a mismatch between name and content is a strong reason to look closer.

Notice which test gave each verdict. The photo was caught by a magic test, the bytes `FF D8 FF` at its start. The impostor was caught by its #! line, which is also exactly what the kernel would act on if the file were run. A desktop program that trusts the .pdf ending and a kernel that trusts the first bytes see two different files, and that gap is the whole trick.

```quiz
question: "A file is called notes.txt, and file says ELF 64-bit LSB pie executable. What is it?"
choices:
  - text: "A compiled program, whatever its name"
    correct: true
    why: "file read the ELF (Executable and Linkable Format, Linux's format for programs) magic bytes at the start of the file; the name doesn't change the content."
  - text: "A text file, because it ends in .txt"
    why: "Linux ignores the extension; file looks at the content."
  - text: "file is wrong, because .txt files are always text"
    why: "Nothing enforces names on Linux; this is how an impostor hides."
```

<details class="deeper"><summary>Going deeper: where the file command came from</summary>

**file.** The file command is nearly as old as Unix. Its manual page says there has been a file command in every Unix since at least Research Version 4, whose man page is dated November 1973. The version that page documents, the one srv1 runs, was written by Ian Darwin, based on the System V version but without looking at anybody else's source code, and Christos Zoulas has done the primary development and maintenance since 1990 ([file(1)](https://man7.org/linux/man-pages/man1/file.1.html)).

</details>

## Summary

- Linux has one tree of directories that starts at /, and every disk is attached somewhere inside it. A program asks for a path and never needs to know which disk holds the file.
- The FHS gives each kind of file a place: settings in /etc, changing data in /var, programs in /usr, and hand-installed programs in /usr/local.
- You moved tally's log from /etc to /var/log, where its settings file and the standard both say it belongs.
- A line of ls -l shows the type, permissions, link count, owner, group, size, modification time and name. All but the name come from the inode.
- stat shows more times than ls -l. Modify moves when the content changes; Change also moves when only the owner or permissions do.
- A name that starts with a dot is only left out of listings. You added -a to find a newer file that ls -lt had not shown.
- The kernel ignores what a file's name ends in. You used file, which looks at the content, to find a shell script with a document's name.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Absolute path | A path that starts with / and means the same file wherever you are | One tree, many disks |
| Relative path | A path that starts from your current directory | One tree, many disks |
| Filesystem Hierarchy Standard (FHS) | The agreement on where files belong in the tree | Where things go: the Filesystem Hierarchy Standard |
| Static and variable files | Files that change only when someone changes the system, and files that change as it runs | Where things go: the Filesystem Hierarchy Standard |
| Shareable and unshareable files | Files other hosts could use, and files that belong to one host | Where things go: the Filesystem Hierarchy Standard |
| Inode | The record the file system keeps about each file: type, permissions, owner, size and times, but not the name | What a directory listing knows |
| Hidden file | A file whose name starts with a dot, which ls leaves out by default | What a directory listing knows |
| Merged /usr | A layout with every program under /usr and links at the old paths | Part 1 |
| Modification time | When a file's content last changed; the time ls -l shows | Part 2 |
| Change time | When the inode last changed, for example with a new owner | Part 2 |
| Magic number | Fixed bytes that a kind of file starts with | Part 3 |

## Verify

```console
labctl check shell-files-tree
```

The **Checks** panel runs the same checks.

## Security lens

- An attacker who gets in leaves files where nobody looks: hidden names (`.cache2`), `/tmp`, `/var/tmp` and `/dev/shm`, which anyone may write to.
- A name proves nothing: a script called `invoice.pdf` is still a script. `file` and `head -c 64 FILE | od -c` (the first 64 bytes, shown as characters) show what it really is.
- Notice it: `ls -la` in the places anyone may write, and `find / -newer FILE` (lab 4) for what changed after a known time.
- Read the right time. A change of owner or permissions leaves the modification time alone and moves only the change time, so a file whose ls -l date looks old can still have been tampered with last night; stat's Change line shows it ([inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html)). Access times may be skipped by mount options, so their absence proves nothing.
- Stop it: keep settings in `/etc` owned by root and not writable by others (users-permissions-modes), and never run a file you can't explain.

## Further consideration

1. `/var` is where a full disk usually starts. What would you expect to break first on a server whose `/var` filled up, and why might it be put on its own disk?
2. Hidden files and `file`'s guesses are conventions, not protection. What would you use to tell that a file in `/etc` was changed by someone it shouldn't have been?

## Reference

- [Filesystem Hierarchy Standard 3.0](https://specifications.freedesktop.org/fhs/latest/) (now published by the FreeDesktop project; its copyright notice also lists the Linux Foundation, 2015-2025): `/etc`, `/var`, `/usr`, `/usr/local`, `/srv`, `/run` and the static/variable split (Concepts, Part 1)
- Filesystem Hierarchy Standard, as published at freedesktop.org: [Background of the FHS](https://specifications.freedesktop.org/fhs/latest/backgroundOfTheFhs.html) (the August 1993 start, FSSTND's dates, the 1995 widening and renaming), [Purpose](https://specifications.freedesktop.org/fhs/latest/introduction.html) (predictable locations, local placement left to the administrator), [The Filesystem](https://specifications.freedesktop.org/fhs/latest/filesystem.html) (the rationale for the shareable and static splits and for creating /var), [The Root Filesystem](https://specifications.freedesktop.org/fhs/latest/rootFilesystem.html) (a small root, no new top-level directories), [/usr/local](https://specifications.freedesktop.org/fhs/latest/usrLocal.html) (safe from system updates) and [/var](https://specifications.freedesktop.org/fhs/latest/varHierarchy.html) (so /usr can be read-only; /var/log not shareable) (Concepts, Part 1, Part 1 Going deeper)
- [hier(7)](https://man7.org/linux/man-pages/man7/hier.7.html): the Linux description of the tree (Part 1)
- [path_resolution(7)](https://man7.org/linux/man-pages/man7/path_resolution.7.html): how the kernel walks a path one name at a time (Part 1 card); also the search permission on each directory, "/.." being "/", the limit of 40 symbolic links with `ELOOP`, and ENAMETOOLONG (Concepts fold)
- [Debian wiki: UsrMerge](https://wiki.debian.org/UsrMerge): defines the merged-usr layout, in which `/bin` is a link to `/usr/bin` (Part 1); also the Technical Committee's February 2021 resolution for Debian 12 "bookworm" (Part 1 Going deeper)
- M. Douglas McIlroy, [A Research UNIX Reader: Annotated Excerpts from the Programmer's Manual, 1971-1986](https://www.cs.dartmouth.edu/~doug/reader.pdf), Bell Labs: the history of stat (Part 2 Going deeper)
- Dennis Ritchie, [The Evolution of the Unix Time-sharing System](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html), 1979: the 1969 blackboard design of the file system by Thompson, Canaday and Ritchie, and Thompson's implementation on the PDP-7 (Introduction)
- Dennis Ritchie, [Unix Notes from 1972](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/notes.html): /usr holding the users' directories on a large, slow disk (Concepts)
- Dennis Ritchie, [reply on what the "i" in inode stands for](https://lkml.indiana.edu/hypermail/linux/kernel/0207.2/1182.html), forwarded by Rob Landley to the linux-kernel list, July 20, 2002: the flat array of inodes kept apart from the directories (Part 2 Going deeper)
- [Linux kernel documentation, ext4 Index Nodes](https://docs.kernel.org/filesystems/ext4/inodes.html): metadata in the inode, not the directory entry, and FAT's different design without hard links (Concepts)
- [POSIX.1-2024 Rationale, Shell and Utilities, C.2.14.3](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html): names beginning with a period historically protected from view (Part 2 Going deeper)
- [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): a program must be a binary executable or a script starting with #! (Part 3)
- [GNU Coreutils manual, `ls` invocation](https://www.gnu.org/software/coreutils/manual/html_node/ls-invocation.html): `-l`, `-a`, `-A`, `-t`, `-d` and the six-month time format (Part 2)
- [GNU Coreutils manual, `stat` invocation](https://www.gnu.org/software/coreutils/manual/html_node/stat-invocation.html) and [inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html): the file type, mode, owner, size and the access, modification, change and birth times (Part 2); inode(7) also for which operations move each time, the mount options that skip access-time updates, and birth time's limited support (Part 2, Security lens)
- [stat(2)](https://man7.org/linux/man-pages/man2/stat.2.html) and [statx(2)](https://man7.org/linux/man-pages/man2/statx.2.html): the system calls that return an inode's fields, needing search permission on the directories only (Part 2 card)
- [file(1)](https://man7.org/linux/man-pages/man1/file.1.html) and [magic(5)](https://man7.org/linux/man-pages/man5/magic.5.html): the file system, magic and language tests (Part 3); file(1) also for why the language tests run last, the System V external magic list, and the command's history from Research Version 4 (November 1973) through Ian Darwin and Christos Zoulas
- [null(4)](https://man7.org/linux/man-pages/man4/null.4.html): `/dev/null`, character device 1, 3 (Part 2)
