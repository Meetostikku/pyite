# Inodes, hard links and symbolic links

## Before you start

- `shell-files-tree`: the fields of `ls -l`, `stat`, and the link count column.
- `shell-files-expansion`: globs and quoting.

Open a terminal on `srv1` from the topology; you are `root`. Everything in this lab happens on `srv1`.

## Scenario

The office's files on `srv1` are in order and named sensibly. Three odd things have come up since:

1. Someone noticed that editing `/srv/data/report.txt` also changes `summary.txt`.
2. The backup folder should keep the budget file, even if someone deletes the original.
3. The application's `current` link still points at the old release, the old version of the program.

All three are about the same question: what a file name really is.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

> **What's real here.** `srv1` is a lab container: a small, separate Linux machine that shares the
> PYITE virtual machine's Linux kernel instead of having its own. The files, inodes and links you
> work with are real, and the kernel treats them exactly as on any Linux server. Two things are
> staged for you. The lab's start-up script made every file under `/srv/data` and `/srv/app` just
> before you opened the terminal, so the dates are the lab's start time. And in Part 2, the folder
> `/dev/shm` stands in for "another disk": on a real server you would meet the same limit with a
> second disk or a Universal Serial Bus (USB) stick.

## Concepts for this lab

### A name is not the file

A **file system** is the way one disk (or one part of a disk) stores files. Linux joins several file
systems into the one tree that starts at `/`, as `shell-files-tree` showed.

Inside a file system, each file is kept in two separate places:

- The **inode** is the file itself. It holds the type, the permissions, the owner, the size, the
  times, and where the file's data sits on the disk. It is everything `stat` printed in
  `shell-files-tree`. It holds no name.
- A **directory** is just a list. Each entry in it pairs a name with an inode number.

So opening `/srv/data/report.txt` takes four steps: walk to `/srv/data`, find the entry
`report.txt`, take its inode number, and use that inode.

Think of a library. The book on the shelf is the inode, and the catalogue cards are the names.
Nothing stops two cards pointing at the same shelf position. The picture stops being true at the end:
in a file system the book is thrown away when its last card is.

| | inode | directory entry |
|---|---|---|
| holds | type, mode (the permissions), owner, size, times, where the data is, **link count** | a name and an inode number |
| shown by | `stat`, `ls -l` | `ls`, `ls -i` (the number) |
| how many | one per file | as many as you like, in any directories on the same file system |

### Two kinds of link

A **hard link** is a second directory entry for the same inode. Both names are equally the file;
there is no "original". The inode counts its names in its **link count**. Its data is freed only when
that count reaches 0 and no running program still has the file open.

A **symbolic link** (symlink) is a small file of its own whose content is a path, like a note saying
"look over there". When a program opens the link, the kernel reads that path and carries on from
there. A symlink can point at anything: a directory, a file on another file system, or even something
that doesn't exist. A link whose target doesn't exist is called **dangling**.

## Part 1 — Inode numbers

### The idea

When two names change together, they might be one file. The inode number settles it. Within one file
system, two names with the same inode number are the same file.

### See it

`ls -l` lists files in long form, one line each. Adding `-i` puts each entry's inode number in front:

```bash on:srv1
ls -li /srv/data
```

```text
total 16
3460134 -rw-r--r-- 1 root root 16 Dec 15 16:12 budget.ods
3460136 -rw-r--r-- 1 root root 18 Dec 15 16:12 notes.txt
3460135 -rw-r--r-- 2 root root 29 Dec 15 16:12 report.txt
3460135 -rw-r--r-- 2 root root 29 Dec 15 16:12 summary.txt
```

Read one line from left to right:

| Field | In the `report.txt` line | Means |
|---|---|---|
| inode number | `3460135` | which inode this name leads to (added by `-i`) |
| type and permissions | `-rw-r--r--` | `-` is a regular file; then who may read and write it |
| link count | `2` | how many names this inode has |
| owner, group | `root root` | who owns the file |
| size | `29` | its length in bytes |
| time | `Dec 15 16:12` | when its content last changed |
| name | `report.txt` | the directory entry |

The `total` line is the disk space the listed files use, in 1024-byte blocks (`shell-files-tree`).
Your inode numbers will differ; compare them with each other, not with these.

Directories have inodes and link counts too. `-d` tells `ls` to show a directory itself, not what is
inside it. `stat -c` prints only the fields you ask for: `%n` is the name and `%h` the link count.

```bash on:srv1
ls -di /srv /srv/data /srv/data/..
stat -c '%n has %h links' /srv/data
```

```text
3442209 /srv
3460129 /srv/data
3442209 /srv/data/..
/srv/data has 2 links
```

`..` inside `/srv/data` has the same inode number as `/srv`. That is because `..` is a directory
entry pointing at the parent. A new directory starts with two names: its entry in the parent, and
its own `.` entry inside itself. That is the 2.

<details class="deeper"><summary>Going deeper: a disk can run out of inodes</summary>

Inodes are a finite resource, set when a file system is made. `df -i` shows how many are used. A disk
can be "full" of tiny files with space to spare.

</details>

```show
title: "Two names, one inode"
text: "Step through how /srv/data's entries lead to inodes."
simplifies: "Data blocks are drawn as one box per inode; the inode numbers are this lab's, yours differ."
stage:
  nodes:
    dir: {at: [40, 130], icon: "📁", label: "/srv/data"}
    i134: {at: [280, 30], icon: "📄", label: "inode …134"}
    i135: {at: [280, 130], icon: "📄", label: "inode …135"}
    i136: {at: [280, 230], icon: "📄", label: "inode …136"}
  links:
    - {dir-i134: budget.ods}
    - {dir-i135: 2 names}
    - {dir-i136: notes.txt}
tables:
  "/srv/data (a directory is a list)":
    columns: [name, inode]
    rows:
      - [budget.ods, "3460134"]
      - [notes.txt, "3460136"]
      - [report.txt, "3460135"]
      - [summary.txt, "3460135"]
simulate:
  - caption: "Opening /srv/data/report.txt: the directory lists report.txt with inode 3460135."
    send: [{from: dir, to: i135, label: "report.txt", color: "#1c7ed6"}]
  - caption: "Opening summary.txt finds the same number, so it reaches the same inode, the same data. That is why editing one changes the other."
    send: [{from: dir, to: i135, label: "summary.txt", color: "#e8590c"}]
    ports: {i135:dir: {text: "links: 2", tone: info}}
  - caption: "budget.ods and notes.txt each have their own inode with one name: link count 1."
    send: [{from: dir, to: i134, label: "budget.ods", color: "#1c7ed6"}, {from: dir, to: i136, label: "notes.txt", color: "#1c7ed6"}]
```

**Predict.** Two files have the same size and the same time. Does that make them the same file? What does?

**Task 1.** Find the two names in `/srv/data` that are one file, and write both names into `/root/answers/same-file`, one per line:

```bash on:srv1
ls -li /srv/data
printf 'NAME1\nNAME2\n' > /root/answers/same-file
```

Before you run the second line, replace `NAME1` and `NAME2` with the two names you found. What each
piece of that line does:

| Piece | Does |
|---|---|
| `printf '…'` | prints the text between the quotes |
| `\n` | inside `printf`'s text, starts a new line, so each name gets a line of its own |
| `> /root/answers/same-file` | sends the printed text into that file instead of the screen, replacing what was there |

### What happened

`report.txt` and `summary.txt` share inode number 3460135 (yours will be another number). Both show
link count 2. So they are one file with two names, and editing either name edits the same data.

`ls -l` alone gave a hint: the 2 in the link count column. But only the inode number says *which*
names belong together.

<details class="deeper"><summary>Going deeper: the same inode number on two file systems</summary>

Inode numbers are unique only within one file system. `stat` also prints `Device:`, which says which
file system a file is on. The pair (device, inode) identifies a file on the whole system. In bash,
`[ a -ef b ]` tests exactly that pair: it is true when `a` and `b` are the same file.

</details>

```quiz
question: "ls -l shows a file with 3 in the links column. What do you know?"
choices:
  - text: "Three directory entries point at its inode"
    correct: true
    why: "The link count counts hard links: names, in any directories on the same file system."
  - text: "Three symbolic links point at it"
    why: "Symbolic links are separate files; they don't change the target's link count."
  - text: "It has three copies on disk"
    why: "There is one inode and one copy of the data, with three names."
```

## Part 2 — Hard links

### The idea

The backup folder should keep the budget even if someone deletes `/srv/data/budget.ods`. A copy
would do it, but it uses the space twice and goes stale when the budget changes. A hard link gives
the same file a second name instead. That name is always current, uses no extra space, and survives
the other name being removed.

### How it works

`ln TARGET NAME` makes a hard link: `TARGET` is the existing file, `NAME` the new name. It adds a
directory entry and raises the inode's link count by one. `rm` does the opposite: it removes an
entry and lowers the count. The system call `rm` uses is even called `unlink`.

Two limits come from this design:

- A hard link must be on the **same file system** as the inode. A directory entry holds only an inode
  number, and that number means nothing on another file system.
- You can't hard-link a **directory**. That would let the tree loop back on itself.

`srv1` shows both. The first line tries to hard-link a directory. The second tries to make the new
name in `/dev/shm`, which is a separate file system kept in memory:

```bash on:srv1
ln /srv/data /tmp/x
ln /srv/data/notes.txt /dev/shm/x
```

```text
ln: /srv/data: hard link not allowed for directory
ln: failed to create hard link '/dev/shm/x' => '/srv/data/notes.txt': Invalid cross-device link
```

Both lines fail, and nothing is created. The first message is plain. In the second,
"cross-device" is the kernel's name (`EXDEV`) for "not the same file system".

```show
title: "rm removes a name, not the file"
text: "Step through a second name keeping the budget alive."
simplifies: "One inode and its data are drawn as one box; the kernel also waits for any process that has the file open."
stage:
  nodes:
    data: {at: [40, 60], icon: "📁", label: "/srv/data"}
    backup: {at: [40, 220], icon: "📁", label: "/srv/backup"}
    inode: {at: [320, 140], icon: "📄", label: "budget's inode"}
  links:
    - {data-inode: budget.ods}
    - {backup-inode: budget.ods}
start:
  links: {backup:inode: down}
tables:
  "the inode":
    columns: [field, value]
    rows:
      - [link count, "1"]
      - [data, "Q4 budget: 5100"]
simulate:
  - caption: "Today the budget has one name, in /srv/data. Link count 1."
  - caption: "ln /srv/data/budget.ods /srv/backup/budget.ods adds a second entry for the same inode. No data is copied."
    links: {backup:inode: up}
    send: [{from: backup, to: inode, label: "new entry", color: "#2b8a3e"}]
    tables: {"the inode": {set: [[link count, "2"]]}}
  - caption: "Someone runs rm /srv/data/budget.ods. That entry goes and the count drops to 1."
    links: {data:inode: down}
    tables: {"the inode": {set: [[link count, "1"]]}}
  - caption: "The data is still there under /srv/backup/budget.ods. Only when the count reaches 0 (and nobody has it open) is it freed."
    send: [{from: backup, to: inode, label: "cat budget.ods", color: "#e8590c"}]
    ports: {inode:backup: {text: "still here", tone: ok}}
```

**Predict.** After the link, what will `ls -li` show for the two budget names? And what does `ls -l /srv/data` then say in the links column for `budget.ods`?

**Task 2.** Make `/srv/backup/budget.ods` a hard link to `/srv/data/budget.ods`, then compare them:

```bash on:srv1
ln /srv/data/budget.ods /srv/backup/budget.ods
ls -li /srv/data/budget.ods /srv/backup/budget.ods
```

The first line is `ln TARGET NAME` with no options, so it makes a hard link. The second lists both
names with their inode numbers, side by side.

### What happened

Both names show the same inode number and link count 2, and no data was copied. Don't delete the
budget to test it. On a test file of your own, `rm` on one name would leave the other readable, with
the count back to 1.

Some backup tools use this trick to keep many daily snapshots cheaply: each unchanged file is a hard
link to yesterday's copy (`rsync --link-dest`, for example). It is also why a hard link is not a
backup against *change*: edit the file under either name, and both names see the edit.

```quiz
question: "Why can't /srv/backup/budget.ods be a hard link to a file on a USB stick?"
choices:
  - text: "A directory entry holds only an inode number, which means nothing on another file system"
    correct: true
    why: "That is the EXDEV, Invalid cross-device link, error; a symbolic link can cross."
  - text: "Only root may make hard links"
    why: "Any user may hard-link a file they can reach (with some protections, in fs.protected_hardlinks)."
  - text: "USB sticks have no inodes"
    why: "The reason is the separate file system, whatever its type."
```

## Part 3 — Symbolic links

### The idea

The office's application lives in one folder per version, called a **release**: `release-1.2`,
`release-1.3`. The link `/srv/app/current` points at the one in use, so the office can always run
`/srv/app/current/…` without caring which release that is. Upgrading is just pointing the link at the
new release folder. That needs a link to a directory, and only a symbolic link can be one.

### How it works

A symlink stores a path. `ls -l` shows that path after `->`, and the link's size is the length of
the path in characters.

A **relative** path in a symlink (one not starting with `/`) is followed from the folder the link is
in, not from the folder you are standing in. So `current -> release-1.2` means `/srv/app/release-1.2`,
wherever you type the command.

The link's own permissions, always `lrwxrwxrwx`, are not used on Linux. What counts is the target's
permissions.

`readlink` prints the path a link stores. (`readlink -f` would follow every link to the end and print
the final, full path.)

```bash on:srv1
ls -l /srv/app
readlink /srv/app/previous
cat /srv/app/previous/VERSION
```

```text
lrwxrwxrwx 1 root root   11 Dec 15 16:12 current -> release-1.2
lrwxrwxrwx 1 root root   11 Dec 15 16:12 previous -> release-1.1
drwxr-xr-x 2 root root 4096 Dec 15 16:12 release-1.2
drwxr-xr-x 2 root root 4096 Dec 15 16:12 release-1.3
release-1.1
cat: /srv/app/previous/VERSION: No such file or directory
```

How to read it:

- The first letter of each line is the type: `l` for a symbolic link, `d` for a directory.
- Both links have size 11, the number of characters in `release-1.2` and in `release-1.1`.
- `readlink` printed `release-1.1`, the path `previous` stores.
- `cat` failed, because `/srv/app` has no `release-1.1` folder.

So `previous` is dangling: `release-1.1` was removed, and nothing told the link.

### The trap

`ln -s TARGET NAME` makes a symbolic link. When `NAME` already exists, two options matter:

| Option | Means |
|---|---|
| `-s` | make a symbolic link, not a hard link |
| `-f` | force: if `NAME` exists, replace it |
| `-n` | if `NAME` is a link to a directory, treat it as a plain name, don't go into the directory |

Without `-n`, `ln` treats a `NAME` that is a link to a directory as that directory. It then makes the
new link **inside** the directory, and leaves `NAME` alone. So `ln -sfn` is the safe way to repoint a
link. Task 3 lets you fall into the trap once, so you recognise it.

```show
title: "Repointing current: with and without -n"
text: "Step through ln -sf, then ln -sfn, on the release link."
simplifies: "Only the three entries involved are drawn."
stage:
  nodes:
    app: {at: [40, 130], icon: "📁", label: "/srv/app"}
    current: {at: [220, 130], icon: "🔗", label: "current"}
    r12: {at: [420, 40], icon: "📁", label: "release-1.2"}
    r13: {at: [420, 230], icon: "📁", label: "release-1.3"}
  links:
    - app-current
    - {current-r12: "-> 1.2"}
    - {current-r13: "-> 1.3"}
start:
  links: {current:r13: down}
simulate:
  - caption: "current holds the text release-1.2. Opening /srv/app/current/VERSION follows it into the 1.2 folder."
    send: [{path: [app, current, r12], label: "current/VERSION", color: "#1c7ed6"}]
  - caption: "ln -sf release-1.3 /srv/app/current: ln sees that current leads to a directory, goes in, and makes release-1.2/release-1.3. current is unchanged."
    send: [{path: [app, current, r12], label: "new link inside", color: "#c92a2a"}]
    ports: {r12:current: {text: "stray link", tone: bad}}
  - caption: "ln -sfn release-1.3 /srv/app/current: -n treats current as the name to replace, so it now holds release-1.3."
    links: {current:r12: down, current:r13: up}
    ports: {r12:current: null, r13:current: {text: "current", tone: ok}}
    send: [{path: [app, current, r13], label: "current/VERSION", color: "#2b8a3e"}]
```

**Predict.** What will `ls -l /srv/app/release-1.2` show after `ln -sf release-1.3 /srv/app/current`?

**Task 3.** Point `/srv/app/current` at `release-1.3`. Try `ln -sf` first and look where the link went, remove the stray link, then do it with `-n`:

```bash on:srv1
cd /srv/app
ln -sf release-1.3 current
ls -l current release-1.2
rm release-1.2/release-1.3
ln -sfn release-1.3 current
ls -l
cat current/VERSION
```

Line by line:

1. `cd /srv/app` moves you into the folder, so the next lines can use short names.
2. `ln -sf` is the attempt without `-n`.
3. `ls -l` shows the link `current` itself, and what is inside `release-1.2`.
4. `rm` removes the stray link the attempt made. It removes only the link, not any release.
5. `ln -sfn` is the attempt with `-n`.
6. `ls -l` shows the folder again, so you can check where `current` points now.
7. `cat` reads the file through the link, to prove it leads to the new release.

### What happened

`ln -sf` followed `current` into `release-1.2`, and made a new link there:
`release-1.2/release-1.3 -> release-1.3`. That link is itself dangling. A relative target is read
from the link's own folder, and `release-1.2` has no `release-1.3` inside it. Meanwhile `current`
still said `release-1.2`.

With `-n`, `ln` replaced `current` itself, and `cat current/VERSION` printed `release 1.3`.
Deployment tools repoint links this way, so that an upgrade, or a rollback to the old release, is one
change of one name.

```quiz
question: "/srv/app/previous -> release-1.1, and release-1.1 was deleted. What does ls -l /srv/app show for previous?"
choices:
  - text: "The link, still pointing at release-1.1; only opening it fails"
    correct: true
    why: "A symlink is just a stored path; nothing updates it when the target goes."
  - text: "Nothing: the link was removed with its target"
    why: "Deleting a target never touches links to it."
  - text: "previous -> release-1.2, the nearest folder"
    why: "The kernel never guesses; the stored path stays exactly as written."
```

## Verify

```console
labctl check shell-files-links
```

## Security lens

- A symlink in a folder anyone can write to, such as `/tmp`, can trick a program running as root. If
  the program writes to a name there, the link can send its writing to a file of the attacker's
  choice. This is the classic "symlink race".
- Notice it: run `ls -l` in shared folders, and `find /tmp -type l` (lab 4) to list links you didn't make.
- Stop it: Linux refuses to follow some links in sticky world-writable folders like `/tmp`
  (`sysctl fs.protected_symlinks`, 1 on this host). It also limits hard links to files you could
  read or write (`fs.protected_hardlinks`). Programs should create temporary files with `mktemp`,
  never at a guessable name.
- A hard link keeps a file alive under another name. Removing a leaked file's name doesn't remove the
  file while a second name, or an open process, still has it.

## Further consideration

1. A backup tool makes a hard link for every unchanged file and a copy for every changed one. What happens to yesterday's snapshot if a program edits a file in place instead of writing a new file and renaming it?
2. When would you rather use a symbolic link than a hard link for the same file, and when the other way round?
3. You need to delete a large file to free disk space, but `ls -l` shows its link count is 3. What else do you need to find before the space comes back, and how would you look for it?

## Reference

- [inode(7)](https://man7.org/linux/man-pages/man7/inode.7.html): the inode, its fields and the link count (Concepts, Part 1)
- [link(2)](https://man7.org/linux/man-pages/man2/link.2.html): hard links, `EXDEV` across file systems, `EPERM` for directories (Part 2)
- [unlink(2)](https://man7.org/linux/man-pages/man2/unlink.2.html): the data is freed when the last link goes and no process has it open (Concepts, Part 2)
- [symlink(7)](https://man7.org/linux/man-pages/man7/symlink.7.html): symlink contents, relative targets, unused permissions, dangling links (Part 3)
- [GNU Coreutils manual, `ln` invocation](https://www.gnu.org/software/coreutils/manual/html_node/ln-invocation.html): `-s`, `-f` and `-n` (`--no-dereference`) for a link to a directory (Part 3)
- [GNU Coreutils manual, `readlink` invocation](https://www.gnu.org/software/coreutils/manual/html_node/readlink-invocation.html): `readlink` and `-f` (Part 3)
- [GNU Coreutils manual, `stat` invocation](https://www.gnu.org/software/coreutils/manual/html_node/stat-invocation.html): `-c` and the `%n` and `%h` format sequences (Part 1)
- [GNU Bash manual, §6.4 Bash Conditional Expressions](https://www.gnu.org/software/bash/manual/bash.html#Bash-Conditional-Expressions): `-ef`, same device and inode (Part 1)
- [Linux kernel documentation, /proc/sys/fs](https://docs.kernel.org/admin-guide/sysctl/fs.html): `protected_symlinks` and `protected_hardlinks` (Security lens)
- [rsync(1)](https://download.samba.org/pub/rsync/rsync.1): `--link-dest` hard-links unchanged files (Part 2)
