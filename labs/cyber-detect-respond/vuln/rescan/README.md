# Scan again, prove the fix, record the exception

## Introduction

**The problem.** A package manager that says "complete" reports what it installed. It doesn't prove that the flaws you ranked are gone: a package can be skipped, an old copy can stay behind, or an update can come from the wrong place. The proof is a second scan with the same data, compared with the first. And most scans after a patch still list something, so what is left needs an honest answer too: a written exception, with a reason and a date to look again.

**Where it came from.** `soc-reading-vulnerabilities` tells where the names and scores of flaws come from. The process this lab finishes has its own guide. The patch management guide of the National Institute of Standards and Technology (NIST), Special Publication (SP) 800-40, has been rewritten three times, and the latest revision says why. The original, Procedures for Handling Security Patches (2002), covered the basics; Version 2.0 (2005) added processes and metrics; Revision 3 (2013) was about patch management technology. Revision 4, by Murugiah Souppaya and Karen Scarfone in April 2022, assumes organizations gain more from rethinking their patch planning than their tools (§1.2), and frames patching as preventive maintenance, "a cost of doing business" ([SP 800-40r4](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-40r4.pdf)).

**Where this lab fits.** This is the last of four labs in the `soc-vuln` series of the Detect and respond module. It checks the upgrade of `soc-vuln-patch` against the first scan of `soc-vuln-scan`, and after it `soc-troubleshooting` ends the module.

## Before you start

- `soc-vuln-patch`: the upgrade of `sudo` and `git-core` on `srv1` and `srv2` that this lab checks.
- `baseline-scan-deviations` (cyber-hardening), helpful, not required: the same kind of record for settings a server can't meet.
- Basics assumed: that two text files can be compared line by line.

Open a terminal on `scan1`; you are `root`. The reports open from `scan1`'s [Scan reports](web:scan1:8000) page; `srv1-2.html` shows the rescan.

## Scenario

`dnf` says the upgrade is complete. The shop's owner wants more than that: proof that the exploited flaws are gone, and an honest list of what is still open. In this lab you scan both servers again with the same data, compare before and after, and write an exception for a finding the team can't fix this week.

| Node | Role | Address |
|---|---|---|
| `srv1` | web server, internet-facing, patched | `192.168.1.10` |
| `srv2` | build server, internal, patched | `192.168.1.11` |
| `scan1` | the scanner, where you work | `192.168.1.20` |
| `repo1` | package mirror | `192.168.1.5` |

## Concepts for this lab

### Why scan again

A package manager reports what it installed. A scan reports what the server now has, judged by the vendor's data. They can disagree: a package was skipped, a second copy of a library stayed behind, an update came from somewhere else, or the mirror served an old list. NIST's SP 800-40 Rev. 4 calls this step verifying that the patch is installed and has taken effect.

Only a rescan with the **same** data tells you that the change you made fixed the findings you ranked. With newer data you couldn't tell the effect of your patch from the effect of new advisories.

SP 800-40 also has a step after verifying: monitoring. A patch can be uninstalled by a user or an attacker, an unpatched version can come back from a backup, or a device can be reset to a vulnerable factory default (§2.3.4). So one clean rescan proves tonight's fix, not next month's state. The same scan, run on a schedule, is what keeps proving it.

### What is left, and the exception record

Most scans after a patch still list findings: advisories for packages you didn't touch tonight, for which the mirror has no tested update yet. Each one still needs an answer. An **exception** is that answer, written down, for a finding you accept for a while:

| Field | What it holds |
|---|---|
| `advisory` | which finding, by its advisory id |
| `host` | on which server |
| `reason` | why it isn't fixed now |
| `compensating_control` | what reduces the risk in the meantime |
| `owner` | who accepts the risk, by role |
| `review_by` | the date by which it is fixed or decided again |

An exception without a review date becomes permanent by accident. That is why the date matters most.

SP 800-40 Rev. 4 asks for the same discipline: organizations should closely track and monitor all exceptions to maintenance plans, accept that some are inevitable, and review them regularly to see whether the plan can now be carried out (§3.5.5). It adds that assets with similar long-term exceptions may need their own maintenance group and plan ([SP 800-40r4 §3.5.5](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-40r4.pdf)).

## Part 1 — Before and after

### Why

The ranked list named two advisories on each server. The rescan must show those false, and say what else changed, so that the report to the owner holds numbers you can trace back to files.

### How

```show
title: "The rescan of srv1 and srv2"
text: "Run Task 1 and watch the two SSH sessions from scan1, one per server."
live:
  link: scan1:eth1
  filter: SSH
```

**Predict.** After the upgrade, which advisories will be gone from the rescan: only ALSA-2025:11537 and ALSA-2025:11533, or more?

**Task 1.** Scan both servers again, with the same Open Vulnerability and Assessment Language (OVAL) file, into `-2` files:

```bash on:scan1
cd /srv/scans
for h in srv1 srv2; do
  oscap-ssh root@$h 22 oval eval --results $h-2.xml --report $h-2.html \
    /opt/pyite/vulndata/org.almalinux.alsa-10.xml > $h-2.txt
done
```

`for h in srv1 srv2; do … done` runs the scan once for each server, with `$h` standing for its name.

Then put each scan's true advisories in a file, one per line, and compare:

```bash on:scan1
cd /srv/scans
for h in srv1 srv2; do
  oval-findings $h-1.xml | cut -f2 | sort -u > $h-1.true
  oval-findings $h-2.xml | cut -f2 | sort -u > $h-2.true
done
wc -l srv1-1.true srv1-2.true
comm -23 srv1-1.true srv1-2.true
comm -13 srv1-1.true srv1-2.true
```

| Part | Meaning |
|---|---|
| `oval-findings … \| cut -f2 \| sort -u` | the advisories true in a scan, each once, sorted |
| `wc -l` | lines in each file: true advisories before and after |
| `comm -23 A B` | lines only in A: true before, not after, **fixed** |
| `comm -13 A B` | lines only in B: true after, not before, **new** |

`comm` compares two sorted files in three columns (only in the first, only in the second, in both); `-23` hides the second and third.

```show
title: "Before and after on srv1"
text: "Step through the comparison of srv1's two scans. The advisories are from one build of the image (Dec 21): yours come from the OVAL file your image fetched, so other advisories may appear."
simplifies: "Output of a run of this lab's solution (Dec 21). The nine advisories still open are left out of the last step."
scene: {type: terminal, host: "root@scan1: /srv/scans", prompt: "#", from: "soc-vuln-rescan, Task 1 on scan1 (OpenSCAP oval eval, comm), Dec 21"}
simulate:
  - caption: "Before the patch srv1 had 15 true advisories; after it, 9. Both scans used the same OVAL file, so the difference is the patch."
    run:
      cmd: wc -l srv1-1.true srv1-2.true
      out: |
         15 srv1-1.true
          9 srv1-2.true
         24 total
      hl: {"15 srv1-1.true": warn, "9 srv1-2.true": info}
  - caption: "comm -23 lists the lines only in the first file: fixed. Both ranked advisories, and four more for sudo and git-core that the mirror's later versions also fix."
    run:
      cmd: comm -23 srv1-1.true srv1-2.true
      out: |
        ALSA-2025:11533
        ALSA-2025:11537
        ALSA-2026:104819
        ALSA-2026:10758
        ALSA-2026:68692
        ALSA-2026:75579
      hl: {"ALSA-2025:11533": ok, "ALSA-2025:11537": ok}
  - caption: "comm -13 lists the lines only in the second: new. Nothing: with the same data, nothing new can appear."
    run:
      cmd: comm -13 srv1-1.true srv1-2.true
  - caption: "comm -12, in both, is what is still open: 9 advisories for packages the mirror had no tested update for, such as ALSA-2026:99624. They need an exception or a plan."
    run:
      cmd: comm -12 srv1-1.true srv1-2.true | wc -l
      out: "9"
      hl: {"9": warn}
```

**Task 2.** Write `/srv/scans/rescan-report.txt`: for each server a line `HOST before N after M` with the counts of true advisories, then a line `fixed HOST ADVISORY` for every advisory fixed:

```bash on:scan1
cd /srv/scans
{ for h in srv1 srv2; do echo "$h before $(wc -l < $h-1.true) after $(wc -l < $h-2.true)"; done
  for h in srv1 srv2; do comm -23 $h-1.true $h-2.true | sed "s/^/fixed $h /"; done
} > rescan-report.txt
cat rescan-report.txt
```

`wc -l < FILE` prints only the count (no file name), because it reads the file on its input. `sed "s/^/fixed $h /"` puts the words in front of each line. The braces `{ … }` send both loops' output into one file.

### What happened

The report starts with the two count lines, then the `fixed` lines, such as `fixed srv1 ALSA-2025:11533`. Your counts come from your image's data, so they can differ from anyone else's; the check compares your report with your own scans. What holds on every build: both advisories on the Known Exploited Vulnerabilities (KEV) list are gone, along with any later `sudo` and `git` advisories the mirror's versions also fix, and the advisories for other packages are still there.

`comm -13` printed nothing: with the same data, nothing new can appear. The report says what the patch did, in a form anyone can check against the two scans.

```quiz
question: "A colleague rescans srv1 a week later with the image's newer OVAL file, and finds an advisory that wasn't in the first scan. Did tonight's patch cause it?"
choices:
  - text: "Not necessarily: newer data has advisories published since, so the comparison mixes two changes"
    correct: true
    why: "Comparing before and after with the same data isolates the effect of the patch; newer data adds new findings."
  - text: "Yes: anything new after a patch was caused by the patch"
    why: "The servers' packages didn't change during the week; the data did."
  - text: "No: new advisories are always false positives"
    why: "A new advisory is a real missing update, published after the first scan."
```

## Part 2 — An exception for what is left

### Why

The open advisories don't go away by not looking at them. Some will be patched when the mirror gets a tested update next week. Until then, someone has to accept the risk knowingly, say what lowers it, and say when it is looked at again.

### How

Read the open findings on `srv2` with their severity, and choose one:

```bash on:scan1
oval-findings /srv/scans/srv2-2.xml | cut -f2,3 | sort -u
```

For the one you choose, ask: what would an attacker need to use it? `srv2` takes no connections from outside the server network, and every login to it is in its journal. That doesn't fix the flaw; it narrows who could use it and makes its use visible. That is a **compensating control**.

```show
title: "From open finding to a reviewed exception"
text: "Step through the line Task 3 writes into exceptions.csv, one field at a time."
simplifies: "One exception, with the values of Task 3's command; the advisory is the one you choose from srv2-2.xml, and review_by is 30 days from the day you run it. Real exception processes add an approval step and a register that many teams read."
scene: {type: table, from: "soc-vuln-rescan, Task 3's exceptions.csv on scan1"}
tables:
  "exceptions.csv: one row":
    columns: [field, value]
    rows:
      - [advisory, ""]
      - [host, ""]
      - [reason, ""]
      - [compensating_control, ""]
      - [owner, ""]
      - [review_by, ""]
start:
  mark: {"exceptions.csv: one row": {owner: muted, review_by: muted}}
simulate:
  - caption: "The rescan still finds an advisory on srv2 that the mirror has no tested update for. It is recorded, not hidden: which one, and where."
    tables: {"exceptions.csv: one row": {set: [[advisory, "your choice, open in srv2-2.xml"], [host, srv2]]}}
    mark: {"exceptions.csv: one row": {advisory: warn}}
  - caption: "Why it is still open: there is no tested update on the site mirror yet."
    tables: {"exceptions.csv: one row": {set: [[reason, "no tested update on the mirror"]]}}
  - caption: "What lowers the risk until then, the compensating control: srv2 takes no connections from outside the server LAN, and its sudo and SSH logins are watched daily. Specific enough that someone can check it still holds."
    tables: {"exceptions.csv: one row": {set: [[compensating_control, "LAN only; logins watched daily"]]}}
    mark: {"exceptions.csv: one row": {compensating_control: ok}}
  - caption: "Who accepts the risk: a named owner, the build team lead."
    tables: {"exceptions.csv: one row": {set: [[owner, build team lead]]}}
    mark: {"exceptions.csv: one row": {owner: ok}}
  - caption: "And until when: date -d '+30 days' +%F, within the 90 days the check accepts. On that date the finding is rescanned: fixed, or decided again with a new date. An exception is a decision with an end."
    tables: {"exceptions.csv: one row": {set: [[review_by, "today + 30 days (YYYY-MM-DD)"]]}}
    mark: {"exceptions.csv: one row": {review_by: ok}}
```

**Predict.** The exception check accepts a `review_by` date within the next 90 days. Why would a check refuse a date a year away?

**Task 3.** Record one exception in `/srv/scans/exceptions.csv`, for an advisory that is still open in a rescan, with every field filled and a review date within the next 90 days. Replace `ADVISORY` with your choice:

```bash on:scan1
review=$(date -d '+30 days' +%F)
{ echo advisory,host,reason,compensating_control,owner,review_by
  echo "ADVISORY,srv2,no tested update on the site mirror yet,srv2 takes no connections from outside the server LAN; its sudo and SSH logins are watched daily until it is patched,build team lead,$review"
} > /srv/scans/exceptions.csv
cat /srv/scans/exceptions.csv
```

`date -d '+30 days' +%F` prints the date 30 days from today as `YYYY-MM-DD`. Keep commas out of the fields: the file is comma-separated.

### What happened

The exception file is the honest half of the report: the rescan proves what was fixed, the exceptions say what wasn't, why, and until when. Together they answer the owner's question with files anyone can check.

```quiz
question: "An exception's compensating control reads 'firewall'. What is wrong with it?"
choices:
  - text: "It doesn't say what the firewall does about this finding, so nobody can check it still holds"
    correct: true
    why: "A control must be specific enough to verify: which traffic is blocked, which logs are watched."
  - text: "Nothing: a firewall always compensates for a missing update"
    why: "A flaw reachable through an allowed service, or used by a local user, isn't stopped by a firewall."
  - text: "Compensating controls aren't needed if the review date is set"
    why: "The date limits how long the risk is accepted; the control is what lowers it in the meantime."
```

## Summary

- A package manager reports what it installed, and a scan reports what the server now has. The two can disagree, so scan again.
- Rescan with the same data. With newer data you couldn't tell the effect of the patch from the effect of new advisories.
- You compared the two scans and listed what was fixed. With the same data, nothing new can appear.
- Your report holds counts and advisory names that anyone can check against the scan files.
- Every finding that stays open needs an answer: an exception with a reason, a compensating control, an owner and a review date.
- A compensating control says what narrows the use of the flaw or makes its use visible. It doesn't fix the flaw.
- One clean rescan proves tonight's fix, not next month's state, so the scan runs on a schedule.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Rescan | A second scan with the same data, to prove what a patch fixed | Concepts for this lab |
| Verification | Checking that a patch is installed and has taken effect | Concepts for this lab |
| Monitoring | Checking over time that the patch stays in place | Concepts for this lab |
| Exception | The written answer for a finding you accept for a while | Concepts for this lab |
| Compensating control | What reduces the risk until the fix arrives | Part 2 |
| Owner | Who accepts the risk, named by role | Concepts for this lab |
| Review date | The date by which the finding is fixed or decided again | Concepts for this lab |

## Verify

```console
labctl check soc-vuln-rescan
```

The checks rescan each server themselves and compare with your files, and they confirm that the two KEV-listed advisories, ALSA-2025:11537 and ALSA-2025:11533, were true before and are false now.

## Security lens

- A rescan with old data can pass while the server is missing newer fixes. Record the data's date (`cat /opt/pyite/vulndata/SNAPSHOT`) with every report, and rescan with fresh data on a schedule.
- An attacker who can edit `exceptions.csv` can make a finding look accepted. Keep the register where changes are reviewed, such as version control, not in a scanner's working folder.
- Notice it: an exception past its `review_by` date is a finding with no owner. A daily check of the file's dates against today catches it.
- Stop the gap: the open findings go back into the ranking next week, with fresh data. That is the loop: scan, rank, patch, scan again.

## Further consideration

1. The rescan used the same data on purpose. What would you report if a rescan with fresh data the next morning found a new KEV-listed advisory on `srv1`?
2. Who in a small shop should own an exception, the person who can patch or the person who carries the business risk, and what goes wrong with each?

## Reference

- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): `oscap oval eval` and `oscap-ssh` (Part 1).
- [GNU coreutils, comm](https://www.gnu.org/software/coreutils/manual/html_node/comm-invocation.html): the three columns and `-1`, `-2`, `-3` (Part 1).
- [GNU coreutils, date](https://www.gnu.org/software/coreutils/manual/html_node/date-invocation.html): `-d` and `+%F` (Part 2).
- [NIST SP 800-40 Rev. 4](https://csrc.nist.gov/pubs/sp/800/40/r4/final): §2.1 risk responses (accept, mitigate, transfer, avoid), §2.3.3 verifying that a patch is installed and has taken effect, and tracking exceptions to maintenance plans (Parts 1 and 2).
- [NIST SP 800-40 Rev. 4, PDF](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-40r4.pdf), Murugiah Souppaya and Karen Scarfone, April 2022: the earlier versions of 2002, 2005 and 2013 and the reason for the rewrite (§1.2, Introduction); patching as preventive maintenance and a cost of doing business (abstract); monitoring deployed patches (§2.3.4); reviewing exceptions regularly and separate maintenance groups (§3.5.5) (Concepts).
- [CISA BOD 26-04](https://www.cisa.gov/news-events/directives/bod-26-04-prioritizing-security-updates-based-risk): remediation timelines that an exception's review date sits inside (Part 2).
- `/usr/local/bin/oval-findings` on `scan1`: the script that lists each scan's true advisories (Part 1).
