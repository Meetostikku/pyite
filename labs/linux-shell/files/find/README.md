# Finding files with find

## Before you start

- `shell-files-tree`: the tree, the fields of `ls -l`, the modification time.
- `shell-files-expansion`: why patterns must be quoted, and `set -x`.
- `shell-files-links`: symbolic links.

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

### find against locate

`locate` is a second way to find a file by name. Instead of walking the disk, it searches a database
of every path, which a program called `updatedb` builds. That makes `locate` instant, but it is only
as current as its database. `find` is slower and always right.

<details class="deeper"><summary>Going deeper: when Debian rebuilds the locate database</summary>

On Debian, `locate` comes in the `plocate` package. It rebuilds the database daily from a systemd
timer, `plocate-updatedb.timer`. Its job in `/etc/cron.daily` steps aside when systemd is running.

</details>

## Part 1 — By name and type

### The idea

Three web sites live under `/srv/sites`, each with settings files in several folders. You want to
know how many there are. `ls` sees one folder at a time; `find` sees the whole tree.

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
`r` is read and `w` is write. Module 26 explains modes in full.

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

<details class="deeper"><summary>Going deeper: names with spaces or newlines</summary>

When a list of names goes to another command through a pipe, a space or a newline inside a name can
split it in two. `find -print0 | xargs -0 CMD` avoids that: it separates the names with a zero byte,
the one character a file name can't contain, so every name survives. `xargs` turns a list into
command arguments; lab `shell-text-streams` covers it.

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
- `find … -delete` run as root removes exactly what the expression matches: print first, and never
  put `-delete` before the tests.

## Further consideration

1. A nightly cleanup runs `find /srv/uploads -mtime +30 -delete`. What happens if the server's clock was wrong for a day, or a file was copied in with its old date kept?
2. `locate` is fast and `find` is right. Where would a stale `locate` database mislead you during an investigation?
3. `find /` walks every file system attached to the tree. On a busy server, which parts of the tree would you leave out of a search, and why?

## Reference

- [GNU Findutils manual](https://www.gnu.org/software/findutils/manual/html_mono/find.html): find's expressions, `-name`, `-type`, `-size` units and rounding, `-mtime` in whole 24-hour days, `-perm -MODE`, `-delete`, `-exec … ;` and `-exec … +`, `-print0`, `-ls`, `-xtype` (Parts 1–3)
- [find(1)](https://man7.org/linux/man-pages/man1/find.1.html): operators, the order of evaluation, `-ls` in `ls -dils` format with 1 KiB blocks, and the warning about `-delete` placement (Parts 1 and 2)
- [xargs(1)](https://man7.org/linux/man-pages/man1/xargs.1.html): `-0` (Part 3)
- [plocate(1)](https://plocate.sesse.net/plocate.1.html) and [updatedb(8)](https://plocate.sesse.net/updatedb.8.html): the database and how it is built (Concepts, quiz)
- [GNU Bash manual, §3.5.8 Filename Expansion](https://www.gnu.org/software/bash/manual/bash.html#Filename-Expansion): why an unquoted `*.conf` is expanded by the shell (Part 1)
- [lseek(2)](https://man7.org/linux/man-pages/man2/lseek.2.html) and [truncate(1)](https://man7.org/linux/man-pages/man1/truncate.1.html): files with holes, sparse files (Part 2)
- [chmod(1)](https://man7.org/linux/man-pages/man1/chmod.1.html): symbolic modes such as `o-w` (Part 3)
