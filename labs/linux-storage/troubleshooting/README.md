# Storage troubleshooting

## Introduction

**What it is and the problem it solves.** The reading `storage-primer` laid out the storage stack, and the labs of this module built it layer by layer, from partitions to shares on another server. When something goes wrong in that stack, the person who notices sees only the top of it: a folder, a file, a message. The cause sits somewhere underneath, and every layer above it passes the trouble on. Troubleshooting is the walk from what the user sees down to the layer that is wrong, asking each layer in turn what it thinks.

**Where the method comes from.** Guessing is fast when the guess is right, and costly when it isn't. Google's book on running large systems lists latching on to the cause of a past problem among the common traps, and describes good troubleshooting as a loop instead: look at the system, think of causes, test one, and let the answer choose the next ([Site Reliability Engineering, chapter 12](https://sre.google/sre-book/effective-troubleshooting/)). Concepts turns that loop into steps for storage.

**Where this lab fits.** It is the last lab of the module on disks, file systems and mounts, after `storage-health`. It draws on the tools of the whole module, with one ticket per Part.

## Before you start

- `storage-disks-mounts`: fstab, `mount -a`, mount units, `findmnt`.
- `storage-lvm-extend`: physical volumes, volume groups, `lvextend` and its `-r`.
- `storage-network-nfs`: Network File System (NFS) exports, `exportfs`, `showmount` and NFS version 4.
- `storage-health`: `df` against `du`. This lab adds `lsof`, which lists open files and the programs that hold them.
- From the networking basics: an address with its prefix length, a ping, and a port on which a server listens.
- From the processes and systemd module: services, their states, and reading a unit's log.

## Scenario

It is Monday morning at the office. Both servers were restarted over the weekend, and three tickets are waiting. Each ticket is a single fault, described by someone who sees only its effect.

Work them one at a time. Read what the system says, find the layer that is wrong, fix only that, and confirm with the check the user would make.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `nas1` | Linux (Debian 13, systemd) | the office file server, NFS | `eth1` `192.168.29.10/24` |
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.29.21/24` |

| Ticket | From | What they wrote |
|---|---|---|
| 1 | the office manager | "Since the weekend `/mnt/projects` on `srv1` is empty. Our plans were in there!" |
| 2 | the reports team | "`/srv/data` is 98% full, but there's hardly anything in it." |
| 3 | the archivist | "You added a second disk to the archive on Friday. It's still full." |

Rules for the fixes:

- the projects share stays limited to the office network, `192.168.29.0/24`;
- the report service on `srv1` keeps running;
- no archived scan is deleted.

The **Checks** panel's baselines watch all three rules. The **Tests** panel has one button per ticket with the first commands to look at. You are `root` on both nodes.

> **What's real here.** Both servers are lab containers on the lab's virtual machine (VM), each running systemd as its first process, and they share the VM's kernel. The NFS server, systemd, the Logical Volume Manager (LVM) tools, ext4 and the commands you use are the real Debian 13 programs, so they behave as on a real server.
>
> Three things differ. The weekend restart didn't happen: the lab's setup leaves each server in the state the scenario describes, and starts `srv1`'s network mounts the way boot does. `srv1`'s disks are image files in the VM, attached through loop devices and named `/dev/sdb`, `/dev/sdc` and `/dev/sdd`, as in series `storage-disks`; `lsblk` reads the kernel's own list, so it may show them by their loop names. And `nas1` keeps its shares in small file systems in memory (tmpfs), because the NFS server won't export a container's own root, as in series `storage-network`.

## Concepts for this lab

### A method for every ticket

Users describe what they see; the fault is somewhere underneath. A method walks from one to the other.

Why bother with a method, when a good guess is faster? A guess is fast when it is right. When it is wrong, it sends you down a path that is hard to leave. Google's book on running large systems lists this among the common traps: people latch on to the cause of a past problem and reason that, since it happened once, it must be happening again.

The book describes good troubleshooting as a loop instead. You look at the system, think of possible causes, test one, and use the answer to choose the next ([Site Reliability Engineering, chapter 12](https://sre.google/sre-book/effective-troubleshooting/)). For storage, the loop looks like this:

```mermaid
flowchart TD
  A["Read the symptom from the system, not from the ticket"] --> B["List the layers between the user and the data"]
  B --> C["Ask each layer what it thinks, bottom up or top down"]
  C --> D["The first layer that disagrees with its neighbor is the fault"]
  D --> E["Fix that layer only, then repeat the user's check"]
  E -->|still broken| C
  E -->|works| F["Would it survive a restart?"]
```

**Read the symptom from the system.** "Empty", "full" and "still full" are what users see. `findmnt`, `systemctl status`, `df` and `lvs` say what the system sees, in words you can look up.

**List the layers.** Storage is a stack, like a building's floors. Each layer has its own tool, and each tool reports that layer's own idea of the truth:

| Layer | Ask it with |
|---|---|
| disk, partition | `lsblk`, `sfdisk -l`, `pyite-disks list` |
| LVM physical volume, volume group, logical volume | `pvs`, `vgs`, `lvs` |
| file system | `df -h`, `df -i`, `tune2fs -l`, `xfs_info` |
| files | `du`, `ls`, `find` |
| programs holding files | `lsof`, `/proc/PID/fd` (Process Identifier (PID): the program's number) |
| mounts | `findmnt`, `/etc/fstab`, `systemctl status MOUNT.mount` |
| the far side of a network mount | the server's own service, export list and logs |

**Why go in order?** The lesson's own reasoning is that each layer stands on the one below, so a fault low down shows up as odd behavior everywhere above it. If you jump around, you can spend an hour on a layer that is only passing on somebody else's problem.

The same book advises starting at one end of the stack and examining each part in turn. In a very large system that is too slow, so you test in the middle and keep the half that misbehaves ([Site Reliability Engineering, chapter 12](https://sre.google/sre-book/effective-troubleshooting/)). Storage on one server has few enough layers to walk through them all.

In the lesson's own view, a layer that turns out to be healthy isn't wasted time. It is one place you never have to look again, provided you wrote it down.

**Read before you change.** This is the lesson's own advice. Reading is free: you can do it twice and get the same answer. A change isn't. It can wipe out the evidence, and it can alter the result of the next test.

If you change three things at once and the problem goes away, you don't know which one mattered, or whether the other two broke something else. So collect the facts first, then change one thing, check, and note what you did. If it didn't help, your notes tell you how to put it back.

<details class="deeper"><summary>Going deeper: what makes a good test</summary>

The best test splits the possible causes into two groups and rules one of them out, whatever the answer is. Before you run a command, ask yourself what you would conclude from each possible result. If the answer is "the same either way", pick another command.

Try the likely and harmless tests first. And watch where you test from: a check that passes on your own machine says little about the machine that has the problem, because something in between may treat the two differently. Some tests only suggest an answer without proving it. The book's advice is to keep clear notes of your ideas, the tests you ran and the results you saw ([Site Reliability Engineering, chapter 12, Test and Treat](https://sre.google/sre-book/effective-troubleshooting/)).

</details>

**The first layer that disagrees is the fault.** A layer only knows what the one below told it when it last asked. When two neighbors disagree, the one that didn't hear the news is behind.

**Would it survive a restart?** A fix typed by hand lasts until the next boot, unless the configuration says the same thing. Both servers restarted over the weekend, so ask that question for every ticket.

## Part 1 — Ticket 1: /mnt/projects is empty

### Where to look

An empty mount point usually means nothing is mounted on it: you are looking at the folder underneath. So work in three steps:

1. Confirm whether anything is mounted there.
2. Ask systemd why not.
3. Read the NFS client's own error. Its words tell you which side of the network to look at.

The client connects to the server over the Transmission Control Protocol (TCP), on port 2049. Each place the connection can stop gives a different error, as the card shows.

```show
title: "Who answers an NFS mount"
text: "Step through a healthy mount of an NFS share through its systemd unit, and the place where each kind of error would come from."
simplifies: "A healthy run from the NFS lab, ws1 mounting nas1:/projects, not this lab's srv1. Repeated GETATTR calls (read a file's details) are left out; times are from tcpdump on nas1."
scene:
  type: ladder
  from: "throwaway run of storage-network-nfs: journalctl, tcpdump on nas1, TShark 4.2.2"
  parties: [{systemd: systemd}, {client: mount.nfs}, {kernel: "nas1 kernel (TCP)"}, {nfsd: "nas1 nfsd :2049"}]
simulate:
  - caption: "systemctl start mnt-projects.mount, as at boot: systemd logs Mounting mnt-projects.mount and runs the mount for the fstab line."
    send: [{from: systemd, to: client, label: "mnt-projects.mount"}]
  - caption: "The client opens a TCP connection to port 2049 (SYN). nas1's kernel answers (SYN, ACK). With no answer at all, mount.nfs ends with timed out or No route to host: look at the network."
    send: [{from: client, to: kernel, label: "connect to 2049 (SYN)", time: "+0.0 ms"}, {from: kernel, to: client, label: "yes (SYN, ACK)", time: "+0.1 ms"}]
  - caption: "Something listens on 2049, so the connection stands. Had nothing listened, nas1's kernel would answer with a reset (RST): Connection refused, so look at the NFS server on nas1."
    mark: {kernel: {text: "port 2049 open", tone: ok}}
  - caption: "Now nfsd itself talks: a test call (NULL), then the client introduces itself and opens a session (EXCHANGE_ID, CREATE_SESSION)."
    send: [{from: client, to: nfsd, label: "hello (NULL, EXCHANGE_ID)", time: "+0.8 ms"}, {from: client, to: nfsd, label: "open a session (CREATE_SESSION)", time: "+5.5 ms"}, {from: nfsd, to: client, label: "session open", time: "+6.4 ms"}]
  - caption: "The client asks for the share (SECINFO_NO_NAME, PUTROOTFH, LOOKUP projects). nfsd checks the client and the path against its export table. A refusal here reads access denied by server: look at /etc/exports on nas1."
    send: [{from: client, to: nfsd, label: "projects, please (LOOKUP)", time: "+27.7 ms"}, {from: nfsd, to: client, label: "handle of projects", time: "+28.9 ms"}]
    mark: {nfsd: {text: "client allowed", tone: ok}}
  - caption: "systemd logs Mounted mnt-projects.mount, 62 ms after Mounting. Three places could have stopped it: the network, nas1's kernel, or nas1's NFS server. The client's exact words say which."
    send: [{from: client, to: systemd, label: "mounted"}]
    mark: {systemd: {text: "active", tone: ok}}
```

Start on `srv1`:

```bash on:srv1
findmnt /mnt/projects
systemctl --failed
systemctl status mnt-projects.mount --no-pager -l
journalctl -b -u mnt-projects.mount --no-pager
```

| Command | What it tells you |
|---|---|
| `findmnt /mnt/projects` | what is mounted on that folder; no output means nothing is |
| `systemctl --failed` | every unit systemd tried to start and marked as failed |
| `systemctl status mnt-projects.mount --no-pager -l` | the mount unit's state and its last log lines; `--no-pager` prints straight to the terminal, `-l` doesn't cut long lines |
| `journalctl -b -u mnt-projects.mount --no-pager` | every log line of that unit (`-u`) since this boot (`-b`) |

systemd may not pass the client's words on. `mount.nfs` keeps retrying for two minutes by default (`retry=` in nfs(5)), and systemd gives a mount 90 seconds. So a run of this kind of failure can end with only:

```text
mnt-projects.mount: Mounting timed out. Terminating.
mnt-projects.mount: Failed with result 'timeout'.
```

A timeout from systemd says nothing about where the mount got stuck. Then test each layer yourself:

- the name and the network: `getent hosts nas1` (what address the name gives), `ping -c1 nas1` (one ping);
- the port: `timeout 5 bash -c 'echo > /dev/tcp/nas1/2049'`, which tries a TCP connection to port 2049 and gives up after 5 seconds;
- on `nas1`, the server itself: its service, `exportfs -v` (what it is serving now) and `/etc/exports` (what it is configured to serve).

**Predict.** Which of the three errors in the card would you expect if `nas1` were switched off, and which if it were up but its export list left `srv1` out?

**Task 1.** Make `/mnt/projects` on `srv1` show nas1's projects share again, mounted by its systemd unit, in a way that also survives a restart of both servers. Keep the share limited to the office network.

## Part 2 — Ticket 2: /srv/data is full but nearly empty

### Where to look

`df` asks the file system how many blocks are in use; `du` adds up the files it can reach by name (`storage-health`). When `df` says much more than `du`, blocks are held by something without a name in the folder tree. The usual candidates:

| Candidate | How to see it |
|---|---|
| a file that was deleted while a program still had it open | `lsof +L1` (open files with no name left), `ls -l /proc/*/fd` |
| files in the mount point folder, hidden under a mount | unmount, or bind-mount `/` elsewhere and look underneath |
| a file system mounted twice, counted once | `findmnt` |

The card shows why the first candidate is possible at all.

```show
title: "A name and an inode"
text: "Step through deleting a file that a program still has open."
simplifies: "One program and one file; a file can have several names (hard links) and be open in many programs."
stage:
  nodes:
    dir: {at: [40, 60], icon: "📁", label: "folder entry"}
    prog: {at: [40, 220], kind: server, label: "a program"}
    inode: {at: [300, 130], icon: "🪪", label: "inode"}
    blocks: {at: [540, 130], icon: "🧱", label: "data blocks"}
  links:
    - dir-inode
    - prog-inode
    - inode-blocks
tables:
  "inode":
    columns: [field, value]
    rows: []
simulate:
  - caption: "A file is an inode with its blocks. A name in a folder points to it, and so does every program that has it open."
    send: [{from: dir, to: inode, label: "name", color: "#1c7ed6"}, {from: prog, to: inode, label: "open", color: "#2b8a3e", at: 0.3}]
    tables: {"inode": {set: [[links, "1"], ["open by", "1 program"]]}}
  - caption: "rm removes the name: du can no longer find the file, and ls doesn't list it."
    tables: {"inode": {set: [[links, "0"], ["open by", "1 program"]]}}
  - caption: "The kernel frees the blocks only when the last name is gone and no program has the file open. Until then df still counts them."
    send: [{from: prog, to: inode, label: "still writing", color: "#2b8a3e"}, {from: inode, to: blocks, label: "held", color: "#e8590c", at: 0.4}]
    tables: {"inode": {set: [[links, "0"], ["open by", "1 program"], [blocks, "still in use"]]}}
```

In the card's table, `links` is the number of names that point to the inode, and `open by` the number of programs that have it open.

```bash on:srv1
df -h /srv/data
du -xsh /srv/data
lsof +L1
```

| Command | What it tells you |
|---|---|
| `df -h /srv/data` | the file system's own count of used and free space |
| `du -xsh /srv/data` | one total (`-s`) of the files found by name, on this file system only (`-x`), in human units (`-h`) |
| `lsof +L1` | open files whose link count is below 1, that is, files with no name left; the `COMMAND` and `PID` columns say which program holds each |

**Predict.** The rules say the report service keeps running. Whatever you change, how will you confirm afterwards that you kept that rule?

**Task 2.** Give `/srv/data` its space back, below half full, with the report service still running.

## Part 3 — Ticket 3: the archive is still full

### Where to look

Growing a file system on LVM takes three steps, each at its own layer:

1. the volume group gets the new disk (`vgextend`);
2. the logical volume gets the space (`lvextend`);
3. the file system grows into it (`resize2fs` for ext4, `xfs_growfs` for XFS).

`lvextend -r` does steps 2 and 3 together. Each layer knows only what it was told, so ask every layer how big the archive is, from the disks up:

```show
title: "Four answers to one question"
text: "Step through asking each layer of the archive how big it is."
simplifies: "Two disks in one volume group with one logical volume; the sizes are left for you to read."
stage:
  nodes:
    disks: {at: [40, 130], icon: "💾", label: "sdc, sdd"}
    vg: {at: [220, 130], icon: "🗄", label: "vgarch"}
    lv: {at: [400, 130], icon: "📦", label: "archive"}
    fs: {at: [580, 130], icon: "📂", label: "/srv/archive"}
  links:
    - disks-vg
    - vg-lv
    - lv-fs
tables:
  "how big?":
    columns: [layer, tool]
    rows: []
simulate:
  - caption: "The disks: lsblk shows each disk's size and what sits on it."
    send: [{from: disks, to: vg, label: "lsblk", color: "#1c7ed6"}]
    tables: {"how big?": {set: [[disks, lsblk]]}}
  - caption: "The volume group: vgs says how much it has and how much is still free; pvs says which disks it is on."
    send: [{from: vg, to: lv, label: "pvs, vgs", color: "#1c7ed6"}]
    tables: {"how big?": {set: [[disks, lsblk], ["volume group", "pvs, vgs"]]}}
  - caption: "The logical volume: lvs gives its size, what the file system can grow into."
    send: [{from: lv, to: fs, label: "lvs", color: "#1c7ed6"}]
    tables: {"how big?": {set: [[disks, lsblk], ["volume group", "pvs, vgs"], ["logical volume", lvs]]}}
  - caption: "The file system: df's Size, and tune2fs -l's block count times block size. Write the four sizes side by side and compare each with its neighbor."
    tables: {"how big?": {set: [[disks, lsblk], ["volume group", "pvs, vgs"], ["logical volume", lvs], ["file system", "df, tune2fs -l"]]}}
```

```bash on:srv1
lsblk /dev/sdc /dev/sdd
pvs; vgs vgarch; lvs vgarch
df -h /srv/archive
tune2fs -l /dev/vgarch/archive | grep -E "^Block (count|size)"
```

| Command | What it tells you |
|---|---|
| `lsblk /dev/sdc /dev/sdd` | each disk's size, and what sits on it |
| `pvs` | each physical volume (a disk given to LVM), its volume group, its size and free space |
| `vgs vgarch` | the volume group's size (`VSize`) and what is not yet given to a logical volume (`VFree`) |
| `lvs vgarch` | each logical volume in the group and its size (`LSize`) |
| `df -h /srv/archive` | the file system's size and use |
| `tune2fs -l … \| grep -E "^Block (count\|size)"` | the file system's size in blocks, and the size of one block |

**Predict.** Suppose two neighboring layers give different sizes. Which of the two is behind, and what decides whether catching it up needs the file system unmounted?

**Task 3.** Give `/srv/archive` room for new scans again, without deleting any scans and without unmounting it.

## Summary

- A ticket describes what a user sees. Turn it into what the system sees before you look for a cause.
- Storage is a stack of layers, and each layer has a tool that reports only that layer's own view. Ask them in order, and look for the first one that disagrees with its neighbor.
- Read before you change. Then change one thing, check it, and note what you did.
- A network mount involves the network, the server's kernel and the server's NFS service. Each can stop it with a different error, so the client's exact words matter.
- A timeout reported by systemd doesn't say where a mount got stuck. Test the name, the network, the port and the server yourself.
- The file system's own count of used space includes blocks that no name leads to. A count of the files found by name doesn't.
- Growing storage on LVM touches the volume group, the logical volume and the file system. Each knows only what it was told.
- Confirm a fix with the check the user would make, keep to the rules of the ticket, and ask whether it survives a restart.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Symptom | What the user sees, which may be far from the fault | A method for every ticket |
| Layer | One floor of the storage stack, with its own tool and its own view | A method for every ticket |
| Mount unit | The systemd unit that performs one mount and records how it went | Part 1 |
| Export list | What the server is configured to share, and with whom | Part 1 |
| Link count | The number of names that point to an inode | Part 2 |
| Open file | A file a program is using; its blocks stay in use until it is closed, with or without a name | Part 2 |
| Physical volume | A disk given to LVM | Part 3 |
| Volume group | The pool of space that physical volumes form | Part 3 |
| Logical volume | The piece of a volume group that a file system sits on | Part 3 |

## Verify

```console
labctl check storage-troubleshooting
```

The **Checks** panel runs the same checks, the baselines included.

## Security lens

- Opening an export wider (`*`, or a bigger subnet) can make a mount error go away, and it gives every host in that range the share. Find the real cause instead.
- Restarting a service interrupts whoever uses it. Know what it does first, and prefer the program's own way to reload.
- A full archive tempts people to delete "old" data. Ask every layer how big it is before deciding anything has to go.

## Further consideration

1. Which of the three faults would a monitoring check have caught before a user did, and what would that check measure?
2. Ticket 1 came in after a restart. Which settings, on the client and on the server, decide whether a network mount comes back by itself after both restart?
3. Growing storage on LVM touches several layers. Which tools grow more than one layer in one command, and why might a tool that grows only one layer not warn you?

## Reference

- [systemd.mount(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.mount.html) and [systemd-fstab-generator(8)](https://www.freedesktop.org/software/systemd/man/latest/systemd-fstab-generator.html): mount units from fstab, `remote-fs.target` (Part 1)
- [nfs(5)](https://man7.org/linux/man-pages/man5/nfs.5.html): mount options, `hard`, `retry`, and how the client reports errors (Part 1)
- [exports(5)](https://man7.org/linux/man-pages/man5/exports.5.html) and [exportfs(8)](https://man7.org/linux/man-pages/man8/exportfs.8.html): the export list and `-v` (Part 1)
- [systemctl(1)](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html): `--failed`, `status`, `enable --now` (Part 1)
- [journalctl(1)](https://www.freedesktop.org/software/systemd/man/latest/journalctl.html): `-b`, `-u` and `--no-pager` (Part 1)
- [lsof(8)](https://man7.org/linux/man-pages/man8/lsof.8.html): `+L1` (Part 2)
- [unlink(2)](https://man7.org/linux/man-pages/man2/unlink.2.html): a file is removed when its last name is gone and no process has it open (Part 2)
- [lvextend(8)](https://man7.org/linux/man-pages/man8/lvextend.8.html): `-r` (Part 3)
- [pvs(8)](https://man7.org/linux/man-pages/man8/pvs.8.html), [vgs(8)](https://man7.org/linux/man-pages/man8/vgs.8.html) and [lvs(8)](https://man7.org/linux/man-pages/man8/lvs.8.html): what each layer of LVM reports (Part 3)
- [resize2fs(8)](https://man7.org/linux/man-pages/man8/resize2fs.8.html): growing a mounted ext4 file system online, shrinking only unmounted (Part 3)
- [xfs_growfs(8)](https://man7.org/linux/man-pages/man8/xfs_growfs.8.html): XFS grows while mounted, and shrinks only in limited cases (Part 3)
- Measured on `srv1` and `nas1`: every output above (all Parts)
- [Effective Troubleshooting](https://sre.google/sre-book/effective-troubleshooting/), chapter 12 of Site Reliability Engineering, Google: the loop of observing and testing, common traps, working through a stack, and designing tests (Introduction, Concepts)
