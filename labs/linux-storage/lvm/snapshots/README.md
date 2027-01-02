# Snapshots

## Introduction

**What it is and the problem it solves.** `storage-lvm-volumes` tells where the Logical Volume Manager (LVM) came from: one pool of disks, with volumes cut from it. A **snapshot** is one more thing that pool can give you: a second volume that shows the first as it was at one moment. The problem it solves is the moment itself. Copying a whole volume takes time, and a live website keeps changing while you copy, so the end of the copy shows a later moment than the start. Stopping the site would fix that, but then nobody can use it. A snapshot is made in an instant and lets the site run on.

**Where it's used.** The LVM HOWTO names backups as the typical use: the backup program reads the frozen picture while the live volume keeps changing ([LVM HOWTO §3.8](https://tldp.org/HOWTO/LVM-HOWTO/snapshotintro.html)). This lab uses one as a way back from a risky change.

**Where this lab fits.** It is lab 3, the last, of the series `storage-lvm`, on the volumes that `storage-lvm-volumes` made and `storage-lvm-extend` grew. The module then turns to disks that fail, in the reading `storage-reading-raid`.

## Before you start

- `storage-lvm-volumes`: physical volumes, the volume group `vgoffice`, and the `web` volume mounted from fstab.
- `storage-lvm-extend`: growing volumes, and the third disk joining the group.
- From those two labs: extents, and device-mapper with its tables, which Part 1 reads again.
- The file systems lab of the disks series: labels, universally unique identifiers (UUIDs), and the superblock, the record that describes a whole file system.

## Scenario

Tonight the web team changes the office website on `srv1`. If the change goes wrong, they want yesterday's site back within minutes.

The Logical Volume Manager (LVM) can give them that with a **snapshot** of the website's logical volume (LV). A snapshot is taken in an instant. It keeps the volume as it was at that moment, and you can read it while the live site changes. If the change was a mistake, you merge the snapshot back, and the volume returns to how it was. In this lab you take a snapshot, read the old site from it, watch it fill up, and roll back.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

`srv1` is a lab container that runs systemd as its first process, as a real server does. Open a terminal on it from the topology; you are `root`. The volumes are as lab 2 of this series (growing volumes) left them: the volume group (VG) `vgoffice` on three disks, `web` (600 MiB, ext4) on `/srv/web` and `logs` (1.5 GiB, XFS) on `/srv/logs`.

> **What's real here.** LVM, device-mapper (the kernel feature LVM builds volumes with) and the file systems are the real Debian 13 programs and the real Linux kernel code. Three things stand in for a real server:
>
> - **The disks.** `srv1`'s three 1 GiB "disks", `/dev/sdb`, `/dev/sdc` and `/dev/sdd`, are image files in the lab virtual machine (VM), each attached as a **loop device**, a kernel device that makes a file look like a disk. In the `dmsetup` output of Task 1 you'll see them as device `7:0`: major number 7 is the loop driver. A real server's disks are physical drives or a VM's virtual disks; LVM treats them the same way.
> - **The kernel.** A container has no kernel of its own. It uses the lab VM's, shared with every other lab container. A container also can't load kernel modules. LVM's snapshots need the kernel's `dm_snapshot` module, so the lab VM loads it when it starts. On a real server LVM works with that server's own kernel.
> - **udev makes no device files here.** On a real server, udev makes the `/dev/vgoffice/...` links as LVM switches volumes on. In a lab container udev makes no device files, so the lab's image sets LVM to make its own device nodes (lab 1 explains how). The commands are the same either way.
>
> What a snapshot does, and every output in this lab, is what a real server gives. Only speeds would differ, and this lab measures none.

## Concepts for this lab

### Copy on write

Picture a photocopy of a notebook that you only make page by page, just before someone writes on a page. Until then, "the copy" of an untouched page is simply the page itself.

A snapshot works like that. When it is made, it copies nothing. It starts as an empty area of its own, the size you give it, plus a table of what it holds. The volume it was taken of is called its **origin**.

From then on, the first time any block of the origin is about to be overwritten, device-mapper first copies the old block into the snapshot's area. This is **copy on write**. The piece it copies each time has a fixed size and is called a **chunk**; Part 1 shows how big it is here.

Reading the snapshot gives the copied block where there is one. Where there isn't, it gives the origin's block, which hasn't changed since. So the snapshot always reads as the origin did at the moment it was taken.

Why go to this trouble instead of copying the volume? A full copy takes time, and the site keeps changing while you make it, so the end of the copy shows a later moment than the beginning. You could stop the site first, but then nobody can use it. A snapshot catches a single moment and lets the site run on. The LVM HOWTO names backups as the typical use: the backup program reads the frozen picture while the live volume keeps changing ([LVM HOWTO §3.8](https://tldp.org/HOWTO/LVM-HOWTO/snapshotintro.html)).

The bargain is that you pay later instead of now. Making the snapshot costs almost nothing, and each block costs something only if it changes.

### How big a snapshot needs to be

A snapshot only holds the blocks that changed, so it can be much smaller than its origin. The size you give it is a guess at how much will change while you keep it.

If more blocks change than its area can hold, it is full, and it becomes **invalid**: its picture of the past is lost. `lvs` shows how full a snapshot is in its `Data%` column.

How do you make a good guess? Think about how much will be written, not how big the volume is. The manual page says that 20% of the origin is often enough, and that a size of 100% of the origin gives room for all of it ([lvcreate(8)](https://manpages.debian.org/trixie/lvm2/lvcreate.8.en.html)). Only the first change to a block counts. Writing the same block ten times costs one copy, while writing to ten different blocks costs ten.

### What a snapshot is not

A snapshot lives in the same VG, on the same disks, as its origin. A failed disk takes both. So a snapshot is a way back from a bad change, not a backup.

It also costs something while it exists. Every first write to a block of the origin becomes two writes: copy the old block, then write the new one.

The cost adds up if you keep several. The old data is saved in the area of every snapshot of the volume, not once for all of them ([device-mapper snapshot documentation](https://docs.kernel.org/admin-guide/device-mapper/snapshot.html)). A row of daily snapshots of this kind would make the live volume pay again for each one.

The primer, `storage-primer`, places LVM in the stack of disks, volumes and file systems; lab 1 of this series explains volume groups, extents and device-mapper.

## Part 1 — Taking a snapshot

### The idea

You'll take a snapshot of `web` just before the risky change. First write the site's current page, so there is something to compare later. Then the command:

`lvcreate -s -n websnap -L 200M vgoffice/web`

| Part | Meaning |
|---|---|
| `lvcreate` | make a new LV |
| `-s` | make it a snapshot (copy on write) |
| `-n websnap` | name it `websnap` |
| `-L 200M` | give it 200 MiB of room for copied blocks |
| `vgoffice/web` | the origin: VG `vgoffice`, LV `web` |

### See it

```show
title: "Copy on write"
text: "Step through one block of the origin being changed after the snapshot was taken."
simplifies: "One block is drawn; device-mapper works in chunks of several blocks."
stage:
  nodes:
    w: {at: [60, 130], icon: "⌨", label: "write to web"}
    origin: {at: [290, 40], icon: "💽", label: "origin web"}
    snap: {at: [290, 220], icon: "📸", label: "websnap's area"}
    r: {at: [520, 220], icon: "👀", label: "read websnap"}
  links:
    - w-origin
    - origin-snap
    - snap-r
    - origin-r
tables:
  "block 7":
    columns: [where, holds]
    rows: []
simulate:
  - caption: "The snapshot is taken and its area is empty. Block 7 of web holds the page text 9 to 5."
    tables: {"block 7": {set: [[origin, "9 to 5"], [snapshot area, "(nothing)"]]}}
  - caption: "A write of closed to block 7 arrives. Before it lands, device-mapper copies the old block into the snapshot's area."
    send: [{from: w, to: origin, label: "write", color: "#e8590c"}, {from: origin, to: snap, label: "copy old block", color: "#1c7ed6", at: 0.3}]
    tables: {"block 7": {set: [[origin, "closed"], [snapshot area, "9 to 5"]]}}
  - caption: "Reading websnap's block 7 now gives the saved copy, 9 to 5. A block never written since is read straight from the origin."
    send: [{from: snap, to: r, label: "block 7: 9 to 5", color: "#2b8a3e"}, {from: origin, to: r, label: "unchanged block", color: "#2b8a3e", at: 0.3}]
  - caption: "So websnap reads exactly as web did when it was taken, while holding only the one block that changed."
```

**Predict.** `websnap` gets 200 MiB of room, for a 600 MiB volume. Right after `lvcreate`, how full will `lvs` say it is?

**Task 1.** Write the opening hours into the site, then take a 200 MiB snapshot `websnap` of `web`:

```bash on:srv1
echo "Opening hours: 9 to 5" > /srv/web/index.html
lvcreate -s -n websnap -L 200M vgoffice/web
lvs -o lv_name,lv_attr,lv_size,origin,data_percent vgoffice
dmsetup table | grep vgoffice-web
```

The two commands after `lvcreate` look at the result:

- `lvs -o ...` lists the LVs of `vgoffice` with only the columns named: name, attributes, size, origin, and `data_percent` (shown as `Data%`), how full a snapshot is.
- `dmsetup table` prints the device-mapper table of every device-mapper device. `grep vgoffice-web` keeps the lines for `web` and the devices whose names start with it.

```text
root@srv1:~# echo "Opening hours: 9 to 5" > /srv/web/index.html
root@srv1:~# lvcreate -s -n websnap -L 200M vgoffice/web
  Logical volume "websnap" created.
root@srv1:~# lvs -o lv_name,lv_attr,lv_size,origin,data_percent vgoffice
  LV      Attr       LSize   Origin Data%
  logs    -wi-ao----  <1.60g
  web     owi-aos--- 600.00m
  websnap swi-a-s--- 200.00m web    0.01
root@srv1:~# dmsetup table | grep vgoffice-web
vgoffice-web: 0 1228800 snapshot-origin 252:2
vgoffice-web-real: 0 1228800 linear 7:0 2048
vgoffice-websnap: 0 1228800 snapshot 252:2 252:3 P 8
vgoffice-websnap-cow: 0 409600 linear 7:0 1230848
```

### What happened

**The `lvs` lines.** `websnap` lists `web` as its `Origin`, and its `Data%` is 0.01: almost nothing has been copied, because nothing has changed yet. In the `Attr` column, each letter position means one thing (lvs(8)):

| Position | In `web` | In `websnap` | Meaning |
|---|---|---|---|
| 1st | `o` | `s` | volume type: `o` origin, `s` snapshot (`-` plain volume, as `logs`) |
| 5th | `a` | `a` | state: `a` active; Part 3 shows another value |
| 6th | `o` | `-` | `o`: the device is open, here because `web` is mounted |

(`logs` shows `<1.60g`, not 1.5 GiB, because in that run it had been grown by 100 MiB in lab 2.)

**The device-mapper lines.** Each line is a device name, then its first sector and its length in sectors (512 bytes each), then the kind of mapping and its arguments. Read from the bottom up:

- `vgoffice-websnap-cow` is 409600 sectors, 200 MiB: the snapshot's area for copied blocks ("cow" is copy on write). It is a `linear` piece of device `7:0`, from sector 1230848.
- `vgoffice-web-real` is 1228800 sectors, 600 MiB: the real blocks of `web`, on `7:0` from sector 2048. They end at sector 2048 + 1228800 = 1230848, exactly where the copy area starts: same disk, side by side.
- `vgoffice-websnap` is a `snapshot`. The kernel's snapshot documentation gives its arguments in this order. First the origin (`252:2`, the `-real` device) and the copy area (`252:3`, the `-cow` device). Then `P` for persistent: the copy area survives a restart. Last the chunk size, `8` sectors, so data is copied 4 KiB at a time.
- `vgoffice-web`, the device you mount, is now a `snapshot-origin` on top of `252:2`. Every write to it passes through the copy-on-write step first.

So `lvcreate` didn't copy 600 MiB. It slid one layer under `web` and added two small devices beside it.

Why so many devices for one snapshot? Because the website mustn't notice. The file system on the volume is mounted and in use, so the device it sits on has to stay the same device. LVM gives the old mapping a new name, and puts the new layer in its place under the original device number ([device-mapper snapshot documentation](https://docs.kernel.org/admin-guide/device-mapper/snapshot.html)). The mounted file system goes on using the device it always used.

<details class="deeper"><summary>Going deeper: persistent records and the size of a chunk</summary>

The copied blocks are useless without the list that says where each one belongs. A persistent snapshot keeps that list on disk next to the blocks. Device-mapper can also make a snapshot that isn't persistent: it keeps the list in memory and writes less to disk, but it doesn't survive a restart ([device-mapper snapshot documentation](https://docs.kernel.org/admin-guide/device-mapper/snapshot.html)). For a rollback you may need tomorrow, the list has to be on disk.

The chunk is the smallest amount that is ever copied. LVM accepts from 4 KiB, the default, to 512 KiB ([lvcreate(8)](https://manpages.debian.org/trixie/lvm2/lvcreate.8.en.html)). With a large chunk, changing a few bytes copies a lot of data that didn't change. With a small one, less is copied, but the list gets longer.

</details>

```quiz
question: "How can a 200 MiB snapshot hold a picture of a 600 MiB volume?"
choices:
  - text: "It stores only the old copies of blocks that change after it was taken; unchanged blocks are read from the origin"
    correct: true
    why: "Copy on write: device-mapper copies a chunk into the snapshot's area the first time the origin's chunk is overwritten. Data% was 0.01 because nothing had changed yet."
  - text: "It compresses the 600 MiB into 200 MiB"
    why: "Nothing is compressed or copied at lvcreate; the snapshot starts empty."
  - text: "It holds the first 200 MiB of the volume"
    why: "Its area isn't tied to a part of the origin; it holds old chunks from anywhere on it, as they change."
```

```quiz
question: "web and websnap are both in vgoffice. Is websnap a backup of the site?"
choices:
  - text: "No: it lives on the same disks, so a failed disk takes both; it is a way back from a bad change"
    correct: true
    why: "dmsetup shows the snapshot's cow area on device 7:0, the same disk as web's blocks."
  - text: "Yes, as long as it is not full"
    why: "Even a healthy snapshot reads most blocks from the origin, so it is lost with the origin's disk."
  - text: "Yes, because it has its own UUID"
    why: "It doesn't: blkid shows the origin's UUID on the snapshot too, since it is a copy of the same blocks."
```

## Part 2 — Reading the past

### The idea

The snapshot is a block device like any other, and it holds a copy of the file system as it was. You can mount it next to the live one and compare old and new files side by side.

Mount it read-only (`mount -o ro`). You want to look at the past, not change it, and writes to it would use up its area too.

You could write to it, though. The LVM HOWTO suggests a use for that: mount the snapshot, try an experimental program on it, and throw the snapshot away if you don't like the result ([LVM HOWTO §3.8](https://tldp.org/HOWTO/LVM-HOWTO/snapshotintro.html)). What you write goes into the snapshot's own area, so the live volume never sees it.

<details class="deeper"><summary>Going deeper: snapshots you can write to</summary>

Being able to write to a snapshot at all came with LVM2, the version in this lab. In the first LVM, snapshots were read-only ([LVM HOWTO §3.8](https://tldp.org/HOWTO/LVM-HOWTO/snapshotintro.html)).

</details>

### See it

```show
title: "The snapshot fills as the origin changes"
text: "Step through writes to the origin, web, and the snapshot's Data% in lvs after each one."
simplifies: "Data% is from a throwaway run of this lab, with sync before each lvs. Each 4 KiB chunk is copied the first time it is overwritten; the copying itself is not drawn."
scene:
  type: table
  from: "throwaway run of storage-lvm-snapshots (lvs -o lv_name,data_percent) on pyite/linux"
tables:
  "websnap, 200 MiB":
    columns: [after, Data%]
    rows: []
simulate:
  - caption: "lvcreate -s -n websnap -L 200M vgoffice/web: nothing has changed yet, so almost nothing is copied."
    tables: {"websnap, 200 MiB": {set: [[lvcreate -s, "0.01"]]}}
  - caption: "One page changed (Opening hours: closed): only the few chunks it lands on are copied first."
    tables: {"websnap, 200 MiB": {set: [[index.html changed, "0.02"]]}}
    mark: {"websnap, 200 MiB": {index.html changed: info}}
  - caption: "A 20 MiB file is written: every chunk it lands on is copied first. 20 of 200 MiB is 10%."
    tables: {"websnap, 200 MiB": {set: [[20 MiB written, "10.08"]]}}
    mark: {"websnap, 200 MiB": {20 MiB written: warn}}
  - caption: "rm deletes the file, and Data% doesn't go down: the snapshot must keep the old chunks to show the past. Changes past 200 MiB would make it invalid (Part 3)."
    tables: {"websnap, 200 MiB": {set: [[file deleted, "10.09"]]}}
    mark: {"websnap, 200 MiB": {file deleted: warn}}
```

**Predict.** After you write `closed` into `/srv/web/index.html`, what will `cat /srv/websnap/index.html` print, and where do the bytes it prints come from?

**Task 2.** Change the page, then mount the snapshot read-only on `/srv/websnap` and compare:

```bash on:srv1
echo "Opening hours: closed" > /srv/web/index.html
mkdir -p /srv/websnap
mount -o ro /dev/vgoffice/websnap /srv/websnap
cat /srv/websnap/index.html /srv/web/index.html
blkid /dev/vgoffice/web /dev/vgoffice/websnap
```

- `mount -o ro DEVICE FOLDER` mounts the snapshot's file system on the empty folder, read-only.
- `cat` prints the old page (from the snapshot) and then the new one (from the live site).
- `blkid` prints each device's file system label, universally unique identifier (UUID) and type.

```text
root@srv1:~# echo "Opening hours: closed" > /srv/web/index.html
root@srv1:~# mkdir -p /srv/websnap
root@srv1:~# mount -o ro /dev/vgoffice/websnap /srv/websnap
root@srv1:~# cat /srv/websnap/index.html /srv/web/index.html
Opening hours: 9 to 5
Opening hours: closed
root@srv1:~# blkid /dev/vgoffice/web /dev/vgoffice/websnap
/dev/vgoffice/web: LABEL="web" UUID="95c48c8c-fc11-4af8-a7bb-dbb241781451" BLOCK_SIZE="1024" TYPE="ext4"
/dev/vgoffice/websnap: LABEL="web" UUID="95c48c8c-fc11-4af8-a7bb-dbb241781451" BLOCK_SIZE="1024" TYPE="ext4"
```

Then change more of the origin and watch `Data%` climb:

```bash on:srv1
dd if=/dev/urandom of=/srv/web/fill bs=1M count=20 status=none; sync
lvs -o lv_name,data_percent vgoffice/websnap
rm /srv/web/fill
```

- `dd if=/dev/urandom of=/srv/web/fill bs=1M count=20` writes 20 blocks of 1 MiB of random bytes into a new file `fill` on the live site; `status=none` hides `dd`'s summary.
- `sync` makes sure the data has really gone to the volume, so the copies have happened before `lvs` looks.
- `lvs -o lv_name,data_percent vgoffice/websnap` shows only the snapshot's fill level.
- `rm` deletes the file again.

```text
root@srv1:~# dd if=/dev/urandom of=/srv/web/fill bs=1M count=20 status=none; sync
root@srv1:~# lvs -o lv_name,data_percent vgoffice/websnap
  LV      Data%
  websnap 10.08
root@srv1:~# rm /srv/web/fill
```

### What happened

**Old and new side by side.** The snapshot shows `9 to 5`, the live site `closed`. The bytes of `9 to 5` came from the snapshot's area: they are the old block that device-mapper saved when you wrote `closed`.

**The same UUID twice.** Both file systems carry the same UUID and label, because the snapshot is a copy of the origin's blocks, and the UUID is written in those blocks. ext4 mounts both anyway. XFS refuses a second file system with the same UUID unless it is mounted with the `nouuid` option (xfs(5)); keep that in mind for a snapshot of `logs`.

**The fill level.** 20 MiB written to `web` raised `Data%` to 10.08: 20 of 200 MiB is 10%; the 0.01 it started with and the page change add the rest. Deleting `fill` afterwards changed nothing in the snapshot. Its area already holds the old chunks, and the snapshot must keep them to show the past.

```quiz
question: "Writing 20 MiB to /srv/web raised websnap's Data% from almost 0 to 10.08. Why 10%?"
choices:
  - text: "Each chunk of web written for the first time is copied into the snapshot first: about 20 MiB of 200 MiB"
    correct: true
    why: "Copy on write copies the origin's old chunk whatever the file system thought of it, free space included; 20 / 200 is 10%."
  - text: "The snapshot stores the new file, 20 MiB of it"
    why: "The new data goes to the origin. The snapshot gets the old contents of the chunks it overwrote."
  - text: "lvs rounds Data% up to the next 10%"
    why: "Data% has two decimals (0.01 in Task 1); the number is what is used."
```

```quiz
question: "You took a 200 MiB snapshot of a 600 MiB volume. What happens if 300 MiB of the origin is rewritten?"
choices:
  - text: "The snapshot fills up at 200 MiB of copied chunks and becomes invalid: it can no longer be read or merged"
    correct: true
    why: "Part 3's what-if shows it: at 100% the snapshot is marked I (invalid), mount and lvconvert --merge refuse it, and the origin keeps working."
  - text: "LVM grows the snapshot by itself"
    why: "Only if lvm.conf's snapshot_autoextend_threshold is below 100; on srv1 it is 100, which turns growing off."
  - text: "Writes to the origin stop until the snapshot is removed"
    why: "The origin is never held up by a full snapshot; the snapshot is what gives way."
```

## Part 3 — Rolling back

### The idea

The change was a mistake, and the team wants the old site back. `lvconvert --merge VG/SNAPSHOT` does that. It writes the snapshot's saved blocks back into the origin, so the origin reads as it did when the snapshot was taken. Then it removes the snapshot.

One condition: a merge can't start while the origin is open, for example mounted. If it is, LVM accepts the command but waits until the next time the origin is activated (lvconvert(8)). Unmount both the snapshot and the origin first, and the merge starts at once.

Why is LVM so careful? The manual page doesn't say; this is the lesson's own reasoning. A mounted file system keeps part of its records in memory. If the blocks changed underneath it, memory and disk would tell two different stories, and the next write could mix them. Waiting also helps where you can't unmount. The root file system of a running server is always in use, so its merge simply waits for the next time the volume is activated.

Once the merge has started, you don't have to wait for it to finish. The manual page says that reads and writes to the origin then behave as if they went to the snapshot being merged ([lvconvert(8)](https://manpages.debian.org/trixie/lvm2/lvconvert.8.en.html)). So you see the old contents at once, while the copying goes on in the background.

### See it

```show
title: "Merging a snapshot back"
text: "Step through lvconvert --merge: the saved blocks go back into the origin, and the snapshot disappears."
simplifies: "The merge runs in the background, and the origin can be used while it runs; it is drawn as one step."
stage:
  nodes:
    snap: {at: [80, 130], icon: "📸", label: "websnap"}
    origin: {at: [360, 130], icon: "💽", label: "web"}
  links:
    - snap-origin
tables:
  "web reads":
    columns: [when, index.html]
    rows: []
simulate:
  - caption: "Before: web reads closed. The snapshot still holds the old block, 9 to 5."
    tables: {"web reads": {set: [[before, "closed"]]}}
  - caption: "lvconvert --merge copies every saved block back into web, then removes websnap. web reads 9 to 5 again, as when the snapshot was taken."
    send: [{from: snap, to: origin, label: "merge", color: "#2b8a3e"}]
    tables: {"web reads": {set: [[before, "closed"], [after, "9 to 5"]]}}
```

**Predict.** The merge will write the snapshot's saved chunks back into `web`. Apart from `index.html`, what happens to anything else written to `web` since Task 1?

**Task 3.** Unmount the snapshot and the site, merge, and mount the site again:

```bash on:srv1
umount /srv/websnap /srv/web
lvconvert --merge vgoffice/websnap
mount /srv/web
cat /srv/web/index.html
```

- `umount` unmounts both, so neither device is open.
- `lvconvert --merge vgoffice/websnap` merges the snapshot `websnap` into its origin.
- `mount /srv/web` names only the mount point; `mount` finds the rest in the fstab line from lab 1.

```text
root@srv1:~# umount /srv/websnap /srv/web
root@srv1:~# lvconvert --merge vgoffice/websnap
  Merging of volume vgoffice/websnap started.
  vgoffice/web: Merged: 89.96%
  vgoffice/web: Merged: 100.00%
  Merge of snapshot into logical volume vgoffice/web has finished.
  Logical volume "websnap" successfully removed.
root@srv1:~# mount /srv/web
root@srv1:~# cat /srv/web/index.html
Opening hours: 9 to 5
```

### What happened

`lvconvert` reported the merge's progress, then removed `websnap`. The site shows `9 to 5` again, and `lvs` no longer lists `websnap`.

A merge brings back every saved block, not only the ones you regret. So everything written to `web` after the snapshot was taken is gone. Here that was the `closed` page; on a real server it would also be any good change made in the meantime.

### What if a snapshot fills up?

The Concepts section says a full snapshot becomes invalid. You can cause it safely with a second, tiny snapshot, `trysnap`, that you throw away afterwards. The checks don't look at it.

The block below makes an 8 MiB snapshot of `web`, then writes 6 MiB to `web` and looks, then 10 MiB more and looks again. The extra `lvs` column, `lv_snapshot_invalid` (shown as `SnapInvalid`), says whether the snapshot is still usable. Finally it tries to mount the snapshot and to merge it.

**Predict.** An 8 MiB snapshot of `web`, then 16 MiB written to `web`. What will `lvs` show for the snapshot, can you still read it, and does the site lose anything?

```bash on:srv1
lvcreate -s -n trysnap -L 8M vgoffice/web
dd if=/dev/urandom of=/srv/web/fill bs=1M count=6 status=none; sync
lvs -o lv_name,lv_attr,data_percent,lv_snapshot_invalid vgoffice/trysnap
dd if=/dev/urandom of=/srv/web/fill2 bs=1M count=10 status=none; sync
lvs -o lv_name,lv_attr,data_percent,lv_snapshot_invalid vgoffice/trysnap
mkdir -p /mnt/try; mount -o ro /dev/vgoffice/trysnap /mnt/try
lvconvert --merge vgoffice/trysnap
cat /srv/web/index.html
```

```text
  Logical volume "trysnap" created.
  LV      Attr       Data%  SnapInvalid
  trysnap swi-a-s--- 75.98
  LV      Attr       Data%  SnapInvalid
  trysnap swi-I-s--- 100.00 snapshot invalid
mount: /mnt/try: can't read superblock on /dev/mapper/vgoffice-trysnap.
       dmesg(1) may have more information after failed mount system call.
  Unable to merge invalidated snapshot LV vgoffice/trysnap.
Opening hours: 9 to 5
```

Six MiB of new data took 76% of the 8 MiB area (6 of 8 is 75%). The next 10 MiB filled it. At 100% device-mapper gave up on the snapshot: the fifth letter of `Attr` became `I`, invalid, and `SnapInvalid` says `snapshot invalid`. Now the snapshot can't be mounted (`can't read superblock`) or merged.

Not all of the 8 MiB was ever available for copied blocks. A small part of a snapshot's area holds the list of where the blocks belong ([lvcreate(8)](https://manpages.debian.org/trixie/lvm2/lvcreate.8.en.html)).

Why give up the whole snapshot, and not just the one block that didn't fit? The kernel documentation doesn't say; this is the lesson's own reasoning. Imagine a snapshot with holes. It would still look like last night's site, but some blocks would show today's data, and nothing would tell you which. A clear error is safer than a picture that is quietly wrong.

The other way out, making the website wait until there is room, would let a forgotten snapshot stop the live site. The kernel's documentation describes the behavior, a snapshot that is disabled and returns errors, without discussing the alternatives ([device-mapper snapshot documentation](https://docs.kernel.org/admin-guide/device-mapper/snapshot.html)).

`web` itself lost nothing: `index.html` still reads `9 to 5`. The origin keeps working, and only the picture of the past is gone. All that is left to do with an invalid snapshot is remove it, and the fill files with it:

```bash on:srv1
lvremove -y vgoffice/trysnap
rm /srv/web/fill /srv/web/fill2
```

`lvremove -y` removes the LV without asking for confirmation.

To avoid a full snapshot, size it for the changes you expect while you keep it. LVM can also grow a snapshot by itself as it fills, but not on `srv1`. There the setting `snapshot_autoextend_threshold` in `lvm.conf` is `100`, which turns growing off; `lvmconfig --type full activation/snapshot_autoextend_threshold` prints it. Growing also needs the `dmeventd` service to watch the volume.

<details class="deeper"><summary>Going deeper: thin snapshots, a newer design</summary>

The snapshots in this lab each have an area of their own, with a size you guess. Newer kernels offer another kind, thin snapshots. All the volumes and snapshots live in one shared pool, and a block that several of them have in common is stored once. A thin snapshot needs no size: it takes blocks from the pool as things change ([lvmthin(7)](https://manpages.debian.org/trixie/lvm2/lvmthin.7.en.html)).

The kernel's documentation gives the reasons for the new design. Sharing one pool is simpler to manage and saves space. And snapshots of snapshots stay fast. The older design chained lookup tables together, so each extra level made it slower; the new one uses a single data structure ([device-mapper thin provisioning](https://docs.kernel.org/admin-guide/device-mapper/thin-provisioning.html)).

The risk doesn't vanish; it moves. Now the pool can run out, and the manual page warns that a full pool may be damaged and hard or impossible to repair ([lvmthin(7), Thin Pool Automatic Extension](https://manpages.debian.org/trixie/lvm2/lvmthin.7.en.html)). A full snapshot in this lab costs you the picture of the past. A full pool can cost you the volumes themselves.

</details>

```quiz
question: "You run lvconvert --merge while /srv/web is mounted. When does the merge happen?"
choices:
  - text: "The next time the origin is activated, after it is unmounted and deactivated, or at the next boot"
    correct: true
    why: "lvconvert(8): if the origin is open, the merge is deferred until the next activation; unmounting both first lets it start at once."
  - text: "At once, under the mounted file system"
    why: "Changing the blocks under a mounted file system would corrupt it, so LVM waits."
  - text: "Never: lvconvert refuses until you unmount"
    why: "It accepts the command and schedules the merge; that is why the task unmounts first, so it doesn't wait."
```

## Summary

- A snapshot copies nothing when it is taken. It saves the old contents of a chunk the first time that chunk of the origin is overwritten, and reads everything else from the origin.
- Its size is a guess at how much will change while you keep it, not the size of the volume.
- You mounted the snapshot read-only beside the live site and read the old page from one and the new page from the other.
- Writing 20 MiB to the site filled the 200 MiB snapshot to about 10%. Deleting the file again gave nothing back.
- A full snapshot becomes invalid: it can't be mounted or merged. The origin lost nothing when you filled one on purpose.
- Merging a snapshot writes the saved chunks back and undoes every change made since, the good ones too. It starts at once only if the origin isn't open.
- A snapshot is on the same disks as its origin, so it is a way back from a bad change and not a backup.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Snapshot | A volume that keeps another volume as it was at one moment | Scenario, Copy on write |
| Origin | The volume a snapshot was taken of | Copy on write |
| Copy on write | Saving the old contents just before they are overwritten for the first time | Copy on write |
| Chunk | The fixed-size piece that is copied each time, 4 KiB in this lab | Copy on write, Part 1 |
| Copy area | The snapshot's own space, which holds the saved chunks | Part 1 |
| Persistent snapshot | A snapshot whose list of saved chunks is on disk, so it survives a restart | Part 1 |
| Fill level | How much of its area a snapshot has used, shown by lvs in percent | How big a snapshot needs to be, Part 2 |
| Invalid snapshot | A snapshot that ran out of room; its picture of the past is lost | How big a snapshot needs to be, Part 3 |
| Merge | Writing a snapshot's saved chunks back into its origin, then removing the snapshot | Part 3 |
| Thin snapshot | A newer kind that shares one pool with the volumes and needs no size of its own | Part 3, Going deeper |

## Verify

```console
labctl check storage-lvm-snapshots
```

The **Checks** panel runs the same checks.

## Security lens

- A snapshot is on the same disks as its origin. It survives a bad change, but not a failed disk, a deleted volume group or ransomware running as root. Keep real backups elsewhere.
- A snapshot is a full picture of the data as it was, deleted files included. Anyone who can read the snapshot device can read them; remove snapshots when they are no longer needed.
- A forgotten snapshot fills up, and it slows every write to its origin while it exists. List snapshots with `lvs` and remove old ones with `lvremove`.

## Further consideration

1. The change took a week, and the site's files are rewritten nightly. How big would the snapshot need to be, and what is a better tool for keeping last week's site?
2. A snapshot of a database's volume is taken while the database writes. Is the copy consistent?

## Reference

- [lvcreate(8)](https://man7.org/linux/man-pages/man8/lvcreate.8.html): `-s` for a copy-on-write snapshot, its size, and invalidation when full (Concepts, Part 1)
- [lvconvert(8)](https://man7.org/linux/man-pages/man8/lvconvert.8.html): `--merge`, and the merge deferred until the origin is next activated (Part 3)
- [lvs(8)](https://man7.org/linux/man-pages/man8/lvs.8.html): `origin`, `data_percent` and the letters of `lv_attr` (Parts 1, 2 and 3)
- [Linux device-mapper snapshot documentation](https://docs.kernel.org/admin-guide/device-mapper/snapshot.html): copy on write, the snapshot table's arguments (origin, copy area, persistent, chunk size), merging and the `dm_snapshot` target (What's real here, Concepts, Parts 1 and 3)
- [xfs(5)](https://man7.org/linux/man-pages/man5/xfs.5.html): `nouuid` (Part 2)
- [LVM HOWTO §3.8](https://tldp.org/HOWTO/LVM-HOWTO/snapshotintro.html), The Linux Documentation Project: what snapshots are for, read-only in LVM1 and writable in LVM2 (Introduction, Concepts, Part 2)
- [lvcreate(8), Debian 13](https://manpages.debian.org/trixie/lvm2/lvcreate.8.en.html): 20% of the origin, chunk sizes, and the part of the area that tracks block locations (Concepts, Parts 1 and 3)
- [lvconvert(8), Debian 13](https://manpages.debian.org/trixie/lvm2/lvconvert.8.en.html): the deferred merge of a root file system, and using the origin during a merge (Part 3)
- [lvmthin(7), Debian 13](https://manpages.debian.org/trixie/lvm2/lvmthin.7.en.html): shared blocks, the thin pool, and what happens when it fills (Part 3)
- [Thin provisioning](https://docs.kernel.org/admin-guide/device-mapper/thin-provisioning.html), Linux kernel documentation: why the newer snapshots were designed differently (Part 3)
- `lvmconfig --type default --withcomments activation/snapshot_autoextend_threshold`, read on `srv1`: 100 disables automatic extension, which also needs `dmeventd` monitoring the LV (Part 2, Part 3)
- Measured on `srv1`: every output above (all Parts)
