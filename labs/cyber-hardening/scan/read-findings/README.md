# Reading a finding: STIG IDs, NIST controls and PCI DSS

## Introduction

**What this lab is about.** Lesson `baseline-primer` tells how the Security Content Automation Protocol (SCAP) came about, and lab `baseline-scan-first-scan` ran the first scan of `srv1` against the Security Technical Implementation Guide (STIG) profile. This lab is about what a single finding from that scan is called, and by whom.

**The problem: one finding, many names.** Think of one person with a passport number, an employee number and a library card. Each number is right; each is the one a particular office uses. A finding is like that. The scanner names a rule by its own id. An auditor names the same requirement by its STIG ID, a security officer by a control of Special Publication (SP) 800-53 from the National Institute of Standards and Technology (NIST), and a payments team by a requirement of the Payment Card Industry Data Security Standard (PCI DSS). Before anyone can fix a finding, those names have to meet.

**Where the names come from.** Each name belongs to a document with its own owner and its own history. **SP 800-53 Revision 5** was published in September 2020, with updates as of 10 December 2020, and NIST issued a minor release, 5.2.0, on 27 August 2025 ([NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), publication page). **The PCI Security Standards Council** was founded in 2006 by American Express, Discover, JCB International, MasterCard and Visa Inc. Each of those founding members builds the standard into its own data security compliance program ([PCI SSC, About Us](https://www.pcisecuritystandards.org/about_us/)). Lesson `compliance-reading-stigs` and its neighbors in the compliance module explain the documents themselves.

**Where this lab fits.** This is the second lab of the scan series in the module "Hardening to a baseline in practice". It follows `baseline-scan-first-scan` and reads that scan's results. `baseline-scan-fix-by-hand` then starts fixing the findings you learn to name here.

## Before you start

- `baseline-scan-first-scan`: running a scan, what a rule, a profile and a result are, and how to count results. Its results are in `/srv/scans` on `srv1`. Open `stig-1.html` from the **Scan reports** page.
- `compliance-reading-stigs`, `compliance-reading-nist-controls` and `compliance-reading-pci` (35-cyber-compliance): the three documents this lab's identifiers come from. This lab shows where to find the identifiers; those lessons explain the documents.

## Scenario

The first scan of `srv1` found about 150 failed rules. Before anyone fixes one, three people want to talk about it in their own terms:

- The **security officer** asks which controls of the National Institute of Standards and Technology (NIST) Special Publication (SP) 800-53 are affected.
- The **auditor** arrives with a list of Security Technical Implementation Guide (STIG) IDs.
- The **payments team** wants to know if `srv1` could ever hold card data, which brings in the Payment Card Industry Data Security Standard (PCI DSS).

In this lab you read one finding in all those languages, go from an auditor's STIG ID back to the rule, and scan `srv1` against PCI DSS as a second baseline.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (AlmaLinux 10, systemd) | the server to harden; the scanner runs here | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (AlmaLinux 10, systemd) | the administrators' workstation | `eth1` `192.168.1.20/24` |

### What's real here, and what's a stand-in

- **Real:** every identifier in this lab. The STIG IDs, NIST controls and PCI DSS requirement numbers are read from the scanner's own content, the same file a production server would use.
- **A story:** the three people, and the card data. `srv1` holds no card data; the PCI DSS scan shows what that baseline *would* ask of it.
- **A stand-in:** `srv1` is a container on the lab's virtual machine (VM), not a whole computer. As in the first lab, rules for things a container lacks (a boot loader, disk partitions, the audit system) come back `notapplicable` in both scans. Lab `baseline-scan-first-scan` explains why.
- **Made for this lab:** `rule-result`, a small helper script on `srv1` (Part 2). It is not part of OpenSCAP; it calls the same tools you could call yourself, and `cat /usr/local/bin/rule-result` shows how.

## Concepts for this lab

### One finding, many identifiers

A rule in the SCAP Security Guide (SSG) carries a list of **references**: pointers to the documents that require it. Each reference is a pair:

- the **document**, given as a web address in the `href` attribute;
- an **identifier** in that document, given as the reference's text.

The Security Content Automation Protocol (SCAP) doesn't care what the identifiers mean; people do. The checklist format, the Extensible Configuration Checklist Description Format (XCCDF), defines a reference as a pointer to a document or resource where the reader can learn more, with an optional web address, and lets a rule carry as many as it needs ([XCCDF 1.2 specification §6.2.6](https://csrc.nist.gov/pubs/ir/7275/r4/final)).

So one rule can point at the STIG, NIST and the card industry at once. The cost is that keeping the identifiers right is the content authors' job, not the format's, which is where the two caveats below come from.

For a STIG rule, these are the ones you will be asked about:

| Identifier | Example | What it names |
|---|---|---|
| SSG rule id | `sshd_disable_root_login` | the rule in the scanner's content; what fixes use, and also tailoring files (an organization's own changes to a profile) |
| STIG ID | `RHEL-10-700620` | the requirement in the Red Hat Enterprise Linux (RHEL) 10 STIG document |
| Vulnerability ID | `V-281265` | the same STIG requirement as the Defense Information Systems Agency's (DISA's) tools number it |
| Rule ID | `SV-281265r1184765_rule` | one revision of that requirement (`r` and its revision number) |
| Security Requirements Guide (SRG) | `SRG-OS-000109-GPOS-00056` | the general operating system requirement the STIG rule implements |
| NIST SP 800-53 | `AC-6(2)` | the control in NIST's catalog of security controls |
| PCI DSS | `2.2.6` | the card-industry requirement |

The SRG's prefix tells you its family. `SRG-OS` with `GPOS` is the General Purpose Operating System SRG. DISA writes it once, for every operating system; each product's STIG then says how to meet it on that product. Lesson `compliance-reading-stigs` explains the document side; this lab is about finding these values for a real finding.

### Two caveats measured in this content

**The NIST references are one revision old.** In SSG 0.1.82 they point at SP 800-53 **Revision 4** (the `href` ends in `NIST.SP.800-53r4.pdf`). Revision 5 is the current one. Control numbers mostly carried over, but a report for a Revision 5 assessment should check each one.

**DISA's own link is missing.** The STIG document ties each requirement to SP 800-53 through DISA's Control Correlation Identifiers (CCIs). Those aren't in this data stream: the content links to the controls directly instead.

## Part 1 — Reading one finding

### Why

"Fix sshd_disable_root_login" means something to you. To the security officer the same thing is "AC-6(2), least privilege for privileged accounts, isn't met on srv1". If you can't translate, the finding waits in somebody's inbox. The translation is already in the content; you only need to know where to read it.

### How

**In the report.** Type `root login` in the search box and click **Disable SSH Root Login** (SSH is Secure Shell, the remote login service). Its details list the identifiers and references, the rule's description and rationale, what the check collected on `srv1`, and the remediation scripts.

**In the data stream.** The same references are `reference` elements inside the rule. `xmllint` can pick them out with an XML Path Language (XPath) expression, a query that walks the file's structure:

```bash on:srv1
ds=/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
x="//*[local-name()='Rule'][@id='xccdf_org.ssgproject.content_rule_sshd_disable_root_login']/*[local-name()='reference']"
xmllint --xpath "$x/@href" $ds | sort | uniq -c | sort -rn | head
xmllint --xpath "$x[contains(@href,'unix-linux')]/text()" $ds; echo
xmllint --xpath "$x[contains(@href,'800-53')]/text()" $ds | tr '\n' ' '; echo
```

The first two lines only save typing. They put the data stream's path in `ds` and the query in `x`. Both last as long as this terminal, and Task 1 uses them again.

| Line | What it does |
|---|---|
| `x="//*[local-name()='Rule'][@id='…sshd_disable_root_login']/*[local-name()='reference']"` | find the `Rule` element with this id, then every `reference` element inside it |
| `xmllint --xpath "$x/@href" $ds \| sort \| uniq -c \| sort -rn \| head` | print every reference's `href`; count how often each document appears (`uniq -c`); sort by that count, biggest first (`sort -rn`, numeric and reversed); keep the top ten (`head`) |
| `"$x[contains(@href,'unix-linux')]/text()"` | only the references whose `href` contains `unix-linux` (the STIG's address), and print their text: the STIG ID |
| `"$x[contains(@href,'800-53')]/text()" … \| tr '\n' ' '` | only the NIST SP 800-53 references; `tr` turns the line breaks into spaces so they print on one line |
| `; echo` | print a line break, since `xmllint` doesn't end its output with one |

```show
title: "One finding, translated"
text: "Step through the root-login finding as each reader names it. One rule, one row: a column per name."
simplifies: "Four of the rule's references are shown, and the NIST list is cut to its first three; the rule has references into 22 documents."
scene: {type: table, from: "baseline-scan-read-findings, SSG 0.1.82 data stream on srv1 (xmllint)"}
tables:
  "sshd_disable_root_login":
    columns: [you (scanner), auditor (STIG), "DISA checklist", "security officer", "payments team"]
    rows: [[sshd_disable_root_login, "", "", "", ""]]
simulate:
  - caption: "The scanner, the tailoring file and the fix all use the rule id."
    mark: {"sshd_disable_root_login": {sshd_disable_root_login: {"you (scanner)": info}}}
  - caption: "The auditor reads the STIG: its STIG ID, the one reference from DISA's STIG address."
    tables: {"sshd_disable_root_login": {set: [[sshd_disable_root_login, RHEL-10-700620, "", "", ""]]}}
    mark: {"sshd_disable_root_login": {sshd_disable_root_login: {"auditor (STIG)": info}}}
  - caption: "DISA's checklists use the vulnerability ID, whose href contains vulnerability_id."
    tables: {"sshd_disable_root_login": {set: [[sshd_disable_root_login, RHEL-10-700620, V-281265, "", ""]]}}
    mark: {"sshd_disable_root_login": {sshd_disable_root_login: {"DISA checklist": info}}}
  - caption: "The security officer thinks in NIST SP 800-53 controls: seven of them, starting with least privilege for privileged accounts."
    tables: {"sshd_disable_root_login": {set: [[sshd_disable_root_login, RHEL-10-700620, V-281265, "AC-6(2) AC-17(a) IA-2 …", ""]]}}
    mark: {"sshd_disable_root_login": {sshd_disable_root_login: {"security officer": info}}}
  - caption: "The payments team reads PCI DSS requirement 2.2.6, system security parameters set to prevent misuse. Five names, one setting: when the rule passes, the finding closes for all of them."
    tables: {"sshd_disable_root_login": {set: [[sshd_disable_root_login, RHEL-10-700620, V-281265, "AC-6(2) AC-17(a) IA-2 …", "PCI DSS 2.2.6"]]}}
    mark: {"sshd_disable_root_login": {sshd_disable_root_login: ok}}
```

**Task 1.** Write the root-login rule's STIG ID, vulnerability ID and at least one NIST SP 800-53 control into `/root/answers/root-login`, one per line, labeled as you like. The vulnerability ID's `href` contains `vulnerability_id`:

```bash on:srv1
xmllint --xpath "$x[contains(@href,'vulnerability_id')]/text()" $ds; echo
nano /root/answers/root-login
```

The first line is the same query as before, filtered on `vulnerability_id` instead. `nano` opens the answer file in a simple editor: type the three lines, then save with Ctrl-O and leave with Ctrl-X.

### What happened

```text
      31  href="https://www.iso.org/contents/data/standard/05/45/54534.html"
      22  href="https://www.isa.org/products/isa-62443-2-1-2009-security-for-industrial-automat"
      21  href="https://www.isa.org/products/ansi-isa-62443-3-3-99-03-03-2013-security-for-indu"
      14  href="https://www.nerc.com/standards/reliability-standards/cip"
      10  href="https://www.isaca.org/resources/cobit"
      10  href="https://www.cisecurity.org/controls/"
       7  href="http://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-53r4.pdf"
RHEL-10-700620
AC-6(2) AC-17(a) IA-2 IA-2(5) CM-7(a) CM-7(b) CM-6(a)
```

Read it in three pieces:

- **The counted list.** Each line is one document and how many references this one rule has into it. The International Organization for Standardization (ISO) leads with 31 references; then come two industrial-control standards, the North American power grid's standards, a framework for governing information technology and the Center for Internet Security (CIS) Controls. NIST SP 800-53 Revision 4 has 7.
- **`RHEL-10-700620`**: the STIG ID, the one reference from DISA's STIG address.
- **The last line**: those 7 NIST controls, on one line thanks to `tr`.

The vulnerability ID from Task 1 is `V-281265`.

One rule is referenced by 22 documents in all, from ISO 27001 to the power grid's standards. That's the point of a shared rule set: one setting serves many frameworks, so one fix closes findings in all of them. Notice too the rule's two SRG references: the STIG rule implements both "privileged accounts" (`SRG-OS-000109`) and a general configuration requirement (`SRG-OS-000480`).

```quiz
question: "The security officer asks which control srv1's root-login finding affects. Where is that answer kept?"
choices:
  - text: "In the rule's references in the content, which name the NIST SP 800-53 controls"
    correct: true
    why: "Each reference pairs a document (here SP 800-53 Revision 4) with an identifier in it."
  - text: "In the OVAL check, which tests the control"
    why: "The OVAL check tests a setting; it knows nothing about controls. The mapping is in the XCCDF rule's references."
  - text: "Nowhere: controls are too general to map to settings"
    why: "The content maps them explicitly, which is what lets a scan become evidence for a control."
```

## Part 2 — From the auditor's ID to the rule

### Why

Auditors work from the STIG document, not from SSG's rule names. They will hand you a list like "RHEL-10-700920: open". To answer, you go the other way: from a STIG ID to the rule that checks it, and then to that rule's result on this system.

### How

**Step 1: which rule?** Search the report for the STIG ID: the search box matches references too. Or ask the data stream which rule has a reference with that text:

```bash on:srv1
xmllint --xpath "string(//*[local-name()='Rule'][*[local-name()='reference']='RHEL-10-700920']/@id)" $ds; echo
```

Read the query from the inside out. `[*[local-name()='reference']='RHEL-10-700920']` keeps the `Rule` that has a `reference` child with exactly that text. `/@id` takes that rule's id, and `string(…)` prints it as plain text rather than as `id="…"`. The answer is a full id, `xccdf_org.ssgproject.content_rule_` followed by the rule's short name.

**Step 2: what was its result?** Read it from your scan, either in the report or with `rule-result`, the lab's helper. With `-f FILE`, it reads a rule's result from a results file you already have, without scanning again. It takes the short name and prints the name and the result on one line:

```bash on:srv1
rule-result -f /srv/scans/stig-1.xml accounts_tmout
```

```show
title: "Answering an auditor's finding"
text: "Step through the trip from a STIG ID to evidence."
simplifies: "One STIG ID maps to one rule here; a few STIG requirements are checked by two or three SSG rules, and each needs its own answer. $ds is the variable from Part 1, and … stands for local-name() in the query."
scene: {type: terminal, host: "root@srv1: ~", prompt: "#", from: "baseline-scan-read-findings, SSG 0.1.82 and OpenSCAP 1.4.6 on srv1"}
simulate:
  - caption: "The auditor's list names a STIG requirement, not a rule: RHEL-10-700920. Ask the data stream which rule has a reference with exactly that text."
    run:
      cmd: "xmllint --xpath \"string(//*[…='Rule'][*[…='reference']='RHEL-10-700920']/@id)\" $ds"
      out: xccdf_org.ssgproject.content_rule_accounts_tmout
      hl: {accounts_tmout: info}
  - caption: "The results file gives that rule's result in the first scan: fail. Nothing on a fresh server ends an idle shell."
    run:
      cmd: rule-result -f /srv/scans/stig-1.xml accounts_tmout
      out: accounts_tmout fail
      hl: {fail: bad}
  - caption: "The answer goes back in the auditor's terms: the STIG ID they asked about, the rule and its result, and the results file with its date. A result without its scan is an opinion."
    run:
      cmd: rule-result -f /srv/scans/stig-1.xml accounts_tmout > /root/answers/finding
```

**Predict.** The auditor's requirement is about idle sessions being ended. Before you look it up: on a fresh server where nobody has set anything, would you expect it to pass or fail? What would have to be configured for it to pass?

**Task 2.** Write the rule that checks RHEL-10-700920, and its result in `stig-1.xml`, into `/root/answers/finding`. Replace `RULE` with the short name from Step 1 (the part after `content_rule_`):

```bash on:srv1
rule-result -f /srv/scans/stig-1.xml RULE > /root/answers/finding
cat /root/answers/finding
```

### What happened

The rule is `accounts_tmout`, "Set Interactive Session Timeout", and it failed: nothing on a fresh server ends an idle shell. Its references are NIST `AC-12` (session termination), `SC-10` (network disconnect), `AC-2(5)` and `CM-6(a)`, and PCI DSS `8.6.1`.

The answer you would give the auditor names three things: the STIG ID they asked about, the result, and the results file it came from, with its date. A result without its scan is an opinion.

```quiz
question: "An auditor's list says 'RHEL-10-700920: open'. You find accounts_tmout passed in last night's scan. What do you send back?"
choices:
  - text: "The STIG ID, the rule that checks it, its pass result, and last night's results file as evidence"
    correct: true
    why: "The auditor needs their own identifier answered, and evidence they can check."
  - text: "'Fixed', since the rule passed"
    why: "A claim with no evidence is what the audit is there to test; send the result and the scan."
  - text: "Nothing: the auditor should use the SSG rule names"
    why: "The STIG ID is the auditor's reference; translating it is your job, and the content makes it easy."
```

## Part 3 — A second baseline: PCI DSS

### Why

Baselines overlap. A server that may one day hold cardholder data falls under PCI DSS, and its requirement 2.2 asks for systems configured to a hardening standard. The SSG has a PCI DSS profile for this distribution; its title says it follows "PCI-DSS v4.0.1". Running it shows two things at once: what PCI DSS would add on `srv1`, and how much of the STIG work also counts for PCI DSS.

The two baselines come from very different owners. A STIG comes from DISA. PCI DSS belongs to the card industry, whose brands founded the PCI Security Standards Council ([PCI SSC, About Us](https://www.pcisecuritystandards.org/about_us/)). So even where two settings agree, the requirement's wording and the assessor who checks it differ. Which settings agree is what this Part measures.

### How

Same data stream, same command, another profile:

```bash on:srv1
cd /srv/scans
oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_pci-dss \
  --results pci-1.xml --report pci-1.html /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml > /dev/null
grep -o '<result>[a-z]*</result>' pci-1.xml | sort | uniq -c
```

Two differences from the first scan. `--profile` names the PCI DSS profile's id. And `> /dev/null` throws away the long per-rule list the scan prints, since the files hold everything. The `grep` line is the same count as in the first lab.

To compare two scans, make a sorted list of each one's failed rules and let `comm` compare them:

```bash on:srv1
fails() { xmllint --xpath "//*[local-name()='rule-result'][*[local-name()='result']='fail']/@idref" "$1" |
  grep -o 'content_rule_[a-z0-9_-]*' | sed 's/content_rule_//' | sort -u; }
comm -12 <(fails stig-1.xml) <(fails pci-1.xml) | wc -l
comm -13 <(fails stig-1.xml) <(fails pci-1.xml)
```

| Piece | What it does |
|---|---|
| `fails() { …; }` | defines a small shell function, `fails FILE`: the failed rules of one results file, as short names, sorted with duplicates removed (`sort -u`) |
| `<(fails stig-1.xml)` | runs the function and hands its output to `comm` as if it were a file (Bash calls this process substitution) |
| `comm FILE1 FILE2` | compares two sorted lists in three columns: lines only in the first, lines only in the second, lines in both |
| `-12`, `-13`, `-23` | hide those columns: `comm -12` prints lines in both lists, `-23` lines only in the first, `-13` lines only in the second |
| `\| wc -l` | counts the lines: here, the rules that fail in both scans |

**Predict.** Will every rule that fails the PCI DSS scan also fail the STIG scan? Think about what a profile is: a list of selected rules.

**Task 3.** Scan `srv1` against the PCI DSS profile into `/srv/scans/pci-1.xml`, then write into `/root/answers/both` the number of rules that failed in both `stig-1.xml` and `pci-1.xml`.

### What happened

Measured on the lab:

```text
     68 <result>fail</result>
     85 <result>notapplicable</result>
      1 <result>notchecked</result>
    821 <result>notselected</result>
     98 <result>pass</result>
```

**Check the sums first.** The five counts add up to 1073 again, every rule in the data stream. Without the 821 `notselected`, 68 + 85 + 1 + 98 = 252: the rules the PCI DSS profile selects, about half as many as the STIG's 473.

```show
title: "Two baselines over one data stream"
text: "Step through how the STIG and PCI DSS profiles share rules."
simplifies: "fails() is the function defined above. comm -13 printed 24 rules; two are shown."
scene: {type: terminal, host: "root@srv1: /srv/scans", prompt: "#", from: "baseline-scan-read-findings, OpenSCAP 1.4.6 and SSG 0.1.82 on srv1"}
simulate:
  - caption: "The PCI DSS scan of the same server: 68 fail. Without the 821 notselected, 68 + 85 + 1 + 98 = 252 rules are selected, about half the STIG's 473."
    run:
      cmd: "grep -o '<result>[a-z]*</result>' pci-1.xml | sort | uniq -c"
      out: "     68 <result>fail</result>\n     85 <result>notapplicable</result>\n      1 <result>notchecked</result>\n    821 <result>notselected</result>\n     98 <result>pass</result>"
      hl: {"68 <result>fail</result>": bad}
  - caption: "comm -12 keeps the rules in both lists: 44 rules fail the STIG and PCI DSS scans alike. One fix each closes a finding in two baselines."
    run:
      cmd: "comm -12 <(fails stig-1.xml) <(fails pci-1.xml) | wc -l"
      out: "44"
      hl: {"44": ok}
  - caption: "comm -13 keeps the rules only in the PCI DSS list: 24 (44 + 24 = 68). The STIG profile doesn't select them, so STIG work alone never closes them."
    run:
      cmd: "comm -13 <(fails stig-1.xml) <(fails pci-1.xml)"
      out: |
        sshd_set_login_grace_time
        sshd_set_max_auth_tries
      hl: {sshd_set_login_grace_time: warn, sshd_set_max_auth_tries: warn}
```

**Then the overlap.** 44 rules failed in both, among them `accounts_tmout` and the password rules. The other 24 PCI DSS failures (44 + 24 = 68) are rules the STIG profile doesn't select at all, such as `sshd_set_max_auth_tries` and `sshd_set_login_grace_time`. The STIG work alone would never close them. That is why organizations map baselines before they fix: a fix list sorted by "closes findings in the most baselines" saves work.

**And what no profile sees.** PCI DSS has many requirements about processes and people (who reviews logs, how keys are managed), and no scanner reads those.

```quiz
question: "srv1 passes every rule of the PCI DSS profile. Is it PCI DSS compliant?"
choices:
  - text: "No: the profile checks configuration, and PCI DSS also requires processes, people and evidence no scan can see"
    correct: true
    why: "The profile is evidence for the configuration requirements only; an assessor checks the rest."
  - text: "Yes, if the scan is less than a day old"
    why: "Age matters for evidence, but a scan of settings can't show process requirements are met."
  - text: "Only if it also passes the STIG profile"
    why: "The STIG isn't a PCI DSS requirement; the two overlap but neither contains the other."
```

## Summary

- You read one finding, root login over SSH, under every name its readers use. Each name is a reference in the rule: a document and an identifier in it.
- The mapping from a setting to a control lives in the rule's references, not in the test the machine runs.
- You went the other way too, from the STIG ID an auditor cites to the rule that checks it and that rule's result.
- An answer to an auditor names three things: their identifier, the result, and the dated results file it came from.
- The content's NIST references point to Revision 4, so check each control against Revision 5 before you report it.
- You scanned the same server against PCI DSS. 44 rules failed in both baselines, and 24 more were ones the STIG profile never selects.
- Passing every rule of the PCI DSS profile is not compliance, because no scan sees processes and people.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Reference | A pointer from a rule to a document that requires it, with an identifier in that document | Concepts for this lab |
| STIG ID | The requirement's name in the STIG document | Concepts for this lab |
| Vulnerability ID | The same requirement as DISA's tools number it | Concepts for this lab |
| Rule ID | One revision of that STIG requirement | Concepts for this lab |
| SRG | The general requirement, written once for every operating system, that a STIG rule implements | Concepts for this lab |
| CCI | DISA's own link between a STIG requirement and SP 800-53, which this content leaves out | Concepts for this lab |
| XPath | A query that walks a file's structure to pick out elements | Part 1 — Reading one finding |
| Overlap | The rules that fail in two baselines at once, so one fix closes a finding in both | Part 3 — A second baseline: PCI DSS |

## Verify

```console
labctl check baseline-scan-read-findings
```

The **Checks** panel runs the same checks.

## Security lens

- A results file names every weakness with its STIG ID and severity. An attacker with read access to `/srv/scans` gets a ready-made target list: check `ls -ld /srv/scans`, and keep scan output readable by the team only.
- References can be wrong or out of date (here, SP 800-53 Revision 4). If a finding's control matters to a decision, read the control in the current document before quoting it.
- Notice it: a profile you trust can be replaced. `rpm -V scap-security-guide` reports any file of the package that changed since it was installed.
- Overlap is leverage: fixing the 44 shared rules first moves two baselines at once.

## Further consideration

1. The rule references 22 documents. Who in an organization should own that mapping, and what goes wrong when the scanner's mapping and the auditor's disagree?
2. 24 PCI DSS failures are rules the STIG doesn't select. Would you add them to `srv1`'s own baseline even though it holds no card data today? What would you weigh?

## Reference

- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): AC-6(2), AC-12, AC-17, SC-10 and the other controls named here (Parts 1 and 2). The content's references point to [Rev. 4](https://csrc.nist.gov/pubs/sp/800/53/r4/upd3/final). The Rev. 5 publication page gives its dates: September 2020, updates as of 10 December 2020, and the minor release 5.2.0 of 27 August 2025 (Introduction).
- [PCI Security Standards Council, About Us](https://www.pcisecuritystandards.org/about_us/): founded in 2006 by its five founding members, who each build PCI DSS into their compliance programs (Introduction, Part 3).
- [PCI Security Standards Council, document library](https://www.pcisecuritystandards.org/document_library/): PCI DSS v4.0.1, requirements 2.2, 2.2.6 and 8.6.1 (Parts 1 to 3).
- [NIST Interagency Report 7275 Rev. 4, XCCDF 1.2](https://csrc.nist.gov/pubs/ir/7275/r4/final), §6.2.6: the reference element, a pointer to a document with an optional web address (Concepts).
- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): scanning another profile, the HTML report's search (Parts 1 and 3).
- [comm(1)](https://man7.org/linux/man-pages/man1/comm.1.html): comparing two sorted lists (Part 3).
- [Bash Reference Manual, Process Substitution](https://www.gnu.org/software/bash/manual/html_node/Process-Substitution.html): `<(…)` (Part 3).
- [xmllint(1)](https://gnome.pages.gitlab.gnome.org/libxml2/xmllint.html): `--xpath` (Parts 1 and 2).
- SCAP Security Guide 0.1.82 on `srv1`: every reference, identifier and count above, read from `ssg-almalinux10-ds.xml` and the lab's scans (Parts 1 to 3).
