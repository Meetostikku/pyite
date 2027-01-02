# STIGs, SCAP and CIS Benchmarks

## Introduction

**What it is, and the problem it solves.** A control such as National Institute of Standards and
Technology (NIST) Special Publication (SP) 800-53 AC-7 says what must be true: lock an account after too many wrong passwords. It doesn't say
which file to edit on a Red Hat server or which value to type. Somebody has to turn the control into
exact settings for each product, and write down how to check them.

This lesson covers the three most common sources of those settings:

- **Security Technical Implementation Guides (STIGs):** configuration rulebooks published by the
  United States military.
- **Security Content Automation Protocol (SCAP):** the standard formats that let a scanner check
  those rules automatically.
- **Center for Internet Security (CIS) Benchmarks:** community-built hardening guides used across
  industry.

A baseline is like a building code. The law says buildings must resist fire; the code says which
door, which rating, which gap under it; the inspector walks round with a checklist and writes down
what they saw. The analogy stops where the code is one document for every building: there is a STIG
for each product and version, because a door on Red Hat is not a door on Windows.

```mermaid
flowchart TD
  C["SP 800-53 control<br/>AC-7"] --> CCI["CCI<br/>one testable piece"]
  CCI --> SRG["SRG requirement<br/>for all operating systems"]
  SRG --> R["STIG rule<br/>for RHEL 9"]
  R --> S["setting on the server<br/>deny = 3"]
  S --> E["checklist entry<br/>status + evidence"]
```

Each arrow is explained below. A CCI is a Control Correlation Identifier and an SRG a Security
Requirements Guide; each has a section of its own. The worked example throughout is one real rule from the Red Hat
Enterprise Linux (RHEL) 9 STIG: lock an account after three failed logons.

**Where it came from.** The checklists go back to a law. The Cyber Security Research and
Development Act, passed by the United States Congress in November 2002, told NIST to develop a
checklist for each hardware or software system widely used in the federal government, setting
out the settings and options that minimize its security risks. The Act also said a checklist does
not force agencies to adopt its settings. "What a STIG is, and who must follow one" tells how NIST
answered, and where STIGs and CIS Benchmarks fit in that answer.

**Where this lesson fits.** `compliance-primer` opened this module with the chain from risk to a
control, a setting and evidence, and `compliance-reading-nist-controls` read the control catalog.
This lesson takes the next step down the chain: from a control to an exact setting on one product.
The `compliance-controls` labs (`compliance-controls-failed-logins` first) make such settings on a
real server, and `baseline-primer` (36-cyber-hardening) applies whole baselines.

## Before you start

- `compliance-primer`: the chain from an outcome to a control, a setting and evidence, and the
  functions of the Cybersecurity Framework (CSF) 2.0, including Protect, where `PR.AA-03` sits.
- `compliance-reading-nist-controls`: AC-7's statement, its parameters and SP 800-53A's assessment
  methods. The STIG rule in this lesson points back to them.
- How to read a line of a Linux settings file and a simple shell command. The lesson explains the
  ones it uses.

## What a STIG is, and who must follow one

Picture a new server straight out of the box. Many products ship with their stricter security
settings turned off, so that they work for the widest range of customers. NIST puts it bluntly in SP
800-70: many products may be open to attack in their default configuration, and choosing a sensible
set of security settings is hard and slow, even for experienced administrators. Now multiply that by
every administrator, in every agency, working it out alone for every product.

In 2002 the United States Congress told NIST to develop checklists for products in wide federal use
(the Introduction has the details). NIST answered
with the **National Checklist Program** and SP 800-70, its guide, and a public repository on
ncp.nist.gov that hosts or links checklists from vendors, agencies and other groups.

**The decision: write the hardening settings down once per product, and publish them where
everyone can find them, instead of every administrator inventing their own.**

SP 800-70 counts a STIG
as one kind of checklist, alongside hardening guides and benchmarks. It even gives federal civilian
agencies an order to look in: NIST's own checklists first, then those from the Defense Information
Systems Agency (DISA), the National Security Agency or the Cybersecurity and Infrastructure
Security Agency (CISA), then the vendor's, then others in the program's repository. The STIGs and CIS Benchmarks
in this lesson are both answers to that same 2002 problem.

```show
title: Which checklist should a federal civilian agency use?
text: Step through the order SP 800-70 gives a federal civilian agency looking for a product's hardening checklist (NIST SP 800-70 Rev. 5, May 2026).
simplifies: "The precedence is shortened to four rows, and the extra rule for checklists a regulation mandates (such as Part 39 of the Federal Acquisition Regulation) is left out. Every checklist still needs tailoring and testing before it reaches production."
stage:
  nodes:
    product: {at: [40, 200], kind: server, label: new product}
    agency: {at: [280, 200], icon: "🏢", label: civilian agency}
    nist: {at: [560, 20], icon: "🔬", label: NIST}
    gov: {at: [560, 140], icon: "🏛", label: other agencies}
    vendor: {at: [560, 260], icon: "🏭", label: the vendor}
    repo: {at: [560, 380], icon: "📚", label: NCP repository}
  links:
    - product-agency
    - agency-nist
    - agency-gov
    - agency-vendor
    - agency-repo
tables:
  "where to look, in order":
    columns: [order, checklist from, examples]
    rows: []
simulate:
  - caption: "The problem: a product in its default configuration may be open to attack, and picking a sensible set of security settings is hard even for experienced administrators (SP 800-70 §1)."
    ports: {product:agency: {text: default config, tone: bad}}
  - caption: "First choice: a checklist NIST produced, tailored for civilian agencies (SP 800-70, checklist precedence)."
    send:
      - {from: nist, to: agency, label: NIST checklist, color: "#2b8a3e"}
    ports: {nist:agency: {text: 1st choice, tone: ok}}
    tables: {"where to look, in order": {set: [["1", NIST, "NIST-produced checklists"]]}}
  - caption: "If NIST has none, a checklist from another government agency (SP 800-70, checklist precedence)."
    send:
      - {from: gov, to: agency, label: government checklist}
    ports: {gov:agency: {text: "2nd · STIGs", tone: info}}
    tables: {"where to look, in order": {set: [["2", other agencies, "DISA (STIGs), CISA, others"]]}}
  - caption: "If there is no government checklist, the vendor's own (SP 800-70, checklist precedence)."
    send:
      - {from: vendor, to: agency, label: vendor guide}
    ports: {vendor:agency: {text: 3rd, tone: muted}}
    tables: {"where to look, in order": {set: [["3", the vendor, "vendor-produced guides"]]}}
  - caption: "Last, other checklists posted in the program's repository. Whichever is chosen, it is tailored to the system's own risk before use (SP 800-70, checklist precedence)."
    send:
      - {from: repo, to: agency, label: other posted checklist}
      - {from: agency, to: product, label: "tailored settings", at: 0.8, color: "#2b8a3e"}
    ports: {repo:agency: {text: 4th, tone: muted}, product:agency: {text: tailored first, tone: ok}}
    tables: {"where to look, in order": {set: [["4", other posted checklists, "consortia, academia"]]}}
```

A **Security Technical Implementation Guide (STIG)** is a list of configuration rules for one
product, such as an operating system, a database or a router. The Defense Information Systems Agency
(DISA), an agency of the United States Department of Defense (DoD), publishes them. Each rule says what to check, how to check it, and how to fix it.

**Who must follow them.** The mandate comes from DoD Instruction (DoDI) 8500.01, *Cybersecurity*
(2014, Change 1 in 2019). Enclosure 2 gives DISA the job: its director "develops and maintains
control correlation identifiers (CCIs), security requirements guides (SRGs), security technical
implementation guides (STIGs)".

It also tells the head of every DoD component to "ensure that all DoD IT under their purview
complies with applicable STIGs". Any exception must be "documented and approved by the responsible"
authorizing official (AO), the senior person who accepts a system's risk. So STIGs are mandatory on
DoD systems, and any exception is a signed, recorded decision.

**Who else uses them.** Anyone. DISA's process guide describes STIGs as configuration guidance for
the DoD "and other federal agencies", and any company may adopt public STIGs as a strict hardening
guide. Public catalogs such as [stigviewer.com](https://www.stigviewer.com/),
[stigaview.com](https://stigaview.com/) and the ComplianceAsCode repository let anyone read them
without an account.

Each STIG carries a version and release number. This lesson uses the *Red Hat Enterprise Linux 9
STIG*, Version 2, Release 10 (`V2R10`), posted on 5 October 2026 with a benchmark date of 30
September 2026. Its 445 rules cover everything from disk encryption to the login banner. Recent STIG
files say "Department of War (DoW)" in their descriptions; DoDI 8500.01 still says DoD, and this
lesson does too.

```quiz
question: "A hospital with no defense contracts hardens its Linux servers with the RHEL 9 STIG. Is that allowed, and is it required?"
choices:
  - text: "Allowed, not required: public STIGs are free for anyone to use as a hardening guide"
    correct: true
    why: "DoDI 8500.01 makes STIGs mandatory for DoD information technology only; anyone may adopt public STIGs voluntarily."
  - text: "Not allowed: STIGs may only be used on DoD systems"
    why: "Public STIGs are freely available for any organization to use as a hardening guide."
  - text: "Required, because every United States organization must follow DISA's guides"
    why: "DISA's authority comes from a DoD instruction, which binds DoD components, not private hospitals."
```

```show
title: Who makes STIGs, who must follow them, who may
text: Step through the mandate in DoDI 8500.01, from the instruction to DISA, a DoD component, its authorizing official and everyone else.
simplifies: "The instruction's other duties are left out; one STIG stands for all of them."
scene:
  type: ladder
  from: "DoDI 8500.01 Enclosure 2 (2014, Change 1 2019); DISA Vendor STIG Process Guide V4R3"
  parties: [{dodi: DoDI 8500.01}, {disa: DISA}, {comp: DoD component}, {ao: authorizing official}, {other: anyone else}]
simulate:
  - caption: "Enclosure 2 gives DISA the job: its director develops and maintains CCIs, SRGs and STIGs."
    send:
      - {from: dodi, to: disa, label: "develop CCIs, SRGs, STIGs", color: "#1c7ed6"}
  - caption: "DISA publishes a STIG per product and version, such as the RHEL 9 STIG V2R10 with 445 rules. Each rule says what to check, how to check it and how to fix it."
    send:
      - {from: disa, to: comp, label: "RHEL 9 STIG V2R10", color: "#1c7ed6"}
    mark: {disa: "445 rules"}
  - caption: "The same instruction tells the head of every DoD component to ensure all DoD IT under them complies with applicable STIGs."
    send:
      - {from: dodi, to: comp, label: "comply with applicable STIGs", color: "#c92a2a"}
    mark: {comp: {text: mandatory, tone: warn}}
  - caption: "Any exception must be documented and approved by the authorizing official, the senior person who accepts the system's risk."
    send:
      - {from: comp, to: ao, label: "exception, documented", color: "#e8590c"}
      - {from: ao, to: comp, label: "approved, recorded", color: "#2b8a3e", at: 0.8}
  - caption: "Everyone else may use public STIGs voluntarily: other federal agencies, and any company that wants a strict hardening guide. Mandatory on DoD systems; a choice everywhere else."
    send:
      - {from: disa, to: other, label: "public STIGs, read without an account", color: "#2b8a3e"}
    mark: {other: {text: voluntary, tone: ok}}
```

## Reading one rule

A STIG rule is a small form with fixed fields. Here is the lockout rule from the RHEL 9 STIG `V2R10`,
copied from DISA's file:

| Field | Value | What it is for |
|---|---|---|
| Vul ID (Group ID) | `V-258054` | The rule's stable number. It stays the same across releases, so a checklist from last quarter still matches. |
| Rule ID | `SV-258054r958736_rule` | The rule's number plus a revision (`r958736`). It changes when DISA edits the rule's text. |
| STIG ID | `RHEL-09-411075` | The human-friendly name: product, version and a section number. Auditors often quote this one. |
| SRG requirement | `SRG-OS-000329-GPOS-00128` | The general operating system requirement this rule implements (next sections). |
| CCIs | `CCI-000044`, `CCI-002238` | Control Correlation Identifiers: the links back to SP 800-53. |
| Severity | medium (CAT II) | How bad an open finding is. |
| Title | "RHEL 9 must automatically lock an account when three unsuccessful logon attempts occur." | The requirement in one sentence. |

The **discussion** says why the rule exists. For this one it reads: "By limiting the number of failed
logon attempts, the risk of unauthorized system access via user password guessing, otherwise known
as brute-force attacks, is reduced. Limits are imposed by locking the account."

Before the check, one piece of background. On Linux, failed logons are counted by `pam_faillock`,
a Pluggable Authentication Modules (PAM) module. Programs that log people in (`sshd`, `login`, `su`,
`sudo`) don't check passwords themselves; they hand the job to PAM.

`pam_faillock` keeps a record of
each user's failed logons and locks the account when the count reaches a limit. It reads that limit
from its settings file, `/etc/security/faillock.conf`, as the value of `deny`. So "lock after three
failed logons" becomes, on RHEL 9, "that file says `deny = 3`". The lab
`compliance-controls-failed-logins` explains the PAM stack in full.

The **check text** is the test, written so two assessors get the same answer:

> Verify RHEL 9 is configured to lock an account after three unsuccessful logon attempts with the
> command:
>
> `$ grep 'deny =' /etc/security/faillock.conf`
>
> `deny = 3`
>
> If the "deny" option is not set to "3" or less (but not "0"), is missing or commented out, this is
> a finding.

The **fix text** is the remedy:

> Configure RHEL 9 to lock an account when three unsuccessful logon attempts occur.
>
> Add/modify the "/etc/security/faillock.conf" file to match the following line:
>
> `deny = 3`

The check command asks the settings file which limit it holds:

- `$`: the shell prompt, printed by the system, not typed.
- `grep`: prints every line in a file that matches a text pattern.
- `'deny ='`: the exact text to search for, in quotes so the shell keeps the space inside the
  pattern.
- `/etc/security/faillock.conf`: the settings file for `pam_faillock`.
- `deny = 3`: the output you hope to see, one line saying accounts lock after 3 consecutive failed
  attempts. A line that starts with `#` would also match the pattern, which is why the check text
  then says what a commented-out line means.

Read the last sentence of the check text closely, because it decides the verdict. Values of 1, 2 or
3 pass. A value of 0 fails (on `pam_faillock`, 0 disables the lockout), and a commented-out line
starting with `#` fails too. You configure and test `faillock.conf` yourself in
`compliance-controls-failed-logins`.

Notice what the STIG has done to AC-7. SP 800-53 leaves the number of attempts as an
organization-defined blank, and the STIG fills it in for every DoD system at once. The time window
lives in a separate rule, `RHEL-09-411085` (`fail_interval = 900`, 15 minutes).

<details class="deeper"><summary>Going deeper: the same limit on a router</summary>

A router has no `faillock.conf`, so its STIG says the same thing in the router's own language. DISA's
STIG for Cisco routers, listed as `Cisco IOS XE Router NDM Security Technical Implementation Guide`
(dated 11 February 2026; NDM stands for Network Device Management), has this rule, as shown on
[stigviewer.com](https://www.stigviewer.com/stigs/cisco_ios_xe_router_ndm/2026-02-11/finding/V-215813):

| Field | Value |
|---|---|
| Vul ID | `V-215813` |
| Rule ID | `SV-215813r960840_rule` |
| STIG ID | `CISC-ND-000150` |
| CCI | `CCI-000044` |
| Severity | medium |
| Title | "The Cisco router must be configured to enforce the limit of three consecutive invalid logon attempts, after which time it must lock out the user account from accessing the device for 15 minutes." |

Its check text asks the assessor to "Review the Cisco router configuration" for this line:

```text
login block-for 900 attempts 3 within 120
```

The check text explains it in a note: the line "will block any login attempt for 15 minutes after
three consecutive invalid logon attempts within a two-minute period". Read it word by word:

- `login block-for 900`: block logins for 900 seconds (15 minutes);
- `attempts 3`: after three invalid logon attempts;
- `within 120`: counted inside a 120-second (two-minute) period.

The fix text gives the same command as typed on an example router called R2, where `R2(config)#` is
the prompt the router prints:

```text
R2(config)#login block-for 900 attempts 3 within 120
```

Compare it with the Linux rule. The CCI is the same, `CCI-000044` (AC-7 a), so both results count as
evidence for the same part of the same control. The severity is the same, medium. What differs is
how you check: on Linux you run one command and read one line; on the router you read its
configuration. The method, reading the check text's exact words and recording what you saw, is the
same.

</details>

```show
title: The fields of one STIG rule, and what each one points at
text: Step through RHEL-09-411075 field by field, from its identifiers to the server it is checked on.
simplifies: The rule's fields are gathered in one table and the documents it points at are drawn as boxes; in DISA's file the rule is one XML element with these fields, plus some that are empty for this rule (false positives, mitigations).
stage:
  nodes:
    stig: {at: [40, 130], icon: "📘", label: "RHEL 9 STIG V2R10"}
    rule: {at: [260, 130], icon: "📄", label: "V-258054"}
    srg: {at: [260, 20], icon: "📗", label: "OS requirement guide"}
    nist: {at: [480, 20], icon: "📖", label: "SP 800-53"}
    host: {at: [480, 240], kind: server, label: "a RHEL 9 server"}
  links:
    - stig-rule
    - rule-srg
    - srg-nist
    - rule-host
tables:
  "rule V-258054":
    columns: [field, value]
    rows:
      - [STIG ID, RHEL-09-411075]
simulate:
  - caption: "The STIG holds 445 rules. This one's Vul ID, V-258054, stays fixed from release to release, so it names the table. Its Rule ID adds a revision number (r958736) that changes whenever DISA edits the rule's text, and RHEL-09-411075 is the STIG ID people quote."
    send:
      - {from: stig, to: rule, label: "1 of 445", color: "#1c7ed6"}
    tables: {"rule V-258054": {set: [[Rule ID, SV-258054r958736_rule]]}}
  - caption: Its group title names the general requirement it implements, SRG-OS-000329-GPOS-00128, from the guide written for all operating systems.
    send:
      - {from: rule, to: srg, label: "implements", color: "#1c7ed6"}
    tables: {"rule V-258054": {set: [[SRG, SRG-OS-000329-GPOS-00128]]}}
  - caption: Two CCIs carry it back to SP 800-53, to parts a and b of AC-7.
    send:
      - {from: srg, to: nist, label: "CCI-000044, CCI-002238", color: "#1c7ed6"}
    tables: {"rule V-258054": {set: [[CCIs, "CCI-000044, CCI-002238"]]}}
  - caption: DISA rates it medium, CAT II, and the discussion gives the reason, password guessing.
    tables: {"rule V-258054": {set: [[severity, medium (CAT II)]]}}
  - caption: The check text is run on a server; the fix text says what to write in faillock.conf if the check fails.
    send:
      - {from: rule, to: host, label: "grep 'deny ='", color: "#e8590c"}
    ports: {host:rule: {text: "deny = 3 ?", tone: info}}
    tables: {"rule V-258054": {set: [[check, "deny 1 to 3, present"], [fix, "deny = 3"]]}}
  - caption: "That is the whole rule: identifiers to find it, links up to its requirement and to AC-7, a severity, and a check and a fix you can run on one server. The checklist card further down runs this check on a server and records the verdict."
```

```quiz
question: "DISA edits the check text of a STIG rule in a new release. Which identifier changes?"
choices:
  - text: "The Rule ID, which gets a new revision number"
    correct: true
    why: "The r-number in the Rule ID (for example `SV-258054r958736_rule`) tracks edits to the rule; the Vul ID stays the same so old checklists still line up."
  - text: "The Vul ID, so it becomes a new vulnerability"
    why: "The Vul ID is the stable key across releases; a new Vul ID means a new rule, not an edited one."
  - text: "The STIG ID, because it names the release"
    why: "The STIG ID names the product, version and section; the release number is on the STIG as a whole."
```

```quiz
question: "A STIG rule's check text says: 'If the deny option is not set to 3 or less (but not 0), is missing or commented out, this is a finding.' On a server, the check prints `deny = 0`. What is the verdict?"
choices:
  - text: "Open (a finding): the check text explicitly excludes 0"
    correct: true
    why: "The check text rules 0 out explicitly, so the rule is Open on this server."
  - text: "Not a Finding: 0 is less than 3"
    why: "The check text says 3 or less but not 0; an assessor goes by its exact words."
  - text: "Not Applicable, because the value is unusual"
    why: "Not Applicable is for a rule that doesn't apply to the system at all; a wrong value is a finding."
```

## Severity: CAT I, II and III

Not every open rule is equally urgent. DISA gives each one a severity Category (CAT) code, defined in
its *Vendor STIG Process Guide* (Version 4, Release 3, April 2025):

| Category | DISA's definition | Example from the RHEL 9 STIG |
|---|---|---|
| CAT I | "Any vulnerability, the exploitation of which will directly and immediately result in loss of confidentiality, availability, or integrity." | `RHEL-09-611025`, "must not allow blank or null passwords" |
| CAT II | "Any vulnerability, the exploitation of which has a potential to result in loss of confidentiality, availability, or integrity." | `RHEL-09-411075`, the lockout rule above: guessing is possible, not certain |
| CAT III | "Any vulnerability, the existence of which degrades measures to protect against loss of confidentiality, availability, or integrity." | `RHEL-09-231025`, "must use a separate file system for /var/log" |

Read the verbs: CAT I *will* directly and immediately cause a loss, CAT II *has a potential* to, and
CAT III only *degrades* protection. In DISA's files each rule stores its category as a severity word,
`high`, `medium` or `low`, and checklist tools show those as CAT I, II and III. Of the RHEL 9
STIG's 445 rules, 29 are high, 401 medium and 15 low.

```mermaid
flowchart TD
  Q1{"If exploited, does it directly<br/>and immediately cause a loss?"} -->|yes| C1["CAT I · high"]
  Q1 -->|no| Q2{"Could exploiting it<br/>lead to a loss?"}
  Q2 -->|yes| C2["CAT II · medium"]
  Q2 -->|no, it weakens<br/>other protections| C3["CAT III · low"]
```

The category says how fast to act and what the authorizing official will ask about. An assessor may
override a rule's severity in a checklist, and must record a reason so the change is on the record.

<details class="deeper"><summary>Going deeper: the same requirement, two categories</summary>

The Canonical Ubuntu 24.04 STIG implements the same operating system requirement,
`SRG-OS-000329-GPOS-00128`, as rule `UBTU-24-200610` with the same two CCIs. In its Version 1,
Release 6 (benchmark date 1 July 2026) that rule is rated `low`, CAT III, and its fix also sets
`unlock_time = 0` (locked until an administrator releases it) in the same file.

Different product
teams can weigh the same requirement differently; you follow the STIG for the product in front of
you. Release 7 (dated 9 September 2026), the current one, keeps the rating, the two CCIs and the
`unlock_time = 0` fix.

</details>

```quiz
question: "An open rule lets anyone on the network log in as root with no password. Which category fits DISA's wording?"
choices:
  - text: "CAT I: exploiting it directly and immediately loses confidentiality, integrity and availability"
    correct: true
    why: "No guessing or second step is needed, which is what 'directly and immediately' describes."
  - text: "CAT II, because it only has a potential to cause a loss"
    why: "Potential fits a weakness that still needs work to exploit, like a lockout that is missing; this one needs none."
  - text: "CAT III, because it only weakens other protections"
    why: "CAT III is for a missing layer that degrades other measures; here the account is open outright."
```

## The CCI: from a rule back to 800-53 and the CSF

A STIG rule needs to say which control it serves, or an assessor can't use it as evidence for a
control. DISA does that with a **Control Correlation Identifier (CCI)**: a number for one single,
testable statement inside an SP 800-53 control. AC-7 has two parts, so it gets (at least) two CCIs.
From DISA's CCI list:

| CCI | DISA's definition | SP 800-53 Rev. 5 |
|---|---|---|
| CCI-000044 | "Enforce the organization-defined limit of consecutive invalid logon attempts by a user during the organization-defined time period." | AC-7 a |
| CCI-002238 | "Automatically lock the account or node for either an organization-defined time period, until the locked account or node is released by an administrator, or delays the next logon prompt…" | AC-7 b |

Rule `RHEL-09-411075` lists both CCIs, so a passing result is evidence for both parts of AC-7. One
more hop reaches the NIST Cybersecurity Framework (CSF) 2.0. NIST's CSF 2.0 Reference Tool lists
AC-7 (SP 800-53 release 5.2.0) as an informative reference for subcategory `PR.AA-03`, "Users,
services, and hardware are authenticated". That second link is NIST's, not DISA's: the CCI stops at
the 800-53 control, and NIST's crosswalk takes it to the CSF.

```show
title: How a CCI ties one STIG rule to AC-7 and the CSF
text: Step through the chain from the rule on a server to the outcome a manager reports.
simplifies: Each identifier is one box and each mapping one arrow. Real crosswalks are many-to-many; AC-7 is only one of the controls NIST lists for PR.AA-03.
stage:
  nodes:
    rule: {at: [40, 130], icon: "📄", label: "RHEL-09-411075"}
    c44: {at: [260, 40], icon: "🔗", label: "CCI-000044"}
    c38: {at: [260, 220], icon: "🔗", label: "CCI-002238"}
    ac7: {at: [480, 130], icon: "📖", label: "AC-7 (SP 800-53)"}
    csf: {at: [700, 130], icon: "🎯", label: "CSF PR.AA-03"}
  links:
    - rule-c44
    - rule-c38
    - {c44-ac7: part a}
    - {c38-ac7: part b}
    - ac7-csf
tables:
  "what the rule's result supports":
    columns: [level, item]
    rows: []
simulate:
  - caption: The rule passes on a server. On its own that says one file holds deny = 3.
    tables: {"what the rule's result supports": {set: [[STIG rule, "RHEL-09-411075 passed"]]}}
  - caption: Its first CCI is the limit of consecutive invalid attempts, AC-7 part a.
    send:
      - {path: [rule, c44, ac7], label: "the limit", color: "#1c7ed6"}
    tables: {"what the rule's result supports": {set: [["800-53", "AC-7 a: limit enforced"]]}}
  - caption: Its second CCI is the automatic lock when the limit is passed, AC-7 part b.
    send:
      - {path: [rule, c38, ac7], label: "the lock", color: "#1c7ed6"}
    tables: {"what the rule's result supports": {set: [["800-53", "AC-7 a and b"]]}}
    ports: {ac7:c44: {text: "a ✓", tone: ok}, ac7:c38: {text: "b ✓", tone: ok}}
  - caption: NIST's CSF 2.0 Reference Tool lists AC-7 under PR.AA-03, so the same result is one piece of evidence for that outcome.
    send:
      - {from: ac7, to: csf, label: "informative reference", color: "#2b8a3e"}
    tables: {"what the rule's result supports": {set: [[CSF 2.0, "PR.AA-03 (in part)"]]}}
  - caption: Read backwards, the chain answers an auditor's question, "how do you meet AC-7 on RHEL 9?", with one rule ID and its evidence.
    send:
      - {path: [csf, ac7, c44, rule], label: "which setting?", color: "#c2255c"}
```

```quiz
question: "A single lockout STIG rule passes and maps through its CCIs to an authentication control, which is an informative reference for a CSF authentication outcome. Why can't you say the server meets the whole CSF outcome?"
choices:
  - text: "A CSF outcome is supported by many controls and settings; one lockout rule is only part of the evidence"
    correct: true
    why: "The chain is many-to-many: authentication also needs strong credentials, multi-factor sign-in and more, each with its own rules."
  - text: "Because the CCI points to the wrong control"
    why: "The rule's CCIs point to the exact control parts it tests, but that control is only one piece of the wider outcome."
  - text: "Because the CSF has nothing to do with SP 800-53"
    why: "NIST publishes SP 800-53 as an informative reference for the CSF 2.0 subcategories."
```

## SRGs: the requirement before the product

DISA can't write a STIG the day a product ships, and many products never get one. So it first writes
a **Security Requirements Guide (SRG)** for a whole kind of technology: operating systems,
databases, web servers or network devices. An SRG requirement says what any product of that kind
must do, without product-specific commands. A STIG then turns each SRG requirement into concrete
check and fix text for one product and version.

That is why the lockout rule's group title is `SRG-OS-000329-GPOS-00128`, from the *General Purpose
Operating System SRG* (currently Version 3, Release 4). The Ubuntu STIG's lockout rule carries the
same one. When no STIG exists for a product, DISA's frequently asked questions page gives the fallback order.
First, check for an earlier version's STIG. Otherwise, use "the most relevant" SRG with vendor
documentation to fill in how.

```mermaid
flowchart TD
  G["General Purpose Operating System SRG<br/>SRG-OS-000329-GPOS-00128"] --> R9["RHEL 9 STIG<br/>RHEL-09-411075"]
  G --> U["Ubuntu 24.04 STIG<br/>UBTU-24-200610"]
  G --> N["a product with no STIG<br/>the SRG itself + vendor guide"]
```

```quiz
question: "Your team deploys a new Linux distribution that has no STIG. What does DISA's guidance point you to?"
choices:
  - text: "The STIG for an earlier version if there is one, otherwise the matching SRG plus the vendor's documentation"
    correct: true
    why: "That is the order DISA's STIG questions page gives; the SRG states the requirements, the vendor guide says how to meet them."
  - text: "Nothing applies until DISA writes a STIG"
    why: "The SRG's requirements still apply; deploying without a STIG needs the approving authority's sign-off, not an exemption from the requirements."
  - text: "Any CIS Benchmark, which replaces the SRG"
    why: "A CIS Benchmark can help with how, but for DoD it does not replace DISA's requirements."
```

## Checklists: recording the verdict and the evidence

A STIG is the rulebook; a **checklist** is one system's answer sheet. An assessor builds a checklist
from the STIG for a specific host and records the result of every rule in it. Each rule in a
checklist gets one of four statuses:

| Status | Meaning | For V-258054 |
|---|---|---|
| Not Reviewed | nobody has assessed it yet; every rule starts here | the checklist was just created |
| Not a Finding | the check passed | `deny = 3` is set and not commented out |
| Open | the check failed: a finding | the line is missing, or says `deny = 0` or `deny = 5` |
| Not Applicable | the rule doesn't apply to this system | only where a rule's text allows it; the window rule says so for an approved central account system |

A status alone proves nothing. Each rule also has **Finding Details**, where the assessor records
what they ran and what came back, and **Comments**, for context such as a ticket number or an
accepted risk. Together with the checklist's **target data** (host name, address, role), that is the
evidence an authorizing official reads. A checklist of a few hundred "Not a Finding" marks with
empty Finding Details is a claim, not evidence.

```show
title: An assessor works through V-258054 on app1
text: "Step through one rule from the check text to a closed finding with fresh evidence. The commands ran on PYITE's RHEL-family image, standing in for app1."
simplifies: "One rule, one server and one assessor. The run is on pyite/linux-el (AlmaLinux 10.3), whose faillock.conf ships the same commented default line as RHEL 9. Fixes really go through change control."
scene:
  - {type: terminal, host: "assessor → app1", prompt: "#", from: "throwaway run on pyite/linux-el (AlmaLinux 10.3), baseline-scan-first-scan's srv1"}
  - type: table
    from: "the checklist statuses: DISA STIG checklist format (this lesson's table above)"
tables:
  "checklist: V-258054":
    columns: [field, value]
    rows:
      - [status, Not Reviewed]
      - [finding details, "(empty)"]
simulate:
  - caption: "The assessor reads the check text in the checklist, not from memory: the verdict depends on its exact words, 3 or less but not 0, on a line that isn't commented out."
    mark: {"checklist: V-258054": {status: muted}}
  - caption: "They run the check's command on app1. The only line that comes back is commented out, so the setting is not set, whatever the module's own default may be."
    run:
      cmd: grep 'deny =' /etc/security/faillock.conf
      out: "# deny = 3"
      hl: {"# deny = 3": bad}
  - caption: "The assessor marks the rule Open and pastes the command, its output and the time into Finding Details."
    tables: {"checklist: V-258054": {set: [[status, Open], [finding details, "grep: '# deny = 3' (commented)"]]}}
    mark: {"checklist: V-258054": {status: bad}}
  - caption: "The administrator applies the fix text, an uncommented deny = 3 in /etc/security/faillock.conf, under a change ticket."
    run:
      cmd: "sed -i 's/^# deny = 3/deny = 3/' /etc/security/faillock.conf"
      out: ""
  - caption: "The assessor runs the same check again; the old output is not evidence of the new state."
    run:
      cmd: grep 'deny =' /etc/security/faillock.conf
      out: "deny = 3"
      hl: {"deny = 3": ok}
  - caption: "The rule becomes Not a Finding, with the new output in Finding Details and the ticket number in Comments. The checklist now holds evidence of the fixed state, which is what the authorizing official reads."
    tables: {"checklist: V-258054": {set: [[status, Not a Finding], [finding details, "grep: 'deny = 3'"], [comments, change ticket number]]}}
    mark: {"checklist: V-258054": {status: ok}}
```

```mermaid
stateDiagram-v2
  [*] --> NotReviewed
  NotReviewed --> NotAFinding: check passes
  NotReviewed --> Open: check fails
  NotReviewed --> NotApplicable: rule doesn't apply
  Open --> NotAFinding: fixed, then checked again
```

```quiz
question: "A colleague marks a STIG rule Not a Finding on 40 servers and leaves Finding Details empty. What is wrong?"
choices:
  - text: "Nothing in the checklist shows what was checked or what the servers returned, so there is no evidence"
    correct: true
    why: "Finding Details hold the command and its output; without them the authorizing official only has a claim."
  - text: "Not a Finding needs an override reason"
    why: "An override reason is for changing a rule's severity, not for marking a passing status."
  - text: "They should have marked it Not Applicable instead"
    why: "Not Applicable is only for rules whose own conditions don't apply to the system."
```

## SCAP: letting a scanner do the checking

Checking 445 rules by hand on every server is slow and error-prone. The **Security Content
Automation Protocol (SCAP)** is NIST's suite of standard formats that let a scanner read a
checklist, test a machine and write results other tools can read. Its current specification is NIST
SP 800-126 Revision 4, *SCAP Version 1.4* (June 2026). DISA's benchmarks are still labeled SCAP
1.3, the version defined by Revision 3. Four of its parts matter here:

- **Extensible Configuration Checklist Description Format (XCCDF)**: "a language for authoring
  security checklists/benchmarks and for reporting results of evaluating them". It holds the rule
  list, titles, severities, profile selections, and the pass or fail results afterwards.
- **Open Vulnerability and Assessment Language (OVAL)**: "a language for representing system
  configuration information, assessing machine states, and reporting assessment results". It is the
  machine-readable test behind a rule.
- **Common Platform Enumeration (CPE)**: standard names for products, so a scanner knows a benchmark
  is for Red Hat Enterprise Linux 9 and not some other system.
- **Common Configuration Enumeration (CCE)**: standard identifiers for configuration settings, so
  two benchmarks can refer to the exact same setting.

SCAP also includes Common Vulnerabilities and Exposures (CVE) names and scoring systems for software
flaws; those belong to vulnerability scanning, in a later module.

Why one suite instead of each tool's own format? NIST gives SCAP's goals as "standardizing system
security management, promoting interoperability of security products, and fostering the use of
standard expressions of security content" ([SP 800-126 Rev. 3, Executive
Summary](https://doi.org/10.6028/NIST.SP.800-126r3)).

The effect is that the people who write a
checklist and the people who write a scanner don't have to be the same: content in the standard
formats can run in any scanner that implements them, which is how the open-source tools below can
use SCAP content too.

For the lockout rule, DISA's *RHEL 9 STIG SCAP Benchmark* `V2R10` holds an OVAL test matching the
check text. It reads `/etc/security/faillock.conf` and looks for an uncommented `deny` line with a
number from 1 to 3. Specifically, it matches the regular expression `^\s*deny\s*=\s*([\d]+)\s*$`:

- `^` and `$` anchor the match to the start and end of the line, so a commented line starting with `#` cannot match.
- `\s*` allows zero or more spaces around `deny` and `=`.
- `([\d]+)` captures one or more digits as the value.

The test passes only if that captured number is "less than or equal" to 3 and "greater than" 0.

```show
title: One automated check, from benchmark to result
text: Step through a SCAP scanner evaluating V-258054 on app1.
simplifies: One rule and one file. A real scan evaluates hundreds of rules in one run and writes one results file; the benchmark, OVAL and CPE parts travel together in one SCAP data stream.
stage:
  nodes:
    bench: {at: [40, 40], icon: "📦", label: "SCAP benchmark"}
    scan: {at: [280, 130], icon: "🔍", label: "scanner"}
    app1: {at: [520, 130], kind: server, label: "app1 · RHEL 9"}
    res: {at: [40, 230], icon: "📄", label: "XCCDF results"}
  links:
    - bench-scan
    - scan-app1
    - scan-res
tables:
  "scan of app1":
    columns: [rule, result]
    rows: []
simulate:
  - caption: The scanner loads the benchmark. Its CPE platform says the content is for RHEL 9, and the profile chosen says which XCCDF rules to run.
    send:
      - {from: bench, to: scan, label: "XCCDF + OVAL + CPE", color: "#1c7ed6"}
  - caption: For V-258054 the XCCDF rule points to its OVAL definition. The scanner collects the lines of faillock.conf that match the deny pattern.
    send:
      - {from: scan, to: app1, label: "read faillock.conf", color: "#e8590c"}
      - {from: app1, to: scan, label: "deny = 3", color: "#c2255c", at: 0.9}
  - caption: OVAL compares the value with its two states, at most 3 and more than 0. Both hold, so the definition is true.
    ports: {scan:app1: {text: "3 ≤ 3, 3 > 0", tone: ok}}
  - caption: "The scanner writes pass for the rule into an XCCDF results file, which checklist tools can import. The benchmark's other 392 rules run the same way in the same scan, each with its own result."
    send:
      - {from: scan, to: res, label: "V-258054: pass", color: "#2b8a3e"}
    tables: {"scan of app1": {set: [[V-258054, pass], ["392 other benchmark rules", "pass or fail, each"]]}}
  - caption: "The STIG's 52 other rules have no OVAL test, so they are not in the benchmark at all and the scan says nothing about them. They stay Not Reviewed until a person checks them by hand."
    tables: {"scan of app1": {set: [["52 STIG rules not in benchmark", "not scanned"]]}}
  - caption: "The result: one scan answers 393 of the STIG's 445 rules. The checklist is complete only when a person has also assessed the other 52, which is why a clean scan is never the whole checklist."
```

**Benchmarks versus manual STIG rules.** DISA publishes two files per product. The *STIG* holds
every rule with human check text. The *SCAP benchmark* holds only the rules a machine can test: for
RHEL 9 `V2R10`, 393 of the 445. The other 52 need a person, for example to judge whether a
documented process exists or a value fits the site's own policy. A clean scan is therefore never the
whole checklist.

Keeping the rule (XCCDF) apart from its test is what makes room for those human checks in the
standard itself. An XCCDF rule points to a check in a "checking system", and SCAP standardizes two:
OVAL for machine checks, and the Open Checklist Interactive Language (OCIL), whose questionnaires
can give "step-by-step directions for manually examining a system".

The specification adds that
OCIL questionnaires "SHOULD NOT be used if OVAL can perform the same check correctly" ([SP 800-126
Rev. 3 §3.2.4.2 and §5.2](https://doi.org/10.6028/NIST.SP.800-126r3)). A machine check, where one
is possible, is preferred to asking a person.

**Open-source tools.** You don't need DISA's own scanner to use SCAP. **OpenSCAP** is an open-source
SCAP scanner (`oscap`). The **SCAP Security Guide (SSG)**, developed in the ComplianceAsCode
project, supplies open-source content for it. It includes DISA STIG and CIS profiles for RHEL 9 and
many other Linux systems, along with generated Bash and Ansible fixes for each rule. Module
36-cyber-hardening scans PYITE servers with both.

```quiz
question: "A SCAP scan of a RHEL 9 server with DISA's benchmark shows every rule passing. Is the STIG checklist complete?"
choices:
  - text: "No: the benchmark only holds the rules a machine can test, and the rest still need a person"
    correct: true
    why: "For RHEL 9 `V2R10` the SCAP benchmark has 393 of the STIG's 445 rules; the other 52 stay Not Reviewed until assessed by hand."
  - text: "Yes: SCAP covers every rule in the STIG"
    why: "Some rules need judgment or documents that no OVAL test can read."
  - text: "Yes, as long as the scan used OpenSCAP rather than a DISA tool"
    why: "The tool doesn't change the content; any SCAP scanner only runs the rules the benchmark contains."
```

```quiz
question: "Which SCAP component actually inspects a file on the server and evaluates whether its setting passes?"
choices:
  - text: "OVAL"
    correct: true
    why: "OVAL describes the machine state to collect and the condition it must meet."
  - text: "XCCDF"
    why: "XCCDF holds the rule, its title, severity and result, and points to the OVAL test that does the reading."
  - text: "CPE"
    why: "CPE only names the platform the content applies to."
```

## CIS Benchmarks

The **Center for Internet Security (CIS)** is a non-profit that publishes CIS Benchmarks: secure
configuration guides for more than 100 products across 25 or more vendor product families.
Volunteers (practitioners, vendors and others) write them with CIS staff on CIS's WorkBench site
until the community reaches consensus.

The Portable Document Format (PDF) guides are free for
non-commercial use; machine-readable versions and CIS's scanner come with CIS SecureSuite
membership. The current Red Hat guide is the *CIS Red Hat Enterprise Linux 9 Benchmark* v3.0.1.
Benchmarks are copyrighted, so this lesson only summarizes them.

**Profiles.** Each recommendation belongs to one or more profiles:

- **Level 1:** in CIS's words, a base recommendation "designed to not have an extensive performance
  impact". It shrinks the attack surface while keeping the system usable.
- **Level 2:** adds defense in depth on top of Level 1 for environments where security is
  "paramount". CIS warns that Level 2 settings can hurt an organization if applied without care.
- **STIG profile:** replaced the old Level 3. It holds recommendations specific to DISA's STIG plus
  the Level 1 and 2 items that overlap. CIS also publishes separate STIG benchmarks, such as
  *Red Hat Enterprise Linux 9 STIG* v1.0.0.

**Automated and Manual.** Each recommendation is marked Automated, when a tool can check it, or
Manual, when a person must. Older benchmarks said Scored and Not Scored. CIS renamed them because
members took "not scored" to mean "less important", which it never meant.

```mermaid
flowchart TD
  L1["Level 1<br/>base, low impact"] --> L2["Level 2<br/>adds defense in depth"]
  L1 --> ST["STIG profile<br/>STIG-specific + overlaps"]
  L2 --> ST
```

```quiz
question: "A benchmark offers two profiles: a base one 'designed to not have an extensive performance impact', and a stricter one for environments where security is 'paramount'. A team applies the stricter profile to a busy production server without testing first. What is the risk, judging from those descriptions?"
choices:
  - text: "The stricter settings may affect how the system is used or how fast it runs, because only the base profile is designed to avoid that"
    correct: true
    why: "The base profile's description promises low impact; the stricter one trades some of that for defense in depth, so it should be tried on a test system first."
  - text: "The stricter profile replaces the base one, so the basic settings are lost"
    why: "A stricter profile builds on the base one; it adds settings rather than taking any away."
  - text: "Nothing can go wrong, because a published profile is always safe to apply"
    why: "The profile's own description warns that it puts security first; any hardening change can break something the server relies on."
```

## STIG or CIS Benchmark?

Both turn controls into settings, and both can be scanned with SCAP. They differ in who stands behind
them and who must use them:

| | DISA STIG | CIS Benchmark |
|---|---|---|
| Publisher | DISA, a DoD agency | CIS, a non-profit |
| How it is written | DISA, often with the product's vendor, from an SRG | volunteers and CIS staff, by community consensus |
| Who must use it | DoD systems, under DoDI 8500.01 | nobody by law; chosen by an organization, or named in a contract |
| Choice of strictness | one set of rules, with severities | Level 1, Level 2 and STIG profiles |
| Link to 800-53 | every rule lists DISA's CCIs | no DISA CCIs on its recommendations |
| Cost | public releases free to anyone | PDFs free for non-commercial use; automation content for members |
| Copyright | United States government work | copyrighted by CIS |
| Releases | version and release numbers (`V2R10`) | version numbers (v3.0.1), per product |
| Result record | STIG checklist (status and finding details per rule) | any SCAP tool's results, or CIS's own assessor's report |

```mermaid
flowchart TD
  A{"A DoD system, or a contract<br/>that requires STIGs?"} -->|yes| S["the applicable STIG"]
  A -->|no| B{"Does a contract, regulator<br/>or customer name a baseline?"}
  B -->|yes| N["the named baseline"]
  B -->|no| C["choose one, write down which<br/>and why, then assess against it"]
```

Whichever you pick, the method is the same as in the checklist card above: read the check, run it,
record a status with evidence, fix what is open and check again.

```quiz
question: "An auditor asks which SP 800-53 control a hardening rule on your server supports. Where can you find that link, depending on which baseline the rule came from?"
choices:
  - text: "A STIG rule lists its CCIs, which lead to the control; a CIS recommendation doesn't carry DISA's CCIs, so you need another mapping"
    correct: true
    why: "CCIs are DISA's identifiers and appear in every STIG rule; a CIS recommendation is not built from DISA's SRG and CCI chain."
  - text: "Nowhere: neither kind of baseline says which control a rule supports"
    why: "Every STIG rule names its CCIs, and each CCI names one part of an SP 800-53 control."
  - text: "Only in the SCAP scan results, because only scanned rules have controls"
    why: "The link is in the rule itself (its CCIs), whether a scanner checks it or a person does."
```

## Summary

- A STIG turns controls into exact settings for one product and version. It is mandatory on DoD systems, and anyone else may use it.
- The Vul ID stays the same across releases, and the Rule ID changes when the text does. The check text decides the verdict, so read its exact words.
- CAT I will directly and immediately cause a loss, CAT II has a potential to, and CAT III weakens other protections.
- A rule's CCIs lead to parts of an SP 800-53 control, and NIST's crosswalk leads from the control to the CSF. One passing rule is only part of the evidence for an outcome.
- When a product has no STIG, use an earlier version's, or the matching SRG with the vendor's documentation.
- Every rule in a checklist is Not Reviewed, Open, Not a Finding or Not Applicable. A status without Finding Details is a claim, not evidence.
- In SCAP, XCCDF holds the rules and results, and OVAL holds the tests. A scan covers only the rules a machine can test, so a person must assess the rest.
- A CIS Benchmark does the same work by community consensus, and offers a choice of levels. No law requires it, but a contract may name it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| STIG | A list of configuration rules for one product, published by DISA | What a STIG is, and who must follow one |
| Check text | The test in a rule, whose exact words decide the verdict | Reading one rule |
| Fix text | The remedy in a rule | Reading one rule |
| Severity category | CAT I, II or III: how directly an open rule leads to a loss | Severity: CAT I, II and III |
| CCI | A number for one testable statement inside an SP 800-53 control | The CCI: from a rule back to 800-53 and the CSF |
| SRG | The requirements for a whole kind of technology, before any product | SRGs: the requirement before the product |
| Checklist | One system's answer sheet for a STIG: a status and evidence for every rule | Checklists: recording the verdict and the evidence |
| Finding Details | Where the assessor records what was run and what came back | Checklists: recording the verdict and the evidence |
| XCCDF | The SCAP format that holds the rules, profiles and results | SCAP: letting a scanner do the checking |
| OVAL | The SCAP format for the machine-readable test behind a rule | SCAP: letting a scanner do the checking |
| CIS Benchmark | A hardening guide written by community consensus, with Level 1, Level 2 and STIG profiles | CIS Benchmarks |

## Check your understanding

1. A STIG rule carries four identifiers: Vul ID, Rule ID, STIG ID and SRG requirement. Which one
   changes when DISA edits the check text, which stays stable across releases, and which is an
   auditor most likely to quote?
2. A high-level control leaves a threshold blank for the organization to fill in. How does a STIG
   rule turn that into a yes/no check, and what exact part of any STIG rule decides whether a value
   like `deny = 5` is a finding?
3. Walk the chain from a product STIG rule up to a CSF outcome: what are the links in order, what
   does each link do, and which organization publishes each link?
4. A scan with DISA's SCAP benchmark passes everything. What is still missing from the checklist, and
   what should each rule's Finding Details contain before it goes to the authorizing official?
5. A company with no government contracts asks whether to follow the RHEL 9 STIG or the CIS Level 1
   profile. What questions decide it?

## Where you'll see this

- `compliance-controls-failed-logins`: AC-7 on `srv1` with `pam_faillock` and `faillock.conf`, tested
  from `ws1` and saved as evidence, the same way as the checklist card above.
- `compliance-controls-audit-events` and `compliance-controls-boundary`: more controls turned into
  settings and evidence.
- `compliance-troubleshooting`: findings written as an assessor writes them, with the method from the
  checklist card.
- Later modules: `baseline-*` in 36-cyber-hardening scans PYITE servers with OpenSCAP and the SCAP
  Security Guide's STIG and Payment Card Industry Data Security Standard (PCI DSS) profiles, then
  reads XCCDF results, fixes and rescans. The `soc-vuln-*` labs of the
  cyber-detect-respond module cover CVE-based scanning.

## Reference

- [Cyber Security Research and Development Act, Public Law 107-305 (approved 27 November 2002)](https://www.govinfo.gov/content/pkg/PLAW-107publ305/html/PLAW-107publ305.htm): §8(c) NIST to develop checklists of settings and option selections that minimize security risks for systems widely used in the federal government; §8(c)(4)(A) agencies are not required to adopt them (Introduction)
- [NIST SP 800-70 Rev. 5, National Checklist Program for IT Products](https://csrc.nist.gov/pubs/sp/800/70/r5/final) (May 2026; [PDF](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-70r5.pdf)): §1 restrictive settings disabled by default and the difficulty of choosing settings; the National Checklist Program meets the Act's requirements; §2.2 footnote, STIG as one name for a checklist; the government checklist precedence for federal civilian users (NIST, then DISA, NSA or CISA, then vendor, then other posted checklists) (Introduction)
- [NIST National Checklist Program project page](https://csrc.nist.gov/projects/national-checklist-program): the public repository, checklists by vendors and by academia, consortia and government agencies (Introduction)
- DISA STIGs, SRGs and CCI files, as mirrored in the [ComplianceAsCode repository](https://github.com/ComplianceAsCode/content/tree/master/shared/references) and on [stigviewer.com](https://www.stigviewer.com/):
  - DISA, *Red Hat Enterprise Linux 9 STIG*, Version 2, Release 10 (benchmark date 30 September 2026, posted 5 October 2026; `disa-stig-rhel9-v2r10-xccdf-manual.xml`): rule V-258054 / SV-258054r958736_rule / RHEL-09-411075, its SRG, CCIs, severity, discussion, check and fix text quoted; RHEL-09-411085 (window, Not Applicable note); counts of 445 rules and 29 high, 401 medium, 15 low; "Department of War (DoW)" in the description.
  - DISA, *Red Hat Enterprise Linux 9 STIG SCAP Benchmark*, Version 2, Release 10 (SCAP 1.3 data stream; `disa-stig-rhel9-v2r10-xccdf-scap.xml`): OVAL definition for V-258054 (file, pattern, states "less than or equal" 3 and "greater than" 0); 393 rules in the benchmark against 445 in the STIG.
  - DISA, *Canonical Ubuntu 24.04 LTS STIG*, Version 1, Release 6 (benchmark date 1 July 2026; `disa-stig-ubuntu2404-v1r6-xccdf-manual.xml`): UBTU-24-200610, its SRG, CCIs, `low` severity and fix text; Release 7 (9 September 2026) checked on [stigviewer.com](https://www.stigviewer.com/stigs/canonical_ubuntu_2404_lts/2026-09-09/finding/V-270690) on 16 December 2026 (V-270690 / UBTU-24-200610 still `low`, CCI-000044 and CCI-002238, fix sets `unlock_time = 0`).
  - DISA, *General Purpose Operating System SRG*, Version 3, Release 4.
  - DISA, *CCI List* (`disa-cci-list.xml`, version 2022-03-09): CCI-000044 and CCI-002238 definitions quoted and their SP 800-53 Rev. 5 references AC-7 a and AC-7 b.
- DISA, STIGs Frequently Asked Questions: what to use when no STIG exists (earlier version, the most relevant SRG, vendor documentation); deploying without a STIG needs approval
- DISA, STIG checklist statuses and fields: the four statuses (Not Reviewed, Not a Finding, Open, Not Applicable), Finding Details, Comments, target data, and severity override reasons
- [DISA, Vendor STIG Process Guide, Version 4, Release 3](https://vulcan.mitre.org/disa-process/vendor-stig-process-guide) (8 April 2025, hosted by MITRE's Vulcan documentation): CAT I, II and III definitions quoted; the STIG template built from the applicable SRG; STIGs as guidance for the DoD and other federal agencies
- DoD Instruction 8500.01, *Cybersecurity* (14 March 2014, incorporating Change 1, 7 October 2019; [2014 text archived by the National Security Archive](https://nsarchive.gwu.edu/media/21382/ocr)): Enclosure 2, Director DISA develops and maintains CCIs, SRGs and STIGs; DoD Component heads ensure compliance with applicable STIGs, exceptions approved by the AO
- [NIST CSF 2.0 Reference Tool export](https://csrc.nist.gov/projects/cybersecurity-framework/filters#/csf/filters) and [CSF 2.0 informative references](https://www.nist.gov/cyberframework/csf-20-informative-references): `PR.AA-03` lists SP 800-53 Rev 5.2.0 AC-07 as an informative reference
- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): Release 5.2.0 (27 August 2025) is the current release; AC-7 parts a and b
- [NIST SP 800-126 Rev. 4, The Technical Specification for SCAP: SCAP Version 1.4](https://csrc.nist.gov/pubs/sp/800/126/r4/final) (June 2026): §2 the 12 component specifications in five categories; XCCDF 1.2 and OVAL 5.12 descriptions quoted; CPE 2.3, CCE 5 and CVE descriptions. [SP 800-126 Rev. 3](https://csrc.nist.gov/pubs/sp/800/126/r3/final) (February 2018): SCAP 1.3, the version of DISA's benchmarks; Executive Summary (SCAP's goals), §3.2.4.2 (the OVAL and OCIL checking systems, OCIL not used where OVAL can check), §5.2 (OCIL for manual examination), read in the [PDF](https://doi.org/10.6028/NIST.SP.800-126r3)
- [OpenSCAP](https://github.com/OpenSCAP/openscap) (release 1.4.6, October 2026) and [ComplianceAsCode / SCAP Security Guide](https://github.com/ComplianceAsCode/content) (release v0.1.83, November 2026): open-source licenses; RHEL 9 `stig`, `cis` and `pci-dss` profiles; Bash and Ansible content
- [CIS, CIS Benchmarks](https://www.cisecurity.org/cis-benchmarks) and [CIS Red Hat Enterprise Linux Benchmarks](https://www.cisecurity.org/benchmark/red_hat_linux) (checked 15 December 2026): consensus-based effort, more than 100 Benchmarks across 25+ vendor product families, free PDFs for non-commercial use, current versions RHEL 9 v3.0.1 and RHEL 9 STIG v1.0.0
- [CIS, CIS Benchmarks FAQ](https://www.cisecurity.org/cis-benchmarks/cis-benchmarks-faq): Level 1 and Level 2 definitions (short phrases quoted), STIG profile replacing Level 3, volunteer and WorkBench consensus process, machine-readable formats for members
- [CIS, Changes to CIS Benchmark Assessment/Recommendation Scoring](https://www.cisecurity.org/insights/blog/changes-to-cis-benchmark-assessment-recommendation-scoring): Scored and Not Scored renamed Automated and Manual, and why
