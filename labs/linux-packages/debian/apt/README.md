# apt: installing and removing software

## Introduction

**What apt is.** apt, the Advanced Package Tool (APT), is the upper of Debian's two package layers. It knows which packages your repositories offer, works out what else a package needs, downloads it all and hands the files to dpkg, the lower layer. `pkg-primer` tells how Debian came to split the work that way; this lab puts the upper layer to use.

**The problem it solves, and how apt began.** Before apt, dpkg could check dependencies but could not go and fetch packages, and people chose their packages in an interface called dselect. In 1997
Debian's release manager, Brian White, commissioned a replacement for dselect, code-named Deity. The first
working version, called dpkg-get, was only meant as a test program for the library underneath the new
interface
([Wikipedia, APT, citing the project's mailing list](https://en.wikipedia.org/wiki/APT_(software))). APT
first shipped in Debian 2.1, on 9 March 1999, and Debian's own history credits it with "a new paradigm for
package acquisition and installation"
([Debian releases](https://www.debian.org/doc/manuals/project-history/releases.en.html)).

**Where it's used today.** apt is Debian's main package manager ([Debian wiki, Apt](https://wiki.debian.org/Apt)), and Ubuntu's server documentation recommends it for installing Debian packages ([Ubuntu Server documentation, Package management](https://documentation.ubuntu.com/server/how-to/software/package-management/)).

**Where this lab fits.** This is the first of three labs in the *Debian packages: apt and dpkg* series. `pkg-debian-dpkg` looks under apt at dpkg and its database, and `pkg-debian-repositories` adds a vendor's repository and one of your own. The Red Hat series, starting with `pkg-rpm-dnf`, does the same jobs with dnf.

## Before you start

- `pkg-primer`: what a package, a repository and a dependency are, and why the index is signed.

## Scenario

`srv1` is a Debian server on a site with no Internet. Its software comes from the company mirror `repo1`.
The mirror serves two kinds of package: Debian packages the company has approved, and the company's own
tools. It serves them over the Hypertext Transfer Protocol (HTTP), the protocol of the web.

The operations team wants the company's report tool, `acme-report`, on `srv1`. You install it and see what
came with it. Then you take it away again without leaving anything behind. Last, you install `jq` for good
and hold it at the version the team tested.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13 "trixie", apt 3.0.4, dpkg 1.22.22) | the server you administer | `eth1` `192.168.28.10/24` |
| `repo1` | Linux (Debian 13, nginx) | the company package mirror, `http://repo1.lab.example/` on Transmission Control Protocol (TCP) port 80 | `eth1` `192.168.28.1/24` |

> **What's real here.** Each node is a container on the lab's virtual machine, sharing its kernel. That
> doesn't matter for this lab: installing and removing packages is ordinary file work, done by ordinary
> programs. `apt` and `dpkg` on `srv1` are the real Debian 13 programs, and every download, unpack and
> removal you see really happens. Two things are stand-ins:
>
> - **The mirror is small.** PYITE runs without Internet access, so nothing comes from Debian's own
>   servers: on `srv1` they are switched off. `repo1` plays the company mirror instead. It holds only the
>   few real Debian packages these labs use (such as `jq`, its libraries, `tree` and `hello`), stored in the
>   lab image, plus `acme-report`, which `repo1` builds when the lab starts. The company's signing key is
>   also made at start-up.
> - **The cards are animations.** The `show` cards replay the HTTP requests `apt` makes. The requests
>   themselves are real: `repo1` logs each one in `/var/log/nginx/access.log`.

## Concepts for this lab

### Two tools, two jobs

`pkg-primer` explains the two layers of package management. Here is the part you need.

- **dpkg** is the low layer. It installs and removes package files (`.deb`), and it keeps the record of
  what is installed.
- **apt** (Advanced Package Tool, APT) sits on top. It knows which packages exist in your repositories. It
  works out what else a package needs, downloads it all, and hands the files to dpkg in a safe order.

Think of a restaurant: apt is the waiter who takes the order and fetches what's needed, dpkg is the cook
who does the work. You type `apt`; dpkg does the unpacking underneath. You'll see its messages in apt's
output ("Unpacking…", "Setting up…").

`apt` is meant for people at a keyboard. Its command-line interface (CLI) "may change behavior between
versions", so scripts should use `apt-get` and `apt-cache` instead. They offer the same features (apt(8),
"Script usage"). This lab's solution scripts do exactly that. When its output goes into a pipe or a file
instead of a terminal, `apt` prints a reminder of this: it "does not have a stable CLI interface"
(measured: the warning appears with a pipe, not in the lab terminal).

### Where apt looks: sources and lists

apt reads the list of repositories it may use from `/etc/apt/sources.list.d/*.sources`. On `srv1` there
are two files:

- `debian.sources`: Debian's own servers, switched off with `Enabled: no` because the site has no Internet.
- `company.sources`: points at `http://repo1.lab.example/debian`.

`pkg-debian-repositories` reads those files line by line.

Here is the surprise for newcomers: when you install, apt never asks the repository "do you have jq?". It
answers from its own copy of each repository's index, kept in `/var/lib/apt/lists/`. It's like a printed
catalog at home: you order from the catalog, and only a new catalog tells you about new products.

In this lesson's own reasoning, the design trades freshness for speed and certainty. With the whole catalog at home, apt can search,
compare versions and work out a complete plan before it downloads a single package, and it can check that
catalog's signature once instead of trusting many separate answers.

What you pay is that the copy ages. A
fix published a minute ago doesn't exist for your server until the next refresh, which is why the manual
says an update "should always be performed before an upgrade"
([apt-get(8)](https://manpages.debian.org/trixie/apt/apt-get.8.en.html)).

`apt update` fetches the new catalog. apt-get(8) calls it "resynchronize the package index files from
their sources". On a fresh server `/var/lib/apt/lists/` is empty, so apt knows no packages at all.

These are the files `apt` reads from `repo1`:

| File on `repo1` | What it holds |
|---|---|
| `dists/company/InRelease` | the repository's description, the checksums of its index files, and an OpenPGP signature (the standard public-key signing format) over all of it |
| `dists/company/main/binary-arm64/Packages.gz` | one entry per package: name, version, dependencies, file name under `pool/` and its checksum |
| `pool/main/*.deb` | the package files themselves |

The `arm64` in the path is the processor architecture of the host running the lab. On most personal
computers and servers it reads `amd64`.

### Manual and automatic packages

`acme-report` needs `jq`. When you install `acme-report`, apt installs both, but it remembers the
difference:

- You asked for `acme-report`, so it is **manual**.
- `jq` came along only to satisfy a dependency, so it is **automatic**.

apt keeps that mark in `/var/lib/apt/extended_states` (apt-mark(8)). `apt-mark showauto` and
`apt-mark showmanual` print it.

(This and the next paragraph are the lesson's own reasoning, not a quotation from the manual.) Without the mark, nobody could clean up safely. Look at a server three years old: is that library there
because someone needs it, or because it came along with a tool removed long ago? From the package list
alone, you can't tell. The mark writes the reason down at the only moment it is known, during the install.

It is only as good as the reasons people gave, though. apt sees dependencies between *packages*. It can't
see that a script of yours calls a program that happened to arrive as a dependency.

The mark matters later. An automatic package that no manual package needs any more is garbage, and
`apt autoremove` collects it.

### Configuration files: remove against purge

A package may declare some of its files under `/etc` as **conffiles**: configuration files the
administrator is expected to edit. dpkg treats them with care, so your edits aren't lost.

- `apt remove` deletes the program but "leaves its configuration files on the system" (apt-get(8)).
- `apt purge` deletes the configuration files too.

In the lesson's own reading, two commands exist because "take it away" can mean two things. You may be removing a program to reinstall
it tomorrow, and want your settings back. Or you may be done with it for good. Deleting the settings by
default would be the mistake you can't undo, so the gentle command is the one with the plain name.

dpkg's care goes further than people expect. If *you* delete a conffile by hand, reinstalling the package
does not bring it back. Debian Policy explains that for some programs a missing file has an effect that is
hard to get any other way, so an absence counts as your decision too
([Debian Policy, conffile appendix](https://www.debian.org/doc/debian-policy/ap-pkg-conffiles.html)).
Purging removes the configuration files too (dpkg(1), package states), so a later install should bring the packaged copy back; the lesson has not tested this.

Between the two, the package is in a state dpkg calls `config-files`: "only the configuration files …
exist on the system" (dpkg(1)). The first two letters of each `dpkg -l` line show the state. The first
letter is what you asked for; the second is where the package is now:

| `dpkg -l` | Desired action | State | You'll see it after |
|---|---|---|---|
| `ii` | install | installed | `apt install` |
| `rc` | remove | config-files | `apt remove` |
| (no line) | purge | not-installed | `apt purge` |
| `hi` | hold | installed | `apt-mark hold` |

### Hold

A **hold** tells apt and dpkg to keep a package at its version. dpkg(1) says it means "no automatic new
installs, upgrades or removals" unless you ask for them explicitly ("Package selection states"). Teams use
it to keep a tested version while the rest of the server is upgraded.

A hold fits neatly into the table above. It isn't a separate list somewhere; it is one of the possible
answers to "what did the administrator ask for?", next to install, remove and purge
([dpkg(1), package selection states](https://manpages.debian.org/trixie/dpkg/dpkg.1.en.html)). That is why
it shows up as the *first* letter: the package's state on disk hasn't changed at all, only your wish has.

What it buys is predictability. What it costs is attention, because a held package stops receiving
everything, security fixes included, until somebody remembers to lift the hold.

## Part 1 — Refresh the lists, then install

### The idea

Installing takes two separate trips to the mirror.

1. `apt update` fetches the indexes, which are small.
2. `apt install` reads them, plans, and only then fetches the package files it needs.

Until the first trip has happened, apt can't install anything, because it doesn't know any package exists.

```show
title: "apt update, then apt install"
text: "Step through the HTTP requests srv1 sends to repo1, and what apt knows after each."
simplifies: "Each request and its answer are drawn as one arrow each way; the TCP connection, HTTP headers and the four .deb answers are left out. Sizes are from the lab's own output."
tables:
  "srv1: what apt knows":
    columns: [item, state]
    rows:
      - ["/var/lib/apt/lists", empty]
      - [acme-report, "not found"]
start:
  ports: {srv1:eth1: {text: "lists empty", tone: warn}}
simulate:
  - caption: "apt install acme-report with empty lists: apt has no index to look in, so it answers 'Unable to locate package' without contacting repo1."
    tables: {"srv1: what apt knows": {set: [[acme-report, "Unable to locate"]]}}
  - caption: "apt update asks repo1 for the signed InRelease file of the suite 'company'. apt checks its signature with the company key."
    send: [{from: srv1, to: repo1, label: "GET InRelease", color: "#1c7ed6"}, {from: repo1, to: srv1, label: "200 · 1391 B", color: "#c2255c", at: 1.4}]
    tables: {"srv1: what apt knows": {set: [["/var/lib/apt/lists", "InRelease"]]}}
  - caption: "InRelease lists the checksum of the Packages index. apt fetches it and checks it against that checksum."
    send: [{from: srv1, to: repo1, label: "GET Packages.gz", color: "#1c7ed6"}, {from: repo1, to: srv1, label: "200 · 2625 B", color: "#c2255c", at: 1.4}]
    tables: {"srv1: what apt knows": {set: [["/var/lib/apt/lists", "InRelease, Packages"], [acme-report, "1.0, Depends: jq"]]}}
    ports: {srv1:eth1: {text: "lists fresh", tone: ok}}
  - caption: "apt install acme-report: apt solves the dependencies from the index alone (jq, which needs libjq1 and libonig5) and fetches four .deb files from pool/."
    send: [{from: srv1, to: repo1, label: "GET libonig5 .deb", color: "#e8590c"}, {from: srv1, to: repo1, label: "GET libjq1 .deb", color: "#e8590c", at: 0.5}, {from: srv1, to: repo1, label: "GET jq .deb", color: "#e8590c", at: 1.0}, {from: srv1, to: repo1, label: "GET acme-report .deb", color: "#e8590c", at: 1.5}]
  - caption: "apt checks each file against its checksum in Packages and hands them to dpkg, libraries first. In the end four packages are installed: acme-report marked manual, the other three automatic. Part 2 uses that mark."
    tables: {"srv1: what apt knows": {set: [[acme-report, "installed (manual)"], ["jq libjq1 libonig5", "installed (automatic)"]]}}
```

**Predict.** You run `apt install acme-report` before `apt update`. Will apt try to reach `repo1`, and what
will it say?

**Task 1.** Make `apt` find `acme-report`, install it, and save its output in `/root/report.json`. You'll
know it worked when `apt-mark showauto` lists the three packages apt added for it, and the report says
`"status": "ok"`.

First, see the failure. `ls` shows what is in apt's lists directory; then you ask apt to install.

```bash on:srv1
ls /var/lib/apt/lists/
apt install acme-report
```

| Command | What it does |
|---|---|
| `ls /var/lib/apt/lists/` | lists apt's local copies of the repository indexes |
| `apt install acme-report` | asks apt to plan and install the package named `acme-report` |

```text
Reading package lists...
Building dependency tree...
Reading state information...
Error: Unable to locate package acme-report
```

`ls` printed nothing: the lists are empty. apt read its (empty) lists, built its picture of the system,
and found no package of that name.

Now refresh the lists, look at what apt knows, and install:

```bash on:srv1
apt update
ls /var/lib/apt/lists/
apt show acme-report
apt policy acme-report
```

| Command | What it does |
|---|---|
| `apt update` | fetches each enabled repository's signed `InRelease` and its `Packages` index |
| `ls /var/lib/apt/lists/` | shows the index copies apt just saved |
| `apt show acme-report` | prints the package's entry from the index: version, dependencies, size, source |
| `apt policy acme-report` | shows the installed version, the version apt would install (the **candidate**), and where each comes from |

```text
…
Get:1 http://repo1.lab.example/debian company InRelease [1391 B]
Get:2 http://repo1.lab.example/debian company/main arm64 Packages [2625 B]
Fetched 4016 B in 0s (185 kB/s)
Reading package lists...
Building dependency tree...
Reading state information...
All packages are up to date.
auxfiles
lock
partial
repo1.lab.example_debian_dists_company_InRelease
repo1.lab.example_debian_dists_company_main_binary-arm64_Packages.lz4
…
Package: acme-report
Version: 1.0
Priority: optional
Section: admin
Maintainer: Lab Operations <ops@lab.example>
Installed-Size: unknown
Depends: jq
Download-Size: 952 B
APT-Sources: http://repo1.lab.example/debian company/main arm64 Packages
Description: company report tool
…
acme-report:
  Installed: (none)
  Candidate: 1.0
  Version table:
     1.0 500
        500 http://repo1.lab.example/debian company/main arm64 Packages
```

How to read it:

- **`Get:1` and `Get:2`** are the two downloads, with their sizes: 1391 + 2625 = 4016 bytes, the
  `Fetched` total.
- **The `ls` lines** ending in `InRelease` and `Packages.lz4` are the saved copies. apt names each file
  after the repository's address.
- **`apt show`** gives the version (`1.0`), the dependency (`Depends: jq`) and the download size (`952 B`).
  `APT-Sources` says which repository offers it.
- **`apt policy`**: `Installed: (none)` means not installed yet; `Candidate: 1.0` is what apt would
  install. The `500` is that version's priority, explained below.

Now install it. `-y` is "automatic yes to prompts" (apt-get(8)): apt doesn't stop to ask whether to go
ahead with its plan.

```bash on:srv1
apt install -y acme-report
```

```text
…
Installing:
  acme-report

Installing dependencies:
  jq  libjq1  libonig5

Summary:
  Upgrading: 0, Installing: 4, Removing: 0, Not Upgrading: 0
  Download size: 412 kB
  Space needed: 1299 kB / 34.5 GB available

Get:1 http://repo1.lab.example/debian company/main arm64 libonig5 arm64 6.9.9-1+b1 [181 kB]
Get:2 http://repo1.lab.example/debian company/main arm64 libjq1 arm64 1.7.1-6+deb13u4 [152 kB]
Get:3 http://repo1.lab.example/debian company/main arm64 jq arm64 1.7.1-6+deb13u4 [78.4 kB]
Get:4 http://repo1.lab.example/debian company/main arm64 acme-report all 1.0 [952 B]
Fetched 412 kB in 0s (0 B/s)
…
Setting up libonig5:arm64 (6.9.9-1+b1) ...
Setting up libjq1:arm64 (1.7.1-6+deb13u4) ...
Setting up jq (1.7.1-6+deb13u4) ...
Setting up acme-report (1.0) ...
…
```

The plan comes first. "Installing" holds what you asked for; "Installing dependencies" holds what apt
added. The four downloads add up to the "Download size": 181 + 152 + 78.4 kB, plus under 1 kB for
`acme-report`, is 412 kB. Then dpkg sets each package up, one per `Setting up` line.

Finally, check the marks, read apt's log, and run the tool:

```bash on:srv1
apt-mark showauto jq libjq1 libonig5 acme-report
apt-mark showmanual acme-report
tail -4 /var/log/apt/history.log
acme-report > /root/report.json
cat /root/report.json
```

| Command | What it does |
|---|---|
| `apt-mark showauto <packages>` | prints those of the named packages that are marked automatic |
| `apt-mark showmanual acme-report` | prints `acme-report` if it is marked manual |
| `tail -4 /var/log/apt/history.log` | the last four lines of apt's log: one entry per apt run |
| `acme-report > /root/report.json` | runs the tool and saves what it prints in the file |

```text
jq
libjq1
libonig5
acme-report
Start-Date: 2026-12-16  05:26:04
Commandline: apt install -y acme-report
Install: libonig5:arm64 (6.9.9-1+b1, automatic), acme-report:arm64 (1.0), jq:arm64 (1.7.1-6+deb13u4, automatic), libjq1:arm64 (1.7.1-6+deb13u4, automatic)
End-Date: 2026-12-16  05:26:04
{
  "host": "srv1",
  "title": "Daily report",
  "status": "ok"
}
```

`showauto` printed three names, not four: `acme-report` is missing because it is manual, and
`showmanual` printed it on the next line. The log entry has four lines: when the run started, the command,
the packages installed (each dependency tagged `automatic`), and when it ended. The last lines are the
report, which says `"status": "ok"`.

### What happened

The first `apt install` never touched the network. With no index, apt had nothing to search.

`apt update` made exactly two requests: the signed `InRelease`, and the `Packages` index it vouches for.
`repo1`'s web server log shows them as `GET /debian/dists/company/InRelease` and
`GET …/binary-arm64/Packages.gz`. apt stores the index recompressed, hence the `.lz4` ending in the lists.

Everything after the first request depends on the signature in that file. The index is believed because its checksum is in the signed file, and each package
is believed because its checksum is in the index.

<details class="deeper"><summary>Going deeper: since when apt checks the signature</summary>

apt has checked the signature on a repository's Release
file since version 0.6, and has insisted on recent authentication information since version 1.1
([apt-secure(8)](https://manpages.debian.org/trixie/apt/apt-secure.8.en.html)).

</details>

From that index alone, `apt show` knew the version, the dependency and the download size. The `500` in
`apt policy` is the priority apt gives every version it could install (apt_preferences(5)). With one
source offering one version, apt simply picks that one.

The install plan named `acme-report` under "Installing" and the rest under "Installing dependencies". The
history log records the same split, with the word `automatic`. dpkg set up the libraries before `jq`, and
`jq` before `acme-report`, so nothing was configured before what it needs. That order is why the next Part
can clean up so precisely.

```quiz
question: "srv1 has been running for a month since its last apt update. Someone added a new version of acme-report to repo1 yesterday. What does apt install acme-report do today?"
choices:
  - text: "Installs the old version: apt plans from its local copy of the index, which doesn't know the new one"
    correct: true
    why: "apt install reads /var/lib/apt/lists; only apt update fetches a newer Packages index."
  - text: "Asks repo1 for the newest version and installs that"
    why: "apt doesn't ask the repository at install time; it only downloads the .deb files its own index names."
  - text: "Refuses, because the lists are more than a month old"
    why: "apt install doesn't check how old the lists are; it plans with what it has."
```

## Part 2 — Remove, purge, autoremove

### The idea

Uninstalling has three levels, and each leaves less behind.

1. `remove` takes the program away and keeps your edited configuration, in case you install it again.
2. `purge` takes the configuration too.
3. Neither touches the dependencies, because apt doesn't assume nobody else needs them. `autoremove`
   removes the automatic packages that no manual package depends on any more.

```show
title: "Three levels of uninstalling acme-report"
text: "Step through remove, purge and autoremove, and what srv1 keeps after each. A dash means the package has no such file."
simplifies: "libjq1 and libonig5 share one row; the dpkg state comes from dpkg -l, the mark from apt-mark. No traffic: removing needs nothing from the mirror."
scene: {type: table, from: "pkg-debian-apt, apt 3.0.4 and dpkg 1.22.22 on Debian 13 (this workbook's output)"}
tables:
  "srv1: packages":
    columns: [package, state (dpkg -l), why installed, settings file (conffile)]
    rows:
      - [acme-report, installed (ii), "you asked (manual)", "present, 21 B"]
      - [jq, installed (ii), "a dependency (auto)", "—"]
      - ["libjq1, libonig5", installed (ii), "a dependency (auto)", "—"]
simulate:
  - caption: "After Task 1: four packages installed. apt-mark showauto names jq, libjq1 and libonig5; acme-report is manual."
  - caption: "apt remove acme-report: the program goes, the conffile stays. dpkg -l shows rc: desired remove, state config-files."
    tables: {"srv1: packages": {set: [[acme-report, "removed, settings kept (rc)", "—", "present, 21 B"]]}}
    mark: {"srv1: packages": {acme-report: {state (dpkg -l): warn}}}
  - caption: "apt says jq, libjq1 and libonig5 are 'no longer required', and leaves them installed."
    mark: {"srv1: packages": {jq: info, "libjq1, libonig5": info}}
  - caption: "apt purge acme-report deletes /etc/acme-report.conf. dpkg-query now finds no package matching acme-report."
    tables: {"srv1: packages": {del: [acme-report]}}
  - caption: "apt autoremove -y --purge removes the three automatic packages. Freed space: 1299 kB, as much as Task 1 added."
    tables: {"srv1: packages": {del: [jq, "libjq1, libonig5"]}}
```

**Predict.** After `apt remove acme-report`, which of these is still on disk: `/usr/bin/acme-report`,
`/etc/acme-report.conf`, `/usr/bin/jq`?

**Task 2.** Take `acme-report` off `srv1` completely: no program, no `/etc/acme-report.conf`, no entry in
`dpkg -l`, and none of the three packages it pulled in. Do it in steps, so you can see each one.

First look at which file the package calls a conffile, then remove it:

```bash on:srv1
cat /var/lib/dpkg/info/acme-report.conffiles
apt remove -y acme-report
dpkg -l acme-report | tail -1
ls -l /etc/acme-report.conf
```

| Command | What it does |
|---|---|
| `cat /var/lib/dpkg/info/acme-report.conffiles` | prints dpkg's list of the package's conffiles |
| `apt remove -y acme-report` | removes the package and keeps its conffiles; `-y` answers yes |
| `dpkg -l acme-report \| tail -1` | the package's line in dpkg's list; `tail -1` keeps only the last line, skipping the header |
| `ls -l /etc/acme-report.conf` | shows whether the conffile is still there, with its size and date |

```text
/etc/acme-report.conf
…
The following packages were automatically installed and are no longer required:
  jq  libjq1  libonig5
Use 'apt autoremove' to remove them.

REMOVING:
  acme-report
…
Removing acme-report (1.0) ...
rc  acme-report    1.0          all          company report tool
-rw-r--r-- 1 root root 21 Dec 16 05:25 /etc/acme-report.conf
```

The `dpkg -l` line reads, left to right: the state `rc`, the name, the version `1.0`, the architecture
`all` (the package runs on any processor), and its description. `ls` found the conffile, 21 bytes long.

Next purge it, then clear out the orphaned dependencies:

```bash on:srv1
apt purge -y acme-report
dpkg -l acme-report
ls /etc/acme-report.conf
apt autoremove -y --purge
tail -3 /var/log/apt/history.log
```

| Command | What it does |
|---|---|
| `apt purge -y acme-report` | deletes the package's conffiles and its last record |
| `dpkg -l acme-report` | asks dpkg for the package again |
| `apt autoremove -y --purge` | removes every automatic package no manual one needs; `--purge` deletes their configuration too |
| `tail -3 /var/log/apt/history.log` | the end of the log entry for the last run |

```text
…
REMOVING:
  acme-report*
…
Purging configuration files for acme-report (1.0) ...
dpkg-query: no packages found matching acme-report
ls: cannot access '/etc/acme-report.conf': No such file or directory
…
REMOVING:
  jq*  libjq1*  libonig5*

Summary:
  Upgrading: 0, Installing: 0, Removing: 3, Not Upgrading: 0
  Freed space: 1299 kB

Removing jq (1.7.1-6+deb13u4) ...
Removing libjq1:arm64 (1.7.1-6+deb13u4) ...
Removing libonig5:arm64 (6.9.9-1+b1) ...
…
Commandline: apt autoremove -y --purge
Purge: libonig5:arm64 (6.9.9-1+b1), jq:arm64 (1.7.1-6+deb13u4), libjq1:arm64 (1.7.1-6+deb13u4)
End-Date: 2026-12-16  05:26:10
```

### What happened

The package itself named its conffile, and dpkg keeps that list in
`/var/lib/dpkg/info/acme-report.conffiles`.

`remove` deleted everything else and left the package at `rc`. So `dpkg -l` still listed it, with the
version whose configuration is left behind. That is why a server in service for years shows dozens of `rc`
lines: each is an `/etc` file nobody cleaned up.

`purge` deleted the conffile. The plan marked this with a `*` after the name (`acme-report*`). Afterwards
the package was gone from `dpkg -l` altogether: "no packages found".

apt pointed out the orphaned dependencies on every run, but removed them only when asked.
`autoremove --purge` removed them and their configuration in one step; `apt autopurge` does the same
(apt-get(8)). The `Freed space` of 1299 kB is the same figure as the `Space needed` when you installed:
everything Task 1 added is gone.

```quiz
question: "You run apt remove acme-report, then apt install acme-report again. What title does the report show if you had edited /etc/acme-report.conf before the remove?"
choices:
  - text: "Your edited title: remove kept the conffile, and the new install leaves it as it is"
    correct: true
    why: "In the rc state the edited file is still there. Tried on this lab: the reinstall kept the edit and asked nothing, because the package's own copy of the file had not changed."
  - text: "The package's default title: install always writes fresh configuration"
    why: "That's the point of conffiles: dpkg protects the administrator's edits. A purge first would give you the default."
  - text: "None: the conffile was deleted with the program"
    why: "That is what purge does, not remove; dpkg -l showed rc, and ls found the file."
```

## Part 3 — Holding a version

### The idea

The team tested its scripts with this version of `jq` and wants no surprises when someone upgrades the
server. This time you install `jq` on its own, so it is manual, and put it on hold.

A hold is not a lock against root. dpkg(1) still allows the change when it is "requested explicitly". What
a hold stops is apt changing the package as a side effect of something else, such as an upgrade. apt also
refuses to remove a held package without a deliberate extra option.

```show
title: "jq on hold"
text: "Step through the hold and what apt does when a command would change jq."
simplifies: "Output trimmed to the lines that matter; apt's plan before the error is left out. No traffic: a hold changes only srv1's own database."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "pkg-debian-apt, apt 3.0.4 and dpkg 1.22.22 on Debian 13 (this workbook's output)"}
simulate:
  - caption: "apt-mark hold jq changes jq's selection to hold. Nothing is downloaded or installed."
    run: {cmd: apt-mark hold jq, out: "jq set on hold.", hl: {"on hold": info}}
  - caption: "apt-mark showhold lists every held package; dpkg -l shows the hold as the first letter, h."
    run:
      cmd: "apt-mark showhold; dpkg -l jq | tail -1"
      out: |
        jq
        hi  jq             1.7.1-6+deb13u4 arm64        lightweight and flexible command-line JSON processor
      hl: {"hi": info}
  - caption: "dpkg's database holds one word for it: the Status line starts with hold instead of install."
    run:
      cmd: 'grep -A1 "^Package: jq$" /var/lib/dpkg/status'
      out: |
        Package: jq
        Status: hold ok installed
      hl: {"hold ok installed": info}
  - caption: "apt remove -y jq plans the removal, sees a held package in the plan, and stops. -y doesn't answer yes to that."
    run:
      cmd: apt remove -y jq
      out: |
        Summary:
          Upgrading: 0, Installing: 0, Removing: 1, Not Upgrading: 0
        Error: Held packages were changed and -y was used without --allow-change-held-packages.
      hl: {"Error: Held packages were changed": bad}
  - caption: "jq is still there, still held, at the version the team tested."
    run:
      cmd: dpkg -l jq | tail -1
      out: "hi  jq             1.7.1-6+deb13u4 arm64        lightweight and flexible command-line JSON processor"
      hl: {"1.7.1-6+deb13u4": ok}
```

**Predict.** With `jq` held, you run `apt remove -y jq`. Is `jq` removed, is the command refused, or does
apt ask a question?

**Task 3.** Install `jq` and hold it. You'll know it worked when `dpkg -l jq` starts with `hi` and
`apt-mark showhold` lists it:

```bash on:srv1
apt install -y jq
apt-mark hold jq
apt-mark showhold
dpkg -l jq | tail -1
grep -A1 "^Package: jq$" /var/lib/dpkg/status
```

| Command | What it does |
|---|---|
| `apt install -y jq` | installs `jq`, this time as a manual package |
| `apt-mark hold jq` | puts `jq` on hold |
| `apt-mark showhold` | lists every held package |
| `dpkg -l jq \| tail -1` | `jq`'s line in dpkg's list |
| `grep -A1 "^Package: jq$" /var/lib/dpkg/status` | finds `jq`'s entry in dpkg's database and prints it with the line after it (`-A1`) |

```text
…
Installing:
  jq

Installing dependencies:
  libjq1  libonig5
…
jq set on hold.
jq
hi  jq             1.7.1-6+deb13u4 arm64        lightweight and flexible command-line JSON processor
Package: jq
Status: hold ok installed
```

apt reinstalled the two libraries as dependencies, since Task 2 removed them. `dpkg -l` now starts with
`hi`, and the database line reads `Status: hold ok installed`.

Now try to remove it:

```bash on:srv1
apt remove -y jq
dpkg -l jq | tail -1
```

```text
…
Summary:
  Upgrading: 0, Installing: 0, Removing: 1, Not Upgrading: 0
Error: Held packages were changed and -y was used without --allow-change-held-packages.
hi  jq             1.7.1-6+deb13u4 arm64        lightweight and flexible command-line JSON processor
```

### What happened

`apt-mark hold` changed one word in dpkg's database. The `Status:` line of `jq` in `/var/lib/dpkg/status`
now starts with `hold` instead of `install`, and `dpkg -l` shows it as the first letter, `h`. Both layers,
apt and dpkg, read that word.

The removal was refused. apt planned it (the summary says "Removing: 1"), saw a held package in the plan,
and stopped. `-y` answers yes to ordinary questions, but not to changing a held package. That needs
`--allow-change-held-packages`, which apt-get(8) calls "a dangerous option". `dpkg -l` still shows `hi`.

`jq` is manual now, because you named it. Its two libraries are automatic again, so if you ever remove `jq`,
`autoremove` will take them.

```quiz
question: "jq is held on srv1. A colleague runs apt upgrade after the mirror gets jq 1.8. What happens to jq?"
choices:
  - text: "It stays at 1.7.1: a held package is not upgraded automatically"
    correct: true
    why: "A hold keeps the package at its version until it is released with apt-mark unhold, or the change is asked for explicitly."
  - text: "It is upgraded, because hold only prevents removal"
    why: "A hold blocks automatic installs, upgrades and removals alike (dpkg(1))."
  - text: "apt upgrade fails for every package until jq is unheld"
    why: "The rest of the upgrade goes ahead; apt just keeps jq back."
```

## Summary

- apt plans from its own copy of each repository's index. You saw an install fail with empty lists, and refreshed the lists to fix it.
- apt works out the plan and downloads the files; dpkg unpacks them and sets them up, libraries first.
- apt remembers why each package is there. You asked for acme-report, so it was manual; its three dependencies were automatic.
- Removing a package keeps its configuration files, and purging deletes them too. You saw the package's state change from ii to rc, and then its line disappear.
- Dependencies stay behind until autoremove collects the automatic packages that no manual package needs.
- A hold stops apt from changing a package as a side effect, and from removing it without a deliberate extra option. You held jq and saw the refusal.
- A held package also stops receiving security fixes, so holds need a regular review.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Package lists | apt's local copies of the repository indexes | Where apt looks: sources and lists |
| Manual package | A package you asked for by name | Manual and automatic packages |
| Automatic package | A package apt added only to satisfy a dependency | Manual and automatic packages |
| Conffile | A configuration file the administrator is expected to edit | Configuration files: remove against purge |
| Remove | Delete the program, keep its configuration files | Configuration files: remove against purge |
| Purge | Delete the program and its configuration files | Configuration files: remove against purge |
| Hold | A mark that keeps a package at its version unless a change is asked for explicitly | Hold |
| Candidate | The version apt would install | Part 1 |
| Autoremove | Remove automatic packages that no manual package needs any more | Part 2 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check pkg-debian-apt
```

## Security lens

- Every package install runs the package's own maintainer scripts as root. Whoever can change what `repo1`
  serves, or what `srv1` believes it serves, owns `srv1`. The signature on `InRelease` is what stops that.
  `apt update` printed no warning here; `pkg-debian-repositories` shows what it prints when it can't check
  one.
- `/var/log/apt/history.log` records each command that was run (`Commandline:`), when, and every package it
  changed. Ship it to your log server: after an incident it answers "when did this package arrive?".
  `zgrep -h Commandline /var/log/apt/history.log*` reads the rotated (older, compressed) copies too.
- `rc` packages leave configuration behind. That configuration may hold passwords or keys for a service you
  thought was gone. `dpkg -l | grep ^rc` lists them; `apt purge` the ones you don't need.
- A hold keeps a tested version, and also keeps its security holes. Review held packages with
  `apt-mark showhold` whenever a security update arrives.

## Further consideration

1. `autoremove` removed `jq` once `acme-report` was gone. What would happen to a script someone wrote that
   uses `jq`, on a server where `jq` was only ever installed as a dependency? How would you protect it?
2. The company mirror holds only the packages the company approved. What does that gain over letting each
   server use Debian's own servers, and what does it cost when Debian publishes a security fix?

## Reference

- [apt(8)](https://manpages.debian.org/trixie/apt/apt.8.en.html): `update`, `install`, `remove`, `purge`, `autoremove`, `show`, `search`, `policy`, and why scripts should use `apt-get` (Concepts, Parts 1–3)
- [apt-get(8)](https://manpages.debian.org/trixie/apt/apt-get.8.en.html): `update` resynchronizes the index files; `remove` leaves configuration files; `-y`; `autopurge`; `--allow-change-held-packages` (Concepts, Parts 1–3)
- [apt-mark(8)](https://manpages.debian.org/trixie/apt/apt-mark.8.en.html): `auto`, `manual`, `showauto`, `showmanual`, `hold`, `showhold`, `extended_states` (Concepts, Parts 1 and 3)
- [apt_preferences(5)](https://manpages.debian.org/trixie/apt/apt_preferences.5.en.html): priority 500 for versions that can be installed, 100 for the installed one (Part 1)
- [dpkg(1)](https://manpages.debian.org/trixie/dpkg/dpkg.1.en.html): package states (`config-files`, `installed`) and selection states (`hold`) (Concepts, Parts 2–3)
- [dpkg-query(1)](https://manpages.debian.org/trixie/dpkg/dpkg-query.1.en.html): the letters of `dpkg -l` (Concepts)
- [Debian wiki, DebianRepository/Format](https://wiki.debian.org/DebianRepository/Format): `dists/`, `InRelease`, `Packages`, `pool/` (Concepts)
- The requests `apt update` and `apt install` send, read on the lab in `repo1`'s `/var/log/nginx/access.log` (Part 1)
- [Debian wiki, Apt](https://wiki.debian.org/Apt): apt as Debian's main package manager (Introduction)
- [Ubuntu Server documentation, Package management](https://documentation.ubuntu.com/server/how-to/software/package-management/): APT as the recommended way to install Debian packages (Introduction)
- [APT (software)](https://en.wikipedia.org/wiki/APT_(software)), Wikipedia: the Deity project of 1997, Brian White, and the test program that became apt-get, citing the project's mailing list (Introduction)
- Debian Documentation Project, ["A Brief History of Debian", Debian releases](https://www.debian.org/doc/manuals/project-history/releases.en.html), debian.org: APT introduced with Debian 2.1 on 9 March 1999 (Introduction)
- [Debian Policy, appendix: Configuration file handling](https://www.debian.org/doc/debian-policy/ap-pkg-conffiles.html): why dpkg does not restore a conffile you deleted (Concepts)
- [apt-secure(8)](https://manpages.debian.org/trixie/apt/apt-secure.8.en.html): signature checking since apt 0.6, required since 1.1 (Part 1)
