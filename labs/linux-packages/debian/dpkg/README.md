# dpkg: the package database and package files

## Introduction

**What dpkg is.** dpkg is the lower of Debian's two package layers. It installs or removes one package file you hand it, and it keeps the package database, a ledger of every package and every file it placed. In `pkg-debian-apt` you used apt, the layer on top, and saw dpkg's messages in its output; `pkg-primer` explains why the work is split in two. This lab works with dpkg directly.

**The problem it solves.** Without a ledger, a program's files simply dissolve into the system. A year later
nobody can say which of the thousands of files under /usr belong to it, whether two programs are fighting
over the same path, or what is safe to delete.

The ledger answers all three. What it costs is a rule of
conduct: it is only true as long as everything goes through dpkg. A file copied in by hand never gets a
line, and a file deleted by hand keeps one.

**Where it came from.** dpkg could say "no, something is missing" years before apt could go and fetch it;
`pkg-primer` tells who drew that line between the two (Introduction, "At Debian").

**Where this lab fits.** This is the second lab of the *Debian packages: apt and dpkg* series, after `pkg-debian-apt` and before `pkg-debian-repositories`. Its Red Hat counterpart is `pkg-rpm-rpm`.

## Before you start

- `pkg-debian-apt`: apt install, remove and purge, and the `rc` and `hi` states.
- `pkg-primer`: the low layer and the high layer.

## Scenario

`srv1` now gets its software from the company mirror with apt. Three questions came in today:

1. The security team asks which package put `/usr/sbin/nft` on the server.
2. A colleague reports that `hello`, a small test program, prints something odd, and suspects someone
   overwrote it.
3. A supplier mailed a package file, `/root/acme-agent_1.4_all.deb`, that is in no repository.

All three are jobs for dpkg, the layer under apt.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13 "trixie", dpkg 1.22.22, apt 3.0.4) | the server you administer | `eth1` `192.168.28.10/24` |
| `repo1` | Linux (Debian 13, nginx) | the company package mirror, `http://repo1.lab.example/` on Transmission Control Protocol (TCP) port 80 | `eth1` `192.168.28.1/24` |

> **What's real here.** Each node is a container on the lab's virtual machine, sharing its kernel. That
> doesn't matter here: dpkg's database is a set of ordinary files, and `dpkg` and `apt` on `srv1` are the
> real Debian 13 programs. Three things are staged for the story:
>
> - **The damage is planted.** Nobody broke into `srv1`. The lab's start-up script installs `hello` and
>   then overwrites its program file, so that you have a changed file to find.
> - **The supplier's file was built on `srv1`.** No mail arrived. The start-up script builds
>   `acme-agent_1.4_all.deb` in `/root`, and removes `tree` so that the package has a missing dependency.
> - **The mirror is small.** PYITE runs without Internet access. `repo1` stands in for the company mirror
>   and holds only the few real Debian packages these labs use, such as `hello` and `tree`.
>
> The `show` cards animate what happens. The checksums, file lists and downloads in them are the lab's
> own, from the outputs below.

## Concepts for this lab

### The package database

dpkg remembers everything it installed, in plain files under `/var/lib/dpkg/`. Think of a warehouse ledger:
one page per parcel, saying what was in it and where each item went.

dpkg(1), "Files", describes the main file, `status`, and its daily backup in `/var/backups`. Next to it,
each package has a few files of its own; `ls /var/lib/dpkg/info/hello.*` shows them on `srv1`.

dpkg's manual doesn't say why the ledger is plain text rather than a binary database. The effect is easy
to see, though: you can read it with ordinary tools, and this lab does.

| File | What it records | Read by |
|---|---|---|
| `/var/lib/dpkg/status` | one stanza (a block of lines) per package: its name, version, dependencies and `Status:` line | `dpkg -l`, apt |
| `/var/lib/dpkg/info/<package>.list` | every path the package installed | `dpkg -L`, `dpkg -S` |
| `/var/lib/dpkg/info/<package>.md5sums` | a Message Digest 5 (MD5) checksum of every file the package shipped | `dpkg --verify` |
| `/var/lib/dpkg/info/<package>.conffiles` | the package's configuration files | dpkg, on upgrade and purge |

The questions are answered by a helper program, `dpkg-query`. When you type `dpkg -l`, `-L` or `-S`, dpkg
passes the option on to it (dpkg(1)). None of these files is edited by hand.

### The two letters of dpkg -l

A package manager is always working from a wish towards a fact. You wished for a package; is it really
there yet? The interesting moments are when the two disagree: an installation that stopped halfway, a
removal that left something behind. dpkg records the wish and the fact separately, so that after a crash
or a failed step it knows both where it was going and how far it got.

Every line of `dpkg -l` starts with at least two letters (dpkg-query(1)).

- The first is what you **asked for**.
- The second is where the package **is**.
- A third, `R`, appears only when the package needs reinstalling.

An upper-case letter "indicates the package is likely to cause severe problems".

| Position | Letters you'll meet | Meaning |
|---|---|---|
| desired action | `i` install, `h` hold, `r` remove, `p` purge | what the administrator chose |
| state | `i` installed, `c` config-files, `U` unpacked, `F` half-configured, `H` half-installed | how far dpkg got |

So `ii` is the normal, healthy line. `hi` is installed and held; `rc` is removed with its configuration left
(`pkg-debian-apt`). `iU` means "you wanted it installed, and it is unpacked but not configured": its files
are on disk, but its setup step never ran.

### What dpkg checks, and what it doesn't fetch

Installing a package file has four steps (dpkg(1), `--install`):

1. Extract its control files (the packing slip).
2. Run its pre-install script.
3. Unpack its files.
4. Configure it.

Configuring is where dependencies are enforced. A package is not configured until everything it
`Depends:` on is installed and configured.

**Why are unpacking and configuring two steps?** It looks fussy until two packages change together. Take a
library and its matching development package, where each version insists on exactly its own partner.
Upgrade either one first, and for a moment the rule is broken.

Debian Policy's answer is to relax the rule
while files are being unpacked: put both new packages on disk, then configure them in dependency order. It
says that keeping every dependency true at every stage "would be impossible"
([Debian Policy, §7.2 and its note 2](https://www.debian.org/doc/debian-policy/ch-relationships.html#binary-dependencies-depends-recommends-suggests-enhances-pre-depends)).
The cost is a state between the two steps, where a package's files are present but it isn't ready. You'll
put a package into that state in Part 3.

**Who fetches what is missing?** dpkg checks dependencies, but it never fetches anything. It has no idea where a missing dependency could
come from. That is apt's job: `apt install -f` ("fix broken") asks apt to finish what dpkg left half-done.

### Checksums: integrity, not security

A **checksum** is a short fingerprint computed from a file's contents. Change one byte of the file and
the fingerprint changes. `dpkg --verify` compares each installed file with the checksum stored when the
package was unpacked.

Its manual is blunt: "This is only an integrity check and should not be considered as any kind of security
verification" (dpkg(1)). Anyone who can overwrite `/usr/bin/hello` as root can also rewrite the checksum
file next to it. So it catches accidents and careless changes, not a careful attacker.

So where does Debian check that a package is genuine? One step earlier, in apt. When a maintainer uploads
a package it is signed, but the archive strips that signature off after checking it, and records the
package's checksum in the signed index instead. The checks are "distinct from checking signatures on a per
package basis" ([apt-secure(8)](https://manpages.debian.org/trixie/apt/apt-secure.8.en.html)).

The gain is
that one signature covers the whole archive. The cost lands exactly where Part 3 goes: a package file that
arrives outside a repository has left its proof behind.

## Part 1 — Asking the database

### The idea

The database answers questions in both directions:

- From a package, `dpkg -L` lists its files.
- From a file, `dpkg -S` finds the package that installed it.

Both read the `.list` files. Neither looks at the disk or asks the mirror. So a file that no package
installed, like one you created yourself, has no owner.

```show
title: "dpkg -L and dpkg -S read the same ledger"
text: "Step through two questions answered from srv1's own /var/lib/dpkg. The left table holds paths from dpkg's file lists; the right one, what dpkg printed."
simplifies: "Only the five nftables paths grep kept are shown, one shortened with …; the real list holds more, and every other package has a list of its own."
scene: {type: table, from: "pkg-debian-dpkg, dpkg 1.22.22 on Debian 13 (this workbook's output)"}
tables:
  "dpkg's file lists (*.list)":
    columns: [path, package]
    rows:
      - [/etc, nftables]
      - [/etc/nftables.conf, nftables]
      - ["/usr/lib/…/nftables.service", nftables]
      - [/usr/sbin, nftables]
      - [/usr/sbin/nft, nftables]
  "dpkg prints":
    columns: [command, answer]
    rows: []
simulate:
  - caption: "Each installed package has a .list file under /var/lib/dpkg/info: every path dpkg unpacked for it, directories included."
  - caption: "dpkg -L nftables prints the paths in nftables.list, from top to bottom."
    tables: {"dpkg prints": {set: [[dpkg -L nftables, "5 paths (grep kept these)"]]}}
    mark: {"dpkg's file lists (*.list)": {/etc: info, /etc/nftables.conf: info, "/usr/lib/…/nftables.service": info, /usr/sbin: info, /usr/sbin/nft: info}}
  - caption: "dpkg -S /usr/sbin/nft searches the same lists the other way, and prints package: path."
    tables: {"dpkg prints": {set: [[dpkg -S /usr/sbin/nft, "nftables: /usr/sbin/nft"]]}}
    mark: {"dpkg's file lists (*.list)": {/usr/sbin/nft: ok}, "dpkg prints": {dpkg -S /usr/sbin/nft: ok}}
  - caption: "/root/report.json is in no package's list, so dpkg finds no owner. Neither question read the file or asked repo1."
    tables: {"dpkg prints": {set: [[dpkg -S /root/report.json, no path found matching pattern]]}}
    mark: {"dpkg prints": {dpkg -S /root/report.json: bad}}
```

**Predict.** `dpkg -l` on `srv1` lists over 300 packages. Think back to what you left behind in
`pkg-debian-apt`. How many lines would you expect with a first letter other than `i`?

**Task 1.** Find the package that installed `/usr/sbin/nft`, and write just its name into
`/root/answers/owner`. First, look around the database:

```bash on:srv1
dpkg -l | head -8
dpkg -l | tail -n +6 | cut -c1-2 | sort | uniq -c
dpkg -L nftables | grep -E "bin|etc|service"
dpkg -S /usr/sbin/nft
dpkg -S /root/report.json
```

```text
Desired=Unknown/Install/Remove/Purge/Hold
| Status=Not/Inst/Conf-files/Unpacked/halF-conf/Half-inst/trig-aWait/Trig-pend
|/ Err?=(none)/Reinst-required (Status,Err: uppercase=bad)
||/ Name                           Version                              Architecture Description
+++-==============================-====================================-============-================================================================================
ii  acl                            2.3.2-2+b1                           arm64        access control list - utilities
ii  adduser                        3.152                                all          add and remove users and groups
ii  apt                            3.0.4                                arm64        commandline package manager
      1 hi
    312 ii
/etc
/etc/nftables.conf
/usr/lib/systemd/system/nftables.service
/usr/sbin
/usr/sbin/nft
nftables: /usr/sbin/nft
dpkg-query: no path found matching pattern /root/report.json
```

| Command | What it does |
|---|---|
| `dpkg -l \| head -8` | the first eight lines of the package list: the five-line header and three packages |
| `dpkg -l \| tail -n +6 \| cut -c1-2 \| sort \| uniq -c` | skips the header (`tail -n +6` starts at line 6), keeps each line's first two characters (`cut -c1-2`), and counts each pair (`sort \| uniq -c`) |
| `dpkg -L nftables \| grep -E "bin\|etc\|service"` | lists the paths of package `nftables`, keeping only lines that contain `bin`, `etc` or `service` |
| `dpkg -S /usr/sbin/nft` | names the package whose file list contains that path |
| `dpkg -S /root/report.json` | the same question for a file you made in `pkg-debian-apt` |

How to read it:

- **The header**: the three lines starting with `|` explain the columns. In each word, the upper-case
  letter is the one used in the column: `Inst` gives `i`, `Conf-files` gives `c`.
- **A package line**: state letters, name, version, architecture, description. `ii  acl  2.3.2-2+b1` is
  installed and healthy.
- **The count**: `1 hi` and `312 ii`, 313 packages in all.
- **The `dpkg -L` lines**: directories (`/etc`, `/usr/sbin`) as well as files.
- **The `dpkg -S` answers**: `nftables: /usr/sbin/nft` is `package: path`; the last line is dpkg finding no
  owner.

Now save only the package name. `cut -d: -f1` splits the line at each colon and keeps the first field:

```bash on:srv1
dpkg -S /usr/sbin/nft | cut -d: -f1 > /root/answers/owner
cat /root/answers/owner
```

```text
nftables
```

### What happened

The header of `dpkg -l` is its own legend, so you never need to memorize the letters.

Counting the first two columns found one `hi` line: `jq`, held in `pkg-debian-apt`. The other 312 are
`ii`. There is no `rc` line, because that lab purged `acme-report`.

`dpkg -L` printed directories as well as files, since a package also records the directories it created.
`dpkg -S` answered from those same lists, in the form `package: path`, so `cut -d: -f1` kept the name.
For a library the name itself contains a colon and an architecture, `libnftables1:arm64`, and you'd cut
differently. The file you made yourself had no owner, because no package's list names it.

```quiz
question: "You find /usr/local/bin/backup.sh on srv1. dpkg -S /usr/local/bin/backup.sh prints 'no path found'. What does that tell you?"
choices:
  - text: "No package installed it: someone copied it there, or a script created it"
    correct: true
    why: "dpkg -S only searches the file lists of installed packages; a file dpkg didn't unpack has no owner."
  - text: "The file is damaged"
    why: "dpkg -S doesn't read the file at all; checking contents is dpkg --verify's job."
  - text: "Its package was removed but the file was left as configuration"
    why: "A package in the rc state still has a .list; dpkg -S would name it."
```

## Part 2 — Finding and repairing a changed file

### The idea

`hello` should print a greeting, but it prints "this is not hello". Rather than guess, compare every file of
the package with the checksum dpkg stored when it unpacked it. The package's `.md5sums` file holds those
checksums, made with Message Digest 5 (MD5).

Once you know which file changed, the fix is simple. Let apt fetch the same version from the mirror, and
unpack it again over the damaged copy.

**How to read a `--verify` line** (dpkg(1), `--verify-format`). A line has nine characters, then an
attribute, then the path. Each character is one check:

- `?` means the check isn't done;
- `.` means it passed;
- a letter means it failed.

dpkg today fully performs only the digest (checksum) check. So the third character, `5`, is the one to
look for.

| Position | Character | Meaning |
|---|---|---|
| 1, 4–9 | `?` | not supported, always `?` |
| 2 | `M` | file mode check failed; only partly emulated: never `.`, and `M` only if the path is no longer a regular file |
| 3 | `5` | **the digest check failed: the file contents have changed** |
| attribute | `c` | the path is a conffile |

```show
title: "Verify, then reinstall from the mirror"
text: "Step through dpkg --verify hello and apt reinstall hello. The table holds the first eight hex digits of two MD5 checksums of /usr/bin/hello."
simplifies: "Only /usr/bin/hello is shown; dpkg --verify checks every file of the package the same way. Checksums are shortened."
tables:
  "srv1: /usr/bin/hello":
    columns: [checksum, value]
    rows:
      - [stored in hello.md5sums, c02e0ce2…]
      - [on disk, a2fce9f4…]
start:
  ports: {srv1:eth1: {text: "hello changed", tone: bad}}
simulate:
  - caption: "dpkg --verify hello hashes each file and compares it with hello.md5sums. /usr/bin/hello differs, so it prints ??5??????."
  - caption: "apt reinstall hello: apt asks repo1 for the same version's .deb, 2.10-5."
    send: [{from: srv1, to: repo1, label: "GET hello_2.10-5 .deb", color: "#e8590c"}, {from: repo1, to: srv1, label: "200 · 52.7 kB", color: "#c2255c", at: 1.4}]
  - caption: "dpkg unpacks 2.10-5 over 2.10-5, writing the package's own /usr/bin/hello. The checksums match again, so --verify prints nothing and hello greets again. Nothing else on srv1 changed."
    tables: {"srv1: /usr/bin/hello": {set: [[on disk, c02e0ce2…]]}}
    ports: {srv1:eth1: {text: "hello verified", tone: ok}}
```

```show
title: "dpkg --verify, then apt reinstall, on srv1"
text: "Step through the same repair as the commands print it."
simplifies: "Output trimmed to the lines that matter; the full dpkg --verify scan and apt's plan are left out."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "pkg-debian-dpkg, dpkg 1.22.22 and apt 3.0.4 on Debian 13 (this workbook's output)"}
simulate:
  - caption: "dpkg --verify hello prints only the files that differ. The 5 in third place: the contents changed."
    run: {cmd: dpkg --verify hello, out: "??5??????   /usr/bin/hello", hl: {"??5": bad}}
  - caption: "The checksum dpkg stored at unpack time, and the file's checksum now: they differ."
    run:
      cmd: "grep usr/bin/hello /var/lib/dpkg/info/hello.md5sums; md5sum /usr/bin/hello"
      out: |
        c02e0ce2fc1454b4e2cf3b0a09855d4c  usr/bin/hello
        a2fce9f414cbca43f6b1eea140405d65  /usr/bin/hello
      hl: {c02e0ce2fc1454b4e2cf3b0a09855d4c: ok, a2fce9f414cbca43f6b1eea140405d65: bad}
  - caption: "apt reinstall fetches the same version from repo1, and dpkg unpacks it over itself."
    run:
      cmd: apt reinstall -y hello
      out: |
        Get:1 http://repo1.lab.example/debian company/main arm64 hello arm64 2.10-5 [52.7 kB]
        Fetched 52.7 kB in 0s (0 B/s)
        Unpacking hello (2.10-5) over (2.10-5) ...
        Setting up hello (2.10-5) ...
      hl: {"(2.10-5) over (2.10-5)": info}
  - caption: "--verify now prints nothing, and hello greets again."
    run: {cmd: "dpkg --verify hello; hello", out: "Hello, world!", hl: {"Hello, world!": ok}}
```

**Predict.** `dpkg --verify` with no package name checks every package on `srv1`. Will `hello` be the only
line?

**Task 2.** Make every file of `hello` match its package again. You'll know when `dpkg --verify hello` prints
nothing and `hello` prints `Hello, world!`.

First find the changed file, and compare the two checksums yourself:

```bash on:srv1
dpkg --verify hello
hello
grep usr/bin/hello /var/lib/dpkg/info/hello.md5sums
md5sum /usr/bin/hello
dpkg --verify
```

```text
??5??????   /usr/bin/hello
this is not hello
c02e0ce2fc1454b4e2cf3b0a09855d4c  usr/bin/hello
a2fce9f414cbca43f6b1eea140405d65  /usr/bin/hello
??5?????? c /etc/default/chrony
??5?????? c /etc/rsyslog.conf
??5??????   /usr/bin/hello
```

| Command | What it does |
|---|---|
| `dpkg --verify hello` | checks every file of `hello` against its stored checksum; prints only the files that differ |
| `hello` | runs the program |
| `grep usr/bin/hello /var/lib/dpkg/info/hello.md5sums` | prints the stored checksum of `/usr/bin/hello` |
| `md5sum /usr/bin/hello` | computes the checksum of the file on disk now |
| `dpkg --verify` | the same check for every package on `srv1` |

The first line is `??5??????`, a blank attribute, and the path: the contents check failed for a file that
is not a conffile. The two checksums, `c02e0ce2…` stored and `a2fce9f4…` on disk, show the difference by
hand. The full scan found three lines; two of them carry a `c`.

Now reinstall the same version and check again. `apt reinstall` downloads the version already installed and
unpacks it over itself:

```bash on:srv1
apt reinstall -y hello
dpkg --verify hello
hello
```

```text
…
Summary:
  Upgrading: 0, Installing: 0, Reinstalling: 1, Removing: 0, Not Upgrading: 0
  Download size: 52.7 kB
…
Get:1 http://repo1.lab.example/debian company/main arm64 hello arm64 2.10-5 [52.7 kB]
Fetched 52.7 kB in 0s (0 B/s)
Preparing to unpack .../hello_2.10-5_arm64.deb ...
Unpacking hello (2.10-5) over (2.10-5) ...
Setting up hello (2.10-5) ...
…
Hello, world!
```

### What happened

The stored and the real checksum of `/usr/bin/hello` differ. That is exactly what the `5` in the third
position reports.

The full scan found two more lines, both with `c`. `/etc/default/chrony` and `/etc/rsyslog.conf` are
conffiles that this server's setup edited, which is normal. A changed conffile is a question ("who changed
it, and why?"). A changed program under `/usr` is a problem.

An edited conffile also shapes the next upgrade. dpkg keeps the checksum of the file as the package
shipped it, and compares it with your copy and with the new package's copy. If you never touched the file,
the new one replaces it. If only you changed it, yours stays. If both sides changed it, dpkg stops and
asks ([Debian Policy, conffile appendix](https://www.debian.org/doc/debian-policy/ap-pkg-conffiles.html)).

So the two lines you see here are also a forecast: these are the files that can raise a question on
upgrade day.

`apt reinstall` is "an alias for install --reinstall" (apt-get(8)). apt fetched the identical version, and
dpkg unpacked it over itself ("2.10-5 over 2.10-5"), so the original file came back. Now `--verify` printed
nothing and `hello` greeted. Had the mirror lost that version, apt couldn't have reinstalled it.

```quiz
question: "dpkg --verify prints ??5?????? c /etc/ssh/sshd_config. What should you conclude?"
choices:
  - text: "The OpenSSH server's configuration file was edited since it was installed: find out by whom before deciding anything"
    correct: true
    why: "The c marks a conffile, which administrators are expected to edit; the 5 says its contents differ from the package's."
  - text: "The OpenSSH server is compromised; reinstall it at once"
    why: "Edits to conffiles are normal. And reinstalling keeps an edited conffile (tried on this lab with rsyslog), so it wouldn't change this line."
  - text: "The file's permissions were changed"
    why: "That would be the M in the second position, which dpkg can't check yet. The 5 is the content check."
```

## Part 3 — A package file with a dependency

### The idea

The supplier's file says `Depends: tree`, and `tree` isn't on `srv1`. `dpkg -i` will do what it is built
for: unpack the file, then refuse to configure it, leaving it half installed.

Before installing anything, though, you can look inside. Debian's package format allows it by design. Its
project history calls it the format's key value that anyone can unpack and examine a package with standard
Unix tools, "without the need to run an untrusted executable"
([A Brief History of Debian, §4.2](https://www.debian.org/doc/manuals/project-history/detailed.en.html)).
A supplier's file of unknown quality is precisely the case where you want to read first and run later.

apt can then finish the job, because it can find `tree` in the mirror. The rule to remember: dpkg installs
what you give it; apt installs what is missing.

```show
title: "dpkg -i stops at the dependency; apt fetches it"
text: "Step through installing /root/acme-agent_1.4_all.deb."
simplifies: "The control-file and pre-install steps of dpkg -i are folded into one step; the .deb file is already on srv1, so only tree's download is drawn."
tables:
  "srv1: dpkg -l":
    columns: [package, state]
    rows:
      - [acme-agent, "not installed"]
      - [tree, "not installed"]
simulate:
  - caption: "dpkg -i unpacks acme-agent's files, then checks Depends: tree before configuring. tree isn't installed, so it stops."
    tables: {"srv1: dpkg -l": {set: [[acme-agent, "iU (unpacked)"]]}}
    ports: {srv1:eth1: {text: "acme-agent iU", tone: warn}}
  - caption: "acme-agent's program is on disk but fails: its tree command is missing."
  - caption: "apt install -f sees the broken dependency, plans to install tree, and fetches it from repo1."
    send: [{from: srv1, to: repo1, label: "GET tree_2.2.1-1 .deb", color: "#e8590c"}, {from: repo1, to: srv1, label: "200 · 57.9 kB", color: "#c2255c", at: 1.4}]
  - caption: "dpkg sets up tree, then the waiting acme-agent. Both are ii; tree is marked automatic. acme-agent now runs to the end."
    tables: {"srv1: dpkg -l": {set: [[acme-agent, ii], [tree, "ii (auto)"]]}}
    ports: {srv1:eth1: {text: "acme-agent ii", tone: ok}}
```

**Predict.** After the failed `dpkg -i`, will the `acme-agent` command exist on `srv1`?

**Task 3.** Install `/root/acme-agent_1.4_all.deb` so that `dpkg -l` shows `acme-agent` and `tree` as `ii`,
and `acme-agent` runs.

Look at the file first, check whether its dependency is there, and try dpkg on its own:

```bash on:srv1
dpkg-deb -I /root/acme-agent_1.4_all.deb
dpkg -l tree
dpkg -i /root/acme-agent_1.4_all.deb
dpkg -l acme-agent | tail -1
acme-agent
```

```text
…
 Package: acme-agent
 Version: 1.4
 Architecture: all
 Maintainer: Acme Support <support@acme.example>
 Depends: tree
 Section: admin
 Priority: optional
 Description: Acme inventory agent
dpkg-query: no packages found matching tree
Selecting previously unselected package acme-agent.
…
Preparing to unpack /root/acme-agent_1.4_all.deb ...
Unpacking acme-agent (1.4) ...
dpkg: dependency problems prevent configuration of acme-agent:
 acme-agent depends on tree; however:
  Package tree is not installed.

dpkg: error processing package acme-agent (--install):
 dependency problems - leaving unconfigured
Errors were encountered while processing:
 acme-agent
iU  acme-agent     1.4          all          Acme inventory agent
acme-agent 1.4: inventory of /etc
/usr/bin/acme-agent: 2: tree: not found
```

| Command | What it does |
|---|---|
| `dpkg-deb -I /root/acme-agent_1.4_all.deb` | shows the package file's information, including its control file, without installing it |
| `dpkg -l tree` | asks whether `tree` is installed |
| `dpkg -i /root/acme-agent_1.4_all.deb` | installs that one file (`-i`, `--install`) |
| `dpkg -l acme-agent \| tail -1` | `acme-agent`'s line in dpkg's list |
| `acme-agent` | runs the agent |

How to read it, top to bottom:

- **The control file**: `Depends: tree` is the line that matters.
- **`no packages found matching tree`**: `tree` is not installed.
- **`Unpacking acme-agent (1.4)`**: dpkg got through steps 1–3.
- **`dependency problems - leaving unconfigured`**: dpkg stopped before step 4.
- **`iU`**: wanted installed, only unpacked.
- **The agent's two lines**: its first line ran; its second, which calls `tree`, failed. The `2:` is the
  line number in the agent's script.

Now let apt fix it. `-f` (`--fix-broken`) lets apt work out the repair itself:

```bash on:srv1
apt install -y -f
dpkg -l acme-agent tree | tail -2
acme-agent
apt-mark showauto tree
```

```text
…
Correcting dependencies... Done
Installing dependencies:
  tree

Summary:
  Upgrading: 0, Installing: 1, Removing: 0, Not Upgrading: 0
  1 not fully installed or removed.
…
Get:1 http://repo1.lab.example/debian company/main arm64 tree arm64 2.2.1-1 [57.9 kB]
…
Setting up tree (2.2.1-1) ...
Setting up acme-agent (1.4) ...
…
ii  acme-agent     1.4          all          Acme inventory agent
ii  tree           2.2.1-1      arm64        displays an indented directory tree, in color
acme-agent 1.4: inventory of /etc
73 directories, 70 files
tree
```

| Command | What it does |
|---|---|
| `apt install -y -f` | finds the broken dependency and installs what is missing; `-y` answers yes |
| `dpkg -l acme-agent tree \| tail -2` | both packages' lines |
| `acme-agent` | runs the agent again |
| `apt-mark showauto tree` | prints `tree` if apt marked it automatic |

### What happened

dpkg got through unpacking, so the program existed and even ran, as far as its first line. It stopped at
configuring, as the error says: "leaving unconfigured", which `dpkg -l` shows as `iU`.

dpkg also recorded `acme-agent` in its database, with its dependency. That is how apt knew what was
missing: "1 not fully installed or removed" is apt reading that half-finished state. `-f` let apt choose
the fix itself (apt-get(8), `--fix-broken`): here, install `tree`, then configure `acme-agent`. Now both
are `ii`, and the agent ran to the end, printing `tree`'s summary line.

apt marked `tree` automatic, so if you ever remove `acme-agent`, `autoremove` takes `tree` too. Remember
too that this file came by mail: no signature vouched for it, as `pkg-debian-repositories` explains.

```quiz
question: "After dpkg -i stops with dependency problems, someone runs apt install nginx for an unrelated job. What will apt do?"
choices:
  - text: "Stop with an unmet-dependencies error that names acme-agent, until the broken package is fixed with -f or removed"
    correct: true
    why: "apt doesn't allow broken dependencies to stay on a system (apt-get(8)); with acme-agent half installed, it refuses new plans until the dependency is solved."
  - text: "Install nginx normally; acme-agent's problem is separate"
    why: "apt plans the whole system at once; a package with an unmet dependency blocks every plan until it is resolved."
  - text: "Remove acme-agent without asking"
    why: "apt doesn't remove a package unless the plan you approve says so."
```

## Summary

- dpkg keeps a record of every installed package in plain files: its state, its file list, its checksums and its configuration files.
- The first letter of a package line is what you asked for, and the second is how far dpkg got. The pair ii is the healthy line.
- The database answers in both directions, from a package to its files and from a file to its package. You used it to find the owner of the nft command.
- A file that no package installed has no owner, and that is an answer too.
- Verifying compares each file with its stored checksum. You found one changed program among two edited configuration files, and repaired it with a reinstall.
- The checksum test finds accidents, not careful attackers, because root can rewrite the checksums as well.
- dpkg unpacks a package first and configures it only when its dependencies are configured. You saw the supplier's package stop between the two steps.
- dpkg installs what you give it; apt finds and installs what is missing.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Package database | dpkg's record of what it installed, kept in plain files | The package database |
| Desired action | The first letter of a package line: what the administrator chose | The two letters of dpkg -l |
| State | The second letter of a package line: how far dpkg got | The two letters of dpkg -l |
| Unpack | Put the package's files in place | What dpkg checks, and what it doesn't fetch |
| Configure | Finish the setup, once every dependency is configured | What dpkg checks, and what it doesn't fetch |
| Checksum | A short fingerprint computed from a file's contents | Checksums: integrity, not security |
| Verify | Compare installed files with their stored checksums | Part 2 |
| Reinstall | Download the installed version again and unpack it over itself | Part 2 |
| Fix broken | apt's option that completes what dpkg left half done | Part 3 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check pkg-debian-dpkg
```

## Security lens

- `dpkg --verify` finds accidents and careless changes, not a careful attacker: root can rewrite
  `/var/lib/dpkg/info/*.md5sums` as easily as the program. For tamper evidence, keep the checksums off the
  host (a file-integrity tool with its database elsewhere) and compare them against a fresh copy of the
  package from the mirror.
- Run `dpkg --verify` after an incident anyway, and read every line without `c`: a changed program under
  `/usr/bin` or `/usr/sbin` is worth investigating at once.
- A `.deb` that arrives by mail or download has no signature, and `dpkg -i` runs its maintainer scripts as
  root before anything else checks it. `dpkg-deb -I` shows its control file and scripts, and `dpkg-deb -c`
  its files: read both before installing, or have the supplier publish a signed repository.
- A package left at `iU` is half installed: its files are in place, but whatever its configure step does
  (create a user, set permissions) never ran. `dpkg --audit` lists packages left in that state.

## Further consideration

1. The answer in Task 1 came from the database, not the disk. What could make `dpkg -S` name the wrong
   package, or no package, for a file that a package really did install?
2. The supplier sends version 1.5 next month. What would you need from them so that `srv1` gets it with
   `apt upgrade` instead of `dpkg -i`?

## Reference

- [dpkg(1)](https://manpages.debian.org/trixie/dpkg/dpkg.1.en.html): `--install` steps, `--verify` and "only an integrity check", `--verify-format` and its nine characters, `--audit`, the files under `/var/lib/dpkg` (Concepts, Parts 2–3)
- [dpkg-query(1)](https://manpages.debian.org/trixie/dpkg/dpkg-query.1.en.html): `-l` and its letters, `-L`, `-S` (Concepts, Part 1)
- [dpkg-deb(1)](https://manpages.debian.org/trixie/dpkg/dpkg-deb.1.en.html): `-I` (info) and `-c` (contents) of a package file (Part 3)
- [apt-get(8)](https://manpages.debian.org/trixie/apt/apt-get.8.en.html): `reinstall`, `-f`/`--fix-broken`, apt not allowing broken dependencies (Parts 2–3)
- [apt-mark(8)](https://manpages.debian.org/trixie/apt/apt-mark.8.en.html): `showauto` (Part 3)
- Debian Documentation Project, ["A Brief History of Debian", chapter 4](https://www.debian.org/doc/manuals/project-history/detailed.en.html), debian.org: why the ar format was chosen (Part 3)
- [Debian Policy, chapter 7: Declaring relationships between packages](https://www.debian.org/doc/debian-policy/ch-relationships.html): packages unpacked first and configured later, and why (Concepts)
- [Debian Policy, appendix: Configuration file handling](https://www.debian.org/doc/debian-policy/ap-pkg-conffiles.html): how dpkg decides what to do with a changed conffile (Part 2)
- [apt-secure(8)](https://manpages.debian.org/trixie/apt/apt-secure.8.en.html): maintainer signatures stripped on entry to the archive, checksums in the signed index (Concepts)
