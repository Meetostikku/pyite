# Has anything changed? File integrity, immutable files and secure deletion

## Introduction

**What file integrity checking is, and the problem it solves.** An intruder who gets root on a server usually changes something: a program replaced with a version that hides them, a new account in a configuration file, a startup script that brings them back after a reboot. File integrity checking catches those changes the plain way. While the system is still known to be good, you record a fingerprint of every file that matters. Later, you compute the fingerprints again and compare. Anything that differs is a change, and a person decides whether it was expected.

**Where it came from.** The idea became a widely used tool in 1992. Gene Kim and Eugene Spafford at Purdue University wrote Tripwire after repeated break-ins on the Internet, when administrators struggled to find every back door an intruder had left behind. They released it on November 2 of that year ([Kim and Spafford, 1995, §1](http://ftp.cerias.purdue.edu/pub/papers/gene-kim/Tripwire.pdf)). Another paper of theirs pictures an administrator with 50 computers after a break-in, wondering how she can tell which files were altered without restoring every machine from backups ([Kim and Spafford, Experiences with Tripwire, §2.1](https://www.cerias.purdue.edu/assets/pdf/bibtex_archive/94-03.pdf)).

The Advanced Intrusion Detection Environment (AIDE), this lesson's main tool, follows Tripwire. Much of what follows was already argued out in Kim and Spafford's papers.

**Where this lesson fits.** This is a reading because its ideas are about time and hardware. A file integrity baseline is only useful when it was taken months before the incident, and secure deletion depends on what a disk does underneath the file system. A short lab can show neither, so you read the method here and run the commands on your own Debian or Red Hat Enterprise Linux (RHEL) machine. This lesson is the course's main lesson on AIDE, a file integrity checker; the Cybersecurity modules link here for it. It follows the SELinux lessons in the module that `hardening-primer` opens, and comes before `hardening-troubleshooting`.

## Before you start

Read `hardening-primer` first: it explains what hardening a server means and why you limit what an intruder can reach. This lesson asks the next question: if someone did get in, how would you know what they touched? `pkg-rpm-rpm` and `pkg-debian-dpkg` show a package manager's verify check on a real server, and this lesson builds on them.

You should also know two things about Linux files: who may read or change a file is set by its owner, group and permission bits, and root (the administrator account) skips those bits.

## The big picture

Three tools check integrity at different depths. The package manager already holds a fingerprint of every file it installed, so `rpm -V` and `dpkg --verify` are a free first check. AIDE covers any file you choose, with your own rules. Both are only as trustworthy as the place their records live.

Integrity checking finds a change after it has happened. It doesn't stop the intruder, and it can't tell you who did it or how. What it gives you is a short, reliable list of what is different, at the moment when you trust nothing else on the machine.

```mermaid
flowchart LR
  A[Known-good system] -->|aide --init| B[Baseline database]
  B -->|copy| C[Read-only or remote store]
  D[System today] -->|aide --check| E{Compare}
  C --> E
  E -->|no differences| F[Nothing to do]
  E -->|differences| G[A person reviews]
  G -->|expected: a patch| H[aide --update, new baseline]
  G -->|unexpected| I[Incident response]
```

The rest of the lesson adds two neighbors. Immutable and append-only attributes stop a file from being changed at all, even by root, until someone removes the attribute. Secure deletion is the opposite problem: making sure data you removed can't come back. Login banners close the lesson because compliance checklists ask for them next to integrity checking.

## Concepts for this lesson

- **Integrity**: a file still holds exactly what it held when you last trusted it.
- **Cryptographic hash**: a short, fixed-size fingerprint computed from a file's contents; any change gives a different fingerprint.
- **Baseline**: the recorded fingerprints and attributes of a system you trust, kept for later comparison.
- **Verify check**: a package manager comparing installed files with what its own database recorded at install time.
- **AIDE database**: AIDE's baseline, one record of chosen attributes for every file its rules select.
- **Selection line**: a line in AIDE's configuration that says which paths to record and which attributes to keep for them.
- **File attribute** (in the `chattr` sense): a flag on a file's **inode** (the file system's record about the file), such as immutable or append-only, separate from the usual read, write and execute permissions.
- **Sanitization**: making data on a storage device unrecoverable, by overwriting, by destroying the keys that encrypt it, or by destroying the device.
- **Login banner**: a message shown before or just after a user logs in.

## Fingerprints: what a hash proves

**The plain idea.** A cryptographic hash is like a fingerprint of a file. Two different files almost never share one, and you can't make a file that matches someone else's fingerprint. So if the fingerprint you take today matches the one you wrote down last year, the file hasn't changed. The analogy stops in one place: a fingerprint is useless if the intruder can also rewrite your notebook of fingerprints. Hold on to that; it decides where a baseline must live.

On Linux, `sha256sum` computes the Secure Hash Algorithm 256-bit (SHA-256) digest of a file, as its manual page puts it, "described in FIPS-180-2" (sha256sum(1)). That is the Federal Information Processing Standard (FIPS) for hash algorithms. The National Institute of Standards and Technology (NIST), which publishes it, has since replaced 180-2: the current edition is FIPS 180-4, which supersedes 180-3 ([FIPS 180-4](https://nvlpubs.nist.gov/nistpubs/FIPS/NIST.FIPS.180-4.pdf)). A hash is computed from every byte, so changing one byte changes the whole result. That makes it a better check than size or modification time, which an intruder can set back to their old values.

The standard is careful about what it promises. It calls these algorithms secure because two things are computationally infeasible: finding a message that fits a given digest, and finding two different messages with the same digest ([FIPS 180-4, front matter, item 3, Explanation](https://nvlpubs.nist.gov/nistpubs/FIPS/NIST.FIPS.180-4.pdf)). Infeasible is not impossible. A digest has a fixed size and files don't, so files that share a digest must exist. The design aims to put finding them out of anyone's reach.

A simpler checksum doesn't have that property, and Tripwire's authors measured the difference. A 16-bit cyclic redundancy check (CRC) is made to catch accidents on a wire. On a workstation of the time, they could alter a login program and find a version with the same 16-bit CRC in 0.42 seconds ([Kim and Spafford, 1995, §2.4.2](http://ftp.cerias.purdue.edu/pub/papers/gene-kim/Tripwire.pdf)). A check that is good against bad luck can be worthless against a person.

Why not Message Digest 5 (MD5)? The GNU coreutils manual says an MD5 digest is fine for catching accidental corruption but "should not be considered secure against malicious tampering", because it is known how to build two files with the same MD5 value. RFC 6151 reaches the same verdict: MD5 is not acceptable where collision resistance is required. AIDE 0.19 marks `md5` and `sha1` as deprecated and offers `sha256`, `sha512` and SHA-3 instead (aide.conf(5)).

It helps to be exact about what broke in MD5. The attack makes two matching files together. Matching a file that already exists, which is what an intruder replacing a program would need, was still very costly by the best method the RFC knew, about 2^123.4 steps ([RFC 6151, §2.2](https://www.rfc-editor.org/rfc/rfc6151.html#section-2.2)).

The lesson's own reasoning for leaving MD5 anyway: a stronger hash costs you almost nothing, and then you never have to work out which of the two cases you are in.

<details class="deeper"><summary>Going deeper: MD5's rise and fall</summary>

MD5 wasn't a foolish choice when these tools were young. It was published in 1992, and Tripwire used it, together with another signature called Snefru, by default ([Kim and Spafford, 1995, §4.4](http://ftp.cerias.purdue.edu/pub/papers/gene-kim/Tripwire.pdf)). The first paper to show two colliding pairs for MD5 was published in 2004, and a 2007 result claimed collisions in 10 seconds or less ([RFC 6151, §2.1](https://www.rfc-editor.org/rfc/rfc6151.html#section-2.1)).

</details>

You can fingerprint a file by hand on any Linux machine:

```text
sha256sum /usr/bin/ssh > /root/ssh.sha256
sha256sum -c /root/ssh.sha256
```

| Part | Meaning |
|---|---|
| `sha256sum /usr/bin/ssh` | prints the file's SHA-256 digest, a space, a mode character (a space for text mode, `*` for binary), then the file name |
| `> /root/ssh.sha256` | saves that line in a file, your one-line baseline |
| `-c FILE` | reads digest lines from `FILE`, recomputes each named file and compares |

With `-c`, sha256sum prints `OK` for each file that matches; `--quiet` hides those lines and `--status` prints nothing and lets the exit status say whether all matched (sha256sum(1)). Doing this for thousands of files by hand doesn't scale, and the saved file sits on the same disk as the program. The next two sections fix both problems.

```quiz
question: "An intruder replaces a program and sets its size and modification time back to the old values. Which check still catches it?"
choices:
  - text: "Comparing the file's size and modification time with last week's listing"
    why: "Both are values the intruder set back on purpose, so they match and the change slips through."
  - text: "Comparing a SHA-256 digest of the file with one recorded last week"
    correct: true
    why: "The digest is computed from the contents; a different program gives a different digest whatever its size and time say."
  - text: "Comparing an MD5 digest, because any hash is equally strong"
    why: "Hashes aren't equally strong. Two files with the same MD5 value can be built together, so MD5 isn't secure against deliberate tampering, even though matching a file that already exists is still very costly."
```

## The package manager's own check

**The plain idea.** When a package is installed, the package manager writes down what each of its files should look like. Asking it to verify is like checking a delivery against the packing slip: it already has the slip, so the check costs nothing to set up. The analogy stops because the slip is kept in the same house as the goods: an intruder with root can edit the package database too.

The RPM Package Manager compares "information about the installed files in the package with information about the files taken from the package metadata" (rpm(8)). It prints one line for each file that differs: nine result characters, an optional attribute marker, then the file name. Each character is one test. A letter means that test failed, `.` means it passed, and `?` means it couldn't be run, for example because the file couldn't be read.

```text
rpm -V tree
rpm -Va
```

| Part | Meaning |
|---|---|
| `-V` | verify mode |
| `tree` | the installed package whose files to check |
| `-a` | all installed packages instead of one name |

The card decodes a real line from `pkg-rpm-rpm`, where someone overwrote the program `/usr/bin/tree`.

```show
title: "One rpm -V line, character by character"
text: "pkg-rpm-rpm printed S.5....T. /usr/bin/tree. Each of the nine positions is one test."
simplifies: "Only this one line is decoded; rpm -V prints one such line for every file that differs."
scene: {type: table, from: "rpm(8) VERIFY and OUTPUT; the line is from pkg-rpm-rpm's run of rpm -V tree"}
tables:
  "S.5....T.  /usr/bin/tree":
    columns: [char, test, this line]
    rows:
      - [S, size, S]
      - [M, mode (permissions and type), "."]
      - ["5", digest of the contents, "5"]
      - [D, device major and minor, "."]
      - [L, symbolic link target, "."]
      - [U, user owner, "."]
      - [G, group owner, "."]
      - [T, modification time, T]
      - [P, capabilities, "."]
  markers:
    columns: [marker, meaning]
    rows:
      - [c, configuration file]
      - [d, documentation file]
      - [g, ghost file]
      - [l, license file]
      - [r, readme file]
simulate:
  - caption: "Position 1 is S: the file's size differs from the size the package recorded."
    mark: {"S.5....T.  /usr/bin/tree": {S: bad}}
  - caption: "Position 3 is 5: the digest of the contents differs. The bytes are not the ones the package shipped."
    mark: {"S.5....T.  /usr/bin/tree": {"5": bad}}
  - caption: "Position 8 is T: the modification time differs too, as you'd expect after a rewrite."
    mark: {"S.5....T.  /usr/bin/tree": {T: bad}}
  - caption: "Every other position is a dot: mode, owner, group, link and capabilities still match the record."
    mark: {"S.5....T.  /usr/bin/tree": {M: ok, D: ok, L: ok, U: ok, G: ok, P: ok}}
  - caption: "No marker follows the characters, so this is not a configuration file. In the same lab, /etc/hosts printed .M....... with c."
    mark: {markers: {c: info}}
  - caption: "Verdict: the program's contents were replaced, with owner and mode left alone. Reinstall the package, then ask who wrote the file."
    mark: {"S.5....T.  /usr/bin/tree": {S: warn, "5": warn, T: warn}}
```

The marker matters when you read a whole system's output. Configuration files (`c`) are meant to be edited, so a changed digest on a file marked `c`, such as `/etc/ssh/sshd_config`, is usually an administrator's change. A `5` on a program in `/usr/bin` with no marker is the line to worry about.

Debian's `dpkg --verify` prints in the same layout, but the dpkg(1) manual says "the only functional check performed is an md5sum verification of the file contents": only position 3 is ever tested, the others are always `?`. A missing file prints as `missing`, and `c` after the characters marks a conffile (a configuration file the administrator is expected to edit). In `pkg-debian-dpkg` a changed program printed `??5??????   /usr/bin/hello`.

```show
title: dpkg --verify on a lab host
text: A throwaway PYITE lab container adds one comment line to /etc/adduser.conf, then asks dpkg to check every installed file.
simplifies: "Only the lines printed are shown; packages with no changes print nothing. The other changed files were already edited when the image was built."
scene:
  type: terminal
  host: "root@container: /"
  prompt: "#"
  from: "throwaway docker run --rm pyite/linux:latest (Debian 13), dpkg --verify"
simulate:
  - caption: "One comment line is added to adduser's configuration file."
    run:
      cmd: echo "# x" >> /etc/adduser.conf
      out: ""
  - caption: "dpkg --verify prints only what differs. The first line is the file just edited: 5 in position 3 (the checksum differs) and c, a conffile."
    run:
      cmd: dpkg --verify
      out: |
        ??5?????? c /etc/adduser.conf
        missing     /var/lib/apt/lists/partial
        ??5?????? c /etc/default/chrony
        ??5?????? c /etc/rsyslog.conf
        ??5?????? c /etc/lvm/lvm.conf
      hl: {"??5?????? c /etc/adduser.conf": warn}
  - caption: "The other lines are configuration files the image changed on purpose and a folder apt cleared. Telling expected changes from unexpected ones is the job of a review, which a baseline tool like AIDE makes possible."
    run:
      hl: {"missing     /var/lib/apt/lists/partial": muted, "/etc/rsyslog.conf": info}
```

```text
dpkg --verify hello
debsums -c
```

| Part | Meaning |
|---|---|
| `--verify hello` | check every file of the package `hello`; with no name, every package |
| `debsums` | an older Debian tool that checks files against the lists in `/var/lib/dpkg/info/*.md5sums` |
| `-c` | report only the names of changed files (implies `-s`, errors only) |

`debsums -a` also checks configuration files, which it skips by default, and `-e` checks only those. Both manuals warn about the limit. dpkg(1) calls its check "only an integrity check" and not a security verification. debsums(1) says it is "of limited use as a security tool" and points to dedicated integrity checkers such as AIDE.

So why have it at all? Because the question it answers comes up far more often than a break-in does. A disk error, an interrupted upgrade, a colleague who edited a packaged file: in each case you want to know which files are not as shipped. The package manager had to record its files anyway, so the answer is there without any planning. A baseline tool needs planning, and on the day you need it, it is too late to start.

<details class="deeper"><summary>Going deeper: why an intruder can fool the verify check</summary>

The records the check compares against live on the same disk: the RPM database, and `/var/lib/dpkg/info/*.md5sums` on Debian. Someone with root can replace a program and then rewrite its record, and the check stays silent. Debian's lists also use MD5, which the previous section showed isn't built to resist deliberate tampering. A verify check is a fast first look, good for "what did an administrator or a bad upgrade change?", and a weak answer to "what did an attacker change?".

</details>

```quiz
question: "rpm -Va reports a changed size, digest and time on /etc/chrony.conf, marked c, and the same on /usr/sbin/sshd, with no marker. Which do you look at first, and why?"
choices:
  - text: "/etc/chrony.conf, because configuration files hold the security settings"
    why: "The c marks a file that administrators are meant to edit; a changed digest there is usually a normal local change."
  - text: "/usr/sbin/sshd, because a program's contents should never differ from the package"
    correct: true
    why: "No marker and a changed digest on a program means its bytes aren't the ones shipped. Nothing normal rewrites a packaged program in place."
  - text: "Neither: both show the same letters, so they mean the same thing"
    why: "The letters match but the marker doesn't. The same change is routine for a configuration file and alarming for a program."
```

## AIDE's rules: what to watch, and how closely

**The plain idea.** AIDE is a checker you configure yourself. Its configuration file is a list of "watch these paths, and remember these things about them". Think of a building inspector's checklist: for the front door you note the lock, the hinges and the paint; for the notice board you only note that it is still there, because its contents change every day. The analogy stops because AIDE doesn't judge anything: it reports every difference its rules allow, and you decide what matters.

Why make you write rules, when "watch everything" would be simpler? Because files on a healthy system change all the time. Tripwire's authors saw that a report full of harmless changes hides the one that matters. They also rejected the easy cure, which is to collect everything and filter the report afterward, because a general filter that removes the noise tends to remove interesting events too. It is better to say, path by path, what counts as an event ([Kim and Spafford, 1995, §2.2](http://ftp.cerias.purdue.edu/pub/papers/gene-kim/Tripwire.pdf)).

That choice puts the work at the start. You pay for it once, when you write the rules, and then a little each time the server gets a new job.

AIDE's configuration has three kinds of lines (aide.conf(5)). Configuration lines set options such as `database_in=`, `database_out=` and `report_url=`. Selection lines choose files. Macro lines start with `@@` and handle variables, conditions and includes, so a distribution can split the configuration into many small files. Debian's package, for example, ships about two hundred files in `aide.conf.d`, mostly one per package.

### Attributes and groups

The letters below look like alphabet soup, so keep one question in mind: what should stay the same about this kind of file? A program should keep its contents, owner and mode. A log should keep its owner and mode, but not its size. Each attribute is one thing you can promise about a file, and AIDE tells you when the promise is broken.

Each selection line ends with the attributes to record. Some come straight from the file's inode, and the hashes come from its contents:

| Attribute | Records |
|---|---|
| `p` | permissions |
| `ftype` | file type |
| `i` | inode number |
| `n` | number of links |
| `l` | where a symbolic link points |
| `u`, `g` | owner and group |
| `s`, `b` | size and block count |
| `m`, `a`, `c` | modification, access and change times |
| `sha256`, `sha512` | content digests |
| `X` | access control lists, SELinux labels, extended attributes, file attributes and capabilities, where compiled in |

A **group** is a named sum of attributes, written with `+` and `-`. AIDE 0.19 predefines several (aide.conf(5)). `R` is `p+ftype+i+l+n+u+g+s+m+c+sha3_256+X`, a full check of a file that should never change. `L` is the same without size, times and hash, for files whose contents change but whose owner and mode shouldn't. `>` is for growing log files: it adds `growing`, which accepts a larger size, later times, and a hash that still matches over the old length. `H` is every hash compiled in, and `E` is empty.

Ready-made groups exist because most files fall into a few kinds. Tripwire already shipped templates for read-only files, log files and growing log files for the same reason ([Kim and Spafford, 1995, §4.2](http://ftp.cerias.purdue.edu/pub/papers/gene-kim/Tripwire.pdf)).

### Selection lines

A selection line is a regular expression, matched from the start of the full path, then optional file types, then attributes. There are four kinds:

| Line | Meaning |
|---|---|
| `/etc R` | regular: record every path that starts with `/etc`, with group `R` |
| `=/etc/ R` | equals: record `/etc` and its direct children, not deeper (it ends in `/`) |
| `!/proc` | negative: leave out matching paths |
| `/ d,f R` | restricted: only directories (`d`) and regular files (`f`) |

For each file, AIDE uses the rules of the deepest matching path, and the first match among them. Here is a small configuration built only from the manual's syntax:

```text
database_in=file:/var/lib/aide/aide.db
database_out=file:/var/lib/aide/aide.db.new
report_url=stdout

Binaries = p+ftype+i+n+u+g+s+m+c+sha256
Full = ftype+p+l+u+g+s+m+c+a+i+b+n+H+X
ActLog = Full+growing+ANF+I

/usr/bin Binaries
/usr/sbin Binaries
/etc R
/var/log/foo\.log$ f ActLog
!/proc
!/sys
```

| Line | What it does |
|---|---|
| `database_in`, `database_out` | where AIDE reads the baseline and writes a new one; here Debian's default paths (aideinit(8)) |
| `report_url=stdout` | print the report to the terminal |
| `Binaries = …` | a group: mode, type, inode, links, owner, size, times and a SHA-256 digest |
| `Full`, `ActLog` | groups from the manual's log example: `ANF` allows new files and `I` follows a file renamed by rotation |
| `/usr/bin Binaries` | every path under `/usr/bin` gets the `Binaries` group |
| `/var/log/foo\.log$ f ActLog` | one log file, regular files only; the `$` stops the rule matching other names |
| `!/proc`, `!/sys` | skip the kernel's virtual file systems, which change all the time |

The `$` matters. The AIDE manual warns that a rule meant for one file but written without `$` also covers any file whose name merely starts the same way, and an intruder can hide there. It also warns that ignoring whole directories "leaves you open for an attack". Check a new configuration with `aide --config-check`, which stops after reading it and reports errors, and with `aide --dry-init`, which walks the file system and prints what each rule selects without writing a database (aide(1)).

```quiz
question: "You want to stop AIDE reporting /var/log/app.log every night, but still notice if someone edits the start of it. What do you change?"
choices:
  - text: "Add !/var/log so AIDE skips the whole log directory"
    why: "That hides every log, including ones an intruder edits or plants. The manual warns that broad ignores leave you open."
  - text: "Give that one file, anchored with $, a group with growing in it"
    correct: true
    why: "growing accepts a log that only grows, and the hash still has to match over the old length, so a rewrite of old lines is still reported."
  - text: "Switch the file's hash from sha256 to md5, which changes less often"
    why: "Any hash changes when the contents change. The algorithm affects tamper resistance, not how noisy a growing file is."
```

## The AIDE cycle: baseline, check, review, update

**The plain idea.** AIDE works like a photograph of a room. You take the first photo when the room is tidy. Later you take a new photo and lay the two side by side. If you moved the sofa yourself, you take a fresh "tidy" photo so tomorrow's comparison starts from the new layout. The analogy stops at who keeps the album: if the burglar can swap the first photo, the comparison proves nothing.

The AIDE manual says to run `aide --init` after the system and its applications are installed and before the machine is connected to a network. That is the moment you trust most. `--init` writes the new database to `database_out`. Before `--check` can use it, you move it to the `database_in` location (aide(1)); `aide --version` prints both default paths. On Debian, `aideinit` does both steps and asks before it replaces an existing database (aideinit(8)).

```text
aide --init
mv /var/lib/aide/aide.db.new /var/lib/aide/aide.db
aide --check
aide --update
```

| Part | Meaning |
|---|---|
| `--init` | record every selected file into `database_out` |
| `mv … aide.db.new … aide.db` | make the new database the baseline; Debian's default paths |
| `--check` | compare the disk with `database_in`; the default command |
| `--update` | check, and also write a new database to `database_out`; the input and output must differ |

It may seem fussy that AIDE writes to one file and reads from another, so that you have to move the database yourself. The gap is useful. Between the new database and the trusted one there is a step that only happens if somebody takes it. The next sections show why that matters.

`--check` ends with an exit status you can script: 1 if new files were reported, 2 for removed files, 4 for changed files, added together (aide(1)). A status of 5 means new and changed files.

```show
title: "The AIDE cycle, from install to the next baseline"
text: "Step through one full turn: a trusted baseline, a change, a check, a person's review, and the update."
simplifies: "One host and one change; the database paths are Debian's defaults, and the report is summarized."
scene:
  type: lanes
  lanes: [{files: files on disk}, {aide: aide}, {db: database}, {you: administrator}]
  slots: [{init: "1 init"}, {store: "2 store"}, {change: "3 a change"}, {check: "4 check"}, {review: "5 review"}, {update: "6 update"}]
  from: "aide(1) and aide.conf(5), AIDE 0.19.1; aideinit(8); the AIDE manual"
simulate:
  - caption: "Freshly installed, not yet on the network: aide --init records every selected file and writes aide.db.new."
    pins: {now: init}
    mark: {files.init: {text: known good, tone: ok}, aide.init: {text: "--init", tone: info}, db.init: {text: aide.db.new, tone: info}}
  - caption: "You move it to aide.db, the database_in path, and keep a copy where this host can't write: read-only media or another server."
    pins: {now: store}
    mark: {db.store: {text: aide.db + offline copy, tone: ok}, you.store: {text: mv, tone: info}}
  - caption: "Weeks later a security update replaces several programs. Their digests, sizes and times change."
    pins: {now: change}
    mark: {files.change: {text: programs replaced, tone: warn}}
  - caption: "The scheduled aide --check compares the disk with aide.db. It reports changed files and exits with status 4."
    pins: {now: check}
    mark: {aide.check: {text: "--check: exit 4", tone: warn}, db.check: {text: read only, tone: muted}}
  - caption: "You compare the changed files with the update's package list. Every change belongs to the patch, so none is unexplained."
    pins: {now: review}
    mark: {you.review: {text: matches the patch, tone: ok}}
  - caption: "aide --update writes a new database; you check it and move it into place by hand. The next check starts from the patched system."
    pins: {now: update}
    mark: {aide.update: {text: "--update", tone: info}, db.update: {text: new baseline, tone: ok}, you.update: {text: replace by hand, tone: info}}
```

### Reading a report

With the default `report_level`, AIDE groups files into added, removed and changed, and summarizes each change in a short string of the form `YlZbpugamcinHAXSECF` (aide.conf(5)). `Y` is the file type, `f` for a regular file or `d` for a directory. `Z` is the size: `=` unchanged, `<` smaller, `>` larger. Every other position is an attribute letter, shown when that attribute changed and `.` when it didn't. `H` is the hashes, `m` the modification time, `p` the permissions, `u` and `g` the owner and group. A new file shows `+` in every position, and a removed one `-`.

So a program with `>` in the size position, `m`, `c` and `H` grew, was written and has new contents: the same story `S.5....T.` told for rpm. At the default level, `changed_attributes`, the report then details the changed attributes of each changed file. `report_level` can be lowered to `summary` or raised to list added and removed files' attributes, and `report_format=json` gives machine-readable output.

### Scheduling, and why the update stays manual

Run the check on a schedule. Debian's `aide-common` package ships a `dailyaidecheck.timer` systemd timer for this. Elsewhere a systemd timer or a cron entry that runs `aide --check` and sends the report to a person does the job; `report_url` can also write to a file or to syslog. `report_quiet=true` keeps a run with no changes silent.

The AIDE manual is firm that replacing the input database "should always be a manual operation". If a script ran `--update` and moved the result into place every night, an intruder's change would be reported once and then become part of the baseline. The person who reviews the report is the one who accepts it.

The manual's author gives a practical middle way. That author runs the update every night, so a fresh database is always ready, but replaces the input database much less often ([AIDE manual, Usage](https://aide.github.io/doc/)). The slow drift of small changes is dealt with, and the decision still belongs to a person.

Tripwire's authors came to the same view in the 1990s: updating the database should not be overly automated, because reviewing it carefully is as important as the report ([Kim and Spafford, 1995, §4.3.3](http://ftp.cerias.purdue.edu/pub/papers/gene-kim/Tripwire.pdf)). Convenience pushes the other way all the time, and this is the one place where the inconvenience is the protection.

### Where the database lives

AIDE can only prove what its database and its own program say. The manual admits that AIDE "can not provide absolute sureness" because an intruder can alter the binary or the database. So it recommends keeping the database, the configuration and the AIDE binary on read-only media, available only during a check, and the configuration off the target machine.

Each item on that list closes a different gap. The database is the obvious one: whoever can rewrite it can make any change look normal. The binary matters because a replaced checker can simply report that all is well. The configuration is the least obvious. An intruder who can read it learns which places AIDE ignores, and that is where they would put their files ([AIDE manual, Usage](https://aide.github.io/doc/)).

Read-only media is a compromise with a history. A printed list would be safe from anyone on the network, but no program can read it. A normal file can be read by a program and rewritten by an intruder. Media that the machine can read but not write gives you both, at the price of an awkward procedure whenever the baseline has to change ([Kim and Spafford, 1995, §2.3](http://ftp.cerias.purdue.edu/pub/papers/gene-kim/Tripwire.pdf)).

Practical forms of that advice: `database_in` can be a `file:` on a mounted read-only device, `stdin` fed from another machine, or an HTTPS URL to a server the host can't write to (aide.conf(5)). A central host can also collect each server's database and compare them with `aide --compare`, which reads `database_in` and `database_new`.

```quiz
question: "A colleague adds a nightly job: aide --update, then move aide.db.new over aide.db, so the reports stop showing old changes. What is wrong with it?"
choices:
  - text: "Nothing: it saves time, and the report still lists each change once"
    why: "Once is not enough if nobody reads that night's report; the change then becomes part of the trusted baseline and is never reported again."
  - text: "It accepts every change, including an intruder's, without a person reviewing it"
    correct: true
    why: "The manual says replacing the input database should always be manual. The review is what turns a difference into a known, accepted change."
  - text: "aide --update can't run unattended, so the job will fail"
    why: "--update runs non-interactively. The problem is not that it fails but that it succeeds without anyone deciding."
```

## Immutable and append-only files

**The plain idea.** Some files should never change on a running server, and some should only ever grow. Linux lets you mark them. An immutable file is like a document in a locked glass case: anyone can read it, nobody can edit, move or throw it away until the case is unlocked. Append-only is like a guest book: you can add a line at the end, but not erase what is there. The analogy stops because root holds the key to the case: these flags slow down a careless change, they don't stop an intruder who has full root.

The flags are file attributes on the inode, set with `chattr` and listed with `lsattr` (chattr(1), lsattr(1)). They are separate from the usual permissions: an immutable file stays immutable even for the superuser, who normally bypasses permission checks.

```text
chattr +i /etc/resolv.conf
chattr +a /var/log/app.log
lsattr /etc/resolv.conf
chattr -i /etc/resolv.conf
```

| Part | Meaning |
|---|---|
| `+i` | add the immutable attribute |
| `+a` | add the append-only attribute: the file "can only be opened in append mode for writing" |
| `lsattr FILE` | list the file's attributes; `-R` recurses into directories, `-d` lists a directory itself |
| `-i` | remove the immutable attribute |

Only "the superuser or a process possessing the `CAP_LINUX_IMMUTABLE` capability" can set or clear `i` and `a` (chattr(1)). A capability is one slice of root's power that a process can hold on its own (capabilities(7)); this one lets a process set the immutable and append-only inode flags.

<details class="deeper"><summary>Going deeper: a system where root can't take the flag off</summary>

You may wonder whether the glass case could have a lock that even root can't open. OpenBSD has one, called the securelevel. In its normal multi-user state, the kernel refuses to remove the system's immutable and append-only flags, and only the first process, init, may lower the level again. Its manual describes the stricter setting above that as a last line of defense, should the superuser account be compromised ([OpenBSD securelevel(7)](https://man.openbsd.org/securelevel.7)).

The price is what you would expect: when you do need to change such a file, you have to leave the normal running state, which on a server means an interruption. On Linux, the plain flag is the friendlier and weaker version. A process can be started without the capability, so a confined service can't clear the flag, but a full root shell can.

</details>

```show
title: chattr +i in a real container
text: Step through setting the immutable flag on a file in a throwaway PYITE lab container, as root, then trying to change and remove it.
simplifies: "The container was started with the CAP_LINUX_IMMUTABLE capability added (docker run --cap-add LINUX_IMMUTABLE); a plain lab container doesn't have it."
scene:
  type: terminal
  host: "root@container: /tmp"
  prompt: "#"
  from: "throwaway docker run --rm --cap-add LINUX_IMMUTABLE pyite/linux:latest, e2fsprogs chattr/lsattr"
simulate:
  - caption: "root makes an empty file f and sets i. lsattr lists the flags as letters: i is set, and e (extents) was already there."
    run:
      cmd: touch f; chattr +i f; lsattr f
      out: "----i---------e------- f"
      hl: {"i": info}
  - caption: "Appending to it fails for root. The kernel checks the flag before the permission bits, so being root doesn't help."
    run:
      cmd: echo hi >> f
      out: "bash: line 1: f: Operation not permitted"
      hl: {"Operation not permitted": bad}
  - caption: "Removing it fails too. Only clearing the flag first, with chattr -i, which needs the same capability, makes the file ordinary again."
    run:
      cmd: rm f
      out: "rm: cannot remove 'f': Operation not permitted"
      hl: {"cannot remove 'f'": bad}
```

```show
title: "What chattr +i stops, even for root"
text: "Root tries ordinary changes on a plain file and on the same file with +i."
simplifies: "Rows are the operations chattr(1) names; the exact error each program prints is left out."
scene: {type: table, from: "chattr(1) for i and a, BUGS AND LIMITATIONS; capabilities(7) CAP_LINUX_IMMUTABLE"}
tables:
  "root against one file":
    columns: [root tries, plain file, "with +i"]
    rows:
      - [open it for writing, allowed, refused]
      - [rename it, allowed, refused]
      - [delete it, allowed, refused]
      - [make a hard link to it, allowed, refused]
      - [change most metadata, allowed, refused]
      - [write through an earlier open, allowed, still allowed]
      - ["chattr -i, then write", allowed, allowed]
simulate:
  - caption: "On a plain file, root may do anything: the superuser bypasses ordinary permission checks."
    mark: {"root against one file": {open it for writing: {plain file: ok}, rename it: {plain file: ok}, delete it: {plain file: ok}}}
  - caption: "With +i the file can't be opened for writing. Root's editor fails like anyone's would."
    mark: {"root against one file": {open it for writing: {"with +i": bad}}}
  - caption: "It can't be renamed, deleted or hard-linked either, so it can't be swapped for another file under the same name."
    mark: {"root against one file": {rename it: {"with +i": bad}, delete it: {"with +i": bad}, make a hard link to it: {"with +i": bad}}}
  - caption: "Most of its metadata is frozen too: changing the mode or owner is refused."
    mark: {"root against one file": {change most metadata: {"with +i": bad}}}
  - caption: "The limit: a program that opened the file for writing before +i was set keeps writing through that open descriptor."
    mark: {"root against one file": {write through an earlier open: {"with +i": warn}}}
  - caption: "And root, holding CAP_LINUX_IMMUTABLE, can simply remove the flag. +i stops accidents and scripts, not a determined root intruder."
    mark: {"root against one file": {"chattr -i, then write": {"with +i": warn}}}
```

Two more limits come from the manuals. Not every file system supports every attribute; `lsattr`'s manual describes ext2, ext3 and ext4, and `chattr(1)` sends you to each file system's own manual. And an immutable file also blocks legitimate change: a package update that needs to replace it fails until someone runs `chattr -i`. Used well, `+a` suits a log that must never be rewritten, and `+i` suits a file a configuration tool keeps rewriting when you want your copy kept.

If you use the flag, write down that you did. The error a colleague sees, "Operation not permitted" for root, doesn't mention attributes, and nothing in a normal file listing shows them. A protection that everyone has forgotten turns into a puzzle for whoever is on duty when an upgrade fails.

<details class="deeper"><summary>Going deeper: how this fits with AIDE</summary>

AIDE can record these flags: the `e2fsattrs` attribute, part of the `X` group, stores them, and `report_ignore_e2fsattrs` lists flags to leave out of the report (aide.conf(5)). That gives you a check on the lock itself: if someone removes `i` from a file you made immutable, the next check reports it, even if they put the contents back.

</details>

```quiz
question: "An intruder has a root shell. You had set chattr +i on /etc/passwd. What does that flag still buy you?"
choices:
  - text: "Full protection: root can't change an immutable file"
    why: "Root holds CAP_LINUX_IMMUTABLE and can run chattr -i first. The flag is a speed bump, not a wall, against full root."
  - text: "A script or tool that doesn't expect the flag fails, and removing it is a change AIDE can record"
    correct: true
    why: "Unaware tools hit an error, and the e2fsattrs attribute lets the integrity check report the flag's removal."
  - text: "Nothing at all: immutable only stops non-root users"
    why: "It stops root too, until root removes the flag; that is what separates it from ordinary permissions."
```

## Secure deletion: why overwriting isn't enough

**The plain idea.** Deleting a file usually removes only its name: the data stays on the disk until something else happens to reuse that space. `shred` tries to fix that by writing over the file's data before deleting it. That is like painting over a message on a wall. The analogy stops because many modern disks and file systems don't paint over the old message: they write the new paint on a fresh piece of wall and leave the old one where it was.

You may hear that a disk needs 35 passes, or many. That advice comes from a 1996 paper about the magnetic disks of its time, and its author has since called it pointless on any drive (see the fold below). NIST agrees: the 2025 revision of its guideline says a multi-pass overwrite is not needed ([NIST Special Publication (SP) 800-88 Rev. 2](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-88r2.pdf)). The question today is no longer how many times you overwrite. It is whether the write lands on the old data at all.

<details class="deeper"><summary>Going deeper: where thirty-five passes came from</summary>

Overwriting many times became folklore that outlived its reason. In 1996 Peter Gutmann, at the University of Auckland, described how traces of overwritten data might be recovered from the magnetic disks of the time, and listed 35 passes to defeat it. The list was that long because it covered every way of encoding data on disks at once. In a later epilogue he wrote that people had come to treat it as a "voodoo incantation", that running all 35 passes is pointless on any drive, and that a few passes of random data are the best you can do on a modern one ([Gutmann, 1996, Epilogue](https://www.cs.auckland.ac.nz/~pgut001/pubs/secure_del.html)).

</details>

`shred` overwrites a file several times, 3 by default (shred(1)), and can then remove it. The GNU coreutils manual states its "crucial assumption": that the file system and hardware overwrite data in place. Its own list of exceptions is long:

- log-structured or journaled file systems that journal data, such as ext3 or ext4 in `data=journal` mode, Btrfs, XFS and ZFS; in ext4's default `data=ordered` mode shred works as usual;
- file systems that keep redundant copies, such as RAID (several disks used as one), and ones that take snapshots;
- copy-on-write file systems: Btrfs, by its own glossary, writes the modified data "to a different (unused) location" instead of overwriting in place;
- compressed file systems and network clients that cache in temporary places;
- backups and mirrors, which may hold copies shred can't reach.

Shredding a whole device avoids the file system problems but not the hardware ones. Solid-state drives (SSDs) spread writes for wear leveling, so "overwritten" blocks may still exist inside the device, and most drives silently map out bad blocks that may hold old data (GNU coreutils manual).

Why would a drive ignore where you asked it to write? Flash memory wears out, and it can't be rewritten in place the way a magnetic disk can. So an SSD keeps a private map between the block numbers your system uses and the real memory cells, and it moves data around to spread the wear. The map makes the drive faster and longer-lived. It also leaves behind copies that your system can't see or reach.

Researchers at the University of California, San Diego tested this in 2011 by taking drives apart and reading the chips directly. None of the methods for overwriting single files worked reliably: between 4% and 75% of the files' contents was still there on the SATA (Serial ATA) SSDs they tested, and between 0.57% and 84.9% on USB drives. Overwriting the whole visible drive twice usually worked, but not always.

The drives' own erase commands worked when the maker had built them correctly, and some makers had not ([Wei and others, 2011, §3](https://www.usenix.org/legacy/event/fast11/tech/full_papers/Wei.pdf)).

```text
shred -n 1 -z -u secrets.txt
```

| Part | Meaning |
|---|---|
| `-n 1` | one overwrite pass instead of 3; the coreutils manual says that for newer devices a single pass should suffice |
| `-z` | add a final pass of zeros to hide the shredding |
| `-u` | deallocate and remove the file after overwriting |
| `secrets.txt` | the file to shred |

### Encryption and key destruction

NIST SP 800-88 Rev. 2 sorts sanitization into three methods. **Clear** uses the device's normal read and write commands, such as overwriting. **Purge** makes recovery infeasible even with advanced laboratory techniques. **Destroy** wrecks the media itself. **Cryptographic erase** is a purge technique that sanitizes the encryption keys, so the encrypted data is left unreadable.

That last one is the practical answer on modern storage. If a disk was encrypted from its first day, every copy the file system or the drive made, journal, snapshot or spare block, was encrypted too. Destroy every copy of the key, and all of them become unreadable at once, with no need to find each one. `storage-reading-encryption` explains full-disk encryption on Linux. The catch is timing: encryption must be there before the data is written; you can't add it afterwards to protect copies already on the disk.

NIST states the same condition for relying on cryptographic erase: no sensitive data may ever have been stored on the device unencrypted ([NIST SP 800-88 Rev. 2, §3.2.2](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-88r2.pdf)).

Two more cautions follow from the idea itself:

- Every copy of the key has to go. NIST says cryptographic erase should not be trusted on media that have been backed up or escrowed (a copy left with someone else), unless you are confident about how the keys were stored and managed elsewhere.
- The scrambled data is still there, so if it must stay secret for decades, you are betting that nobody breaks the cipher in that time. For such data the guideline says key destruction may not be acceptable.

Why three methods rather than one best one? Because they trade certainty against what is left afterward. Clear guards against ordinary recovery tools and keeps the device usable. Purge is meant to hold against a laboratory and may still leave a working device. Destroy is for when nobody will use it again ([NIST SP 800-88 Rev. 2, §3.1](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-88r2.pdf)).

```quiz
question: "A laptop with an SSD and an ext4 root file system held a customer's export file. Which is the most reliable way to make that data unrecoverable before the laptop is reused?"
choices:
  - text: "shred -n 3 -u the export file, since ext4 is in data=ordered mode by default"
    why: "ext4 is fine, but the SSD's wear leveling may keep old copies of those blocks that no overwrite reaches."
  - text: "rm the file and fill the free space with zeros"
    why: "Zeros go through the same drive, which may still write them to fresh blocks and keep the old ones."
  - text: "If the disk was encrypted from the start, destroy its keys; if not, purge or destroy the drive per SP 800-88"
    correct: true
    why: "Cryptographic erase makes every copy unreadable at once; without encryption, only a purge or physical destruction covers the copies the drive kept."
```

## Login banners

**The plain idea.** A login banner is the sign on the door: "authorized users only". It doesn't stop anyone, but compliance baselines ask for it, and the reading on Security Technical Implementation Guides (STIGs), `compliance-reading-stigs`, notes that rules cover the login banner.

So what is it for? The value is legal and human rather than technical. NIST's catalog of security controls asks for a notice before access that says, among other things, that use may be monitored and that using the system means consenting to it. It also tells organizations to have their lawyers review the wording ([NIST SP 800-53 Rev. 5, AC-8, at CSF Tools](https://csf.tools/reference/nist-sp-800-53/r5/ac/ac-8/)).

The control doesn't say what the legal effect is. The lesson's own reasoning is that such a notice puts on record that users were told, and a lawyer should confirm what that is worth where you work.

Linux has three places for a banner, each shown at a different moment.

| File | Shown | By |
|---|---|---|
| `/etc/issue` | before the login prompt on a local console | the getty program, such as agetty; files in `/etc/issue.d` with a `.issue` name are printed after it (issue(5), agetty(8)) |
| `/etc/issue.net` | before authentication over the network, if configured | sshd only when `Banner` names it; by default sshd shows no banner (sshd_config(5)) |
| `/etc/motd` | after a successful login, just before the shell starts | login(1); sshd too while `PrintMotd` is `yes`, its default (motd(5), sshd_config(5)) |

The difference matters for wording. A legal warning belongs in a banner shown **before** login, so a user sees it before they use the system; `/etc/motd` arrives too late for that. `/etc/issue` may contain escapes that agetty fills in, such as `\n` for the hostname and `\l` for the terminal line, a feature of the getty program (issue(5)); sshd sends the contents of the file `Banner` names (sshd_config(5)), so write the network banner as plain text. `baseline-network-devices` sets `Banner /etc/issue.net` as part of a hardening baseline.

## What goes wrong and how you'd see it

**Reports nobody reads.** The most common failure is noise. Log files, caches, spool directories and anything under `/var` change every day. If AIDE watches them with `R`, every report is long, people stop reading, and a real change hides among a hundred expected ones. You'd see the same files in every night's report. Fix the rules, not the reader: give growing logs a group with `growing`, give rotated logs the manual's rotation groups, and anchor single-file rules with `$` instead of ignoring whole directories.

**The database nobody updated.** After a patch, dozens of programs legitimately change. If nobody reviews and accepts them with `--update`, every later report repeats them, and the report that would show an intruder's change looks like every other one. You'd see a check that has exited with status 4 for weeks, listing the same packaged files. The habit to build is: patch, check, compare the changes with the update's file list, update, replace the database by hand.

An honest report often turns out to be about your own team. Tripwire's authors collected reports of at least seven cases of caught intruders, but also dozens of stories from sites using it to enforce policy, in which administrators had found hundreds of changed programs, only to learn that another person with system-level access had changed them without following local notification policy ([Kim and Spafford, Experiences with Tripwire, §4.1](https://www.cerias.purdue.edu/assets/pdf/bibtex_archive/94-03.pdf)). That isn't wasted effort. A team that can explain every line of the report will notice the line nobody can explain.

**A baseline taken too late.** A database initialized on a server that was already compromised records the intruder's files as normal. That is why the manual says to initialize before the machine joins a network. If you inherit a running server, start from the package manager: `rpm -Va` or `dpkg --verify` compare against records the packages brought, which at least separates packaged programs from the rest.

**A database the intruder could reach.** If `aide.db` sits only on the server it describes, a careful intruder rewrites it after their changes, and checks come back clean. You wouldn't see anything, which is the danger. Keep a copy off the host and, now and then, check against that copy instead of the local one.

**False comfort from shred and immutable flags.** `shred` reports no problem on a copy-on-write file system or an SSD even when copies remain, since it makes no attempt to detect them (GNU coreutils manual). A `chattr +i` file can still be changed by a program that held it open before the flag was set.

```quiz
question: "Every night for a month, aide --check has exited with status 4 and listed the same 60 files under /usr/lib and /usr/bin. What is the most likely cause, and the fix?"
choices:
  - text: "An intruder is changing the same files every night; isolate the server"
    why: "Possible, but the same unchanging list after a month fits a one-time change better. Check it against package history before you escalate."
  - text: "A patch was installed and the database never updated; review the changes against the patch, then run --update and replace the database"
    correct: true
    why: "Accepted changes reappear until the baseline moves. Reviewing them against the update's files, then updating by hand, makes the next report quiet again."
  - text: "AIDE's hash is too sensitive; switch the rules to L so contents aren't checked"
    why: "That would stop the noise by no longer watching program contents, the one thing an integrity check is for."
```

## Summary

- An integrity check compares fingerprints taken now with fingerprints taken while the system was trusted. It finds a change after it happened; it doesn't stop it or say who made it.
- A cryptographic hash is made to resist deliberate forgery; a simple checksum only catches accidents, and MD5 no longer resists two matching files being built together.
- The package manager's verify check needs no planning, but its records live on the same disk, where an intruder with root can rewrite them.
- AIDE watches the paths you choose, for the attributes you choose. Good rules keep the report short enough to be read.
- The AIDE cycle is baseline, check, review, update. A person reviews each change before the new database becomes the baseline.
- A baseline proves something only if the intruder couldn't change the database, the configuration or the checker itself.
- Immutable and append-only flags stop careless changes, even by root, until root removes the flag.
- Overwriting a file may miss copies kept by the file system or the drive; a disk encrypted from its first day can be made unreadable by destroying every copy of the key.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Cryptographic hash | A fixed-size fingerprint of a file's contents; any change gives a different one | Fingerprints: what a hash proves |
| Baseline | The recorded fingerprints and attributes of a system you trust | Concepts for this lesson |
| Verify check | A package manager comparing installed files with its own records | The package manager's own check |
| Attribute (AIDE) | One thing to record about a file, such as its owner, size or hash | Attributes and groups |
| Group (AIDE) | A named sum of attributes | Attributes and groups |
| Selection line | A rule saying which paths to record, and which attributes to keep for them | Selection lines |
| Immutable | A flag that stops a file from being changed, moved or removed until it is cleared | Immutable and append-only files |
| Append-only | A flag that lets a file be written only by adding to it | Immutable and append-only files |
| Sanitization | Making the data on a storage device unrecoverable | Encryption and key destruction |
| Cryptographic erase | Sanitizing the encryption keys, so that the encrypted data is left unreadable | Encryption and key destruction |
| Login banner | A message shown before or just after a user logs in | Login banners |

## Check your understanding

1. A server's `rpm -Va` output is clean, but you suspect an intruder had root last week. Why isn't the clean output enough, and what would you check instead?

   <details class="deeper"><summary>Answer</summary>

   The RPM database is on the same disk, so a root intruder could have rewritten the records along with the files. Compare against a baseline the host couldn't change: an AIDE database kept on read-only media or another server, or digests from a known-good copy of the packages.

   </details>

2. You are writing AIDE rules for a new web server. How do you decide between `R`, `L` and a group with `growing` for a given path?

   <details class="deeper"><summary>Answer</summary>

   Ask what normally changes. A file that should never change (programs, most of `/etc`) gets `R`, a full check with a hash. A file whose contents change but whose owner and mode shouldn't gets `L`. A log that only grows gets a group with `growing`, so growth is accepted but rewriting old lines is still caught. Use `aide --dry-init` to see what each rule selects.

   </details>

3. Why does the AIDE manual insist that replacing the database is a manual step, and what does a person do in that step?

   <details class="deeper"><summary>Answer</summary>

   An automatic replacement would accept an intruder's change into the baseline after one report. The person reads the report, matches each change to something known, such as a package update or a configuration change, and only then moves the new database into place.

   </details>

4. A colleague says `chattr +i` on the AIDE binary and database makes the integrity check tamper-proof. What do you tell them?

   <details class="deeper"><summary>Answer</summary>

   It helps against careless changes, but root holds `CAP_LINUX_IMMUTABLE` and can remove the flag, then change the files. The manual's advice is stronger: keep the database, configuration and binary on read-only media or another machine that the host can't write.

   </details>

5. A team plans to retire a server's SSD by running `shred` on the files that held customer data. What would you recommend instead, and why?

   <details class="deeper"><summary>Answer</summary>

   shred assumes data is overwritten in place, which wear leveling, journals, snapshots and copy-on-write break. If the drive was encrypted from the start, destroy the keys (cryptographic erase, a purge method in SP 800-88); otherwise purge the whole device or destroy it.

   </details>

## Where you'll see this

- `hardening-primer`: the module's view of hardening, which this lesson's integrity checks back up.
- `pkg-rpm-rpm`: `rpm -V` finds an overwritten program, and `dnf reinstall` repairs it.
- `pkg-debian-dpkg`: `dpkg --verify` finds a changed file on Debian, and `apt reinstall` repairs it.
- `hardening-mac` and `hardening-reading-selinux`: mandatory access control, which limits what a compromised service can change in the first place.
- `storage-reading-encryption`: full-disk encryption, the base that makes cryptographic erase possible.
- `logs-reading-audit`: the audit system, which records who changed a file, the question an integrity report raises.
- `baseline-primer` and `baseline-scan`: scanning a server against a written baseline such as a STIG.
- `baseline-network-devices`: an SSH login banner set from `/etc/issue.net` as part of a baseline.
- `compliance-reading-stigs` and `compliance-reading-nist-controls`: where integrity checking and login banners come from as requirements, including the System and Information Integrity family.

## Reference

- [AIDE manual](https://aide.github.io/doc/): initialize before the network, check, update cycle, database replacement always manual, read-only media for database, configuration and binary, limits of sureness, the `$` and broad-ignore warnings, `--compare` on a central host (The big picture; AIDE's rules; The AIDE cycle; What goes wrong)
- [aide(1), AIDE 0.19.1](https://manpages.debian.org/trixie/aide/aide.1.en.html): `--init`, `--check`, `--update`, `--compare`, `--dry-init`, `--config-check`, exit status bits 1, 2 and 4, defaults shown by `--version` (AIDE's rules; The AIDE cycle)
- [aide.conf(5), AIDE 0.19.1](https://manpages.debian.org/trixie/aide/aide.conf.5.en.html): line types, selection lines, attributes, groups `R`, `L`, `>`, `H`, `X`, `E`, `growing`, `ANF`, `I`, log rotation example, `database_in` URL forms, `report_level`, `report_quiet`, `report_format`, the change summary string, `e2fsattrs`, deprecated `md5` and `sha1` (Fingerprints; AIDE's rules; The AIDE cycle; Immutable files)
- [aideinit(8)](https://manpages.debian.org/trixie/aide-common/aideinit.8.en.html): Debian's default `/var/lib/aide/aide.db` and `aide.db.new`, the prompt before replacing (AIDE's rules; The AIDE cycle)
- [Debian package aide-common, file list](https://packages.debian.org/trixie/all/aide-common/filelist): `dailyaidecheck.timer`, the `aide.conf.d` directory (AIDE's rules; The AIDE cycle)
- [sha256sum(1)](https://man7.org/linux/man-pages/man1/sha256sum.1.html): SHA-256 per FIPS 180-2 (as the page says; superseded by 180-4), `-c`, `--quiet`, `--status`, the line format (Fingerprints)
- [GNU coreutils manual, md5sum invocation](https://www.gnu.org/software/coreutils/manual/html_node/md5sum-invocation.html): MD5 fine for accidental corruption, not secure against malicious tampering (Fingerprints)
- [RFC 6151, Updated Security Considerations for MD5](https://www.rfc-editor.org/rfc/rfc6151.html): MD5 not acceptable where collision resistance is required (Fingerprints)
- [rpm(8)](https://man7.org/linux/man-pages/man8/rpm.8.html): verify mode, the nine result characters `S M 5 D L U G T P`, `.` and `?`, the markers `c d g l r` (The package manager's own check)
- [dpkg(1)](https://man7.org/linux/man-pages/man1/dpkg.1.html): `--verify`, only the md5sum check is functional, the `missing` line and `c` marker, "only an integrity check" (The package manager's own check)
- [debsums(1)](https://manpages.debian.org/trixie/debsums/debsums.1.en.html): checks against `/var/lib/dpkg/info/*.md5sums`, `-a`, `-e`, `-c`, `-s`, limited use as a security tool, points to AIDE (The package manager's own check)
- [chattr(1)](https://man7.org/linux/man-pages/man1/chattr.1.html): the `a` and `i` attributes, who can set them, existing descriptors keep writing, file system support (Immutable files; What goes wrong)
- [lsattr(1)](https://man7.org/linux/man-pages/man1/lsattr.1.html): listing attributes, `-R`, `-d`, ext2, ext3 and ext4 (Immutable files)
- [capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html): `CAP_LINUX_IMMUTABLE` sets the append and immutable inode flags (Immutable files)
- [shred(1)](https://man7.org/linux/man-pages/man1/shred.1.html): 3 passes by default, `-n`, `-z`, `-u`, the in-place assumption, backups and mirrors (Secure deletion)
- [GNU coreutils manual, shred invocation](https://www.gnu.org/software/coreutils/manual/html_node/shred-invocation.html): the file systems where shred is ineffective, ext3 and ext4 journal modes, SSD wear leveling, bad blocks, one pass for newer devices, no attempt to detect these problems (Secure deletion; What goes wrong)
- [Btrfs documentation, Glossary](https://btrfs.readthedocs.io/en/latest/Glossary.html): copy-on-write writes modified data to a different location (Secure deletion)
- [NIST SP 800-88 Rev. 2, Guidelines for Media Sanitization](https://csrc.nist.gov/pubs/sp/800/88/r2/final) and the NIST glossary entries for [clear](https://csrc.nist.gov/glossary/term/clear), [purge](https://csrc.nist.gov/glossary/term/purge), [destroy](https://csrc.nist.gov/glossary/term/destroy) and [cryptographic erase](https://csrc.nist.gov/glossary/term/cryptographic_erase): the three methods and key sanitization (Secure deletion)
- [issue(5)](https://man7.org/linux/man-pages/man5/issue.5.html) and [agetty(8)](https://man7.org/linux/man-pages/man8/agetty.8.html): `/etc/issue` before the login prompt, `/etc/issue.d`, escapes such as `\n` and `\l` (Login banners)
- [motd(5)](https://man7.org/linux/man-pages/man5/motd.5.html): shown by login after a successful login, before the shell (Login banners)
- [sshd_config(5)](https://man7.org/linux/man-pages/man5/sshd_config.5.html): `Banner` sent before authentication, none by default, `PrintMotd` default yes (Login banners)
- [The Design and Implementation of Tripwire: A File System Integrity Checker](http://ftp.cerias.purdue.edu/pub/papers/gene-kim/Tripwire.pdf), Gene H. Kim and Eugene H. Spafford, Purdue University, 1995 version: the release date and motive, why reports must be small, read-only databases, the CRC measurement, templates, careful updates (Introduction; Fingerprints; AIDE's rules; The AIDE cycle)
- [Experiences with Tripwire: Using Integrity Checkers for Intrusion Detection](https://www.cerias.purdue.edu/assets/pdf/bibtex_archive/94-03.pdf), Gene H. Kim and Eugene H. Spafford, Purdue University: the administrator with 50 computers, and what sites found with it (Introduction; What goes wrong)
- [FIPS 180-4, Secure Hash Standard](https://nvlpubs.nist.gov/nistpubs/FIPS/NIST.FIPS.180-4.pdf): the two properties that make a hash secure (Fingerprints)
- [RFC 6151, §2.1 and §2.2](https://www.rfc-editor.org/rfc/rfc6151.html#section-2): the history of MD5 collisions, and what remains hard (Fingerprints)
- [OpenBSD securelevel(7)](https://man.openbsd.org/securelevel.7): a kernel that refuses to clear immutable flags in multi-user mode (Immutable files)
- [Secure Deletion of Data from Magnetic and Solid-State Memory](https://www.cs.auckland.ac.nz/~pgut001/pubs/secure_del.html), Peter Gutmann, USENIX Security Symposium, 1996, with later epilogues: the 35 passes and why not to use them today (Secure deletion)
- [NIST SP 800-88 Rev. 2, full text](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-88r2.pdf), Ramaswamy Chandramouli and Eric A. Hibbard, 2025: multi-pass overwrite is not needed for clear, conditions for cryptographic erase (Secure deletion)
- [Reliably Erasing Data From Flash-Based Solid State Drives](https://www.usenix.org/legacy/event/fast11/tech/full_papers/Wei.pdf), Michael Wei, Laura M. Grupp, Frederick E. Spada and Steven Swanson, USENIX Conference on File and Storage Technologies (FAST), 2011: measured leftovers after overwriting (Secure deletion)
- [NIST SP 800-53 Rev. 5, AC-8 System Use Notification, at CSF Tools](https://csf.tools/reference/nist-sp-800-53/r5/ac/ac-8/): what a login notice should say (Login banners)
