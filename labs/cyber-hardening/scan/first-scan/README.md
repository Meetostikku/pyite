# Your first scan against the STIG profile

## Before you start

- `baseline-primer`: what a scanner's content is made of. This lab uses only three of its words (rule, profile, result) and explains them again below.
- `compliance-reading-stigs` (35-cyber-compliance): what a Security Technical Implementation Guide (STIG) is, and what its severities mean.
- Helpful, not required: `baseline-reading-what-a-container-cant-show`, which goes through the rules a lab container can't meet.

Open a terminal on `srv1`; you are `root`. The scans you save in `/srv/scans` can be opened in your browser from the **Scan reports** page of `srv1` (the node window's **Web pages** row).

## Scenario

`srv1` is a new AlmaLinux 10 server, installed and on the network, and nobody has hardened it yet. Before it can hold anything that matters, it must meet the baseline your organisation follows. A baseline is a list of settings a system must have, such as "root may not log in over Secure Shell (SSH)". Yours is the STIG that the Defense Information Systems Agency (DISA) publishes for this operating system.

In this lab you scan `srv1` against that baseline for the first time and find out how far away it is. Over the next five labs you fix what can be fixed, record what can't, and keep it that way.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (AlmaLinux 10, systemd) | the server to harden; the scanner runs here | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (AlmaLinux 10, systemd) | the administrators' workstation | `eth1` `192.168.1.20/24` |

### What's real here, and what's a stand-in

The scanner, its rules and the STIG profile are the real ones, the same packages a production server would use. Every rule that reads `srv1`'s own files, packages, accounts and SSH settings gives the result a real server with those settings would give.

`srv1` itself is the stand-in. It is not a whole computer: it is a **container**, a set of processes with its own files, users and network, running on the kernel of the lab's virtual machine (VM). It never boots. It has no boot loader and no disk partitions of its own, and it shares the kernel and its settings with every other container on the VM. A STIG is written for a whole computer, so this changes three things in your results:

1. **Some rules don't apply.** The content first checks whether each rule fits this kind of system. Rules about the boot loader, disk partitions and the audit system come back as "not applicable" instead of being checked, because `srv1` lacks those things. On a real server they would be checked, so its counts would be different.
2. **Some rules read the wrong computer.** Kernel-wide settings, Federal Information Processing Standards (FIPS) mode and Security-Enhanced Linux (SELinux) belong to the kernel, which here is the VM's. Their results describe the VM, and nothing you do on `srv1` can change them. On a real server you would fix them on the server itself.
3. **One adjustment makes the scan worth doing.** The lab image installs the AlmaLinux kernel package, `kernel-core`, but never boots it. Without that package the content treats `srv1` as a container image and also skips its SSH, password and banner rules. Lesson `baseline-primer` measured both: 9 rules failed without the package, 150 with it.

The animated cards in this lab are drawings of what the scanner does, step by step. They don't run anything; the commands you type do.

## Concepts for this lab

### The scanner and its content

Think of a building inspector with a checklist. The inspector walks the building, checks each line of the list, and writes down what was found. Here the inspector is OpenSCAP's scanner, `oscap`, and the checklist is a file called the **content**.

`oscap` on its own knows no rules. It reads them from content written in the Security Content Automation Protocol (SCAP), a standard format for security checklists. The content on `srv1` is the SCAP Security Guide (SSG), installed as the package `scap-security-guide`. For this distribution it ships one file, a **data stream**. That one file bundles every rule, every check and every baseline. Lesson `baseline-primer` takes the format apart; this lab needs only three words from it:

- A **rule** is one requirement, such as "root may not log in over SSH". Each rule has a permanent id, like `xccdf_org.ssgproject.content_rule_sshd_disable_root_login`. Each also has a severity: high, medium or low, which are the STIG's Category I, II and III.
- A **profile** is a baseline in the content's own form. It lists the rules it selects, and picks a value for each rule that leaves one open (a timeout, say). The same data stream holds a STIG profile, a Payment Card Industry Data Security Standard (PCI DSS) profile, Center for Internet Security (CIS) profiles and more.
- A **result** is what one rule came to on this system: `pass`, `fail`, `notapplicable` and a few others described in Part 2.

### Three outputs of one scan

`oscap xccdf eval` runs the scan. It can write three files, each asked for with its own option, and you usually want all three:

| Option | File | For whom |
|---|---|---|
| `--results` | the results in the Extensible Configuration Checklist Description Format (XCCDF): every rule's result, with the content | tools: rescans, fixes, comparisons |
| `--results-arf` | the same results in the Asset Reporting Format (ARF), wrapped with the checks' collected data and a description of the system | an auditor, or another SCAP tool |
| `--report` | a web page of the results, with filters | you |

XCCDF is the part of SCAP that describes rules and their results. ARF is a wrapper that lets a report travel without the scanner that made it.

The scan also prints a list on the terminal. That is a fourth, quick view. It disappears when you close the terminal, so it is never the record.

## Part 1 — The content and the scan

### Why

A baseline you can't measure is a wish. Before fixing anything, you need a measurement you can repeat: the same content, the same profile, the same command. Then next month's numbers can be compared with today's. That is why the content's version and the profile's id matter as much as the results.

### How

First find the content and ask what is in it:

```bash on:srv1
rpm -q scap-security-guide openscap-scanner
ls -l /usr/share/xml/scap/ssg/content/
oscap info /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml | grep -A1 'Title: DISA'
```

| Command | What it does |
|---|---|
| `rpm -q PACKAGE…` | asks the package database (`-q`, query) which version of each package is installed: the content, and the scanner |
| `ls -l DIR` | lists the content folder, with sizes (`-l`, long format) |
| `oscap info FILE` | prints what a data stream holds, including every profile's title and id |
| `grep -A1 'Title: DISA'` | keeps only the line with the STIG profile's title, plus one line after it (`-A1`), which is its id |

```text
scap-security-guide-0.1.82-2.el10_2.alma.4.noarch
openscap-scanner-1.4.6-1.el10_3.alma.1.aarch64
-rw-r--r-- 1 root root 22498472 Nov 17 00:00 ssg-almalinux10-ds.xml
			Title: DISA STIG for AlmaLinux OS 10
				Id: xccdf_org.ssgproject.content_profile_stig
```

Read it line by line:

- The content is SSG version 0.1.82. Its package ends in `noarch`: one package for every kind of processor, since it holds only data files.
- The scanner is `oscap` 1.4.6, built for `aarch64`, a 64-bit Arm processor. On an x86 machine the name ends in `x86_64`.
- The data stream is one file of 22,498,472 bytes, about 22 megabytes. It holds all 17 profiles.
- The STIG profile's title, and below it the **profile id** you will give the scanner.

`oscap info --profile stig` with the same file prints the profile's description. It says the profile aligns to "the DISA STIG for AlmaLinux OS 10 V1R2" (Version 1, Release 2). The STIG profile selects 473 of the 1073 rules in the file.

```show
title: "What oscap does with one scan"
text: "Step through a scan of srv1 against the STIG profile."
simplifies: "The 473 rules are shown as one; each really goes through these steps on its own, in the content's order."
stage:
  nodes:
    ds: {at: [40, 130], icon: "📦", label: "data stream"}
    oscap: {at: [230, 130], kind: server, label: "oscap on srv1"}
    sys: {at: [430, 40], icon: "⚙", label: "srv1's files"}
    out: {at: [430, 230], icon: "🧾", label: "results, ARF, report"}
  links:
    - ds-oscap
    - oscap-sys
    - oscap-out
tables:
  "the scan so far":
    columns: [step, what happens]
    rows: []
simulate:
  - caption: "oscap opens the data stream and resolves the profile: the 473 rules it selects, and the value it picks for each open setting."
    send: [{from: ds, to: oscap, label: "profile stig", color: "#1c7ed6"}]
    tables: {"the scan so far": {set: [["1", "473 rules selected, values set"]]}}
  - caption: "For each rule it first checks the rule's platform: does it apply to this system at all? If not, the result is notapplicable and nothing else is read."
    send: [{from: oscap, to: sys, label: "platform?", color: "#1c7ed6"}]
    tables: {"the scan so far": {set: [["2", "platform checked"]]}}
  - caption: "If it applies, oscap runs the rule's check, which collects exactly the files, lines or packages it names, and compares them with what they must be."
    send: [{from: oscap, to: sys, label: "collect", color: "#1c7ed6"}, {from: sys, to: oscap, label: "items", color: "#2b8a3e", at: 0.7}]
    tables: {"the scan so far": {set: [["3", "check run: pass or fail"]]}}
  - caption: "When every rule has a result, oscap writes the files you asked for, and exits with 2 because at least one rule failed."
    send: [{from: oscap, to: out, label: "write", color: "#2b8a3e"}]
    tables: {"the scan so far": {set: [["4", "files written, exit code 2"]]}}
```

**Predict.** `srv1` is a fresh install. Out of 473 selected rules, roughly how many do you expect to fail: a handful, dozens, or more than a hundred?

**Task 1.** Scan `srv1` against the STIG profile and keep all three outputs in `/srv/scans`, named `stig-1.xml`, `stig-1-arf.xml` and `stig-1.html`:

```bash on:srv1
cd /srv/scans
oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_stig \
  --results stig-1.xml --results-arf stig-1-arf.xml --report stig-1.html \
  /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml | tail -n 8
echo "exit code: ${PIPESTATUS[0]}"
ls -l /srv/scans
```

The pieces of the scan command:

| Part | Meaning |
|---|---|
| `oscap xccdf eval` | evaluate the XCCDF rules: run the scan |
| `--profile xccdf_org.ssgproject.content_profile_stig` | which baseline to scan against: the profile id that `oscap info` printed |
| `--results`, `--results-arf`, `--report` | write the three files from the table in Concepts |
| `/usr/share/…/ssg-almalinux10-ds.xml` | the data stream to read the rules from; it always comes last |
| `\| tail -n 8` | the scan prints a block for every rule; `tail` shows only the last 8 lines |
| `echo "exit code: ${PIPESTATUS[0]}"` | prints oscap's exit code (see below) |

Why `PIPESTATUS`? After a pipe, Bash's usual `$?` holds the exit code of the *last* command, here `tail`, which always succeeds. Bash keeps every command's code in the array `PIPESTATUS`, and `[0]` is the first command's: `oscap`'s.

### What happened

The scan took about ten seconds. It printed one block per rule, ending like this:

```text
Title	Verify Permissions on /etc/audit/rules.d/*.rules
Rule	xccdf_org.ssgproject.content_rule_file_permissions_etc_audit_rulesd
Result	pass
exit code: 2
-rw-r--r-- 1 root root 30544330 Dec 16 03:29 stig-1-arf.xml
-rw-r--r-- 1 root root  5100881 Dec 16 03:29 stig-1.html
-rw-r--r-- 1 root root 15240677 Dec 16 03:29 stig-1.xml
```

Each block has three lines: the rule's **Title** in plain words, its permanent **Rule** id, and its **Result** on `srv1`. This one checks the permissions of some audit files, and passed.

**Exit code 2 is not an error.** It means the scan worked and found problems. oscap(8) gives three codes:

| Code | Means |
|---|---|
| 0 | every rule passed |
| 1 | the evaluation itself had an error |
| 2 | at least one rule failed (or is unknown) |

The three files are large. The results file is about 15 megabytes because it carries the whole benchmark (the full list of rules) along with the results. The ARF file is twice that, about 30 megabytes, because it also holds what every check collected. Neither is meant for reading by eye: Part 2 counts them with tools, and Part 3 opens the web report.

```quiz
question: "A nightly job runs the scan and pages the team whenever oscap's exit code isn't 0. What will happen on srv1?"
choices:
  - text: "It pages every night, because any failed rule makes oscap exit with 2"
    correct: true
    why: "2 means findings, not a broken scanner; only 1 means the evaluation itself failed."
  - text: "It never pages, because the scan always completes"
    why: "Completing isn't the same as exit 0: oscap reports findings in its exit code."
  - text: "It pages only when the content can't be read"
    why: "That would be exit code 1; a normal scan with failed rules exits with 2."
```

## Part 2 — Reading the results

### Why

"150 rules failed" sounds like one number, but it hides the question you must answer next: which ones first? Before that, you need to trust the count. That means knowing what the other result types say, because a result that isn't `fail` is not necessarily a `pass`.

### How

Each rule gets exactly one result. On `srv1` you will see these five:

| Result | Means | Count it as |
|---|---|---|
| `pass` | the system meets the rule | met |
| `fail` | it doesn't | a finding |
| `notapplicable` | the rule's platform doesn't match this system, so it wasn't checked | a question to answer: why not? |
| `notchecked` | no automated check exists; a person must decide | an open item for a person |
| `notselected` | the profile doesn't select this rule | out of scope |

A rule's **platform** is the kind of system it is written for, such as "a machine that boots" or "a system with SSH installed". The scanner tests the platform first. That is where the stand-in from the Scenario shows up: rules written for a booting machine get `notapplicable` on a container.

The XCCDF results file stores each rule's result in a `rule-result` element, with a `result` element inside:

```text
<rule-result idref="xccdf_org.ssgproject.content_rule_sshd_disable_root_login" role="full" time="…" severity="medium" weight="1.000000">
  <result>fail</result>
```

Read it field by field: `idref` is the rule's id, `time` is when it was checked, `severity` is the STIG's rating, and `<result>` holds the verdict. Because every verdict is written the same way, ordinary text tools can count them:

```bash on:srv1
grep -o '<result>[a-z]*</result>' /srv/scans/stig-1.xml | sort | uniq -c
grep -o '<score [^>]*>[^<]*' /srv/scans/stig-1.xml
```

| Part | Meaning |
|---|---|
| `grep -o PATTERN` | print only the part of each line that matches (`-o`), each match on a line of its own |
| `<result>[a-z]*</result>` | a `result` element holding any lower-case word: `pass`, `fail` and so on |
| `sort \| uniq -c` | put equal lines next to each other, then count each run of equal lines (`-c`) |
| `<score [^>]*>[^<]*` | the `score` element's opening tag (`[^>]*` is "anything up to the `>`"), then its text up to the next `<`: the number |

```show
title: "From rule-results to a count"
text: "Step through counting srv1's results from its XCCDF results file."
simplifies: "Five rule-results stand for the 1073 in the file."
stage:
  nodes:
    file: {at: [40, 130], icon: "🧾", label: "stig-1.xml"}
    grep: {at: [250, 130], icon: "⌨", label: "grep -o | sort | uniq -c"}
    counts: {at: [470, 130], icon: "📊", label: "counts"}
  links:
    - file-grep
    - grep-counts
tables:
  "rule-results":
    columns: [rule, result]
    rows:
      - [sshd_disable_root_login, fail]
      - [file_owner_var_log, pass]
      - [grub2_password, notapplicable]
      - [ssh_keys_passphrase_protected, notchecked]
      - [service_telnet_disabled, notselected]
simulate:
  - caption: "Every rule in the benchmark has a rule-result, even the ones the profile didn't select: those read notselected."
  - caption: "grep -o prints each <result> on its own line; sort puts equal lines together and uniq -c counts each run."
    send: [{from: file, to: grep, label: "<result>…</result>", color: "#1c7ed6"}]
  - caption: "The fail count is your list of findings. notapplicable and notchecked are not passes: each is a question you still have to answer."
    send: [{from: grep, to: counts, label: "pass · fail · …", color: "#2b8a3e"}]
```

**Predict.** Before you count: will `srv1` have more `fail` results or more `notapplicable` ones? Think about what the Scenario said a container lacks.

**Task 2.** Count the failed rules in `stig-1.xml` and write the number, and nothing else, into `/root/answers/fails`:

```bash on:srv1
grep -o '<result>fail</result>' /srv/scans/stig-1.xml | wc -l
```

Type your answer line yourself, your answer in place of `NUMBER`: `echo NUMBER > /root/answers/fails`

The command matches only `fail` results, and `wc -l` counts the lines. In the answer line, `>` writes the count into the file.

### What happened

On the lab machine this was measured:

```text
    150 <result>fail</result>
    186 <result>notapplicable</result>
      7 <result>notchecked</result>
    600 <result>notselected</result>
    130 <result>pass</result>
<score system="urn:xccdf:scoring:default" maximum="100.000000">43.498959
```

**The counts add up twice.** All five add up to 1073 (150 + 186 + 7 + 600 + 130), every rule in the benchmark. Leave out the 600 `notselected` rules and the rest, 150 + 186 + 7 + 130, add up to 473: exactly the rules the STIG profile selects. So every selected rule got one verdict, and none went missing.

**There were more `notapplicable` results than failures.** That is the container showing through. Of the 186, 86 are the audit daemon's rules, 33 are disk partitions and mount options, 17 are settings of a graphical desktop and 9 are the boot loader's; a lab container has none of these. Lesson `baseline-reading-what-a-container-cant-show` goes through them family by family.

**Your numbers may differ by a few.** Some rules read kernel-wide settings, and on `srv1` those are the VM's, which depend on the machine running the lab.

**The score line** says which scoring model was used (`default`, from the XCCDF specification), the maximum (100), and the score: 43.498959, about 43.5 out of 100. A score is a summary for trend lines, not a work list: it doesn't say which findings matter.

```quiz
question: "A colleague reports srv1 as '130 passed, 150 failed, so 46% compliant'. What's wrong with that?"
choices:
  - text: "It ignores 193 selected rules that are notapplicable or notchecked, each of which still needs an answer"
    correct: true
    why: "notapplicable needs a reason and notchecked needs a person; neither is a pass or a fail."
  - text: "Nothing: pass divided by pass plus fail is the compliance rate"
    why: "That leaves out every rule nobody has answered yet, which an auditor will ask about."
  - text: "The 600 notselected rules should be counted as passes"
    why: "notselected rules aren't part of this baseline at all."
```

## Part 3 — What to fix first

### Why

150 findings can't all be fixed today, and they don't matter equally. The STIG gives each rule a severity: Category I (high), II (medium) or III (low). Lesson `compliance-reading-stigs` gives DISA's definition of each. A team usually works through the high ones first, and an auditor will look at them first.

Sorting is only the first step. For each high finding you then ask: can it be fixed on this system? If yes, it goes on today's list. If not, it doesn't disappear: you write it down as a **deviation**, with the reason and who accepts the risk. The rest go into a plan.

```mermaid
flowchart TD
  A[failed rules] --> B{severity?}
  B -->|high| C{fixable on this system?}
  C -->|yes| D[fix now]
  C -->|no| E[record a deviation]
  B -->|medium, low or none| F["plan (quick wins can join today's list)"]
```

### How

You can find the high findings in two places: the web report, or the results file.

**In the report.** On `srv1`'s **Scan reports** page, click `stig-1.html`. You'll find:

- at the top, a summary and the score;
- below it, the **Rule Overview**: every rule with its severity and result;
- a search box, **Search through XCCDF rules**, and tick boxes to show only some results;
- **Group rules by**, which sorts the list by result, by severity, or by any reference such as DISA or the National Institute of Standards and Technology (NIST).

Click a rule's title for its details: description, rationale, references, what the check found on `srv1`, and the fix scripts.

**In the results file.** Each `rule-result` carries a `severity` attribute, so a query can pick out the high failures. `xmllint` (part of `libxml2`) reads Extensible Markup Language (XML) files and can select elements with an XML Path Language (XPath) expression:

```bash on:srv1
xmllint --xpath "//*[local-name()='rule-result'][@severity='high'][*[local-name()='result']='fail']/@idref" /srv/scans/stig-1.xml
```

Read the expression left to right; each part narrows the one before:

| Part | Meaning |
|---|---|
| `//*` | any element, anywhere in the file |
| `[local-name()='rule-result']` | …whose name is `rule-result`. `local-name()` ignores the XML namespaces the file uses, which would otherwise have to be declared in the query |
| `[@severity='high']` | …whose `severity` attribute is `high` |
| `[*[local-name()='result']='fail']` | …and which has a child element `result` whose text is `fail` |
| `/@idref` | from each one, print the `idref` attribute: the rule's id |

**Predict.** Which kinds of rule do you expect among the high-severity failures of a fresh server: SSH, passwords, cryptography, or something else? And how many of them can a container fix?

**Task 3.** Write the failed rules of high severity into `/root/answers/high`, one per line. Give each as its short name (`sshd_disable_root_login`) or its full id; either is accepted:

```bash on:srv1
xmllint --xpath "//*[local-name()='rule-result'][@severity='high'][*[local-name()='result']='fail']/@idref" /srv/scans/stig-1.xml |
  grep -o 'content_rule_[a-z0-9_-]*' | sed 's/content_rule_//' > /root/answers/high
cat /root/answers/high
```

The same query, tidied: `grep -o` keeps only the `content_rule_…` end of each id, `sed` deletes the `content_rule_` prefix to leave the short name, and `>` writes the list to the file. `cat` shows what you wrote.

### What happened

By severity, the 150 failures on the lab machine were 9 high, 130 medium, 8 low and 3 with no severity in the content (9 + 130 + 8 + 3 = 150). The nine high ones:

```text
sysctl_crypto_fips_enabled
configure_crypto_policy
harden_sshd_ciphers_openssh_conf_crypto_policy
ensure_gpgcheck_local_packages
disable_ctrlaltdel_burstaction
disable_ctrlaltdel_reboot
no_empty_passwords
selinux_state
sshd_disable_empty_passwords
```

They fall into three kinds, 5 + 2 + 2:

- **Five are settings on `srv1` itself**, quick to change: no empty passwords, no blank SSH passwords, package signatures checked for local files too, and Ctrl-Alt-Del not rebooting the machine (two rules).
- **Two are about cryptography**: the system-wide crypto policy, which decides which algorithms every program may use, and SSH's ciphers that follow it. The policy is a setting in `srv1`'s own files, so these can be fixed too.
- **Two depend on how the kernel was booted**: FIPS mode and the SELinux state. This is the stand-in from the Scenario: `srv1` runs on the VM's kernel, so nothing on `srv1` can change them. Lab `baseline-scan-deviations` records them as deviations.

The card turns that into a first work list.

```show
title: "Triage: from 150 findings to a first list"
text: "Step through sorting srv1's 150 failed rules by severity, then deciding what happens to each high one."
simplifies: "Severity alone does the sorting here. A real triage also weighs how hard each fix is, what it could break and when there is a maintenance window. Each line is a way findings can go, not a network link."
stage:
  nodes:
    failed: {at: [40, 220], icon: "🧾", label: "150 rules"}
    high: {at: [330, 40], icon: "🔴", label: "CAT I: 9"}
    medium: {at: [330, 160], icon: "🟠", label: "CAT II: 130"}
    low: {at: [330, 280], icon: "🔵", label: "CAT III: 8"}
    unrated: {at: [330, 400], icon: "⚪", label: "no severity: 3"}
    deviation: {at: [660, 20], icon: "📝", label: "record why"}
    fix: {at: [660, 170], icon: "🔧", label: "on srv1, today"}
    later: {at: [660, 360], icon: "🗓", label: "in a plan"}
  links:
    - failed-high
    - failed-medium
    - failed-low
    - failed-unrated
    - high-fix
    - high-deviation
    - medium-fix
    - medium-later
    - low-later
    - unrated-later
tables:
  "first list":
    columns: [rule, severity, "what happens"]
    rows: []
simulate:
  - caption: "Sort first. Every rule carries the severity the STIG gave it, so the 150 failures split into 9 high (Category I), 130 medium (Category II) and 8 low (Category III). 3 rules have no severity in the content. High goes first because a high finding is the most direct path to a compromise."
    send: [{from: failed, to: high, label: "9", color: "#c92a2a"}, {from: failed, to: medium, label: "130", color: "#e8590c", at: 0.2}, {from: failed, to: low, label: "8", color: "#1c7ed6", at: 0.4}, {from: failed, to: unrated, label: "3", color: "#868e96", at: 0.6}]
  - caption: "Five of the nine high ones are settings on srv1 itself, so you can fix them today: no account with an empty password, SSH refusing empty passwords, package signatures checked for local files too, and Ctrl-Alt-Del not rebooting the machine (two rules)."
    send: [{from: high, to: fix, label: "5 high", color: "#c92a2a"}]
    tables: {"first list": {set: [[no_empty_passwords, high, "fix now"], [sshd_disable_empty_passwords, high, "fix now"], [ensure_gpgcheck_local_packages, high, "fix now"], [disable_ctrlaltdel_reboot, high, "fix now"], [disable_ctrlaltdel_burstaction, high, "fix now"]]}}
  - caption: "Two more are cryptography. srv1's system-wide crypto policy, the setting that decides which algorithms every program may use, is still DEFAULT. Changing it works in a container, so these are fixes too."
    send: [{from: high, to: fix, label: "2 high", color: "#c92a2a"}]
    tables: {"first list": {set: [[configure_crypto_policy, high, "fix now"], [harden_sshd_ciphers_openssh_conf_crypto_policy, high, "fix now"]]}}
  - caption: "The last two can't be fixed on srv1. FIPS mode and the SELinux state are decided when a kernel boots, and srv1 is a container running on the VM's kernel. You don't skip them: you write each one down as a deviation, with the reason and who accepts the risk."
    send: [{from: high, to: deviation, label: "2 high", color: "#7048e8"}]
    tables: {"first list": {set: [[sysctl_crypto_fips_enabled, high, "deviation"], [selinux_state, high, "deviation"]]}}
  - caption: "One medium rule joins the list because it is quick and it matters: root may log in over SSH. It is Category II, but closing it is one line in the SSH configuration."
    send: [{from: medium, to: fix, label: "root login", color: "#e8590c"}]
    tables: {"first list": {set: [[sshd_disable_root_login, medium, "fix now"]]}}
  - caption: "The result: a first list of 10. 8 fixes for today (7 high, 1 medium) and 2 deviations to record. The other 129 medium, 8 low and 3 unrated rules aren't ignored; they go into a plan. The next labs work through them: fixes by hand, fixes the scanner writes, and the deviation register."
    send: [{from: medium, to: later, label: "129", color: "#e8590c"}, {from: low, to: later, label: "8", color: "#1c7ed6", at: 0.2}, {from: unrated, to: later, label: "3", color: "#868e96", at: 0.4}]
```

Sorting by severity is the start of a plan, not the plan. A quick medium fix that closes SSH to root can be worth more today than a high one that needs a maintenance window. That is why root login joins the list, and why the next lab, `baseline-scan-fix-by-hand`, starts with it.

```quiz
question: "A high-severity rule fails, and you find it depends on how the kernel was booted, which you can't change on this system. What do you do with it?"
choices:
  - text: "Record it as a deviation: the rule, why it can't be met here, and who accepts the risk"
    correct: true
    why: "The finding stays visible and answered. An auditor sees a decision with a reason, not a gap."
  - text: "Drop it from the list, since nothing can be done"
    why: "A high finding that silently disappears is exactly what an auditor looks for; it needs a written answer."
  - text: "Count it as notapplicable"
    why: "The scanner checked it and it failed. Relabelling a result by hand hides the finding instead of answering it."
```

## Verify

```console
labctl check baseline-scan-first-scan
```

The **Checks** panel runs the same checks.

## Security lens

- A scan report is a map of a system's weak spots. `srv1`'s report says, in one page, that root may log in over SSH: keep reports where only the people fixing them can read them, not on an open share.
- The scanner runs as root and reads every file its content names. Install content from the distribution's signed packages (`rpm -V scap-security-guide` shows if a file changed since), never from a download nobody checked.
- Notice it: `ls -l /srv/scans` and the reports' timestamps show when the last scan ran. A report that is weeks old describes a server that no longer exists.
- Stop the gap: the first scan is a baseline measurement. Lab `baseline-scan-drift` makes it a daily one.

## Further consideration

1. The score went from nothing to 43.5. If a manager asks for "90 by Friday", which findings would you fix to move the number fastest, and why might that be the wrong goal?
2. `notapplicable` came back for 186 rules. Who should decide whether a rule really doesn't apply, the scanner's content or a person, and what evidence would you keep for that decision?

## Reference

- [oscap(8)](https://www.mankier.com/8/oscap): `xccdf eval` with `--profile`, `--results`, `--results-arf` and `--report`; return codes 0, 1 and 2 (Parts 1 and 2).
- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): scanning with a data stream, the HTML report, ARF as the result data stream, the table of XCCDF results (Parts 1 to 3).
- [NISTIR 7275 Rev. 4, XCCDF 1.2](https://csrc.nist.gov/pubs/ir/7275/r4/final): the rule-result element and its result values, the default scoring model (Part 2).
- [ComplianceAsCode, Contributing with content](https://complianceascode.readthedocs.io/en/latest/manual/developer/06_contributing_with_content.html): rule severities high, medium and low as the STIG's CAT I, II and III (Part 3).
- [Bash Reference Manual, Bash Variables](https://www.gnu.org/software/bash/manual/html_node/Bash-Variables.html): `PIPESTATUS`, the exit codes of every command in the last pipeline (Part 1).
- [xmllint(1)](https://gnome.pages.gitlab.gnome.org/libxml2/xmllint.html): `--xpath` (Part 3).
- SCAP Security Guide 0.1.82, `/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml` on `srv1`: the profiles, the 473 selected rules and every count above, measured on the lab (Parts 1 to 3).
