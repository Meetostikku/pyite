# A journal that survives a reboot

## Before you start

- `logs-journal-journalctl`: reading the journal.
- `systemd-units-unit-files`: drop-in files.

## Scenario

`srv1` restarted last night, and this morning someone asks what happened just before. You run `journalctl`, and the story starts at the restart: everything older is gone. The previous administrator "saved disk writes" by keeping the journal in memory only, and memory is emptied at every restart.

In this lab you:

- find where the journal keeps its files;
- move the journal to disk, so it survives a restart;
- give it a size limit, so it can't fill the disk instead;
- clean out old files by hand.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation that also collects logs | `eth1` `192.168.1.20/24` |

> **What's real here.** journald, its settings and its files on `srv1` are real, and every command in this lab changes them as it would on a Debian server. Three things are staged:
>
> - The lab doesn't restart `srv1`. The restart is the story's starting point, and you see the problem from where journald writes its files, not by losing entries.
> - The "previous administrator" is the lab's setup script. When `srv1` started, it wrote the memory-only setting, and before that it made four old archived journal files holding test entries from an "installer".
> - `srv1` is a container, and its disk is the lab virtual machine's (VM's) disk. The size limits you'll see, such as "max 4G", are worked out from that disk. The primer measured it as 58G.

## Concepts for this lab

The primer, `logs-primer`, explains memory and disk storage and the journal's limits. This lab uses three ideas from it.

### Two places for one journal

**The plain idea.** journald can keep the journal in memory, which is fast but lost at every restart, or on disk, which survives. It writes its files in one of two folders (journald.conf(5)):

| Folder | Kept in | Survives a restart? |
|---|---|---|
| `/run/log/journal/` | memory (`/run` is a `tmpfs`) | no: `/run` starts empty at every boot |
| `/var/log/journal/` | the disk | yes |

A `tmpfs` is a file system kept in memory: files in it look like any others, but they disappear when the machine stops.

**The setting.** `Storage=` in `journald.conf` picks the folder. It takes four values:

- `volatile`: memory only, `/run`.
- `persistent`: disk, `/var`. `/run` is still used early in the boot, until the disk is ready.
- `auto`: `/var` if the folder `/var/log/journal` exists, `/run` otherwise.
- `none`: keep nothing.

Debian 13's `journald.conf` leaves the setting at its compiled-in default, shown commented out as `#Storage=auto`. On `srv1` the folder `/var/log/journal` exists, so without other settings the journal goes to disk.

**The move at boot.** Early in the boot the disk may not be writable yet, so journald always starts in `/run`. Then `systemd-journal-flush.service` asks it to move everything to `/var` (systemd-journald.service(8)). `journalctl --flush` asks for the same move by hand.

### Settings in drop-ins

**The plain idea.** You don't edit the main settings file; you add a small file next to it. That small file is a **drop-in**, as with unit files.

For journald, drop-ins are files ending in `.conf` in `/etc/systemd/journald.conf.d/`. Debian puts its own in the same folder under `/usr/lib`. journald reads them in name order, and a later setting overrides an earlier one (journald.conf(5)).

`systemd-analyze cat-config systemd/journald.conf` prints the main file and every drop-in, in the order they are read, each under a line naming its path.

journald reads its settings only when it starts. So after any change, restart it: `systemctl restart systemd-journald`.

### Files, archives and limits

**Files.** Inside each folder is a subfolder named after the machine's identifier (from `/etc/machine-id`), such as `ce5c3aa9…`. It holds two kinds of file:

- `system.journal`, the file being written now (the **active** file);
- **archived** files, named `system@…journal`, which are closed and only read.

journald archives the active file and starts a new one when it reaches its size limit, when you run `journalctl --rotate`, and in some other cases.

**Limits.** When the journal reaches its total limit, journald deletes the oldest archives. On disk the limits are:

| Setting | Limits |
|---|---|
| `SystemMaxUse=` | the total size of all the journal's files |
| `SystemKeepFree=` | how much of the file system to leave free for others |
| `SystemMaxFileSize=` | the size of one file |

For the journal in memory, the same settings start with `Runtime` instead of `System`. If you set nothing, the total is 10% of the file system, at most 4G (journald.conf(5)). journald prints the limit it chose each time it opens the journal: on `srv1`, "max 4G".

## Part 1 — From memory to disk

### The idea

**Why.** A journal in memory loses everything at each restart, exactly the hours you need after a crash. Moving it to disk is the fix.

**How.** On `srv1`, a drop-in says `Storage=volatile`. Removing it puts the default, `auto`, back in charge, and `/var/log/journal` exists, so journald writes to disk. Then a flush moves what is already in memory across. The card shows the two steps.

```show
title: "Where the entries go"
text: "Step through journald's two folders, before and after the fix."
simplifies: "The flush at boot and journald's file handling are one step each."
stage:
  nodes:
    services: {at: [60, 140], icon: "⚙", label: "srv1's services"}
    journald: {at: [270, 140], kind: server, label: "systemd-journald"}
    run: {at: [480, 60], icon: "▦", label: "/run (memory)"}
    var: {at: [480, 220], icon: "▤", label: "/var (disk)"}
  links:
    - services-journald
    - journald-run
    - journald-var
start:
  ports:
    journald:run: {text: "Storage=volatile", tone: warn}
simulate:
  - caption: "With Storage=volatile every new entry goes to /run, which is memory. A restart empties it."
    send: [{from: services, to: journald, label: "entries"}, {from: journald, to: run, label: "write", at: 0.5}]
  - caption: "Remove the setting and restart journald: Storage=auto, and /var/log/journal exists, so it writes to disk."
    ports: {journald:run: null, journald:var: {text: "auto → disk", tone: ok}}
  - caption: "journalctl --flush moves what was in /run to /var. From now on, entries survive a restart."
    send: [{from: run, to: journald, label: "flush"}, {from: journald, to: var, label: "write", at: 0.5, color: "#2b8a3e"}]
```

First look at where the setting comes from, and which files the journal has now:

```bash on:srv1
systemd-analyze cat-config systemd/journald.conf | grep -E '^# /|^Storage|^ForwardToSyslog'
journalctl --header | grep 'File path'
```

- `systemd-analyze cat-config systemd/journald.conf`: all of journald's settings, file by file.
- `| grep -E '^# /|^Storage|^ForwardToSyslog'`: keep only three kinds of line. `^` means "at the start of the line", and `|` means "or". `^# /` matches the line naming each file; the other two match those settings.
- `journalctl --header`: technical details of every journal file journalctl can read.
- `| grep 'File path'`: keep only each file's location.

```text
# /etc/systemd/journald.conf
# /etc/systemd/journald.conf.d/50-memory.conf
Storage=volatile
# /usr/lib/systemd/journald.conf.d/syslog.conf
ForwardToSyslog=yes
File path: /run/log/journal/ce5c3aa98b4e4e79ab676166c15fdbe7/system.journal
File path: /var/log/journal/ce5c3aa98b4e4e79ab676166c15fdbe7/system@b06ff02e…-0000000000000001-….journal
…
File path: /var/log/journal/ce5c3aa98b4e4e79ab676166c15fdbe7/system.journal
```

Read it top to bottom:

- `/etc/systemd/journald.conf`, the main file, has no matching line under it. Its `Storage=` line is commented out (`#Storage=auto`, Concepts), and `^Storage` matches only lines that start with `Storage`, so this file sets nothing here.
- `50-memory.conf` says `Storage=volatile`. This is the previous administrator's drop-in, and the reason the journal is in memory.
- Debian's own drop-in sets `ForwardToSyslog=yes`. Lab 3 uses it; ignore it here.
- The first file path is in `/run`: journald's active file, in memory. New entries go there.
- The paths in `/var` are older files, from before the setting was made. `journalctl` still reads them, because it reads every journal file it finds.

**Predict.** If you only delete the drop-in, will new entries go to disk at once?

**Task 1.** Make the journal persistent and move what is in memory to disk:

```bash on:srv1
rm /etc/systemd/journald.conf.d/50-memory.conf
systemctl restart systemd-journald
journalctl --flush
ls /run/log/journal/
journalctl -u systemd-journald -n 3 -o cat --no-pager
```

1. `rm …50-memory.conf`: delete the drop-in.
2. `systemctl restart systemd-journald`: make journald read its settings again.
3. `journalctl --flush`: move the entries in `/run` to `/var`.
4. `ls /run/log/journal/`: check what is left in memory.
5. `journalctl -u systemd-journald -n 3 -o cat`: journald's own three newest messages. `-o cat` prints only each message's text, without time or host.

### What happened

```text
Time spent on flushing to /var/log/journal/ce5c3aa98b4e4e79ab676166c15fdbe7 is 6.784ms for 353 entries.
System Journal (/var/log/journal/ce5c3aa98b4e4e79ab676166c15fdbe7) is 24.1M, max 4G, 3.9G free.
Received client request to flush runtime journal.
```

Deleting the file alone did nothing until journald restarted and read its settings again. `ls` printed nothing, because `/run/log/journal/` is now empty.

journald's three messages tell the rest:

- **"Time spent on flushing … 353 entries"**: the flush moved 353 entries from memory to the disk folder.
- **"System Journal … is 24.1M, max 4G, 3.9G free"**: the journal on disk now uses 24.1M. Its limit is 4G, the default: 10% of the VM's 58G disk would be 5.8G, so the 4G cap applies. "3.9G free" is the room left under that limit, 4G minus 24.1M, not the free space on the disk.
- **"Received client request to flush runtime journal"**: journald's note of your `--flush`.

```quiz
question: "A server has Storage=auto and no /var/log/journal folder. Where does its journal live?"
choices:
  - text: "In /run/log/journal only, so it is lost at every reboot"
    correct: true
    why: "auto means persistent only if the folder exists (journald.conf(5))."
  - text: "In /var/log/journal, which journald creates"
    why: "That is what persistent does; auto lets the folder decide."
  - text: "Nowhere: auto turns the journal off"
    why: "That is Storage=none."
```

## Part 2 — A size limit

### The idea

**Why.** A persistent journal grows until it meets its limit. The default, 10% of the disk, suits some servers and not others. On a small disk shared with a database, it may be too much or too little, so many administrators set the total by hand.

**How.** A drop-in with `SystemMaxUse=` sets the total. journald enforces it by deleting the oldest archived files. The card shows what changes, and what you give up.

**Predict.** In Part 1 the journal used 24.1M. Will setting a 100M limit make journald delete anything straight away?

**Task 2.** Allow the journal at most 100M of disk:

```bash on:srv1
printf '[Journal]\nSystemMaxUse=100M\n' > /etc/systemd/journald.conf.d/60-size.conf
systemctl restart systemd-journald
journalctl -u systemd-journald -g 'System Journal' -n 1 -o cat --no-pager
journalctl --disk-usage
```

1. `printf '[Journal]\nSystemMaxUse=100M\n' > …60-size.conf`: write a two-line drop-in. `\n` is a line break, so the file holds a `[Journal]` section heading and the setting under it.
2. `systemctl restart systemd-journald`: read the settings again.
3. `journalctl -u systemd-journald -g 'System Journal' -n 1 -o cat`: journald's newest message containing "System Journal". `-g` keeps only entries whose text matches the pattern.
4. `journalctl --disk-usage`: how much space all the journal's files take.

### What happened

```text
System Journal (/var/log/journal/ce5c3aa98b4e4e79ab676166c15fdbe7) is 24.1M, max 100M, 75.8M free.
Archived and active journals take up 24.1M in the file system.
```

The first line is journald's report on opening the journal after the restart. The limit is now "max 100M". The journal uses 24.1M and has 75.8M of room left; the two make up the 100M (each figure is rounded). The second line, from `--disk-usage`, confirms the 24.1M.

24.1M is well under 100M, so nothing was deleted. The limit only matters once the journal grows to it.

journald repeats the "System Journal" line every time it opens the journal, which makes it a good check after any change. To limit by age instead, use `MaxRetentionSec=`, for example `1month`, if a policy says how long logs may be kept.

```show
title: "SystemMaxUse= decides when old archives go"
text: "Step through srv1's journal folder after Task 2, then with a much smaller limit, as ls -l and journald's own report showed them."
simplifies: "From a run of this lab: two extra journalctl --rotate calls made more archives, and a 12M limit, far below Task 2's 100M, was set for one restart to show journald deleting. File names are cut to their sequence numbers (…)."
scene: {type: table, from: "logs-journal-persistent srv1 after Task 2: ls -l, journalctl --disk-usage (lab run)"}
tables:
  "/var/log/journal/5a58…/":
    columns: [file, size, kind]
    rows:
      - ["system@…0001…", "8.0M", archive (oldest)]
      - ["system@…10b7…", "8.0M", archive]
      - ["system@…10bb…", "8.0M", archive]
      - ["system@…10bf…", "8.0M", archive]
      - ["system@…10c3…", "8.0M", archive]
      - ["system@…1121…", "8.0M", archive (newest)]
      - [system.journal, "8.0M", "active, being written"]
  "journald's report":
    columns: [limit, uses, free under limit]
    rows:
      - ["max 100M", "28M", "71.9M"]
simulate:
  - caption: "After Task 2's 100M limit, srv1 holds six archives and the active file, each 8388608 bytes as ls -l shows. journalctl --disk-usage counts 28.3M: ls shows each file's length, but not every part of it has been written to disk yet. Well under 100M: nothing is deleted."
    mark: {"journald's report": {"max 100M": ok}}
  - caption: "A drop-in with SystemMaxUse=12M, and journald restarts. Now the files together are far over the limit."
    tables: {"journald's report": {set: [["max 12M", "28M", "over"]]}}
    mark: {"journald's report": {"max 12M": bad}}
  - caption: "journald deletes the oldest archives first: the four oldest go, and two archives and the active file are left."
    tables: {"/var/log/journal/5a58…/": {del: ["system@…0001…", "system@…10b7…", "system@…10bb…", "system@…10bf…"]}}
    mark: {"/var/log/journal/5a58…/": {"system@…10c3…": info, "system@…1121…": info, system.journal: ok}}
  - caption: "journald's report after the restart: is 11.9M, max 12M, 8K free. Logging never stopped; the price was the oldest entries. The limit decides how far back you can look."
    tables: {"journald's report": {set: [["max 12M", "11.9M", "8K"]]}}
    mark: {"journald's report": {"max 12M": ok}}
```

```quiz
question: "SystemMaxUse=100M and the journal reaches 100M. What does journald do?"
choices:
  - text: "Deletes the oldest archived files until it is under the limit again"
    correct: true
    why: "The limit is enforced by removing archives, oldest first; the newest entries stay."
  - text: "Stops writing new entries until an administrator frees space"
    why: "It keeps logging and drops old entries instead."
  - text: "Compresses the whole journal into one file"
    why: "Entries are compressed as they're written; archives are removed, not merged."
```

## Part 3 — Cleaning out old archives

### The idea

**Why.** The limit from Part 2 works slowly, as the journal grows. Sometimes you need space, or a clean start, now.

**How.** Three options delete archived files at once (journalctl(1)). Each says what to keep:

| Option | Keeps |
|---|---|
| `--vacuum-size=` | archives up to a total size |
| `--vacuum-time=` | archives with entries newer than an age |
| `--vacuum-files=` | a number of files |

They never touch the active file, the one journald is writing.

**Predict.** `ls -l` will show each journal file's length. Will the space the vacuum frees be the sum of those lengths?

**Task 3.** The archives hold the installer's old test entries. Keep only the two newest files:

```bash on:srv1
ls -l /var/log/journal/*/
journalctl --vacuum-files=2
ls /var/log/journal/*/
```

1. `ls -l /var/log/journal/*/`: list the journal files with their lengths. `*` stands for the machine-identifier folder, so you don't have to type it.
2. `journalctl --vacuum-files=2`: delete the oldest archives until two files are left.
3. `ls /var/log/journal/*/`: list what is left.

### What happened

```text
Deleted archived journal /var/log/journal/ce5c3aa98b4e4e79ab676166c15fdbe7/system@b06ff02e…-0000000000000001-….journal (5.4M).
Deleted archived journal /var/log/journal/ce5c3aa98b4e4e79ab676166c15fdbe7/system@b06ff02e…-0000000000000ecd-….journal (3.5M).
Deleted archived journal /var/log/journal/ce5c3aa98b4e4e79ab676166c15fdbe7/system@b06ff02e…-0000000000000ed1-….journal (3.5M).
Vacuuming done, freed 12.5M of archived journals from /var/log/journal/ce5c3aa98b4e4e79ab676166c15fdbe7.
system.journal
system@b06ff02e…-0000000000000ed5-….journal
```

The vacuum deleted the three oldest archives, oldest first. Their sizes, 5.4M, 3.5M and 3.5M, add up to the 12.5M freed (each figure is rounded). The last two lines are the files left: the active file and one archive. On `srv1` the active file counted towards the two.

Compare that with the first `ls -l`. It showed every file at 8388608 bytes (8M), yet the vacuum freed 5.4M and 3.5M per file. The length `ls` shows is not the space a journal file uses on disk. `du` and `--disk-usage` report the space used.

A vacuum is a one-off. The limit from Part 2 is what keeps the journal small from now on.

```show
title: "--vacuum-files=2"
text: "Step through Task 3's vacuum on srv1: which archives it deleted, and the two files it kept."
simplifies: "Output from this lab's run; the long archive names are cut to the number that tells them apart (…)."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "logs-journal-persistent Task 3 on srv1 (this lab's run)"}
simulate:
  - caption: "--vacuum-files=2 keeps two journal files and deletes archives, oldest first, until only two are left. journalctl names each archive it deletes and its size: 0001, 0ecd and 0ed1, 12.5M in all."
    run:
      cmd: journalctl --vacuum-files=2
      out: |
        Deleted archived journal /var/log/journal/ce5c…/system@b06ff02e…-0000000000000001-….journal (5.4M).
        Deleted archived journal /var/log/journal/ce5c…/system@b06ff02e…-0000000000000ecd-….journal (3.5M).
        Deleted archived journal /var/log/journal/ce5c…/system@b06ff02e…-0000000000000ed1-….journal (3.5M).
        Vacuuming done, freed 12.5M of archived journals from /var/log/journal/ce5c….
      hl: {"(5.4M)": warn, "(3.5M)": warn, "freed 12.5M": info}
  - caption: "Two files are left: the active system.journal, which is never vacuumed and counts as one of the two, and the newest archive, 0ed5. The deleted entries are gone for good."
    run:
      cmd: ls /var/log/journal/*/
      out: |
        system.journal
        system@b06ff02e…-0000000000000ed5-….journal
      hl: {"system.journal": ok, "0000000000000ed5": ok}
```

```quiz
question: "You need the disk space now, and you must keep the last two weeks of logs. Which command fits?"
choices:
  - text: "journalctl --vacuum-time=2weeks"
    correct: true
    why: "It removes archives whose entries are all older than two weeks."
  - text: "rm /var/log/journal/*/system.journal"
    why: "That deletes the file being written, the newest entries, while journald still has it open."
  - text: "journalctl --vacuum-files=1"
    why: "That keeps one file, whatever its age, and may delete the two weeks you need."
```

## Verify

```console
labctl check logs-journal-persistent
```

The **Checks** panel runs the same checks.

## Security lens

- A volatile journal destroys the evidence of an intrusion with every reboot, which an intruder can cause. Keep it persistent and, for anything you must trust, send a copy off the machine (lab 3).
- `--vacuum-*` lets root delete history. A journal stored only on the machine itself proves little about what root did.
- journald can sign its files so later changes show (`Seal=` and `journalctl --setup-keys`, journald.conf(5) and journalctl(1)); `journalctl --verify` checks them.
- The journal files are readable by the `systemd-journal` group; don't loosen their permissions to make reading easier, add the person to the group.

## Further consideration

1. 10% of the disk, at most 4G, is a default for every machine. On a server whose disk is mostly a database, what would you set, and what would you lose if the limit were too small?
2. Keeping logs on disk for a long time helps investigations, but logs can hold personal data. Who in your organization should decide how long they are kept?

## Reference

- [journald.conf(5)](https://www.freedesktop.org/software/systemd/man/latest/journald.conf.html): `Storage=` and its four values, drop-in folders and order, `SystemMaxUse=`, `SystemKeepFree=`, `SystemMaxFileSize=` and the 10%/4G default, `MaxRetentionSec=`, `Seal=` (Concepts, Parts 1–2)
- [systemd-journald.service(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-journald.service.html): `/run` and `/var/log/journal`, the flush at boot, archived files (Concepts, Part 1)
- [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): `--header`, `--flush`, `--rotate`, `-g`, `-o cat`, `--disk-usage`, `--vacuum-size`/`-time`/`-files`, `--verify`, `--setup-keys` (Parts 1–3, Security lens)
- [systemd-analyze(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-analyze.html): `cat-config` (Part 1)
