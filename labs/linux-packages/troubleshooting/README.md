# Package troubleshooting

## Introduction

**What this lab is about.** The earlier lessons in this module taught how the package tools work. This one is about the day they don't: a user reports that an install fails or a program won't start, and you have to find out why. The tools are the ones you already know, in both families: apt and dpkg on Debian, dnf and rpm on Red Hat systems, and the library tools from `pkg-libraries`.

**The problem it solves.** A failed install ends in one message, and that message comes from whichever step stopped. What the lab adds is a method: find out how far the install got, and which layer is speaking, before deciding what is wrong.

**Where the layers came from.** On Debian, dpkg came first. Apt arrived with Debian 2.1, released on 9 March 1999
([A Brief History of Debian](https://www.debian.org/doc/manuals/project-history/detailed.en.html)). `pkg-primer` tells that story for both families; the Concepts section shows what it means for reading an error.

**Where this lab fits.** This is the last lesson of the *Installing software* module. It draws on all the labs listed under "Before you start".

## Before you start

- `pkg-primer`: the two layers (apt and dpkg, dnf and rpm), repositories and why they are signed.
- `pkg-rpm-dnf`, `pkg-rpm-repositories`: dnf, `.repo` files, `baseurl`, `gpgkey`, createrepo_c.
- `pkg-debian-apt`, `pkg-debian-dpkg`, `pkg-debian-repositories`: apt, dpkg's database and states, `.sources` files.
- `pkg-libraries`: `ldd`, `ldconfig`, the linker's search order.

## Scenario

You look after two servers:

- **`srv1`** runs AlmaLinux 10. It installs software only from `repo1`, the company's package mirror.
  `repo1` serves its files over the Hypertext Transfer Protocol (HTTP): the AlmaLinux packages approved for
  the company's servers, the company's own tools, and a software vendor's (Acme's) repository.
- **`srv2`** runs Debian 13 and has no network at all. It installs from a copy of the company mirror kept
  on its own disk, in `/srv/mirror`.

Last week a colleague put two of Acme's tools on `srv2`:

- the inventory agent `acme-agent`, from a package file Acme sent;
- the query tool `acme-query`, unpacked by hand under `/opt/acme` with the libraries it came with.

This morning three tickets are waiting:

| Ticket | Server | From | What they wrote |
|---|---|---|---|
| 1 | `srv1` | the operations team | "We need `jq` on `srv1` for a script. `dnf install jq` fails, something about metadata. It's in the company repository, I checked the list." |
| 2 | `srv2` | the operations team | "apt on `srv2` refuses to install anything. We only wanted `hello` to test it." |
| 3 | `srv2` | the reporting team | "Acme's `acme-query` won't start on `srv2`. It worked on the vendor's demo." |

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (AlmaLinux 10.3, dnf 4.20, rpm 4.19) | the AlmaLinux server, installs from `repo1` only | `eth1` `192.168.29.10/24` |
| `repo1` | Linux (AlmaLinux 10.3, nginx) | the company package mirror, `repo1.lab.example`, HTTP on Transmission Control Protocol (TCP) port 80 | `eth1` `192.168.29.1/24` |
| `srv2` | Linux (Debian 13, apt 3.0, dpkg 1.22) | the Debian server, no network, installs from `/srv/mirror` | none (not linked) |

The **Tests** panel has one entry per ticket that runs the user's own command. You are `root` on both
servers. The rules for closing a ticket:

- The user's own command works, exactly as they ran it.
- `srv1` still checks the signature of every package it installs from the company repository
  (`gpgcheck=1`). A fix that switches a protection off doesn't count.
- `acme-agent` stays installed, configured and working: the operations team needs it.
- `acme-query` works for every user and every program that starts it, not only in your own shell, so a fix
  through an environment variable in someone's profile doesn't count.

> **What's real here.** Each node is a container on the lab's virtual machine, sharing its kernel. That
> doesn't matter for these tickets: installing packages and loading libraries are ordinary file work done by
> ordinary programs. `dnf`, `rpm`, `apt`, `dpkg`, `ld.so` and `ldconfig` are the real AlmaLinux 10 and
> Debian 13 programs, and nginx on `repo1` is a real web server. What is staged:
>
> - **The mirrors are small and local.** PYITE runs without Internet access. `repo1` holds a handful of
>   AlmaLinux packages that were put into the lab's image when it was built, plus small test packages the
>   lab's start-up script builds and signs with keys it makes on the spot. `srv2`'s `/srv/mirror` is
>   likewise a few Debian package files from the image, indexed and signed when the lab starts.
> - **Acme is not a real vendor.** Nothing was mailed: the start-up script built Acme's package file on
>   `srv2`. "`acme-query`" is Debian's own `jq` program, the query tool for JavaScript Object Notation (JSON), under another name, with its
>   libraries; that is why it takes `jq`'s arguments.
> - **The tickets were set up by the start-up script,** which plays last week's colleague. The users are
>   the commands in **Tests**.

## Concepts for this lab

This lab teaches no new tool. It uses what the dnf, rpm, apt, dpkg and library labs built, and
`pkg-primer` explains how a package travels from a repository to the files on a disk. What this lab adds is
a method: a way to go from a user's sentence to the one thing that caused it.

### Where an install can fail

Installing one package is a chain of steps, and each step can fail on its own. A package manager stops at
the first step that fails, and its error comes from that step. So the first question for every ticket is not
"what is wrong?" but "how far did it get?". It's like a parcel that didn't arrive: before you blame the
shop, find out whether it was never sent, lost in the post, refused at customs or delivered to the wrong
door.

The chain reflects how these tools grew, in the lesson's own reading: the low-level tools only install the file they are handed, and the tools that fetch from repositories were added on top. Each layer does its own job and passes the result on.

For a troubleshooter that is good news, because each
layer also reports its own errors, and the wording tells you who is speaking.

```show
title: "One install, step by step"
text: "Step through what dnf or apt does between the command and a program that runs."
simplifies: "One package, nothing cached. dnf and apt differ in details: dnf checks each package's own signature after downloading it, apt checks the signature of the index and then each package's checksum against it."
stage:
  nodes:
    cmd: {at: [40, 130], kind: server, label: "dnf or apt"}
    meta: {at: [220, 30], icon: "📇", label: "repository index"}
    solve: {at: [220, 230], icon: "🧩", label: "solver"}
    pkg: {at: [400, 30], icon: "📦", label: "package file"}
    keys: {at: [580, 30], icon: "🔑", label: "trusted keys"}
    low: {at: [400, 230], kind: server, label: "rpm or dpkg"}
    files: {at: [580, 230], icon: "📁", label: "files and database"}
    run: {at: [760, 130], icon: "⚙", label: "the program runs"}
  links:
    - cmd-meta
    - cmd-solve
    - meta-pkg
    - pkg-keys
    - solve-low
    - low-files
    - files-run
tables:
  "how far did it get?":
    columns: [step, "an error at this step names"]
    rows: []
simulate:
  - caption: "1. Metadata. The client downloads the repository's index from each Uniform Resource Locator (URL), or web address, its configuration names. The index says what packages exist, their versions, their dependencies and their checksums (a fingerprint of each file's contents)."
    send: [{from: cmd, to: meta, label: "GET index", color: "#1c7ed6"}]
    tables: {"how far did it get?": {set: [["1 metadata", "a repository, a URL, an HTTP status or a file path"]]}}
  - caption: "2. Dependencies. The solver plans a new state for the whole system: the package asked for, everything it needs, and what is already installed must all fit together."
    send: [{from: cmd, to: solve, label: "plan", color: "#1c7ed6"}]
    tables: {"how far did it get?": {set: [["2 dependencies", "packages and what each one depends on or conflicts with"]]}}
  - caption: "3. Download and trust. Each package file is fetched and checked: against a key the system trusts (a signature), and against the checksum in the index."
    send: [{from: meta, to: pkg, label: "checksum from index", color: "#e8590c"}, {from: pkg, to: keys, label: "signed by?", color: "#e8590c"}]
    tables: {"how far did it get?": {set: [["3 download, signature", "a key, a signature or a checksum"]]}}
  - caption: "4. Install. rpm or dpkg unpacks the files, runs the package's scripts and records the package in its database, one state at a time."
    send: [{from: solve, to: low, label: "transaction", color: "#2b8a3e"}, {from: low, to: files, label: "unpack, configure", color: "#2b8a3e"}]
    tables: {"how far did it get?": {set: [["4 install", "rpm or dpkg, a file, a script or a package's state"]]}}
  - caption: "5. Run time. The package manager is done. When the program starts, the dynamic linker must find every shared library it needs. A failure here is the program's, not the installer's."
    send: [{from: files, to: run, label: "start", color: "#c2255c"}]
    tables: {"how far did it get?": {set: [["5 run time", "a library or a file the program needs, at start"]]}}
  - caption: "The chain is complete: each step ran only because the one before it worked. Read any error the same way. The step it names is how far the install got, and that row of the table says what kind of thing to look at first."
```

### A method for every ticket

```mermaid
flowchart TD
  A["Read the exact error, every line"] --> B["Which step failed?<br/>metadata, dependencies, signature, install, run time"]
  B --> C["Reproduce it: the user's command,<br/>then the same step by hand"]
  C --> D["Compare with a case that works"]
  D --> E["Look at the thing itself:<br/>the URL, the database record, the file"]
  E --> F["Change one thing,<br/>then run the user's command again"]
  F -->|still broken| B
```

**Read the exact error.** Package managers print a lot, and the useful line is often not the last one.
Read every line: which repository, which Uniform Resource Locator (URL), which package, which file.

When a tool prints a suggestion of
its own, read it as evidence of what the tool thinks is wrong, not as an order. Before you run any command
that changes packages, ask what it will install or remove. `apt-get -s` (simulate) prints the
plan without changing anything (apt-get(8)), and dnf shows its transaction and asks before it runs it unless
you gave `-y` (dnf(8)).

**Find which step failed.** Use the table on the card. An error that names a URL happened before the solver
ever ran; an error from the dynamic linker happened after the package manager had finished.

**Reproduce it, then do that step by hand.** Every step has a tool that does only that step, so you can
repeat it without the rest of the chain around it:

| Step | Do it by hand | Read what is there |
|---|---|---|
| metadata | `curl -sS -o /dev/null -w '%{http_code}\n' URL` (`-I` for the headers only) | the `.repo` file or `.sources` file; `dnf repolist`; `apt-cache policy` |
| dependencies | `dnf repoquery --requires PKG`; `apt-cache depends PKG` | `apt-get check`; `dnf check` |
| signature | `rpm -K FILE.rpm`; `rpm -q gpg-pubkey` (the keys rpm trusts) | the `gpgkey=` and `Signed-By:` lines |
| install | `dpkg --audit`; `dpkg -l PKG`; `rpm -V PKG` | `/var/log/dpkg.log`, `/var/log/apt/term.log`, `/var/log/dnf.log` |
| run time | `ldd PROGRAM` | `ldconfig -p`, `/etc/ld.so.conf` |

<details class="deeper"><summary>Going deeper: the options in the table</summary>

- `curl -sS -o /dev/null -w '%{http_code}\n' URL`: `-s` hides the progress bar, and `-S` still shows an
  error if there is one. `-o /dev/null` throws the body away, and `-w '%{http_code}\n'` prints only the
  HTTP status code the server answered with. `-I` asks for the headers only (curl(1)).
- `dnf repoquery --requires PKG` and `apt-cache depends PKG` list what a package depends on, from the
  repository's metadata, without installing anything.
- `rpm -K FILE.rpm` checks a package file's digests and signature; `rpm -q gpg-pubkey` lists the keys rpm
  has imported (rpm(8)).
- `dpkg --audit` lists packages that aren't in a clean state; `rpm -V PKG` compares an installed package's
  files with what rpm recorded (dpkg(1), rpm(8)).

</details>

**Compare with a case that works.** Another package from the same repository, another repository on the
same mirror, another package in the same state, a library the linker does find. The difference between a
working case and a broken one is usually the fault.

A comparison also protects you from your own first idea. A guess points you at one suspect, and you then
see what fits it. Two cases side by side show you differences you hadn't thought to ask about, and the
fewer things differ between them, the more each difference is worth.

**Look at the thing itself.** A repository list says what someone meant; the mirror's answer to a URL says
what is there. A package's name says nothing about its state; dpkg's database does. A library's file on the
disk says nothing about whether the linker will find it; the linker's cache does.

A package manager's records are a map, and the disk is the territory. The Red Hat book on the RPM Package
Manager (RPM) works through what it means when the two disagree: either the records are damaged, or the
system has changed since they were written, and the second is much more likely
([Bailey, *Maximum RPM*, chapter 6](http://ftp.rpm.org/max-rpm/ch-rpm-verify.html)). So don't ask only
what the records say. Ask what is there now, and treat any difference as a clue about what happened in
between.

**Change one thing.** Then run the user's command, not your own test. If you change two things and it works,
you don't know which one fixed it, or what the other one broke.

## Part 1 — Ticket 1: dnf can't install jq from the company repository

### Where to look

Before dnf can plan anything it needs each enabled repository's metadata. A repository built with
createrepo_c is a directory with a `repodata/` folder in it, and `repodata/repomd.xml` is the file that
lists everything else (createrepo_c(8)). dnf finds it by taking a URL from the repository's `baseurl=`
(dnf.conf(5)) and adding `repodata/repomd.xml`. If that first file can't be had, dnf knows nothing about the
repository, so no package in it can be installed, however sure you are that it's there.

```show
title: "dnf and a healthy repository"
text: "Simulated: what srv1 asks repo1 for on a healthy install. Live mode animates your own HTTP on srv1–repo1."
simplifies: "Nothing is cached; dnf also asks for other metadata files the index lists, and fetches each key in gpgkey= only when it first needs it."
live: {link: "srv1:eth1", filter: HTTP, color: "#1c7ed6"}
tables:
  "srv1 asks repo1 for":
    columns: [request, answer]
    rows: []
simulate:
  - caption: "dnf reads the repository's section in /etc/yum.repos.d: its baseurl, and whether to check signatures. It asks for the index file at that URL plus repodata/repomd.xml. The table writes the baseurl as BASEURL."
    send:
      - {from: srv1, to: repo1, label: "GET …/repodata/repomd.xml", color: "#1c7ed6"}
    tables: {"srv1 asks repo1 for": {set: [["BASEURL/repodata/repomd.xml", "…"]]}}
  - caption: "nginx on repo1 finds a file at that path and answers 200 OK with it. repomd.xml lists the other metadata files and their checksums."
    send:
      - {from: repo1, to: srv1, label: "200 OK repomd.xml", color: "#2b8a3e"}
    tables: {"srv1 asks repo1 for": {set: [["BASEURL/repodata/repomd.xml", "200 OK"]]}}
  - caption: "dnf fetches the package list the index names. Now it knows jq, its version and what it requires, and the solver plans the transaction."
    send:
      - {from: srv1, to: repo1, label: "GET …-primary.xml.gz", color: "#1c7ed6"}
      - {from: repo1, to: srv1, label: "200 OK", color: "#2b8a3e"}
    tables: {"srv1 asks repo1 for": {set: [["BASEURL/repodata/…-primary.xml.gz", "200 OK"]]}}
  - caption: "dnf downloads each package from BASEURL plus the path the metadata gives, then checks its signature against the keys in gpgkey=. Only then does rpm install it. The end result on a healthy repository: every request answered 200 OK, in this order, and an installed package. Live mode lets you compare your own requests with this list."
    send:
      - {from: srv1, to: repo1, label: "GET …/Packages/jq-….rpm", color: "#e8590c"}
      - {from: repo1, to: srv1, label: "200 OK", color: "#2b8a3e"}
    tables: {"srv1 asks repo1 for": {set: [["BASEURL/Packages/…rpm", "200 OK"]]}}
```

### What the user saw

**srv1: install jq from the company mirror** in **Tests** runs the user's command:

```bash on:srv1
dnf -y install jq 2>&1 | tail -8
```

- `-y` answers yes to dnf's question before it runs the transaction (dnf(8)), so the command never stops
  to wait for you.
- `2>&1` sends error messages to the same place as normal output, so the next command sees both.
- `tail -8` keeps the last eight lines, as the **Tests** entry shows them.

```text
Company mirror (AlmaLinux 10 and company tools) 126 kB/s | 153  B     00:00
Errors during downloading metadata for repository 'company':
  - Status code: 404 for http://repo1.lab.example/almalinux/10/repodata/repomd.xml (IP: 192.168.29.1)
Error: Failed to download metadata for repo 'company': Cannot download repomd.xml: Cannot download repodata/repomd.xml: All mirrors were tried
```

Line by line: the first line is dnf's progress line for the repository named `Company mirror (AlmaLinux
10 and company tools)`, with a speed and a size. The next two say metadata failed for the repository with
the ID `company`, and give the HTTP status, the full URL and the address dnf connected to. The last line is
dnf's summary of the same failure.

### The tools and the questions

Read it line by line before you touch anything. Which step of the card did dnf reach? Did it get as far as
`jq` at all? Did it reach `repo1`, and did `repo1` answer? A 404 is an answer. In the words of HTTP's
standard, Request for Comments (RFC) 9110 §15.5.5, status 404 (Not Found) means the server "did not find a
current representation for the target resource". That rules out some causes at once and leaves others.
Then ask, in this order, and write each answer down:

1. Which repository, and which URL, does the error name? Where on `srv1` does that URL come from? `dnf
   repolist` lists the repositories dnf reads, and `/etc/yum.repos.d/` holds their files.
2. Reproduce the one failing request by hand, without dnf: ask `repo1` for the same URL with `curl`, from
   `srv1`. Do you get the same status?
3. Look at the thing itself: what does `repo1` serve? Its web server lists directories (nginx's
   `autoindex`), so `curl -s http://repo1.lab.example/` and the folders below it are readable from `srv1`.
   Compare what dnf asked for with what is there.
4. When the metadata loads, the next steps run: the solver, the download, the signature check. Read what dnf
   prints then too; it isn't done until `jq` runs.

**Predict.** dnf printed `All mirrors were tried`. If `repo1` had been switched off instead, would you have
seen a status code at all? What would the error have named instead?

**Task 1.** Make the user's command install `jq` on `srv1` from the company repository, with signature
checks still on. **srv1: install jq from the company mirror** in **Tests** shows it, and `dnf list --installed
jq` should show `@company` as where it came from.

### Confirm it

Run the user's command again, then `jq --version`. Read dnf's whole output this time: every step on the card
should be in it, from the metadata through the signature check to `Complete!`. If your change was to a file,
`dnf clean all` before the test makes dnf read the repository afresh instead of from its cache (dnf(8)).

**Close the ticket:** one sentence for the operations team, and one for your team. Then answer: "I checked
the list", the user said. Which list could they have read that said `jq` was there, while `srv1` couldn't
get it?

## Part 2 — Ticket 2: apt refuses to install anything on srv2

### Where to look

apt doesn't install one package into an empty room. Its solver plans a new state for the whole system:
the packages you ask for, and every package already installed. So a package you never asked for can stop
an install you did ask for, as the user's output below shows.

Underneath apt, dpkg records every package's state in its database, `/var/lib/dpkg/status`. A package moves
through several states on its way in (dpkg(1), "Package states"):

| State | What it means |
|---|---|
| `not-installed` | not on the system |
| `half-installed` | installing started and didn't finish |
| `unpacked` | the files are in place, the package isn't configured yet |
| `half-configured` | configuring started and didn't finish |
| `triggers-awaited`, `triggers-pending` | waiting on another package's trigger, or with one of its own to run |
| `installed` | unpacked and configured |

`dpkg -l NAME` (list) prints a package's state as two or three letters at the start of its line
(dpkg-query(1)):

| Letter | Says | Values |
|---|---|---|
| first | what is wanted | `u` unknown, `i` install, `r` remove, `p` purge, `h` hold |
| second | the state now | `n` not-installed, `c` config-files, `H` half-installed, `U` unpacked, `F` half-configured, `W` triggers-awaited, `t` triggers-pending, `i` installed |
| third (optional) | an error flag | `R`, reinstall required |

Uppercase means bad, as the header says. A healthy installed package is `ii`: wanted installed, and
installed:

```bash on:srv2
dpkg -l bash
```

```text
Desired=Unknown/Install/Remove/Purge/Hold
| Status=Not/Inst/Conf-files/Unpacked/halF-conf/Half-inst/trig-aWait/Trig-pend
|/ Err?=(none)/Reinst-required (Status,Err: uppercase=bad)
||/ Name           Version      Architecture Description
+++-==============-============-============-=================================
ii  bash           5.2.37-2+b10 arm64        GNU Bourne Again SHell
```

The first three lines are the header: they spell out each letter, in the order of the columns. The last
line is the package: `ii`, then its name, version, architecture and description.

```show
title: "A package's way through dpkg's states"
text: "Step through one healthy install as dpkg logged it, state by state."
simplifies: "One package with no maintainer scripts or triggers; the log's date column is dropped. A package that waits on a trigger passes through triggers-pending too."
scene:
  - type: lanes
    from: "acme-report installed with apt-get on pkg-debian-apt's srv1, dpkg 1.22.22 (Dec 19)"
    lanes: [{acme: acme-report}]
    slots: [{ni: "none (not-installed)"}, {hi: "copying (half-installed)"}, {un: "files in (unpacked)"}, {hc: "setup (half-configured)"}, {ok: "ready (installed)"}]
  - {type: terminal, host: "root@srv1", prompt: "#", from: "pkg-debian-apt throwaway run, /var/log/dpkg.log (Dec 19)"}
start:
  pins: {now: ni}
simulate:
  - caption: "apt hands dpkg the .deb. dpkg logs the install and marks the package half-installed while it unpacks."
    run:
      cmd: grep acme-report /var/log/dpkg.log | cut -d' ' -f2-
      out: |
        19:01:59 install acme-report:all <none> 1.0
        19:01:59 status half-installed acme-report:all 1.0
      hl: {"half-installed": warn}
    pins: {now: hi}
    mark: {acme.hi: {text: logged, tone: warn}}
  - caption: "The files are in place: unpacked. The package isn't configured yet."
    run: {out: "19:01:59 status unpacked acme-report:all 1.0", hl: {"unpacked": warn}}
    pins: {now: un}
    mark: {acme.un: {text: logged, tone: warn}}
  - caption: "dpkg configures it, after everything it depends on is configured. While configuring it is half-configured."
    run:
      out: |
        19:01:59 configure acme-report:all 1.0 <none>
        19:01:59 status unpacked acme-report:all 1.0
        19:01:59 status half-configured acme-report:all 1.0
      hl: {"half-configured": warn}
    pins: {now: hc}
    mark: {acme.hc: {text: logged, tone: warn}}
  - caption: "Configured: installed. dpkg -l shows it as ii."
    run: {out: "19:01:59 status installed acme-report:all 1.0", hl: {"status installed": ok}}
    pins: {now: ok}
    mark: {acme.ok: {text: "ready (ii)", tone: ok}}
  - caption: "apt-get check reads the database and finds every dependency met: no error, exit status 0. The solver is free to plan anything else."
    run:
      cmd: apt-get check; echo rc=$?
      out: |
        Reading package lists...
        Building dependency tree...
        Reading state information...
        rc=0
      hl: {"rc=0": ok}
```

### What the user saw

**srv2: install anything** in **Tests** runs the user's command:

```bash on:srv2
apt-get install -y hello 2>&1 | tail -8
```

`-y` answers yes to apt's question before it changes anything (apt-get(8)); `2>&1` and `tail -8` work as
in Ticket 1. In the output, lines starting with `E:` are errors. The lines above them are apt's working
notes and what it found.

```text
Building dependency tree...
Reading state information...
You might want to run 'apt --fix-broken install' to correct these.
The following packages have unmet dependencies:
 acme-agent : Depends: tree but it is not going to be installed
E: Unmet dependencies. Try 'apt --fix-broken install' with no packages (or specify a solution).
E: The following information from --solver 3.0 may provide additional context:
   Unmet dependencies. Try 'apt --fix-broken install' with no packages (or specify a solution).
```

### The tools and the questions

Which step of the first card is this? Did apt get as far as `hello`? Which package does the error name, and
is it the one the user asked for? Then ask:

1. What does dpkg's database say about the package the error names? `dpkg -l NAME`: read both letters
   against the header. `dpkg --audit` lists every package that isn't in a clean state, and says nothing when
   all is well (dpkg(1)).
2. What does apt itself think of the system, with no package named? `apt-get check` updates the cache and
   checks for broken dependencies (apt-get(8)).
3. Where did that package come from, and where could what it depends on come from? `apt-cache policy NAME`
   shows each version apt knows and from which source; the `/var/lib/dpkg/status` line is the database
   itself. Ask the same for each package it depends on.
4. What happened when it was put on? `/var/log/dpkg.log` records every state change with a time, and
   `/var/log/apt/history.log` every apt run. Compare the agent's lines with a package that apt installed,
   such as one from the mirror.
5. apt printed a suggestion. Before you take it, or any other change, simulate it with `-s` and read the
   plan: which packages would be installed, which removed? Does that plan keep the rule about `acme-agent`?

**Predict.** apt refuses `hello`, a package with no link to Acme at all. Is the cause more likely in the
mirror, in `hello`, or in the state of the system apt starts from?

**Task 2.** Make apt install again on `srv2`, with `acme-agent` installed, configured and working (it prints
its inventory of `/etc`), and dpkg reporting nothing broken. **srv2: install anything** in **Tests** shows
it.

### Confirm it

Run the user's command again. Then run what apt and dpkg say about the whole system, not only about the one
package: `dpkg --audit` should print nothing, `apt-get check` should end without an `E:` line, `dpkg -l
acme-agent` should show the two letters of a healthy package, and `acme-agent` should print its inventory.

**Close the ticket:** one sentence for the operations team, and one for your team. Then answer: why did one
package stop every apt command, even those for packages that have nothing to do with it?

## Part 3 — Ticket 3: the vendor tool acme-query won't start

### Where to look

This ticket comes after the package manager's job. `acme-query` was unpacked by hand, so no package
database knows it, and its error comes from the last step on the first card: the program starting. A
program built with shared libraries names each library it needs by its soname (for example `libc.so.6`),
and before `main()` runs, the dynamic linker, `ld.so`, must find a file for every one. ld.so(8) gives its
search order, for a name without a slash in it:

1. the directories in the program's `DT_RPATH` attribute, if it has no `DT_RUNPATH`;
2. the directories in the `LD_LIBRARY_PATH` environment variable;
3. the directories in the program's `DT_RUNPATH` attribute;
4. the cache file `/etc/ld.so.cache`, which `ldconfig` builds from the directories named in
   `/etc/ld.so.conf` and the files it includes (ldconfig(8));
5. the default directories, `/lib` and then `/usr/lib`.

If no step finds it, ld.so stops the program before it starts, with "error while loading shared libraries".

```show
title: "How the linker finds a library"
text: "Step through ld.so finding libc.so.6 for /bin/ls, a healthy case."
simplifies: "ls has no RPATH or RUNPATH and LD_LIBRARY_PATH is unset, so those steps are skipped; it also needs other libraries, found the same way."
stage:
  nodes:
    prog: {at: [40, 130], icon: "⚙", label: "/bin/ls"}
    ld: {at: [230, 130], kind: server, label: "ld.so"}
    env: {at: [430, 20], icon: "🧾", label: "RPATH, env, RUNPATH"}
    cache: {at: [430, 130], icon: "🗂", label: "/etc/ld.so.cache"}
    dflt: {at: [430, 240], icon: "📁", label: "/lib, /usr/lib"}
    conf: {at: [650, 130], icon: "📄", label: "/etc/ld.so.conf"}
  links:
    - prog-ld
    - ld-env
    - ld-cache
    - ld-dflt
    - cache-conf
tables:
  "ld.so's search for libc.so.6":
    columns: [where, result]
    rows: []
simulate:
  - caption: "Long before, ldconfig read /etc/ld.so.conf and the files it includes, scanned each directory they name and the default ones, and wrote what it found into the cache."
    send: [{from: conf, to: cache, label: "ldconfig", color: "#2b8a3e"}]
  - caption: "The kernel starts /bin/ls with ld.so. The program's header lists the sonames it needs, libc.so.6 among them."
    send: [{from: prog, to: ld, label: "needs libc.so.6", color: "#1c7ed6"}]
  - caption: "ld.so checks the program's own paths and the environment first. Here there are none."
    send: [{from: ld, to: env, label: "libc.so.6?", color: "#1c7ed6"}]
    tables: {"ld.so's search for libc.so.6": {set: [["RPATH, LD_LIBRARY_PATH, RUNPATH", "none set"]]}}
  - caption: "It looks the name up in the cache and finds a path. Only if the cache had no entry would it try the default directories, and after those, give up."
    send: [{from: ld, to: cache, label: "libc.so.6?", color: "#1c7ed6"}, {from: cache, to: ld, label: "/lib/…/libc.so.6", color: "#2b8a3e"}]
    tables: {"ld.so's search for libc.so.6": {set: [["/etc/ld.so.cache", "found"]]}}
```

That is what `ldd` reports for a program that works, and what the cache holds for one of its libraries:

```bash on:srv2
ldd /bin/ls
cat /etc/ld.so.conf
ldconfig -p | head -1
ldconfig -p | grep 'libc.so.6 '
```

- `ldd /bin/ls` lists each library `ls` needs and the file the linker would load for it.
- `cat /etc/ld.so.conf` shows the linker's configuration file.
- `ldconfig -p | head -1` prints the first line of the cache listing, the count of entries.
- `ldconfig -p | grep 'libc.so.6 '` keeps the cache entry for one library. The space inside the quotes
  stops the pattern matching longer names that start the same way.

```text
	linux-vdso.so.1 (0x0000f3932cefd000)
	libselinux.so.1 => /lib/aarch64-linux-gnu/libselinux.so.1 (0x0000f3932ce10000)
	libcap.so.2 => /lib/aarch64-linux-gnu/libcap.so.2 (0x0000f3932cde0000)
	libc.so.6 => /lib/aarch64-linux-gnu/libc.so.6 (0x0000f3932cc20000)
	/lib/ld-linux-aarch64.so.1 (0x0000f3932cec0000)
	libpcre2-8.so.0 => /lib/aarch64-linux-gnu/libpcre2-8.so.0 (0x0000f3932cb60000)
include /etc/ld.so.conf.d/*.conf
212 libs found in cache `/etc/ld.so.cache'
	libc.so.6 (libc6,AArch64) => /lib/aarch64-linux-gnu/libc.so.6
```

Each `ldd` line reads `soname => file (address)`; the address changes from run to run. The other lines are
`ldd`'s own entries: `linux-vdso.so.1`, which the kernel provides with no file (vdso(7)), and ld.so itself.
`/etc/ld.so.conf` is a single `include` line, the cache holds 212 entries, and its `libc.so.6` entry points
at the same file `ldd` named. That agreement is what a healthy case looks like.

### What the user saw

**srv2: start acme-query** in **Tests** runs the user's command:

```bash on:srv2
echo "{}" | /opt/acme/bin/acme-query . 2>&1
```

`echo "{}"` hands the tool an empty JSON document, and `.` is `jq`'s filter for "print the input as it is"
(jq manual, "Identity"). A working tool prints `{}`. `2>&1` keeps the error message in the output.

```text
/opt/acme/bin/acme-query: error while loading shared libraries: libjq.so.1: cannot open shared object file: No such file or directory
```

The shell reports exit status 127 for it, the status the linker exits with when it can't load a program
(measured here with `echo $?`), the same number bash uses for "command not found" (bash(1), "Exit
status"). The number alone
doesn't tell the two apart; the message does.

### The tools and the questions

Read the message: which program, which library, and which step of the first card? Then ask:

1. Which libraries does `acme-query` need, and which of them does the linker not find? `ldd` marks each one
   it can't find `not found` (as `pkg-libraries` showed). Is it one library, or more?
2. Does a file with that name exist anywhere on `srv2`? `find / -xdev -name 'NAME*'` answers that. If it
   exists, the question is no longer "is it there?" but "why doesn't the linker look there?".
3. Walk the search order above, one step at a time, for this program. Does it carry its own paths?
   (`readelf -d PROGRAM | grep -E 'RPATH|RUNPATH'` prints them, if any.) What does the cache hold for the
   name (`ldconfig -p | grep NAME`)? Which directories does `/etc/ld.so.conf` lead to, through every file it
   includes?
4. Compare with a case that works: a library the cache does hold, and the line that put its directory
   there. What is different?
5. The cache is built, not live: a change to the files under `/etc/ld.so.conf.d` reaches programs only when
   `ldconfig` runs again (ldconfig(8)).

**Predict.** The ticket's rules don't accept a fix through `LD_LIBRARY_PATH` in someone's shell. Why would
such a fix not reach the reporting team's scheduled jobs, even if it worked in your terminal?

**Task 3.** Make `acme-query` start for every user and every program, with no `LD_LIBRARY_PATH` anywhere:
the linker must find its libraries through its own configuration and cache. **srv2: start acme-query** in
**Tests** shows it: the tool should print `{}`.

### Confirm it

Run the user's command again, then once more in an environment with no `LD_LIBRARY_PATH` at all, as a
scheduled job would start it: `echo '{"t":3}' | env -u LD_LIBRARY_PATH /opt/acme/bin/acme-query -c .`
should print `{"t":3}`. Here `env -u LD_LIBRARY_PATH` starts the tool with that variable removed from its
environment (env(1)), and `-c` makes `jq` print its output on one line. Then ask `ldd` and `ldconfig -p` again: every library should have a path, and the
cache should name it.

**Close the ticket:** one sentence for the reporting team, and one for your team. Then answer: the vendor's
demo worked. What could the demo machine have had that `srv2` didn't, and how would you check a vendor
tool on a new server before the users do?

## Implementation notes

- **The servers are containers.** Nothing is rebooted. `srv2` has no network interface of its own besides
  the lab's management link, and its Debian sources are switched off, so `/srv/mirror` is all apt can use.
- **The mirror is a flat repository.** `srv2`'s `/srv/mirror` is a single folder with `Packages`, `Release`
  and a signed `InRelease`, named in `/etc/apt/sources.list.d/company.sources` with `Suites: ./`
  (sources.list(5): a suite given as an exact path, with no components).
- **The outputs** in this workbook come from an arm64 host. On an x86-64 host the library paths read
  `x86_64-linux-gnu` instead of `aarch64-linux-gnu`, and the package architecture is `amd64`.
- **Traffic** on `srv1`–`repo1` is only what you send: dnf's and curl's HTTP requests.

## Summary

- An install is a chain of steps: metadata, dependencies, download and signature, install, and then the program's own start. An error comes from the step that failed.
- The first question for a ticket is how far the install got. What the error names, such as a repository, a package or a library, tells you the step.
- Every step has a tool that does only that step, so you can repeat it by hand without the rest of the chain.
- Comparing a broken case with a working one shows differences you hadn't thought to ask about.
- Records say what should be there. The server's answer, the package database and the disk show what is there.
- A suggestion printed by a tool is evidence, not an order. Simulate a change and read the plan before you run it.
- Change one thing at a time, then run the user's own command. The ticket closes when that command works and no protection has been switched off.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Metadata | The index that says which packages a repository has, with their versions, dependencies and checksums | Where an install can fail |
| Solver | The part that plans a new state for the whole system | Where an install can fail |
| Simulate | Print the plan of a change without making the change | A method for every ticket |
| Working case | A similar thing that does work, used to find the difference that matters | A method for every ticket |
| Checksum | A fingerprint of a file's contents, used to detect a changed or damaged file | Where an install can fail |
| Signature | Proof, checked against a key the system trusts, of who made a package or an index | Where an install can fail |
| Status code | The number a web server answers with | A method for every ticket |
| Dynamic linker | The program that must find a file for every library before a program runs | Where an install can fail |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check pkg-troubleshooting
```

For each ticket, also run the user's own command from **Tests** once more: the ticket is closed when *their*
command works.

## Further consideration

1. All three faults could have been found before any user did. For each one, what one command, run right
   after the change that caused it, would have shown it?
2. Ticket 2 apt printed its own suggestion. When is it safe to take a package manager's suggestion as it
   stands, and what would you check first on a server you didn't set up?
3. `srv1` checks package signatures, and the company repository's metadata comes over plain HTTP. What does
   `gpgcheck=1` protect against, and what would `repo_gpgcheck=1` add (dnf.conf(5))?
4. Ticket 3's tool lives outside any package. What would you lose, and what would you gain, by asking the
   vendor for a real package with its dependencies declared?

## Reference

- [dnf(8)](https://dnf.readthedocs.io/en/latest/command_ref.html): `install`, `repolist`, `repoquery`, `check`, `clean all`, `-y` (Concepts, Ticket 1)
- [dnf.conf(5)](https://dnf.readthedocs.io/en/latest/conf_ref.html): `baseurl`, `gpgcheck`, `gpgkey`, `repo_gpgcheck` (Ticket 1, Further consideration)
- [createrepo_c(8)](https://manpages.debian.org/trixie/createrepo-c/createrepo_c.8.en.html): a repository's `repodata/` and `repomd.xml` (Ticket 1)
- [RFC 9110 §15.5.5](https://www.rfc-editor.org/rfc/rfc9110.html#section-15.5.5): 404 Not Found (Ticket 1)
- [nginx, ngx_http_autoindex_module](https://nginx.org/en/docs/http/ngx_http_autoindex_module.html): directory listings (Ticket 1)
- [curl(1)](https://curl.se/docs/manpage.html): `-I`, `-o`, `-w '%{http_code}'` (Concepts, Ticket 1)
- [rpm(8)](https://manpages.debian.org/trixie/rpm/rpm.8.en.html): `-K`, `-V`, `-q gpg-pubkey` (Concepts)
- [apt-get(8)](https://manpages.debian.org/trixie/apt/apt-get.8.en.html): `install`, `check`, `-s` (Concepts, Ticket 2)
- [apt-cache(8)](https://manpages.debian.org/trixie/apt/apt-cache.8.en.html): `policy`, `depends` (Concepts, Ticket 2)
- [dpkg(1)](https://manpages.debian.org/trixie/dpkg/dpkg.1.en.html): package states, `--audit`, `-l` (Ticket 2)
- [dpkg-query(1)](https://manpages.debian.org/trixie/dpkg/dpkg-query.1.en.html): the state letters of `-l` (Ticket 2)
- [sources.list(5)](https://manpages.debian.org/trixie/apt/sources.list.5.en.html): `.sources` files, `Signed-By`, exact-path suites (Implementation notes)
- [ld.so(8)](https://man7.org/linux/man-pages/man8/ld.so.8.html): the library search order, `DT_RPATH`, `LD_LIBRARY_PATH`, `DT_RUNPATH` (Ticket 3)
- [ldconfig(8)](https://man7.org/linux/man-pages/man8/ldconfig.8.html): `/etc/ld.so.conf`, `/etc/ld.so.cache`, `-p` (Ticket 3)
- [ldd(1)](https://man7.org/linux/man-pages/man1/ldd.1.html): ldd prints the shared libraries a program needs (Ticket 3)
- [vdso(7)](https://man7.org/linux/man-pages/man7/vdso.7.html): `linux-vdso.so.1` (Ticket 3)
- [env(1)](https://manpages.debian.org/trixie/coreutils/env.1.en.html): `-u`, remove a variable from the environment (Ticket 3)
- [bash(1)](https://manpages.debian.org/trixie/bash/bash.1.en.html): "Exit status", 127 for a command not found (Ticket 3)
- [jq manual](https://jqlang.org/manual/): the identity filter `.` and the option `-c` (Ticket 3)
- [readelf(1)](https://man7.org/linux/man-pages/man1/readelf.1.html): `-d`, the dynamic section (Ticket 3)
- Debian Documentation Project, ["A Brief History of Debian"](https://www.debian.org/doc/manuals/project-history/detailed.en.html), debian.org: dpkg first, apt with Debian 2.1 in March 1999 (Introduction)
- Edward C. Bailey, [*Maximum RPM*, chapter 6, "Using RPM to Verify Installed Packages"](http://ftp.rpm.org/max-rpm/ch-rpm-verify.html), Red Hat: what a difference between records and disk means (Concepts)
