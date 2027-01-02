# From a disk to a file

## Introduction

**What it is and the problem it solves.** You save a spreadsheet today and open it again a year later. Between those two moments, it sat on a
disk that knows nothing about spreadsheets, names, or folders. A disk only stores numbered blocks of
bytes.

Linux turns those raw blocks into files through a stack of layers. Each layer solves one piece of
the problem:

1. **Partitions** divide one disk into separate regions.
2. **A file system** adds structure inside a region, tracking file names, owners, and free space.
3. **Mounting** attaches each file system onto one shared folder tree so programs can reach it.
4. **Swap** sets aside disk space to back up memory when a server gets busy.

This lesson walks through each layer from the bottom up. The labs in this module then let you build
each one on a running server.

**Where it came from: numbered blocks.** Unix took this view early on. Dennis Ritchie and Ken Thompson's paper on the system describes the space on
every disk as 512-byte blocks, addressed from 0 up to a limit that depends on the device
([Ritchie and Thompson, Implementation of the file system](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)).

**Inodes and directories.** Ritchie recalled that he, Thompson and R. H. Canaday
worked out the file system in 1969 at Bell Laboratories, on blackboards and scribbled notes, and that
most of the design was Thompson's. The first version, on a PDP-7 computer, already had a list of inodes
and directories that paired names with numbers
([Ritchie, The Evolution of the Unix Time-sharing System](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).

**File systems for Linux.** The first Linux file system was borrowed from another operating
system, Minix, and could hold only 64 MB. The extended file system arrived in April 1992, and a first test
version of ext2 followed in January 1993, built with room to grow ([Card, Ts'o and Tweedie](https://web.mit.edu/tytso/www/linux/ext2intro.html)).

**Where it's used today.** Every Linux server uses these layers. An extra disk attached to a virtual
machine or cloud server arrives as an empty block device, ready to be partitioned and formatted just as
you do in these labs. Debian's installer even offers the Logical Volume Manager (LVM), which pools disks
into volumes, for the root file system
([Debian installation guide, partitioning](https://www.debian.org/releases/trixie/amd64/ch06s03.en.html#di-partition)).

**Where this lesson fits.** This reading opens the module on disks, file systems and mounts, which
follows the processes and systemd module. It is the one lesson here that tells the storage stack's whole
story. The labs then build it layer by layer: the series `storage-disks` (partitions, file systems,
mounts and swap) and `storage-lvm` (volumes), the readings `storage-reading-raid` and
`storage-reading-encryption` with their labs in series `storage-protect`, the series `storage-network`
(shares over the network), then `storage-health` and `storage-troubleshooting`. The section *How this
module's labs fit together* near the end lists them again.

## Before you start

This is the first lesson about storage, so it assumes nothing about disks. It does assume three things
from the shell and user lessons:

- moving around the folder tree and typing commands in a terminal;
- a file's owner, group and permission bits;
- the idea of a kernel, the part of Linux that stands between programs and the hardware.

## A disk is numbered sectors

Think of a blank disk as a long row of identical, numbered lockers. To the kernel, each locker is a
**sector**, numbered starting from 0. On most disks a sector holds 512 bytes, and the lab disks use
that same size.

Asking a disk for a sector by its number is called **logical block addressing (LBA)**. The disk
itself has no idea which sectors belong to which file. It simply reads and writes whichever sector
numbers the kernel asks for. Everything above that line of numbers can then ignore what kind of disk
it is.

Early PC disks worked differently. Before LBA, an older drive wanted three numbers for each sector: which
cylinder, which head, and which sector on the track. Those describe the inside of the drive, so
software had to learn the shape of each disk before it could read it
([Large Disk HOWTO, section 3](https://tldp.org/HOWTO/Large-Disk-HOWTO-3.html)). One running number
hides all of that. The kernel needs to know only how many sectors there are.

Those numbers add up quickly. A 2 GiB disk has 4,194,304 sectors. Something above the disk has to
remember what lives in which sectors, and the layers below each handle part of that job.

<details class="deeper"><summary>Going deeper: why newer disks have 4 KiB sectors inside</summary>

Each sector on a hard disk carries extra data that you never see: marks to find it, and an error
correction code to repair misread bits. With 512-byte sectors, that overhead is paid eight times for
every 4 KiB. As disk makers packed bits more tightly, the small sector became the obstacle. An
industry paper raised the problem in 1998, and in 2000 a trade body set up a committee to agree on
longer sectors. The result was a 4,096-byte sector, called Advanced Format
([Wikipedia, Advanced Format](https://en.wikipedia.org/wiki/Advanced_Format)).

Too much software assumed 512 bytes to change overnight. So many drives store 4 KiB sectors but still
answer in 512-byte ones. That is why a disk can report two sizes, a logical and a physical one. The cost
shows up on small writes: to change 512 bytes, the drive must read the whole 4 KiB sector, alter it,
and write it back.

</details>

To check a disk's total size and sector size on Linux, you run `fdisk -l`:

- `fdisk` is a disk partitioning tool.
- `-l` (`--list`) tells it to print each disk's size, sector size, and partition table without
  changing anything.

You run `fdisk -l` in `storage-disks-partitions`.

## Partitions: splitting a disk

Putting everything in one big pile on a disk creates trouble. If log files fill the disk, your
application data runs out of space too. You also could not erase and rebuild one area without wiping
everything else.

A **partition** solves this by claiming a fixed run of sectors—a starting sector and a length—for
one purpose. That purpose might be a file system, swap space, or a pool for a volume manager (the section on volumes and network shares explains this).
Keeping uses in separate partitions isolates them from each other.

A small index at the front of the disk, called the **partition table**, lists where each partition
starts and ends. Two table formats are in common use.

The older format is the **Master Boot Record (MBR)**. It fits inside sector 0, the very first 512
bytes of the disk. Because it is so small, it only holds four entries. It also uses 32-bit sector
numbers, which caps disk size at 2 TiB with 512-byte sectors. To get more than four partitions, one
entry can be marked as an "extended" partition that holds extra logical partitions inside it.

The modern format is the **GUID Partition Table (GPT)**, where **Globally Unique Identifier (GUID)**
means a 128-bit ID unique to each disk and partition. GPT comes from the **Unified Extensible
Firmware Interface (UEFI)** specification. It uses 64-bit sector numbers, keeps a backup copy at the
end of the disk, and allows up to 128 partitions by default.

Set side by side, GPT reads like a list of repairs to MBR. The specification gives its advantages
in just those terms: 64-bit sector numbers instead of 32, many partitions instead of four, a second
copy of the table, and checksums that show whether the table has been damaged
([UEFI 2.10 §5.1](https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html#gpt-and-mbr-disk-layout-comparison)). An MBR has one copy in one sector, so a
single stray write there can lose track of every partition on the disk.

GPT also had to live alongside tools written before it existed. The specification says the protective
MBR is there for compatibility with tools that don't understand GPT. The lesson's reading is that such a
tool could take the disk for empty and free to use. So GPT keeps a small MBR in sector 0 with one entry that claims the whole disk.
An old tool sees a full disk of an unknown type instead of a blank one. This is the **protective MBR**
in the next figure
([UEFI 2.10 §5.2.3](https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html#protective-mbr)).

| | MBR | GPT |
|---|---|---|
| Where | the first 512 bytes, sector 0 | sector 1 onwards, with a copy at the end |
| Entries | 4 (one can be "extended" and hold more) | 128 |
| Largest disk with 512-byte sectors | 2 TiB (32-bit sector numbers) | far beyond any disk made (64-bit) |
| A partition's type | one byte, such as `83` Linux | a GUID |
| Names | none | a name per partition |

New servers use GPT. You still meet MBR on older servers and on memory cards. Lab
`storage-disks-partitions` creates one of each and inspects their bytes.

```show
title: "Two disks, two partition tables"
text: "Step along the two disks of the partitions lab after its tasks: a GPT on sdb, an MBR on sdc. Each partition is a run of sectors, from a start to an end."
simplifies: "Not to scale: each column is one region, and the cells give its real sector numbers. The small gaps before sector 2048 are left out."
scene:
  type: lanes
  from: "throwaway run of storage-disks-partitions (sgdisk -p, fdisk -l) on pyite/linux"
  lanes: [{sdb: "sdb: GPT, 2 GiB"}, {sdc: "sdc: MBR, 1 GiB"}]
  slots: [{tbl: table}, {p1: partition 1}, {p2: partition 2}, {p3: partition 3 / free}, {end: end of disk}]
  items:
    - {id: gpt, lane: sdb, at: tbl, text: "sectors 0-33"}
    - {id: b1, lane: sdb, at: p1, text: "data 2048-1050623"}
    - {id: b2, lane: sdb, at: p2, text: "swap 1050624-1574911"}
    - {id: b3, lane: sdb, at: p3, text: "logs 1574912-4194270"}
    - {id: bk, lane: sdb, at: end, text: "backup 4194271-4194303"}
    - {id: mbr, lane: sdc, at: tbl, text: "sector 0"}
    - {id: c1, lane: sdc, at: p1, text: "FAT32 2048-526335"}
    - {id: c2, lane: sdc, at: p2, text: "Linux 526336-1574911"}
    - {id: cf, lane: sdc, at: p3, text: "free 1574912-2097151"}
simulate:
  - caption: "Each disk starts with its table. The GPT on sdb takes sectors 0 to 33: a guard entry for old tools (protective MBR), the header and 128 entries. The MBR on sdc fits in sector 0 alone."
    pins: {now: tbl}
    mark: {gpt: {text: 128 entries, tone: info}, mbr: {text: 4 entries, tone: info}}
  - caption: "Partitions start at sector 2048, a 1 MiB boundary, on both disks. Each GPT entry has a name and a type code (type GUID); each MBR entry a one-byte type code, c and 83 here."
    pins: {now: p1}
    mark: {b1: "Linux (8300)", c1: "FAT32 (type c)"}
  - caption: "The next partition starts on the sector after the last one ends: 1050624 on sdb, 526336 on sdc."
    pins: {now: p2}
    mark: {b2: "swap (8200)", c2: "Linux (type 83)"}
  - caption: "logs on sdb runs to the last usable sector, 4194270. On sdc the rest of the 2097152 sectors is not in any partition yet."
    pins: {now: p3}
    mark: {b3: "Linux (8300)", cf: muted}
  - caption: "Only the GPT keeps a copy: the entries and header again, in the disk's last 33 sectors. The MBR has no backup."
    pins: {now: end}
    mark: {bk: {text: copy, tone: ok}}
```

<details class="deeper"><summary>Going deeper: why partitions start at sector 2048</summary>

The table itself needs only the first 34 sectors, so why leave a gap up to 2048? The reason is the
4 KiB sector. If a partition started at, say, sector 63, every 4 KiB block of its file system would
straddle two physical sectors, and each write would touch both.

The specification says a partition should start on a boundary of the disk's physical blocks, or of a
larger unit that the device prefers. It then offers a shortcut: rather than work out the right unit for
each disk, software may simply start partitions at multiples of 2,048 sectors, which is 1 MiB
([UEFI 2.10 §5.3.1](https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html#gpt-overview)). The price is about a megabyte per disk.

</details>

## File systems: names, owners and space

Even after you slice a disk into partitions, a partition is still just raw sectors. A **file
system** is the index written into those sectors to turn them into files and folders.

Think of it like adding a table of contents and page numbers to a blank notebook. The file system
tracks which blocks belong to which file, what each file is called, who owns it, and which blocks
are still free.

To build an empty file system inside a partition, you run `mkfs` ("make file system", usually for a
specific type such as `mkfs.ext4` or `mkfs.xfs`). It writes the empty file system structure onto the
partition, replacing whatever was there before. You run `mkfs` in `storage-disks-filesystems`.

### Inodes and directories

Most Linux file systems split a file's identity into two parts: its **inode** and its **directory
entry**.

An **inode** is like a library index card. It stores the file's owner, group, permission bits, size,
timestamps, and the list of data blocks holding the file's contents. Notably, the inode does *not*
store the file's name.

Names live in **directories**. A directory is simply a list pairing each file name with an inode
number.

The "i" is for index: the number says where to look in the file system's list of inodes. The split is
one of the oldest parts of Unix, from 1969 (see the Introduction).

Because names and inodes are separate, two things follow naturally. First, one file can have two
names: two directory entries simply point to the same inode. Second, deleting a name does not free
the file's space while another name—or a running program—still holds that inode open.

<details class="deeper"><summary>Going deeper: what the designers liked about inodes, and what it cost</summary>

Dennis Ritchie and Ken Thompson, who wrote Unix, called the list of inodes an unusual feature, and gave two reasons it had
worked well. First, every file has one short, unambiguous number that leads straight to its protection,
its location and the rest. Second, checking a file system for damage is simple and quick: a program can
walk the list from end to end, without following the directory tree
([Ritchie and Thompson, Implementation of the file system](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)). The next section shows what
happened to that quick check as disks grew.

They were open about the awkward side too. If a file has several equal names, whose file is it? One
user can create it, a second can link to it, and the first can then delete their name. The first user is
still the owner, and may still be charged for space that only the second one uses.

</details>

```show
title: "Opening /srv/data/report.txt"
text: "Step through how the kernel turns a path into data blocks: directories give inode numbers, inodes give blocks."
simplifies: "Directory lookups are cached, and ext4 stores small directories and block lists in more compact forms. The order of the steps is the same."
stage:
  nodes:
    app: {at: [60, 130], icon: "⌨", label: "cat report.txt"}
    dir: {at: [250, 40], icon: "📁", label: "directory /srv/data"}
    inode: {at: [250, 220], icon: "🪪", label: "inode 12"}
    blocks: {at: [470, 130], icon: "🧱", label: "data blocks"}
  links:
    - app-dir
    - dir-inode
    - inode-blocks
tables:
  "what the kernel knows":
    columns: [step, answer]
    rows: []
simulate:
  - caption: "The kernel reads the directory /srv/data, a list of names and inode numbers, and finds report.txt."
    send: [{from: app, to: dir, label: "report.txt?", color: "#1c7ed6"}]
    tables: {"what the kernel knows": {set: [[name, "report.txt is inode 12"]]}}
  - caption: "Inode 12 holds the owner, the mode, the size and the times. The kernel checks the permission bits here."
    send: [{from: dir, to: inode, label: "inode 12", color: "#1c7ed6"}]
    tables: {"what the kernel knows": {set: [[name, "report.txt is inode 12"], [inode, "alice, rw-r-----, 4 KiB"]]}}
  - caption: "The inode also says where the data is. The kernel reads those blocks, and cat prints the file."
    send: [{from: inode, to: blocks, label: "blocks 3400-3400", color: "#2b8a3e"}]
    tables: {"what the kernel knows": {set: [[name, "report.txt is inode 12"], [inode, "alice, rw-r-----, 4 KiB"], [data, "block 3400"]]}}
```

Two everyday commands let you inspect both halves directly:

- `ls -i` lists the files in a directory along with each file's inode number (`-i` prints the inode
  number in the first column).
- `stat` (given a file path) prints everything stored inside that file's inode: its inode number,
  owner, group, permission bits, size, link count, and timestamps.

Different file systems handle inodes differently. Debian's usual file system, ext4, creates a fixed
number of inodes up front: one for every 16 KiB of space on a large file system, and one for every
4 KiB on a small one under 512 MiB (mke2fs(8), `-T`; the lab disks are small). If a disk fills with millions
of tiny files, it can run out of inodes while plenty of data blocks are still free. Once inodes run
out, no new file can be created.

XFS takes a different approach and allocates new inodes as they are needed.

Why would anyone fix the number in advance? With a fixed table, finding inode 5000 is simple
arithmetic. The price is that somebody has to guess, and on ext4 the ratio can't be changed after the
file system is created ([mke2fs(8)](https://manpages.debian.org/trixie/e2fsprogs/mke2fs.8.en.html)).

The engineers who designed XFS at Silicon Graphics named that guess as a problem to solve. Too many
inodes waste space, too few mean rebuilding the file system, and the real number of files is rarely
known on the first day. Making inodes on demand removes the guess. In exchange, XFS must keep an index
of where its inodes are, which they admitted makes the code more complex
([Sweeney and others, 1996](https://www.usenix.org/legacy/publications/library/proceedings/sd96/full_papers/sweeney.txt)).

To check both block space and inode usage on mounted file systems, you use `df` ("disk free"):

- `df -h` reports free and used data-block space (`-h` prints human-readable units such as MiB and
  GiB instead of raw block counts).
- `df -i` reports free and used inodes instead of blocks (`-i` switches to inode counts), showing
  when a file system is out of inodes even though `df -h` still shows free space.

Lab `storage-health` fills a file system both ways and inspects it with `df -h` and `df -i`.

### The journal

Saving a file updates several places on disk at once: the data blocks, the inode, the directory, and
the map of free blocks. If power fails halfway through, those records can disagree. A directory
entry might point to an unwritten inode, or the same block might be marked both free and in use.

Without protection, the only way to recover is to scan the entire file system with `fsck` ("file
system check", which runs `e2fsck` for ext4) before mounting it again. `fsck` reads every directory,
inode, and block map to find and repair mismatches. On a large disk, a full scan takes a long time.
You run `e2fsck` to check and repair a damaged file system in `storage-health`.

A **journal** solves this problem. Think of it like writing a short checklist on a notepad before
editing a ledger. Before changing the file system's own records, the kernel writes the planned
changes into a reserved area—the journal—and marks the entry complete.

After a crash, the kernel only reads the journal. It replays completed entries and drops any
half-written ones, bringing the file system back into agreement in seconds.

That long scan is why Linux has a journal at all. In the late 1990s, Linux servers ran ext2, the
second extended file system, which had no journal. After a crash or a power cut, every ext2 disk
had to be scanned before the server could use it. In his 1998 paper on the problem, Stephen
Tweedie wrote that this could leave a system offline for an hour or more. Worse, it grew with the
hardware: disks were getting faster only slowly but much bigger quickly, and every doubling of a
disk's capacity doubled its recovery time.

His decision was to **record each change in a journal before making it, so recovery depends on how
much was in flight, not on how big the disk is**. A change such as moving a file from one folder to
another must, after a crash, be either fully done or fully undone, never both names at once. His
journal became part of ext3, and ext4, Debian's default today, kept it.

<details class="deeper"><summary>Going deeper: ext3 began as ext2 with a journal</summary>

**From ext2 to ext3.** ext3 was at first "a copy of ext2" with a hidden journal added, which an administrator
could switch on with `tune2fs -j`. Its README promised that you basically don't have to run `fsck`
after a crash ([Tweedie, ext3 README](https://cdn.kernel.org/pub/linux/kernel/people/sct/ext3/README)).

</details>

```show
title: "A crash before and after the journal"
text: "Step through one crash on ext2, then the same crash with a journal."
simplifies: "One crash and one change; the order of writes inside a transaction, and the journal's data modes, are left out. The hour is Tweedie's own figure for large disks in 1998."
stage:
  nodes:
    server: {at: [40, 130], kind: host, label: the server}
    ext2: {at: [300, 30], kind: server, label: "ext2 disk, no journal"}
    ext3: {at: [300, 230], kind: server, label: ext3 disk with a journal}
  links: [server-ext2, server-ext3]
simulate:
  - caption: "Power fails halfway through moving a file between two folders. On ext2 the records may now disagree: the file could be in both folders, or in neither."
    send: [{from: server, to: ext2, label: move a file, color: "#c92a2a", drop: power cut}]
    ports: {ext2:server: {text: records disagree, tone: bad}}
  - caption: "At the next boot, fsck must read every directory, inode and block map on the disk. On a large disk in 1998, that could take an hour or more (Tweedie, LinuxExpo 1998)."
    send: [{from: server, to: ext2, label: "fsck: the whole disk"}]
    ports: {server:ext2: {text: an hour or more, tone: warn}}
  - caption: "And it grows with the disk: double the capacity, double the scan. The server is in use again only at the end."
    ports: {ext2:server: {text: "2x disk, 2x scan", tone: warn}}
  - caption: "With a journal, the move was written there first. The same power cut leaves a complete or a half-written journal entry."
    send: [{from: server, to: ext3, label: "move: journal first", color: "#c92a2a", drop: power cut}]
    ports: {ext3:server: {text: journal entry, tone: info}}
  - caption: "At the next boot only the journal is read: a complete entry is replayed, a half-written one is dropped. The file is in exactly one folder."
    send: [{from: server, to: ext3, label: read the journal, color: "#2b8a3e"}]
    ports: {ext3:server: {text: replayed, tone: ok}}
  - caption: "In the end recovery depends on what was in flight, not on the size of the disk, and no full fsck is needed (ext3 README, 2001). ext4 keeps this journal today."
    ports: {server:ext3: {text: in use at once, tone: ok}}
```

Both ext4 and XFS keep a journal. By default, ext4 journals its structural records and makes sure a
file's data blocks are written before the records that point to them.

XFS came to the same answer from the other side. Its designers wrote in 1996 that checking an 8 GB file
system already took a few minutes, too slow for the availability people expected, and would only get
worse with size. So they borrowed the recovery methods of databases, which log a change before making it
([Sweeney and others, 1996](https://www.usenix.org/legacy/publications/library/proceedings/sd96/full_papers/sweeney.txt)).

Keep one limit in mind: a journal protects the file system's structure, not your unsaved work.
Anything a program had not yet written to disk is still lost.

### Which file system

Linux supports many file systems because different jobs call for different trade-offs. Three common
ones are ext4, XFS, and **File Allocation Table (FAT)**:

| | ext4 | XFS | FAT |
|---|---|---|---|
| Typical use | Debian's default, general use | large files and file systems | memory cards, anything shared with cameras or other systems |
| Grow while mounted | yes | yes | no |
| Shrink | only unmounted | only in limited cases | no |
| Owners and permissions | yes | yes | no |

Lab `storage-disks-filesystems` builds all three.

The table makes more sense once you know what each one was made for. FAT is the oldest, from the late
1970s, and was made for floppy disks
([Wikipedia, File Allocation Table](https://en.wikipedia.org/wiki/File_Allocation_Table)). It still has no
place to record an owner. That does no harm on a camera's memory card, but it makes FAT a poor home for data
that several users share.

<details class="deeper"><summary>Going deeper: who wrote FAT, and for what</summary>

**FAT.** Marc McDonald designed and wrote it in the late 1970s, for a Microsoft BASIC (Beginner's All-purpose
Symbolic Instruction Code) that kept its files on floppy disks
([Wikipedia, File Allocation Table](https://en.wikipedia.org/wiki/File_Allocation_Table)).

</details>

The ext family was made for Linux and grew up with it. XFS was designed for Silicon
Graphics' own Unix, called IRIX, with very large files and file systems in mind.

### Labels and UUIDs

The kernel names disks in the order it finds them at boot, such as `sda`, `sdb`, and `sdc`. If you
plug in a new disk, those names can shift. A boot rule pointing at `sdb1` might suddenly point at
the wrong disk.

To avoid that, `mkfs` writes a **universally unique identifier (UUID)** into every file system when
it creates it. You can also give the file system a human-readable **label**. Both are stored inside
the file system itself, so they follow the disk no matter which slot or cable it uses.

The manual for the boot mount table, `/etc/fstab`, puts it bluntly: a device name is often "a coincidence of hardware
detection order" ([fstab(5)](https://manpages.debian.org/trixie/mount/fstab.5.en.html)). A UUID has one
weakness to remember. It is only data on the disk, so a block-by-block copy of a disk carries the same
UUID as the original. Attach both to one server, and the name no longer picks out one file system.

That is why this table, which the next section covers, identifies file systems by UUID
rather than by kernel device name.

```quiz
question: "You rename a large file inside one file system. Why is it instant, whatever the file's size?"
choices:
  - text: "Only the directory entry changes; the inode and the data blocks stay where they are"
    correct: true
    why: "A name is just a pair of name and inode number in a directory, so renaming rewrites one small entry."
  - text: "The file system copies the data very fast"
    why: "No data is copied: the blocks belong to the inode, which a rename doesn't touch."
  - text: "Linux delays the copy until later"
    why: "There is no copy at all inside one file system."
```

## Mounting: one tree

Some operating systems give each disk its own drive letter. Linux does not. It puts every file into
one single tree that starts at `/`, the root directory.

To reach files on another partition, you **mount** its file system onto an existing directory called
a **mount point**. That directory becomes the doorway into the new file system. If the directory
already held files, they are hidden until the file system is unmounted again.

The single tree has a benefit and a cost. A program opens a path and never asks which disk it is on, so you can
move a busy folder to a bigger disk without changing the programs that use it. The cost is that the path
hides the answer. When a disk fills up, you need a tool to tell you which file system a folder is really
on.

Every file system joins the tree in the exact same way—whether it lives on a local disk, in memory,
or on another server across the network.

Something has to make such different things look alike. In the kernel that is the **Virtual File System
(VFS)**, a layer between programs and file systems. A program asks to open or read a file; the VFS works
out which file system holds it and passes the request to that file system's own code. Each file system
only has to supply the same small set of operations. The kernel's documentation gives the purpose in one
line: it lets different file systems coexist
([Linux kernel, Overview of the VFS](https://docs.kernel.org/filesystems/vfs.html)).

<details class="deeper"><summary>Going deeper: where mounting and the VFS came from</summary>

**Mounting.** It dates from the 1970s, and Ritchie and Thompson described it much the same way as this lesson does. Their first
machine had one fixed disk, so there was nothing to mount
([Ritchie, The Evolution of the Unix Time-sharing System](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).
Later machines had disk packs that could be lifted out and swapped, and the mount call hung the tree on a pack
onto the main tree. Afterwards, they wrote, there was "virtually no distinction" between files on the removable
disk and the rest ([Ritchie and Thompson, Removable file systems](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)).

**The VFS.** Linux needed one early on. People had outgrown the borrowed Minix file system and wanted to write
others, so the layer was added to make that easier. Chris Provenzano wrote the first version, and Linus
Torvalds rewrote it before it went into the kernel ([Card, Ts'o and Tweedie](https://web.mit.edu/tytso/www/linux/ext2intro.html)).

</details>

<details class="deeper"><summary>Going deeper: why a second name can't cross file systems</summary>

You read earlier that one file can have two names. There is one limit: both names must be in the same
file system. An inode number means something only inside its own file system, so a directory on one disk
has no way to point at an inode on another.

The original paper gives a practical reason as well. If a name on the main disk could point into a
removable one, the system would need "elaborate bookkeeping" to clean up such names whenever that disk
was taken away ([Ritchie and Thompson, Removable file systems](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html)). They called it the only exception
to treating files on all devices alike.

</details>

To attach a file system by hand and check the resulting tree, you use `mount`, `umount`, and
`findmnt`:

```console
mount /dev/sdb1 /srv/data
```

- `mount` attaches a file system to the directory tree.
- `/dev/sdb1` is the block device (a device read and written in blocks) holding the file system (here, partition 1 on the second disk,
  `sdb`).
- `/srv/data` is the existing directory that becomes the mount point.
- `umount /srv/data` detaches the file system again (note the spelling: `umount`, with no `n`).
- `findmnt` prints the full tree of currently mounted file systems so you can see what is attached
  where.

You run `mount`, `umount`, and `findmnt` in `storage-disks-mounts`.

```show
title: "Mounting joins a file system into the tree"
text: "Step through mounting the data partition: an empty directory becomes the door to another file system."
simplifies: "Only the folders on the way to /srv/data are drawn. The root file system is itself mounted at boot."
scene:
  type: tree
  from: "throwaway run of storage-disks-mounts (findmnt, ls) on pyite/linux"
  nodes:
    - {id: root, label: "/"}
    - {id: srv, parent: root, label: srv/}
    - {id: data, parent: srv, label: data/}
    - {id: lf, parent: data, label: lost+found/, hidden: true}
start: {mark: {data: {text: empty, tone: muted}}}
simulate:
  - caption: "/srv/data is an ordinary, empty directory on the root file system: ls prints nothing, and findmnt /srv/data finds no mount there."
  - caption: "mount /dev/sdb1 /srv/data: findmnt now shows /dev/sdb1, ext4, on /srv/data. Every path below it is looked up in sdb1's file system, which holds lost+found."
    add: [lf]
    mark: {data: {text: "/dev/sdb1 ext4", tone: info}, lf: {text: on sdb1, tone: info}}
  - caption: "umount /srv/data detaches it: ls shows the empty directory again. Nothing was copied or deleted on either file system."
    del: [lf]
    mark: {data: {text: empty, tone: muted}}
```

Manual mounts disappear when a server reboots. To mount file systems automatically at boot, Linux
uses **`/etc/fstab`**. Each line describes one file system using six fields:

- **What to mount:** a `UUID=...`, a `LABEL=...`, or a network server's share.
- **Where to mount it:** the mount point directory.
- **Type:** the file system type, such as ext4 or XFS.
- **Options:** settings such as read-only or default permissions.
- **Dump flag:** an older backup flag, usually `0`.
- **Check order:** the order in which `fsck` checks file systems for errors at boot.

The last two fields look odd because they are old: an ancestor of this format appeared in 4.0BSD, an
early Berkeley version of Unix. The dump flag is for the backup program of that name, and does nothing if
you don't use it. The check order still does a job. The root file system should be 1 and
the others 2; file systems on one drive are then checked one after another, while separate drives are
checked at the same time
([fstab(5)](https://manpages.debian.org/trixie/mount/fstab.5.en.html)).

At boot, systemd (the system manager) reads `/etc/fstab` and turns each line into a **mount unit**.
Because mounts become units, systemd can start, order, and track them just like any other service.
Lab `storage-disks-mounts` writes `/etc/fstab` entries, and lab `storage-network-nfs` writes a mount
unit by hand.

Be careful with `/etc/fstab`: a line that cannot be mounted can halt the boot process, unless its
options mark it as not needed for boot (`nofail`, systemd.mount(5)).

```quiz
question: "You mount a new file system on /srv/data, which already held some files. Where did those files go?"
choices:
  - text: "Nowhere: they are hidden under the mount until you unmount it"
    correct: true
    why: "The mount point becomes a doorway into the new file system; the old contents stay on the old one, out of sight."
  - text: "They were deleted by the mount"
    why: "Mounting never deletes anything; unmount and they reappear."
  - text: "They were copied into the new file system"
    why: "Mounting copies nothing; it only changes what the path leads to."
```

## Swap: a disk that lends itself to memory

Memory is fast, but a server only has so much of it. When running programs ask for more memory than
the machine physically has, the kernel needs room to breathe.

**Swap** is a partition or a file on disk set aside as overflow for memory. The kernel moves idle
chunks of memory—called pages—out to swap, freeing real memory for active work. When a program needs
those pages again, the kernel reads them back from disk.

Not all memory needs swap. If a page holds part of a file that is already on disk, the kernel can drop
it and read the file again later. But a program's own working data, such as a half-finished calculation,
exists nowhere else. The kernel calls this **anonymous memory**. Without swap, it has to stay in memory
even if nobody touches it for a week. Swap gives it somewhere to go
([Linux kernel, Memory management concepts](https://docs.kernel.org/admin-guide/mm/concepts.html)).

Swap keeps a busy server running instead of killing programs when memory fills up. The trade-off is
speed, because a disk is far slower than memory.

Swap also only postpones the end. If programs keep asking and the kernel can't free enough memory, it
ends a program to save the rest of the system. Swap that keeps growing is a warning, not a cure.

<details class="deeper"><summary>Going deeper: swapping on the first Unix</summary>

**Swapping.** On the first Unix, swapping was a bigger event. Only one program was in memory at a time, and changing from one
to another meant swapping whole programs to and from the disk
([Ritchie, The Evolution of the Unix Time-sharing System](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html)).

</details>

<details class="deeper"><summary>Going deeper: how the kernel chooses between dropping files and swapping</summary>

When memory runs short, the kernel can take pages from cached files or from programs. A setting called
swappiness tells it how costly the two are compared with each other, from 0 to 200. At 100 it treats them
as equal. The default is 60, which says that swapping costs more
([Linux kernel, vm sysctl: swappiness](https://docs.kernel.org/admin-guide/sysctl/vm.html#swappiness)).

The same page explains why: under memory pressure, reading files back tends to be more orderly than the
scattered reads and writes of swap. It also says the best value depends on the workload and has to be
found by experiment.

</details>

Two commands show how much swap a server has and how much is in use:

- `free -m` prints a summary of physical memory and swap (total, used, and free); `-m` displays the
  numbers in mebibytes (MiB) so they are easy to read.
- `swapon --show` lists every active swap partition or swap file, along with its type, size, used
  amount, and priority (`--show` displays this table without enabling new swap).

You run both commands in `storage-disks-swap`, where you add a swap partition and a swap file.

## Volumes and network shares

Real servers often need more flexibility than a fixed partition on a local disk. Two more layers in
this module add that flexibility:

- **Logical Volume Manager (LVM)** sits between your disks and your file systems. Fixed partitions
  are hard to resize or spread across disks. LVM turns each disk or partition into a **physical
  volume**, pools them into a single **volume group**, then carves out **logical volumes** from that
  pool. A logical volume can grow into any free space, span multiple disks, and be copied in an
  instant as a **snapshot**. To the file system sitting on top, a logical volume looks no different
  from a plain partition. You build this in series `storage-lvm`.
- **Network File System (NFS)** lets one server share a folder over the network so other servers can
  mount it into their own trees. To everyday tools like `ls` (which lists directory contents) or any
  program reading or writing files, an NFS mount looks just like a local folder. Behind the scenes,
  the kernel turns each read and write into a network request. You build this in series
  `storage-network`.

```mermaid
flowchart BT
  D1[disk sdb] --> P1[partition sdb1]
  D2[disk sdc] --> PV[LVM physical volume]
  P1 --> FS1[ext4 file system]
  PV --> VG[volume group] --> LV[logical volume] --> FS2[XFS file system]
  FS1 --> T["/ the one tree"]
  FS2 --> T
  NFS[nas1:/projects over NFS] --> T
```

## How this module's labs fit together

| Lab | You build |
|---|---|
| `storage-disks` (4 labs) | partition tables, file systems, mounts by UUID and label, swap |
| `storage-lvm` (3 labs) | volume groups and volumes, growing them while mounted, snapshots |
| `storage-network` (2 labs) | an NFS server and clients, mount units, automount with autofs |
| `storage-health` | reading free space and inodes, finding what uses them, checking and repairing |
| `storage-troubleshooting` | three servers with storage trouble to find and fix |

The lab disks are ordinary image files inside the lab's virtual machine. Linux attaches them as
**loop devices**—files that the kernel treats like real block disks—and names them like a real
server's second and third disks (`/dev/sdb`, `/dev/sdc`). Each workbook points out where that
differs from physical hardware.

## Summary

- A disk is a row of numbered sectors. It doesn't know which sectors belong to which file.
- A partition is a run of sectors kept for one purpose, and the partition table at the front of the disk lists the partitions.
- GPT is the modern table. It allows 128 partitions by default, uses 64-bit sector numbers and keeps a second copy at the end of the disk; an MBR table has four entries, a 2 TiB limit and no copy.
- A file system turns a partition into files and folders. The inode holds everything about a file except its name; the name is an entry in a directory.
- ext4 makes a fixed number of inodes, so it can run out of them while space is left. XFS makes inodes as they are needed.
- A journal records a change before it is made. After a crash the kernel reads only the journal, but anything a program had not yet written to disk is lost.
- Mounting attaches a file system to a directory in the one tree. The boot mount table names file systems by UUID, because kernel device names can shift.
- Swap gives memory that exists nowhere else a place on disk. It postpones running out of memory, and it is slow.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Sector | A numbered block of a disk, usually 512 bytes | A disk is numbered sectors |
| Logical block addressing (LBA) | Asking a disk for a sector by its number | A disk is numbered sectors |
| Partition | A run of sectors, with a start and a length, kept for one purpose | Partitions: splitting a disk |
| Partition table | The list of partitions at the front of the disk, in MBR or GPT format | Partitions: splitting a disk |
| Protective MBR | One entry in sector 0 that makes old tools see a GPT disk as taken | Partitions: splitting a disk |
| File system | The structure on a partition that keeps files, names, owners and free space | File systems: names, owners and space |
| Inode | The record of a file's owner, permissions, size, times and data blocks, without its name | Inodes and directories |
| Journal | A reserved area where changes are written before they are made | The journal |
| UUID | The identifier written into a file system when it is made | Labels and UUIDs |
| Mount point | The directory where a file system is attached to the tree | Mounting: one tree |
| Virtual File System (VFS) | The kernel layer that passes a program's request to the right file system | Mounting: one tree |
| Swap | Disk space that holds memory pages moved out of memory | Swap: a disk that lends itself to memory |

## Check your understanding

1. A disk has an MBR table. Can you add a fifth partition?

   <details class="deeper"><summary>Answer</summary>

   Not as a fifth primary entry, because an MBR table only has four slots. One of those four can be
   an extended partition that holds extra logical partitions inside it. A GPT table avoids this
   limit, allowing 128 partitions by default.

   </details>

2. A disk check reports 40% free space on an ext4 file system, yet creating a new file fails with
   "No space left on device". What is the likely cause?

   <details class="deeper"><summary>Answer</summary>

   The file system has run out of inodes. You would check inode usage (for example with `df -i`),
   because ext4 creates a fixed number of inodes when it is built, so a huge number of tiny files
   can use them all up while plenty of data blocks are still free.

   </details>

3. After a power cut, a journaling file system mounts in seconds. Is the document you were typing
   safe?

   <details class="deeper"><summary>Answer</summary>

   Not necessarily. The journal keeps the file system's internal records consistent, but anything the
   program had not yet written to disk is still lost.

   </details>

4. Why does `/etc/fstab` name file systems by UUID instead of `/dev/sdb1`?

   <details class="deeper"><summary>Answer</summary>

   Kernel device names follow the order disks are discovered at boot and can shift when a disk is
   added. A UUID is stored inside the file system itself, so it stays with the disk.

   </details>

## Where you'll see this

Every Linux server uses these layers. An extra disk attached to a virtual machine or cloud server
arrives as an empty block device, ready to be partitioned and formatted just as you do in these
labs. Shared folders on file servers are mounted over NFS. Debian's installer even offers LVM out of
the box for the root file system.

## Reference

- [Unified Extensible Firmware Interface (UEFI) Specification 2.10, chapter 5](https://uefi.org/specs/UEFI/2.10/05_GUID_Partition_Table_Format.html): the MBR and GPT layouts, their entry sizes and sector numbers (Partitions)
- D. M. Ritchie and K. Thompson, ["The UNIX Time-Sharing System"](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/cacm.html), Bell System Technical Journal 57 no. 6, 1978 (revised from Communications of the ACM, 1974): 512-byte blocks numbered from 0, i-numbers, the i-list and its strengths, mount, no links across file systems (Introduction, Inodes, Mounting)
- Dennis M. Ritchie, ["The Evolution of the Unix Time-sharing System"](https://www.nokia.com/bell-labs/about/dennis-m-ritchie/hist.html), 1979: the file system designed with Thompson and Canaday, the PDP-7 i-list, one fixed disk, swapping whole programs (Introduction, Mounting, Swap)
- Andries Brouwer, [Large Disk HOWTO, section 3](https://tldp.org/HOWTO/Large-Disk-HOWTO-3.html), The Linux Documentation Project, 2004: cylinder, head and sector addressing before LBA (A disk is numbered sectors)
- [Advanced Format](https://en.wikipedia.org/wiki/Advanced_Format), Wikipedia: why sectors grew to 4 KiB, and 512-byte emulation (A disk is numbered sectors)
- [inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html): what an inode holds; [link(2)](https://man7.org/linux/man-pages/man2/link.2.html) and [unlink(2)](https://man7.org/linux/man-pages/man2/unlink.2.html): names, links, and a file kept while it is open (Inodes and directories)
- [mke2fs.conf(5)](https://man7.org/linux/man-pages/man5/mke2fs.conf.5.html) and Debian's `/etc/mke2fs.conf`: `inode_ratio = 16384` (Inodes and directories)
- Stephen C. Tweedie, ["Journaling the Linux ext2fs Filesystem"](https://pdos.csail.mit.edu/6.828/2018/readings/journal-design.pdf), LinuxExpo 1998: recovery after a crash leaving a system offline for an hour or more, recovery time doubling with disk capacity, a transactional metadata journal for ext2fs, atomic rename (Abstract, Introduction, Filesystem Reliability)
- Stephen Tweedie, ["Journaling for ext2fs, release 0.0.7a"](https://cdn.kernel.org/pub/linux/kernel/people/sct/ext3/README), kernel.org 2001: ext3 as a copy of ext2 with a journal added by `tune2fs -j`, no fsck after a crash (The journal)
- Adam Sweeney and others, ["Scalability in the XFS File System"](https://www.usenix.org/legacy/publications/library/proceedings/sd96/full_papers/sweeney.txt), USENIX Annual Technical Conference 1996: slow crash recovery, and inodes made as needed (Inodes, The journal, Which file system)
- Rémy Card, Theodore Ts'o and Stephen Tweedie, ["Design and Implementation of the Second Extended Filesystem"](https://web.mit.edu/tytso/www/linux/ext2intro.html), First Dutch International Symposium on Linux: the Minix limits, the extended file systems, and who wrote the VFS (Introduction, Mounting)
- [File Allocation Table](https://en.wikipedia.org/wiki/File_Allocation_Table), Wikipedia: who wrote FAT, and for what (Which file system)
- [mke2fs(8), Debian 13](https://manpages.debian.org/trixie/e2fsprogs/mke2fs.8.en.html): the inode ratio is fixed at creation (Inodes)
- [Overview of the Linux Virtual File System](https://docs.kernel.org/filesystems/vfs.html), Linux kernel documentation: what the layer is for (Mounting)
- [fstab(5), Debian 13](https://manpages.debian.org/trixie/mount/fstab.5.en.html): unstable device names, the dump and check fields, the format's origin in 4.0BSD (Labels and UUIDs, Mounting)
- [ext4 administrator's guide](https://docs.kernel.org/admin-guide/ext4.html): the journal and the default `data=ordered` mode (The journal)
- [xfs_growfs(8)](https://man7.org/linux/man-pages/man8/xfs_growfs.8.html): XFS grows while mounted, and shrinks only in limited cases; [mkfs.xfs(8)](https://man7.org/linux/man-pages/man8/mkfs.xfs.8.html): `imaxpct`, the share of space inodes may take as they are made (Inodes, Which file system)
- [resize2fs(8)](https://man7.org/linux/man-pages/man8/resize2fs.8.html): ext4 grows while mounted and shrinks only unmounted (Which file system)
- [mount(8)](https://man7.org/linux/man-pages/man8/mount.8.html), [fstab(5)](https://man7.org/linux/man-pages/man5/fstab.5.html), [systemd-fstab-generator(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-fstab-generator.html) and [systemd.mount(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.mount.html): mount points, the six fstab fields and the units made from them (Mounting)
- [e2fsck(8)](https://man7.org/linux/man-pages/man8/e2fsck.8.html): checking a whole file system, and replaying the journal (The journal)
- [Debian installation guide, partitioning](https://www.debian.org/releases/trixie/amd64/ch06s03.en.html#di-partition): the guided LVM choice (Introduction, Where you'll see this)
- [swapon(8)](https://man7.org/linux/man-pages/man8/swapon.8.html) and [free(1)](https://man7.org/linux/man-pages/man1/free.1.html): swap areas and how to see them (Swap)
- [Memory management concepts](https://docs.kernel.org/admin-guide/mm/concepts.html), Linux kernel documentation: anonymous memory, reclaim, and ending a program when memory runs out; [vm sysctl, swappiness](https://docs.kernel.org/admin-guide/sysctl/vm.html#swappiness): its range, default and meaning (Swap)
- [lvm(8)](https://man7.org/linux/man-pages/man8/lvm.8.html) and [nfs(5)](https://man7.org/linux/man-pages/man5/nfs.5.html): volumes and network mounts (Volumes and network shares)
- Measured on the lab server: the 512-byte sectors and the sector count of a 2 GiB disk
