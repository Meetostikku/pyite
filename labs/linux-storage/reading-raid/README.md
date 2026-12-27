# RAID: surviving a failed disk

## Before you start

Read `storage-primer` first, where a disk became numbered sectors and a partition a run of them. This lesson also leans on `storage-disks-partitions` (making partitions) and `storage-lvm-volumes` (physical volumes and logical volumes), because an array is built from partitions and often carries LVM on top.

This is a reading, not a lab: every example output here is quoted from a manual or the kernel's Linux RAID wiki. The lab that runs these commands is `storage-protect-raid`, after the encryption reading: srv1 builds a RAID 1 mirror from two of its lab disks, loses one, rebuilds onto a third and saves the array in `mdadm.conf`. The lab disks are image files, so a disk "fails" only when you tell `mdadm` it has.

## The big picture

Disks fail. Any disk can stop answering one morning. On a single disk, that morning takes your file system with it until you restore from a backup.

A **Redundant Array of Independent Disks (RAID)** spreads data over several disks so that, as the Linux RAID wiki puts it, "a single disk failure will not lose that data". The server keeps running on the disks that are left. You swap the dead disk at a time you choose, and the array copies or recomputes what was on it.

On Linux, the kernel's **md driver** (Multiple Device) does this in software, and the **mdadm** tool creates, watches and repairs its arrays. This lesson follows one array through its life: the layouts, its state, a disk dying, and the quiet risks.

## Concepts for this lesson

- **Array**: one virtual disk, such as `/dev/md0`, that md builds from several real devices, called its **members** or components.
- **Chunk**: the run of bytes md writes to one member before it moves to the next. A **stripe** is one chunk on each member, side by side.
- **Mirroring**: every member holds the same data.
- **Parity**: an extra chunk per stripe, computed from the data chunks, from which any one missing chunk can be recomputed.
- **Degraded**: running with a member missing. The data is all there, but there is less (or no) redundancy left.
- **Spare**: a working disk that belongs to the array but holds no data yet, waiting to take a failed member's place.
- **Rebuild** (md says **recovery**): writing a replacement member's contents from the other members.
- **Resync**: making the members agree again after an unclean shutdown or at creation.

## What RAID protects against, and what it doesn't

**The plain idea.** RAID answers one question: what happens to my running server when one disk dies? It does not answer "where do I get yesterday's files back?" Think of RAID as the spare tire in your car's trunk. It gets you home after a puncture without stopping on the roadside. It does nothing if the car is stolen, and if you drive on the spare for months without fixing the puncture, the next one strands you. Unlike RAID, a spare tire doesn't copy a scratch on one tire to all the others.

That is the important point. md writes every change to every copy, or into the parity, at once. If a program writes garbage, or someone deletes a directory, or ransomware encrypts the file system, RAID faithfully stores the damage with full redundancy. The wiki is blunt: RAID is not "a substitute for decent backups and a proper monitoring regime". Its page on replacing drives starts with "RAID is not a backup!"

What RAID does give you is **availability**: the service stays up through a disk failure while you replace the disk. RAID covers the hardware failure without downtime; the backup covers everything RAID copies faithfully.

Monitoring is the other half. A degraded array looks healthy to the programs using it; if nobody is told, it runs on without redundancy until the next failure loses data. The wiki also warns that "with today's large drives, failures often cascade from one drive to another", so the time spent degraded matters.

```quiz
question: "A colleague runs rm -rf on the wrong directory of a server whose data sits on a healthy two-disk mirror. What does the mirror do for you?"
choices:
  - text: "Nothing: md deleted the files on both disks at the same moment"
    correct: true
    why: "md writes every change to every member. A mistaken delete is a valid write, so both copies lose the files; only a backup brings them back."
  - text: "The second disk still has the files, because md writes it later"
    why: "md does not delay writes to the second member of a mirror (write-behind is an opt-in feature for special devices). Both copies change together."
  - text: "You can stop the array and read the old files from the disk that was written last"
    why: "Both members hold the same state after the write completes. RAID keeps the current data available; it keeps no history."
```

## The levels: striping, mirroring and parity

**The plain idea.** Every RAID layout, called a **level**, mixes three tricks. **Striping** deals the data out across the disks in turns, like dealing cards, so several disks work on one large file at once. **Mirroring** writes the same data to two or more disks. **Parity** stores a small checksum chunk from which one lost chunk can be recomputed, using less space than a full mirror. The levels trade usable space against how many failures they survive.

**RAID 0, striping alone.** The md(4) manual says the driver "assigns the first chunk of the array to the first device, the second chunk to the second device", and so on round the members. The chunk must be at least 4 kibibytes (KiB); mdadm(8) gives a default of 512 KB for new arrays. RAID 0 uses all the space and has no redundancy at all. The wiki: "The failure of any one disk in a volume will absolutely result in the loss of all data on the volume." The 0 is honest; there is zero redundancy in it.

**RAID 1, mirroring.** md(4): "each device in a RAID1 array contains exactly the same data". The array is the size of one member (the smallest, if they differ), and it survives the failure of "all but one (N-1)" of its N devices.

**RAID 5, striping with distributed parity.** Each stripe holds data chunks on all but one member, plus one parity chunk. md(4) defines the parity as the result of an exclusive OR (XOR) of the stripe's data chunks, and in RAID 5 the parity chunks "are distributed across all devices" rather than kept on one (that single-parity-disk layout is RAID 4). The wiki gives the capacity as (N-1)×S, where S is the size of the smallest member, and says "RAID-5 can survive one disk failure, but not two or more."

**How parity brings a chunk back.** XOR compares two bits and gives 1 when they differ, 0 when they match. It undoes itself: if P = A XOR B, then A = P XOR B and B = P XOR A. Take two data chunks shortened to four bits, D0 = `1100` and D1 = `1010`. The parity is D0 XOR D1 = `0110`. Now lose the disk holding D1. md reads D0 and P and computes `1100` XOR `0110` = `1010`, which is D1 again. With more chunks per stripe, XOR all the survivors and the missing one falls out. Two missing chunks can't be solved from one parity, which is why RAID 5 survives exactly one failure.

**RAID 6, two parities.** RAID 6 adds a second parity chunk to each stripe. md(4) says it "requires N+2 drives to store N drives worth of data" and "can handle the loss of any two devices without data loss". The wiki writes the capacity as (N-2)×S.

**RAID 10, mirrored stripes.** md's RAID 10 stores every block in several copies on different members, by default two (mdadm's default layout is `n2`, two "near" copies). The usable space is the total divided by the number of copies. It always survives one failure. A second failure is survivable only if it doesn't hit the disk that holds the other copy of the same blocks; md(4) says the tolerance is "dependent on configuration for level 10".

```show
title: Four 2 TB disks, five ways
text: The same four disks give very different arrays. Watch the usable space and the failures survived trade against each other.
simplifies: Equal disks only, sizes in terabytes as printed on the label, before file system overhead. RAID 10 is shown with md's default two copies.
scene:
  type: table
  from: "capacity and failure rules from md(4) and the Linux RAID wiki, applied to 4 x 2 TB"
tables:
  "4 disks x 2 TB":
    columns: [level, usable space, failures survived, rule]
    rows: []
simulate:
  - caption: "RAID 0 deals chunks across all four disks: all 8 TB is usable, and any one failure loses everything."
    tables: {"4 disks x 2 TB": {set: [[RAID 0, 8 TB, "0", N x S]]}}
    mark: {"4 disks x 2 TB": {RAID 0: bad}}
  - caption: "RAID 1 across all four keeps four identical copies: one disk's 2 TB, but three disks can die."
    tables: {"4 disks x 2 TB": {set: [[RAID 1, 2 TB, "3", "S; survives N-1"]]}}
    mark: {"4 disks x 2 TB": {RAID 0: muted, RAID 1: ok}}
  - caption: "RAID 5 spends one disk's worth of space on parity, spread over all four: 6 TB, one failure."
    tables: {"4 disks x 2 TB": {set: [[RAID 5, 6 TB, "1", (N-1) x S]]}}
    mark: {"4 disks x 2 TB": {RAID 1: muted, RAID 5: info}}
  - caption: "RAID 6 spends two disks' worth on its two parities: 4 TB, and any two disks can fail."
    tables: {"4 disks x 2 TB": {set: [[RAID 6, 4 TB, "2", (N-2) x S]]}}
    mark: {"4 disks x 2 TB": {RAID 5: muted, RAID 6: ok}}
  - caption: "RAID 10 with two copies also gives 4 TB. It survives one failure always, and a second only if that disk doesn't hold the other copy. In the end, each level is a choice of space against risk."
    tables: {"4 disks x 2 TB": {set: [[RAID 10 (n2), 4 TB, "1, maybe 2", N x S / copies]]}}
    mark: {"4 disks x 2 TB": {RAID 6: muted, RAID 10 (n2): warn}}
```

<details class="deeper"><summary>Going deeper: RAID 10 layouts and RAID 5 layouts</summary>

mdadm(8) offers three RAID 10 layouts, written as a letter and a copy count. `n` ("near") puts the copies of a block at similar offsets on different devices, the classic mirrored-stripe pattern. `f` ("far") puts the copies at very different offsets; md(4) says this helps sequential reads. `o` ("offset") duplicates whole stripes, rotated by one device. A copy count of 2 is normal, and it can't exceed the number of devices.

RAID 5 layouts decide the order in which parity moves round the members, such as `left-asymmetric` or `right-symmetric`; mdadm(8) gives `left-symmetric` as the default.

</details>

```quiz
question: "You have five equal disks and must survive any two failing at once, with as much space as possible. Which level fits, and how do you check?"
choices:
  - text: "RAID 6: (N-2) x S gives three disks' worth of space and survives any two failures"
    correct: true
    why: "Two parities per stripe let md solve for two missing chunks, at the cost of two disks' worth of space."
  - text: "RAID 5: it keeps (N-1) x S and parity covers the failures"
    why: "One parity chunk can recover one missing chunk per stripe. With two disks gone, each stripe misses two chunks, and the data is lost."
  - text: "RAID 10 with two copies: mirrors survive more failures than parity"
    why: "With two copies, losing the two disks that hold the same blocks loses data, so 'any two' is not guaranteed. It would also give less space than RAID 6 here."
```

## Where md sits in the storage stack

**The plain idea.** md is a layer, not a file system: block devices in, one new block device out. You can format `/dev/md0` or make it an LVM physical volume, like any disk. md(4) describes itself plainly: "The md driver provides virtual devices that are created from one or more independent underlying devices."

A common stack puts a partition on each disk, an array across the partitions, LVM on the array, and file systems on the logical volumes. Each layer does one job: md survives a disk failure, LVM (from `storage-lvm-volumes`) pools the space and grows volumes, and the file system names the files.

```mermaid
flowchart TD
  D["three disks<br/>sdb sdc sdd"] --> P["one partition each<br/>sdb1 sdc1 sdd1"]
  P --> M["md array<br/>/dev/md0, RAID 5"]
  M --> PV["LVM physical volume"]
  PV --> LV["logical volumes"]
  LV --> FS["file systems<br/>ext4, XFS"]
```

**LVM RAID.** LVM can also build redundancy itself: in `storage-lvm-volumes` you saw `lvcreate --type raid1`. The lvmraid(7) manual explains that "LVM RAID uses both Device Mapper (DM) and Multiple Device (MD) drivers from the Linux kernel": device mapper presents the logical volume, and md's code places the data. So the RAID arithmetic of this lesson holds there too, but you manage it with LVM's tools (`lvcreate`, `lvconvert --repair`) instead of mdadm.

**Other formats.** md can also run arrays with metadata defined outside Linux, such as the Disk Data Format (DDF), managed by a user-space program, mdmon(8). Hardware RAID controllers run arrays in their own firmware with vendor tools; this lesson leaves them out.

<details class="deeper"><summary>Going deeper: where md keeps its metadata</summary>

Every member carries a small **superblock** that records which array it belongs to, its place in it, the level and the layout. mdadm(8) makes version 1.2 by default. md(4) places version 1.2 4K from the start of the device, version 1.1 at the very start, and version 1 at the end (between 8K and 12K from the end). The old version 0.90 is 4K long, near the end of the device, limited to 28 members and not portable between processor types.

</details>

```quiz
question: "A server has a RAID 1 array under LVM. A logical volume fills up. Which layer do you change to give it more space, and why?"
choices:
  - text: "LVM: extend the logical volume from free space in the volume group, then grow the file system"
    correct: true
    why: "md only makes one reliable block device. Sharing that space between volumes, and growing them, is LVM's job, as in storage-lvm-extend."
  - text: "md: add a third disk to the RAID 1 array"
    why: "A third member of a mirror adds a third copy, not more space. A mirror is always the size of one member."
  - text: "The partitions: make the partitions under md bigger"
    why: "Even if you could, md and LVM above would still need resizing; the place to share out free space is LVM."
```

## Building an array and reading its state

**The plain idea.** You create an array once, telling mdadm the level and the members. After that, the superblocks on its members describe it, and its live state shows in two places: the short `/proc/mdstat` and the long `mdadm --detail`. Reading them is most of RAID administration.

**Creating.** This is the example from mdadm(8), which makes a two-disk mirror:

```text
mdadm --create /dev/md0 --level=1 --raid-devices=2 /dev/hd[ac]1
```

- `--create` writes new superblocks to the members and starts the array.
- `/dev/md0` is the name of the new array device.
- `--level=1` chooses RAID 1. A RAID 5 would be `--level=5`.
- `--raid-devices=2` is the number of active members.
- `/dev/hd[ac]1` is the member list: the shell's pattern for `/dev/hda1` and `/dev/hdc1`, an old disk naming.

You can use the array at once. mdadm(8) says a resync starts in the background "to make sure that the array is consistent". For RAID 5 it builds the array degraded with an extra spare and rebuilds onto it, because that is "in general faster than resyncing the parity". `--spare-devices` adds spares and `--chunk` sets the chunk size.

**/proc/mdstat.** md(4) says this file "Contains information about the status of currently running array." The Linux RAID wiki shows this example of a RAID 5 being rebuilt:

```text
Personalities : [raid1] [raid6] [raid5] [raid4]
md127 : active raid5 sdh1[6] sdg1[4] sdf1[3] sde1[2] sdd1[1] sdc1[0]
      1464725760 blocks level 5, 64k chunk, algorithm 2 [6/5] [UUUUU_]
      [==>..................]  recovery = 12.6% (37043392/292945152) finish=127.5min speed=33440K/sec

unused devices: <none>
```

Reading it line by line:

- `Personalities` lists the RAID levels the running kernel supports, not what is in use.
- `md127 : active raid5` is the array name, its state (an active array is started; the wiki says an inactive one "is usually faulty") and its level.
- `sdh1[6] sdg1[4] …` are the members, each with its **role** number in brackets. Roles 0 to n-1 are working slots and higher ones are spares, so `sdh1[6]` is the spare being rebuilt into the empty slot. The wiki warns that the order of the list "means nothing".
- `1464725760 blocks` is the usable size. Divide by the data members, 6 - 1 = 5, and you get 292945152, the per-member size in the progress line: (N-1)×S at work.
- `64k chunk` and `algorithm 2` are the chunk size and the parity layout's number.
- `[6/5]` means the array wants 6 members and has 5 in use. `[UUUUU_]` shows one slot each, U for up and _ for down.
- `recovery = 12.6% (37043392/292945152)` is how far the rebuild has come, in blocks of one member. `finish=127.5min` and `speed=33440K/sec` are estimates; the wiki says the finish time "is only an approximation since the resync speed will vary according to other I/O demands", where I/O is input/output. A failed member would show `(F)` after its role, as in `sde1[6](F)`.

```show
title: /proc/mdstat on a host with no arrays
text: A throwaway PYITE lab container reads the VM kernel's /proc/mdstat.
simplifies: "Nothing was created; the run only reads the file."
scene:
  type: terminal
  host: "root@container: /"
  prompt: "#"
  from: "throwaway docker run --rm pyite/linux:latest, VM kernel 6.8.0-155-generic"
simulate:
  - caption: "Personalities lists six levels: the kernel can run them all, though no array exists."
    run:
      cmd: cat /proc/mdstat
      out: |
        Personalities : [raid0] [raid1] [raid6] [raid5] [raid4] [raid10]
        unused devices: <none>
      hl: {"[raid0] [raid1] [raid6] [raid5] [raid4] [raid10]": info}
  - caption: "No md lines follow, so no array is running here. Supported is not the same as in use."
    run:
      hl: {"unused devices: <none>": ok}
```

**mdadm --detail.** `mdadm --detail /dev/md0` describes one active array at length. The fields you'll read most, by the names mdadm prints, are `Raid Level`, `Array Size`, `State`, `Active Devices`, `Working Devices`, `Failed Devices` and `Spare Devices`, then a table of members whose last column is each member's state. In mdadm's source, the `State` line starts with `clean` (no writes in progress) or `active`, then adds `, degraded` when a member is missing, `, FAILED` when too few are left to run, and `, recovering`, `, resyncing` or `, checking` while that work runs. Member states include `active sync`, `spare`, `spare rebuilding`, `faulty` and `removed`.

**mdadm.conf and assembly at boot.** At boot the array must be **assembled**: its members found and started. mdadm can do this from the superblocks alone, but a configuration file says which arrays to expect. mdadm.conf(5) gives its form, with lines such as:

```text
ARRAY /dev/md0 UUID=3aaa0122:29827cfa:5331ad66:ca767371
MAILADDR root@mydomain.tld
```

- `ARRAY` names an array and identifies it by its Universally Unique Identifier (UUID), stored in every member's superblock.
- `MAILADDR` is where `mdadm --monitor` sends alerts (see the monitoring section).

The file is `/etc/mdadm.conf` (RHEL) or `/etc/mdadm/mdadm.conf` (Debian). Debian's wiki writes the `ARRAY` line with:

```text
mdadm --detail --scan /dev/md0 >> /etc/mdadm/mdadm.conf
```

- `--detail --scan` prints a short, config-file-shaped description of the arrays, here only `/dev/md0`.
- `>>` appends that line to the file instead of replacing it.

mdadm(8) calls this output a "prototype" that should be reviewed before use, so read what it appended.

**The initramfs.** If the root file system lives on the array, the array must be assembled before the root can be mounted, inside the initial RAM file system (initramfs) you met in `systemd-reading-boot`. Debian's wiki says to rebuild it with `update-initramfs -u` after changing mdadm.conf, so that the copy inside knows which arrays to assemble. On RHEL, dracut builds the initramfs; its `--mdadmconf` option includes the local `/etc/mdadm.conf`, and its kernel command line options include `rd.md.uuid=<uuid>`, which will "only activate the raid sets with the given UUID". The kernel's own boot-time autodetection only finds old 0.90 superblocks on partitions of type `0xfd`, and mdadm(8) doesn't recommend it for new installations.

```quiz
question: "/proc/mdstat shows [3/2] [U_U] for md0. What do you conclude, and what do you check next?"
choices:
  - text: "md0 is degraded: it wants 3 members and has 2, slot 1 is down; check mdadm --detail for which member failed"
    correct: true
    why: "[n/m] is wanted against in use, and _ marks the down slot. mdadm --detail names the device and its state (faulty or removed)."
  - text: "md0 is rebuilding its second member, so wait"
    why: "A rebuild shows a recovery progress line under the array. Without it, nothing is filling the empty slot yet."
  - text: "Nothing is wrong: the order of the U's means nothing"
    why: "The order of the member list means nothing, but the [U_U] map is one position per slot, and _ means a slot is down."
```

## When a disk fails: degraded, replaced, rebuilt

**The plain idea.** When a member stops working, md keeps going on the rest. You take the dead member out, put a new disk in, and md rebuilds its contents from the survivors. The rebuild is the dangerous part: until it ends there is no redundancy left, and it works every surviving disk hard.

**md fails the disk for you.** md(4) says that on a write error the device is marked faulty right away and the array "continues operation on the remaining devices". On a read error, md first recomputes the right data and writes it back over the bad block; only if that fails is the whole device failed. If the array has a spare, md starts "recreating on one of the spare drives the data which was on that failed drive".

```show
title: RAID 5 loses a disk, then rebuilds
text: Three members hold two data chunks and one parity chunk per stripe; sde waits as the replacement.
simplifies: Three stripes of a three-member RAID 5. The chunk names are labels, not data. Parity moves to another member each stripe as md(4) says, but the order drawn is only for illustration; md's real order depends on the layout.
scene:
  type: lanes
  from: "md(4): parity as XOR, recovery onto a spare; mdadm(8): --fail, --remove, --add"
  lanes: [sdb, sdc, sdd, {sde: sde (new)}]
  slots: [{s0: stripe 0}, {s1: stripe 1}, {s2: stripe 2}]
start:
  mark:
    sdb.s0: D0
    sdc.s0: D1
    sdd.s0: {text: P = D0 xor D1, tone: muted}
    sdb.s1: D2
    sdc.s1: {text: P = D2 xor D3, tone: muted}
    sdd.s1: D3
    sdb.s2: {text: P = D4 xor D5, tone: muted}
    sdc.s2: D4
    sdd.s2: D5
simulate:
  - caption: The array is healthy. Every stripe has two data chunks and one parity chunk, and the parity sits on a different member each stripe.
  - caption: sdc returns a write error. md marks it faulty and runs on with sdb and sdd. The array is degraded; nothing above it notices.
    mark: {sdc.s0: {text: lost, tone: bad}, sdc.s1: {text: lost, tone: bad}, sdc.s2: {text: lost, tone: bad}}
  - caption: A program reads D1, which lived on sdc. md reads D0 and the parity from the survivors and XORs them, so the read still succeeds, at the price of reading two members.
    mark: {sdb.s0: {text: D0, tone: info}, sdd.s0: {text: P = D0 xor D1, tone: info}}
  - caption: The admin removes sdc from the array and adds the new disk sde. md starts recovery, rebuilding stripe 0 first. D1 = D0 xor P.
    pins: {now: s0}
    mark: {sdb.s0: D0, sdd.s0: {text: P = D0 xor D1, tone: muted}, sdc.s0: {text: removed, tone: muted}, sdc.s1: {text: removed, tone: muted}, sdc.s2: {text: removed, tone: muted}, sde.s0: {text: D1 rebuilt, tone: ok}}
  - caption: Stripe 1 needs its parity back, computed from D2 and D3. Every chunk of every survivor is read; a second failure now would lose data.
    pins: {now: s1}
    mark: {sdb.s1: {text: D2, tone: warn}, sdd.s1: {text: D3, tone: warn}, sde.s1: {text: P rebuilt, tone: ok}}
  - caption: Stripe 2 gets D4 back from the parity and D5. The rebuild is done; sde has taken sdc's role and the array is redundant again.
    pins: {now: s2}
    mark: {sdb.s1: D2, sdd.s1: D3, sde.s2: {text: D4 rebuilt, tone: ok}}
```

**Replacing it by hand.** mdadm(8)'s manage mode does each step. On your own machine, with the array `/dev/md0`, the failed member `/dev/sdc1` and a new partition `/dev/sde1`:

```text
mdadm /dev/md0 --fail /dev/sdc1 --remove /dev/sdc1
mdadm /dev/md0 --add /dev/sde1
```

- `/dev/md0` is the array being managed.
- `--fail /dev/sdc1` marks the member faulty. md has usually done this already; for a disk that is failing slowly but still in the array, you do it.
- `--remove /dev/sdc1` takes a failed (or spare) member out of the array, so the disk can be pulled. md won't remove a working member.
- `--add /dev/sde1` adds the new device. In a degraded array it becomes a spare and recovery starts at once.

The new disk needs a partition at least as large as the old one, made as in `storage-disks-partitions`. The wiki's advice on drive names: "Double check, then double check again!" Removing a healthy member of a degraded RAID 5 is a second failure.

**If the old disk still works.** When a disk is only throwing warnings, mdadm(8)'s `--replace` is gentler. `mdadm /dev/md0 --add /dev/sde1 --replace /dev/sdc1 --with /dev/sde1` keeps sdc1 in service until sde1 is fully built. The wiki explains that, with the array still redundant, a replace "will just copy the dodgy drive" instead of reading every other member.

```show
title: What mdadm --detail says through a replacement
text: The same three-member RAID 5, md0, as its sdc1 fails and is replaced by sde1. Watch State and the member list.
simplifies: Four of mdadm --detail's fields and the member table's State column. The numbers, major and minor columns and the rebuild percentage are left out.
scene:
  type: table
  from: "State and member words from mdadm's source (Detail.c); md(4) recovery; mdadm(8) manage mode"
tables:
  "md0":
    columns: [field, value]
    rows:
      - [State, clean]
      - [Active Devices, "3"]
      - [Failed Devices, "0"]
      - [Spare Devices, "0"]
  "md0 members":
    columns: [device, State]
    rows:
      - [sdb1, active sync]
      - [sdc1, active sync]
      - [sdd1, active sync]
simulate:
  - caption: Healthy and idle. Three members are active and in sync, so State is just clean.
  - caption: sdc1 fails. md marks it faulty and runs on two members; State gains ", degraded".
    tables: {"md0": {set: [[State, "clean, degraded"], [Active Devices, "2"], [Failed Devices, "1"]]}, "md0 members": {set: [[sdc1, faulty]]}}
    mark: {"md0": {State: warn}, "md0 members": {sdc1: bad}}
  - caption: mdadm --remove takes sdc1 out. Its slot is now listed as removed, and the failed count drops to 0, but the array is still degraded.
    tables: {"md0": {set: [[Failed Devices, "0"]]}, "md0 members": {del: [sdc1], set: [["(slot 1)", removed]]}}
    mark: {"md0 members": {"(slot 1)": muted}}
  - caption: mdadm --add puts sde1 in. It joins as a spare and md starts rebuilding onto it, so State adds ", recovering".
    tables: {"md0": {set: [[State, "clean, degraded, recovering"], [Spare Devices, "1"]]}, "md0 members": {del: ["(slot 1)"], set: [[sde1, spare rebuilding]]}}
    mark: {"md0": {State: info}, "md0 members": {sde1: info}}
  - caption: The rebuild finishes. sde1 becomes an active, in-sync member, and State is clean again, with three active devices and no spare.
    tables: {"md0": {set: [[State, clean], [Active Devices, "3"], [Spare Devices, "0"]]}, "md0 members": {set: [[sde1, active sync]]}}
    mark: {"md0": {State: ok}, "md0 members": {sde1: ok}}
```

**Why the rebuild window is risky.** During a rebuild, a RAID 5 that loses one more member loses data. The wiki explains why that is more likely than it sounds: rebuilding onto a new disk means "hammering the entire array, massively increasing the risk of failure", and "The more drives you have, the greater the likelihood that the array will suffer a second failure during a rebuild." This is the main reason to prefer RAID 6 for arrays of many large disks, to keep a spare so the rebuild starts at once, and to use `--replace` while the old disk still reads.

**How fast it goes.** md(4) sets the rebuild's pace with `/proc/sys/dev/raid/speed_limit_min`, by default 1000 KiB/s per device, the rate it keeps up even while other I/O is busy, and `speed_limit_max`, by default 200,000 KiB/s, its goal when the array is otherwise idle. So the `finish=` estimate moves as user I/O comes and goes.

```quiz
question: "A four-member RAID 5 has lost sdc and is rebuilding onto a new disk when sdd starts logging read errors. What is the situation, and what does it tell you about the level?"
choices:
  - text: "Data in the stripes sdd can't read is at risk: RAID 5 has no redundancy left during this rebuild"
    correct: true
    why: "Each stripe already misses sdc's chunk. One parity recovers only one missing chunk, so an unreadable chunk on sdd leaves two missing. RAID 6 would still cope."
  - text: "Nothing is lost: md will rebuild sdd from the parity afterwards"
    why: "Parity can solve for one missing chunk per stripe. With sdc gone and sdd unreadable, there are two unknowns."
  - text: "The rebuild should be stopped and started over with --create"
    why: "--create writes superblocks for a new array. It is not a recovery tool and brings no data back."
```

## Keeping an array honest: bitmaps, scrubbing and the write hole

**The plain idea.** An array promises that its copies or parities agree. Three things break that quietly: a crash mid-write, a sector gone bad where nobody reads, and a power cut between writing data and parity. md has a tool for each.

**Write-intent bitmaps.** After a crash, md marks the array dirty and resyncs the whole thing, because any stripe might be half-written. A **write-intent bitmap** shortens this. md(4): "the bitmap is used to record which blocks of the array may be out of sync." md sets a bit before writing a region and clears it after a quiet period, so after a crash only the marked regions are resynced. It also makes re-adding a briefly removed member fast. You can add one to a running array with `mdadm --grow --bitmap=internal /dev/md0`, where `--grow` changes an active array and `--bitmap=internal` keeps the bitmap near the superblocks on the members.

**Scrubbing.** A sector can go bad where nobody reads, to be found only during a rebuild. A **scrub** reads every block now. md(4) gives two actions, written to the array's `md/sync_action` file in sysfs:

```text
echo check > /sys/block/md0/md/sync_action
```

- `check` reads every block and compares the copies or parity, only counting mismatches; read errors found on the way are repaired from the redundancy.
- `repair`, written the same way, also rewrites the mismatches: new parity on RAID 5 and 6, one copy over the others on RAID 1 and 10.
- `/sys/block/md0/md/` is md0's directory of md settings in sysfs.

The count lands in `md/mismatch_cnt`. md(4) warns that on RAID 1 and 10 mismatches can be harmless, especially with swap on the array. mdadm's upstream source ships a systemd timer, `mdcheck_start.timer`, set to `OnCalendar=Sun *-*-1..7 0:45:00`: a Sunday in the first seven days of the month, at 00:45. Whether your distribution installs and enables it is its package's choice.

**The RAID 5 write hole.** Changing one data chunk means writing that chunk and the stripe's parity, two disks that can't be written in the same instant. The kernel's documentation calls the gap the **write hole**: after a crash, a stripe's parity can disagree with its data. While all members are present, a resync fixes it. But if the array is also degraded, the kernel's PPL page warns, the parity can't be recalculated, "which can cause silent corruption". That is why md refuses, by default, to start a RAID 5 that is both dirty and degraded.

```show
title: The write hole, one stripe at a time
text: One RAID 5 stripe on three members. A write needs both a data chunk and the parity, and the power fails in between.
simplifies: One stripe, chunk names instead of data, and no bitmap, journal or partial parity log.
scene:
  type: lanes
  from: "kernel docs raid5-ppl and raid5-cache (the write hole); md(4) resync rules"
  lanes: [sdb, sdc, sdd]
  slots: [{before: before the write}, {crash: power fails}, {after: sdc lost later}]
start:
  mark:
    sdb.before: D0
    sdc.before: D1
    sdd.before: {text: P = D0 xor D1, tone: ok}
simulate:
  - caption: The stripe is consistent. Its parity on sdd is D0 XOR D1, so either data chunk could be rebuilt.
  - caption: A program changes D0 to D0'. md must write D0' to sdb and new parity to sdd. D0' lands, then the power fails before the parity does.
    pins: {now: crash}
    mark: {sdb.crash: {text: "D0' (new)", tone: info}, sdc.crash: D1, sdd.crash: {text: old P, tone: bad}}
  - caption: "The array restarts dirty. If all three members are present, a resync recomputes the parity from D0' and D1, and nothing is lost."
    mark: {sdd.crash: {text: old P, tone: warn}}
  - caption: "If sdc dies before that happens, md rebuilds D1 as D0' XOR old P, which is not D1. Nothing reports an error: the corruption is silent. A journal or partial parity log closes this hole."
    pins: {now: after}
    mark: {sdb.after: "D0'", sdc.after: {text: D1 rebuilt wrong, tone: bad}, sdd.after: old P}
```

**Closing the hole: journal or PPL.** md has two fixes, set with mdadm(8)'s `--consistency-policy`. A **journal** (Linux 4.4 and later, RAID 4, 5 and 6) is an extra fast device: md(4) says md "persists data AND parity of the stripe to the journal device" before writing the members, and replays it after a crash. The kernel's raid5-cache page adds that its default write-through mode is meant to close the write hole, and a write-back mode makes writes faster but can lose data if the journal device fails. A **Partial Parity Log (PPL)** (Linux 4.12 and later, RAID 5 only) needs no extra device: it stores a log in the members' metadata area. Its page says it costs up to 30%–40% of write performance and can't be combined with a write-intent bitmap.

```quiz
question: "A RAID 5 holds a database, and a crash while degraded must never leave silent corruption. You can't add a device. What do you choose, and what does it cost?"
choices:
  - text: "A partial parity log (--consistency-policy=ppl): it closes the write hole without a journal device, at a cost in write speed and without a bitmap"
    correct: true
    why: "PPL keeps its log in the members' metadata area. The kernel's page names the price: slower writes and no write-intent bitmap."
  - text: "A write-intent bitmap: it records the stripes in flight"
    why: "A bitmap only says which regions to resync. On a degraded array the parity still can't be recomputed, so the hole stays open."
  - text: "A monthly scrub with repair"
    why: "A scrub finds and fixes disagreement while all members are present. It can't help a stripe that was half-written when a member was already missing."
```

## Monitoring: being told in time

**The plain idea.** RAID hides a failure from programs, so it must not hide it from you. Something has to watch the arrays and tell a human: `mdadm --monitor`.

mdadm(8) describes monitor mode as watching arrays with redundancy and reporting state changes. A typical long-running form is from its examples:

```text
mdadm --monitor --scan --daemonise
```

- `--monitor` selects monitor mode.
- `--scan` watches every array in `/proc/mdstat`, and takes the mail address (`MAILADDR`) and program (`PROGRAM`) from mdadm.conf.
- `--daemonise` runs it in the background.

It checks every 60 seconds unless `--delay` says otherwise. The upstream `mdmonitor.service` unit runs `mdadm --monitor --scan` and expects `MAILADDR` and `MONITORDELAY` to come from mdadm.conf, not the command line.

mdadm reports named events, such as `Fail`, `DegradedArray`, `RebuildStarted`, `RebuildFinished` and `SpareActive`. Every event runs the configured program, but only `Fail`, `FailSpare`, `DegradedArray`, `SparesMissing` and `TestMessage` send mail. So mail means bad news.

```show
title: One failure, as the monitor reports it
text: md fails a member; mdadm --monitor notices and mails root. Watch which events send mail.
simplifies: One array and one failure; the mail server and its delivery are drawn as one party, and the polling is not shown.
scene:
  type: ladder
  from: "mdadm(8): monitor mode, events and which ones send mail; mdadm.conf(5): MAILADDR"
  parties: [{md: kernel md}, {mon: mdadm --monitor}, {mail: mail to MAILADDR}, {admin: admin}]
simulate:
  - caption: sdc1 returns a write error. md marks it faulty and runs on, degraded. No program using md0 notices.
    mark: {md: sdc1 faulty}
  - caption: On its next check the monitor sees the change and raises a Fail event. Fail is one of the events that send mail.
    send: [{from: md, to: mon, label: "md0: sdc1 faulty"}, {from: mon, to: mail, label: "Fail on /dev/md0"}]
  - caption: The mail reaches the admin, who replaces the disk, and md starts the recovery.
    send: [{from: mail, to: admin, label: "Fail event mail"}, {from: admin, to: md, label: "mdadm --add /dev/sde1"}]
  - caption: The monitor reports RebuildStarted and then RebuildFinished. Those events run the configured program but send no mail. In the end, only the bad news reached the admin's inbox.
    send: [{from: md, to: mon, label: "md0: recovery done"}]
    mark: {mon: RebuildFinished, admin: md0 redundant again}
```

**Test the alert.** Mail only helps if it leaves the machine. mdadm(8)'s `--test` raises a `TestMessage` for each array when monitoring starts, and `--oneshot` checks once and exits. Together, `mdadm --monitor --scan --oneshot --test` sends one test mail per array to `MAILADDR`. For scripts, `mdadm --detail --test /dev/md0` sets its exit status: 0 when the array is fine, 1 when at least one device has failed, 2 for failures that make it unusable, and 4 when it couldn't read the array's information.

```quiz
question: "A server's array went degraded three months ago and nobody knew. mdadm --monitor was running. Where do you look first?"
choices:
  - text: "At MAILADDR in mdadm.conf and at whether the machine can send mail; then send a TestMessage"
    correct: true
    why: "The monitor mails Fail and DegradedArray events only to MAILADDR, and only if mail can leave the host. --oneshot --test proves the whole path."
  - text: "At the RebuildStarted events in the log, since they would have mailed you"
    why: "RebuildStarted runs the configured program but sends no mail; only Fail, FailSpare, DegradedArray, SparesMissing and TestMessage do."
  - text: "At /proc/mdstat's history, which records when the array changed"
    why: "/proc/mdstat shows only the current state. It keeps no history; the monitor's events are what record changes."
```

## What goes wrong and how you'd see it

**The plain idea.** Most RAID disasters are not one disk failing. They are a second problem arriving while nobody noticed the first, or a person fixing the wrong thing. Each has a sign you can read.

| What goes wrong | How you'd see it | What to do |
|---|---|---|
| A failure nobody hears about | `[UU_]` in `/proc/mdstat`, `degraded` in `mdadm --detail`, no mail | Set `MAILADDR`, run the monitor, send a `TestMessage` |
| A healthy disk is pulled by mistake | A second member missing; `FAILED` in the State line | Check the device name twice before `--remove` |
| A slow disk is thrown out on one bad sector | A member marked faulty after one read error, the disk otherwise fine | Match the drive's and the kernel's timeouts (below) |
| The array is missing or renamed after a reboot | No `/dev/md0`; the array under another name, started read-auto | Update mdadm.conf and rebuild the initramfs |
| A dirty, degraded RAID 5 won't start | The array won't start after a crash without your say-so | Ask whether the write hole hit; see below |
| A scrub reports mismatches | `mismatch_cnt` above 0 after `check` | On RAID 5 or 6, run `repair`; on RAID 1 or 10, see if swap explains it |

**Timeout mismatch.** The wiki describes a failure that strikes healthy arrays. The kernel gives up on a disk command after 30 seconds, but a desktop drive without **error recovery control (ERC)** can retry a bad sector for over two minutes. The kernel gives up first, md treats the stuck disk as broken, and a working drive leaves the array. The wiki's fixes are to cap the drive's retries where it supports ERC, for example `smartctl -l scterc,70,70 /dev/sdx` for 7 seconds (the values are in tenths of a second), or else to raise the kernel's patience:

```text
echo 180 > /sys/block/sdX/device/timeout
```

- `/sys/block/sdX/device/timeout` is the kernel's command timeout for that disk, in seconds.
- `180` makes the kernel wait longer than the drive's own retries.

Drives can forget these settings at power off, so the wiki runs them on every boot. The drive's own health records, Self-Monitoring, Analysis and Reporting Technology (SMART), are read with `smartctl`, as `storage-health` mentions.

**Renamed arrays.** With no matching `ARRAY` line, mdadm(8) says `--assemble --scan` searches the devices anyway, and arrays not tagged for this host get names "that shouldn't conflict" and start read-auto, so nothing is written until something writes to them. An array that shows up under an unexpected name, like the wiki's `md127`, usually means mdadm.conf or the initramfs copy of it is out of date.

**A dirty, degraded start.** md(4) and the kernel documentation describe a kernel parameter, `md-mod.start_dirty_degraded=1`, that forces such an array to start, and the wiki says that after a crash during a rebuild you stop the array and reassemble it with `mdadm --assemble --force`. Both accept the write hole's risk: stripes that were in flight may now be wrong. Restore from backup if they matter.

## Check your understanding

1. A manager wants to drop the nightly backup because the file server "has RAID now". What do you tell them, using one example?

   <details class="deeper"><summary>Answer</summary>

   RAID keeps the server running through a disk failure, but md writes every change to every member at once. A mistaken delete, a bad program or ransomware is written to all copies just as faithfully, and only a backup holds the files as they were before.

   </details>

2. An array of six equal disks shows `[6/5]` and a usable size of 5,000,000 blocks. Which level is it most likely, and how big is each member?

   <details class="deeper"><summary>Answer</summary>

   RAID 5 fits: (N-1)×S with N = 6 gives S = 5,000,000 / 5 = 1,000,000 blocks per member. The `[6/5]` says it wants six members and has five, so it is degraded and has no redundancy left until a rebuild.

   </details>

3. A disk in a healthy RAID 6 starts logging read errors but still works. Which way of replacing it puts the least load on the other disks, and why?

   <details class="deeper"><summary>Answer</summary>

   `mdadm --replace` with `--with` onto a new disk. The old disk stays in service while the new one is built, mostly by copying from it, instead of failing it and rebuilding by reading every other member. The array never loses redundancy during the swap.

   </details>

4. After a power cut, a degraded RAID 5 refuses to start. Why does md refuse, and what would you weigh before forcing it?

   <details class="deeper"><summary>Answer</summary>

   A crash mid-write can leave a stripe's parity disagreeing with its data, and with a member missing md can't recompute it: rebuilding from that parity gives silently wrong data. Forcing the start accepts that risk for the stripes that were in flight, so weigh it against restoring from backup; a journal or partial parity log avoids the situation next time.

   </details>

5. You find `mismatch_cnt` at 128 after a `check` on a RAID 1 that also holds swap. What do you check before you worry?

   <details class="deeper"><summary>Answer</summary>

   md(4) says mismatches on RAID 1 and 10 can be harmless, especially with swap on the array, and the count is in units larger than one sector, so 128 can be a single region. Check what lives on the array, run the check again, and look for read errors on the members before you run `repair`.

   </details>

## Where you'll see this

- `storage-primer`: the sectors, partitions and layers an array is built from.
- `storage-disks-partitions`: making the partitions that become array members, and partitioning a replacement disk.
- `storage-lvm-volumes`: LVM on top of an array, and the `--type raid1` mirrors that use md's code.
- `storage-health`: checking space and repairing file systems on whatever sits on the array, and where drive health records (SMART) come from.
- `storage-troubleshooting`: working tickets from the symptom to the layer that broke, the method the last section applies to arrays.
- `storage-reading-encryption`: another layer in the same block-device stack.
- `systemd-reading-boot`: the initramfs that assembles an array before the root file system is mounted.

## Reference

- [md(4)](https://man7.org/linux/man-pages/man4/md.4.html): RAID 0 chunks, RAID 1 N-1, RAID 4/5 parity as exclusive OR, RAID 6 N+2, RAID 10 layouts, superblock versions, recovery and read-error handling, write-intent bitmaps, scrubbing and `mismatch_cnt`, the journal and PPL, speed limits, `/proc/mdstat` (The levels, Where md sits, When a disk fails, Keeping an array honest)
- [mdadm(8)](https://man7.org/linux/man-pages/man8/mdadm.8.html): modes, `--create` and the initial resync, default chunk, metadata and layouts, `--fail`, `--remove`, `--add`, `--replace`, `--grow --bitmap`, `--consistency-policy`, `--monitor` events and mail, `--detail --test` exit status, assembly without an ARRAY line, the EXAMPLES (Building an array, When a disk fails, Monitoring, What goes wrong)
- [mdadm.conf(5)](https://man7.org/linux/man-pages/man5/mdadm.conf.5.html): `ARRAY`, `MAILADDR`, `PROGRAM`, file locations, the example lines (Building an array, Monitoring)
- [Linux kernel documentation, RAID arrays (md)](https://docs.kernel.org/admin-guide/md.html): boot-time autodetection and `0xfd`, `start_dirty_degraded`, sysfs `array_state`, member `state`, `sync_action`, `degraded`, `consistency_policy` (Building an array, What goes wrong)
- [Linux kernel documentation, Partial Parity Log](https://docs.kernel.org/driver-api/md/raid5-ppl.html): the write hole and silent corruption, how PPL works, its cost and limits (Keeping an array honest)
- [Linux kernel documentation, RAID 4/5/6 cache](https://docs.kernel.org/driver-api/md/raid5-cache.html): the journal device, write-through and write-back modes (Keeping an array honest)
- [Linux RAID wiki, What is RAID and why should you want it?](https://archive.kernel.org/oldwiki/raid.wiki.kernel.org/index.php/What_is_RAID_and_why_should_you_want_it%3F.html): not a substitute for backups, cascading failures, capacity formulas, rebuild risk (What RAID protects against, The levels, When a disk fails)
- [Linux RAID wiki, Mdstat](https://archive.kernel.org/oldwiki/raid.wiki.kernel.org/index.php/Mdstat.html): the `/proc/mdstat` example and each field, roles and spares, `(F)` (Building an array)
- [Linux RAID wiki, Replacing a failed drive](https://archive.kernel.org/oldwiki/raid.wiki.kernel.org/index.php/Replacing_a_failed_drive.html): "RAID is not a backup!", fail, remove, add, `--replace`, double-checking drive names, forced reassembly (When a disk fails, What goes wrong)
- [Linux RAID wiki, Timeout Mismatch](https://archive.kernel.org/oldwiki/raid.wiki.kernel.org/index.php/Timeout_Mismatch.html): the 30 second kernel timeout, drives that retry for minutes, `smartctl -l scterc`, the sysfs timeout (What goes wrong)
- [mdadm source, Detail.c](https://github.com/md-raid-utilities/mdadm/blob/main/Detail.c): the field names and State words `mdadm --detail` prints (Building an array, When a disk fails)
- [mdadm source, systemd units](https://github.com/md-raid-utilities/mdadm/tree/main/systemd): `mdmonitor.service`, `mdcheck_start.timer` (Keeping an array honest, Monitoring)
- [lvmraid(7)](https://man7.org/linux/man-pages/man7/lvmraid.7.html): LVM RAID uses device mapper and md, levels and minimum devices, `lvconvert --repair` (Where md sits)
- [mdmon(8)](https://man7.org/linux/man-pages/man8/mdmon.8.html): externally managed metadata such as DDF (Where md sits)
- [Debian wiki, SoftwareRAID](https://wiki.debian.org/SoftwareRAID): writing the ARRAY line, `update-initramfs -u` so the initramfs knows the arrays (Building an array)
- [dracut(8)](https://man7.org/linux/man-pages/man8/dracut.8.html) and [dracut.cmdline(7)](https://man7.org/linux/man-pages/man7/dracut.cmdline.7.html): `--mdadmconf`, `rd.md.uuid`, `rd.md.conf` (Building an array)
- [update-initramfs(8), Debian 13](https://manpages.debian.org/trixie/initramfs-tools/update-initramfs.8.en.html): `-u` updates the newest kernel's initramfs (Building an array)
