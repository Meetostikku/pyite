# rpm: the package database and package files

## Introduction

**What rpm is.** `rpm`, the program of the RPM Package Manager (RPM), is the lower of the two package layers on Red Hat systems. It installs one package file you give it, and it keeps the RPM database: a record of every installed package and every file it owns. In `pkg-rpm-dnf` you used dnf, the layer on top; `pkg-primer` explains why the work is split in two. This lab asks rpm directly.

**The problem it solves.** Installing is only half of the job. To upgrade or remove a package later,
RPM must know exactly what it put where. *Maximum RPM*, the Red Hat book on the tool, calls the database
and the disk space it takes "the 'price of admission' for the easy package management that RPM provides"
([Bailey, *Maximum RPM*, chapter 6](http://ftp.rpm.org/max-rpm/ch-rpm-verify.html)). The rest of this lab
spends what that price bought: the same records also answer questions nobody had in mind at install time.

Being able to check afterwards that a package was installed correctly was one of the design
goals from the start
([*Maximum RPM*, "RPM Design Goals"](http://ftp.rpm.org/max-rpm/s1-intro-to-rpm-rpm-design-goals.html)).

**Where it came from.** RPM itself came out of a practical need at Red Hat, which had several hundred packages to build for its distribution
([*Maximum RPM*, "RPM Design Goals"](http://ftp.rpm.org/max-rpm/s1-intro-to-rpm-rpm-design-goals.html)).
The project's timeline records releases from September 1995. Of the first commit in the C language, that
November, it says that whether Marc Ewing or Erik Troan made it "is lost in history as the commit was done
as root" ([rpm.org timeline](https://rpm.org/timeline.html)).

**Where this lab fits.** This is the second lab of the *Red Hat packages: dnf and rpm* series, after `pkg-rpm-dnf` and before `pkg-rpm-repositories`. Its Debian counterpart is `pkg-debian-dpkg`.

## Before you start

- `pkg-rpm-dnf`: repositories, transactions, `dnf provides`.
- `pkg-primer`: what a package file of the RPM Package Manager (RPM) holds, and the two layers.

Every command in this lab runs on `srv1`.

## Scenario

`srv1` is back as it was before `acme-report`. Three requests are waiting:

1. Monitoring wants to know which package installed `/usr/bin/ncat`.
2. A colleague reports that `tree` prints nonsense since the server was set up.
3. A supplier sent its inventory agent as a file, `/root/acme-agent-1.4-1.noarch.rpm`, which is in no
   repository.

This lab works one layer down from `dnf`: with `rpm` and the RPM database.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (AlmaLinux 10.3, dnf 4.20, rpm 4.19) | the server you administer | `eth1` `192.168.29.10/24` |
| `repo1` | Linux (AlmaLinux 10.3, nginx, firewalld) | the company package mirror, `http://repo1.lab.example/` | `eth1` `192.168.29.1/24` |

> **What's real here.** `srv1` and `repo1` are containers on the lab's virtual machine, running the real
> AlmaLinux 10 `rpm` and `dnf`. The RPM database, its checks and its answers are exactly those of a real
> server. Two things were staged by `srv1`'s start script:
>
> - **The damage is planted.** The script installed `tree` from a copy of AlmaLinux's package kept in the lab
>   image, then wrote a two-line script over the `tree` program.
> - **The supplier's file was built here.** `acme-agent` is a few lines of shell script, unsigned, as a
>   stand-in for a file a real supplier would send.
>
> The dependency `jq` comes from `repo1`;
> nothing is downloaded from the Internet.

## Concepts for this lab

### The RPM database

Every package installed on `srv1` is a record in the **RPM database**. It lives under
`/usr/lib/sysimage/rpm` (`rpm --eval %_dbpath` prints the path). Each record holds two things:

- the package's **header**, its "packing slip": name, version, description and dependencies;
- for every file the package installed: the path, size, permissions, owner and a checksum of the contents.

`dnf` writes these records through the RPM library; `rpm` reads them. Because the database knows each
file's expected state, it can answer "who owns this?" and "has this changed?" without the network.
`pkg-primer` describes the record; here you query it.

<details class="deeper"><summary>Going deeper: how the database itself has changed</summary>

A ledger that every install depends on had better survive a power cut. For years RPM kept its records in
Berkeley DB, a database library. By the time Fedora 33 was planned, the version in use was no longer maintained by its
authors, the newer one had an incompatible license, and the RPM developers called their own implementation
"notoriously unreliable as it's not transactional", with no way to detect inconsistencies either. Fedora
33 therefore moved to SQLite
([Fedora change: Sqlite Rpmdb](https://fedoraproject.org/wiki/Changes/Sqlite_Rpmdb)).

The location moved too. The records "primarily" describe what is in the /usr directory, so Fedora 36 put
them there. A snapshot of /usr then carries its own matching ledger, and rolling one back rolls back both
([Fedora change: Relocate RPM to /usr](https://fedoraproject.org/wiki/Changes/RelocateRPMToUsr)).

</details>

### Queries: what to ask, about which package

An `rpm` query is `rpm -q` plus two choices (rpm(8), query options). The first picks the packages:

| Selector | Picks | Example |
|---|---|---|
| a name | that installed package | `rpm -q tree` |
| `-a` | all installed packages | `rpm -qa` |
| `-f FILE` | the installed package that owns `FILE` | `rpm -qf /usr/bin/ncat` |
| `-p FILE.rpm` | a package file, installed or not | `rpm -qp acme-agent-1.4-1.noarch.rpm` |

The second picks what to print:

| Option | Prints |
|---|---|
| (nothing) | the full name, `name-version-release.arch` |
| `-i` | information: "name, version, and description" |
| `-l` | the list of files |
| `-R` | what it requires |
| `--qf "…"` | a format of your own, such as `"%{NAME}\n"` |

They combine: `rpm -qil tree`, `rpm -qpR file.rpm`.

### Verify: the disk against the database

Verification is a side benefit of the ledger. *Maximum RPM* explains it as looking in the mirror the other
way round. Normally RPM uses the database to decide what to do to the disk. Turn that around, and the disk
can be checked against the database. If the two disagree, either the database is corrupt or the system has
changed, and the second is much more likely. So RPM gets a powerful check "essentially for free"
([*Maximum RPM*, chapter 6](http://ftp.rpm.org/max-rpm/ch-rpm-verify.html)).

`rpm -V` "compares information about the installed files in the package with information about the files
taken from the package metadata stored in the rpm database" (rpm(8), verify options). For a file that
matches, it prints nothing. For a file that differs, it prints one line with three parts:

1. nine result characters, one per test, always in the order of the table below. A `.` is a test that
   passed; a letter is one that failed;
2. an optional attribute marker, a letter that says what kind of file it is;
3. the path.

| Letter | Means | Typical cause |
|---|---|---|
| `S` | file **S**ize differs | contents replaced |
| `M` | **M**ode differs (permissions and file type) | someone ran `chmod` |
| `5` | digest (checksum) differs | contents changed, even by one byte |
| `D` | **D**evice number mismatch | device files only |
| `L` | read**L**ink path mismatch | a symbolic link points elsewhere |
| `U` / `G` | **U**ser / **G**roup ownership differs | someone ran `chown` |
| `T` | m**T**ime (the time the file was last modified) differs | the file was written |
| `P` | ca**P**abilities differ | `setcap` |

The markers are `c` configuration, `d` documentation, `g` ghost (a file the package lists but doesn't contain), `l` license and `r` readme (rpm(8)). Read
the marker first. A changed **configuration** file is usually someone's legitimate edit; a changed program
is not.

The configuration marker does more than explain a line. It tells RPM to track the file for local changes,
so that your edit isn't thrown away. When such a package is removed, an edited file is saved under a new
name instead of deleted.

The packager can also ask that your edited file stay in place on an update, with
the new version saved beside it for you to compare
([rpm-spec(5)](https://rpm-software-management.github.io/rpm/man/rpm-spec.5)).

Unlike dpkg on Debian, RPM
doesn't stop and ask; the manual describes only the saved copies. The lesson's own reading: nothing
interrupts an unattended update, and it is up to you to look for the saved files afterwards.

### rpm -i against dnf install

Why would anyone build an installer that gives up when something is missing? Because fetching is a
different job. RPM's part is one package on one machine: unpack it, record it, and refuse if its needs
aren't met. Finding and downloading the rest needs a list of repositories, a network and a way to choose.

Yum, the ancestor of dnf, was written to add that part. Its documentation sells it as the way out of
"dependency hell", where you "track down and install by hand" everything a package needs
([Brown, Yum HOWTO](https://webhome.phy.duke.edu/~rgb/General/yum_HOWTO/yum_HOWTO/yum_HOWTO-1.html)).

Both commands can install a package file. They differ in what happens when the file needs something that
isn't installed:

- `rpm -i FILE.rpm` installs that one file. If it requires something missing, `rpm` stops with `Failed
  dependencies`. It has no repositories to look in.
- `dnf install ./FILE.rpm` treats the file as one more package in a transaction (dnf(8), install examples:
  "Install a local rpm file"). So it fetches what the file requires from the repositories, like any other
  dependency.

## Part 1 — Asking the RPM database

### The idea

`dnf provides` (`pkg-rpm-dnf`) asks the repositories. `rpm -qf` asks the RPM database, which only knows
what is installed. It answers at once, even with the network down. It can find the owner of a file because
each record lists its files. A file no package installed, such as one you made yourself, has no owner at
all, and that is an answer too.

### See it

Start with a count and one record:

```bash on:srv1
rpm -qa | wc -l
rpm -qa 'nmap*'
rpm -qi nmap-ncat
```

| Command | What it asks |
|---|---|
| `rpm -qa \| wc -l` | list all installed packages, one per line, and count the lines (`wc -l`) |
| `rpm -qa 'nmap*'` | only the installed packages whose name matches `nmap*`; the quotes keep the shell from expanding `*` itself |
| `rpm -qi nmap-ncat` | the information in one package's header |

```text
245
nmap-ncat-7.92-5.el10.aarch64
Name        : nmap-ncat
Epoch       : 4
Version     : 7.92
Release     : 5.el10
Architecture: aarch64
Install Date: Tue Dec 15 16:38:02 2026
…
Signature   :
              RSA/SHA256, Wed Dec  3 05:42:27 2025, Key ID dee5c11cc2a1e572
…
Packager    : AlmaLinux Packaging Team <packager@almalinux.org>
Vendor      : AlmaLinux
URL         : http://nmap.org/
Summary     : Nmap's Netcat replacement
…
```

`srv1` has 245 packages installed, and one of them matches `nmap*`. In the record:

- **Epoch 4** is a number that outranks the version when `rpm` compares two releases; `pkg-primer` explains
  why it exists.
- **Install Date** is when the lab image installed it.
- **Signature** names the signing method, when the package was signed, and the key. `Key ID
  dee5c11cc2a1e572` ends in `c2a1e572`, the version of the `gpg-pubkey-c2a1e572` entry you listed in
  `pkg-rpm-dnf`. So AlmaLinux's key signed this package.
- The last four lines say who built it, for whom, where the project lives on the web (its Uniform Resource
  Locator, URL), and what it is in one line.

**Predict.** Which package owns `/usr/bin/ls`, and which owns `/root/report.json`?

**Task 1.** Find which package installed `/usr/bin/ncat`, and write its name only, without the version, to
`/root/answers/owner`. You're done when the file holds one word:

```bash on:srv1
rpm -ql nmap-ncat | head -3
rpm -qf /usr/bin/ncat
rpm -qf --qf "%{NAME}\n" /usr/bin/ncat > /root/answers/owner
cat /root/answers/owner
rpm -qf /etc/hosts /usr/bin/ls /root/report.json
```

| Command | What it does |
|---|---|
| `rpm -ql nmap-ncat \| head -3` | list the package's files, and show the first three |
| `rpm -qf /usr/bin/ncat` | which installed package owns this file? |
| `rpm -qf --qf "%{NAME}\n" …` | the same question, printing only the owner's name; `>` writes it into the answer file |
| `rpm -qf FILE FILE FILE` | ask about several files at once; one answer line each |

```text
/usr/bin/nc
/usr/bin/ncat
/usr/lib/.build-id
nmap-ncat-7.92-5.el10.aarch64
nmap-ncat
setup-2.14.5-7.el10.noarch
coreutils-single-9.5-14.el10_3.aarch64
file /root/report.json is not owned by any package
```

Line by line: the package's first three entries (two commands and a directory it also owns); the owner of
`/usr/bin/ncat` as a full name; the same as a bare name, read back from the answer file; then one line for
each of the three files you asked about.

### What happened

`rpm -ql` and `rpm -qf` are the same records read in two directions: package to files, and file to package.
`--qf "%{NAME}\n"` printed one field of the header. `%{VERSION}`, `%{RELEASE}` and `%{SUMMARY}` work the same
way; you used them on `gpg-pubkey` in `pkg-rpm-dnf`.

`/etc/hosts` belongs to `setup`, the package that lays down the system's basic files. `/usr/bin/ls` belongs
to `coreutils-single`. You wrote `/root/report.json` in the last lab, so no record lists it. That is worth
knowing: a file outside the database is invisible to `rpm -V`, and `dnf history undo` didn't remove it.

```show
title: "rpm -qf: from a path to its package"
text: "Step through rpm asking srv1's RPM database in both directions. Nothing crosses the link to repo1."
simplifies: "Three of srv1's 245 packages are shown, each with the files asked about; the architecture (aarch64, noarch) is left off every package name. The real database lists every file of every package."
scene: {type: table, from: "pkg-rpm-rpm, rpm 4.19 on AlmaLinux 10.3 (this workbook's output)"}
tables:
  "srv1: RPM database":
    columns: [package, owns]
    rows:
      - [nmap-ncat-7.92-5.el10, "/usr/bin/ncat, …"]
      - [setup-2.14.5-7.el10, "/etc/hosts, …"]
      - [coreutils-single-9.5-14.el10_3, "/usr/bin/ls, …"]
  "rpm prints":
    columns: [asked, answer]
    rows: []
simulate:
  - caption: "rpm -ql nmap-ncat reads one record forwards: the files the package installed."
    tables: {"rpm prints": {set: [[rpm -ql nmap-ncat, "/usr/bin/nc, …"]]}}
    mark: {"srv1: RPM database": {nmap-ncat-7.92-5.el10: info}}
  - caption: "rpm -qf /usr/bin/ncat reads the same records the other way: from a path to the package that lists it."
    tables: {"rpm prints": {set: [[/usr/bin/ncat, nmap-ncat-7.92-5.el10]]}}
    mark: {"srv1: RPM database": {nmap-ncat-7.92-5.el10: ok}, "rpm prints": {/usr/bin/ncat: ok}}
  - caption: "Several paths at once: one answer line each. /etc/hosts is setup's, /usr/bin/ls coreutils-single's."
    tables: {"rpm prints": {set: [[/etc/hosts, setup-2.14.5-7.el10], [/usr/bin/ls, coreutils-single-9.5-14.el10_3]]}}
    mark: {"srv1: RPM database": {setup-2.14.5-7.el10: ok, coreutils-single-9.5-14.el10_3: ok}}
  - caption: "You made /root/report.json yourself, so no record lists it: not owned by any package."
    tables: {"rpm prints": {set: [[/root/report.json, not owned by any package]]}}
    mark: {"rpm prints": {/root/report.json: bad}}
```

```quiz
question: "On another server, `rpm -qf /usr/local/bin/backup.sh` says the file is not owned by any package. What does that tell you?"
choices:
  - text: "Someone put the file there by hand or with a script; no package record lists it"
    correct: true
    why: "rpm -qf answers from the records of installed packages; a file nobody packaged has no owner."
  - text: "The package that installed it was removed, but its files stay owned"
    why: "Removing a package removes its record; rpm would no longer list it as the owner of anything."
  - text: "rpm must ask the repositories first"
    why: "rpm -qf only reads the local RPM database; dnf provides is the one that searches repositories."
```

## Part 2 — What changed on disk

### The idea

`tree` prints `this is not tree`. Someone, or something, replaced the program. You could guess. Or you can
ask the database what each file of `tree` should look like, and compare. `rpm -V` compares size, digest,
permissions, type, owner and group (rpm(8)), and tells you which differ.

The repair is to put the package's own copy back. `dnf reinstall` installs the same version again, from a
repository, over the damaged one (dnf(8), `reinstall`).

### See it

```bash on:srv1
tree -L 1 /etc | tail -1
rpm -V tree
rpm -V setup
```

`tree -L 1 /etc` should draw `/etc` one level deep; `tail -1` keeps only its last line, a count of
directories and files. `rpm -V NAME` verifies every file of the installed package `NAME`.

```text
this is not tree
S.5....T.    /usr/bin/tree
.M.......  c /etc/hosts
```

Read the two `rpm -V` lines letter by letter:

| Line | Result characters | Marker | Meaning |
|---|---|---|---|
| `/usr/bin/tree` | `S.5....T.`: **S**ize, digest (**5**) and m**T**ime differ | none | a program, rewritten |
| `/etc/hosts` | `.M.......`: only the **M**ode differs | `c` | a configuration file, `0755` on this server and `0644` in the package |

The first line of the output is the `tree` problem itself: the program prints a message instead of a tree.

<details class="deeper"><summary>Going deeper: why rpm -V shows no S or 5 for /etc/hosts</summary>

`srv1`'s start script rewrote `/etc/hosts`, yet `rpm -V` reports only the mode. A package can tell `rpm`
which tests to skip for a file. `setup` does so for its configuration files, and the RPM database shows it
(measured on this lab):

```text
$ rpm -q --qf "[%{FILENAMES} %{FILEVERIFYFLAGS:hex}\n]" setup | grep /etc/hosts
/etc/hosts ffffffdc
```

Every bit is set except the three that stand for digest, size and mtime (`RPMVERIFY_FILEDIGEST`,
`RPMVERIFY_FILESIZE` and `RPMVERIFY_MTIME` in rpm's `rpmfiles.h`): those tests are skipped for `/etc/hosts`,
because the file is meant to be edited.

</details>

**Predict.** After `dnf reinstall tree`, what will `rpm -V tree` print?

**Task 2.** Repair `tree` so that every one of its files matches its package again. `dnf` shows the
transaction and asks; answer `y`. You're done when `rpm -V tree` prints nothing and `tree` works:

```bash on:srv1
dnf reinstall tree
```

```text
Dependencies resolved.
================================================================================
 Package       Architecture     Version                  Repository        Size
================================================================================
Reinstalling:
 tree          aarch64          2.1.0-8.el10             company           55 k
…
Downloading Packages:
tree-2.1.0-8.el10.aarch64.rpm                    17 MB/s |  55 kB     00:00
…
  Reinstalling     : tree-2.1.0-8.el10.aarch64                              1/2
  Cleanup          : tree-2.1.0-8.el10.aarch64                              2/2
…
Complete!
```

The summary says **Reinstalling**: the same version, `2.1.0-8.el10`, from `company`. One file of 55 kB is
downloaded. Then check the repair:

```bash on:srv1
rpm -V tree; echo "rc=$?"
tree -L 1 /etc | tail -1
```

`$?` is the exit code of the previous command: `0` means success. `rpm -V` prints nothing when every file
matches, so the exit code is the only visible proof.

```text
rc=0
60 directories, 67 files
```

### What happened

`rpm -V` found the damage without the network, from what the database recorded when `tree` was installed.
`dnf reinstall` fetched the same version from `repo1`. The RPM library wrote its files over the damaged
ones (**Reinstalling**), then dropped the old copy's record (**Cleanup**). Now `rpm -V` is silent, the exit
code is `0`, and `tree` prints its real summary line.

```show
title: "rpm -V, then dnf reinstall"
text: "Step through finding and repairing the overwritten /usr/bin/tree."
simplifies: "Three of the tests are shown for one file; rpm -V runs all nine on every file of the package."
tables:
  "srv1: /usr/bin/tree":
    columns: [check, database, disk]
    rows:
      - [size, "134824", "34"]
      - [digest, "97eb3aa9…", "b31f5236…"]
      - [mode, "0755", "0755"]
simulate:
  - caption: "rpm -V tree compares each file of tree with its record. Size, digest and time differ, mode doesn't: S.5....T."
    ports: {srv1:eth1: {text: "S.5....T.", tone: bad}}
  - caption: "dnf reinstall tree builds a transaction to install the same version again. The metadata in its cache is current, so it only fetches the package file."
    send: [{from: srv1, to: repo1, label: "GET tree-2.1.0-8.el10….rpm", color: "#e8590c"}, {from: repo1, to: srv1, label: "200 .rpm", color: "#c2255c", at: 1.2}]
  - caption: "The RPM library checks the signature and writes the package's files again, the program included."
    tables: {"srv1: /usr/bin/tree": {set: [[size, "134824", "134824"], [digest, "97eb3aa9…", "97eb3aa9…"]]}}
  - caption: "rpm -V tree prints nothing and returns 0: every file matches its record. tree is repaired."
    ports: {srv1:eth1: {text: "rpm -V clean", tone: ok}}
```

```show
title: "rpm -V and dnf reinstall, as srv1 prints them"
text: "Step through the same repair at the prompt."
simplifies: "Output trimmed to the lines that matter; dnf's transaction table is left out."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "pkg-rpm-rpm, rpm 4.19 and dnf 4.20 on AlmaLinux 10.3 (this workbook's output)"}
simulate:
  - caption: "tree doesn't draw a tree. rpm -V compares each of its files with the database: size (S), digest (5) and mtime (T) differ."
    run:
      cmd: "tree -L 1 /etc | tail -1; rpm -V tree"
      out: |
        this is not tree
        S.5....T.    /usr/bin/tree
      hl: {"S.5....T.": bad}
  - caption: "setup's /etc/hosts differs only in mode, and the c marks it as a configuration file."
    run: {cmd: rpm -V setup, out: ".M.......  c /etc/hosts", hl: {".M.......  c": warn}}
  - caption: "dnf reinstall fetches the same version from company and writes its files over the damaged ones."
    run:
      cmd: dnf reinstall tree
      out: |
        Reinstalling:
         tree          aarch64          2.1.0-8.el10             company           55 k
        tree-2.1.0-8.el10.aarch64.rpm                    17 MB/s |  55 kB     00:00
          Reinstalling     : tree-2.1.0-8.el10.aarch64                              1/2
          Cleanup          : tree-2.1.0-8.el10.aarch64                              2/2
        Complete!
      hl: {"Reinstalling     : tree-2.1.0-8.el10.aarch64": info}
  - caption: "rpm -V prints nothing and returns 0, and tree draws /etc again."
    run:
      cmd: 'rpm -V tree; echo "rc=$?"; tree -L 1 /etc | tail -1'
      out: |
        rc=0
        60 directories, 67 files
      hl: {"rc=0": ok}
```

Reinstalling has a condition: a repository must still have that exact version. The command "fails if some
of the packages are either not installed or not available" (dnf(8)). A mirror that keeps only the newest
version can't help, and an upgrade would be the repair instead.

`rpm -V` also has a blind spot: it trusts the database. Someone who can rewrite a program as root can
rewrite the database too. So it finds accidents and careless attackers, not careful ones.

```quiz
question: "`rpm -Va` on a server prints `S.5....T.  c /etc/ssh/sshd_config` and `..5....T.    /usr/sbin/sshd`. Which line is the bigger worry?"
choices:
  - text: "The sshd line: a program's contents changed, and programs are not meant to be edited"
    correct: true
    why: "No marker means it is not a configuration file; a changed digest on a program is damage or tampering until proven otherwise."
  - text: "The sshd_config line, because it changed in more ways"
    why: "The c marker says it is a configuration file; an administrator's edit changes size, digest and time, as expected."
  - text: "Neither: T only means the time changed"
    why: "Both lines also have 5: the contents differ from the package, not just the time."
```

## Part 3 — A package file from a supplier

### The idea

The supplier's file is an RPM file like any other. So `rpm -qp` can read its header before you install
anything: what it is, what it contains, what it requires, and whether it is signed.

Then the two ways to install it show the two layers. `rpm -i` installs exactly the file you give it and
nothing else; when the file needs something missing, it stops. `dnf install` with the file's path makes it
part of a transaction, and the solver fetches what the file requires from the repositories.

### See it

```bash on:srv1
cd /root
rpm -qip acme-agent-1.4-1.noarch.rpm
rpm -qpR acme-agent-1.4-1.noarch.rpm
rpm -K acme-agent-1.4-1.noarch.rpm
```

| Command | What it asks |
|---|---|
| `cd /root` | work in the folder where the file is |
| `rpm -qip FILE` | the header information of a package file (`-p`), not of an installed package |
| `rpm -qpR FILE` | what the file requires |
| `rpm -K FILE` | check the file's digests and signatures (`-K` is short for `--checksig`, rpmkeys(8)) |

```text
Name        : acme-agent
Version     : 1.4
Release     : 1
Architecture: noarch
Install Date: (not installed)
…
Signature   : (none)
…
Summary     : Acme inventory agent
…
/usr/bin/sh
jq
rpmlib(CompressedFileNames) <= 3.0.4-1
rpmlib(FileDigests) <= 4.6.0-1
rpmlib(PayloadFilesHavePrefix) <= 4.0-1
rpmlib(PayloadIsZstd) <= 5.4.18-1
acme-agent-1.4-1.noarch.rpm: digests OK
```

Read it in three pieces:

- **The header**: `acme-agent` 1.4, release 1, `noarch`. **Install Date: (not installed)** confirms you are
  reading a file, not a record.
- **The requirements**: a shell and `jq`. The `rpmlib(…)` lines are features of the RPM format that `rpm`
  itself provides.
- **The checks**: `Signature : (none)` and `digests OK` together say the file is intact, because its
  checksums match. But nobody signed it, so nothing says who made it. Keep that in mind for the Security
  lens.

**Predict.** `jq` is not installed (you undid it in `pkg-rpm-dnf`). What will `rpm -i` do?

**Task 3.** Install the agent from `/root/acme-agent-1.4-1.noarch.rpm`. Try `rpm -i` first and read why it
refuses; then install the same file with `dnf`. You're done when `acme-agent` and `jq` are installed and
`acme-agent` runs:

```bash on:srv1
rpm -i /root/acme-agent-1.4-1.noarch.rpm
```

```text
error: Failed dependencies:
	jq is needed by acme-agent-1.4-1.noarch
```

The error names what is missing (`jq`) and who needs it. Now give the same file to `dnf`, read the summary,
and answer `y`:

```bash on:srv1
dnf install /root/acme-agent-1.4-1.noarch.rpm
```

```text
Dependencies resolved.
================================================================================
 Package          Architecture  Version                Repository          Size
================================================================================
Installing:
 acme-agent       noarch        1.4-1                  @commandline       6.6 k
Installing dependencies:
 jq               aarch64       1.7.1-13.el10_3        company            195 k
 oniguruma        aarch64       6.9.9-7.el10           company            214 k

Transaction Summary
================================================================================
Install  3 Packages

Total size: 416 k
Total download size: 409 k
Installed size: 1.2 M
Is this ok [y/N]: y
Downloading Packages:
(1/2): jq-1.7.1-13.el10_3.aarch64.rpm            48 MB/s | 195 kB     00:00
(2/2): oniguruma-6.9.9-7.el10.aarch64.rpm        43 MB/s | 214 kB     00:00
…
Complete!
```

The sizes add up. **Total size** counts all three: 6.6 k + 195 k + 214 k, about 416 k. **Total download
size** counts only the two fetched from `repo1`: 195 k + 214 k = 409 k. Check the result:

```bash on:srv1
rpm -q acme-agent jq && acme-agent
dnf list --installed acme-agent jq
```

`&&` runs `acme-agent` only if `rpm -q` found both packages. `dnf list --installed` lists installed packages
with the repository each came from.

```text
acme-agent-1.4-1.noarch
jq-1.7.1-13.el10_3.aarch64
acme-agent 1.4: "inventory of /etc"
Installed Packages
acme-agent.noarch                 1.4-1                            @@commandline
jq.aarch64                        1.7.1-13.el10_3                  @company
```

### What happened

`rpm -i` checked the file's requirements against the RPM database, found no `jq`, and changed nothing.
`dnf` saw the same requirement and solved it. The summary lists the agent from `@commandline`, meaning the
file you named, and its two dependencies from `company`. `dnf list --installed` keeps that origin:
`@commandline` for the agent, `@company` for `jq`.

```show
title: "rpm -i stops, dnf install fetches"
text: "Step through installing /root/acme-agent-1.4-1.noarch.rpm on srv1, first with rpm, then with dnf."
simplifies: "The metadata dnf reads from its cache, and the signature checks on jq and oniguruma, are not drawn."
tables:
  "srv1: acme-agent's requirements":
    columns: [requires, installed]
    rows:
      - [/usr/bin/sh, "yes (bash)"]
      - [jq, "no"]
simulate:
  - caption: "rpm -i reads the file's header: it requires jq. The RPM database has no jq, and rpm has no repositories to look in. It stops: Failed dependencies."
    ports: {srv1:eth1: {text: "rpm -i: refused", tone: bad}}
  - caption: "dnf install /root/acme-agent-1.4-1.noarch.rpm adds the file to a transaction as @commandline, and finds jq and oniguruma in company's metadata."
    ports: {srv1:eth1: {text: "3 to install", tone: info}}
  - caption: "It fetches only the two dependencies from repo1; the agent itself is already on srv1's disk."
    send: [{from: srv1, to: repo1, label: "GET jq….rpm", color: "#e8590c"}, {from: repo1, to: srv1, label: "200 .rpm", color: "#c2255c", at: 1.2}, {from: srv1, to: repo1, label: "GET oniguruma….rpm", color: "#e8590c", at: 2.2}, {from: repo1, to: srv1, label: "200 .rpm", color: "#c2255c", at: 3.4}]
  - caption: "The RPM library installs oniguruma, jq and acme-agent in one transaction. Every requirement is met, and the agent runs."
    tables: {"srv1: acme-agent's requirements": {set: [[jq, "yes"]]}}
    ports: {srv1:eth1: {text: "installed", tone: ok}}
```

Notice what `dnf` did not do: it installed an unsigned file without a word. For package files given on the
command line, `dnf` checks signatures only if `localpkg_gpgcheck` is on, and its default is off
(dnf.conf(5)).

The question a signature answers is a simple one. *Maximum RPM* puts it as a worry about a downloaded
file: perhaps it was damaged by line noise, "or something more sinister happened to it"
([chapter 7](http://ftp.rpm.org/max-rpm/ch-rpm-checksig.html)). A checksum inside the file catches the
noise, but anyone who alters the package can also recompute the checksum. Only a signature speaks to the
second case.

Defaults here are moving towards strictness. RPM 6.0.0, released on 22 September 2025, enforces signature
checking by default ([rpm.org timeline](https://rpm.org/timeline.html)). This lab runs RPM 4.19, so the
check remains yours to turn on.

```quiz
question: "The supplier's next version requires a package that no enabled repository on srv1 has. What will `dnf install ./acme-agent-1.5-1.noarch.rpm` do?"
choices:
  - text: "Refuse, like rpm -i: it can't solve a requirement nothing provides"
    correct: true
    why: "dnf can only fetch dependencies some enabled repository offers; with none, the transaction can't be built."
  - text: "Install the agent and skip the missing dependency"
    why: "dnf doesn't install a package whose requirements it can't meet; that would leave it broken."
  - text: "Download the dependency from the supplier's website"
    why: "dnf only looks in the repositories configured in /etc/yum.repos.d; it doesn't know the supplier's website."
```

## Summary

- The RPM database holds each package's header and, for every file, its expected size, permissions, owner and checksum.
- A query picks the packages and then what to print. It works from a package to its files and from a file to its owner. You used it to find the owner of the ncat command.
- Verifying compares the disk with the database. A dot is a test that passed, a letter one that failed, and silence means everything matches.
- Read the marker first: a changed configuration file is usually somebody's edit, and a changed program is not.
- You found an overwritten program by its size, checksum and time, and repaired it by reinstalling the same version.
- rpm refuses a package file whose needs aren't met. dnf installs the same file and fetches what it needs from the repositories.
- A checksum shows that a file is intact. Only a signature says who made it, and by default dnf doesn't check the signature of a file you name yourself.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| RPM database | The record of installed packages and the expected state of their files | The RPM database |
| Header | The packing slip: name, version, description and dependencies | The RPM database |
| Selector | The part of a query that picks which packages to ask about | Queries: what to ask, about which package |
| Verify | Compare installed files with what the database recorded | Verify: the disk against the database |
| Digest | A checksum of a file's contents | Verify: the disk against the database |
| Attribute marker | A letter that says what kind of file it is, such as c for configuration | Verify: the disk against the database |
| Failed dependencies | rpm's refusal when a package needs something that isn't installed | rpm -i against dnf install |
| Reinstall | Install the same version again, from a repository, over the damaged files | Part 2 |
| Command-line package | A package file you gave dnf by its path, outside any repository | Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check pkg-rpm-rpm
```

## Security lens

- An unsigned package file proves nothing about who made it, and `dnf install ./file.rpm` doesn't check by
  default. Ask suppliers for signed packages, check with `rpm -K` and `rpm -qip` (the `Signature` line), or set
  `localpkg_gpgcheck=1` in `/etc/dnf/dnf.conf` so unsigned files are refused.
- A package's install scripts run as root. Read them before installing a file from outside your
  repositories: `rpm -qp --scripts FILE.rpm`.
- `rpm -Va` lists every file that differs from its package. Run it after an incident, from a known-good
  copy of `rpm` if you can: an attacker with root can change the RPM database as well as the files.
- `rpm -qf` on a suspicious file is a first triage step: owned by a package and `rpm -V` clean means it is
  what the distribution shipped; not owned means someone put it there.

## Further consideration

1. `rpm -V` found `tree` overwritten, but only because someone noticed `tree` was wrong. How would you get
   told about such a change on every server, without waiting for a user to complain?
2. The supplier's agent is now on `srv1` as `@commandline`. What happens when the supplier releases 1.5,
   and how would a repository for the supplier's packages change that?

## Reference

- [rpm(8), rpm 4.19](https://github.com/rpm-software-management/rpm/blob/rpm-4.19.1.1-release/docs/man/rpm.8.md): query selectors `-a`, `-f`, `-p`, the options `-i`, `-l`, `-R`, `--queryformat`; verify options, the nine result characters and the attribute markers (Concepts, Parts 1–3)
- [rpmkeys(8), rpm 4.19](https://github.com/rpm-software-management/rpm/blob/rpm-4.19.1.1-release/docs/man/rpmkeys.8.md): `-K`, `--checksig` (Part 3)
- [dnf(8), DNF command reference](https://dnf.readthedocs.io/en/latest/command_ref.html): `reinstall` and when it fails, `install` of a local rpm file, `list --installed` (Parts 2–3)
- [dnf.conf(5), DNF configuration reference](https://dnf.readthedocs.io/en/latest/conf_ref.html): `localpkg_gpgcheck` and its default (Part 3, Security lens)
- `pkg-primer`: the RPM file format, epochs, the two layers (Concepts)
- [rpmfiles.h, rpm 4.19](https://github.com/rpm-software-management/rpm/blob/rpm-4.19.1.1-release/include/rpm/rpmfiles.h): the `RPMVERIFY_` bits behind `FILEVERIFYFLAGS` (Part 2)
- Measured on this lab: `setup`'s `FILEVERIFYFLAGS` for `/etc/hosts`; `rpm -i` failing on `jq`; `dnf` installing the unsigned local file, and refusing it with `--setopt=localpkg_gpgcheck=1` (`Package acme-agent-1.4-1.noarch.rpm is not signed`) (Part 3, Security lens)
- Edward C. Bailey, *Maximum RPM*, Red Hat: [chapter 6, "Using RPM to Verify Installed Packages"](http://ftp.rpm.org/max-rpm/ch-rpm-verify.html) (the database as the "price of admission", verification "essentially for free"), ["RPM Design Goals"](http://ftp.rpm.org/max-rpm/s1-intro-to-rpm-rpm-design-goals.html), and [chapter 7, on checking package files](http://ftp.rpm.org/max-rpm/ch-rpm-checksig.html) (Introduction, Concepts, Part 3)
- [RPM timeline](https://rpm.org/timeline.html), rpm.org: the releases of 1995, the first commit in C, RPM 6.0.0 enforcing signatures (Introduction, Part 3)
- [Fedora change: Sqlite Rpmdb](https://fedoraproject.org/wiki/Changes/Sqlite_Rpmdb), Fedora Project Wiki: why the database left Berkeley DB (Concepts)
- [Fedora change: Relocate RPM to /usr](https://fedoraproject.org/wiki/Changes/RelocateRPMToUsr), Fedora Project Wiki: why the database moved (Concepts)
- [rpm-spec(5)](https://rpm-software-management.github.io/rpm/man/rpm-spec.5): how configuration files are tracked and saved (Concepts)
- Robert G. Brown, [Yum (Yellowdog Updater, Modified) HOWTO: Introduction](https://webhome.phy.duke.edu/~rgb/General/yum_HOWTO/yum_HOWTO/yum_HOWTO-1.html), Duke University: what yum added to rpm (Concepts)
