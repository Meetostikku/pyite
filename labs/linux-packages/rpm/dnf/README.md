# dnf: installing, querying and undoing

## Introduction

**What dnf is.** dnf is the upper of the two package layers on Red Hat systems. It reads repositories, works out what else a package needs, downloads it all, and hands the files to the library of the RPM Package Manager (RPM), the lower layer. `pkg-primer` explains why the work is split that way; this lab puts the upper layer to use.

**The problem it solves, and where it came from.** Before tools like it, keeping a room full of RPM-based machines up to date meant
tracking down dependencies by hand. dnf's line runs from Yellowdog Linux's updater yup, through yum at
Duke University, to DNF, forked from yum in 2012; `pkg-primer` tells that story (Introduction, "At Red Hat").

**Where it's used today.** DNF is the default package manager on Fedora, whose current releases (since 41) use its successor DNF5 ([Fedora Docs, Using the DNF software package manager](https://docs.fedoraproject.org/en-US/quick-docs/dnf/)), and Red Hat Enterprise Linux (RHEL) 9 installs its software with DNF ([Red Hat, Managing software with the DNF tool](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/managing_software_with_the_dnf_tool/index)). This lab's AlmaLinux 10 server runs dnf 4.20.

**Where this lab fits.** This is the first of three labs in the *Red Hat packages: dnf and rpm* series. `pkg-rpm-rpm` looks under dnf at rpm and its database, and `pkg-rpm-repositories` adds a vendor's repository and one of your own. The Debian series, starting with `pkg-debian-apt`, does the same jobs with apt.

## Before you start

- `pkg-primer`: packages, dependencies, repositories and signatures, for both families of distributions.

Every command in this lab runs on `srv1`.

## Scenario

`srv1` is a new AlmaLinux server at a site with no Internet. Its software comes from the company's own
package mirror, `repo1`. The mirror serves AlmaLinux's packages next to the company's own tools, over the
HyperText Transfer Protocol (HTTP) on Transmission Control Protocol (TCP) port 80. You have three jobs:

1. Install the company's report tool, `acme-report`, and run it.
2. Answer a colleague: which package brings a certain library?
3. Take the installation back out, all of it, in one step.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (AlmaLinux 10.3, dnf 4.20, rpm 4.19) | the server you administer | `eth1` `192.168.29.10/24` |
| `repo1` | Linux (AlmaLinux 10.3, nginx, firewalld) | the company package mirror, `http://repo1.lab.example/` | `eth1` `192.168.29.1/24` |

> **What's real here.** `srv1` and `repo1` are containers on the lab's virtual machine. Each runs the real
> AlmaLinux 10 programs: `dnf` and `rpm`, and on `repo1` the web server nginx and the firewall firewalld.
> Installing packages doesn't involve the kernel, so these commands behave as they would on a real AlmaLinux
> server. Nothing is downloaded from the Internet: every download in this lab comes from `repo1`. Three
> things are stand-ins:
>
> - **The mirror is very small.** Its `el10` repository holds four of AlmaLinux's own packages (`jq`,
>   `oniguruma`, `tree` and `nmap-ncat`), copied into the lab image when it was built and still signed by
>   AlmaLinux, plus the company's tool. A real company mirror holds AlmaLinux's full repositories.
> - **The company's tool is a stand-in.** `acme-report` is a few lines of shell script, built and signed on
>   `repo1` each time the lab starts.
> - **The signing key is made fresh.** `repo1` makes the company's key at each start, so your key numbers will
>   differ from the ones shown here.
>
> The outputs come from an Arm computer; on a typical Intel PC,
> `aarch64` reads `x86_64`.

## Concepts for this lab

### Two layers: rpm and dnf

AlmaLinux is a rebuild of Red Hat Enterprise Linux (RHEL). Its software comes in **RPM Package Manager
(RPM)** files. Two programs share the work:

- `rpm` installs one package file you give it. It also keeps the **RPM database**: the record of every
  installed package and every file it owns.
- `dnf` sits on top. It reads repositories and works out what else a package needs. Then it downloads it
  all and hands the files to the RPM library, which writes them to disk and updates the database.

dnf is the successor of an older tool, yum, which was built so that each machine pulls its own updates from a
repository, rather than having a server push them out
([Brown, Yum HOWTO](https://webhome.phy.duke.edu/~rgb/General/yum_HOWTO/yum_HOWTO/yum_HOWTO-1.html)). That is
still how it works: the mirror in this lab is a plain web server that knows nothing about your host. The Introduction tells where both tools came from.

The reading `pkg-primer` explains why the work is split this way. This lab uses `dnf`; the next one uses
`rpm`.

### A package's full name

Each package carries four labels: a name, a version, a release and an architecture. They are written
`name-version-release.arch`. Take `jq-1.7.1-13.el10_3.aarch64`:

| Part | Value | Meaning |
|---|---|---|
| name | `jq` | the program |
| version | `1.7.1` | the version its authors released |
| release | `13.el10_3` | the packager's 13th build of that version, tagged for Enterprise Linux 10 |
| architecture | `aarch64` | built for 64-bit Arm; a script that runs anywhere says `noarch` |

Why split version and release? Because two groups of people make changes. The authors change the program;
the packager changes how it is built, or adds a fix without waiting for the authors.

RPM was designed to
start from the authors' original, unmodified source code, precisely to keep those two kinds of change
apart
([*Maximum RPM*, "RPM Design Goals"](http://ftp.rpm.org/max-rpm/s1-intro-to-rpm-rpm-design-goals.html)).
The label shows the same split. When only the release number goes up, the program is still the version its
authors released, but the package around it is new, and it may well carry a security fix.

### A repository: an index, then files

A repository is a web directory with two things in it: the package files, and **metadata** that describes
them, in `repodata/`. Think of a shop's catalog and its stockroom: `dnf` reads the catalog first, and
fetches from the stockroom only what it has decided to buy.

1. `dnf` fetches `repodata/repomd.xml`. This small Extensible Markup Language (XML) file names the other
   metadata files and their checksums.
2. It fetches the **primary** metadata. This lists every package with its version, its dependencies and
   the commands it contains.
3. Only when it knows what it wants does it fetch `.rpm` files.

**Why an index of an index?** Imagine reprinting a whole catalog each time a customer asks whether
anything has changed. The people who designed this format avoided that with one small top file that holds
timestamps and checksums for all the others. A client downloads that one file and knows at once whether
anything else has changed.

It pays off a second time in security, since signing that single file covers
the whole repository ([createrepo project page](http://createrepo.baseurl.org/)). The cost is an extra
step for whoever runs the repository: add a package and forget to rebuild the index, and to every client
the package doesn't exist.

`dnf` never browses the directory. You'll read `repomd.xml` yourself in `pkg-rpm-repositories`; here, watch
the order.

### Signatures and keys

A package from the company mirror could have been altered on the way, or on the mirror itself. So each
package is **signed**. A signature is a stamp that only the holder of a private key can make. Anyone with
the matching public key can check it. RPM uses OpenPGP signatures, the format GnuPG (GPG) makes.

Each repository's configuration says two things about signatures. `gpgcheck=1` means "check every
package". `gpgkey=` gives the addresses of the public keys its packages may be signed with. When `rpm`
doesn't have a key yet, `dnf` fetches it from that address and asks you before it trusts it (dnf.conf(5),
`gpgkey`: "import of keys from this option is attempted").

### Transactions and history

`dnf` never changes one package at a time. It builds a **transaction**: everything that must happen
together. It shows you the whole list, asks, and only then applies it. It's like a shopping list checked at
the till: you see every item and the total before you pay.

Doing it as one set matters because the packages depend on each other. Half of a set can be worse than
none: a new program with its old library may not start at all. So dnf first looks for a combination in
which every requirement holds, and touches nothing until it has one.

There can be more than one such combination. The library that dnf uses to search for it, libsolv
([DNF configuration reference, debug_solver](https://dnf.readthedocs.io/en/latest/conf_ref.html)), comes with
a history of its design. Its author, Michael Schroeder, wrote it at SUSE in 2007, and notes that a package solver can't stop at the first correct answer;
it also has to keep as many of your installed packages as possible
([libsolv history](https://raw.githubusercontent.com/openSUSE/libsolv/master/doc/libsolv-history.txt)).
"Correct" is judged by the rules in the packages, though, not by your intentions. That is why the summary
and the question come before the action.

Every transaction gets a number in **dnf history**. The history keeps the command line that made it and
every package it changed. Because the history knows what a transaction did, `dnf` can do the opposite.

## Part 1 — Installing a package and what it needs

### The idea

You ask for one package, but it may need others. `acme-report` is a small shell script that prints
JavaScript Object Notation (JSON), and it uses the program `jq` to write it. Its package says so:
`Requires: jq`. `jq`, in turn, needs a regular-expression library, `libonig.so.5`, which the `oniguruma`
package provides.

`dnf` finds that chain in the primary metadata. It shows the result in the **transaction summary** before
it asks. That summary is the moment to read: it is everything about to change on the server.

### See it

First look at what `srv1` knows before you install anything:

```bash on:srv1
dnf repolist
dnf info acme-report
rpm -q gpg-pubkey --qf "%{NAME}-%{VERSION}-%{RELEASE}  %{SUMMARY}\n"
```

| Command | What it asks |
|---|---|
| `dnf repolist` | Which repositories are enabled? |
| `dnf info acme-report` | What does the metadata say about this package? |
| `rpm -q gpg-pubkey` | Which public keys does the RPM database trust? `-q` is a query; `gpg-pubkey` is the name under which `rpm` stores every imported key. |
| `--qf "…"` | The query format: print the fields named in `%{…}` (name, version, release, summary), then a new line (`\n`). |

```text
repo id             repo name
company             Company mirror (AlmaLinux 10 and company tools)
Company mirror (AlmaLinux 10 and company tools) 866 kB/s | 2.5 kB     00:00
Available Packages
Name         : acme-report
Version      : 1.0
Release      : 1
Architecture : noarch
Size         : 6.9 k
Source       : acme-report-1.0-1.src.rpm
Repository   : company
Summary      : company report tool
License      : MIT
Description  : company report tool

gpg-pubkey-c2a1e572-668fe8ef  AlmaLinux OS 10 <packager@almalinux.org> public key
```

Read it from the top:

- **repo id / repo name**: one repository is enabled, `company`. The ID is its short name; the name is its
  description.
- **Company mirror … 2.5 kB**: `dnf info` first refreshed its copy of the metadata, 2.5 kB from `repo1`.
- **Available Packages**: "in a repository, not installed" (dnf(8), `info`: "installed and available
  packages"). `dnf info` read the metadata, not `srv1`'s disk.
- **Name, Version, Release, Architecture**: the four parts of the full name, `acme-report-1.0-1.noarch`.
  **Size** is the package file; **Source** is the source package it was built from; **Repository** is where
  `dnf` found it.
- **gpg-pubkey-c2a1e572-…**: the one public key `rpm` trusts so far, AlmaLinux's own. Its version,
  `c2a1e572`, is the key's short ID. The company's key isn't there.

**Predict.** How many packages will `dnf` want to install for `acme-report`, and how many keys will it ask
you about?

**Task 1.** Install `acme-report` from the company mirror. Read the transaction, then answer `y`. You're
done when it runs and `/root/report.json` says `"status": "ok"`:

```bash on:srv1
dnf install acme-report
```

`dnf install NAME` "makes sure that the given packages and their dependencies are installed" (dnf(8)). It
will stop twice to ask you something. `[y/N]` means the default is no: Enter alone cancels (dnf.conf(5),
`defaultyes` is off).

```text
Dependencies resolved.
================================================================================
 Package            Architecture   Version                 Repository      Size
================================================================================
Installing:
 acme-report        noarch         1.0-1                   company        6.9 k
Installing dependencies:
 jq                 aarch64        1.7.1-13.el10_3         company        195 k
 oniguruma          aarch64        6.9.9-7.el10            company        214 k

Transaction Summary
================================================================================
Install  3 Packages

Total download size: 416 k
Installed size: 1.2 M
Is this ok [y/N]: y
Downloading Packages:
(1/3): acme-report-1.0-1.noarch.rpm             566 kB/s | 6.9 kB     00:00
(2/3): jq-1.7.1-13.el10_3.aarch64.rpm            14 MB/s | 195 kB     00:00
(3/3): oniguruma-6.9.9-7.el10.aarch64.rpm        14 MB/s | 214 kB     00:00
…
GPG key at file:///etc/pki/rpm-gpg/RPM-GPG-KEY-AlmaLinux-10 (0xC2A1E572) is already installed
retrieving repo key for company unencrypted from http://repo1.lab.example/el10/RPM-GPG-KEY-company
…
Importing GPG key 0xA1245CF0:
 Userid     : "Lab company archive <archive@lab.example>"
 Fingerprint: 64F8 4CE9 F915 4CA5 4056 A839 D4A9 7ACC A124 5CF0
 From       : http://repo1.lab.example/el10/RPM-GPG-KEY-company
Is this ok [y/N]: y
Key imported successfully
…
Running transaction
  Preparing        :                                                        1/1
  Installing       : oniguruma-6.9.9-7.el10.aarch64                         1/3
  Installing       : jq-1.7.1-13.el10_3.aarch64                             2/3
  Installing       : acme-report-1.0-1.noarch                               3/3
…
Complete!
```

| Part of the output | What it tells you |
|---|---|
| **Installing** | what you asked for |
| **Installing dependencies** | what `dnf` added to make it work |
| **Version**, **Repository**, **Size** | version-release, the repository it comes from, the size of the file to download |
| **Total download size: 416 k** | what crosses the network: 6.9 k + 195 k + 214 k |
| **Installed size: 1.2 M** | the disk space the three take once unpacked |
| first **Is this ok** | approve the transaction |
| **(1/3) … (3/3)** | the three downloads from `repo1` |
| **GPG key at file:///… is already installed** | the first `gpgkey` address, AlmaLinux's key, which `rpm` already has |
| **retrieving repo key … unencrypted** | the second `gpgkey` address, fetched over plain HTTP |
| **Importing GPG key 0xA1245CF0** | who the key says it belongs to (**Userid**), its **Fingerprint**, and where it came from. The short ID is the fingerprint's last eight digits. |
| second **Is this ok** | trust this key? |
| **Installing … 1/3, 2/3, 3/3** | the order the RPM library installs them |

Now run the tool, and list the keys again:

```bash on:srv1
acme-report > /root/report.json
cat /root/report.json
rpm -q gpg-pubkey --qf "%{NAME}-%{VERSION}-%{RELEASE}  %{SUMMARY}\n"
```

`>` sends the tool's output into the file `/root/report.json`; `cat` prints the file.

```text
{
  "host": "srv1",
  "title": "Daily report",
  "status": "ok"
}
gpg-pubkey-c2a1e572-668fe8ef  AlmaLinux OS 10 <packager@almalinux.org> public key
gpg-pubkey-a1245cf0-6b2220e8  Lab company archive <archive@lab.example> public key
```

### What happened

You asked for one package and got three, because of the dependency chain described above. Then came two separate
questions. The first approved the transaction. The second, after the download, was about trust.

The `company` repository lists two keys. AlmaLinux's was already in the RPM database. The company's wasn't,
so `dnf` fetched it over HTTP and showed you its user ID and fingerprint. Saying `y` made it a `gpg-pubkey`
entry in the RPM database, the second line in the last output. `repo1` makes a new company key every time the
lab starts, so your key identifier (ID) and fingerprint differ from these.

The installation order, `oniguruma` first and `acme-report` last, is the dependency chain read backwards:
nothing is installed before what it needs. Here is the same installation as `repo1` saw it, one HTTP request
at a time:

```show
title: "What dnf asks repo1 for"
text: "Step through dnf install acme-report on srv1. Each arrow is one HTTP request to repo1's web server on tcp 80."
simplifies: "Each request and its answer are drawn as one arrow each way; the TCP connection and HTTP headers are left out. The requests are the ones repo1's nginx log recorded for this lab."
tables:
  "srv1: what dnf knows":
    columns: [step, learned]
    rows: []
start:
  ports: {repo1:eth1: {text: "nginx · tcp 80", tone: info}}
simulate:
  - caption: "dnf fetches the repository's index, repodata/repomd.xml. It names the other metadata files and their checksums."
    send: [{from: srv1, to: repo1, label: "GET repomd.xml", color: "#1c7ed6"}, {from: repo1, to: srv1, label: "200 repomd.xml", color: "#c2255c", at: 1.2}]
    tables: {"srv1: what dnf knows": {set: [[index, "where primary is"]]}}
  - caption: "It fetches the primary metadata: every package, its version and what it requires and provides."
    send: [{from: srv1, to: repo1, label: "GET …-primary.xml.zst", color: "#1c7ed6"}, {from: repo1, to: srv1, label: "200 primary", color: "#c2255c", at: 1.2}]
    tables: {"srv1: what dnf knows": {set: [[metadata, "acme-report needs jq; jq needs libonig.so.5"]]}}
  - caption: "dnf solves the dependencies on srv1, with no traffic, and shows the transaction: 1 package asked for, 2 dependencies. You answer y."
    tables: {"srv1: what dnf knows": {set: [[transaction, "install acme-report, jq, oniguruma"]]}}
  - caption: "It downloads the three package files from repo1's Packages directory."
    send: [{from: srv1, to: repo1, label: "GET acme-report….rpm", color: "#e8590c"}, {from: repo1, to: srv1, label: "200 .rpm", color: "#c2255c", at: 1.2}, {from: srv1, to: repo1, label: "GET jq….rpm", color: "#e8590c", at: 2.2}, {from: repo1, to: srv1, label: "200 .rpm", color: "#c2255c", at: 3.4}, {from: srv1, to: repo1, label: "GET oniguruma….rpm", color: "#e8590c", at: 4.4}, {from: repo1, to: srv1, label: "200 .rpm", color: "#c2255c", at: 5.6}]
  - caption: "acme-report is signed with a key srv1 doesn't have, so dnf fetches the company key from the gpgkey address and asks before importing it."
    send: [{from: srv1, to: repo1, label: "GET RPM-GPG-KEY-company", color: "#2b8a3e"}, {from: repo1, to: srv1, label: "200 public key", color: "#c2255c", at: 1.2}]
    tables: {"srv1: what dnf knows": {set: [[keys, "AlmaLinux, company"]]}}
  - caption: "With every signature checked, the RPM library installs oniguruma, then jq, then acme-report: dependencies first. srv1 now has three new packages and trusts one new key."
    ports: {srv1:eth1: {text: "3 installed", tone: ok}}
```

```show
title: "The same install in repo1's web log"
text: "Step through the six requests repo1's nginx logged while dnf install acme-report ran on srv1, in their order."
simplifies: "Each log line is one request and its answer; the client address, time and user agent are left out (all six came from 192.168.29.10, libdnf, within one second). Sizes are the bytes nginx sent."
scene:
  type: ladder
  from: "pkg-rpm-dnf, repo1's /var/log/nginx/access.log during dnf install on srv1 (run Dec 21)"
  parties: [{srv1: "srv1 (dnf)"}, {repo1: "repo1 (web server)"}]
simulate:
  - caption: "First the repository's index, repomd.xml. It names the other metadata files, each by its checksum."
    send: [{from: srv1, to: repo1, label: "GET /el10/repodata/repomd.xml"}, {from: repo1, to: srv1, label: "200 · 1555 bytes", at: 0.8}]
  - caption: "Then the package list (primary metadata), under the long checksum name repomd.xml gave. From it alone, dnf works out on srv1 that acme-report needs jq, and jq needs oniguruma."
    send: [{from: srv1, to: repo1, label: "GET …-primary.xml.zst"}, {from: repo1, to: srv1, label: "200 · 2556 bytes", at: 0.8}]
    mark: {srv1: {text: "plan: 3 packages", tone: info}}
  - caption: "Only now does it download package files: the one you asked for first."
    send: [{from: srv1, to: repo1, label: "GET …/acme-report-1.0-1.noarch.rpm"}, {from: repo1, to: srv1, label: "200 · 7087 bytes", at: 0.8}]
  - caption: "Then the two dependencies, jq and oniguruma, about 200 kB each."
    send: [{from: srv1, to: repo1, label: "GET …/jq-1.7.1-13.el10_3.aarch64.rpm"}, {from: repo1, to: srv1, label: "200 · 199681 bytes", at: 0.6}, {from: srv1, to: repo1, label: "GET …/oniguruma-6.9.9-7.el10.aarch64.rpm", at: 1.2}, {from: repo1, to: srv1, label: "200 · 219064 bytes", at: 1.8}]
  - caption: "Last, the company's public key. dnf asks for it only after the download, when it finds packages signed with a key srv1 doesn't have yet."
    send: [{from: srv1, to: repo1, label: "GET /el10/RPM-GPG-KEY-company"}, {from: repo1, to: srv1, label: "200 · 1314 bytes", at: 0.8}]
    mark: {srv1: {text: "3 installed, 1 new key", tone: ok}}
```

Run without a terminal, `dnf` won't import a key on its own. It stops with `Refusing to automatically
import keys when running unattended`, and suggests `-y`. With `-y` ("Automatically answer yes for all
questions", dnf(8)) the key prompt is answered too. That is why scripts that use `-y` should get their keys
some other way.

```quiz
question: "Tomorrow you install another company tool, also signed with the company key, on srv1. What will dnf ask?"
choices:
  - text: "Only whether the transaction is ok: the company key is already in the RPM database"
    correct: true
    why: "dnf only fetches and offers a key from gpgkey when a package can't be verified with the keys already imported."
  - text: "Both questions again: dnf asks for the key on every installation"
    why: "The key is now a gpg-pubkey entry in the RPM database; rpm uses it for every package it signed."
  - text: "Nothing: once a key is imported, dnf installs without asking"
    why: "The transaction question is separate from trust; dnf still shows the summary and asks, unless you give -y."
```

## Part 2 — Which package provides a file

### The idea

A colleague asks which package brings `/usr/lib64/libonig.so.5`, the library `jq` loads. On a server with
hundreds of packages, the answer must come from the metadata, not from guessing.

`dnf provides` takes a file path, or a **capability** (a name that a package declares it offers to others), and searches two places: the installed packages, and
every enabled repository. So it finds packages that are not installed too (dnf(8), `provides`: "what package
(installed or not) provides this file"). This works because the repository's metadata describes each
package's contents:

- the **filelists** metadata lists every file of every package;
- the primary metadata lists each package's **provides**: the library names and other capabilities it
  offers to other packages.

**Predict.** `dnf provides` will print the answer twice. Why?

**Task 2.** Find the package that provides `/usr/lib64/libonig.so.5`, and write its name only, without the
version, to `/root/answers/provides`:

```bash on:srv1
ldd /usr/bin/jq | grep onig
dnf provides /usr/lib64/libonig.so.5
dnf -q provides /usr/lib64/libonig.so.5 | awk 'NR==1 {print $1}' | sed 's/-[0-9].*//' > /root/answers/provides
cat /root/answers/provides
```

| Piece | What it does |
|---|---|
| `ldd /usr/bin/jq` | lists the shared libraries the program `jq` needs, and the file each one was found in (ldd(1)) |
| `\| grep onig` | keeps only the line that mentions `onig` |
| `dnf provides PATH` | which package, installed or available, has a file at `PATH` |
| `dnf -q` | quiet: print only the result, without progress lines (dnf(8)) |
| `awk 'NR==1 {print $1}'` | from line 1 (`NR==1`), print the first word (`$1`): the package's full name |
| `sed 's/-[0-9].*//'` | delete everything from the first hyphen followed by a digit, which leaves the bare name |
| `> /root/answers/provides` | write the result into the answer file |

```text
	libonig.so.5 => /lib64/libonig.so.5 (0x0000f00f0d8b0000)
Company mirror (AlmaLinux 10 and company tools) 312 kB/s | 3.6 kB     00:00
oniguruma-6.9.9-7.el10.aarch64 : Regular expressions library
Repo        : @System
Matched from:
Filename    : /usr/lib64/libonig.so.5

oniguruma-6.9.9-7.el10.aarch64 : Regular expressions library
Repo        : company
Matched from:
Filename    : /usr/lib64/libonig.so.5

oniguruma
```

Read it in four pieces:

- **The `ldd` line**: the library `jq` asks for, `libonig.so.5`, then `=>` and the file the loader found.
  The number in brackets is a memory address; ignore it. `ldd` prints `/lib64`, while packages record
  `/usr/lib64`: on AlmaLinux, as on Fedora since its "UsrMove" change, `/lib64` is a link to `/usr/lib64`,
  so both name the same file.
- **Company mirror … 3.6 kB**: a path search needs every package's file list, which the install didn't. So
  `dnf` fetched the filelists metadata first.
- **Two answers**: each starts with `full name : summary`. **Repo** says where it was found. **Matched
  from: Filename** says what matched: the path.
- **The last line**: the bare name, as the answer file now holds it.

### What happened

Why did a second download come first? The format keeps the complete list of files apart from the rest. The
primary metadata carries only certain paths, such as those of programs and configuration files, and the
full list is a file of its own ([createrepo project page](http://createrepo.baseurl.org/)). The install in
Part 1 never needed the full list; a question about a library's path did.

Since Fedora 40, dnf there
doesn't download the full list by default at all, and fetches it when a command needs it
([DNF documentation](https://dnf.readthedocs.io/en/latest/user_faq.html)).

`Repo : @System` is the installed copy, read from the RPM database. `Repo : company` is the same package,
available in the mirror. That is why the answer came twice: `dnf provides` searched both places, and both
have it.

```show
title: "Two places dnf provides looks"
text: "Step through dnf provides /usr/lib64/libonig.so.5 on srv1."
simplifies: "One enabled repository; with several enabled, dnf searches each one's metadata and can print one answer per repository."
tables:
  "dnf provides /usr/lib64/libonig.so.5":
    columns: [where, answer]
    rows: []
simulate:
  - caption: "A path search needs every package's file list, which the install didn't: dnf fetches the filelists metadata that repomd.xml names (the Company mirror line in the output)."
    send: [{from: srv1, to: repo1, label: "GET …-filelists.xml.zst", color: "#1c7ed6"}, {from: repo1, to: srv1, label: "200 filelists", color: "#c2255c", at: 1.2}]
  - caption: "It searches the RPM database on srv1: oniguruma is installed and owns the file. Repo @System means installed."
    tables: {"dnf provides /usr/lib64/libonig.so.5": {set: [["@System", "oniguruma-6.9.9-7.el10"]]}}
  - caption: "It searches the company repository's metadata, and finds the same package available there. Two answers, one package: installed, and available in the mirror."
    tables: {"dnf provides /usr/lib64/libonig.so.5": {set: [[company, "oniguruma-6.9.9-7.el10"]]}}
```

A bare library name finds nothing, because it is not a path. (Measured: `dnf provides libonig.so.5` ends
with `Error: No matches found`, and suggests a `*/` prefix.) What does work is the **capability**: the name
listed in `jq`'s requirements. Ask `rpm` for that name, then give it to `dnf provides`:

```bash on:srv1
rpm -q --requires jq | grep onig
dnf -q provides 'libonig.so.5()(64bit)'
```

`rpm -q --requires jq` lists what the installed package `jq` requires (rpm(8); `-R` is the short form). The
quotes around the capability stop the shell from reading the brackets itself.

```text
libonig.so.5()(64bit)
oniguruma-6.9.9-7.el10.aarch64 : Regular expressions library
Repo        : @System
Matched from:
Provide    : libonig.so.5()(64bit)
…
```

This time **Matched from** says `Provide`: `oniguruma` declares that it provides this capability. This is
the link `dnf` followed in Part 1: `jq` requires `libonig.so.5()(64bit)`, and `oniguruma` provides it.

```quiz
question: "A script fails with `ncat: command not found` on a server where nmap-ncat isn't installed. Will `dnf provides /usr/bin/ncat` find it?"
choices:
  - text: "Yes, if an enabled repository has the package: dnf provides searches repository metadata too"
    correct: true
    why: "dnf provides searches installed packages and the metadata of every enabled repository."
  - text: "No: only rpm can search for files, and only in installed packages"
    why: "rpm -qf searches only the RPM database; dnf provides also searches what the repositories offer."
  - text: "Only after the package is downloaded"
    why: "The file lists are in the repository metadata; no package file is downloaded to answer."
```

## Part 3 — dnf history, and undoing a whole transaction

### The idea

`acme-report` was a trial; the team wants the server back as it was. Removing `acme-report` alone would
leave `jq` and `oniguruma` behind, unless you remember them.

`dnf history` remembers for you. It keeps each transaction, its packages, and the state of the RPM database
before and after. `dnf history undo N` "perform[s] the opposite operation to all operations performed in the
specified transaction" (dnf(8)). What N installed is removed; what it removed is installed again.

```show
title: "Undo: the opposite of transaction 11"
text: "Step through dnf history undo 11, and compare the two transactions' rpmdb checksums."
simplifies: "Only your two transactions are shown; the ten that built the lab image are left out. Checksums are cut to six hex digits. Undo needs no download."
scene: {type: table, from: "pkg-rpm-dnf, dnf 4.20 and rpm 4.19 on AlmaLinux 10.3 (run Dec 21)"}
tables:
  "dnf history":
    columns: [ID, command line, action, packages changed, "database before (rpmdb)", "database after (rpmdb)"]
    rows:
      - ["11", -y install acme-report, Install, "3", 06c6be…, 16bca5…]
  "rpm -q":
    columns: [package, srv1]
    rows:
      - [acme-report, 1.0-1.noarch]
      - [jq, 1.7.1-13.el10_3.aarch64]
      - [oniguruma, 6.9.9-7.el10.aarch64]
      - [gpg-pubkey, "c2a1e572, 7baef169"]
simulate:
  - caption: "dnf history info 11 lists what transaction 11 changed: acme-report, jq and oniguruma, all installed @company."
    mark: {"dnf history": {"11": info}}
  - caption: "dnf history undo 11 builds the opposite: Removing acme-report, Removing dependent packages jq and oniguruma. Freed space: 1.2 M. You answer y."
    mark: {"rpm -q": {acme-report: warn, jq: warn, oniguruma: warn}}
  - caption: "The RPM library erases acme-report first, then jq, then oniguruma. The undo is itself a new transaction, 12."
    tables:
      "dnf history": {set: [["12", -y history undo 11, Removed, "3", 16bca5…, 06c6be…]]}
      "rpm -q": {set: [[acme-report, not installed], [jq, not installed], [oniguruma, not installed]]}
    mark: {"rpm -q": {acme-report: muted, jq: muted, oniguruma: muted}}
  - caption: "Transaction 12 ends at 06c6be…, where 11 began: the package list is back as it was."
    mark: {"dnf history": {"11": {"database before (rpmdb)": ok}, "12": {"database after (rpmdb)": ok}}}
  - caption: "The company key stays: it was never part of transaction 11, so history info 11 didn't list it."
    mark: {"rpm -q": {gpg-pubkey: info}}
```

### See it

Find your transaction and look inside it. Transaction 11 is the number on a fresh lab; if your list shows
your installation under another number, use that one here and in Task 3.

```bash on:srv1
dnf history list
dnf history info 11
```

`dnf history list` shows one line per transaction, newest first. `dnf history info 11` shows the details of
transaction 11.

```text
ID     | Command line             | Date and time    | Action(s)      | Altered
-------------------------------------------------------------------------------
    11 | -y install acme-report   | 2026-12-21 13:17 | Install        |    3  <
    10 | -y -q remove python3-dnf | 2026-12-18 07:53 | Removed        |    1 >
     9 | -y -q remove python3-pip | 2026-12-18 07:53 | Removed        |    1
     8 | -y --setopt=tsflags= ins | 2026-12-18 07:53 | Install        |    3
     7 | -y --setopt=tsflags= ins | 2026-12-18 03:33 | Install        |   10
     6 | -y --setopt=tsflags= --s | 2026-12-18 03:33 | I, U           |   96 EE
     5 | -y --setopt=tsflags= ins | 2026-12-18 03:33 | Install        |   25 EE
     4 | -y --setopt=tsflags= ins | 2026-12-18 03:33 | I, U           |   39 EE
     3 | -y -q install python3-dn | 2026-12-18 03:33 | Install        |    1
     2 | reinstall -y --installro | 2026-11-16 17:37 | R              |    2
     1 | install -y --installroot | 2026-11-16 17:34 | Install        |  136 EE
Transaction ID : 11
Begin time     : Mon Dec 21 13:17:10 2026
Begin rpmdb    : 06c6be4ed3137447c95e7806802cbbe520c856aa620f859c319a613f81e5be19
End time       : Mon Dec 21 13:17:10 2026 (0 seconds)
End rpmdb      : 16bca527e6a5efdf9c2d4e322106c2812b4c6c11d22c7b4a34ff46cd31216bd0
…
Command Line   : -y install acme-report
…
Packages Altered:
    Install acme-report-1.0-1.noarch       @company
    Install jq-1.7.1-13.el10_3.aarch64     @company
    Install oniguruma-6.9.9-7.el10.aarch64 @company
```

| Column or field | What it tells you |
|---|---|
| **ID** | the transaction's number |
| **Command line** | the `dnf` arguments that made it, cut to fit |
| **Action(s)** | what it did: `Install`; `I, U` is install and upgrade; `R` on 2, whose command was `reinstall`, is a reinstall |
| **Altered** | how many packages it changed, then any marks (below) |
| **Begin rpmdb / End rpmdb** | a checksum of the installed-package list before and after the transaction |
| **Packages Altered** | each package, what happened to it, and the repository it came from (`@company`) |

Transactions 1 to 10 built the lab's image; 11 is yours. The marks in **Altered** are clues (dnf(8), `history
list`):

- `>` on 10: the RPM database was changed outside `dnf` after that transaction.
- `<` on 11: the same, before it.
- `EE`: the transaction succeeded, with warnings.

So something used `rpm` directly between 10 and 11. It was `srv1`'s start script: it removed the image's own
`jq` with `rpm -e`, so this lab starts without it, and installed `tree` with `rpm -i`; you'll meet that in
`pkg-rpm-rpm`.

**Predict.** After the undo, will the company key still be in the RPM database?

**Task 3.** Undo the installation of `acme-report`, dependencies and all, with `dnf history undo`. Answer
`y` when you have read the summary. You're done when none of the three packages is installed:

```bash on:srv1
dnf history undo 11
```

```text
Dependencies resolved.
================================================================================
 Package            Architecture   Version                Repository       Size
================================================================================
Removing:
 acme-report        noarch         1.0-1                  @company        192
Removing dependent packages:
 jq                 aarch64        1.7.1-13.el10_3        @company        466 k
 oniguruma          aarch64        6.9.9-7.el10           @company        766 k

Transaction Summary
================================================================================
Remove  3 Packages

Freed space: 1.2 M
Is this ok [y/N]: y
…
  Erasing          : acme-report-1.0-1.noarch                               1/3
  Erasing          : jq-1.7.1-13.el10_3.aarch64                             2/3
  Erasing          : oniguruma-6.9.9-7.el10.aarch64                         3/3
…
Complete!
```

The summary has the same shape as an install. **Size** is now the space each package takes on disk: 192
bytes for the script, 466 k and 766 k for the others. Together they make the **Freed space: 1.2 M**, the
same as Part 1's installed size. The **Erasing** lines show the order.

Then compare the result with transaction 11:

```bash on:srv1
dnf history info last
rpm -q acme-report jq oniguruma
rpm -q gpg-pubkey
```

`last` means the newest transaction. `rpm -q` with names prints each installed package, or says it isn't
installed.

```text
Transaction ID : 12
Begin time     : Mon Dec 21 13:17:11 2026
Begin rpmdb    : 16bca527e6a5efdf9c2d4e322106c2812b4c6c11d22c7b4a34ff46cd31216bd0
End time       : Mon Dec 21 13:17:11 2026 (0 seconds)
End rpmdb      : 06c6be4ed3137447c95e7806802cbbe520c856aa620f859c319a613f81e5be19
…
Packages Altered:
    Removed acme-report-1.0-1.noarch       @@System
    Removed jq-1.7.1-13.el10_3.aarch64     @@System
    Removed oniguruma-6.9.9-7.el10.aarch64 @@System
package acme-report is not installed
package jq is not installed
package oniguruma is not installed
gpg-pubkey-c2a1e572-668fe8ef
gpg-pubkey-7baef169-6b2926d0
```

### What happened

Compare the checksums. Transaction 12's **End rpmdb** (`06c6be…`) is transaction 11's **Begin rpmdb**. The
package list is exactly where it was before your installation. `jq` and `oniguruma` left with `acme-report`
because transaction 11 installed them.

Two things were never part of transaction 11, so they stayed:

- the company key, a `gpg-pubkey` entry that `history info 11` doesn't list (this run's was `7baef169`: `repo1` makes a new one at every lab start);
- `/root/report.json`, a file you made, which no package owns.

Undo has limits. If the RPM database's current state makes some of the operations impossible, `dnf` doesn't
undo the transaction at all (dnf(8), `history undo`). `dnf history rollback N` goes further: it undoes
every transaction after N.

```quiz
question: "Last month transaction 12 installed nginx. Since then, transaction 15 installed a monitoring plugin that requires nginx. What does `dnf history undo 12` want to do?"
choices:
  - text: "Remove nginx, and the plugin with it, because the plugin depends on nginx; it shows that before asking"
    correct: true
    why: "dnf removes a package \"along with any packages depending on\" it (dnf(8), remove), and lists them in the summary: read it before saying y."
  - text: "Remove only what transaction 12 installed, and leave the plugin broken"
    why: "Packages that depend on what is removed join the transaction; the summary shows them."
  - text: "Undo transactions 12 to 15, in reverse order"
    why: "That is closer to dnf history rollback 11, which undoes every transaction after 11; undo reverses one."
```

## Summary

- rpm installs one package file and keeps the database of installed packages. dnf reads repositories, works out what else is needed and downloads it.
- dnf reads the repository's index first, then the package list, and fetches package files only when it knows what it wants.
- You asked for one package and got three, because acme-report needs jq and jq needs a library from oniguruma. Dependencies were installed first.
- dnf asked two separate questions: one to approve the transaction, one to trust the company's signing key.
- dnf can name the package that provides a file even when that package isn't installed, because repository metadata lists package contents.
- Each transaction is numbered in the history with everything it changed. You undid yours, and the package list went back to exactly what it was.
- The undo did not touch the imported key or the report file, because neither was part of the transaction.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| RPM database | The record of every installed package and every file it owns | Two layers: rpm and dnf |
| Release | The packager's build number for one version of a program | A package's full name |
| Metadata | The files in a repository that describe its packages | A repository: an index, then files |
| Primary metadata | The list of packages with their versions, dependencies and commands | A repository: an index, then files |
| Signature | A stamp only the private key's holder can make and anyone with the public key can check | Signatures and keys |
| Transaction | Everything that must change together, shown before it is applied | Transactions and history |
| Filelists metadata | The list of every file in every package | Part 2 |
| Capability | A name that a package declares it provides and others can require | Part 2 |
| Undo | A new transaction that does the opposite of an earlier one | Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check pkg-rpm-dnf
```

## Security lens

- A key import is a decision to trust every package that key signs, from any repository. The prompt shows
  the fingerprint so you can compare it with one you got another way, from the vendor's website or your
  security team. `rpm -q gpg-pubkey --qf "%{VERSION} %{SUMMARY}\n"` lists who `srv1` trusts.
- The company key came over plain HTTP from the same server as the packages. Someone who controls `repo1`,
  or the network between, can offer their own key and packages signed with it. Ship keys in a file on the
  server (`file:///etc/pki/rpm-gpg/…`, as AlmaLinux's key is) when you can.
- `dnf -y` answers the key prompt as well. In automation, import keys first with `rpm --import` from a file
  you checked, then run `dnf -y`.
- `dnf history` is an audit trail of package changes, but anyone with root can install with `rpm` around it.
  The `<` and `>` marks in **Altered** are how you notice.

## Further consideration

1. `dnf history undo` restored the package list, but not `/root/report.json`, and it would not restore a
   configuration file you had edited. What else would you check before calling a server "back as it was"?
2. The company mirror holds only the packages the company approved. What does that buy over pointing every
   server at the Internet's AlmaLinux mirrors, and what does it cost when a security update comes out?

## Reference

- [dnf(8), DNF command reference](https://dnf.readthedocs.io/en/latest/command_ref.html): `install` ("Makes sure that the given packages and their dependencies are installed"), `info`, `provides` ("installed or not"), `history list` and its **Altered** marks, `history info`, `history undo`, `-q`, `-y` (Parts 1–3)
- [dnf.conf(5), DNF configuration reference](https://dnf.readthedocs.io/en/latest/conf_ref.html): `gpgcheck`, `gpgkey` and key import, `defaultyes` (Concepts, Part 1)
- [rpmkeys(8), rpm 4.19](https://github.com/rpm-software-management/rpm/blob/rpm-4.19.1.1-release/docs/man/rpmkeys.8.md): imported public keys are kept in the RPM database and listed with `rpm -qa gpg-pubkey*` (Part 1)
- [rpm(8), rpm 4.19](https://github.com/rpm-software-management/rpm/blob/rpm-4.19.1.1-release/docs/man/rpm.8.md): `-q`, `--queryformat`, `--requires` (Parts 1–2)
- [ldd(1)](https://man7.org/linux/man-pages/man1/ldd.1.html): ldd prints the shared libraries a program needs (Part 2)
- [Fedora feature: UsrMove](https://fedoraproject.org/wiki/Features/UsrMove): `/lib64` and the other top-level directories become links into `/usr` (Part 2)
- `pkg-primer`: the two layers, dependencies, repositories and signatures (Concepts)
- Measured on this lab: the HTTP requests dnf sends, read in `repo1`'s `/var/log/nginx/access.log`; the unattended key refusal; `dnf provides libonig.so.5` failing without a path (Parts 1–2)
- [Fedora Docs, Using the DNF software package manager](https://docs.fedoraproject.org/en-US/quick-docs/dnf/): DNF the default package management tool in Fedora, DNF5 by default since Fedora 41 (Introduction)
- Red Hat, [Managing software with the DNF tool, RHEL 9](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/managing_software_with_the_dnf_tool/index): RHEL 9 software from RPM repositories with DNF (Introduction)
- Robert G. Brown, [Yum (Yellowdog Updater, Modified) HOWTO: Introduction](https://webhome.phy.duke.edu/~rgb/General/yum_HOWTO/yum_HOWTO/yum_HOWTO-1.html), Duke University: yup, yum, Seth Vidal and Michael Stenner, the client-pull design (Introduction, Concepts)
- Edward C. Bailey, *Maximum RPM*, Red Hat, ["RPM Design Goals"](http://ftp.rpm.org/max-rpm/s1-intro-to-rpm-rpm-design-goals.html): starting from the original source (Concepts)
- [createrepo project page](http://createrepo.baseurl.org/): why the top metadata file is small, and what primary and filelists hold (Concepts, Part 2)
- Michael Schroeder, [libsolv-history](https://raw.githubusercontent.com/openSUSE/libsolv/master/doc/libsolv-history.txt), libsolv documentation: who wrote libsolv and when, what a package solver must optimize (Concepts)
- [DNF configuration reference](https://dnf.readthedocs.io/en/latest/conf_ref.html), DNF documentation: dnf uses libsolv for solving (Concepts)
- [DNF User's Frequently Asked Questions (FAQ)](https://dnf.readthedocs.io/en/latest/user_faq.html), DNF documentation: filelists no longer downloaded by default since Fedora 40 (Part 2)
