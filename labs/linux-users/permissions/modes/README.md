# Read, write and execute on files and directories

## Introduction

**What it is, and the problem it solves.** Accounts and groups say who someone is. Permissions say what each of them may do with each file and folder. Every time a program opens, changes or runs a file, the kernel answers that question from three things stored on the file: its owner, its group and its **mode**, a set of yes-or-no switches for read, write and execute. This lab reads those switches the way the kernel does, and sets them.

**Where it came from.** The primer `users-primer` tells where the model came from, and this lab's switches are the oldest part of it. In 1978 Dennis Ritchie and Ken Thompson of Bell Labs described "a set of ten protection bits" given to each new file: nine for read, write and execute by the owner, by other members of the owner's group, and by everyone else, and a tenth, the setuid bit, which a later lab of this module covers ([Ritchie and Thompson, 1978, section 3.5](https://cseweb.ucsd.edu/~ricko/CSE80/Unix_TimeSharing_System_cacm.html)).

**Where this lab fits.** This is the first lab of the series `users-permissions`, after the series `users-accounts`, which made the people and groups it uses. `users-permissions-umask-special` comes next, then `users-permissions-acls` and `users-permissions-limits`.

## Before you start

- `users-accounts-groups`: primary and supplementary groups.
- `shell-files-tree`: reading a line of `ls -l`.
- **The module's primer**: why the kernel checks permissions, and what makes root special.

## Scenario

Three things on `srv1` need fixing today:

- a sales summary can be changed by anyone with an account;
- the alpha project's folder is open to everyone, but nobody on the team may write in it;
- the reports, which Alice kept until now, are handed to Carol and the finance team.

In this lab you read permission strings the way the kernel does, and set modes and owners with `chmod`, `chown` and `chgrp`.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | management only |

The people: `alice` and `carol` are in the group `finance`; `bob` and `carol` are in `alpha`; `dave` is in neither. Series `users-accounts` shows how such accounts and groups are made.

> **What's real here.** Every permission check in this lab is made by a real Linux kernel, the same way as on any server. `srv1` is a container that shares that kernel with the lab's virtual machine (VM), which changes nothing about files and modes. Your terminal on `srv1` is a root shell, and root skips most permission checks. So to see what an ordinary person gets, the commands run as them with `su - NAME -c 'COMMAND'`: root may become anyone without a password, and the quoted command runs in a fresh login shell as that person.

## Concepts for this lab

The primer (`users-primer`) explains why the kernel checks permissions at all. This lab needs three ideas from it, in a little more detail.

### Three classes, three permissions

Every file and folder (directory) has an owner, which is a user, and a group. It also has a **mode**: nine yes-or-no switches, called permission bits (chmod(1)). They come in three sets of three, one set for each **class** of people:

| Class | Letter | Who |
|---|---|---|
| owner | `u` (user) | the one user who owns the file |
| group | `g` | members of the file's group |
| others | `o` | everyone else |

Each set says whether that class may **read** (`r`), **write** (`w`) and **execute** (`x`), that is, run the file as a program. `ls -l` prints the mode right after the file's type (`-` for a plain file, `d` for a folder):

```text
-rw-rw-rw-  1 alice alice   26 Dec 15 16:40 summary.txt
 └┬┘└┬┘└┬┘
  u  g  o
```

Here the owner, the group and others may all read and write, and nobody may execute. A `-` means the switch is off.

These nine bits go back to early Unix (see Introduction). The whole scheme fits in the nine permission characters of a listing, and that is also its limit: one owner, one group and everyone else, with no room for a fourth kind of person.

### The kernel picks one class

When a process asks for access, the kernel first decides which *one* class the process is in. Then it uses *only* that class's bits (path_resolution(7), "Permission"):

1. If the process's user identifier (UID), its user number, is the file's owner, use the owner bits.
2. Otherwise, if the file's group is the process's primary group or one of its supplementary groups, use the group bits.
3. Otherwise, use the others bits.

The first match wins, even when a later class would allow more. Think of a form with three rows: the kernel finds the one row that describes you and reads only that row.

The manual states this order but not why it was chosen. The rest of this paragraph is this lab's own reading, not a source's. What it gives you is a way to say "everyone but these people": a group or an owner can be given fewer rights than others, and the kernel will hold them to it. What it costs is the surprise in Part 1.

Root is the exception. A process with UID 0 skips these checks for reading and writing. To execute a file, it needs only one `x` anywhere in the mode (path_resolution(7), capabilities(7)).

### Numbers for the same bits

Each set of three can also be written as one digit. `r` counts 4, `w` counts 2, `x` counts 1, and you add up the ones that are on:

| Bits | Sum | Digit |
|---|---|---|
| `rw-` | 4 + 2 + 0 | 6 |
| `r-x` | 4 + 0 + 1 | 5 |
| `r--` | 4 + 0 + 0 | 4 |
| `---` | 0 | 0 |

Three digits, owner then group then others, give the whole mode. So `rw-r--r--` is **644** and `rwxrwx---` is **770**. These are octal (base-8) numbers, because each digit runs from 0 to 7.

Two ways to use them:

- `stat -c %a FILE` prints the number, and `chmod 644 FILE` sets the whole mode at once.
- The letter form changes some bits and leaves the rest: `chmod g+w` adds write for the group, `chmod o-r` takes read from others, and `chmod u=rw,go=r` sets the owner to exactly `rw-` and the group and others to exactly `r--`.

## Part 1 — Which class you are in

### The idea

Permissions read like "who may do what". The kernel reads them as "which one line applies to you". That surprises people when an owner has *fewer* rights than their group.

### See it

List both folders, then try to read the same file as Bob and as Carol:

```bash on:srv1
ls -l /srv/reports /srv/notes
su - bob -c 'cat /srv/notes/plan.txt'
su - carol -c 'cat /srv/notes/plan.txt'
```

```text
/srv/notes:
----rwxr-- 1 bob alpha 26 Dec 15 16:40 plan.txt
/srv/reports:
drwxr-xr-x  2 alice alice 4096 Dec 15 16:40 2025
-rw-rw-r--+ 1 alice alice   20 Dec 15 16:40 forecast.ods
-rw-rw-rw-  1 alice alice   26 Dec 15 16:40 summary.txt
cat: /srv/notes/plan.txt: Permission denied
plan for the alpha launch
```

Read `plan.txt`'s line from the left:

| Field | Value | Means |
|---|---|---|
| type | `-` | a plain file |
| owner bits | `---` | the owner may do nothing |
| group bits | `rwx` | members of the group may do everything |
| others bits | `r--` | everyone else may read |
| link count | `1` | one name points to this file |
| owner, group | `bob alpha` | owned by bob, group alpha |
| size | `26` | 26 bytes |

The two lines at the end are the answers. Bob owns `plan.txt` and is in `alpha`, whose bits are `rwx`, but he can't read it. He matched the owner class first, and the owner bits are `---`. Carol, in `alpha` but not the owner, matched the group class and reads it.

The `+` after `forecast.ods`'s mode means it has an access control list, extra entries for more people (lab `users-permissions-acls`).

The card follows the kernel's check for both of them. Each line is one step in the order the kernel tries: the owner first, then the group, then others.

```show
title: "The kernel's permission check"
text: "Step through bob and then carol asking to read plan.txt (mode ----rwxr--, owner bob, group alpha)."
simplifies: "Only the three classes are drawn; access control lists (lab users-permissions-acls) add steps between the owner and the group."
stage:
  nodes:
    proc: {at: [60, 130], icon: "🧑", label: "the process"}
    owner: {at: [280, 40], kind: server, label: "owner? ---"}
    group: {at: [280, 130], kind: server, label: "group? rwx"}
    other: {at: [280, 220], kind: server, label: "others: r--"}
  links:
    - proc-owner
    - owner-group
    - group-other
tables:
  "the decision":
    columns: [who, class used, "read?"]
    rows: []
simulate:
  - caption: "bob (UID 1001) asks to read. The file's owner is 1001: he is the owner, so the owner bits decide, and they are ---."
    send: [{from: proc, to: owner, label: "bob: uid 1001", color: "#1c7ed6"}]
    ports: {owner:proc: {text: "--- : denied", tone: bad}}
    tables: {"the decision": {set: [[bob, owner, "no"]]}}
  - caption: "The group bits are never looked at for bob, though they say rwx and he is in alpha. The first match wins."
  - caption: "carol is not the owner, so the check moves on. Her groups include alpha, the file's group, so the group bits decide."
    send: [{from: proc, to: owner, label: "carol: not owner", color: "#1c7ed6"}, {from: owner, to: group, label: "in alpha", color: "#1c7ed6", at: 0.5}]
    ports: {group:owner: {text: "rwx : allowed", tone: ok}}
    tables: {"the decision": {set: [[carol, group, "yes"]]}}
  - caption: "Outcome: the same file gave two answers. The owner is refused and a group member may read, because each person gets exactly one row of the mode."
```

**Predict.** `summary.txt` is `rw-rw-rw-`. Dave is in none of its groups. Can he add a line to it?

**Task 1.** Try it as Dave. Then make `summary.txt` changeable by its owner only and readable by everyone: set it with letters, then check the number. The commands:

```bash on:srv1
su - dave -c 'echo "dave was here" >> /srv/reports/summary.txt'
tail -n 1 /srv/reports/summary.txt
chmod u=rw,go=r /srv/reports/summary.txt
stat -c '%a %A' /srv/reports/summary.txt
```

- `echo … >>` adds a line to the end of the file, as Dave.
- `tail -n 1` prints the file's last line, to see whether Dave's line arrived.
- `chmod u=rw,go=r` sets the owner (`u`) to exactly `rw`, and the group and others (`go`) to exactly `r`.
- `stat -c '%a %A'` prints the mode twice: as a number (`%a`) and as letters (`%A`).

### What happened

```text
dave was here
644 -rw-r--r--
```

The first line is Dave's: he changed the report. He fell through to the others class, and its `w` let him write. That is what a final `rw-` (or a `6` in the last digit) means: anyone with an account on the server.

The second line is the new mode. `u=rw,go=r` gave the owner `rw-` (6) and the group and others `r--` (4 each), which is `644`. `chmod 644` would have done the same in one number. Letters are clearer when you change one bit (`chmod o-w`) and want to keep the rest.

```quiz
question: "A file is -r--rw-rw- and owned by alice. alice is in the file's group. Can alice write to it?"
choices:
  - text: "No: she is the owner, and the owner bits are r--"
    correct: true
    why: "The kernel uses the first class that matches; for the owner that is the owner bits only."
  - text: "Yes: her group has rw-"
    why: "The group bits apply only to someone who is not the owner."
  - text: "Yes: others have rw-, and that applies to everyone"
    why: "Others means everyone who matched neither the owner nor the group."
```

## Part 2 — What the bits mean on a directory

### The idea

A folder holds no file contents. It is a list of names, each pointing to the file's record on disk, its inode (series lab `shell-files-links`). So a folder's permissions are about the list, not the files in it (path_resolution(7)):

| On a directory | Allows | Without it |
|---|---|---|
| `r` | `ls`: reading the names | names can't be listed |
| `x` | `cd` into it, open a file in it by name | nothing inside can be reached, even with its name |
| `w` | create, delete and rename entries (needs `x` too) | no new or removed files |

`x` on a folder is also called **search**: it lets you use a name to reach what it points to.

One result surprises people. Deleting a file changes the folder's list, not the file. So you may delete a file you can't even read, if you may write in its folder. And you can't delete your own file from a folder you can't write to. Lab `users-permissions-umask-special` shows how the sticky bit limits this.

The card shows Bob, who is "others" for this folder, as its others bits change. The table's last two columns use a file `f` inside it.

```show
title: "r, x and w on a directory"
text: "Step through bob using a folder whose others bits change from r-- to --x to -wx. f inside it is rw-r--r--, readable by everyone."
simplifies: "A throwaway folder /tmp/dirt owned by root, with one file f; only the others class matters, as bob is neither owner nor in the group. Each cell is what the command printed, or what it did."
scene: {type: table, from: "users-permissions-modes srv1, chmod 704/701/703/707 on /tmp/dirt, as bob (run Dec 21)"}
tables:
  "what bob can do in the folder":
    columns: [others bits, "list names (ls)", "read f (cat)", "delete f (rm)", "make a file (touch)"]
    rows: []
simulate:
  - caption: "r-- (read only): bob may read the list of names, so ls prints f. Without x he can't use a name to reach anything, so cat, rm and touch all say Permission denied."
    tables: {"what bob can do in the folder": {set: [["r-- (704)", "f", "Permission denied", "Permission denied", "Permission denied"]]}}
    mark: {"what bob can do in the folder": {"r-- (704)": {"list names (ls)": ok, "read f (cat)": bad}}}
  - caption: "--x (search only): ls can't open the folder, but a name he already knows still leads to the file. f's own bits allow reading, so cat prints hi."
    tables: {"what bob can do in the folder": {set: [["--x (701)", "Permission denied", "hi", "Permission denied", "Permission denied"]]}}
    mark: {"what bob can do in the folder": {"--x (701)": {"list names (ls)": bad, "read f (cat)": ok}}}
  - caption: "-wx (write and search): he may change the list. rm removes the name f, though root owns the file; touch makes a new file. He still can't list the names."
    tables: {"what bob can do in the folder": {set: [["-wx (703)", "Permission denied", "hi", "removed", "made"]]}}
    mark: {"what bob can do in the folder": {"-wx (703)": {"delete f (rm)": warn, "make a file (touch)": ok}}}
  - caption: "rwx: everything. r lists the names, x reaches through them, and w with x changes the list. None of them is about f's contents; f's own bits guard those."
    tables: {"what bob can do in the folder": {set: [["rwx (707)", "f", "hi", "removed", "made"]]}}
    mark: {"what bob can do in the folder": {"rwx (707)": ok}}
```

**Predict.** `/srv/alpha` is `drwxr-xr-x root root`. Bob is in `alpha`. Can he make a file in it now?

**Task 2.** Give `/srv/alpha` to the group `alpha`, with every right for its members and none for others. Then try it as Bob and Dave, and let Carol, also in `alpha`, remove Bob's file:

```bash on:srv1
su - bob -c 'touch /srv/alpha/launch.txt'
chgrp alpha /srv/alpha
chmod 770 /srv/alpha
ls -ld /srv/alpha
su - bob -c 'touch /srv/alpha/launch.txt; ls -l /srv/alpha'
su - dave -c 'ls /srv/alpha'
su - carol -c 'rm -f /srv/alpha/launch.txt; ls -l /srv/alpha'
```

- `touch` creates an empty file; the first try is before the change.
- `chgrp alpha` makes `alpha` the folder's group.
- `chmod 770` gives the owner and the group `rwx` (7) and others nothing (0).
- `ls -ld` lists the folder itself (`-d`) instead of what is in it.
- `rm -f` deletes without asking.

### What happened

```text
touch: cannot touch '/srv/alpha/launch.txt': Permission denied
drwxrwx--- 2 root alpha 4096 Dec 15 16:40 /srv/alpha
-rw-rw-r-- 1 bob bob 0 Dec 15 16:40 launch.txt
ls: cannot open directory '/srv/alpha': Permission denied
total 0
```

Line by line:

1. **Bob, before.** The folder's group was `root`, so Bob matched the others class, `r-x`. He could list and enter it, but not add a name.
2. **The new mode.** `drwxrwx--- root alpha`: owner and group `rwx`, others nothing.
3. **Bob, after.** He now matched the group class, `rwx`, and could add `launch.txt`.
4. **Dave.** In neither, he gets `---` and can't even list the folder.
5. **Carol.** `total 0` is an empty listing: she deleted Bob's file. She had no right on the file itself, but deleting only changes the folder, where her group may write.

One more thing to notice: Bob's new file belongs to his own group `bob`, not `alpha`. Lab `users-permissions-umask-special` fixes that with the setgid bit.

```quiz
question: "A folder is drwx-wx-wx. What can others do in it?"
choices:
  - text: "Create and delete files, and open a file whose name they know, but not list the folder"
    correct: true
    why: "w and x let them change and use names; without r they can't read the list."
  - text: "Nothing, because they can't list it"
    why: "x is enough to reach a name you know, and w with x lets you add or remove names."
  - text: "Only read the files"
    why: "On a folder, r is listing names; the files' own bits decide reading them."
```

## Part 3 — Owners, groups and whole trees

### The idea

Handing the reports to Carol means a new owner and group for every file and folder in the tree. The modes must also suit both kinds of item: folders need `x` to be entered, and plain files should not get it.

### How chown, chgrp and X work

Three commands change who a file belongs to (chown(1), chgrp(1)):

| Command | Changes |
|---|---|
| `chown carol:finance FILE` | the owner and the group, in one step |
| `chown carol FILE` | the owner only |
| `chgrp finance FILE` | the group only |

Only root may give a file to another owner. An owner may change the file's group, but only to a group they belong to (chown(2)). `-R` (recursive) makes any of them walk the whole tree.

Modes are harder to set for a whole tree, because folders and files need different ones:

- `chmod -R 755` would make every file executable;
- `chmod -R 644` would take `x` off every folder, locking everyone out of them.

The capital **`X`** solves this. It sets execute only on folders, and on files that already have an `x` for someone (chmod(1)). So `chmod -R u=rwX,go=rX` gives folders 755 and plain files 644 in one pass.

```show
title: "chmod -R u=rwX,go=rX on the reports tree"
text: "Step through Task 3 on the reports tree: a new owner for everything, then folders and plain files each get the mode they need."
simplifies: "Each chip shows the mode as a number and the owner:group. The quarter files' 600 is from the lab's setup script; the rest is from Part 1's ls -l and Task 3's find."
scene:
  type: tree
  from: "users-permissions-modes Part 1 ls -l and Task 3 find on srv1; q1/q2's 600 from configs/srv1.sh"
  nodes:
    - {id: reports, label: /srv/reports/}
    - {id: y2025, parent: reports, label: 2025/}
    - {id: q2, parent: y2025, label: q2.txt}
    - {id: q1, parent: y2025, label: q1.txt}
    - {id: summary, parent: reports, label: summary.txt}
    - {id: forecast, parent: reports, label: forecast.ods}
start:
  mark: {reports: {text: "755 · alice:alice", tone: muted}, y2025: {text: "755 · alice:alice", tone: muted}, q2: {text: "600 · alice:alice", tone: muted}, q1: {text: "600 · alice:alice", tone: muted}, summary: {text: "644 · alice:alice", tone: muted}, forecast: {text: "664 · alice:alice", tone: muted}}
simulate:
  - caption: "Before: everything is alice's. Folders are 755, the quarter files are private (600), summary.txt is 644 after Task 1, and the forecast is 664."
  - caption: "chown -R carol:finance walks the whole tree and gives each item a new owner and group in one step."
    mark: {reports: {text: "755 · carol:finance", tone: info}, y2025: {text: "755 · carol:finance", tone: info}, q2: {text: "600 · carol:finance", tone: info}, q1: {text: "600 · carol:finance", tone: info}, summary: {text: "644 · carol:finance", tone: info}, forecast: {text: "664 · carol:finance", tone: info}}
  - caption: "chmod -R u=rwX,go=rX meets the two folders. On a folder, capital X means x, so both stay rwxr-xr-x (755) and can still be entered."
    mark: {reports: {text: "755 · carol:finance", tone: ok}, y2025: {text: "755 · carol:finance", tone: ok}}
  - caption: "The plain files have no x for anyone, so X adds nothing: each becomes rw-r--r-- (644). The quarter files are now readable by everyone, and the forecast lost its group write."
    mark: {q2: {text: "644 · carol:finance", tone: warn}, q1: {text: "644 · carol:finance", tone: warn}, summary: {text: "644 · carol:finance", tone: ok}, forecast: {text: "644 · carol:finance", tone: warn}}
  - caption: "Outcome: folders 755, files 644, in one command, and no plain file became a program. If the quarter files must stay private, a narrower chmod 640 comes after."
```

**Predict.** Alice owns the reports and is in `finance`. Could she run `chown -R carol /srv/reports` herself, without root?

**Task 3.** Give everything under `/srv/reports` to Carol and the group `finance`, with folders `755` and files `644`. The last command lists every item with its mode, owner and group:

```bash on:srv1
chown -R carol:finance /srv/reports
chmod -R u=rwX,go=rX /srv/reports
find /srv/reports -printf '%M %u:%g %p\n'
```

`find` visits every item under the folder. `-printf` chooses what it prints for each: `%M` the mode as letters, `%u:%g` the owner and group, `%p` the path, and `\n` a new line.

### What happened

```text
drwxr-xr-x carol:finance /srv/reports
drwxr-xr-x carol:finance /srv/reports/2025
-rw-r--r-- carol:finance /srv/reports/2025/q2.txt
-rw-r--r-- carol:finance /srv/reports/2025/q1.txt
-rw-r--r-- carol:finance /srv/reports/summary.txt
-rw-r--r-- carol:finance /srv/reports/forecast.ods
```

Every item now belongs to `carol:finance`: one `chown -R` changed both owner and group, which only root may do. That answers the Predict: Alice could not have done it.

The two folders got `rwxr-xr-x` and the four files `rw-r--r--`. `X` gave folders their `x` and left the files without. It also means the quarter files, private `600` before, are now readable by everyone. If that is wrong for them, a narrower `chmod 640 /srv/reports/2025/*` comes after.

`find`'s `%M` doesn't show the `+` that marks `forecast.ods`'s access control list. Lab `users-permissions-acls` shows what this `chmod` did to it.

```quiz
question: "Why use chmod -R u=rwX,go=rX instead of chmod -R 644 on a tree?"
choices:
  - text: "644 removes x from the folders, so nobody could enter them; X keeps x on folders only"
    correct: true
    why: "Folders need x to be entered, files usually shouldn't have it; X tells them apart."
  - text: "644 doesn't work with -R"
    why: "It works; it just gives folders the wrong mode."
  - text: "X is faster"
    why: "Both visit every item; X only chooses better."
```

## Summary

- A mode is nine bits: read, write and execute for the owner, for the group and for others.
- The kernel picks one class, the first that matches, and uses only its bits. You saw a file refuse its own owner while a group member could read it.
- Each set of three bits is also one digit (read 4, write 2, execute 1), so 644 lets the owner read and write and everyone else only read.
- On a folder, read lists the names, execute lets you reach what they point to, and write lets you add and remove them.
- Deleting a file needs write and execute on its folder, not a right on the file. Carol deleted Bob's file that way.
- You closed a file that anyone could change, and opened a project folder to its team only.
- Only root may give a file to another owner. An owner may change its group to one they belong to.
- Capital X sets execute on folders and leaves plain files alone, so one command suits a whole tree.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Mode | The nine permission bits of a file or folder | Three classes, three permissions |
| Class | Owner, group or others: the one set of bits that applies to you | Three classes, three permissions |
| Octal mode | The mode written as three digits, such as 644 | Numbers for the same bits |
| Symbolic mode | The letter form, which can change some bits and leave the rest | Numbers for the same bits |
| Search permission | Execute on a folder: using a name to reach what it points to | Part 2 |
| Recursive (-R) | Applying a change to a folder and everything under it | Part 3 |
| Capital X | Execute only on folders and on files that already have it | Part 3 |

## Verify

```console
labctl check users-permissions-modes
```

## Security lens

- A last digit of 6 or 7 (`o+w`) lets every account change the file: one compromised account changes it for everyone. Notice it: `find /srv /etc -xdev -type f -perm -o+w`.
- Write on a folder is the right to delete and replace anything in it. A world-writable folder in a program's path lets anyone swap a file the program trusts.
- Folders under `/home` are `drwx------` on Debian (lab `users-accounts-passwd-shadow`), so users can't read each other's files by default. Notice a wider one: `ls -ld /home/*`.
- `chown -R` and `chmod -R` on the wrong path (`/`, `/etc`) can break a whole server. Run `find PATH -maxdepth 1` first and read what it will touch.

## Further consideration

1. Why might a mail spool or a print queue folder give a group write and others nothing, rather than letting each user own their own folder?
2. Bob owns a file with mode `000`. Is there anything he can still do with it, and why?

## Reference

- [path_resolution(7)](https://man7.org/linux/man-pages/man7/path_resolution.7.html): the owner, group, others order and the meaning of r, w and x on directories (Concepts, Parts 1 and 2)
- D. M. Ritchie and K. Thompson, ["The UNIX Time-Sharing System"](https://cseweb.ucsd.edu/~ricko/CSE80/Unix_TimeSharing_System_cacm.html), The Bell System Technical Journal, July-August 1978 (revised from Communications of the ACM, July 1974): the ten protection bits (section 3.5, Introduction)
- [chmod(1)](https://man7.org/linux/man-pages/man1/chmod.1.html): symbolic and octal modes, `-R` and `X` (Concepts, Part 3)
- [inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html): the mode bits `S_IRUSR` to `S_IXOTH` and their octal values (Concepts)
- [capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html): `CAP_DAC_OVERRIDE` and root's execute rule (Concepts)
- [chown(1)](https://man7.org/linux/man-pages/man1/chown.1.html), [chgrp(1)](https://man7.org/linux/man-pages/man1/chgrp.1.html) and [chown(2)](https://man7.org/linux/man-pages/man2/chown.2.html): who may change a file's owner and group (Part 3)
- [unlink(2)](https://man7.org/linux/man-pages/man2/unlink.2.html): removing a name needs write and search on the directory, not on the file (Part 2)
- [stat(1)](https://man7.org/linux/man-pages/man1/stat.1.html) and [find(1)](https://man7.org/linux/man-pages/man1/find.1.html): the `%a`, `%A` and `-printf` formats (Parts 1 and 3)
