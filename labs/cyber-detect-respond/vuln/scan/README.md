# An authenticated scan with the distribution's own data

## Introduction

**The problem.** A server that nobody patches collects published flaws, one security advisory at a time. The first job of vulnerability management is to find out which updates each server is missing. That sounds like comparing version numbers, and on AlmaLinux, the distribution in this lab, it isn't: AlmaLinux puts fixes into the old version it ships, so only the vendor's own data can say which fixes a server has. The scan has to read the server's package list, with an account on the server, and judge it against that data.

**Where it came from.** `soc-reading-vulnerabilities` tells how flaws got one shared name, the Common Vulnerabilities and Exposures (CVE) list, in 1999, and explains advisories, backports and the Open Vulnerability and Assessment Language (OVAL). The scanner in this lab, OpenSCAP, and the Security Content Automation Protocol (SCAP) it implements have their history in `baseline-primer` (cyber-hardening), where the same tool checks settings instead of patches.

**Where this lab fits.** This is the first of four labs in the `soc-vuln` series of the Detect and respond module. The scans you save here are what `soc-vuln-rank` ranks, `soc-vuln-patch` fixes from the ranked list, and `soc-vuln-rescan` scans again to prove the fix.

## Before you start

- `soc-reading-vulnerabilities`: Common Vulnerabilities and Exposures (CVE) records, advisories, backports and Open Vulnerability and Assessment Language (OVAL) patch definitions. This lab explains again what it uses.
- Helpful, not required: `baseline-scan-first-scan` (cyber-hardening), the same scanner used against a baseline of settings.
- Basics assumed: that a Linux server's software is installed as packages, and that a key can log in to a server in place of a password.

Open a terminal on `scan1`; you are `root`. The reports you save in `/srv/scans` open in your browser from `scan1`'s [Scan reports](web:scan1:8000) page.

## Scenario

A small bookshop runs two AlmaLinux 10 servers: `srv1`, its web server, published to the internet through the shop's firewall, and `srv2`, an internal build server. Nobody has patched them since they were installed. The new security team has a scanner, `scan1`, and an account on each server. Your first job: find out which security updates each server is missing.

Over the next three labs you rank what you find, patch from the shop's own package mirror (`repo1`), and prove the fix with a second scan.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (AlmaLinux 10, systemd) | web server, internet-facing (nginx) | `eth1` `192.168.1.10/24` |
| `srv2` | Linux (AlmaLinux 10, systemd) | build server, internal only | `eth1` `192.168.1.11/24` |
| `repo1` | Linux (AlmaLinux 10, systemd) | the shop's package mirror (nginx) | `eth1` `192.168.1.5/24` |
| `scan1` | Linux (AlmaLinux 10, systemd) | the vulnerability scanner; root's key may log in to `srv1` and `srv2` | `eth1` `192.168.1.20/24` |
| `sw1` | Linux bridge | the server network's switch | no address |

### What's real here, and what's a stand-in

The scanner (OpenSCAP's `oscap` and `oscap-ssh`), AlmaLinux's security data and the packages are the real ones. `srv1` and `srv2` run two packages at their AlmaLinux 10.0 versions, `sudo` and `git-core`, installed when the lab starts from copies in the lab image, so that the servers are missing real updates. The lab has no internet: the data was fetched when the image was built, and a file records when.

## Concepts for this lab

### Which updates is a server missing?

A server is a set of installed packages. A vulnerability scan for missing updates asks, for every security advisory the distribution has published: is a package on this server older than the version that advisory fixed? An **advisory** is the vendor's notice of a fix. On AlmaLinux it is an AlmaLinux Security Advisory (ALSA), and it lists the CVE identifiers it fixes, one per flaw.

Version numbers alone can't answer that question on AlmaLinux, because the distribution **backports** fixes: it puts the fix into the old version it ships and changes only the release part of the package's version. So the scanner uses the distribution's own data. AlmaLinux publishes it in OVAL: one **patch definition** per advisory, with tests such as "`sudo` is earlier than 0:1.9.15-8.p5.el10_0.2".

| A patch definition's result | Means |
|---|---|
| `true` | a package is older than the fix: the update is missing |
| `false` | the fix is installed, or the package isn't |

### An authenticated scan

The scan reads the package database on the server, so it needs to be on the server. You could run `oscap` on each server by hand. A security team usually scans from its own host, with an account on every server it scans: an **authenticated** (or credentialed) scan. `oscap-ssh` does that over Secure Shell (SSH). It connects, copies the OVAL file to a temporary folder on the server, runs `oscap` there, copies the results back and removes the folder.

The server needs `oscap` installed; the scanner needs an account that can read the package database. A scan from the network alone sees only what services announce, such as a version in a web server's reply. On a distribution that backports, that version says nothing about which fixes are installed.

The patch management guide of the National Institute of Standards and Technology (NIST), Special Publication (SP) 800-40 Rev. 4, makes the same point about inventories and metrics. Vulnerability scans used for software inventories need sufficient access to the assets, that is authenticated scanning, to detect changes to their software (§3.2). And passive, unauthenticated scans "will generally underreport vulnerabilities", which skews every number built on them (§3.6) ([SP 800-40r4](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-40r4.pdf)).

The cost is the account: the scanner now holds a login on every server it scans, so its host and its key deserve the same care as an administrator's.

## Part 1 — The data, and the first scan

### Why

A scan is only as good as its data, and the data changes daily as advisories are published. Before you trust a result, you need to know which copy of the data produced it, so that you can say "srv1 was missing these updates according to AlmaLinux's data of that date".

### How

The lab image keeps the data under `/opt/pyite/vulndata`, with a record of where each file came from:

```bash on:scan1
cat /opt/pyite/vulndata/SNAPSHOT
ls -lh /opt/pyite/vulndata
```

An example, from one build of the lab image (yours shows the dates of your build):

```text
oval: https://repo.almalinux.org/security/oval/org.almalinux.alsa-10.xml.bz2
oval_sha256: 17086bc4a705c4fab5eea33a0b48bd916ac9afa45b4a8fcef1d4cf499a11a748
oval_fetched: 2026-12-18T03:37:04Z
oval_generated: 2026-12-17T16:31:27
kev: https://github.com/cisagov/kev-data/blob/abd6ec49e5b0d3685a0a54ecca02c8dc8731c9d2/known_exploited_vulnerabilities.json
kev_catalog: 2026.12.17
```

- `oval` is AlmaLinux's public OVAL file for AlmaLinux 10. The image unpacked it as `org.almalinux.alsa-10.xml`.
- `oval_sha256` is the file's checksum, so you can tell whether two images used the same file.
- `oval_fetched` is when the image downloaded it, and `oval_generated` is when AlmaLinux made it.
- `kev` and `kev_catalog` are a fixed copy of the Known Exploited Vulnerabilities (KEV) list of the Cybersecurity and Infrastructure Security Agency (CISA), which the next lab uses.

Now look at what the scan will compare. Ask `srv1` itself, over SSH, which versions it runs:

```bash on:scan1
ssh srv1 rpm -q sudo git-core
```

```text
sudo-1.9.15-8.p5.el10.aarch64
git-core-2.47.1-2.el10_0.aarch64
```

`rpm -q` asks the package database (query) for each package's name, version, release and architecture. `aarch64` is a 64-bit Arm processor; on an x86 machine it reads `x86_64`.

```show
title: "oscap-ssh scans srv1 from scan1"
text: "Run Task 1 and watch the SSH session that carries the scan. One connection does the copy, the run and the copy back."
live:
  link: scan1:eth1
  filter: SSH
simplifies: "The copy, the run and the copy back are shown as single frames; each is many packets inside one SSH connection."
simulate:
  - caption: "oscap-ssh opens one master SSH connection to srv1. Every later step goes through it, over a control socket on scan1."
    send: [{path: [scan1, sw1, srv1], label: SSH master, color: "#1c7ed6"}]
  - caption: "It makes a temporary directory on srv1 and copies the OVAL file into it."
    send: [{path: [scan1, sw1, srv1], label: OVAL file, color: "#1c7ed6"}]
  - caption: "oscap runs on srv1 and evaluates every definition in the file against the packages installed there."
    ports: {srv1:eth1: {text: oscap eval, tone: info}}
  - caption: "The results and the report are copied back to scan1."
    send: [{path: [srv1, sw1, scan1], label: "results, report", color: "#2b8a3e"}]
    ports: {srv1:eth1: null}
  - caption: "The remote temporary directory is removed and the connection closed, so the scan leaves nothing behind on srv1."
```

**Predict.** `srv1` runs the `sudo` and `git-core` of AlmaLinux 10.0, and everything else as the image was built. Will the scan find only advisories for those two packages, or others too?

**Task 1.** Scan `srv1` from `scan1` with AlmaLinux's OVAL file. Keep the results as `/srv/scans/srv1-1.xml` and the report as `/srv/scans/srv1-1.html`:

```bash on:scan1
cd /srv/scans
oscap-ssh root@srv1 22 oval eval --results srv1-1.xml --report srv1-1.html \
  /opt/pyite/vulndata/org.almalinux.alsa-10.xml > srv1-1.txt
grep ': true$' srv1-1.txt
tail -n 4 srv1-1.txt
```

| Part | Meaning |
|---|---|
| `oscap-ssh root@srv1 22` | log in to `srv1` as `root`, on SSH port 22 |
| `oval eval` | from here on, the same words as `oscap`: evaluate every definition in an OVAL file |
| `--results srv1-1.xml` | write the OVAL results file, copied back to `scan1` |
| `--report srv1-1.html` | write a web page of the results |
| `/opt/…/org.almalinux.alsa-10.xml` | the OVAL file on `scan1`; `oscap-ssh` copies it to the server |
| `> srv1-1.txt` | keep the printed list (one line per definition) in a file |
| `grep ': true$'` | show only the definitions that came back true |

### What happened

The scan took a couple of seconds. Its printed list has one line per definition, `Definition oval:org.almalinux.alsa:def:202511537: true` for one that is true; its last lines are `oscap-ssh`'s own:

```text
oscap exit code: 0
Copying back requested files...
Removing remote temporary directory...
Disconnecting ssh and removing control ssh socket directory...
```

A definition id carries its advisory's number: `def:202511537` is ALSA-2025:11537. `oscap oval eval` exits with 0 whether or not definitions are true: a true patch definition is a finding, not an error. So a script that calls the scan must read the results, not the exit code. That differs from `oscap xccdf eval`, which exits with 2 when a rule fails.

The list holds more than the two packages you downgraded. The image's other packages were pinned when the image was built, and AlmaLinux has published advisories for some of them since. That is normal on any server: the day after you patch, new advisories appear.

```quiz
question: "Your monitoring runs the OVAL scan every night and alerts when oscap's exit code isn't 0. What will it report about srv1?"
choices:
  - text: "Nothing, even though srv1 is missing updates: oval eval exits 0 when the evaluation worked"
    correct: true
    why: "A true patch definition is a result, not an error; the results file has to be read."
  - text: "An alert every night, because true definitions make oscap exit with 2"
    why: "That is xccdf eval's behavior for failed rules; oval eval exits 0 here."
  - text: "An alert only when the SSH login fails"
    why: "That would be an error, but the job would also miss every real finding."
```

## Part 2 — Reading the results

### Why

"A list of definition ids" isn't something you can act on. You need to know which advisories they are, which packages they cover, and what test made each one true, so that you can check the scanner's reasoning before you ask anyone to patch.

### How

**The test behind one result.** Take ALSA-2025:11537, the `sudo` advisory, and print the comments of its criteria from the OVAL file:

```bash on:scan1
xmllint --xpath "//*[local-name()='definition'][@id='oval:org.almalinux.alsa:def:202511537']//*[local-name()='criterion']/@comment" /opt/pyite/vulndata/org.almalinux.alsa-10.xml
```

`xmllint --xpath` selects parts of an Extensible Markup Language (XML) file: here, the definition with that `id`, then every `criterion` inside it, then its `comment` attribute. `local-name()` ignores the file's XML namespaces.

```text
 comment="AlmaLinux must be installed"
 comment="AlmaLinux 10 is installed"
 comment="sudo is earlier than 0:1.9.15-8.p5.el10_0.2"
 comment="sudo is signed with AlmaLinux OS 10 key (dee5c11cc2a1e572)"
 comment="sudo-python-plugin is earlier than 0:1.9.15-8.p5.el10_0.2"
 comment="sudo-python-plugin is signed with AlmaLinux OS 10 key (dee5c11cc2a1e572)"
```

The definition is true when the server is AlmaLinux 10 and `sudo` (or its Python plugin) is older than the fixed version **and** signed by AlmaLinux. `srv1` has `sudo-1.9.15-8.p5.el10`. Compare it with the fix part by part, as the Red Hat Package Manager (RPM) does: version `1.9.15` is equal, then release `8.p5.el10` is earlier than `8.p5.el10_0.2`. Note the fix keeps the upstream version 1.9.15: that is the backport.

```show
title: "One patch definition evaluated on srv1"
text: "Step through ALSA-2025:11537's criteria as oscap evaluates them on srv1: tests at the leaves, AND and OR above them."
simplifies: "The criteria of definition oval:org.almalinux.alsa:def:202511537 in the image's OVAL file. The top OR's other branch, the 'AlmaLinux must be installed' test, is left out. srv1's sudo version is from Part 2 above."
scene:
  type: tree
  from: "soc-vuln-scan: the image's OVAL file (fetched 2026-12-18), def 202511537"
  nodes:
    - {id: def, label: "advisory ALSA-2025:11537"}
    - {id: all, parent: def, label: "all of these (AND)"}
    - {id: rel, parent: all, label: "AlmaLinux 10 installed"}
    - {id: pkgs, parent: all, label: "either package (OR)"}
    - {id: sudo, parent: pkgs, label: "sudo: both (AND)"}
    - {id: s-old, parent: sudo, label: "earlier than the fix"}
    - {id: s-sig, parent: sudo, label: "signed by AlmaLinux 10"}
    - {id: plug, parent: pkgs, label: "plugin: both (AND)"}
    - {id: p-old, parent: plug, label: "earlier than the fix"}
    - {id: p-sig, parent: plug, label: "signed by AlmaLinux 10"}
simulate:
  - caption: "The definition is an advisory as a test: it is true when the system is missing the update. Its criteria are AND and OR groups with tests at the leaves."
    mark: {def: {text: "sudo, Important", tone: info}}
  - caption: "The release test first: srv1 is AlmaLinux 10, so this leaf is true and the definition applies."
    mark: {rel: {text: "true", tone: ok}}
  - caption: "sudo: srv1 has 1.9.15-8.p5.el10, earlier than the fix 0:1.9.15-8.p5.el10_0.2 (same version, earlier release: a backport). It is signed with the AlmaLinux 10 key, dee5c11cc2a1e572."
    mark: {s-old: {text: "true: 8.p5.el10", tone: bad}, s-sig: {text: "true", tone: ok}, sudo: {text: "true", tone: bad}}
  - caption: "srv1 doesn't have sudo-python-plugin installed, so its branch is false. An OR needs only one true branch."
    mark: {p-old: {text: "false", tone: muted}, p-sig: {text: "false", tone: muted}, plug: {text: "false", tone: muted}, pkgs: {text: "true", tone: bad}}
  - caption: "Both sides of the AND are true, so the definition is true: srv1 is missing ALSA-2025:11537. oscap writes that into srv1-1.xml."
    mark: {all: {text: "true", tone: bad}, def: {text: "true: missing", tone: bad}}
```

**From ids to advisories.** The results file carries every definition it evaluated, with its title and the CVEs it fixes. `oval-findings`, a short script on `scan1` (read it with `cat /usr/local/bin/oval-findings`), prints one line per CVE of each true definition:

```bash on:scan1
oval-findings /srv/scans/srv1-1.xml | head -n 3
oval-findings /srv/scans/srv1-1.xml | cut -f2,3 | sort -u
```

The fields are tab-separated: host, advisory, the advisory's severity, CVE, and the CVSS vector the advisory gives for that CVE (the Common Vulnerability Scoring System, the next lab's subject). `cut -f2,3` keeps the advisory and its severity, and `sort -u` keeps each line once. An example line:

```text
srv1	ALSA-2025:11537	Important	CVE-2025-32463	CVSS:3.1/AV:L/AC:L/PR:L/UI:N/S:U/C:H/I:H/A:H
```

**In the browser.** [Open the scan reports](web:scan1:8000) and click `srv1-1.html`. At the top, **#✕** counts the true definitions (drawn red for patch definitions) and **#✓** the false ones. Below, the system information shows what the scan saw (host name, operating system version, interfaces), and the **OVAL Definition Results** list each definition with its result, class, references and title. The references are the CVEs, the ALSA, and the Red Hat Security Advisory (RHSA) that the ALSA was rebuilt from.

**Predict.** `srv2` runs the same image with the same two old packages, but nobody outside the shop can reach it. Will its list of true definitions differ from `srv1`'s?

**Task 2.** Scan `srv2` the same way, into `/srv/scans/srv2-1.xml` and `/srv/scans/srv2-1.html`:

```bash on:scan1
cd /srv/scans
oscap-ssh root@srv2 22 oval eval --results srv2-1.xml --report srv2-1.html \
  /opt/pyite/vulndata/org.almalinux.alsa-10.xml > srv2-1.txt
```

**Task 3.** Write the advisories that are true on `srv1` into `/root/answers/srv1-true`, one advisory id per line:

```bash on:scan1
oval-findings /srv/scans/srv1-1.xml | cut -f2 | sort -u > /root/answers/srv1-true
cat /root/answers/srv1-true
```

### What happened

Both servers come back with the same list, because they run the same image with the same two old packages. Their difference, one faces the internet and one doesn't, is something no scanner can see; it matters in the next lab.

Count the true definitions straight from the results file, and compare with the report's **#✕**:

```bash on:scan1
grep -o 'definition_id="[^"]*" result="[a-z ]*"' /srv/scans/srv1-1.xml | awk '{print $2}' | sort | uniq -c
```

Every definition in the file has a `result` attribute, so the true and false counts add up to the number of definitions in the OVAL file. Expect some advisories for packages other than `sudo` and `git-core`, and among the `sudo` and `git` advisories, more than one: an old package misses every fix released since. Your counts depend on the day your image fetched the data.

```quiz
question: "The report says srv1 is missing ALSA-2025:11537. A colleague says sudo 1.9.15 is fixed upstream in 1.9.17p1, so srv1 needs sudo 1.9.17p1. What do you answer?"
choices:
  - text: "AlmaLinux fixed it in its own 1.9.15 build, release 8.p5.el10_0.2 or later; that is what the definition tests"
    correct: true
    why: "The fix was backported. The OVAL test compares the whole version with AlmaLinux's fixed build."
  - text: "Right: only an upstream version of 1.9.17p1 or later is fixed"
    why: "That reads upstream's version rule onto a distribution that backports, and would call fixed servers vulnerable."
  - text: "The definition is only true because sudo isn't signed by AlmaLinux"
    why: "srv1's sudo is AlmaLinux's own, signed package; the definition is true because it's older than the fix."
```

## Summary

- A scan for missing updates asks one question per advisory: is a package on this server older than the version that fixed it?
- Upstream version numbers can't answer that on a distribution that backports, so the scanner uses the distribution's own data.
- A patch definition that comes back true means the update is missing.
- An authenticated scan logs in and reads the package database. A scan from outside sees only what services announce.
- You recorded which copy of the data the scan used, because a result means nothing without the date of its data.
- You scanned two servers and traced one finding to the test behind it: the installed release is older than the fixed one.
- A finding isn't an error. The scanner's exit code says nothing about missing updates, so read the results.
- Both servers had the same list. That one of them faces the internet is something no scanner can see.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Advisory | The vendor's notice of a fix, listing the flaws it fixes | Concepts for this lab |
| Backport | A fix put into the old version a distribution ships, changing only the release | Concepts for this lab |
| OVAL | The language AlmaLinux publishes its security tests in | Concepts for this lab |
| Patch definition | One advisory's test: true when a package is older than the fix | Concepts for this lab |
| Authenticated scan | A scan that logs in to the server with an account | Concepts for this lab |
| Data snapshot | The recorded origin, date and checksum of the scan data | Part 1 |
| Results file | The file that keeps every definition's result, not only the true ones | Part 2 |
| Criterion | One test inside a definition, such as a package being earlier than a version | Part 2 |

## Verify

```console
labctl check soc-vuln-scan
```

The **Checks** panel runs the same checks. They compare your results file with a fresh scan of the server, so they work with whatever data your image carries.

## Security lens

- `scan1`'s key logs in to every server as root. Whoever holds it owns the network: keep the scanner's key on the scanner, and on a real site give the scan account only what it needs to read the package database.
- A results file is a list of the updates each server is missing, which is exactly what an attacker would like to read. Keep `/srv/scans` readable by the team only.
- Notice it: `journalctl -u sshd` on `srv1` shows each scan's login from `192.168.1.20`. A login from that key at an odd hour, or from another address, is worth a question.
- Stop the gap: a scan is a snapshot. The next labs act on it; a real team schedules it.

## Further consideration

1. The OVAL file in the image is a day's copy. How old may the data be before a "clean" scan stops meaning anything, and how would you show an auditor which copy you used?
2. An authenticated scan needs an account on every server. What would you lose, and what would you gain, with a network-only scan that never logs in?

## Reference

- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): `oscap oval eval` with `--results`, and `oscap-ssh` scanning a remote machine (Parts 1 and 2).
- [NIST SP 800-40 Rev. 4, Guide to Enterprise Patch Management Planning (April 2022)](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-40r4.pdf), Murugiah Souppaya and Karen Scarfone: authenticated scanning for software inventories (§3.2), unauthenticated scans underreporting (§3.6) (Concepts).
- [oscap-ssh(8)](https://www.mankier.com/8/oscap-ssh): its arguments, user@host, port and the `oscap` command (Part 1).
- [OpenSCAP, utils/oscap-ssh](https://github.com/OpenSCAP/openscap/blob/main/utils/oscap-ssh): the script itself, one master SSH connection over a control socket, a remote temporary directory, the copy, the run, the copy back and the clean-up (Part 1 card).
- [oscap(8)](https://www.mankier.com/8/oscap): `oval eval` and `--report`; return codes (Part 1).
- [AlmaLinux OVAL data](https://repo.almalinux.org/security/oval/): `org.almalinux.alsa-10.xml.bz2`, the source of the image's OVAL file (Parts 1 and 2).
- [AlmaLinux ALSA-2025:11537](https://errata.almalinux.org/10/ALSA-2025-11537.html): the sudo advisory and its fixed packages (Part 2).
- [OVAL Community, OVAL language](https://github.com/OVAL-Community/OVAL): definitions, criteria, `rpminfo` tests and the results' `result` attribute (Part 2).
- [Red Hat, Backporting security fixes](https://access.redhat.com/security/updates/backporting): why the fixed build keeps version 1.9.15 (Part 2).
- [xmllint(1)](https://gnome.pages.gitlab.gnome.org/libxml2/xmllint.html): `--xpath` (Part 2).
- `/opt/pyite/vulndata/SNAPSHOT` and `/usr/local/bin/oval-findings` on `scan1`: the data's origin and dates, and the script that reads the results file (Parts 1 and 2).
