# Finding and ranking vulnerabilities

## Introduction

**The problem.** A **vulnerability** is a flaw in software that an attacker can use to do something they shouldn't: read a file, run a command, become root. New ones are published every day. A security operations analyst has a small team and a few hours a week for patching. So the questions are always the same: which of our servers have which flaws, and which do we fix first?

**Where it came from.** In the 1990s, vendors and tools really did name flaws each in their own way. In January 1999 David Mann and Steven Christey of the MITRE Corporation brought a paper to a workshop at Purdue University, "Towards a Common Enumeration of Vulnerabilities".

Their example was a 1991 flaw in the Network File System (NFS), which lets a computer use another's disks over the network: a server's file handles could be guessed. The X-Force database from the security company ISS called it `nfs-guess`. CyberCop Scanner 2.4 called it "NFS file handle guessing check". Carnegie Mellon's response team filed it in advisory `CA-91.21`, under the title of the patches that fixed it.

Counting was worse. CyberCop had 13 checks for NFS problems, all pointing at the same 6 advisories; a search of X-Force found 20 NFS entries, and another database 4. Was that 13, 6, 20 or 4 flaws? Comparing a scanner's results with an intrusion detection system's alarms, or with a database, meant matching names by hand.

**Their answer was one public list that gives each flaw a single name, owned by no tool, that every tool maps its own names to.** The first public list came in September 1999, with 321 entries. CVE then stood for Common Vulnerability Enumeration; the name has changed, the idea has not.

The first section below steps through the paper's example as a card.

**Where this lesson fits.** This is the last reading of the Detect and respond module, after `soc-reading-asset-inventory`, and the reading behind the `soc-vuln` series: `soc-vuln-scan` finds the missing updates, `soc-vuln-rank` ranks them, `soc-vuln-patch` installs the fixes and `soc-vuln-rescan` proves them. `soc-reading-incident-response` told how the Forum of Incident Response and Security Teams (FIRST) began; here it returns as the keeper of two of the scores.

## Before you start

- `baseline-primer` (cyber-hardening): what the Open Vulnerability and Assessment Language (OVAL) is, and how `oscap` evaluates objects, states and tests. This lesson uses OVAL again, for missing patches instead of settings.
- Basics assumed: what a software package and a package manager are, what root is, and the words confidentiality, integrity and availability.
- No lab runs here. The commands below are the ones you run in `soc-vuln`, on its scanner `scan1`. They are shown with real output from one build of the lab image.

## The problem: thousands of flaws, one afternoon

Vendors and tools once named each flaw their own way. Step through the 1999 example that led to one shared name:

```show
title: One flaw, three names, then one
text: Step through the 1999 paper's NFS example, and what a common name changed.
simplifies: "The paper's other tools and its matching rules (equals, subsumes, intersects) are left out; the CERT entry is shown by its advisory number."
stage:
  nodes:
    flaw: {at: [40, 170], icon: "🐞", label: the NFS file handle flaw}
    iss: {at: [340, 30], kind: server, label: ISS X-Force}
    cybercop: {at: [340, 170], kind: server, label: CyberCop Scanner 2.4}
    cert: {at: [340, 310], kind: server, label: CERT}
    cve: {at: [680, 170], icon: "📋", label: the CVE list}
  links: [flaw-iss, flaw-cybercop, flaw-cert, iss-cve, cybercop-cve, cert-cve]
tables:
  "the guessable NFS file handle flaw":
    columns: [source, its name for the flaw, its NFS count]
    rows: []
simulate:
  - caption: "ISS's X-Force database calls the flaw nfs-guess, and a search for NFS returns 20 entries (Mann and Christey, §2)."
    ports: {iss:flaw: {text: nfs-guess, tone: info}}
    tables: {"the guessable NFS file handle flaw": {set: [[ISS X-Force, nfs-guess, "20 entries"]]}}
  - caption: "CyberCop Scanner 2.4 calls it NFS file handle guessing check, one of 13 NFS checks (Mann and Christey, §2)."
    ports: {cybercop:flaw: {text: guessing check, tone: info}}
    tables: {"the guessable NFS file handle flaw": {set: [[CyberCop Scanner 2.4, "NFS file handle guessing check", "13 checks"]]}}
  - caption: "CERT lists it inside advisory CA-91.21, one of the 6 advisories all 13 CyberCop checks point to. Three sources, three names, three counts (Mann and Christey, §2)."
    ports: {cert:flaw: {text: in CA-91.21, tone: warn}, iss:flaw: {text: nfs-guess, tone: warn}, cybercop:flaw: {text: guessing check, tone: warn}}
    tables: {"the guessable NFS file handle flaw": {set: [[CERT, "inside CA-91.21", "6 advisories"]]}}
  - caption: "The paper's fix: one public name per flaw, which each source maps its own names to. In the end, the first CVE list went public in September 1999 with 321 entries (CVE Program history)."
    send:
      - {from: iss, to: cve, label: maps to, color: "#2b8a3e"}
      - {from: cybercop, to: cve, label: maps to, color: "#2b8a3e"}
      - {from: cert, to: cve, label: maps to, color: "#2b8a3e"}
    ports: {cve:cybercop: {text: 321 entries, tone: ok}}
    tables: {"the guessable NFS file handle flaw": {set: [[the CVE list, one shared name, "321 entries (Sep 1999)"]]}}
```

Answering takes four pieces of information, and each comes from a different place:

```mermaid
flowchart TD
  A["the flaw: a CVE record"] --> B["the fix: the vendor's advisory"]
  B --> C["is it on this server? the scan, with OVAL data"]
  C --> D["how bad? CVSS severity"]
  D --> E["is it being used? KEV, EPSS"]
  E --> F["how exposed is the server? your own knowledge"]
  F --> G["the ranked list: patch in this order"]
```

Each abbreviation in the diagram is explained in its own section. This lesson takes them one at a time, with two real flaws that the `soc-vuln` labs find on their servers: one in `sudo`, one in `git`.

## A CVE record: one name for one flaw

If every vendor and every security tool named flaws its own way, nobody could tell whether two reports meant the same bug. **Common Vulnerabilities and Exposures (CVE)** solves that with one public identifier per flaw: `CVE-` + the year + a number, such as `CVE-2025-32463`.

In the 1990s that opening "if" was real. In 1999 two researchers at the MITRE Corporation showed one flaw carrying three names in three sources, and proposed one public list that every tool maps its own names to (the Introduction tells the story).

A **CVE Numbering Authority (CNA)** assigns the number and writes the record. CNAs are software vendors, open-source projects and research organizations. The `git` flaw's record comes from GitHub's CNA; the `sudo` flaw's from MITRE's. A record holds a short description, the affected versions, references, and often a weakness type and a severity score. The weakness type comes from the **Common Weakness Enumeration (CWE)**, a catalog of kinds of mistakes, such as CWE-829, "inclusion of functionality from untrusted control sphere".

Here is the record for the `sudo` flaw, as the CVE program's own service returns it (trimmed):

```text
CVE-2025-32463   (CNA: mitre, published 2025-06-30)
description:  Sudo before 1.9.17p1 allows local users to obtain root access because
              /etc/nsswitch.conf from a user-controlled directory is used with the --chroot option.
metrics:      cvssV3_1  baseScore 9.3  CRITICAL  CVSS:3.1/AV:L/AC:L/PR:N/UI:N/S:C/C:H/I:H/A:H
```

Read it in order. `sudo` lets a permitted user run a command as root. Its `--chroot` option runs the command with a different root directory. Before 1.9.17p1, `sudo` read the name-service configuration from inside that directory, which the user controls, so a local user could make `sudo` load code of their choosing as root. The `sudo` project's own advisory says versions 1.9.14 to 1.9.17 are affected and 1.9.17p1 fixes it. The last line is a severity score, which a later section takes apart.

A CVE record says what the flaw is. It doesn't say which packages on *your* operating system (OS) carry it, or which update fixes it. That is the vendor's job.

```show
title: "Reading the sudo flaw's CVE record"
text: "Step through what CVE-2025-32463's record holds, and the one thing it doesn't."
simplifies: "The record is trimmed to the fields quoted above; its references and weakness type are left out. The affected versions are the sudo project's advisory."
scene:
  type: tree
  from: "CVE Services API record CVE-2025-32463 (trimmed, as quoted above); sudo.ws chroot advisory"
  nodes:
    - {id: id, label: "CVE-2025-32463"}
    - {id: cna, parent: id, label: "CNA: mitre", hidden: true}
    - {id: pub, parent: id, label: "published 2025-06-30", hidden: true}
    - {id: desc, parent: id, label: "local root via --chroot", hidden: true}
    - {id: aff, parent: id, label: "affected: 1.9.14–1.9.17", hidden: true}
    - {id: fix, parent: id, label: "fixed in 1.9.17p1", hidden: true}
    - {id: score, parent: id, label: "CVSS 3.1: 9.3 CRITICAL", hidden: true}
    - {id: os, parent: id, label: "your OS's package?", hidden: true}
simulate:
  - caption: "One public name for one flaw: CVE-, the year, and a number. Every tool and vendor can now tell that two reports mean the same bug."
    mark: {id: {text: "one flaw", tone: info}}
  - caption: "A CVE Numbering Authority (CNA) assigned the number and wrote the record. For the sudo flaw that is MITRE's CNA, and it was published on 2025-06-30."
    add: [cna, pub]
  - caption: "The description: before 1.9.17p1, sudo used /etc/nsswitch.conf from a user-controlled directory with --chroot, so a local user could get root."
    add: [desc]
    mark: {desc: {text: "local user → root", tone: bad}}
  - caption: "The sudo project's own advisory gives the range: 1.9.14 to 1.9.17 are affected, and 1.9.17p1 fixes it."
    add: [aff, fix]
  - caption: "The record carries a severity score with its vector: 9.3, Critical. A later section takes the vector apart."
    add: [score]
    mark: {score: {text: "read the vector", tone: warn}}
  - caption: "What the record doesn't say: which package on your operating system carries the flaw, or which update fixes it. That is the vendor's job, in its advisory."
    add: [os]
    mark: {os: {text: "see the advisory", tone: muted}}
```

## An advisory: the vendor's fix, for many CVEs at once

A Linux distribution doesn't ship upstream `sudo`. It ships its own package, built from upstream's source plus its own changes. When a flaw is found, the distribution publishes an **advisory**: which of its packages are affected, which CVEs the update fixes, and the package versions that contain the fix.

AlmaLinux is rebuilt from the sources of Red Hat Enterprise Linux (RHEL). Red Hat publishes a Red Hat Security Advisory (RHSA), and AlmaLinux publishes the matching AlmaLinux Security Advisory (ALSA), usually with the same number. The `sudo` fix is RHSA-2025:11537 and ALSA-2025:11537.

One advisory often fixes many CVEs, because the vendor ships one updated package for all the flaws found in it since the last update. ALSA-2025:11537 fixes two `sudo` CVEs. ALSA-2025:11533, the `git` update, fixes seven, CVE-2025-48384 among them. You patch by advisory (one package update), but you rank by CVE (each flaw has its own severity and its own exploitation history).

```show
title: "One advisory, many CVEs"
text: "Step through ALSA-2025:11533 as the OVAL file in this module's scanner image holds it: one advisory, seven CVEs, one set of packages."
simplifies: "Read from definition 202511533 in the pinned image's OVAL file; the advisory's 15 git packages are shown as git and git-core, and its severities are the file's own."
scene:
  type: tree
  from: "pyite/linux-el OVAL file (AlmaLinux, fetched 2026-12-18), definition 202511533"
  nodes:
    - {id: alsa, label: "advisory ALSA-2025:11533"}
    - {id: rhsa, parent: alsa, label: "source: RHSA-2025:11533"}
    - {id: cves, parent: alsa, label: "7 flaws (CVEs)"}
    - {id: c1, parent: cves, label: "CVE-2024-50349", hidden: true}
    - {id: c2, parent: cves, label: "CVE-2024-52006", hidden: true}
    - {id: c3, parent: cves, label: "CVE-2025-27613", hidden: true}
    - {id: c4, parent: cves, label: "CVE-2025-27614", hidden: true}
    - {id: c5, parent: cves, label: "CVE-2025-46835", hidden: true}
    - {id: c6, parent: cves, label: "CVE-2025-48384", hidden: true}
    - {id: c7, parent: cves, label: "CVE-2025-48385", hidden: true}
    - {id: pkgs, parent: alsa, label: "fixed in 2.47.3-1.el10_0", hidden: true}
    - {id: git, parent: pkgs, label: "git", hidden: true}
    - {id: core, parent: pkgs, label: "git-core (on srv1)", hidden: true}
simulate:
  - caption: "The advisory names the Red Hat advisory it was rebuilt from, with the same number: AlmaLinux rebuilds Red Hat's sources and signs the packages with its own key."
    mark: {alsa: {text: "git, Important", tone: info}, rhsa: {text: same sources, tone: muted}}
  - caption: "It lists seven CVEs (Common Vulnerabilities and Exposures records): seven flaws in git, each with its own record and its own score."
    add: [c1, c2, c3, c4, c5, c6, c7]
  - caption: "The file rates each CVE: two Low, two Moderate, three Important. CVE-2025-48384 is also on CISA's list of flaws known to be exploited (KEV), added 2025-08-25."
    mark: {c1: {text: Low, tone: muted}, c2: {text: Low, tone: muted}, c3: {text: Moderate, tone: warn}, c4: {text: Moderate, tone: warn}, c5: {text: Low, tone: muted}, c6: {text: "Important, KEV", tone: bad}, c7: {text: Important, tone: bad}}
  - caption: "One fixed version closes all seven. One upgrade of git-core on srv1 is the whole fix: you patch by advisory, and rank by CVE."
    add: [pkgs, git, core]
    mark: {core: {text: one update, tone: ok}}
```

## Backports: why the version number lies

The `sudo` advisory says AlmaLinux 10's fix is in `sudo-1.9.15-8.p5.el10_0.2`. Compare that with the `sudo` project: fixed in 1.9.17p1, and 1.9.14 to 1.9.17 affected. By upstream's numbers, 1.9.15 is vulnerable. On AlmaLinux 10 it isn't.

The reason is **backporting**. Red Hat describes it as taking the fix for a flaw from the newest upstream version and applying it to the older version that the distribution ships. A stable distribution keeps a version for years, because a jump to a new version can change behavior that people depend on. So the upstream version stays at 1.9.15, and the fix shows only in the part after the dash, the **release**: `8.p5.el10_0.2`.

RPM's design shows the same split. *Maximum RPM*, Red Hat's book on the package manager, explains that RPM is designed to use the sources as they come from the application's developer, called **pristine sources**, with the packager's changes remaining separate, in a distinct collection of patches ([Maximum RPM, ch. 9](http://ftp.rpm.org/max-rpm/ch-rpm-philosophy.html)).

The book doesn't discuss backporting, but a backported fix fits that layout: one more patch beside the same upstream source. The upstream version in the package name stays the same because the source it names hasn't changed; only the release, the part after the dash, moves.

Now picture a scanner that knows only upstream's rule, "1.9.14 to 1.9.17 are affected". It reports the fixed AlmaLinux package as vulnerable, for ever. Multiply that by every package on a server, and real findings drown in false ones.

```show
title: "Two scanners, one fixed server"
text: "Step through a version-matching scanner and a distribution-aware one reading the same patched sudo."
simplifies: "Two rules stand for the thousands each scanner holds. The package is sudo-1.9.15-8.p5.el10_0.2, AlmaLinux's fixed build."
stage:
  nodes:
    pkg: {at: [250, 40], kind: server, label: "srv1: fixed sudo"}
    up: {at: [60, 220], icon: "🔢", label: "version matcher"}
    oval: {at: [440, 220], icon: "📐", label: "distribution's OVAL"}
  links:
    - pkg-up
    - pkg-oval
tables:
  "verdicts":
    columns: [scanner, "rule it applies", verdict]
    rows: []
simulate:
  - caption: "Both scanners read the installed package from srv1's package database: name sudo, version 1.9.15, release 8.p5.el10_0.2."
    send: [{from: pkg, to: up, label: "1.9.15", color: "#1c7ed6"}, {from: pkg, to: oval, label: "1.9.15-8.p5.el10_0.2", color: "#1c7ed6", at: 0.3}]
  - caption: "The version matcher knows upstream's rule: 1.9.14 to 1.9.17 are affected. 1.9.15 is in that range, so it reports the flaw. It can't see the backported fix in the release."
    ports: {up:pkg: {text: "vulnerable", tone: bad}}
    tables: {"verdicts": {set: [["version matcher", "1.9.14 ≤ v ≤ 1.9.17", "vulnerable (false)"]]}}
  - caption: "The OVAL definition is the distribution's own: vulnerable only if sudo is earlier than 1.9.15-8.p5.el10_0.2 and signed with AlmaLinux's key. It isn't earlier, so the test is false."
    ports: {oval:pkg: {text: "fixed", tone: ok}}
    tables: {"verdicts": {set: [["AlmaLinux OVAL", "< 1.9.15-8.p5.el10_0.2", "not vulnerable"]]}}
  - caption: "Same server, same package, opposite answers. Only the scanner using the distribution's data is right, and that is why soc-vuln scans with AlmaLinux's OVAL file."
```

How large is the noise? In a trial for this module on 17 December 2026, the open-source scanner Grype 0.124.0, which matches packages against several public databases, reported 15,707 matches on the same AlmaLinux 10 image the labs use, and its database took 4.0 GB unpacked. The OVAL scan of the same image reports a short list of advisories, each one a real missing update. Grype has its uses; the point is that on a backporting distribution, the distribution's own data is what tells you whether a fix is installed.

## OVAL patch definitions: the test behind "missing update"

AlmaLinux publishes its advisories as an OVAL file, one **patch definition** per advisory. Lesson `baseline-primer` showed OVAL's objects, states and tests for settings; a patch definition uses the same parts to ask about packages. Its criteria for ALSA-2025:11537, as `xmllint` prints them in `soc-vuln-scan`:

```text
comment="AlmaLinux must be installed"
comment="AlmaLinux 10 is installed"
comment="sudo is earlier than 0:1.9.15-8.p5.el10_0.2"
comment="sudo is signed with AlmaLinux OS 10 key (dee5c11cc2a1e572)"
comment="sudo-python-plugin is earlier than 0:1.9.15-8.p5.el10_0.2"
comment="sudo-python-plugin is signed with AlmaLinux OS 10 key (dee5c11cc2a1e572)"
```

Read the core of it: the server is AlmaLinux 10, **and** (`sudo` is earlier than the fixed version **and** signed by AlmaLinux) **or** (the same for the `sudo-python-plugin` package). "Earlier than" compares the whole version the way the Red Hat Package Manager (RPM) does: epoch (`0:`), version, then release. The signature test means only packages AlmaLinux built are judged by AlmaLinux's data.

The verdicts mean the opposite of a baseline scan's:

| Result | For a patch definition |
|---|---|
| `true` | the server has a package older than the fix: the update is **missing** |
| `false` | the fix is installed, or the package isn't |

A scan like this, run with an account on the server, is an **authenticated** scan: it reads the package database directly. A network scan from outside can only see what a service tells it, such as a banner with a version, and a banner can't show a backported release. `soc-vuln` logs in over Secure Shell (SSH) from its scanner with `oscap-ssh`, which copies the OVAL file to the server, runs `oscap` there and copies the results back.

The OVAL file changes every day as advisories are published. The lab image stores the copy it fetched when it was built, and a file beside it says which one. You read it like this in `soc-vuln-scan`:

```bash on:scan1
cat /opt/pyite/vulndata/SNAPSHOT
```

```text
oval: https://repo.almalinux.org/security/oval/org.almalinux.alsa-10.xml.bz2
oval_sha256: 17086bc4a705c4fab5eea33a0b48bd916ac9afa45b4a8fcef1d4cf499a11a748
oval_fetched: 2026-12-18T03:37:04Z
oval_generated: 2026-12-17T16:31:27
kev: https://github.com/cisagov/kev-data/blob/abd6ec49e5b0d3685a0a54ecca02c8dc8731c9d2/known_exploited_vulnerabilities.json
kev_catalog: 2026.12.17
```

| Line | What it tells you |
|---|---|
| `oval` | where the OVAL file came from: AlmaLinux's public security data |
| `oval_sha256` | the file's SHA-256 checksum, so two images can be compared |
| `oval_fetched`, `oval_generated` | when the image fetched it, and when AlmaLinux generated it |
| `kev`, `kev_catalog` | the KEV list's fixed copy (a later section), and its catalog version |

Your image may carry a newer OVAL file than this example, so your scans may list more or fewer advisories than anyone else's. That is real: the same server gets a different answer on a different day, because new flaws keep being published. What you can compare is the method.

```show
title: "The test behind one missing update"
text: "Step through ALSA-2025:11537's patch definition, criterion by criterion, and what its verdict means."
simplifies: "The criteria are the six comments quoted above, arranged as AND and OR; the definition's ids and the RPM comparison rules are left out."
scene:
  type: tree
  from: "ALSA-2025:11537 in the image's AlmaLinux OVAL file, as xmllint prints it in soc-vuln-scan"
  nodes:
    - {id: def, label: "ALSA-2025:11537"}
    - {id: os, parent: def, label: "AlmaLinux 10 installed", hidden: true}
    - {id: either, parent: def, label: "OR: either package", hidden: true}
    - {id: sudo, parent: either, label: "sudo: both must hold", hidden: true}
    - {id: s1, parent: sudo, label: "< 0:1.9.15-8.p5.el10_0.2", hidden: true}
    - {id: s2, parent: sudo, label: "signed: AlmaLinux 10 key", hidden: true}
    - {id: py, parent: either, label: "sudo-python-plugin: same", hidden: true}
simulate:
  - caption: "AlmaLinux publishes one patch definition per advisory. It asks a question about packages with the same OVAL parts a baseline scan uses for settings."
    mark: {def: {text: "patch definition", tone: info}}
  - caption: "First, the server must be AlmaLinux, and AlmaLinux 10."
    add: [os]
  - caption: "And either package must match: sudo, or the same test for sudo-python-plugin."
    add: [either, sudo, py]
  - caption: "For sudo, both must hold: it is earlier than the fixed 0:1.9.15-8.p5.el10_0.2, compared as RPM does (epoch, version, then release), and it is signed with AlmaLinux's key, so only AlmaLinux's own builds are judged."
    add: [s1, s2]
    mark: {s1: {text: "older than the fix?", tone: warn}, s2: {text: "AlmaLinux's build?", tone: info}}
  - caption: "The verdict means the opposite of a baseline scan's. true: the server has a package older than the fix, so the update is missing. false: the fix is installed, or the package isn't. soc-vuln runs it logged in, with oscap-ssh, so it reads the package database itself."
    mark: {def: {text: "true = update missing", tone: bad}}
```

## CVSS: reading a severity vector

The **Common Vulnerability Scoring System (CVSS)** describes how bad a flaw is with a few questions about it, and turns the answers into a score from 0.0 to 10.0. The Forum of Incident Response and Security Teams (FIRST) owns it. Version 3.1 is the one AlmaLinux's data carries; version 4.0 is newer.

It was created for the same reason as CVE: without a common system, every security team was solving the same problem separately (the fold below has its history).

<details class="deeper"><summary>Going deeper: where CVSS came from</summary>

CVSS began with the same complaint as CVE: everyone was solving the same problem separately.

When the US National Infrastructure Advisory Council (NIAC) chose FIRST as the custodian of the new scoring system, FIRST wrote that the lack of a common scoring system had security teams worldwide solving the same problems with little or no coordination ([FIRST: CVSS v1](https://www.first.org/cvss/v1/)). Version 2 followed on 20 June 2007, after more than a dozen members of FIRST's CVSS Special Interest Group (SIG) spent 2006 and 2007 testing and re-testing hundreds of real vulnerabilities against version 1 ([FIRST: CVSS v2](https://www.first.org/cvss/v2/)). Version 4.0 was first released in November 2023 ([FIRST: CVSS](https://www.first.org/cvss/)).

</details>

The answers travel as a **vector**, a short string. Here is the vector Red Hat gives the `sudo` flaw, which you find in AlmaLinux's OVAL data:

```text
CVSS:3.1/AV:L/AC:L/PR:L/UI:N/S:U/C:H/I:H/A:H
```

| Metric | Question it answers | Here |
|---|---|---|
| AV, Attack Vector | from how far away can the attacker strike? Network, Adjacent, Local, Physical | `L` local: they need a session on the server |
| AC, Attack Complexity | do conditions outside the attacker's control have to line up? | `L` low: no |
| PR, Privileges Required | which account must they already have? None, Low, High | `L` low: an ordinary user |
| UI, User Interaction | must someone else do something, such as open a file? | `N` none |
| S, Scope | does the harm reach beyond the vulnerable component's own security authority? | `U` unchanged |
| C, I, A | impact on Confidentiality, Integrity and Availability: High, Low, None | all `H`: root can read, change and stop anything |

The first four describe how easy the attack is (**exploitability**); the last three describe what it does (**impact**). Scope says whether the impact counts beyond the flawed component.

### The base score, by hand

FIRST's specification gives the equations (§7.1) and a number for each value (§7.4, Table 16). For this vector:

| Value | Number |
|---|---|
| AV:L | 0.55 |
| AC:L | 0.77 |
| PR:L (scope unchanged) | 0.62 |
| UI:N | 0.85 |
| C:H, I:H, A:H | 0.56 each |

$$\text{ISS} = 1 - (1-0.56)^3 = 1 - 0.085184 = 0.914816$$

$$\text{Impact} = 6.42 \times 0.914816 = 5.873$$

$$\text{Exploitability} = 8.22 \times 0.55 \times 0.77 \times 0.62 \times 0.85 = 1.835$$

With scope unchanged, the base score is the sum, rounded **up** to one decimal: $5.873 + 1.835 = 7.708$, so **7.8**. ISS is the Impact Sub-Score. When scope is changed, Impact uses a different formula and the sum is multiplied by 1.08; you work one of those in `soc-vuln-rank`. The `cvss` library on `scan1` gives the same answer:

```bash on:scan1
cvss_calculator -n -v CVSS:3.1/AV:L/AC:L/PR:L/UI:N/S:U/C:H/I:H/A:H
```

`-v` takes the vector, and `-n` prints without colors. The first line of the output is `Base Score: 7.8 (High)`.

### Ratings, and two scores for one flaw

The specification's Table 14 maps a score to a rating: None 0.0, Low 0.1–3.9, Medium 4.0–6.9, High 7.0–8.9, Critical 9.0–10.0. FIRST says the ratings are optional, and offered to help organizations prioritize.

The CNA scored the same flaw `AV:L/AC:L/PR:N/UI:N/S:C/C:H/I:H/A:H`, 9.3 Critical, where Red Hat has 7.8 High. Red Hat explains why vendors' scores differ. Open-source software is scored for the version a vendor ships and how it ships it, while a database such as the National Vulnerability Database (NVD) gives one score per CVE. Neither number is wrong. They answer for different builds, so read the vector, not just the number.

Read the vector for a second reason: the number in a record can disagree with its own vector. The git flaw's CNA record states a base score of 8.1 for `CVSS:3.1/AV:N/AC:H/PR:L/UI:R/S:C/C:H/I:H/A:H`. FIRST's base equations give that vector 8.0, and so does the `cvss` library; the library's *environmental* score for the same vector, a different equation in §7.3, comes to 8.1. When the number and the vector disagree, compute from the vector.

<details class="deeper"><summary>Going deeper: CVSS v4.0</summary>

Version 4.0 (FIRST, 2023) keeps the idea and changes the questions. It adds Attack Requirements (AT), splits impact into the **vulnerable system** (VC, VI, VA) and **subsequent systems** (SC, SI, SA) in place of Scope, and asks for a name that says which metrics went in: CVSS-B for base metrics only, CVSS-BT with threat metrics, CVSS-BTE with environmental ones too.

The score no longer comes from a formula like v3.1's. Experts ranked groups of vectors, called MacroVectors, and a vector's score is looked up and interpolated within its group. The specification's own example, `CVSS:4.0/AV:N/AC:L/AT:N/PR:H/UI:N/VC:L/VI:L/VA:N/SC:N/SI:N/SA:N`, scores 5.1 Medium with `cvss_calculator -4 -n -v …` on `scan1`. AlmaLinux's OVAL data carries v3.1 vectors only, so the labs use v3.1.

</details>

### Severity is not risk

A base score describes the flaw. It doesn't know whether the flaw is being used by attackers, or whether the vulnerable server is on the internet or locked in a lab. FIRST's user guide says CVSS measures **severity, not risk**, and should not be used alone to assess risk. Version 4.0 asks consumers to add threat and environmental metrics for that reason. The next two sections are the information a base score can't hold.

```show
title: "Red Hat's vector for the sudo flaw, metric by metric"
text: "Step through CVSS:3.1/AV:L/AC:L/PR:L/UI:N/S:U/C:H/I:H/A:H from its letters to its base score."
simplifies: "The numbers are the specification's Table 16 values and the sums worked above; the scope-changed formula is left out."
scene: {type: table, from: "FIRST CVSS v3.1 specification §7.1, Tables 14 and 16; cvss 3.6 on scan1 (this lesson)"}
tables:
  "the vector":
    columns: [metric, value, number]
    rows: []
simulate:
  - caption: "Attack Vector L, local: the attacker needs a session on the server. Its number is 0.55."
    tables: {"the vector": {set: [["AV", "L: local", "0.55"]]}}
  - caption: "Attack Complexity L: nothing outside the attacker's control must line up. Privileges Required L: an ordinary user's account. User Interaction N: nobody else has to do anything."
    tables: {"the vector": {set: [["AC", "L: low", "0.77"], ["PR", "L: ordinary user", "0.62"], ["UI", "N: none", "0.85"]]}}
  - caption: "Scope U, unchanged: the harm stays within the vulnerable component's own security authority. So the score uses the scope-unchanged formulas."
    tables: {"the vector": {set: [["S", "U: unchanged", ""]]}}
  - caption: "Confidentiality, Integrity and Availability are all High: root can read, change and stop anything."
    tables: {"the vector": {set: [["C, I, A", "H, H, H", "0.56 each"]]}}
    mark: {"the vector": {"C, I, A": bad}}
  - caption: "The first four make exploitability: 8.22 × 0.55 × 0.77 × 0.62 × 0.85 = 1.835. The last three make impact: 6.42 × 0.914816 = 5.873."
    tables: {"the vector": {set: [["exploitability", "AV, AC, PR, UI", "1.835"], ["impact", "C, I, A", "5.873"]]}}
  - caption: "With scope unchanged, the base score is the sum rounded up to one decimal: 7.708 becomes 7.8, High in Table 14. The cvss library on scan1 gives the same."
    tables: {"the vector": {set: [["base score", "rounded up", "7.8 High"]]}}
    mark: {"the vector": {"base score": warn}}
  - caption: "The CNA scored the same flaw PR:N and S:C, 9.3 Critical, for a different build. Neither is wrong, so read the vector, not just the number. And it is severity, not risk."
    tables: {"the vector": {set: [["CNA's score", "PR:N, S:C", "9.3 Critical"]]}}
    mark: {"the vector": {"CNA's score": info}}
```

## Is anyone using it? KEV and EPSS

Most published flaws are never used in an attack. A few are used widely. The Cybersecurity and Infrastructure Security Agency (CISA) keeps the **Known Exploited Vulnerabilities (KEV)** catalog, a list of flaws with evidence of real attacks. A flaw is added when three criteria hold:

1. it has a CVE identifier;
2. there is reliable evidence that it has been actively exploited in the wild;
3. there is a clear remediation action, such as a vendor's update.

Both lab flaws are listed. In the copy of the catalog the lab image carries (catalog version 2026.12.17, 1853 entries), the `sudo` entry reads, trimmed:

```text
"cveID": "CVE-2025-32463",
"vulnerabilityName": "Sudo Inclusion of Functionality from Untrusted Control Sphere Vulnerability",
"dateAdded": "2025-09-29",
"dueDate": "2025-10-20",
"knownRansomwareCampaignUse": "Unknown",
"forensicTriage": "No",
```

`dateAdded` is when CISA listed it, and `dueDate` is the deadline it set for US federal civilian agencies. CVE-2025-48384, the `git` flaw, was added on 2025-08-25 with a due date of 2025-09-15.

In June 2026 CISA's Binding Operational Directive (BOD) 26-04 replaced the older BOD 22-01 and kept the KEV criteria. Its Table 1 sets the deadline from four answers: is the asset exposed to the internet, is the flaw on KEV, can an attacker automate the attack, and does it give total or partial control?

An exposed asset with a KEV flaw that gives total control gets 3 days and "forensic triage": checking whether it was already compromised. An unexposed asset with a non-KEV, non-automatable flaw gets fixed at its next scheduled upgrade. The directive binds federal agencies; for everyone else it is a well-argued default.

Why a list of exploited flaws at all? CISA set the catalog up on 3 November 2021 with BOD 22-01, and its explanation is a criticism of sorting by score alone ([CISA: BOD 22-01](https://www.cisa.gov/news-events/directives/bod-22-01-reducing-significant-risk-known-exploited-vulnerabilities)):

- A CVSS base score doesn't account for whether a flaw is actually being used.
- Based on vulnerability data back to 2019, less than 4% of known vulnerabilities had been used by attackers in the wild.
- Some of the most damaging attacks chained flaws rated "high", "medium" or even "low", using a low-scored one for a foothold and the next to gain privilege.

So BOD 22-01 shifted agencies' attention to the flaws that are active threats.

The **Exploit Prediction Scoring System (EPSS)**, also from FIRST, looks ahead instead of back: a daily probability, from 0 to 1, that a published CVE will be exploited in the next 30 days. It suits the many flaws not on KEV, where you still have to choose. The labs don't use EPSS, because the lab image carries no copy of its data; look scores up on FIRST's site.

EPSS's small numbers are honest, not timid. FIRST notes that the KEV catalog lists roughly 0.5% of published CVEs, and that in any 30-day window exploitation activity is observed for roughly 2.5 to 3% of them, so a probability of 0.05 already ranks among the top tenth.

FIRST also warns that EPSS is not a complete risk score: it knows nothing about your environment or the damage a flaw would do ([FIRST: EPSS FAQ](https://www.first.org/epss/faq)).

<details class="deeper"><summary>Going deeper: where EPSS came from</summary>

EPSS came out of research. Its authors, Jacobs, Romanosky, Edwards, Roytman and Adjerid, presented it at the Workshop on the Economics of Information Security in June 2019, and the first version was developed in 2018 and 2019 ([FIRST: EPSS research](https://www.first.org/epss/research)).

</details>

```show
title: "Is the sudo flaw being used? Reading KEV"
text: "Step through CISA's three criteria for CVE-2025-32463, its catalog entry, and what BOD 26-04 makes of it."
simplifies: "Two of the catalog's 1853 entries, and two of BOD 26-04 Table 1's cases as this lesson words them; EPSS has no data in the lab image."
scene: {type: table, from: "cisagov/kev-data at abd6ec49, catalog 2026.12.17 (the lab image's copy); CISA BOD 26-04"}
tables:
  "KEV's three criteria":
    columns: [criterion, CVE-2025-32463]
    rows: []
  "catalog entries":
    columns: [CVE, flaw, dateAdded, dueDate]
    rows: []
  "BOD 26-04, two cases":
    columns: [exposed, on KEV, also, deadline]
    rows: []
simulate:
  - caption: "A flaw goes on the Known Exploited Vulnerabilities (KEV) catalog only when three things hold. First, it has a CVE identifier."
    tables: {"KEV's three criteria": {set: [["has a CVE id", "yes: CVE-2025-32463"]]}}
  - caption: "Second, reliable evidence that it has been actively exploited in the wild. Third, a clear remediation action, such as a vendor's update."
    tables: {"KEV's three criteria": {set: [["exploited in the wild", "yes: CISA has evidence"], ["clear remediation", "yes: ALSA-2025:11537"]]}}
    mark: {"KEV's three criteria": {"exploited in the wild": bad}}
  - caption: "So it is listed. dateAdded is when CISA listed it; dueDate is the deadline for US federal civilian agencies. The git flaw is listed too."
    tables: {"catalog entries": {set: [["CVE-2025-32463", sudo, "2025-09-29", "2025-10-20"], ["CVE-2025-48384", git, "2025-08-25", "2025-09-15"]]}}
    mark: {"catalog entries": {"CVE-2025-32463": bad, "CVE-2025-48384": bad}}
  - caption: "BOD 26-04 sets the deadline from four answers. An exposed asset with a KEV flaw that gives total control gets 3 days, and forensic triage: checking whether it was already compromised."
    tables: {"BOD 26-04, two cases": {set: [["yes", "yes", "total control", "3 days + forensic triage"]]}}
    mark: {"BOD 26-04, two cases": {"yes": bad}}
  - caption: "An unexposed asset with a flaw that is not on KEV and not automatable waits for its next scheduled upgrade. The directive binds federal agencies; for everyone else it is a well-argued default."
    tables: {"BOD 26-04, two cases": {set: [["no", "no", "not automatable", "next scheduled upgrade"]]}}
    mark: {"BOD 26-04, two cases": {"no": ok}}
  - caption: "KEV looks back. EPSS, from FIRST, looks ahead: a daily probability that a CVE is exploited in the next 30 days, for the many flaws not on KEV. The labs don't use it, so look scores up on FIRST's site."
```

## Putting it together: a ranking with exposure

A ranking is a sort order you can defend. `soc-vuln-rank` uses this one, for each server and advisory:

1. **Known exploitation first**: an advisory with a CVE on KEV comes before any without.
2. **Then exposure**: `srv1` takes connections from the internet, so its findings come before the same findings on `srv2`, which only the server network can reach.
3. **Then the base score**, highest first.

The card shows the order changing as each column is added. The scores are the ones the `soc-vuln` servers' advisories carry.

```show
title: "Ranking three findings, one column at a time"
text: "Step through sorting by score alone, then adding KEV, then exposure. The rows are from one build of the image (Dec 21): yours come from the OVAL file your image fetched, so other advisories may appear."
simplifies: "Three of the 30 rows of soc-vuln-rank's ranking.csv from a throwaway run (Dec 21). The 8.8 is srv2's highest-scoring advisory without a KEV listing; srv2's copies of the KEV advisories are left out."
scene: {type: table, from: "throwaway run of soc-vuln-rank (Dec 21): ranking.csv on scan1"}
tables:
  "ranked list":
    columns: [rank, finding, score, "exploited? (KEV)", exposure]
    rows:
      - ["1", "srv2 ALSA-2026:104819", "8.8", "", ""]
      - ["2", "srv1 git ALSA-2025:11533", "8.0", "", ""]
      - ["3", "srv1 sudo ALSA-2025:11537", "7.8", "", ""]
simulate:
  - caption: "By score alone, ALSA-2026:104819 on srv2 comes first: 8.8 beats 8.0 and 7.8. Nothing says anyone is using it."
    mark: {"ranked list": {"1": {score: warn}}}
  - caption: "Join with CISA's Known Exploited Vulnerabilities (KEV) list: CVE-2025-48384 (git) and CVE-2025-32463 (sudo) are being exploited. Known exploitation outranks a higher score, so both srv1 findings move up."
    tables: {"ranked list": {set: [["1", "srv1 git ALSA-2025:11533", "8.0", "yes", ""], ["2", "srv1 sudo ALSA-2025:11537", "7.8", "yes", ""], ["3", "srv2 ALSA-2026:104819", "8.8", "no", ""]]}}
    mark: {"ranked list": {"1": {"exploited? (KEV)": bad}, "2": {"exploited? (KEV)": bad}}}
  - caption: "Add exposure: srv1 is internet-facing and srv2 internal. Within the KEV findings, srv1 comes first; srv2's own copies of the KEV advisories rank right after them."
    tables: {"ranked list": {set: [["1", "srv1 git ALSA-2025:11533", "8.0", "yes", "internet"], ["2", "srv1 sudo ALSA-2025:11537", "7.8", "yes", "internet"], ["3", "srv2 ALSA-2026:104819", "8.8", "no", "internal"]]}}
  - caption: "The result: the highest score is last of the three. You patch the two exploited flaws on the internet-facing server first, and can say why in one sentence each."
    mark: {"ranked list": {"1": ok, "2": ok}}
```

Note what exposure does to the `sudo` flaw. It needs a local account (`AV:L`), so on a web server it matters most once an attacker already has a foothold, for example through the web application. That is exactly the chain a known-exploited local root flaw completes, and why "local" doesn't mean "later".

<details class="deeper"><summary>Going deeper: SSVC, a decision tree instead of a number</summary>

CISA's Stakeholder-Specific Vulnerability Categorization (SSVC) replaces the sort with a decision tree. CISA's tree takes five values: exploitation status, technical impact, automatability, mission prevalence and public well-being impact. It ends in one of four decisions:

| Decision | What CISA recommends |
|---|---|
| Track | remediate within standard update timelines |
| Track* | the same, with closer monitoring for changes |
| Attend | supervisors involved; remediate sooner than standard timelines |
| Act | supervisors and leadership involved; remediate as soon as possible |

CISA publishes its own SSVC values in the CVE records it enriches. For both lab flaws, the record shows exploitation "active", automatable "no" and technical impact "total". The last two depend on the organization, which is the point: the same flaw can be Act for a hospital and Track for a test lab.

SSVC came from Carnegie Mellon's Software Engineering Institute (SEI), which created it with CISA in 2019 to weigh exploitation status, safety impact and how widespread the product is in one system. In 2020 CISA worked with the SEI on its own tree, built for US government and critical infrastructure needs; organizations with other missions can pick other trees from the SEI's white paper ([CISA: SSVC](https://www.cisa.gov/stakeholder-specific-vulnerability-categorization-ssvc)).

</details>

## Summary

- A CVE record gives one flaw one public name. It says what the flaw is, but not which package on your system carries it or which update fixes it.
- The vendor's advisory names the fixed packages, and one advisory often fixes many CVEs. You patch by advisory and rank by CVE.
- A distribution that backports puts the fix into the old version it ships, so only the release part of the version changes. A scanner that knows only upstream's versions then reports fixed servers as vulnerable.
- An OVAL patch definition is true when the update is missing. An authenticated scan reads the package database itself.
- A CVSS vector holds the answers, and the base score is computed from it. When a stated score and its vector disagree, compute from the vector.
- Severity is not risk: a base score knows nothing about real attacks or about how exposed your server is.
- KEV looks back at flaws with evidence of exploitation, and EPSS estimates the chance of exploitation in the next 30 days.
- This module ranks by known exploitation first, then exposure, then base score.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| CVE | One public identifier for one flaw | A CVE record: one name for one flaw |
| CVE Numbering Authority (CNA) | The organization that assigns the number and writes the record | A CVE record: one name for one flaw |
| Advisory | The vendor's notice of which packages are affected and which versions fix them | An advisory: the vendor's fix, for many CVEs at once |
| Backport | A fix from a newer upstream version applied to the older version a distribution ships | Backports: why the version number lies |
| Patch definition | An OVAL test for one advisory: is a package older than its fix? | OVAL patch definitions: the test behind "missing update" |
| Authenticated scan | A scan run with an account on the server, reading its package database | OVAL patch definitions: the test behind "missing update" |
| CVSS vector | The short string of answers a severity score is computed from | CVSS: reading a severity vector |
| Base score | A flaw's severity from 0.0 to 10.0, without regard to your network | CVSS: reading a severity vector |
| KEV | CISA's catalog of flaws with evidence of real attacks | Is anyone using it? KEV and EPSS |
| EPSS | A daily probability that a CVE is exploited in the next 30 days | Is anyone using it? KEV and EPSS |
| Exposure | Who can reach the server; something you know and the scanner doesn't | Putting it together: a ranking with exposure |

## Check your understanding

1. A scanner reports `sudo` 1.9.15 as vulnerable to a flaw fixed upstream in 1.9.17p1, on an AlmaLinux server that applied every update. What would you check before you believe it, and in which data?
2. One advisory lists seven CVEs with different scores. How do you decide where that advisory goes in your ranking, and why do you still patch it as one update?
3. Two vectors differ only in `S:U` versus `S:C`. Without computing, which scores higher, and what does the difference say about the flaw?
4. A flaw scores 9.8 but isn't on KEV, and another scores 7.8 and is. Both are on the same internal server. Which do you fix first, and what would change your mind?
5. Your ranking from last week and a colleague's from today disagree on the count of findings, though nobody changed the servers. Where do you look first?

## Where you'll see this

- `soc-vuln-scan`: the authenticated scan with `oscap-ssh`, SNAPSHOT, and a patch definition's criteria.
- `soc-vuln-rank`: the KEV join, a scope-changed vector by hand, and the ranking above built from the scans.
- `soc-vuln-patch`: the advisory's fix from a signed package mirror, upgraded by package.
- `soc-vuln-rescan`: the second scan that proves the fix, and an exception for what is left.

## Reference

- David E. Mann and Steven M. Christey, ["Towards a Common Enumeration of Vulnerabilities"](https://www.cve.org/Resources/Media/Archives/OldWebsite/docs/cerias.html), MITRE, 8 January 1999 (CERIAS 2nd Workshop on Research with Security Vulnerability Databases, Purdue University): the NFS example's three names (§2.1), the 13, 6, 20 and 4 counts (§2.2), the proposal of one public, tool-independent list (Introduction, and its card in the first section).
- [CVE Program, History (archived page)](https://www.cve.org/Resources/Media/Archives/OldWebsite/about/history.html): the list launched for the public in September 1999 with 321 entries, Mann and Christey as co-creators (Introduction).
- [CVE Program, Overview](https://www.cve.org/About/Overview): CVE identifiers, records and CVE Numbering Authorities (a CVE record).
- [CVE record CVE-2025-32463](https://www.cve.org/CVERecord?id=CVE-2025-32463) and [CVE-2025-48384](https://www.cve.org/CVERecord?id=CVE-2025-48384), as JSON from the CVE Services API (`https://cveawg.mitre.org/api/cve/<id>`): the descriptions, CNAs, CWEs, the CNA vectors and base scores 9.3 and 8.1, and CISA's SSVC values (a CVE record, ratings, SSVC).
- [Sudo security advisory, chroot bug](https://www.sudo.ws/security/advisories/chroot_bug/): versions 1.9.14 to 1.9.17 affected, fixed in 1.9.17p1 (a CVE record, backports).
- [AlmaLinux ALSA-2025:11537](https://errata.almalinux.org/10/ALSA-2025-11537.html) and [ALSA-2025:11533](https://errata.almalinux.org/10/ALSA-2025-11533.html): the advisories, their CVEs and fixed packages (an advisory).
- [Red Hat, Backporting security fixes](https://access.redhat.com/security/updates/backporting): what a backport is and why a distribution keeps the old version (backports).
- Edward C. Bailey and others, [*Maximum RPM: Taking the RPM Package Manager to the Limit*, ch. 9 "The Philosophy Behind RPM"](http://ftp.rpm.org/max-rpm/ch-rpm-philosophy.html), Red Hat, 2000: pristine sources, with the packager's changes kept in separate patches (backports).
- [Red Hat, Severity ratings](https://access.redhat.com/security/updates/classification): its four-point scale, CVSS base metrics per product, and why NVD and vendor scores differ (ratings).
- [AlmaLinux OVAL data](https://repo.almalinux.org/security/oval/) and `/opt/pyite/vulndata/org.almalinux.alsa-10.xml` in the lab image: the patch definitions, their criteria and the Red Hat vectors quoted here (OVAL, CVSS).
- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): `oscap oval eval`, and `oscap-ssh` copying the content to a remote machine and the results back (OVAL).
- [FIRST, CVSS v1 (historic record)](https://www.first.org/cvss/v1/): NIAC choosing FIRST as custodian, and the lack of a common scoring system (going deeper).
- [FIRST, CVSS v2 history](https://www.first.org/cvss/v2/): the release announcement of 20 June 2007 and the SIG's testing in 2006 and 2007 (going deeper).
- [FIRST, CVSS](https://www.first.org/cvss/): v4.0's initial release in November 2023 (going deeper).
- [FIRST, CVSS v3.1 Specification](https://www.first.org/cvss/v3.1/specification-document): the base metrics, §7.1 equations, §7.3 environmental equations, Table 16 values and Table 14 ratings (CVSS).
- [FIRST, CVSS v3.1 User Guide](https://www.first.org/cvss/v3.1/user-guide): "CVSS Measures Severity, not Risk" (severity is not risk).
- [FIRST, CVSS v4.0 Specification](https://www.first.org/cvss/v4.0/specification-document): AT, vulnerable and subsequent system impacts, CVSS-B/BT/BTE nomenclature, MacroVectors, Table 22 ratings, the example vector (CVSS v4.0).
- [`cvss` 3.6 library (Red Hat Product Security)](https://github.com/RedHatProductSecurity/cvss): `cvss_calculator`, used for every score shown (CVSS).
- [CISA, Known Exploited Vulnerabilities](https://www.cisa.gov/known-exploited-vulnerabilities): the three criteria, and BOD 26-04 carrying them forward (KEV).
- [CISA BOD 22-01, Reducing the Significant Risk of Known Exploited Vulnerabilities (3 November 2021)](https://www.cisa.gov/news-events/directives/bod-22-01-reducing-significant-risk-known-exploited-vulnerabilities): the catalog's creation; its FAQ on CVSS not accounting for exploitation, less than 4% exploited, and chaining (KEV).
- [cisagov/kev-data at commit abd6ec49](https://github.com/cisagov/kev-data/blob/abd6ec49e5b0d3685a0a54ecca02c8dc8731c9d2/known_exploited_vulnerabilities.json): the catalog copy in the lab image, its version, count and the two entries (KEV).
- [CISA BOD 26-04](https://www.cisa.gov/news-events/directives/bod-26-04-prioritizing-security-updates-based-risk) and its [Table 1](https://www.cisa.gov/sites/default/files/2026-06/BOD_26-04_Table_1_Remediation_Timelines_0.png): the remediation timelines and forensic triage (KEV).
- [FIRST, EPSS](https://www.first.org/epss/): the probability of exploitation in the next 30 days, published daily (EPSS).
- [FIRST, EPSS research](https://www.first.org/epss/research): Jacobs, Romanosky, Edwards, Roytman and Adjerid, "Exploit Prediction Scoring System (EPSS)", Workshop on the Economics of Information Security (WEIS), Boston, June 2019; version 1 developed 2018 to 2019 (going deeper).
- [FIRST, EPSS FAQ](https://www.first.org/epss/faq): not a complete risk score; KEV about 0.5% of published CVEs; 2.5 to 3% with observed exploitation in a 30-day window; 0.05 in the top 10% (EPSS).
- [CISA, SSVC](https://www.cisa.gov/stakeholder-specific-vulnerability-categorization-ssvc): the decision values and the four decisions; created by the SEI with CISA in 2019, CISA's own tree with the SEI in 2020 (SSVC).
- Grype 0.124.0 trial in the PYITE VM, 17 December 2026 (this module's build plan): 15,707 matches and a 4.0 GB database on the AlmaLinux 10 lab image (backports).
