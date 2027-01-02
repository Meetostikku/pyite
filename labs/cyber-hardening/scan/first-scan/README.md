# Your first scan against the STIG profile

## Introduction

**What this lab is about.** A hardening baseline is a list of settings a system must have. Lesson `baseline-primer` tells how the Security Content Automation Protocol (SCAP) came about, after the US government found that every hand-made conversion of a written checklist into a test invited translation error: publish the checklist once, in a form machines read, and let every scanner run the same test. This lab is where you run one, for real, against a new server. The baseline here is the Security Technical Implementation Guide (STIG) that the US Defense Information Systems Agency (DISA) publishes for its operating system, and the first question is simply how far the server is from it.

**Why a published baseline.** Why start from a published baseline at all, rather than your own list? Control CM-6 of Special Publication (SP) 800-53 from the National Institute of Standards and Technology (NIST), configuration settings, asks an organization to set its systems to the most restrictive mode consistent with operational requirements, and to use common secure configurations to do it. Its guidance names STIGs and the United States Government Configuration Baseline as examples of such configurations, developed by vendors, agencies, consortia and others ([NIST SP 800-53 Rev. 5, CM-6](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final)).

A published baseline brings someone else's analysis with it; your own job is the part it can't know, your environment.

**Where it's used today.** The content you scan with comes from the ComplianceAsCode project, which builds it for several Linux distributions. The same profiles also ship as Ansible playbooks, which can run in check mode to evaluate compliance, and as checks for Kubernetes and OpenShift clusters, run by the compliance-operator ([ComplianceAsCode content repository](https://github.com/ComplianceAsCode/content)).

**Where this lab fits.** This is the first hands-on lab of the module "Hardening to a baseline in practice" and the first of six in the scan series on one AlmaLinux server. It measures where the server starts. `baseline-scan-read-findings` then reads one finding in the languages of its different audiences, `baseline-scan-fix-by-hand` and `baseline-scan-remediate` fix findings, `baseline-scan-deviations` records what can't be fixed, and `baseline-scan-drift` keeps the result.

## Before you start

- `baseline-primer`: what a scanner's content is made of. This lab uses only three of its words (rule, profile, result) and explains them again below.
- `compliance-reading-stigs` (35-cyber-compliance): what a Security Technical Implementation Guide (STIG) is, and what its severities mean.
- Working on a Linux command line as root: files and folders, pipes, and searching text.
- Helpful, not required: `baseline-reading-what-a-container-cant-show`, which goes through the rules a lab container can't meet.

Open a terminal on `srv1`; you are `root`. The scans you save in `/srv/scans` can be opened in your browser from the **Scan reports** page of `srv1` (the node window's **Web pages** row).

## Scenario

`srv1` is a new AlmaLinux 10 server, installed and on the network, and nobody has hardened it yet. Before it can hold anything that matters, it must meet the baseline your organization follows. A baseline is a list of settings a system must have, such as "root may not log in over Secure Shell (SSH)". Yours is the STIG that DISA publishes for this operating system.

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
3. **One adjustment makes the scan worth doing.** The lab image installs the AlmaLinux kernel package, `kernel-core`, but never boots it. Without that package the content treats `srv1` as a container image and also skips its SSH, password and banner rules. Lesson `baseline-primer` measured the difference.

The animated cards in this lab are drawings of what the scanner does, step by step. They don't run anything; the commands you type do.

## Concepts for this lab

### The scanner and its content

Think of a building inspector with a checklist. The inspector walks the building, checks each line of the list, and writes down what was found. Here the inspector is OpenSCAP's scanner, `oscap`, and the checklist is a file called the **content**.

`oscap` on its own knows no rules. It reads them from content written in the Security Content Automation Protocol (SCAP), a standard format for security checklists. The content on `srv1` is the SCAP Security Guide (SSG), installed as the package `scap-security-guide`. For this distribution it ships one file, a **data stream**. That one file bundles every rule, every check and every baseline. Lesson `baseline-primer` takes the format apart; this lab needs only three words from it:

- A **rule** is one requirement, such as "root may not log in over SSH". Each rule has a permanent id, like `xccdf_org.ssgproject.content_rule_sshd_disable_root_login`. Each also has a severity: high, medium or low, which are the STIG's Category I, II and III.
- A **profile** is a baseline in the content's own form. It lists the rules it selects, and picks a value for each rule that leaves one open (a timeout, say). The same data stream holds a STIG profile, a Payment Card Industry Data Security Standard (PCI DSS) profile, Center for Internet Security (CIS) profiles and more.
- A **result** is what one rule came to on this system: `pass`, `fail`, `notapplicable` and a few others described in Part 2.

Why keep the inspector and the checklist apart? The checklist format was written so that a single checklist can be used by many organizations and many tools, with any tool that supports the format reading it and asking the questions it contains ([Interagency Report 7275 Rev. 4 §5.1](https://csrc.nist.gov/pubs/ir/7275/r4/final)).

That buys a lot: the same STIG content can be run by OpenSCAP here and by a commercial scanner elsewhere, and their results can be compared. The cost is a second version number to track. A newer content package can select different rules or expect different values, so a result means little without the content version and the profile id that produced it.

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
text: "Step through the first scan of srv1 as the terminal showed it."
simplifies: "Output trimmed: the scan prints one block per rule for all 473 selected rules; only the last block is shown. In the commands, … stands for the STIG profile's id and for the data stream's path; the scan command's last word, that path, is left out."
scene: {type: terminal, host: "root@srv1: /srv/scans", prompt: "#", from: "baseline-scan-first-scan, OpenSCAP 1.4.6 and SSG 0.1.82 on srv1"}
simulate:
  - caption: "First, which content and which scanner. The STIG profile's id, on the line under its title, is what you give the scanner."
    run:
      cmd: "rpm -q scap-security-guide openscap-scanner; oscap info … | grep -A1 'Title: DISA'"
      out: |
        scap-security-guide-0.1.82-2.el10_2.alma.4.noarch
        openscap-scanner-1.4.6-1.el10_3.alma.1.aarch64
        Title: DISA STIG for AlmaLinux OS 10
        Id: xccdf_org.ssgproject.content_profile_stig
      hl: {"xccdf_org.ssgproject.content_profile_stig": info}
  - caption: "The scan resolves the profile, checks each selected rule, and prints a block for each: title, rule id, result. This is the last one."
    run:
      cmd: "oscap xccdf eval --profile … --results stig-1.xml --results-arf stig-1-arf.xml --report stig-1.html"
      out: |
        Title	Verify Permissions on /etc/audit/rules.d/*.rules
        Rule	xccdf_org.ssgproject.content_rule_file_permissions_etc_audit_rulesd
        Result	pass
      hl: {"Result	pass": ok}
  - caption: "Exit code 2: the scan worked, and at least one rule failed. 1 would mean the evaluation itself broke."
    run:
      cmd: "echo \"exit code: ${PIPESTATUS[0]}\""
      out: "exit code: 2"
      hl: {"exit code: 2": warn}
  - caption: "The three files you asked for: results, ARF (twice the size, with what every check collected) and the web report."
    run:
      cmd: ls -l /srv/scans
      out: |
        -rw-r--r-- 1 root root 30544330 Dec 16 03:29 stig-1-arf.xml
        -rw-r--r-- 1 root root  5100881 Dec 16 03:29 stig-1.html
        -rw-r--r-- 1 root root 15240677 Dec 16 03:29 stig-1.xml
      hl: {stig-1-arf.xml: info, stig-1.html: info, stig-1.xml: info}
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

A rule's **platform** is the kind of system it is written for, such as "a machine that boots" or "a system with SSH installed". The scanner tests the platform first.

That is where the stand-in from the Scenario shows up: rules written for a booting machine get `notapplicable` on a container.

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
simplifies: "The count is printed once and read in three steps; the per-rule output of the scan is left out."
scene: {type: terminal, host: "root@srv1: /srv/scans", prompt: "#", from: "baseline-scan-first-scan, OpenSCAP 1.4.6 and SSG 0.1.82 on srv1"}
simulate:
  - caption: "grep -o prints each <result> on its own line; sort puts equal lines together and uniq -c counts each run. fail is the list of findings: 150."
    run:
      cmd: "grep -o '<result>[a-z]*</result>' stig-1.xml | sort | uniq -c"
      out: "    150 <result>fail</result>"
      hl: {"150 <result>fail</result>": bad}
  - caption: "More rules don't apply (notapplicable) than fail: rules for things a container lacks, such as the audit daemon, partitions and a boot loader. Each is a question to answer, not a pass."
    run:
      out: "    186 <result>notapplicable</result>"
      hl: {"186 <result>notapplicable</result>": warn}
  - caption: "600 are not in the profile (notselected). The other four add up to 473 (150 + 186 + 7 + 130): every selected rule got exactly one verdict."
    run:
      out: "      7 <result>notchecked</result>\n    600 <result>notselected</result>\n    130 <result>pass</result>"
      hl: {"600 <result>notselected</result>": muted, "130 <result>pass</result>": ok}
  - caption: "The score is a summary for trend lines, about 43.5 out of 100. It doesn't say which findings matter."
    run:
      cmd: "grep -o '<score [^>]*>[^<]*' stig-1.xml"
      out: '<score system="urn:xccdf:scoring:default" maximum="100.000000">43.498959'
      hl: {"43.498959": info}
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

A failed rule is called a **finding**. 150 findings can't all be fixed today, and they don't matter equally. The STIG gives each rule a severity: Category I (high), II (medium) or III (low). Lesson `compliance-reading-stigs` gives DISA's definition of each. A team usually works through the high ones first, and an auditor will look at them first.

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
simplifies: "Severity alone does the sorting here. A real triage also weighs how hard each fix is, what it could break and when there is a maintenance window. The rules are grouped as the text above groups them."
scene:
  type: tree
  from: "baseline-scan-first-scan, OpenSCAP 1.4.6 and SSG 0.1.82 on srv1"
  nodes:
    - {id: all, label: "150 failed rules"}
    - {id: cat1, parent: all, label: "high (CAT I): 9"}
    - {id: h_set, parent: cat1, label: "5 settings on srv1", hidden: true}
    - {id: h_crypto, parent: cat1, label: "2 crypto policy", hidden: true}
    - {id: h_kernel, parent: cat1, label: "2 set at kernel boot", hidden: true}
    - {id: cat2, parent: all, label: "medium (CAT II): 130"}
    - {id: m_root, parent: cat2, label: "root login over SSH", hidden: true}
    - {id: m_rest, parent: cat2, label: "129 other rules", hidden: true}
    - {id: cat3, parent: all, label: "low (CAT III): 8"}
    - {id: none, parent: all, label: "no severity: 3"}
simulate:
  - caption: "Sort first. Every rule carries the severity the STIG gave it: 9 high (Category I), 130 medium (Category II), 8 low (Category III), and 3 with no severity in the content. High goes first."
    mark: {cat1: {text: "first", tone: bad}}
  - caption: "Five of the nine high ones are settings on srv1 itself: no empty passwords, SSH refusing empty passwords, signatures checked for local packages, and Ctrl-Alt-Del not rebooting (two rules). Fix them today."
    add: [h_set]
    mark: {h_set: {text: "fix now", tone: ok}}
  - caption: "Two are cryptography: the system-wide crypto policy and SSH's ciphers that follow it. The policy is a file on srv1, so these are fixes too."
    add: [h_crypto]
    mark: {h_crypto: {text: "fix now", tone: ok}}
  - caption: "The last two, FIPS mode and the SELinux state, are decided when a kernel boots, and srv1 runs on the VM's kernel. You record each as a deviation, with the reason and who accepts the risk."
    add: [h_kernel]
    mark: {h_kernel: {text: "deviation", tone: warn}}
  - caption: "One medium rule joins today's list because it is quick and it matters: root may log in over SSH (sshd_disable_root_login). Closing it is one line of SSH configuration."
    add: [m_root]
    mark: {m_root: {text: "fix now", tone: ok}}
  - caption: "The result: 8 fixes for today (7 high, 1 medium) and 2 deviations. The other 129 medium, 8 low and 3 unrated rules go into a plan, which the next labs work through."
    add: [m_rest]
    mark: {m_rest: {text: "plan", tone: info}, cat3: {text: "plan", tone: info}, none: {text: "plan", tone: info}}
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

## Summary

- You scanned a freshly installed server against the STIG profile and kept three files: the machine-readable results, a self-contained package for an auditor, and a web report.
- The scanner and its content are separate. Record the content version and the profile id with every result, because a result means little without them.
- Exit code 2 means the scan worked and found failed rules. Only 1 means that the evaluation itself broke.
- The scanner reported 150 failures, 186 rules that don't apply, 7 that need a person and 130 passes. Together they make up the 473 rules the profile selects.
- Rules that don't apply or weren't checked are open questions, not passes. The score is a trend line, not a work list.
- You sorted the findings by severity and split the nine high ones into fixes and deviations. Two of them are settled when the kernel boots, so this server can't change them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Content | The file of rules, checks and baselines that the scanner reads | Concepts for this lab |
| Data stream | The one file that bundles every rule, check and profile | Concepts for this lab |
| Rule | One requirement, with a permanent id and a severity | Concepts for this lab |
| Profile | A baseline in the content's own form: the rules it selects and the values it picks | Concepts for this lab |
| Result | What one rule came to on this system | Concepts for this lab |
| ARF | A wrapper for the results that adds the collected data and a description of the system | Concepts for this lab |
| Platform | The kind of system a rule is written for, tested before the rule | Part 2 — Reading the results |
| Finding | A failed rule, which must be fixed, planned or recorded | Part 3 — What to fix first |
| Deviation | A finding that can't be fixed here, written down with the reason and who accepts the risk | Part 3 — What to fix first |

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
- [NISTIR 7275 Rev. 4, XCCDF 1.2](https://csrc.nist.gov/pubs/ir/7275/r4/final): the rule-result element and its result values, the default scoring model (Part 2); §5.1, one checklist used by many organizations and many tools (Concepts).
- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), control CM-6, configuration settings: the most restrictive mode consistent with operational requirements, common secure configurations, STIGs and the United States Government Configuration Baseline (Introduction).
- [ComplianceAsCode content repository](https://github.com/ComplianceAsCode/content): the Linux distributions the project builds content for, the Ansible playbooks and their check mode, and the Kubernetes and OpenShift content for the compliance-operator (Introduction).
- [ComplianceAsCode, Contributing with content](https://complianceascode.readthedocs.io/en/latest/manual/developer/06_contributing_with_content.html): rule severities high, medium and low as the STIG's CAT I, II and III (Part 3).
- [Bash Reference Manual, Bash Variables](https://www.gnu.org/software/bash/manual/html_node/Bash-Variables.html): `PIPESTATUS`, the exit codes of every command in the last pipeline (Part 1).
- [xmllint(1)](https://gnome.pages.gitlab.gnome.org/libxml2/xmllint.html): `--xpath` (Part 3).
- SCAP Security Guide 0.1.82, `/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml` on `srv1`: the profiles, the 473 selected rules and every count above, measured on the lab (Parts 1 to 3).
