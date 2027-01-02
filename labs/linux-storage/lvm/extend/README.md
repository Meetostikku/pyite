# Growing volumes and adding disks

## Introduction

**What it is and the problem it solves.** `storage-lvm-volumes` tells where the Logical Volume Manager (LVM) came from and why it exists: partitions make you guess on day one how big everything will get, and LVM lets you change your mind later. This lab does the changing. A volume and the file system on it are two separate layers, so growing means two steps: LVM gives the volume more extents, and the file system is then told to use them. Both can happen while the volume is mounted and in use.

**Why a pool pays off.** When a disk joins the pool, its space has no owner yet. You can hold it back until you know which volume needs it most, and nobody's files have to move. The LVM HOWTO lists these among LVM's main benefits for systems with many disks ([LVM HOWTO §2.3](https://tldp.org/HOWTO/LVM-HOWTO/benefitsoflvmlarge.html)).

**Where this lab fits.** It is lab 2 of the series `storage-lvm`. It starts from the pool and volume of `storage-lvm-volumes`, and `storage-lvm-snapshots` then takes snapshots of the grown volume.

## Before you start

- `storage-lvm-volumes`: physical volumes, volume groups, logical volumes and their reports; extents, the fixed-size pieces (4 MiB here) that the Logical Volume Manager (LVM) hands out; and device-mapper, the kernel layer that joins them into a volume.
- From the series on disks and file systems: making ext4 and XFS, mounting, and the six fields of an fstab line.

## Scenario

The office website on `srv1` is filling its volume, and the logs need a volume of their own, bigger than what is left in the pool. With partitions, either would mean moving data around, or a new disk with a new mount point. With the Logical Volume Manager (LVM), three things happen instead. The website's volume grows while the site stays up. The third disk joins the pool in two commands. And the logs volume takes space wherever the pool has it.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

Open a terminal on `srv1` from the topology; you are `root`. The volumes are as `storage-lvm-volumes` left them: the volume group (VG) `vgoffice` on the physical volumes (PVs) `/dev/sdb` and `/dev/sdc`, with the 400 MiB logical volume (LV) `web` mounted on `/srv/web`. `/dev/sdd` is still empty.

> **What's real here.** As in `storage-lvm-volumes`: `srv1` is a container on the lab's virtual machine (VM), and the LVM, ext4 and XFS tools are the real Debian ones. Each 1 GiB "disk" is an image file in the VM, attached as a loop device (a kernel feature that makes a file look like a disk). On a real server the disks are physical disks or a cloud server's virtual disks, and LVM treats them the same. One thing this lab can't show: what happens to a volume when a real disk fails. The Security lens and the quiz in Part 3 reason it through instead.

## Concepts for this lab

### Two things grow: the volume and the file system

Think of an LV as a plot of land and the file system as the house's floor plan. Buying the plot next door (growing the LV) doesn't change the plan: the house still only uses the old ground until someone redraws it. A file system likewise knows only the size it was made with. So growing takes two steps: grow the LV, then tell the file system to use the new space.

| File system | Grow while mounted | Shrink |
|---|---|---|
| ext4 | `resize2fs DEVICE` | only unmounted, `resize2fs DEVICE SIZE` |
| XFS | `xfs_growfs MOUNTPOINT` | only in limited cases; plan as grow-only |

`lvextend -r` does both steps: it grows the LV, then runs the right tool for the file system on it. Without `-r`, `lvs` shows the new size, and `df` still shows the old one until you run the tool yourself.

Why doesn't the file system notice by itself? The manuals don't give a reason; this is the lesson's own reasoning. The two layers know nothing about each other. To LVM, an LV is a row of blocks that could hold ext4, XFS, a database or swap space. To the file system, the LV is simply a disk, and an ordinary disk never grows. Keeping them apart lets you put any file system on any volume. The price is that somebody has to pass the message on.

Growing and shrinking look like mirror images, but they aren't. New space arrives at the end and is empty, so the file system only has to add it to its records. ext4 even prepares for this. When it is made, it leaves spare room for a longer list of block groups, the sections it divides the disk into. By default that allows it to grow to 1024 times its first size ([ext4(5), Debian 13](https://manpages.debian.org/trixie/e2fsprogs/ext4.5.en.html), feature resize_inode).

Shrinking has to empty the end first. Every file and every record that lives there must move, and everything that points to it must be corrected. It is the difference between adding a floor to a building and removing one that people live on.

The order of the steps turns around too. When you grow, the LV goes first, because a file system can't be larger than the device it is on. When you shrink, the file system goes first, for the same reason.

### Where the extents come from

A volume group is a pool of extents from all its PVs. When an LV grows, or a new one is made, LVM has to pick which free extents to use. The rules it follows are its **allocation policy**. The default, `normal`, may use free extents on any PV, next to each other or not.

So an LV can be made of pieces on several disks. You can read where each piece lives with `lvs -o +devices`. To choose the disks yourself, name the PVs at the end of `lvcreate` or `lvextend`: only their free extents are then used.

You might name the disks when a group mixes fast and slow ones and a volume should stay on the fast ones, or when you want a volume to depend on as few disks as possible.

If the pool doesn't have enough free extents, the command fails and changes nothing. Adding a disk to the pool is two commands: `pvcreate` on the disk, then `vgextend VG PV`.

<details class="deeper"><summary>Going deeper: what lvm(8) promises about placement</summary>

lvm(8), in its ALLOCATION section, says the tools try each policy in turn. They start with the strictest, `contiguous` (every new extent right after the previous one), and end with the LV's or group's own policy, `normal` by default. Under each they take as much as they can. The main rule of `normal` is to keep the parallel parts of an LV, the legs of a mirror or the stripes of a striped LV, on different PVs.

Which free areas LVM prefers beyond that, lvm(8) doesn't document, and it warns that this may change. So don't predict the layout: read it with `lvs -o +devices`.

</details>

## Part 1 — Growing a mounted volume

### The idea

The website keeps running while its volume grows by 200 MiB. ext4 can grow while mounted, and `lvextend -r` grows the LV and the file system in one command.

### See it

```show
title: "lvextend -r: the volume, then the file system"
text: "Step through Task 1: LVM grows the volume, then runs resize2fs so ext4 grows into it, while /srv/web stays mounted."
simplifies: "lvextend's output is cut into its steps; resize2fs's empty line is left out, and one line over 100 characters is broken in two."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "storage-lvm-extend README, Task 1 (LVM2, e2fsprogs 1.47.2)"}
simulate:
  - caption: "Before: the file system on web is 365M, a little less than the 400 MiB volume (LV), because ext4 keeps space for its own records."
    run:
      cmd: df -h /srv/web
      out: |
        Filesystem                Size  Used Avail Use% Mounted on
        /dev/mapper/vgoffice-web  365M  114K  341M   1% /srv/web
      hl: {365M: info}
  - caption: "lvextend first looks at what is on the LV, then adds 50 extents of 4 MiB: 100 extents become 150."
    run:
      cmd: lvextend -r -L +200M vgoffice/web
      out: |2
          File system ext4 found on vgoffice/web mounted at /srv/web.
          Size of logical volume vgoffice/web changed from 400.00 MiB (100 extents) to
          600.00 MiB (150 extents).
      hl: {"(150 extents)": ok}
  - caption: "-r then runs resize2fs on the mounted file system: on-line resizing, 614400 blocks of 1 KiB, 600 MiB."
    run:
      out: |2
          Extending file system ext4 to 600.00 MiB (629145600 bytes) on vgoffice/web...
        resize2fs /dev/vgoffice/web
        resize2fs 1.47.2 (1-Jan-2025)
        Filesystem at /dev/vgoffice/web is mounted on /srv/web; on-line resizing required
        old_desc_blocks = 4, new_desc_blocks = 5
        The filesystem on /dev/vgoffice/web is now 614400 (1k) blocks long.
        resize2fs done
          Extended file system ext4 on vgoffice/web.
          Logical volume vgoffice/web successfully resized.
      hl: {"614400 (1k) blocks": ok, "on-line resizing required": info}
  - caption: "After: df shows 553M, about 188M more. The site never stopped, and no file was moved."
    run:
      cmd: df -h /srv/web
      out: |
        Filesystem                Size  Used Avail Use% Mounted on
        /dev/mapper/vgoffice-web  553M  114K  520M   1% /srv/web
      hl: {553M: ok}
```

**Predict.** `df -h /srv/web` shows 365M now. What will it show after the LV grows by 200 MiB with `-r`, and what would it show without `-r`?

**Task 1.** Grow `vgoffice/web` and its file system by 200 MiB, and compare before and after:

```bash on:srv1
df -h /srv/web
lvextend -r -L +200M vgoffice/web
df -h /srv/web
```

- `df -h /srv/web`: the file system's size and use, before and after.
- `lvextend -r -L +200M vgoffice/web`: grow an LV. `-L +200M` means "add 200 MiB" (without the `+`, `-L 200M` would mean "make it 200 MiB in total"). `-r` (long form `--resizefs`) then resizes the file system. `vgoffice/web` names the LV as group/volume.

```text
root@srv1:~# df -h /srv/web
Filesystem                Size  Used Avail Use% Mounted on
/dev/mapper/vgoffice-web  365M  114K  341M   1% /srv/web
root@srv1:~# lvextend -r -L +200M vgoffice/web
  File system ext4 found on vgoffice/web mounted at /srv/web.
  Size of logical volume vgoffice/web changed from 400.00 MiB (100 extents) to 600.00 MiB (150 extents).
  Extending file system ext4 to 600.00 MiB (629145600 bytes) on vgoffice/web...
resize2fs /dev/vgoffice/web
resize2fs 1.47.2 (1-Jan-2025)
Filesystem at /dev/vgoffice/web is mounted on /srv/web; on-line resizing required
old_desc_blocks = 4, new_desc_blocks = 5
The filesystem on /dev/vgoffice/web is now 614400 (1k) blocks long.

resize2fs done
  Extended file system ext4 on vgoffice/web.
  Logical volume vgoffice/web successfully resized.
root@srv1:~# df -h /srv/web
Filesystem                Size  Used Avail Use% Mounted on
/dev/mapper/vgoffice-web  553M  114K  520M   1% /srv/web
```

### What happened

`lvextend` reports each step in order:

1. `File system ext4 found ... mounted at /srv/web`: it looked at what is on the LV, to know which tool to run.
2. `changed from 400.00 MiB (100 extents) to 600.00 MiB (150 extents)`: it added 50 extents of 4 MiB, 200 MiB.
3. The lines from `resize2fs /dev/vgoffice/web` to `resize2fs done` are the tool's own report. "on-line resizing required" means the file system is mounted, so it grew in place. The line that matters is `614400 (1k) blocks`: 614400 blocks of 1 KiB is 600 MiB, the LV's new size.
4. `successfully resized`: both layers are done.

The answer to the Predict: `df` grew from 365M to 553M. That is about 188 MiB more, a little under 200, because ext4 keeps part of the new space for its own tables too. Without `-r`, `df` would still say 365M. The files on `/srv/web` were never moved: the new extents were added at the end of the LV.

Compare this with doing the same on a plain partition. There you delete the partition and create it again, larger, with exactly the same starting point. The resize2fs manual warns that if the start is wrong, you may lose the entire file system ([resize2fs(8)](https://manpages.debian.org/trixie/e2fsprogs/resize2fs.8.en.html)). And it only works if the space after the partition is free. LVM removes both worries, because the volume's beginning never moves and its new space can come from anywhere in the pool.

### Measure it

In the **Viewer**'s **Experiments** tab, each **▶ Run** writes a file to `/srv/web` as its own unit, `pyite-fill`, holds it eight seconds and deletes it; the chart shows `df`'s use of `/srv/web` each second. Before Task 1, run it with 300 MiB and pin it, then with 400 MiB. After Task 1, run both again. The **Live** panel also shows each disk's tree, from `/dev/sdb` up to `/srv/web`: watch `/dev/sdd` there through Parts 2 and 3.

```quiz
question: "lvs says web is 600 MiB, df says /srv/web is still about 365M. What happened?"
choices:
  - text: "The LV grew but the file system wasn't told: run resize2fs (ext4) or xfs_growfs (XFS), or use lvextend -r next time"
    correct: true
    why: "A file system knows only the size it was made with; lvextend without -r grows the block device only (lvextend(8))."
  - text: "df caches sizes until the next mount"
    why: "df asks the mounted file system each time; the file system really is still the old size."
  - text: "The new extents are still being copied"
    why: "lvextend copies nothing: it adds extents to the end of the LV's table at once."
```

```quiz
question: "While web grew online, a user was uploading files to /srv/web. What did they notice?"
choices:
  - text: "Nothing: ext4 grows while mounted, and the existing files were never moved"
    correct: true
    why: "resize2fs did an 'on-line resizing' of the mounted file system, and lvextend added the new extents at the end of the LV."
  - text: "The upload failed while the file system was unmounted for resize2fs"
    why: "-r didn't unmount anything; growing ext4 works mounted. Only shrinking needs it unmounted."
  - text: "The site went read-only until the resize finished"
    why: "resize2fs(8) grows a mounted file system in place; it stays mounted read-write while it grows."
```

## Part 2 — Adding a disk to the group

### The idea

The logs need 1.5 GiB. After Part 1 the group has less than that free. What does LVM do with a request bigger than the pool? It refuses it whole, without changing anything. The fix is to make the pool bigger: the third disk joins.

### Try it first

**Predict.** `vgs` will show under 1.41 GiB free, and you will ask for 1.5 GiB. Will `lvcreate` make a smaller LV, or something else?

Ask for too much on purpose, and read the answer:

```bash on:srv1
vgs
lvcreate -n logs -L 1.5G vgoffice
```

```text
root@srv1:~# vgs
  VG       #PV #LV #SN Attr   VSize VFree
  vgoffice   2   1   0 wz--n- 1.99g <1.41g
root@srv1:~# lvcreate -n logs -L 1.5G vgoffice
  Volume group "vgoffice" has insufficient free space (360 extents): 384 required.
```

The numbers add up. 1.5 GiB is 1536 MiB, which is 384 extents of 4 MiB. The group has 510 extents, and `web` now uses 150, so 360 are free: 1440 MiB, which `vgs` prints as `<1.41g` (just under 1.41 GiB). 360 is less than 384, so `lvcreate` refused and made nothing. That answers the Predict.

A flat refusal is the helpful answer here, in the lesson's own judgment. A volume a little smaller than you asked for would look like success, and a script would carry on with it until the space ran out some night. An error leaves you exactly where you started, with the two numbers you need.

Notice that LVM argues in extents, not in GiB. The sizes in its reports are rounded, so they can mislead you at the edge. The LVM HOWTO describes a group that reports 1.87 gigabytes free and still refuses a request for that size, because the real figure was slightly lower. When you want exactly what is left, count extents ([LVM HOWTO §4.1.11](https://tldp.org/HOWTO/LVM-HOWTO/lvm2faq.html)).

### See it

```show
title: "vgextend: a disk joins the pool"
text: "Step through adding /dev/sdd: it becomes a PV, then its extents join vgoffice's free space."
simplifies: "Free space is drawn per disk; LVM sees one pool."
stage:
  nodes:
    sdb: {at: [60, 40], icon: "💾", label: "/dev/sdb"}
    sdc: {at: [60, 130], icon: "💾", label: "/dev/sdc"}
    sdd: {at: [60, 220], icon: "💾", label: "/dev/sdd"}
    vg: {at: [340, 130], icon: "🧺", label: "vgoffice"}
  links:
    - sdb-vg
    - sdc-vg
    - sdd-vg
tables:
  "vgoffice":
    columns: [PVs, free]
    rows: []
simulate:
  - caption: "Before: two PVs, and 360 extents free, less than the 384 that 1.5 GiB needs. lvcreate -L 1.5G is refused."
    tables: {"vgoffice": {set: [["sdb, sdc", "360 extents (<1.41 GiB)"]]}}
  - caption: "pvcreate /dev/sdd labels the disk. vgextend vgoffice /dev/sdd adds its 255 extents to the pool: 615 free, enough for the logs volume in Part 3."
    send: [{from: sdd, to: vg, label: "vgextend", color: "#1c7ed6"}]
    tables: {"vgoffice": {set: [["sdb, sdc, sdd", "615 extents (2.40 GiB)"]]}}
```

**Task 2.** Make `/dev/sdd` a PV and add it to `vgoffice`:

```bash on:srv1
pvcreate /dev/sdd
vgextend vgoffice /dev/sdd
vgs
pvs
```

- `pvcreate /dev/sdd` writes the LVM label on the new disk, as in `storage-lvm-volumes`.
- `vgextend vgoffice /dev/sdd` adds that PV to the group: the group first, then the PVs to add.
- `vgs` and `pvs` show the group and each disk afterwards.

```text
root@srv1:~# pvcreate /dev/sdd
  Physical volume "/dev/sdd" successfully created.
root@srv1:~# vgextend vgoffice /dev/sdd
  Volume group "vgoffice" successfully extended
root@srv1:~# vgs
  VG       #PV #LV #SN Attr   VSize  VFree
  vgoffice   3   1   0 wz--n- <2.99g 2.40g
root@srv1:~# pvs
  PV         VG       Fmt  Attr PSize    PFree
  /dev/sdb   vgoffice lvm2 a--  1020.00m  420.00m
  /dev/sdc   vgoffice lvm2 a--  1020.00m 1020.00m
  /dev/sdd   vgoffice lvm2 a--  1020.00m 1020.00m
```

### What happened

`vgs` now counts 3 PVs. The group's size and free space grew by the new disk's 255 extents:

- Size: 3 × 255 = 765 extents, 3060 MiB, printed as `<2.99g`.
- Free: 105 + 255 + 255 = 615 extents, 2460 MiB, printed as `2.40g`.

`pvs` shows where the free space is. `/dev/sdb` has 420 MiB free (105 extents), because `web`'s 150 extents are on it. `/dev/sdc` and `/dev/sdd` are entirely free (1020 MiB, 255 extents each). Nothing already on `/dev/sdb` or `/dev/sdc` changed.

The new space has no owner yet, and that is useful. You can hold it back until you know which volume needs it most, instead of deciding on the day the disk arrives. The LVM HOWTO lists this among the main benefits for systems with many disks, along with not having to move people's files around when a disk is added ([LVM HOWTO §2.3](https://tldp.org/HOWTO/LVM-HOWTO/benefitsoflvmlarge.html)).

```quiz
question: "lvcreate -L 1.5G failed with 'insufficient free space (360 extents): 384 required'. What did it change?"
choices:
  - text: "Nothing: the group and its LVs are as they were"
    correct: true
    why: "LVM checks the free extents before it allocates; a request it can't fill is refused whole, as vgs run after it shows."
  - text: "It made logs with the 360 extents it had"
    why: "lvcreate never gives you less than you asked for with -L; it refuses."
  - text: "It took the 360 extents and waits for more"
    why: "There is no waiting allocation: the command ended, and VFree is unchanged."
```

```quiz
question: "vgextend added /dev/sdd. What happened to the data on web?"
choices:
  - text: "Nothing: it stays on /dev/sdb; the group only gained 255 free extents"
    correct: true
    why: "pvs shows /dev/sdb's free space unchanged after vgextend; existing LVs are not moved or spread out."
  - text: "LVM spread web across the three disks to balance them"
    why: "LVM never moves extents by itself; pvmove does that, when you run it."
  - text: "web grew by the size of the new disk"
    why: "New extents are free space in the group; an LV grows only with lvextend."
```

## Part 3 — A volume across disks

### The idea

No single disk has 384 free extents, but the group has. So `lvcreate` builds the LV from pieces on several disks, and device-mapper joins them end to end into one device. The file system on it sees one 1.5 GiB disk.

### See it

```show
title: "One LV, pieces on several disks"
text: "Step through lvcreate placing 384 extents where the pool has room, and what each disk holds afterwards."
simplifies: "Not to scale: each column is a range of extents, its numbers on top; an empty cell is free space. The split is the one LVM chose in this lab's runs; the normal policy doesn't promise it (lvm(8))."
scene:
  type: lanes
  from: "storage-lvm-extend, lvs -o +seg_pe_ranges and pvs in a throwaway run (LVM2 on pyite/linux)"
  lanes: [{sdb: /dev/sdb}, {sdc: /dev/sdc}, {sdd: /dev/sdd}]
  slots: [{a: "extents 0-128"}, {b: "extents 129-149"}, {c: "extents 150-254"}]
  items:
    - {id: web, lane: sdb, at: a, span: 2, text: "web 0-149"}
    - {id: freeb, lane: sdb, at: c, text: free 105}
    - {id: logc, lane: sdc, at: a, span: 3, text: "logs 0-254", hidden: true}
    - {id: logd, lane: sdd, at: a, text: "logs 0-128", hidden: true}
    - {id: freed2, lane: sdd, at: b, span: 2, text: free 126, hidden: true}
simulate:
  - caption: "Before: web fills extents 0-149 of /dev/sdb. 105 free on /dev/sdb, 255 on each new disk. lvcreate -L 1.5G needs 384 extents: no single disk has that many."
    mark: {freeb: muted}
  - caption: "In this lab's run LVM took all 255 extents of /dev/sdc for logs, and none of the 105 on /dev/sdb."
    add: [logc]
    mark: {logc: {text: "logs 0-254", tone: info}}
  - caption: "The other 129 come from /dev/sdd, extents 0-128: 255 + 129 = 384. The kernel's mapper (device-mapper) joins the two pieces end to end, so logs now depends on both disks."
    add: [logd, freed2]
    mark: {logd: {text: "logs 0-128", tone: info}, freed2: muted}
```

**Predict.** No disk has 384 free extents: `/dev/sdb` has 105, `/dev/sdc` and `/dev/sdd` 255 each. From which disks will `logs` be made? (The Concepts section says how much of this lvm(8) promises.)

**Task 3.** Make the 1.5 GiB LV `logs`, with XFS labeled `logs`, mounted on `/srv/logs` from fstab, and see where it lives:

```bash on:srv1
lvcreate -n logs -L 1.5G vgoffice
mkfs.xfs -q -L logs /dev/vgoffice/logs
mkdir -p /srv/logs
echo "/dev/vgoffice/logs  /srv/logs  xfs  defaults  0 2" >> /etc/fstab
mount -a
lvs -o lv_name,lv_size,devices vgoffice
pvs
```

| Command | What it does |
|---|---|
| `lvcreate -n logs -L 1.5G vgoffice` | the same request that failed in Part 2; now the pool has room. |
| `mkfs.xfs -q -L logs /dev/vgoffice/logs` | writes an XFS file system on the LV: `-q` quiet, `-L logs` its label. |
| `mkdir -p /srv/logs` | makes the mount point. |
| `echo "..." >> /etc/fstab` | adds the fstab line: the LV, its mount point, type `xfs`, `defaults`, dump flag `0`, check order `2`. |
| `mount -a` | mounts every fstab line not mounted yet. |
| `lvs -o lv_name,lv_size,devices vgoffice` | lists the group's LVs with name, size, and the PV each piece is on. |
| `pvs` | shows each disk's free space afterwards. |

```text
root@srv1:~# lvcreate -n logs -L 1.5G vgoffice
root@srv1:~# mkfs.xfs -q -L logs /dev/vgoffice/logs
root@srv1:~# mkdir -p /srv/logs
root@srv1:~# echo "/dev/vgoffice/logs  /srv/logs  xfs  defaults  0 2" >> /etc/fstab
root@srv1:~# mount -a
root@srv1:~# lvs -o lv_name,lv_size,devices vgoffice
  LV   LSize   Devices
  logs   1.50g /dev/sdc(0)
  logs   1.50g /dev/sdd(0)
  web  600.00m /dev/sdb(0)
root@srv1:~# pvs
  PV         VG       Fmt  Attr PSize    PFree
  /dev/sdb   vgoffice lvm2 a--  1020.00m 420.00m
  /dev/sdc   vgoffice lvm2 a--  1020.00m      0
  /dev/sdd   vgoffice lvm2 a--  1020.00m 504.00m
```

### What happened

`lvs` lists `logs` twice, once per piece: one starts at extent 0 of `/dev/sdc`, the other at extent 0 of `/dev/sdd`. `web` is still in one piece on `/dev/sdb`. `pvs` confirms the split:

- `/dev/sdc` has `0` free: `logs` took all 255 of its extents.
- `/dev/sdd` has 504 MiB free, 126 extents, so `logs` took 129 of its 255.
- `/dev/sdb` still has its 420 MiB: `logs` took none of it.
- 255 + 129 = 384 extents, the 1.5 GiB asked for.

`dmsetup table vgoffice-logs` shows the two `linear` pieces. That has a cost: the LV now depends on both disks.

Think of old holiday lights wired in a row: when one bulb burns out, the whole string goes dark. Each disk you add to a volume like this is one more thing that can break it. Joining pieces end to end gives you space, and only space. Protection against a failed disk is a separate choice, and it costs extra disk space for the second copy.

The `normal` policy allowed any of the three disks; this placement is what LVM chose in this lab's runs, not a rule lvm(8) promises. Had you wanted `logs` on the two new disks only, `lvcreate -n logs -L 1.5G vgoffice /dev/sdc /dev/sdd` names them.

XFS grows too, with `lvextend -r`, which runs `xfs_growfs` (`data blocks changed from 393216 to 418816` after `+100M` in a run of this lab).

Shrinking is another matter. XFS divides its space into independent slices called allocation groups, and the xfs_growfs manual page says that only making the last group smaller, without removing it, is implemented ([xfs_growfs(8)](https://man7.org/linux/man-pages/man8/xfs_growfs.8.html)). So plan XFS volumes small and grow them.

```quiz
question: "logs is made of all of /dev/sdc and part of /dev/sdd. /dev/sdd fails. What is left of logs?"
choices:
  - text: "Nothing usable: the file system is spread over both pieces, and half of it is gone"
    correct: true
    why: "A linear LV joins the pieces end to end with no copy; XFS on it loses whatever was on /dev/sdd, metadata included. That is the Security lens's point."
  - text: "The files that were on /dev/sdc, which LVM still serves"
    why: "LVM knows nothing of files; XFS spreads its own structures over the whole device, so the remains can't be mounted as they are."
  - text: "All of it: LVM keeps a copy on another PV"
    why: "Only a mirrored LV (lvcreate --type raid1) keeps a copy. A normal LV has one."
```

```quiz
question: "Why can't you shrink the logs volume to half its size?"
choices:
  - text: "It holds XFS, which can grow but can give back at most a part of its last allocation group"
    correct: true
    why: "xfs_growfs(8): only shrinking the last allocation group, without removing it, is implemented. To get to half, you copy the data off and make a new, smaller file system."
  - text: "An LV that spans disks can't shrink"
    why: "lvreduce can shrink any linear LV; the limit is the file system on it."
  - text: "It can, with lvreduce -r, like ext4"
    why: "lvreduce -r would need XFS to shrink first, and it can't shrink that far."
```

## Summary

- Growing storage on LVM means growing two things: the logical volume, and then the file system on it. A file system knows only its own size until it is told to grow.
- One option of the extend command does both steps. You used it to grow the website's volume by 200 MiB while the site stayed mounted.
- When you grow, the volume goes first. When you shrink, the file system goes first, because it can't be larger than the device it is on.
- A request for more extents than the group has free is refused whole, and nothing changes. Count in extents when you are near the limit, because the sizes in the reports are rounded.
- A new disk joins the pool in two commands. Existing volumes don't move, and the new space belongs to nobody until you hand it out.
- A volume can be made of pieces on several disks. The logs volume took 255 extents from one disk and 129 from another.
- A volume that spans disks depends on all of them. Joining pieces adds space, not protection.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Extent | The fixed-size piece in which LVM hands out space; 4 MiB in this lab | Where the extents come from |
| Allocation policy | The rules LVM follows when it picks free extents | Where the extents come from |
| Contiguous policy | The strictest rule: every new extent right after the previous one | Where the extents come from |
| Normal policy | The default: free extents on any physical volume, next to each other or not | Where the extents come from |
| Online resizing | Growing a file system while it is mounted | Part 1 |
| Extending a group | Adding a new physical volume, and its free extents, to a volume group | Part 2 |
| Linear volume | A volume whose pieces are joined end to end, with no second copy | Part 3 |

## Verify

```console
labctl check storage-lvm-extend
```

The **Checks** panel runs the same checks.

## Security lens

- An LV that spans disks is lost when any of them fails. Pooling space adds disks you depend on; back up, or mirror (`lvcreate --type raid1`), what matters.
- Shrinking is where data is lost: a volume made smaller than its file system cuts the end off. For ext4, shrink the file system first, unmounted (`lvreduce -r` does it in the right order); for XFS, don't.
- A full file system is a denial of service. Watch `df` and `vgs` and grow before it is full, not after.

## Further consideration

1. You ran `lvextend -L +200M` without `-r`. How do you notice, and how do you finish the job?
2. A disk in the group must be replaced. Which LVM command moves the extents off it while the volumes stay in use?

## Reference

- [lvextend(8)](https://man7.org/linux/man-pages/man8/lvextend.8.html): `-L +SIZE`, `-r` (`--resizefs`), which runs the file system's resize tool (Part 1)
- [resize2fs(8)](https://man7.org/linux/man-pages/man8/resize2fs.8.html): growing ext4 online, shrinking only offline (Concepts)
- [xfs_growfs(8)](https://man7.org/linux/man-pages/man8/xfs_growfs.8.html), and its [Debian 13 version](https://manpages.debian.org/trixie/xfsprogs/xfs_growfs.8.en.html): XFS grows while mounted; the page describes expanding, and its size option mentions shrinking only with limits (Concepts, Part 3)
- [vgextend(8)](https://man7.org/linux/man-pages/man8/vgextend.8.html) and [pvcreate(8)](https://man7.org/linux/man-pages/man8/pvcreate.8.html): adding a disk (Part 2)
- [lvcreate(8)](https://man7.org/linux/man-pages/man8/lvcreate.8.html): naming the PVs to allocate from, `--type raid1` (Part 3, Security lens)
- [mkfs.xfs(8)](https://man7.org/linux/man-pages/man8/mkfs.xfs.8.html): `-q` and `-L` (Part 3)
- [head(1)](https://manpages.debian.org/trixie/coreutils/head.1.en.html): `-c` with the suffix `M` (MiB), used by the Experiments tab's write (Part 1)
- [lsblk(8)](https://manpages.debian.org/trixie/util-linux/lsblk.8.en.html): the device tree the Live panel shows (Part 1)
- [lvm(8)](https://man7.org/linux/man-pages/man8/lvm.8.html), section ALLOCATION: the policies tried in turn from `contiguous` to `normal`, what `normal` forbids, and that other layout details aren't guaranteed (Concepts, Part 3)
- [lvreduce(8)](https://man7.org/linux/man-pages/man8/lvreduce.8.html) and [pvmove(8)](https://man7.org/linux/man-pages/man8/pvmove.8.html): shrinking with `-r`, and moving extents off a disk (Security lens, Further consideration)
- Measured on `srv1`: every output above, and `lvcreate -n t -L 8M vgoffice /dev/sdb` placing `t` on `/dev/sdb` only (all Parts)
- [ext4(5), Debian 13](https://manpages.debian.org/trixie/e2fsprogs/ext4.5.en.html) (feature resize_inode) and [Layout, ext4 documentation](https://docs.kernel.org/filesystems/ext4/blockgroup.html): the space reserved for growth, by default up to 1024 times the original size (Concepts)
- [resize2fs(8), Debian 13](https://manpages.debian.org/trixie/e2fsprogs/resize2fs.8.en.html): the file system never larger than its partition, and the danger of recreating a partition (Concepts, Part 1)
- [LVM HOWTO §4.1.11](https://tldp.org/HOWTO/LVM-HOWTO/lvm2faq.html), The Linux Documentation Project: rounded sizes and extent counts (Part 2)
- [LVM HOWTO §2.3](https://tldp.org/HOWTO/LVM-HOWTO/benefitsoflvmlarge.html), The Linux Documentation Project: holding space back, and adding disks without moving files (Introduction, Part 2)
