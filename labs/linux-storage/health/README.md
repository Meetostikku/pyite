# Space, inodes, checks and load

## Before you start

- `storage-disks-filesystems`: inodes, `dumpe2fs` and `tune2fs -l`.
- `storage-disks-mounts`: mounting and unmounting.
- The reading `storage-primer` explains inodes, directories and the journal in depth; this lab gives the short version it needs.

## Scenario

It is Monday on `srv1`, the office server, and the monitoring shows four warnings:

1. `/srv/data` is over 90% full.
2. The web application can't save sessions in `/srv/spool`, although that file system is nearly empty.
3. An old disk partition was in the server during last week's power cut and has never been checked.
4. The server feels slow whenever the backup runs.

In this lab you find out what each warning means and deal with it. While you are there, you also tune one ext4 setting.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

Open a terminal on `srv1` from the topology; you are `root`. It has four file systems on two disks:

| Device | Label | Type | Mounted on |
|---|---|---|---|
| `/dev/sdb1` | data | ext4, 400 MiB | `/srv/data` |
| `/dev/sdb2` | spool | ext4, 128 MiB, made with only 2048 inodes | `/srv/spool` |
| `/dev/sdb3` | old | ext4, 128 MiB | not mounted |
| `/dev/sdc1` | logs | XFS, 512 MiB | `/srv/logs` |

> **What's real here.** `srv1` is a lab container that runs systemd as its first process, as a real server does. A container gets no real disks. Each "disk" is an image file in the lab's virtual machine (VM), attached through a **loop device**, which makes a file look like a disk (series `storage-disks` set this up the same way). The lab names them `/dev/sdb` and `/dev/sdc`, the names a second and third disk get on a real server. The file systems on them are real ext4 and XFS, so `df`, `du`, `e2fsck`, `tune2fs` and `xfs_repair` behave exactly as on a real server.
>
> Three things differ. First, the damage on the old partition was not made by a power cut: the lab's setup wiped one inode with `debugfs clri`, which leaves the kind of damage a crash can. Second, the "backup" is a small service the lab starts (`backup.service`), which reads one of the disks over and over, as a backup job does. Third, the container shares the VM's kernel, so the kernel's disk statistics that `iostat` reads cover every disk on the VM (Part 5).
>
> What a container can't see at all is the disk hardware. A real disk keeps its own health records: the Self-Monitoring, Analysis and Reporting Technology (SMART) built into most hard drives and solid-state drives, which `smartctl` reads to warn of a failing drive (smartctl(8)). An image file has no such records, so this lab checks the health of file systems, not of drives.

## Concepts for this lab

### df and du count different things

Picture a library. `df` asks the librarian how many shelves are taken; `du` walks the aisles and adds up every book it can find by its title. Usually the two answers agree.

`df` asks each file system one quick question: how many blocks it has given out, and how many are still free. The file system keeps those counts in its **superblock**, a small record near its start that describes the whole file system. `du` instead walks the folders and adds up the size of every file it finds by name.

When the two disagree, something holds space without a name that `du` can find. Two common cases:

- a deleted file that a program still has open (ticket 2 of `storage-troubleshooting`);
- files in a folder that another file system is now mounted on top of, so the mount hides them.

| Command | What it shows |
|---|---|
| `df -h` | space per file system, in human units (K, M, G) |
| `df -i` | inodes per file system, read the same way |
| `du -x` | adds up only files on the same file system as the starting folder |
| `du -h --max-depth=N` | sizes in human units, for folders down to N levels below the start |
| `sort -h` | sorts human-unit sizes (`19M` before `265M`), so the biggest come last |

### Space and inodes

Every file and folder takes one **inode**, the record that holds its owner, size and the place of its data, whatever its size. An ext4 file system gets a fixed number of inodes when `mkfs` makes it.

The usual default is one inode per 16 KiB of space. A file system under 512 MiB, like the ones in this lab, gets the "small" type instead (mke2fs(8) `-T`). The outputs in this lab show what that means here: blocks of 1 KiB, and on the old partition 32768 inodes for 131072 blocks, one inode per 4 KiB.

A file system full of tiny files can run out of inodes with most of its blocks free. The error is the same as for a full disk, `No space left on device`; only `df -i` tells the two apart.

### Checking a file system

`fsck` (for ext4, `e2fsck`) is a proof-reader for a file system's records. It reads them all and checks that they agree with each other:

- every name in a folder points to an inode that is in use;
- every used block belongs to exactly one file;
- the free counts in the superblock are right.

It must run on an **unmounted** file system. A mounted one keeps changing under the check, and a repair would write records the kernel is also writing.

| Command | Does |
|---|---|
| `e2fsck -n DEV` | check, change nothing (answers "no" to every question) |
| `e2fsck -f DEV` | check even if the file system says it is clean |
| `e2fsck -fy DEV` | check and answer "yes" to every repair |
| `e2fsck -p DEV` | repair only what is safe without asking, as at boot |
| `xfs_repair -n DEV` | the same for XFS: check, change nothing |

`e2fsck`'s exit code says what it found: `0` nothing wrong, `1` errors fixed, `4` errors left, `8` it couldn't do its job (an operational error). The code is a sum of these flags, not a count of errors.

### Load: iostat

`iostat -x` shows how hard each disk is working. Every interval it prints, per disk:

| Column | Meaning |
|---|---|
| `r/s`, `w/s` | reads and writes per second |
| `rkB/s`, `wkB/s` | kilobytes read and written per second |
| `rareq-sz` | the average size of a read, in kilobytes |
| `r_await`, `w_await` | how long a read or write waits until it is done, in milliseconds |
| `%util` | the share of the time the disk had requests in progress |

`iostat` reads `/proc/diskstats`, which belongs to the kernel. On `srv1` that is the VM's kernel, so `iostat` lists every loop device on the VM, and the VM's own disk `vda`, by the kernel's names. The lab's `/dev/sdb` and `/dev/sdc` are two of those loop devices; Part 5 shows how to tell which.

## Part 1 — What fills /srv/data

### The idea

When a file system is nearly full, start wide and narrow down. `df` says how full the file system is. Then `du` lists the folders one level at a time, biggest last, so you follow the space down to where it sits.

**Predict.** `du` adds up the files it finds by name; `df` asks the file system. Will `du`'s total for `/srv/data` match `df`'s `Used`, and what would a big difference mean?

### See it

```bash on:srv1
df -h /srv/data
du -xh --max-depth=3 /srv/data | sort -h | tail -6
```

- `df -h /srv/data`: the space on the file system mounted at `/srv/data`, in human units.
- `du -xh --max-depth=3 /srv/data`: folder sizes under `/srv/data`, down to three levels, staying on this one file system (`-x`), in human units (`-h`).
- `| sort -h`: sorts those lines by size, smallest first.
- `| tail -6`: keeps the last six lines, the six biggest.

```text
root@srv1:~# df -h /srv/data
Filesystem      Size  Used Avail Use% Mounted on
/dev/sdb1       365M  313M   29M  92% /srv/data
root@srv1:~# du -xh --max-depth=3 /srv/data | sort -h | tail -6
19M	/srv/data/app/cache/2026
31M	/srv/data/backups
265M	/srv/data/app/cache/2025
283M	/srv/data/app
283M	/srv/data/app/cache
313M	/srv/data
```

Reading `df`: `Filesystem` is the device, `Size` its usable size, `Used` what is taken, `Avail` what ordinary users can still write, and `Use%` is `Used` as a share of `Used` plus `Avail` (313 of 342, rounded up to 92%). The numbers don't add up to `Size`: 313M used plus 29M available is 342M, and most of the missing 23M is space reserved for root, which Part 4 looks at.

Reading `du`: each line is a folder and the total of everything under it. The last line, `/srv/data` itself, is 313M, the same as `df`'s `Used`. Of that, `app` holds 283M, all of it in `app/cache`, and 265M of that is in `app/cache/2025`.

```show
title: "Narrowing down with du"
text: "Step through du's list from the top of /srv/data down to the folder that holds the space."
simplifies: "Only the six biggest folders du printed (sort -h | tail -6) are drawn; du lists every folder, the shop's included."
scene:
  type: tree
  from: "storage-health README, Part 1 (df -h, du -xh --max-depth=3)"
  nodes:
    - {id: data, label: /srv/data}
    - {id: app, parent: data, label: app/}
    - {id: cache, parent: app, label: cache/}
    - {id: y2025, parent: cache, label: 2025/}
    - {id: y2026, parent: cache, label: 2026/}
    - {id: backups, parent: data, label: backups/}
start: {mark: {data: {text: "df: 313M of 365M", tone: warn}}}
simulate:
  - caption: "du's last line, /srv/data itself, is 313M, the same as df's Used: the space is in files with names."
    mark: {data: {text: "du: 313M", tone: warn}}
  - caption: "One level down: app holds 283M of it, backups 31M."
    mark: {app: {text: 283M, tone: warn}, backups: 31M}
  - caption: "In app, all 283M is in cache."
    mark: {cache: {text: 283M, tone: warn}}
  - caption: "In the cache, last year's folder holds 265M; this year's only 19M. The application reads this year's only, so 2025 is what can go."
    mark: {y2025: {text: 265M, tone: bad}, y2026: 19M}
```

**Task 1.** Free `/srv/data` to below 60% use. The application keeps its cache for the current year only; the shop's orders and the database backup must stay.

### What happened

`du` and `df` agreed all along, at 313M: the space was in files with names, which is the usual case. Last year's cache was 265M of it. After removing it, `df` showed `49M` used, `15%`, in a run of this lab: 313M minus 265M is 48M, and the rest is rounding.

```quiz
question: "On another server, df says /srv/data has 300M used, but du -xs /srv/data says 40M. What is the likeliest cause?"
choices:
  - text: "Space held by something with no name: a deleted file a program still has open, or files hidden under a mount point"
    correct: true
    why: "du can only count files it finds by name; df counts every block the file system has given out, named or not."
  - text: "du rounds small files down to nothing"
    why: "du counts the blocks each file uses, rounded up, so it tends to report more, not less."
  - text: "df counts the 5% reserved for root as used"
    why: "The reserve is left out of Avail, not added to Used; it can't explain 260M on a small file system."
```

```quiz
question: "Another file system is mounted on a folder under /srv/data. You want du's total for /srv/data to match what df reports for /dev/sdb1. What must du do?"
choices:
  - text: "Stay on the one file system, and skip the folder that has the other file system mounted on it"
    correct: true
    why: "du(1): -x skips directories on different file systems, so the total covers only /dev/sdb1, as df's line does."
  - text: "Count hidden files, whose names start with a dot"
    why: "du counts those anyway; the difference comes from the second file system."
  - text: "Print sizes in human units"
    why: "That changes how the numbers look, not what is counted."
```

## Part 2 — A file system out of inodes

### The idea

`/srv/spool` refuses new files, yet `df -h` shows it only 2% used. A file system can run out of two things: blocks, for the data, and inodes, one per file. `df -h` counts the first and `df -i` the second, so compare them.

**Predict.** An expired session file is a few bytes. How many inodes, and how many blocks, does deleting one give back?

### See it

```bash on:srv1
touch /srv/spool/new
df -h /srv/spool
df -i /srv/spool
```

- `touch /srv/spool/new`: tries to make an empty file, which needs one inode and no data blocks.
- `df -h /srv/spool`: the space.
- `df -i /srv/spool`: the inodes.

```text
root@srv1:~# touch /srv/spool/new
touch: cannot touch '/srv/spool/new': No space left on device
root@srv1:~# df -h /srv/spool
Filesystem      Size  Used Avail Use% Mounted on
/dev/sdb2       122M  2.1M  111M   2% /srv/spool
root@srv1:~# df -i /srv/spool
Filesystem     Inodes IUsed  IFree IUse% Mounted on
/dev/sdb2        2048  2048      0  100% /srv/spool
```

Even an empty file is refused, so blocks are not what is missing. `df -h` confirms it: 2.1M used, 111M available. `df -i` reads like `df -h`, but in inodes: `Inodes` is the total, `IUsed` and `IFree` the used and free ones, and `IUse%` the share used. All 2048 are taken, 0 free.

```show
title: "Full of inodes, not of space"
text: "Step through df -h and df -i on /srv/spool: the same file system, counted in blocks and in inodes."
simplifies: "One line of each command, before and after Task 2. The after line of df -i is from the What happened text; IFree is 2048 minus IUsed, by python3."
scene: {type: table, from: "storage-health README, Part 2 (df -h, df -i, touch)"}
tables:
  "df -h /srv/spool":
    columns: [Filesystem, Size, Used, Avail, Use%]
    rows: [[/dev/sdb2, 122M, 2.1M, 111M, 2%]]
  "df -i /srv/spool":
    columns: [Filesystem, Inodes, IUsed, IFree, IUse%]
    rows: [[/dev/sdb2, "2048", "2048", "0", 100%]]
simulate:
  - caption: "touch /srv/spool/new fails: No space left on device. Even an empty file is refused, yet df -h shows 2% used and 111M available."
    mark: {"df -h /srv/spool": {/dev/sdb2: {Use%: ok}}}
  - caption: "df -i counts the other thing a file system can run out of: all 2048 inodes are taken, 0 free. Each session file uses one, however small it is."
    mark: {"df -i /srv/spool": {/dev/sdb2: {IFree: bad, IUse%: bad}}}
  - caption: "Removing the 1993 expired sessions frees their inodes: 55 stay in use, 3%. The blocks were never the problem, and touch works again."
    tables: {"df -i /srv/spool": {set: [[/dev/sdb2, "2048", "55", "1993", 3%]]}}
    mark: {"df -i /srv/spool": {/dev/sdb2: ok}}
```

**Task 2.** Let `/srv/spool` take new files again. The web sessions that have expired can go; the active ones must stay.

### What happened

`ls /srv/spool/sessions/expired | wc -l` counted 1993 files. Once they were removed, `df -i` showed 55 inodes in use, 3%, and `touch` worked. The numbers add up: 1993 freed plus 55 left is the 2048 the file system has. The 55 are the 40 active sessions plus 15 for the folders and the file system's own use.

The expired sessions will pile up again. To stop that, one of two things has to change:

- something removes expired sessions regularly, such as a `systemd-tmpfiles` rule or a timer;
- the file system gets more inodes, which for ext4 means making it again with `mkfs.ext4 -N` (a number of inodes) or `-i` (bytes per inode).

```quiz
question: "df -h shows 2% used, but touch fails with 'No space left on device'. What do you run next?"
choices:
  - text: "df -i: the file system may be out of inodes"
    correct: true
    why: "Running out of inodes gives the same error as running out of blocks; only df -i tells them apart."
  - text: "e2fsck, because the file system is damaged"
    why: "Nothing is damaged: every inode is in use by a real file."
  - text: "tune2fs -m 0, to free the reserved blocks"
    why: "That frees blocks, and blocks aren't what is missing."
```

```quiz
question: "Expired sessions will pile up again. How do you give /srv/spool more inodes for good?"
choices:
  - text: "Make the file system again with more inodes, mkfs.ext4 -N or a smaller -i, after copying the files off"
    correct: true
    why: "ext4 fixes the inode count at mkfs (mke2fs(8) -N, -i). The other fix is to remove expired files regularly."
  - text: "tune2fs -N 8192 on the mounted file system"
    why: "tune2fs has no option to change the inode count; the number was set when the file system was made."
  - text: "Delete the active sessions too"
    why: "That frees inodes but breaks the users who are logged in; the task says they stay."
```

## Part 3 — Checking and repairing

### The idea

`/dev/sdb3` was in the server during the power cut, so its records may disagree with each other. Look before you repair: `-n` checks and changes nothing. Run it once without `-f` and once with it, and compare. Then repair it, unmounted.

### See it

```bash on:srv1
e2fsck -n /dev/sdb3
e2fsck -fn /dev/sdb3
echo $?
```

- `e2fsck -n /dev/sdb3`: a read-only check, answering "no" to every repair.
- `e2fsck -fn /dev/sdb3`: the same, but forced (`-f`): a full check even if the file system says it is clean.
- `echo $?`: prints the exit code of the command just before, here the second `e2fsck`.

```text
root@srv1:~# e2fsck -n /dev/sdb3
e2fsck 1.47.2 (1-Jan-2025)
old: clean, 17/32768 files, 13920/131072 blocks
root@srv1:~# e2fsck -fn /dev/sdb3
e2fsck 1.47.2 (1-Jan-2025)
Pass 1: Checking inodes, blocks, and sizes
Pass 2: Checking directory structure
Entry 'b.txt' in /letters (13) has deleted/unused inode 15.  Clear? no

Entry 'b.txt' in /letters (13) has an incorrect filetype (was 1, should be 0).
Fix? no

Pass 3: Checking directory connectivity
Pass 4: Checking reference counts
Pass 5: Checking group summary information
Block bitmap differences:  -9218
Fix? no

Inode bitmap differences:  -15
Fix? no


old: ********** WARNING: Filesystem still has errors **********

old: 17/32768 files (0.0% non-contiguous), 13920/131072 blocks
root@srv1:~# echo $?
4
```

Reading the first run: `old` is the label, `clean` is the file system's own claim about itself, `17/32768 files` is inodes used out of the total, and `13920/131072 blocks` is blocks used out of the total. It checked nothing else.

Reading the second run, finding by finding:

- `Entry 'b.txt' in /letters (13) has deleted/unused inode 15`: the folder `/letters`, which is inode 13, holds the name `b.txt`, and that name points to inode 15, which is not in use. `Clear? no` is the question `-n` answered.
- `incorrect filetype`: the same entry still records a file type for an inode that no longer holds a file.
- `Block bitmap differences: -9218` and `Inode bitmap differences: -15`: the **bitmaps**, ext4's maps of which blocks and inodes are taken, mark block 9218 and inode 15 as used, but nothing uses them.
- `WARNING: Filesystem still has errors` and exit code `4`: errors found and left, because `-n` fixes nothing.

```show
title: "e2fsck's five passes"
text: "Step through e2fsck on the old partition: first trusting its clean flag, then forced through all five passes."
simplifies: "Output from the README run, trimmed only of empty lines; -n answers no to every repair, so nothing is changed."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "storage-health README, Part 3 (e2fsck 1.47.2)"}
simulate:
  - caption: "Without -f, e2fsck trusts the file system's own word, clean, and checks nothing else."
    run:
      cmd: e2fsck -n /dev/sdb3
      out: |
        e2fsck 1.47.2 (1-Jan-2025)
        old: clean, 17/32768 files, 13920/131072 blocks
      hl: {clean: warn}
  - caption: "Forced with -f: pass 1 reads every inode, pass 2 every directory. The name b.txt in /letters points to inode 15, which pass 1 found unused."
    run:
      cmd: e2fsck -fn /dev/sdb3
      out: |
        e2fsck 1.47.2 (1-Jan-2025)
        Pass 1: Checking inodes, blocks, and sizes
        Pass 2: Checking directory structure
        Entry 'b.txt' in /letters (13) has deleted/unused inode 15.  Clear? no
        Entry 'b.txt' in /letters (13) has an incorrect filetype (was 1, should be 0).
        Fix? no
      hl: {"has deleted/unused inode 15": bad}
  - caption: "Passes 3 and 4 find every folder reachable from the root and every link count right."
    run:
      out: |
        Pass 3: Checking directory connectivity
        Pass 4: Checking reference counts
      hl: {"Pass 3": ok, "Pass 4": ok}
  - caption: "Pass 5 compares the maps of used blocks and inodes (bitmaps) with what it counted: block 9218 and inode 15 are marked used, but nothing uses them. All from one wiped inode."
    run:
      out: |
        Pass 5: Checking group summary information
        Block bitmap differences:  -9218
        Fix? no
        Inode bitmap differences:  -15
        Fix? no
      hl: {"-9218": bad, "-15": bad}
  - caption: "Errors found and left, because -n fixes nothing: exit code 4, errors left uncorrected (e2fsck(8))."
    run:
      out: |
        old: ********** WARNING: Filesystem still has errors **********
        old: 17/32768 files (0.0% non-contiguous), 13920/131072 blocks
  - caption: "echo $? prints the exit code of the e2fsck just before."
    run:
      cmd: echo $?
      out: "4"
      hl: {"4": bad}
```

**Predict.** `e2fsck -fn` found an entry `b.txt` that points to a deleted inode. After the repair, will `b.txt` be in `/srv/old/letters`?

**Task 3.** Repair `/dev/sdb3` so that `e2fsck -fn` finds nothing, then mount it read-only on `/srv/old` and see what survived. Unmount it again when you are done.

### What happened

Without `-f`, `e2fsck` trusted the file system's own word that it was clean and checked nothing. A file system marks itself clean when it is unmounted, and damage it doesn't know about stays hidden. That is why the check after a crash or a hardware fault is `-f`.

The repair, `e2fsck -fy`, did four things:

- it cleared the entry `b.txt`;
- it freed block 9218 and inode 15;
- it corrected the free counts;
- it ended with `***** FILE SYSTEM WAS MODIFIED *****` and exit code `1`, errors fixed.

A second `e2fsck -fn` exited `0`, nothing wrong. Mounted afterwards, `/srv/old/letters` held `a.txt`, `c.txt` and `d.txt`. `b.txt`'s inode had been wiped, so its contents were gone; `e2fsck` only removed the name that pointed nowhere.

The tools also guard against running on a mounted file system. Run on a mounted file system, `e2fsck -fn` starts with `Warning!  /dev/sdb3 is mounted.`; `xfs_repair -n` refuses outright: `xfs_repair: /dev/sdc1 contains a mounted and writable filesystem`. Unmounted, `xfs_repair -n /dev/sdc1` walks its seven phases and ends `No modify flag set, skipping filesystem flush and exiting.`

```quiz
question: "e2fsck -n /dev/sdb3 said 'clean' and exited 0, but e2fsck -fn found errors. Why?"
choices:
  - text: "Without -f, e2fsck trusts the file system's own clean flag and checks nothing"
    correct: true
    why: "A file system marks itself clean when it is unmounted; damage it doesn't know of stays hidden until -f forces a full check (e2fsck(8))."
  - text: "-n hides errors unless -f is added"
    why: "-n only answers no to every repair; the difference is -f."
  - text: "The power cut happened between the two runs"
    why: "Nothing wrote to the unmounted partition between them; the first run didn't look."
```

```quiz
question: "A nightly script runs e2fsck -fn on an unmounted file system and gets exit code 4. e2fsck's codes are 0 nothing wrong, 1 errors fixed, 4 errors left uncorrected, 8 operational error, added together. What should the script report?"
choices:
  - text: "Errors were found and left uncorrected, as -n changes nothing: the file system needs a repair"
    correct: true
    why: "e2fsck(8): 4 is 'file system errors left uncorrected'. In this lab the -fy repair then exited 1, errors corrected, and a second -fn exited 0."
  - text: "Four errors were found"
    why: "The exit code is a sum of flags, not a count."
  - text: "e2fsck couldn't open the device"
    why: "That would be 8, an operational error."
```

```quiz
question: "Why must e2fsck run on an unmounted file system?"
choices:
  - text: "A mounted one keeps changing under the check, and a repair would write records the kernel is also writing"
    correct: true
    why: "That is why e2fsck warns 'is mounted' and xfs_repair refuses a mounted, writable file system outright."
  - text: "e2fsck can't read a mounted device"
    why: "It can read it, and -n even runs, with a warning; what is unsafe is the result and any repair."
  - text: "Mounting locks the superblock"
    why: "There is no such lock; the danger is two writers with different pictures of the same records."
```

## Part 4 — Reserved blocks

### The idea

`mkfs.ext4` keeps back 5% of the blocks for root. Then a full disk still leaves root room to log in and clean up. On a large data file system that nobody logs in on, 5% is a lot of space to keep back. `tune2fs` changes the reserve, even on a mounted file system.

**Predict.** The file system has 409600 blocks of 1 KiB, with 20480 reserved. How much more will `df -h` show as available after you reserve 1%?

### See it

```bash on:srv1
tune2fs -l /dev/sdb1 | grep -E "^(Block count|Reserved block count|Mount count|Maximum mount count|Check interval)"
```

- `tune2fs -l /dev/sdb1`: lists the settings in the file system's superblock, many lines.
- `| grep -E "^(…)"`: keeps only the lines that start with one of the five names between the brackets.

```text
root@srv1:~# tune2fs -l /dev/sdb1 | grep -E "^(Block count|Reserved block count|Mount count|Maximum mount count|Check interval)"
Block count:              409600
Reserved block count:     20480
Mount count:              1
Maximum mount count:      -1
Check interval:           0 (<none>)
```

| Line | Meaning |
|---|---|
| `Block count` | the file system's size in blocks: 409600 blocks of 1 KiB, the 400 MiB partition |
| `Reserved block count` | blocks only root may use: 20480, which is 5% |
| `Mount count` | how often it was mounted since the last check |
| `Maximum mount count` | after how many mounts a check is due at boot |
| `Check interval` | after how long a check is due at boot |

```show
title: "Where df's Avail goes"
text: "Step through the data file system's blocks: used, reserved for root, and available to everyone else."
simplifies: "The numbers are from the lab, rounded to MiB; ext4's own tables are left out."
stage:
  nodes:
    fs: {at: [60, 130], icon: "📂", label: "/srv/data 400 MiB"}
    used: {at: [320, 40], icon: "📦", label: "used"}
    res: {at: [320, 130], icon: "🔒", label: "reserved for root"}
    avail: {at: [320, 220], icon: "⬜", label: "Avail"}
  links:
    - fs-used
    - fs-res
    - fs-avail
tables:
  "blocks":
    columns: [part, before, after]
    rows: []
simulate:
  - caption: "5% reserved: 20480 blocks of 1 KiB, 20 MiB, which only root can use."
    tables: {"blocks": {set: [[reserved, "20480", ""]]}}
  - caption: "tune2fs -m 1: 4096 blocks, 4 MiB. Nothing moves; the superblock's number changes."
    tables: {"blocks": {set: [[reserved, "20480", "4096"]]}}
  - caption: "df's Avail grows by the difference, 16 MiB: from 293M to 309M in a run of this lab. Nothing was deleted; the space was only handed from root's reserve to everyone."
    tables: {"blocks": {set: [[reserved, "20480", "4096"], [Avail, "293M", "309M"]]}}
```

**Task 4.** Reserve 1% of the data file system's blocks for root.

### What happened

`tune2fs -m 1 /dev/sdb1` printed `Setting reserved blocks percentage to 1% (4096 blocks)`. `df -h` showed 16 MiB more available at once, though nothing was deleted: 20480 minus 4096 is 16384 blocks of 1 KiB, 16 MiB.

The other lines say when this file system is checked automatically. `Maximum mount count: -1` and `Check interval: 0` mean never, by count or by time: Debian's `/etc/mke2fs.conf` sets `enable_periodic_fsck = 0`. `tune2fs -c` (mounts) and `-i` (time) would turn those checks on.

```quiz
question: "After tune2fs -m 1, df showed 16 MiB more available, though nothing was deleted. Why?"
choices:
  - text: "Avail leaves out the blocks reserved for root; the reserve shrank from 20480 to 4096 blocks"
    correct: true
    why: "df's Avail is what ordinary users can still write. 16384 fewer reserved blocks of 1 KiB is 16 MiB more for them."
  - text: "tune2fs compacted the files"
    why: "tune2fs only changes settings in the superblock; it moves no data."
  - text: "The file system grew"
    why: "Block count is 409600 before and after; only the reserve changed."
```

```quiz
question: "tune2fs -l shows Maximum mount count -1 and Check interval 0. What does that mean?"
choices:
  - text: "The file system is never checked automatically at boot by mount count or by time"
    correct: true
    why: "Debian's /etc/mke2fs.conf sets enable_periodic_fsck = 0; tune2fs -c and -i would turn the checks on."
  - text: "It is checked at every boot"
    why: "Checking at every mount would be a maximum mount count of 1."
  - text: "The file system has errors and is due for a check"
    why: "These are schedule settings, not state; e2fsck reports errors."
```

## Part 5 — Which disk is busy

### The idea

The server is slow while the backup runs. `iostat -x` shows which disk is doing the work. On `srv1` it names the disks the way the VM's kernel does (`loop0`, `loop1`, `vda`), not `sdb` and `sdc`. So you need a second step: match the kernel's name to the lab's name.

Each disk has a **device number**, two numbers written `7:1`: the first says which driver handles it (7 is the loop driver), the second which of its disks. The same number shows in `/proc/diskstats` and in `ls -l /dev/sdc`, so it links the two names.

**Predict.** `iostat` lists the VM's devices by kernel name. Which two pieces of information let you match a `loopN` line to `/dev/sdb` or `/dev/sdc`?

### See it

```bash on:srv1
iostat -x 1 2
pyite-disks list
```

- `iostat -x 1 2`: extended statistics (`-x`), every 1 second, 2 reports. The first report covers the time since the VM booted (iostat(1)); the second covers the last second, which is the one to read.
- `pyite-disks list`: the lab's own tool; one line per lab disk.

```text
root@srv1:~# iostat -x 1 2
...
Device            r/s     rkB/s   rrqm/s  %rrqm r_await rareq-sz     w/s     wkB/s ...  %util
loop0            0.00      0.00     0.00   0.00    0.00     0.00   17.00   8704.00 ...   0.00
loop1           32.00  16384.00     0.00   0.00    0.28   512.00    0.00      0.00 ...   0.20
...
vda              0.00      0.00     0.00   0.00    0.00     0.00    0.00      0.00 ...   0.00
root@srv1:~# pyite-disks list
sdb loop0 /var/lib/pyite-disks/nf-lst--storage-health-srv1/sdb.img
sdc loop1 /var/lib/pyite-disks/nf-lst--storage-health-srv1/sdc.img
```

Reading `iostat` (the `...` stand for lines and columns left out here): `loop1` reads 32 times a second (`r/s`), 512 kilobytes each time (`rareq-sz`), which is the 16384 kilobytes a second in `rkB/s`. Each read waits 0.28 ms (`r_await`), and the disk is busy 0.20% of the time (`%util`). `rrqm/s` and `%rrqm` count reads the kernel merged into one; there are none. `loop0` only writes.

Reading `pyite-disks list`: the lab's name, the kernel's loop device, and the image file in the VM that holds the disk.

That run was taken while another lab was writing too, which is why `loop0` shows writes; yours shows whatever the VM is doing at the time.

```show
title: "From iostat's name to the lab's disk"
text: "Step through matching iostat's busy line to the lab's /dev name."
simplifies: "iostat's second report, trimmed to four columns and two lines; the other loop devices and vda are left out. In that run another lab was writing to loop0."
scene:
  type: table
  from: "storage-health README, Part 5 (iostat -x 1 2, pyite-disks list)"
  refs: {"pyite-disks list": {loop: "iostat -x"}}
tables:
  "iostat -x":
    columns: [Device, r/s, rkB/s, w/s, "%util"]
    rows: [[loop0, "0.00", "0.00", "17.00", "0.00"], [loop1, "32.00", "16384.00", "0.00", "0.20"]]
  "pyite-disks list":
    columns: [lab disk, loop]
    rows: []
simulate:
  - caption: "iostat reads the kernel's counters, so it names the VM's devices: loop1 reads 32 times a second, 16384 kB a second. That is the backup."
    mark: {"iostat -x": {loop1: {r/s: warn, rkB/s: warn}}}
  - caption: "pyite-disks list says which loop device stands behind each lab disk: sdb is loop0, sdc is loop1."
    tables: {"pyite-disks list": {set: [[sdb, loop0], [sdc, loop1]]}}
  - caption: "So the busy loop1 is /dev/sdc: the backup reads /dev/sdc. %util stays at 0.20%, because the image file sits in the VM's memory cache."
    mark: {"pyite-disks list": {sdc: ok}, "iostat -x": {loop1: ok}}
```

**Task 5.** Write both names of the disk the backup keeps busy into `/root/answers/busy`: first the kernel's name for it, as `iostat` shows it on your `srv1` (a `loopN`), then its `/dev` name (`sdb` or `sdc`).

Which loop device stands behind which lab disk depends on what else the VM was doing when the lab started, so read both names from your own output. Type the line yourself, with your two names in place of `LOOP` and `DISK`: `echo "LOOP DISK" > /root/answers/busy`. The check asks `pyite-disks` which loop device the busy disk is and compares.

### What happened

The busy line was a loop device, and its device number led to a `/dev` name. `iostat -x sdb sdc 1 2` gives the same numbers under the lab's names.

`%util` stayed below 1% here. The backup reads in short bursts from a disk that is an image file in the VM's memory cache, so it is fast. On a real server, a disk near 100% `%util` with long `r_await` is one that can't keep up.

```quiz
question: "Why does iostat on srv1 list loop devices of other labs and the VM's own disk vda?"
choices:
  - text: "It reads /proc/diskstats, which belongs to the kernel, and every lab container shares the VM's kernel"
    correct: true
    why: "The container has its own /dev but not its own kernel; kernel statistics cover every device the VM has."
  - text: "The lab gives srv1 access to every disk on the VM"
    why: "The VM's disks are taken out of srv1's /dev; seeing their statistics is not access."
  - text: "iostat scans the network for disks"
    why: "iostat reads only local kernel files."
```

```quiz
question: "On a real server, iostat -x shows a disk at 98% %util with r_await at 40 ms. What does that tell you?"
choices:
  - text: "The disk is busy nearly all the time and requests wait long for it: it can't keep up"
    correct: true
    why: "%util is the share of time the device had requests in progress; a long r_await is reads queuing behind each other."
  - text: "The disk is 98% full"
    why: "%util is time busy, not space used; df reports space."
  - text: "Nothing: 98% is normal for an idle disk"
    why: "An idle disk is near 0%, as most lines on srv1 were."
```

## Verify

```console
labctl check storage-health
```

The **Checks** panel runs the same checks.

## Security lens

- A full file system is a denial of service: logs stop, databases refuse writes, logins can fail. Alert on `df -h` and `df -i` well before 100%, not at it.
- The 5% reserved for root is what lets an administrator log in and clean up a full root file system. Lower it on data file systems, not on `/`.
- `e2fsck -y` on a damaged file system repairs by deleting what it can't fix. On data that matters, copy the partition first (`dd` to an image) and repair the copy.

## Further consideration

1. A log file grows by 1 GiB a day on `/srv/data`. Which do you watch, `df` or `du`, and what would you automate?
2. Why does `e2fsck` default to trusting the "clean" flag, when the lab showed that can hide damage?

## Reference

- [df(1)](https://man7.org/linux/man-pages/man1/df.1.html) and [du(1)](https://man7.org/linux/man-pages/man1/du.1.html): `-h`, `-i`, `-x`, `--max-depth` (Parts 1 and 2)
- [mke2fs(8)](https://man7.org/linux/man-pages/man8/mke2fs.8.html): `-N` and `-i` for the number of inodes, `-T` and the "small" type for file systems under 512 MiB, the 5% reserved blocks; [mke2fs.conf(5)](https://man7.org/linux/man-pages/man5/mke2fs.conf.5.html): `enable_periodic_fsck` (Concepts, Parts 2 and 4)
- [e2fsck(8)](https://man7.org/linux/man-pages/man8/e2fsck.8.html): `-n`, `-f`, `-y`, `-p`, the passes and the exit codes (Concepts, Part 3)
- [xfs_repair(8)](https://man7.org/linux/man-pages/man8/xfs_repair.8.html): `-n`, its phases, and refusing a mounted file system (Part 3)
- [debugfs(8)](https://man7.org/linux/man-pages/man8/debugfs.8.html): `clri`, which the lab's setup used to wipe one inode, as a crash can (What's real here, Part 3)
- [tune2fs(8)](https://man7.org/linux/man-pages/man8/tune2fs.8.html): `-l`, `-m`, `-c` and `-i` (Part 4)
- [iostat(1)](https://man7.org/linux/man-pages/man1/iostat.1.html): `-x`, the interval and count, the first report since boot, the columns `r/s`, `rkB/s`, `r_await` and `%util` (Concepts, Part 5)
- [proc(5)](https://man7.org/linux/man-pages/man5/proc.5.html): `/proc/diskstats` (Concepts, Part 5)
- [systemd-tmpfiles(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-tmpfiles.html): removing old files on a schedule (Part 2)
- [smartctl(8)](https://manpages.debian.org/trixie/smartmontools/smartctl.8.en.html): the SMART health records of real drives, which an image file doesn't have (What's real here)
- Measured on `srv1`: every output above (all Parts)
