# File systems, labels and UUIDs

## Before you start

- `storage-disks-partitions`: the partitions this lab formats.
- The reading `storage-primer`: inodes and the journal. It explains them in more depth; this lab gives the short version the tasks need.

## Scenario

`srv1`'s new partitions from lab 1 are still empty sectors. Each needs a file system that suits its job:

- the data partition, a general-purpose one;
- the logs partition, one that handles large, growing files well;
- the camera's partition, one the camera can read.

Then the office wants a copy of the data file system on the second disk, to become an archive. You will find that a copy can be too exact.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

`srv1` is a lab container that runs systemd as its first process, as a real server does. Open a terminal on it from the topology; you are `root`.

The disks are as lab 1 left them: `/dev/sdb` has a GUID Partition Table (GPT) with `data` (sdb1, 512 MiB), `swap` (sdb2) and `logs` (sdb3, about 1.2 GiB); `/dev/sdc` has a master boot record (MBR) table with sdc1 (256 MiB) and sdc2 (512 MiB).

## Concepts for this lab

### What mkfs writes

A partition is only a run of empty sectors. A **file system** is the filing system written into it: it records which blocks belong to which file, what each file is called, who owns it, and which blocks are free. Think of an empty warehouse (the partition) and the shelving plus the index card box you install before storing anything (the file system).

`mkfs.TYPE` writes an empty file system of that type into a partition. It writes:

- a **superblock**, the record that describes the whole file system: its size, its block size, its label, its universally unique identifier (UUID) and its state;
- the tables that record which blocks and which inodes are free (an **inode** is the small record that holds one file's owner, permissions, size and where its data is);
- an empty root folder;
- for ext4 and XFS, a journal, which keeps the file system consistent after a crash.

Everything that was on the partition before is unreachable afterwards.

| | ext4 | XFS | FAT (File Allocation Table) |
|---|---|---|---|
| Made with | `mkfs.ext4 -L LABEL` | `mkfs.xfs -L LABEL` | `mkfs.vfat -n LABEL` |
| Details with | `dumpe2fs -h`, `tune2fs -l` | `xfs_info`, `xfs_db -r` | `fsck.fat -n` |
| Inodes | a fixed number, set at `mkfs` | made as needed | none: no owners or modes |
| Good for | general use; Debian's default | large files, large file systems | sharing with cameras and other systems |

### blkid: what is on a device

`blkid` reads the start of a device and reports what it finds there:

- `TYPE`: the file system's type;
- `LABEL`: the name you gave it;
- `UUID`: the file system's own identifier;
- `PARTLABEL` and `PARTUUID`: the partition's name and identifier, read from the partition table, not from the file system.

Don't confuse the two UUIDs. `UUID` belongs to the file system and changes when you run `mkfs` again. `PARTUUID` (partition UUID) belongs to the partition table entry, and `mkfs` never touches it.

### What's real here

The disks are lab 1's: image files in the lab's virtual machine (VM), attached as loop devices and named `/dev/sdb` and `/dev/sdc` (lab 1 explains the stand-in). Everything else in this lab is real. `mkfs.ext4`, `mkfs.xfs`, `mkfs.vfat`, `blkid`, `dd` and `tune2fs` are the ordinary Debian tools, and the file systems they write are real ones, byte for byte, read by the VM's kernel. A real server differs in size, not in kind: its partitions are usually far larger, so the numbers you read here (blocks, inodes) scale up, but the rules that produce them are the same.

## Part 1 — ext4 for the data

### The idea

ext4 is the usual Debian file system, the general-purpose choice. One of its choices at creation matters for the rest of its life: how many inodes to make. Every file needs one inode, so the inode count is the most files the file system can ever hold, however much space is left.

`mkfs.ext4` takes that number from `/etc/mke2fs.conf`, which says `inode_ratio = 16384`: one inode for every 16 KiB of space. The count is fixed when the file system is made.

**Predict.** `/dev/sdb1` is 512 MiB and `/etc/mke2fs.conf` says `inode_ratio = 16384`. How many files at most will the data file system be able to hold, however much space is left?

### See it

```show
title: "Where 32768 inodes come from"
text: "Step through Task 1: mkfs.ext4 sizes the data file system from its 512 MiB partition and /etc/mke2fs.conf, and dumpe2fs reads the numbers back."
simplifies: "Output trimmed to the lines about size, and the grep pattern written shorter than Task 1's (it keeps the same five lines). ext4 also splits the space into block groups, each with its share of the inodes; that layout is left out."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "storage-disks-filesystems README, Task 1 (e2fsprogs 1.47.2)"}
simulate:
  - caption: "mkfs.ext4 uses 4096-byte blocks: 131072 of them fill 512 MiB. One inode for every 16 KiB (inode_ratio 16384) makes 32768 inodes."
    run:
      cmd: mkfs.ext4 -L data /dev/sdb1
      out: |
        mke2fs 1.47.2 (1-Jan-2025)
        Creating filesystem with 131072 4k blocks and 32768 inodes
        Filesystem UUID: 52a8f8d9-0384-4eb1-ada0-c5ae875199f9
        Superblock backups stored on blocks:
        	32768, 98304
        Creating journal (4096 blocks): done
      hl: {"32768 inodes": ok}
  - caption: "The file system's own header (superblock) holds the same numbers. 6553 blocks, 5% of 131072, are reserved for root, so a full disk still leaves root room to work."
    run:
      cmd: 'dumpe2fs -h /dev/sdb1 | grep -E "^(Inode|Block|Reserved block) (count|size)"'
      out: |
        Inode count:              32768
        Block count:              131072
        Reserved block count:     6553
        Block size:               4096
        Inode size:               256
      hl: {"Inode count:              32768": ok, "Reserved block count:     6553": info}
```

**Task 1.** Make ext4 with the label `data` on `/dev/sdb1`, and read what it wrote.

| Piece | Meaning |
|---|---|
| `mkfs.ext4 -L data /dev/sdb1` | make an ext4 file system on `/dev/sdb1`; `-L` sets its label, `data` |
| `dumpe2fs -h /dev/sdb1` | print the file system's details; `-h` stops after the superblock instead of listing every block group |
| `grep -E "^(...)"`, after the vertical bar | the bar passes `dumpe2fs`'s output to `grep`, which keeps only the lines that start with one of the five names in brackets |

The two commands are in separate blocks on purpose. If `/dev/sdb1` already holds a file system (for example, if you run this a second time), `mkfs.ext4` can stop and ask for confirmation, and a pasted second line would arrive as the answer. Run the first block, answer any question, then paste the second.

```bash on:srv1
mkfs.ext4 -L data /dev/sdb1
```

```bash on:srv1
dumpe2fs -h /dev/sdb1 | grep -E "^(Inode count|Block count|Reserved block count|Block size|Inode size)"
```

```text
root@srv1:~# mkfs.ext4 -L data /dev/sdb1
mke2fs 1.47.2 (1-Jan-2025)
Creating filesystem with 131072 4k blocks and 32768 inodes
Filesystem UUID: 52a8f8d9-0384-4eb1-ada0-c5ae875199f9
Superblock backups stored on blocks:
	32768, 98304

Allocating group tables: done
Writing inode tables: done
Creating journal (4096 blocks): done
Writing superblocks and filesystem accounting information: done
root@srv1:~# dumpe2fs -h /dev/sdb1 | grep -E "^(Inode count|Block count|Reserved block count|Block size|Inode size)"
Inode count:              32768
Block count:              131072
Reserved block count:     6553
Block size:               4096
Inode size:               256
```

Reading the output: `mke2fs` is the program behind `mkfs.ext4`, version 1.47.2. It reports the size (131072 blocks of 4 KiB) and the inode count, the new file system's UUID, where it kept backup copies of the superblock, and each structure it wrote, ending with the journal. `dumpe2fs` then reads the same numbers back from the superblock.

### What happened

The numbers all follow from the partition's size and the config file:

- 131072 blocks × 4 KiB = 512 MiB, the whole partition.
- 512 MiB ÷ 16 KiB = 32768 inodes. That is the answer to the Predict: at most 32768 files and folders, however much space is free.
- Each inode takes 256 bytes, so the inode tables use 32768 × 256 bytes = 8 MiB, written whether or not a file ever uses them.
- 6553 reserved blocks are 5% of 131072, rounded down.

The superblock is also kept in backup copies (blocks 32768 and 98304), which `e2fsck` can use if the first is damaged. The 5% reserved for root is the default of `mke2fs`; lab `storage-health` changes it.

```quiz
question: "How many inodes does a 1 GiB ext4 made with Debian's defaults have?"
choices:
  - text: "65536"
    correct: true
    why: "1 GiB / 16 KiB = 65536, from inode_ratio = 16384 in /etc/mke2fs.conf, the same rule that gave data 32768 for 512 MiB."
  - text: "As many as the files need"
    why: "That is XFS, which makes inodes as needed. ext4 fixes the number at mkfs."
  - text: "262144, one per 4 KiB block"
    why: "The block size is 4096, but the inode ratio is 16384: one inode per four blocks."
```

```quiz
question: "data is 512 MiB with 6553 blocks reserved. A user fills it. What can root still do?"
choices:
  - text: "Write into the reserved 5%, about 25 MiB, for example to clean up or let a root service keep logging"
    correct: true
    why: "mke2fs reserves 5% of the blocks for the super-user by default (mke2fs(8) -m), so a disk full for users is not yet full for root."
  - text: "Nothing more than the user: a full file system is full"
    why: "The reserved blocks are kept back from ordinary users only; root may use them."
  - text: "Use the superblock backups as extra space"
    why: "The backups at 32768 and 98304 are copies of the superblock for e2fsck, not free space."
```

## Part 2 — XFS for the logs

### The idea

XFS suits large files that keep growing, such as logs. It can grow while mounted, but it can never shrink, and it needs at least 300 MiB.

XFS splits its space into **allocation groups**: independent slices, each with its own record of free space and inodes. Two programs writing in different groups don't wait for each other.

`mkfs.xfs` also protects you from one classic mistake. It won't overwrite an existing file system unless you add `-f` (force), so a mistyped device name is less likely to cost you data.

### See it

```show
title: "XFS: allocation groups"
text: "Step through how mkfs.xfs splits the logs partition into four allocation groups that can work in parallel."
simplifies: "Not to scale. Each allocation group also has its own free-space and inode trees, drawn as one box per group. Where in the groups the internal log sits is left out."
scene:
  type: lanes
  from: "storage-disks-filesystems README, Task 2 (mkfs.xfs agcount, agsize, blocks); block ranges by python3"
  lanes: [{sdb3: /dev/sdb3}]
  slots: [{a0: "blocks 0-81854"}, {a1: "blocks 81855-163709"}, {a2: "blocks 163710-245564"}, {a3: "blocks 245565-327418"}]
  items:
    - {id: ag0, lane: sdb3, at: a0, text: "group 0 (AG 0)", hidden: true}
    - {id: ag1, lane: sdb3, at: a1, text: "group 1 (AG 1)", hidden: true}
    - {id: ag2, lane: sdb3, at: a2, text: "group 2 (AG 2)", hidden: true}
    - {id: ag3, lane: sdb3, at: a3, text: "group 3 (AG 3)", hidden: true}
simulate:
  - caption: "mkfs.xfs prints agcount=4, agsize=81855 blks: the partition is cut into 4 allocation groups of 81855 blocks of 4 KiB."
    add: [ag0, ag1, ag2, ag3]
  - caption: "The file system has 327419 blocks, one fewer than 4 x 81855, so the last group is one block short: 81854."
    mark: {ag3: {text: "81854 blocks", tone: warn}}
  - caption: "Each group keeps its own record of free space and inodes, so two programs writing in different groups don't wait for each other."
    mark: {ag0: {text: writer A, tone: info}, ag2: {text: writer B, tone: info}}
  - caption: "Inodes are made as needed, up to a quarter of the space (imaxpct=25). The journal (internal log) takes 16861 blocks inside."
    mark: {ag0: null, ag2: null}
```

**Predict.** The task runs `mkfs.xfs` on `/dev/sdb3` twice. What will the second run do, and why might that be a good thing?

**Task 2.** Make XFS with the label `logs` on `/dev/sdb3`. The command is the same twice on purpose: the second run shows the safety check. `-L logs` sets the label.

```bash on:srv1
mkfs.xfs -L logs /dev/sdb3
mkfs.xfs -L logs /dev/sdb3
```

```text
root@srv1:~# mkfs.xfs -L logs /dev/sdb3
meta-data=/dev/sdb3              isize=512    agcount=4, agsize=81855 blks
...
data     =                       bsize=4096   blocks=327419, imaxpct=25
...
log      =internal log           bsize=4096   blocks=16861, version=2
...
root@srv1:~# mkfs.xfs -L logs /dev/sdb3
mkfs.xfs: /dev/sdb3 appears to contain an existing filesystem (xfs).
mkfs.xfs: Use the -f option to force overwrite.
```

Reading the first run's output, line by line:

- `meta-data`: `isize=512`, each inode is 512 bytes; `agcount=4, agsize=81855 blks`, four allocation groups of 81855 blocks.
- `data`: `bsize=4096`, blocks of 4 KiB; `blocks=327419`, the size; `imaxpct=25`, inodes may take at most 25% of the space as they are made.
- `log`: the journal is inside the file system (`internal log`), 16861 blocks.

The second run printed no layout: it found the XFS of the first run and refused.

### What happened

The file system took the whole grown partition, 327419 blocks of 4 KiB (about 1.25 GiB): lab 1 grew `logs` before anything was on it. Four groups of 81855 blocks would be 327420 blocks, one more than the partition holds, so the last group is one block shorter. The journal's 16861 blocks are about 66 MiB.

The second `mkfs.xfs` refused because `/dev/sdb3` already held a file system. Had you meant another device, that refusal would have saved the logs. With `-f` it would have written a new, empty XFS over them. `xfs_db -r -c "sb 0" -c "print dblocks blocksize" /dev/sdb3` reads the same two numbers from the superblock.

```quiz
question: "The logs volume holds XFS and is too big. How do you make it smaller?"
choices:
  - text: "You can't shrink XFS: copy the data off, make a smaller file system, copy it back"
    correct: true
    why: "XFS grows while mounted but never shrinks (xfs_growfs(8)); the only way down is a new file system."
  - text: "Unmount it and run xfs_growfs with a smaller size"
    why: "xfs_growfs only grows. It has no way to give space back."
  - text: "resize2fs, as for ext4"
    why: "resize2fs works on ext2, ext3 and ext4 only."
```

## Part 3 — FAT for the camera

### The idea

FAT is the file system of memory cards. It has no owners, no permission bits (modes) and no journal. That simplicity is exactly why nearly every device, cameras included, can read it.

`mkfs.vfat` makes one. It takes its label with `-n`, not `-L` as the other two do. `blkid /dev/sdc1` then shows what the partition now holds.

**Predict.** FAT stores no owners or modes. What will `blkid` show as the UUID of a file system that has no room for a 128-bit UUID?

### See it

```show
title: "What blkid reads"
text: "Step through blkid on the camera's partition: a signature at the start of the device, then the fields it holds."
simplifies: "blkid knows the signatures of dozens of file systems; one is drawn."
stage:
  nodes:
    blkid: {at: [60, 130], icon: "🔎", label: "blkid /dev/sdc1"}
    boot: {at: [300, 40], icon: "🧱", label: "boot sector"}
    table: {at: [300, 220], icon: "📄", label: "MBR entry 1"}
  links:
    - blkid-boot
    - blkid-table
tables:
  "/dev/sdc1":
    columns: [field, value]
    rows: []
simulate:
  - caption: "The first sector holds a FAT boot sector: blkid recognizes it and reads the type."
    send: [{from: blkid, to: boot, label: "read", color: "#1c7ed6"}]
    tables: {"/dev/sdc1": {set: [[TYPE, vfat]]}}
  - caption: "The same sector holds the label and the volume serial number, shown as UUID."
    tables: {"/dev/sdc1": {set: [[TYPE, vfat], [LABEL, CAMERA], [UUID, "3C92-DE9B"]]}}
  - caption: "From the MBR partition table: PARTUUID. An MBR entry has no UUID of its own, so blkid builds one from the disk's identifier and the partition number, 01."
    send: [{from: blkid, to: table, label: "read", color: "#1c7ed6"}]
    tables: {"/dev/sdc1": {set: [[TYPE, vfat], [LABEL, CAMERA], [UUID, "3C92-DE9B"], [PARTUUID, "3c647e58-01"]]}}
```

**Task 3.** Make FAT with the label `CAMERA` on `/dev/sdc1`:

```bash on:srv1
mkfs.vfat -n CAMERA /dev/sdc1
blkid /dev/sdc1
```

```text
root@srv1:~# mkfs.vfat -n CAMERA /dev/sdc1
mkfs.fat 4.2 (2021-01-31)
root@srv1:~# blkid /dev/sdc1
/dev/sdc1: SEC_TYPE="msdos" LABEL_FATBOOT="CAMERA" LABEL="CAMERA" UUID="3C92-DE9B" BLOCK_SIZE="512" TYPE="vfat" PARTUUID="3c647e58-01"
```

`mkfs.fat` (the same program as `mkfs.vfat`) prints only its version when all goes well. Your UUID will differ. `blkid` reads the label from two places on a FAT file system, so it prints it twice (`LABEL_FATBOOT` and `LABEL`); `SEC_TYPE="msdos"` and `BLOCK_SIZE="512"` are details of the FAT layout you can pass over. What happened reads the rest.

A lowercase label works, but `mkfs.fat` warns about it: `Warning: lowercase labels might not work properly on some systems`.

### What happened

`blkid` shows `TYPE="vfat"`, `LABEL="CAMERA"`, and a short UUID such as `3C92-DE9B`. FAT has no room for a full 128-bit UUID, only a 32-bit volume serial number, which `blkid` prints in its place: 8 hexadecimal digits instead of 32.

```quiz
question: "A file on the CAMERA partition is mounted on srv1. Who owns it?"
choices:
  - text: "Whoever Linux says at mount time, from the mount options: FAT stores no owner"
    correct: true
    why: "FAT has no owners or modes; the vfat driver gives every file the uid, gid and mode chosen when it is mounted (mount(8), FAT options)."
  - text: "The user who copied it onto the card"
    why: "There is nowhere on FAT to record that user."
  - text: "root, always"
    why: "Without uid=, the files belong to the user who mounted it (mount(8), FAT options), which is root here; uid= and gid= name anyone else."
```

## Part 4 — A copy that is too exact

### The idea

`dd` copies a device block for block, like a photocopier that doesn't read what it copies. That includes the superblock, and so the file system's UUID and label too.

Two file systems with one UUID are trouble. A UUID is meant to name exactly one file system; fstab and the boot use it to find "the" data file system, and with two answers they can no longer tell which one `UUID=...` means. `tune2fs`, which changes settings in an ext4 superblock, gives the copy its own identity.

**Predict.** After the `dd`, which of `LABEL`, `UUID` and `PARTUUID` will be the same on `/dev/sdb1` and `/dev/sdc2`?

### See it

```show
title: "dd copies the identity too"
text: "Step through Task 4: the copy is identical, UUID included, until tune2fs changes it."
simplifies: "blkid lines trimmed to LABEL, UUID and TYPE; the PARTUUID, BLOCK_SIZE and PARTLABEL fields are cut."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "storage-disks-filesystems README, Task 4 (util-linux blkid, e2fsprogs 1.47.2)"}
simulate:
  - caption: "dd copies every block of sdb1 onto sdc2, its header (superblock) included, and prints nothing."
    run:
      cmd: dd if=/dev/sdb1 of=/dev/sdc2 bs=4M status=none
      out: ""
  - caption: "Both say they are data, with the same UUID: UUID=52a8f8d9-... could now mean either. Only their partition IDs (PARTUUID) differ, because those belong to the partition tables."
    run:
      cmd: blkid /dev/sdb1 /dev/sdc2
      out: |
        /dev/sdb1: LABEL="data" UUID="52a8f8d9-0384-4eb1-ada0-c5ae875199f9" TYPE="ext4"
        /dev/sdc2: LABEL="data" UUID="52a8f8d9-0384-4eb1-ada0-c5ae875199f9" TYPE="ext4"
      hl: {"52a8f8d9-0384-4eb1-ada0-c5ae875199f9": bad}
  - caption: "tune2fs writes a new random UUID and the label archive into the copy's header (superblock)."
    run:
      cmd: tune2fs -U random -L archive /dev/sdc2
      out: "tune2fs 1.47.2 (1-Jan-2025)"
  - caption: "e2fsck checks the whole copy and finds it sound: 12 of its 32768 inodes in use, the empty file system's own."
    run:
      cmd: e2fsck -fp /dev/sdc2
      out: "archive: 12/32768 files (0.0% non-contiguous), 6385/131072 blocks"
  - caption: "The copy has its own identity now, and the two file systems can be told apart again."
    run:
      cmd: blkid /dev/sdc2
      out: '/dev/sdc2: LABEL="archive" UUID="2cb92a3a-90cf-44c8-bcfb-c284b24efb90" TYPE="ext4"'
      hl: {"2cb92a3a-90cf-44c8-bcfb-c284b24efb90": ok}
```

**Task 4.** Copy `/dev/sdb1` onto `/dev/sdc2`, look at both, then give the copy a new UUID and the label `archive`, and check it.

| Piece | Meaning |
|---|---|
| `dd if=/dev/sdb1 of=/dev/sdc2` | copy from the input file (`if`) to the output file (`of`), block for block; `/dev/sdc2` (512 MiB) is exactly as large as `/dev/sdb1` |
| `bs=4M status=none` | copy 4 MiB at a time; print no progress or summary |
| `blkid /dev/sdb1 /dev/sdc2` | show what is on both, one line each |
| `tune2fs -U random -L archive /dev/sdc2` | write a new random UUID (`-U random`) and the label `archive` (`-L`) into the copy's superblock |
| `e2fsck -fp /dev/sdc2` | check the copy: `-f` checks the whole file system even if it looks clean; `-p` fixes safe problems without asking |

```bash on:srv1
dd if=/dev/sdb1 of=/dev/sdc2 bs=4M status=none
blkid /dev/sdb1 /dev/sdc2
tune2fs -U random -L archive /dev/sdc2
e2fsck -fp /dev/sdc2
blkid /dev/sdc2
```

```text
root@srv1:~# dd if=/dev/sdb1 of=/dev/sdc2 bs=4M status=none
root@srv1:~# blkid /dev/sdb1 /dev/sdc2
/dev/sdb1: LABEL="data" UUID="52a8f8d9-0384-4eb1-ada0-c5ae875199f9" BLOCK_SIZE="4096" TYPE="ext4" PARTLABEL="data" PARTUUID="55163b21-3e78-429f-82ad-fafe3cdb65ec"
/dev/sdc2: LABEL="data" UUID="52a8f8d9-0384-4eb1-ada0-c5ae875199f9" BLOCK_SIZE="4096" TYPE="ext4" PARTUUID="3c647e58-02"
root@srv1:~# tune2fs -U random -L archive /dev/sdc2
tune2fs 1.47.2 (1-Jan-2025)
root@srv1:~# e2fsck -fp /dev/sdc2
archive: 12/32768 files (0.0% non-contiguous), 6385/131072 blocks
root@srv1:~# blkid /dev/sdc2
/dev/sdc2: LABEL="archive" UUID="2cb92a3a-90cf-44c8-bcfb-c284b24efb90" BLOCK_SIZE="4096" TYPE="ext4" PARTUUID="3c647e58-02"
```

Reading the first `blkid`: both lines show the same `LABEL="data"` and the same `UUID`. `BLOCK_SIZE` is the file system's block size in bytes. Only `sdb1` has a `PARTLABEL`, because a GPT entry has a name and an MBR entry doesn't. The `PARTUUID`s differ.

### What happened

`dd` copied every block of `data`, so the copy claimed to be `data` with the same UUID: two file systems answering to one name. The `PARTUUID`s were always different, because they belong to the partition tables, not to the file systems; `dd` copied the partition's contents, not its table entry.

`tune2fs` then gave the copy a new UUID, `2cb92a3a-...`, and the label `archive`. The last `blkid` confirms it, and the two file systems can be told apart again.

`e2fsck -fp` checked the whole copy and found it sound. Its line reads: the label, `12/32768 files` (12 of the 32768 inodes in use), the share of files stored in pieces (`non-contiguous`), and `6385/131072 blocks` in use. Those 12 inodes and 6385 blocks are the empty file system's own, such as the root folder, `lost+found`, the journal and the inode tables.

```quiz
question: "You run mkfs.ext4 -L data /dev/sdb1 again. Which identifier in blkid changes?"
choices:
  - text: "UUID, the file system's; PARTUUID stays"
    correct: true
    why: "mkfs writes a new superblock with a new random UUID. PARTUUID belongs to the GPT entry, which mkfs doesn't touch."
  - text: "PARTUUID; UUID stays"
    why: "It is the other way round: the partition table entry wasn't rewritten."
  - text: "Neither: the label is the same, so the identity is the same"
    why: "The label is just a name you chose; the UUID is made at random by each mkfs."
```

```quiz
question: "fstab mounts UUID=52a8f8d9-... on /srv/data, and the dd copy on sdc2 was never given a new UUID. What happens at the next boot?"
choices:
  - text: "Whichever of sdb1 and sdc2 the UUID lookup finds is mounted, with no warning, and it may not be the one you meant"
    correct: true
    why: "Two file systems answer to one UUID, and the lookup returns one device. That is why the copy needs tune2fs -U random."
  - text: "The mount fails with an error about a duplicate UUID"
    why: "Measured on srv1 with such a copy: mount UUID=... mounted one of the two, exited 0 and printed nothing; blkid -U named one device only."
  - text: "Both are mounted, one over the other"
    why: "One fstab line mounts one device."
```

## Verify

```console
labctl check storage-disks-filesystems
```

The **Checks** panel runs the same checks.

## Security lens

- `mkfs` makes the old data unreachable, not gone: the blocks are still there until something overwrites them. A disk with sensitive data needs wiping (`blkdiscard` or overwriting), not reformatting.
- A cloned disk with a duplicate UUID can be mounted in the wrong place, at boot, without any warning. Give every copy a new UUID before it goes into a server.
- FAT has no owners or permissions: everything on it is readable by whoever mounts it, and Linux decides at mount time which user seems to own the files.

## Further consideration

1. A mail server will store millions of small files on a 100 GiB ext4. What would you check, or change, before running `mkfs.ext4`?
2. Why does `mkfs.xfs` refuse to overwrite a file system without `-f`, when `mkfs.ext4` asks nothing?
3. A whole server disk is copied with `dd` to make a second server. Which identifiers would you change on the copy, and what could go wrong if you forgot?

## Reference

- [mke2fs(8)](https://man7.org/linux/man-pages/man8/mke2fs.8.html) and [mke2fs.conf(5)](https://man7.org/linux/man-pages/man5/mke2fs.conf.5.html): `-L`, `inode_ratio`, the 5% reserved blocks and superblock backups; Debian's `/etc/mke2fs.conf`, read on `srv1` (Part 1)
- [dumpe2fs(8)](https://man7.org/linux/man-pages/man8/dumpe2fs.8.html) and [tune2fs(8)](https://man7.org/linux/man-pages/man8/tune2fs.8.html): `-h`, `-U random`, `-L` (Parts 1 and 4)
- [mkfs.xfs(8)](https://man7.org/linux/man-pages/man8/mkfs.xfs.8.html): `-L`, `-f`, allocation groups, `imaxpct` and the 300 MiB minimum; [xfs_db(8)](https://man7.org/linux/man-pages/man8/xfs_db.8.html): `-r`, `sb`, `print` (Part 2)
- [mkfs.fat(8)](https://manpages.debian.org/trixie/dosfstools/mkfs.fat.8.en.html): `-n` and the volume ID (Part 3)
- [blkid(8)](https://man7.org/linux/man-pages/man8/blkid.8.html): the tags it reports (Concepts, all Parts)
- [e2fsck(8)](https://man7.org/linux/man-pages/man8/e2fsck.8.html): `-f` and `-p` (Part 4)
- [dd(1)](https://man7.org/linux/man-pages/man1/dd.1.html): `if=`, `of=`, `bs=` and `status=none` (Part 4)
- Measured on `srv1`: every output above, including `mkfs.xfs` refusing, `mkfs.fat`'s lowercase warning and the cloned UUID (all Parts)
