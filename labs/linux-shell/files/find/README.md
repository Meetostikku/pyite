# Finding files with find

## Introduction

**What it is, and the problem.** `ls` shows one folder at a time, but the questions a server raises are about whole trees: how many settings files the web sites have, which file is eating the disk, which uploads are old enough to delete, and which files any user may change. `find` walks every folder under a starting point and tests each entry, by name, type, size, age or permissions, and it can act on every match. It answers all of those questions, and fixes the last two.

**Where it came from.** The module's primer, `shell-primer`, tells how Unix began at Bell Laboratories. find came out of a group that cared about administration. A find program appeared in Version 5 Unix as part of the
Programmer's Workbench project, and was written by Dick Haight ([find(1), HISTORY](https://man7.org/linux/man-pages/man1/find.1.html)).
McIlroy's history of the research manuals explains the flavor: the Programmer's Workbench group was
adapting Unix to support large software efforts, and its concern with administrative tools led to
"somewhat differently flavored utilities" such as find and cpio ([McIlroy, A Research UNIX Reader](https://www.cs.dartmouth.edu/~doug/reader.pdf)).

GNU find was originally written by Eric Decker, with
enhancements by David MacKenzie, Jay Plett and Tim Wood ([find(1), HISTORY](https://man7.org/linux/man-pages/man1/find.1.html)).

**Where this lab fits.** This is lab 4, the last of the series `shell-files`. It uses the tree and the fields of `ls -l` from `shell-files-tree`, the quoting of `shell-files-expansion`, and the symbolic links and inodes of `shell-files-links`. The next series, `shell-text`, starts with `shell-text-streams`, where `xargs` turns a list like find's output into arguments.

## Before you start

- `shell-files-tree`: the tree, the fields of `ls -l`, the modification time.
- `shell-files-expansion`: why patterns must be quoted, and `set -x`.
- `shell-files-links`: symbolic links, and the inode that holds a file's facts.
- shell-first-steps-files-and-pipes: pipes, counting lines with wc -l, and redirecting output into a file.
- shell-first-steps-users-processes: the permission letters, and what "others" means.

This is lab 4, the last of a series of four.

Open a terminal on `srv1` from the topology; you are `root`. Everything in this lab happens on `srv1`.

## Scenario

`srv1` now has its files in the right places, with sensible names and working links. The last jobs of
the week are about files you can't see from one folder:

1. How many settings files do the web sites have?
2. Which file is eating the disk?
3. Which uploads are old enough to delete?
4. Which web files may any user change?

`find` answers all four, and can fix the last two.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13, systemd) | the office server you administer | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (Debian 13, systemd) | a workstation on the same local area network (LAN) | `eth1` `192.168.1.20/24` |

> **What's real here.** `srv1` is a lab container that shares the PYITE virtual machine's Linux
> kernel. `find` and the files are real. The lab's start-up script made the files under
> `/srv/sites`, `/srv/uploads` and `/srv/www` just before you opened the terminal, and staged two
> things a real server would gather over time. The "big" files are **sparse**: they have a length but
> no data written, so they take up no real disk space (Part 2 explains). And the uploads' dates were
> set back on purpose, the old scans to 45 days ago and the new ones to 5, so you have old files to
> find without waiting a month.

## Concepts for this lab

### How find works

`ls` shows one folder at a time. `find` walks a whole tree: every folder and every entry under the
starting point you give it.

The find on srv1 is GNU find, part of GNU findutils.

For each entry, `find` checks an **expression** you write. The expression is a chain of two kinds of
step:

- **Tests** ask a question about the entry: is the name like this? is it a regular file? is it bigger
  than that?
- **Actions** do something with it: print it, delete it, run a command on it.

An entry moves on to the next step only while every test so far was true. If you write no action,
`find` prints every entry that passes all the tests.

```text
find  /srv/sites   -type f   -name '*.conf'   -print
      where to     test      test             action
      start
```

Tests written one after another are joined by "and". (`-o` means "or" and `!` means "not"; this lab
doesn't need them.) The GNU findutils manual describes `find`'s expression as a small language, and
like any language, order matters: each step is only tried on entries that passed the steps before it.

Order also costs or saves time. The find(1) page's own example puts
-name before -type for this reason, "to avoid having to call stat(2) on every file"
([find(1), EXAMPLES](https://man7.org/linux/man-pages/man1/find.1.html)).

The default print action is a later fix. The Portable Operating System Interface (POSIX) standard's
rationale says that printing when no action is given "was added to correct a historical pitfall that
plagues novice users", and that it stays compatible with the historical System V find
([POSIX find, RATIONALE](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html)).

### Units and signs

Tests that take a number also take a sign:

| You write | Means |
|---|---|
| `+n` | more than n |
| `-n` | less than n |
| `n` | exactly n |

Sizes take a unit letter: `c` for bytes, `k` for kibibytes (1024 bytes), `M` for mebibytes (1024
kibibytes, written MiB), `G` for gibibytes. So `-size +10M` means "longer than 10 MiB". The size is
the file's length, the number `ls -l` shows, not the disk space it uses.

Ages count whole **days of 24 hours** back from now. `-mtime +30` means "modified more than 30 whole
days ago".

Both rules round, and the rounding is where surprises live. POSIX defines a file's age in days as the
time difference in seconds, divided by 86400 with the remainder dropped. Sizes round up instead:
POSIX counts 512-byte blocks, rounded up, and GNU find rounds up to the next whole unit ([POSIX find](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html)).

So, as the find(1) page warns, "-size -1M" only matches empty files, because any file of one byte or
more rounds up to at least 1 MiB; and "-atime +1" needs a file last read at least two days ago
([find(1)](https://man7.org/linux/man-pages/man1/find.1.html)). When the exact edge matters, give sizes
in bytes with the c unit.

<details class="deeper"><summary>Going deeper: the default unit is not a kilobyte</summary>

A size with no unit letter counts 512-byte blocks, not bytes: POSIX defines -size n as the size in
bytes, divided by 512 and rounded up ([POSIX find](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html)).
GNU find's b unit is also always 512-byte blocks, which differs from the 1 KiB blocks its -ls action
prints ([find(1)](https://man7.org/linux/man-pages/man1/find.1.html)). The POSIX rationale adds that
-size means the size of the file, not the number of blocks it may occupy on disk, the point Part 2's
sparse file makes.

</details>

### find against locate

`locate` is a second way to find a file by name. Instead of walking the disk, it searches a database
of every path, which a program called `updatedb` builds. That makes `locate` instant, but it is only
as current as its database. `find` is slower and always right.

On Debian, locate comes from a package called plocate, which changes how the database is indexed. Its home page says it builds an inverted index
over trigrams, combinations of three bytes, so it can narrow the candidates quickly instead of
scanning every entry. Like older locate programs, it shows each user only the files find would list for
them ([plocate](https://plocate.sesse.net/)). The trade-off stays the same: speed now, for answers as
old as the last database build.

<details class="deeper"><summary>Going deeper: when Debian rebuilds the locate database, and where locate came from</summary>

On Debian, `locate` comes in the `plocate` package. It rebuilds the database daily from a systemd
timer, `plocate-updatedb.timer`. Its job in `/etc/cron.daily` steps aside when systemd is running.

**locate.** find and locate share a family tree. The findutils locate page says locate started life as the BSD (Berkeley
Software Distribution) "fast find" program by James A. Woods, described in his paper "Finding Files
Fast" in Usenix ;login: in February/March 1983. When find began assuming a default print action, that
changed how a bare pattern given to find was read, so the BSD developers moved fast find into a
separate command, locate ([locate(1), HISTORY](https://man7.org/linux/man-pages/man1/locate.1.html)).

</details>

## Part 1 — By name and type

### The idea

Three web sites live under `/srv/sites`, each with settings files in several folders. You want to
know how many there are. `ls` sees one folder at a time; `find` sees the whole tree.

A recursive listing piped to grep could find the names too, but it would match text anywhere in a
line, path included. find's name test asks a narrower question, the name alone, and combines with
tests that no listing can express, like the file's type. That precision is what you buy; the price is
learning a small language.

### See it

`-name` is a test: it passes entries whose name matches the pattern. `'*.conf'` means "any name
ending in `.conf`".

```bash on:srv1
find /srv/sites -name '*.conf'
```

```text
/srv/sites/blog/site.conf
/srv/sites/blog/conf.d/cache.conf
/srv/sites/shop/site.conf
/srv/sites/shop/archive.conf
/srv/sites/shop/conf.d/gzip.conf
/srv/sites/wiki/site.conf
/srv/sites/wiki/conf.d/limits.conf
```

Each line is the full path of one entry that passed. The order is the order the directories happen
to list their entries; it is not sorted.

Two details matter:

- `-name` matches the name only, never the path. It uses the same `*`, `?` and `[...]` as the
  shell's globs (`shell-files-expansion`).
- The quotes around `'*.conf'` are essential. They stop the shell from expanding the pattern itself
  before `find` starts.

Unquoted, the line works only while your current folder has no `.conf` file in it. Stand in
`/etc/tally`, which has one, and it silently finds nothing. `set -x` makes bash show each command
after it has expanded it, and `set +x` turns that off again:

```bash on:srv1
cd /etc/tally
set -x
find /srv/sites -name *.conf
set +x
```

```text
+ find /srv/sites -name tally.conf
+ set +x
```

The `+` line shows what `find` really received. The shell had replaced `*.conf` with `tally.conf`, a
file in `/etc/tally`, so `find` looked for that one name under `/srv/sites`, and there is none.

The standard spells out the rule this breaks: in find's operands, pattern characters, the semicolon
and parentheses are special to the shell and must be quoted ([POSIX find, APPLICATION USAGE](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html)).
The failure is quiet in the worst way. With no match in the current folder, the shell passes the
pattern through and find works; with one match, it gets one wrong name; with two or more, find receives
several names where it expected one pattern. The same line gives three results depending on where you stand.

Because the name test sees only the last part of the path, a pattern with a slash in it can never
match; find(1) points you to its -path test for that ([find(1)](https://man7.org/linux/man-pages/man1/find.1.html)).

```show
title: "find tests every entry in turn"
text: "Step through find /srv/sites -type f -name '*.conf' on the shop site. Each row is one entry find walks past."
simplifies: "Only the shop site's entries that end in .conf, and the folder find walks into; blog and wiki are walked the same way."
scene: {type: table, from: "shell-files-find, find /srv/sites -name '*.conf' and Task 1 on srv1"}
tables:
  "each entry":
    columns: [entry, "a file? (-type f)", "name ends .conf? (-name)", printed]
    rows:
      - [site.conf, "", "", ""]
      - [archive.conf, "", "", ""]
      - [conf.d, "", "", ""]
      - [conf.d/gzip.conf, "", "", ""]
simulate:
  - caption: "find reads the shop folder and takes its entries one at a time, testing each one left to right."
  - caption: "site.conf is a regular file, and its name matches: it is printed."
    tables: {"each entry": {set: [[site.conf, "yes", "yes", "yes"]]}}
    mark: {"each entry": {site.conf: ok}}
  - caption: "archive.conf matches the name, but it is a directory, so the file test, -type f, is false and the name test is never tried (—)."
    tables: {"each entry": {set: [[archive.conf, "no", "—", "no"]]}}
    mark: {"each entry": {site.conf: null, archive.conf: muted}}
  - caption: "conf.d fails -type f too, but find still walks into it: tests decide what is printed, not where find goes."
    tables: {"each entry": {set: [[conf.d, "no", "—", "no"]]}}
    mark: {"each entry": {archive.conf: null, conf.d: muted}}
  - caption: "Inside conf.d, gzip.conf passes both tests and is printed. Without -type f, archive.conf would have been printed too: seven lines instead of six for the whole tree."
    tables: {"each entry": {set: [[conf.d/gzip.conf, "yes", "yes", "yes"]]}}
    mark: {"each entry": {conf.d: null, conf.d/gzip.conf: ok}}
```

In the card's table, "yes" and "no" are each test's answer for that entry, and "—" means the test was
never tried, because an earlier one had already said no.

**Predict.** `find /srv/sites -name '*.conf'` printed seven lines. Are they all settings files?

**Task 1.** Count the regular files (not folders) whose names end in `.conf` under `/srv/sites`, and write the number into `/root/answers/conf-count`:

```bash on:srv1
find /srv/sites -type f -name '*.conf'
find /srv/sites -type f -name '*.conf' | wc -l > /root/answers/conf-count
cat /root/answers/conf-count
```

What the pieces do:

| Piece | Does |
|---|---|
| `-type f` | a test: passes only regular files (`f`), not folders |
| `\|` | a pipe: hands `find`'s list to the next command instead of the screen |
| `wc -l` | counts the lines it is given |
| `> /root/answers/conf-count` | writes the count into that file |
| `cat` | prints the file, so you can check it |

### What happened

One of the seven, `/srv/sites/shop/archive.conf`, is a directory with a misleading name. `-type f`
dropped it and left six. `old.conf.bak` never matched at all, because the whole name must fit the
pattern, and that name doesn't end in `.conf`.

`-type` takes the same letters `ls -l` shows in its first column, with `f` for a regular file, and
`d`, `l`, `c`, `b`, `s`, `p` for the others (`d` a directory, `l` a symbolic link).

`wc -l` counts lines, so the count is right only because no name here contains a newline. Part 3
shows how to be safe when one might.

```quiz
question: "You run find /etc -name '*.conf' from /root. What does the quoting protect against?"
choices:
  - text: "The shell expanding *.conf in /root before find starts"
    correct: true
    why: "Quoted, find receives the pattern itself and matches it against every name it walks past."
  - text: "Nothing; find always expands its own patterns"
    why: "find does match patterns, but only if it receives them; unquoted, the shell may get there first."
  - text: "Spaces in the file names find prints"
    why: "Quoting the pattern doesn't change what find prints."
```

## Part 2 — By size and age

### The idea

The disk is filling, and the uploads folder has scans nobody needs after a month. "Which file is
big?" and "which files are old?" are questions about the inode, not the name. `find` reads the inode
of every entry it walks past, so it can answer both.

### See it

`-ls` is an action: it prints a long listing of each entry that passed, much like `ls -l`.

```bash on:srv1
find /srv -size +10M -ls
```

```text
  3460165      0 -rw-r--r--   1 root     root     12582912 Dec 15 16:12 /srv/sites/blog/cache/pages.bin
```

Read the line field by field:

| Field | Value | Means |
|---|---|---|
| inode number | `3460165` | the file's inode (`shell-files-links`) |
| disk space used | `0` | in kibibytes |
| type and permissions | `-rw-r--r--` | a regular file |
| link count | `1` | one name |
| owner, group | `root root` | |
| size | `12582912` | the length in bytes |
| time | `Dec 15 16:12` | last modified |
| path | `/srv/sites/blog/cache/pages.bin` | where it is |

The size is 12,582,912 bytes, which is 12 MiB (12 × 1024 × 1024). Yet the disk space used is 0. The
lab made it a **sparse** file: its length is set, but no data was ever written into it, so it takes up
no space. `-size` tests the length, as `ls -l` shows it. `du` measures the space used. On a real
server the two usually agree.

A sparse file is possible because a program may move its write position past the end of a file. The
gap it leaves, called a hole, reads back as zero bytes until data is actually written there
([lseek(2)](https://man7.org/linux/man-pages/man2/lseek.2.html)). find(1) says -size simply uses the
length from the stat call, rounded up, so it is "consistent with the result you get for ls -l"
([find(1)](https://man7.org/linux/man-pages/man1/find.1.html)). The consequence for disk-full hunts:
find -size tells you which files are long, and du tells you which actually fill the disk. Ask both
before you delete.

Ages work the same way, on the modification time. `-mtime +30` is a test that passes files changed
more than 30 whole days ago:

```bash on:srv1
ls -l /srv/uploads
find /srv/uploads -mtime +30
```

```text
-rw-r--r-- 1 root root 9 Dec 10 16:12 scan-new-1.pdf
-rw-r--r-- 1 root root 9 Dec 10 16:12 scan-new-2.pdf
-rw-r--r-- 1 root root 9 Dec 10 16:12 scan-new-3.pdf
-rw-r--r-- 1 root root 9 Oct 31 16:12 scan-old-1.pdf
-rw-r--r-- 1 root root 9 Oct 31 16:12 scan-old-2.pdf
-rw-r--r-- 1 root root 9 Oct 31 16:12 scan-old-3.pdf
-rw-r--r-- 1 root root 9 Oct 31 16:12 scan-old-4.pdf
/srv/uploads/scan-old-3.pdf
/srv/uploads/scan-old-2.pdf
/srv/uploads/scan-old-4.pdf
/srv/uploads/scan-old-1.pdf
```

`ls -l` listed all seven uploads with their dates. `find` printed only the four old ones. The lab
dated the old scans 45 days back and the new ones 5. Your dates differ, but the gap is the same.

```show
title: "How -mtime counts days"
text: "Step through find working out each upload's age, in whole days of 24 hours back from now."
simplifies: "The seven uploads fall on two dates, so each date is one cell. The lab's clock read Dec 15 16:12; the 30-day line is from a python3 run."
scene:
  type: lanes
  from: "shell-files-find, ls -l and find -mtime +30 on srv1 (Part 2, See it)"
  lanes: [{old: "4 old scans"}, {new: "3 new scans"}]
  slots: [{d45: "Oct 31 · 45 days ago"}, {d30: "Nov 15 · 30 days ago"}, {d5: "Dec 10 · 5 days ago"}, {now: "Dec 15 · now"}]
start: {pins: {now: now}}
simulate:
  - caption: "find starts from now and reads each file's last-change time (mtime) from its record (inode). It counts whole days back and drops any part of a day left over."
    mark: {old.d45: {text: "scan-old-1 … 4", tone: info}, new.d5: {text: "scan-new-1 … 3", tone: info}}
  - caption: "-mtime +30 means more than 30 whole days. The line falls 30 days back, on Nov 15 at 16:12."
    pins: {now: d30}
    mark: {old.d30: {text: "the +30 line", tone: warn}, new.d30: {text: "the +30 line", tone: warn}}
  - caption: "The old scans are 45 whole days old, past the line: find prints all four."
    pins: {now: d45}
    mark: {old.d45: {text: "45 > 30: printed", tone: bad}}
  - caption: "The new scans are 5 days old and stay. A file 30.9 days old counts as 30 whole days, so +30 would leave it too."
    pins: {now: d5}
    mark: {new.d5: {text: "5: kept", tone: ok}}
```

**Predict.** If you ran `find /srv/uploads -mtime 30` (no sign), which files would it list?

**Task 2.** Find the one file over 10 MiB anywhere under `/srv`, and write its path into `/root/answers/big-file`:

```bash on:srv1
find /srv -type f -size +10M > /root/answers/big-file
cat /root/answers/big-file
```

Before deleting anything, look first. `-delete` is an action that removes every entry that reaches
it, at once, with no question and no undo. So the safe habit is to run the search without `-delete`,
read the list, and only then add `-delete` to the same line.

GNU find has the -delete action and the POSIX find page doesn't, so a portable script can't rely on it ([find(1), COMPATIBILITY](https://man7.org/linux/man-pages/man1/find.1.html)).
It also changes the walk. Using it automatically turns on -depth, which processes each directory's contents
before the directory itself, so that a directory is reached only after what is inside it
([find(1)](https://man7.org/linux/man-pages/man1/find.1.html)). One side effect, the page warns, is
that -prune becomes ineffective, so -delete can't usefully be combined with it.

**Task 3.** Delete the uploads older than 30 days, keeping the newer ones. Run the search without `-delete` first and read what it prints:

```bash on:srv1
find /srv/uploads -type f -mtime +30
find /srv/uploads -type f -mtime +30 -delete
ls /srv/uploads
```

### What happened

Without a sign, `-mtime 30` matches files exactly 30 whole days old, and there are none here. With
`+30`, only the four 45-day-old scans passed. The same expression with `-delete` added removed exactly
those four, and `ls` showed the three new scans left.

That is the habit to keep: `-delete` acts on precisely what the expression prints without it, so
print first, then delete. Order matters here too. `find /srv/uploads -delete -mtime +30` would delete
everything, because the action comes before the test: every entry reaches `-delete` before its age is
even checked.

GNU `find` also has `-mmin`, the same test in minutes, and `-newer FILE` for "changed after that
file". The second is the quickest way to ask what changed since a known moment.

The age test measures the modification time, and that is both its strength and its weak spot. It
needs no log and no database: the date is in every inode. But the date is only what the inode says,
and anything that sets a file's times, like a copy that keeps the original's, moves a file across the
line without touching its content. The first question under Further consideration builds on that.

```quiz
question: "ls -l says a file is 12582912 bytes, but du says 0. Which does find -size +10M go by?"
choices:
  - text: "The length ls -l shows, so the file matches"
    correct: true
    why: "-size tests the file's size in bytes, rounded up to the unit; a sparse file's length counts even with no blocks."
  - text: "The space du shows, so it doesn't match"
    why: "That is the disk usage; find's -size uses the length."
  - text: "Neither: find can't tell the size of a sparse file"
    why: "It can: -ls even shows both numbers."
```

## Part 3 — By permissions, and acting on every match

### The idea

Web files that any user on `srv1` can change are an open door. One edited script, and the site serves
someone else's code. You want every such file under `/srv/www`, then the write permission for other
users taken away from all of them at once.

### How it works

Recall the permissions in `ls -l`, such as `-rw-rw-rw-`. After the type letter come three sets of
three: what the owner (`u`) may do, what the group (`g`) may do, and what all **others** (`o`) may do.
`r` is read and `w` is write. The lab users-permissions-modes explains modes in full.

| You write | Means |
|---|---|
| `-perm -o+w` | a test: passes entries that have **at least** the "others may write" bit set |
| `-exec CMD {} \;` | an action: runs `CMD` once per entry, with `{}` replaced by the entry's path |
| `-exec CMD {} +` | an action: collects many paths and runs `CMD` as few times as it can, with all of them |
| `chmod o-w FILE` | takes write permission away from others on `FILE`, and changes nothing else |

Compare the two `-exec` forms. Putting `echo` in front of `chmod` only prints the command each would
run, so nothing changes yet:

```bash on:srv1
find /srv/www -perm -o+w
find /srv/www -perm -o+w -exec echo chmod o-w {} \;
find /srv/www -perm -o+w -exec echo chmod o-w {} +
```

```text
/srv/www/img/logo.png
/srv/www/style.css
chmod o-w /srv/www/img/logo.png
chmod o-w /srv/www/style.css
chmod o-w /srv/www/img/logo.png /srv/www/style.css
```

The first command found two files. The second, with `\;`, would run `chmod` twice, once per file. The
third, with `+`, would run it once with both paths.

The `\;` needs its backslash. Without it, the shell would take the `;` as the end of the command line,
and `find` would never see it.

The plus form exists to group file names containing special characters, newlines especially, without
the problems that occur when such names are piped to xargs, a command that turns a list into arguments
([POSIX find, RATIONALE](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html)).
Each batch is kept small enough that running the command does not exceed the system's ARG_MAX limit
on arguments.

The minus in -perm -o+w checks "for having at least all of the matching bits set" ([POSIX find, RATIONALE](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html)).
GNU find also offers -perm with a slash, which passes when any of the bits is set
([find(1)](https://man7.org/linux/man-pages/man1/find.1.html)).

<details class="deeper"><summary>Going deeper: names with spaces or newlines</summary>

When a list of names goes to another command through a pipe, a space or a newline inside a name can
split it in two. `find -print0 | xargs -0 CMD` avoids that: it separates the names with a zero byte,
the one character a file name can't contain, so every name survives. `xargs` turns a list into
command arguments; lab `shell-text-streams` covers it.

The idea for -print0 and xargs -0 came from Dan Bernstein, according to find(1). The same page's
examples add a caution: even with zero bytes, there is still a race between the moment find prints a
name and the moment xargs's command works on that file ([find(1)](https://man7.org/linux/man-pages/man1/find.1.html)).
GNU find has supported -print0 since version 2.0, in 1990, and POSIX added it in its 2024 edition.

</details>

```show
title: "One chmod per file, or one for all"
text: "Step through -exec with \\; and with + on the two files found."
simplifies: "Two matches only; with thousands, + still starts a new chmod whenever the command line would be too long."
stage:
  nodes:
    find: {at: [40, 130], icon: "🔎", label: "find"}
    c1: {at: [330, 40], icon: "⚙", label: "chmod"}
    c2: {at: [330, 220], icon: "⚙", label: "chmod"}
  links:
    - find-c1
    - find-c2
tables:
  "processes started":
    columns: [form, chmod runs, arguments]
    rows: []
simulate:
  - caption: "With -exec … {} \\; find starts chmod for logo.png and waits for it to finish."
    send: [{from: find, to: c1, label: "logo.png", color: "#e8590c"}]
    tables: {"processes started": {set: [["{} \\;", "1", "logo.png"]]}}
  - caption: "Then a second chmod for style.css: one process per file found."
    send: [{from: find, to: c2, label: "style.css", color: "#e8590c"}]
    tables: {"processes started": {set: [["{} \\;", "2", "one file each"]]}}
  - caption: "With -exec … {} + find gathers the paths and starts chmod once with both. On a big tree that is far fewer processes."
    send: [{from: find, to: c1, label: "logo.png style.css", color: "#2b8a3e"}]
    tables: {"processes started": {set: [["{} +", "1", "both files"]]}}
```

**Predict.** After the fix, what should `find /srv/www -perm -o+w` print?

**Task 4.** Take away other users' write permission from every file under `/srv/www` that has it, with one `find`, then check nothing is left:

```bash on:srv1
find /srv/www -perm -o+w -exec chmod o-w {} +
find /srv/www -perm -o+w
ls -l /srv/www /srv/www/img
```

The first line is the fix, now without `echo`. The second repeats the search, as a check. The third
shows the permissions of every web file.

### What happened

`find` handed both paths to one `chmod`. It removed the `w` from the "others" set, so `-rw-rw-rw-`
became `-rw-rw-r--`, and the second `find` printed nothing.

A relative change (`o-w`) took away only what was wrong, and left the group's write bit alone. A fixed
mode such as `644` would have reset every bit at once, whatever it was before.

One more search worth knowing: `find /srv/app -xtype l` lists symbolic links whose target is missing.
Here it finds `previous` from `shell-files-links`.

```quiz
question: "What is the difference between -exec rm {} \\; and -exec rm {} + on 10,000 files?"
choices:
  - text: "The first starts rm 10,000 times; the second starts it a few times with many names each"
    correct: true
    why: "+ packs as many paths per run as the command line allows, like xargs."
  - text: "The second deletes only the first file"
    why: "It deletes them all, in far fewer rm processes."
  - text: "None: both run rm once"
    why: "\\; runs the command once per file."
```

```quiz
question: "You created a file a minute ago, and locate can't find it, but find can. Why?"
choices:
  - text: "locate searches a database that updatedb builds, and it hasn't run since"
    correct: true
    why: "Debian rebuilds the plocate database daily; run updatedb to refresh it now."
  - text: "locate only searches /usr"
    why: "It searches every path updatedb recorded."
  - text: "The file is hidden"
    why: "locate lists hidden files too; the database is simply older than the file."
```

<details class="deeper"><summary>Going deeper: where -exec's plus form, -delete and the minus in -perm came from</summary>

**The plus form and -delete.** The plus form of -exec has a history of its own. The POSIX rationale says it was a feature of System V Release
4's find, adopted through interpretation number 210 of the Institute of Electrical and Electronics
Engineers (IEEE) standard 1003.2, and that it was an incompatible change to IEEE Std 1003.2-1992 ([POSIX find, RATIONALE](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html)). GNU find gained the form in version 4.2.12, in 2005, a year after it added -delete in version 4.2.3 ([find(1), COMPATIBILITY](https://man7.org/linux/man-pages/man1/find.1.html)).

**The minus in -perm.** The POSIX rationale says that the minus agrees with historical practice on both BSD and System V ([POSIX find, RATIONALE](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html)).

</details>

## Summary

- find walks a whole tree and checks an expression against every entry. Tests decide which entries pass, and actions do something with them.
- Order matters: each step is tried only on entries that passed the steps before it.
- Quote a name pattern, or the shell may replace it with a name from your current folder before find starts.
- A name test alone also matches directories. You added a type test to count only the real settings files.
- The size test uses a file's length, not the disk space it takes, and the age test counts whole days since the last change.
- The delete action has no question and no undo. You ran the search first, read the list, and only then added it to the same line.
- You found the web files that any user could change and fixed them with one command. The plus form of -exec runs the command as few times as it can.
- locate searches a stored database, so it is fast but only as current as its last rebuild. find is slower and looks at the disk itself.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Expression | The chain of steps find checks for each entry | How find works |
| Test | A step that asks a question about an entry | How find works |
| Action | A step that does something with an entry, such as printing or deleting it | How find works |
| Mebibyte (MiB) | 1024 kibibytes, the size that find's unit M stands for | Units and signs |
| locate | A command that searches a database of paths instead of the disk | find against locate |
| updatedb | The program that builds the database locate searches | find against locate |
| Sparse file | A file with a length but no data written, so it takes up no disk space | Part 2 |
| -mtime | The test for age in whole days of 24 hours since the last change | Part 2 |
| -delete | The action that removes every entry that reaches it, at once | Part 2 |
| -perm -o+w | The test for files that others may write | Part 3 |
| -exec | The action that runs a command, once per entry or with many entries at a time | Part 3 |
| Others | All users who are neither the owner nor in the group | Part 3 |

## Verify

```console
labctl check shell-files-find
```

## Security lens

- An attacker who gets a foothold looks first for two kinds of file, with exactly these searches:
  files anyone may write (`find / -perm -o+w -type f`), and programs that run as their owner whatever
  user starts them, called setuid (`find / -perm -4000`).
- Notice it: run the same searches yourself, regularly, and compare with last time.
  `find / -newer /root/answers/conf-count` lists everything changed since a moment you know.
- Stop it: fix with a relative `chmod o-w`, never a blanket `chmod -R 777` "to make it work". Watch
  for names that start with `-` reaching `-exec`; `{}` with `find`'s full paths avoids that.
- Prefer -execdir in trees other users can write to. find(1) warns of unavoidable security problems
  surrounding -exec and recommends -execdir instead. -execdir runs the command from the file's own
  directory, which the page says avoids race conditions during resolution of the paths to the
  matched files ([find(1)](https://man7.org/linux/man-pages/man1/find.1.html)).
- `find … -delete` run as root removes exactly what the expression matches: print first, and never
  put `-delete` before the tests.

## Further consideration

1. A nightly cleanup runs `find /srv/uploads -mtime +30 -delete`. What happens if the server's clock was wrong for a day, or a file was copied in with its old date kept?
2. `locate` is fast and `find` is right. Where would a stale `locate` database mislead you during an investigation?
3. `find /` walks every file system attached to the tree. On a busy server, which parts of the tree would you leave out of a search, and why?

## Reference

- [GNU Findutils manual](https://www.gnu.org/software/findutils/manual/html_mono/find.html): find's expressions, `-name`, `-type`, `-size` units and rounding, `-mtime` in whole 24-hour days, `-perm -MODE`, `-delete`, `-exec … ;` and `-exec … +`, `-print0`, `-ls`, `-xtype` (Parts 1–3)
- [find(1)](https://man7.org/linux/man-pages/man1/find.1.html): operators, the order of evaluation, `-ls` in `ls -dils` format with 1 KiB blocks, and the warning about `-delete` placement (Parts 1 and 2); also the HISTORY (Dick Haight, Version 5, Programmer's Workbench; Eric Decker and others for GNU find; Dan Bernstein's -print0 idea), the COMPATIBILITY table (-print0 2.0 in 1990, -delete 4.2.3 in 2004, -exec ... + 4.2.12 in 2005), -name before -type to avoid stat, -size rounding and -size -1M, -atime +1, -delete implying -depth, -perm with a slash, -execdir and the race with xargs (Concepts, Parts 1 to 3, Security lens, Introduction, Part 3 Going deeper)
- [xargs(1)](https://man7.org/linux/man-pages/man1/xargs.1.html): `-0` (Part 3)
- [POSIX find](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html), POSIX.1-2024: the default print fixing a novice pitfall, -mtime as integer division by 86400, -size in 512-byte blocks rounded up and meaning the file's size, quoting in APPLICATION USAGE, -exec ... + from System V Release 4 via interpretation 210 and kept under ARG_MAX, -perm's minus as historical practice (Concepts, Parts 1 to 3, Part 3 Going deeper)
- M. Douglas McIlroy, [A Research UNIX Reader: Annotated Excerpts from the Programmer's Manual, 1971-1986](https://www.cs.dartmouth.edu/~doug/reader.pdf), Bell Labs: find as one of the Programmer's Workbench's administrative tools (Introduction)
- [locate(1)](https://man7.org/linux/man-pages/man1/locate.1.html), GNU findutils: HISTORY, James A. Woods's BSD fast find and "Finding Files Fast" (;login:, 1983), and why it moved out of find (Concepts fold)
- [plocate home page](https://plocate.sesse.net/): the trigram index and per-user results (Concepts)
- [plocate(1)](https://plocate.sesse.net/plocate.1.html) and [updatedb(8)](https://plocate.sesse.net/updatedb.8.html): the database and how it is built (Concepts, quiz)
- [GNU Bash manual, §3.5.8 Filename Expansion](https://www.gnu.org/software/bash/manual/bash.html#Filename-Expansion): why an unquoted `*.conf` is expanded by the shell (Part 1)
- [lseek(2)](https://man7.org/linux/man-pages/man2/lseek.2.html) and [truncate(1)](https://man7.org/linux/man-pages/man1/truncate.1.html): files with holes, sparse files (Part 2); lseek(2) also for a hole reading back as null bytes
- [chmod(1)](https://man7.org/linux/man-pages/man1/chmod.1.html): symbolic modes such as `o-w` (Part 3)
