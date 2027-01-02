# Packages, repositories and dependencies

## Introduction

**What a package is, and the problem it solves.** On your laptop, you probably install software by downloading an installer and clicking through it. A Linux
server works differently. Almost every program on it—from the shell to the web server—arrives as a
**package**. One package file holds the program, a description of it, and a list of what else it needs.

A **package manager** unpacks that file, records what it placed where, and can cleanly remove it later.
A second, smarter layer sits on top. It searches a **repository** (a server holding packages), works out
everything else a program needs, verifies that nobody tampered with the files, and downloads them.

Two main families of Linux distributions dominate servers: Debian-based systems (using `dpkg` and the
Advanced Package Tool, `apt`) and Red Hat-based systems (using `rpm` and `dnf`). The picture below shows
how the pieces fit together.

```mermaid
flowchart LR
  R["repository<br/>(signed index + package files)"] --> H["apt or dnf<br/>(find, solve, download)"]
  H --> L["dpkg or rpm<br/>(install one file)"]
  L --> F["files in /usr, /etc"]
  L --> D["package database<br/>(what is installed)"]
```

**Where it came from.** Neither family started with two layers. Each first had a tool that installed one file, and added the layer that fetches and solves later.

**At Debian.** Debian began in August 1993, started by Ian Murdock. At first its members thought about shipping source code only: you would fetch a program's source, apply Debian's patch to it and compile it yourself. They soon decided that binary packages, ready to unpack, were needed. The package system in Debian 0.91 (January 1994) could install and remove packages, but in Murdock's words it had no dependencies at all.

Ian Jackson then took over the tool, which Murdock had written and called dpkg. He renamed the part that packs and unpacks `.deb` files `dpkg-deb`, and wrote a new `dpkg` on top that added the Depends and Conflicts fields Debian still uses. `dpkg` could now *refuse* a package whose needs were missing, but it still couldn't go and get them.

That job came with Debian 2.1 on 9 March 1999, which shipped APT, "the next-generation Debian package manager interface". The decision was to **keep the low tool small (install one file and keep the ledger) and put finding, solving and downloading in a separate tool on top**.

The card in "Two layers: install one file, or solve and fetch" replays Debian's part of this story.

**At Red Hat.** RPM (the RPM Package Manager), too, installed the file you gave it and left the hunt for
missing pieces to you, a chore the Yum HOWTO calls "dependency hell". Yellowdog Linux, a distribution for
Apple computers, had an automatic updater called yup. At Duke University, Seth Vidal and Michael Stenner
turned it into yum, the "Yellowdog Updater, Modified", which searched its repositories for the
dependencies and installed everything in one step
([Brown, Yum HOWTO](https://webhome.phy.duke.edu/~rgb/General/yum_HOWTO/yum_HOWTO/yum_HOWTO-1.html)).

DNF, short for "Dandified Yum" (the expansion is in the [DNF FAQ](https://dnf.readthedocs.io/en/latest/user_faq.html)), was forked from yum in January 2012 and proposed as Fedora's default from
Fedora 22. The reasons given were a modern dependency solver, less time and memory, and a documented
programming interface
([Fedora change proposal](https://fedoraproject.org/wiki/Changes/ReplaceYumWithDNF)).

**Where it's used today.** Both pairs are still the standard tools. Ubuntu's server documentation recommends APT for installing Debian packages, and describes dpkg as the layer under it that can't download packages or their dependencies by itself ([Ubuntu Server documentation, Package management](https://documentation.ubuntu.com/server/how-to/software/package-management/)). Debian 13 ships apt 3.0.4. Fedora's documentation calls DNF the default package manager, and current Fedora releases (since 41) use DNF5 ([Fedora Docs, Using the DNF software package manager](https://docs.fedoraproject.org/en-US/quick-docs/dnf/)). Red Hat Enterprise Linux (RHEL) 9 installs software from its RPM repositories with DNF too ([Red Hat, Managing software with the DNF tool](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/managing_software_with_the_dnf_tool/index)).

**Where this lesson fits.** This reading opens the *Installing software* module and explains the ideas every later lesson uses. Two series of hands-on labs follow: Debian's (`pkg-debian-apt`, `pkg-debian-dpkg`, `pkg-debian-repositories`) and Red Hat's (`pkg-rpm-dnf`, `pkg-rpm-rpm`, `pkg-rpm-repositories`). After them come `pkg-libraries`, two more readings (`pkg-reading-flatpak`, `pkg-reading-language-packages`) and `pkg-troubleshooting`. "Where you'll see this" at the end says what each one covers.

## Before you start

No experience with packages is needed; each term is explained where it first appears. The lesson assumes two things:

- **Files and commands**: what a directory and a path such as /usr/bin are, and how to type a command with options in a terminal.
- **The root account**: the administrator account, the one that may write to the system's own directories.

## What is inside a package

Think of a package as a parcel with a packing slip taped to the outside. The parcel holds the program's
files, laid out exactly as they will sit on disk. For example, the program goes in `/usr/bin`, its manual
page in `/usr/share/man`, and its default configuration in `/etc`.

The packing slip describes the parcel. It gives the program's name, version, and target processor, plus a
list of what else must already be installed before it can run. Debian and Red Hat wrap the parcel and slip
differently, but both carry the same kinds of information.

**Why bother with a parcel at all?** Imagine installing a program by hand. You copy each file to the right
folder, set its permissions, edit its configuration, and then remember all of it for the day you upgrade
or remove the program.

*Maximum RPM*, the Red Hat book on the subject, noted that it is not unusual for a typical Linux system to have over 20,000 files, and argued that packages turn that mass into "a couple hundred packages".
It named a bigger advantage too: a package carries the knowledge of how to install itself, and so also how
to uninstall itself ([Bailey, *Maximum RPM*, chapter 1](http://ftp.rpm.org/max-rpm/ch-intro-to-rpm.html)).

The price is that somebody has to build each package and keep it current, and that you let the package run
steps of its own on your system.

**A Debian package** (a `.deb` file) is an **ar archive**, an old, simple format that glues files together
in sequence. Inside sit three members, which the format requires in this exact order (deb(5)):

1. `debian-binary` — one line of text naming the format version, currently `2.0`.
2. `control.tar` — a compressed tar archive (a bundle of files) holding the packing slip. Its mandatory
   file is `control`, which holds the package's **metadata** (the facts about it) as
   named fields. Alongside it can sit `conffiles` (the list
   of configuration files) and `md5sums` (a digital fingerprint, or checksum, for each file). It can also
   hold **maintainer scripts**—`preinst`, `postinst`, `prerm` and `postrm`—which are small programs that
   run before and after the package is unpacked or removed.
3. `data.tar` — the parcel itself: the program's files in a tar archive, with paths relative to `/`.

Because `ar` and `tar` are standard Unix archive formats, you can unpack a `.deb` with those ordinary tools
alone. Researchers who studied both formats (Mancinelli and colleagues, 2006) highlighted this contrast: a
`.deb` can be built with standard tools, whereas RPM was designed specifically for packages.

**Why such ordinary formats?** Debian's first package files used a format of the project's own, and it was later
replaced by the format of the ar program (the fold below tells how). The project's history gives the "key value" of the change: a package can be unpacked "on any Unix-like system without
the need to run an untrusted executable"
([A Brief History of Debian, §4.2](https://www.debian.org/doc/manuals/project-history/detailed.en.html)).
It pays off on a bad day, too. On a rescue disk with no Debian tools at all, you can still get at the
files.

<details class="deeper"><summary>Going deeper: Debian's first package format, and how the .deb format leaves itself room to change</summary>

**The first format.** Debian's first package files were two lines of text, then two compressed tar archives glued
together ([deb-old(5)](https://manpages.debian.org/trixie/dpkg-dev/deb-old.5.en.html)). Some members wanted
that dropped in favor of the format of the ar program, and after several revisions they got their way
([A Brief History of Debian, §4.2](https://www.debian.org/doc/manuals/project-history/detailed.en.html)).

A file format lives for decades, so it needs a way to grow without breaking the tools already installed.
The first member's version number does that job. If the number after the dot rises, new lines may be
present, and an older tool should ignore them and carry on. If the number before the dot changes,
something incompatible has changed, and an older tool should stop
([deb(5)](https://manpages.debian.org/trixie/dpkg-dev/deb.5.en.html)).

New members get the same treatment. One whose name starts with an underscore is safe for an old tool to
skip. The layout before Debian 0.93 is still documented, in
[deb-old(5)](https://manpages.debian.org/trixie/dpkg-dev/deb-old.5.en.html).

</details>

**A Red Hat package** (an `.rpm` file) uses that purpose-built format. Its project name is the RPM Package
Manager (RPM). An RPM file (format version 4) has four sections in order (RPM v4 package format):

1. The **lead** — 96 bytes that identify the file as an RPM package. Its contents are historical; modern
   tools no longer rely on them.
2. The **signature** — a block of digital signatures and hashes (checksums) covering the rest of the file. A host uses
   it to check that the package really came from its publisher.
3. The **header** — the packing slip: name, version, file list, dependencies, and scripts. RPM uses the
   header to hold all of the package's metadata.
4. The **payload** — the parcel: the program's files, stored in a compressed **cpio archive** (another classic
   Unix archive format).

**Why RPM made a format of its own.** Red Hat had a factory problem. The main reason for RPM's existence
was "to make it easier for Red Hat to build the several hundred packages that comprised their Linux
distribution". The design goals followed from that: easy to install and remove, easy to verify afterwards,
easy on the person building the package, buildable for several processor types, and always starting from
the authors' original source code
([*Maximum RPM*, "RPM Design Goals"](http://ftp.rpm.org/max-rpm/s1-intro-to-rpm-rpm-design-goals.html)).

The cost is the mirror image of Debian's choice: to look inside an RPM file, you need a tool that knows
the format.

Notice one key difference in what the two formats carry. An RPM package has a built-in section for a
signature inside the file itself. A `.deb` normally does not; instead, Debian protects packages through the
repository, as you will see later in this lesson.

```show
title: "dpkg installs one .deb"
text: "Step through dpkg taking apart an example package called tally and recording it."
simplifies: "One small package with no maintainer scripts; dpkg also backs up replaced files, runs preinst and postinst, and processes triggers."
stage:
  nodes:
    deb: {at: [40, 130], icon: "📦", label: "tally_1.0-1_amd64.deb"}
    bin: {at: [280, 30], icon: "📄", label: debian-binary}
    ctl: {at: [280, 130], icon: "📄", label: control.tar}
    data: {at: [280, 230], icon: "🗜", label: data.tar}
    db: {at: [520, 130], icon: "🗂", label: /var/lib/dpkg}
    tree: {at: [520, 230], icon: "🌳", label: "/usr, /etc"}
  links:
    - deb-bin
    - deb-ctl
    - deb-data
    - ctl-db
    - data-tree
tables:
  "dpkg's record of tally":
    columns: [field, value]
    rows:
      - [Status, not-installed]
      - [Files, "—"]
simulate:
  - caption: "dpkg opens the ar archive. The first member, debian-binary, says which format version the file uses."
    send: [{from: deb, to: bin, label: "2.0", color: "#1c7ed6"}]
  - caption: "control.tar holds the control file: name tally, version 1.0-1, architecture amd64, and what it Depends on."
    send: [{from: deb, to: ctl, label: control, color: "#1c7ed6"}]
  - caption: "data.tar's files are unpacked into the tree, each to its path under /. The package is now unpacked: its files are in place, but its setup step, called configuring, hasn't run yet."
    send: [{path: [deb, data, tree], label: files, color: "#e8590c"}]
    tables: {"dpkg's record of tally": {set: [[Status, unpacked], [Files, "/usr/bin/tally, …"]]}}
  - caption: "dpkg configures it and writes the control fields and the file list into its database. Status: installed. That record is how dpkg can later tell you which package owns a file, or remove tally cleanly; you query it in pkg-debian-dpkg."
    send: [{from: ctl, to: db, label: record, color: "#2b8a3e"}]
    tables: {"dpkg's record of tally": {set: [[Status, installed]]}}
```

```quiz
question: "You have a .deb and a .rpm of the same program. Which part of each holds the program's actual files?"
choices:
  - text: "data.tar in the .deb, the payload in the .rpm"
    correct: true
    why: "Both formats keep the files in an archive of their own: tar inside the .deb, cpio in the RPM payload."
  - text: "control.tar in the .deb, the header in the .rpm"
    why: "Those are the packing slips: names, versions, dependencies and file lists, not the files."
  - text: "debian-binary in the .deb, the lead in the .rpm"
    why: "Both only identify the file's format; debian-binary is one line of text and the lead is 96 bytes."
```

## The packing slip: names, versions and promises

Every package's metadata answers the same handful of questions. On Debian, the answers live as fields in the
`control` file (deb-control(5)). In an RPM package, they live as tags in the header with nearly identical
meanings. Mancinelli and colleagues found that both formats can express almost the same set of
relationships.

| Question | Debian field | RPM tag | What it means |
|---|---|---|---|
| What is it? | `Package` | `Name` | The package's name |
| Which release? | `Version` | `Version`, `Release`, `Epoch` | Lets the tools tell older from newer |
| For which processor? | `Architecture` | `Arch` | `amd64`, `arm64`…, or Debian's `all` for any |
| What must be here first? | `Depends`, `Pre-Depends` | `Requires` | Hard requirements |
| What would normally come with it? | `Recommends`, `Suggests` | `Recommends`, `Suggests` | Softer wishes |
| What does it offer? | `Provides` | `Provides` | Other names it can stand in for |
| What can't share a house with it? | `Conflicts`, `Breaks` | `Conflicts` | Packages that must not be installed together |
| What does it replace? | `Replaces` | `Obsoletes` | A rename, or files taken over from another package |

**Depends** is a hard requirement. Debian Policy states that a package will not be configured unless every
package listed in its `Depends` field is already configured. A dependency can require a specific version
(`libfoo1 (>= 2.1)`). It can also offer **alternatives** separated by a vertical bar:
`default-mta | mail-transport-agent` is satisfied by either one.

**Recommends** is a softer wish. Debian Policy uses it for packages that normally accompany this one in all
but unusual installations. By default, `apt` installs recommended packages too. If you want only hard
dependencies, you can pass `--no-install-recommends` to `apt-get` (for example,
`apt-get install --no-install-recommends <package>`), where `--no-install-recommends` tells it to skip
recommended packages (apt-get(8)).

On RPM systems, `Recommends` and `Suggests` are called **weak
dependencies**. `dnf` installs weak dependencies by default (controlled by `install_weak_deps` in
dnf.conf(5)), while RPM itself treats them only as hints it does not enforce (rpm-dependencies(7)).

**Provides** lets one package stand in for another. On Debian, a **virtual package** is a shared name that
exists only in other packages' `Provides` fields. For example, any mail server can provide
`mail-transport-agent`, and programs that need "some mail server" simply depend on that name. RPM goes a
step further. It calls every provided name a **capability**, and every package automatically provides the
paths of all files it contains. That way, a script can require `/bin/sh` without naming any specific
package (rpm-dependencies(7)).

**Conflicts** forbids two packages from being unpacked at the same time. Debian also offers a gentler
field, **Breaks**, which Debian Policy prefers. `Breaks` usually names an older version of another package,
saying "I break old versions of that package, so upgrade it before installing me."

**Why have two ways to say "not together"?** Picture two packages that must be upgraded at the same time,
where the new half of each clashes with the old half of the other. A Conflicts would keep both from being
unpacked together, so one would have to be removed first.

A Breaks is milder. Both may be unpacked at
once, and only the *configuring* of the broken one is held back until its fixed version arrives
([Debian Policy §7.3 and §7.4](https://www.debian.org/doc/debian-policy/ch-relationships.html#conflicting-binary-packages-conflicts)).
The upgrade goes through without a gap in which one of the two is missing.

**Configuration files are special.** Both formats mark the files an administrator is expected to edit, so
upgrading a package never throws away your changes. On Debian, these files are called **conffiles**. Debian
Policy requires that upgrades preserve your local edits. Removing a package also leaves its conffiles
behind; they are deleted only when the package is **purged** (removed along with its configuration).

How can an upgrade tell your edit from the packager's? dpkg compares three things: the file as the old
package shipped it, the file as the new package ships it, and the file on your disk.

If only you changed
it, yours stays, silently. If only the packager changed it, the new one goes in. If both did, there is no
right answer a program could pick, so dpkg asks you
([Debian Policy, conffile appendix](https://www.debian.org/doc/debian-policy/ap-pkg-conffiles.html)). That
question in the middle of an upgrade is the price of never losing an edit without a word.

In an RPM package, configuration files are marked `%config` (rpm-spec(5)). With `%config(noreplace)`, an
upgrade keeps your edited file in place and saves the package's new version beside it as `.rpmnew`. When a
package is erased, a modified `%config` file is backed up as `.rpmsave` rather than lost.

**Versions are compared, not read as plain text.** A Debian version has three parts:
`[epoch:]upstream_version[-debian_revision]`. The upstream version comes from the program's authors; the
Debian revision is the packager's own counter. The **epoch** is a small number assumed to be zero when
omitted. Tools compare the epoch first, so `1:1.0-1` counts as newer than `5.0-1`. Packagers use an epoch
rarely—usually only when an upstream project changes its numbering scheme.

Why does such an odd number exist? Suppose a project numbers its releases by date, 20240101, and then
switches to 1.0. To a computer, 1.0 is far older, and no server would ever upgrade. The epoch exists for
exactly this: Debian Policy says it is there to cope with a changed numbering scheme and "to allow us to
leave behind serious mistakes"
([§5.6.12.1](https://www.debian.org/doc/debian-policy/ch-controlfields.html#epochs-should-be-used-sparingly)).

The same section asks packagers to use it sparingly, and never just to roll a package back. There is a
reason to be careful: once a package has epoch 1, any later version without it counts as older, because the epoch is compared first (Policy §5.6.12).

After the epoch, tools compare letters and digits piece by piece from left to right (Debian Policy,
§5.6.12). A **tilde** (`~`) has a special rule: it sorts before anything else, even the end of the string.
That lets release candidates sort before the final release, so `1.2~rc1` is older than `1.2`. RPM uses the
same three parts, written `epoch:version-release`, with a slightly different comparison algorithm.

```show
title: "Which version is newer?"
text: "Step through dpkg comparing version strings, one rule at a time."
simplifies: "Four comparisons, picked to show the epoch and the tilde; the full algorithm also orders letters, digits and other characters within each part."
scene: {type: table, from: "dpkg --compare-versions, dpkg 1.22.22 on Debian 13 (pkg-debian-apt's srv1, Dec 19)"}
tables:
  "dpkg --compare-versions":
    columns: [asked, true or false]
    rows: []
simulate:
  - caption: "No epoch counts as epoch 0, so 0:1.2-1 and 1.2-1 are the same version."
    tables: {"dpkg --compare-versions": {set: [["0:1.2-1 eq 1.2-1", "true"]]}}
    mark: {"dpkg --compare-versions": {"0:1.2-1 eq 1.2-1": ok}}
  - caption: "A tilde sorts before anything, even the end of the string: the release candidate 1.2~rc1-1 is older than 1.2-1."
    tables: {"dpkg --compare-versions": {set: [["1.2~rc1-1 lt 1.2-1", "true"], ["1.2-1 gt 1.2~rc1-1", "true"]]}}
    mark: {"dpkg --compare-versions": {"1.2~rc1-1 lt 1.2-1": ok, "1.2-1 gt 1.2~rc1-1": ok}}
  - caption: "Without an epoch, 1.0-1 is not newer than 1.2-1: dpkg compares 1 = 1, then 0 < 2."
    tables: {"dpkg --compare-versions": {set: [["1.0-1 gt 1.2-1", "false"]]}}
    mark: {"dpkg --compare-versions": {"1.0-1 gt 1.2-1": bad}}
  - caption: "Give it epoch 1 and the answer flips: the epoch is compared first, so 1:1.0-1 is newer than 1.2-1, though 1.0 looks smaller."
    tables: {"dpkg --compare-versions": {set: [["1:1.0-1 gt 1.2-1", "true"]]}}
    mark: {"dpkg --compare-versions": {"1:1.0-1 gt 1.2-1": ok}}
```

```quiz
question: "A package needs 'some mail server' but not a particular one. How does Debian express that?"
choices:
  - text: "It depends on a virtual package name, such as mail-transport-agent, that mail servers list in Provides"
    correct: true
    why: "Any package that provides the virtual name satisfies the dependency."
  - text: "It lists every mail server in Conflicts except the one it wants"
    why: "Conflicts forbids packages; it never chooses one."
  - text: "It uses Recommends, because Depends can only name one package"
    why: "Depends can name alternatives with a vertical bar and virtual names; Recommends is only a softer wish."
```

## Two layers: install one file, or solve and fetch

Package management on Linux splits into two layers, like a warehouse and a buyer. The warehouse worker puts
one parcel on the shelf and writes it in the ledger. The buyer decides what to order, where to get it, and
which order the parcels must arrive in.

**Why two layers?** The low tool stays small: it installs one file and keeps the ledger. Finding, solving and
downloading sit in a separate tool on top. Both families came to this split, because their first tools could
not go and fetch what a package was missing. The Introduction tells that history, and this card replays Debian's part of it.

```show
title: "How Debian got its two layers"
text: "Step through what installing a program meant, from Debian's first plan to APT."
simplifies: "Four moments from Debian's own project history; the many dpkg and apt versions in between, and RPM's parallel story, are left out."
stage:
  nodes:
    archive: {at: [40, 230], kind: server, label: the Debian archive}
    apt: {at: [280, 30], kind: server, label: APT}
    machine: {at: [520, 230], kind: host, label: your machine}
  links: [archive-machine, archive-apt, apt-machine]
start:
  links: {apt:archive: down, apt:machine: down}
tables:
  "installing a program on Debian":
    columns: [when, tool, what it did, still missing]
    rows: []
simulate:
  - caption: "August 1993, Debian's first idea: ship source only. You would unpack the source, apply Debian's patch and compile it yourself (A Brief History of Debian, 4.2)."
    send: [{from: archive, to: machine, label: source + patch}]
    ports: {machine:archive: {text: compile yourself, tone: warn}}
    tables: {"installing a program on Debian": {set: [[Aug 1993, source only, patch and compile yourself, ready-made binaries]]}}
  - caption: "January 1994, Debian 0.91: a primitive package system installs binary packages, but it has no dependencies at all."
    send: [{from: archive, to: machine, label: binary package}]
    ports: {machine:archive: {text: no dependencies, tone: bad}}
    tables: {"installing a program on Debian": {set: [[Jan 1994, package system 0.91, install binary packages, dependencies]]}}
  - caption: "Ian Jackson's dpkg adds Depends and Conflicts. It can now refuse a package whose needs are missing, but it can't fetch them."
    send: [{from: archive, to: machine, label: one .deb, color: "#c92a2a", drop: Depends missing}]
    ports: {machine:archive: {text: "dpkg: can't fetch", tone: warn}}
    tables: {"installing a program on Debian": {set: [[1994, "dpkg (+ dpkg-deb)", checks Depends and Conflicts, fetching what is missing]]}}
  - caption: "In the end, Debian 2.1 (9 March 1999) ships APT on top of dpkg: the two layers this lesson describes, still in use today."
    links: {apt:archive: up, apt:machine: up}
    send: [{path: [archive, apt, machine], label: the .deb + its Depends, color: "#2b8a3e"}]
    ports: {machine:archive: null, apt:archive: {text: "find, solve, get", tone: ok}, machine:apt: {text: dpkg installs, tone: ok}}
    tables: {"installing a program on Debian": {set: [[Mar 1999, APT on top of dpkg, "find, solve, download", "-"]]}}
```

The **low layer** is `dpkg` on Debian and `rpm` on Red Hat systems. The `dpkg` manual calls it a
"medium-level tool to install, build, remove and manage Debian packages". It installs a single file you
hand it, removes a package, and answers questions about what is installed. It checks dependencies, but it
never fetches them. If `tally` needs a library that is missing, installing it directly with `dpkg` unpacks
the files and then refuses to configure the package:

```console
dpkg -i tally.deb
```

* `dpkg` — the low-layer Debian package tool.
* `-i` — install a package from a local `.deb` file (unpack its files and attempt to configure it).
* `tally.deb` — the local package file on disk.

You run `dpkg -i` on a package with a missing dependency in `pkg-debian-dpkg`.

Each low-layer tool keeps a **package database**—its ledger. `dpkg` stores every package's status in
`/var/lib/dpkg/status`, a plain-text file of control records (called stanzas), and backs it up daily into
`/var/backups` (dpkg(1)). Each entry tracks where a package is in its lifecycle: `not-installed`,
`unpacked`, `half-configured`, `installed`, or `config-files` (when only configuration remains after a
removal).

`rpm` keeps its database in `/var/lib/rpm`. Fedora's "Relocate RPM to /usr" change moves it to
`/usr/lib/sysimage/rpm` and leaves the old path as a symbolic link. Because the ledger records every
installed file, the low layer can answer two key questions: which package owns a given file, and which
files have changed since installation. You will practice both in `pkg-debian-dpkg` and `pkg-rpm-rpm`.

The **high layer** is `apt` on Debian and `dnf` on Red Hat systems. The `dpkg` manual calls `apt` "the
primary and more user-friendly front-end" for `dpkg`. The `dnf` project builds on RPM plus internal
libraries: `libsolv` and `hawkey` for dependency solving (the next section explains what a solver does), and `librepo` for metadata and downloads. When
you ask the high layer for `tally`, it follows five steps:

1. Read its local copy of each repository's **index**, the catalog of what the repository offers.
   - On Debian, you refresh that local copy by running `apt update` (`apt` is the high-layer tool, and
     `update` downloads the latest index files without installing or upgrading any packages; you run this in
     `pkg-debian-apt`).
   - On Red Hat systems, `dnf` refreshes its cached metadata automatically when it expires.
2. Work out the full set of packages to install, upgrade, or remove so every dependency holds and nothing
   conflicts.
3. Show you that plan and ask for confirmation.
4. Download the package files and verify each one against the index.
5. Hand the files to `dpkg` or `rpm` in a safe order—libraries before the programs that need them.

```show
title: "apt asks, dpkg installs"
text: "Step through apt install acme-report on a server that has none of its dependencies yet."
simplifies: "One repository; the signature checks are in the repositories section. dpkg's own steps for each package (unpack, configure) are drawn once for all four."
scene:
  type: ladder
  from: "pkg-debian-apt, apt 3.0.4 and dpkg 1.22.22 on Debian 13 (that lab's workbook output)"
  parties: [{you: you}, {apt: apt}, {repo1: repo1 (mirror)}, {dpkg: dpkg}]
simulate:
  - caption: "You ask for acme-report. With empty lists, apt can't: 'Unable to locate package'. It didn't contact repo1."
    send: [{from: you, to: apt, label: apt install acme-report}]
    mark: {apt: {text: Unable to locate, tone: bad}}
  - caption: "apt update fetches the signed InRelease and the Packages index it vouches for: 1391 + 2625 bytes."
    send: [{from: apt, to: repo1, label: "GET InRelease, Packages.gz"}, {from: repo1, to: apt, label: "4016 B fetched", at: 1.2}]
  - caption: "Now apt plans from the index alone: acme-report Depends: jq; jq needs libjq1 and libonig5. Installing: 4."
    send: [{from: you, to: apt, label: apt install -y acme-report}]
    mark: {apt: {text: "plan: 4 packages", tone: info}}
  - caption: "It fetches the four .deb files the plan names, 412 kB in all, and checks each against Packages."
    send: [{from: apt, to: repo1, label: "GET libonig5, libjq1, jq, acme-report"}, {from: repo1, to: apt, label: "412 kB fetched", at: 1.2}]
  - caption: "apt hands them to dpkg, which unpacks each one and sets them up libraries first: libonig5, libjq1, jq, acme-report."
    send: [{from: apt, to: dpkg, label: "4 .deb files, libraries first"}]
    mark: {dpkg: {text: "Setting up ×4", tone: ok}}
  - caption: "The plan is done: acme-report is marked manual, the other three automatic. dpkg -i on the one file would have stopped at the missing jq."
    send: [{from: dpkg, to: apt, label: all 4 configured}]
    mark: {apt: {text: "1 wanted, 3 deps (auto)", tone: ok}}
```

```quiz
question: "You ask dpkg to install a downloaded .deb whose dependency isn't installed. What happens?"
choices:
  - text: "dpkg unpacks it but leaves it unconfigured, and reports the missing dependency"
    correct: true
    why: "dpkg checks dependencies but doesn't fetch them; finding and downloading packages is the high layer's job."
  - text: "dpkg downloads the missing dependency from the repository"
    why: "dpkg knows nothing about repositories. apt (or dnf on Red Hat systems) does that."
  - text: "dpkg installs it anyway and marks it installed"
    why: "Policy says a package is not configured unless everything in its Depends field is configured."
```

## Why dependencies need a solver

Installing one package sounds like following a checklist: install what it needs, then what those need, and
so on. That works until two rules pull in opposite directions. Real repositories hold tens of thousands of
packages, each with versions, alternatives, and conflicts—plus packages already installed that must keep
working. Picking a set that satisfies every rule at once is a puzzle. A choice that looks fine early on can
turn out to be wrong several steps later.

Here is the smallest version of that trap. Suppose you ask for `report`, which depends on "`mailer-a` or
`mailer-b`". The first option, `mailer-a`, looks fine on its own. However, `mailer-a` conflicts with
`archiver`, which is already installed and must stay. A simple tool that blindly picks the first option
paints itself into a corner. A **solver** treats the whole request as one set of rules and searches for an
assignment that breaks none of them. When one choice fails, it backtracks and tries another.

Mancinelli and colleagues showed that this puzzle is a famous computer science problem in disguise. Imagine
turning every package version into a true-or-false variable ("installed" or "not installed"), and every
dependency or conflict into a logical rule over those variables. A package is installable if and only if
those rules can all be made true at the same time. That problem is **Boolean satisfiability**.

In the worst case, Boolean satisfiability can take an exponential number of tries, as `apt`'s developer
notes about its new solver. On real repositories, though, good solvers answer fast. Mancinelli and
colleagues tested every package in Mandriva 2006, a Linux distribution, in seconds, finding that 42 of its 4,211 main packages
could not be installed at all.

**Why a package manager can't use just any satisfiability program.** The solver in dnf, **libsolv**, was written in 2007 by Michael Schroeder of SUSE
([libsolv history](https://raw.githubusercontent.com/openSUSE/libsolv/master/doc/libsolv-history.txt)). Open
source satisfiability programs already existed, but he couldn't use one of them as it was. A satisfiability solver
is happy with *any* answer that breaks no rule, and removing half your system might be one.

A package
solver must find a *good* answer, one that keeps as many installed packages as possible. So he wrote his
own, which became libsolv. It is also why you should always read the plan: it is valid by the rules, but
only you know whether it is what you wanted.

<details class="deeper"><summary>Going deeper: where libsolv came from</summary>

dnf is built on libsolv ([dnf on GitHub](https://github.com/rpm-software-management/dnf)). In 2007 Michael Schroeder of SUSE was unhappy with the solver in his
distribution's package tool. It had been written to update an installed system, and grew "fragile and
unpredictable" as features were added. He looked at the solvers in smart, yum and apt and found none
convincing. During SUSE's hack week at the end of June 2007 he came across the idea of satisfiability
solving, a well-researched field with open source programs to learn from
([libsolv history](https://raw.githubusercontent.com/openSUSE/libsolv/master/doc/libsolv-history.txt)).

</details>

The two families solve this puzzle with different engines:

* **dnf** uses **libsolv**, which its project describes as "a free package dependency solver using a
  satisfiability algorithm". `dnf`'s successor, `dnf5`, is powered by `libsolv` too.
* **apt** has its own long-standing solver, the classic one. `apt` 3.0 (the version in Debian 13) also ships a new solver
  called **solver3**.
  * Its author, Julian Andres Klode, describes it as a Davis–Putnam–Logemann–Loveland solver—the classic
    search method for satisfiability—without one of its usual shortcuts.
  * You can ask `apt` to use it explicitly by passing `--solver 3.0` (an option that selects `solver3`
    instead of the classic solver for that command).
  * Ubuntu first enabled it only as a fallback when the classic solver found no answer.

Whatever the engine, the output is the same: a **transaction**. That is the list of packages to install,
upgrade, and remove, shown to you before anything changes. When a solver reports "no solution", the rules
cannot all hold at once: a package is missing, no package provides the needed version, or two requirements
conflict. Reading those messages is a skill you will practice in `pkg-troubleshooting`.

```show
title: "A solver backs out of a bad choice"
text: "Step through installing report when one of its alternatives conflicts with something you keep."
simplifies: "Four packages instead of thousands; a real solver also weighs versions, upgrades and which choice changes least."
stage:
  nodes:
    report: {at: [40, 130], icon: "📦", label: "report (wanted)"}
    mailera: {at: [300, 40], icon: "📦", label: mailer-a}
    mailerb: {at: [300, 230], icon: "📦", label: mailer-b}
    archiver: {at: [560, 40], icon: "📦", label: "archiver (installed)"}
  links:
    - {report-mailera: depends}
    - {report-mailerb: depends}
    - {mailera-archiver: conflicts}
tables:
  "the solver's choices":
    columns: [package, decision]
    rows:
      - [report, install]
      - [mailer-a, "…"]
      - [mailer-b, "…"]
      - [archiver, keep]
simulate:
  - caption: "report needs mailer-a or mailer-b. The solver tries the first alternative."
    send: [{from: report, to: mailera, label: "try", color: "#1c7ed6"}]
    tables: {"the solver's choices": {set: [[mailer-a, "install?"]]}}
  - caption: "mailer-a conflicts with archiver, which must stay. That choice breaks a rule."
    send: [{from: mailera, to: archiver, label: conflict, color: "#e03131", drop: "conflict"}]
    ports: {mailera:archiver: {text: conflict, tone: bad}}
    tables: {"the solver's choices": {set: [[mailer-a, "no"]]}}
  - caption: "The solver goes back and tries the other alternative. mailer-b breaks nothing, so the plan holds: install report and mailer-b, keep archiver. With thousands of packages there are far more such choices, which is why apt and dnf need a real solver."
    send: [{from: report, to: mailerb, label: "try", color: "#2b8a3e"}]
    tables: {"the solver's choices": {set: [[mailer-b, install]]}}
```

```quiz
question: "Why can't a package manager just install each dependency in turn, taking the first alternative each time?"
choices:
  - text: "Because an early choice can conflict with something later or already installed, so it may have to go back and choose differently"
    correct: true
    why: "That search over choices is what a solver does; the problem is Boolean satisfiability."
  - text: "Because dependencies must be downloaded in alphabetical order"
    why: "Order matters for installing (libraries first), not for choosing which packages to install."
  - text: "Because dpkg and rpm forbid alternatives"
    why: "Debian allows alternatives with a vertical bar, and in RPM a capability that several packages provide does the same job."
```

## Repositories, and why you can trust them

A **repository** is a web or file server holding package files plus an **index**—a catalog of every package
it offers, with each package's metadata and file checksum. The high layer downloads the index, solves
dependencies against it, and fetches only the files it needs. The labs in this module run their own small
repository on a lab node, so nothing leaves the lab.

The hard problem is trust. Installing a package writes into `/usr` and `/etc` and runs the package's
maintainer scripts. Anyone who swaps a package file on a mirror (a server hosting a copy of the repository),
or intercepts your network connection, could run their own code on your server.

Both families stop this with
a chain of checksums anchored in one **OpenPGP signature**, the standard public-key signing format. The
publisher signs with a private key, and your host verifies that signature using a matching public key it
already trusts.

**Is that a realistic worry?** In 2008 four researchers at the University of Arizona tested it. They
studied ten package managers and found that every one had a weakness that a malicious mirror, or someone
in the middle of the connection, could exploit. Then they tried to become a mirror. Using false
credentials, they were accepted as an *official* mirror by all five distributions they approached
([Cappos et al., 2008](https://theupdateframework.github.io/papers/attacks-on-package-managers-ccs2008.pdf)).

So the design can't rest on trusting the server. It has to let your host check the files no matter who
hands them over, and that is what the signature does.

**On Debian**, the trust chain has three links (Debian wiki, SecureApt and DebianRepository/Format):

1. The top file, `dists/<suite>/InRelease` (where `<suite>` is a release name such as `trixie`), lists the
   checksum of every index file in that release.
   - It is **clearsigned**, meaning the signature sits inside the same file. Older repositories use a
     `Release` file paired with a separate `Release.gpg` signature.
   - For security, clients must use the Secure Hash Algorithm (SHA) checksums—`SHA256` or `SHA512`—never the
     older Message Digest 5 (`MD5Sum`) or `SHA1` lines.
2. The `Packages` index (one per repository component and processor architecture) lists every package's file
   name, size, and `SHA256` checksum.
3. The `.deb` file itself, usually under `pool/`, carries no signature of its own. `apt` checks it against
   the checksum in `Packages`.

In this way, one signature over `InRelease` protects every package below it. A repository's `.sources` file
uses **Signed-By** to point to the keyring (public-key file) allowed to sign that repository. Without
`Signed-By`, `apt` would accept any key it trusts globally (sources.list(5)). Debian 13's release notes
recommend these structured, multi-line `.sources` files (called deb822 format) over the older one-line
`sources.list`. Recent `apt` releases leading to 3.0 also retired `apt-key` and, on supported Debian
platforms, verify signatures with a newer OpenPGP engine called Sequoia (`apt`'s `debian/NEWS`).

**Old but genuine is still a danger.** A signature proves who made a file, not that it is the latest one.
An attacker with a mirror could keep serving last year's index, correctly signed, and your server would
never hear about the security fixes since. The Arizona paper calls this a freeze attack.

The remedy is a
use-by date: a repository can state until when its data is valid, and apt treats an index past that date
as expired and raises an error
([sources.list(5), Check-Valid-Until](https://manpages.debian.org/trixie/apt/sources.list.5.en.html)). The
cost shows with archives that are never updated any more by design. Their date passes, and the check has
to be turned off for them.

**On RPM systems**, there are two places to verify (dnf.conf(5)):

* Each `.rpm` file carries its own signature in its RPM signature section. Setting `gpgcheck=1` in a
  repository's `.repo` file makes `dnf` refuse any package whose signature does not verify against the key
  named in `gpgkey`. Because `dnf`'s documented default is off, the `.repo` file must turn it on.
* The repository index lives in a `repodata/` directory. Its top file, `repomd.xml`—an Extensible Markup
  Language (XML) file—lists the other metadata files (`primary`, `filelists`, `other`, and more) along with
  their checksums. Each metadata file's name even begins with its own `SHA256` checksum. Setting
  `repo_gpgcheck=1` tells `dnf` to verify a signature over this metadata as well.

**Which is better, signing the index or signing each package?** They protect against different things. A
signature inside the package travels with it, so you can check a single file that arrived by mail. A
signature over the index covers what no single package can: which versions exist and which belong
together.

The Arizona study ranked the choices from weakest to strongest: no signatures, package
signatures alone, signed package metadata, then a signed top file. It also noted the weak spot of the last
one, that it gives no convenient way to check a stand-alone package
([Cappos et al., 2008](https://theupdateframework.github.io/papers/attacks-on-package-managers-ccs2008.pdf)).
The lesson's own conclusion: a lone package file that arrives outside a repository deserves extra suspicion.

Either way, the public key is the root of trust. On Debian, package-managed keyrings live in
`/usr/share/keyrings`, while keyrings you add yourself belong in `/etc/apt/keyrings` (sources.list(5)).
Trusting a third-party repository's key means trusting everything that key signs, so always obtain it from
a source you trust.

```show
title: "One signature protects every package"
text: "Step through apt checking a download from a mirror, once honest and once changed. Each arrow points from a line to the entry it vouches for."
simplifies: "One suite, one component, one package; checksums are cut to 8 hex digits, and only the SHA256 lines are drawn."
scene:
  type: table
  from: "pkg-debian-apt throwaway run, apt 3.0.4 on Debian 13, repo1's company suite (Dec 19)"
  refs: {"package index (Packages)": {index: "signed list (InRelease)"}, "repo1 sends": {entry: "package index (Packages)"}}
tables:
  "signed list (InRelease)":
    columns: [file, size, checksum (SHA256)]
    rows:
      - [main/…/Packages.gz, "2626", 47c154b7…]
  "package index (Packages)":
    columns: [package, size, checksum (SHA256), index]
    rows:
      - [acme-report 1.0, "956", 724dba82…, main/…/Packages.gz]
  "repo1 sends":
    columns: [file, size, checksum (sha256sum), entry]
    rows: []
simulate:
  - caption: "apt update checks InRelease's signature with the key Signed-By names: /etc/apt/keyrings/company-archive.asc."
    mark: {"signed list (InRelease)": {main/…/Packages.gz: info}}
  - caption: "Packages.gz arrives: 2626 bytes, SHA256 47c154b7…, the line in InRelease. apt keeps the index."
    mark: {"signed list (InRelease)": {main/…/Packages.gz: ok}, "package index (Packages)": {acme-report 1.0: ok}}
  - caption: "The honest mirror sends acme-report_1.0_all.deb. Its size and SHA256 match the entry in Packages, though the .deb has no signature of its own."
    tables: {"repo1 sends": {set: [[acme-report_1.0_all.deb, "956", 724dba82…, acme-report 1.0]]}}
    mark: {"repo1 sends": {acme-report_1.0_all.deb: ok}}
  - caption: "One byte is added to the file on repo1. It is now 957 bytes, SHA256 4f9b8d95…; apt refuses it: 'File has unexpected size (957 != 956)'."
    tables: {"repo1 sends": {set: [[acme-report_1.0_all.deb, "957", 4f9b8d95…, acme-report 1.0]]}}
    mark: {"repo1 sends": {acme-report_1.0_all.deb: {size: bad, checksum (sha256sum): bad}}}
  - caption: "To get a changed file past apt, an attacker must change Packages, then InRelease, then sign it without the private key. All the trust rests on that one key."
    mark: {"signed list (InRelease)": {main/…/Packages.gz: info}}
```

```quiz
question: "Debian .deb files usually carry no signature of their own. Why is a package from a Debian mirror still trustworthy?"
choices:
  - text: "Its checksum is listed in Packages, whose checksum is listed in the signed InRelease file"
    correct: true
    why: "The chain of checksums ends in one signature that apt verifies with the repository's key."
  - text: "Because mirrors are only run by Debian developers"
    why: "Anyone can run a mirror; the signature is what makes that safe."
  - text: "Because apt downloads over an encrypted connection"
    why: "The check works whatever the connection; the trust comes from the signed index and the key, not the transport."
```

## Distribution packages against Flatpak

Everything so far describes **distribution packages**: software built by the distribution's own packagers,
from one shared pool, against shared libraries. A shared library—such as an encryption library—is packaged
once, and every program that needs it depends on that single package.

Debian Policy makes this a rule: a
package should not embed its own copy of code that Debian already ships as a library. Duplicated code wastes
space and, more importantly, makes security vulnerabilities much harder to patch. With shared libraries,
fixing the library once fixes every program that loads it.

**Flatpak** makes the opposite trade-off. Its documentation calls it "a framework for distributing desktop
applications across various Linux distributions". A Flatpak app is not built against your distribution at
all. Instead, it runs on a **runtime**—a shared base of libraries provided by Flatpak—and bundles any extra
libraries inside the app itself. It installs from its own repositories, called **remotes**, and runs inside
a sandbox.

The benefit is reach and speed: the same app works on Debian, Fedora, or any other distribution, and its
developer can ship updates without waiting for distribution packagers. The cost is maintenance. Flatpak's
own documentation warns that bundling places a greater maintenance burden on the app's developer, who now
owns updates for every bundled library.

**Snap** and **AppImage** (a single self-contained file) are two more ways to ship distribution-independent
apps. `pkg-reading-flatpak` covers all three and explains when each fits. On a server, the rule for this
module stays simple: system software comes from distribution packages, through `apt` or `dnf`.

```show
title: "A library fix: shared against bundled"
text: "Step through one security fix to a library, used by two distribution programs and two Flatpak apps. Each line means 'loads its copy of the library from'."
simplifies: "Two programs on each side; a real fix also needs the running programs restarted, and a runtime can be shared by many apps. App B still runs on a runtime for its other libraries; only its own copy of this library is drawn."
stage:
  nodes:
    lib: {at: [200, 40], icon: "📚", label: "libcrypto (distro)"}
    prog1: {at: [60, 220], icon: "⚙", label: mail server}
    prog2: {at: [340, 220], icon: "⚙", label: web server}
    runtime: {at: [560, 40], icon: "📚", label: "libcrypto in the runtime"}
    app1: {at: [560, 220], icon: "🖼", label: "app A"}
    own: {at: [800, 40], icon: "📚", label: "app B's own libcrypto"}
    app2: {at: [800, 220], icon: "🖼", label: "app B"}
  links:
    - lib-prog1
    - lib-prog2
    - runtime-app1
    - own-app2
tables:
  "fixed?":
    columns: [program, "fixed?"]
    rows:
      - [mail server, "no"]
      - [web server, "no"]
      - [app A, "no"]
      - [app B, "no"]
simulate:
  - caption: "The distribution ships a fixed library package. apt or dnf upgrades it once, and both programs that load it get the fix."
    send: [{from: lib, to: prog1, label: "fixed lib", color: "#2b8a3e"}, {from: lib, to: prog2, label: "fixed lib", color: "#2b8a3e"}]
    tables: {"fixed?": {set: [[mail server, "yes"], [web server, "yes"]]}}
  - caption: "Flatpak updates the runtime. App A loads the runtime's copy, so it is fixed too."
    send: [{from: runtime, to: app1, label: "fixed lib", color: "#2b8a3e"}]
    tables: {"fixed?": {set: [[app A, "yes"]]}}
  - caption: "App B bundled its own copy inside the app. Neither update touched it, so it stays vulnerable until its developer publishes a new build."
    ports: {app2:own: {text: still old, tone: warn}}
    tables: {"fixed?": {set: [[app B, "no: waits for its developer"]]}}
  - caption: "Three of four were fixed by updates you control; the fourth depends on someone else. That is why Debian Policy forbids embedded copies, and why servers use distribution packages."
```

## Summary

- A package is one file that holds a program's files and a description of them: name, version, processor and what else the program needs.
- A Debian package is an ar archive with three members: the format version, the control archive and the data archive. An RPM file has a lead, a signature, a header and a payload.
- Versions are compared by rules, not read as text. The epoch comes first, and a tilde sorts before everything, even the end of the string.
- The low layer (dpkg, rpm) installs one file and keeps the package database. The high layer (apt, dnf) reads repositories, solves dependencies and downloads.
- Alternatives and conflicts can make an early choice wrong later, so the high layer uses a solver. Its plan satisfies the rules, but only you know whether it is what you wanted.
- On Debian, one signature on the InRelease file protects the package index, and the index protects each package file. On RPM systems, each package carries its own signature, and the index can be signed too.
- A signature proves who made a file, not that it is the newest one. An expiry date on the index limits how long old data can pass as current.
- Distribution packages share libraries, so one library fix reaches every program that loads it. A Flatpak app may bundle its own copies, which its developer has to update.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Package | One file holding a program, a description of it and a list of what else it needs | What is inside a package |
| Metadata | The facts about a package: its name, version, dependencies and more | What is inside a package |
| Maintainer script | A small program that runs before or after a package is unpacked or removed | What is inside a package |
| Dependency | Something that must be installed before the package can work | The packing slip |
| Virtual package | A shared name that exists only in other packages' Provides fields | The packing slip |
| Conffile | A configuration file whose local edits survive an upgrade on Debian | The packing slip |
| Epoch | A number compared before the rest of the version; zero when omitted | The packing slip |
| Package database | The low layer's record of what is installed and which files it owns | Two layers |
| Solver | The part that searches for a set of packages breaking no rule | Why dependencies need a solver |
| Transaction | The list of packages to install, upgrade and remove, shown before anything changes | Why dependencies need a solver |
| Repository | A server holding package files and an index of them | Repositories, and why you can trust them |
| Runtime | A shared base of libraries that Flatpak apps run on | Distribution packages against Flatpak |

## Check your understanding

1. What are the three members of a `.deb` file, in order, and what does each hold?

   <details class="deeper"><summary>Answer</summary>

   `debian-binary` (the format version), `control.tar` (the control file, conffiles list, checksums and
   maintainer scripts), and `data.tar` (the files, laid out from `/`).

   </details>

2. Which is newer, `2.0~beta1-1` or `2.0-1`? And `1:0.9-1` or `2.0-1`?

   <details class="deeper"><summary>Answer</summary>

   `2.0-1` is newer than `2.0~beta1-1`, because a tilde sorts before anything, even the end of the string.
   `1:0.9-1` is newer than `2.0-1`, because the epoch, 1 against 0, is compared first.

   </details>

3. What does apt or dnf do that dpkg or rpm doesn't?

   <details class="deeper"><summary>Answer</summary>

   They read repository indexes, solve for a set of packages that satisfies every dependency and conflict,
   download and check the files, and hand them to the low layer in a safe order.

   </details>

4. Why is choosing packages a problem for a solver, rather than a simple list?

   <details class="deeper"><summary>Answer</summary>

   Alternatives, versions and conflicts mean an early choice can turn out wrong later. Choosing a set that
   satisfies every rule at once is Boolean satisfiability, so the tools search, and back out of bad choices.

   </details>

5. Name the file whose signature apt checks first, and the setting that makes dnf check each package's
   signature.

   <details class="deeper"><summary>Answer</summary>

   `InRelease` (or `Release` with `Release.gpg`), checked with the key named in `Signed-By`. On dnf,
   `gpgcheck=1` in the repository's `.repo` file, with the key in `gpgkey`.

   </details>

## Where you'll see this

- `pkg-debian-apt`: apt install, remove, purge, search and show, and the plan apt shows before it acts.
- `pkg-debian-dpkg`: the dpkg database, which package owns a file, installing a `.deb` by hand.
- `pkg-debian-repositories`: deb822 `.sources` files, `Signed-By` keys and a local repository.
- `pkg-rpm-dnf`: dnf install, remove, info, provides and history.
- `pkg-rpm-rpm`: querying the rpm database and verifying installed files.
- `pkg-rpm-repositories`: `.repo` files, `gpgcheck`, and a repository built with `createrepo_c`.
- `pkg-libraries`: the shared libraries that dependencies are so often about.
- `pkg-reading-flatpak`: Flatpak, Snap and AppImage, and when to use which.
- `pkg-troubleshooting`: a repository that won't load, a broken dependency, a missing library.

## Reference

- [Ubuntu Server documentation, Package management](https://documentation.ubuntu.com/server/how-to/software/package-management/): APT as the recommended way to install Debian packages, dpkg unable to download packages or their dependencies (Introduction)
- [Fedora Docs, Using the DNF software package manager](https://docs.fedoraproject.org/en-US/quick-docs/dnf/): DNF the default package management tool in Fedora, DNF5 by default since Fedora 41 (Introduction)
- Red Hat, [Managing software with the DNF tool, RHEL 9](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/managing_software_with_the_dnf_tool/index): RHEL 9 software from RPM repositories with DNF (Introduction)
- [deb(5)](https://manpages.debian.org/trixie/dpkg-dev/deb.5.en.html): the ar archive, `debian-binary`, `control.tar`, `data.tar` and their order (What is inside a package)
- [deb-control(5)](https://manpages.debian.org/trixie/dpkg-dev/deb-control.5.en.html): binary package control fields (The packing slip)
- [RPM v4 package format](https://rpm-software-management.github.io/rpm/manual/format_v4.html): lead, signature, header, cpio payload (What is inside a package)
- [rpm.org](https://rpm.org/): "RPM Package Manager (RPM)" (What is inside a package)
- Debian Documentation Project, ["A Brief History of Debian", chapter 4 "A Detailed History"](https://www.debian.org/doc/manuals/project-history/detailed.en.html), debian.org: Debian begun in August 1993 by Ian Murdock, 0.91 in January 1994 without dependencies (4.1), source-only packages first considered, Murdock's first dpkg, Ian Jackson's dpkg-deb and the dpkg front end with Depends and Conflicts, most of 1994 spent on dpkg (4.2), Debian 2.1 with APT released 9 March 1999 (4.4) (What is inside a package, Introduction)
- [Mancinelli et al., Managing the Complexity of Large Free and Open Source Package-Based Software Distributions (Automated Software Engineering conference, 2006)](https://xavierleroy.org/publi/edos-ase06.pdf): `.deb` and RPM compared, installability encoded as satisfiability, the Mandriva 2006 result (What is inside a package, Why dependencies need a solver)
- [Debian Policy, chapter 7: Declaring relationships between packages](https://www.debian.org/doc/debian-policy/ch-relationships.html): Depends, Recommends, Breaks, Conflicts, virtual packages, alternatives (The packing slip)
- [Debian Policy, chapter 5: Control files and their fields](https://www.debian.org/doc/debian-policy/ch-controlfields.html): the Version format, epochs and the tilde (The packing slip)
- [Debian Policy, chapter 10: Files](https://www.debian.org/doc/debian-policy/ch-files.html): conffiles kept on upgrade and removal, deleted on purge (The packing slip)
- [Debian Policy, chapter 4: Source packages, §4.13](https://www.debian.org/doc/debian-policy/ch-source.html): embedded code copies and security (Distribution packages against Flatpak)
- [rpm-dependencies(7)](https://rpm-software-management.github.io/rpm/man/rpm-dependencies.7): capabilities, Requires, Provides, Conflicts, weak dependencies, file provides (The packing slip)
- [rpm-spec(5)](https://rpm-software-management.github.io/rpm/man/rpm-spec.5): `%config`, `%config(noreplace)`, `.rpmnew` and `.rpmsave` (The packing slip)
- [apt-get(8)](https://manpages.debian.org/trixie/apt/apt-get.8.en.html): `--no-install-recommends` (The packing slip)
- [dpkg(1)](https://manpages.debian.org/trixie/dpkg/dpkg.1.en.html): dpkg as a medium-level tool, apt as its front-end, package states, `/var/lib/dpkg/status` (Two layers)
- [Fedora change: Relocate RPM to /usr](https://fedoraproject.org/wiki/Changes/RelocateRPMToUsr): `/usr/lib/sysimage/rpm` and the link at `/var/lib/rpm` (Two layers)
- [dnf on GitHub](https://github.com/rpm-software-management/dnf): dnf built on RPM, libsolv, hawkey and librepo (Two layers)
- [DNF User's Frequently Asked Questions (FAQ)](https://dnf.readthedocs.io/en/latest/user_faq.html), DNF documentation: what DNF stands for (Introduction)
- [dnf command reference](https://dnf.readthedocs.io/en/latest/command_ref.html): makecache, history, provides (Two layers)
- [dnf.conf(5)](https://dnf.readthedocs.io/en/latest/conf_ref.html): `gpgcheck`, `repo_gpgcheck`, `gpgkey`, `install_weak_deps`, `/etc/yum.repos.d` (The packing slip, Repositories)
- [libsolv](https://github.com/openSUSE/libsolv): a dependency solver using a satisfiability algorithm (Why dependencies need a solver)
- [dnf5 on GitHub](https://github.com/rpm-software-management/dnf5): dnf5 powered by libsolv (Why dependencies need a solver)
- [LWN, Debian's apt 3.0](https://lwn.net/Articles/1017315/): solver3 described by its author (Why dependencies need a solver)
- [Ubuntu Discourse, Evaluating the new APT solver in 25.04](https://discourse.ubuntu.com/t/evaluating-the-new-apt-solver-in-25-04/55618): `--solver 3.0`, fallback use, satisfiability's worst case (Why dependencies need a solver)
- [Debian package tracker, apt in trixie](https://packages.debian.org/trixie/apt): apt 3.0.4 in Debian 13 (Why dependencies need a solver, Introduction)
- [Debian wiki, SecureApt](https://wiki.debian.org/SecureApt): the chain from the signed Release file to each package (Repositories)
- [Debian wiki, DebianRepository/Format](https://wiki.debian.org/DebianRepository/Format): InRelease, Release.gpg, checksum fields, Packages, `dists/` and `pool/` (Repositories)
- [sources.list(5)](https://manpages.debian.org/trixie/apt/sources.list.5.en.html): deb822 `.sources` files and `Signed-By` (Repositories)
- [Debian 13 release notes, upgrading](https://www.debian.org/releases/trixie/release-notes/upgrading.en.html): the move to deb822 `.sources` files (Repositories)
- [apt debian/NEWS](https://salsa.debian.org/apt-team/apt/-/raw/3.0.3/debian/NEWS): Sequoia for OpenPGP verification, apt-key no longer used, Signed-By (Repositories)
- [createrepo_c(8)](https://man.archlinux.org/man/createrepo_c.8.en): repodata, `repomd.xml`, SHA256 by default (Repositories); the list of metadata types was read from AlmaLinux 9's [BaseOS repomd.xml](https://repo.almalinux.org/almalinux/9/BaseOS/x86_64/os/repodata/repomd.xml)
- [Flatpak documentation, Introduction](https://docs.flatpak.org/en/latest/introduction.html) and [Dependencies](https://docs.flatpak.org/en/latest/dependencies.html): desktop applications, runtimes, bundling's maintenance burden (Distribution packages against Flatpak)
- Edward C. Bailey, *Maximum RPM*, Red Hat: [chapter 1, "An Introduction to Package Management"](http://ftp.rpm.org/max-rpm/ch-intro-to-rpm.html) (20,000 files, a couple hundred packages, a package that knows how to install itself) and ["RPM Design Goals"](http://ftp.rpm.org/max-rpm/s1-intro-to-rpm-rpm-design-goals.html) (why Red Hat wrote RPM) (What is inside a package)
- [deb-old(5)](https://manpages.debian.org/trixie/dpkg-dev/deb-old.5.en.html): the package format before Debian 0.93 (What is inside a package)
- [Debian Policy, appendix: Configuration file handling](https://www.debian.org/doc/debian-policy/ap-pkg-conffiles.html): how dpkg compares the old, new and local copy of a conffile (The packing slip)
- Robert G. Brown, [Yum (Yellowdog Updater, Modified) HOWTO: Introduction](https://webhome.phy.duke.edu/~rgb/General/yum_HOWTO/yum_HOWTO/yum_HOWTO-1.html), Duke University: yup, yum, Seth Vidal and Michael Stenner, "dependency hell" (Introduction)
- [Fedora change: Replace Yum With DNF](https://fedoraproject.org/wiki/Changes/ReplaceYumWithDNF), Fedora Project Wiki: DNF forked from yum in January 2012, and the reasons for the change (Introduction)
- Michael Schroeder, [libsolv-history](https://raw.githubusercontent.com/openSUSE/libsolv/master/doc/libsolv-history.txt), libsolv documentation: how the solver came about in 2007, and why a plain satisfiability solver was not enough (Why dependencies need a solver)
- Justin Cappos, Justin Samuel, Scott Baker and John H. Hartman (University of Arizona), ["A Look In the Mirror: Attacks on Package Managers"](https://theupdateframework.github.io/papers/attacks-on-package-managers-ccs2008.pdf), Association for Computing Machinery (ACM) Conference on Computer and Communications Security, 2008: mirrors obtained with false credentials, replay and freeze attacks, the ranking of signature schemes (Repositories)
