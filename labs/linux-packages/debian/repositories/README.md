# Repositories: sources, keys and a repository of your own

## Introduction

**What this lab is about.** A repository is a server that holds package files and a signed index of them. `pkg-primer` explains the chain of checksums that one signature protects, and in `pkg-debian-apt` apt installed from the company mirror `srv1` already used. This lab is about the list itself: which repositories apt reads, and which key must have signed each one.

**The problem it solves.** A server rarely lives on one repository. A vendor publishes its own, signed with its own key, and a team builds packages of its own. Each repository apt reads needs two answers: where it is, and whose key it must carry. If the key answer is loose, one vendor's key can vouch for another repository's packages (sources.list(5), Signed-By).

**Where the file format came from.** apt's list of repositories can be written in two styles: the old one-line `sources.list` style, and the deb822 style, a form with labeled fields.

**Why change a format that worked?** The old style puts a whole repository on one line, and it reads well
while the line is short. Trouble starts with options such as a signing key, which sit in square brackets
in the middle. They push the address along, so a program reading the line can't know in advance where the
address is. One line also holds only one address and one suite, so a second mirror means repeating
everything ([RepoLib documentation](https://repolib.readthedocs.io/en/latest/deb822-format.html)).

Named
fields fix both. apt has read the new style since version 1.1, and its manual calls it "easier to create,
extend and modify for humans and machines alike"
([sources.list(5)](https://manpages.debian.org/trixie/apt/sources.list.5.en.html)). The cost is length:
several lines instead of one.

**Where this lab fits.** This is the third and last lab of the *Debian packages: apt and dpkg* series, after `pkg-debian-apt` and `pkg-debian-dpkg`. Its Red Hat counterpart is `pkg-rpm-repositories`.

## Before you start

- `pkg-debian-apt`: `apt update`, and what `InRelease` and `Packages` are.
- `pkg-primer`: why repositories are signed.

## Scenario

`srv1` installs from the company mirror, and the dpkg database is in order. Now the software vendor Acme
wants its monitoring agent, `acme-monitor`, on the server. Acme publishes it in a repository of its own,
signed with its own key. You add that repository so that apt trusts Acme's key for Acme's repository, and
for nothing else.

Then you take the package your team built, `/root/build/acme-backup_0.9_all.deb`, and turn it into a small
local repository on `srv1`. From then on apt installs and upgrades it like any other package.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (Debian 13 "trixie", apt 3.0.4) | the server you administer | `eth1` `192.168.28.10/24` |
| `repo1` | Linux (Debian 13, nginx) | serves two repositories over the Hypertext Transfer Protocol (HTTP) on Transmission Control Protocol (TCP) port 80: the company's, `/debian`, and Acme's, `/acme`, each signed with its own key | `eth1` `192.168.28.1/24` |

> **What's real here.** Each node is a container on the lab's virtual machine, sharing its kernel. That
> doesn't matter here: `apt`, its signature checker and `apt-ftparchive` are the real Debian 13 programs,
> and every signature check you see really happens. Three things are stand-ins:
>
> - **Acme's repository is on `repo1`.** A real vendor would publish its repository and its key on its
>   own servers on the Internet. PYITE runs without Internet access, so `repo1` serves Acme's repository
>   (`/acme`) next to the company's (`/debian`), and you download Acme's key from `repo1` too.
> - **The keys are made fresh.** `repo1` creates both signing keys, the company's and "Acme's", each time
>   the lab starts. Your fingerprints will differ from the ones printed here.
> - **The packages are tiny.** `acme-monitor` and `acme-backup` are one-line scripts built when the lab
>   starts, so that you have something to install.
>
> The local repository you build in Part 2 is real: it works the same way on any Debian server.

## Concepts for this lab

### A .sources file: one stanza per repository

apt reads its repositories from `/etc/apt/sources.list.d/`. On `srv1` they are written in the **deb822
style**, which Debian 13's release notes recommend (`pkg-primer`). It looks like a form with labeled
fields:

- Each file ends in `.sources`.
- Each repository is one **stanza**: a block of `Field: value` lines.
- Stanzas are separated by empty lines.
- A `#` at the start of a line makes it a comment (sources.list(5)).

The older one-line `sources.list` format still works, but `srv1` has none. The Introduction tells why the format changed.

Each field answers one question. (A **suite** is one named release inside a repository, and a **component** is
a section of that suite.)

| Field | Question it answers | `srv1`'s company mirror |
|---|---|---|
| `Types` | binary packages (`deb`) or source code (`deb-src`)? | `deb` |
| `URIs` | where is the repository? A Uniform Resource Identifier (URI): `http:`, `file:` and others | `http://repo1.lab.example/debian` |
| `Suites` | which suite under `dists/`? | `company`, so apt reads `dists/company/InRelease` |
| `Components` | which sections of the suite? | `main` |
| `Signed-By` | which key must have signed the suite's `InRelease`? | `/etc/apt/keyrings/company-archive.asc` |
| `Enabled` | `no` turns the stanza off without deleting it | (absent: on) |
| `Trusted` | `yes` trusts the source even if its signature check fails | (absent: checked) |

A suite can also be "an exact path", which must end with `/`. Then the stanza has no `Components`
(sources.list(5)). That is a **flat repository**: an index file sitting next to the package files, without
the `dists/` and `pool/` tree. Part 2 builds one.

### The chain of trust, and where Signed-By fits

`pkg-primer` explains the chain of checksums:

1. The signed `InRelease` lists the checksum of each `Packages` index.
2. Each index lists the checksum of each `.deb`.

So one signature protects everything below it, but only if apt checks it with the right key. A signature
works like a wax seal: anyone can look at it, but only the holder of the private key can make it, and you
check it against the matching **public key**. A file holding one or more public keys is a **keyring**.

**What the seal protects against, and what it doesn't.** apt's manual names two attacks this chain was
designed to stop: someone in the middle of your network connection swapping files, and a break-in on a
mirror.

It is just as plain about the limits. The chain does not help if the master server or the signing
key itself is compromised, and trusting an archive "does not mean that you trust its packages not to
contain malicious code". It means you trust the people who run the archive
([apt-secure(8)](https://manpages.debian.org/trixie/apt/apt-secure.8.en.html)). Keep that in mind in Part
1: by adding Acme's key you accept Acme's judgment, not only its files.

`Signed-By` names the keyring files (and optionally key fingerprints) that may sign this repository. A
**fingerprint** is a long hexadecimal string that identifies one key.

Without `Signed-By`, the default is every key in `/etc/apt/trusted.gpg` and `/etc/apt/trusted.gpg.d/`:
"all keys in the trusted keyrings are considered valid signers for this repository" (sources.list(5)). The
recommended home for keys you add yourself is `/etc/apt/keyrings`.

Why does it matter which list a key is on? The manual describes the option as requiring a pass with certain keys "rather than all trusted keys apt has configured" ([sources.list(5), Signed-By](https://manpages.debian.org/trixie/apt/sources.list.5.en.html)). This is the lesson's own illustration of what that means.

Picture the default with ten vendors. Every one of their keys
could sign for every repository on the server that names no key, so one stolen key would put all of those
repositories at risk. Naming the key per repository means a stolen vendor key can only forge that vendor's
repository. The cost is a little bookkeeping. When a vendor changes its key, you have to replace the file
yourself, and until you do, that repository stops working.

apt 3.0 checks the signature with **sqv**, the "OpenPGP signature verification program from Sequoia" (its
package description). OpenPGP is the standard public-key signing format. When the check fails, the error
message comes from sqv.

<details class="deeper"><summary>Going deeper: two quieter protections</summary>

**Stale data.** A thief with a mirror doesn't need to forge anything to hurt you. Serving an old index,
correctly signed, hides every later security fix. So a repository can declare a time until which its data
is valid. Once that time has passed without new data, apt calls the data expired and raises an error,
which also exposes honest mirrors that have stopped updating. Archives that are frozen on purpose need the
check switched off
([sources.list(5), Check-Valid-Until](https://manpages.debian.org/trixie/apt/sources.list.5.en.html)).

**Going backwards.** If a repository was signed yesterday and isn't today, something is wrong (the lesson's reading: an attacker stripping signatures would look just like that). apt therefore raises an error when a repository
loses its authentication, even on systems set up to allow unsigned repositories
([apt-secure(8)](https://manpages.debian.org/trixie/apt/apt-secure.8.en.html)).

</details>

### apt-ftparchive

`apt-ftparchive` (package `apt-utils`) writes repository indexes. You'll use two of its commands
(apt-ftparchive(1)):

- `apt-ftparchive packages DIR` "generates a package file from a directory tree". It writes one entry per
  `.deb` found, with its Secure Hash Algorithm (SHA256) checksum.
- `apt-ftparchive release DIR` writes a `Release` file with the checksums of the index files it finds.

`repo1` was built with the same two commands. It added one more step: a signature made with `gpg`, the
GNU Privacy Guard (GPG), which turns `Release` into `InRelease`.

## Part 1 — Adding a vendor's signed repository

### The idea

Adding a repository is two decisions: where it is, and whose signature you accept for it. The second is the
one that matters.

- A vendor's key placed in `trusted.gpg.d` would be accepted for *every* repository `srv1` uses that has
  no `Signed-By`.
- A key named in one stanza's `Signed-By` is accepted for that stanza only.

So the vendor's key goes in `/etc/apt/keyrings/`, and only `acme.sources` points at it. Think of a
building pass: one that opens every door, against one that opens only Acme's office.

First read what is there, then see what happens when the key is wrong.

```bash on:srv1
ls /etc/apt/sources.list.d/ /etc/apt/keyrings/
cat /etc/apt/sources.list.d/company.sources
gpg --show-keys /etc/apt/keyrings/company-archive.asc 2>/dev/null
```

```text
/etc/apt/keyrings/:
company-archive.asc

/etc/apt/sources.list.d/:
company.sources
debian.sources
# the company mirror on repo1: Debian packages approved for our servers, and our own tools
Types: deb
URIs: http://repo1.lab.example/debian
Suites: company
Components: main
Signed-By: /etc/apt/keyrings/company-archive.asc
pub   ed25519 2026-12-16 [SC]
      D413A7159AB2A131BD90D8BFA6CA29E251C191D8
uid                      Lab company archive <archive@lab.example>
```

| Command | What it does |
|---|---|
| `ls /etc/apt/sources.list.d/ /etc/apt/keyrings/` | lists the sources files and the keyrings you added |
| `cat /etc/apt/sources.list.d/company.sources` | prints the company mirror's stanza |
| `gpg --show-keys <file> 2>/dev/null` | prints the keys in a file without adding them anywhere; `2>/dev/null` hides gpg's own messages |

The `gpg` output has three lines:

- **`pub ed25519 2026-12-16 [SC]`**: a public key, its algorithm (`ed25519`), the day it was made, and what
  it may be used for (`S` is signing).
- **The long hexadecimal line**: the key's fingerprint.
- **`uid`**: the name and email the key belongs to, here "Lab company archive".

`debian.sources` holds Debian's own servers, with `Enabled: no` in each stanza. The keys are generated when
`repo1` starts, so your fingerprints differ from the ones here.

Now point a stanza for Acme's repository at the company's key, as a hurried administrator might. `printf`
writes the five lines of the stanza into `acme.sources` (each `\n` is a line break). `apt update` then
tries the new source, `apt install` tries to use it, and `rm` deletes the wrong file again:

```bash on:srv1
printf 'Types: deb\nURIs: http://repo1.lab.example/acme\nSuites: stable\nComponents: main\nSigned-By: /etc/apt/keyrings/company-archive.asc\n' > /etc/apt/sources.list.d/acme.sources
apt update
apt install acme-monitor
rm /etc/apt/sources.list.d/acme.sources
```

```text
…
Get:1 http://repo1.lab.example/acme stable InRelease [1375 B]
Hit:2 http://repo1.lab.example/debian company InRelease
Err:1 http://repo1.lab.example/acme stable InRelease
  Sub-process /usr/bin/sqv returned an error code (1), error message is: Missing key 358C63F014FE04DDF1057BCA463ED8042A2100C0, which is needed to verify signature.
Reading package lists...
Warning: OpenPGP signature verification failed: http://repo1.lab.example/acme stable InRelease: Sub-process /usr/bin/sqv returned an error code (1), error message is: Missing key 358C63F014FE04DDF1057BCA463ED8042A2100C0, which is needed to verify signature.
Error: The repository 'http://repo1.lab.example/acme stable InRelease' is not signed.
…
Error: Unable to locate package acme-monitor
```

Read the error lines in order:

- **`Get:1 … acme stable InRelease [1375 B]`**: the download worked.
- **`Err:1 …`**: sqv says `Missing key 358C63F0…`. That is the fingerprint of the key that signed the
  file, and it isn't in the keyring `Signed-By` names.
- **`is not signed`**: apt treats a signature it can't check like no signature at all, and drops the
  repository.
- **`Unable to locate package acme-monitor`**: so apt never learned that `acme-monitor` exists.

With no `Signed-By` line at all, apt checks against Debian's keys in `/etc/apt/trusted.gpg.d/` and fails
with the same "Missing key" message.

```show
title: "Whose key may sign Acme's repository"
text: "Step through apt update with the wrong key, then with Acme's key. A dash means apt hasn't tried yet."
simplifies: "Only the requests for Acme's repository are drawn; the company repository's check on each apt update (answered 'Hit') is left out. Fingerprints are shortened."
tables:
  "srv1: acme.sources":
    columns: [field, value]
    rows:
      - [Signed-By, company-archive.asc]
      - [result, "—"]
simulate:
  - caption: "apt update fetches Acme's InRelease from repo1. It is signed with Acme's key, 358C…"
    send: [{from: srv1, to: repo1, label: "GET acme InRelease", color: "#1c7ed6"}, {from: repo1, to: srv1, label: "200 · 1375 B", color: "#c2255c", at: 1.4}]
  - caption: "sqv looks for 358C… in the company keyring that Signed-By names. It isn't there: 'not signed'. apt keeps no index from Acme, and never asks for Packages."
    tables: {"srv1: acme.sources": {set: [[result, "Missing key"]]}}
    ports: {srv1:eth1: {text: "acme: not signed", tone: bad}}
  - caption: "You download Acme's public key into /etc/apt/keyrings/acme-archive.asc and point Signed-By at it."
    send: [{from: srv1, to: repo1, label: "GET acme-archive.asc", color: "#1c7ed6"}, {from: repo1, to: srv1, label: "public key", color: "#c2255c", at: 1.4}]
    tables: {"srv1: acme.sources": {set: [[Signed-By, acme-archive.asc]]}}
  - caption: "apt update again: the signature checks out, so apt fetches Packages and checks it against InRelease. The company mirror answers 304 Not Modified: 'Hit'."
    ports: {srv1:eth1: {text: "acme: verified", tone: ok}}
    send: [{from: srv1, to: repo1, label: "GET acme Packages.gz", color: "#1c7ed6"}, {from: repo1, to: srv1, label: "200 · 394 B", color: "#c2255c", at: 1.4}]
    tables: {"srv1: acme.sources": {set: [[result, "verified"]]}}
  - caption: "apt install acme-monitor fetches the .deb from Acme's pool/ and checks it against Acme's Packages. In the end acme-monitor 2.1 is installed, and Acme's key vouches for Acme's repository only."
    send: [{from: srv1, to: repo1, label: "GET acme-monitor .deb", color: "#e8590c"}, {from: repo1, to: srv1, label: "200 · 788 B", color: "#c2255c", at: 1.4}]
```

**Predict.** The company key is a perfectly good key that `srv1` already trusts. Why isn't it enough for
Acme's repository?

**Task 1.** Add Acme's repository in `/etc/apt/sources.list.d/acme.sources`, tied by `Signed-By` to Acme's own
key in `/etc/apt/keyrings/`, and install `acme-monitor` from it. You'll know it worked when `apt policy
acme-monitor` names `http://repo1.lab.example/acme stable` and `acme-monitor` runs.

First fetch Acme's key, look at it, write the stanza, and refresh the lists:

```bash on:srv1
curl -fsS -o /etc/apt/keyrings/acme-archive.asc http://repo1.lab.example/acme/acme-archive.asc
gpg --show-keys /etc/apt/keyrings/acme-archive.asc 2>/dev/null
cat > /etc/apt/sources.list.d/acme.sources <<'SRC'
# Acme's own repository, for acme-monitor
Types: deb
URIs: http://repo1.lab.example/acme
Suites: stable
Components: main
Signed-By: /etc/apt/keyrings/acme-archive.asc
SRC
apt update
```

```text
pub   ed25519 2026-12-16 [SC]
      358C63F014FE04DDF1057BCA463ED8042A2100C0
uid                      Acme Software archive <archive@acme.example>
…
Get:1 http://repo1.lab.example/acme stable InRelease [1375 B]
Hit:2 http://repo1.lab.example/debian company InRelease
Get:3 http://repo1.lab.example/acme stable/main arm64 Packages [394 B]
Fetched 394 B in 0s (19.7 kB/s)
…
All packages are up to date.
```

| Command | What it does |
|---|---|
| `curl -fsS -o <file> <URL>` | downloads Acme's public key into `<file>`; `-f` fails on an HTTP error instead of saving the error page, `-sS` stays quiet except for errors |
| `gpg --show-keys …` | prints whose key you just downloaded |
| `cat > <file> <<'SRC'` … `SRC` | writes every line up to the closing `SRC` into the file |
| `apt update` | refreshes the lists, now with Acme's stanza |

The key's `uid` reads "Acme Software archive", and its fingerprint begins `358C63F0`: the key sqv asked
for. This time `apt update` gets Acme's `InRelease` (`Get:1`), finds the company's unchanged (`Hit:2`), and
goes on to fetch Acme's `Packages` (`Get:3`, 394 bytes).

Now check where apt would install from, install, and list every source:

```bash on:srv1
apt policy acme-monitor
apt install -y acme-monitor
acme-monitor
apt policy
```

```text
…
acme-monitor:
  Installed: (none)
  Candidate: 2.1
  Version table:
     2.1 500
        500 http://repo1.lab.example/acme stable/main arm64 Packages
…
Get:1 http://repo1.lab.example/acme stable/main arm64 acme-monitor all 2.1 [788 B]
…
Setting up acme-monitor (2.1) ...
acme-monitor 2.1: all checks green
…
Package files:
 100 /var/lib/dpkg/status
     release a=now
 500 http://repo1.lab.example/debian company/main arm64 Packages
     release o=Lab company,a=company,n=company,l=Lab company,c=main,b=arm64
     origin repo1.lab.example
 500 http://repo1.lab.example/acme stable/main arm64 Packages
     release o=Acme,a=stable,n=stable,l=Acme,c=main,b=arm64
     origin repo1.lab.example
Pinned packages:
```

| Command | What it does |
|---|---|
| `apt policy acme-monitor` | the candidate version and the repository offering it |
| `apt install -y acme-monitor` | installs it; `-y` answers yes |
| `acme-monitor` | runs the agent |
| `apt policy` | with no package name: every source apt uses, with its priority |

How to read `apt policy` (apt_preferences(5)):

- **`100 /var/lib/dpkg/status`**: the installed packages, at priority 100.
- **Each `500` line**: a repository whose versions apt may install.
- **The `release` line**: fields from that repository's `Release` file. `o=` is the Origin, `a=` the
  Suite, `n=` the codename, `l=` the Label and `c=` the component. `b=arm64` is the lab host's
  architecture, the same `arm64` as in the index's path.
- **`origin repo1.lab.example`**: the host it came from.

### What happened

The wrong key failed in a precise way. sqv named the fingerprint it needed, `358C…`, and the downloaded Acme
key has exactly that fingerprint.

apt then refused the whole repository ("is not signed"). It never fetched Acme's `Packages`, so
`acme-monitor` stayed unknown. That is the safe failure: without a verified `InRelease`, nothing below it
can be checked.

apt's authors have chosen the strict side. By default apt refuses to download from an unsigned repository,
and its manual announces that the options to force such repositories through "will eventually be removed"
([apt-secure(8)](https://manpages.debian.org/trixie/apt/apt-secure.8.en.html)). The price is what you just
saw: one wrong key, and the whole repository is unavailable until you fix it.

With the right key, `apt update` made the extra request for Acme's index. `apt policy` now lists two
repositories, each with the `Origin` (`o=`) and `Suite` (`a=`) from its `Release` file.

Note where the key itself came from: `repo1`, over plain HTTP. That is only as trustworthy as the path to
it; the Security lens comes back to this.

```quiz
question: "A colleague puts Acme's key into /etc/apt/trusted.gpg.d/ instead of /etc/apt/keyrings/, and writes acme.sources with no Signed-By. apt update works. What else has changed?"
choices:
  - text: "Acme's key is now accepted for every repository on srv1 that has no Signed-By line"
    correct: true
    why: "Keys in trusted.gpg.d are valid signers for any stanza that doesn't name its own keyring. company.sources names one, so it still accepts only the company key."
  - text: "Nothing at all: a key in trusted.gpg.d is only used for the repository it was downloaded from"
    why: "apt doesn't know where a key came from. Without Signed-By, all keys in the trusted keyrings are valid signers for a repository (sources.list(5))."
  - text: "The company mirror stops working, because two keys are trusted"
    why: "Trusting more keys never makes a valid signature fail; it only lets more signers in."
```

## Part 2 — A local repository of your own

### The idea

`acme-backup` was built by your team and exists only as a file. You could `dpkg -i` it, as in
`pkg-debian-dpkg`. But then apt can't fetch its dependencies, install it on a new server, or upgrade it
when version 1.0 is built.

Give apt an index instead. You need a directory holding three things:

- the `.deb` file;
- a `Packages` file describing it;
- a `Release` file with the checksum of `Packages`.

The third file may look like ceremony for a folder on your own disk. It is there because apt treats every
repository the same way, near or far. The top file is where a signature would go, and the checksum in it
ties the index to that signature. Leave the signature out, as you do here, and the checksum still catches
a damaged index, but no longer a deliberate change.

apt reads a `file:` URI from the local disk, so there is no web server involved. There is no signature
either, so you will have to tell apt to trust this source without one.

```show
title: "A flat repository in /srv/local-repo"
text: "Step through building the index, then what apt says with and without Trusted: yes."
simplifies: "Only the files this repository needs are drawn; checksums and apt's other sources are left out. Everything is on srv1's own disk: no request crosses to repo1."
scene:
  type: tree
  from: "pkg-debian-repositories, apt 3.0.4 on Debian 13 (this workbook's output)"
  nodes:
    - {id: repo, label: /srv/local-repo/}
    - {id: deb, parent: repo, label: acme-backup_0.9_all.deb}
    - {id: pkgs, parent: repo, label: Packages, hidden: true}
    - {id: rel, parent: repo, label: Release, hidden: true}
    - {id: sld, label: /etc/apt/sources.list.d/}
    - {id: src, parent: sld, label: local.sources, hidden: true}
simulate:
  - caption: "The team's package is copied in: one .deb of 796 bytes, and nothing that describes it yet."
    mark: {deb: {text: 796 B, tone: info}}
  - caption: "apt-ftparchive packages . writes Packages: the .deb's control file plus Filename, Size and four checksums."
    add: [pkgs]
    mark: {pkgs: {text: 511 B, tone: ok}}
  - caption: "apt-ftparchive release . writes Release with the checksums of Packages. Nobody signs it."
    add: [rel]
    mark: {rel: {text: "444 B, unsigned", tone: warn}}
  - caption: "local.sources names file:/srv/local-repo. apt update finds no InRelease and no Release.gpg (the Ign: lines), and refuses."
    add: [src]
    mark: {src: {text: not trusted yet, tone: info}, rel: {text: is not signed, tone: bad}}
  - caption: "With Trusted: yes, apt reads Release, then Packages (Get:6, 511 B). acme-backup 0.9 is a candidate at priority 500, and installs."
    mark: {src: {text: "Trusted: yes", tone: warn}, rel: {text: read, tone: ok}, pkgs: {text: read by apt, tone: ok}, deb: {text: 0.9 installed, tone: ok}}
```

**Predict.** `Release` lists the checksum of `Packages`. Does that protect `srv1` against someone who can
write to `/srv/local-repo`?

**Task 2.** Make `/srv/local-repo` a repository holding `acme-backup`, describe it in
`/etc/apt/sources.list.d/local.sources`, and install `acme-backup` from it. You'll know it worked when `apt
policy acme-backup` names `file:/srv/local-repo`.

Build the index, and try the source without `Trusted` first:

```bash on:srv1
mkdir -p /srv/local-repo
cp /root/build/acme-backup_0.9_all.deb /srv/local-repo/
cd /srv/local-repo && apt-ftparchive packages . > Packages
apt-ftparchive release . > /root/Release && mv /root/Release Release
cat Packages Release
printf '# packages built on this host; only root can write /srv/local-repo\nTypes: deb\nURIs: file:/srv/local-repo\nSuites: ./\n' > /etc/apt/sources.list.d/local.sources
apt update
```

```text
Package: acme-backup
Architecture: all
Version: 0.9
Priority: optional
Section: admin
Maintainer: Lab Operations <ops@lab.example>
Filename: ./acme-backup_0.9_all.deb
Size: 796
MD5sum: ce6a4b741938792f40adbe55e1e3ad9c
SHA1: ce2009761dd3b40d093b82f5ec79d01ae95b6488
SHA256: 59fe9ebaa36e7e4e369c3ad11fec6cf03f7f133dcf8845b053e0267843802898
SHA512: 665488fb830220ed7dd1c078ff4be3baf64857592ac6673dfb643c73af88026468f21bd1b5a3953eeece0e1ac728609e9add2959d98566c5506bd5566d13f8ba
Description: nightly backup script

Date: Wed, 16 Dec 2026 05:26:47 +0000
MD5Sum:
 d65bea9d50e1658d6369fad7bc30381e              511 Packages
SHA1:
 777df40f5ba000a1128863e3fb21c12f5e5351f9              511 Packages
SHA256:
 81e9f23544440d9989090d06cf87cff79584748607c8e49a8f6adc6d4bc1212e              511 Packages
SHA512:
 9231c9850b4ad10a4fef43f9c6636bf40e52b99691479c9d0bd6603288d7915717dea75cc2a8d0c07a7b82923d2a54798965bd1809d8ca8a8e828a1152e310e3              511 Packages
…
Ign:1 file:/srv/local-repo ./ InRelease
Get:2 file:/srv/local-repo ./ Release [444 B]
…
Ign:5 file:/srv/local-repo ./ Release.gpg
Reading package lists...
Error: The repository 'file:/srv/local-repo ./ Release' is not signed.
```

| Command | What it does |
|---|---|
| `mkdir -p /srv/local-repo` | makes the directory (`-p`: no error if it exists) |
| `cp … /srv/local-repo/` | copies the package file in |
| `cd /srv/local-repo && apt-ftparchive packages . > Packages` | moves into the directory, and writes the index of the `.deb` files in `.` (here) into `Packages` |
| `apt-ftparchive release . > /root/Release && mv /root/Release Release` | writes `Release` for this directory, first outside it, then moves it in |
| `cat Packages Release` | prints both files |
| `printf '…' > /etc/apt/sources.list.d/local.sources` | writes the stanza: a comment, `Types`, `URIs` and `Suites`, but no `Trusted` |
| `apt update` | refreshes the lists, now with the local source |

How to read it:

- **`Packages`** is the control file of the `.deb`, plus the lines apt-ftparchive added: `Filename`
  (where the file is, relative to the repository), `Size` (796 bytes) and four checksums of the file.
- **`Release`** holds the date and the checksums of `Packages`, which is 511 bytes long.
- **`Ign:`** lines are files apt looked for and didn't find, here `InRelease` and `Release.gpg`, the two
  signed forms. **`Get:2`** read the unsigned `Release`, 444 bytes.
- **`is not signed`**: with no signed file, apt refused the source.

Why is `Release` written outside the directory first? `apt-ftparchive release` also lists any `Release`
file it finds, and the shell creates the output file before the command runs. Written in place, it listed
its own half-written self (`38 Release`, tried on this lab).

Now trust the source, and install. `echo … >>` adds one line to the end of the file:

```bash on:srv1
echo "Trusted: yes" >> /etc/apt/sources.list.d/local.sources
cat /etc/apt/sources.list.d/local.sources
apt update
apt policy acme-backup
apt install -y acme-backup
acme-backup
```

```text
# packages built on this host; only root can write /srv/local-repo
Types: deb
URIs: file:/srv/local-repo
Suites: ./
Trusted: yes
…
Ign:1 file:/srv/local-repo ./ InRelease
Get:2 file:/srv/local-repo ./ Release [444 B]
…
Ign:5 file:/srv/local-repo ./ Release.gpg
Get:6 file:/srv/local-repo ./ Packages [511 B]
…
acme-backup:
  Installed: (none)
  Candidate: 0.9
  Version table:
     0.9 500
        500 file:/srv/local-repo ./ Packages
…
Get:1 file:/srv/local-repo ./ acme-backup 0.9 [796 B]
…
Setting up acme-backup (0.9) ...
acme-backup 0.9: would back up /etc now
```

### What happened

`Suites: ./` is the exact-path form: no `Components`, and apt looks for `InRelease`, `Release` and
`Packages` directly in `/srv/local-repo/`.

It found no `InRelease` and no `Release.gpg` (the `Ign:` lines). So the first update refused the source,
exactly as it refused Acme's with the wrong key.

`Trusted: yes` makes apt "always … consider this source as trusted, even if it doesn't pass authentication
checks" (sources.list(5)). So the second update read `Release` and then `Packages` (`Get:6`, 511 bytes).
`acme-backup` became an ordinary candidate at priority 500, and installed like any other package.

Without the `Release` file this lab's apt still finds the index. But it probes for each compressed variant
of `Packages`, and prints a screen of errors on the way. When version 1.0 is built, copy it in, run the two
`apt-ftparchive` commands again, and `apt upgrade` picks it up.

```quiz
question: "Why did the checksums in /srv/local-repo/Release not make Trusted: yes safe?"
choices:
  - text: "Whoever can replace the .deb can also rewrite Packages and Release to match: only a signature ties them to a key the attacker doesn't have"
    correct: true
    why: "Checksums detect accidental damage; a signature proves who wrote the index. With Trusted: yes nobody's signature is required."
  - text: "Because apt ignores Release for file: repositories"
    why: "apt read it (Get:2 … Release); it just didn't require a signature on it."
  - text: "They did make it safe: the SHA256 of the .deb is checked before install"
    why: "It is checked, against a Packages file anyone with write access to the directory can regenerate."
```

## Summary

- Adding a repository is two decisions: where it is, and whose signature you accept for it.
- A sources file describes each repository in a stanza of named fields. Signed-By names the key that must have signed that repository.
- Without Signed-By, every key in apt's trusted keyrings may sign for the repository. Naming the key limits what a stolen key can forge.
- With the wrong key, apt named the fingerprint it was missing and dropped the whole repository. With Acme's key, you installed acme-monitor from it.
- A valid signature shows who published the archive. It does not show that the packages are harmless.
- You built a flat repository from one package file: the package, an index of it, and a file with the checksum of the index.
- Marking a source as trusted skips the signature check, so whoever can write to that directory can run code as root.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Stanza | A block of field and value lines that describes one repository | A .sources file: one stanza per repository |
| Suite | One named release inside a repository | A .sources file: one stanza per repository |
| Flat repository | A repository whose index sits next to the package files | A .sources file: one stanza per repository |
| Keyring | A file holding one or more public keys | The chain of trust, and where Signed-By fits |
| Fingerprint | A long hexadecimal string that identifies one key | The chain of trust, and where Signed-By fits |
| Signed-By | The field that names which keys may sign a repository | The chain of trust, and where Signed-By fits |
| sqv | The program apt uses to check signatures | The chain of trust, and where Signed-By fits |
| Packages file | The index: one entry per package, with its checksum | apt-ftparchive |
| Release file | A file with the checksums of the index files | apt-ftparchive |
| Trusted | The field that makes apt accept a source whose signature check fails | Part 2 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check pkg-debian-repositories
```

## Security lens

- `Trusted: yes` "disables parts of apt-secure(8), and should therefore only be used in a local and trusted
  context (if at all)" (sources.list(5)). On `srv1` it turns write access to `/srv/local-repo` into root:
  the next `apt upgrade` installs whatever is there and runs its scripts as root. Keep the directory owned by
  root and not writable by anyone else (`ls -ld /srv/local-repo` shows `drwxr-xr-x root root`), or better,
  sign the local repository with a key of your own and use `Signed-By` instead.
- `grep -ri '^Trusted' /etc/apt/sources.list.d/` finds every source that skips verification; make it part of
  your server audit. `Trusted:` in a file you didn't write is a red flag.
- Acme's key was fetched over plain HTTP from the same server as the repository. A signature is only as
  good as the way you got the key: compare its fingerprint with one the vendor publishes elsewhere (its
  website over HTTP Secure, a support contract) before you trust it.
- Keys in `/etc/apt/trusted.gpg.d/` may sign any repository without a `Signed-By`. `ls /etc/apt/trusted.gpg.d/`
  shows them; on `srv1` there are only Debian's, and every stanza here names its own keyring.

## Further consideration

1. The company and Acme repositories are both on `repo1`. If an attacker controlled `repo1` but had neither
   private key, what could they still do to `srv1`, and what could they not?
2. Both repositories offer packages at priority 500. If Acme's repository one day contained a package named
   `jq`, newer than the company's, which would `srv1` install, and how could you stop that?

## Reference

- [sources.list(5)](https://manpages.debian.org/trixie/apt/sources.list.5.en.html): the deb822 format and since when apt reads it, `Enabled`, exact-path suites, `Trusted`, `Signed-By` and the default trusted keyrings, `/etc/apt/keyrings` (Introduction, Concepts, Parts 1–2, Security lens)
- [apt-secure(8)](https://manpages.debian.org/trixie/apt/apt-secure.8.en.html): signature checking of the Release file, its limits, and refusing unsigned repositories (Concepts, Part 1)
- [apt-ftparchive(1)](https://manpages.debian.org/trixie/apt-utils/apt-ftparchive.1.en.html): `packages` and `release` (Concepts, Part 2)
- [Debian wiki, DebianRepository/Format](https://wiki.debian.org/DebianRepository/Format): `InRelease`, `Release.gpg`, flat repositories (Concepts, Part 2)
- [apt_preferences(5)](https://manpages.debian.org/trixie/apt/apt_preferences.5.en.html): priority 500 for every repository, 100 for the installed packages, and the `o=`, `a=`, `n=`, `l=`, `c=` release fields (Part 1, Further consideration)
- The `sqv` package description, `dpkg -s sqv` on `srv1`: apt's OpenPGP verifier (Concepts)
- The "Missing key" and "is not signed" messages, the 304 answer behind "Hit", and the compressed-index errors without `Release`, measured on this lab (Parts 1–2)
- [Explanation of the DEB822 Source Format](https://repolib.readthedocs.io/en/latest/deb822-format.html), RepoLib documentation: the drawbacks of the one-line format (Introduction)
