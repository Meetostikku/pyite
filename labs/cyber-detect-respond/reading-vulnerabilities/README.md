# Finding and ranking vulnerabilities

## Before you start

- `baseline-primer` (cyber-hardening): what the Open Vulnerability and Assessment Language (OVAL) is, and how `oscap` evaluates objects, states and tests. This lesson uses OVAL again, for missing patches instead of settings.
- No lab runs here. The commands below are the ones you run in `soc-vuln`, on its scanner `scan1`. They are shown with real output from one build of the lab image.

## The problem: thousands of flaws, one afternoon

A **vulnerability** is a flaw in software that an attacker can use to do something they shouldn't: read a file, run a command, become root. New ones are published every day. A security operations analyst has a small team and a few hours a week for patching. So the questions are always the same: which of our servers have which flaws, and which do we fix first?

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

This lesson takes them one at a time, with two real flaws that the `soc-vuln` labs find on their servers: one in `sudo`, one in `git`.

## A CVE record: one name for one flaw

If every vendor and every security tool named flaws its own way, nobody could tell whether two reports meant the same bug. **Common Vulnerabilities and Exposures (CVE)** solves that with one public identifier per flaw: `CVE-` + the year + a number, such as `CVE-2025-32463`.

A **CVE Numbering Authority (CNA)** assigns the number and writes the record. CNAs are software vendors, open-source projects and research organisations. The `git` flaw's record comes from GitHub's CNA; the `sudo` flaw's from MITRE's. A record holds a short description, the affected versions, references, and often a weakness type and a severity score. The weakness type comes from the **Common Weakness Enumeration (CWE)**, a catalogue of kinds of mistakes, such as CWE-829, "inclusion of functionality from untrusted control sphere".

Here is the record for the `sudo` flaw, as the CVE program's own service returns it (trimmed):

```text
CVE-2025-32463   (CNA: mitre, published 2025-06-30)
description:  Sudo before 1.9.17p1 allows local users to obtain root access because
              /etc/nsswitch.conf from a user-controlled directory is used with the --chroot option.
metrics:      cvssV3_1  baseScore 9.3  CRITICAL  CVSS:3.1/AV:L/AC:L/PR:N/UI:N/S:C/C:H/I:H/A:H
```

Read it in order. `sudo` lets a permitted user run a command as root. Its `--chroot` option runs the command with a different root directory. Before 1.9.17p1, `sudo` read the name-service configuration from inside that directory, which the user controls, so a local user could make `sudo` load code of their choosing as root. The `sudo` project's own advisory says versions 1.9.14 to 1.9.17 are affected and 1.9.17p1 fixes it. The last line is a severity score, which a later section takes apart.

A CVE record says what the flaw is. It doesn't say which packages on *your* operating system (OS) carry it, or which update fixes it. That is the vendor's job.

## An advisory: the vendor's fix, for many CVEs at once

A Linux distribution doesn't ship upstream `sudo`. It ships its own package, built from upstream's source plus its own changes. When a flaw is found, the distribution publishes an **advisory**: which of its packages are affected, which CVEs the update fixes, and the package versions that contain the fix.

AlmaLinux is rebuilt from the sources of Red Hat Enterprise Linux (RHEL). Red Hat publishes a Red Hat Security Advisory (RHSA), and AlmaLinux publishes the matching AlmaLinux Security Advisory (ALSA), usually with the same number. The `sudo` fix is RHSA-2025:11537 and ALSA-2025:11537.

One advisory often fixes many CVEs, because the vendor ships one updated package for all the flaws found in it since the last update. ALSA-2025:11537 fixes two `sudo` CVEs. ALSA-2025:11533, the `git` update, fixes seven, CVE-2025-48384 among them. You patch by advisory (one package update), but you rank by CVE (each flaw has its own severity and its own exploitation history).

```show
title: "One advisory, many CVEs"
text: "Step through how seven git flaws become one package update on srv1."
simplifies: "The CNAs, Red Hat and AlmaLinux work in parallel and over weeks; here each hand-off is one step. Only three of the seven CVE records are drawn."
stage:
  nodes:
    cna1: {at: [40, 40], icon: "📄", label: "CVE-2025-48384"}
    cna2: {at: [40, 140], icon: "📄", label: "CVE-2025-48385"}
    cna3: {at: [40, 240], icon: "📄", label: "CVE-2025-27613 …"}
    rh: {at: [260, 140], kind: server, label: "RHSA-2025:11533"}
    alma: {at: [460, 140], kind: server, label: "ALSA-2025:11533"}
    srv1: {at: [460, 260], kind: server, label: "srv1: git-core"}
  links:
    - cna1-rh
    - cna2-rh
    - cna3-rh
    - rh-alma
    - alma-srv1
tables:
  "ALSA-2025:11533":
    columns: [field, value]
    rows: []
simulate:
  - caption: "Each flaw in git gets its own CVE record from a CNA (here, GitHub's), with its own description and score."
    send: [{from: cna1, to: rh, label: "CVE", color: "#1c7ed6"}, {from: cna2, to: rh, label: "CVE", color: "#1c7ed6", at: 0.2}, {from: cna3, to: rh, label: "5 more", color: "#1c7ed6", at: 0.4}]
  - caption: "Red Hat backports the fixes for all seven into its git package and publishes one advisory that lists the seven CVEs and the fixed package versions."
    tables: {"ALSA-2025:11533": {set: [[CVEs, "7, one package"], [package, "git and git-core"]]}}
  - caption: "AlmaLinux rebuilds the same sources, signs the packages with its own key and publishes ALSA-2025:11533, with the same CVEs and its own package versions."
    send: [{from: rh, to: alma, label: "sources", color: "#2b8a3e"}]
    tables: {"ALSA-2025:11533": {set: [[signed by, "AlmaLinux OS 10 key"]]}}
  - caption: "One upgrade of git-core on srv1 closes all seven flaws at once. That is why the patch is planned by advisory, while the ranking looks at each CVE."
    send: [{from: alma, to: srv1, label: "one update", color: "#2b8a3e"}]
```

## Backports: why the version number lies

The `sudo` advisory says AlmaLinux 10's fix is in `sudo-1.9.15-8.p5.el10_0.2`. Compare that with the `sudo` project: fixed in 1.9.17p1, and 1.9.14 to 1.9.17 affected. By upstream's numbers, 1.9.15 is vulnerable. On AlmaLinux 10 it isn't.

The reason is **backporting**. Red Hat describes it as taking the fix for a flaw from the newest upstream version and applying it to the older version that the distribution ships. A stable distribution keeps a version for years, because a jump to a new version can change behaviour that people depend on. So the upstream version stays at 1.9.15, and the fix shows only in the part after the dash, the **release**: `8.p5.el10_0.2`.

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
| `kev`, `kev_catalog` | the KEV list's fixed copy (a later section), and its catalogue version |

Your image may carry a newer OVAL file than this example, so your scans may list more or fewer advisories than anyone else's. That is real: the same server gets a different answer on a different day, because new flaws keep being published. What you can compare is the method.

## CVSS: reading a severity vector

The **Common Vulnerability Scoring System (CVSS)** describes how bad a flaw is with a few questions about it, and turns the answers into a score from 0.0 to 10.0. The Forum of Incident Response and Security Teams (FIRST) owns it. Version 3.1 is the one AlmaLinux's data carries; version 4.0 is newer.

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

`-v` takes the vector, and `-n` prints without colours. The first line of the output is `Base Score: 7.8 (High)`.

### Ratings, and two scores for one flaw

The specification's Table 14 maps a score to a rating: None 0.0, Low 0.1–3.9, Medium 4.0–6.9, High 7.0–8.9, Critical 9.0–10.0. FIRST says the ratings are optional, and offered to help organisations prioritise.

The CNA scored the same flaw `AV:L/AC:L/PR:N/UI:N/S:C/C:H/I:H/A:H`, 9.3 Critical, where Red Hat has 7.8 High. Red Hat explains why vendors' scores differ. Open-source software is scored for the version a vendor ships and how it ships it, while a database such as the National Vulnerability Database (NVD) gives one score per CVE. Neither number is wrong. They answer for different builds, so read the vector, not just the number.

Read the vector for a second reason: the number in a record can disagree with its own vector. The git flaw's CNA record states a base score of 8.1 for `CVSS:3.1/AV:N/AC:H/PR:L/UI:R/S:C/C:H/I:H/A:H`. FIRST's base equations give that vector 8.0, and so does the `cvss` library; the library's *environmental* score for the same vector, a different equation in §7.3, comes to 8.1. When the number and the vector disagree, compute from the vector.

<details class="deeper"><summary>Going deeper: CVSS v4.0</summary>

Version 4.0 (FIRST, 2023) keeps the idea and changes the questions. It adds Attack Requirements (AT), splits impact into the **vulnerable system** (VC, VI, VA) and **subsequent systems** (SC, SI, SA) in place of Scope, and asks for a name that says which metrics went in: CVSS-B for base metrics only, CVSS-BT with threat metrics, CVSS-BTE with environmental ones too. The score no longer comes from a formula like v3.1's. Experts ranked groups of vectors, called MacroVectors, and a vector's score is looked up and interpolated within its group. The specification's own example, `CVSS:4.0/AV:N/AC:L/AT:N/PR:H/UI:N/VC:L/VI:L/VA:N/SC:N/SI:N/SA:N`, scores 5.1 Medium with `cvss_calculator -4 -n -v …` on `scan1`. AlmaLinux's OVAL data carries v3.1 vectors only, so the labs use v3.1.

</details>

### Severity is not risk

A base score describes the flaw. It doesn't know whether the flaw is being used by attackers, or whether the vulnerable server is on the internet or locked in a lab. FIRST's user guide says CVSS measures **severity, not risk**, and should not be used alone to assess risk. Version 4.0 asks consumers to add threat and environmental metrics for that reason. The next two sections are the information a base score can't hold.

## Is anyone using it? KEV and EPSS

Most published flaws are never used in an attack. A few are used widely. The Cybersecurity and Infrastructure Security Agency (CISA) keeps the **Known Exploited Vulnerabilities (KEV)** catalogue, a list of flaws with evidence of real attacks. A flaw is added when three criteria hold:

1. it has a CVE identifier;
2. there is reliable evidence that it has been actively exploited in the wild;
3. there is a clear remediation action, such as a vendor's update.

Both lab flaws are listed. In the copy of the catalogue the lab image carries (catalogue version 2026.12.17, 1853 entries), the `sudo` entry reads, trimmed:

```text
"cveID": "CVE-2025-32463",
"vulnerabilityName": "Sudo Inclusion of Functionality from Untrusted Control Sphere Vulnerability",
"dateAdded": "2025-09-29",
"dueDate": "2025-10-20",
"knownRansomwareCampaignUse": "Unknown",
"forensicTriage": "No",
```

`dateAdded` is when CISA listed it, and `dueDate` is the deadline it set for US federal civilian agencies. CVE-2025-48384, the `git` flaw, was added on 2025-08-25 with a due date of 2025-09-15. In June 2026 CISA's Binding Operational Directive (BOD) 26-04 replaced the older BOD 22-01 and kept the KEV criteria. Its Table 1 sets the deadline from four answers: is the asset exposed to the internet, is the flaw on KEV, can an attacker automate the attack, and does it give total or partial control? An exposed asset with a KEV flaw that gives total control gets 3 days and "forensic triage": checking whether it was already compromised. An unexposed asset with a non-KEV, non-automatable flaw gets fixed at its next scheduled upgrade. The directive binds federal agencies; for everyone else it is a well-argued default.

The **Exploit Prediction Scoring System (EPSS)**, also from FIRST, looks ahead instead of back: a daily probability, from 0 to 1, that a published CVE will be exploited in the next 30 days. It suits the many flaws not on KEV, where you still have to choose. The labs don't use EPSS, because the lab image carries no copy of its data; look scores up on FIRST's site.

## Putting it together: a ranking with exposure

A ranking is a sort order you can defend. `soc-vuln-rank` uses this one, for each server and advisory:

1. **Known exploitation first**: an advisory with a CVE on KEV comes before any without.
2. **Then exposure**: `srv1` takes connections from the internet, so its findings come before the same findings on `srv2`, which only the server network can reach.
3. **Then the base score**, highest first.

The card shows the order changing as each column is added. The scores are the ones the `soc-vuln` servers' advisories carry.

```show
title: "Ranking three findings, one column at a time"
text: "Step through sorting by score alone, then adding KEV, then exposure. The rows are an example from one build of the image (December 2026): yours come from the OVAL file your image fetched, so other advisories may appear."
simplifies: "Three findings stand for the whole list. The 8.8 is a non-KEV git advisory from the same scan; any non-KEV finding with a higher score would do."
stage:
  nodes:
    scan: {at: [40, 140], icon: "🧾", label: "scan results"}
    kev: {at: [250, 40], icon: "📋", label: "KEV list"}
    exp: {at: [250, 240], icon: "🌐", label: "exposure"}
    list: {at: [460, 140], icon: "📊", label: "ranked list"}
  links:
    - scan-kev
    - scan-exp
    - kev-list
    - exp-list
tables:
  "ranked list":
    columns: [rank, finding, score, KEV, exposure]
    rows:
      - ["1", "srv2 git ALSA-2026:104819", "8.8", "", ""]
      - ["2", "srv1 git ALSA-2025:11533", "8.0", "", ""]
      - ["3", "srv1 sudo ALSA-2025:11537", "7.8", "", ""]
simulate:
  - caption: "By score alone, a newer git advisory on srv2 comes first: 8.8 beats 8.0 and 7.8. Nothing says anyone is using it."
  - caption: "Join with the KEV list: CVE-2025-48384 and CVE-2025-32463 are being exploited. Known exploitation outranks a higher score, so both srv1 findings move up."
    send: [{from: kev, to: list, label: "2 on KEV", color: "#c92a2a"}]
    tables: {"ranked list": {set: [["1", "srv1 git ALSA-2025:11533", "8.0", "yes", ""], ["2", "srv1 sudo ALSA-2025:11537", "7.8", "yes", ""], ["3", "srv2 git ALSA-2026:104819", "8.8", "no", ""]]}}
  - caption: "Add exposure: srv1 is internet-facing and srv2 internal. Within the KEV findings, srv1 comes first; srv2's own copies of the KEV advisories would rank right after them."
    send: [{from: exp, to: list, label: "srv1 internet", color: "#e8590c"}]
    tables: {"ranked list": {set: [["1", "srv1 git ALSA-2025:11533", "8.0", "yes", "internet"], ["2", "srv1 sudo ALSA-2025:11537", "7.8", "yes", "internet"], ["3", "srv2 git ALSA-2026:104819", "8.8", "no", "internal"]]}}
  - caption: "The result: the highest score is third. You patch the two exploited flaws on the internet-facing server first, and can say why in one sentence each."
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

CISA publishes its own SSVC values in the CVE records it enriches. For both lab flaws, the record shows exploitation "active", automatable "no" and technical impact "total". The last two depend on the organisation, which is the point: the same flaw can be Act for a hospital and Track for a test lab.

</details>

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

- [CVE Program, Overview](https://www.cve.org/About/Overview): CVE identifiers, records and CVE Numbering Authorities (a CVE record).
- [CVE record CVE-2025-32463](https://www.cve.org/CVERecord?id=CVE-2025-32463) and [CVE-2025-48384](https://www.cve.org/CVERecord?id=CVE-2025-48384), as JSON from the CVE Services API (`https://cveawg.mitre.org/api/cve/<id>`): the descriptions, CNAs, CWEs, the CNA vectors and base scores 9.3 and 8.1, and CISA's SSVC values (a CVE record, ratings, SSVC).
- [Sudo security advisory, chroot bug](https://www.sudo.ws/security/advisories/chroot_bug/): versions 1.9.14 to 1.9.17 affected, fixed in 1.9.17p1 (a CVE record, backports).
- [AlmaLinux ALSA-2025:11537](https://errata.almalinux.org/10/ALSA-2025-11537.html) and [ALSA-2025:11533](https://errata.almalinux.org/10/ALSA-2025-11533.html): the advisories, their CVEs and fixed packages (an advisory).
- [Red Hat, Backporting security fixes](https://access.redhat.com/security/updates/backporting): what a backport is and why a distribution keeps the old version (backports).
- [Red Hat, Severity ratings](https://access.redhat.com/security/updates/classification): its four-point scale, CVSS base metrics per product, and why NVD and vendor scores differ (ratings).
- [AlmaLinux OVAL data](https://repo.almalinux.org/security/oval/) and `/opt/pyite/vulndata/org.almalinux.alsa-10.xml` in the lab image: the patch definitions, their criteria and the Red Hat vectors quoted here (OVAL, CVSS).
- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): `oscap oval eval`, and `oscap-ssh` copying the content to a remote machine and the results back (OVAL).
- [FIRST, CVSS v3.1 Specification](https://www.first.org/cvss/v3.1/specification-document): the base metrics, §7.1 equations, §7.3 environmental equations, Table 16 values and Table 14 ratings (CVSS).
- [FIRST, CVSS v3.1 User Guide](https://www.first.org/cvss/v3.1/user-guide): "CVSS Measures Severity, not Risk" (severity is not risk).
- [FIRST, CVSS v4.0 Specification](https://www.first.org/cvss/v4.0/specification-document): AT, vulnerable and subsequent system impacts, CVSS-B/BT/BTE nomenclature, MacroVectors, Table 22 ratings, the example vector (CVSS v4.0).
- [`cvss` 3.6 library (Red Hat Product Security)](https://github.com/RedHatProductSecurity/cvss): `cvss_calculator`, used for every score shown (CVSS).
- [CISA, Known Exploited Vulnerabilities](https://www.cisa.gov/known-exploited-vulnerabilities): the three criteria, and BOD 26-04 carrying them forward (KEV).
- [cisagov/kev-data at commit abd6ec49](https://github.com/cisagov/kev-data/blob/abd6ec49e5b0d3685a0a54ecca02c8dc8731c9d2/known_exploited_vulnerabilities.json): the catalogue copy in the lab image, its version, count and the two entries (KEV).
- [CISA BOD 26-04](https://www.cisa.gov/news-events/directives/bod-26-04-prioritizing-security-updates-based-risk) and its [Table 1](https://www.cisa.gov/sites/default/files/2026-06/BOD_26-04_Table_1_Remediation_Timelines_0.png): the remediation timelines and forensic triage (KEV).
- [FIRST, EPSS](https://www.first.org/epss/): the probability of exploitation in the next 30 days, published daily (EPSS).
- [CISA, SSVC](https://www.cisa.gov/stakeholder-specific-vulnerability-categorization-ssvc): the decision values and the four decisions (SSVC).
- Grype 0.124.0 trial in the PYITE VM, 17 December 2026 (this module's build plan): 15,707 matches and a 4.0 GB database on the AlmaLinux 10 lab image (backports).
