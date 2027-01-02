# umask, setgid, the sticky bit and setuid

## Introduction

**What it is, and the problem it solves.** The nine read, write and execute switches say who may use a file that already exists. They leave four questions open: what permissions a *new* file gets, which group it gets in a shared folder, who may delete files in a folder everyone can write to, and how an ordinary user can run a program that needs more rights than they have. The umask answers the first, and three special bits, setgid, the sticky bit and setuid, answer the other three.

**Where it came from.** The primer `users-primer` tells how early Unix gave each new file ten protection bits, the tenth being "run as owner", today's setuid bit; Part 4 adds that bit's patent. For the umask, umask(2) traces the call back to 4.3BSD and System V Release 4 (SVr4) ([umask(2)](https://man7.org/linux/man-pages/man2/umask.2.html)).

**Where this lab fits.** This is the second lab of the series `users-permissions`, after `users-permissions-modes`, whose folders and classes it builds on. `users-permissions-acls` comes next, for the cases that even these bits can't express.

## Before you start

- `users-permissions-modes`: the three classes, and r, w, x on directories.
- `users-accounts-groups`: which group a new file gets, and `newgrp`.
- **Octal modes**: reading 644 and 770 as three sets of bits (the modes lab).

## Scenario

Four problems on `srv1`:

- Alice wants her new files private to her and her team from the start.
- The finance team keeps making files in `/srv/finance` that the rest of the team can't open.
- Anyone can delete anyone's file in the drop box `/srv/drop`.
- A security scan flagged a program in `/usr/local/bin` that runs as root for whoever starts it.

In this lab you meet the umask and the three special permission bits, and fix all four.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

> **What's real here.** The umask, the special bits and the kernel's checks are all real: `srv1` is a container, but it shares a real Linux kernel with the lab's virtual machine (VM), and that kernel makes every decision you see. Your terminal on `srv1` is a root shell, so the commands use `su - NAME -c '…'` to act as Alice or Bob. The "security scan" in the story is you: Part 4 runs the search such a scan would run. The flagged program, `netcheck`, was planted for this lab: it is a copy of the standard `find` tool given the setuid bit.

## Concepts for this lab

### The umask: what new files don't get

**The idea.** When a program creates a file, it doesn't pick the final permissions alone. It asks for generous ones, and a per-process setting, the umask, takes some away. The umask is a list of bits new files must *not* get.

**How it works.** A program that makes a file asks for a mode, usually `666` (`rw-rw-rw-`) for a file and `777` (`rwxrwxrwx`) for a folder. The kernel then removes every bit that is set in the process's **umask**, the "user file-creation mask" (umask(2)). With a umask of `022`, the `2`s remove `w` from the group and from others. So a new file gets `644` and a new folder `755`. umask(2) calls 022 "the typical default value" for a process ([umask(2)](https://man7.org/linux/man-pages/man2/umask.2.html)).

| umask | new file | new folder | in words |
|---|---|---|---|
| `022` | `644 rw-r--r--` | `755 rwxr-xr-x` | everyone may read, only I write |
| `002` | `664 rw-rw-r--` | `775 rwxrwxr-x` | my group may write too |
| `027` | `640 rw-r-----` | `750 rwxr-x---` | my group may read, others nothing |
| `077` | `600 rw-------` | `700 rwx------` | only me |

**Where it comes from.** The umask belongs to each process, and every program a process starts inherits it. A login sets it in two steps:

1. Logins on Linux go through **Pluggable Authentication Modules (PAM)**, a library of small checks each program lists in `/etc/pam.d`. One of them, `pam_umask`, sets the umask. On Debian it uses 022. But `USERGROUPS_ENAB yes` in `/etc/login.defs` turns on its `usergroups` behavior: a user whose primary group is their own private group gets group bits equal to the owner bits, so `002` (pam_umask(8)).
2. Then the shell reads the user's startup files, where a `umask` line can change it again.

### Three more bits

The mode has three more bits in front of the nine you know. They are written as a fourth octal digit before the other three, so `2770` is setgid plus `770` (chmod(1), inode(7)). Each changes how a program or a folder *behaves*, rather than who may use it:

| Bit | Octal | On a program | On a directory | Shown in `ls -l` |
|---|---|---|---|---|
| **setuid** | `4000` | runs with the *file owner's* user identifier (UID) | (no effect on Linux) | `s` in the owner's `x` place |
| **setgid** | `2000` | runs with the file's group | new entries get the directory's group; new subfolders get setgid too | `s` in the group's `x` place |
| **sticky** | `1000` | (no effect) | only an entry's owner, the directory's owner or root may delete or rename it | `t` in the others' `x` place |

Because these letters sit where an `x` would be, a lowercase `s` or `t` means both the special bit and `x` are on. A capital `S` or `T` means the special bit is set but the `x` under it isn't.

Each Part below takes one of them: setgid in Part 2, sticky in Part 3, setuid in Part 4.

## Part 1 — The umask

### The idea

`chmod` fixes a file after it is made. The umask decides how it is made. A careful default saves fixing every new file by hand.

### See it

As Alice, print her umask two ways, then make a file and a folder in `/tmp` and list them:

```bash on:srv1
su - alice -c 'umask; umask -S; touch /tmp/a1; mkdir /tmp/d1; ls -ld /tmp/a1 /tmp/d1'
```

- `umask` prints the mask: the bits to remove.
- `umask -S` prints the opposite, the bits that are *kept*, in letters. It is easier to read.

```text
0002
u=rwx,g=rwx,o=rx
-rw-rw-r-- 1 alice alice  0 Dec 15 16:41 /tmp/a1
drwxrwxr-x 2 alice alice 40 Dec 15 16:41 /tmp/d1
```

- `0002`: the mask removes only others' `w`. The leading `0` is the special-bits digit.
- `u=rwx,g=rwx,o=rx`: the same thing as kept bits.
- The file got `rw-rw-r--` (664) and the folder `rwxrwxr-x` (775), as the table predicts for `002`.

Alice gets `002`, not the `022` root has. Her primary group is `alice`, a group with only her in it, so letting "the group" write costs nothing. That is the reason Debian gives each user a private group.

Red Hat gave the same reasoning for its "user private group" scheme: the traditional 022 keeps group members from changing a user's new files, and with a private group that "group protection" is not needed. The payoff comes in Part 2: in a team folder with setgid, a umask of 002 lets the whole team edit each other's new files with no extra work ([Red Hat Linux 9 Reference Guide, 6.4 User Private Groups](https://mirror.apps.cam.ac.uk/pub/doc/redhat/redhat9/rhl-rg-en-9/s1-users-groups-private-groups.html)).

The card does the same sum for one file, with Alice's umask now and after Task 1. The "removed" column shows which of the nine bits the umask takes away.

```show
title: "666 minus the umask"
text: "Step through what alice's new file and new folder got with her umask, the mask of bits to take away: 0002 from her login now, and 0027 once Task 1 sets it."
simplifies: "touch asks for rw for everyone (666) and mkdir for rwx for everyone (777), as their manual pages say; only the results were measured. A default access control list on a folder replaces the umask there (lab users-permissions-acls)."
scene: {type: table, from: "users-permissions-umask-special See it and Task 1 on srv1 (umask, ls -ld), Debian 13"}
tables:
  "alice's new files":
    columns: [umask (bits taken away), new file (touch), new folder (mkdir)]
    rows: []
simulate:
  - caption: "alice's login sets her umask to 0002: take away only write for others. umask -S says the same as the bits kept: u=rwx,g=rwx,o=rx."
    tables: {"alice's new files": {set: [["0002", "", ""]]}}
    mark: {"alice's new files": {"0002": info}}
  - caption: "touch asks for rw for everyone. The kernel takes away others' w, so the file is rw-rw-r-- (664)."
    tables: {"alice's new files": {set: [["0002", "-rw-rw-r-- (664)", ""]]}}
    mark: {"alice's new files": {"0002": {"new file (touch)": ok}}}
  - caption: "mkdir asks for rwx for everyone. The same mask takes away others' w: the folder is rwxrwxr-x (775)."
    tables: {"alice's new files": {set: [["0002", "-rw-rw-r-- (664)", "drwxrwxr-x (775)"]]}}
    mark: {"alice's new files": {"0002": {"new folder (mkdir)": ok}}}
  - caption: "After Task 1 her login reads umask 027 from ~/.profile: take away the group's w and everything for others. The same touch now makes rw-r----- (640). The program asked for the same thing; only the umask changed."
    tables: {"alice's new files": {set: [["0027", "-rw-r----- (640)", "(your Predict)"]]}}
    mark: {"alice's new files": {"0002": null, "0027": {"new file (touch)": ok}}}
```

**Predict.** If Alice's `~/.profile` sets `umask 027`, what mode will a folder she makes get?

**Task 1.** Make Alice's login shells start with the umask `027`. A login shell reads `~/.profile`, the startup file in her home folder, so add the line there. Then try it, and clean up the test files:

```bash on:srv1
echo 'umask 027' >> /home/alice/.profile
su - alice -c 'umask; touch /tmp/a2; mkdir /tmp/d2; ls -ld /tmp/a2 /tmp/d2'
rm -rf /tmp/a1 /tmp/d1 /tmp/a2 /tmp/d2
```

### What happened

```text
0027
-rw-r----- 1 alice alice  0 Dec 15 16:41 /tmp/a2
drwxr-x--- 2 alice alice 40 Dec 15 16:41 /tmp/d2
```

**Order.** PAM set `002` first. Then bash, as a login shell, read `~/.profile` and ran `umask 027`, which replaced it. The `0027` shows the result.

**Modes.** The new file is `640` and the folder `750`: the group may read, others get nothing.

**Where to put it.** A shell that isn't a login shell (a new terminal window, say) reads `~/.bashrc` instead. So a umask that must hold everywhere goes where both see it (series lab `shell-environment-startup-files`).

**It only removes.** The umask never adds bits. A program that asks for `600` gets `600` whatever the umask.

```quiz
question: "With umask 077, what mode does a new folder get?"
choices:
  - text: "700"
    correct: true
    why: "777 minus 077 leaves only the owner's rwx."
  - text: "077"
    why: "The umask lists bits to remove, not to give."
  - text: "600"
    why: "Folders start from 777, so the owner keeps x as well."
```

## Part 2 — setgid on a shared folder

### The idea

A new file normally gets its creator's primary group. In lab `users-accounts-groups`, Alice had to use `newgrp finance` so that her file belonged to the team. The setgid bit on a folder does that for everyone: every new file in it gets the folder's group, whoever makes it (open(2)).

```show
title: "A new file in a setgid folder"
text: "Step through alice making a file in /srv/finance before and after chmod g+s."
simplifies: "Only the file's group is followed; its mode still comes from the umask."
stage:
  nodes:
    alice: {at: [60, 130], icon: "🧑", label: "alice (gid alice)"}
    kernel: {at: [300, 130], kind: server, label: "kernel"}
    dir: {at: [520, 130], icon: "📁", label: "/srv/finance"}
  links:
    - alice-kernel
    - kernel-dir
tables:
  "files":
    columns: [file, "folder setgid?", file's group]
    rows: []
simulate:
  - caption: "Without setgid, a new file gets the creator's primary group: alice. The rest of finance can't use the group bits on it."
    send: [{from: alice, to: kernel, label: "create before.txt", color: "#1c7ed6"}, {from: kernel, to: dir, label: "alice:alice", color: "#e8590c", at: 0.5}]
    tables: {"files": {set: [["before.txt", "no", alice]]}}
  - caption: "With setgid on the folder, the kernel gives the new file the folder's group instead."
    send: [{from: alice, to: kernel, label: "create after.txt", color: "#1c7ed6"}, {from: kernel, to: dir, label: "alice:finance", color: "#2b8a3e", at: 0.5}]
    tables: {"files": {set: [["after.txt", "yes", finance]]}}
  - caption: "A new subfolder gets the group and the setgid bit, so the rule carries down the tree."
    tables: {"files": {set: [["sub/", "yes", "finance, setgid"]]}}
  - caption: "Outcome: everything made in the folder after the change belongs to finance, with nobody running newgrp. Files made before keep their group."
```

**Predict.** After `chmod g+s /srv/finance`, what will `ls -ld /srv/finance` show in the group's `x` place?

**Task 2.** Set the setgid bit on `/srv/finance` and compare a file made before with one made after. `chmod g+s` adds the **s**pecial bit for the **g**roup, which is setgid. The last line cleans up:

```bash on:srv1
su - alice -c 'touch /srv/finance/before.txt'
chmod g+s /srv/finance
ls -ld /srv/finance
su - alice -c 'touch /srv/finance/after.txt; mkdir /srv/finance/sub'
ls -l /srv/finance
rm -rf /srv/finance/before.txt /srv/finance/after.txt /srv/finance/sub
```

### What happened

```text
drwxrws--- 2 root finance 4096 Dec 15 16:41 /srv/finance
-rw-r----- 1 alice finance    0 Dec 15 16:41 after.txt
-rw-r----- 1 alice alice      0 Dec 15 16:41 before.txt
drwxr-s--- 2 alice finance 4096 Dec 15 16:41 sub
```

**The folder.** The `s` in the group's `rws` is setgid with `x` under it; the mode is now `2770`.

**The files.** `before.txt` kept Alice's own group. `after.txt` got `finance`. The new `sub` folder inherited both the group and the bit: its `r-s` shows setgid too. (The listing also shows the team's existing `budget.ods`; it is left out above.)

**The modes.** Setgid only chooses the *group*. The file's mode still came from Alice's umask, `027`, so `rw-r-----`: the team may read it, not change it. A team folder usually pairs setgid with a umask of `002` for its members, or with a default access control list (lab `users-permissions-acls`).

```quiz
question: "Bob, in finance, copies a file into the setgid folder /srv/finance with cp. Which group does the copy get?"
choices:
  - text: "finance, because cp makes a new file and the folder is setgid"
    correct: true
    why: "A new file in a setgid folder takes the folder's group, whoever makes it."
  - text: "bob, because it is his file"
    why: "That is what happens in a folder without setgid."
  - text: "The original file's group"
    why: "cp keeps it only with -p or -a, and then only if bob may set that group."
```

## Part 3 — The sticky bit on shared folders

### The idea

`/tmp` must be writable by everyone, yet nobody should be able to delete someone else's file there. Deleting needs only write on the folder (lab `users-permissions-modes`), so plain permissions can't express that.

The sticky bit adds the rule: in a sticky folder, only a file's owner, the folder's owner or root may delete or rename it (path_resolution(7)). The FreeBSD manual states the need plainly: the shared temporary folder "must be publicly writable", yet users should not be able to delete or rename each other's files there ([FreeBSD sticky(7)](https://man.freebsd.org/cgi/man.cgi?query=sticky&sektion=7)). This lab's own reading of the trade-off: it is small, because the folder's owner and root keep the power to clean it up.

Compare `/tmp`, which Debian sets up this way, with the drop box:

```bash on:srv1
ls -ld /tmp /srv/drop
```

```text
drwxrwxrwt 7 root root  140 Dec 15 16:41 /tmp
drwxrwxrwx 2 root root 4096 Dec 15 16:40 /srv/drop
```

Both give everyone `rwx`. Only `/tmp` ends in `t`, the sticky bit.

```show
title: "rm in a sticky folder"
text: "Step through bob trying to delete alice's file in /srv/drop once the folder has the sticky bit, the rule that only an owner may delete."
simplifies: "Output from this lab's run. Task 3 runs chmod and ls -ld on separate lines, and its su line goes on to bob's own file; here it is cut to the part about alice's file. Renaming over a file follows the same rule and isn't shown."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "users-permissions-umask-special Part 3 and Task 3 on srv1, Debian 13"}
simulate:
  - caption: "Both folders let everyone write (rwx for others). Only /tmp ends in t: the sticky bit."
    run:
      cmd: ls -ld /tmp /srv/drop
      out: |
        drwxrwxrwt 7 root root  140 Dec 15 16:41 /tmp
        drwxrwxrwx 2 root root 4096 Dec 15 16:40 /srv/drop
      hl: {"drwxrwxrwt": info, "drwxrwxrwx": warn}
  - caption: "chmod +t adds the sticky bit to /srv/drop. Its mode is now 1777, the same as /tmp."
    run:
      cmd: chmod +t /srv/drop; ls -ld /srv/drop
      out: "drwxrwxrwt 2 root root 4096 Dec 15 16:41 /srv/drop"
      hl: {"drwxrwxrwt": ok}
  - caption: "bob may still write in the folder, but he owns neither alice's file nor the folder. The kernel refuses: 'Operation not permitted' (EPERM), not 'Permission denied'."
    run:
      cmd: su - bob -c 'rm -f /srv/drop/alice-notes.txt'
      out: "rm: cannot remove '/srv/drop/alice-notes.txt': Operation not permitted"
      hl: {"Operation not permitted": ok}
```

**Predict.** With the sticky bit on, can Bob still put a file in `/srv/drop` and delete it again?

**Task 3.** Set the sticky bit on `/srv/drop` (`chmod +t`), then try as Bob: delete Alice's file, write a file of his own, delete it, and list what is left:

```bash on:srv1
chmod +t /srv/drop
ls -ld /srv/drop
su - bob -c 'rm -f /srv/drop/alice-notes.txt; echo mine > /srv/drop/bob.txt; rm /srv/drop/bob.txt; ls /srv/drop'
```

### What happened

```text
drwxrwxrwt 2 root root 4096 Dec 15 16:41 /srv/drop
rm: cannot remove '/srv/drop/alice-notes.txt': Operation not permitted
alice-notes.txt
```

The folder is now `1777`, like `/tmp`. Bob could still add and remove his own file, because he owns it, so it left no trace in the listing. Alice's file is still there.

Notice the wording of the refusal: "Operation not permitted", not "Permission denied". The folder's ordinary bits allowed the delete; the sticky rule did not, and the kernel reports that as a different error (`EPERM`, unlink(2)). Without the bit, the `rm` would have succeeded silently.

```quiz
question: "/tmp is drwxrwxrwt. Who may delete a file that alice made there?"
choices:
  - text: "alice, root, and the owner of /tmp (also root)"
    correct: true
    why: "In a sticky folder, deletion needs ownership of the file or the folder, or root."
  - text: "Anyone, because /tmp is writable by everyone"
    why: "That is what the sticky bit takes away."
  - text: "Only alice"
    why: "The folder's owner and root may too."
```

## Part 4 — Programs that run as their owner

### The idea

Some jobs need root's power for a moment on behalf of an ordinary user. `passwd` must write `/etc/shadow`, which only root may change; `sudo` must start a command as root. Such a program is **setuid** root.

A process carries more than one user number (credentials(7)):

- the **real UID**: who started it;
- the **effective UID**: whose rights it uses. This is the one the kernel checks.

Normally both are the same. When a file with the setuid bit runs, the kernel sets the effective UID to the file's owner, whoever started it. That is safe only if the program does exactly its job and nothing a user can steer elsewhere.

**Why the bit exists.** Dennis Ritchie and Ken Thompson's description of Unix gives the problem it solves: "a program may keep an accounting file that should neither be read nor changed except by the program itself". Read, write and execute can't say "only through this program"; the setuid bit can ([Ritchie and Thompson, 1978, section 3.5](https://cseweb.ucsd.edu/~ricko/CSE80/Unix_TimeSharing_System_cacm.html)).

A third number makes careful setuid programs possible. The **saved set-user-ID** keeps a copy of the effective UID, so "a set-user-ID program can assume and drop privileges" by switching its effective UID between the real one and the saved one ([credentials(7)](https://man7.org/linux/man-pages/man7/credentials.7.html)). That lets a program written to be setuid use root only for the moment it needs it. The planted tool in this Part was never written to be setuid at all.

<details class="deeper"><summary>Going deeper: the patent on setuid</summary>

Bell Telephone Laboratories patented the setuid bit, with Dennis M. Ritchie as inventor: filed 9 July 1973, granted 16 January 1979 as US 4,135,240 ([Google Patents](https://patents.google.com/patent/US4135240A/en)).

</details>

The card shows what goes wrong when a program that *can* be steered gets the bit. `find` can run any command you name with its `-exec` option.

```show
title: "A setuid copy of find"
text: "Step through bob running netcheck, a setuid-root copy of find, with -exec."
simplifies: "The real and saved UIDs are folded into one line; only the effective UID decides access."
stage:
  nodes:
    bob: {at: [60, 130], icon: "🧑", label: "bob (uid 1001)"}
    prog: {at: [300, 130], kind: server, label: "netcheck (setuid root)"}
    shadow: {at: [520, 130], icon: "📄", label: "/etc/shadow"}
  links:
    - bob-prog
    - prog-shadow
tables:
  "the process":
    columns: [uid, value]
    rows: []
simulate:
  - caption: "bob starts netcheck. The file is owned by root and has the setuid bit, so the kernel sets the process's effective UID to 0, root."
    send: [{from: bob, to: prog, label: "exec", color: "#1c7ed6"}]
    tables: {"the process": {set: [[real, "1001 (bob)"], [effective, "0 (root)"]]}}
  - caption: "find's -exec runs any command bob names, and that command inherits the effective UID 0. Reading /etc/shadow is allowed."
    send: [{from: prog, to: shadow, label: "-exec head /etc/shadow", color: "#c92a2a"}]
    ports: {prog:shadow: {text: "allowed: euid 0", tone: bad}}
  - caption: "With the bit removed (chmod u-s), the same command runs as bob, and the kernel refuses."
    tables: {"the process": {set: [[real, "1001 (bob)"], [effective, "1001 (bob)"]]}}
    ports: {prog:shadow: {text: "Permission denied", tone: ok}}
  - caption: "Outcome: the setuid bit lent bob all of root's rights, because find does whatever it is told. Without the bit, netcheck is a harmless copy of find."
```

**Predict.** `/usr/bin/passwd` and `/usr/local/bin/netcheck` are both `-rwsr-xr-x root`. What makes one of them a problem?

**Task 4.** List every setuid program on the root file system, ask the package database where each came from, try the odd one as Bob, then take its bit away:

```bash on:srv1
find / -xdev -type f -perm -4000 -printf '%M %u %p\n' 2>/dev/null
for f in $(find / -xdev -type f -perm -4000 2>/dev/null); do dpkg -S "$f" 2>/dev/null || echo "$f: not from any package"; done
su - bob -c '/usr/local/bin/netcheck /etc/shadow -maxdepth 0 -exec id \; -exec head -n 2 /etc/shadow \;'
chmod u-s /usr/local/bin/netcheck
su - bob -c '/usr/local/bin/netcheck /etc/shadow -maxdepth 0 -exec head -n 1 /etc/shadow \;'
```

Line by line:

| Command | What it does |
|---|---|
| `find / -xdev -type f -perm -4000 -printf '%M %u %p\n'` | searches from `/` without crossing into other file systems (`-xdev`), for plain files (`-type f`) with the setuid bit set (`-perm -4000`), and prints mode, owner and path; `2>/dev/null` hides "Permission denied" noise |
| `for f in …; do dpkg -S "$f" … done` | asks Debian's package database (`dpkg -S`) which package installed each file; a file no package owns gets "not from any package" |
| `su - bob -c '/usr/local/bin/netcheck /etc/shadow -maxdepth 0 -exec id \; -exec head …'` | as Bob, runs `netcheck` (that is, `find`) on the one file `/etc/shadow` (`-maxdepth 0` stops it going further), and has it run `id` and then `head` on that file |
| `chmod u-s` | takes the setuid bit (`s` for the owner, `u`) off |
| the last line | the `head` test again, without the bit |

### What happened

```text
-rwsr-xr-x root /usr/bin/passwd
-rwsr-xr-x root /usr/bin/su
-rwsr-xr-x root /usr/bin/sudo
...
-rwsr-xr-x root /usr/local/bin/netcheck
/usr/local/bin/netcheck: not from any package
uid=1001(bob) gid=1001(bob) euid=0(root) groups=1001(bob),1005(alpha)
root:*:20780:0:99999:7:::
daemon:*:20780:0:99999:7:::
head: cannot open '/etc/shadow' for reading: Permission denied
```

The sample is trimmed: `...` stands for more setuid programs, and the loop's lines for the packaged programs are left out.

**The list.** Every other setuid program came from a Debian package and was written to be one: `passwd` only lets you change your own password. Only `netcheck` came from no package, which is what made it stand out.

**The test.** `id` showed the two UIDs: real `uid=1001(bob)`, effective `euid=0(root)`. Then `head` read the first lines of `/etc/shadow`, a file only root may read. `netcheck` is `find` copied and given the bit, and `find` runs whatever `-exec` names. Bob could just as well have started a root shell.

**Why not every program.** Bash drops a setuid UID unless started with `-p`, but `find`, editors and many others don't. That is why a setuid bit on a general-purpose tool hands out root.

**The fix.** After `chmod u-s`, `head` ran as Bob and was refused. Deleting the copy would have worked too.

```quiz
question: "Why is passwd safe as a setuid-root program, while a setuid copy of find is not?"
choices:
  - text: "passwd does one fixed job and checks who you are; find runs any command you name"
    correct: true
    why: "The bit gives the program root's power; it is safe only if the program can't be steered to other work."
  - text: "passwd is in /usr/bin and netcheck is in /usr/local/bin"
    why: "The folder doesn't matter; the program's behavior does."
  - text: "find can't run as root"
    why: "Anything can run with effective UID 0 once the setuid bit is set on a root-owned file."
```

## Summary

- The umask lists the bits a new file must not get. It only removes: the program asks for a mode, and the kernel takes the umask's bits away.
- The umask belongs to a process and is inherited. You set Alice's in her login startup file, and it replaced the one PAM had set.
- Setgid on a folder gives every new file the folder's group, and new subfolders carry the bit on. It doesn't choose the file's mode.
- In a sticky folder, only a file's owner, the folder's owner or root may delete or rename the file. You set it on the drop box, and Bob could no longer delete Alice's file.
- Setuid makes a program run with its file owner's rights. The kernel checks the effective UID, not the UID of the person who started it.
- A setuid-root program is safe only if nobody can steer it. A setuid copy of find ran any command Bob named, as root.
- You listed every setuid program, asked which package each came from, and took the bit off the one that came from none.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| umask | The bits that a process's new files don't get | The umask: what new files don't get |
| Setuid | A bit that runs a program with its file owner's UID | Three more bits |
| Setgid | A bit that gives a folder's new entries the folder's group | Three more bits |
| Sticky bit | A bit that lets only owners and root delete or rename in a folder | Three more bits |
| Real UID | Who started the process | Part 4 |
| Effective UID | Whose rights the process uses; the kernel checks this one | Part 4 |
| Saved set-user-ID | A copy of the effective UID, so a program can drop and regain its rights | Part 4 |

## Verify

```console
labctl check users-permissions-umask-special
```

## Security lens

- A setuid-root program an attacker can steer is root. Notice new ones: `find / -xdev -perm -4000` against a list you saved, and `dpkg -S` for where each came from.
- Mount folders users may write to with `nosuid` (`/tmp`, `/home`, removable media), so a setuid file copied there gives no power (mount(8)).
- A folder anyone may write to without the sticky bit lets one user delete or replace another's files. Notice it: `find / -xdev -type d -perm -0002 ! -perm -1000`.
- A umask of `000` makes every new file writable by everyone. Notice it: `umask` in a fresh login of each kind of user.

## Further consideration

1. Why does setgid on a folder not help if a team member moves a file into it with `mv` from elsewhere on the same file system?
2. Many modern distributions replace some setuid programs with file capabilities (`getcap`), which give one specific power instead of all of root's. What would `ping` need, and why is that safer?

## Reference

- [umask(2)](https://man7.org/linux/man-pages/man2/umask.2.html): the mask, inheritance, the `0666 & ~umask` rule, 022 as the typical default, and its history in 4.3BSD and SVr4 (Introduction, Concepts, Part 1)
- [pam_umask(8)](https://man7.org/linux/man-pages/man8/pam_umask.8.html): the login's umask and `usergroups` turning 022 into 002 (Concepts, Part 1)
- [login.defs(5)](https://manpages.debian.org/trixie/login.defs/login.defs.5.en.html): `USERGROUPS_ENAB` (Concepts)
- [chmod(1)](https://man7.org/linux/man-pages/man1/chmod.1.html) and [inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html): the setuid, setgid and sticky bits, their octal values and meanings on directories (Concepts)
- [open(2)](https://man7.org/linux/man-pages/man2/open.2.html): a new file's group in a setgid directory (Part 2)
- [path_resolution(7)](https://man7.org/linux/man-pages/man7/path_resolution.7.html) and [unlink(2)](https://man7.org/linux/man-pages/man2/unlink.2.html): the sticky bit's deletion rule and `EPERM` (Part 3)
- [credentials(7)](https://man7.org/linux/man-pages/man7/credentials.7.html) and [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): real, effective and saved set-user-IDs, dropping and regaining privileges, and the setuid bit on exec (Part 4)
- D. M. Ritchie and K. Thompson, ["The UNIX Time-Sharing System"](https://cseweb.ucsd.edu/~ricko/CSE80/Unix_TimeSharing_System_cacm.html), The Bell System Technical Journal, July-August 1978 (revised from Communications of the ACM, July 1974): the set-user-ID bit and its accounting-file example (section 3.5, Part 4)
- [US Patent 4,135,240, "Protection of data file contents"](https://patents.google.com/patent/US4135240A/en), Google Patents: inventor Dennis M. Ritchie, Bell Telephone Laboratories, filed 9 July 1973, granted 16 January 1979 (Part 4, Going deeper: the patent on setuid)
- [FreeBSD sticky(7)](https://man.freebsd.org/cgi/man.cgi?query=sticky&sektion=7): why a publicly writable folder needs restricted deletion (Part 3)
- [Red Hat Linux 9 Reference Guide, 6.4 User Private Groups](https://mirror.apps.cam.ac.uk/pub/doc/redhat/redhat9/rhl-rg-en-9/s1-users-groups-private-groups.html) (a university mirror of Red Hat's manual): why private groups make 002 safe, with setgid team folders (Part 1)
- [bash(1)](https://man7.org/linux/man-pages/man1/bash.1.html), "INVOCATION": bash resets the effective UID unless `-p` is given (Part 4)
- [mount(8)](https://man7.org/linux/man-pages/man8/mount.8.html): the `nosuid` option (Security lens)
- [dpkg(1)](https://manpages.debian.org/trixie/dpkg/dpkg.1.en.html): `-S` finds the package a file came from (Part 4)
- [find(1)](https://man7.org/linux/man-pages/man1/find.1.html): `-xdev`, `-perm`, `-maxdepth`, `-exec` and `-printf` (Part 4)
