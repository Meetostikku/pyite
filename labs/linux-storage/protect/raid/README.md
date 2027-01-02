# A RAID 1 mirror with mdadm: fail, replace, rebuild

## Introduction

**What it is and the problem it solves.** The reading `storage-reading-raid` tells where the Redundant Array of Independent Disks (RAID) came from: many small disks in place of one big one, and the redundancy that lets such an array lose a disk and carry on. On a single disk, the day that disk dies takes its data with it until someone restores a backup. This lab builds the simplest array, a RAID 1 mirror, with Linux's md driver and the `mdadm` tool. A mirror keeps the same data on every member, so the data outlives a disk. The price is half the space you paid for, and two disk writes for each write you make ([md(4), RAID1](https://manpages.debian.org/trixie/mdadm/md.4.en.html)).

**Where this lab fits.** It is lab 1 of the series `storage-protect`, and it runs what `storage-reading-raid` explains: building the array, losing a member, rebuilding and saving the array's definition. `storage-protect-luks` then encrypts another of the same server's disks, as `storage-reading-encryption` explains.

## Before you start

- `storage-reading-raid`: the Redundant Array of Independent Disks (RAID) levels, where md sits in the storage stack, and what each field of `/proc/mdstat` and `mdadm --detail` means. This lab runs what that reading explains, so it doesn't repeat the theory.
- `storage-lvm-volumes`: why a name in the kernel that every lab shares must be unique (`vgoffice`), and what device-mapper is.
- `storage-disks-mounts`: `mkfs`, `mount` and `findmnt`.

## Scenario

`srv1`, the office server, keeps the office ledger on one disk. When that disk dies, the ledger is gone until someone restores last night's backup, and the office stops. You were given four new 1 GiB disks.

In this lab you mirror two of them with Linux software RAID, so the ledger survives a dead disk. Then you break a disk on purpose, run degraded, rebuild onto a replacement, keep a hot spare (an idle disk that waits to take a failed one's place), and save the array's definition. `storage-protect-luks` encrypts the fourth disk.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

Open a terminal on `srv1` from the topology; you are `root`. Its new disks are `/dev/sdb`, `/dev/sdc`, `/dev/sdd` and `/dev/sde`.

> **What's real here.** `srv1` is a container on the lab's virtual machine (VM), and `mdadm` and the kernel's md driver are the real ones.

> **Two things differ from a real server:**
>
> - **The disks are files.** Each 1 GiB "disk" is an image file in the VM, attached as a loop device (a kernel feature that makes a file look like a disk), as in series `storage-lvm`. No disk can really break, so Part 3 tells md that one did (`mdadm --fail`). From there on, md acts as it would after a real failure.
> - **The kernel is shared.** An md array lives in the kernel, and every lab container shares the VM's one kernel. So the kernel's names for arrays, `md127`, `md126` and so on, are shared by every lab on the VM, and `/proc/mdstat` on `srv1` lists every array on the VM. You name this lab's array `office` (`/dev/md/office`) and let `mdadm` take the highest md number that is free in the kernel, so it never asks for a number another lab already uses. When no other lab has an array, that number is `md127`, as in the outputs below.

> **Two details about device names:**
>
> - **udev can't make device nodes.** On a real server, udev (the service that manages `/dev`) makes the array's device file, `/dev/md127`, and the link `/dev/md/office`, and mdadm waits for it. udev runs in `srv1` too, but a container's `/dev` is a plain copy, not the kernel's own device file system, so udev here can make links and never the device files. So `root`'s shell on `srv1` sets `MDADM_NO_UDEV=1` (in `/root/.bashrc`), and mdadm(8) then makes the device files itself. If you open a shell some other way, `export MDADM_NO_UDEV=1` first.
> - **The kernel names the disks `loop`.** `/dev/sdb` to `/dev/sde` are the lab's names; the kernel calls them `loop0`, `loop1` and so on, and `/proc/mdstat` and `lsblk` use the kernel's names. `pyite-disks list` shows which is which; the numbers can differ on your VM.

## Concepts for this lab

### A mirror in one picture

RAID 1 keeps the same data on every member. md presents the members as one block device, the **array**, and you use that device exactly as you'd use a disk: `mkfs` on it, `mount` it. Every write goes to both members; a read can come from either. When one member dies, the other still holds everything.

There is no parity to calculate here, which makes a mirror a good first array: you can follow every step by asking "which disks hold a copy now?".

What it buys is a ledger that outlives a disk. What it costs is
half the space you paid for, and two disk writes for each write you make. Reads can gain a little, because md shares them out
between the members, although one program reading one long file goes no faster than on a single disk
([md(4), RAID1](https://manpages.debian.org/trixie/mdadm/md.4.en.html)).

```mermaid
flowchart BT
  sdb[/dev/sdb/] --> md["/dev/md/office<br/>(md127, RAID 1)"]
  sdc[/dev/sdc/] --> md
  md --> fs["ext4 on /srv/office"]
```

The reading `storage-reading-raid` worked out the arithmetic: a two-disk mirror gives the space of one disk and survives one failure.

### What md writes on each member

`mdadm --create` writes a small **superblock**, about 1 KiB, on every member. md(4) says it holds, among other things, the array's level and its universally unique identifier (UUID); `mdadm --examine` on a member, in Part 3, also shows the array's name and this member's **role** (slot 0, slot 1, or spare).

With metadata version 1.2, mdadm's default, the superblock sits 4 KiB from the start of the member. Because the superblocks describe the array, md can find and start it again from the disks alone; Part 5 does this.

Think of the superblock as a name tag that each disk carries: which group it belongs to, and which place it has in it. A disk
can be moved to another slot and get another name from the kernel, and the tag still tells the truth. A UUID stays
right where a list of disk names would go wrong.

The tag also carries a counter, which mdadm calls the event count. The lesson's reading is that each time the array's state changes, the members still in it move to a new number. A disk that
was away keeps its old number, so md can tell a current copy from a stale one. Two copies that both look healthy would
otherwise be impossible to choose between.

### The life of an array, and the words md uses

| Word | Meaning | Where you'll see it |
|---|---|---|
| **resync** | making the members agree, right after `--create` or after an unclean stop | `/proc/mdstat`: `resync =` |
| **active sync** | a member that holds a slot and is up to date | `mdadm --detail`, member table |
| **faulty** | a member md has stopped using, marked `(F)` | `/proc/mdstat`, `--detail` |
| **degraded** | running with a slot empty: all the data is there, the redundancy isn't | `State : clean, degraded` |
| **recovery** (rebuild) | writing a new member's contents from the others | `/proc/mdstat`: `recovery =` |
| **spare** | a working disk in the array that holds no data yet, waiting to replace a member | `spare` in `--detail`, `(S)` in `/proc/mdstat` |

You'll walk an array through every row of this table, one Part each.

## Part 1 — Building the mirror

### The idea

`mdadm --create` takes a name, a level, a member count and the members. It writes the superblocks and starts the array at once. The array is usable straight away, while md copies one member onto the other in the background (the resync), so that both hold the same bytes even where nothing has been written yet.

### See it

```show
title: "mdadm --create: two disks become one array"
text: "Step through Task 1: the array starts at once, and /proc/mdstat and mdadm --detail describe it."
simplifies: "Some output lines are left out (full output below the task). The resync of 1 GiB on these file-backed disks finished in seconds; on real disks of several TB it takes hours, and the array is in use meanwhile."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "storage-protect capture, dispatch run 20261225-180828 (Windows VM), mdadm 4.4 on pyite/linux"}
simulate:
  - caption: "mdadm warns that metadata at the start of a disk may not suit a boot disk (this array holds data, not /boot), defaults to version 1.2 metadata and starts the array."
    run:
      cmd: mdadm --create /dev/md/office --run --level=1 --raid-devices=2 /dev/sdb /dev/sdc
      out: |
        mdadm: Note: this array has metadata at the start and
            may not be suitable as a boot device.
        mdadm: Defaulting to version 1.2 metadata
        mdadm: array /dev/md/office started.
      hl: {"Defaulting to version 1.2 metadata": info, "array /dev/md/office started.": ok}
  - caption: "The kernel's view: md127, RAID 1, members loop1 in slot 1 and loop0 in slot 0 (the kernel's names for /dev/sdc and /dev/sdb). [2/2] [UU]: both slots up."
    run:
      cmd: cat /proc/mdstat
      out: |
        md127 : active raid1 loop1[1] loop0[0]
              1046528 blocks super 1.2 [2/2] [UU]
      hl: {"md127": info, "[2/2] [UU]": ok}
  - caption: "mdadm --detail: one array of 1022 MiB, State clean, and a member table with each disk's slot (RaidDevice) and state."
    run:
      cmd: mdadm --detail /dev/md/office
      out: |2
                Raid Level : raid1
                Array Size : 1046528 (1022.00 MiB 1071.64 MB)
                     State : clean
            Active Devices : 2
           Working Devices : 2
         Number   Major   Minor   RaidDevice State
            0       7        0        0      active sync   /dev/sdb
            1       7        1        1      active sync   /dev/sdc
      hl: {"State : clean": ok, "active sync   /dev/sdb": ok, "active sync   /dev/sdc": ok}
```

**Predict.** Right after `--create`, will `/proc/mdstat` show the array as `[UU]`, both members up, even though the resync isn't finished?

**Task 1.** Make the RAID 1 array `office` from `/dev/sdb` and `/dev/sdc`, wait for the resync, and read its state:

```bash on:srv1
mdadm --create /dev/md/office --run --level=1 --raid-devices=2 /dev/sdb /dev/sdc
cat /proc/mdstat
mdadm --wait /dev/md/office
mdadm --detail /dev/md/office
```

| Part of the command | What it does |
|---|---|
| `mdadm --create /dev/md/office` | create mode; the array's name. A name under `/dev/md/` is free text; mdadm also gives the array a kernel name, `mdN`, with a number that is free |
| `--run` | start the array without stopping to ask. mdadm(8): without it, mdadm asks before it uses a member that seems to hold a file system or another array's superblock |
| `--level=1` | RAID 1, a mirror |
| `--raid-devices=2` | two active members (slots) |
| `/dev/sdb /dev/sdc` | the members, in slot order: `sdb` is slot 0, `sdc` slot 1 |
| `cat /proc/mdstat` | the kernel's short status of every running array on the VM |
| `mdadm --wait /dev/md/office` | wait until a resync or recovery under way finishes |
| `mdadm --detail /dev/md/office` | the long report on one array |

```text
root@srv1:~# mdadm --create /dev/md/office --run --level=1 --raid-devices=2 /dev/sdb /dev/sdc
mdadm: Note: this array has metadata at the start and
    may not be suitable as a boot device.  If you plan to
    store '/boot' on this device please ensure that
    your boot-loader understands md/v1.x metadata, or use
    --metadata=0.90
mdadm: Fail to create md127 when using /sys/module/md_mod/parameters/new_array, fallback to creation via node
mdadm: Defaulting to version 1.2 metadata
mdadm: array /dev/md/office started.
root@srv1:~# cat /proc/mdstat
Personalities : [raid0] [raid1] [raid6] [raid5] [raid4] [raid10]
md127 : active raid1 loop1[1] loop0[0]
      1046528 blocks super 1.2 [2/2] [UU]

unused devices: <none>
root@srv1:~# mdadm --wait /dev/md/office
root@srv1:~# mdadm --detail /dev/md/office
/dev/md/office:
           Version : 1.2
     Creation Time : Sat Dec 26 02:47:54 2026
        Raid Level : raid1
        Array Size : 1046528 (1022.00 MiB 1071.64 MB)
     Used Dev Size : 1046528 (1022.00 MiB 1071.64 MB)
      Raid Devices : 2
     Total Devices : 2
       Persistence : Superblock is persistent

       Update Time : Sat Dec 26 02:48:07 2026
             State : clean
    Active Devices : 2
   Working Devices : 2
    Failed Devices : 0
     Spare Devices : 0

Consistency Policy : resync

              Name : srv1:office  (local to host srv1)
              UUID : c275aee0:dd119dcb:e9693829:f9ff63ce
            Events : 17

    Number   Major   Minor   RaidDevice State
       0       7        0        0      active sync   /dev/sdb
       1       7        1        1      active sync   /dev/sdc
```

### What happened

mdadm says three things before "started". The note about metadata at the start matters only for a boot disk, whose boot loader must read the members as plain disks; this array holds data. The line about `new_array` is this lab's container: mdadm couldn't ask the kernel for the array through `/sys/module`, so it made the device file itself, as `MDADM_NO_UDEV` allows. And with no `--metadata`, mdadm chose version 1.2.

In `/proc/mdstat`, the array is `md127`, the kernel's name, and its members carry the kernel's names too: `loop0[0]` is `/dev/sdb` in slot 0, `loop1[1]` is `/dev/sdc` in slot 1. `1046528 blocks` is 1022 MiB (blocks of 1 KiB): the disk less the room at its start for the superblock and data offset.

`[2/2] [UU]` answers the Predict: both slots are up from the first second. A resync, had it still been running, would show as an extra progress line below; on these small disks it was over before the next command, which is also why `mdadm --wait` returned at once.

In `mdadm --detail`, read the lines you'll watch for the rest of the lab: `State : clean`, the four device counts, and the member table. `RaidDevice` is the slot. `Name : srv1:office` is the name in the superblock, prefixed with the host that made it (`HOMEHOST <system>` in mdadm.conf, mdadm's configuration file). The `UUID` is the array's identity; Part 5 writes it into mdadm.conf.

One more line is worth a look: the consistency policy, which is resync. It says what md would do after a crash, and here the
answer is to go over the whole array again ([mdadm(8), consistency policy](https://manpages.debian.org/trixie/mdadm/mdadm.8.en.html)). On 1 GiB that is quick. On large
disks it takes far longer, which is what the reading's write-intent bitmap, a log of which blocks may be out of sync, is for.

```quiz
question: "Right after mdadm --create, /proc/mdstat shows [2/2] [UU] and a resync line. Can you use the array yet?"
choices:
  - text: "Yes: the array is usable at once; the resync only makes the members agree in the background"
    correct: true
    why: "mdadm(8): the array can be used while the resync runs. Both members are up; md copies slot 0 onto slot 1 so even unwritten areas match."
  - text: "No: you must wait for the resync to finish before mkfs"
    why: "Nothing forces you to wait. On a big array you'd start using it at once; this lab waits only so the outputs are steady."
  - text: "No: one member is still down until the resync finishes"
    why: "[UU] says both slots are up. A down slot would show _ ."
```

## Part 2 — A file system on the array

### The idea

The array is one block device, so everything from series `storage-disks` applies to it: make a file system, mount it, write files. The file system knows nothing about RAID. To prove later that no byte was lost, you also record a **checksum** of the ledger: `sha256sum` reads the whole file and prints a 64-character fingerprint that changes if a single bit does.

That ignorance is useful. Because md looks like any other disk, it works with every file system, and no file system needed new
code to gain a mirror. The other side of the bargain is that md can't know which blocks matter. It copies free space as
carefully as your ledger.

### See it

```show
title: "A file system that doesn't know about RAID"
text: "Step through Task 2: ext4 goes on the array, the ledger goes on ext4, and lsblk shows the stack."
simplifies: "Only the lines that matter; the full output is below the task."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "storage-protect capture, dispatch run 20261225-180828 (Windows VM), mdadm 4.4 on pyite/linux"}
simulate:
  - caption: "The checksum: 64 hexadecimal characters for 1,000,000 bytes of ledger, saved in /root, outside the array."
    run:
      cmd: cat /root/ledger.sha256
      out: "384aeb522c9cc5998e90ec21e5bccdc6e8f51b4815049fd6cb3eed1f1bcdf7be  /srv/office/ledger.txt"
      hl: {"384aeb522c9cc5998e90ec21e5bccdc6e8f51b4815049fd6cb3eed1f1bcdf7be": info}
  - caption: "findmnt names the source by the kernel's name, /dev/md127: /dev/md/office is a link to it."
    run:
      cmd: findmnt /srv/office
      out: |
        TARGET      SOURCE     FSTYPE OPTIONS
        /srv/office /dev/md127 ext4   rw,relatime
      hl: {"/dev/md127": info}
  - caption: "lsblk draws the stack: each disk, the one array on both, and the mount point on the array."
    run:
      cmd: lsblk /dev/sdb /dev/sdc
      out: |
        NAME    MAJ:MIN RM  SIZE RO TYPE  MOUNTPOINTS
        loop0     7:0    0    1G  0 loop
        └─md127   9:127  0 1022M  0 raid1 /srv/office
        loop1     7:1    0    1G  0 loop
        └─md127   9:127  0 1022M  0 raid1 /srv/office
      hl: {"└─md127   9:127  0 1022M  0 raid1 /srv/office": ok}
```

**Task 2.** Put ext4 labeled `office` on the array, mount it on `/srv/office`, write the ledger, and record its checksum in `/root/ledger.sha256`:

```bash on:srv1
mkfs.ext4 -q -L office /dev/md/office
mkdir -p /srv/office
mount /dev/md/office /srv/office
seq -f "invoice %06g paid" 1 50000 > /srv/office/ledger.txt
sha256sum /srv/office/ledger.txt > /root/ledger.sha256
cat /root/ledger.sha256
findmnt /srv/office
lsblk /dev/sdb /dev/sdc
```

| Command | What it does |
|---|---|
| `mkfs.ext4 -q -L office /dev/md/office` | an ext4 file system on the array (not on a member): `-q` quiet, `-L office` its label |
| `mount /dev/md/office /srv/office` | mounts it; `mkdir -p` made the mount point |
| `seq -f "invoice %06g paid" 1 50000` | prints 50,000 numbered lines in that format; `>` writes them to the ledger |
| `sha256sum FILE > /root/ledger.sha256` | the file's SHA-256 checksum and name, saved outside the array; `sha256sum -c` checks it later |
| `findmnt /srv/office` | what is mounted there |
| `lsblk /dev/sdb /dev/sdc` | each disk and what is built on it |

```text
root@srv1:~# cat /root/ledger.sha256
384aeb522c9cc5998e90ec21e5bccdc6e8f51b4815049fd6cb3eed1f1bcdf7be  /srv/office/ledger.txt
root@srv1:~# findmnt /srv/office
TARGET      SOURCE     FSTYPE OPTIONS
/srv/office /dev/md127 ext4   rw,relatime
root@srv1:~# lsblk /dev/sdb /dev/sdc
NAME    MAJ:MIN RM  SIZE RO TYPE  MOUNTPOINTS
loop0     7:0    0    1G  0 loop
└─md127   9:127  0 1022M  0 raid1 /srv/office
loop1     7:1    0    1G  0 loop
└─md127   9:127  0 1022M  0 raid1 /srv/office
```

### What happened

`mkfs.ext4`, `mount` and `seq` print nothing when they succeed. The ledger is 50,000 lines of 20 bytes, 1,000,000 bytes, and its checksum now sits in `/root/ledger.sha256`, on the server's own disk: if it lived on the array, a broken array could take the proof with it.

`findmnt` shows the file system's source as `/dev/md127`. `/dev/md/office` is a link to that device file, so both names reach the same array, and the kernel reports its own.

`lsblk` draws the stack the Concepts picture showed: `md127` appears under both disks, because it is built on both. The `MAJ:MIN` numbers tell the device types apart: `7` is the loop driver, `9` the md driver. Every write to `/srv/office` now goes to `9:127`, and md writes it to `7:0` and `7:1`.

```quiz
question: "Why do you run mkfs on /dev/md/office and never on /dev/sdb or /dev/sdc?"
choices:
  - text: "md writes every block to both members; a file system written to one member directly bypasses md and breaks the mirror"
    correct: true
    why: "Only writes through the array go to both members. A write to a member alone makes the copies differ, and it can overwrite md's superblock."
  - text: "mkfs refuses to run on a disk that is part of an array"
    why: "mkfs.ext4 would write to a member if you asked; nothing stops you except care. That is why the order of the stack matters."
  - text: "It makes no difference: both members are the same"
    why: "They are the same only because every write goes through md."
```

## Part 3 — A disk fails

### The idea

When a member returns errors, md marks it **faulty**, stops sending it reads or writes, and carries on with the members that are left. Applications see nothing: the file system stays mounted. The array is now **degraded**: one more failure would lose data.

`mdadm --fail` marks a member faulty by hand, the way md would after an error; administrators use it to take a disk out on purpose, before pulling it. A faulty member stays listed until you `--remove` it, which frees its slot for a replacement.

A failed write is enough for md to give up on a member at once. That sounds strict, but the lesson's reasoning is that a disk that missed a write no longer
holds the current data (md(4) states the rule, not the reason). After a failed read, md is more patient: it fetches the good copy from another member, writes it over
the bad block and tries again, and fails the disk only if that doesn't work ([md(4), RECOVERY](https://manpages.debian.org/trixie/mdadm/md.4.en.html)).

### See it

```show
title: "One member faulty: degraded, still serving"
text: "Step through Task 3: md stops using /dev/sdc, the array runs on /dev/sdb alone, and the ledger is still whole."
simplifies: "mdadm --fail stands in for a real disk error; md treats both the same way. Some lines of each output are left out."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "storage-protect capture, dispatch run 20261225-180828 (Windows VM), mdadm 4.4 on pyite/linux"}
simulate:
  - caption: "After the fail, loop1 (/dev/sdc) is marked (F). [2/1] [U_]: two slots wanted, one working, slot 1 empty."
    run:
      cmd: cat /proc/mdstat
      out: |
        md127 : active raid1 loop1[1](F) loop0[0]
              1046528 blocks super 1.2 [2/1] [U_]
      hl: {"loop1[1](F)": bad, "[2/1] [U_]": warn}
  - caption: "mdadm --detail: clean, degraded. Slot 1 shows removed, and /dev/sdc is listed below the slots as faulty."
    run:
      cmd: mdadm --detail /dev/md/office
      out: |2
                     State : clean, degraded
            Active Devices : 1
            Failed Devices : 1
            0       7        0        0      active sync   /dev/sdb
            -       0        0        1      removed
            1       7        1        -      faulty   /dev/sdc
      hl: {"State : clean, degraded": warn, "faulty   /dev/sdc": bad}
  - caption: "The file system never noticed: every byte of the ledger still matches its checksum."
    run:
      cmd: sha256sum -c /root/ledger.sha256
      out: "/srv/office/ledger.txt: OK"
      hl: {"OK": ok}
  - caption: "--remove takes the faulty disk out. It still holds the array's superblock, as --examine shows: slot 1 of this array, frozen at event 17."
    run:
      cmd: mdadm /dev/md/office --remove /dev/sdc
      out: "mdadm: hot removed /dev/sdc from /dev/md/office"
      hl: {"hot removed /dev/sdc": ok}
```

**Predict.** After the fail, what will `/proc/mdstat` show in place of `[UU]`, and will `sha256sum -c` still say `OK`?

**Task 3.** Mark `/dev/sdc` failed, read the degraded array, check the ledger, and remove the disk from the array:

```bash on:srv1
mdadm /dev/md/office --fail /dev/sdc
cat /proc/mdstat
mdadm --detail /dev/md/office
sha256sum -c /root/ledger.sha256
mdadm /dev/md/office --remove /dev/sdc
mdadm --detail /dev/md/office | tail -4
```

| Command | What it does |
|---|---|
| `mdadm /dev/md/office --fail /dev/sdc` | manage mode (an array, then an action): mark the member faulty |
| `sha256sum -c /root/ledger.sha256` | reads the ledger again and compares it with the saved checksum: `OK` or `FAILED` |
| `mdadm /dev/md/office --remove /dev/sdc` | takes the faulty member out of the array; mdadm removes only members that are faulty or spare, never an active one |
| `mdadm --detail ... \| tail -4` | only the last lines: the member table |

```text
root@srv1:~# mdadm /dev/md/office --fail /dev/sdc
root@srv1:~# cat /proc/mdstat
Personalities : [raid0] [raid1] [raid6] [raid5] [raid4] [raid10]
md127 : active raid1 loop1[1](F) loop0[0]
      1046528 blocks super 1.2 [2/1] [U_]

unused devices: <none>
root@srv1:~# mdadm --detail /dev/md/office
...
             State : clean, degraded
    Active Devices : 1
   Working Devices : 1
    Failed Devices : 1
     Spare Devices : 0
...
            Events : 19

    Number   Major   Minor   RaidDevice State
       0       7        0        0      active sync   /dev/sdb
       -       0        0        1      removed

       1       7        1        -      faulty   /dev/sdc
root@srv1:~# sha256sum -c /root/ledger.sha256
/srv/office/ledger.txt: OK
root@srv1:~# mdadm /dev/md/office --remove /dev/sdc
mdadm: hot removed /dev/sdc from /dev/md/office
root@srv1:~# mdadm --detail /dev/md/office | tail -4

    Number   Major   Minor   RaidDevice State
       0       7        0        0      active sync   /dev/sdb
       -       0        0        1      removed
```

(`...` marks lines left out; they are the same as in Task 1.) To see what md left on the removed disk, read its superblock:

```bash on:srv1
mdadm --examine /dev/sdc | grep -E "Array UUID|Name|Super Offset|Device Role|Array State|Events"
```

```text
     Array UUID : c275aee0:dd119dcb:e9693829:f9ff63ce
           Name : srv1:office  (local to host srv1)
   Super Offset : 8 sectors
         Events : 17
   Device Role : Active device 1
   Array State : AA ('A' == active, '.' == missing, 'R' == replacing)
```

### What happened

The answers to the Predict: `/proc/mdstat` shows `[2/1] [U_]`, and `sha256sum -c` says `OK`. md stopped using `/dev/sdc` and marked it `(F)`; every read now comes from `/dev/sdb`, which holds the whole ledger. The file system stayed mounted throughout.

`mdadm --detail` says it at length: `State : clean, degraded`, one active and one failed device. Its member table now has two parts. The slots come first, and slot 1 is `removed`, empty. Below them come disks that hold no slot, here `/dev/sdc`, `faulty`. After `--remove`, the faulty line is gone and the slot stays empty.

`--examine` reads the superblock on the removed disk itself. It still says it is `Active device 1` of array `c275aee0:...`, with `Super Offset : 8 sectors` (8 × 512 bytes = 4 KiB from the start, metadata 1.2). Its `Events` counter stopped at 17, while the array's went on to 19: each change to the array raises the count on the members still in it. That is how md would know, if this disk came back, that its copy is old.

```quiz
question: "/proc/mdstat shows `md127 : active raid1 loop1[1](F) loop0[0]` and `[2/1] [U_]`. What does it tell you?"
choices:
  - text: "loop1 (/dev/sdc), in slot 1, is faulty; the array runs degraded on loop0 alone, and one more failure loses data"
    correct: true
    why: "(F) marks the faulty member, [2/1] is wanted against working, and _ is the empty slot 1."
  - text: "loop1 is being rebuilt from loop0"
    why: "A rebuild would show a recovery line with a percentage. Nothing fills the slot until you add a disk."
  - text: "The array has stopped: [U_] means it is down"
    why: "It is still active: the first word after the name is the array's state. U is the slot that still works."
```

## Part 4 — Replace, rebuild and keep a spare

### The idea

A new disk added to a degraded array goes straight into the empty slot, and md starts a **recovery**: it reads every block of the working member and writes it to the new one. Until the recovery ends, the array is still degraded: the new disk holds only part of the data. That window is the risky part of RAID: a second failure during it loses the array, and the working member is under its heaviest load.

A disk added to an array with no empty slot becomes a **hot spare**: it waits, and md starts a recovery onto it by itself the moment a member fails. A spare shortens the window you'd otherwise spend waiting for a person and a new disk.

A spare isn't free: it is a disk you paid for that stores nothing. In the lesson's reckoning, you are buying time. Without one, the array stays degraded
until somebody reads the alert, finds a disk and gets to the server, and on a weekend that can be days. With one, the clock
starts at the moment of the failure.

The disk you removed, `/dev/sdc`, still carries the array's superblock and an old copy of the data. mdadm(8) says `--add` re-adds a disk that was recently a member in its old slot. To use it as a clean spare instead, you wipe its superblock first with `--zero-superblock`.

<details class="deeper"><summary>Going deeper: why mdadm tries to take an old member back</summary>

Usually a returning disk is good news. A cable comes loose, a disk drops out for ten minutes, and its data is still almost
right. If mdadm treated it as a stranger, md would copy the whole disk again. So mdadm looks at the tag first. If the disk
belongs to this array and its old place is still empty, it goes back there. With a write-intent bitmap, md may then need to
copy only what changed while the disk was away ([mdadm(8), re-add](https://manpages.debian.org/trixie/mdadm/mdadm.8.en.html)).

If you know a disk is failing but it still works, there is a gentler way than failing it first. mdadm can build the
replacement while the old disk stays in service, so the array keeps its redundancy during the swap ([mdadm(8), --replace](https://manpages.debian.org/trixie/mdadm/mdadm.8.en.html)). The reading shows that
command.

</details>

### See it

```show
title: "Recovery onto the new disk, then a hot spare"
text: "Step through Task 4: /dev/sdd fills slot 1 from /dev/sdb, and the wiped /dev/sdc waits as a spare."
simplifies: "/proc/mdstat's first and last lines are left out. 1 GiB at about 150 MB/s took seconds; a 10 TB disk at 150 MB/s takes most of a day."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "storage-protect capture, dispatch run 20261225-180828 (Windows VM), mdadm 4.4 on pyite/linux"}
simulate:
  - caption: "The moment it is added, loop2 (/dev/sdd) is a spare, (S). The array is still [2/1] [U_]."
    run:
      cmd: mdadm /dev/md/office --add /dev/sdd; cat /proc/mdstat
      out: |
        mdadm: added /dev/sdd
        md127 : active raid1 loop2[2](S) loop0[0]
              1046528 blocks super 1.2 [2/1] [U_]
      hl: {"loop2[2](S)": info, "[2/1] [U_]": warn}
  - caption: "Two seconds later md has taken the spare into the empty slot and is copying /dev/sdb onto it: recovery 14.3%."
    run:
      cmd: cat /proc/mdstat
      out: |
        md127 : active raid1 loop2[2] loop0[0]
              1046528 blocks super 1.2 [2/1] [U_]
              [==>..................]  recovery = 14.3% (150016/1046528) finish=0.0min speed=150016K/sec
      hl: {"recovery = 14.3%": warn}
  - caption: "The recovery is done: [2/2] [UU]. Then the wiped /dev/sdc goes in with both slots full, so it becomes a spare, loop1[3](S)."
    run:
      cmd: mdadm --zero-superblock /dev/sdc && mdadm /dev/md/office --add /dev/sdc; cat /proc/mdstat
      out: |
        mdadm: added /dev/sdc
        md127 : active raid1 loop1[3](S) loop2[2] loop0[0]
              1046528 blocks super 1.2 [2/2] [UU]
      hl: {"[2/2] [UU]": ok, "loop1[3](S)": info}
  - caption: "mdadm --detail: clean, two active, one spare. sdb and sdd hold the slots; sdc waits."
    run:
      cmd: mdadm --detail /dev/md/office | tail -6
      out: |2
            0       7        0        0      active sync   /dev/sdb
            2       7        2        1      active sync   /dev/sdd

            3       7        1        -      spare   /dev/sdc
      hl: {"active sync   /dev/sdd": ok, "spare   /dev/sdc": info}
```

**Predict.** `/dev/sdd` has no superblock. When you add it to the degraded array, will it become a spare or go straight into slot 1?

**Task 4.** Add `/dev/sdd` as the replacement, watch the recovery, then wipe `/dev/sdc` and add it back as a hot spare:

```bash on:srv1
mdadm /dev/md/office --add /dev/sdd
cat /proc/mdstat
mdadm --wait /dev/md/office
cat /proc/mdstat
mdadm --zero-superblock /dev/sdc
mdadm /dev/md/office --add /dev/sdc
mdadm --detail /dev/md/office
sha256sum -c /root/ledger.sha256
```

| Command | What it does |
|---|---|
| `mdadm /dev/md/office --add /dev/sdd` | adds a disk: into an empty slot if there is one (and a recovery starts), else as a spare |
| `mdadm --wait /dev/md/office` | waits until the recovery is done |
| `mdadm --zero-superblock /dev/sdc` | overwrites the md superblock on `/dev/sdc` with zeros: md forgets it was a member |
| `mdadm /dev/md/office --add /dev/sdc` | adds it again; with both slots full, it becomes a spare |

```text
root@srv1:~# mdadm /dev/md/office --add /dev/sdd
mdadm: added /dev/sdd
root@srv1:~# cat /proc/mdstat
Personalities : [raid0] [raid1] [raid6] [raid5] [raid4] [raid10]
md127 : active raid1 loop2[2](S) loop0[0]
      1046528 blocks super 1.2 [2/1] [U_]

unused devices: <none>
root@srv1:~# cat /proc/mdstat
Personalities : [raid0] [raid1] [raid6] [raid5] [raid4] [raid10]
md127 : active raid1 loop2[2] loop0[0]
      1046528 blocks super 1.2 [2/1] [U_]
      [==>..................]  recovery = 14.3% (150016/1046528) finish=0.0min speed=150016K/sec

unused devices: <none>
root@srv1:~# mdadm --wait /dev/md/office
root@srv1:~# cat /proc/mdstat
Personalities : [raid0] [raid1] [raid6] [raid5] [raid4] [raid10]
md127 : active raid1 loop2[2] loop0[0]
      1046528 blocks super 1.2 [2/2] [UU]

unused devices: <none>
root@srv1:~# mdadm --zero-superblock /dev/sdc
root@srv1:~# mdadm /dev/md/office --add /dev/sdc
mdadm: added /dev/sdc
root@srv1:~# mdadm --detail /dev/md/office
...
      Raid Devices : 2
     Total Devices : 3
...
             State : clean
    Active Devices : 2
   Working Devices : 3
    Failed Devices : 0
     Spare Devices : 1
...
            Events : 40

    Number   Major   Minor   RaidDevice State
       0       7        0        0      active sync   /dev/sdb
       2       7        2        1      active sync   /dev/sdd

       3       7        1        -      spare   /dev/sdc
root@srv1:~# sha256sum -c /root/ledger.sha256
/srv/office/ledger.txt: OK
```

The two `cat /proc/mdstat` lines right after `--add` were taken two seconds apart; you may see either picture, or the recovery already over.

### What happened

The answer to the Predict is both, one after the other. `--add` put `/dev/sdd` into the array as a spare, `loop2[2](S)`, and md, finding an empty slot and a spare, started a recovery onto it at once, as md(4) describes for a failed member. During the recovery the map stays `[U_]`: the new disk is not trusted until every block is copied. At `speed=150016K/sec`, 1022 MiB takes about seven seconds; the recovery was over before `mdadm --wait` was typed.

Each member also got a new number in brackets: `/dev/sdd` is device 2, and the wiped `/dev/sdc` came back as device 3, a new disk to md, not the old member 1. With both slots full, `/dev/sdc` stays a spare: `(S)` in `/proc/mdstat`, `spare` in `--detail`, and `Spare Devices : 1`. If `/dev/sdb` or `/dev/sdd` fails now, md starts the recovery onto it without you. `sha256sum -c` closes the loop: after a failure, a rebuild and a new spare, the ledger is unchanged.

The **Experiments** tab shows the same counters live while you work: its **Live** panel has a row per disk with the tree `lsblk` reports, each member's md state, the missing members and the resync percentage. Its run scrubs the array, reading both members end to end and comparing them, at the speed ceiling you choose with its lever (see Going deeper). In this lab's capture, a check at a 100000 KiB/s ceiling took about 12 seconds and found 0 mismatches.

<details class="deeper"><summary>Going deeper: scrubbing and the speed limits</summary>

A member can hold a bad sector that nobody has read for months; you'd find it only during a rebuild, the worst moment. A **scrub** reads every block of every member and compares them. md(4) calls it a `check`: writing `check` to the array's `md/sync_action` file in `/sys` starts one, and `md/mismatch_cnt` counts the blocks that differed. `repair` also fixes them.

Debian's mdadm package brings `mdcheck_start.timer` and `mdcheck_continue.timer` for regular checks; the lab image masks them (`systemctl list-unit-files 'mdcheck*'` on `srv1` says `masked`), because they would scrub every lab's arrays on the shared VM.

md(4) also gives each array a speed ceiling, `md/sync_speed_max` (in KiB per second), over the system-wide `/proc/sys/dev/raid/speed_limit_max`, 200,000 by default. md slows a resync, recovery or check down to `speed_limit_min` (1,000 by default) when other input and output is going on. The run in the Experiments tab sets this array's own ceiling, so it changes nothing for other labs, and writes `system` back at the end.

</details>

```quiz
question: "A two-disk mirror has a hot spare. A member fails at 3 a.m. What happens before anyone wakes up?"
choices:
  - text: "md marks the member faulty and starts a recovery onto the spare by itself"
    correct: true
    why: "md(4): when a device fails and a spare is available, md rebuilds onto the spare. You replace the dead disk later and add the new one as the next spare."
  - text: "Nothing: an administrator must run mdadm --add with the spare"
    why: "That is what a spare saves: it is already in the array, waiting."
  - text: "The array stops until the failed disk is removed"
    why: "A mirror with one working member keeps running; the spare even ends the degraded state without you."
```

```quiz
question: "Why wipe /dev/sdc with --zero-superblock before adding it back?"
choices:
  - text: "Its old superblock says it was in slot 1 of this array, so mdadm would try to re-add it as that member instead of as a clean spare"
    correct: true
    why: "mdadm(8): --add re-adds a device that was recently a member. Zeroing the superblock makes it a new disk to md."
  - text: "mdadm refuses any disk that has ever held data"
    why: "md overwrites whatever data a new member holds; only the superblock tells md that the disk was a member."
  - text: "To erase the ledger from it for privacy"
    why: "--zero-superblock clears md's few KiB of metadata only; the old copy of the ledger is still on the disk."
```

## Part 5 — Saving the array

### The idea

At boot, before the file system can be mounted, the array must be **assembled**: its members found and the array started. mdadm can do this from the superblocks, but the configuration file `/etc/mdadm/mdadm.conf` says which arrays to expect and where to look:

- an `ARRAY` line names the array and identifies it by its UUID;
- a `DEVICE` line lists the disks to scan. mdadm.conf(5) says that with no `DEVICE` line mdadm reads the kernel's list of partitions, `/proc/partitions`. In this lab that list holds the VM's names for the disks (`loop0` ...), which don't exist in `srv1`'s `/dev`, so the lab's file names its disks: `DEVICE /dev/sd[b-e]`, a shell pattern for `sdb` to `sde`.

If the disks describe themselves, why have a file at all? The disks can say "we are an array". Only you can say "this server
should have that array, under this name, with one spare". Listing it also settles whose it is. When mdadm assembles arrays by itself, an array that doesn't record this host's name is treated as a visitor, and gets a "foreign" name that ends in an underscore and a number, so that it can't clash with a local one
([mdadm.conf(5), HOMEHOST](https://manpages.debian.org/trixie/mdadm/mdadm.conf.5.en.html)).

`mdadm --detail --brief` prints a ready `ARRAY` line; mdadm(8) calls it a prototype for the file, to read before you trust it. On a real Debian server you'd then run `update-initramfs -u`, so that the copy of the file inside the initial random-access memory (RAM) file system (initramfs) matches (`storage-reading-raid`); a container boots no initramfs.

### See it

```show
title: "mdadm.conf: assembled again from the file"
text: "Step through Task 5: the ARRAY line, a stop, and an assembly that comes back with a different md number but the same name."
simplifies: "The commands of Task 5 are joined and shortened here. On a real server the assembly happens at boot, from the copy of mdadm.conf in the initramfs."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "storage-protect capture, dispatch run 20261225-180828 (Windows VM), mdadm 4.4 on pyite/linux"}
simulate:
  - caption: "--detail --brief prints one ARRAY line: the name, the metadata version, the expected spares and the UUID."
    run:
      cmd: mdadm --detail --brief /dev/md/office
      out: "ARRAY /dev/md/office metadata=1.2 spares=1 UUID=c275aee0:dd119dcb:e9693829:f9ff63ce"
      hl: {"UUID=c275aee0:dd119dcb:e9693829:f9ff63ce": info, "spares=1": info}
  - caption: "Stopped: md released the three disks, and /proc/mdstat lists no array."
    run:
      cmd: umount /srv/office; mdadm --stop /dev/md/office; cat /proc/mdstat
      out: |
        mdadm: stopped /dev/md/office
        Personalities : [raid0] [raid1] [raid6] [raid5] [raid4] [raid10]
      hl: {"stopped /dev/md/office": warn}
  - caption: "--assemble --scan reads the ARRAY line, finds the members on the DEVICE disks by UUID, and starts the array with its spare."
    run:
      cmd: mdadm --assemble --scan; cat /proc/mdstat
      out: |
        mdadm: /dev/md/office has been started with 2 drives and 1 spare.
        md126 : active raid1 loop0[0] loop1[3](S) loop2[2]
              1046528 blocks super 1.2 [2/2] [UU]
      hl: {"2 drives and 1 spare": ok, "md126": warn}
  - caption: "The kernel name moved to md126, but /dev/md/office follows it, and the ledger is unchanged. Name things by /dev/md/office, never by mdN."
    run:
      cmd: mount /dev/md/office /srv/office; sha256sum -c /root/ledger.sha256
      out: "/srv/office/ledger.txt: OK"
      hl: {"OK": ok}
```

**Task 5.** Write the `DEVICE` and `ARRAY` lines to mdadm.conf, then prove them: stop the array and assemble it again from the file alone.

```bash on:srv1
echo 'DEVICE /dev/sd[b-e]' >> /etc/mdadm/mdadm.conf
mdadm --detail --brief /dev/md/office >> /etc/mdadm/mdadm.conf
grep -E '^(DEVICE|ARRAY|HOMEHOST|MAILADDR)' /etc/mdadm/mdadm.conf
umount /srv/office
mdadm --stop /dev/md/office
cat /proc/mdstat
mdadm --assemble --scan
cat /proc/mdstat
mount /dev/md/office /srv/office
sha256sum -c /root/ledger.sha256
```

| Command | What it does |
|---|---|
| `echo '...' >> FILE` | appends a line to the file |
| `mdadm --detail --brief /dev/md/office` | the short, config-shaped description of this one array. Plain `mdadm --detail --scan` would describe every array on the VM, other labs' too |
| `grep -E '^(...)'` | shows only the lines that start with those words; the rest of Debian's file is comments |
| `mdadm --stop /dev/md/office` | stops the array: md releases its members. It refuses while the array is in use, hence `umount` first |
| `mdadm --assemble --scan` | assembles every array the file lists, from the disks its `DEVICE` lines name |

```text
root@srv1:~# echo 'DEVICE /dev/sd[b-e]' >> /etc/mdadm/mdadm.conf
root@srv1:~# mdadm --detail --brief /dev/md/office >> /etc/mdadm/mdadm.conf
root@srv1:~# grep -E '^(DEVICE|ARRAY|HOMEHOST|MAILADDR)' /etc/mdadm/mdadm.conf
HOMEHOST <system>
MAILADDR root
DEVICE /dev/sd[b-e]
ARRAY /dev/md/office metadata=1.2 spares=1 UUID=c275aee0:dd119dcb:e9693829:f9ff63ce
root@srv1:~# umount /srv/office
root@srv1:~# mdadm --stop /dev/md/office
mdadm: stopped /dev/md/office
root@srv1:~# cat /proc/mdstat
Personalities : [raid0] [raid1] [raid6] [raid5] [raid4] [raid10]
root@srv1:~# mdadm --assemble --scan
mdadm: /dev/md/office has been started with 2 drives and 1 spare.
root@srv1:~# cat /proc/mdstat
Personalities : [raid0] [raid1] [raid6] [raid5] [raid4] [raid10]
md126 : active raid1 loop0[0] loop1[3](S) loop2[2]
      1046528 blocks super 1.2 [2/2] [UU]

unused devices: <none>
root@srv1:~# mount /dev/md/office /srv/office
root@srv1:~# sha256sum -c /root/ledger.sha256
/srv/office/ledger.txt: OK
```

### What happened

Debian's mdadm.conf already had two active lines, `HOMEHOST <system>` (the hostname, `srv1`, is the prefix of the name in each superblock) and `MAILADDR root` (where `mdadm --monitor` mails alerts), plus a commented-out `#DEVICE partitions containers`, the built-in default. Your two lines follow them. The `ARRAY` line carries `spares=1`: mdadm.conf(5) says `mdadm --monitor` reports an array with fewer spares than this, so the line also records that a spare is expected.

`--stop` released the three disks; `/proc/mdstat` listed no array at all. `--assemble --scan` then did what a boot does: it scanned the disks the `DEVICE` line names, found three superblocks with the UUID of the `ARRAY` line, and started the array with two members and the spare.

One thing changed: the kernel name. The array came back as `md126`, not `md127`, because mdadm(8) says it picks a free unit number when the metadata suggests none; here it chose `md126`. `/dev/md/office` now points to `/dev/md126`. That is the reason to name the array, in fstab and scripts, by `/dev/md/office` or by the UUID of its file system, never by `mdN`. In this lab the kernel number also depends on what other labs on the VM hold.

```quiz
question: "Why does this lab use mdadm --detail --brief /dev/md/office and not mdadm --detail --scan?"
choices:
  - text: "--scan with no array named describes every running array, and the VM's kernel holds other labs' arrays too"
    correct: true
    why: "md arrays belong to the one kernel every lab shares; srv1's mdadm.conf should list only srv1's array."
  - text: "--scan does not print ARRAY lines"
    why: "It does: mdadm(8) gives --detail --scan as the way to make mdadm.conf lines. It just prints them for every array."
  - text: "--brief adds the DEVICE line"
    why: "Neither prints a DEVICE line; you write it yourself."
```

## Summary

- A mirror keeps the same data on every member. You use the array as one block device, and md writes each change to both disks.
- A new array is usable at once. The resync only makes the members agree in the background.
- The file system knows nothing about RAID. Put it on the array and never on a member, because a write to one member bypasses md.
- When a member fails, md stops using it and the array runs degraded: the files stay available, but one more failure would lose data.
- A disk added to a degraded array fills the empty slot, and md copies the working member onto it. A disk added to a full array waits as a hot spare, and md starts the recovery onto it by itself.
- A disk that was a member still carries its old superblock. Its event count tells md that its copy is old, and wiping the superblock turns it back into a new disk.
- The configuration file records which arrays to expect, by UUID. The kernel's number for an array can change when the array is assembled again, so use the array's own name.
- You built the mirror, failed a disk, rebuilt onto another, added a spare and assembled the array again from the file. The ledger's checksum matched each time you checked it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Array | The one block device that md presents for its members | A mirror in one picture |
| Superblock | The small record md writes on every member, with the array's level and identity | What md writes on each member |
| UUID | The array's universally unique identifier, the same whatever the disks are called | What md writes on each member |
| Event count | A counter in the superblock that tells a current copy from a stale one | What md writes on each member |
| Slot | An active member's numbered place in the array | Part 1 — Building the mirror |
| Resync | Making the members agree, after creation or an unclean stop | The life of an array, and the words md uses |
| Faulty | The state of a member that md has stopped using | Part 3 — A disk fails |
| Degraded | Running with a slot empty: all the data, no redundancy | Part 3 — A disk fails |
| Recovery | Writing a new member's contents from the others | Part 4 — Replace, rebuild and keep a spare |
| Hot spare | A disk in the array that waits until a member fails | Part 4 — Replace, rebuild and keep a spare |
| Assemble | Find an array's members and start the array | Part 5 — Saving the array |

## Verify

```console
labctl check storage-protect-raid
```

The **Checks** panel runs the same checks.

## Security lens

- RAID is not a backup. A deleted file, a ransomware run or a wrong `mkfs` is copied to both members at once. Keep backups elsewhere, as in `storage-reading-raid`.
- A degraded array that nobody notices is one disk from loss. Watch for it: `mdadm --monitor` mails the `MAILADDR` in mdadm.conf on a `Fail`, `FailSpare`, `DegradedArray` or `SparesMissing` event (mdadm(8), monitor mode), and a check that greps `/proc/mdstat` for `_` in the `[UU]` map works in any monitoring system.
- A removed member still holds a full copy of the data. Before a disk leaves the building, wipe it (`blkdiscard`, or a full overwrite) or, better, keep the data encrypted from the start: `storage-protect-luks`.
- `mdadm --create` or `--zero-superblock` on the wrong disk destroys an array. Prove the disk first (`lsblk`, `mdadm --examine`).

## Further consideration

1. Your two mirror members came from the same box, bought the same day. Why does that raise the chance of losing the array during a rebuild, and what would you do about it?
2. When would you rather have a third active member (`--raid-devices=3`) than a hot spare?

## Reference

- [mdadm(8)](https://manpages.debian.org/trixie/mdadm/mdadm.8.en.html): `MDADM_NO_UDEV` (What's real here); create, manage and misc modes; `--run`, `--level`, `--raid-devices`, the default 1.2 metadata, `--wait`, `--fail`, `--remove`, `--add` (re-add or spare), `--zero-superblock`, `--detail --brief` and `--scan` as a prototype for mdadm.conf, `--assemble --scan`, `--stop`, `--examine`; device names under `/dev/md/` and the free unit number, the monitor's events, the consistency policy, when a disk is re-added, and replacing a disk that stays in service (all Parts, Security lens)
- [md(4)](https://manpages.debian.org/trixie/mdadm/md.4.en.html): the version 1 superblock and where 1.2 puts it, recovery onto a spare, `/proc/mdstat`, `md/sync_action` (`check`, `repair`), `mismatch_cnt`, `sync_speed_max` and the system-wide `speed_limit_min` and `speed_limit_max` defaults, how a mirror shares out reads, and what md does after a read or write error (Introduction, Concepts, Parts 3 and 4, Going deeper)
- [mdadm.conf(5)](https://manpages.debian.org/trixie/mdadm/mdadm.conf.5.en.html): `DEVICE` (shell patterns, and `partitions` when there is no line), `ARRAY` and `uuid=`, `HOMEHOST`, `MAILADDR` (Part 5, Security lens)
- [mke2fs(8)](https://manpages.debian.org/trixie/e2fsprogs/mke2fs.8.en.html): `-q` and `-L` (Part 2)
- [sha256sum(1)](https://manpages.debian.org/trixie/coreutils/sha256sum.1.en.html) and [seq(1)](https://manpages.debian.org/trixie/coreutils/seq.1.en.html): the checksum, `-c`, and `-f` (Part 2)
- [findmnt(8)](https://manpages.debian.org/trixie/util-linux/findmnt.8.en.html) and [lsblk(8)](https://manpages.debian.org/trixie/util-linux/lsblk.8.en.html) (Parts 2 and 4)
- Measured on `srv1`: every output above (all Parts)
