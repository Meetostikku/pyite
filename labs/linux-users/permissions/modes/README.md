# Read, write and execute on files and directories

## Before you start

- `users-accounts-groups`: primary and supplementary groups.
- `shell-files-tree`: reading a line of `ls -l`.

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

### The kernel picks one class

When a process asks for access, the kernel first decides which *one* class the process is in. Then it uses *only* that class's bits (path_resolution(7), "Permission"):

1. If the process's user identifier (UID), its user number, is the file's owner, use the owner bits.
2. Otherwise, if the file's group is the process's primary group or one of its supplementary groups, use the group bits.
3. Otherwise, use the others bits.

The first match wins, even when a later class would allow more. Think of a form with three rows: the kernel finds the one row that describes you and reads only that row.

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
text: "Step through bob using a folder whose others bits change from r-- to --x to -wx."
simplifies: "Only the others class is shown; bob is neither owner nor in the group."
stage:
  nodes:
    bob: {at: [60, 130], icon: "🧑", label: "bob"}
    dir: {at: [300, 130], icon: "📁", label: "folder (others: ?)"}
    file: {at: [520, 130], icon: "📄", label: "f"}
  links:
    - bob-dir
    - dir-file
tables:
  "what bob can do":
    columns: [others bits, ls folder, cat folder/f, rm folder/f]
    rows: []
simulate:
  - caption: "r-- : bob may read the list of names, so ls shows f. Without x he can't use the name, so cat fails."
    send: [{from: bob, to: dir, label: "ls", color: "#1c7ed6"}]
    tables: {"what bob can do": {set: [["r--", "yes", "no", "no"]]}}
  - caption: "--x : he can't list the names, but if he knows one he may follow it to the file. The file's own bits then decide whether cat works."
    send: [{from: bob, to: dir, label: "f", color: "#1c7ed6"}, {from: dir, to: file, label: "open", color: "#2b8a3e", at: 0.5}]
    tables: {"what bob can do": {set: [["--x", "no", "yes (if f allows)", "no"]]}}
  - caption: "-wx : now he may change the list: remove the name f, whoever owns the file and whatever its own bits say."
    send: [{from: bob, to: dir, label: "unlink f", color: "#e8590c"}]
    tables: {"what bob can do": {set: [["-wx", "no", "yes (if f allows)", "yes"]]}}
  - caption: "Outcome: r lists the names, x reaches through them, and w with x changes the list. None of them is about the file's contents; the file's own bits guard those."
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
text: "Step through chmod meeting a folder, then a plain file, and deciding where X means x."
simplifies: "Only two items of the tree are drawn; chmod treats every item the same way."
stage:
  nodes:
    chmod: {at: [60, 130], icon: "⌨", label: "chmod -R u=rwX,go=rX"}
    d: {at: [300, 50], icon: "📁", label: "2025/"}
    f: {at: [300, 210], icon: "📄", label: "2025/q1.txt (600)"}
  links:
    - chmod-d
    - chmod-f
tables:
  "results":
    columns: [item, X becomes, new mode]
    rows: []
simulate:
  - caption: "2025/ is a directory, so X means x for every class it is given to."
    send: [{from: chmod, to: d, label: "u=rwx go=rx", color: "#2b8a3e"}]
    tables: {"results": {set: [["2025/", "x", "755 rwxr-xr-x"]]}}
  - caption: "q1.txt is a plain file with no x for anyone, so X adds nothing. It was 600, private to its owner; now it gets r for the group and others."
    send: [{from: chmod, to: f, label: "u=rw go=r", color: "#2b8a3e"}]
    tables: {"results": {set: [["2025/q1.txt", "nothing", "644 rw-r--r--"]]}}
  - caption: "Outcome: folders got 755 and files 644 in one command. Folders can be entered, and no plain file became a program."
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
- [chmod(1)](https://man7.org/linux/man-pages/man1/chmod.1.html): symbolic and octal modes, `-R` and `X` (Concepts, Part 3)
- [inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html): the mode bits `S_IRUSR` to `S_IXOTH` and their octal values (Concepts)
- [capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html): `CAP_DAC_OVERRIDE` and root's execute rule (Concepts)
- [chown(1)](https://man7.org/linux/man-pages/man1/chown.1.html), [chgrp(1)](https://man7.org/linux/man-pages/man1/chgrp.1.html) and [chown(2)](https://man7.org/linux/man-pages/man2/chown.2.html): who may change a file's owner and group (Part 3)
- [unlink(2)](https://man7.org/linux/man-pages/man2/unlink.2.html): removing a name needs write and search on the directory, not on the file (Part 2)
- [stat(1)](https://man7.org/linux/man-pages/man1/stat.1.html) and [find(1)](https://man7.org/linux/man-pages/man1/find.1.html): the `%a`, `%A` and `-printf` formats (Parts 1 and 3)
