# Backups that restore: tar, rsync and disk images

## Introduction

**What it is, and the problem.** A backup is a copy of data kept apart from the original, so that it survives what happens to the original: a dead disk, a deleted folder, a fire, or an attacker. It is only worth what you can restore from it. Copying files is the easy part. The hard questions are what to copy, in which form, how many copies to keep and where, and how you know the restore works before the bad day comes. This reading answers them with the tools a Linux server already has: GNU tar, rsync and disk images.

**Where it came from.** The module's primer, `shell-primer`, tells how Unix began. The lesson also tells where the tools came from, mostly in "Going deeper" folds in the sections on them. tar, cpio, dd and rsync were each built for a problem of their day, tape drives, slow modem links, converting files between computer makers, and some of their oddest options make sense once you know which.

**Where this lesson fits.** This is the module's third reading, after the series `shell-environment` and before `shell-troubleshooting`. It builds on `tar` from `shell-environment-archives` and on the hard links of `shell-files-links`, which its rsync snapshots are made of.

## Before you start

Read these first:

- `shell-primer`: the file tree, root and the shell.
- `shell-environment-archives`: `tar` creating, listing, comparing and extracting an archive, and the four compressors. This lesson builds on it and doesn't repeat it.
- `shell-files-links`: inodes and hard links. Hard-link snapshots in this lesson are made of them.
- shell-reading-how-commands-run: redirection, pipes and exit status, which the backup commands and scripts here rely on.

This is a reading, not a lab. Real backups need real disks to fail, a second site and days of changes, and a disk image needs a whole block device. PYITE's lab containers share one kernel and one virtual disk, so the commands here are shown and explained, not run. Where a PYITE lab lets you run part of it, the section names that lab.

## The big picture

A backup is only worth what you can restore from it. Everything in this lesson serves one question: on the bad day, can you get the right files back, as they were, quickly?

That question splits into smaller ones. What can go wrong that a backup must survive? What do you copy, and what do you leave out? How do you copy it: one archive file, a mirror folder, or an image of the whole disk? How many copies do you keep, for how long, and where? And how do you know, before the bad day, that the restore works?

The Cybersecurity and Infrastructure Security Agency (CISA), the United States agency for cyber defense, puts the same questions in planning terms. It asks businesses to run scheduled recovery tests and to refine their Recovery Point Objectives (RPOs) and Recovery Time Objectives (RTOs) ([CISA, Back up business data](https://www.cisa.gov/audiences/small-and-medium-businesses/secure-your-business/back-up-business-data)).

In the lesson's own plain words (CISA doesn't define them there), the first is how much recent work you can afford to lose, which sets how often you copy; the second is how long you can afford to be down, which sets how fast the restore must be. Every choice below trades one against the other, or against cost.

```mermaid
flowchart TD
  D["data on the server"] --> W{"what to copy?"}
  W --> T["tar: an archive file"]
  W --> R["rsync: a mirror folder"]
  W --> I["dd: a disk image"]
  T --> K["keep copies:<br/>3-2-1, retention"]
  R --> K
  I --> K
  K --> X["test a restore"]
  X -->|works| OK["a backup you can trust"]
```

## Concepts for this lesson

These terms come in two groups: the first five say what a backup is and how its copies relate, the last three say how long and where you keep them and what form they take. Each section below leans on them.

- **Backup**: a copy of data kept apart from the original, so it survives what happens to the original.
- **Restore**: putting data back from a backup, to where it was or to another place.
- **Full backup**: a copy of every selected file, whether it changed or not.
- **Incremental backup**: a copy of only what changed since the last backup of any kind.
- **Differential backup**: a copy of what changed since the last full backup.
- **Retention**: how long you keep each backup before you delete it.
- **Off-site copy**: a backup kept somewhere else, so a fire, a flood or a theft at the server's site doesn't take it too.
- **Disk image**: a copy of every block of a disk or partition, used and unused, in one file.

## Why RAID and snapshots are not backups

**The plain idea.** A server can already protect its data in two ways: two disks that hold the same data, and snapshots that freeze a moment in time. Both are good. Neither is a backup, because both live on the same machine and copy your mistakes as faithfully as your work.

**RAID.** A Redundant Array of Independent Disks (RAID) spreads data over several disks so the server keeps running when one dies. In a mirror, RAID level 1, the md(4) manual says each device "contains exactly the same data", and changes are written to all devices in parallel. That is exactly the problem: when someone deletes a folder, the deletion is written to every disk at once. RAID protects against a dead disk. It doesn't protect against a deleted file, a bad update or ransomware, which encrypts the files on every mirror alike.

**What RAID was invented for.** The problem behind it was speed and cost, not mistakes: arrays of cheap disks were to replace one large, expensive disk ([Patterson, Gibson and Katz, 1987](https://www2.eecs.berkeley.edu/Pubs/TechRpts/1987/5853.html)). What RAID adds is speed and a way to survive a failed disk. The lesson's own reading is that nothing in that design looks at whether a change was a good idea.

**What a mirror can still check.** The md(4) page says a RAID 1 array keeps working with all but one of its devices failed, and it describes **scrubbing**: reading every block on every device so that bad blocks are caught early, and checking that the mirror copies are identical ([md(4)](https://man7.org/linux/man-pages/man4/md.4.html)). By that description, a scrub can find a disk going bad, but not a file deleted on purpose, because both copies agree that it is gone (the lesson's own reasoning).

**Snapshots.** A Logical Volume Manager (LVM) snapshot, which you make in `storage-lvm-snapshots`, freezes a volume so you can go back after a bad change. As that lab shows, the snapshot lives in the same volume group (the collection of physical devices that LVM takes space from), on the same disks, as the volume it copies. A failed disk, a deleted volume group or an attacker with root on the server takes both.

An analogy: RAID is writing every page twice in the same notebook, and a snapshot is a bookmark in it. Both help, but if the notebook burns, both are gone. The analogy stops at speed: unlike a second notebook, RAID and snapshots cost almost no time to use, which is why you still want them alongside real backups.

**The 3-2-1 rule.** CISA calls the 3-2-1 rule "a trusted guideline": keep 3 copies of important files, on 2 different types of storage, with 1 copy off-site. CISA's ransomware guide adds why one copy should also be offline: many ransomware variants "attempt to find and subsequently delete or encrypt accessible backups". A backup that the server can always reach and write is one the attacker can reach too.

**What the rule buys, and the details CISA adds.** In the lesson's own reading, three copies means one failure leaves two. Two kinds of storage means one flaw, such as a batch of bad disks, can't take every copy. One copy off-site means one building can't.

CISA's example of two media is "a hard drive and the cloud", and it asks that a business be able to "roll back data at least seven days if needed" ([CISA, Back up business data](https://www.cisa.gov/audiences/small-and-medium-businesses/secure-your-business/back-up-business-data)). Its ransomware guide also mentions immutable storage, which some cloud vendors offer so stored data can't be changed, and adds a caution: use it "with caution", since it doesn't meet some regulations' compliance criteria and "misconfiguration can impose significant cost" ([CISA, #StopRansomware Guide](https://www.cisa.gov/stopransomware/ransomware-guide)).

| Failure | RAID survives it? | Snapshot survives it? | Off-site, offline backup survives it? |
|---|---|---|---|
| One disk dies | yes | only if it is not on that disk | yes |
| A folder deleted by mistake | no: deleted on every disk | yes, until the snapshot is removed | yes |
| Ransomware with root | no | no: root can remove it | yes, if the server can't reach it |
| Fire at the site | no | no | yes |

```quiz
question: "A file server has two mirrored disks and a nightly LVM snapshot, all in one machine. A user deletes a shared folder on Tuesday and nobody notices until a week later, after the snapshot was replaced. What brings the folder back?"
choices:
  - text: "Only a backup kept apart from the server that goes back far enough"
    correct: true
    why: "The mirror deleted the folder on both disks at once, and the snapshot that still had it is gone. Only a separate copy, kept long enough, still has Tuesday's folder."
  - text: "The second disk of the mirror"
    why: "A mirror writes every change to both disks in parallel, deletions included. The second disk has no folder either."
  - text: "Tonight's snapshot"
    why: "A snapshot freezes the volume as it is when you make it. Tonight the folder is already gone."
```

<details class="deeper"><summary>Going deeper: where the name RAID came from</summary>

**RAID.** The name comes from a 1987 University of California, Berkeley technical report by David A. Patterson, Garth A. Gibson and Randy H. Katz, "A Case for Redundant Arrays of Inexpensive Disks (RAID)". Their problem was speed and cost, not mistakes: processors and memory were getting faster, while the "Single Large Expensive Disk" was not keeping up. Arrays of the cheap disks made for personal computers promised gains in "performance, reliability, power consumption, and scalability", and the paper laid out five levels ([Patterson, Gibson and Katz, 1987](https://www2.eecs.berkeley.edu/Pubs/TechRpts/1987/5853.html)). The Linux md(4) page now reads the I as "Independent".

</details>

## What to back up, and what to leave out

**The plain idea.** Back up what you couldn't rebuild: your configuration, your data and enough notes to put the software back. Leave out what the system rebuilds by itself every time it starts.

CISA's checklist starts the same way, with an inventory: find out what important information is on your network, and list it, even in a simple spreadsheet. Its examples run from customer, payroll and financial records to "configuration files and software settings" and "website and operational databases" ([CISA, Back up business data](https://www.cisa.gov/audiences/small-and-medium-businesses/secure-your-business/back-up-business-data)). The trade-off, in the lesson's own words, is the usual one: each folder you leave out makes the backup smaller and faster, and is gone for good if you were wrong about it.

The hier(7) manual describes the Linux file tree, and it tells you which parts are which:

| Path | hier(7) says | Back it up? |
|---|---|---|
| `/etc` | configuration files local to the machine | yes: hours of work live here |
| `/home`, `/srv` | users' home folders; data the system serves | yes: this is the data |
| `/var/lib` | variable state information for programs | yes, but databases need a dump (below) |
| `/proc`, `/sys` | mount points for the proc and sysfs file systems, information about processes and the kernel | no: the kernel makes them up as you read |
| `/dev` | device files | no: made at boot |
| `/run` | describes the system since it was booted | no: empty at the next boot |
| `/tmp` | temporary files that may be deleted with no notice | no |
| `/var/cache` | data cached for programs | no: programs fetch or rebuild it |

**A list of installed packages.** You don't need to back up `/usr`, the programs: the distribution's repositories have them. You need the list of which ones were installed, so a rebuilt server gets the same set. On Debian or Ubuntu, `dpkg --get-selections` writes the list of package selections to standard output, and `dpkg --set-selections` reads such a list back in. On Red Hat Enterprise Linux (RHEL) and its relatives, `rpm -qa` queries all installed packages. Save the output into `/etc` or next to the backup.

Saving the list instead of the programs keeps each backup small (the lesson's own reasoning). The cost is that a restore now depends on the distribution's repositories being reachable, and the packages it installs may be newer versions than the ones you had.

**Databases: dump, don't copy.** A database server keeps changing its files while it runs, and part of its data sits in memory. The PostgreSQL manual is blunt about copying its files with `tar`: the server "must be shut down in order to get a usable backup", in part because tar and similar tools "do not take an atomic snapshot" of the file system, that is, a copy of every file at one single instant.

A dump is the database's own export instead: `pg_dump` writes Structured Query Language (SQL) commands that recreate the database. The manual says a dump "represents a snapshot of the database at the time pg_dump began running", and it doesn't block other users. You back up the dump file.

**Why a dump, and what it costs.** The PostgreSQL manual lists "three fundamentally different approaches": the SQL dump, a file system level backup, and continuous archiving, each with "its own strengths and weaknesses" ([PostgreSQL, Backup and Restore](https://www.postgresql.org/docs/current/backup.html)). It names the dump's big advantage: its output "can generally be re-loaded into newer versions of PostgreSQL", and it is the only method that works when moving to a different machine architecture, while file-level backups are "extremely server-version-specific" ([PostgreSQL, SQL Dump](https://www.postgresql.org/docs/current/backup-dump.html)).

The manual also notes that a file system backup is usually larger than a dump, because a dump stores only the commands to rebuild indexes, not their contents, though a file backup may be faster to take ([PostgreSQL, File System Level Backup](https://www.postgresql.org/docs/current/backup-file.html)).

**Two traps in the dump itself.** pg_dumpall, which dumps every database on a server, runs pg_dump once per database, so each one is consistent but "the snapshots of different databases are not synchronized". And by default psql keeps going after an SQL error during a restore; the manual suggests setting its ON_ERROR_STOP variable, which makes psql stop and exit with status 3 ([PostgreSQL, SQL Dump](https://www.postgresql.org/docs/current/backup-dump.html)). Without it, a restore can finish with a database that is missing tables, and look successful.

```text
pg_dump officedb > /var/backups/officedb.sql
dpkg --get-selections > /var/backups/packages.txt
```

- `pg_dump officedb`: export the database named `officedb` as SQL commands, written to standard output.
- `> /var/backups/officedb.sql`: the shell sends that output into a file, which your file backup then picks up.
- `dpkg --get-selections`: print one line per package and its selection state; `>` saves it.

You'd run these on your own server, as the database owner and root. The restore runs the other way: the manual's form is `psql -X officedb < officedb.sql`, into a database you have created first.

<details class="deeper"><summary>Going deeper: copying a database's files safely</summary>

The PostgreSQL manual allows one more way: a "frozen snapshot" of the volume that holds the whole data directory, copied to the backup device while the server runs. When you start a server on that copy, it acts as if the old one crashed and replays its write-ahead log (WAL), so the WAL files must be in the snapshot too. If the data and the WAL are on different file systems, the snapshots must be simultaneous, and the manual warns the method may then not be feasible. A dump is the simple, safe default.

The manual's third approach, continuous archiving, uses that same write-ahead log (WAL) on purpose. You keep one base backup of the files plus every WAL file written since; to recover, you restore the base and replay the log. Because replay can stop anywhere, it supports point-in-time recovery: the manual's example is dropping a critical table at 5:15PM on Tuesday and restoring to 5:14PM. The costs it lists are that it is "more complex to administer", restores only a whole database cluster, and "requires a lot of archival storage" ([PostgreSQL, Continuous Archiving and Point-in-Time Recovery](https://www.postgresql.org/docs/current/continuous-archiving.html)).

</details>

```quiz
question: "A colleague's nightly job runs tar on all of / while the database is running, and calls it a complete backup. What two problems would you raise first?"
choices:
  - text: "The database files may be copied mid-change, and /proc, /sys, /dev and /run are copied for nothing"
    correct: true
    why: "tar copies files one by one while the database writes, so the copy can be unusable; and the kernel's virtual file systems and runtime folders are rebuilt at boot."
  - text: "tar can't read files owned by other users, and it changes their modification times"
    why: "Run as root, tar reads every file and records each one's owner and time; it doesn't change the originals."
  - text: "The backup is too small, because tar compresses /usr"
    why: "tar compresses only if you ask for it. The real gaps are the live database and the virtual folders."
```

## Full, incremental and differential

**The plain idea.** Copying everything every night is simple but slow and large. Most files don't change from one day to the next, so after one full copy you can copy only what changed. The question is "changed since when?", and the two answers give the two kinds of partial backup.

The Bacula backup system's manual defines them precisely. A **full** backup saves every file "whether or not they have changed".

An **incremental** saves the files that changed "since the last successful backup", full or incremental. A **differential** saves the files that changed "since the last successful Full backup". Each night's incremental is small, but a restore needs the full and every incremental after it, in order. A differential grows each day, but a restore needs only the full and the latest differential.

**When partial backups pay off.** They aren't free: every partial backup adds a dependency someone must track. The PostgreSQL manual, which describes incremental base backups of its own, puts the trade plainly. Incrementals "typically only make sense for relatively large databases where a significant portion of the data does not change", while for a small database it's "simpler to ignore the existence of incremental backups and simply take full backups".

It also warns that PostgreSQL "has no built-in mechanism to figure out which backups are still needed" to restore later incrementals, so you must track the chain yourself and not delete a backup a later one needs ([PostgreSQL, Continuous Archiving and Point-in-Time Recovery](https://www.postgresql.org/docs/current/continuous-archiving.html)). The same warning applies to any tool's incrementals.

```show
title: A week of backups, and Thursday's restore
text: Sunday is a full backup. Step through the week twice, with incrementals and with differentials, then see which backups a restore on Thursday needs.
simplifies: The general scheme, as Bacula's Level directive and the GNU tar manual describe it. No sizes are shown, because they depend on how much changes each day.
scene:
  type: lanes
  from: "Bacula manual, Level directive (Full, Incremental, Differential); GNU tar manual, Incremental Dumps"
  lanes: [{inc: incremental}, {diff: differential}]
  slots: [{sun: Sunday}, {mon: Monday}, {tue: Tuesday}, {wed: Wednesday}, {thu: Thursday}]
simulate:
  - caption: Sunday night both schemes start the same way, with a full backup of every selected file.
    pins: {now: sun}
    mark: {inc.sun: {text: "full: every file", tone: info}, diff.sun: {text: "full: every file", tone: info}}
  - caption: Monday night both copy what changed since Sunday. On the first day after a full, the two schemes copy the same files.
    pins: {now: mon}
    mark: {inc.mon: {text: changed since Sunday, tone: info}, diff.mon: {text: changed since Sunday, tone: info}}
  - caption: Tuesday they part ways. The incremental copies only what changed since Monday's backup. The differential again copies everything changed since Sunday's full, so it includes Monday's changes again.
    pins: {now: tue}
    mark: {inc.tue: {text: changed since Monday, tone: info}, diff.tue: {text: changed since Sunday, tone: warn}}
  - caption: Wednesday and Thursday go on the same way. Incrementals stay small; each differential is at least as big as the one before.
    pins: {now: thu}
    mark: {inc.wed: {text: changed since Tuesday, tone: info}, inc.thu: {text: changed since Wednesday, tone: info}, diff.wed: {text: changed since Sunday, tone: warn}, diff.thu: {text: changed since Sunday, tone: warn}}
  - caption: Friday morning the disk dies and you restore Thursday's state. From incrementals you need all five, in order; if Tuesday's is unreadable, Wednesday's and Thursday's can't give you a complete state. From differentials you need two, Sunday's and Thursday's.
    mark: {inc.sun: {text: needed 1st, tone: ok}, inc.mon: {text: needed 2nd, tone: ok}, inc.tue: {text: needed 3rd, tone: ok}, inc.wed: {text: needed 4th, tone: ok}, inc.thu: {text: needed 5th, tone: ok}, diff.sun: {text: needed 1st, tone: ok}, diff.mon: {text: not needed, tone: muted}, diff.tue: {text: not needed, tone: muted}, diff.wed: {text: not needed, tone: muted}, diff.thu: {text: needed 2nd, tone: ok}}
  - caption: "The trade: incrementals save space and time every night but make the restore longer and more fragile; differentials cost more each night and make the restore short."
```

**GNU tar's snapshot file.** GNU tar makes incremental backups with `--listed-incremental=FILE` (short `-g FILE`). The tar(1) manual calls FILE a snapshot file, "where tar stores additional information" used to decide which files changed since the previous dump. The GNU tar manual explains the rest.

If the snapshot file doesn't exist, tar creates it and the archive is a level 0, full, backup. If it exists, tar stores only what changed, and then updates the file, so the next run is incremental against this one.

The snapshot file is the whole memory of the chain. Lose it, and by the rule above the next run is a full backup again. By the same rule, if two jobs shared one by mistake, each job's archives leave out changes that the other job's run already recorded. That is also why the manual's recipe for differentials copies it first, as described below.

```text
tar --create --file=/backup/etc-sun.tar --listed-incremental=/backup/etc.snar /etc
tar --create --file=/backup/etc-mon.tar --listed-incremental=/backup/etc.snar /etc
```

- `--create`: make a new archive (the same as `-c` in `shell-environment-archives`).
- `--file=/backup/etc-sun.tar`: the archive to write.
- `--listed-incremental=/backup/etc.snar`: the snapshot file. On Sunday it doesn't exist yet, so tar makes a full backup and writes it; on Monday tar reads it, stores only the changes and updates it.
- `/etc`: what to back up.

To start a new cycle, delete the snapshot file or add `--level=0`, which tar(1) says truncates the snapshot file "thereby forcing a level 0 dump". Because tar updates the snapshot file, the GNU tar manual shows copying it first and giving tar the copy, which leaves the original as it was. Give each night a fresh copy of Sunday's snapshot file, and every run compares against the full backup: that is a differential.

**Restoring them.** The GNU tar manual says to extract with `--listed-incremental=/dev/null` (the archives carry everything needed), and to restore from all backups in turn, the full first. Extraction tries to reproduce each saved state exactly, so it deletes files that were absent from their directories when that archive was made.

```text
tar --extract --file=/backup/etc-sun.tar --listed-incremental=/dev/null -C /restore
tar --extract --file=/backup/etc-mon.tar --listed-incremental=/dev/null -C /restore
```

- `--extract`: unpack the archive.
- `--listed-incremental=/dev/null`: treat it as an incremental archive, without a snapshot file.
- `-C /restore`: change into `/restore` first, so the files land there and not over the live `/etc`.

```show
title: A full and an incremental tar, for real
text: Step through two tar runs sharing one snapshot file, in a throwaway PYITE lab container, with a change in between.
simplifies: "A folder of three tiny files in /tmp instead of a server's data; the archives stay in the same folder."
scene:
  type: terminal
  host: "root@container: /tmp"
  prompt: "#"
  from: "throwaway docker run --rm pyite/linux:latest, GNU tar 1.35"
simulate:
  - caption: "The full backup: data holds a.txt and b.txt. tar writes full.tar and records what it saw in snap.file."
    run:
      cmd: tar --create --file=full.tar --listed-incremental=snap.file data; tar -tf full.tar
      out: |
        data/
        data/a.txt
        data/b.txt
      hl: {"data/a.txt": info, "data/b.txt": info}
  - caption: "Next day, c.txt is new and b.txt grows a line. a.txt is untouched."
    run:
      cmd: echo c > data/c.txt; echo bb >> data/b.txt
      out: ""
  - caption: "The same command with the same snapshot file now saves only what changed: b.txt and c.txt, plus the folder entry. a.txt isn't in it, so a restore needs full.tar and then inc1.tar."
    run:
      cmd: tar --create --file=inc1.tar --listed-incremental=snap.file data; tar -tvf inc1.tar
      out: |
        drwxr-xr-x root/root        22 2026-12-23 20:31 data/
        -rw-r--r-- root/root         5 2026-12-23 20:31 data/b.txt
        -rw-r--r-- root/root         2 2026-12-23 20:31 data/c.txt
      hl: {"data/b.txt": ok, "data/c.txt": ok}
```

```quiz
question: "Your backups are a full on Sunday and incrementals Monday to Saturday. Thursday's incremental file is damaged. What can you restore exactly?"
choices:
  - text: "The state as of Wednesday night; later backups build on the missing Thursday"
    correct: true
    why: "Each incremental holds only the changes since the one before, so a gap breaks the chain. Sunday through Wednesday still restore cleanly, in order."
  - text: "Saturday's state, because Saturday's incremental includes Thursday's changes"
    why: "That's how a differential behaves. An incremental holds only what changed since the last backup, Friday's."
  - text: "Nothing at all, because the full backup now fails"
    why: "The full backup doesn't depend on later ones; only the chain after the gap is broken."
```

## tar for backups: owners, permissions and the rest

**The plain idea.** In `shell-environment-archives` you saw that root's tar puts back each file's owner and permissions. A server's files carry more than that, and a backup has to carry it all, or a restored service may not start.

**What tape left in the format.** The tar format "was originally designed to be used with tape drives that operate with fixed-size blocks": an archive is a series of 512-byte records, each file a header record followed by its data. Tape explains a backup-friendly habit too: a file with several hard links is written once, and later names just point back to it, "to preserve hardlinks and conserve tape" ([FreeBSD tar(5)](https://man.freebsd.org/cgi/man.cgi?query=tar&sektion=5&format=html)).

**What else a file carries.** An Access Control List (ACL) gives extra users or groups their own permissions on a file, beyond owner, group and others. **Extended attributes** (xattrs) are name and value pairs stored with a file; Security-Enhanced Linux (SELinux) keeps its labels in them, as `hardening-reading-selinux` explains. tar(1) lists switches for each: `--acls` enables ACL support, `--xattrs` extended attributes, and `--selinux` SELinux contexts. Without them, those details are not saved.

**Why those details need switches.** A tar header record holds basic metadata, such as the name, owner and permissions, in fixed fields. The tar(5) page explains how the gap was closed: the 2001 edition of the Portable Operating System Interface (POSIX) standard defined a "pax interchange format" whose extra entries hold text-formatted metadata for the file that follows, and the ACL and extended-attribute keys live in those entries ([FreeBSD tar(5)](https://man.freebsd.org/cgi/man.cgi?query=tar&sektion=5&format=html)).

The page warns that older tools that don't fully support these entries extract the metadata into regular files instead. GNU tar's switches in tar(1) are you saying "yes, save and restore that part too".

**Names or numbers.** A file's owner is really a number, the user ID (UID). tar stores both the number and the name. On a rebuilt server, `alice` may have a different number, and a rescue system has a different user list altogether. `--numeric-owner` tells tar to "always use numbers for user/group names", so the server's own numbers come back exactly, whatever names the restoring system knows.

<details class="deeper"><summary>Going deeper: tar, cpio and the pax compromise</summary>

Unix grew two archivers with different ideas, and the standard had to choose. The POSIX Rationale for the pax utility calls pax "a peaceful compromise between advocates of the historical tar and cpio utilities". cpio treated a folder like any other file, so you had to list every file you wanted; tar took a folder to mean everything under it. pax does tar's thing by default, "because tar is the more commonly available interface", and cpio's with an option.

On ownership, the Rationale notes that restoring owners and permissions by default for the superuser was historical practice in cpio, "but not in tar", and that pax asks for it explicitly, so that a root user can't set dangerous permissions by accident ([POSIX, pax, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/pax.html)). GNU tar, run as root, restores owners by default, as you saw in shell-environment-archives ([tar(1)](https://manpages.debian.org/trixie/tar/tar.1.en.html)).

</details>

```text
tar --create --gzip --file=/backup/srv.tar.gz --acls --xattrs --numeric-owner \
    --one-file-system --exclude='*.tmp' --exclude-caches -C / srv etc
```

| Option | What it does here |
|---|---|
| `--create --gzip --file=…` | make a gzip-compressed archive (`-czf` in short form) |
| `--acls`, `--xattrs` | save ACLs and extended attributes |
| `--numeric-owner` | store and restore owners by number |
| `--one-file-system` | "stay in local file system": don't descend into other mounts, such as a network share mounted inside `/srv` |
| `--exclude='*.tmp'` | skip names matching the glob pattern; the quotes stop the shell expanding it |
| `--exclude-caches` | skip the contents of folders marked with a `CACHEDIR.TAG` file |
| `-C / srv etc` | change into `/` and save `srv` and `etc`, so member names have no leading `/` |

**Verifying.** `tar --compare` (`-d`), which you ran in `shell-environment-archives`, finds differences between the archive and the disk. Right after a backup, no differences means tar wrote what is on disk. `--verify` (`-W`) tells tar to "verify the archive after writing it".

**Restoring to another place.** The safe habit is to restore into an empty folder first, look, and only then copy into place, as in the incremental restore above with `-C /restore`. Add `--acls --xattrs --numeric-owner` when extracting too, and run as root, the only user tar lets give files to other owners.

<details class="deeper"><summary>Going deeper: tar's exit status in a script</summary>

tar(1) lists three exit values: 0 for success, 1 for "some files differ", and 2 for a fatal error. For `--compare`, 1 is the answer you were asking about. When tar runs a compressor and that program fails, tar exits with the compressor's code. A backup script should test the exit status and report anything but 0, instead of trusting that a file appeared.

</details>

```quiz
question: "You restore /srv from a tar backup on a freshly installed server. The files are there, but the web server is refused access to them, and getfacl shows none of the extra users the old server had. What most likely went wrong?"
choices:
  - text: "The backup was made without --acls, so the ACLs were never saved"
    correct: true
    why: "tar saves ACLs only when asked. Owners and modes came back; the extra entries never made it into the archive."
  - text: "The restore wasn't run with --gzip"
    why: "Without the right decompression the restore fails outright; it doesn't restore files with missing ACLs."
  - text: "tar never saves permissions"
    why: "tar records each member's mode and owner in its header, as you saw in shell-environment-archives. ACLs are the extra part."
```

Where tar came from, from tap and tp to GNU tar, is told in `shell-environment-archives`, Introduction.

## rsync: mirrors and hard-link snapshots

**The plain idea.** tar writes a new archive each time. rsync keeps a copy folder in step with the original: it finds what is different and changes only that. In `hardening-ssh-transfer-tunnels` you run it over Secure Shell (SSH) to keep a web site up to date. Here it is a backup tool.

**How it finds what changed.** By default rsync uses a "quick check": a file whose size and modification time match on both sides is skipped. `-c` (`--checksum`) compares a checksum of each file instead, which means reading all the data on both sides. For a file that did change, rsync sends only the changed parts. Its authors, Andrew Tridgell and Paul Mackerras, describe the algorithm in a 1998 technical report.

**The problem they were solving.** Tridgell and Mackerras, at the Australian National University, framed it with two files on two machines joined by a slow link, their example being a dial-up Internet Protocol (IP) connection. Copying the whole file is slow; compressing it "will usually only gain a factor of 2 to 4".

Sending only the differences would be far better, but the usual tools for finding differences need both files on the same machine, and "once you had copied the file over, you wouldn't need the differences". Computing the differences without ever having both files in one place is "the problem that rsync addresses" ([Tridgell and Mackerras, 1998](https://rsync.samba.org/tech_report/)).

```mermaid
sequenceDiagram
  participant S as sender (new file)
  participant R as receiver (old copy)
  R->>R: cut old copy into blocks
  R->>S: two checksums per block
  S->>S: search every offset for a match
  S->>R: use block 3, then new bytes
  R->>R: build the new file
```

The receiver splits its old copy into fixed-size blocks and sends two checksums for each, a quick 32-bit "rolling" one and, in the 1998 report, a strong 128-bit Message Digest 4 (MD4) one.

The sender slides through its new file one byte at a time, looking for blocks that match both. It then sends instructions: "copy your block 3 here", or literal data for the parts that matched nothing. Only those parts cross the network.

An analogy: instead of reposting a whole book, you mail a list of page numbers to keep plus the few new paragraphs. Where it stops: rsync matches blocks at any offset, so a paragraph inserted near the start doesn't make every later page "different".

**Why two checksums.** Each does a different job. The weak one must be "very cheap to calculate" for a window that slides forward one byte, because the sender computes it at every offset; the authors say they based it on Mark Adler's adler-32 checksum. Only when the weak one matches does the sender compute the strong one, which makes a false match so unlikely that the report calls the chance "microscopic" ([Tridgell and Mackerras, 1998](https://rsync.samba.org/tech_report/)). The whole exchange "only requires one round trip, which minimises the impact of the link latency".

Today's rsync no longer fixes the strong checksum at MD4: since version 3.2.0, released June 2020, both sides negotiate one, with choices such as xxh128, md5 and sha1 ([rsync(1)](https://man7.org/linux/man-pages/man1/rsync.1.html)).

**When the delta algorithm is off.** The rsync(1) page says copying whole files, its whole-file option, "is the default when both the source and destination are specified as local paths". So a nightly copy from a server's disk to a backup disk mounted on the same machine sends whole changed files, and by default the clever part only works when one side is remote. The quick check still saves you from copying unchanged files either way.

**`-a`, archive mode.** rsync(1) says `-a` "is equivalent to -rlptgoD": recurse into folders (`-r`), copy symbolic links as links (`-l`), and keep permissions (`-p`), modification times (`-t`), group (`-g`), owner (`-o`, for root only) and device and special files (`-D`). It does not include ACLs (`-A`), extended attributes (`-X`) or hard links (`-H`). A full server copy therefore uses `-aAXH`.

**The trailing slash.** rsync(1) gives the rule: `rsync -avz foo:src/bar /data/tmp` makes `/data/tmp/bar`, while a trailing slash on the source, `foo:src/bar/`, avoids "creating an additional directory level at the destination". Read `bar/` as "the contents of bar".

The slash matters most with the delete option. A missing slash makes rsync build a copy one folder level deeper than you meant. Add the slash on a later run, and that nested copy is something the source doesn't have, so the delete option removes it and everything in it, while the run quietly copies everything again at the right level.

**`--delete` and its danger.** By default rsync never removes anything at the destination. `--delete` removes files there that no longer exist on the source, which a true mirror needs. The manual warns: "This option can be dangerous if used incorrectly!", and advises a `--dry-run` (`-n`) first, a trial run with no changes.

Point `--delete` at the wrong or an empty source and it empties your backup. As a safety net, rsync turns deletion off if the sending side hits input/output (I/O) errors, and `--max-delete=NUM` caps how many files a run may delete.

```text
rsync -aAXH --delete --dry-run --itemize-changes /srv/ /backup/srv/
```

| Part | Meaning |
|---|---|
| `-aAXH` | archive mode, plus ACLs, extended attributes and hard links |
| `--delete` | remove files in the destination that the source no longer has |
| `--dry-run` | show what would happen, change nothing; drop it once the list looks right |
| `--itemize-changes` | print one line per change, the same on the dry run as on the real run |
| `/srv/` | the source: the contents of `/srv` (trailing slash) |
| `/backup/srv/` | the destination folder |

**Hard-link snapshots.** A mirror has one problem: a mistake copied tonight overwrites last night's good copy. `--link-dest=DIR` fixes it cheaply. You copy into a new, dated folder each night, and rsync(1) says files unchanged since DIR "are hard linked from DIR to the destination directory". As `shell-files-links` showed, a hard link is a second name for the same inode, so an unchanged file takes no new space. Every folder looks like a complete copy, but only changed files cost disk space.

The lesson's own reading of the trade: what this buys is the best of both earlier schemes: every night's folder restores on its own, like a full backup, yet costs about what an incremental would.

What it costs is subtler. All the snapshots share one copy of each unchanged file, so if that one copy is damaged on the backup disk, every snapshot that links to it is damaged too. The snapshots protect you against changes on the server, not against a failing backup disk; that still needs a second copy elsewhere, as 3-2-1 says.

```show
title: Two nights of --link-dest snapshots
text: Each night rsync makes a new dated folder. Unchanged files become hard links into the night before; only a changed file is stored again.
simplifies: Folder and file names are examples; three files stand for a whole server. The behavior is rsync(1)'s --link-dest and unlink(2)'s rule for the last link.
scene:
  type: tree
  layout: outline
  from: "rsync(1) --link-dest; unlink(2); man7.org"
  nodes:
    - {id: root, label: /backup}
    - {id: d20, parent: root, label: 2026-12-20/}
    - {id: d20-hosts, parent: d20, label: etc/hosts}
    - {id: d20-index, parent: d20, label: srv/index.html}
    - {id: d20-logo, parent: d20, label: srv/logo.png}
    - {id: d21, parent: root, label: 2026-12-21/, hidden: true}
    - {id: d21-hosts, parent: d21, label: etc/hosts, hidden: true}
    - {id: d21-index, parent: d21, label: srv/index.html, hidden: true}
    - {id: d21-logo, parent: d21, label: srv/logo.png, hidden: true}
simulate:
  - caption: The first night there is no earlier folder, so rsync copies every file into 2026-12-20. Each file has one name, a link count of 1.
    mark: {d20-hosts: {text: "copied, 1 link", tone: info}, d20-index: {text: "copied, 1 link", tone: info}, d20-logo: {text: "copied, 1 link", tone: info}}
  - caption: During the day only index.html changes. The second night rsync writes 2026-12-21 with --link-dest pointing at 2026-12-20.
    add: [d21]
    mark: {d20-index: {text: changes on the server, tone: warn}}
  - caption: hosts and logo.png are unchanged, so rsync hard-links them to the night before. Each file now has two names and is stored once. index.html changed, so it is stored again.
    add: [d21-hosts, d21-index, d21-logo]
    mark: {d20-index: {text: "old version, 1 link", tone: muted}, d20-hosts: {text: "same inode, 2 links", tone: ok}, d20-logo: {text: "same inode, 2 links", tone: ok}, d21-hosts: {text: "hard link, 2 links", tone: ok}, d21-index: {text: "new copy, 1 link", tone: info}, d21-logo: {text: "hard link, 2 links", tone: ok}}
  - caption: Retention deletes the oldest folder. unlink(2) frees a file only when its last name goes, so hosts and logo.png live on in 2026-12-21; only the old index.html is freed.
    mark: {d20: {text: deleted, tone: muted}, d20-hosts: {text: name removed, tone: muted}, d20-index: {text: "freed: last link", tone: bad}, d20-logo: {text: name removed, tone: muted}, d21-hosts: {text: "still here, 1 link", tone: ok}, d21-logo: {text: "still here, 1 link", tone: ok}}
  - caption: 2026-12-21 is still a complete copy on its own. Every snapshot folder can be restored by itself, and each one costs only the files that changed that day.
```

```text
rsync -aAXH --delete --link-dest=/backup/2026-12-20 /srv/ /backup/2026-12-21/
```

- `--link-dest=/backup/2026-12-20`: last night's folder. An absolute path is safest: rsync(1) reads a relative one as relative to the destination.
- `/backup/2026-12-21/`: tonight's new, empty folder.
- The manual adds: files link only if they are identical "in all preserved attributes"; if files aren't linking, check their attributes.
- The same entry warns about attributes changed outside rsync's control, such as a mount option that turns root into a single other user, or a removable drive mounted with generic ownership. Files then can't match "in all preserved attributes", so every night quietly stores a full copy. You may give several link-dest folders, up to 20, and rsync searches them in order ([rsync(1)](https://man7.org/linux/man-pages/man1/rsync.1.html)).

You run rsync over SSH, with `host:path` arguments, in `hardening-ssh-transfer-tunnels`.



```show
title: Two --link-dest snapshots, for real
text: Step through two rsync snapshots of one folder in a throwaway PYITE lab container, and read the inode numbers to see what is stored once.
simplifies: "Three tiny files; snapshots sit next to the data in /tmp instead of on a backup disk. This run follows the tar card's run, so b.txt already has its second line."
scene:
  type: terminal
  host: "root@container: /tmp"
  prompt: "#"
  from: "throwaway docker run --rm pyite/linux:latest, rsync 3.5.0"
simulate:
  - caption: "Night one: a plain copy of data into snap1."
    run:
      cmd: rsync -a data/ snap1/
      out: ""
  - caption: "During the day only c.txt changes. Night two copies into snap2, telling rsync to compare with snap1 and link files that didn't change."
    run:
      cmd: echo z >> data/c.txt; rsync -a --link-dest=/tmp/snap1 data/ snap2/
      out: ""
  - caption: "ls -li prints the inode number first and the link count third. a.txt and b.txt have the same inode in both snapshots and a count of 2: one file, two names."
    run:
      cmd: ls -li snap1 snap2
      out: |
        snap1:
        total 12
        2448782 -rw-r--r-- 2 root root 2 Dec 23 20:31 a.txt
        2448785 -rw-r--r-- 2 root root 5 Dec 23 20:31 b.txt
        2448786 -rw-r--r-- 1 root root 2 Dec 23 20:31 c.txt

        snap2:
        total 12
        2448782 -rw-r--r-- 2 root root 2 Dec 23 20:31 a.txt
        2448785 -rw-r--r-- 2 root root 5 Dec 23 20:31 b.txt
        2448791 -rw-r--r-- 1 root root 4 Dec 23 20:31 c.txt
      hl: {"2448782 -rw-r--r-- 2": ok, "2448791": warn}
  - caption: "Only the changed c.txt got a new inode, 2448791, with its own copy of the data. Each snapshot looks like a full copy, yet the second one cost only the changed file."
    run:
      hl: {"2448786": muted}
```

```quiz
question: "You mean to run rsync -a --delete /srv/site/ /backup/site/, but a typo makes the source an empty folder. What happens, and what would have warned you?"
choices:
  - text: "rsync deletes everything in /backup/site; a --dry-run first would have listed the deletions"
    correct: true
    why: "--delete makes the destination match the source, and an empty source means delete it all. A dry run shows that list without touching anything."
  - text: "Nothing: rsync refuses to delete when the source is empty"
    why: "rsync turns deletion off when the sender hits I/O errors, not when the source is simply empty; an empty folder is a valid source."
  - text: "rsync copies nothing and keeps the backup, because the quick check finds no changes"
    why: "The quick check decides which files to send. Deletion is a separate step, and every file at the destination is now extraneous."
```

<details class="deeper"><summary>Going deeper: where rsync came from</summary>

**rsync.** Wikipedia, citing Tridgell's announcement, dates the first release to 19 June 1996 ([Wikipedia, rsync](https://en.wikipedia.org/wiki/Rsync)). The rsync(1) page says rsync "was originally written by Andrew Tridgell and Paul Mackerras", and thanks Wayne Davison, "who maintained rsync from 2004 to 2024" ([rsync(1)](https://man7.org/linux/man-pages/man1/rsync.1.html)).

</details>

## Disk images: dd, ddrescue and cpio

**The plain idea.** tar and rsync copy files. Sometimes you want the whole disk instead: every block, including the partition table and the boot loader, to clone a machine or to rescue a dying disk before it gets worse. That is a disk image.

**Why dd looks so odd.** Every other tool here takes dashed options; dd takes name, equals sign, value. It was originally meant for converting files between two kinds of computer, and it was given a deliberately odd syntax in the style of Job Control Language (JCL), from International Business Machines (IBM) ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf)). That history is why dd has conversion options at all.

**dd.** dd copies bytes from an input to an output in blocks. Its options are written `name=value`:

```text
dd if=/dev/sdb of=/backup/sdb.img bs=4M conv=fsync status=progress
```

| Operand | dd(1) says | Here |
|---|---|---|
| `if=/dev/sdb` | read from FILE instead of standard input | the whole second disk, not a partition |
| `of=/backup/sdb.img` | write to FILE instead of standard output | the image file, on another disk |
| `bs=4M` | read and write up to BYTES bytes at a time; the default is 512 | `M` is 1024 × 1024, so 4 mebibytes per block |
| `conv=fsync` | physically write output data, and metadata, before finishing | dd doesn't report done before the data is on disk |
| `status=progress` | shows periodic transfer statistics | a large disk takes long; this shows it moving |

Swap `if` and `of` and dd writes the image back over the disk, without asking. Check the device name twice, with `lsblk` from `storage-disks-partitions`, before pressing Enter. Image a disk that isn't mounted, for the same reason PostgreSQL won't trust a live copy.

The operand table is short because dd's model is short: a source, a destination, a block size and what to do along the way. That simplicity is its strength for whole disks, since it never needs to understand a file system, and its danger, since nothing in it checks that the destination is the disk you meant.

**When the disk is failing.** dd(1) has `conv=noerror` to "continue after read errors" and `conv=sync` to pad every input block with zero bytes to full size, so later data stays at its right place. But the GNU ddrescue manual explains why dd is a poor rescue tool: it reads in order, so if the errors are at the beginning, it can wear out the drive without rescuing anything. GNU ddrescue copies "trying to rescue the good parts first", and keeps a **mapfile** of what it has rescued, so you can stop and resume.

The ddrescue(1) page adds two warnings that follow from the mapfile. "Always use a mapfile unless you know you won't need it": without one, ddrescue can't resume a rescue, only start it over, reading the dying disk from the beginning again. And don't pass an old mapfile from an unrelated rescue by mistake.

It also says to check the device names again after a reboot, because a disk can come back under a different name. Before version 1.20 the mapfile was called the logfile ([ddrescue(1), Debian 13](https://manpages.debian.org/trixie/gddrescue/ddrescue.1.en.html)).

```text
ddrescue -n /dev/sdb /backup/sdb.img /backup/sdb.map
ddrescue -d -r3 /dev/sdb /backup/sdb.img /backup/sdb.map
```

- The three arguments are the input device, the output image and the mapfile.
- `-n`: skip the scraping phase, the slow work on the hardest areas, so the first pass grabs the easy data quickly.
- `-d`: read with direct disk access, bypassing the kernel cache.
- `-r3`: retry the remaining bad areas, then exit after three retry passes.

The manual's warnings: never rescue a partition that is mounted read-write, and never try to repair a file system on a drive with I/O errors, because "you will probably lose even more data". Repair the copy, never the original.

**cpio in one paragraph.** cpio is an older archiver that you will meet inside Linux itself. In copy-out mode (`-o`) it reads a list of file names from standard input and writes an archive; copy-in (`-i`) extracts one; pass-through (`-p`) copies files to a folder. So it pairs with `find`: `find etc | cpio -o -H newc > /backup/etc.cpio`, where `-H newc` picks the new portable format.

The cpio(1) page describes it as copying files to and from archives ([cpio(1)](https://manpages.debian.org/trixie/cpio/cpio.1.en.html)). Its difference from tar is in how you choose files: as the POSIX Rationale for pax puts it, cpio "did not treat directories differently from other files", so you name every file, which is why it pairs with a file-listing command such as find ([POSIX, pax, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/pax.html)).

**Searching compressed backups.** Old logs and dumps are usually gzip-compressed. You don't have to unpack them to look inside. `zcat` is "identical to gunzip -c": it writes the uncompressed data to standard output. `zgrep` runs grep on compressed files, and "all options specified are passed directly to grep".

```text
zgrep -i "disk full" /backup/logs/syslog.*.gz
zcat /backup/officedb.sql.gz | head
```

- `zgrep -i "disk full" FILES`: search each compressed file for the text, ignoring case (`-i`, passed to grep), and print the matching lines.
- `zcat FILE | head`: decompress to standard output and show only the first lines; nothing is written to disk.

```show
title: tar, rsync and dd side by side
text: Step through the three tools by what each copies, what it keeps and what it's best for.
simplifies: The default behavior with the options this lesson uses; each tool has many more. "Keeps" means without extra options unless the option is named.
scene:
  type: table
  from: "tar(1), rsync(1), dd(1) and GNU ddrescue manual, man7.org and gnu.org"
tables:
  "three ways to copy":
    columns: [tool, copies, keeps, best for]
    rows:
      - [tar, "…", "…", "…"]
      - [rsync, "…", "…", "…"]
      - [dd, "…", "…", "…"]
simulate:
  - caption: tar packs chosen files into one archive file. As root it restores owners and modes; ACLs and extended attributes only with --acls and --xattrs. One dated file per backup is easy to copy off-site and to encrypt.
    tables: {"three ways to copy": {set: [[tar, files into one archive file, "owners, modes; ACLs if asked", "dated, portable archives"]]}}
    mark: {"three ways to copy": {tar: info}}
  - caption: rsync copies files into a folder and later sends only what differs. -a keeps owners, modes, times and symbolic links; add -AXH for the rest. With --link-dest each night is a full folder that costs only the changes.
    tables: {"three ways to copy": {set: [[rsync, files into a mirror folder, "-a: owners, modes, times", "copies kept in step"]]}}
    mark: {"three ways to copy": {tar: null, rsync: info}}
  - caption: dd copies every block of a device, used or not, so the image holds partitions, boot loader and file systems as they were. It knows nothing about files, and it must read the whole disk every time.
    tables: {"three ways to copy": {set: [[dd, every block of a device, "everything, even free space", "cloning a whole disk"]]}}
    mark: {"three ways to copy": {rsync: null, dd: info}}
  - caption: "For a failing disk, none of the three: use ddrescue, which rescues the good parts first. For everyday backups of a server, file tools (tar or rsync) are the usual choice, and dd is for whole-disk jobs."
    mark: {"three ways to copy": {dd: null, tar: ok, rsync: ok}}
```

```quiz
question: "A laptop's disk has started reporting read errors, and its owner wants the photos off it. What do you do first?"
choices:
  - text: "Image the unmounted disk with ddrescue and a mapfile, then work only on the image"
    correct: true
    why: "ddrescue rescues the readable parts first and can resume; working on the copy means the failing disk is read as little as possible."
  - text: "Run a file-system repair on the disk so the files can be read normally"
    why: "The ddrescue manual warns that repairing a file system on a drive with I/O errors will probably lose even more data."
  - text: "Copy the disk with a plain dd, since it copies every block"
    why: "dd reads strictly in order; the ddrescue manual explains that on a dying disk this can wear the drive out without rescuing anything."
```

<details class="deeper"><summary>Going deeper: where dd and cpio came from</summary>

**dd.** Doug McIlroy's annotated excerpts from the Unix manual say dd, in Fifth Edition Unix, was originally meant for converting files between the byte-stream world of Digital Equipment Corporation (DEC) computers and the blocked world of International Business Machines (IBM) computers, and that it was given a deliberately odd, Job Control Language (JCL)-like syntax, which users still copy with the name=value form ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf)). Wikipedia adds that, according to Dennis Ritchie, the name alludes to the DD (data definition) statement of IBM's JCL, and dates dd to 1974 ([Wikipedia, dd (Unix)](https://en.wikipedia.org/wiki/Dd_(Unix))). The GNU version on Linux was written by Paul Rubin, David MacKenzie and Stuart Kemp ([dd(1)](https://man7.org/linux/man-pages/man1/dd.1.html)).

**cpio.** McIlroy's "A Research Unix Reader" lists cpio among the utilities that Dick Haight of the Programmer's Workbench (PWB) group contributed in Version 7 Unix ([McIlroy, A Research UNIX Reader](https://mcilroy.cs.dartmouth.edu/reader.pdf)).

</details>

## Keeping backups useful: tests, retention, encryption, schedule

**The plain idea.** A backup is a promise about the future. You keep the promise by testing the restore, keeping old copies long enough, protecting them from prying eyes, and making them happen without anyone remembering to.

**Test restores.** CISA advises testing that your team can restore data "both fully and partially", and its ransomware guide says to "regularly test the availability and integrity of backups". A test means a real restore, into a spare folder or a spare machine, then checking that the service starts and the data is there. A file that exists is not proof; a restore that works is. `gzip -t` checks a compressed file's integrity, and `tar --compare` checks an archive against the disk, but only a restore checks the whole chain.

CISA adds the human side: a backup plan "is only helpful if everyone knows how to use it", so write the procedure down and make sure the team can recover systems and data from it ([CISA, Back up business data](https://www.cisa.gov/audiences/small-and-medium-businesses/secure-your-business/back-up-business-data)). A restore that only one person knows how to do fails the day that person is away.

For whole servers, its ransomware guide also recommends keeping up-to-date "golden images" of critical systems, image templates with the operating system and software already set up, so a system can be rebuilt quickly ([CISA, #StopRansomware Guide](https://www.cisa.gov/stopransomware/ransomware-guide)).

**Retention.** How far back can you go? A mistake noticed a month later needs a backup from before the mistake. Decide it per kind of data, from how late a mistake is likely to be noticed. With `--link-dest` snapshots, retention is just deleting old dated folders, as the tree card above showed. With incrementals, never delete a backup that a later one still depends on.

Retention is a trade between reach and cost. Every extra week kept costs more disk, and more copies to protect. Too little reach is the failure the earlier quiz showed: the mistake is older than your oldest copy. CISA's "at least seven days", from the 3-2-1 section, is a reasonable place to start (the lesson's own advice).

**Encryption and off-site copies.** An off-site copy leaves your control, on a disk in someone's car or in a provider's storage. Anyone who holds it holds your data, so encrypt it before it leaves. In `hardening-crypto-gpg` you encrypt a file to a recipient's public key with GNU Privacy Guard (GnuPG). Encrypting a backup archive works the same way. Keep the private key somewhere other than the backup: an encrypted backup you can't decrypt is no backup.

**Scheduling.** A backup someone has to remember is a backup that stops. In `systemd-units-timers` you run a job on a calendar with a systemd timer. For backups, `Persistent=true` matters: systemd.timer(5) says it stores the last run on disk, and if a run was missed while the machine was off, the timer runs it as soon as it can. Then check the job's exit status and logs each day, so a failing backup is noticed.

Two details from the same page matter here. Persistent only has an effect on timers set with OnCalendar, and it defaults to false, so a timer without it simply skips a night the machine was off. And a randomized delay, RandomizedDelaySec, spreads similarly configured timers over a window, which the page says keeps them from all firing at once and congesting the local system; a missed run caught up by Persistent is still subject to that delay ([systemd.timer(5)](https://man7.org/linux/man-pages/man5/systemd.timer.5.html)).

```quiz
question: "Your nightly backup job has run without errors for a year. A manager asks whether you could restore the accounting database today. What is the honest way to answer?"
choices:
  - text: "Restore last night's dump to a spare server and check the data, then answer"
    correct: true
    why: "Only a real restore shows the dump is complete, readable and usable; error-free jobs prove only that something was written."
  - text: "Yes, because the job's exit status was 0 every night"
    why: "Exit status 0 says the command finished. It doesn't show the dump has the right database, or that the restore steps still work."
  - text: "Yes, because the backup files are the right size"
    why: "A file of the right size can still be a copy of the wrong data, or of files caught mid-change."
```

## What goes wrong and how you'd see it

**The plain idea.** Backups fail quietly. The job runs, a file appears, and the problem shows only on the day you restore. These are the common failures, and the sign that gives each one away early.

| What goes wrong | How you'd see it | What prevents it |
|---|---|---|
| A live database copied as files | the restored database won't start, or has missing or broken tables | dump it with the database's tool, and back up the dump |
| `rsync --delete` with the wrong or empty source | the next run's output lists deletions; the backup folder is suddenly empty | `--dry-run` after every change to the command; `--max-delete` |
| A never-tested restore | you find the gap on the bad day: a folder never included, a missing key | restore regularly to a spare place and check the service |
| The backup disk is full | the job ends with an error and a nonzero exit status; the newest file is old or cut short | alerts on the exit status, and on free space with `df` (`storage-health`) |
| A broken incremental chain | a restore stops at the damaged file; later ones can't be applied | regular new full backups; check each archive after writing it |
| Backups only on the same server | ransomware or a fire takes them with the originals | 3-2-1: one copy off-site and offline |
| A restore script that ignores errors | psql reports success, but tables or rows are missing | ON_ERROR_STOP set for psql, and a check of the restored data |
| link-dest snapshots that never link | each night's folder costs as much disk as a full copy; ls -li shows a link count of 1 everywhere | check that owners and modes match and that the backup disk's mount options keep them |
| A timer that missed nights while the machine was off | the newest backup is days old after a holiday shutdown | Persistent=true on an OnCalendar timer |

Two habits catch most of these early. First, make every backup job check its own exit status and report anything but 0: tar's 2 is a fatal error, and rsync(1) lists codes such as 23, a partial transfer due to an error, and 24, files that vanished while it ran. Second, look at what each run did, not only whether it ran: the size of tonight's backup next to last night's, and the itemized changes of an rsync run. A backup that suddenly shrinks to nothing is the loudest warning you will ever get.

The common thread in the table is that each tool did exactly what it was told. rsync deleted what the source lacked, tar saved what it could reach, psql ran the statements it could. A backup system is only as safe as the checks you put around it: exit status, size, a dry run, and above all a restore.

```quiz
question: "The nightly tar backup's file is suddenly a tenth of its usual size, but the job reported success. What is the best first check?"
choices:
  - text: "List the archive and compare it with the live folders, to see what's missing"
    correct: true
    why: "A sudden drop usually means the job is saving less than it should: a moved folder, a new exclude, an unmounted disk. Listing the archive shows what it really holds."
  - text: "Nothing: compression ratios change from night to night"
    why: "Compression varies a little; a tenfold drop is a sign the input changed, and a backup missing most of its data still reports success."
  - text: "Switch to rsync, because tar can't handle large folders"
    why: "tar handles large trees fine. Changing tools before finding the cause just moves the problem."
```

## Summary

- A backup is worth only what you can restore from it, so only a real restore proves that it works.
- RAID survives a dead disk and a snapshot gives a way back from a bad change, but neither is a backup: both live on the same machine.
- The 3-2-1 rule keeps 3 copies on 2 types of storage with 1 copy off-site. One copy should also be offline, out of ransomware's reach.
- Back up configuration, data and the list of installed packages, and leave out what the system rebuilds at boot. Dump a live database instead of copying its files.
- An incremental chain needs the full backup and every incremental since, in order. A differential needs only the full backup and the latest differential.
- tar saves ACLs and extended attributes only when you ask for them, and numeric owners keep a restore independent of the user list on the new system.
- rsync changes only what differs. A trailing slash and the delete option decide what a run removes, so do a dry run first. Snapshots made with --link-dest store each unchanged file once.
- An image copies every block of a disk. For a failing disk, use ddrescue with a mapfile and repair only the copy.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Recovery Point Objective (RPO) | How much recent work you can afford to lose, which sets how often you copy | The big picture |
| Recovery Time Objective (RTO) | How long you can afford to be down, which sets how fast the restore must be | The big picture |
| 3-2-1 rule | 3 copies, on 2 types of storage, with 1 copy off-site | Why RAID and snapshots are not backups |
| Dump | A database's own export, consistent as of the time it began | What to back up, and what to leave out |
| Full backup | A copy of every selected file, changed or not | Full, incremental and differential |
| Incremental backup | A copy of what changed since the last backup of any kind | Full, incremental and differential |
| Differential backup | A copy of what changed since the last full backup | Full, incremental and differential |
| Snapshot file | The file where GNU tar records what it needs to decide which files changed | Full, incremental and differential |
| Quick check | rsync's default test: skip a file whose size and modification time match | rsync: mirrors and hard-link snapshots |
| Hard-link snapshot | A dated folder in which unchanged files are hard links to the previous night's | rsync: mirrors and hard-link snapshots |
| Mapfile | ddrescue's record of what it has rescued, so it can stop and resume | Disk images: dd, ddrescue and cpio |
| Retention | How long you keep each backup before you delete it | Keeping backups useful: tests, retention, encryption, schedule |

## Check your understanding

1. Why does a RAID 1 mirror not protect you from a deleted folder, when it protects you from a dead disk?

   <details class="deeper"><summary>Answer</summary>

   A mirror writes every change to all its disks at once. A dead disk leaves the other copy intact, but a deletion is a change, so it is written to both.

   </details>

2. You have a full backup on Sunday and differentials every night. Which backups does a restore of Wednesday's state need, and why is that fewer than with incrementals?

   <details class="deeper"><summary>Answer</summary>

   Sunday's full and Wednesday's differential. Each differential holds everything changed since the full, so it already contains Monday's and Tuesday's changes; with incrementals you'd need Sunday, Monday, Tuesday and Wednesday, in order.

   </details>

3. How would you find out, before running it, what an rsync command with `--delete` is going to remove?

   <details class="deeper"><summary>Answer</summary>

   Run it with `--dry-run` (and `--itemize-changes` or `-v`), read the list of deletions, and run the real command only when the list is what you expect.

   </details>

4. Why does a folder of `--link-dest` snapshots look like many full copies but take little more space than one?

   <details class="deeper"><summary>Answer</summary>

   Unchanged files in each new folder are hard links to the same inode as the night before, so their data is stored once. Only files that changed are stored again, and deleting an old folder frees only data that no other folder still links to.

   </details>

5. What makes a backup "tested", and why isn't a successful job enough?

   <details class="deeper"><summary>Answer</summary>

   A restore to a spare place, followed by a check that the data and the service work. A successful job shows only that something was written; it doesn't show the right things were included, readable or consistent.

   </details>

6. rsync was designed for a slow link between two machines. What does it do differently when both the source and the backup folder are on the same machine, and what still saves time?

   <details class="deeper"><summary>Answer</summary>

   For two local paths, rsync copies changed files whole instead of using its delta algorithm. The quick check still skips every file whose size and modification time match, so unchanged files cost nothing.

   </details>

7. RAID was invented to make cheap disks fast and reliable. Why does that goal leave it unable to undo a deletion?

   <details class="deeper"><summary>Answer</summary>

   RAID keeps every disk in step, so a deletion is written to all of them like any other change. Its job is surviving a failed disk, not judging whether a change was wanted; only a separate copy from before the change can undo it.

   </details>

## Where you'll see this

These labs let you run the parts of this lesson that fit in a container: archives, links, rsync, snapshots, timers and encryption.

- `shell-environment-archives`: create, list, compare and extract a tar archive, and restore one file with its owner and mode.
- `shell-files-links`: inodes and hard links, the building blocks of `--link-dest` snapshots.
- `shell-primer`: the file tree this lesson's what-to-back-up table walks through.
- `hardening-ssh-transfer-tunnels`: rsync over SSH, a dry run and sending only what changed.
- `storage-lvm-snapshots`: snapshots as a way back from a bad change, and why they are not backups.
- `storage-primer`: disks, partitions and file systems, the layers a disk image copies.
- `systemd-units-timers`: running a backup job on a calendar with a systemd timer.
- `hardening-crypto-gpg`: encrypting a file before it leaves the server.

## Reference

- [CISA, Back up business data](https://www.cisa.gov/audiences/small-and-medium-businesses/secure-your-business/back-up-business-data): the 3-2-1 rule, encryption and offline copies, testing full and partial restores, the inventory step, Recovery Point and Recovery Time Objectives, "a hard drive and the cloud", rolling back at least seven days, writing down procedures and training the team (The big picture, Why RAID and snapshots are not backups, What to back up, Keeping backups useful)
- [CISA, #StopRansomware Guide](https://www.cisa.gov/stopransomware/ransomware-guide): offline, encrypted backups; ransomware deleting or encrypting accessible backups; testing availability and integrity (Why RAID and snapshots are not backups, Keeping backups useful); also immutable storage and its caution, golden images (Keeping backups useful)
- [md(4)](https://man7.org/linux/man-pages/man4/md.4.html): RAID 1 devices hold the same data, changes written to all devices in parallel (Why RAID and snapshots are not backups); also surviving all but one failed device and scrubbing
- [hier(7)](https://man7.org/linux/man-pages/man7/hier.7.html): what `/etc`, `/home`, `/srv`, `/var/lib`, `/proc`, `/sys`, `/dev`, `/run`, `/tmp` and `/var/cache` hold (What to back up)
- [dpkg(1)](https://man7.org/linux/man-pages/man1/dpkg.1.html) and [rpm(8)](https://man7.org/linux/man-pages/man8/rpm.8.html): `--get-selections`, `--set-selections`, `rpm -qa` (What to back up)
- [PostgreSQL documentation, File System Level Backup](https://www.postgresql.org/docs/current/backup-file.html) and [SQL Dump](https://www.postgresql.org/docs/current/backup-dump.html): shut the server down for a file copy, frozen snapshots and WAL replay, `pg_dump` consistency and restore with `psql` (What to back up, What goes wrong); also dump size against file backups
- [Bacula manual, Configuring the Director, Level directive](https://www.bacula.org/15.0.x-manuals/en/main/Configuring_Director.html): definitions of Full, Incremental and Differential (Full, incremental and differential)
- [GNU tar manual, Using tar to Perform Incremental Dumps](https://www.gnu.org/software/tar/manual/html_node/Incremental-Dumps.html): the snapshot file, level 0, copying the snapshot file, restoring with `--listed-incremental=/dev/null` in order, deleting absent files (Full, incremental and differential)
- [tar(1)](https://man7.org/linux/man-pages/man1/tar.1.html): `--listed-incremental`, `--level=0`, `--acls`, `--xattrs`, `--selinux`, `--numeric-owner`, `--same-owner`, `--one-file-system`, `--exclude`, `--exclude-caches`, `--compare`, `--verify`, `-C`, exit status (Full, incremental and differential; tar for backups; What goes wrong)
- [rsync(1)](https://man7.org/linux/man-pages/man1/rsync.1.html): the quick check and `--checksum`, `-a` as `-rlptgoD`, `-A`, `-X`, `-H`, the trailing slash, `--delete` and its warning, `--dry-run`, `--itemize-changes`, `--max-delete`, `--link-dest`, exit values 23 and 24 (rsync; What goes wrong); also checksum negotiation since 3.2.0, whole-file copying as the default for local paths, link-dest attribute pitfalls and its limit of 20 folders, the original authors and Wayne Davison's maintenance (rsync, Going deeper); this copy documents rsync 3.5.2
- [Andrew Tridgell and Paul Mackerras, The rsync algorithm (1998)](https://rsync.samba.org/tech_report/): blocks, the rolling and MD4 checksums, matching at every offset, literal data (rsync); also the problem statement (a slow link, compression gaining a factor of 2 to 4, diff tools needing both files), adler-32, the microscopic chance of a false match, one round trip
- [unlink(2)](https://man7.org/linux/man-pages/man2/unlink.2.html): a file is deleted when its last link goes (rsync, the snapshot card)
- [dd(1)](https://man7.org/linux/man-pages/man1/dd.1.html): `if`, `of`, `bs` and its 512-byte default, size suffixes, `conv=fsync`, `noerror`, `sync`, `status=progress` (Disk images); also its authors (Disk images, Going deeper)
- [GNU ddrescue manual](https://www.gnu.org/software/ddrescue/manual/ddrescue_manual.html), version 1.30: good parts first, why not dd, the mapfile, `-n`, `-d`, `-r`, the warnings (Disk images)
- [cpio(1), Debian 13](https://manpages.debian.org/trixie/cpio/cpio.1.en.html): copy-out, copy-in and pass-through modes, `-H newc` (Disk images)
- [gzip(1), Debian 13](https://manpages.debian.org/trixie/gzip/gzip.1.en.html) and [zgrep(1), Debian 13](https://manpages.debian.org/trixie/gzip/zgrep.1.en.html): `zcat` as `gunzip -c`, `gzip -t`, zgrep passing options to grep (Disk images, Keeping backups useful)
- [systemd.timer(5)](https://man7.org/linux/man-pages/man5/systemd.timer.5.html): `Persistent=` catches up missed runs (Keeping backups useful); also Persistent= only with OnCalendar= and defaulting to false, RandomizedDelaySec=
- [David A. Patterson, Garth A. Gibson and Randy H. Katz, A Case for Redundant Arrays of Inexpensive Disks (RAID)](https://www2.eecs.berkeley.edu/Pubs/TechRpts/1987/5853.html), technical report CSD-87-391, Electrical Engineering and Computer Sciences (EECS) Department, University of California, Berkeley, 1987: the original name, the problem of slow single large disks, five levels (Why RAID and snapshots are not backups, Going deeper)
- [PostgreSQL documentation, Backup and Restore](https://www.postgresql.org/docs/current/backup.html) and [Continuous Archiving and Point-in-Time Recovery](https://www.postgresql.org/docs/current/continuous-archiving.html), version 19: the three approaches; WAL archiving, point-in-time recovery and its costs; when incremental backups make sense and tracking which backups are still needed (What to back up, Full, incremental and differential)
- [FreeBSD tar(5)](https://man.freebsd.org/cgi/man.cgi?query=tar&sektion=5&format=html), FreeBSD 15.2: 512-byte records for tape drives, hard links written once, the pax interchange format and its ACL and extended-attribute keys (tar for backups)
- [POSIX.1-2024, pax, Rationale](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/pax.html): pax as a compromise between tar and cpio, how each treats folders, restoring ownership by default (tar for backups, Disk images)
- [Wikipedia, dd (Unix)](https://en.wikipedia.org/wiki/Dd_(Unix)): the 1974 date and the JCL DD statement, attributed there to Dennis Ritchie (Disk images, Going deeper)
- [M. Douglas McIlroy, "A Research UNIX Reader: Annotated Excerpts from the Programmer's Manual, 1971-1986"](https://mcilroy.cs.dartmouth.edu/reader.pdf), Bell Labs Computing Science Technical Report 139: dd's purpose and syntax (Fifth Edition) and cpio contributed by Dick Haight of the Programmer's Workbench group in Seventh Edition (Disk images, Going deeper)
- [cpio(1), Debian 13](https://manpages.debian.org/trixie/cpio/cpio.1.en.html) and [tar(1), Debian 13](https://manpages.debian.org/trixie/tar/tar.1.en.html): cpio copies files to and from archives; GNU tar restores owners by default for the superuser (--same-owner), and the snapshot file (Disk images, tar for backups)
- [Wikipedia, rsync](https://en.wikipedia.org/wiki/Rsync): first release on 19 June 1996 (citing Tridgell's announcement) (rsync, Going deeper)
- [ddrescue(1), Debian 13](https://manpages.debian.org/trixie/gddrescue/ddrescue.1.en.html), version 1.29: always use a mapfile, don't reuse an unrelated one, check device names after a reboot, mapfile once called logfile (Disk images)
- [lvm(8)](https://man7.org/linux/man-pages/man8/lvm.8.html): a volume group as a collection of physical devices (Why RAID and snapshots are not backups)
