# Rank the findings: KEV, CVSS and exposure

## Introduction

**The problem.** A scan of two servers lists more missing updates than a small team can install in one evening. Someone has to decide what gets fixed tonight and what waits, and be able to defend the order. Sorting by a severity score alone puts a dangerous-sounding flaw that nobody uses above a milder one that attackers are using right now. A defensible ranking asks three things of each flaw: is it being exploited, how exposed is the server, and how bad is it on its own.

**Where it came from.** `soc-reading-vulnerabilities` tells how the Common Vulnerability Scoring System (CVSS) began. The list of flaws known to be exploited comes from a US government directive. The Cybersecurity and Infrastructure Security Agency (CISA) created the Known Exploited Vulnerabilities (KEV) catalog with Binding Operational Directive (BOD) 22-01 on 3 November 2021. CISA revoked BOD 22-01 on 10 June 2026 and replaced it with BOD 26-04, which keeps the KEV catalog and ranks by four variables: exposure, KEV status, exploit automation and technical impact ([CISA: BOD 26-04](https://www.cisa.gov/news-events/directives/bod-26-04-prioritizing-security-updates-based-risk)).

**Where this lab fits.** This is the second of four labs in the `soc-vuln` series of the Detect and respond module. It ranks the scans of `soc-vuln-scan`, and `soc-vuln-patch` fixes the first rows of the list.

## Before you start

- `soc-vuln-scan`: the two scans this lab ranks, `/srv/scans/srv1-1.xml` and `srv2-1.xml`.
- `soc-reading-vulnerabilities`: the Known Exploited Vulnerabilities (KEV) list, Common Vulnerability Scoring System (CVSS) vectors and why severity is not risk. This lab explains again what it uses.
- Basics assumed: pipes and tab-separated or comma-separated text files. Each command is explained where it is used.

Open a terminal on `scan1`; you are `root`.

## Scenario

The scans found the same advisories on both servers, too many to patch in one evening. The shop's owner asks one question: "What do we fix tonight, and why?" In this lab you turn the scans into a ranked list you can defend.

| Node | Role | Address |
|---|---|---|
| `srv1` | web server, **internet-facing** | `192.168.1.10` |
| `srv2` | build server, **internal** | `192.168.1.11` |
| `scan1` | the scanner, where you work | `192.168.1.20` |
| `repo1` | package mirror (used in the next lab) | `192.168.1.5` |

## Concepts for this lab

### Three questions, three sources

| Question | Where the answer comes from |
|---|---|
| Is anyone attacking this flaw? | the KEV catalog: flaws with reliable evidence of exploitation in the wild |
| How bad is it if they do? | the CVSS base score of the flaw's vector |
| How easy is it to reach the server? | you: which servers face the internet |

The Cybersecurity and Infrastructure Security Agency (CISA) adds a flaw to KEV when it has a Common Vulnerabilities and Exposures (CVE) identifier, reliable evidence of active exploitation, and a clear fix. A KEV listing is the strongest signal you have: someone is using it now. A base score describes the flaw on its own, with no idea of your network. Exposure is the part only you know.

### The ranking rule

This lab ranks by known exploitation first, then exposure, then the base score. Sorting by score alone would put a high-scoring flaw nobody uses above a lower-scoring one that attackers are using right now. Exposure breaks ties between servers, because an internet-facing server can be reached by anyone.

That order is CISA's argument, not only this lab's. When it created the KEV catalog with a Binding Operational Directive (BOD), CISA gave three reasons ([CISA: BOD 22-01](https://www.cisa.gov/news-events/directives/bod-22-01-reducing-significant-risk-known-exploited-vulnerabilities)):

- A CVSS base score doesn't account for whether a flaw is actually being used.
- Less than 4% of known vulnerabilities had been used by attackers in the wild in the data it studied back to 2019.
- Attackers chain flaws rated "high", "medium" or even "low" to gain a foothold and then privilege.

It also said CVSS should still be part of vulnerability management. KEV first is the rule that follows, and the score keeps a place, last. CISA's current directive also counts exposure (Introduction).

The rule ranks **advisories**, because you patch by advisory (one package update). An advisory with several CVEs takes its place from its most urgent CVE: a KEV-listed one if it has one, otherwise its highest score.

## Part 1 — Join the findings with the KEV list

### Why

A scan says what is missing. It doesn't say what is being used against people right now. Joining the two lists on the CVE id gives you the findings that matter tonight.

### How

First collect both scans into one file, one line per CVE (the same `oval-findings` as in `soc-vuln-scan`), and look at the KEV copy in the image:

```bash on:scan1
oval-findings /srv/scans/srv1-1.xml /srv/scans/srv2-1.xml > /root/findings.tsv
wc -l /root/findings.tsv
jq '.title, .catalogVersion, .count' /opt/pyite/vulndata/known_exploited_vulnerabilities.json
jq '.vulnerabilities[] | select(.cveID == "CVE-2025-32463")' /opt/pyite/vulndata/known_exploited_vulnerabilities.json
```

`jq` reads JavaScript Object Notation (JSON). The first filter prints three top-level fields; the second walks every entry of the `vulnerabilities` array and keeps the one whose `cveID` is the `sudo` flaw. The KEV copy is fixed at one commit of CISA's data, so these lines are the same on every build:

```text
"CISA Catalog of Known Exploited Vulnerabilities"
"2026.12.17"
1853
  "cveID": "CVE-2025-32463",
  "vendorProject": "Sudo",
  "dateAdded": "2025-09-29",
  "dueDate": "2025-10-20",
  "knownRansomwareCampaignUse": "Unknown",
  "forensicTriage": "No",
```

`dateAdded` is when CISA listed it, `dueDate` the deadline for US federal civilian agencies, and `forensicTriage` whether those agencies must also check for compromise.

The join itself is a classic two-file pattern in `awk`:

```bash on:scan1
jq -r '.vulnerabilities[].cveID' /opt/pyite/vulndata/known_exploited_vulnerabilities.json > /root/kev-cves.txt
awk -F'\t' 'NR==FNR {kev[$1]=1; next} $4 in kev' /root/kev-cves.txt /root/findings.tsv
```

| Part | Meaning |
|---|---|
| `jq -r '.vulnerabilities[].cveID'` | every KEV entry's CVE id, one per line, without quotes (`-r`, raw) |
| `-F'\t'` | fields are separated by tabs |
| `NR==FNR {kev[$1]=1; next}` | while reading the first file (the line count so far equals the line count in this file), remember each CVE id |
| `$4 in kev` | in the second file, print a line when its fourth field, the CVE, was remembered |

```show
title: "Joining the findings with the KEV list"
text: "Step through the awk join on the CVE id, with srv1's lines for the two advisories the ranking turns on."
simplifies: "Nine of srv1's findings lines (the CVEs of ALSA-2025:11537 and ALSA-2025:11533) and two of the KEV copy's 1853 ids; other advisories' lines, and srv2's identical ones, are left out."
scene:
  type: table
  from: "soc-vuln-rank: kev.tsv of this lab's run, the image's OVAL and KEV files (2026.12.17)"
  refs: {"findings.tsv (srv1)": {"known exploited?": kev-cves.txt}}
tables:
  "kev-cves.txt":
    columns: [cveID, vendor]
    rows: [[CVE-2025-32463, Sudo], [CVE-2025-48384, Git]]
  "findings.tsv (srv1)":
    columns: [CVE, advisory, "known exploited?"]
    rows:
      - [CVE-2025-32462, "ALSA-2025:11537", ""]
      - [CVE-2025-32463, "ALSA-2025:11537", ""]
      - [CVE-2024-50349, "ALSA-2025:11533", ""]
      - [CVE-2024-52006, "ALSA-2025:11533", ""]
      - [CVE-2025-27613, "ALSA-2025:11533", ""]
      - [CVE-2025-27614, "ALSA-2025:11533", ""]
      - [CVE-2025-46835, "ALSA-2025:11533", ""]
      - [CVE-2025-48384, "ALSA-2025:11533", ""]
      - [CVE-2025-48385, "ALSA-2025:11533", ""]
simulate:
  - caption: "awk reads kev-cves.txt first (NR==FNR) and remembers every CVE id on CISA's Known Exploited Vulnerabilities (KEV) list: 1853 of them, two shown."
    mark: {"kev-cves.txt": {CVE-2025-32463: info, CVE-2025-48384: info}}
  - caption: "Then each findings line: is its fourth field, the CVE, remembered? For the sudo advisory, CVE-2025-32462 isn't; CVE-2025-32463 is, so that line is printed."
    tables: {"findings.tsv (srv1)": {set: [[CVE-2025-32462, "ALSA-2025:11537", "no"], [CVE-2025-32463, "ALSA-2025:11537", CVE-2025-32463]]}}
    mark: {"findings.tsv (srv1)": {CVE-2025-32463: bad, CVE-2025-32462: muted}}
  - caption: "The git advisory has seven CVEs. Six aren't in the list; CVE-2025-48384 is, so one line of the seven is printed."
    tables: {"findings.tsv (srv1)": {set: [[CVE-2024-50349, "ALSA-2025:11533", "no"], [CVE-2024-52006, "ALSA-2025:11533", "no"], [CVE-2025-27613, "ALSA-2025:11533", "no"], [CVE-2025-27614, "ALSA-2025:11533", "no"], [CVE-2025-46835, "ALSA-2025:11533", "no"], [CVE-2025-48384, "ALSA-2025:11533", CVE-2025-48384], [CVE-2025-48385, "ALSA-2025:11533", "no"]]}}
    mark: {"findings.tsv (srv1)": {CVE-2025-48384: bad}}
  - caption: "kev.tsv gets two lines for srv1 and the same two for srv2: four lines out of every CVE in both scans. Severity didn't decide it; evidence of attacks did."
```

**Predict.** The scans list many CVEs. How many of them do you expect on the KEV list, a handful or most?

**Task 1.** Write both servers' findings to `/root/findings.tsv` (done above), and the findings lines whose CVE is on the KEV list to `/root/answers/kev.tsv`:

```bash on:scan1
awk -F'\t' 'NR==FNR {kev[$1]=1; next} $4 in kev' /root/kev-cves.txt /root/findings.tsv > /root/answers/kev.tsv
cat /root/answers/kev.tsv
```

### What happened

```text
srv1	ALSA-2025:11537	Important	CVE-2025-32463	CVSS:3.1/AV:L/AC:L/PR:L/UI:N/S:U/C:H/I:H/A:H
srv1	ALSA-2025:11533	Important	CVE-2025-48384	CVSS:3.1/AV:N/AC:H/PR:L/UI:R/S:C/C:H/I:H/A:H
srv2	ALSA-2025:11537	Important	CVE-2025-32463	CVSS:3.1/AV:L/AC:L/PR:L/UI:N/S:U/C:H/I:H/A:H
srv2	ALSA-2025:11533	Important	CVE-2025-48384	CVSS:3.1/AV:N/AC:H/PR:L/UI:R/S:C/C:H/I:H/A:H
```

That is what one build printed. Out of every CVE in the scans, only the `sudo` and `git` flaws are known to be exploited, each on both servers. A newer image may carry newer advisories, and if any of their CVEs is on the KEV copy, it joins this list too. Note what decided it: not the advisories' severity, which is "Important" for nearly all of them, but evidence of attacks.

```quiz
question: "Two advisories on srv2 are rated Important by the vendor. One has a CVE on the KEV list. What does the listing add?"
choices:
  - text: "Evidence that attackers really use that flaw, which the vendor's severity doesn't say"
    correct: true
    why: "Severity describes the flaw; KEV records exploitation in the wild, with a CVE id and a fix."
  - text: "Nothing new: KEV only lists flaws with a high score"
    why: "KEV's criteria are a CVE id, evidence of exploitation and a clear fix; no score is needed."
  - text: "That the flaw needs no patch, because CISA has a mitigation"
    why: "A clear remediation action is a criterion for listing; it still has to be applied."
```

## Part 2 — Score the vectors, then rank

### Why

Within the KEV findings, and among everything else, you still need an order. The base score gives one, but only if it is right. A score copied from a record can disagree with its own vector, so compute it from the vector, which is the real data.

### How

**The scope-changed case, by hand.** `soc-reading-vulnerabilities` worked the `sudo` vector, where Scope is unchanged. The `git` flaw's vector changes scope:

```text
CVSS:3.1/AV:N/AC:H/PR:L/UI:R/S:C/C:H/I:H/A:H
```

Read it: from the network (`AV:N`), but only when conditions outside the attacker's control line up (`AC:H`); they need a low-privilege account (`PR:L`) and a user must do something (`UI:R`: per the CVE record, check out a repository whose submodule the attacker prepared, so that a hook script runs). The harm reaches beyond `git`'s own security scope (`S:C`), with high impact on confidentiality, integrity and availability.

The values from the specification's Table 16 are `AV:N` 0.85, `AC:H` 0.44, `UI:R` 0.62, and 0.56 for each of `C:H`, `I:H` and `A:H`. Privileges Required has its own value when scope changes: `PR:L` is 0.68. The equations of §7.1 for a changed scope:

$$\text{ISS} = 1 - (1-0.56)^3 = 0.914816$$

$$\text{Impact} = 7.52 \times (\text{ISS} - 0.029) - 3.25 \times (\text{ISS} - 0.02)^{15}$$

$$\text{Exploitability} = 8.22 \times 0.85 \times 0.44 \times 0.68 \times 0.62$$

$$\text{Base} = \text{Roundup}\big(\min(1.08 \times (\text{Impact} + \text{Exploitability}),\ 10)\big)$$

Roundup rounds up to one decimal place.

**Task 2.** Work out the base score of the `git` flaw's vector with the equations, then check it with the library and write it into `/root/answers/git-score`:

```bash on:scan1
cvss_calculator -n -v CVSS:3.1/AV:N/AC:H/PR:L/UI:R/S:C/C:H/I:H/A:H
```

`cvss_calculator` comes with the `cvss` library: `-v` takes the vector (CVSS 3.1 by default), `-n` turns off colors. Type the score yourself, in place of `SCORE`: `echo SCORE > /root/answers/git-score`.

**The ranking.** Score every line of the findings, mark KEV and exposure, keep each advisory's deciding CVE, and sort:

```bash on:scan1
while IFS=$'\t' read -r host adv sev cve vec; do
  score=-; [ "$vec" != - ] && score=$(cvss_calculator -n -v "$vec" | awk '/^Base Score/ {print $3}')
  kev=no; grep -qx "$cve" /root/kev-cves.txt && kev=yes
  exposure=internal; [ "$host" = srv1 ] && exposure=internet
  echo "$host,$adv,$cve,$kev,$exposure,$score,$vec"
done < /root/findings.tsv > /root/scored.csv
```

| Line | What it does |
|---|---|
| `while IFS=$'\t' read -r host adv sev cve vec` | read each findings line, split at tabs into five variables |
| `score=…` | the base score from the vector's own equations (`-` if an advisory gives no vector) |
| `grep -qx "$cve"` | is this exact CVE (`-x`, whole line) in the KEV ids? quietly (`-q`), only the exit status |
| `exposure=…` | `srv1` faces the internet, `srv2` doesn't: your knowledge, not the scanner's |
| `echo …` | one comma-separated line per CVE |

```show
title: "The ranked table, one column at a time"
text: "Step through the sort keys of Task 3's ranking with five rows: the git and sudo advisories on srv1 and srv2, and srv1's highest-scoring advisory without a KEV listing."
simplifies: "Five of ranking.csv's 30 rows from a run of this lab's solution (Dec 21); the cve and vector columns are left out. Your image's OVAL file may hold other advisories."
scene: {type: table, from: "soc-vuln-rank, ranking.csv from a run of the lab's solution (Dec 21)"}
tables:
  "ranking.csv, first rows":
    columns: [rank, host, advisory, "exploited? (kev)", exposure, score]
    rows:
      - ["1", srv1, "ALSA-2026:104819", "no", internet, "8.8"]
      - ["2", srv1, "ALSA-2025:11533", "yes", internet, "8.0"]
      - ["3", srv2, "ALSA-2025:11533", "yes", internal, "8.0"]
      - ["4", srv1, "ALSA-2025:11537", "yes", internet, "7.8"]
      - ["5", srv2, "ALSA-2025:11537", "yes", internal, "7.8"]
simulate:
  - caption: "First each server and advisory keeps one row: its KEV-listed CVE if it has one, otherwise its highest score. Sorted by score alone, ALSA-2026:104819 on srv1 leads with 8.8, and nobody is known to exploit it."
    mark: {"ranking.csv, first rows": {"1": {score: warn}}}
  - caption: "The first key is known exploitation (kev), yes first. The four rows on CISA's list move above the 8.8."
    tables: {"ranking.csv, first rows": {set: [["1", srv1, "ALSA-2025:11533", "yes", internet, "8.0"], ["2", srv2, "ALSA-2025:11533", "yes", internal, "8.0"], ["3", srv1, "ALSA-2025:11537", "yes", internet, "7.8"], ["4", srv2, "ALSA-2025:11537", "yes", internal, "7.8"], ["5", srv1, "ALSA-2026:104819", "no", internet, "8.8"]]}}
    mark: {"ranking.csv, first rows": {"1": {"exploited? (kev)": bad}, "2": {"exploited? (kev)": bad}, "3": {"exploited? (kev)": bad}, "4": {"exploited? (kev)": bad}, "5": {"exploited? (kev)": muted}}}
  - caption: "The second key is exposure, internet first: srv1 faces the internet, so both its KEV rows move above srv2's."
    tables: {"ranking.csv, first rows": {set: [["2", srv1, "ALSA-2025:11537", "yes", internet, "7.8"], ["3", srv2, "ALSA-2025:11533", "yes", internal, "8.0"]]}}
    mark: {"ranking.csv, first rows": {"1": {exposure: warn}, "2": {exposure: warn}, "3": {exposure: muted}, "4": {exposure: muted}}}
  - caption: "Score only orders rows inside each group: git's 8.0 before sudo's 7.8 on srv1. Tonight's work is the first two rows: both exploited flaws on the internet-facing server. The highest score in the scans is fifth."
    mark: {"ranking.csv, first rows": {"1": ok, "2": ok}}
```

**Predict.** Will the highest base score in the scans be in the first two rows?

**Task 3.** Build `/root/ranking.csv`, one row per server and advisory, in rank order:

```bash on:scan1
{ echo host,advisory,cve,kev,exposure,score,vector
  sort -t, -k4,4r -k6,6gr /root/scored.csv | awk -F, '!seen[$1","$2]++' | sort -t, -k4,4r -k5,5r -k6,6gr
} > /root/ranking.csv
column -t -s, /root/ranking.csv | cut -c1-80 | head -n 8
```

| Part | Meaning |
|---|---|
| `sort -t, -k4,4r -k6,6gr` | comma-separated; KEV `yes` before `no` (reverse), then score, highest first (`g`, as a number) |
| `awk -F, '!seen[$1","$2]++'` | keep only the first row of each host and advisory: its deciding CVE |
| `sort -t, -k4,4r -k5,5r -k6,6gr` | the ranking: KEV, then exposure (`internet` sorts after `internal`, so reversed comes first), then score |
| `column -t -s,` | line the columns up to read |

### What happened

One build's first rows:

```text
host  advisory          cve              kev  exposure  score  vector
srv1  ALSA-2025:11533   CVE-2025-48384   yes  internet  8.0    CVSS:3.1/AV:N/AC:H/PR:L/UI:R/S:C/C:H/
srv1  ALSA-2025:11537   CVE-2025-32463   yes  internet  7.8    CVSS:3.1/AV:L/AC:L/PR:L/UI:N/S:U/C:H/
srv2  ALSA-2025:11533   CVE-2025-48384   yes  internal  8.0    CVSS:3.1/AV:N/AC:H/PR:L/UI:R/S:C/C:H/
srv2  ALSA-2025:11537   CVE-2025-32463   yes  internal  7.8    CVSS:3.1/AV:L/AC:L/PR:L/UI:N/S:U/C:H/
```

The highest base score in the scans is not in the first rows: higher-scoring advisories without a KEV listing come after. That is the ranking doing its job.

Your answer to Task 2 was 8.0. GitHub's CVE record for the flaw states a base score of 8.1 next to this very vector. The base equations of the Forum of Incident Response and Security Teams (FIRST), and the library, give 8.0. The library's *environmental* score for the same vector is 8.1, because §7.3 uses a slightly different impact formula when scope changes. Whatever the record's author did, the vector is the data: recompute from it.

```quiz
question: "srv2 has a non-KEV advisory scoring 8.8, and srv1 has the KEV-listed sudo advisory at 7.8. Why does the sudo one rank higher, even though it needs a local account?"
choices:
  - text: "It is being exploited, and on an internet-facing server an attacker who gets any foothold can use it to become root"
    correct: true
    why: "Known exploitation and exposure outweigh a higher score that nobody is known to use, on a server only the LAN reaches."
  - text: "Because 7.8 is High and 8.8 is only Medium"
    why: "Both are High (7.0 to 8.9 in CVSS v3.1's ratings); the score doesn't decide this."
  - text: "Because local flaws always rank above network flaws"
    why: "Attack Vector is one metric of the score; the rule here is exploitation, then exposure."
```

## Summary

- A scan says what is missing. Ranking adds what the scan can't know: whether anyone is attacking the flaw, and who can reach the server.
- Three sources answer three questions: the KEV catalog, the CVSS base score and your own knowledge of exposure.
- The rule here is known exploitation first, then exposure, then base score.
- You joined both servers' findings with the KEV list on the CVE identifier, and only a few of the many findings remained.
- Compute a score from its vector. For the git flaw, the CVE record states 8.1 and the base equations give 8.0.
- You rank advisories, because you patch by advisory, and each takes its place from its most urgent CVE.
- The highest base score in the scans was not in the first rows, because nobody is known to exploit that flaw.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| KEV | CISA's list of flaws with reliable evidence of exploitation in the wild | Concepts for this lab |
| Base score | A number for how bad a flaw is on its own, computed from its vector | Concepts for this lab |
| Exposure | How easily the server can be reached; only you know it | Concepts for this lab |
| Ranking rule | The order of the sort keys: exploitation, exposure, score | Concepts for this lab |
| Deciding CVE | The most urgent CVE of an advisory, which sets the advisory's place | Concepts for this lab |
| Join | Matching the lines of two files on a shared field, here the CVE identifier | Part 1 |
| Vector | The string of answers a base score is computed from | Part 2 |
| Scope | Whether the harm reaches beyond the flawed program's own security scope | Part 2 |

## Verify

```console
labctl check soc-vuln-rank
```

The checks compute everything from your scans, the image's KEV copy and the `cvss` library: the expected join, the score of the vector and the order of the rows.

## Security lens

- A ranking is only as honest as its exposure column. If `srv2` is ever published to the internet and nobody updates the list, its findings stay low while they are reachable by anyone: keep exposure from your firewall rules, not from memory.
- KEV lists what was *seen* being exploited. Absence from KEV is not proof of safety; EPSS (Exploit Prediction Scoring System) probabilities help with the rest, as `soc-reading-vulnerabilities` explains.
- Notice it: `jq -r .catalogVersion /opt/pyite/vulndata/known_exploited_vulnerabilities.json` dates your KEV copy. A ranking built on an old copy misses every flaw listed since.
- Stop the gap: the first rows go to the next lab, `soc-vuln-patch`, tonight.

## Further consideration

1. The rule puts every KEV finding above every non-KEV one. When would you break that rule, and how would you write down why?
2. How would you rank a KEV-listed flaw in a package that is installed but never run, against a non-KEV flaw in the web server's own software?

## Reference

- [CISA, Known Exploited Vulnerabilities](https://www.cisa.gov/known-exploited-vulnerabilities): the three criteria for a listing (Part 1).
- [CISA BOD 22-01 (3 November 2021)](https://www.cisa.gov/news-events/directives/bod-22-01-reducing-significant-risk-known-exploited-vulnerabilities): the catalog's creation, and its FAQ on CVSS not accounting for exploitation, less than 4% exploited, chaining, and CVSS still part of vulnerability management (Concepts).
- [CISA BOD 26-04 (10 June 2026)](https://www.cisa.gov/news-events/directives/bod-26-04-prioritizing-security-updates-based-risk): supersedes and revokes BOD 22-01; keeps the KEV catalog; urgency from exposure, KEV status, exploit automation and technical impact (Introduction).
- [cisagov/kev-data at commit abd6ec49](https://github.com/cisagov/kev-data/blob/abd6ec49e5b0d3685a0a54ecca02c8dc8731c9d2/known_exploited_vulnerabilities.json): the KEV copy in the image, its version, count and the sudo and git entries (Part 1).
- [jq manual](https://jqlang.org/manual/): `.vulnerabilities[]`, `select`, `-r` (Part 1).
- [GNU awk, two-file processing with NR and FNR](https://www.gnu.org/software/gawk/manual/html_node/Auto_002dset.html): `NR` and `FNR` (Part 1).
- [FIRST, CVSS v3.1 Specification](https://www.first.org/cvss/v3.1/specification-document): metrics, §7.1 base equations, §7.3 environmental equations, Table 16 values, Table 14 ratings, Roundup (Part 2).
- [CVE record CVE-2025-48384](https://www.cve.org/CVERecord?id=CVE-2025-48384), as JSON from `https://cveawg.mitre.org/api/cve/CVE-2025-48384`: GitHub's vector and its stated base score 8.1 (Part 2).
- [`cvss` 3.6 library](https://github.com/RedHatProductSecurity/cvss): `cvss_calculator`, base and environmental scores (Part 2).
- [GNU coreutils, sort](https://www.gnu.org/software/coreutils/manual/html_node/sort-invocation.html): `-t`, `-k`, `r` and `g` (Part 2).
