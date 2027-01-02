# Physical volumes, volume groups and logical volumes

## Introduction

**What it is and the problem it solves.** The series `storage-disks` cut disks into partitions, each a fixed slice with a start and a length. The **Logical Volume Manager (LVM)** pools whole disks instead, and cuts volumes from the pool that can be grown, shrunk and moved later. The problem it solves is a guess. With partitions, you decide how big everything will get on the day you install, and later one partition fills up while another sits half empty. The LVM HOWTO tells it as a story of two people with the same disk. When Joe's root partition turns out too small, he can reinstall, buy another disk, or scatter links to folders elsewhere. Jane used LVM, so she makes one volume a gigabyte smaller and gives that gigabyte to the other ([LVM HOWTO §2.2](https://tldp.org/HOWTO/LVM-HOWTO/benefitsoflvmsmall.html)).

**Where it came from.** The original Linux LVM was Heinz Mauelshagen's, and its driver was in the stock kernel from Linux 2.3.47 on ([LVM 1.0.8 README](https://ftp.gwdg.de/pub/linux/misc/lvm/1.0/README)). It didn't use the device mapper ([Device-mapper Resource Page](https://sourceware.org/dm/)). LVM2, the version in this lab, replaced it.

**Where it's used today.** Debian's installer offers LVM as one of its guided choices for the disks of a new system ([Debian installation guide, partitioning](https://www.debian.org/releases/trixie/amd64/ch06s03.en.html#di-partition)).

**Where this lab fits.** It is lab 1 of the series `storage-lvm` in the module on disks, file systems and mounts. It builds the pool and the first volume; `storage-lvm-extend` grows the volume and adds a disk, and `storage-lvm-snapshots` takes snapshots of it. The readings `storage-reading-raid` and `storage-reading-encryption` build on the same device-mapper layer.

## Before you start

- `storage-disks-partitions`: disks, sectors and `lsblk`.
- `storage-disks-mounts`: fstab lines and `mount -a`.
- The file systems lab of the disks series: making an ext4 file system, its label and its universally unique identifier (UUID).

## Scenario

`srv1`, the office server, has three new 1 GiB disks. The office's website will grow, and nobody knows how big it will get. A partition is hard to grow once another partition follows it on the disk. So instead of partitions, you set the disks up with the Logical Volume Manager (LVM): one pool of space, from which volumes can be cut, grown and moved later. In this lab you pool two of the disks and give the website its first volume; `storage-lvm-extend` adds the third disk.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

Open a terminal on `srv1` from the topology; you are `root`. Its new disks are `/dev/sdb`, `/dev/sdc` and `/dev/sdd`.

> **What's real here.** `srv1` is a container on the lab's virtual machine (VM). It runs systemd as its first process, as a real server does, and the LVM commands are the real Debian ones. Three things differ from a real server:
>
> - **The disks are files.** Each 1 GiB "disk" is an image file in the VM, attached as a loop device (a kernel feature that makes a file look like a disk), as in series `storage-disks`. The lab names them `/dev/sdb`, `/dev/sdc` and `/dev/sdd`, the names extra disks get on a real server. On a real server they are physical disks or a cloud server's virtual disks; LVM treats them all the same.
> - **The kernel is shared.** LVM builds its volumes with the kernel's device-mapper (explained in Concepts). Every lab container shares the VM's one kernel, so device-mapper names are shared too, and two labs with a volume group of the same name would collide. This lab's group is called `vgoffice`, a name no other lab uses: use exactly that name. `dmsetup ls` on `srv1` lists every device-mapper device on the VM, other labs' included, though their device nodes are not in `srv1`'s `/dev`.
> - **udev makes no device files here.** On a real server, udev (the service that manages `/dev`) makes the device files for each volume as LVM turns it on. In a lab container udev runs but makes no device files in the container's `/dev`, so the lab's image sets LVM to make its own device files (`udev_sync = 0` and `udev_rules = 0` in `/etc/lvm/lvm.conf`). The commands are the same either way; Task 3 shows the one visible difference.

## Concepts for this lab

### One pool instead of fixed slices

A partition is a fixed slice of one disk: a start and a length. To grow it, the space right after it must be free. LVM takes another approach. It cuts every disk into small, equal pieces called **extents**, like a chocolate bar scored into squares, and puts all the squares into one pool. A volume is then any set of squares from the pool, on any disk. Growing it means adding more squares, wherever they are.

The primer's section on volumes gives the short version; this lab builds it.

Why pieces of a fixed size? (This is the lesson's own reasoning, not a quotation.) They keep the records short. LVM doesn't have to remember where every byte is, only which pieces belong to which volume. The size of a piece is a trade-off: small pieces let you hand out space in fine steps but make a long list, and large pieces make a short list but only allow big steps.

The price of the whole arrangement is one more layer (again the lesson's own reasoning). You can no longer tell from the partition table what is on a disk; you need LVM's own records to make sense of it.

<details class="deeper"><summary>Going deeper: what the extent size used to limit</summary>

In LVM's first record format, a logical volume could have at most 65534 extents. With extents of 4 MiB, that capped it at about 256 GiB, so on big disks you had to think about the extent size before you started. The second format, which this lab uses, dropped that limit. A very large number of extents slows down the LVM tools, but not reading and writing the volume itself ([vgcreate(8), Debian 9](https://manpages.debian.org/stretch/lvm2/vgcreate.8.en.html)).

The manual page gives 4 MiB as the default without saying why. It does warn that the size is difficult to change later.

</details>

### Three layers

LVM puts three layers between a disk and a file system. You build them from the bottom up, one per Part:

| Layer | What it is | Made with | Listed by |
|---|---|---|---|
| **physical volume (PV)** | a disk or partition with an LVM label, ready to be cut into extents | `pvcreate` | `pvs` |
| **volume group (VG)** | the pool: the extents of one or more PVs | `vgcreate` | `vgs` |
| **logical volume (LV)** | a set of extents from the pool, used like a partition | `lvcreate` | `lvs` |

```mermaid
flowchart BT
  sdb[/dev/sdb/] --> PV1[PV /dev/sdb]
  sdc[/dev/sdc/] --> PV2[PV /dev/sdc]
  PV1 --> VG[VG vgoffice]
  PV2 --> VG
  VG --> LV1[LV web]
  VG --> LV2[LV ... later]
  LV1 --> FS[ext4 on /srv/web]
```

An LV's extents can come from any PV in the group, and needn't be next to each other. That is what makes an LV easy to grow: any free extent anywhere in the group will do.

Why three layers, and not one? (The lesson's own reasoning.) Each answers a different question. The PV layer says which disks LVM may use. The VG layer says which disks belong together. The LV layer says how much space one use of it, such as a website, gets. Because the questions are separate, you can change one answer and leave the others alone: a new disk in the group changes nothing for the volumes already there.

### Device-mapper: how an LV becomes a disk

The kernel still needs one block device (a device read and written in blocks, as a disk or a partition is) to put a file system on. LVM gets it from **device-mapper**, a part of the kernel that builds a new block device out of pieces of others. Each device-mapper device has a table, a list of lines that say, in effect, "sectors 0 to N of me are on this disk, starting at this sector". `dmsetup table` prints those tables; Part 3 reads one.

This splits the work in two (the lesson's own reasoning; the lvm(8) manual page says the kernel's device mapper does the mapping). LVM's tools do the thinking: they read the records, choose the extents and write the table. The kernel only follows the table, and needs to know nothing about groups or extents.

LVM2, the version in this lab, requires the device mapper, and the disk encryption module dm-crypt is built on it too ([Device-mapper Resource Page](https://sourceware.org/dm/)).

Each LV has two names in `/dev`:

- `/dev/VG/LV`, such as `/dev/vgoffice/web`: the name to use.
- `/dev/mapper/VG-LV`, such as `/dev/mapper/vgoffice-web`: the device-mapper name.

On a real server, both lead to a `/dev/dm-N` node. In this lab, without udev, LVM makes `/dev/mapper/vgoffice-web` the device node itself and `/dev/vgoffice/web` a link to it, as Task 3's `ls -l` shows.

<details class="deeper"><summary>Going deeper: the rival that gave up its own driver</summary>

In 2002 there was another volume manager for Linux, the Enterprise Volume Management System, with a kernel driver of its own. When it became clear that the driver wouldn't be accepted into the kernel, the team changed direction.

Their announcement names one design problem they expected to keep coming back: the driver searched the disks for volumes from inside the kernel. The search could move out into ordinary programs. But then, they wrote, their driver would be hard to tell apart from the device mapper, because both would do very similar work. So they decided to rework their tools to use the drivers the kernel already had ([announcement, LWN, November 2002](https://lwn.net/Articles/14714/)).

</details>

## Part 1 — Physical volumes

### The idea

Before LVM uses a disk, it marks it. `pvcreate` writes a small LVM label near the start of the disk, and leaves room after it for LVM's records, the **metadata**: which groups and volumes exist and which extents each uses. The rest of the disk is cut into extents later, once the PV joins a group.

The label is how LVM recognizes the disk later. It carries a unique identifier, and LVM goes by that, not by the disk's name in the device folder. So if you plug in another disk and the names shift by one letter, LVM still knows which disk is which ([LVM HOWTO §4.1.10](https://tldp.org/HOWTO/LVM-HOWTO/lvm2faq.html)).

A whole disk can be a PV without a partition table. Many administrators still partition first, so that other tools see the disk is in use. This lab uses whole disks.

### See it

```show
title: "What pvcreate writes"
text: "Step through pvcreate on two disks: a label, a little room for LVM's records, and the rest for extents."
simplifies: "The label and the metadata area take 1 MiB at the start of each disk by default; sizes are not to scale."
stage:
  nodes:
    sdb: {at: [80, 60], icon: "💾", label: "/dev/sdb 1 GiB"}
    sdc: {at: [80, 200], icon: "💾", label: "/dev/sdc 1 GiB"}
    pvs: {at: [360, 130], icon: "⌨", label: "pvs"}
  links:
    - sdb-pvs
    - sdc-pvs
tables:
  "physical volumes":
    columns: [PV, VG, size]
    rows: []
simulate:
  - caption: "pvcreate /dev/sdb: an LVM label in the first sectors, then room for metadata. The disk is now a PV, in no group yet."
    tables: {"physical volumes": {set: [["/dev/sdb", "(none)", "1 GiB"]]}}
  - caption: "pvcreate /dev/sdc: the same on the second disk."
    tables: {"physical volumes": {set: [["/dev/sdb", "(none)", "1 GiB"], ["/dev/sdc", "(none)", "1 GiB"]]}}
  - caption: "pvs scans the disks it can see for LVM labels and lists what it found: two PVs, both in no group yet. Part 2 pools them."
    send: [{from: sdb, to: pvs, label: "label", color: "#2b8a3e"}, {from: sdc, to: pvs, label: "label", color: "#2b8a3e", at: 0.3}]
```

**Predict.** After `pvcreate`, which column of `pvs` will still be empty, and why?

**Task 1.** Make `/dev/sdb` and `/dev/sdc` physical volumes, and list them:

```bash on:srv1
pvcreate /dev/sdb /dev/sdc
pvs
```

- `pvcreate /dev/sdb /dev/sdc` writes the LVM label on each disk named. It takes one or more disks or partitions.
- `pvs` lists every PV LVM can find, one per line.

```text
root@srv1:~# pvcreate /dev/sdb /dev/sdc
  Physical volume "/dev/sdb" successfully created.
  Physical volume "/dev/sdc" successfully created.
root@srv1:~# pvs
  PV         VG Fmt  Attr PSize PFree
  /dev/sdb      lvm2 ---  1.00g 1.00g
  /dev/sdc      lvm2 ---  1.00g 1.00g
```

### What happened

`pvs` lists both disks. Read across a line:

| Column | Value | Meaning |
|---|---|---|
| `PV` | `/dev/sdb` | the physical volume |
| `VG` | (empty) | the group it belongs to: none yet, which answers the Predict |
| `Fmt` | `lvm2` | the format of LVM's metadata |
| `Attr` | `---` | attribute flags; the first becomes `a` (allocatable) once the PV is in a group and can hand out extents |
| `PSize` | `1.00g` | the PV's size (`g` means GiB) |
| `PFree` | `1.00g` | how much of it no LV uses yet |

LVM found the disks by scanning every block device it can see. In `srv1` those are only the lab's disks.

```quiz
question: "pvs lists /dev/sdb and /dev/sdc with an empty VG column. What can you do with them yet?"
choices:
  - text: "Nothing but add them to a volume group: a PV gives extents only once it is in a group"
    correct: true
    why: "pvcreate writes the LVM label; extents are cut and handed out by the group (vgcreate, vgextend)."
  - text: "Make a logical volume on one of them with lvcreate"
    why: "lvcreate takes a volume group as its argument, never a lone PV."
  - text: "Mount them: a PV is a file system"
    why: "A PV holds LVM's label and records, not a file system; mount would find nothing to mount."
```

## Part 2 — A volume group

### The idea

Now the two PVs become one pool. `vgcreate NAME PV...` makes the group. It chooses an **extent size**, 4 MiB unless told otherwise, and cuts every PV into extents of that size. LVs are always made of whole extents. `vgdisplay` calls them **physical extents** (`PE`) and shows the extent size, how many there are and how many are free.

### See it

```show
title: "vgcreate: two disks, one pool"
text: "Step through Task 2: vgcreate cuts both disks (physical volumes, PVs) into 4 MiB pieces (extents) and pools them in one volume group (VG)."
simplifies: "LVM records the group on every PV in it; the records are not drawn. The per-PV counts are from pvs in a throwaway run of this lab (PE 255 each)."
scene:
  type: tree
  from: "storage-lvm-volumes README, Task 2 (vgs, vgdisplay); pvs in a throwaway run, LVM2 on pyite/linux"
  nodes:
    - {id: vg, label: vgoffice, hidden: true}
    - {id: sdb, parent: vg, label: "disk /dev/sdb (PV)", hidden: true}
    - {id: sdc, parent: vg, label: "disk /dev/sdc (PV)", hidden: true}
simulate:
  - caption: "vgcreate vgoffice /dev/sdb /dev/sdc: the group's name first, then the two disks (PVs) that go in it."
    add: [vg, sdb, sdc]
    mark: {vg: {text: "2 disks, 0 volumes", tone: info}}
  - caption: "vgcreate picks the extent size, 4 MiB by default (PE Size 4.00 MiB). Each 1 GiB disk, less LVM's records at its start, holds 255 whole extents."
    mark: {sdb: "255 extents", sdc: "255 extents"}
  - caption: "The group is one pool: Total PE 510, Free PE 510, 1.99 GiB. A volume (LV) can take extents from either disk."
    mark: {vg: {text: "510 extents free", tone: ok}}
```

**Predict.** Each disk is 1 GiB and the extent size will be 4 MiB. Will `vgdisplay` count 512 extents, or fewer?

**Task 2.** Make the volume group `vgoffice` from both PVs, and look at it:

```bash on:srv1
vgcreate vgoffice /dev/sdb /dev/sdc
vgs
vgdisplay vgoffice | grep -E "PE Size|Total PE|Free  PE|VG Size"
```

- `vgcreate vgoffice /dev/sdb /dev/sdc`: the group's name first, then the PVs to put in it.
- `vgs` lists every group, one per line.
- `vgdisplay vgoffice` prints a long report on the group; `grep -E` keeps only the four lines whose names match the pattern (`|` means "or"). Note the two spaces in `Free  PE`, as `vgdisplay` prints it.

```text
root@srv1:~# vgcreate vgoffice /dev/sdb /dev/sdc
  Volume group "vgoffice" successfully created
root@srv1:~# vgs
  VG       #PV #LV #SN Attr   VSize VFree
  vgoffice   2   0   0 wz--n- 1.99g 1.99g
root@srv1:~# vgdisplay vgoffice | grep -E "PE Size|Total PE|Free  PE|VG Size"
  VG Size               1.99 GiB
  PE Size               4.00 MiB
  Total PE              510
  Free  PE / Size       510 / 1.99 GiB
```

### What happened

`vgs` shows the new group: `#PV` 2 physical volumes, `#LV` 0 logical volumes and `#SN` 0 snapshots so far, a size (`VSize`) of 1.99 GiB, and all of it free (`VFree`).

The answer to the Predict is fewer: 510, not 512. The arithmetic:

- Each 1 GiB PV gives 255 extents of 4 MiB, which is 1020 MiB. The rest of its space holds LVM's label and metadata at the start, and only whole extents count.
- Two PVs give 510 extents: 510 × 4 MiB = 2040 MiB, which `vgs` prints as 1.99 GiB.

So each disk gives up a little space for the convenience of whole pieces. In the lesson's own reasoning, that loss doesn't grow with the disk: it is LVM's own area plus, at most, part of one extent. On a disk of several terabytes you would never notice it.

<details class="deeper"><summary>Going deeper: the Attr columns</summary>

`vgs` prints `wz--n-` under `Attr`, one letter per position (vgs(8)): `w` the group is writeable, `z` it is resizeable (PVs can be added or removed), `-` not exported, `-` not partial (no PV is missing), `n` its allocation policy is `normal` (lab `storage-lvm-extend` explains policies), `-` not clustered or shared. After `vgcreate`, `pvs` shows `a--` for each PV: `a`, allocatable.

</details>

```quiz
question: "Each 1 GiB PV gives 255 extents of 4 MiB, not 256. Where did the other 4 MiB go?"
choices:
  - text: "LVM keeps the start of each PV for its label and metadata, and only whole extents fit in what is left"
    correct: true
    why: "The metadata area takes 1 MiB at the start by default (Part 3's dmsetup table starts the LV at sector 2048); 1023 MiB holds 255 whole 4 MiB extents."
  - text: "It is reserved for root, like ext4's 5%"
    why: "There is no reserve in LVM; the 5% is something mke2fs does inside a file system."
  - text: "It holds the volume group's backup in /etc/lvm/backup"
    why: "That backup is a text file on the root file system, not space on the PV."
```

```quiz
question: "How do you see how much space vgoffice has left for new or bigger LVs?"
choices:
  - text: "vgs, the VFree column (or vgdisplay's Free  PE / Size)"
    correct: true
    why: "Free space belongs to the group, not to any one disk; vgs sums it over all its PVs."
  - text: "df -h"
    why: "df reports mounted file systems; space in the group that no LV uses yet isn't mounted anywhere."
  - text: "lsblk"
    why: "lsblk shows devices and their sizes, not the free extents inside a volume group."
```

## Part 3 — A logical volume

### The idea

Now the website gets its volume. `lvcreate -n NAME -L SIZE VG` takes enough free extents from the pool for the size you ask, and device-mapper turns them into one block device, `/dev/VG/NAME`. From then on it behaves like a partition: you put a file system on it with `mkfs`.

### See it

```show
title: "An LV is a table of extents"
text: "Step through Task 3: lvcreate takes 100 extents from the pool, and the kernel's mapping table (device-mapper) maps the volume's sectors onto /dev/sdb."
simplifies: "One piece, as in this lab; a volume (LV) can be a table of many pieces on several disks (lab storage-lvm-extend)."
scene:
  type: table
  from: "storage-lvm-volumes README, Task 3 (lvs, dmsetup table, ls -l /dev/mapper)"
  refs: {"dmsetup table vgoffice-web": {device: "lvs PE ranges"}}
tables:
  "lvs PE ranges":
    columns: [device, PV, PE Ranges]
    rows: []
  "dmsetup table vgoffice-web":
    columns: [start, length, target, device, offset]
    rows: []
simulate:
  - caption: "lvcreate -L 400M: 400 MiB of 4 MiB extents is 100. LVM takes extents 0 to 99 of /dev/sdb, the first free ones."
    tables: {"lvs PE ranges": {set: [["7:0", /dev/sdb, "/dev/sdb:0-99"]]}}
  - caption: "The kernel's mapper (device-mapper) gets a one-line table: the volume's sectors 0 on, 819200 of them (400 MiB), map straight across (linear) onto device 7:0, /dev/sdb."
    tables: {"dmsetup table vgoffice-web": {set: [["0", "819200", linear, "7:0", "2048"]]}}
    mark: {"dmsetup table vgoffice-web": {"0": {device: info}}}
  - caption: "The offset 2048 is in sectors: the extents start 1 MiB into the disk, after LVM's label and metadata."
    mark: {"dmsetup table vgoffice-web": {"0": {offset: warn}}}
  - caption: "The result is one block device, 252:0, /dev/mapper/vgoffice-web. mkfs.ext4 sees an ordinary 400 MiB disk."
    mark: {"dmsetup table vgoffice-web": {"0": ok}}
```

**Predict.** `web` will need 400 MiB of 4 MiB extents. How many extents, and which of the two disks do you expect them on?

**Task 3.** Make a 400 MiB LV `web` in `vgoffice`, with an ext4 file system labeled `web`:

```bash on:srv1
lvcreate -n web -L 400M vgoffice
mkfs.ext4 -q -L web /dev/vgoffice/web
lvs -o lv_name,lv_size,devices,seg_pe_ranges
ls -l /dev/vgoffice/ /dev/mapper/
dmsetup table vgoffice-web
```

| Command | What it does |
|---|---|
| `lvcreate -n web -L 400M vgoffice` | makes an LV: `-n web` its name, `-L 400M` its size, `vgoffice` the group to take extents from. |
| `mkfs.ext4 -q -L web /dev/vgoffice/web` | writes an ext4 file system on the LV. `-q` keeps it quiet; `-L web` gives the file system the label `web`. |
| `lvs -o lv_name,lv_size,devices,seg_pe_ranges` | lists LVs with the columns you choose (`-o`): name, size, the PV and first extent each piece starts at, and the range of extents. |
| `ls -l /dev/vgoffice/ /dev/mapper/` | shows the LV's two names in `/dev`. |
| `dmsetup table vgoffice-web` | prints the device-mapper table behind the LV. |

```text
root@srv1:~# lvcreate -n web -L 400M vgoffice
  Logical volume "web" created.
root@srv1:~# mkfs.ext4 -q -L web /dev/vgoffice/web
root@srv1:~# lvs -o lv_name,lv_size,devices,seg_pe_ranges
  LV   LSize   Devices     PE Ranges
  web  400.00m /dev/sdb(0) /dev/sdb:0-99
root@srv1:~# ls -l /dev/vgoffice/ /dev/mapper/
/dev/mapper/:
crw------- 1 root root  10, 236 Dec 16 04:30 control
brw-rw---- 1 root disk 252,   0 Dec 16 04:30 vgoffice-web

/dev/vgoffice/:
lrwxrwxrwx 1 root root 24 Dec 16 04:30 web -> /dev/mapper/vgoffice-web
root@srv1:~# dmsetup table vgoffice-web
0 819200 linear 7:0 2048
```

### What happened

The answer to the Predict: 400 MiB ÷ 4 MiB = 100 extents, all on `/dev/sdb`. `lvs` says so twice: `Devices` `/dev/sdb(0)` means "on `/dev/sdb`, starting at extent 0", and `PE Ranges` `/dev/sdb:0-99` lists extents 0 to 99.

`ls -l` shows the two names. In `/dev/mapper/`, `vgoffice-web` is a block device (the `b` at the start) with the numbers `252, 0`: the device-mapper device itself. The first is the major number, which says what class of device it is, and the second is the minor number, which picks one device in that class ([makedev(3)](https://man7.org/linux/man-pages/man3/makedev.3.html)).

`control` is device-mapper's own, not an LV. In `/dev/vgoffice/`, `web` is a link (`l`) pointing to `/dev/mapper/vgoffice-web`.

`dmsetup table` prints one line for the one piece, `0 819200 linear 7:0 2048`:

| Field | Value | Meaning |
|---|---|---|
| start | `0` | the LV's first sector covered by this line |
| length | `819200` | how many sectors: 819200 × 512 bytes = 400 MiB |
| target | `linear` | map the range straight onto another device, in one piece |
| device | `7:0` | the device's major and minor numbers: `/dev/sdb` (`ls -l /dev/sdb` shows `7, 0`) |
| offset | `2048` | start at sector 2048 of `/dev/sdb`, which is 1 MiB in |

The first 1 MiB of the disk holds LVM's label and metadata, which is why the extents start after it.

This one line is also why LVM is flexible (the lesson's own reasoning). To grow the volume, LVM only has to make the line longer or add another one below it. Nothing that is already mapped moves. The kernel's documentation calls this linear mapping the basic building block of logical volume managers ([dm-linear](https://docs.kernel.org/admin-guide/device-mapper/linear.html)).

```quiz
question: "dmsetup table vgoffice-web prints `0 819200 linear 7:0 2048`. What does it say?"
choices:
  - text: "The LV's 819200 sectors (400 MiB) map in one piece onto device 7:0, /dev/sdb, starting at its sector 2048"
    correct: true
    why: "A linear target maps a range of the LV onto a range of another device: start, length, target, device, offset."
  - text: "The LV is 2048 sectors long, on loop device 7"
    why: "2048 is the offset into /dev/sdb; 819200 sectors of 512 bytes is the LV's length, 400 MiB."
  - text: "The LV is copied to /dev/sdb at sector 2048"
    why: "Nothing is copied: device-mapper sends each read and write of the LV to that place on /dev/sdb."
```

```quiz
question: "Why does this lab's volume group need a name no other lab uses?"
choices:
  - text: "Device-mapper names belong to the kernel, and every lab container on the VM shares one kernel"
    correct: true
    why: "LVM names the device vgoffice-web after the group; two labs with the same group name would try to make the same device-mapper name."
  - text: "LVM refuses two groups with one name anywhere on the network"
    why: "LVM knows nothing of other machines; the clash is inside the VM's one kernel."
  - text: "The name is written into the disk's partition table"
    why: "These PVs are whole disks with no partition table; the group's name is in LVM's own metadata on each PV."
```

## Part 4 — Mounting the volume from fstab

### The idea

The volume needs a place in the folder tree, and a line in `/etc/fstab` so it comes back after every boot. Series `storage-disks` named partitions in fstab by universally unique identifier (UUID), because kernel names such as `sdb1` can change when disks are added. An LV's name is different: you chose it, and it doesn't change when disks are added. So fstab can name it by its path, `/dev/vgoffice/web`, as well as by UUID.

Of the LV's two names, the first is the one to write down. The manual page says that the names in the mapper folder are intended only for internal use, and that their exact format might change between releases. Scripts and other software should use the form with the group and the volume as separate parts ([lvm(8), Valid names](https://manpages.debian.org/trixie/lvm2/lvm.8.en.html)).

### See it

```show
title: "From fstab to the website's files"
text: "Step through mount -a finding the LV: the fstab path leads through the /dev link to the device-mapper device and down to the disk."
simplifies: "On a real server, udev makes the links in /dev and they lead to a /dev/dm-N node; here LVM makes them itself."
stage:
  nodes:
    fstab: {at: [60, 130], icon: "📄", label: "fstab line"}
    link: {at: [250, 40], icon: "🔗", label: "/dev/vgoffice/web"}
    dm: {at: [250, 220], kind: server, label: "/dev/mapper/vgoffice-web"}
    sdb: {at: [460, 130], icon: "💾", label: "/dev/sdb"}
  links:
    - fstab-link
    - link-dm
    - dm-sdb
tables:
  "findmnt /srv/web":
    columns: [field, value]
    rows: []
simulate:
  - caption: "mount -a reads the line /dev/vgoffice/web /srv/web ext4."
    send: [{from: fstab, to: link, label: "path", color: "#1c7ed6"}]
  - caption: "The path is a link to the device-mapper device, block device 252, 0."
    send: [{from: link, to: dm, label: "symlink", color: "#1c7ed6"}]
  - caption: "The file system is mounted. findmnt names the source by its device-mapper name, and every read of /srv/web goes through the device-mapper table to the disk."
    send: [{from: dm, to: sdb, label: "linear map", color: "#2b8a3e"}]
    tables: {"findmnt /srv/web": {set: [[SOURCE, "/dev/mapper/vgoffice-web"], [FSTYPE, ext4]]}}
```

**Predict.** fstab will say `/dev/vgoffice/web`. Which name will `findmnt` print as the source?

**Task 4.** Mount the LV on `/srv/web` from fstab:

```bash on:srv1
mkdir -p /srv/web
echo "/dev/vgoffice/web  /srv/web  ext4  defaults  0 2" >> /etc/fstab
mount -a
findmnt /srv/web
df -h /srv/web
```

| Command | What it does |
|---|---|
| `mkdir -p /srv/web` | makes the mount point; `-p` makes missing parent folders and doesn't complain if it exists. |
| `echo "..." >> /etc/fstab` | adds a line with the six fields: what (`/dev/vgoffice/web`), where (`/srv/web`), type (`ext4`), options (`defaults`), dump flag `0`, and check order `2` (check at boot, after the root file system). |
| `mount -a` | mounts every fstab line that isn't mounted yet. |
| `findmnt /srv/web` | shows what is mounted there. |
| `df -h /srv/web` | shows the file system's size and use; `-h` in units like `M` (MiB). |

```text
root@srv1:~# mkdir -p /srv/web
root@srv1:~# echo "/dev/vgoffice/web  /srv/web  ext4  defaults  0 2" >> /etc/fstab
root@srv1:~# mount -a
root@srv1:~# findmnt /srv/web
TARGET   SOURCE                   FSTYPE OPTIONS
/srv/web /dev/mapper/vgoffice-web ext4   rw,relatime
root@srv1:~# df -h /srv/web
Filesystem                Size  Used Avail Use% Mounted on
/dev/mapper/vgoffice-web  365M  114K  341M   1% /srv/web
```

### What happened

`findmnt` shows the mount: `TARGET` the mount point, `SOURCE` the device, `FSTYPE` ext4, and `OPTIONS` `rw,relatime`: read-write, with `relatime`, mount(8)'s default way of updating access times. The answer to the Predict: the source is the device-mapper name, `/dev/mapper/vgoffice-web`, whichever link was used to mount it.

`df` shows 365M, not 400. ext4 keeps part of the volume for its own tables and its journal, so the file system offers less than the LV holds. `Avail` (341M) is smaller again than `Size` minus `Used`, because ext4 also keeps 5% of its blocks for root by default. The website now has a volume of its own, mounted at boot; `storage-lvm-extend` grows it.

```quiz
question: "The LV is 400 MiB, but df shows 365M. Why?"
choices:
  - text: "The file system's own tables, the journal and the 5% reserved for root come off the top"
    correct: true
    why: "df reports the file system's view: its size minus its own metadata. Avail is smaller again by the reserved blocks."
  - text: "LVM keeps 35 MiB of every LV for snapshots"
    why: "LVM reserves nothing inside an LV; snapshots take their own extents from the group."
  - text: "df counts in powers of ten"
    why: "-h prints powers of 1024 (M is MiB); -H would print powers of ten."
```

## Summary

- A partition is one fixed slice of one disk. LVM cuts disks into equal extents and pools them, so a volume can take any free extents, on any disk in the group.
- LVM has three layers: physical volumes say which disks it may use, a volume group says which disks belong together, and a logical volume says how much space one use gets.
- You pooled two 1 GiB disks into the group vgoffice. It has 510 extents of 4 MiB, not 512, because LVM keeps the start of each disk and counts only whole extents.
- You cut a 400 MiB volume from the pool: 100 extents, all on the first disk.
- Device-mapper turns those extents into one block device. Its table had a single line, which maps the volume straight onto the disk from 1 MiB in.
- Name a volume in fstab by its group and volume path. That name doesn't change when disks are added, and the names in the mapper folder are meant for internal use.
- LVM pools space and doesn't protect it. A volume that spans two disks is lost if either one fails.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Logical Volume Manager (LVM) | The tools that pool disks and cut volumes from the pool | Scenario, One pool instead of fixed slices |
| Extent | One of the small, equal pieces that LVM cuts disks into, 4 MiB by default | One pool instead of fixed slices, Part 2 |
| Physical volume (PV) | A disk or partition with an LVM label, ready to be cut into extents | Three layers, Part 1 |
| Volume group (VG) | The pool: the extents of one or more physical volumes | Three layers, Part 2 |
| Logical volume (LV) | A set of extents from the pool, used like a partition | Three layers, Part 3 |
| Device-mapper | The part of the kernel that builds a block device out of pieces of others | Device-mapper: how an LV becomes a disk |
| Mapping table | The list that says which sectors of a device-mapper device are where on which disk | Device-mapper: how an LV becomes a disk, Part 3 |
| Linear target | A table line that maps a range straight onto another device, in one piece | Part 3 |
| LVM label | The mark near the start of a disk by which LVM recognizes a physical volume | Part 1 |
| Metadata | LVM's own records: which groups and volumes exist and which extents each uses | Part 1 |

## Verify

```console
labctl check storage-lvm-volumes
```

The **Checks** panel runs the same checks.

## Security lens

- An LV on two disks is lost if either disk fails: LVM pools space, it doesn't protect it. Use mirrored LVs, or a redundant array of independent disks (RAID) underneath, for data that matters.
- Keep a copy of LVM's records: `vgcfgbackup` writes them to `/etc/lvm/backup`, and every change is archived in `/etc/lvm/archive`. They let you rebuild a group's layout after a mistake.
- Those copies are a map, not the land. They say which extents belonged to which volume, and hold none of the data in the volumes ([vgcfgbackup(8)](https://manpages.debian.org/trixie/lvm2/vgcfgbackup.8.en.html)). You still need a real backup of the files.
- `pvcreate` on the wrong disk destroys what is on it. Prove the disk first, as in `storage-disks-partitions`.

## Further consideration

1. Why would you still put a partition table on a disk before making it a PV?
2. You make an LV of 401 MiB in a group with 4 MiB extents. How big is it really, and why?

## Reference

- [lvm(8)](https://man7.org/linux/man-pages/man8/lvm.8.html): physical volumes, volume groups, logical volumes and extents (Concepts)
- [pvcreate(8)](https://man7.org/linux/man-pages/man8/pvcreate.8.html), [vgcreate(8)](https://man7.org/linux/man-pages/man8/vgcreate.8.html) and [lvcreate(8)](https://man7.org/linux/man-pages/man8/lvcreate.8.html): the label and metadata area, the default 4 MiB extent size, `-n` and `-L` (Parts 1 to 3)
- [pvs(8)](https://man7.org/linux/man-pages/man8/pvs.8.html), [vgs(8)](https://man7.org/linux/man-pages/man8/vgs.8.html), [lvs(8)](https://man7.org/linux/man-pages/man8/lvs.8.html) and [vgdisplay(8)](https://man7.org/linux/man-pages/man8/vgdisplay.8.html): the reports, their columns and Attr letters, and `-o` (Parts 1 to 3)
- [dmsetup(8)](https://man7.org/linux/man-pages/man8/dmsetup.8.html): `ls` and `table`, the `linear` target (Concepts, Part 3)
- [makedev(3)](https://man7.org/linux/man-pages/man3/makedev.3.html): major and minor device numbers (Part 3)
- [lvm.conf(5)](https://man7.org/linux/man-pages/man5/lvm.conf.5.html): `udev_sync` and `udev_rules` (What's real here)
- [mke2fs(8)](https://man7.org/linux/man-pages/man8/mke2fs.8.html): `-q`, `-L`, and the 5% of blocks reserved for root (Parts 3 and 4)
- [fstab(5)](https://man7.org/linux/man-pages/man5/fstab.5.html), [mount(8)](https://man7.org/linux/man-pages/man8/mount.8.html) and [findmnt(8)](https://man7.org/linux/man-pages/man8/findmnt.8.html): the six fields, `mount -a`, the columns (Part 4)
- [mkdir(1)](https://man7.org/linux/man-pages/man1/mkdir.1.html): `-p`; [df(1)](https://man7.org/linux/man-pages/man1/df.1.html): the columns and `-h` (Part 4)
- [vgcfgbackup(8)](https://man7.org/linux/man-pages/man8/vgcfgbackup.8.html): `/etc/lvm/backup` and `/etc/lvm/archive` (Security lens)
- Measured on `srv1`: every output above (all Parts)
- [LVM 1.0.8 README](https://ftp.gwdg.de/pub/linux/misc/lvm/1.0/README), Heinz Mauelshagen's LVM: its author, and its driver in the stock kernel since Linux 2.3.47 (Introduction)
- [LVM HOWTO §2.2](https://tldp.org/HOWTO/LVM-HOWTO/benefitsoflvmsmall.html), The Linux Documentation Project: the story of Joe and Jane (Introduction)
- [LVM HOWTO §4.1.10](https://tldp.org/HOWTO/LVM-HOWTO/lvm2faq.html), The Linux Documentation Project: PVs are recognized by their identifier, not their device name (Part 1)
- [vgcreate(8), Debian 9](https://manpages.debian.org/stretch/lvm2/vgcreate.8.en.html): the older format's limit of 65534 extents, and what many extents cost (Concepts)
- [Device-mapper Resource Page](https://sourceware.org/dm/), sourceware.org: required by LVM2, not used by the original LVM (Introduction, Concepts)
- [Announcement by the Enterprise Volume Management System team](https://lwn.net/Articles/14714/), LWN.net, November 2002: why another volume manager gave up its kernel driver (Concepts)
- [dm-linear](https://docs.kernel.org/admin-guide/device-mapper/linear.html), Linux kernel documentation: the linear target as the basic building block (Part 3)
- [lvm(8), Debian 13](https://manpages.debian.org/trixie/lvm2/lvm.8.en.html), section on valid names: which of the two device names to use (Part 4)
- [Debian installation guide, partitioning](https://www.debian.org/releases/trixie/amd64/ch06s03.en.html#di-partition): LVM among the guided choices (Introduction)
- [vgcfgbackup(8), Debian 13](https://manpages.debian.org/trixie/lvm2/vgcfgbackup.8.en.html): the backup files don't contain the data of the LVs (Security lens)
