# Patch from a signed mirror

## Introduction

**The problem.** A ranked list is only a plan until the fixes are installed. Installing them safely means three things: the packages must really be the vendor's, not something a compromised mirror or network path swapped in; the change must be exactly what was planned, so it can be explained and undone; and the fixed code must actually be running, not just installed on disk.

**Where it came from.** `soc-reading-vulnerabilities` tells where the names and scores of flaws come from. This lab's tools are the package manager and the package format underneath it. dnf first shipped in Fedora 18 as a preview that could be installed beside yum ([Fedora wiki: Features/DNF](https://fedoraproject.org/wiki/Features/DNF)), and a Fedora 22 change proposal set out to make it the default in yum's place ([Fedora wiki: Changes/ReplaceYumWithDNF](https://fedoraproject.org/wiki/Changes/ReplaceYumWithDNF)). It works on top of the RPM Package Manager (RPM), whose first C code was committed in November 1995 by Marc Ewing or Erik Troan; the project says which one is lost in history ([RPM timeline](https://rpm.org/timeline.html)).

**Where this lab fits.** This is the third of four labs in the `soc-vuln` series of the Detect and respond module. It installs the fixes at the top of the list from `soc-vuln-rank`, and `soc-vuln-rescan` checks them with a second scan.

## Before you start

- `soc-vuln-rank`: the ranked list whose first rows this lab patches, the `sudo` and `git` advisories on both servers.
- Basics assumed: what a package manager does, and that a digital signature shows who made a file and that nobody changed it since.

Open terminals on `srv1` and `srv2`; you are `root` on each.

## Scenario

Tonight's list is short: ALSA-2025:11537 (`sudo`) and ALSA-2025:11533 (`git`), on `srv1` first, then `srv2`. The shop has no internet connection for its servers. Its updates come from `repo1`, a mirror that holds only packages the team has tested, as AlmaLinux signed them. In this lab you point both servers at the mirror, with signature checking on, and upgrade exactly those two packages.

| Node | Role | Address |
|---|---|---|
| `srv1` | web server, internet-facing: patch first | `192.168.1.10` |
| `srv2` | build server, internal | `192.168.1.11` |
| `repo1` | package mirror: nginx serves the repository at `http://repo1/` | `192.168.1.5` |
| `scan1` | the scanner (the next lab rescans from it) | `192.168.1.20` |

## Concepts for this lab

### A repository, and how dnf trusts it

`dnf` installs packages from **repositories**. A repository is a web folder with the package files and a `repodata/` folder, the metadata: which packages and versions it holds, and the checksum of each file. A `.repo` file in `/etc/yum.repos.d` tells `dnf` where one is.

dnf works on top of RPM. The two share the work: dnf decides what to install, from where; RPM installs it and keeps the package database that the Open Vulnerability and Assessment Language (OVAL) scan reads.

The patch management guide of the National Institute of Standards and Technology (NIST), Special Publication (SP) 800-40 Rev. 4, puts one check before testing or installing anything: a patch's authenticity and integrity should be confirmed, preferably automatically, because it "could have been acquired from a rogue source or tampered with in transit or after acquisition" ([SP 800-40r4 §2.3.1](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-40r4.pdf)).

Signed packages turn that advice into a check dnf makes on every install, once it is switched on.

Anyone who controls the network path, or the mirror itself, could serve a package that isn't AlmaLinux's. Two checks guard against that:

| Option | What `dnf` checks | Protects against |
|---|---|---|
| `gpgcheck=1` | each package's signature, against the keys you trust (`gpgkey=`) | a package someone else built or changed |
| `repo_gpgcheck=1` | a signature on the repository's metadata | metadata someone changed, such as an old list that hides an update |

The keys are OpenPGP keys, the format the GNU Privacy Guard (GPG) uses, which is where the option names come from. `repo1` serves packages AlmaLinux signed, but its metadata was made locally and isn't signed, so this lab turns on `gpgcheck` and leaves `repo_gpgcheck` off. That is common for an internal mirror, and the Security lens says what it leaves open.

### Patch by advisory, upgrade by package

An advisory names packages and fixed versions. `dnf upgrade sudo git-core` upgrades just those packages (and anything they need), to the newest version the enabled repositories hold. Naming them keeps the change to what you planned, which is what you will tell the shop's owner, and what you can undo if it breaks something.

Not every update takes effect when it is installed. A running program keeps the old code it loaded until it restarts. `dnf needs-restarting` lists processes that use files from packages updated since they started, and with `-r` it says whether the whole server should reboot (for example after a new kernel or C library).

SP 800-40 lists this as its own deployment step: in some cases making a patch take effect needs a change, such as restarting the patched software, rebooting the operating system, or redeploying applications ([SP 800-40r4 §2.3.2](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-40r4.pdf)). That is why needs-restarting belongs to patching: an installed package doesn't mean the old code has stopped running.

## Part 1 — The mirror, with signatures checked

### Why

The servers have no working repository at all: the lab turned off AlmaLinux's public ones, which a server without internet can't reach. Without a repository there is nothing to patch from, and a repository without signature checking would install whatever it is given.

### How

See where you start, on `srv1`:

```bash on:srv1
dnf check-update
ls /etc/yum.repos.d/
rpm -qi gpg-pubkey | grep -E '^(Version|Summary)'
```

```text
Error: There are no enabled repositories in "/etc/yum.repos.d", "/etc/yum/repos.d", "/etc/distro.repos.d".
almalinux-appstream.repo
almalinux-baseos.repo
…
Version     : c2a1e572
Summary     : AlmaLinux OS 10 <packager@almalinux.org> public key
```

- `dnf check-update` lists available updates; here it can't, because every repository is disabled.
- The `almalinux-*.repo` files are AlmaLinux's own repositories, all with `enabled=0`.
- `rpm -qi gpg-pubkey` shows the keys the package database trusts: AlmaLinux 10's own, whose short id `c2a1e572` is the end of the key named in the Open Vulnerability and Assessment Language (OVAL) tests the scan used (`dee5c11cc2a1e572`).

`repo1`'s packages carry that key's signature. You can check one file by hand with `rpm -K` (check the digests and signature), on any node that has the files:

```bash on:srv1
rpm -K /opt/pyite/pkg/37/fixed/sudo-*.rpm
```

```text
/opt/pyite/pkg/37/fixed/sudo-1.9.17-10.p2.el10_3.13.aarch64.rpm: digests signatures OK
```

```show
title: "What gpgcheck does with one package"
text: "Step through what srv1 trusts before the mirror is added, and the check gpgcheck=1 runs on every package dnf installs."
simplifies: "Output of one build of this lab, from the commands above; the list of .repo files and the error line's other two folders are cut. The last step is described, not run: repo1 serves only AlmaLinux's signed files."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "soc-vuln-patch, Part 1 on srv1 (dnf 4, rpm, AlmaLinux 10)"}
simulate:
  - caption: "No repository is enabled: the lab turned AlmaLinux's public ones off, as on a server without internet. There is nothing to patch from yet."
    run:
      cmd: dnf check-update
      out: 'Error: There are no enabled repositories in "/etc/yum.repos.d", …'
      hl: {"no enabled repositories": warn}
  - caption: "The keys the package database trusts: AlmaLinux 10's own. c2a1e572 is the end of the key id the scan's OVAL tests named, dee5c11cc2a1e572."
    run:
      cmd: "rpm -qi gpg-pubkey | grep -E '^(Version|Summary)'"
      out: |
        Version     : c2a1e572
        Summary     : AlmaLinux OS 10 <packager@almalinux.org> public key
      hl: {c2a1e572: info}
  - caption: "rpm -K checks one package the way gpgcheck=1 will: the digests (is the file intact?) and the signature (did a trusted key sign it?). repo1's sudo passes both."
    run:
      cmd: "rpm -K /opt/pyite/pkg/37/fixed/sudo-*.rpm"
      out: "/opt/pyite/pkg/37/fixed/sudo-1.9.17-10.p2.el10_3.13.aarch64.rpm: digests signatures OK"
      hl: {"digests signatures OK": ok}
  - caption: "With gpgcheck=1, dnf runs that check on every package before installing it. A rebuilt sudo that AlmaLinux's key never signed would fail it, and dnf would install nothing. Signatures prove who built a package, not that it is the newest."
```

**Predict.** Once the mirror is added, will `dnf check-update` offer only `sudo` and `git-core`, or updates for other packages too?

**Task 1.** On `srv1`, add the mirror as a repository with signature checking on:

```bash on:srv1
cat > /etc/yum.repos.d/site-mirror.repo <<'REPO'
[site-mirror]
name=Site mirror on repo1 (tested AlmaLinux 10 updates)
baseurl=http://repo1/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-AlmaLinux-10
REPO
dnf repolist
dnf check-update
```

| Line | Meaning |
|---|---|
| `[site-mirror]` | the repository's id, used in `dnf` options and output |
| `name=` | a readable name for listings |
| `baseurl=http://repo1/` | where the repository is: the folder with `repodata/` |
| `enabled=1` | use it |
| `gpgcheck=1` | check every package's signature |
| `gpgkey=file:///…` | the key to check against, AlmaLinux's, already on the server |

Then the same file on `srv2`:

```bash on:srv2
cat > /etc/yum.repos.d/site-mirror.repo <<'REPO'
[site-mirror]
name=Site mirror on repo1 (tested AlmaLinux 10 updates)
baseurl=http://repo1/
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-AlmaLinux-10
REPO
dnf check-update
```

### What happened

```text
repo id              repo name
site-mirror          Site mirror on repo1 (tested AlmaLinux 10 updates)

git-core.aarch64               2.52.1-1.el10_3                       site-mirror
sudo.aarch64                   1.9.17-10.p2.el10_3.13                site-mirror
```

That is one build's output; your versions are the ones your image carries. `dnf check-update` lists one line per package with a newer version: name and architecture, the version, and the repository. It exits with 100 when there are updates, 0 when there are none, a convenient test for scripts.

Compare with the advisories. ALSA-2025:11537 is fixed in `sudo` 1.9.15-8.p5.el10_0.2 or later, and the mirror offers a later release still, so it closes that advisory and the later `sudo` advisories the scan found. The same goes for `git-core`. On a full AlmaLinux mirror, `dnf updateinfo list --security` would print the advisory ids with each update. That list comes from an `updateinfo.xml` file in the repository's metadata, which `repo1`'s locally made metadata doesn't have, so here you compare versions with the scan, as above.

```quiz
question: "A teammate suggests gpgcheck=0 on the mirror, since repo1 is our own server. What would that change?"
choices:
  - text: "dnf would install any package repo1 serves, including one someone altered on repo1 or on the way"
    correct: true
    why: "gpgcheck verifies who built each package; without it, control of the mirror or the network path is control of every server."
  - text: "Nothing, because the repository metadata already holds each package's checksum"
    why: "The checksums are in the same unsigned metadata, so whoever changes a package can change its checksum too."
  - text: "dnf would stop reaching repo1, because gpgcheck controls the connection"
    why: "gpgcheck is about package signatures; the download works either way."
```

## Part 2 — Upgrade only what was ranked

### Why

A patch window is a promise: these packages, on these servers, tonight. Upgrading only the ranked packages keeps the change small enough to test and to undo. A `dnf upgrade` without names would take everything the mirror offers. On this mirror that is the same two packages, but on a full mirror it can be hundreds.

### How

```show
title: "dnf fetches the fixed packages from repo1"
text: "Run Task 2 on srv1 and watch the HTTP requests on srv1's link: the metadata if it is old, then the two package files."
live:
  link: srv1:eth1
  filter: HTTP
```

```show
title: "Only the two ranked packages"
text: "Step through Task 2's upgrade on srv1: the transaction, the versions, and what needs restarting."
simplifies: "Output from one build of this lab, trimmed: the download and transaction progress lines are left out."
scene: {type: terminal, host: "root@srv1", prompt: "#", from: "soc-vuln-patch, Task 2 on srv1 (dnf 4, AlmaLinux 10)"}
simulate:
  - caption: "dnf upgrade with two names takes only those two packages, both from site-mirror. A dnf upgrade without names would take everything the mirror offers."
    run:
      cmd: dnf -y upgrade sudo git-core
      out: |
        Upgrading:
         git-core      aarch64      2.52.1-1.el10_3              site-mirror      5.2 M
         sudo          aarch64      1.9.17-10.p2.el10_3.13       site-mirror      1.3 M
        …
        Complete!
      hl: {site-mirror: info, "Complete!": ok}
  - caption: "rpm -q shows the versions now installed: later than the fixed versions the ranked advisories name."
    run:
      cmd: rpm -q sudo git-core
      out: |
        sudo-1.9.17-10.p2.el10_3.13.aarch64
        git-core-2.52.1-1.el10_3.aarch64
      hl: {sudo-1.9.17-10.p2.el10_3.13.aarch64: ok}
  - caption: "needs-restarting lists no process: sudo and git run as short commands, so the next run is already the fixed one. No kernel or C library changed, so no reboot."
    run:
      cmd: dnf needs-restarting; dnf needs-restarting -r
      out: |
        No core libraries or services have been updated since boot-up.
        Reboot should not be necessary.
      hl: {"Reboot should not be necessary.": ok}
```

**Predict.** After the upgrade, will `sudo` or `git` need a service restart, or the server a reboot?

**Task 2.** Upgrade `sudo` and `git-core` on `srv1`, then check what needs restarting:

```bash on:srv1
dnf -y upgrade sudo git-core
rpm -q sudo git-core
dnf needs-restarting
dnf needs-restarting -r
```

| Part | Meaning |
|---|---|
| `dnf -y upgrade sudo git-core` | upgrade those two packages; `-y` answers yes to the confirmation |
| `rpm -q sudo git-core` | the versions now installed |
| `dnf needs-restarting` | processes still running code from a package updated since they started |
| `dnf needs-restarting -r` | whether a reboot is needed; exit code 1 if so, 0 if not |

Then the same on `srv2`:

```bash on:srv2
dnf -y upgrade sudo git-core
rpm -q sudo git-core
```

### What happened

From one build:

```text
Upgrading:
 git-core      aarch64      2.52.1-1.el10_3              site-mirror      5.2 M
 sudo          aarch64      1.9.17-10.p2.el10_3.13       site-mirror      1.3 M
…
Complete!
sudo-1.9.17-10.p2.el10_3.13.aarch64
git-core-2.52.1-1.el10_3.aarch64
No core libraries or services have been updated since boot-up.
Reboot should not be necessary.
```

`dnf` downloaded both files from `repo1`, checked their signatures, and replaced the old packages. `needs-restarting` printed no processes: `sudo` and `git` run as short commands, each started fresh, so the next `sudo` is already the fixed one. Had the update been to `openssl`, which long-running services such as `sshd` and `nginx` load, they would be listed until restarted. And `-r` says no reboot: no kernel, C library or other core package changed.

Check that nothing else changed. The lab saved the package list at the start in `/var/lib/pyite/rpm-start.txt`:

```bash on:srv1
rpm -qa --qf '%{NAME} %{EPOCHNUM}:%{VERSION}-%{RELEASE}.%{ARCH}\n' | sort | diff /var/lib/pyite/rpm-start.txt -
```

`--qf` sets the format of each line (name, then epoch, version, release and architecture), `sort` puts it in the saved file's order, and `diff … -` compares the saved list with the current one read from the pipe. Only the `sudo` and `git-core` lines differ: `<` the old version, `>` the new.

```quiz
question: "After the upgrade, dnf needs-restarting lists nginx on srv1. What does that tell you, and what do you do?"
choices:
  - text: "nginx still runs code from an updated package; restart nginx in the window, or the fix doesn't protect it yet"
    correct: true
    why: "A running process keeps the libraries it loaded; only a restart loads the fixed ones."
  - text: "The upgrade failed for nginx, so run dnf upgrade nginx"
    why: "needs-restarting lists processes using old files, not failed packages."
  - text: "Nothing: the package on disk is fixed, so the server is fixed"
    why: "The scan would say fixed, but the running nginx still has the old code in memory."
```

## Summary

- A repository is a web folder with packages and metadata, and a small file on each server says where it is and how to trust it.
- Two checks guard it: one on each package's signature, one on the metadata. They protect against different tampering.
- You added the shop's mirror to both servers with package signatures checked against AlmaLinux's key.
- You upgraded only the two ranked packages by name, which keeps the change small enough to test and to undo.
- You compared the package list with the one saved at the start, and only those two packages had changed.
- An installed fix isn't always a running fix. A program keeps its old code until it restarts, so check what needs restarting.
- Unsigned metadata leaves one gap: someone who controls the mirror could hide an update by serving an old list.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Repository | A web folder with package files and metadata | Concepts for this lab |
| Mirror | The shop's own repository, holding only packages the team has tested | Scenario |
| Metadata | The list of a repository's packages and versions, with each file's checksum | Concepts for this lab |
| Package signature check | Checking each package against the keys the server trusts | Concepts for this lab |
| Metadata signature check | Checking a signature on the repository's own list | Concepts for this lab |
| Needs restarting | A running process still using files from before an update | Concepts for this lab |
| Freeze attack | Hiding an update by serving an old package list | Security lens |

## Verify

```console
labctl check soc-vuln-patch
```

## Security lens

- The mirror is now the shop's supply chain: whoever controls `repo1` decides what the servers install, within what AlmaLinux signed. Protect it like a server holding the keys to every other one.
- `repo_gpgcheck` is off, so someone who can change `repo1`'s metadata can hide an update by serving an old list, a freeze attack. A scan from current data, the next lab, catches that: the advisory stays true.
- Notice it: `rpm -qa --last | head` lists the packages most recently installed or upgraded, newest first, with the time. An upgrade nobody planned shows up there.
- Stop the gap: patching says "installed", not "fixed". Lab `soc-vuln-rescan` proves it with a second scan.

## Further consideration

1. The mirror holds only tested packages. How long may testing take for a flaw on the Known Exploited Vulnerabilities (KEV) list, on an internet-facing server, and who decides when a test is skipped?
2. How would you roll back if the new `git-core` broke the build server, and what would you record about the open advisory while it is rolled back?

## Reference

- [DNF Command Reference](https://dnf.readthedocs.io/en/latest/command_ref.html): `upgrade`, `check-update` and its exit code 100, `repolist`, `updateinfo`, `history` (Parts 1 and 2).
- [NIST SP 800-40 Rev. 4](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-40r4.pdf), Murugiah Souppaya and Karen Scarfone, April 2022: validating a patch's authenticity and integrity (§2.3.1), and changing software state, such as restarting or rebooting, to make a patch take effect (§2.3.2) (Concepts).
- [Fedora wiki, Features/DNF](https://fedoraproject.org/wiki/Features/DNF): targeted Fedora 18 as a preview, installable beside yum (Introduction).
- [Fedora wiki, Changes/ReplaceYumWithDNF](https://fedoraproject.org/wiki/Changes/ReplaceYumWithDNF): proposal to make DNF the default in Fedora 22 (Introduction).
- [RPM project, timeline](https://rpm.org/timeline.html): first commit of RPM in C, 27 November 1995, by Marc Ewing or Erik Troan (Introduction).
- [DNF Configuration Reference](https://dnf.readthedocs.io/en/latest/conf_ref.html): `baseurl`, `enabled`, `gpgcheck`, `gpgkey` and `repo_gpgcheck` (Part 1).
- [DNF needs-restarting plugin](https://dnf-plugins-core.readthedocs.io/en/latest/needs_restarting.html): processes using updated files, and `-r` with its exit codes (Part 2).
- [rpm(8)](https://rpm.org/docs/latest/man/rpm.8): `-q`, `-qa --qf`, `-K` (Parts 1 and 2).
- [AlmaLinux ALSA-2025:11537](https://errata.almalinux.org/10/ALSA-2025-11537.html) and [ALSA-2025:11533](https://errata.almalinux.org/10/ALSA-2025-11533.html): the fixed versions the mirror's packages are compared with (Part 1).
- [createrepo_c](https://github.com/rpm-software-management/createrepo_c): how `repo1`'s `repodata/` was made, without updateinfo (Part 1).
