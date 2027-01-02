# Mounting by hand and from fstab

## Introduction

**What it is and the problem it solves.** The reading `storage-primer` tells how Unix put every disk into one tree of folders, and why that tree hides which disk a path is on. `storage-disks-filesystems` made `srv1`'s new file systems, but a file system is reachable only once it is **mounted**: attached at a directory of that tree. Mounts made by hand are gone after a restart, so a server also needs a written list of what to mount where, the file `/etc/fstab`.

**Where it came from.** Mounting is as old as Unix manuals. The First Edition of 1971 already has a mount command that takes a device and an existing directory, and describes its purpose as announcing that a removable file system is now there ([mount(1), First Edition](https://man.cat-v.org/unix-1st/1/mount)). You type the same two things, in the same order, in Part 1.

**The fstab format** goes back to a file in 4.0BSD, the Berkeley version of Unix ([fstab(5), Debian 13](https://manpages.debian.org/trixie/mount/fstab.5.en.html)).

**Where this lab fits.** It is lab 3 of the series `storage-disks`. It mounts the file systems of `storage-disks-filesystems`, and `storage-disks-swap` then adds swap to the same fstab. Later labs lean on it: `storage-lvm-volumes` mounts a volume from fstab, and `storage-network-nfs` mounts a network share the same way.

## Before you start

- `storage-disks-filesystems`: labels and universally unique identifiers (UUIDs), and `blkid`. It also made the file systems you mount here.
- The reading `storage-primer`: mounting. It explains it in more depth; this lab gives the short version the tasks need.
- From the users and permissions module: file permissions, and the set-user-ID bit, which makes a program run with its owner's rights.
- From the processes and systemd module: a unit is systemd's description of one thing it starts and watches.

## Scenario

`srv1`'s new file systems exist, but nobody can use them yet: a file system is reachable only once it is mounted somewhere in the tree. The office wants:

- the data on `/srv/data`;
- the logs on `/srv/logs`;
- last year's archive on `/srv/archive`, where nothing can change it;
- the website, which lives in a folder of the data disk, also at `/var/www`, where the web server looks.

All of it must come back by itself after a restart.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

`srv1` is a lab container that runs systemd as its first process, as a real server does. Open a terminal on it from the topology; you are `root`.

The disks are as lab 2 of this series (file systems, labels and UUIDs) left them: ext4 `data` on `/dev/sdb1`, XFS `logs` on `/dev/sdb3`, File Allocation Table (FAT) `CAMERA` on `/dev/sdc1` and the ext4 copy `archive` on `/dev/sdc2`.

## Concepts for this lab

### One tree, many file systems

Linux shows every file system, on any disk, somewhere in one tree that starts at `/`. A path such as `/srv/data/report.txt` doesn't say which disk it is on.

**Mounting** attaches a file system at a directory, called its **mount point**. From then on, every path below that directory is looked up in the mounted file system. It is like a door in a wall: the folder `/srv/data` becomes the entrance to another disk. Whatever the directory held before is hidden, not deleted, until the file system is unmounted. `findmnt` prints the tree; `findmnt /srv/data` shows one mount point.

The other way would be to give every disk a name of its own and make people use it, as with drive letters. Then each program and each script has to know which disk a file is on, and moving the data to a bigger disk breaks them all. With one tree, the path stays the same and only the mount changes. The office can move its data to a new disk next year, and nobody has to learn a new address.

### /etc/fstab

Typing mounts by hand after every start is slow, and one day somebody forgets one. A written list solves that, and it does a second job: it is the one place where you can read what belongs where on this server. Programs only read it. Keeping it right is the administrator's job, which is why this lab spends time on testing each new line.

`/etc/fstab` lists what to mount, one line per file system and six fields separated by spaces:

| Field | Example | Meaning |
|---|---|---|
| 1 what | `UUID=5ed0f080-...`, `LABEL=archive`, `/dev/sdb1` | the file system, by its UUID, label or device |
| 2 where | `/srv/data` | the mount point (`none` for swap) |
| 3 type | `ext4`, `xfs`, `vfat`, `none` | the file system's type |
| 4 options | `defaults`, `ro,noexec` | how to mount it |
| 5 dump | `0` | for the old `dump` backup tool; `0` |
| 6 pass | `2` | the order of the file system check, `fsck`, at boot: `1` for `/`, `2` for the rest, `0` none |

Name a file system by its UUID or label, not by `/dev/sdb1`: kernel names follow the order disks are found, and adding a disk can shift them.

The last two fields look odd until you know who reads them. The fifth is for the old backup program and nothing else. The sixth lets the checks at boot be put in order: the root file system first, then the rest (the manual page gives no reason for this order). File systems on different disks can be checked at the same time, while those on one disk wait for each other ([fstab(5), Debian 13](https://manpages.debian.org/trixie/mount/fstab.5.en.html)).

`mount -a` mounts every fstab line that isn't mounted yet, and `mount DIR` mounts one line by its mount point. `findmnt --verify` reads fstab and reports lines it can't make sense of, without mounting anything.

### What's real here

The disks are lab 1's stand-ins: image files in the lab's virtual machine, attached as loop devices (a loop device makes a file look like a disk) and named `/dev/sdb` and `/dev/sdc`. The file systems on them are real (lab 2), and so are the mounts: `mount`, `findmnt` and the kernel behave exactly as on any Debian server.

`srv1`'s own root file system is the container's, built from image layers, not a disk partition.

One thing differs, and it concerns restarts. At boot, systemd turns each fstab line into a **mount unit**, named after its mount point (`/srv/data` becomes `srv-data.mount`), and mounts it once its device has appeared.

On a real server, udev, the service that reports devices as they appear, tells systemd that `/dev/sdb1` is there. A container has no udev, so systemd in `srv1` would wait for the device until it gave up. So in this lab you mount the fstab lines with `mount -a`, which reads fstab itself, where a real server would mount them at boot. The lines are the same ones a real server boots from; lab `storage-network-nfs` shows mount units at work on network shares, which need no udev.

Why turn the lines into units at all? The first program at boot already knows how to start things in order, wait for what they need and report what failed. As units, mounts get all of that. A database can wait for its disk in the same way as it waits for the network. The file itself keeps its place: for mounts that people manage, systemd's manual recommends fstab over units written by hand ([systemd.mount(5), Debian 13](https://manpages.debian.org/trixie/systemd/systemd.mount.5.en.html)).

<details class="deeper"><summary>Going deeper: what systemd does with an fstab line</summary>

A small program called a generator runs early at boot, reads fstab and writes one unit per line. It runs again whenever systemd is told to reload its configuration. So after an edit, systemd goes on working from the old version until that reload.

Not every field keeps its old meaning. The sixth becomes a plain yes or no: checked or not checked. The order in the numbers is dropped, except that a root file system that is checked still comes before all others ([systemd-fstab-generator(8), Debian 13](https://manpages.debian.org/trixie/systemd/systemd-fstab-generator.8.en.html)).

Normally the boot requires the mounts on local disks: they belong to a step called local-fs.target, and the boot waits for that step. A line with the nofail option is only wanted. The boot tries it, doesn't wait, and carries on if it fails.

</details>

### Options worth knowing

| Option | Effect |
|---|---|
| `ro` / `rw` | read-only / read-write |
| `nosuid` | set-user-ID and set-group-ID bits on files here are ignored |
| `nodev` | device files here can't be opened |
| `noexec` | programs here can't be run |
| `noauto` | `mount -a` and boot skip the line; mount it by hand |
| `nofail` | boot doesn't wait for, or fail on, this line |
| `bind` | mount a folder again at another place |

`defaults` is `rw,suid,dev,exec,auto,nouser,async`.

Why would you want a file system to ignore its own files' permissions? Because those permissions are only as trustworthy as whoever wrote them. Think of a memory stick prepared on somebody's laptop, where that person is root. They can put a program on it that belongs to root and carries the set-user-ID bit, so that it runs as root for anyone who starts it. They can also make a device file that opens your disk directly.

The options for set-user-ID bits and device files switch both tricks off for the whole file system. You can see that this is their role in another option: when a line in fstab allows ordinary users to mount something, all three restrictions are turned on by themselves ([mount(8), Debian 13](https://manpages.debian.org/trixie/mount/mount.8.en.html)).

The option against running programs has a less obvious purpose. FreeBSD's manual describes it as useful for a server that stores programs for a different kind of processor, and says that it was not designed as a security feature ([mount(8), FreeBSD](https://man.freebsd.org/cgi/man.cgi?query=mount&sektion=8)). It still helps, as one layer among several. The Security lens shows a way around it.

## Part 1 — Mounting by hand

### The idea

A mount by hand is the quickest way to reach a file system, and the way to try one out before making it permanent. `mount DEVICE DIRECTORY` attaches a file system until it is unmounted or the server restarts. The directory must exist first. You don't need to tell `mount` the type: it reads it from the device, as `blkid` does.

**Predict.** `/srv/data` will be a new, empty folder on the root file system. After the mount, what will `ls /srv/data` list, and from which file system?

### See it

```show
title: "What a mount changes"
text: "Step through mounting and unmounting /srv/data: the same path, two different file systems."
simplifies: "Only the folders on the way to /srv/data are drawn. In a container the root file system is an overlay of image layers."
scene:
  type: tree
  from: "storage-disks-mounts README, Task 1 (mkdir, mount, findmnt, ls)"
  nodes:
    - {id: root, label: "/"}
    - {id: srv, parent: root, label: srv/}
    - {id: data, parent: srv, label: data/, hidden: true}
    - {id: lf, parent: data, label: lost+found/, hidden: true}
simulate:
  - caption: "mkdir -p /srv/data makes an empty folder on the root file system."
    add: [data]
    mark: {data: {text: empty, tone: muted}}
  - caption: "mount /dev/sdb1 /srv/data: findmnt now shows /dev/sdb1, ext4, rw,relatime on /srv/data, and ls lists that file system's only entry, lost+found."
    add: [lf]
    mark: {data: {text: "/dev/sdb1 ext4", tone: info}, lf: {text: made by mkfs.ext4, tone: info}}
  - caption: "Nothing was copied: the path simply leads into another file system. umount /srv/data detaches it, and the empty folder underneath shows again."
    del: [lf]
    mark: {data: {text: empty, tone: muted}}
```

**Task 1.** Make `/srv/data` and mount the data file system on it.

| Command | What it does |
|---|---|
| `mkdir -p /srv/data` | make the folder; `-p` makes any missing parent folders and doesn't complain if it already exists |
| `mount /dev/sdb1 /srv/data` | attach the file system on `/dev/sdb1` at `/srv/data` |
| `findmnt /srv/data` | show what is mounted there |
| `ls /srv/data` | list what the path now leads to |

```bash on:srv1
mkdir -p /srv/data
mount /dev/sdb1 /srv/data
findmnt /srv/data
ls /srv/data
```

```text
root@srv1:~# mkdir -p /srv/data
root@srv1:~# mount /dev/sdb1 /srv/data
root@srv1:~# findmnt /srv/data
TARGET    SOURCE    FSTYPE OPTIONS
/srv/data /dev/sdb1 ext4   rw,relatime
root@srv1:~# ls /srv/data
lost+found
```

Reading `findmnt`: `TARGET` is the mount point, `SOURCE` the device, `FSTYPE` the type `mount` found, and `OPTIONS` how it is mounted. `rw` is read-write. `relatime` is a default that limits how often reading a file updates its last-access time.

That last default is a compromise. Unix notes when each file was last read. It sounds harmless, but it means that every read causes a write. A web server that only reads its pages would keep the disk busy with notes about reading them.

Switching the notes off completely upset some programs, such as mail readers that compare the time of reading with the time of the last change to see whether there is new mail. The compromise writes the note only when it would tell such a program something new ([LWN, "Once upon atime", 2007](https://lwn.net/Articles/244829/)). A note older than a day is refreshed as well ([mount(8), Debian 13](https://manpages.debian.org/trixie/mount/mount.8.en.html)).

<details class="deeper"><summary>Going deeper: when the access-time compromise arrived</summary>

**The access-time compromise** came to Linux as an option in version 2.6.20 ([LWN, "Once upon atime", 2007](https://lwn.net/Articles/244829/)). Since 2.6.30 it is the default ([mount(8), Debian 13](https://manpages.debian.org/trixie/mount/mount.8.en.html)).

</details>

`lost+found` is where `e2fsck` puts files it finds without a name; `mkfs.ext4` makes it.

### What happened

`/srv/data` was an empty folder on the root file system. After the mount, the same path led into the ext4 file system on `/dev/sdb1`, and `ls` listed that file system's only entry, `lost+found`. Nothing was copied: the path now simply leads somewhere else.

`umount /srv/data` detaches it again, but only when nothing uses it. A shell whose current directory is inside it is enough:

```text
root@srv1:/srv/data# umount /srv/data
umount: /srv/data: target is busy.
```

The refusal protects whoever is inside. A program with an open file expects to go on reading and writing it, and a file system that vanished underneath would leave it with nothing to write to. So the way out is to find who is still there and let them finish. It may be nothing more than a forgotten shell, as here.

```quiz
question: "/srv/data already held two files before you mounted /dev/sdb1 on it. Where are they now?"
choices:
  - text: "Still on the root file system, hidden under the mount; umount /srv/data shows them again"
    correct: true
    why: "A mount covers the folder: the path now leads into sdb1's root, and the files underneath are untouched."
  - text: "Moved into lost+found on the data file system"
    why: "Mounting copies and moves nothing. lost+found is where e2fsck puts files it finds without a name."
  - text: "Deleted by the mount"
    why: "Nothing is written to the root file system; the files come back after umount."
```

## Part 2 — Mounting from fstab by UUID

### The idea

A hand mount is gone after a restart. An fstab line makes it permanent: it is the server's written list of what to mount where.

That difference is also useful in the other direction. A wrong mount by hand does no lasting harm, because the next start forgets it. A wrong line in fstab is repeated at every start, at the very moment when you can't yet log in to correct it. This is why the task mounts from the file while the server is running: the line gets its first real test when a mistake is still cheap.

Task 2 builds each line with one `echo`, so you never copy a long UUID by hand:

| Piece | Meaning |
|---|---|
| `blkid -s UUID -o value /dev/sdb1` | print just the UUID: `-s UUID` shows only that tag, `-o value` prints its value without the name |
| `$( ... )` | the shell runs the command inside and puts its output in its place, so the line reads `UUID=5ed0f080-...` |
| `>> /etc/fstab` | add the line at the end of the file. A single `>` would replace the whole file |
| `mount -a` | mount every fstab line not yet mounted |
| `findmnt --verify` | check fstab for mistakes without mounting anything |
| `findmnt --real -o TARGET,SOURCE,FSTYPE` | list only real file systems (not the kernel's pseudo file systems), with three columns; `grep srv` keeps the lines that contain `srv` |

**Predict.** After `umount /srv/data`, `mount -a` reads all of `/etc/fstab`. Which of its lines will it mount, and which will it leave alone?

### See it

```show
title: "What mount -a does with fstab"
text: "Step through mount -a reading /etc/fstab: each UUID= line is matched to a device, and the lines not yet mounted are mounted."
simplifies: "The image's own comment line in fstab is left out; the rows are from a throwaway run of this lab, so the UUIDs differ from the README's. mount -a also skips noauto and swap lines; there are none."
scene:
  type: table
  from: "throwaway run of storage-disks-mounts (/etc/fstab, blkid, findmnt --real) on pyite/linux"
  refs: {"/etc/fstab": {device: "findmnt --real"}}
tables:
  "/etc/fstab":
    columns: [what, mount point, type, device]
    rows:
      - ["UUID=0d63c514-...", /srv/data, ext4, ""]
      - ["UUID=c136fed9-...", /srv/logs, xfs, ""]
  "findmnt --real":
    columns: [SOURCE, TARGET, FSTYPE]
    rows: []
simulate:
  - caption: "After Task 2, fstab holds two lines you added, each naming a file system by its UUID. umount /srv/data left nothing mounted on either point."
  - caption: "For each UUID= line, mount asks the block-ID library (libblkid) which device carries that UUID: blkid -s UUID shows 0d63c514-... on /dev/sdb1 and c136fed9-... on /dev/sdb3."
    tables: {"/etc/fstab": {set: [["UUID=0d63c514-...", /srv/data, ext4, /dev/sdb1], ["UUID=c136fed9-...", /srv/logs, xfs, /dev/sdb3]]}}
    mark: {"/etc/fstab": {"UUID=0d63c514-...": {device: info}, "UUID=c136fed9-...": {device: info}}}
  - caption: "Neither point is in use, so both are mounted: findmnt --real lists them. A line already mounted is skipped, which makes mount -a safe to run again."
    tables: {"findmnt --real": {set: [[/dev/sdb1, /srv/data, ext4], [/dev/sdb3, /srv/logs, xfs]]}}
    mark: {"findmnt --real": {/dev/sdb1: ok, /dev/sdb3: ok}}
```

**Task 2.** Add fstab lines for `data` on `/srv/data` and `logs` on `/srv/logs`, by UUID, with `defaults`, dump `0` and pass `2`. Then unmount `/srv/data`, make `/srv/logs`, and mount everything from fstab:

```bash on:srv1
mkdir -p /srv/logs
echo "UUID=$(blkid -s UUID -o value /dev/sdb1)  /srv/data  ext4  defaults  0 2" >> /etc/fstab
echo "UUID=$(blkid -s UUID -o value /dev/sdb3)  /srv/logs  xfs   defaults  0 2" >> /etc/fstab
umount /srv/data
mount -a
findmnt --verify
findmnt --real -o TARGET,SOURCE,FSTYPE | grep srv
```

```text
root@srv1:~# mkdir -p /srv/logs
root@srv1:~# echo "UUID=$(blkid -s UUID -o value /dev/sdb1)  /srv/data  ext4  defaults  0 2" >> /etc/fstab
root@srv1:~# echo "UUID=$(blkid -s UUID -o value /dev/sdb3)  /srv/logs  xfs   defaults  0 2" >> /etc/fstab
root@srv1:~# umount /srv/data
root@srv1:~# mount -a
root@srv1:~# findmnt --verify
   [W] your fstab has been modified, but systemd still uses the old version;
       use 'systemctl daemon-reload' to reload

0 parse errors, 0 errors, 1 warning
root@srv1:~# findmnt --real -o TARGET,SOURCE,FSTYPE | grep srv
/srv/data        /dev/sdb1    ext4
/srv/logs        /dev/sdb3    xfs
```

Reading the output: the `echo` lines print nothing, because their output went into the file. `mount -a` prints nothing when all goes well. `findmnt --verify` reports one warning and no errors, and `findmnt --real` lists the two new mounts.

### What happened

`mount -a` found the two lines not yet mounted and mounted them; `findmnt` shows `/dev/sdb1` and `/dev/sdb3`, found by their UUIDs. `findmnt --verify` found nothing wrong with the lines, and warned that systemd hasn't read the new fstab yet: `systemctl daemon-reload` makes it regenerate its mount units. systemd still knows about the mounts, from the kernel: `systemctl list-units --type=mount` lists `srv-data.mount` and `srv-logs.mount` as `active mounted`.

A line with a mistake is what `--verify` is for. With an added line `UUID=0000-bad  /srv/nothere  ext4  defaults  0 2`, a run of this lab printed:

```text
/srv/nothere
   [E] unreachable on boot required target: No such file or directory
   [E] unreachable on boot required source: UUID=0000-bad
```

and `mount -a` said `mount: /srv/nothere: can't find UUID=0000-bad.` On a real server that line would stop the next boot.

```quiz
question: "What is the sixth field of an fstab line, the 2 in `defaults  0 2`, for?"
choices:
  - text: "The order in which fsck checks file systems at boot: 1 for the root, 2 for the others, 0 for none"
    correct: true
    why: "fstab(5) calls it fs_passno; the fifth field, 0 here, is fs_freq, used by the old dump backup program."
  - text: "How many seconds to wait for the device at boot"
    why: "fstab has no such field; systemd takes waits from the x-systemd.device-timeout= option."
  - text: "The priority of the mount, as for swap"
    why: "Swap priority is the pri= option in the fourth field."
```

```quiz
question: "Why did Task 2 use UUID= rather than /dev/sdb1 in fstab?"
choices:
  - text: "The UUID belongs to the file system, so the line still finds it if the disk comes up under another name"
    correct: true
    why: "fstab(5): adding or removing a disk can change device names, but not a file system's label or UUID, so tags make the system more robust."
  - text: "mount can't read device names from fstab"
    why: "A device path is valid in fstab; it is only fragile."
  - text: "The UUID makes the mount faster"
    why: "It costs a lookup if anything; the reason is that it names the right file system."
```

## Part 3 — A locked-down, read-only mount by label

### The idea

The archive is last year's data: nothing should change it, and nothing on it should run. Mount options set those rules for the whole file system at once, whatever the files' own permissions say:

- `ro` makes it read-only;
- `nosuid`, `nodev` and `noexec` make sure a file on it can't become a way in (the options table in Concepts says what each one stops).

The disk itself could take the writes. You refuse them because of what the data is.

<details class="deeper"><summary>Going deeper: read-only mounts in early Unix</summary>

**Read-only mounts** are an old wish too. The Sixth Edition of Unix could already mount read-only, for write-protected disks and magnetic tape. Its manual says that such media had to be mounted that way, or errors would follow, because even reading a file updates its access time ([mount(8), Sixth Edition](https://man.cat-v.org/unix-6th/8/mount)).

</details>

The fstab line names the archive by its label, `archive`, set in lab 2: easier to read than a UUID.

Its fields are, in order: `LABEL=archive` (what), `/srv/archive` (where), `ext4` (type), `ro,nosuid,nodev,noexec` (options, separated by commas with no spaces), `0` (no dump) and `2` (checked by `fsck` after the root file system). `mount /srv/archive` then mounts that one line, found by its mount point.

**Predict.** Which of the four options will refuse `touch /srv/archive/x`, and what will the error message say?

### See it

```show
title: "What each option stops"
text: "Step through four attempts on /srv/archive, mounted ro,nosuid,nodev,noexec, and what refused each one."
simplifies: "To try noexec and nodev, the run remounted the archive rw for a moment, copied /bin/true and made the device file null (c 1,3), then remounted it ro. nosuid is not tried: noexec stops any program on the mount first."
scene:
  type: table
  from: "throwaway run of storage-disks-mounts on pyite/linux, as root on srv1"
tables:
  "/srv/archive":
    columns: [attempt, command, result, refused by]
    rows: []
simulate:
  - caption: "Reading a file is allowed: the archive is there to be read. cat of the copied true exits 0."
    tables: {"/srv/archive": {set: [[read, "cat /srv/archive/true", "exit 0", "-"]]}}
    mark: {"/srv/archive": {read: ok}}
  - caption: "Making a file fails, even for root: Read-only file system. Only remounting it rw would allow it."
    tables: {"/srv/archive": {set: [[write, "touch /srv/archive/x", Read-only file system, ro]]}}
    mark: {"/srv/archive": {write: bad}}
  - caption: "Running a program stored there fails: Permission denied, exit code 126, though the file's mode allows it."
    tables: {"/srv/archive": {set: [[run, /srv/archive/true, "Permission denied, 126", noexec]]}}
    mark: {"/srv/archive": {run: bad}}
  - caption: "Opening a device file stored there fails: reading and writing /srv/archive/null both get Permission denied, though /dev/null is harmless."
    tables: {"/srv/archive": {set: [[device, "cat /srv/archive/null", Permission denied, nodev]]}}
    mark: {"/srv/archive": {device: bad}}
```

**Task 3.** Mount the archive on `/srv/archive` from fstab by its label, with `ro,nosuid,nodev,noexec`:

```bash on:srv1
mkdir -p /srv/archive
echo "LABEL=archive  /srv/archive  ext4  ro,nosuid,nodev,noexec  0 2" >> /etc/fstab
mount /srv/archive
findmnt /srv/archive
touch /srv/archive/x
```

```text
root@srv1:~# mkdir -p /srv/archive
root@srv1:~# echo "LABEL=archive  /srv/archive  ext4  ro,nosuid,nodev,noexec  0 2" >> /etc/fstab
root@srv1:~# mount /srv/archive
root@srv1:~# findmnt /srv/archive
TARGET       SOURCE    FSTYPE OPTIONS
/srv/archive /dev/sdc2 ext4   ro,nosuid,nodev,noexec,relatime
root@srv1:~# touch /srv/archive/x
touch: cannot touch '/srv/archive/x': Read-only file system
```

Reading the output: `findmnt` shows all four options in force (plus `relatime`, a default), and `touch`, which would make an empty file, fails with `Read-only file system`.

### What happened

`mount /srv/archive` looked the mount point up in fstab and took the rest of the line from there. The `touch` failed because of `ro`, even though you are `root`: a read-only mount refuses every change, whoever asks. To see `noexec` at work, a run of this lab remounted the archive `rw` for a moment, copied `/bin/true` onto it and remounted it `ro`: running `/srv/archive/true` then failed with `Permission denied`, exit code 126.

Notice where the refusals come from. File permissions are checked one file at a time, and root passes nearly all of them. A mount option belongs to the whole file system, so there is no single file to forget and no exception for root. The limit is just as clear: root can also mount the archive again without the options. They guard against accidents and against ordinary programs, not against someone who already controls the server.

```quiz
question: "A copy of /bin/true on /srv/archive is run as /srv/archive/true. Which option refuses it, and how?"
choices:
  - text: "noexec: running it fails with Permission denied, exit code 126"
    correct: true
    why: "Measured in a run of this lab: with noexec the kernel refuses to run any file on that mount, whatever its mode."
  - text: "ro: a read-only file can't be run"
    why: "Running a program only reads it. ro stops changes, not execution."
  - text: "nosuid: it refuses every program on the mount"
    why: "nosuid only makes the kernel ignore the set-user-ID and set-group-ID bits; ordinary programs still run."
```

## Part 4 — A bind mount

### The idea

The website lives in `/srv/data/www`, on the data disk, but the web server looks in `/var/www`. A **bind mount** mounts a folder that is already in the tree at a second place. Both paths then lead to the same files. Unlike a symbolic link, a program can't tell the difference: `/var/www` is a real mount point, and options such as `ro` can be set on the bind alone.

The need behind bind mounts is an everyday one: a program insists on one place, and the files have a good reason to be in another. Copying them would give you two versions that drift apart. With a bind there is only one set of files, so there is nothing to keep in step.

**Predict.** After the bind mount, you create `/var/www/index.html`. What will `ls /srv/data/www` show, and which disk is the file on?

### See it

```show
title: "A bind mount: one folder, two paths"
text: "Step through a bind mount: /var/www and /srv/data/www lead to the same folder on the same file system."
simplifies: "A bind mount can also repeat a single file; only a folder is drawn."
stage:
  nodes:
    a: {at: [60, 40], icon: "📁", label: "/srv/data/www"}
    b: {at: [60, 220], icon: "📁", label: "/var/www"}
    fs: {at: [330, 130], icon: "💾", label: "sdb1: folder www"}
  links:
    - a-fs
    - b-fs
tables:
  "findmnt shows":
    columns: [target, source]
    rows: []
simulate:
  - caption: "/srv/data is sdb1 mounted; /srv/data/www is a folder in it."
    send: [{from: a, to: fs, label: "lookup", color: "#1c7ed6"}]
    tables: {"findmnt shows": {set: [["/srv/data", "/dev/sdb1"]]}}
  - caption: "mount /var/www, from the line /srv/data/www /var/www none bind: the same folder, mounted again."
    send: [{from: b, to: fs, label: "lookup", color: "#2b8a3e"}]
    tables: {"findmnt shows": {set: [["/srv/data", "/dev/sdb1"], ["/var/www", "/dev/sdb1[/www]"]]}}
  - caption: "The result: two paths, one folder. A file written through either path lands in the same folder on sdb1."
```

**Task 4.** Make `/srv/data/www`, and mount it on `/var/www` from fstab. The fstab line's fields are: the folder to repeat (`/srv/data/www`), where (`/var/www`), the type `none` (a bind mount adds no new file system), the option `bind`, and `0 0`: no dump, and no `fsck`, because there is no new file system to check.

```bash on:srv1
mkdir -p /srv/data/www /var/www
echo "/srv/data/www  /var/www  none  bind  0 0" >> /etc/fstab
mount /var/www
findmnt /var/www
```

```text
root@srv1:~# mkdir -p /srv/data/www /var/www
root@srv1:~# echo "/srv/data/www  /var/www  none  bind  0 0" >> /etc/fstab
root@srv1:~# mount /var/www
root@srv1:~# findmnt /var/www
TARGET   SOURCE          FSTYPE OPTIONS
/var/www /dev/sdb1[/www] ext4   rw,relatime
```

### What happened

`findmnt` shows the source as the device with the folder in brackets, `/dev/sdb1[/www]`: the folder `www` on the file system of `/dev/sdb1`. A file you create in `/var/www` is written to the data disk, and `ls /srv/data/www` shows it too. `ls -id /srv/data/www /var/www` prints the same inode number for both, `8193` in a run of this lab: they are one folder.

It is tempting to think of one path as the real one and the other as an alias. The kernel doesn't see it that way. A bind is an ordinary mount, made by attaching something that was already attached, and nothing records which came first. You could even unmount the first path and keep the second ([mount(8), Debian 13](https://manpages.debian.org/trixie/mount/mount.8.en.html)).

<details class="deeper"><summary>Going deeper: what a bind mount leaves out</summary>

A bind mount repeats one file system, not everything you can reach below the folder. Suppose another disk were mounted somewhere inside the website's folder. Through the second path you would see only the empty directory it was mounted on. A recursive bind, a separate option, takes the mounts inside along.

This surprises people who use a bind to back up or share a whole tree: some folders are simply empty on the other side, with no error. Comparing the two paths in the output of findmnt shows the missing mounts.

By default the second mount also starts with the same options as the first. They can then be changed for one of them alone, because options such as read-only belong to the mount point as well as to the file system ([mount(8), Debian 13](https://manpages.debian.org/trixie/mount/mount.8.en.html)).

**Bind mounts** have been in Linux since version 2.4 ([mount(2), Debian 13](https://manpages.debian.org/trixie/manpages-dev/mount.2.en.html)).

</details>

```quiz
question: "How is the bind mount on /var/www different from a symbolic link /var/www -> /srv/data/www?"
choices:
  - text: "/var/www is a real mount point: programs see a folder, not a link, and the bind can have its own options such as ro"
    correct: true
    why: "findmnt lists /var/www with source /dev/sdb1[/www]; a symbolic link is a file that names a path: ls -l shows it as a link, and it can't carry mount options."
  - text: "The bind mount copies the files to /var/www"
    why: "ls -id shows one inode number for both paths: they are one folder."
  - text: "There is none"
    why: "A link is a file on the root file system; the bind is a mount the kernel resolves, which findmnt lists."
```

## Summary

- Linux shows every file system in one tree. Mounting attaches a file system at a directory, and whatever that directory held before is hidden, not deleted, until the file system is unmounted.
- A mount made by hand lasts until the next restart. A line in fstab makes it permanent, so test each new line while the server is running.
- Name a file system by its UUID or label in fstab, because kernel names such as sdb1 can shift when a disk is added.
- You mounted the data and the logs by UUID, and the archive by its label.
- Mount options set rules for a whole file system at once. The archive refused a write even from root, because it is mounted read-only.
- Options guard against accidents and ordinary programs. They don't stop someone who is already root, who can mount the file system again without them.
- A bind mount shows one folder at a second path. You proved it: both paths lead to the same files on the same disk.
- On a real server, systemd turns each fstab line into a mount unit at boot, and a line that can't be mounted can stop that boot.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Mounting | Attaching a file system at a directory in the tree | One tree, many file systems |
| Mount point | The directory a file system is attached at | One tree, many file systems |
| fstab | The file that lists what to mount and where, one line of six fields per file system | /etc/fstab |
| Pass number | The sixth fstab field: the order of the file system checks at boot, or 0 for none | /etc/fstab |
| Mount unit | The systemd unit made from an fstab line, named after its mount point | What's real here |
| ro | Mount option: read-only, so every change is refused | Options worth knowing, Part 3 |
| nosuid | Mount option: set-user-ID and set-group-ID bits are ignored | Options worth knowing |
| nodev | Mount option: device files on the file system can't be opened | Options worth knowing |
| noexec | Mount option: programs on the file system can't be run | Options worth knowing, Part 3 |
| nofail | Mount option: the boot doesn't wait for this line, or fail on it | Options worth knowing |
| relatime | The default that limits how often reading a file updates its last-access time | Part 1 |
| Bind mount | A folder already in the tree, mounted at a second place | Part 4 |

## Verify

```console
labctl check storage-disks-mounts
```

The **Checks** panel runs the same checks.

## Security lens

- `nosuid`, `nodev` and `noexec` on everything that holds data, not programs: shares, uploads, removable media, `/tmp`. A set-user-ID program copied onto such a file system can't be used to gain root.
- `noexec` stops `./program`, not an interpreter: `bash /srv/archive/script.sh` still runs. It is one layer, not the only one.
- An fstab line that can't be mounted stops a real server at boot, waiting and then dropping to an emergency shell. Test every new line with `findmnt --verify` and `mount -a` before the next restart, and use `nofail` for disks the server can boot without.

## Further consideration

1. Two disks hold file systems with the same label. What does `LABEL=archive` in fstab mount?
2. Why would you bind-mount a folder read-only somewhere, instead of making the folder itself read-only?
3. The `CAMERA` card is not always in the server. How would you write its fstab line so that a missing card neither stops the boot nor leaves you mounting it by hand each time?

## Reference

- [mount(8)](https://man7.org/linux/man-pages/man8/mount.8.html): `mount -a`, mounting by mount point from fstab, `--bind`, and the file-system-independent options `ro`, `nosuid`, `nodev`, `noexec`, `noauto`, `nofail` and `defaults` (all Parts)
- [fstab(5)](https://man7.org/linux/man-pages/man5/fstab.5.html): the six fields, `UUID=` and `LABEL=`, and the pass numbers (Concepts, Parts 2 and 3)
- [findmnt(8)](https://man7.org/linux/man-pages/man8/findmnt.8.html): the tree, `--real` and `--verify` (all Parts)
- [umount(8)](https://man7.org/linux/man-pages/man8/umount.8.html): a busy file system (Part 1)
- [systemd.mount(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.mount.html) and [systemd-fstab-generator(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-fstab-generator.html): mount units made from fstab, their names, and the wait for the device (Concepts)
- [mke2fs(8)](https://man7.org/linux/man-pages/man8/mke2fs.8.html): `lost+found` (Part 1)
- [systemd.special(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.special.html): `local-fs.target`, which the fstab mounts belong to, and the emergency target when it fails (Security lens)
- [mount(1), First Edition](https://man.cat-v.org/unix-1st/1/mount), Unix Programmer's Manual, 1971, and [mount(8), Sixth Edition](https://man.cat-v.org/unix-6th/8/mount): mounting in early Unix, and read-only mounts for write-protected disks and tape (Introduction, Part 3)
- [fstab(5), Debian 13](https://manpages.debian.org/trixie/mount/fstab.5.en.html): the ancestor of the format in 4.0BSD, and the order of the checks (Introduction, Concepts)
- [mount(8), Debian 13](https://manpages.debian.org/trixie/mount/mount.8.en.html): user mounts that imply the three restrictions, access times since Linux 2.6.30, and what a bind mount is (Concepts, Parts 1 and 4)
- [mount(2), Debian 13](https://manpages.debian.org/trixie/manpages-dev/mount.2.en.html): bind mounts since Linux 2.4 (Part 4)
- [mount(8), FreeBSD](https://man.freebsd.org/cgi/man.cgi?query=mount&sektion=8): the purpose of the option against running programs (Concepts)
- [systemd.mount(5)](https://manpages.debian.org/trixie/systemd/systemd.mount.5.en.html) and [systemd-fstab-generator(8)](https://manpages.debian.org/trixie/systemd/systemd-fstab-generator.8.en.html), Debian 13: fstab preferred for people, units made at boot and on reload, the sixth field as yes or no, and required or wanted mounts (Concepts)
- [Once upon atime](https://lwn.net/Articles/244829/), Jonathan Corbet, LWN.net, August 2007: the cost of access times and the option added in Linux 2.6.20 (Part 1)
- Measured on `srv1`: every output above, and in a trial of the module, systemd waiting for a block device that no udev announces (Concepts)
