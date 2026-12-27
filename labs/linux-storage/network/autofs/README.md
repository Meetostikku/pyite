# Mounting on first use with autofs

## Before you start

- `storage-network-nfs`: the exports on `nas1` and the mounts on `ws1` from that lab are still there.

## Scenario

`ws1` now mounts two shares from `nas1` at boot, over the Network File System (NFS). The office wants two more things:

- Every person's home folder should live on `nas1`, so that a person finds the same files at any desk.
- Shares should be mounted only while someone uses them. Then a workstation doesn't hang at boot when the server is down.

In this lab you hand mounting to **autofs**. autofs mounts a share the moment a program opens a path under it, and unmounts it again when it has been idle for a while.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `nas1` | Linux (Debian 13, systemd) | the file server | `eth1` 192.168.29.10/24 |
| `ws1` | Linux (Debian 13, systemd) | a workstation | `eth1` 192.168.29.21/24 |

alice and bob have accounts on `ws1` with home folders `/home/alice` and `/home/bob`. Those folders don't exist on `ws1`, though: they are on `nas1`, in `/srv/nfs/home`.

> **What's real here.** autofs, the NFS server and client, and systemd are the real Debian 13 programs, and every mount in this lab is a real NFS mount over the lab link. As in the last lab, three things differ from a real office:
>
> - **Two containers, one kernel.** `nas1` and `ws1` are containers on the lab virtual machine (VM) and share its Linux kernel. autofs's kernel half and the NFS server both run in that shared kernel. Real machines each have their own.
> - **The shares live in memory.** `nas1`'s shares, the home folders included, are tmpfs file systems held in memory. The kernel's NFS server can't export a container's own overlay root (the last lab explains this). On a real server they would be on disks, and they wouldn't vanish when the server stops.
> - **No restart, no server outage.** The lab never restarts `ws1` or stops `nas1`. That a workstation with autofs doesn't wait for the server at boot follows from how autofs works (Concepts); you see the mounts come and go, not a boot.

## Concepts for this lab

### A trigger instead of a mount

A normal mount is made once and stays. autofs instead puts a **trigger** on a folder and mounts only when someone steps on it. It is like a motion-sensor light: the light is off until someone walks in, and it switches off again a while after the last person leaves.

autofs has two halves (autofs(5), auto.master(5)):

- a small file system in the kernel, also called `autofs`;
- the daemon (background program) `automount`.

The daemon puts an autofs mount on a folder such as `/nas`. Then, step by step:

1. A program looks up a name under it, `/nas/projects` for example.
2. The kernel sees nothing is mounted there. It holds the program and asks the daemon.
3. The daemon finds the name in a **map**, a file that says what to mount for each name, and mounts the share there.
4. The kernel lets the program go on. The program never notices it waited.

When nothing has used the share for a set time, the **timeout**, the daemon unmounts it again.

### The master map and the maps it names

autofs needs to know which folders to watch, and what to mount in each. That is two levels of files.

The **master map**, `/etc/auto.master`, lists the folders autofs manages. On Debian it ends with `+dir:/etc/auto.master.d`. That line reads every file in `/etc/auto.master.d` whose name ends in `.autofs`, so each set of shares can have its own small file (auto.master(5)). A master map line is a folder, a map, and options:

```text
/nas   /etc/auto.nas   --timeout=60
```

This line says: watch `/nas`, look names up in `/etc/auto.nas`, and unmount shares after 60 idle seconds.

The map it names, here `/etc/auto.nas`, is an **indirect map**: its names are folders under the watched folder. It has one line per **key**, the name under the folder. After the key come its mount options, starting with a dash, and then the share's location (autofs(5)):

```text
projects   -rw   nas1:/projects
```

So opening `/nas/projects` mounts `nas1:/projects` there, read-write. A **direct map**, named with `/-` in the master map, has full paths as keys instead; this lab uses indirect maps only.

### Wildcards and the key

One line can serve every name. A key of `*` matches any name not listed. In the location, `&` is replaced by the name that was looked up. So `*  nas1:/home/&` mounts `nas1:/home/alice` when someone opens `/home/alice` (autofs(5), "Wildcard Key").

### When autofs reads its files

Not every change takes effect at once:

- An indirect map is read again the next time it is used, so a change there needs nothing more (autofs(5)).
- The master map, and direct maps, are read again only when the daemon gets a hang-up signal (HUP) (autofs(5)). `systemctl reload autofs` sends it, as the unit's `ExecReload=` shows (`/bin/kill -HUP $MAINPID`).
- An option changed on a folder that is already in use may need a restart of the daemon (Part 3 shows this).

## Part 1 — A map for the shares

### The idea

You give autofs the folder `/nas` and a map with two keys, `projects` and `archive`. Nothing is mounted until somebody uses one. First, look at what Debian's autofs package set up:

```bash on:ws1
grep -v -e '^#' -e '^$' /etc/auto.master
ls /etc/auto.master.d/
grep -E '^\s*(browse_mode|timeout)' /etc/autofs.conf
```

- `grep -v -e '^#' -e '^$'` prints the master map without its comment lines and empty lines (`-v` keeps the lines that do *not* match).
- `ls /etc/auto.master.d/` lists the extra master map files: none yet, so it prints nothing.
- The last `grep` picks the `browse_mode` and `timeout` settings out of autofs's global configuration file.

```text
+dir:/etc/auto.master.d
+auto.master
timeout = 300
browse_mode = no
```

- `+dir:/etc/auto.master.d` reads the `.autofs` files there (Concepts).
- `+auto.master` includes another master map called `auto.master`, which may come from another source, such as a directory server (auto.master(5)).
- `timeout = 300`: the global timeout, 300 seconds, for folders that don't set their own.
- `browse_mode = no`: keys don't show up in `ls` until they are mounted (auto.master(5), "browse").

### See it

```show
title: "ls /nas/projects on an autofs folder"
text: "Step through the first lookup of /nas/projects: the kernel holds ls while the automount daemon mounts the share."
simplifies: "The NFS mount itself (TCP to port 2049) is one message. Times are from autofs's verbose journal in a throwaway run; logging = verbose was set for it."
scene:
  type: ladder
  from: "throwaway run of storage-network-autofs (journalctl -u autofs, automount 5.1.9) on pyite/linux"
  parties: [{ls: ls on ws1}, {kernel: "kernel autofs /nas"}, {daemon: automount daemon}, {nas1: "nas1:/projects"}]
simulate:
  - caption: "systemctl enable --now autofs: the daemon reads its list of watched folders (the master map) and puts an autofs trigger on /nas (mounted indirect on /nas with timeout 30)."
    mark: {kernel: "trigger on /nas", daemon: "read master map"}
  - caption: "19:29:55.95: ls looks up projects in /nas. Nothing is mounted there, so the kernel holds ls and asks the daemon."
    send: [{from: ls, to: kernel, label: lookup projects}, {from: kernel, to: daemon, label: "mount projects?", at: 0.5}]
  - caption: "The daemon finds projects in /etc/auto.nas and mounts nas1:/projects with -rw: attempting to mount entry /nas/projects."
    send: [{from: daemon, to: nas1, label: "mount nas1:/projects -rw"}]
  - caption: "19:29:55.97, 17 ms later: mounted /nas/projects. The kernel lets ls go on, and it lists the share's files."
    send: [{from: nas1, to: daemon, label: mounted}, {from: daemon, to: kernel, label: done, at: 0.4}, {from: kernel, to: ls, label: "carol-nas1.txt, plan.txt, ...", at: 0.8}]
    mark: {kernel: {text: "/nas/projects mounted", tone: ok}}
```

**Predict.** After you start autofs, what will `ls /nas` print, before anyone opens `/nas/projects`?

**Task 1.** Give autofs the `/nas` folder with keys for the projects (read-write) and the archive (read-only), start it so it also starts at boot, and use a key:

```bash on:ws1
echo '/nas  /etc/auto.nas  --timeout=60' > /etc/auto.master.d/nas.autofs
printf 'projects  -rw  nas1:/projects\narchive   -ro  nas1:/archive\n' > /etc/auto.nas
systemctl enable --now autofs
ls /nas
ls /nas/projects
findmnt -no SOURCE,TARGET,FSTYPE -T /nas/projects
findmnt -no TARGET,SOURCE,FSTYPE,OPTIONS -t autofs
```

| Command | What it does |
|---|---|
| `echo '...' > /etc/auto.master.d/nas.autofs` | the master map line: watch `/nas`, use `/etc/auto.nas`, 60-second timeout |
| `printf '...' > /etc/auto.nas` | the map, two lines (`\n` is a line break): key, options, location |
| `systemctl enable --now autofs` | starts autofs now and at every boot |
| `ls /nas` | lists the watched folder, before any key is used |
| `ls /nas/projects` | uses the key `projects` |
| `findmnt -no SOURCE,TARGET,FSTYPE -T /nas/projects` | shows the mount that holds this path (`-T`), without a heading (`-n`) |
| `findmnt -no TARGET,SOURCE,FSTYPE,OPTIONS -t autofs` | lists every mount of type (`-t`) `autofs`, with options |

### What happened

```text
plan.txt
nas1:/projects /nas/projects nfs4
/nas                     /etc/auto.nas autofs rw,relatime,fd=7,pgrp=398,timeout=60,minproto=5,maxproto=5,indirect,pipe_ino=126511638
/proc/sys/fs/binfmt_misc systemd-1     autofs rw,relatime,fd=36,pgrp=1,timeout=0,minproto=5,maxproto=5,direct,pipe_ino=126497887
```

**`ls /nas` printed nothing.** With browsing off, the keys don't exist as folders until they are used.

**`ls /nas/projects` listed the share**, which holds `plan.txt` when the lab starts (measured). Naming `projects` was the lookup that made autofs mount it, and `findmnt` confirms `nas1:/projects` is now mounted there over NFS version 4 (`nfs4`).

**The autofs mounts.** `/nas` itself is an autofs mount, with its source, `/etc/auto.nas`, and `timeout=60` and `indirect` among its options. The second autofs line belongs to systemd, which uses the same kernel feature for its own automount units.

```quiz
question: "You add a key reports to /etc/auto.nas. What must you do before ls /nas/reports works?"
choices:
  - text: "Nothing: an indirect map is read again at its next use"
    correct: true
    why: "autofs(5): indirect maps can be changed on the fly; only the master map and direct maps need a HUP."
  - text: "systemctl reload autofs"
    why: "That is needed for the master map, not for a change inside an indirect map."
  - text: "mkdir /nas/reports"
    why: "autofs makes the folder itself when the key is used; you can't make folders in an autofs mount."
```

## Part 2 — Every home folder with one line

### The idea

Listing every person in a map would mean editing it for every new hire. A wildcard key gives each name its own share instead, with one line (Concepts).

When a person logs in, the login program changes into their home folder. If `/home` is an autofs folder, that change is a lookup like any other, and autofs mounts the person's home from `nas1` on the spot.

**Predict.** With `* -rw nas1:/home/&`, what will autofs mount when bob logs in?

```show
title: "A wildcard key at login"
text: "Step through su - bob on ws1."
simplifies: "Only the lookup of the home folder is drawn; the shell then reads .profile and .bashrc from it."
stage:
  nodes:
    login: {at: [60, 60], icon: "🔑", label: "su - bob"}
    kernel: {at: [260, 60], icon: "🧠", label: "autofs /home"}
    daemon: {at: [260, 210], icon: "⚙", label: "automount"}
    nas1: {at: [480, 210], icon: "🗄", label: "nas1:/home/bob"}
  links:
    - login-kernel
    - kernel-daemon
    - daemon-nas1
tables:
  "/etc/auto.home":
    columns: [key, location, for bob]
    rows:
      - ["*", "nas1:/home/&", ""]
simulate:
  - caption: "su reads bob's home folder from his account, /home/bob, and changes into it: a lookup of bob under /home."
    send: [{from: login, to: kernel, label: "lookup bob", color: "#1c7ed6"}, {from: kernel, to: daemon, label: "mount bob?", color: "#1c7ed6"}]
  - caption: "No key bob, so the wildcard matches, and & becomes bob."
    tables: {"/etc/auto.home": {set: [["*", "nas1:/home/&", "nas1:/home/bob"]]}}
  - caption: "The daemon mounts nas1:/home/bob on /home/bob; bob's shell starts there, with his files."
    send: [{from: daemon, to: nas1, label: "mount -rw", color: "#2b8a3e"}]
```

**Task 2.** On `nas1`, export the home folders. On `ws1`, give autofs `/home` with a wildcard map, reload it, and log in as alice:

```bash on:nas1
echo '/srv/nfs/home      192.168.29.0/24(rw,sync,no_subtree_check)' >> /etc/exports
exportfs -ra
```

This is the same kind of export as the projects folder in the last lab: one more line in `/etc/exports`, applied with `exportfs -ra`.

```bash on:ws1
echo '/home  /etc/auto.home' > /etc/auto.master.d/home.autofs
echo '*  -rw  nas1:/home/&' > /etc/auto.home
systemctl reload autofs
ls -la /home
su - alice -c 'pwd; cat notes.txt; ls -ld .'
findmnt -no SOURCE,TARGET,FSTYPE -t nfs4
```

| Command | What it does |
|---|---|
| `echo '/home  /etc/auto.home' > ...home.autofs` | a second master map line: watch `/home`, use `/etc/auto.home` (no `--timeout`, so the global 300 seconds) |
| `echo '*  -rw  nas1:/home/&' > /etc/auto.home` | the wildcard map, one line |
| `systemctl reload autofs` | sends the HUP, so the daemon reads the master map again and starts watching `/home` |
| `ls -la /home` | lists `/home`, hidden files included (`-a`) |
| `su - alice -c '...'` | logs in as alice (`-` gives a full login, which changes into her home folder) and runs the quoted commands; you are root, so no password is asked |
| `findmnt -no SOURCE,TARGET,FSTYPE -t nfs4` | lists every NFS version 4 mount on `ws1` |

### What happened

```text
total 4
drwxr-xr-x 2 root root    0 Dec 15 17:31 .
drwxr-xr-x 1 root root 4096 Dec 15 17:30 ..
/home/alice
notes of alice
drwx------ 2 alice alice 120 Dec 15 17:29 .
nas1:/projects            /nas/projects nfs4
192.168.29.10:/home/alice /home/alice   nfs4
nas1:/projects            /mnt/projects nfs4
nas1:/archive             /mnt/archive  nfs4
```

**`/home` became an empty autofs folder.** Whatever `ws1` had in `/home` before is hidden under it while autofs runs.

**alice's login mounted her home.** `su` changed into `/home/alice`, a lookup of `alice`. No key `alice` exists, so the wildcard matched and her home came from `nas1`. `pwd` shows where she landed, `cat` her notes file from the server, and `ls -ld .` her folder: mode 700 (only she may enter) and owned by her number.

**Four NFS mounts.** `/nas/projects` from Task 1 (not yet timed out), alice's home, and the two mounts from the last lab. autofs mounted alice's home by the server's address, `192.168.29.10`, which it looked up from the name `nas1`.

```quiz
question: "A new person, dave, gets an account on ws1 and a folder /srv/nfs/home/dave on nas1. What changes in autofs?"
choices:
  - text: "Nothing: the wildcard key covers any name"
    correct: true
    why: "* matches every key not listed, and & becomes dave."
  - text: "A line dave -rw nas1:/home/dave in /etc/auto.home"
    why: "That would work, but the wildcard already gives the same mount."
  - text: "A new export on nas1 for /srv/nfs/home/dave"
    why: "dave's folder is inside the exported /srv/nfs/home file system."
```

## Part 3 — Unmount when idle

### The idea

A share that is mounted only while it is used can't hold up a boot. A server can also restart without every client holding files open on it. The timeout says how long a share may sit unused before autofs unmounts it.

```show
title: "The idle timeout of /nas"
text: "Step through two shares with a 30-second timeout: one kept busy by a waiting shell, one only listed once."
simplifies: "The daemon checks for idle mounts every 8 seconds (freq 8 seconds), so an unmount comes a little after the timeout. Times are from a throwaway run with --timeout=30 set from the start."
scene:
  type: lanes
  from: "throwaway run of storage-network-autofs (journalctl -u autofs, date, findmnt) on pyite/linux"
  lanes: [{projects: /nas/projects}, {archive: /nas/archive}]
  slots: [{t0: "19:29:55"}, {t1: "19:30:27"}, {t2: "19:31:05"}]
simulate:
  - caption: "19:29:55: ls /nas/projects and ls /nas/archive mount both shares. A shell waits inside projects (cd /nas/projects && sleep 75); ls of archive ends at once."
    pins: {now: t0}
    mark: {projects.t0: {text: mounted, tone: ok}, archive.t0: {text: mounted, tone: ok}}
  - caption: "19:30:27, 32 s later: expiring path /nas/archive, umounting /nas/archive succeeded. projects stays: the shell's working folder is in it."
    pins: {now: t1}
    mark: {projects.t1: {text: in use, tone: info}, archive.t1: {text: unmounted, tone: warn}}
  - caption: "19:31:05: findmnt -t nfs4 lists only /nas/projects. The next lookup of archive would mount it again."
    pins: {now: t2}
    mark: {projects.t2: {text: mounted, tone: ok}, archive.t2: {text: not mounted, tone: muted}}
```

**Predict.** You change `--timeout=60` to `--timeout=30` in `nas.autofs`. Will `findmnt` show `timeout=30` on `/nas` right away?

**Task 3.** Make shares under `/nas` unmount after 30 idle seconds and apply it. Then keep one share busy with a shell that waits in it, open the other, and watch:

```bash on:ws1
sed -i 's/--timeout=[0-9]*/--timeout=30/' /etc/auto.master.d/nas.autofs
findmnt -no OPTIONS /nas | grep -o 'timeout=[0-9]*'
systemctl restart autofs
findmnt -no OPTIONS /nas | grep -o 'timeout=[0-9]*'
( cd /nas/projects && sleep 60 ) &
ls /nas/archive; date +%T
sleep 45; date +%T; findmnt -no TARGET -t nfs4 | grep nas || echo "no /nas mounts now"
```

| Command | What it does |
|---|---|
| `sed -i 's/--timeout=[0-9]*/--timeout=30/' ...` | edits the file in place (`-i`), replacing the timeout with 30 |
| `findmnt -no OPTIONS /nas`, piped to `grep -o 'timeout=[0-9]*'` | prints only the timeout of the `/nas` mount (`grep -o` prints just the matching part), before and after the restart |
| `systemctl restart autofs` | stops and starts the daemon, so it reads the master map afresh |
| `( cd /nas/projects && sleep 60 ) &` | in the background (`&`), a shell changes into the projects share and waits 60 seconds there, keeping the share in use |
| `ls /nas/archive; date +%T` | opens the archive and prints the time (hours:minutes:seconds) |
| the last line | waits 45 seconds (`sleep 45`), prints the time, and lists the NFS mounts under `/nas`; if `grep` finds none, `echo` says so |

### What happened

```text
timeout=60
timeout=30
report-2023.txt
report-2024.txt
report-2025.txt
17:37:42
17:38:27
/nas/projects
```

**The edit alone changed nothing.** The first `findmnt` still shows `timeout=60`: autofs reads the master map only when told to. After the restart, `/nas` shows `timeout=30`.

Why restart, not reload? A reload, the HUP, was enough to add `/home` in Task 2. In one run of this lab it changed the timeout too, with nothing mounted under `/nas`. In another, with `/nas/projects` mounted, `/nas` kept `timeout=60` after `systemctl reload autofs`, and showed `timeout=30` only after `systemctl restart autofs`. So Task 3 restarts the daemon.

**One share expired, one stayed.** The archive was opened at 17:37:42. By 17:38:27, 45 seconds later and idle for longer than 30, it had been unmounted. The projects share stayed: the waiting shell had its working folder in it, and a share in use is not expired.

```quiz
question: "Why is an autofs share a better choice than an fstab line for a home folder server that is sometimes down?"
choices:
  - text: "A workstation starts without it and mounts it only when someone needs it"
    correct: true
    why: "Boot doesn't wait for the server; a person who logs in while it's down gets an error then, not a stuck machine."
  - text: "autofs keeps a copy of the files for when the server is down"
    why: "autofs mounts and unmounts; it caches nothing."
  - text: "autofs uses a faster NFS version"
    why: "It runs the same mount, with the options from its map."
```

## Verify

```console
labctl check storage-network-autofs
```

## Security lens

- Everything in the last lab still holds. The home folders are exported with `sec=sys`, so root on any machine in 192.168.29.0/24 can become alice on her files by sending her number. Home folders hold keys and shell start-up files, so they are worth Kerberos or a narrower client list.
- A wildcard map turns any name into a mount request to the server. That is harmless here. But a map with `*` pointing at a server you don't control lets whoever runs that server choose what appears on your machine.
- autofs over `/home` hides whatever local folders were there. A local account whose home was in `/home` loses it while autofs runs. Keep local administrator accounts' homes elsewhere, so they can log in when the server is down.

## Further consideration

1. systemd can do the same with `x-systemd.automount` in an fstab line (systemd.mount(5)). What would you lose for the home folders if you used that instead of an autofs map?
2. The master map line `+auto.master` can read maps from a directory server. Why would a company of 300 workstations want its maps there rather than in files?

## Reference

- [autofs(5)](https://man7.org/linux/man-pages/man5/autofs.5.html): the map format, keys, options, locations, the wildcard key, `&`, and when maps are read again (Concepts, Parts 1 and 2)
- [auto.master(5)](https://man7.org/linux/man-pages/man5/auto.master.5.html): master map lines, `/etc/auto.master.d`, `--timeout`, `browse`, direct maps with `/-` (Concepts, Parts 1 and 3)
- [automount(8)](https://man7.org/linux/man-pages/man8/automount.8.html): the daemon and `-m`, which prints the maps it uses (Part 2)
- [autofs.conf(5)](https://man7.org/linux/man-pages/man5/autofs.conf.5.html): the global `timeout` and `browse_mode` (Part 1)
- [systemd.mount(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.mount.html): `x-systemd.automount` (Further consideration)
