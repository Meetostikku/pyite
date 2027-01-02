# Sharing a folder with NFS

## Introduction

**What it is and the problem it solves.** The reading `storage-primer` tells how Linux puts every file system into one tree of folders, whether it lives on a local disk or on another server across the network. This lab does the second kind. Without a shared folder, people copy files from machine to machine, and soon nobody knows which copy is the latest. A network file system lets a workstation mount a folder of a file server into its own tree, so programs open and save those files as if they were local, and every workstation sees the same ones.

**Where it came from.** The work on the Network File System (NFS) at Sun Microsystems began in March 1984 ([Sandberg, Sun Microsystems](https://www.cs.ucf.edu/~eurip/papers/sandbergnfs.pdf)). Sun's goals and the design they led to are in Concepts.

**Where this lab fits.** It is lab 1 of the series `storage-network` in the module on disks, file systems and mounts. It shares folders from `nas1` and mounts them on `ws1` by hand, from fstab and with a mount unit of your own, building on the fstab of `storage-disks-mounts`. `storage-network-autofs` then mounts shares only while they are in use.

## Before you start

- `storage-primer`: what mounting does, and a file system as a tree of folders.
- The mounting lab of the disks series: the six fields of a line in fstab. Part 3 repeats them for a network share.
- From the users and permissions module: user and group numbers, file modes, and the setgid bit on a folder.
- From the processes and systemd module: units, targets, and what enabling and starting a unit do.
- Network basics: an address with its prefix length, such as /24, and a port as the number a service listens on.

## Scenario

The office keeps its project files on `nas1`, the file server. Until now people copied files back and forth. From today the workstation `ws1` should see the projects folder as if it were a local one, every time it starts. It should also see the annual reports of past years, which nobody may change.

In this lab you share the folders with the **Network File System (NFS)**, mount them on `ws1`, and make the mounts come back at every start.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `nas1` | Linux (Debian 13, systemd) | the file server | `eth1` 192.168.29.10/24 |
| `ws1` | Linux (Debian 13, systemd) | a workstation | `eth1` 192.168.29.21/24 |

Both nodes know each other by name from `/etc/hosts`. Each Linux account has a user number, its User Identifier (UID). `alice` (UID 1001) and `bob` (1002) exist on both machines with the same numbers. `carol` is 1003 on `nas1` but 1004 on `ws1`, on purpose: Part 2 shows what that does.

> **What's real here.** The NFS server, the NFS client, systemd and the mount commands are the real Debian 13 programs, and the traffic between the two nodes is real NFS. Four things differ from a real office:
>
> - **Two containers, one kernel.** `nas1` and `ws1` are containers on the lab virtual machine (VM), and they share its Linux kernel. Linux's NFS server runs inside the kernel, so `nas1`'s server is the VM kernel's. A real file server is its own machine with its own kernel.
> - **The shares live in memory.** On a real server each share would be a folder on a disk or a volume. A container's own root is an overlay file system (layers stacked from the container image), and the kernel's NFS server refuses to export it. So `nas1` keeps each share in its own small **tmpfs**, a file system held in memory, and `/srv/nfs` itself is a tmpfs too. A tmpfs loses its files when it is unmounted (tmpfs(5)), so the files exist only while the lab runs.
> - **One cable.** The two nodes are joined by one direct link, `eth1` to `eth1`. A real office has switches and other machines between them.
> - **No restart.** The lab never restarts `ws1`. In Parts 3 and 4 you start the same systemd units that a boot would start, and read how they are hooked into the boot.

## Concepts for this lab

### A file system over the network

NFS lets a client mount a folder of a server into its own tree. Programs on the client then open, read and write files there as on a local disk. Behind the scenes, the client turns every file operation into a request to the server.

On Linux the server runs in the kernel, as `nfsd`. Two helper programs run beside it (exports(5), nfs(5)):

- `rpc.mountd` answers mount requests and lists what the server shares.
- `rpcbind` tells clients which port each service listens on. NFS is built on Remote Procedure Call (RPC), a way for one program to call a function in another over the network, and `rpcbind` is RPC's directory of services.

NFS has several versions, each defined in a Request for Comments (RFC): version 3 in RFC 1813, 4.0 in RFC 7530, 4.1 in RFC 8881 and 4.2 in RFC 7862. A Linux client "tries version 4.2 first, then negotiates down until it finds a version supported by the server" (nfs(5)).

### A server that kept no notes

NFS was made at Sun Microsystems. The goals included three that still show: programs should use remote files exactly like local ones, machines with different operating systems should be able to take part, and clients and servers should recover easily from crashes ([Sandberg, Sun Microsystems](https://www.cs.ucf.edu/~eurip/papers/sandbergnfs.pdf)).

The last goal shaped the design. Picture a shop assistant who forgets you the moment you turn away. Every time, you must say in full what you want. That is tiring, but if a new assistant takes over halfway, nothing is lost. The early NFS server worked like that. It was **stateless**: it kept no record of its clients, and each request carried everything needed to answer it. After a crash, the client just repeated its request until an answer came, and nobody had to rebuild anything ([RFC 1094 §1.3](https://www.rfc-editor.org/rfc/rfc1094.html#section-1.3)).

But how does a request name a file, if the server doesn't remember what you opened? The server gives the client a **file handle**, like a cloakroom ticket. The client can't read what is on it; it only hands it back. In Sun's server, the ticket held the number of the file system, the number of the file's record on disk (its inode), and a generation number. That last number changes whenever an inode is freed. Without it, an old ticket for a deleted file could open whatever new file had taken over its inode ([Sandberg, Sun Microsystems](https://www.cs.ucf.edu/~eurip/papers/sandbergnfs.pdf)).

Forgetting has its price. Once the server says "written", the client throws its own copy away, so the server must have the data on stable storage before it answers ([RFC 1813 §4.7](https://www.rfc-editor.org/rfc/rfc1813.html#section-4.7)). **Stable storage** is storage that survives power failures and crashes, such as a disk ([RFC 1813 §4.8](https://www.rfc-editor.org/rfc/rfc1813.html#section-4.8)).

That made writes slow, which the version 3 RFC calls a performance bottleneck, so version 3 lets a client send several writes and then ask for all of them to be made safe at once. The sync option you'll meet below is about the same promise.

Forgetting has a second price. Whatever needs a memory, such as locking a file so that only one person changes it, had to be a separate service.

### Why version 4 remembers

A lock is something the server has to remember: who holds it, and on which file. Version 4 made locking part of NFS itself, and its RFC says that this necessarily makes the protocol stateful ([RFC 7530 §9](https://www.rfc-editor.org/rfc/rfc7530.html#section-9)).

That brings back the old problem. What if a client crashes while it holds a lock? Version 4 answers with a **lease**, like a library loan. The server grants locks for a set period. A client that is alive renews its lease with the ordinary requests it sends anyway. One that has gone silent loses it, and the server can give the lock to someone else ([RFC 7530 §9.5](https://www.rfc-editor.org/rfc/rfc7530.html#section-9.5)). If the server restarts, it allows a grace period in which clients claim back the locks they had.

The other change you'll notice is the number of doors. With older versions, the client gets its first file handle from a separate mount service, and has to ask yet another service which port that one listens on. A firewall can't easily allow a port that isn't known in advance. The RFC names firewalls and security as weak points of that mount service ([RFC 7530 §4.1](https://www.rfc-editor.org/rfc/rfc7530.html#section-4.1)). Version 4 does without it, and everything goes to port 2049.

<details class="deeper"><summary>Going deeper: the request that arrives twice</summary>

"Just ask again" has a catch. Suppose a client asks the server to rename a file, the server does it, and the reply gets lost. The client asks again. Now the old name doesn't exist, so the server reports an error for a rename that worked. Reading a file twice is harmless; renaming it twice isn't.

Version 4.1 introduced sessions to solve this. The server keeps a small store of recent replies, of limited size. When a request is repeated, it can send the first reply again instead of doing the work twice. The RFC calls this "exactly once semantics" and lists the lack of it as a shortcoming of the earlier versions ([RFC 8881 §2.10](https://www.rfc-editor.org/rfc/rfc8881.html#section-2.10)).

</details>

### What the server shares: /etc/exports

The server shares, or **exports**, the folders listed in `/etc/exports`. Each line names a folder, then one or more clients. Each client has its options in brackets, written straight after it with no space (exports(5)):

```text
/srv/nfs/projects  192.168.29.0/24(rw,sync,no_subtree_check)
```

This line shares `/srv/nfs/projects` with every address in 192.168.29.0/24, read-write. A client can be a single host by name or address, a network as address/mask, or a name with wildcards. The options this lab uses, from exports(5):

| Option | Meaning |
|---|---|
| `ro` / `rw` | refuse or allow changes; `ro` is the default |
| `sync` | answer a write only after it is on stable storage; the default since nfs-utils 1.0.1 (`async` answers earlier and can lose data in a crash) |
| `no_subtree_check` | don't check that each file is inside the exported folder; the default in current nfs-utils, written out to avoid a warning |
| `root_squash` | the default: requests from user number 0 are mapped to the anonymous user, 65534 |
| `fsid=0` | marks the root of the NFS version 4 tree |

The file alone changes nothing. `exportfs -ra` makes the kernel's export table match the file, and `exportfs -v` prints that table with every default spelled out.

<details class="deeper"><summary>Going deeper: why subtree checking is off</summary>

If you export one folder of a larger file system, the server should make sure that each request stays inside that folder. That is harder than it sounds, because a request carries a file handle, not a path. To check, the server has to put the file's location into the handle. If someone then renames the file while a client has it open, the location in the handle is wrong, and access can fail.

The check causes more problems than it solves, says the manual page, so it has been off by default since release 1.1.0 of nfs-utils. The price is that a malicious client may guess handles for files outside the exported folder ([exports(5)](https://manpages.debian.org/trixie/nfs-kernel-server/exports.5.en.html)). The clean answer is the one this lab uses: give each share a file system of its own, and export the whole of it.

</details>

### Who you are on the server

The server has to decide whether each request may read or write a file. With the usual security flavor, `sec=sys`, the client sends the user and group numbers of the process that asked. The server checks those numbers against the file's owner and mode, as if a local process had asked (exports(5), "User ID Mapping").

It is like a guard who lets people in by the number on their badge without checking their face. Two consequences follow:

- The server trusts the client to tell the truth. Root on a client could send UID 0 and act as root on the server's files. That is why requests from root are "squashed" to the anonymous user.
- The server sees numbers, not names. The same person must have the same number on every machine, or the server takes them for someone else.

Sun's engineers already saw both weaknesses (see the fold below). The model stayed because it was easy. RFC 7530 looks back on it plainly: the server trusted the client machine to vouch for its users, which is simple to deploy but "certainly not a safe model" ([RFC 7530 §19](https://www.rfc-editor.org/rfc/rfc7530.html#section-19)). So every version 4 implementation has to support real authentication, where each user proves who they are. Using it is still optional, and this lab doesn't.

<details class="deeper"><summary>Going deeper: what Sun's engineers wrote about user numbers and root</summary>

**User numbers and root.** Sun's engineers saw both weaknesses of trusting the client's numbers. Their paper says that one set of user numbers for a whole network isn't acceptable in the long run, and that they were working on a way to log in to the network itself. It also describes mapping root to the user nobody, and admits the odd result: root may have fewer rights to a remote file than an ordinary user ([Sandberg, Sun Microsystems](https://www.cs.ucf.edu/~eurip/papers/sandbergnfs.pdf)).

</details>

### Where NFS mounts come from at boot

`mount -t nfs server:/path /mnt/x` mounts a share until the next restart. To make it permanent, add a line to `/etc/fstab`.

At boot, and on `systemctl daemon-reload`, systemd's fstab generator turns each fstab line into a **mount unit**. A mount unit is named after its mount point: `/mnt/projects` becomes `mnt-projects.mount`. NFS mounts are started after the network is up, as part of `remote-fs.target`, the group of network mounts (systemd.mount(5)).

You can also write a mount unit yourself. Its file name must match the mount point it names in `Where=`.

## Part 1 — Export a folder

### The idea

Before `ws1` can mount anything, `nas1` must list the folder in `/etc/exports` and run the NFS server. `nas1` starts with one line in `/etc/exports`, the version 4 root, and its NFS server is off.

That root needs a word. A version 4 client sees the server's exports as one tree of folders. The export marked `fsid=0`, here `/srv/nfs`, is the top of that tree. So `/srv/nfs/projects` on `nas1` is `/projects` to a version 4 client.

First, look at the starting state:

```bash on:nas1
cat /etc/exports
findmnt -R -o TARGET,SOURCE,FSTYPE /srv/nfs
systemctl is-active nfs-server; systemctl is-enabled nfs-server
```

- `cat /etc/exports` shows the file.
- `findmnt -R -o TARGET,SOURCE,FSTYPE /srv/nfs` lists `/srv/nfs` and every file system mounted below it (`-R`), with the columns named after `-o`.
- `systemctl is-active` says whether the NFS server runs now; `is-enabled` says whether it starts at boot.

```text
# /etc/exports: what nas1 shares, with whom and how (exports(5)). Apply changes with: exportfs -ra
# The NFS version 4 root: version 4 clients name shares relative to it, as nas1:/projects
/srv/nfs        192.168.29.0/24(ro,fsid=0,no_subtree_check)
TARGET              SOURCE   FSTYPE
/srv/nfs            nfsroot  tmpfs
├─/srv/nfs/projects projects tmpfs
├─/srv/nfs/archive  archive  tmpfs
└─/srv/nfs/home     home     tmpfs
inactive
disabled
```

The root `/srv/nfs` is exported read-only to the office network. Below it are three tmpfs shares (see What's real here): `projects` for this lab, `archive` for Part 4 and `home` for the next lab. The server is neither running nor set to start at boot.

### See it

```show
title: "Who answers a mount request"
text: "Step through ws1 asking nas1 for its export list and then mounting the projects share, as packets seen on nas1."
simplifies: "Only the requests that matter are drawn: the repeated GETATTR calls (read a file's details) and the TCP handshakes are left out. ws1 already had the archive share mounted, so its NFS session to port 2049 was open before the mount."
scene:
  type: ladder
  from: "throwaway run of storage-network-nfs, tcpdump on nas1, TShark 4.2.2, rpcinfo -p"
  parties: [{ws1: ws1}, {rpcbind: "rpcbind :111"}, {mountd: "rpc.mountd :49237"}, {nfsd: "nfsd :2049"}]
simulate:
  - caption: "exportfs -ra has loaded /etc/exports into the kernel's table, and the server runs. Only folders in that table can be mounted."
    mark: {nfsd: "exports projects", mountd: "same export table"}
  - caption: "showmount -e nas1 first asks rpcbind, the port directory on 111, where rpc.mountd listens (GETADDR). The answer: TCP port 49237, a port picked at start."
    send: [{from: ws1, to: rpcbind, label: "where is mountd? (GETADDR)"}, {from: rpcbind, to: ws1, label: "TCP port 49237", at: 0.5}]
  - caption: "Then it asks rpc.mountd, the version 3 mount service, for the list (EXPORT). It prints the three exports with their full paths."
    send: [{from: ws1, to: mountd, label: "export list? (EXPORT)"}, {from: mountd, to: ws1, label: "3 exports", at: 0.5}]
  - caption: "mount -t nfs nas1:/projects tries version 4.2 (trying text-based options 'vers=4.2,...'). Version 4 needs neither rpcbind nor mountd: everything goes to port 2049. It asks which login methods are allowed (SECINFO_NO_NAME)."
    send: [{from: ws1, to: nfsd, label: "which security? (SECINFO_NO_NAME)"}, {from: nfsd, to: ws1, label: "sec=sys", at: 0.5}]
  - caption: "It starts at the root of nas1's exports, /srv/nfs with fsid=0 (PUTROOTFH), and looks up projects in it (LOOKUP). nfsd checks ws1's address, 192.168.29.21, against the table: the /24 matches."
    send: [{from: ws1, to: nfsd, label: "root, then projects (LOOKUP)"}, {from: nfsd, to: ws1, label: "handle of projects", at: 0.5}]
    mark: {nfsd: {text: "ws1 allowed: rw", tone: ok}}
  - caption: "ls /mnt/projects as root: nfsd answers ACCESS with read and look up allowed, modify and delete denied, because root is squashed to nobody. The listing (READDIR) holds plan.txt."
    send: [{from: ws1, to: nfsd, label: "may I? (ACCESS), list (READDIR)"}, {from: nfsd, to: ws1, label: "read only; plan.txt", at: 0.5}]
    mark: {ws1: {text: "nas1:/projects nfs4", tone: ok}}
```

**Predict.** You will add `/srv/nfs/projects 192.168.29.0/24(rw,sync,no_subtree_check)`. Which options will `exportfs -v` print that you didn't write?

**Task 1.** Export the projects folder to the office network, read-write, and start the NFS server so that it also starts at boot:

```bash on:nas1
echo '/srv/nfs/projects  192.168.29.0/24(rw,sync,no_subtree_check)' >> /etc/exports
exportfs -ra
systemctl enable --now nfs-server
exportfs -v
```

| Command | What it does |
|---|---|
| `echo '...' >> /etc/exports` | appends the new export line (`>>` adds to the end; `>` would replace the file) |
| `exportfs -ra` | `-a` exports every folder in the file, `-r` re-exports, so the kernel's table matches the file again (exportfs(8)) |
| `systemctl enable --now nfs-server` | `enable` starts the server at every boot; `--now` also starts it now |
| `exportfs -v` | prints the kernel's export table, every option included (`-v`, verbose) |

### What happened

```text
Created symlink '/etc/systemd/system/multi-user.target.wants/nfs-server.service' → '/usr/lib/systemd/system/nfs-server.service'.
/srv/nfs      	192.168.29.0/24(sync,wdelay,hide,no_subtree_check,fsid=0,sec=sys,ro,secure,root_squash,no_all_squash)
/srv/nfs/projects
		192.168.29.0/24(sync,wdelay,hide,no_subtree_check,sec=sys,rw,secure,root_squash,no_all_squash)
```

The first line comes from `enable`: the symlink is how systemd remembers to start the server at boot. The rest is `exportfs -v`, one export per entry: the folder, then the client and every option in force.

You wrote three options for the projects folder. `exportfs -v` filled in the defaults:

- `wdelay`: group related writes together before writing them.
- `hide`: about file systems mounted inside an export (exports(5) describes it).
- `sec=sys`: the client sends user numbers, as in Concepts.
- `secure`: requests must come from a port below 1024 (exports(5)).
- `root_squash`: UID 0 becomes the anonymous user.
- `no_all_squash`: other users keep their own numbers.

The server now listens on port 2049 for NFS and on port 111 for `rpcbind` (`ss -ltn` shows both).

```quiz
question: "You write /srv/nfs/projects 192.168.29.0/24 (rw) with a space before the bracket. What does exportfs do?"
choices:
  - text: "Exports to the network with the defaults, ro among them, and to every host with rw, with only a warning"
    correct: true
    why: "Measured on nas1: exportfs warns 'No host name given ... suggest *(rw)' and exportfs -v lists the folder for <world> with rw. No whitespace is permitted between a client and its options (exports(5))."
  - text: "The same as without the space"
    why: "The space separates clients; the options belong to whatever comes right before the bracket, here nothing, which means every host."
  - text: "Refuses the line with an error, so nothing is exported"
    why: "It is valid syntax for something else: exportfs only warns, and applies it."
```

## Part 2 — Mount it by hand

### The idea

Now `ws1` can use the share. Two steps: ask `nas1` what it offers, then attach a share to an empty folder.

Version 4 names shares from the root `nas1` marked with `fsid=0` (Part 1). So `/srv/nfs/projects` is mounted as `nas1:/projects`.

```bash on:ws1
showmount -e nas1
mkdir -p /mnt/projects
mount -t nfs nas1:/projects /mnt/projects
findmnt -o TARGET,SOURCE,FSTYPE /mnt/projects
findmnt -no OPTIONS /mnt/projects
```

| Command | What it does |
|---|---|
| `showmount -e nas1` | asks `nas1`'s `rpc.mountd` for its export list (`-e`) |
| `mkdir -p /mnt/projects` | makes the empty folder to mount on (`-p`: no error if it exists) |
| `mount -t nfs nas1:/projects /mnt/projects` | mounts the share: type (`-t`) `nfs`, then `server:/path`, then the folder |
| `findmnt -o TARGET,SOURCE,FSTYPE /mnt/projects` | shows what is mounted on the folder |
| `findmnt -no OPTIONS /mnt/projects` | prints only the mount's options, without a heading (`-n`) |

```text
Export list for nas1:
/srv/nfs/projects 192.168.29.0/24
/srv/nfs          192.168.29.0/24
TARGET        SOURCE         FSTYPE
/mnt/projects nas1:/projects nfs4
rw,relatime,vers=4.2,rsize=1048576,wsize=1048576,namlen=255,hard,proto=tcp,timeo=600,retrans=2,sec=sys,clientaddr=192.168.29.21,local_lock=none,addr=192.168.29.10
```

**The export list.** `showmount` asks `rpc.mountd`, the version 3 service, so it prints the server's full paths, not the version 4 names.

**The mount.** The folder is mounted from `nas1:/projects` with type `nfs4`: the client got version 4.2 (`vers=4.2`), the first one it tried.

**The options** that matter most here:

- `rw`: read-write, as the export allows.
- `hard`: a request that times out is retried forever rather than failing (nfs(5)). A program waits for a server that is down instead of getting an error.
- `sec=sys`: user numbers are sent with each request.

Waiting forever sounds like a bad default until you look at the alternative. A **soft** mount gives up after a few tries and hands the program an error. Sun's paper already saw the problem: many programs don't check whether a write succeeded, so they carry on as if nothing had happened. With a hard mount a program may hang for a while, but data isn't lost because the server went down ([Sandberg, Sun Microsystems](https://www.cs.ucf.edu/~eurip/papers/sandbergnfs.pdf)).

The manual page still warns that a soft timeout can silently corrupt data, and advises it only when a quick answer matters more than correct data ([nfs(5)](https://manpages.debian.org/trixie/nfs-common/nfs.5.en.html)).

<details class="deeper"><summary>Going deeper: the other mount options</summary>

From nfs(5):

- `rsize=1048576,wsize=1048576`: the most bytes the client reads or writes in one request, here 1 MiB.
- `proto=tcp`: the requests travel over the Transmission Control Protocol (TCP).
- `timeo=600`: how long the client waits for an answer before it retries, in tenths of a second: 60 seconds.
- `retrans=2`: how many retries before the client takes further recovery action, such as logging "server not responding".
- `addr=192.168.29.10` is the server's address; `clientaddr=192.168.29.21` is the address the client gives the server for calling back.

</details>

### Who may write

Now the share is mounted, the server decides each request by the numbers it carries (Concepts). The card shows three people trying to write.

```show
title: "Who may write: numbers, not names"
text: "Step through three writes from ws1 into /mnt/projects, and the numbers nas1 judges them by."
simplifies: "The server checks the numbers against the file's owner, group and mode, as for a local process; that check is folded into the result column. Values from a throwaway run of this lab."
scene:
  type: table
  from: "throwaway run of storage-network-nfs (getent, id, runuser, touch, ls -l) on pyite/linux"
  refs: {"writes from ws1": {"nas1 sees uid": "nas1 accounts"}}
tables:
  "writes from ws1":
    columns: [who, uid on ws1, nas1 sees uid, result]
    rows: []
  "nas1 accounts":
    columns: [uid, name]
    rows: [["1001", alice], ["1003", carol], ["65534", nobody]]
simulate:
  - caption: "alice is 1001 on both machines and in group projects (2000). Her write lands, owned by 1001 on nas1."
    tables: {"writes from ws1": {set: [[alice, "1001", "1001", written]]}}
    mark: {"writes from ws1": {alice: ok}}
  - caption: "root sends 0, and the server's root squashing (root_squash) turns it into 65534, nobody, who may not write there: touch gets Permission denied."
    tables: {"writes from ws1": {set: [[root, "0", "65534", Permission denied]]}}
    mark: {"writes from ws1": {root: bad}}
  - caption: "carol is 1004 on ws1 but 1003 on nas1. The server sees 1004, a number with no account, not the owner of carol-nas1.txt: Permission denied."
    tables: {"writes from ws1": {set: [[carol, "1004", "1004", Permission denied]]}}
    mark: {"writes from ws1": {carol: bad}, "nas1 accounts": {"1003": warn}}
  - caption: "ls -l on ws1 shows carol's file as owned by a bare 1003: ws1 has no account with that number. Same name, different numbers: two people to NFS."
    mark: {"nas1 accounts": {"1003": {name: warn}}}
```

**Predict.** `nas1` will have a file `carol-nas1.txt`, owned by carol there (1003). Who will `ls -l` on `ws1` say owns it?

**Task 2.** Mount the projects share on `/mnt/projects` if you haven't. Then write a file as alice, try to write as root, and look at carol's file.

First make carol's file on `nas1`, in a terminal there: `echo hi > /srv/nfs/projects/carol-nas1.txt; chown carol /srv/nfs/projects/carol-nas1.txt`. Without it, the last line of the block below reports that the file doesn't exist.

```bash on:ws1
runuser -u alice -- sh -c 'echo "from ws1" > /mnt/projects/from-ws1.txt'
ls -l /mnt/projects
touch /mnt/projects/root-test
ls -l /mnt/projects/carol-nas1.txt
```

- `runuser -u alice -- sh -c '...'` runs the quoted command as alice; you are root, so no password is asked. It writes `from ws1` into a new file on the share.
- `ls -l` lists the share with owners and groups.
- `touch /mnt/projects/root-test` tries to make an empty file as root.
- The last `ls -l` shows who owns carol's file, as `ws1` sees it.

### What happened

```text
-rw-r--r-- 1 alice projects 9 Dec 15 17:29 from-ws1.txt
-rw-rw-r-- 1 alice projects 17 Dec 15 17:29 plan.txt
touch: cannot touch '/mnt/projects/root-test': Permission denied
-rw-r--r-- 1 1003 projects 3 Dec 15 17:31 /mnt/projects/carol-nas1.txt
```

**alice's write worked.** Her file landed on `nas1` with her number, and with the folder's group `projects` because the folder is setgid (new files take the folder's group).

**root's write failed.** root was squashed to the anonymous user, who may not write in the folder.

**carol's file shows a bare 1003.** `ls` turns numbers into names from `ws1`'s own accounts, and `ws1` has no account with number 1003. carol on `ws1` is 1004, so to the server she is a stranger: writing to that file would get her "Permission denied". The same name with different numbers is two different people to NFS. The cure is one source of accounts for every machine, which the directory reading in the users module describes.

### When do others see a change?

To save trips over the network, a client keeps copies of what it has read, and holds back what it writes for a moment. That raises a question a local disk never has: if two people work with the same file on two machines, when does one see the other's change?

NFS promises something modest. When a program opens a file, the client asks the server whether its copy is still good. When the program closes the file, the client sends all changes to the server. So if alice saves and closes a file, and bob opens it afterwards, bob gets her version. This is called **close-to-open consistency**. The manual page gives the reasoning: keeping every client's copy perfect at all times is expensive, and people typically share files one after the other ([nfs(5), DATA AND METADATA COHERENCE](https://manpages.debian.org/trixie/nfs-common/nfs.5.en.html)).

The gap is two people who have the same file open at the same time. One may keep seeing old contents. Programs that need more than the basic promise have to lock the file.

```quiz
question: "Why does root_squash exist?"
choices:
  - text: "Anyone who is root on any client could otherwise act as root on the server's files"
    correct: true
    why: "The server believes the numbers the client sends, and root on a client can send 0."
  - text: "root's number is different on every machine"
    why: "root is 0 everywhere; that is the problem."
  - text: "The NFS server can't run as root"
    why: "nfsd runs in the kernel; squashing is about requests, not the server."
```

## Part 3 — Mount at every boot

### The idea

A hand mount is gone after a restart. One line in `/etc/fstab` brings it back. The line has six fields (fstab(5)):

| Field | In this lab | Meaning |
|---|---|---|
| 1 | `nas1:/projects` | what to mount: for NFS, `server:/path` |
| 2 | `/mnt/projects` | where to mount it |
| 3 | `nfs` | the file system type |
| 4 | `defaults` | mount options; `defaults` means the default set, which fstab(5) lists |
| 5 | `0` | for the old `dump` backup tool; 0 for NFS |
| 6 | `0` | order for `fsck` checks at boot; 0, never, for NFS |

<details class="deeper"><summary>Going deeper: why fstab has a type field</summary>

**The fstab format.** The type and options fields of an fstab line, fields 3 and 4 in Part 3, have a link to NFS. Once a machine could mount more than one kind of file system, the table had to say which kind each line was. Sun's engineers added the type and options fields to the format used in Berkeley's Unix, so that a single mount command could handle any type ([Sandberg, Sun Microsystems](https://www.cs.ucf.edu/~eurip/papers/sandbergnfs.pdf)).

</details>

systemd doesn't read the line directly at boot. Its generator turns it into a mount unit first (Concepts). The card shows that path.

```show
title: "From an fstab line to a mounted share at boot"
text: "Step through what systemd does with the line, from reload to boot."
simplifies: "Only the targets on the path are drawn."
stage:
  nodes:
    fstab: {at: [60, 60], icon: "📄", label: "/etc/fstab"}
    gen: {at: [240, 60], icon: "⚙", label: "fstab generator"}
    unit: {at: [420, 60], icon: "🧩", label: "mnt-projects.mount"}
    net: {at: [240, 210], icon: "🌐", label: "network-online.target"}
    rfs: {at: [420, 210], icon: "🎯", label: "remote-fs.target"}
  links:
    - fstab-gen
    - gen-unit
    - net-unit
    - unit-rfs
tables:
  "mnt-projects.mount":
    columns: [setting, value]
    rows: []
simulate:
  - caption: "systemctl daemon-reload (and every boot) runs the generator, which writes one mount unit per fstab line."
    send: [{from: fstab, to: gen, label: "nas1:/projects /mnt/projects nfs", color: "#1c7ed6"}, {from: gen, to: unit, label: "writes", color: "#1c7ed6"}]
    tables: {"mnt-projects.mount": {set: [["What", "nas1:/projects"], ["Where", "/mnt/projects"], ["SourcePath", "/etc/fstab"]]}}
  - caption: "The type nfs makes it a network mount: ordered after network-online.target (the network is up), before remote-fs.target."
    send: [{from: net, to: unit, label: "After=", color: "#2b8a3e"}]
    tables: {"mnt-projects.mount": {set: [["What", "nas1:/projects"], ["Where", "/mnt/projects"], ["SourcePath", "/etc/fstab"], ["After", "network-online.target"], ["Before", "remote-fs.target"]]}}
  - caption: "At boot, remote-fs.target wants the unit, so the share is mounted once the network is up."
    send: [{from: unit, to: rfs, label: "mounted", color: "#2b8a3e"}]
```

**Predict.** Guides often add the option `_netdev` to NFS lines. systemd.mount(5) says the type already decides whether a mount is a network mount. When is `_netdev` needed?

**Task 3.** Unmount the share, put it in `/etc/fstab`, and mount it through the unit systemd makes:

```bash on:ws1
umount /mnt/projects
echo 'nas1:/projects  /mnt/projects  nfs  defaults  0 0' >> /etc/fstab
systemctl daemon-reload
systemctl cat mnt-projects.mount
systemctl start mnt-projects.mount
systemctl show -p SourcePath,After mnt-projects.mount
```

| Command | What it does |
|---|---|
| `umount /mnt/projects` | removes the hand mount from Part 2 |
| `echo '...' >> /etc/fstab` | appends the six-field line |
| `systemctl daemon-reload` | makes systemd reread its units and run the generators again |
| `systemctl cat mnt-projects.mount` | prints the unit file the generator wrote, with its path |
| `systemctl start mnt-projects.mount` | mounts the share through the unit, as boot would |
| `systemctl show -p SourcePath,After mnt-projects.mount` | prints two properties of the loaded unit: where it came from, and what it waits for |

### What happened

```text
# /run/systemd/generator/mnt-projects.mount
# Automatically generated by systemd-fstab-generator

[Unit]
Documentation=man:fstab(5) man:systemd-fstab-generator(8)
SourcePath=/etc/fstab
Before=remote-fs.target

[Mount]
What=nas1:/projects
Where=/mnt/projects
Type=nfs
After=network-online.target network.target systemd-journald.socket remote-fs-pre.target -.mount system.slice
SourcePath=/etc/fstab
```

Everything down to `Type=nfs` is the unit file from `systemctl cat`. The last two lines are from `systemctl show` (`start` printed nothing).

**Where the unit lives.** The generator wrote it under `/run`, which is rebuilt at every boot. So `/etc/fstab` stays the one place to edit.

**What it waits for.** The unit file itself has no `After=` line. systemd added `network-online.target` to the loaded unit because the type is `nfs`, without any `_netdev`. `_netdev` is for file systems whose type doesn't say they need the network. An example is a disk reached over the network with the Internet Small Computer Systems Interface (iSCSI). The file system on it has an ordinary type such as ext4, which says nothing about the network (systemd.mount(5)).

`mount -a` also mounts everything in fstab, but at boot it is systemd's unit that runs.

```quiz
question: "You edit the options of the projects line in /etc/fstab. What must happen before systemctl restart mnt-projects.mount uses them?"
choices:
  - text: "systemctl daemon-reload, so the generator writes the unit again"
    correct: true
    why: "The unit under /run/systemd/generator is made from fstab only when the generator runs."
  - text: "Nothing: systemd reads /etc/fstab at each start"
    why: "systemd reads the generated unit, which changes only when the generator runs again."
  - text: "exportfs -ra on nas1"
    why: "That reloads the server's exports, not the client's mounts."
```

## Part 4 — A mount unit of your own

### The idea

Instead of a line in fstab, you can write the mount unit yourself. That gives you every setting a unit has, such as a description and the target it belongs to, which fstab has no column for.

The archive of annual reports should be read-only, and only `ws1` may mount it. `ro` on the server's export enforces that for every client. `ro` in the client's unit says so on `ws1` too.

First, a mistake worth making on purpose: a unit whose name doesn't match its mount point. The block writes a three-line `[Mount]` section into `/etc/systemd/system/mnt-arch2.mount`, tries to start it, shows the last three log lines that mention `arch2`, and then deletes the unit again.

**Predict.** systemd.mount(5) says a mount unit "must be named after the mount point directories they control". What happens if you name a unit for `/mnt/archive2` `mnt-arch2.mount`?

```bash on:ws1
mkdir -p /mnt/archive2
printf '[Mount]\nWhat=nas1:/archive\nWhere=/mnt/archive2\nType=nfs\n' > /etc/systemd/system/mnt-arch2.mount
systemctl daemon-reload; systemctl start mnt-arch2.mount
journalctl -n 3 --no-pager | grep arch2
rm /etc/systemd/system/mnt-arch2.mount; systemctl daemon-reload
```

```text
Failed to start mnt-arch2.mount: Unit mnt-arch2.mount has a bad unit file setting.
See system logs and 'systemctl status mnt-arch2.mount' for details.
Dec 15 17:30:13 ws1 systemd[1]: mnt-arch2.mount: Where= setting doesn't match unit name. Refusing.
```

systemd refused to start the unit, and the log says why: `Where=` doesn't match the name. To get the right name for a path, ask `systemd-escape`: `systemd-escape -p --suffix=mount /mnt/archive` treats its argument as a path (`-p`), adds `.mount`, and prints `mnt-archive.mount`.

Now the real thing. The card shows the two places the archive is made read-only.

```show
title: "A read-only share, enforced twice"
text: "Step through the export, the unit and a write attempt."
simplifies: "The client's ro stops writes before they leave ws1; the server's ro stops them from any client."
stage:
  nodes:
    unit: {at: [60, 60], icon: "🧩", label: "mnt-archive.mount"}
    ws1: {at: [60, 210], icon: "🖥", label: "ws1"}
    nas1: {at: [380, 130], icon: "🗄", label: "nas1 /srv/nfs/archive"}
  links:
    - unit-ws1
    - ws1-nas1
tables:
  "archive":
    columns: [side, setting]
    rows: []
simulate:
  - caption: "nas1 exports the archive to 192.168.29.21 only, ro: no other address may mount it."
    tables: {"archive": {set: [["nas1", "192.168.29.21(ro)"]]}}
  - caption: "The unit mounts it with Options=ro; enable links it into remote-fs.target for every boot."
    send: [{from: unit, to: ws1, label: "enable --now", color: "#1c7ed6"}, {from: ws1, to: nas1, label: "mount /archive ro", color: "#2b8a3e"}]
    tables: {"archive": {set: [["nas1", "192.168.29.21(ro)"], ["ws1", "Options=ro, WantedBy=remote-fs.target"]]}}
  - caption: "A write is refused on ws1 itself, Read-only file system, before any request reaches nas1. If it got through, nas1's ro would refuse it too."
    ports: {ws1:nas1: {text: "touch: Read-only file system", tone: bad}}
```

**Task 4.** On `nas1`, export the archive read-only to `ws1`'s address alone. On `ws1`, write `mnt-archive.mount`, enable it, and try to write:

```bash on:nas1
echo '/srv/nfs/archive   192.168.29.21(ro,no_subtree_check)' >> /etc/exports
exportfs -ra
```

The client here is one address, `ws1`'s, instead of the whole network.

```bash on:ws1
mkdir -p /mnt/archive
cat > /etc/systemd/system/mnt-archive.mount <<'EOF'
[Unit]
Description=Annual reports from nas1, read-only

[Mount]
What=nas1:/archive
Where=/mnt/archive
Type=nfs
Options=ro

[Install]
WantedBy=remote-fs.target
EOF
systemctl daemon-reload
systemctl enable --now mnt-archive.mount
ls /mnt/archive; touch /mnt/archive/x
```

`cat > FILE <<'EOF'` writes every line up to `EOF` into the file. The unit has three sections:

| Section and setting | Meaning |
|---|---|
| `[Unit]` `Description=` | the text `systemctl status` shows |
| `[Mount]` `What=` | the share, `server:/path` |
| `[Mount]` `Where=` | the mount point; it must match the file name |
| `[Mount]` `Type=`, `Options=` | the file system type and mount options, as in fstab's fields 3 and 4 |
| `[Install]` `WantedBy=remote-fs.target` | what `enable` hooks the unit into: the group of network mounts started at boot |

### What happened

```text
Created symlink '/etc/systemd/system/remote-fs.target.wants/mnt-archive.mount' → '/etc/systemd/system/mnt-archive.mount'.
report-2023.txt
report-2024.txt
report-2025.txt
touch: cannot touch '/mnt/archive/x': Read-only file system
```

`enable` read the `[Install]` section and linked the unit into `remote-fs.target`, as the generator does for fstab lines. `ls` lists the three reports from `nas1`.

The write failed with "Read-only file system", not "Permission denied". The difference matters: the mount itself is read-only, so every change is refused, whoever asks. "Permission denied" (Part 2) means this user may not, though another might.

Why say it on both sides? (The lesson's own reasoning.) The two settings do different jobs. The one on the server is the rule: it holds for every client, whatever that client's administrator does. The one on the client is a convenience. It stops a mistake early, without a trip over the network, but anyone who is root on the client can remove it. If you can have only one, set it on the server.

```quiz
question: "Why did touch say Read-only file system and not Permission denied?"
choices:
  - text: "The mount is read-only, so the write is refused before anyone's rights are checked"
    correct: true
    why: "A read-only mount (Options=ro here, and ro on the export) refuses every change, whoever asks."
  - text: "root was squashed to the anonymous user"
    why: "Squashing leads to Permission denied, as in Part 2; here the file system itself refuses."
  - text: "The archive folder has mode 755"
    why: "The mode would give Permission denied for a user who may not write."
```

## Summary

- NFS lets a client mount a server's folder into its own tree, so programs use remote files like local ones.
- The server shares what its exports file lists, and to whom. A change counts only after the export table has been reloaded.
- Early NFS servers kept no record of their clients. Version 4 has to, because locks are part of it, and it uses leases to free the locks of a client that has gone silent.
- With the usual security flavor, the server believes the user numbers a client sends. The same person therefore needs the same number on every machine.
- Root squashing turns requests from root into the anonymous user. You saw root refused on a share where alice could write.
- A line in fstab becomes a mount unit, started after the network is up. After an edit, systemd has to reload before it uses the new line.
- You wrote a mount unit of your own for the archive. Its file name must match its mount point, or systemd refuses it.
- Make a read-only share read-only on the server, because that rule holds for every client. Setting it on the client as well only stops a mistake early.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Network File System (NFS) | A way to mount a folder of a server into a client's own tree | A file system over the network |
| Export | A folder the server shares, with its clients and options | What the server shares: /etc/exports |
| Stateless server | A server that keeps no record of its clients, so each request carries everything needed | A server that kept no notes |
| File handle | The ticket a server gives a client to name a file in later requests | A server that kept no notes |
| Stable storage | Storage that survives power failures and crashes | A server that kept no notes |
| Lease | A lock granted for a set period, which the client must renew | Why version 4 remembers |
| Root squashing | Mapping requests from user number 0 to the anonymous user | Who you are on the server, Part 2 |
| Version 4 root | The export at the top of the one tree that version 4 clients see | Part 1 |
| Hard mount | A mount whose requests are retried forever when the server doesn't answer | Part 2 |
| Soft mount | A mount that gives up after a few tries and hands the program an error | Part 2 |
| Close-to-open consistency | The promise that a file opened after someone else closed it shows their changes | Part 2 |
| Mount unit | The systemd unit for one mount, named after its mount point | Where NFS mounts come from at boot, Parts 3 and 4 |

## Verify

```console
labctl check storage-network-nfs
```

## Security lens

- `sec=sys` sends user numbers in the clear, and the server believes them. Anyone who is root on a client in the allowed network can become any user (except root) on the share. Export only to the machines that need it. Where that isn't enough, use Kerberos (`sec=krb5p`), which proves each user's identity and encrypts every request, and which exports(5) and nfs(5) describe.
- `no_root_squash` hands root on the server's files to root on every listed client. Keep it for the cases exports(5) gives, such as diskless clients.
- NFS traffic with `sec=sys` is not encrypted. The server can require RPC-with-TLS, RPC protected by Transport Layer Security (TLS), on an export (`xprtsec=tls`, RFC 9289). Or the traffic can go through a virtual private network (VPN) or a Secure Shell (SSH) tunnel (exports(5), "Transport layer security").
- A share mounted `hard` from a server that is down makes programs wait, and a service that reads its configuration from NFS can hang a boot. Mark mounts a machine can live without with `nofail`, so that boot doesn't wait for them (systemd.mount(5)).

## Further consideration

1. `ws1` and the file server each have an account called carol, with different numbers. What would you change, and where, so that every machine agrees on who is who?
2. The projects share is `hard`, the archive could be `soft`. What does a program see in each case when `nas1` stops answering, and which would you rather have for a share of read-only reports?

## Reference

- [exports(5)](https://man7.org/linux/man-pages/man5/exports.5.html): client formats, `ro`, `rw`, `sync`, `async`, `secure`, `fsid=0`, root squashing, user ID mapping, transport layer security (Concepts, Parts 1, 2 and 4)
- [exportfs(8)](https://man7.org/linux/man-pages/man8/exportfs.8.html): `-r`, `-a`, `-v`, `-s` (Part 1)
- [nfs(5)](https://man7.org/linux/man-pages/man5/nfs.5.html): version negotiation, `hard` and `soft`, the mount options `findmnt` shows (Concepts, Part 2)
- [showmount(8)](https://man7.org/linux/man-pages/man8/showmount.8.html): the export list from `rpc.mountd` (Part 2)
- [fstab(5)](https://man7.org/linux/man-pages/man5/fstab.5.html): the six fields (Part 3)
- [systemd.mount(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.mount.html): naming, network mounts, `_netdev`, `nofail`, the fstab generator (Parts 3 and 4)
- [tmpfs(5)](https://man7.org/linux/man-pages/man5/tmpfs.5.html): a file system in memory, emptied when unmounted (What's real here)
- [RFC 1813](https://www.rfc-editor.org/rfc/rfc1813.html), [RFC 7530](https://www.rfc-editor.org/rfc/rfc7530.html), [RFC 8881](https://www.rfc-editor.org/rfc/rfc8881.html), [RFC 7862](https://www.rfc-editor.org/rfc/rfc7862.html): NFS versions 3, 4.0, 4.1 and 4.2 (Concepts)
- [RFC 9289](https://www.rfc-editor.org/rfc/rfc9289.html): RPC-with-TLS (Security lens)
- [The Sun Network Filesystem: Design, Implementation and Experience](https://www.cs.ucf.edu/~eurip/papers/sandbergnfs.pdf), Russel Sandberg, Sun Microsystems: design goals, statelessness, file handles, user numbers, root as nobody, hard and soft mounts, the fstab format (Introduction, Concepts, Parts 2 and 3)
- [RFC 1094 §1.3](https://www.rfc-editor.org/rfc/rfc1094.html#section-1.3): NFS version 2, why servers are stateless (Concepts)
- [RFC 1813 §4.7](https://www.rfc-editor.org/rfc/rfc1813.html#section-4.7) and [§4.8](https://www.rfc-editor.org/rfc/rfc1813.html#section-4.8): stable storage before the answer, and what counts as stable storage (Concepts)
- [RFC 7530](https://www.rfc-editor.org/rfc/rfc7530.html#section-4.1), §4.1, §9, §9.5, §9.6.2 and §19: the mount service, locking and state, leases, the grace period, and the old trust model (Concepts)
- [RFC 8881 §2.10](https://www.rfc-editor.org/rfc/rfc8881.html#section-2.10): sessions and exactly once semantics (Concepts)
- [nfs(5), Debian 13](https://manpages.debian.org/trixie/nfs-common/nfs.5.en.html): the risk of soft mounts, and close-to-open consistency (Part 2)
- [exports(5), Debian 13](https://manpages.debian.org/trixie/nfs-kernel-server/exports.5.en.html): subtree checking, its default and its risks (Concepts)
