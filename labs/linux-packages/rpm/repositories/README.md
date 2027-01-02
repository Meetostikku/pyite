# Repositories: .repo files, keys and createrepo_c

## Introduction

**What this lab is about.** A repository is a server that holds package files and an index of them, the metadata. `pkg-primer` explains how both families sign them, and in `pkg-rpm-dnf` dnf installed from the company mirror `srv1` already used. This lab is about the list itself: the `.repo` files that tell dnf which repositories to read, and whose keys must have signed what comes from each.

**The problem it solves.** A server rarely lives on one repository. A vendor publishes its own, signed with its own key, and a team builds packages of its own. Each repository dnf reads needs two answers: where it is, and whose key must have signed its packages. A `.repo` file keeps those two answers apart, and the Concepts section shows why that is on purpose.

**Where it came from.** The history that matters here explains one mechanism: why a signature on each package is not enough on its own. The 2008 study that showed it is told under "Keys rpm trusts" in the Concepts section, next to the second check that answers it.

**Where this lab fits.** This is the third and last lab of the *Red Hat packages: dnf and rpm* series, after `pkg-rpm-dnf` and `pkg-rpm-rpm`. Its Debian counterpart is `pkg-debian-repositories`.

## Before you start

- `pkg-rpm-dnf`: transactions, the key prompt, `gpg-pubkey`.
- `pkg-rpm-rpm`: `rpm -qi`, `rpm -K` and the `Signature` line.
- `hostnet-firewall-firewalld`: zones and services, if you want to read `repo1`'s firewall.

Most commands run on `srv1`; two blocks run on `repo1`, and each block says which node it is for.

## Scenario

So far `srv1` has used one repository, the company mirror, set up before you arrived. Now the vendor Acme
publishes its monitoring agent in a repository of its own. It is mirrored on `repo1` with Acme's signing
key, and you add it, with signature checks on. Then you turn a package built on `srv1`, `acme-backup`, into
a small local repository of your own. On the way you read how `dnf` finds a repository and decides to trust
it.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (AlmaLinux 10.3, dnf 4.20, rpm 4.19, createrepo_c 1.1) | the server you administer | `eth1` `192.168.29.10/24` |
| `repo1` | Linux (AlmaLinux 10.3, nginx, firewalld) | the company package mirror: `/el10` (AlmaLinux and company tools) and `/acme` (Acme's repository) | `eth1` `192.168.29.1/24` |

> **What's real here.** `srv1` and `repo1` are containers on the lab's virtual machine. They run the real
> AlmaLinux 10 `dnf`, `rpm` and `createrepo_c`, and on `repo1` the real web server nginx and firewall
> firewalld. So the repository files, the signature checks and the refusals are exactly what a real server
> produces. Nothing is downloaded from the Internet. Three things are stand-ins:
>
> - **Acme's repository is on `repo1`.** A real vendor would publish its repository on its own web server.
>   Here it is a directory, `/srv/repo/acme`, standing in for the company's mirrored copy of it.
> - **The packages are tiny.** Acme's agent and your `acme-backup` are a few lines of shell script, built when
>   the lab starts.
> - **The keys are made fresh.** Acme's signing key and the company's are made with GnuPG at each start too, so
>   your key numbers and checksums will differ from the ones shown.

## Concepts for this lab

### A .repo file

`dnf` reads `/etc/dnf/dnf.conf` and "all *.repo files found under /etc/yum.repos.d" (dnf.conf(5)). Each file
holds one or more sections. The name in brackets is the **repo ID**: `dnf repolist` prints it, and it should
be unique across all the files. Under it, a handful of options do most of the work:

| Option | Question it answers | Example on `srv1` |
|---|---|---|
| `baseurl` | where is the repository? a list of addresses, tried in order | `http://repo1.lab.example/el10` |
| `enabled` | may `dnf` use it? default yes | `enabled=0` on AlmaLinux's own |
| `gpgcheck` | check each package's signature? | `gpgcheck=1` |
| `gpgkey` | where are the public keys that may sign its packages? | `file:///etc/pki/rpm-gpg/…`, `http://…` |

Notice what the file separates: *where* the packages are, and *whose* packages they must be. The two are
independent on purpose. An address can be swapped for a nearer mirror, or be taken over by somebody else,
while the key stays the same. As long as the signature is checked, a wrong address can cost you time, but
it can't slip you a package signed by nobody you trust.

`baseurl` takes a Uniform Resource Locator (URL). `http://` means a web server, reached with the HyperText
Transfer Protocol (HTTP); `file:///` means a directory on the same host.

`gpgcheck` is documented as off by default. But AlmaLinux's `/etc/dnf/dnf.conf` sets `gpgcheck=1` in its
`[main]` section, which applies to every repository. Each `.repo` file can set it again for its own
repository.

### What a repository holds

A repository is a directory with package files and a `repodata/` directory. The top of `repodata/` is
`repomd.xml`, an Extensible Markup Language (XML) index. For each metadata file it gives the type, a
checksum and the location. The metadata files' names start with that checksum:

| Metadata | Holds |
|---|---|
| `primary` | each package: name, version, checksum, requires and provides, its commands |
| `filelists` | every file of every package |
| `other` | the change logs |

`dnf` fetches `repomd.xml`, then the files it needs, and compares each with the checksum the index gives.
`pkg-primer` follows the same chain on Debian.

Each file has its own job, so a client fetches only what its question needs. The top file is small and
holds timestamps and checksums of the rest, and that one short download tells a client whether anything
has changed. The data for solving dependencies is a file of its own, apart from the full file lists and
the change logs.

The designers also point out that signing the one top file is enough to protect the whole
repository ([createrepo project page](http://createrepo.baseurl.org/)). Whether anyone checks that
signature is a separate setting, and the next section shows why there are two.

### Keys rpm trusts

`gpgcheck=1` makes `dnf` check each package's signature against the public keys in the database of the RPM
Package Manager (RPM). The keys are OpenPGP keys, made with the GNU Privacy Guard (GPG). A key gets into the
database by import, in one of two ways:

- from a `gpgkey` URL, after a prompt, as in `pkg-rpm-dnf`;
- with `rpm --import FILE`.

RPM stores each key as a pseudo-package named `gpg-pubkey`, so that "key ring management is performed
exactly like package management" (rpmkeys(8)). `rpm -q gpg-pubkey` lists them, `rpm -qi` describes one,
`rpm -e` removes one. Its version is the key's short ID: the last eight hex digits of the key ID in a
package's signature.

**Two signatures, two different questions.** A signature on a package answers "did the vendor make this
file?". It can't answer "is this the vendor's *current* file?", because last year's package, holes
included, is just as validly signed.

That gap was measured. In 2008 four researchers at the University of Arizona examined ten package
managers. Yum, the program dnf grew out of, then relied on package signatures alone. An attacker running a
mirror could offer old signed packages with known holes, or simply hide updates.

By forging the unsigned
metadata, they could even have an extra vulnerable package installed alongside the one you asked for. The
researchers advised signing the top metadata file as the most practical fix
([Cappos et al., 2008](https://theupdateframework.github.io/papers/attacks-on-package-managers-ccs2008.pdf)).
dnf's metadata check covers that second question. It is off unless you turn it on, and the repository has
to publish the signature.

<details class="deeper"><summary>Going deeper: one key ring for packages, another for metadata</summary>

Keys for the two checks are kept apart. A key imported to check packages goes into the RPM database, where
it counts for every repository. A key for checking metadata is stored separately, once for each
repository. That is why dnf may ask you to import the same key twice when you turn the second check on
([DNF configuration reference, repo_gpgcheck](https://dnf.readthedocs.io/en/latest/conf_ref.html)).

The per-repository store is the stricter design: a vendor's key there can vouch for that vendor's metadata
and nothing else. The shared one is simpler to manage, and the Security lens at the end of this lab
measures what that simplicity means.

</details>

### Making a repository: createrepo_c

`createrepo_c` "uses rpm packages from <directory> to create repodata" (createrepo_c(8)). It reads every
package's header and writes `repodata/`, with `repomd.xml` and the three metadata files. It doesn't sign
anything, and it doesn't serve anything: a web server, or `file:///`, does the serving. Run it again whenever
the directory's packages change.

## Part 1 — Adding a vendor's signed repository

### The idea

Adding a repository is two decisions in one file:

- where the packages are: `baseurl`;
- whose signature proves they're genuine: `gpgcheck` and `gpgkey`.

Leave out the key, and `gpgcheck=1` can only succeed if `rpm` already trusts the key that signed the
package. Point `gpgkey` at the vendor's key, and `dnf` imports it the first time a package needs it. From
then on, that key is trusted for anything it signs.

### See it

First read how `srv1` is set up today:

```bash on:srv1
cat /etc/yum.repos.d/company.repo
grep -E '^\[|^enabled=' /etc/yum.repos.d/almalinux-baseos.repo
dnf repolist --all | head -8
```

| Command | What it shows |
|---|---|
| `cat …/company.repo` | the whole file for the company mirror |
| `grep -E '^\[\|^enabled=' …` | from AlmaLinux's own BaseOS file, only the lines that start (`^`) with `[` (a repo ID) or with `enabled=` |
| `dnf repolist --all \| head -8` | every repository, enabled or not (`--all`); `head -8` keeps the first 8 lines |

```text
# the company mirror on repo1: AlmaLinux packages approved for our servers, and our own tools
[company]
name=Company mirror (AlmaLinux 10 and company tools)
baseurl=http://repo1.lab.example/el10
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-AlmaLinux-10
       http://repo1.lab.example/el10/RPM-GPG-KEY-company
[baseos]
enabled=0
[baseos-debuginfo]
enabled=0
[baseos-source]
enabled=0
repo id                    repo name
appstream                  AlmaLinux 10 - AppStream                     disabled
appstream-debuginfo        AlmaLinux 10 - AppStream - Debug             disabled
appstream-source           AlmaLinux 10 - AppStream - Source            disabled
baseos                     AlmaLinux 10 - BaseOS                        disabled
baseos-debuginfo           AlmaLinux 10 - BaseOS - Debug                disabled
baseos-source              AlmaLinux 10 - BaseOS - Source               disabled
company                    Company mirror (AlmaLinux 10 and company too enabled
```

Three things to read here:

- **`company.repo`** uses all four options from the Concepts table. Its `gpgkey` lists two keys, one per
  line: AlmaLinux's, from a file on `srv1`, and the company's, from `repo1`.
- **AlmaLinux's own repositories** are still there, switched off with `enabled=0`. `srv1` has no Internet. A
  disabled repository costs nothing, while an enabled one that can't be reached makes `dnf` fail
  (`skip_if_unavailable=False` in `/etc/dnf/dnf.conf`).
- **`dnf repolist --all`** shows each repo ID, its name (cut to fit) and whether it is enabled.

On `repo1`, nginx serves `/srv/repo` on port 80, and firewalld lets it in. Look at Acme's repository from
the server side:

```bash on:repo1
firewall-cmd --list-services
ls /srv/repo/acme /srv/repo/acme/repodata
grep -E '<data|<location' /srv/repo/acme/repodata/repomd.xml
```

| Command | What it shows |
|---|---|
| `firewall-cmd --list-services` | the services firewalld lets in, in the default zone (firewall-cmd(1)) |
| `ls DIR DIR` | the contents of Acme's repository and of its `repodata/` |
| `grep -E '<data\|<location' …` | from the index, only the lines naming each metadata file's type and location |

```text
cockpit dhcpv6-client http ssh
/srv/repo/acme:
Packages
RPM-GPG-KEY-acme
repodata

/srv/repo/acme/repodata:
10ac476e8f8eb702ed6c07496205a347358617569dc39cde3ea3eac1986c2b74-primary.xml.zst
ed730f09f1c86c9b6e3e804345c130b43c8c2afa4d196f1ab84cb426be4e4e39-filelists.xml.zst
ef354b3e7680a137ee092b5f552e9ceb592586b7882e4374ef9d1be43919499c-other.xml.zst
repomd.xml
  <data type="primary">
    <location href="repodata/10ac476e8f8eb702ed6c07496205a347358617569dc39cde3ea3eac1986c2b74-primary.xml.zst"/>
  <data type="filelists">
    <location href="repodata/ed730f09f1c86c9b6e3e804345c130b43c8c2afa4d196f1ab84cb426be4e4e39-filelists.xml.zst"/>
  <data type="other">
    <location href="repodata/ef354b3e7680a137ee092b5f552e9ceb592586b7882e4374ef9d1be43919499c-other.xml.zst"/>
```

`http` is among the open services. Acme's repository has the three parts you'd expect: `Packages`, the key
file, and `repodata/`. In `repodata/`, each metadata file's name starts with its checksum, and `repomd.xml`
points at each one by type. `.zst` means the file is compressed with zstd. `repo1` makes these files when
the lab starts, so your checksums differ.

**Predict.** With `gpgcheck=1` but no `gpgkey` line, will `dnf` download the package before it refuses?

**Task 1.** Add Acme's repository as `/etc/yum.repos.d/acme.repo`, repo ID `acme`, with signature checks
on, and install `acme-monitor` from it. Try it first without the key to see the refusal.

The block writes the file and installs. `cat > FILE <<'REPO'` writes every line up to the line `REPO` into
the file. `dnf -y` answers yes to every question (dnf(8)).

```bash on:srv1
cat > /etc/yum.repos.d/acme.repo <<'REPO'
# Acme's own repository, for acme-monitor
[acme]
name=Acme Software
baseurl=http://repo1.lab.example/acme
enabled=1
gpgcheck=1
REPO
dnf -y install acme-monitor
```

```text
Acme Software                                   207 kB/s | 620  B     00:00
Dependencies resolved.
…
Installing:
 acme-monitor           noarch           2.1-1             acme           6.6 k
…
Downloading Packages:
acme-monitor-2.1-1.noarch.rpm                   6.5 MB/s | 6.6 kB     00:00
…
Public key for acme-monitor-2.1-1.noarch.rpm is not installed
Error: GPG check FAILED
```

Read it in order: **Acme Software … 620 B** is the new repository's metadata arriving. **Installing**
shows `acme-monitor` from `acme`. **Downloading Packages** fetches the file. Only then does the signature
check run: `Public key … is not installed`, and the install stops with `Error: GPG check FAILED`.

Now add the key's address, and install again. You're done when `acme-monitor` is installed from `@acme` and
Acme's key is in the RPM database:

```bash on:srv1
cat > /etc/yum.repos.d/acme.repo <<'REPO'
# Acme's own repository, for acme-monitor
[acme]
name=Acme Software
baseurl=http://repo1.lab.example/acme
enabled=1
gpgcheck=1
gpgkey=http://repo1.lab.example/acme/RPM-GPG-KEY-acme
REPO
dnf -y install acme-monitor
```

```text
…
Downloading Packages:
[SKIPPED] acme-monitor-2.1-1.noarch.rpm: Already downloaded
retrieving repo key for acme unencrypted from http://repo1.lab.example/acme/RPM-GPG-KEY-acme
Acme Software                                   1.3 MB/s | 1.3 kB     00:00
Importing GPG key 0xA5247D6E:
 Userid     : "Acme Software archive <archive@acme.example>"
 Fingerprint: 89FF 2EB6 12D0 EFEA E1B7 8BF8 939B C9B7 A524 7D6E
 From       : http://repo1.lab.example/acme/RPM-GPG-KEY-acme
Key imported successfully
…
Complete!
```

This time the package was `[SKIPPED]`: it was already downloaded. `dnf` fetched the key, 1.3 kB, over
plain HTTP, and showed its user ID and fingerprint. `-y` answered the import question, so there is no `Is
this ok` line. Check what you have:

```bash on:srv1
acme-monitor
dnf list --installed acme-monitor
rpm -q gpg-pubkey --qf "%{NAME}-%{VERSION}-%{RELEASE}  %{SUMMARY}\n"
rpm -qi acme-monitor | grep -A1 Signature
```

| Command | What it shows |
|---|---|
| `acme-monitor` | runs the agent |
| `dnf list --installed acme-monitor` | the installed package and the repository it came from |
| `rpm -q gpg-pubkey --qf "…"` | every key `rpm` trusts, with its owner |
| `rpm -qi … \| grep -A1 Signature` | the `Signature` line of the package's header, and the one line after it (`-A1`) |

```text
acme-monitor 2.1: all checks green
Installed Packages
acme-monitor.noarch                         2.1-1                          @acme
gpg-pubkey-c2a1e572-668fe8ef  AlmaLinux OS 10 <packager@almalinux.org> public key
gpg-pubkey-a1245cf0-6b2220e8  Lab company archive <archive@lab.example> public key
gpg-pubkey-a5247d6e-6b2220e9  Acme Software archive <archive@acme.example> public key
Signature   :
              RSA/SHA256, Wed Dec 16 05:26:01 2026, Key ID 939bc9b7a5247d6e
```

The agent runs; it came from `@acme`; `rpm` now trusts three keys; and the package's key ID ends in
`a5247d6e`, the version of the new `gpg-pubkey` entry.

Finally, look at the same story from the server's side. The requests `srv1` made are in `repo1`'s web server
log:

```bash on:repo1
tail -4 /var/log/nginx/access.log | cut -d' ' -f1,6-9
```

`tail -4` keeps the last four lines. Each line of nginx's default log format starts with the client's
address, then two dashes or user names, the date, the request in quotes and the status (nginx, `log_format
combined`). `cut -d' ' -f1,6-9` splits a line at spaces and keeps word 1 (the address) and words 6 to 9 (the
request and the status).

```text
192.168.29.10 "GET /acme/repodata/repomd.xml HTTP/1.1" 200
192.168.29.10 "GET /acme/repodata/10ac476e8f8eb702ed6c07496205a347358617569dc39cde3ea3eac1986c2b74-primary.xml.zst HTTP/1.1" 200
192.168.29.10 "GET /acme/Packages/acme-monitor-2.1-1.noarch.rpm HTTP/1.1" 200
192.168.29.10 "GET /acme/RPM-GPG-KEY-acme HTTP/1.1" 200
```

Four requests from `srv1`, each answered `200` (OK): the index, the primary metadata, the package, the key.

### What happened

The first run did everything up to the signature check: index, primary metadata, package. Then
`gpgcheck=1` demanded a signature from a trusted key. The RPM database had none that matched Acme's, and
without `gpgkey` there was nothing to offer you. So it stopped with `Error: GPG check FAILED`, and nothing
was installed.

Checking *after* the download may look wasteful, but the signature is inside the package file, so dnf
fetches the file before it looks. What matters is the order of the next two steps: check first, install
second. The untrusted file sat in a cache, where it could do nothing, and none of its scripts ran.

The second run found the package in its cache, fetched the key, imported it (`-y` said yes for you), and
verified the signature. The package's key ID, `939bc9b7a5247d6e`, ends in the new `gpg-pubkey-a5247d6e`.
Notice that `dnf` never fetched `filelists`: it only needed `primary` for this install.

```show
title: "Adding acme: without the key, then with it"
text: "Step through two dnf install acme-monitor runs on srv1. Each arrow is one HTTP request in repo1's nginx log."
simplifies: "Each request and its answer are drawn as one arrow each way; the TCP connection and HTTP headers are left out. The four requests are the ones in the nginx log above."
tables:
  "srv1: acme-monitor":
    columns: [run, result]
    rows: []
start:
  ports: {repo1:eth1: {text: "firewalld: http", tone: info}}
simulate:
  - caption: "First run, acme.repo without gpgkey. dnf fetches Acme's index, repodata/repomd.xml."
    send: [{from: srv1, to: repo1, label: "GET /acme/…/repomd.xml", color: "#1c7ed6"}, {from: repo1, to: srv1, label: "200", color: "#c2255c", at: 1.2}]
  - caption: "It fetches the primary metadata named in repomd.xml, and finds acme-monitor 2.1."
    send: [{from: srv1, to: repo1, label: "GET …-primary.xml.zst", color: "#1c7ed6"}, {from: repo1, to: srv1, label: "200", color: "#c2255c", at: 1.2}]
  - caption: "It downloads the package file, then checks its signature. No imported key verifies it, and no gpgkey is given: GPG check FAILED."
    send: [{from: srv1, to: repo1, label: "GET acme-monitor-2.1-1….rpm", color: "#e8590c"}, {from: repo1, to: srv1, label: "200 .rpm", color: "#c2255c", at: 1.2}]
    tables: {"srv1: acme-monitor": {set: [["1, no gpgkey", "GPG check FAILED"]]}}
  - caption: "Second run, gpgkey added. The metadata and the package are in dnf's cache; it fetches only Acme's key from the gpgkey URL, imports it, and the signature verifies. acme-monitor is installed, and srv1 now trusts Acme's key."
    send: [{from: srv1, to: repo1, label: "GET RPM-GPG-KEY-acme", color: "#2b8a3e"}, {from: repo1, to: srv1, label: "200 public key", color: "#c2255c", at: 1.2}]
    tables: {"srv1: acme-monitor": {set: [["2, with gpgkey", "installed @acme"]]}}
```

```quiz
question: "A colleague's acme.repo has the right gpgkey line but `gpgcheck=0`. Someone replaces acme-monitor on repo1 with a package signed by a different key. What does dnf on their server do?"
choices:
  - text: "Installs it: with gpgcheck=0, dnf doesn't check the package's signature at all"
    correct: true
    why: "gpgcheck decides whether signatures are checked; gpgkey only says where keys come from when they are."
  - text: "Refuses it, because the gpgkey line names Acme's key"
    why: "The key is only used when gpgcheck=1 asks for a check."
  - text: "Asks whether to import the new key"
    why: "dnf only offers a key import while checking a signature, and gpgcheck=0 checks none."
```

## Part 2 — A local repository with createrepo_c

### The idea

`acme-backup` was built on `srv1` and sits in `/root/build`. You could install it with `dnf install
./file.rpm`, as in `pkg-rpm-rpm`, but then every update is a hand-made install.

A directory with `repodata/` is a repository like any other. Three steps make one:

1. `createrepo_c` writes the metadata.
2. A `.repo` file with a `file:///` URL points `dnf` at it.
3. From then on, `dnf upgrade` sees a new version as soon as you copy it in and run `createrepo_c` again.

The package isn't signed, and you'll set `gpgcheck=0` for this repository, deliberately. Read the Security
lens before doing this on a real server.

**Predict.** As soon as `createrepo_c` has run, can `dnf` install `acme-backup` from `/srv/local-repo`, or is
something still missing?

**Task 2.** Make a local repository in `/srv/local-repo` with `acme-backup` in it, add it as repo ID `local`
with `baseurl=file:///srv/local-repo`, and install `acme-backup` from it. You're done when `dnf list
--installed acme-backup` shows `@local`.

First the directory and its metadata:

```bash on:srv1
mkdir -p /srv/local-repo
cp /root/build/acme-backup-0.9-1.noarch.rpm /srv/local-repo/
createrepo_c /srv/local-repo
ls /srv/local-repo/repodata
```

| Command | What it does |
|---|---|
| `mkdir -p /srv/local-repo` | make the directory (`-p`: no error if it exists) |
| `cp … /srv/local-repo/` | copy the package into it |
| `createrepo_c /srv/local-repo` | read every package there and write `repodata/` |
| `ls …/repodata` | list what it wrote |

```text
Directory walk started
Directory walk done - 1 packages
Temporary output repo path: /srv/local-repo/.repodata/
Pool started (with 5 workers)
Pool finished
6b377c181551e91bffe79778e6a6533f1e5b0f20db86b0863ce8b356d1435369-filelists.xml.zst
b60be30fbe0dbe10df3fd98662d2744f4ad8aec1b132ea7ffdf6c69e68bbfeee-primary.xml.zst
ed3a02db4e76091d7d56c3c0fcf6cdcd5a13d05bdecf76b1110c30c9ec1b5e81-other.xml.zst
repomd.xml
```

`createrepo_c` walked the directory and found one package. It wrote into a temporary `.repodata/` first,
read the package with a pool of workers (createrepo_c(8), `--workers`), then moved the result into
`repodata/`. The listing shows the same four files as Acme's repository on `repo1`.

Read what `createrepo_c` wrote about the package. `zstdcat` decompresses a `.zst` file to the screen
(zstd(1)); `grep -E` keeps the lines for the name, version, location, capabilities and files:

```bash on:srv1
zstdcat /srv/local-repo/repodata/*-primary.xml.zst | grep -E '<name>|<version|<location|rpm:entry|<file>'
```

```text
  <name>acme-backup</name>
  <version epoch="0" ver="0.9" rel="1"/>
  <location href="acme-backup-0.9-1.noarch.rpm"/>
      <rpm:entry name="acme-backup" flags="EQ" epoch="0" ver="0.9" rel="1"/>
      <rpm:entry name="/usr/bin/sh"/>
    <file>/usr/sbin/acme-backup</file>
```

| Line | Meaning |
|---|---|
| `<name>`, `<version …>` | the package's name, and its epoch, version and release |
| `<location href=…>` | where the file is, relative to the repository |
| first `<rpm:entry>` | what it provides: `acme-backup` itself, at exactly (`EQ`) this version |
| second `<rpm:entry>` | what it requires: `/usr/bin/sh` |
| `<file>` | its command |

Now the `.repo` file, a check, and the install. `dnf install` shows the transaction and asks; answer `y`:

```bash on:srv1
cat > /etc/yum.repos.d/local.repo <<'REPO'
# packages built on this host; only root can write /srv/local-repo
[local]
name=Packages built on srv1
baseurl=file:///srv/local-repo
enabled=1
gpgcheck=0
REPO
dnf repolist
dnf install acme-backup
```

```text
repo id             repo name
acme                Acme Software
company             Company mirror (AlmaLinux 10 and company tools)
local               Packages built on srv1
…
Installing:
 acme-backup           noarch           0.9-1             local           6.6 k
…
Complete!
```

`dnf repolist` now lists three enabled repositories, `local` among them. The summary shows `acme-backup`
from `local`. Check the result:

```bash on:srv1
acme-backup
dnf list --installed acme-backup acme-monitor
```

```text
acme-backup 0.9: would back up /etc now
Installed Packages
acme-backup.noarch                          0.9-1                         @local
acme-monitor.noarch                         2.1-1                         @acme
```

### What happened

`createrepo_c` alone wasn't enough: `dnf` only uses repositories named in a `.repo` file, so `local.repo`
was the missing piece. The primary metadata is the package's header in XML: name, version, where the file is
relative to the repository, what it provides and requires, and its command. The **Downloading Packages**
step had nothing to download: the file is already on the disk.

```show
title: "A repository in a directory"
text: "Step through making /srv/local-repo and installing from it. A file:/// repository never uses the link to repo1."
simplifies: "Long file names are cut with …: the checksum in front of each metadata file, and the package file's noarch; the other repositories' files are left out."
scene:
  type: tree
  from: "pkg-rpm-repositories, createrepo_c and dnf 4.20 on AlmaLinux 10.3 (this workbook's output)"
  nodes:
    - {id: repo, label: /srv/local-repo/}
    - {id: rpm, parent: repo, label: "acme-backup-0.9-1….rpm"}
    - {id: rd, parent: repo, label: repodata/, hidden: true}
    - {id: fl, parent: rd, label: …-filelists.xml.zst, hidden: true}
    - {id: pr, parent: rd, label: …-primary.xml.zst, hidden: true}
    - {id: ot, parent: rd, label: …-other.xml.zst, hidden: true}
    - {id: md, parent: rd, label: repomd.xml, hidden: true}
    - {id: yr, label: /etc/yum.repos.d/}
    - {id: lr, parent: yr, label: local.repo, hidden: true}
simulate:
  - caption: "The package is copied in. On its own, the directory is not a repository yet."
    mark: {rpm: {text: copied, tone: info}}
  - caption: "createrepo_c walks the directory ('1 packages') and writes repodata/: three metadata files and repomd.xml, which indexes them."
    add: [rd, fl, pr, ot, md]
    mark: {md: {text: the index, tone: info}}
  - caption: "primary holds the package's header as XML: name acme-backup, version 0.9-1, location, Requires /usr/bin/sh."
    mark: {pr: {text: "acme-backup 0.9-1", tone: info}}
  - caption: "local.repo names baseurl=file:///srv/local-repo with gpgcheck=0. dnf repolist now shows local."
    add: [lr]
    mark: {lr: {text: "unchecked (gpgcheck=0)", tone: warn}}
  - caption: "dnf install reads repomd.xml and primary from the disk and installs acme-backup. dnf list --installed shows @local."
    mark: {rpm: {text: installed @local, tone: ok}}
```

With the repository's `gpgcheck` turned on instead, the same install stops (measured, `dnf -y
--setopt=local.gpgcheck=1 install acme-backup`):

```text
Package acme-backup-0.9-1.noarch.rpm is not signed
Error: GPG check FAILED
```

The per-repository `gpgcheck=0` overrides `[main]`'s `gpgcheck=1` for `local` only; `company` and `acme`
are still checked.

```quiz
question: "You build acme-backup 1.0 and copy it into /srv/local-repo, but don't run createrepo_c again. What does `dnf upgrade acme-backup` find?"
choices:
  - text: "Nothing new: dnf reads the metadata, and the metadata still lists only 0.9"
    correct: true
    why: "dnf never lists the directory; it knows only the packages repomd.xml and primary describe."
  - text: "Version 1.0, because it is in the directory"
    why: "The package file is there, but no metadata mentions it, so dnf can't see it."
  - text: "An error: the repository is corrupt"
    why: "The old metadata is still consistent with itself; it is just out of date."
```

## Summary

- A repository is described by a short section in a file: where it is, whether dnf may use it, whether signatures are checked and which keys count.
- The address and the key are independent. A wrong address can cost you time, but with checks on it can't slip you a package signed by nobody you trust.
- With checks on and no key, dnf downloaded Acme's package, refused it and installed nothing. With the key's address added, it imported the key and installed the package.
- An imported key is trusted for every repository, not only for the one that brought it.
- A package signature says who made a file. It can't say whether the file is the newest one; that takes a signed index.
- You made a repository from a directory with createrepo_c and one configuration file, and installed your own package from it.
- dnf knows only what the metadata lists, so the index has to be rebuilt after every change to the directory.
- Switching the check off for a repository hands root to whoever can write to it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Repo ID | The unique name in brackets that identifies a repository | A .repo file |
| Base URL | The address or directory where a repository is | A .repo file |
| GPG check | The setting that makes dnf check each package's signature | A .repo file |
| repodata | The directory that holds a repository's metadata | What a repository holds |
| repomd.xml | The top index, which lists the other metadata files with their checksums | What a repository holds |
| Key import | Adding a public key to the RPM database, so that packages it signed are accepted | Keys rpm trusts |
| Metadata signature | A signature on the top index, which covers which packages are current | Keys rpm trusts |
| createrepo_c | The tool that reads package files and writes the metadata | Making a repository: createrepo_c |
| Local repository | A directory on the same host that dnf uses as a repository | Part 2 |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check pkg-rpm-repositories
```

## Security lens

- `gpgcheck=0` on `local` means `dnf` installs whatever is in `/srv/local-repo`, as root, at the next
  `dnf install` or `dnf upgrade`. Anyone who can write that directory can put a package there whose install
  script runs as root. Keep it owned by root and not writable by others (`ls -ld /srv/local-repo`), or
  better, sign your own packages with `rpmsign` and a key of your own, and keep `gpgcheck=1`.
- Every key in `rpm -q gpg-pubkey` is trusted for every repository, not just the one whose `gpgkey` brought
  it. Measured: a copy of `acme-monitor` in a throwaway repository with `gpgcheck=1` and no `gpgkey`
  installed without a question, verified with the Acme key. A vendor's key vouches for its packages
  wherever they come from. Remove keys you no longer need with `rpm -e gpg-pubkey-…`.
- Acme's key came over plain HTTP, from the same server as its packages; whoever controls `repo1` controls
  both. Compare the fingerprint dnf printed with one published by the vendor through another channel before
  you trust it.
- `gpgcheck` checks packages, not the metadata. A tampered `primary` can't change a signed package, but it
  can hide an update you need. `repo_gpgcheck=1` makes `dnf` check a signature on the metadata too, when the
  repository publishes one (`pkg-primer`).
- `repo1`'s firewalld opens `http` to every address in its zone. A mirror for one site can be limited to that
  network with a firewalld zone bound to its source addresses (`hostnet-firewall-firewalld`).

## Further consideration

1. The company mirror, `repo1`, is a single server. What happens to `srv1`'s `dnf` when it is down, and what
   would you add to the `.repo` file to have a second mirror?
2. You now trust three keys. Who in your organization should decide that a new vendor key may be imported,
   and how would you roll that decision out to a hundred servers?

## Reference

- [dnf.conf(5), DNF configuration reference](https://dnf.readthedocs.io/en/latest/conf_ref.html): `/etc/yum.repos.d`, the repo ID, `baseurl`, `enabled`, `gpgcheck`, `gpgkey`, `repo_gpgcheck`, `skip_if_unavailable` (Concepts, Parts 1–2, Security lens)
- [dnf(8), DNF command reference](https://dnf.readthedocs.io/en/latest/command_ref.html): `-y`, `repolist --all`, `list --installed` (Parts 1–2)
- [createrepo_c(8)](https://manpages.debian.org/testing/createrepo-c/createrepo_c.8.en.html): what createrepo_c writes, `--workers` (Concepts, Part 2)
- [rpmkeys(8), rpm 4.19](https://github.com/rpm-software-management/rpm/blob/rpm-4.19.1.1-release/docs/man/rpmkeys.8.md): imported keys as `gpg-pubkey` packages, listed, queried and erased like packages (Concepts, Security lens)
- [firewall-cmd(1)](https://firewalld.org/documentation/man-pages/firewall-cmd.html): `--list-services` (Part 1)
- [nginx `ngx_http_log_module`](https://nginx.org/en/docs/http/ngx_http_log_module.html): the `combined` log format of `access.log` (Part 1)
- [zstd(1)](https://manpages.debian.org/testing/zstd/zstd.1.en.html): `zstdcat` (Part 2)
- `pkg-primer`: repository metadata and signatures on both families (Concepts)
- Measured on this lab: `repomd.xml` and the primary metadata `createrepo_c` writes (in `repo1`'s `el10`, `filelists` lists 70 files, `primary` 6, and `other` holds `<changelog>` entries), the requests in `repo1`'s nginx log, the `GPG check FAILED` refusals without a key and for an unsigned package (Parts 1–2)
- [createrepo project page](http://createrepo.baseurl.org/): the design of the metadata format, and signing the top file (Concepts)
- Justin Cappos, Justin Samuel, Scott Baker and John H. Hartman (University of Arizona), ["A Look In the Mirror: Attacks on Package Managers"](https://theupdateframework.github.io/papers/attacks-on-package-managers-ccs2008.pdf), Association for Computing Machinery (ACM) Conference on Computer and Communications Security, 2008: what package signatures alone leave open, and the advice to sign the top metadata file (Concepts)
