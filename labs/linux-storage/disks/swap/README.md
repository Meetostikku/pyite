# Swap partitions and swap files

## Before you start

- `storage-disks-partitions`: `/dev/sdb2` is the 256 MiB swap partition made there.
- `storage-disks-mounts`: the six fields of an `/etc/fstab` line.

## Scenario

`srv1` runs a nightly job that sometimes needs more memory than the server has. When that happens, the kernel has nowhere to put the job's data and starts killing programs. You give it somewhere to put that data, in two ways. First on the swap partition made for it in `storage-disks-partitions`. Then in a file on the data file system, as you would on a server with no spare partition. Last, you set priorities so the kernel fills the partition first.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

Open a terminal on `srv1` from the topology; you are `root`. The disks are as `storage-disks-mounts` left them: `/srv/data` and `/srv/logs` are mounted from `/etc/fstab`.

> **What's real here.** `srv1` is a container on the lab's virtual machine (VM). It runs systemd as its first process, as a real server does, and the swap commands are the real Debian ones. Three things differ from a real server:
>
> - **The disk is a file.** `/dev/sdb` is an image file in the VM, attached as a loop device (a kernel feature that makes a file look like a disk), as in `storage-disks-partitions`. On a real server it is a physical disk or a cloud server's virtual disk. Swap works the same on both.
> - **The swap belongs to the whole VM.** Swap is part of the kernel, and every lab container shares the VM's kernel. So the swap you turn on here is turned on for the whole VM, not for `srv1` alone. `free -m` on `srv1` shows the VM's memory (about 24 GiB in the run below) and its swap. When the lab stops, labctl turns this lab's swap off again. On a real server, the swap and the memory you see are that server's own.
> - **The container's root can't hold a swap file.** So the swap file in Part 2 goes on `/srv/data`, the ext4 file system on the lab disk. Part 2 shows why.

## Concepts for this lab

### What swap is for

The kernel hands out memory in small fixed-size blocks called **pages**. Pages come in two kinds:

- **File pages** are copies of something on disk: a program's code, or a file it read. When memory runs short, the kernel can simply drop one, because it can read it again from the file.
- **Anonymous pages** belong to no file. They hold a program's own working data, such as the rows the nightly job is sorting. There is no copy anywhere, so dropping one would lose it.

To free an anonymous page, the kernel has to write it somewhere first. That somewhere is **swap**: a partition or a file set aside to hold memory pages while they aren't in use. Writing a page to swap is called **paging out**. When the program touches that data again, the kernel reads it back (**paging in**). The primer's section on swap gives the short version; the kernel's memory documentation in the Reference has the full one.

Swap is not extra memory. A disk is far slower than memory, and a server that keeps moving pages in and out spends its time waiting. What swap buys is room for pages that are rarely used, so memory goes to the work at hand. It also buys time before the kernel has to stop programs.

### Swap areas and priorities

Each partition or file used as swap is a **swap area**. A server can have several, and each has a **priority**, a number:

- The kernel fills the highest-priority area first.
- Areas with equal priority are filled in turn, a page each.
- If you set no priority, each area gets a negative one, lower than the area turned on before it. So the first one turned on is preferred.

You set a priority with `-p` on the `swapon` command line, or with `pri=N` in the area's `/etc/fstab` line.

## Part 1 — A swap partition

### The idea

`/dev/sdb2` already exists, and the GUID Partition Table (GPT) on the disk marks it as type "Linux swap". But a partition type is only a note in the table, for people and tools to read. The kernel needs something on the partition itself: a **swap header**, written by `mkswap` into the first bytes of the area. The header carries a signature saying "this is swap", a universally unique identifier (UUID), and an optional label.

To make the swap come back after every boot, it also needs an `/etc/fstab` line. A swap line uses the same six fields as a mount line, but swap isn't joined into the folder tree, so the mount point is `none` and the type is `swap`.

### See it

The card shows why the job needs swap at all: what happens to each kind of page when memory runs out.

```show
title: "Where a page goes when memory is short"
text: "Step through the kernel making room: a file's page is dropped, a program's own page goes to swap, and comes back when it is touched."
simplifies: "The kernel's choice of which pages to free is far more involved (the vm.swappiness setting weighs the two kinds); the order of events is the same."
stage:
  nodes:
    prog: {at: [60, 130], icon: "⚙", label: "nightly job"}
    ram: {at: [270, 130], icon: "🧠", label: "memory"}
    file: {at: [480, 40], icon: "📄", label: "files on disk"}
    swap: {at: [480, 220], icon: "💾", label: "/dev/sdb2 (swap)"}
  links:
    - prog-ram
    - ram-file
    - ram-swap
tables:
  "pages":
    columns: [page, where]
    rows: []
simulate:
  - caption: "Memory is full. It holds file pages (the job's program code) and anonymous pages (the job's own data, which belongs to no file)."
    tables: {"pages": {set: [["program code", memory], ["job data", memory]]}}
  - caption: "A file page can simply be dropped: nothing is written, because the kernel can read it again from the file."
    send: [{from: ram, to: file, label: "drop", color: "#868e96"}]
    tables: {"pages": {set: [["program code", "file only"], ["job data", memory]]}}
  - caption: "The job's own data has no file to come from. The kernel writes it to swap (pages it out) and reuses the memory."
    send: [{from: ram, to: swap, label: "page out", color: "#1c7ed6"}]
    tables: {"pages": {set: [["program code", "file only"], ["job data", swap]]}}
  - caption: "The job touches that data again. The kernel reads it back from swap (pages it in). Nothing was killed, but the job waited for a disk: that is the trade swap makes."
    send: [{from: swap, to: ram, label: "page in", color: "#e8590c"}]
    tables: {"pages": {set: [["program code", "file only"], ["job data", memory]]}}
```

**Predict.** `/dev/sdb2` already has the GPT type Linux swap. Before `mkswap`, will `swapon` accept it?

**Task 1.** Write a swap header with the label `swap` on `/dev/sdb2`, add it to `/etc/fstab` by UUID, and turn it on from fstab:

```bash on:srv1
free -m | tail -1
mkswap -L swap /dev/sdb2
echo "UUID=$(blkid -s UUID -o value /dev/sdb2)  none  swap  sw  0 0" >> /etc/fstab
swapon -a
swapon --show
```

What each line does:

| Command | What it does |
|---|---|
| `free -m \| tail -1` | `free` reports memory and swap; `-m` gives sizes in MiB. `tail -1` keeps only the last line, the `Swap:` line, so you see the swap before you start. |
| `mkswap -L swap /dev/sdb2` | writes the swap header on `/dev/sdb2`. `-L swap` gives it the label `swap`. |
| `blkid -s UUID -o value /dev/sdb2` | reads the UUID that `mkswap` just wrote. `-s UUID` asks for only that tag, and `-o value` prints only its value, with no `UUID=` in front. |
| `echo "UUID=$(...)  none  swap  sw  0 0" >> /etc/fstab` | the shell first runs the command inside `$(...)` and pastes its output (the UUID) into the line. `>>` adds the line to the end of fstab. The six fields: what (`UUID=...`), where (`none`), type (`swap`), options (`sw`; Part 2 adds a priority here), dump flag `0`, check order `0`. |
| `swapon -a` | turns on every swap line in fstab that isn't on yet. |
| `swapon --show` | lists the swap areas that are on. |

```text
root@srv1:~# free -m | tail -1
Swap:              0           0           0
root@srv1:~# mkswap -L swap /dev/sdb2
Setting up swapspace version 1, size = 256 MiB (268431360 bytes)
LABEL=swap, UUID=24d7cabd-4185-4012-8122-d50ec26af618
root@srv1:~# echo "UUID=$(blkid -s UUID -o value /dev/sdb2)  none  swap  sw  0 0" >> /etc/fstab
root@srv1:~# swapon -a
root@srv1:~# swapon --show
NAME      TYPE      SIZE USED PRIO
/dev/sdb2 partition 256M   0B   -2
```

### What happened

Before Task 1 there was no swap at all: total, used and free were all `0`. The answer to the Predict is no. Measured on `srv1` before Task 1, `swapon /dev/sdb2` failed with `read swap header failed`, whatever the partition table said. `swapon` looks for the header on the device, and only `mkswap` writes it.

`mkswap` reports the area's size and the label and UUID it wrote; `blkid` read that same UUID back for the fstab line. `swapon --show` then lists one area, column by column:

- `NAME` `/dev/sdb2`: the device (or file) used as swap.
- `TYPE` `partition`: a partition, not a file.
- `SIZE` `256M` and `USED` `0B`: its size, and how much holds pages right now. Nothing needed swapping yet.
- `PRIO` `-2`: its priority. No priority was set, so it got the kernel's default for the first area turned on without one.

`free -m` now counts the new swap. Look at the memory line, too: it is the VM's memory, not a share for `srv1`.

```text
               total        used        free      shared  buff/cache   available
Mem:           23980        4982        6579          38       12876       18997
Swap:            255           0         255
```

Read in MiB: `total` is all the memory, `used` what programs hold, and `free` what nobody uses. `buff/cache` is mostly file pages, the kind the kernel can drop, and `available` is free(1)'s estimate of what new programs could get without swapping. The swap line says 255, not 256: `mkswap` reported 268431360 bytes, 4096 bytes short of 256 MiB, and `free -m` rounds down to whole MiB.

```quiz
question: "Why is the mount point of a swap line in fstab `none`?"
choices:
  - text: "Swap isn't a file system and joins no folder in the tree; the field is there because every fstab line has six"
    correct: true
    why: "fstab(5): for swap partitions, the second field should be specified as none."
  - text: "none tells the kernel to choose a folder for it"
    why: "Swap is never mounted anywhere: the kernel writes pages to the area's blocks directly."
  - text: "It turns the swap area off until swapon is run by hand"
    why: "That would be the noauto option; swapon -a turns this line on."
```

```quiz
question: "The GPT type of /dev/sdb2 said Linux swap before Task 1. What did mkswap add?"
choices:
  - text: "The swap header, with its signature, label and UUID, which swapon looks for"
    correct: true
    why: "A partition type is only a label in the table; swapon checks the device for the header mkswap writes (mkswap(8))."
  - text: "Nothing the kernel needs: the type is enough, mkswap only sets a label"
    why: "Measured on srv1 before Task 1: swapon /dev/sdb2 failed with 'read swap header failed', whatever the table said."
  - text: "A file system, so the kernel can store pages as files"
    why: "Swap has no files: the kernel writes whole pages to numbered slots in the area."
```

## Part 2 — A swap file

### The idea

Many servers have no spare partition. A file on an existing file system works as swap too, with two conditions.

**Every block must really exist.** Once swap is on, the kernel writes pages straight to the file's blocks on the disk, without going through the file system. So the file system can't add blocks later. A file made with `truncate -s 128M` has the right size but no blocks behind it yet: it is a **sparse file**, all "holes". Filling the file with zeros from `/dev/zero` with `dd` makes the file system give it every block now.

**Only root may read it.** Swap can hold anything any program had in memory, passwords and keys included. So the file gets mode `600`: read and write for its owner, root, and nothing for anyone else.

### See it

```show
title: "What swapon checks in a file"
text: "Step through swapon taking a file: it must have every block, and only root may read it."
simplifies: "swapon also reads the header mkswap wrote; that check is folded into the last step."
stage:
  nodes:
    swapon: {at: [60, 130], icon: "⌨", label: "swapon"}
    file: {at: [300, 130], icon: "📄", label: "/srv/data/swapfile"}
    kernel: {at: [520, 130], kind: server, label: "kernel"}
  links:
    - swapon-file
    - file-kernel
tables:
  "the file":
    columns: [check, result]
    rows: []
simulate:
  - caption: "Who may read it? Mode 600 and owner root: only root. A file others can read gets a warning, because swap can hold passwords."
    send: [{from: swapon, to: file, label: "stat", color: "#1c7ed6"}]
    tables: {"the file": {set: [[mode, "600 root"]]}}
  - caption: "Does every block exist? dd wrote 128 MiB of zeros, so yes. A file made with truncate has holes and is refused."
    tables: {"the file": {set: [[mode, "600 root"], [blocks, "all there"]]}}
  - caption: "The kernel maps the file's blocks once and from then on writes pages straight to them, past the file system. The file is now a swap area with priority 5, from its fstab line."
    send: [{from: file, to: kernel, label: "block map", color: "#2b8a3e"}]
    tables: {"the file": {set: [[mode, "600 root"], [blocks, "all there"], [state, "on, priority 5"]]}}
```

**Predict.** Why does the task fill the file from `/dev/zero` with `dd` instead of making a 128 MiB file in one step with `truncate -s 128M`?

**Task 2.** Make `/srv/data/swapfile`, 128 MiB, mode 600, add it to fstab with priority 5, and turn it on from fstab:

```bash on:srv1
dd if=/dev/zero of=/srv/data/swapfile bs=1M count=128 status=none
chmod 600 /srv/data/swapfile
mkswap /srv/data/swapfile
echo "/srv/data/swapfile  none  swap  sw,pri=5  0 0" >> /etc/fstab
swapon -a
swapon --show
```

| Command | What it does |
|---|---|
| `dd if=/dev/zero of=/srv/data/swapfile bs=1M count=128 status=none` | copies data. `if=/dev/zero` reads from `/dev/zero`, which gives endless zero bytes; `of=` writes to the new file. `bs=1M` copies in blocks of 1 MiB and `count=128` stops after 128 of them: 128 MiB. `status=none` prints nothing unless something goes wrong. |
| `chmod 600 /srv/data/swapfile` | sets the mode: read and write for the owner (root), nothing for the group or others. |
| `mkswap /srv/data/swapfile` | writes the swap header into the file, with no label this time. |
| `echo "/srv/data/swapfile  none  swap  sw,pri=5  0 0" >> /etc/fstab` | a swap line naming the file by its path. The options field `sw,pri=5` adds priority 5. |
| `swapon -a`, `swapon --show` | turn on what fstab lists and isn't on yet, and list what is on. |

```text
root@srv1:~# dd if=/dev/zero of=/srv/data/swapfile bs=1M count=128 status=none
root@srv1:~# chmod 600 /srv/data/swapfile
root@srv1:~# mkswap /srv/data/swapfile
Setting up swapspace version 1, size = 128 MiB (134213632 bytes)
no label, UUID=6a88a358-66aa-47fd-a353-75f28fa77b23
root@srv1:~# echo "/srv/data/swapfile  none  swap  sw,pri=5  0 0" >> /etc/fstab
root@srv1:~# swapon -a
root@srv1:~# swapon --show
NAME               TYPE      SIZE USED PRIO
/dev/sdb2          partition 256M   0B   -2
/srv/data/swapfile file      128M   0B    5
```

### What happened

`swapon -a` left `/dev/sdb2` alone, because it was already on, and turned on the new line. Now there are two areas. The file shows `TYPE` `file` and `PRIO` `5`, taken from `pri=5` in its fstab line. Because 5 is higher than -2, the kernel would now fill the file first, which is the wrong way round; Part 3 fixes that.

Why `swapon -a` and not `swapon /srv/data/swapfile`? Given a path, `swapon` turned the file on with priority `-3`, the next default down, and ignored the `pri=5` in its fstab line. `-a` reads each line's options.

The card's two checks, as `srv1` printed them. A file made with `truncate`, the answer to the Predict, is refused:

```text
swapon: /srv/data/holes: skipping - it appears to have holes.
```

The swap file before `chmod 600` gets a warning from both `mkswap` and `swapon`, and is still used:

```text
mkswap: /srv/data/swapfile: insecure permissions 0644, fix with: chmod 0600 /srv/data/swapfile
swapon: /srv/data/swapfile: insecure permissions 0644, 0600 suggested.
```

A swap file can't live on the container's own root: `swapon /swapfile` there fails with `Invalid argument`, because the root is an overlay file system, which doesn't support swap files. On a real server the root is usually ext4 or XFS, and both do.

```quiz
question: "You made a swap file with truncate -s 128M and mkswap. What happens at swapon?"
choices:
  - text: "It is refused: the file has holes, blocks that don't exist on the disk"
    correct: true
    why: "Measured on srv1: swapon prints 'skipping - it appears to have holes'. The kernel writes to the file's blocks directly, so they must all exist; fill it with dd."
  - text: "It works, and the file system allocates blocks as pages arrive"
    why: "Swap bypasses the file system when it writes, so there is no one to allocate the missing blocks."
  - text: "It works, but slowly"
    why: "It doesn't start at all."
```

```quiz
question: "The swap file still has mode 0644. What does swapon do?"
choices:
  - text: "Warns 'insecure permissions 0644, 0600 suggested' and uses it anyway"
    correct: true
    why: "Measured on srv1: both mkswap and swapon warn but don't refuse. Fix it, because every user could then read what programs had in memory."
  - text: "Refuses it until you run chmod 600"
    why: "It only warns; that is why the task sets the mode itself."
  - text: "Nothing: modes don't matter for swap"
    why: "The kernel doesn't need them, but a readable swap file lets any user read swapped-out memory, passwords included."
```

## Part 3 — Priorities

### The idea

The partition has a stretch of disk to itself; the file shares its file system with the office's data. So the partition should fill first, and the file only when the partition is full. That means giving the partition a higher priority than the file's 5, here 10.

There is a catch. The kernel reads an area's priority once, when the area is turned on. Editing fstab changes nothing for an area that is already on. So you change the line, turn the partition off with `swapoff`, and turn it on again with `swapon -a`.

### See it

```show
title: "Which swap area the kernel fills first"
text: "Step through swapon --show after each task: the priority of each area, and the order the kernel would use them in."
simplifies: "USED stays 0B: the lab never runs short of memory, so no pages went out. The fill order is the rule from swapon(8), not a measurement. Areas with the same priority are filled in turn, a page each; that case isn't drawn."
scene: {type: table, from: "storage-disks-swap README, Tasks 1-3 (swapon --show)"}
tables:
  "swapon --show":
    columns: [NAME, TYPE, SIZE, USED, PRIO]
    rows: []
simulate:
  - caption: "Task 1: the partition is the only swap area. With no pri= in fstab, the kernel gives it a negative priority, -2."
    tables: {"swapon --show": {set: [["/dev/sdb2", partition, 256M, 0B, "-2"]]}}
    mark: {"swapon --show": {"/dev/sdb2": {PRIO: info}}}
  - caption: "Task 2: the file joins with pri=5. Higher priority is used first (swapon(8)), so right now the file would fill before the partition: the wrong way round."
    tables: {"swapon --show": {set: [["/srv/data/swapfile", file, 128M, 0B, "5"]]}}
    mark: {"swapon --show": {"/srv/data/swapfile": {PRIO: warn}, "/dev/sdb2": null}}
  - caption: "Task 3: pri=10 in fstab, then swapoff and swapon -a. The kernel reads the priority only when an area is turned on."
    tables: {"swapon --show": {set: [["/dev/sdb2", partition, 256M, 0B, "10"]]}}
    mark: {"swapon --show": {"/dev/sdb2": {PRIO: ok}, "/srv/data/swapfile": null}}
  - caption: "Now the partition, 10, fills first and the file, 5, only once the partition is full: the overflow, as intended. Together they give 384 MiB."
    mark: {"swapon --show": {"/dev/sdb2": ok, "/srv/data/swapfile": muted}}
```

**Predict.** After you change `pri=` in fstab, will `swapon --show` show the new priority at once?

**Task 3.** Give the partition priority 10 in fstab, then apply it:

```bash on:srv1
sed -i "/^UUID=$(blkid -s UUID -o value /dev/sdb2) /s/ sw  0 0/ sw,pri=10  0 0/" /etc/fstab
swapoff /dev/sdb2
swapon -a
swapon --show
```

| Command | What it does |
|---|---|
| `sed -i "/^UUID=... /s/ sw  0 0/ sw,pri=10  0 0/" /etc/fstab` | edits fstab in place (`-i`). The shell first fills in the partition's UUID with `blkid`, as in Task 1. `/^UUID=... /` picks only the line that starts with that UUID. On that line, `s/ sw  0 0/ sw,pri=10  0 0/` replaces the options `sw` with `sw,pri=10`, keeping the last two fields. |
| `swapoff /dev/sdb2` | turns the partition off. Any pages in it are first read back into memory. |
| `swapon -a` | turns on every fstab swap line that is off: the partition, now with `pri=10`. |
| `swapon --show` | lists the areas and their priorities. |

```text
root@srv1:~# sed -i "/^UUID=$(blkid -s UUID -o value /dev/sdb2) /s/ sw  0 0/ sw,pri=10  0 0/" /etc/fstab
root@srv1:~# swapoff /dev/sdb2
root@srv1:~# swapon -a
root@srv1:~# swapon --show
NAME               TYPE      SIZE USED PRIO
/dev/sdb2          partition 256M   0B   10
/srv/data/swapfile file      128M   0B    5
```

### What happened

The answer to the Predict is no: the new priority appeared only after the partition was turned off and on again. Now `/dev/sdb2` has `PRIO` `10` and the file `5`, so the kernel fills the partition first and uses the file only as overflow. Together they give 384 MiB of swap (256 + 128).

`swapoff` moves every page in an area back into memory before it lets go. Here the areas were empty (`USED` `0B`), so it was instant. On a busy server it can take a while, and it fails if there isn't room in memory. `/proc/swaps` holds the same list as `swapon --show`, for programs to read.

```quiz
question: "You changed pri= in fstab, but swapon --show still shows the old priority. Why?"
choices:
  - text: "The priority is read when the area is turned on; turn it off and on with swapoff and swapon -a"
    correct: true
    why: "swapon reads the line's options when it turns an area on. A running area keeps the priority it got then."
  - text: "systemctl daemon-reload is needed first"
    why: "swapon -a reads fstab itself; the daemon-reload warning is about systemd's generated units, not the kernel's swap areas."
  - text: "fstab priorities only take effect at boot"
    why: "swapon -a applies them whenever it turns an area on."
```

```quiz
question: "The partition has priority 10 and the file 5. Memory runs short. Where do the first pages go?"
choices:
  - text: "All to the partition, until it is full; then to the file"
    correct: true
    why: "swapon(8): higher priority areas are used before lower ones. Only areas with the same priority share the pages in turn."
  - text: "Shared between the two, two pages to the partition for each one to the file"
    why: "Priorities aren't weights; the lower one is used only once the higher one is full."
  - text: "To the file, because it is smaller"
    why: "Size doesn't decide; the priority does."
```

## Verify

```console
labctl check storage-disks-swap
```

The **Checks** panel runs the same checks.

## Security lens

- Swap holds whatever programs had in memory, including passwords and keys. A swap file must be mode 600 and owned by root; `swapon` warns about one that others can read.
- A disk that held swap still holds those pages after the server is switched off. Wipe it before it leaves the building, or encrypt swap.
- Swap hides a memory shortage for a while. Watch `free -m` and the `USED` column of `swapon --show`: swap that is always in use means the server needs more memory, not more swap.

## Further consideration

1. Two swap areas with the same priority, on two different disks. How would the kernel use them, and why can that be faster than one area?
2. A server has no free partition and its root is XFS. What do you need to check before you make a swap file on it?

## Reference

- [swapon(8)](https://man7.org/linux/man-pages/man8/swapon.8.html): `-a`, `--show` and its columns, `swapoff`, priorities and their default, files with holes refused, the permission warning (all Parts)
- [mkswap(8)](https://man7.org/linux/man-pages/man8/mkswap.8.html): the swap header, `-L` and the UUID; making a swap file with `dd` (Parts 1 and 2)
- [swapon(2)](https://man7.org/linux/man-pages/man2/swapon.2.html): how the kernel uses priorities, highest first and equal ones in turn (Concepts, Part 3)
- [fstab(5)](https://man7.org/linux/man-pages/man5/fstab.5.html): swap lines with `none` and `swap` (Part 1)
- [blkid(8)](https://man7.org/linux/man-pages/man8/blkid.8.html): `-s` and `-o value` (Part 1)
- [dd(1)](https://man7.org/linux/man-pages/man1/dd.1.html): `if=`, `of=`, `bs=`, `count=`, `status=none`; [chmod(1)](https://man7.org/linux/man-pages/man1/chmod.1.html): modes (Part 2)
- [sed(1)](https://man7.org/linux/man-pages/man1/sed.1.html): `-i`, addresses and `s` (Part 3); [bash(1)](https://man7.org/linux/man-pages/man1/bash.1.html), Command Substitution: `$(...)` (Parts 1 and 3)
- [proc(5)](https://man7.org/linux/man-pages/man5/proc.5.html): `/proc/swaps`; [free(1)](https://man7.org/linux/man-pages/man1/free.1.html): the columns, `available` (Parts 1 and 3)
- [Linux memory management documentation, concepts](https://docs.kernel.org/admin-guide/mm/concepts.html): pages, anonymous memory, the page cache, and reclaim by dropping file pages or swapping out anonymous ones (Concepts)
- Measured on `srv1`: every output above, `swapon /dev/sdb2` failing before `mkswap`, the default priority from `swapon` with a path, the holes and permission messages, and the overlay root refusing a swap file (all Parts)
