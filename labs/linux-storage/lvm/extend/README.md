# Growing volumes and adding disks

## Before you start

- `storage-lvm-volumes`: physical volumes, volume groups, logical volumes and their reports.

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
| XFS | `xfs_growfs MOUNTPOINT` | never |

`lvextend -r` does both steps: it grows the LV, then runs the right tool for the file system on it. Without `-r`, `lvs` shows the new size, and `df` still shows the old one until you run the tool yourself.

### Where the extents come from

A volume group is a pool of extents from all its PVs. When an LV grows, or a new one is made, LVM has to pick which free extents to use. The rules it follows are its **allocation policy**. The default, `normal`, may use free extents on any PV, next to each other or not.

So an LV can be made of pieces on several disks. You can read where each piece lives with `lvs -o +devices`. To choose the disks yourself, name the PVs at the end of `lvcreate` or `lvextend`: only their free extents are then used.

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
text: "Step through growing web by 200 MiB while it is mounted: LVM adds extents, then resize2fs tells ext4 to use them."
simplifies: "resize2fs also adds the block groups and inode tables of the new space; that is folded into its step. The sizes are of the device each layer spans: df shows a little less, because ext4 keeps some space for its own records."
stage:
  nodes:
    vg: {at: [60, 130], icon: "🧺", label: "vgoffice free extents"}
    lv: {at: [280, 130], icon: "💽", label: "LV web"}
    fs: {at: [500, 130], icon: "📂", label: "ext4 on /srv/web"}
  links:
    - vg-lv
    - lv-fs
tables:
  "size":
    columns: [layer, "size (MiB)"]
    rows: []
simulate:
  - caption: "Before: the LV is 400 MiB, and the ext4 file system spans all of it."
    tables: {"size": {set: [[LV, "400"], ["file system", "400"]]}}
  - caption: "lvextend takes 50 free extents of 4 MiB from the pool and adds them to the end of web's table. The file system doesn't know yet: it still spans 400 MiB."
    send: [{from: vg, to: lv, label: "+50 extents", color: "#1c7ed6"}]
    tables: {"size": {set: [[LV, "600"], ["file system", "400"]]}}
  - caption: "-r then runs resize2fs on the mounted file system, which grows into the new space. Both layers are 600 MiB, and the site never stopped."
    send: [{from: lv, to: fs, label: "resize2fs", color: "#2b8a3e"}]
    tables: {"size": {set: [[LV, "600"], ["file system", "600"]]}}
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
text: "Step through lvcreate placing 1.5 GiB where the pool has room."
simplifies: "The split shown is the one measured in this lab; lvs -o +devices shows yours."
stage:
  nodes:
    sdc: {at: [60, 60], icon: "💾", label: "/dev/sdc"}
    sdd: {at: [60, 200], icon: "💾", label: "/dev/sdd"}
    lv: {at: [340, 130], icon: "💽", label: "LV logs 1.5 GiB"}
  links:
    - sdc-lv
    - sdd-lv
tables:
  "logs is made of":
    columns: [piece, from]
    rows: []
simulate:
  - caption: "384 extents are needed. In this lab's runs LVM took all 255 of /dev/sdc and none of the 105 free on /dev/sdb."
    send: [{from: sdc, to: lv, label: "255 extents", color: "#1c7ed6"}]
    tables: {"logs is made of": {set: [["1", "all of /dev/sdc"]]}}
  - caption: "The other 129 come from /dev/sdd (255 + 129 = 384). device-mapper joins the pieces end to end; XFS sees one 1.5 GiB device, which now depends on both disks."
    send: [{from: sdd, to: lv, label: "129 extents", color: "#1c7ed6"}]
    tables: {"logs is made of": {set: [["1", "all of /dev/sdc"], ["2", "129 extents of /dev/sdd"]]}}
```

**Predict.** No disk has 384 free extents: `/dev/sdb` has 105, `/dev/sdc` and `/dev/sdd` 255 each. From which disks will `logs` be made? (The Concepts section says how much of this lvm(8) promises.)

**Task 3.** Make the 1.5 GiB LV `logs`, with XFS labelled `logs`, mounted on `/srv/logs` from fstab, and see where it lives:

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

The `normal` policy allowed any of the three disks; this placement is what LVM chose in this lab's runs, not a rule lvm(8) promises. Had you wanted `logs` on the two new disks only, `lvcreate -n logs -L 1.5G vgoffice /dev/sdc /dev/sdd` names them.

XFS grows too, with `lvextend -r`, which runs `xfs_growfs` (`data blocks changed from 393216 to 418816` after `+100M` in a run of this lab), but XFS can't shrink. Plan XFS volumes small and grow them.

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
question: "Why can't you shrink the logs volume?"
choices:
  - text: "It holds XFS, which can grow but never shrink"
    correct: true
    why: "xfs_growfs(8) only grows. To make it smaller you copy the data off and make a new, smaller file system."
  - text: "An LV that spans disks can't shrink"
    why: "lvreduce can shrink any linear LV; the limit is the file system on it."
  - text: "It can, with lvreduce -r, like ext4"
    why: "lvreduce -r would need XFS to shrink first, which it can't."
```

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
- [xfs_growfs(8)](https://man7.org/linux/man-pages/man8/xfs_growfs.8.html): XFS grows while mounted and can't shrink (Concepts, Part 3)
- [vgextend(8)](https://man7.org/linux/man-pages/man8/vgextend.8.html) and [pvcreate(8)](https://man7.org/linux/man-pages/man8/pvcreate.8.html): adding a disk (Part 2)
- [lvcreate(8)](https://man7.org/linux/man-pages/man8/lvcreate.8.html): naming the PVs to allocate from, `--type raid1` (Part 3, Security lens)
- [mkfs.xfs(8)](https://man7.org/linux/man-pages/man8/mkfs.xfs.8.html): `-q` and `-L` (Part 3)
- [lvm(8)](https://man7.org/linux/man-pages/man8/lvm.8.html), section ALLOCATION: the policies tried in turn from `contiguous` to `normal`, what `normal` forbids, and that other layout details aren't guaranteed (Concepts, Part 3)
- [lvreduce(8)](https://man7.org/linux/man-pages/man8/lvreduce.8.html) and [pvmove(8)](https://man7.org/linux/man-pages/man8/pvmove.8.html): shrinking with `-r`, and moving extents off a disk (Security lens, Further consideration)
- Measured on `srv1`: every output above, and `lvcreate -n t -L 8M vgoffice /dev/sdb` placing `t` on `/dev/sdb` only (all Parts)
