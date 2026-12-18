# From a disk to a file

You save a spreadsheet today and open it again a year later. Between those two moments, it sat on a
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

## A disk is numbered sectors

Think of a blank disk as a long row of identical, numbered lockers. To the kernel, each locker is a
**sector**, numbered starting from 0. On most disks a sector holds 512 bytes, and the lab disks use
that same size.

Asking a disk for a sector by its number is called **logical block addressing (LBA)**. The disk
itself has no idea which sectors belong to which file. It simply reads and writes whichever sector
numbers the kernel asks for.

Those numbers add up quickly. A 2 GiB disk has 4,194,304 sectors. Something above the disk has to
remember what lives in which sectors, and the layers below each handle part of that job.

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
one purpose. That purpose might be a file system, swap space, or a pool for a volume manager.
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

| | MBR | GPT |
|---|---|---|
| Where | the first 512 bytes, sector 0 | sector 1 onwards, with a copy at the end |
| Entries | 4 (one can be "extended" and hold more) | 128 |
| Largest disk with 512-byte sectors | 2 TiB (32-bit sector numbers) | far beyond any disk made (64-bit) |
| A partition's type | one byte, such as `83` Linux | a GUID |
| Names | none | a name per partition |

New servers use GPT. You still meet MBR on older servers and on memory cards. Lab
`storage-disks-partitions` creates one of each and inspects their bytes.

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

Because names and inodes are separate, two things follow naturally. First, one file can have two
names: two directory entries simply point to the same inode. Second, deleting a name does not free
the file's space while another name—or a running program—still holds that inode open.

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

Both ext4 and XFS keep a journal. By default, ext4 journals its structural records and makes sure a
file's data blocks are written before the records that point to them.

Keep one limit in mind: a journal protects the file system's structure, not your unsaved work.
Anything a program had not yet written to disk is still lost.

### Which file system

Linux supports many file systems because different jobs call for different trade-offs. Three common
ones are ext4, XFS, and **File Allocation Table (FAT)**:

| | ext4 | XFS | FAT |
|---|---|---|---|
| Typical use | Debian's default, general use | large files and file systems | memory cards, anything shared with cameras or other systems |
| Grow while mounted | yes | yes | no |
| Shrink | only unmounted | no | no |
| Owners and permissions | yes | yes | no |

Lab `storage-disks-filesystems` builds all three.

### Labels and UUIDs

The kernel names disks in the order it finds them at boot, such as `sda`, `sdb`, and `sdc`. If you
plug in a new disk, those names can shift. A boot rule pointing at `sdb1` might suddenly point at
the wrong disk.

To avoid that, `mkfs` writes a **universally unique identifier (UUID)** into every file system when
it creates it. You can also give the file system a human-readable **label**. Both are stored inside
the file system itself, so they follow the disk no matter which slot or cable it uses.

That is why Linux's boot mount table, `/etc/fstab` (covered next), identifies file systems by UUID
rather than by kernel device name.

## Mounting: one tree

Some operating systems give each disk its own drive letter. Linux does not. It puts every file into
one single tree that starts at `/`, the root directory.

To reach files on another partition, you **mount** its file system onto an existing directory called
a **mount point**. That directory becomes the doorway into the new file system. If the directory
already held files, they are hidden until the file system is unmounted again.

Every file system joins the tree in the exact same way—whether it lives on a local disk, in memory,
or on another server across the network.

To attach a file system by hand and check the resulting tree, you use `mount`, `umount`, and
`findmnt`:

```console
mount /dev/sdb1 /srv/data
```

- `mount` attaches a file system to the directory tree.
- `/dev/sdb1` is the block device holding the file system (here, partition 1 on the second disk,
  `sdb`).
- `/srv/data` is the existing directory that becomes the mount point.
- `umount /srv/data` detaches the file system again (note the spelling: `umount`, with no `n`).
- `findmnt` prints the full tree of currently mounted file systems so you can see what is attached
  where.

You run `mount`, `umount`, and `findmnt` in `storage-disks-mounts`.

```show
title: "Mounting joins a file system into the tree"
text: "Step through mounting the data partition: an empty directory becomes the door to another file system."
simplifies: "The root file system is itself mounted at boot; only one extra mount is drawn."
stage:
  nodes:
    root: {at: [60, 130], icon: "🌳", label: "/ (root file system)"}
    srv: {at: [250, 130], icon: "📁", label: "/srv/data"}
    sdb1: {at: [460, 40], icon: "💾", label: "/dev/sdb1 (ext4)"}
    files: {at: [460, 220], icon: "📄", label: "report.txt"}
  links:
    - root-srv
    - srv-sdb1
    - sdb1-files
tables:
  "ls /srv/data shows":
    columns: [when, files]
    rows: []
simulate:
  - caption: "/srv/data is an ordinary, empty directory on the root file system."
    tables: {"ls /srv/data shows": {set: [[before, "(nothing)"]]}}
  - caption: "mount /dev/sdb1 /srv/data: the kernel reads sdb1's file system and attaches it at the directory."
    send: [{from: srv, to: sdb1, label: "mount", color: "#1c7ed6"}]
  - caption: "Now every path below /srv/data is looked up in sdb1's file system. umount detaches it again."
    send: [{from: sdb1, to: files, label: "lookup", color: "#2b8a3e"}]
    tables: {"ls /srv/data shows": {set: [[before, "(nothing)"], [after, "lost+found report.txt"]]}}
```

Manual mounts disappear when a server reboots. To mount file systems automatically at boot, Linux
uses **`/etc/fstab`**. Each line describes one file system using six fields:

- **What to mount:** a `UUID=...`, a `LABEL=...`, or a network server's share.
- **Where to mount it:** the mount point directory.
- **Type:** the file system type, such as ext4 or XFS.
- **Options:** settings such as read-only or default permissions.
- **Dump flag:** an older backup flag, usually `0`.
- **Check order:** the order in which `fsck` checks file systems for errors at boot.

At boot, systemd (the system manager) reads `/etc/fstab` and turns each line into a **mount unit**.
Because mounts become units, systemd can start, order, and track them just like any other service.
Lab `storage-disks-mounts` writes `/etc/fstab` entries, and lab `storage-network-nfs` writes a mount
unit by hand.

Be careful with `/etc/fstab`: a line that cannot be mounted can halt the boot process, unless its
options mark it as not needed for boot (`nofail`, systemd.mount(5)).

## Swap: a disk that lends itself to memory

Memory is fast, but a server only has so much of it. When running programs ask for more memory than
the machine physically has, the kernel needs room to breathe.

**Swap** is a partition or a file on disk set aside as overflow for memory. The kernel moves idle
chunks of memory—called pages—out to swap, freeing real memory for active work. When a program needs
those pages again, the kernel reads them back from disk.

Swap keeps a busy server running instead of killing programs when memory fills up. The trade-off is
speed, because a disk is far slower than memory.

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
- [inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html): what an inode holds; [link(2)](https://man7.org/linux/man-pages/man2/link.2.html) and [unlink(2)](https://man7.org/linux/man-pages/man2/unlink.2.html): names, links, and a file kept while it is open (Inodes and directories)
- [mke2fs.conf(5)](https://man7.org/linux/man-pages/man5/mke2fs.conf.5.html) and Debian's `/etc/mke2fs.conf`: `inode_ratio = 16384` (Inodes and directories)
- [ext4 administrator's guide](https://docs.kernel.org/admin-guide/ext4.html): the journal and the default `data=ordered` mode (The journal)
- [xfs_growfs(8)](https://man7.org/linux/man-pages/man8/xfs_growfs.8.html): XFS grows while mounted and can't shrink; [mkfs.xfs(8)](https://man7.org/linux/man-pages/man8/mkfs.xfs.8.html): `imaxpct`, the share of space inodes may take as they are made (Inodes, Which file system)
- [resize2fs(8)](https://man7.org/linux/man-pages/man8/resize2fs.8.html): ext4 grows while mounted and shrinks only unmounted (Which file system)
- [mount(8)](https://man7.org/linux/man-pages/man8/mount.8.html), [fstab(5)](https://man7.org/linux/man-pages/man5/fstab.5.html), [systemd-fstab-generator(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-fstab-generator.html) and [systemd.mount(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.mount.html): mount points, the six fstab fields and the units made from them (Mounting)
- [e2fsck(8)](https://man7.org/linux/man-pages/man8/e2fsck.8.html): checking a whole file system, and replaying the journal (The journal)
- [Debian installation guide, partitioning](https://www.debian.org/releases/trixie/amd64/ch06s03.en.html#di-partition): the guided LVM choice (Where you'll see this)
- [swapon(8)](https://man7.org/linux/man-pages/man8/swapon.8.html) and [free(1)](https://man7.org/linux/man-pages/man1/free.1.html): swap areas and how to see them (Swap)
- [lvm(8)](https://man7.org/linux/man-pages/man8/lvm.8.html) and [nfs(5)](https://man7.org/linux/man-pages/man5/nfs.5.html): volumes and network mounts (Volumes and network shares)
- Measured on the lab server: the 512-byte sectors and the sector count of a 2 GiB disk
