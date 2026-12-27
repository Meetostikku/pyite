# The file tree and what ls -l tells you

## Before you start

- `shell-first-steps-commands`: the prompt, `cd`, `ls`, `pwd`, options and `--help`.
- `shell-first-steps-files-and-pipes`: `cat`, `less`, `grep` and `>` into a file.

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

### Where things go: the Filesystem Hierarchy Standard

Programs and administrators agree where files belong, so that you can find any program's settings without reading its source code. The agreement is the **Filesystem Hierarchy Standard (FHS)**, version 3.0, kept by the Linux Foundation. The primer (`shell-primer`) walks through the whole map; the directories you use most are:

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

### What a directory listing knows

`ls -l` (list, long format) prints one line per file. Every field in that line comes from the file's **inode**: the record the file system keeps about each file, like a library's index card for a book. It holds the file's type, permissions, owner, size and times, but not its name; the name lives in the directory. (Lab 3 of this series is all about inodes.)

Names starting with a dot are **hidden**. `ls` leaves them out unless you add `-a` (all, including `.` and `..`) or `-A` (all except those two).

## Part 1 — The tree by purpose

### The idea

When `tally` misbehaves, you want to read its settings, then its log, then the state it keeps. If every program put its files wherever its author liked, each one would be a treasure hunt. The FHS makes it a habit: settings in `/etc`, logs in `/var/log`, state in `/var/lib`, hand-installed programs in `/usr/local`.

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

## Part 2 — Reading a line of ls -l

### The idea

"Who owns this file, when did it change, and how big is it?" are the first questions in almost every investigation. `ls -l` answers all three on one line, once you know which column is which.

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
| permissions | `rw-r--r--` | read and write for the owner, read only for the group and for everyone else (module 26 teaches them) |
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

## Part 3 — What a file really is

### The idea

Linux doesn't care what a file is called. `.pdf` and `.jpg` are habits for people and desktop programs; the kernel opens a file the same way whatever its name. An attacker who names a script `invoice.pdf` is counting on a person trusting the name. The `file` command doesn't: it looks inside.

### How file decides

`file` runs three kinds of test in order and reports the first that succeeds (file(1)). The middle one uses **magic numbers**: fixed bytes that each kind of file starts with, like a stamp on its first page.

1. **File system tests:** is it a directory, a link, a device, an empty file?
2. **Magic tests:** do the first bytes match a known pattern from its database, magic(5)? A Joint Photographic Experts Group (JPEG) photo starts with the bytes `FF D8 FF`, a Portable Document Format (PDF) file with the text `%PDF-`, a script with `#!`.
3. **Language tests:** is it text, and in which character set?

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

## Verify

```console
labctl check shell-files-tree
```

The **Checks** panel runs the same checks.

## Security lens

- An attacker who gets in leaves files where nobody looks: hidden names (`.cache2`), `/tmp`, `/var/tmp` and `/dev/shm`, which anyone may write to.
- A name proves nothing: a script called `invoice.pdf` is still a script. `file` and `head -c 64 FILE | od -c` (the first 64 bytes, shown as characters) show what it really is.
- Notice it: `ls -la` in the places anyone may write, and `find / -newer FILE` (lab 4) for what changed after a known time.
- Stop it: keep settings in `/etc` owned by root and not writable by others (module 26), and never run a file you can't explain.

## Further consideration

1. `/var` is where a full disk usually starts. What would you expect to break first on a server whose `/var` filled up, and why might it be put on its own disk?
2. Hidden files and `file`'s guesses are conventions, not protection. What would you use to tell that a file in `/etc` was changed by someone it shouldn't have been?

## Reference

- [Filesystem Hierarchy Standard 3.0](https://refspecs.linuxfoundation.org/FHS_3.0/fhs/index.html): `/etc`, `/var`, `/usr`, `/usr/local`, `/srv`, `/run` and the static/variable split (Concepts, Part 1)
- [hier(7)](https://man7.org/linux/man-pages/man7/hier.7.html): the Linux description of the tree (Part 1)
- [path_resolution(7)](https://man7.org/linux/man-pages/man7/path_resolution.7.html): how the kernel walks a path one name at a time (Part 1 card)
- [Debian wiki: UsrMerge](https://wiki.debian.org/UsrMerge): why `/bin` is a link to `/usr/bin` (Part 1)
- [GNU Coreutils manual, `ls` invocation](https://www.gnu.org/software/coreutils/manual/html_node/ls-invocation.html): `-l`, `-a`, `-A`, `-t`, `-d` and the six-month time format (Part 2)
- [GNU Coreutils manual, `stat` invocation](https://www.gnu.org/software/coreutils/manual/html_node/stat-invocation.html) and [inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html): the file type, mode, owner, size and the access, modification, change and birth times (Part 2)
- [stat(2)](https://man7.org/linux/man-pages/man2/stat.2.html) and [statx(2)](https://man7.org/linux/man-pages/man2/statx.2.html): the system calls that return an inode's fields, needing search permission on the directories only (Part 2 card)
- [file(1)](https://man7.org/linux/man-pages/man1/file.1.html) and [magic(5)](https://man7.org/linux/man-pages/man5/magic.5.html): the file system, magic and language tests (Part 3)
- [null(4)](https://man7.org/linux/man-pages/man4/null.4.html): `/dev/null`, character device 1, 3 (Part 2)
