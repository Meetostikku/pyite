# Disks and partition tables

## Introduction

**What it is and the problem it solves.** The reading `storage-primer` followed a file down the storage stack: a disk is only a row of numbered sectors, and each layer above it adds one piece of order. This lab works on the lowest layer, the **partition table**: the list at the front of a disk that divides its sectors into separate runs, each kept for one job. Without it, a disk is one space, and a program that fills it with logs leaves no room for anything else.

**Where it came from.** The older kind of table, the master boot record (MBR), shares a single sector with the PC's start-up program, and that squeeze set its limits: four entries and 32-bit sector numbers that stop at 2 TiB ([Rod Smith](https://www.rodsbooks.com/gdisk/whatsgpt.html)). Intel created the GUID Partition Table (GPT) as part of its Extensible Firmware Interface, meant to replace the PC's old start-up firmware ([Rod Smith, 2012](https://developer.ibm.com/tutorials/l-gpt/)). The Unified Extensible Firmware Interface (UEFI) is based on that interface ([UEFI Forum](https://uefi.org/faq)). Concepts shows how GPT answers each of the MBR's limits.

**Where it's used today.** Every new disk gets a partition table before it holds anything, whether it is a physical drive or a cloud server's virtual disk. New servers use GPT. Cameras, televisions and other small devices often don't recognize GPT, so memory cards and flash drives for them still use MBR ([Rod Smith, "What's a GPT?"](https://www.rodsbooks.com/gdisk/whatsgpt.html)).

**Where this lab fits.** It is lab 1 of the series `storage-disks` in the module on disks, file systems and mounts. `storage-disks-filesystems` then makes file systems on the partitions you cut here, `storage-disks-mounts` mounts them, and `storage-disks-swap` sets up swap.

## Before you start

- `shell-files-tree`: devices in `/dev` and the Filesystem Hierarchy Standard (FHS).
- From the shell module: pipes and sending a command's output to a file.
- The reading `storage-primer`: sectors, partitions and the two kinds of table. It explains them in more depth; this lab gives the short version the tasks need.

This is lab 1 of a series of four on the same two disks. Lab 2 makes file systems on the partitions, lab 3 mounts them, and lab 4 sets up swap.

## Scenario

You look after `srv1`, the office's Linux server. Two new, empty disks have just been fitted. One is 2 GiB, for the office's data and logs. The other is 1 GiB. Its first part will hold pictures from a camera that only understands the File Allocation Table (FAT) file system of memory cards.

Before anything can be stored on them, each disk needs a partition table: the map that says which part of the disk is used for what. In this lab you find the disks, cut a modern table into one and an old-style table into the other, grow a partition, and save a table to a file.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

`srv1` is a lab container that runs systemd as its first process, as a real server does. Open a terminal on it from the topology; you are `root`.

## Concepts for this lab

### A disk is a row of numbered sectors

Picture a disk as a very long street of identical houses, numbered from 0. To the kernel, a disk is exactly that: one long row of fixed-size blocks called **sectors**. Every sector on `srv1`'s disks is 512 bytes, so the 2 GiB disk is 4194304 sectors. (`fdisk -l` prints the size: `Sector size (logical/physical): 512 bytes / 512 bytes`.)

A program asks for "sector 2048" and gets those 512 bytes. The disk doesn't know or care what they mean. Addressing a disk by sector number is called **logical block addressing (LBA)**, and a sector number is often just called an LBA.

A plain row of numbers was itself a step forward. The first partition tables on PCs named a place by its position inside the machinery: which cylinder, which head, which sector along the track. That works only if you know how the disk is built, and the 24 bits set aside for it don't suffice for a large disk ([fdisk(8), Debian 13](https://manpages.debian.org/trixie/fdisk/fdisk.8.en.html)). Counting from 0 needs no such knowledge. The same number means the same place on a spinning disk, a flash drive or the image files of this lab.

### Partitions and the partition table

A **partition** is a run of sectors: a start and a length. One partition can hold a file system for data, another swap, a third logs, and each is managed on its own. The **partition table** is the list of partitions, written in the first sectors of the disk.

Why cut a disk up at all? Suppose the office's logs and its data share one space, and a faulty program writes logs all night. In the morning there is no room left for the data either. A partition is a wall between the two: the logs can fill their own side and no more. The price is that walls don't move by themselves. Free space on one side is no help to the other until somebody changes the table.

The table is only a description. The disk will read and write any sector, whatever the table says. It is the kernel and the tools that read the list and respect it, so a damaged table can make perfectly good data unreachable.

### Two kinds of table

Both kinds of table do the same job: they list each partition's start and length. They differ in how many partitions they can list, how large a disk they can describe, and whether they keep a spare copy.

The **master boot record (MBR)** table is the older kind:

- It sits in sector 0: four 16-byte entries starting at byte 446, then the two bytes `55 AA` at byte 510 to mark it as valid.
- Each entry holds a start and a length as 32-bit sector numbers. With 512-byte sectors, that means nothing past 2 TiB can be described.
- Each entry also has a one-byte **type**, such as `83` for Linux or `c` for FAT32.
- With only four entries, more partitions need a trick: one entry becomes an **extended** partition that holds a chain of **logical** ones.

The **GUID Partition Table (GPT)** is the newer kind. It comes from the **Unified Extensible Firmware Interface (UEFI)** specification, the standard for the firmware that starts a modern computer:

- It keeps a header in sector 1 that starts with the text `EFI PART`, and an array of 128 entries from sector 2. A second copy of both sits at the very end of the disk.
- Its numbers are 64-bit, so its size limit is far beyond any disk made today.
- An entry names its type with a **globally unique identifier (GUID)**, a 128-bit number. It also has a second GUID that identifies that one partition, and a name you choose.
- Sector 0 holds a "protective" MBR. It says "the whole disk is one partition of type `ee`", so old tools that know only MBR see the disk as in use and leave it alone.

| | MBR | GPT |
|---|---|---|
| Where | sector 0 | sector 1 onwards, with a copy at the end |
| Entries | 4 (one can be extended) | 128 |
| Largest disk, 512-byte sectors | 2 TiB | far beyond any disk made |
| Type | one byte (`83`, `c`) | a type GUID |
| Spare copy | none | at the end of the disk |

New servers use GPT. MBR is still met on older servers and on removable media such as memory cards.

Most of the MBR's limits come from one squeeze: the start-up program and the table share a single sector. Each entry has 32 bits for a sector number, enough to count 2 TiB in sectors of 512 bytes, and no unused room to make the number longer. The one-byte type is tight as well. The code 82, for example, can mean Linux swap or a table used by Solaris, another Unix ([Rod Smith, "What's a GPT?"](https://www.rodsbooks.com/gdisk/whatsgpt.html)).

GPT was designed later, to replace that table. Read the specification's list of advantages next to the table above and you see each old complaint answered: 64-bit sector numbers, many partitions, a spare copy, checksums, and an identifier for every partition ([UEFI 2.10, §5.1](https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html)).

Why such long identifiers? A 128-bit number needs no central office to hand it out. Any computer can make one on the spot, for any new partition, and expect it to be unique ([Request for Comments (RFC) 9562 §2](https://www.rfc-editor.org/rfc/rfc9562.html#section-2)). One byte allows only 256 types, so somebody has to keep the list, and clashes happen anyway.

The protective MBR solves a different problem: old tools. A program written before GPT looks in sector 0 and nowhere else. If it found nothing there, it would take a full disk for an empty one. With the protective entry it sees one large partition of a kind it doesn't know, and that is the stated purpose ([Microsoft](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/windows-and-gpt-faq)).

<details class="deeper"><summary>Going deeper: how the checksums and the spare copy work together</summary>

Two copies are only useful if you can tell which one is good. For that, the header holds two checksums: one over the header itself and one over the list of partitions. Each is a cyclic redundancy check, a short number computed from the bytes. If a byte changes by accident, the stored number and a fresh one no longer agree.

A tool that opens the disk checks both. If the front copy fails, it must look at the last sector of the disk, and if the copy there is sound, it should restore the front from it. The specification wants the user asked first, and always told.

The order of writing matters too. A tool must update the copy at the end before the one at the front. The specification gives the case of a disk that has grown: if the update is interrupted, the spare is already in its proper place at the new end ([UEFI 2.10, §5.3.2](https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html)).

That rule has a practical side. The spare is found by looking at the last sector, so when a virtual disk is enlarged, the spare is suddenly in the middle and has to be moved.

</details>

### The tools

All of these come with Debian, and each can read both kinds of table:

| Tool | From | Good at |
|---|---|---|
| `lsblk` | util-linux | the tree of disks and partitions the kernel knows |
| `fdisk` | util-linux | menus for MBR and GPT; nothing is written until `w` |
| `gdisk`, `sgdisk` | GPT fdisk | GPT; `sgdisk` takes every change as options, for scripts |
| `sfdisk` | util-linux | tables as text: dump one to a file, write one from a file, change one partition |
| `parted` | GNU | prints in any unit (`unit MiB print`) |

### What's real here

On a real server, a new disk is hardware, or, on a virtual machine or cloud server, a virtual disk handed over by the host. The kernel finds it at boot and names it (`sdb`, `sdc`), and the kernel's device file system (devtmpfs) creates the file `/dev/sdb` that programs open, while a service called **udev** sets its permissions and adds extra names (symlinks).

`srv1` is a container, and a container gets no disks of its own. So the lab stands in for each step:

| Real server | On `srv1` |
|---|---|
| a physical or virtual disk | an image file in the lab's virtual machine (VM): 2 GiB for `sdb`, 1 GiB for `sdc` |
| the kernel's disk driver finds it | a **loop device**, a kernel feature that makes a file look like a disk; the kernel calls them `loop0` and `loop1` |
| the kernel (devtmpfs) makes `/dev/sdb` and `/dev/sdb1` ..., udev adjusts permissions and links | the lab makes `/dev/sdb` and `/dev/sdc`, and a small service, `pyite-disks.service`, makes the partition nodes five times a second |

The lab also takes the VM's own disks out of `srv1`'s `/dev`, so nothing you do here can reach them.

**What is real:** the partition tables. Every byte that `sgdisk`, `fdisk` and `sfdisk` write lands in the image file exactly where it would land on a disk, and the tools can't tell the difference.

**What differs**, and where you'll notice it:

- `lsblk` reads the kernel's list in `/sys/block`, where the disks are `loop0` and `loop1`. It still lists the VM's disk `vda`, which you can see but not open. `fdisk`, `sgdisk`, `sfdisk` and `parted` work on the names you give them.
- `parted` can read the tables here, but a change from `parted` ends with a long "bug in GNU Parted" message, because it looks the disk up in `/sys/block` as `sdb`. The change is still made. Use the other tools to change tables in this lab.
- A real disk has a model and a serial number that help prove which disk is which (Security lens). The lab's disks are plain files.

## Part 1 — Finding the disks

### The idea

Before you touch a disk, prove which one it is. The worst storage mistake is a correct command on the wrong disk. On `srv1` that matters twice over, because the same disk has two names: the kernel's (`loop0`) and the one you use (`/dev/sdb`).

The proof is the **device number**. Every disk and partition the kernel knows has a pair of numbers, the **major** and **minor** numbers. The major number says which driver handles it (7 is the loop driver); the minor number says which device of that driver. A file in `/dev` is only a name attached to such a pair.

**Predict.** `lsblk` will list `loop0` and `loop1`, not `sdb` and `sdc`. If `/dev/sdb` and `loop0` are the same disk, what will they have in common, and in which column of each command's output will you look?

### See it

```show
title: "What the kernel sees, what you use"
text: "Step through the three commands of Part 1: the kernel's list, the lab's helper, and fdisk on the name you use."
simplifies: "Output trimmed: lsblk's vda partitions and fdisk's last lines are cut. On a real server the kernel names the disk sdb itself and creates /dev/sdb in its device file system (devtmpfs); here pyite-disks does both jobs."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "storage-disks-partitions README, Part 1 (util-linux on pyite/linux)"}
simulate:
  - caption: "lsblk reads the kernel's list. The new disks are loop0 and loop1, numbers 7:0 and 7:1; vda is the VM's own disk, seen but out of reach."
    run:
      cmd: lsblk
      out: |
        NAME    MAJ:MIN RM  SIZE RO TYPE MOUNTPOINTS
        loop0     7:0    0    2G  0 loop
        loop1     7:1    0    1G  0 loop
        vda     253:0    0   60G  0 disk
      hl: {"7:0": info, "loop0": info}
  - caption: "The lab's helper says which image file stands behind each name: sdb is loop0, sdc is loop1."
    run:
      cmd: pyite-disks list
      out: |
        sdb loop0 /var/lib/pyite-disks/nf-lst--storage-disks-srv1/sdb.img
        sdc loop1 /var/lib/pyite-disks/nf-lst--storage-disks-srv1/sdc.img
      hl: {"sdb loop0": info}
  - caption: "fdisk opens /dev/sdb, the name you use: 2 GiB, 4194304 sectors of 512 bytes, and no partition lines, because there is no table yet."
    run:
      cmd: fdisk -l /dev/sdb
      out: |
        Disk /dev/sdb: 2 GiB, 2147483648 bytes, 4194304 sectors
        Units: sectors of 1 * 512 = 512 bytes
        Sector size (logical/physical): 512 bytes / 512 bytes
      hl: {"4194304 sectors": ok}
```

Four commands, each answering one question:

| Command | What it answers |
|---|---|
| `lsblk` | which block devices (disks and partitions) the kernel knows, as a tree |
| `pyite-disks list` | the lab's own helper, not found on a real server: which image file and loop device stand behind each lab disk |
| `fdisk -l /dev/sdb` | `-l` lists the disk's size and partition table, then exits; it changes nothing |
| `ls -l /dev/sdb` | the long listing of the device file: for a device, the major and minor numbers stand where a file's size would be |

```bash on:srv1
lsblk
pyite-disks list
fdisk -l /dev/sdb
ls -l /dev/sdb
```

```text
root@srv1:~# lsblk
NAME    MAJ:MIN RM  SIZE RO TYPE MOUNTPOINTS
loop0     7:0    0    2G  0 loop
loop1     7:1    0    1G  0 loop
vda     253:0    0   60G  0 disk
├─vda1  253:1    0   59G  0 part /etc/hosts
...
root@srv1:~# pyite-disks list
sdb loop0 /var/lib/pyite-disks/nf-lst--storage-disks-srv1/sdb.img
sdc loop1 /var/lib/pyite-disks/nf-lst--storage-disks-srv1/sdc.img
root@srv1:~# fdisk -l /dev/sdb
Disk /dev/sdb: 2 GiB, 2147483648 bytes, 4194304 sectors
Units: sectors of 1 * 512 = 512 bytes
Sector size (logical/physical): 512 bytes / 512 bytes
I/O size (minimum/optimal): 512 bytes / 512 bytes
```

Reading the output:

- **`lsblk`**: `NAME` is the kernel's name; `MAJ:MIN` the device number; `RM` 1 for a removable device; `SIZE`; `RO` 1 for read-only; `TYPE` `loop`, `disk` or `part` (partition); `MOUNTPOINTS` where it is mounted. `vda` is the VM's own disk, seen but out of reach.
- **`pyite-disks list`**: the lab name, the loop device, and the image file behind it.
- **`fdisk -l`**: the size three ways (2 GiB, 2147483648 bytes, 4194304 sectors), the unit it counts in (sectors of 512 bytes), and the sector size. No partition lines follow, because the disk has no table yet.

`ls -l /dev/sd*` shows both disks as block devices (`b` at the start of the line). `blockdev --getsize64 /dev/sdb` gives the size in bytes, `2147483648`.

### What happened

The sizes agree: 4194304 sectors of 512 bytes is 2147483648 bytes, exactly 2 GiB. The names don't. The major and minor numbers (`7:0`) are the device's real identity; names in `/dev` are only labels on them. `ls -l /dev/sdb` shows `7, 0`, the same as `loop0` in `lsblk`. That is how you can be sure `/dev/sdb` and `loop0` are one disk, and so that what you do next lands on the right one.

Why does the system keep numbers behind the names? The kernel usually gives a disk its name by the order in which it was discovered, and the manual page of udev calls such names unpredictable ([udev(7), Debian 13](https://manpages.debian.org/trixie/udev/udev.7.en.html)). Add a disk, and what was the second one may come up as the third.

So the habit you practiced here is worth keeping. Don't trust that a name still means what it meant last month. Look at the size and at what is on the disk, every time, before you write.

```quiz
question: "lsblk lists loop0 as 7:0, and ls -l /dev/sdb shows 7, 0. What does that tell you?"
choices:
  - text: "They are the same disk: the kernel finds a device by its major and minor numbers, not by its name"
    correct: true
    why: "A node in /dev is only a name for a device number. Two nodes with the same numbers open the same disk."
  - text: "They are two disks that happen to be the same size"
    why: "Two disks never share a device number; the numbers are how the kernel tells devices apart."
  - text: "/dev/sdb is a partition of loop0"
    why: "A partition gets its own minor number (or major 259 for loop partitions); it never has the same pair as the whole disk."
```

## Part 2 — A GUID Partition Table

### The idea

The data disk gets three partitions: `data` (512 MiB) for files, `swap` (256 MiB) for lab 4, and `logs` (512 MiB). That leaves free space at the end, which Part 4 uses. `sgdisk` makes all three in one command.

Each partition takes three options, all keyed by the partition number:

| Option | Meaning | Here |
|---|---|---|
| `-n1:0:+512M` | new partition: number`:`start`:`end | partition 1; start `0` means "the default", the first free sector; end `+512M` means 512 MiB after the start |
| `-t1:8300` | type code of partition 1 | `8300`, Linux file system (`8200` is Linux swap; `sgdisk -L` lists them all) |
| `-c1:data` | name of partition 1 | `data` |
| `/dev/sdb` | the disk to change | |

The same three options repeat for partitions 2 and 3. `sgdisk -p /dev/sdb` then prints the table.

**Predict.** The first sector a GPT leaves for partitions on this disk is 34, and `-n1:0:+512M` asks for "the default" start. At which sector will `data` start?

### See it

```show
title: "Where a GPT lives on the disk"
text: "Step along /dev/sdb from sector 0 to its last sector, 4194303: what sgdisk writes where."
simplifies: "Not to scale: each column is one region, its sector range on top. The 2014 unused sectors from 34 to 2047, before the first partition, are left out."
scene:
  type: lanes
  from: "storage-disks-partitions README, Task 1 (sgdisk -p, sfdisk -d)"
  lanes: [{sdb: /dev/sdb}]
  slots: [{s0: "0"}, {s1: "1"}, {s2: "2-33"}, {p1: "2048-1050623"}, {p2: "1050624-1574911"}, {p3: "1574912-2623487"}, {fr: "2623488-4194270"}, {bk: "4194271-4194303"}]
  items:
    - {id: mbr, lane: sdb, at: s0, text: "guard (protective MBR)", hidden: true}
    - {id: hdr, lane: sdb, at: s1, text: "table header (GPT)", hidden: true}
    - {id: ent, lane: sdb, at: s2, text: "list of 128 entries", hidden: true}
    - {id: data, lane: sdb, at: p1, text: 1 data 512 MiB, hidden: true}
    - {id: swap, lane: sdb, at: p2, text: 2 swap 256 MiB, hidden: true}
    - {id: logs, lane: sdb, at: p3, text: 3 logs 512 MiB, hidden: true}
    - {id: free, lane: sdb, at: fr, text: free, hidden: true}
    - {id: bak, lane: sdb, at: bk, text: "backup copy of the table", hidden: true}
simulate:
  - caption: "Sector 0: a guard for old tools (protective MBR). Its one entry, of type ee, covers the whole disk, so tools that know only MBR see the disk as taken."
    pins: {now: s0}
    add: [mbr]
  - caption: "Sector 1: the table's header (GPT header), starting with EFI PART, with the disk's GUID and where the entries are."
    pins: {now: s1}
    add: [hdr]
  - caption: "Sectors 2 to 33: 128 entries of 128 bytes. sgdisk -p says the first usable sector is 34."
    pins: {now: s2}
    add: [ent]
  - caption: "The three partitions, each starting on a 2048-sector (1 MiB) boundary, each right after the one before."
    pins: {now: p2}
    add: [data, swap, logs]
    mark: {data: "Linux (8300)", swap: "swap (8200)", logs: "Linux (8300)"}
  - caption: "Up to the last usable sector, 4194270, nothing is used yet: the free space Part 4 grows into."
    pins: {now: fr}
    add: [free]
  - caption: "The last 33 sectors: a copy of the entries and the header. If the front is damaged, gdisk can rebuild it from the back."
    pins: {now: bk}
    add: [bak]
```

**Task 1.** Make a GPT on `/dev/sdb` with the three partitions, then print it:

```bash on:srv1
sgdisk -n1:0:+512M -t1:8300 -c1:data -n2:0:+256M -t2:8200 -c2:swap -n3:0:+512M -t3:8300 -c3:logs /dev/sdb
sgdisk -p /dev/sdb
```

```text
root@srv1:~# sgdisk -n1:0:+512M -t1:8300 -c1:data -n2:0:+256M -t2:8200 -c2:swap -n3:0:+512M -t3:8300 -c3:logs /dev/sdb
Creating new GPT entries in memory.
The operation has completed successfully.
root@srv1:~# sgdisk -p /dev/sdb
Disk /dev/sdb: 4194304 sectors, 2.0 GiB
...
First usable sector is 34, last usable sector is 4194270
Partitions will be aligned on 2048-sector boundaries
Total free space is 1572797 sectors (768.0 MiB)

Number  Start (sector)    End (sector)  Size       Code  Name
   1            2048         1050623   512.0 MiB   8300  data
   2         1050624         1574911   256.0 MiB   8200  swap
   3         1574912         2623487   512.0 MiB   8300  logs
```

`ls /dev/sdb*` now shows `sdb1`, `sdb2` and `sdb3`.

Reading the output:

- `Creating new GPT entries in memory.`: the disk had no table, so `sgdisk` started a fresh one; `completed successfully` means it was written.
- `First usable sector is 34, last usable sector is 4194270`: the space the table leaves for partitions. Everything before 34 and after 4194270 belongs to the table and its copy.
- `aligned on 2048-sector boundaries`: every partition starts on a multiple of 2048 sectors (1 MiB).
- `Total free space`: what no partition uses yet, 768 MiB.
- The table: each partition's number, first and last sector, size, type code and name.

### What happened

`sgdisk` placed the first partition at 2048, not 34: it aligns partitions to 1 MiB. Each partition starts on the sector after the previous one ends, and the sizes check out: `data` runs from 2048 to 1050623, which is 1048576 sectors, and 1048576 × 512 bytes is 512 MiB. Three partitions take 1280 MiB of the 2 GiB, which is why about 768 MiB is still free.

Why leave a gap of 2014 sectors, about 1 MiB, unused? Because the 512-byte sector is not always the disk's true unit. A disk may store its data in larger blocks inside, and a redundant array of independent disks (RAID) works in larger stripes still. A partition should start where one of those larger pieces starts.

The specification offers a shortcut: rather than finding out every size, align to a boundary so large that it suits most of them, and 1 MiB is its example ([UEFI 2.10, §5.3.1](https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html)). On a 2 GiB disk, a megabyte is a small price for not having to ask.

<details class="deeper"><summary>Going deeper: from sector 63 to sector 2048</summary>

On older disks you may find a first partition that starts at sector 63. That number comes from the old way of addressing. Hard disks almost always claimed a shape built on the number 63, and partitioning tools liked to begin at a multiple of it, even though the claimed shape had become a fiction.

Then the disks changed. From December 2009, makers sold drives that store data in blocks of 4096 bytes but still present sectors of 512 bytes, so that existing systems keep working. Eight small sectors make one real block. 63 is not a multiple of 8, so a partition that starts there begins partway through a block. 2048 is a multiple of 8, and of every larger power of two up to itself.

Windows Vista and later start partitions at 1 MiB boundaries, and GPT fdisk moved the same way ([Rod Smith, "Partitioning Advice"](https://www.rodsbooks.com/gdisk/advice.html)). What a badly placed start costs is left for you: it is the second question under Further consideration.

</details>

<details class="deeper"><summary>Going deeper: see both GPT headers with od</summary>

You can see both headers for yourself with `od`, which prints raw bytes. `od -A d -c -j 512 -N 8 /dev/sdb` prints `E F I   P A R T` at byte 512 (sector 1). Its options: `-A d` numbers the lines in decimal bytes, `-c` prints each byte as a character, `-j 512` skips the first 512 bytes (sector 0), and `-N 8` reads 8 bytes. The same command with `-j $((2*1024*1024*1024-512))` skips to the last sector of the 2 GiB disk and prints the text again: the backup header.

</details>

`sfdisk -d /dev/sdb` shows what is really stored for each partition, the type GUID and the partition's own GUID:

```text
/dev/sdb1 : start=        2048, size=     1048576, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, uuid=130E90D2-3733-4A57-91A2-F06E59390069, name="data"
/dev/sdb2 : start=     1050624, size=      524288, type=0657FD6D-A4AB-43C4-84E5-0933C84B4F4F, uuid=6D0FDABB-D24E-4369-9BF8-511F147AC0E2, name="swap"
```

The code `8300` is only `sgdisk`'s short name for the type GUID `0FC63DAF-...`. Your own `uuid=` values differ: they are made at random.

Even 128 bits don't help if people choose the same number on purpose. Linux once used the same type GUID as Windows for its data partitions, so the type couldn't tell the two apart. The Linux value you see here was introduced later to end that ([Rod Smith, "What's a GPT?"](https://www.rodsbooks.com/gdisk/whatsgpt.html)). Each partition's own GUID has no such story: it is made fresh every time.

```quiz
question: "sgdisk -p shows code 8300 for data. What is stored in the partition's entry on the disk?"
choices:
  - text: "The type GUID 0FC63DAF-8483-4772-8E79-3D69D8477DE4"
    correct: true
    why: "A GPT entry holds a 16-byte type GUID; 8300 is only sgdisk's short name for it, as sfdisk -d shows."
  - text: "The two bytes 83 00"
    why: "That is how an MBR entry would hold a type, in one byte (83). A GPT entry has no such field."
  - text: "The name data"
    why: "The name is stored too, but in its own field. The type is separate, and tools such as systemd read it to know what the partition is for."
```

```quiz
question: "Someone zeroes sector 1 of /dev/sdb by mistake. What happens to the GPT?"
choices:
  - text: "It can be recovered from the backup header and entries in the last 33 sectors"
    correct: true
    why: "The UEFI specification keeps a second header and entry array at the end of the disk and has software use it when the first header's checksum is bad; gdisk's recovery menu rebuilds the front from it."
  - text: "Nothing: the protective MBR in sector 0 still describes the partitions"
    why: "The protective MBR describes one partition of type ee covering the disk, not data, swap and logs."
  - text: "The partitions are gone for good, though their data is still on the disk"
    why: "That is true for an MBR table, which has no copy. GPT keeps one at the end of the disk for this case."
```

## Part 3 — An MBR table with fdisk

### The idea

The camera reads only FAT on an MBR disk, so `/dev/sdc` gets an old-style table:

- `sdc1`, 256 MiB, type `c` (FAT32 with LBA), for the camera;
- `sdc2`, 512 MiB, type `83` (Linux), for an archive in lab 2.

The camera is a typical case. Small devices such as cameras and televisions often don't recognize a GPT, so the older table is still the safe choice for a card or stick that has to work in them ([Rod Smith, "What's a GPT?"](https://www.rodsbooks.com/gdisk/whatsgpt.html)). On a disk this small, the MBR's limits don't hurt: 1 GiB is far below 2 TiB, and two partitions fit in four entries.

`fdisk` works from one-letter commands and keeps every change in its own copy of the table, in memory, until you type `w`. `q` leaves without writing. That makes it safe to explore: `m` lists the commands, and `p` prints the table as it would be.

There is a good reason to work on a copy. A half-finished table is a wrong table: between deleting one partition and adding its replacement, the list doesn't describe the disk. By holding everything back until you are done, the disk goes from one complete table to the next. The cost is that you can forget the last step and leave with nothing changed.

When you add a partition with `n`, `fdisk` asks four questions in turn: the kind (`p` for primary, one of the four real entries), the number, the first sector, and the last sector or size. Pressing Enter takes the default it offers.

| You type | What it does |
|---|---|
| `o` | start a new, empty MBR table |
| `n`, `p`, `1` | new primary partition, number 1 |
| Enter | first sector: take the default, the first free aligned sector |
| `+256M` | last sector: 256 MiB after the first |
| `t`, `c` | change the type; with only one partition, `fdisk` picks it itself; the type becomes `c` |
| `n`, `p`, `2`, Enter, `+512M` | the second partition, 512 MiB, starting right after the first |
| `p` | print the table as it stands in memory |
| `w` | write it to the disk and quit |

**Predict.** `sdc1` starts at sector 2048 and is 256 MiB, which is 524288 sectors of 512 bytes. At which sector will `sdc2` start?

### See it

```show
title: "fdisk writes nothing until w"
text: "Step through Task 2: each command changes fdisk's copy of the table in memory; only w puts it on the disk."
simplifies: "fdisk also asks the kernel to read the new table after w; that step is folded into the last one."
stage:
  nodes:
    you: {at: [60, 130], icon: "⌨", label: "fdisk /dev/sdc"}
    mem: {at: [300, 40], icon: "🧠", label: "fdisk's copy"}
    disk: {at: [300, 220], icon: "💾", label: "sector 0 of sdc"}
  links:
    - you-mem
    - mem-disk
tables:
  "fdisk's copy":
    columns: [partition, type]
    rows: []
  "on the disk":
    columns: [partition, type]
    rows: []
simulate:
  - caption: "o: a new, empty MBR table, in memory only. The disk is still blank."
    send: [{from: you, to: mem, label: "o", color: "#1c7ed6"}]
  - caption: "n, p, 1: partition 1, 256 MiB. fdisk gives every new partition type 83, Linux."
    send: [{from: you, to: mem, label: "n p 1", color: "#1c7ed6"}]
    tables: {"fdisk's copy": {set: [[sdc1, "83 Linux"]]}}
  - caption: "t, c: partition 1 becomes W95 FAT32 (LBA). Then n, p, 2 adds the second partition."
    send: [{from: you, to: mem, label: "t c / n p 2", color: "#1c7ed6"}]
    tables: {"fdisk's copy": {set: [[sdc1, "c FAT32"], [sdc2, "83 Linux"]]}}
  - caption: "w: the 64 bytes of the table and 55 AA go into sector 0. Only now does the disk change. q instead of w would have left it blank."
    send: [{from: mem, to: disk, label: "w", color: "#2b8a3e"}]
    tables: {"on the disk": {set: [[sdc1, "c FAT32"], [sdc2, "83 Linux"]]}}
```

**Task 2.** Run `fdisk /dev/sdc` and type, one per line: `o` (new MBR table), `n`, `p`, `1`, Enter, `+256M` (first partition), `t`, `c` (its type), `n`, `p`, `2`, Enter, `+512M` (second partition), `p` to look, and `w` to write. Then check what reached the disk:

```bash on:srv1
fdisk -l /dev/sdc
```

```text
root@srv1:~# fdisk -l /dev/sdc
...
Disklabel type: dos
...
Device     Boot  Start     End Sectors  Size Id Type
/dev/sdc1         2048  526335  524288  256M  c W95 FAT32 (LBA)
/dev/sdc2       526336 1574911 1048576  512M 83 Linux
```

`fdisk` calls an MBR table `dos`. Its answer to `t` was `Changed type of partition 'Linux' to 'W95 FAT32 (LBA)'`.

Reading the table: `Boot` would show `*` for a partition marked bootable (none here); `Start` and `End` are the first and last sectors; `Sectors` the length; `Id` the one-byte type; `Type` its name.

### What happened

`sdc2` starts at 526336, right after `sdc1` ends at 526335: 2048 + 524288 = 526336. Both types are what you asked for, and because you saw them in `fdisk -l`, which reads the disk, you know `w` wrote them.

The whole table is 64 bytes in sector 0. `od -A d -t x1 -j 446 -N 32 /dev/sdc` shows the two used entries: `-t x1` prints each byte in hexadecimal, `-j 446` skips to the first entry, and `-N 32` reads two entries of 16 bytes.

```text
0000446 00 20 21 00 0c c2 22 20 00 08 00 00 00 00 08 00
0000462 00 c2 23 20 83 08 26 62 00 08 08 00 00 00 10 00
```

Byte 4 of each entry, counting from 0, is the type (`0c`, `83`). The last eight bytes are the start and the length, stored least significant byte first: `00 08 00 00` is 0x800, sector 2048, and `00 00 08 00` is 0x80000, 524288 sectors. The bytes in between are the old cylinder-head-sector (CHS) form of the same addresses. The manual calls this form deprecated, and modern systems mostly ignore the values (fdisk(8); Rod Smith, "What's a GPT?").

Writing the table is only half of the change. The kernel read the old table earlier and works from its own list. So after writing, fdisk asks the kernel to read the table again ([fdisk(8), Debian 13](https://manpages.debian.org/trixie/fdisk/fdisk.8.en.html)). If a new partition is in the table but not in the kernel's list, this second half is the one to look at.

<details class="deeper"><summary>Going deeper: how an MBR gets past four partitions</summary>

Four entries looked enough once, and later it wasn't. The table couldn't grow, so the answer was a box inside the box. One of the four entries is marked as an extended partition, and the space inside it holds further partitions, called logical ones.

There is no second list for them. Each logical partition has a small descriptor just before it, which also says where to find the next. Linux numbers them from 5, because 1 to 4 belong to the main entries whether or not those are used ([fdisk(8), Debian 13](https://manpages.debian.org/trixie/fdisk/fdisk.8.en.html)).

A chain has the weakness of any chain. Damage one link, and every partition after it can no longer be found, although its data is untouched. GPT needs no such trick: its entries sit side by side in one list, and the specification reserves room for at least 128.

</details>

```quiz
question: "You typed n four times in fdisk and then q. What is on /dev/sdc?"
choices:
  - text: "Whatever was there before"
    correct: true
    why: "fdisk keeps every change in memory until w (fdisk(8)); q leaves without writing."
  - text: "Four new partitions"
    why: "They existed only in fdisk's copy of the table. Nothing reached sector 0."
  - text: "An empty MBR table"
    why: "Even o, the new empty table, is kept in memory until w."
```

```quiz
question: "The last four bytes of sdc1's MBR entry are 00 00 08 00. What do they mean?"
choices:
  - text: "The partition is 0x80000 = 524288 sectors, 256 MiB long"
    correct: true
    why: "The last field of an entry is the length in sectors, least significant byte first: 00 00 08 00 reads as 0x00080000."
  - text: "The partition starts at sector 2048"
    why: "The start is the field before it, 00 08 00 00, which is 0x800 = 2048."
  - text: "The partition is 0x00000800 sectors long, 1 MiB"
    why: "That reads the bytes most significant first. MBR numbers are stored least significant byte first."
```

## Part 4 — Growing a partition and saving the table

### The idea

The logs partition will fill first. Most of the 768 MiB that `sgdisk -p` reported free lies right after it. A partition can grow into free space that follows it without moving its start, so the data on it stays where it is. (The file system on it must then grow too; lab 2 shows `resize2fs` and `xfs_growfs`.)

Notice what makes this easy: the free space comes directly after the partition. An entry holds one start and one length (a GPT entry, a first and a last sector), so a partition is always a single unbroken run. It can't use free space somewhere else on the disk. Growing the swap partition would be a different matter, because the logs partition stands in the way. The series on logical volumes in this module shows a layer that removes this limit.

`sfdisk` treats a partition table as lines of text. Task 3 uses that:

| Piece | Meaning |
|---|---|
| `echo ', +'` | prints the line `, +` |
| the vertical bar between them | a pipe: hands that line to `sfdisk` as its input |
| `sfdisk -N 3 /dev/sdb` | change only partition 3 of `/dev/sdb`, using the line it reads |
| `, +` | the fields are start, then size, separated by a comma. The start is empty, so it keeps its old value; `+` asks for the largest size that fits |
| `parted -s /dev/sdb unit MiB print` | `-s` runs `parted` without questions; `unit MiB` counts in MiB; `print` shows the table |

A table is small, and a copy saved as text can put it back after a mistake. `sfdisk -d` (dump) prints the table in the same text form, and `sfdisk /dev/sdb < /root/sdb.sfdisk` writes a saved copy back.

A text copy has two more advantages over a copy of the raw sectors. You can read it and see at once what the disk looked like, and you can compare it with the present table line by line.

**Predict.** `sdb3` starts at sector 1574912, and Task 1 showed that the last usable sector is 4194270. How many sectors long will `sdb3` be once it reaches the end?

### See it

```show
title: "Growing the last partition"
text: "Step through sfdisk -N 3: the start stays, the end moves into the free space, and what was on the partition is not touched."
simplifies: "Not to scale, and the GPT's own sectors at both ends are left out. Shrinking, not drawn, is the dangerous direction: a partition made smaller than its file system cuts off data, so the file system is always shrunk first."
scene:
  type: lanes
  from: "storage-disks-partitions README, Task 3 (sfdisk -N 3 Old/New situation)"
  lanes: [{old: before}, {new: after}]
  slots: [{p1: "2048-1050623"}, {p2: "1050624-1574911"}, {p3: "1574912-2623487"}, {fr: "2623488-4194270"}]
  items:
    - {id: d0, lane: old, at: p1, text: 1 data 512M}
    - {id: s0, lane: old, at: p2, text: 2 swap 256M}
    - {id: l0, lane: old, at: p3, text: 3 logs 512M}
    - {id: f0, lane: old, at: fr, text: free}
    - {id: d1, lane: new, at: p1, text: 1 data 512M, hidden: true}
    - {id: s1, lane: new, at: p2, text: 2 swap 256M, hidden: true}
    - {id: l1, lane: new, at: p3, span: 2, text: "3 logs 1574912-4194270", hidden: true}
simulate:
  - caption: "Before: logs starts at sector 1574912 and is 1048576 sectors, 512 MiB. Free space follows it up to sector 4194270."
    mark: {l0: "1048576 sectors", f0: muted}
  - caption: "sfdisk -N 3 reads ', +': the start is left empty, so it stays; + asks for all the space after it. Partitions 1 and 2 are not touched."
    add: [d1, s1]
  - caption: "After: same start, 2619359 sectors, 1279 MiB, ending on the last usable sector. The file system inside still thinks it has 512 MiB until it is grown."
    add: [l1]
    mark: {l1: {text: "2619359 sectors", tone: ok}}
```

**Task 3.** Grow `logs` to the end of the disk, and look:

```bash on:srv1
echo ', +' | sfdisk -N 3 /dev/sdb
parted -s /dev/sdb unit MiB print
```

```text
root@srv1:~# echo ', +' | sfdisk -N 3 /dev/sdb
Checking that no-one is using this disk right now ... OK
...
Old situation:

Device       Start     End Sectors  Size Type
/dev/sdb1     2048 1050623 1048576  512M Linux filesystem
/dev/sdb2  1050624 1574911  524288  256M Linux swap
/dev/sdb3  1574912 2623487 1048576  512M Linux filesystem
...
New situation:
...
/dev/sdb3  1574912 4194270 2619359  1.2G Linux filesystem

The partition table has been altered.
root@srv1:~# parted -s /dev/sdb unit MiB print
...
Number  Start    End      Size     File system  Name  Flags
 1      1.00MiB  513MiB   512MiB                data
 2      513MiB   769MiB   256MiB                swap  swap
 3      769MiB   2048MiB  1279MiB               logs
```

Reading the output: `sfdisk` first checks that nothing is using the disk, then prints the table before (`Old situation`) and after (`New situation`) the change. Only the `sdb3` line changed: same `Start`, new `End` and `Sectors`. `parted` shows the same table in MiB. Its `File system` column is empty because no partition holds a file system yet; lab 2 makes them.

The check at the start is a safety net. If a partition on the disk is mounted, the kernel is using the old table, and a new one written underneath it could leave the two in disagreement. sfdisk finds out by asking the kernel to read the table again, a request it uses to make sure that nothing else is using the disk ([sfdisk(8), Debian 13](https://manpages.debian.org/trixie/fdisk/sfdisk.8.en.html)).

**Task 4.** Save the table of `/dev/sdb` to `/root/sdb.sfdisk`. The `>` sends `sfdisk -d`'s output into the file instead of the screen, and `head -7` shows its first seven lines:

```bash on:srv1
sfdisk -d /dev/sdb > /root/sdb.sfdisk
head -7 /root/sdb.sfdisk
```

```text
root@srv1:~# sfdisk -d /dev/sdb > /root/sdb.sfdisk
root@srv1:~# head -7 /root/sdb.sfdisk
label: gpt
label-id: 0AABC428-D56B-48A3-9E54-97E60689A6B8
device: /dev/sdb
unit: sectors
first-lba: 34
last-lba: 4194270
sector-size: 512
```

Line by line: the kind of table (`gpt`), the disk's own GUID (`label-id`), the device it was read from, the unit the numbers use, the first and last usable sectors, and the sector size. The partition lines follow, in the form you saw in Part 2.

### What happened

`logs` kept its start, sector 1574912, and grew to 2619359 sectors (4194270 − 1574912 + 1), ending on the last usable sector. It gained 1570783 sectors, about 767 MiB, so 512 MiB became 1279 MiB. The rest of the 768 MiB of free space is the small gap at the front of the disk, between the table and sector 2048.

The file holds the whole table, GUIDs included, so writing it back recreates the same partitions with the same identities.

```quiz
question: "sdb3 now ends on the last usable sector. An ext4 file system made on it before this would show what size in df?"
choices:
  - text: "512 MiB, until resize2fs grows it"
    correct: true
    why: "A file system knows only the size it was made with. The partition grew; the file system must be grown on its own, with resize2fs for ext4."
  - text: "1279 MiB, at once"
    why: "Nothing told the file system. sfdisk changes the table only."
  - text: "Nothing: growing a partition destroys its file system"
    why: "The start stayed at sector 1574912, so the file system is where it was; only the space after it grew."
```

```quiz
question: "Someone deletes the partitions of /dev/sdb. You run sfdisk /dev/sdb < /root/sdb.sfdisk. What do you get back?"
choices:
  - text: "The same partitions, at the same sectors, with the same GUIDs, so the data on them is reachable again"
    correct: true
    why: "The dump holds the label, every start and size, the type GUIDs and each partition's own GUID; sfdisk writes them as they were."
  - text: "The same partitions, with new GUIDs"
    why: "The dump includes each partition's uuid=, and sfdisk uses it."
  - text: "Empty partitions: the data was deleted with the table"
    why: "Deleting a partition changes only the table. The data stays in its sectors until something overwrites it."
```

## Summary

- A disk is a row of numbered sectors, and a partition is a run of them with a start and a length. The partition table is only a description, but without it the data can't be found.
- An MBR table holds four entries in sector 0 and reaches 2 TiB with 512-byte sectors. A GPT holds 128 entries with 64-bit numbers and keeps a second copy at the end of the disk.
- A device file is only a name for a pair of numbers. Two names with the same major and minor number are the same disk, so compare the numbers before you write.
- You made a GPT with three named partitions in one command. The first one starts at sector 2048, because the tool aligns partitions to 1 MiB.
- You made an MBR table for the camera's disk. The menu tool changes only its own copy in memory until you tell it to write.
- A partition can grow into free space that comes directly after it, without moving its start. The file system on it must then grow in a step of its own.
- A partition table saved as text can put back the same partitions with the same identifiers.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Sector | The fixed-size, numbered block that a disk reads and writes; 512 bytes here | A disk is a row of numbered sectors |
| Partition | A run of sectors, managed on its own | Partitions and the partition table |
| MBR | The older table: four entries in sector 0 | Two kinds of table |
| GPT | The newer table: 128 entries with GUIDs, and a copy at the end of the disk | Two kinds of table |
| Protective MBR | The entry in sector 0 of a GPT disk that makes old tools see it as in use | Two kinds of table |
| Extended partition | An MBR entry that holds a chain of logical partitions | Two kinds of table, Part 3 |
| Loop device | A kernel feature that makes a file look like a disk | What's real here |
| Major and minor number | The driver, and which of its devices: a device's real identity | Part 1 |
| Alignment | Starting partitions on a boundary, here 2048 sectors or 1 MiB | Part 2 |
| Type GUID | The 128-bit number in a GPT entry that says what the partition is for | Part 2 |
| Table dump | A partition table written out as text, which can be written back | Part 4 |

## Verify

```console
labctl check storage-disks-partitions
```

The **Checks** panel runs the same checks.

## Security lens

- A partition table is a few sectors. Overwrite them and every file on the disk is still there but unreachable. Keep a `sfdisk -d` copy of every server's tables with its configuration backups.
- Before writing, prove the disk: compare the size, the serial number (`lsblk -o NAME,SIZE,SERIAL` on a real server) and the mount points. `fdisk -l` on the wrong disk is harmless; `w` is not.
- A partition removed from the table still holds its data until something overwrites it. A disk that leaves the building needs its data wiped, not its table.

## Further consideration

1. A 4 TiB disk arrives with an MBR table on it. What can you do with the space past 2 TiB, and what would you do instead?
2. `sgdisk` aligned the first partition at sector 2048 and not 34. What would be lost by starting at 34 on a disk whose internal blocks are 4096 bytes?
3. `/root/sdb.sfdisk` holds the disk's GUID and each partition's GUID. What could go wrong if you wrote it onto a second, new disk in the same server?

## Reference

- [Unified Extensible Firmware Interface (UEFI) Specification 2.10, chapter 5](https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html): the legacy MBR layout (entries at byte 446, signature 0xAA55, 32-bit LBAs), the protective MBR of type 0xEE, the GPT header in LBA 1 with the signature `EFI PART`, the entry array and the backup at the end of the disk (Concepts, Part 2, Part 3)
- [fdisk(8)](https://man7.org/linux/man-pages/man8/fdisk.8.html): the menu, `o`, `n`, `t`, `w` and `q`, nothing written before `w`, and the `dos` label (Part 3)
- [sfdisk(8)](https://man7.org/linux/man-pages/man8/sfdisk.8.html): `-d` dumps, `-N` changes one partition, `, +` enlarges it as much as possible, and restoring from a dump (Part 4)
- [sgdisk(8)](https://manpages.debian.org/trixie/gdisk/sgdisk.8.en.html) and [gdisk(8)](https://manpages.debian.org/trixie/gdisk/gdisk.8.en.html): `-n`, `-t`, `-c`, `-p` and `-L`, alignment on 2048 sectors by default, and the recovery menu (Part 2)
- [lsblk(8)](https://man7.org/linux/man-pages/man8/lsblk.8.html): reads `/sys/block`; the MAJ:MIN, RM and RO columns (Part 1)
- [od(1)](https://man7.org/linux/man-pages/man1/od.1.html): `-A`, `-c`, `-t x1`, `-j` and `-N` (Parts 2 and 3)
- [parted(8)](https://manpages.debian.org/trixie/parted/parted.8.en.html): `-s`, `unit` and `print` (Part 4)
- [loop(4)](https://man7.org/linux/man-pages/man4/loop.4.html) and [losetup(8)](https://man7.org/linux/man-pages/man8/losetup.8.html): a file attached as a block device, with partitions (Concepts)
- [Discoverable Partitions Specification](https://uapi-group.org/specifications/specs/discoverable_partitions_specification/): the Linux type GUIDs, `0FC63DAF-8483-4772-8E79-3D69D8477DE4` for Linux data and `0657FD6D-A4AB-43C4-84E5-0933C84B4F4F` for swap (Part 2)
- [Unified Extensible Firmware Interface (UEFI) Specification 2.10, chapter 5](https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html), sections 5.1, 5.3.1 and 5.3.2: the advantages over the MBR, alignment to 1 MiB, the checksums, and the order in which the two copies are updated (Concepts, Part 2)
- [What's a GPT?](https://www.rodsbooks.com/gdisk/whatsgpt.html), Rod Smith, GPT fdisk documentation: why the MBR can't be extended, clashing type codes, the Linux type GUID, and cameras that don't recognize GPT (Introduction, Concepts, Parts 2 and 3)
- [Partitioning Advice](https://www.rodsbooks.com/gdisk/advice.html), Rod Smith, GPT fdisk documentation, "Partition Alignment Issues": sector 63, drives with 4096-byte blocks from December 2009, and 1 MiB in Windows Vista (Part 2)
- [Make the most of large drives with GPT and Linux](https://developer.ibm.com/tutorials/l-gpt/), Roderick Smith, IBM Developer, 2012: Intel's creation of the GPT (Introduction)
- [UEFI FAQ](https://uefi.org/faq), UEFI Forum: UEFI is based on Intel's Extensible Firmware Interface 1.10 (Introduction)
- [Windows and GPT FAQ](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/windows-and-gpt-faq), Microsoft Learn: why a GPT disk has a protective MBR (Concepts)
- [RFC 9562](https://www.rfc-editor.org/rfc/rfc9562.html#section-2), section 2: GUIDs need no central authority (Concepts)
- [fdisk(8)](https://manpages.debian.org/trixie/fdisk/fdisk.8.en.html) and [sfdisk(8)](https://manpages.debian.org/trixie/fdisk/sfdisk.8.en.html), Debian 13: cylinder, head and sector addresses, logical partitions, rereading the table, and the check that a disk is not in use (Concepts, Parts 3 and 4)
- [udev(7)](https://manpages.debian.org/trixie/udev/udev.7.en.html), Debian 13: kernel names follow the order of discovery; udev manages permissions and symlinks (Part 1); [Linux kernel source, drivers/base/Kconfig, DEVTMPFS](https://github.com/torvalds/linux/blob/master/drivers/base/Kconfig): the kernel driver core maintains device nodes in devtmpfs (Part 1)
- Measured on `srv1`: the sector size, the sector numbers, the bytes printed with `od`, and `parted`'s message when it writes (Concepts, all Parts)
