# Disk space

## Introduction

**Where we are.** Lab 1 of this series, `logs-performance-cpu-memory`, checked the processor and memory of `srv1` with the method from `logs-primer`. This lab takes the next resource on the list: space on the disk, which Brendan Gregg's checklist calls storage capacity ([his Linux performance checklist](https://www.brendangregg.com/USEmethod/use-linux.html)).

**The problem.** On a full file system, a program's writes fail with the error that errno(3) spells out as "No space left on device". Finding the cause means asking two questions that usually have the same answer and sometimes don't: how much space does the file system say is in use, and how much do the files you can find add up to? The tools for the two questions are `df` and `du`, and a third one, `lsof`, lists the files that programs hold open.

**Where lsof came from.** Vic Abell of Purdue University published it in 1991. He described it as a complete redesign of two older tools of this kind, ofiles and fstat, which he had ported earlier ([Wikipedia, lsof](https://en.wikipedia.org/wiki/Lsof)).

**Where this lab fits.** This is lab 2 of the `logs-performance` series of three, on the same server as lab 1. The last lab, `logs-performance-io`, asks a different question about the same disk: not how full it is, but how busy.

## Before you start

- `logs-performance-cpu-memory`: the previous lab of this series, on the same server; how to look up a service's process ID.
- `shell-files-links`: names, inodes and hard links.

## Scenario

The processor and memory on `srv1` are back to normal. Now the monitoring warns that `/var/log/shop`, the web shop's own log file system, is 93 % full. Yesterday someone "made room" by deleting the shop's current log, and it is still full.

In this lab you find out what is really using the space. You get it back without stopping the shop. And you leave the shop writing to a log you can see.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd 257) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd 257) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

`shopd`, the shop's order service, is a small script in `/usr/local/bin`; `cat` shows what it does.

### What's real here

`/var/log/shop` is 40 megabytes (MB). On a real server it would be a partition: a slice of a disk with its own file system. `srv1` is a container on a shared virtual machine (VM), and a container can't make a disk partition. So the lab mounted a **tmpfs** there instead: a file system kept in memory (tmpfs(5)).

For this lab that makes no difference. `df`, `du` and `lsof` treat a tmpfs exactly like a disk, and names, inodes and open files work the same way. Two things differ from a disk. Its contents vanish when it is unmounted. And its inode limit comes from the VM's memory: by default, half the number of the VM's memory pages (the fixed-size pieces the kernel divides memory into), which is why `df -i` shows about 3 million (tmpfs(5)).

**Why the size limit matters more in memory.** A file system in memory uses memory only for the files in it. With no limit, those files could push out everything else. The kernel's documentation warns that a machine whose memory file systems are set too large will lock up, because the out-of-memory killer can't free what they hold; by default each one may take half of the memory ([kernel documentation, tmpfs](https://docs.kernel.org/filesystems/tmpfs.html)). A full 40 MB here is a nuisance. That is the limit doing its job.

## Concepts for this lab

### Names, inodes and open files

**The plain idea.** Deleting a file's name doesn't delete the file while a program is still using it.

Here is how that works. A file's data lives in an **inode** and the blocks the inode owns. A name in a directory is only a link to the inode. The inode counts its names; that is the link count, `ls -l`'s second column.

A running program reaches the inode through an open **file descriptor**. That is a small number the kernel gives the program for each file it has open, such as 1 for its standard output. `rm` removes a name, nothing more. The kernel frees the inode and its blocks only when the last name is gone *and* the last descriptor is closed (unlink(2)).

**Why it was built this way.** It lets a program keep working on a file that somebody replaces. During an upgrade, a new version of a file gets the old name, while running programs go on reading the old one without a jolt, and the last one to finish cleans up.

The same rule gives programs private scratch files: open a file, remove its name at once, and nobody else can find it, while the kernel is sure to clean it up even after a crash. (These uses are the lesson's own examples. The manual page states the rule, not the reason.) The cost is what this lab is about: space that is in use and has no name.

Think of a library book. The catalog card is the name; a reader holding the book is an open descriptor. Throwing away the card doesn't put the book back on the shelf while someone is still reading it. Where it stops being true: the file can keep growing in the reader's hands.

### Two ways to count space

The two tools ask different questions, so they can give different answers:

| Tool | Asks | Counts |
|---|---|---|
| `df` | the file system, through statfs(2) | every block in use, whoever owns it |
| `du` | the directory tree, name by name | the blocks of each file it can reach by a name |

Most days they agree. A file with no name but an open descriptor is counted by `df` and invisible to `du`.

**An old rule still at work.** The two questions have been separate for a very long time. The manual of Unix's Seventh Edition already describes the tool as adding up the blocks in files and folders, and says that a file with two names is counted only once ([Seventh Edition du(1)](https://minnie.tuhs.org/cgi-bin/utree.pl?file=V7/usr/man/man1/du.1)). That is right for the question "what is in this folder?". It is also why the tool can be blind. It works from names, so something without a name isn't small to it; it isn't there.

**A second reason they can differ.** On a disk with ext4, a common Linux file system, part of the space is held back for root, 5 % unless someone chose otherwise. The manual gives two reasons: to avoid scattering files in small pieces, and to let system daemons such as the log service carry on when ordinary users have filled the rest ([mke2fs(8)](https://man7.org/linux/man-pages/man8/mke2fs.8.html)). So users can see "no space left" while root can still write.

`du` also has two meanings of "size". By default it counts the blocks a file really uses. `du --apparent-size` counts the byte count `ls -l` shows instead. They differ for a **sparse file**: one with holes, ranges that were never written and take no blocks (du(1)).

### Inodes can run out too

A file system also has a limited number of inodes, one per file. `df -i` shows them. A disk can be "full" with plenty of blocks left, because a program made millions of tiny files.

**Why not simply have more of them?** Because each one takes room whether it is used or not. On an ext4 disk the number is decided once, when the file system is created, as one inode for every so many bytes of space. The manual warns that this ratio can't be changed later ([mke2fs(8)](https://man7.org/linux/man-pages/man8/mke2fs.8.html)). Someone has to guess the average file size in advance. For most servers the guess is generous. A mail server or a cache full of tiny files can prove it wrong, and the only cures are to delete files or to build a new file system.

## Part 1 — What fills the file system

### The idea

"The disk is full" has two questions behind it: how full, and with what. `df` answers the first in one line. `du` answers the second, and sorting its output puts the biggest items at the bottom.

**Why start from the total.** It is tempting to go straight to the folder you suspect and delete something. Then you never learn how much you were looking for. Take the total first, find what you can by name, and compare. If the two agree, the big items are your answer. If they don't, no amount of deleting by name will help. This server is about to show you that.

Look:

```bash on:srv1
df -h /var/log/shop
df -i /var/log/shop
du -sh /var/log/shop
du -ah /var/log/shop | sort -h | tail -4
ls -lh /var/log/shop
```

| Piece | What it does |
|---|---|
| `df -h /var/log/shop` | size, used and free space of the file system holding that path, in human units (K, M, G) (df(1)) |
| `df -i` | the same for inodes instead of blocks |
| `du -sh` | one total (`-s`, summary) for the whole directory, in human units (du(1)) |
| `du -ah` | every file and directory (`-a`, all), each with its size |
| `sort -h` | sort by those human sizes, smallest first |
| `tail -4` | keep the last 4 lines: the biggest |
| `ls -lh` | list the directory, long format, human sizes |

```text
Filesystem      Size  Used Avail Use% Mounted on
shoplogs         40M   38M  3.0M  93% /var/log/shop
Filesystem      Inodes IUsed   IFree IUse% Mounted on
shoplogs       3069497    10 3069487    1% /var/log/shop
18M	/var/log/shop
1.1M	/var/log/shop/shop.log.5.gz
12M	/var/log/shop/debug
12M	/var/log/shop/debug/shopd-core.dump
18M	/var/log/shop
total 5.1M
drwxr-xr-x 2 root root   60 Dec 15 17:19 debug
-rw-r--r-- 1 root root 1.1M Dec 14 17:19 shop.log.1.gz
-rw-r--r-- 1 root root 1.1M Dec 13 17:19 shop.log.2.gz
-rw-r--r-- 1 root root 1.1M Dec 12 17:19 shop.log.3.gz
-rw-r--r-- 1 root root 1.1M Dec 11 17:19 shop.log.4.gz
-rw-r--r-- 1 root root 1.1M Dec 10 17:19 shop.log.5.gz
```

Your dates differ. Read it in order:

- **`df -h`.** `shoplogs` (the tmpfs's name) is 40 MB, 38 MB used, 93 %.
- **`df -i`.** 10 inodes used of 3 million: inodes are fine.
- **`du -sh`.** Only 18 MB can be found by name. Keep that number in mind next to `df`'s 38 MB.
- **`du -ah | sort -h | tail -4`.** The biggest single thing is a 12 MB memory dump: a copy of `shopd`'s memory someone saved while chasing a bug a month ago.
- **`ls -lh`.** Five archived logs of 1.1 MB, one per day. They are the shop's history: keep them.

**Predict.** After you delete the dump, what will `df` say, and what will `du`?

**Task 1.** Delete the forgotten dump and its directory, keep the archives, and compare the two tools again. `rm -r` removes a directory and everything in it:

```bash on:srv1
rm -r /var/log/shop/debug
df -h /var/log/shop
du -sh /var/log/shop
```

### What happened

```text
Filesystem      Size  Used Avail Use% Mounted on
shoplogs         40M   26M   15M  63% /var/log/shop
5.1M	/var/log/shop
```

`df` dropped by 12 MB, as expected: no program had the dump open, so removing its name freed its blocks. But `df` still says 26 MB are used, and `du` finds only 5.1 MB in names. About 20 MB are somewhere `du` can't see.

Deleting the dump was right. On a file system with nothing open, it would have been the whole story. Part 2 finds the rest.

```show
title: "df and du count different things"
text: "Step through Part 1's checks of /var/log/shop on srv1: what df counts, what du finds, and the gap between them."
simplifies: "From this lab's run; df's Size and Avail columns and the inode check (1% used) are left out."
scene: {type: table, from: "logs-performance-disk-space Part 1 on srv1: df -h, du -sh, du -ah, ls -lh (this lab's run)"}
tables:
  "/var/log/shop (40M file system)":
    columns: [tool, how it counts, total]
    rows:
      - [df -h, "blocks in use, named or not", 38M (93%)]
      - [du -sh, files it finds by name, "…"]
      - [the gap, "df minus du", "…"]
  "what du found":
    columns: [file, size]
    rows: []
simulate:
  - caption: "df asks the file system how many blocks are in use: 38M of 40M, 93%. It doesn't care whether a file still has a name."
    mark: {"/var/log/shop (40M file system)": {df -h: bad}}
  - caption: "du walks the folders and adds up each file it finds by name: five compressed logs of 1.1M and a 12M memory dump in debug/."
    tables:
      "what du found": {set: [["shop.log.1.gz … .5.gz", "5 × 1.1M"], [debug/shopd-core.dump, 12M]]}
      "/var/log/shop (40M file system)": {set: [[du -sh, files it finds by name, 18M]]}
    mark: {"/var/log/shop (40M file system)": {df -h: null, du -sh: info}}
  - caption: "df's 38M against du's 18M: 20M that no name leads to. Something holds blocks that the folders don't show; Part 2 finds what."
    tables: {"/var/log/shop (40M file system)": {set: [[the gap, "df minus du", 20M]]}}
    mark: {"/var/log/shop (40M file system)": {the gap: warn}}
  - caption: "Removing debug/ frees its 12M: df drops to 26M (63%), du to 5.1M. The gap, 26M − 5.1M = 20.9M, is still there."
    tables:
      "/var/log/shop (40M file system)": {set: [[df -h, "blocks in use, named or not", 26M (63%)], [du -sh, files it finds by name, 5.1M]]}
      "what du found": {del: [debug/shopd-core.dump]}
    mark: {"/var/log/shop (40M file system)": {df -h: info, du -sh: info, the gap: warn}}
```

```quiz
question: "df says 26 MB used, du says 5.1 MB. What does the gap tell you?"
choices:
  - text: "About 20 MB belong to files that have no name in the tree but are still in use, for example a deleted file a program keeps open"
    correct: true
    why: "df counts every block in use; du only finds blocks it can reach through a name."
  - text: "du is wrong and should be run with --apparent-size"
    why: "Apparent size counts bytes instead of blocks; it still only sees files with a name."
  - text: "The file system has run out of inodes"
    why: "df -i shows 1 % of inodes used; running out of inodes doesn't hide blocks from du."
```

## Part 2 — The deleted file that is still open

### The idea

Somebody deleted `shop.log` to free space. It freed nothing. `shopd` still has the file open and keeps writing to it, so the inode and its 20 MB stay, now with no name. Every administrator meets this once.

**Why the space didn't come back.** The person who deleted the log did what works on a quiet machine. The command succeeded, the file vanished from the listing, and nothing said that somebody still held it. The kernel does exactly what its manual says: the file "will remain in existence until the last file descriptor referring to it is closed" ([unlink(2)](https://man7.org/linux/man-pages/man2/unlink.2.html)). It also made things worse. Before, the log could be read and emptied by name. Now neither works.

The tool that finds it is `lsof`, which lists open files (lsof(8)). Its option `+L1` picks open files with a link count below 1: files with no name left.

**One tool, many questions.** The name is short for "list open files". On Unix, network connections and devices are reached through descriptors too, so one tool can answer "who has this log?", "who is using this disk?" and "who is listening on this port?".

### How you get the space back without a restart

You can't open the file by its name; it has none. But the kernel offers another way in. Under `/proc/PID/fd`, where PID is the process identifier, it shows each open descriptor of a process as a link to its file, deleted or not (proc_pid_fd(5)).

Writing an empty string through that link truncates the inode itself to zero bytes. The blocks are freed. The process keeps its descriptor and doesn't notice.

**What you give up.** Everything in the file. Emptying it is not a way to rescue the log; it is a way to rescue the file system. If anyone may need those lines, copy them out through the same link first, to a disk with room. And be sure of the number: the same command aimed at another descriptor of the process, or at a database's file, destroys live data without a question.

Find it. The second line stores `shopd`'s process ID in a shell variable, `P`, for the next commands:

```bash on:srv1
lsof -nP -a +L1 /var/log/shop
P=$(systemctl show -p MainPID --value shopd)
ls -l /proc/$P/fd
```

| Piece | What it does |
|---|---|
| `lsof +L1` | list open files whose link count is below 1 (lsof(8)) |
| `/var/log/shop` | only files on this file system |
| `-a` | AND the two conditions; without it, `lsof` lists files matching either |
| `-nP` | don't turn addresses into host names (`-n`) or port numbers into names (`-P`); it saves time |
| `systemctl show -p MainPID --value shopd` | print just the PID of `shopd`'s main process |
| `ls -l /proc/$P/fd` | list that process's open descriptors and where each points |

```text
COMMAND  PID USER FD   TYPE DEVICE SIZE/OFF NLINK NODE NAME
shopd    193 root 1w   REG  0,216 20979550     0   10 /var/log/shop/shop.log (deleted)
sleep   1881 root 1w   REG  0,216 20979550     0   10 /var/log/shop/shop.log (deleted)
total 0
lr-x------ 1 root root 64 Dec 15 17:19 0 -> /dev/null
l-wx------ 1 root root 64 Dec 15 17:19 1 -> /var/log/shop/shop.log (deleted)
lrwx------ 1 root root 64 Dec 15 17:19 2 -> socket:[126104143]
lr-x------ 1 root root 64 Dec 15 17:24 255 -> /usr/local/bin/shopd
```

**The `lsof` columns**, for the `shopd` line:

| Column | Value | Means |
|---|---|---|
| `FD` | `1w` | descriptor 1 (standard output), open for writing |
| `TYPE` | `REG` | a regular file |
| `SIZE/OFF` | `20979550` | its size in bytes: 20 MB |
| `NLINK` | `0` | no names left |
| `NODE` | `10` | inode number 10 |
| `NAME` | `… (deleted)` | the name it had, marked as deleted |

A `sleep` holds the same file too. `shopd` runs `sleep 2` between orders, and a child process inherits its parent's open descriptors (fork(2)).

**The `/proc/$P/fd` list** shows all four of `shopd`'s descriptors. 0 (input) is `/dev/null`. 1 (output) is the deleted log. 2 (errors) is a socket to the journal. 255 points at the script `/usr/local/bin/shopd` itself.

Without `-a` and the path, `lsof +L1` lists deleted open files everywhere. On `srv1` that includes cron's empty temporary file under `/tmp`, which is harmless.

**Predict.** After you truncate the file, will `lsof` still list it?

**Task 2.** Free the 20 MB without stopping `shopd`. Run this in the same terminal, so `$P` is still set:

```bash on:srv1
: > /proc/$P/fd/1
sleep 3
df -h /var/log/shop
lsof -nP -a +L1 /var/log/shop
```

`:` is the shell's do-nothing command, and `>` opens the target for writing and truncates it to zero size first (bash(1)). So `: > file` writes nothing into a file that has just been emptied.

### What happened

```text
Filesystem      Size  Used Avail Use% Mounted on
shoplogs         40M  5.1M   35M  13% /var/log/shop
COMMAND  PID USER FD   TYPE DEVICE SIZE/OFF NLINK NODE NAME
shopd    193 root 1w   REG  0,216      110     0   10 /var/log/shop/shop.log (deleted)
sleep   1922 root 1w   REG  0,216      110     0   10 /var/log/shop/shop.log (deleted)
```

**The space is back.** `df` shows 5.1 MB used, the same as `du` found in Task 1: the two tools agree again.

**The file is still listed**, now 110 bytes. Those are two new order lines, written after the truncate. It is still open, with no name, so `lsof +L1` still finds it.

**Why it stays small.** `shopd`'s output was opened for appending. With `O_APPEND`, every write goes to the current end of the file (open(2)). After the truncate, the end is byte 0.

**Why appending is safe.** With this mode, moving to the end of the file and writing are one single step that nothing can come between ([open(2)](https://man7.org/linux/man-pages/man2/open.2.html)). It is what lets several processes share one log on a local disk without writing over each other. Here it has a second benefit. The program never remembers a position of its own, so there is nothing to go stale when the file shrinks underneath it.

A program that opened its log *without* append keeps its own position. After a truncate, its next write lands at the old position and leaves a hole before it. Measured on `srv1`: a 5 MB file truncated under such a writer came back as 5000006 bytes using 4 kilobytes (KB) of blocks, a sparse file. The space is still freed, but `ls -l` looks alarming.

```show
title: "rm removes a name; truncate frees the blocks"
text: "Step through Part 2 on srv1: the open file lsof finds, the descriptor it is reached by, and what truncating it through /proc does."
simplifies: "Output from this lab's run, trimmed; the sleep lines lsof lists are shopd's own child processes, which share its descriptor."
scene:
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "logs-performance-disk-space Part 2 on srv1 (this lab's run)"}
  - {type: table, from: "logs-performance-disk-space Part 2 on srv1: lsof +L1 and df -h (this lab's run)"}
tables:
  "inode 10, the old shop.log":
    columns: [field, value]
    rows:
      - [names (NLINK), "0: deleted"]
      - [held open by, shopd (PID 193)]
      - [size, "20979550 bytes"]
      - [df Used, 26M]
simulate:
  - caption: "lsof +L1 lists open files with fewer than one name: link count 0. shopd still writes, through descriptor 1w, to shop.log, which was deleted. Its size, about 20 MB, is the gap between df and du."
    run:
      cmd: lsof -nP -a +L1 /var/log/shop
      out: |
        COMMAND  PID USER FD   TYPE DEVICE SIZE/OFF NLINK NODE NAME
        shopd    193 root 1w   REG  0,216 20979550     0   10 /var/log/shop/shop.log (deleted)
        sleep   1881 root 1w   REG  0,216 20979550     0   10 /var/log/shop/shop.log (deleted)
      hl: {"20979550": bad, "(deleted)": bad}
    mark: {"inode 10, the old shop.log": {names (NLINK): bad, size: bad}}
  - caption: "The descriptor lives in shopd's /proc folder: fd 1, its standard output, still points at the deleted file. That link is the way in, without stopping shopd."
    run:
      cmd: P=$(systemctl show -p MainPID --value shopd); ls -l /proc/$P/fd
      out: |
        lr-x------ 1 root root 64 Dec 15 17:19 0 -> /dev/null
        l-wx------ 1 root root 64 Dec 15 17:19 1 -> /var/log/shop/shop.log (deleted)
        lrwx------ 1 root root 64 Dec 15 17:19 2 -> socket:[126104143]
      hl: {"1 -> /var/log/shop/shop.log (deleted)": warn}
    mark: {"inode 10, the old shop.log": {names (NLINK): null, size: null, held open by: warn}}
  - caption: "Writing nothing to /proc/$P/fd/1 truncates the file to 0 bytes, and the kernel frees its blocks. df drops from 26M to 5.1M, 13%: the space is back."
    run:
      cmd: ": > /proc/$P/fd/1; sleep 3; df -h /var/log/shop"
      out: |
        Filesystem      Size  Used Avail Use% Mounted on
        shoplogs         40M  5.1M   35M  13% /var/log/shop
      hl: {"5.1M": ok, "13%": ok}
    tables: {"inode 10, the old shop.log": {set: [[size, "0, then growing"], [df Used, 5.1M]]}}
    mark: {"inode 10, the old shop.log": {held open by: null, size: ok, df Used: ok}}
  - caption: "shopd opened the file for appending, so its next lines go at the new end: two order lines later the file is 110 bytes. It still has no name: link count 0. Part 3 gives it one."
    run:
      cmd: lsof -nP -a +L1 /var/log/shop
      out: |
        COMMAND  PID USER FD   TYPE DEVICE SIZE/OFF NLINK NODE NAME
        shopd    193 root 1w   REG  0,216      110     0   10 /var/log/shop/shop.log (deleted)
        sleep   1922 root 1w   REG  0,216      110     0   10 /var/log/shop/shop.log (deleted)
      hl: {"110": ok, "(deleted)": warn}
    tables: {"inode 10, the old shop.log": {set: [[size, "110 bytes"]]}}
    mark: {"inode 10, the old shop.log": {size: ok, names (NLINK): warn}}
```

```quiz
question: "You truncate a deleted log through /proc/PID/fd, and an hour later df shows the space used again. Why?"
choices:
  - text: "The program still writes to the nameless file, so it grows again; only reopening a real file fixes that"
    correct: true
    why: "Truncating freed today's blocks, but the descriptor still points at the deleted inode."
  - text: "The kernel undid the truncate when the program wrote again"
    why: "A truncate is final; new writes only add new data."
  - text: "du was counting wrong before"
    why: "du never saw the nameless file at all; the growth is in df only."
```

## Part 3 — Writing to a real file again

### The idea

The truncate was first aid. `shopd` still writes into a file nobody can read, rotate or back up, and it will fill again. Its output has to go to a file with a name. That means the descriptor has to be opened again.

### Who opens the file

Here, `shopd` doesn't open its log at all. Its unit says `StandardOutput=append:/var/log/shop/shop.log`. systemd opens that path, creating the file if it is missing, and hands the descriptor to the program as its standard output (systemd.exec(5)). So for `shopd`, a restart is the reopen.

**Why let systemd open it.** The program stays simple: it prints, and has no log settings, no file handling and no code for reopening. The administrator picks the destination in one place, the unit. The cost shows in this Part. The program can't reopen a file that it never opened, so a rotation has to restart it, or copy and empty the file.

Other daemons open their own logs, and reopen them when sent a signal; nginx does it on `SIGUSR1`. Log rotation relies on exactly this (series `logs-journal`, lab `logs-journal-rotation`).

```show
title: "A restart opens a new shop.log"
text: "Step through what systemctl restart shopd does with the old and the new file."
simplifies: "Stopping and starting are one step each; the SIGTERM shopd gets on stop is left out."
stage:
  nodes:
    pid1: {at: [40, 130], kind: server, label: "systemd"}
    old: {at: [260, 40], icon: "📄", label: "inode 10 (no name)"}
    new: {at: [260, 230], icon: "📄", label: "shop.log (new inode)"}
    shopd: {at: [480, 130], icon: "⚙", label: "shopd"}
  links:
    - pid1-shopd
    - shopd-old
    - shopd-new
    - pid1-new
start:
  ports: {shopd:old: {text: "fd 1", tone: warn}}
simulate:
  - caption: "systemd stops shopd. Its last descriptor on inode 10 closes, so the kernel frees the inode: it had no name and now no reader."
    send: [{from: pid1, to: shopd, label: "stop", color: "#c92a2a"}]
    links: {shopd:old: down}
    ports: {shopd:old: null}
  - caption: "systemd opens /var/log/shop/shop.log for appending; it doesn't exist, so it is created."
    send: [{from: pid1, to: new, label: "open, append", color: "#1c7ed6"}]
  - caption: "The new shopd gets that descriptor as fd 1, and its orders land in a file that ls, tail and logrotate can see. Nothing nameless is left on the file system."
    send: [{from: pid1, to: shopd, label: "start", color: "#2b8a3e"}, {from: shopd, to: new, label: "order 1101", color: "#e8590c", at: 0.7}]
    ports: {shopd:new: {text: "fd 1", tone: ok}}
```

**Predict.** Where will the 110 bytes in the nameless file go when `shopd` restarts?

**Task 3.** Restart `shopd` and confirm it writes to a file with a name:

```bash on:srv1
systemctl restart shopd
sleep 3
ls -l /proc/$(systemctl show -p MainPID --value shopd)/fd/1
ls -l /var/log/shop/shop.log; tail -2 /var/log/shop/shop.log
lsof -nP -a +L1 /var/log/shop || echo "no deleted open files"
```

- The `ls -l /proc/…/fd/1` line asks the new `shopd` where its standard output points.
- `tail -2` prints the file's last two lines.
- `lsof` exits with an error status when it finds nothing to list (lsof(8)). `|| echo` runs only then, and prints "no deleted open files".

### What happened

```text
l-wx------ 1 root root 64 Dec 15 17:24 /proc/1949/fd/1 -> /var/log/shop/shop.log
-rw-r--r-- 1 root root 110 Dec 15 17:24 /var/log/shop/shop.log
2026-12-15T17:24:45+00:00 order 1101 accepted, 2 items
2026-12-15T17:24:47+00:00 order 1102 accepted, 2 items
no deleted open files
```

**A name again.** `fd/1` points at `/var/log/shop/shop.log`, with no `(deleted)`. The new file holds two orders, 2 seconds apart, and `lsof +L1` finds nothing on the file system, so the `echo` after `||` prints its line.

**The old 110 bytes are gone.** When the last descriptor closed, the kernel freed the nameless inode, and nothing can get its contents back. Had the shop needed those orders, the time to save them was before the restart. `cp /proc/PID/fd/1 /root/shop-saved.log` copies a deleted file's contents while it is still open.

The order numbers start again from 1101 only because the lab's `shopd` is a simple script.

**For next time**, the right way to free a big log is to rotate it, not `rm` it.

**Three habits that prevent this ticket.** Give every log a rotation rule on the day the service is set up. Before you delete a big file by hand, ask whether something has it open. And if you must have the space at once, empty the file and leave its name in place. Emptying works whether or not a program is using it, and it leaves something for the next person to find.

```quiz
question: "A colleague wants to free a 5 GB log a running database keeps open. Which is safest?"
choices:
  - text: "Copy what you need, then truncate the file (by name, or through /proc/PID/fd if it was already deleted), or rotate it with the database's own reopen command"
    correct: true
    why: "Truncating frees the blocks in place; a reopen gives the program a fresh file; neither leaves a nameless file behind."
  - text: "rm the log: the database will notice and open a new one"
    why: "rm only removes the name; the database keeps writing to the nameless file and nothing is freed."
  - text: "Kill the database with SIGKILL so the descriptor closes"
    why: "That frees the space but risks the data the database was writing; a reopen or a clean restart does the same without the risk."
```

## Summary

- A name in a directory is only a link to an inode. The kernel frees a file's blocks when its last name is gone and its last open descriptor is closed.
- df counts every block in use, and du counts only what it can reach by a name. A gap between them points to space that no name leads to.
- You deleted a forgotten memory dump, and both tools dropped by its size, because no program had it open.
- You found the missing space with lsof: a deleted log that the shop's service still held open and kept writing to.
- You freed it without stopping the service, by truncating the file through the process's descriptor under /proc. That destroys the contents, so copy out what you need first.
- A program that appends carries on cleanly after a truncate. One that keeps its own position leaves a sparse file with a hole.
- Truncating is first aid. You restarted the service so that systemd opened a log with a name again. Rotation is the lasting way to keep a log small.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Inode | The structure that owns a file's data blocks and counts its names | Names, inodes and open files |
| Link count | How many names an inode has | Names, inodes and open files |
| File descriptor | The number a program uses for a file it has open | Names, inodes and open files |
| Block | A piece of disk space; both tools count these | Two ways to count space |
| Sparse file | A file with holes that were never written and take no blocks | Two ways to count space |
| Reserved space | The part of an ext4 disk held back for root | Two ways to count space |
| Inode exhaustion | A file system with free blocks but no inodes left for new files | Inodes can run out too |
| Truncate | To cut a file to zero bytes and free its blocks, keeping the file | Part 2 |
| Append mode | Every write goes to the current end of the file | Part 2 |
| Reopen | To open a log again by name, so that output lands in a file others can see | Part 3 |

## Verify

```console
labctl check logs-performance-disk-space
```

The **Checks** panel runs the same checks.

## Security lens

- An attacker can hide a file by deleting it while a process keeps it open. `ls` and `du` see nothing, `df` sees the space, and `lsof +L1` finds it. A program can even run from a file that has been deleted; `ls -l /proc/*/exe 2>/dev/null | grep deleted` lists those (proc_pid_exe(5)).
- A full log file system is a denial of service. A program that can't write its log may stop, or stop logging, which hides what happens next. Keep logs on their own file system, as here, so they can't fill `/`, and alert well before 100 %.
- A memory dump holds whatever was in the program's memory: passwords, session tokens, customer data. Deleting the forgotten one was hygiene as well as housekeeping: it was `-rw-r--r--`, readable by every user on `srv1`. Keep dumps somewhere only `root` can read, and delete them when the bug is found.
- `cp /proc/PID/fd/N` reads a deleted file's contents, so `/proc` is a way into deleted data. Following those links needs the same permission as tracing the process (proc_pid_fd(5)), so an ordinary user can't read another user's open files that way.

## Further consideration

1. `df` and `du` disagreed by 20 MB here. On a server with many busy programs, how would you tell a deleted open file from other causes of a gap, such as a file system mounted over a directory that still holds files?
2. Truncating through `/proc` freed the space without a restart. When would you still prefer a restart, or a planned reopen, even though it interrupts the service?

## Reference

- [Brendan Gregg, USE Method: Linux Performance Checklist](https://www.brendangregg.com/USEmethod/use-linux.html): storage capacity as a resource (Introduction)
- [errno(3)](https://man7.org/linux/man-pages/man3/errno.3.html): `ENOSPC`, "No space left on device" (Introduction)
- [df(1)](https://man7.org/linux/man-pages/man1/df.1.html) and [du(1)](https://man7.org/linux/man-pages/man1/du.1.html): use per file system, `-h`, `-i`, `-s`, `-a`, `--apparent-size` (Concepts, Part 1)
- [statfs(2)](https://man7.org/linux/man-pages/man2/statfs.2.html): the block counts `df` reads (Concepts)
- [unlink(2)](https://man7.org/linux/man-pages/man2/unlink.2.html): a file with no names stays until its last descriptor is closed (Concepts, Parts 2 and 3)
- [lsof(8)](https://man7.org/linux/man-pages/man8/lsof.8.html): `+L1` selects unlinked open files, `-a` to AND the selections, `-n`, `-P`, the `FD` and `NLINK` columns, an error exit when a search finds nothing (Parts 2 and 3)
- [proc_pid_fd(5)](https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html): `/proc/PID/fd` links, and who may follow them (Part 2, Security lens)
- [proc_pid_exe(5)](https://man7.org/linux/man-pages/man5/proc_pid_exe.5.html): `(deleted)` on the link of a program whose file is gone (Security lens)
- [open(2)](https://man7.org/linux/man-pages/man2/open.2.html): `O_APPEND` puts each write at the end of the file (Part 2)
- [fork(2)](https://man7.org/linux/man-pages/man2/fork.2.html): children inherit open descriptors (Part 2)
- [bash(1)](https://man7.org/linux/man-pages/man1/bash.1.html): the `:` builtin, and `>` truncating an existing file (Part 2)
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): `StandardOutput=append:` (Part 3)
- [nginx: Controlling nginx](https://nginx.org/en/docs/control.html): `SIGUSR1` reopens log files (Part 3)
- [tmpfs(5)](https://man7.org/linux/man-pages/man5/tmpfs.5.html): a file system in memory, the `size=` option, the default inode limit (Scenario)
- [mke2fs(8)](https://man7.org/linux/man-pages/man8/mke2fs.8.html): the inode ratio fixed at creation, and the 5 % reserved for root with its reasons (Concepts)
- [Kernel documentation, tmpfs](https://docs.kernel.org/filesystems/tmpfs.html): the default size of half the memory, and why too large is dangerous (Scenario)
- [Unix Seventh Edition, du(1)](https://minnie.tuhs.org/cgi-bin/utree.pl?file=V7/usr/man/man1/du.1): counting by name, a file with two names counted once (Concepts)
- Wikipedia, [lsof](https://en.wikipedia.org/wiki/Lsof): Vic Abell, Purdue University, 1991, and the tools before it (Introduction)
