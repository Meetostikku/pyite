# Backups that restore: tar, rsync and disk images

## Before you start

Read these first, by lab id:

- `shell-primer`: the file tree, root and the shell.
- `shell-environment-archives`: `tar` creating, listing, comparing and extracting an archive, and the four compressors. This lesson builds on it and doesn't repeat it.
- `shell-files-links`: inodes and hard links. Hard-link snapshots in this lesson are made of them.

This is a reading, not a lab. Real backups need real disks to fail, a second site and days of changes, and a disk image needs a whole block device. PYITE's lab containers share one kernel and one virtual disk, so the commands here are shown and explained, not run. Where a PYITE lab lets you run part of it, the section names that lab.

## The big picture

A backup is only worth what you can restore from it. Everything in this lesson serves one question: on the bad day, can you get the right files back, as they were, quickly?

That question splits into smaller ones. What can go wrong that a backup must survive? What do you copy, and what do you leave out? How do you copy it: one archive file, a mirror folder, or an image of the whole disk? How many copies do you keep, for how long, and where? And how do you know, before the bad day, that the restore works?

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

**Snapshots.** A Logical Volume Manager (LVM) snapshot, which you make in `storage-lvm-snapshots`, freezes a volume so you can go back after a bad change. As that lab shows, the snapshot lives in the same volume group, on the same disks, as the volume it copies. A failed disk, a deleted volume group or an attacker with root on the server takes both.

An analogy: RAID is writing every page twice in the same notebook, and a snapshot is a bookmark in it. Both help, but if the notebook burns, both are gone. The analogy stops at speed: unlike a second notebook, RAID and snapshots cost almost no time to use, which is why you still want them alongside real backups.

**The 3-2-1 rule.** The Cybersecurity and Infrastructure Security Agency (CISA), the United States agency for cyber defense, calls the 3-2-1 rule "a trusted guideline": keep 3 copies of important files, on 2 different types of storage, with 1 copy off-site. CISA's ransomware guide adds why one copy should also be offline: many ransomware variants "attempt to find and subsequently delete or encrypt accessible backups". A backup that the server can always reach and write is one the attacker can reach too.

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

## What to back up, and what to leave out

**The plain idea.** Back up what you couldn't rebuild: your configuration, your data and enough notes to put the software back. Leave out what the system rebuilds by itself every time it starts.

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

**Databases: dump, don't copy.** A database server keeps changing its files while it runs, and part of its data sits in memory. The PostgreSQL manual is blunt about copying its files with `tar`: the server "must be shut down in order to get a usable backup", in part because tar and similar tools "do not take an atomic snapshot" of the file system. A dump is the database's own export instead: `pg_dump` writes Structured Query Language (SQL) commands that recreate the database. The manual says a dump "represents a snapshot of the database at the time pg_dump began running", and it doesn't block other users. You back up the dump file.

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

The Bacula backup system's manual defines them precisely. A **full** backup saves every file "whether or not they have changed". An **incremental** saves the files that changed "since the last successful backup", full or incremental. A **differential** saves the files that changed "since the last successful Full backup". Each night's incremental is small, but a restore needs the full and every incremental after it, in order. A differential grows each day, but a restore needs only the full and the latest differential.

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

**GNU tar's snapshot file.** GNU tar makes incremental backups with `--listed-incremental=FILE` (short `-g FILE`). The tar(1) manual calls FILE a snapshot file, "where tar stores additional information" used to decide which files changed since the previous dump. The GNU tar manual explains the rest. If the snapshot file doesn't exist, tar creates it and the archive is a level 0, full, backup. If it exists, tar stores only what changed, and then updates the file, so the next run is incremental against this one.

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

**What else a file carries.** An Access Control List (ACL) gives extra users or groups their own permissions on a file, beyond owner, group and others. **Extended attributes** (xattrs) are name and value pairs stored with a file; Security-Enhanced Linux (SELinux) keeps its labels in them, as `hardening-reading-selinux` explains. tar(1) lists switches for each: `--acls` enables ACL support, `--xattrs` extended attributes, and `--selinux` SELinux contexts. Without them, those details are not saved.

**Names or numbers.** A file's owner is really a number, the user ID (UID). tar stores both the number and the name. On a rebuilt server, `alice` may have a different number, and a rescue system has a different user list altogether. `--numeric-owner` tells tar to "always use numbers for user/group names", so the server's own numbers come back exactly, whatever names the restoring system knows.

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

## rsync: mirrors and hard-link snapshots

**The plain idea.** tar writes a new archive each time. rsync keeps a copy folder in step with the original: it finds what is different and changes only that. In `hardening-ssh-transfer-tunnels` you run it over Secure Shell (SSH) to keep a web site up to date. Here it is a backup tool.

**How it finds what changed.** By default rsync uses a "quick check": a file whose size and modification time match on both sides is skipped. `-c` (`--checksum`) compares a checksum of each file instead, which means reading all the data on both sides. For a file that did change, rsync sends only the changed parts. Its authors, Andrew Tridgell and Paul Mackerras, describe the algorithm in a 1998 technical report.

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

The receiver splits its old copy into fixed-size blocks and sends two checksums for each, a quick 32-bit "rolling" one and, in the 1998 report, a strong 128-bit Message Digest 4 (MD4) one. The sender slides through its new file one byte at a time, looking for blocks that match both. It then sends instructions: "copy your block 3 here", or literal data for the parts that matched nothing. Only those parts cross the network. An analogy: instead of reposting a whole book, you mail a list of page numbers to keep plus the few new paragraphs. Where it stops: rsync matches blocks at any offset, so a paragraph inserted near the start doesn't make every later page "different".

**`-a`, archive mode.** rsync(1) says `-a` "is equivalent to -rlptgoD": recurse into folders (`-r`), copy symbolic links as links (`-l`), and keep permissions (`-p`), modification times (`-t`), group (`-g`), owner (`-o`, for root only) and device and special files (`-D`). It does not include ACLs (`-A`), extended attributes (`-X`) or hard links (`-H`). A full server copy therefore uses `-aAXH`.

**The trailing slash.** rsync(1) gives the rule: `rsync -avz foo:src/bar /data/tmp` makes `/data/tmp/bar`, while a trailing slash on the source, `foo:src/bar/`, avoids "creating an additional directory level at the destination". Read `bar/` as "the contents of bar".

**`--delete` and its danger.** By default rsync never removes anything at the destination. `--delete` removes files there that no longer exist on the source, which a true mirror needs. The manual warns: "This option can be dangerous if used incorrectly!", and advises a `--dry-run` (`-n`) first, a trial run with no changes. Point `--delete` at the wrong or an empty source and it empties your backup. As a safety net, rsync turns deletion off if the sending side hits input/output (I/O) errors, and `--max-delete=NUM` caps how many files a run may delete.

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

## Disk images: dd, ddrescue and cpio

**The plain idea.** tar and rsync copy files. Sometimes you want the whole disk instead: every block, including the partition table and the boot loader, to clone a machine or to rescue a dying disk before it gets worse. That is a disk image.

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

**When the disk is failing.** dd(1) has `conv=noerror` to "continue after read errors" and `conv=sync` to pad every input block with zero bytes to full size, so later data stays at its right place. But the GNU ddrescue manual explains why dd is a poor rescue tool: it reads in order, so if the errors are at the beginning, it can wear out the drive without rescuing anything. GNU ddrescue copies "trying to rescue the good parts first", and keeps a **mapfile** of what it has rescued, so you can stop and resume.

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

## Keeping backups useful: tests, retention, encryption, schedule

**The plain idea.** A backup is a promise about the future. You keep the promise by testing the restore, keeping old copies long enough, protecting them from prying eyes, and making them happen without anyone remembering to.

**Test restores.** CISA advises testing that your team can restore data "both fully and partially", and its ransomware guide says to "regularly test the availability and integrity of backups". A test means a real restore, into a spare folder or a spare machine, then checking that the service starts and the data is there. A file that exists is not proof; a restore that works is. `gzip -t` checks a compressed file's integrity, and `tar --compare` checks an archive against the disk, but only a restore checks the whole chain.

**Retention.** How far back can you go? A mistake noticed a month later needs a backup from before the mistake. Decide it per kind of data, from how late a mistake is likely to be noticed. With `--link-dest` snapshots, retention is just deleting old dated folders, as the tree card above showed. With incrementals, never delete a backup that a later one still depends on.

**Encryption and off-site copies.** An off-site copy leaves your control, on a disk in someone's car or in a provider's storage. Anyone who holds it holds your data, so encrypt it before it leaves. In `hardening-crypto-gpg` you encrypt a file to a recipient's public key with GNU Privacy Guard (GnuPG). Encrypting a backup archive works the same way. Keep the private key somewhere other than the backup: an encrypted backup you can't decrypt is no backup.

**Scheduling.** A backup someone has to remember is a backup that stops. In `systemd-units-timers` you run a job on a calendar with a systemd timer. For backups, `Persistent=true` matters: systemd.timer(5) says it stores the last run on disk, and if a run was missed while the machine was off, the timer runs it as soon as it can. Then check the job's exit status and logs each day, so a failing backup is noticed.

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

Two habits catch most of these early. First, make every backup job check its own exit status and report anything but 0: tar's 2 is a fatal error, and rsync(1) lists codes such as 23, a partial transfer due to an error, and 24, files that vanished while it ran. Second, look at what each run did, not only whether it ran: the size of tonight's backup next to last night's, and the itemized changes of an rsync run. A backup that suddenly shrinks to nothing is the loudest warning you will ever get.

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

## Where you'll see this

- `shell-environment-archives`: create, list, compare and extract a tar archive, and restore one file with its owner and mode.
- `shell-files-links`: inodes and hard links, the building blocks of `--link-dest` snapshots.
- `shell-primer`: the file tree this lesson's what-to-back-up table walks through.
- `hardening-ssh-transfer-tunnels`: rsync over SSH, a dry run and sending only what changed.
- `storage-lvm-snapshots`: snapshots as a way back from a bad change, and why they are not backups.
- `storage-primer`: disks, partitions and file systems, the layers a disk image copies.
- `systemd-units-timers`: running a backup job on a calendar with a systemd timer.
- `hardening-crypto-gpg`: encrypting a file before it leaves the server.

## Reference

- [CISA, Back up business data](https://www.cisa.gov/audiences/small-and-medium-businesses/secure-your-business/back-up-business-data): the 3-2-1 rule, encryption and offline copies, testing full and partial restores (Why RAID and snapshots are not backups, Keeping backups useful)
- [CISA, #StopRansomware Guide](https://www.cisa.gov/stopransomware/ransomware-guide): offline, encrypted backups; ransomware deleting or encrypting accessible backups; testing availability and integrity (Why RAID and snapshots are not backups, Keeping backups useful)
- [md(4)](https://man7.org/linux/man-pages/man4/md.4.html): RAID 1 devices hold the same data, changes written to all devices in parallel (Why RAID and snapshots are not backups)
- [hier(7)](https://man7.org/linux/man-pages/man7/hier.7.html): what `/etc`, `/home`, `/srv`, `/var/lib`, `/proc`, `/sys`, `/dev`, `/run`, `/tmp` and `/var/cache` hold (What to back up)
- [dpkg(1)](https://man7.org/linux/man-pages/man1/dpkg.1.html) and [rpm(8)](https://man7.org/linux/man-pages/man8/rpm.8.html): `--get-selections`, `--set-selections`, `rpm -qa` (What to back up)
- [PostgreSQL documentation, File System Level Backup](https://www.postgresql.org/docs/current/backup-file.html) and [SQL Dump](https://www.postgresql.org/docs/current/backup-dump.html): shut the server down for a file copy, frozen snapshots and WAL replay, `pg_dump` consistency and restore with `psql` (What to back up, What goes wrong)
- [Bacula manual, Configuring the Director, Level directive](https://www.bacula.org/15.0.x-manuals/en/main/Configuring_Director.html): definitions of Full, Incremental and Differential (Full, incremental and differential)
- [GNU tar manual, Using tar to Perform Incremental Dumps](https://www.gnu.org/software/tar/manual/html_node/Incremental-Dumps.html): the snapshot file, level 0, copying the snapshot file, restoring with `--listed-incremental=/dev/null` in order, deleting absent files (Full, incremental and differential)
- [tar(1)](https://man7.org/linux/man-pages/man1/tar.1.html): `--listed-incremental`, `--level=0`, `--acls`, `--xattrs`, `--selinux`, `--numeric-owner`, `--same-owner`, `--one-file-system`, `--exclude`, `--exclude-caches`, `--compare`, `--verify`, `-C`, exit status (Full, incremental and differential; tar for backups; What goes wrong)
- [rsync(1)](https://man7.org/linux/man-pages/man1/rsync.1.html): the quick check and `--checksum`, `-a` as `-rlptgoD`, `-A`, `-X`, `-H`, the trailing slash, `--delete` and its warning, `--dry-run`, `--itemize-changes`, `--max-delete`, `--link-dest`, exit values 23 and 24 (rsync; What goes wrong)
- [Andrew Tridgell and Paul Mackerras, The rsync algorithm (1998)](https://rsync.samba.org/tech_report/): blocks, the rolling and MD4 checksums, matching at every offset, literal data (rsync)
- [unlink(2)](https://man7.org/linux/man-pages/man2/unlink.2.html): a file is deleted when its last link goes (rsync, the snapshot card)
- [dd(1)](https://man7.org/linux/man-pages/man1/dd.1.html): `if`, `of`, `bs` and its 512-byte default, size suffixes, `conv=fsync`, `noerror`, `sync`, `status=progress` (Disk images)
- [GNU ddrescue manual](https://www.gnu.org/software/ddrescue/manual/ddrescue_manual.html), version 1.30: good parts first, why not dd, the mapfile, `-n`, `-d`, `-r`, the warnings (Disk images)
- [cpio(1), Debian 13](https://manpages.debian.org/trixie/cpio/cpio.1.en.html): copy-out, copy-in and pass-through modes, `-H newc` (Disk images)
- [gzip(1), Debian 13](https://manpages.debian.org/trixie/gzip/gzip.1.en.html) and [zgrep(1), Debian 13](https://manpages.debian.org/trixie/gzip/zgrep.1.en.html): `zcat` as `gunzip -c`, `gzip -t`, zgrep passing options to grep (Disk images, Keeping backups useful)
- [systemd.timer(5)](https://man7.org/linux/man-pages/man5/systemd.timer.5.html): `Persistent=` catches up missed runs (Keeping backups useful)
