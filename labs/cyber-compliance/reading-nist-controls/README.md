# NIST SP 800-53 controls and the Risk Management Framework

## Introduction

**What it is, and the problem it solves.** Say your security policy states that accounts lock
after too many wrong passwords. An auditor asks three questions: how many is too many, how do you
know the lock works, and who decided it was enough? The National Institute of Standards and Technology (NIST) publishes a set of documents that
give those questions a shared shape, so that the answers look the same in every organization that
uses them.

Four documents do most of the work. NIST Special Publication (SP) 800-53 is a catalog of
**controls**: safeguards written as short requirements. SP 800-53B says which controls a system
needs as a starting point. SP 800-53A says how an assessor checks that a control works.

SP 800-37 ties them together as the **Risk Management Framework (RMF)**, a seven-step cycle from
preparing an organization to watching a running system. One more standard, Federal Information
Processing Standard (FIPS) 199, scores how bad a loss would be before you pick controls. This lesson
reads them in that order and follows one control, AC-7, all the way through.

```mermaid
flowchart TD
  F["FIPS 199<br/>how bad would a loss be?"] --> B["SP 800-53B<br/>pick a baseline"]
  C["SP 800-53<br/>the control catalog"] --> B
  B --> T["tailor it<br/>to the system"]
  T --> A["SP 800-53A<br/>assess each control"]
  A --> R["authorize, then monitor"]
  R -.-> T
```

The arrows follow SP 800-37's order. Everything here is written for United States federal systems,
but companies, universities and cloud providers use the same catalog because it is free, public and
detailed. NIST's publications are works of the United States government, so this lesson quotes them
directly.

**Where it came from.** The catalog grew out of a federal law.

**What the law asked for.** The E-Government Act of 2002, signed in December 2002, set the work.
Its Title III, the Federal Information Security Management Act (FISMA), gave NIST three tasks: standards for every agency to
sort its information and systems into categories by risk, guidelines on which types belong in each
category, and minimum security requirements for each category. FIPS 199 explains that a common way
to categorize also lets agencies report to the Office of Management and Budget and Congress
consistently.

**How NIST answered.** It worked in steps. FIPS 199 (February 2004) took the first task: a scale
of low, moderate and high. FIPS 200 (March 2006) took the third: minimum requirements in seventeen security-related areas,
which agencies must meet using the controls in SP 800-53. FISMA allows no waivers from the FIPS that
the Secretary of Commerce makes mandatory.

"Why the catalog exists" steps through those tasks in a card.

**Where this lesson fits.** `compliance-primer` opened this module with the chain from risk to an
outcome, a control, a setting and evidence, and with how the Cybersecurity Framework (CSF) was built.
This lesson takes the control step of that chain. `compliance-controls-failed-logins` then turns
AC-7 into a setting on a server, and `compliance-reading-stigs` shows how checklists point back to
these controls.

## Before you start

- `compliance-primer`: risk as likelihood and impact, why frameworks and controls exist, the
  outcomes of the CSF 2.0, and the chain from an outcome to evidence.
- `security-reading-threat-model` and `security-firewalls-zones` (22-security): confidentiality,
  integrity and availability, and the default-deny boundary behind control SC-7(5).

## What a control catalog is

### Why the catalog exists

Picture two federal agencies in 2002, each running a payroll system. One locks accounts after three
wrong passwords and logs every change; the other does neither. Both believe they are secure, and
neither can show it in terms the other, or Congress, would recognize. There is no shared scale for
"how much does this system matter?" and no shared list of "this much protection is enough".

FISMA, passed that year, gave NIST the job of settling that for every agency; the Introduction has
the details, and the card below steps through them. **The decision: one shared scale for how bad a
loss would be, one floor of requirements per level, and one public catalog of controls to meet
them.** That is the chain this lesson follows, from categorizing a system to the controls it gets.

```show
title: What FISMA asked of NIST, and what answered it
text: Step through the three tasks FISMA gave NIST in 2002 and the publications that took them on (FIPS 199 §1; FIPS 200 items 3, 8 and 11).
simplifies: "The law's tasks are shortened to a few words each, and the guideline on information types (the second task) is shown without its publication. SP 800-53 has been revised several times since; Revision 5 is the one this lesson reads."
stage:
  nodes:
    fisma: {at: [40, 160], icon: "📜", label: "FISMA, 2002"}
    nist: {at: [260, 160], icon: "🔬", label: NIST}
    fips199: {at: [480, 40], icon: "📄", label: FIPS 199}
    fips200: {at: [480, 280], icon: "📄", label: FIPS 200}
    agencies: {at: [720, 160], icon: "🏢", label: federal agencies}
    sp80053: {at: [720, 400], icon: "📘", label: SP 800-53}
  links:
    - fisma-nist
    - nist-fips199
    - nist-fips200
    - fips199-agencies
    - fips200-agencies
    - fips200-sp80053
tables:
  "FISMA's tasks for NIST":
    columns: [task, answered by, date]
    rows:
      - [categorize systems by risk, "", ""]
      - [types in each category, "", ""]
      - [minimum security requirements, "", ""]
simulate:
  - caption: "December 2002: Title III of the E-Government Act, FISMA, gives NIST three tasks. Nothing yet answers any of them (FIPS 199 §1)."
    send:
      - {from: fisma, to: nist, label: three tasks}
    ports: {nist:fisma: {text: 3 tasks open, tone: warn}}
  - caption: "FIPS 199 takes the first task: every system's confidentiality, integrity and availability rated low, moderate or high, so all agencies use one scale (FIPS 199 §1)."
    send:
      - {from: nist, to: fips199, label: "task 1: categorize"}
      - {from: fips199, to: agencies, label: "low, moderate, high", at: 0.8, color: "#2b8a3e"}
    ports: {nist:fisma: {text: 2 tasks open, tone: warn}, fips199:agencies: {text: one scale, tone: ok}}
    tables: {"FISMA's tasks for NIST": {set: [[categorize systems by risk, FIPS 199, February 2004]]}}
  - caption: "FIPS 199 says later NIST standards and guidelines will address the second and third tasks (FIPS 199 §1)."
    ports: {nist:fips200: {text: "tasks 2, 3 later", tone: info}}
  - caption: "FIPS 200 takes the third: minimum requirements in seventeen areas, met with the security controls of SP 800-53. Agencies had one year to comply, and FISMA allows no waivers (FIPS 200 items 3, 8 and 11)."
    send:
      - {from: nist, to: fips200, label: "task 3: minimum requirements"}
      - {from: fips200, to: sp80053, label: met with its controls, at: 0.8}
      - {from: fips200, to: agencies, label: "comply in one year", at: 0.8, color: "#2b8a3e"}
    ports: {nist:fisma: null, nist:fips200: null, fips200:sp80053: {text: 17 areas, tone: ok}, fips200:agencies: {text: no waivers, tone: warn}}
    tables: {"FISMA's tasks for NIST": {set: [[minimum security requirements, "FIPS 200 + SP 800-53", March 2006]]}}
```

A **control** is one safeguard, written as a requirement you can check: "do this, with these
values". A **control catalog** is a long, numbered list of them, grouped by topic, from which an
organization picks the ones a system needs.

It works like a builder's book of standard
specifications. Nobody puts every item from the book into one house, but when a drawing says
"section 4.2", everyone knows exactly what is meant.

SP 800-53 Revision 5 (Rev. 5) is that catalog for security and privacy. NIST published it in
September 2020 and now issues numbered releases. The current one is **Release 5.2.0** (27 August
2025), which added controls on software updates such as SI-2(7), root cause analysis.

Rev. 5 made three changes worth knowing:

- Controls no longer say *who* carries them out, so the same text fits a server, a cloud service or
  a team.
- Privacy controls sit in the same catalog as security controls.
- The starting lists for each impact level moved out into their own publication, SP 800-53B.

```mermaid
flowchart TD
  CAT["SP 800-53 catalog"] --> FAM["20 families, e.g. Access Control"]
  FAM --> CTL["base control, e.g. AC-7"]
  CTL --> ENH["control enhancement, e.g. AC-7(3)"]
  CTL --> REL["related controls, e.g. AU-2"]
```

The catalog only lists what can be done. It doesn't say what your system must do. That decision
comes from categorization and a baseline, later in this lesson.

<details class="deeper"><summary>Going deeper: where to read the catalog</summary>

The catalog is a Portable Document Format (PDF) file, and NIST also publishes it as structured data.
The Cybersecurity and Privacy Reference Tool on csrc.nist.gov lets you browse each release control
by control. NIST's open `oscal-content` repository holds the same catalog as machine-readable
JavaScript Object Notation (JSON) and Extensible Markup Language (XML), so compliance tools can read
it without anyone retyping control text.

</details>

## The 20 families

A **family** is a group of controls on one topic. Each family has a two-letter identifier, and each
control has a number inside its family: Access Control (AC) holds AC-1, AC-2 and so on. SP 800-53
§2.2 notes that the numbers imply no priority; they only record the order controls were added, and a
withdrawn number is never reused.

The first control in every family (the "-1" control) always asks
for a policy and procedures for that topic. Here are seven families you will meet in this module,
each with a real control.

**Access Control (AC)** decides who may do what once identified. AC-7, unsuccessful logon attempts,
limits password guessing; this lesson takes it apart in the next section.

**Audit and Accountability (AU)** covers logging. AU-2, event logging, asks the organization to
choose which event types to log and to say why that choice is enough "to support after-the-fact
investigations of incidents". AU-3, content of audit records, lists what each record must
establish: what type of event, when, where, its source, its outcome, and who was involved.

**Identification and Authentication (IA)** proves who someone is. IA-2 reads: "Uniquely identify and
authenticate organizational users and associate that unique identification with processes acting on
behalf of those users." Its enhancement IA-2(1) adds: "Implement multi-factor authentication for
access to privileged accounts."

**System and Communications Protection (SC)** guards the edges and the links. SC-7, boundary
protection, asks a system to "Monitor and control communications at the external managed interfaces
to the system" and to connect to outside networks only through managed boundary devices. Its
enhancement SC-7(5) is called "Deny by Default — Allow by Exception", the firewall rule you built in
`security-firewalls-zones`.

**Configuration Management (CM)** keeps settings deliberate. CM-6, configuration settings, asks for
documented settings "that reflect the most restrictive mode consistent with operational
requirements". Every deviation must be approved and every change controlled. Its discussion calls
the checklists that supply such settings common secure configurations, or hardening guides. A
Security Technical Implementation Guide (STIG) is one kind.

**System and Information Integrity (SI)** keeps software sound. SI-2, flaw remediation, asks you to
find and fix flaws and test updates first. You must "Install security-relevant software and firmware
updates within [Assignment: organization-defined time period] of the release of the updates".

**Personally Identifiable Information (PII) Processing and Transparency (PT)** is about personal
data. PT-2 asks the organization to document the legal authority that allows it to process personal
data, and to process only what that authority allows. PT-5 requires a privacy notice that is "clear
and easy-to-understand".

The full list, from SP 800-53 Table 1:

| Families A–M | Families M–S |
|---|---|
| Access Control (AC) | Media Protection (MP) |
| Awareness and Training (AT) | Physical and Environmental Protection (PE) |
| Audit and Accountability (AU) | Planning (PL) |
| Assessment, Authorization, and Monitoring (CA) | Program Management (PM) |
| Configuration Management (CM) | Personnel Security (PS) |
| Contingency Planning (CP) | PII Processing and Transparency (PT) |
| Identification and Authentication (IA) | Risk Assessment (RA) |
| Incident Response (IR) | System and Services Acquisition (SA) |
| Maintenance (MA) | System and Communications Protection (SC) |
| | System and Information Integrity (SI) |
| | Supply Chain Risk Management (SR) |

Families are a filing system, not a wall. One ordinary event touches several of them at once, as the
card shows.

```show
title: One wrong password, four families at work
text: Step through a staff member mistyping a password over Secure Shell, and see which control acts at each moment.
simplifies: One login, slowed down. The values (three failures, a lock) are an example organization's choices, and the log server stands for any central logging.
stage:
  nodes:
    ws1: {at: [40, 150], kind: host, label: "staff workstation"}
    fw1: {at: [240, 150], kind: gateway, label: "boundary firewall"}
    srv1: {at: [440, 150], kind: server, label: "server"}
    logs: {at: [440, 20], kind: server, label: "log server"}
  links:
    - ws1-fw1
    - fw1-srv1
    - srv1-logs
tables:
  "srv1: account bob":
    columns: [field, value]
    rows:
      - [failures, "0"]
      - [state, unlocked]
simulate:
  - caption: Bob's workstation opens a Secure Shell (SSH) session to srv1. fw1 lets it through because SSH from the staff zone is a flow the policy allows (SC-7).
    send:
      - {path: [ws1, fw1, srv1], label: "SSH :22", color: "#1c7ed6"}
    ports: {fw1:ws1: {text: "SC-7: allow", tone: ok}}
  - caption: srv1 asks who he is and for proof. A unique user name and a password are identification and authentication (IA-2). Bob mistypes the password.
    send:
      - {path: [srv1, fw1, ws1], label: "password?", color: "#1c7ed6"}
      - {path: [ws1, fw1, srv1], label: "bob / wrong", color: "#e8590c", at: 1.4}
  - caption: srv1 counts the failure against bob's account (AC-7). One failure in the window is still within the limit.
    tables: {"srv1: account bob": {set: [[failures, "1 of 3"]]}}
    ports: {srv1:fw1: {text: "AC-7: 1 fail", tone: warn}}
  - caption: srv1 writes a record of the failure to the log server, saying what happened, when, where, from which address and to which account (AU-2, AU-3).
    send:
      - {path: [srv1, logs], label: "auth failure: bob", color: "#2b8a3e"}
  - caption: After more wrong guesses the limit is exceeded and srv1 locks the account. Even the right password is now refused until the lock ends.
    tables: {"srv1: account bob": {set: [[failures, "over the limit"], [state, locked]]}}
    ports: {srv1:fw1: {text: "AC-7: locked", tone: bad}}
    send:
      - {path: [ws1, fw1, srv1], label: "bob / right", color: "#c92a2a", drop: "account locked"}
  - caption: "One login touched four families: SC-7 let the connection through, IA-2 asked who bob was, AC-7 counted his failures and locked the account, and AU-2 and AU-3 recorded it. Each family files one side of the same event."
```

```quiz
question: "Which family would you look in for a control about how long the organization may take to install a security patch?"
choices:
  - text: "System and Information Integrity (SI)"
    correct: true
    why: "SI-2, flaw remediation, has a parameter for the time allowed between an update's release and its installation."
  - text: "Configuration Management (CM)"
    why: "CM governs settings and changes; SI-2 even asks that flaw remediation be folded into configuration management, but the patch deadline itself is in SI-2."
  - text: "Access Control (AC)"
    why: "Access Control decides who may do what; it says nothing about patches."
```

## Anatomy of a control: AC-7

A control has the same parts every time, so once you can read one you can read all of them. Here is
AC-7's **control statement**, exactly as it appears in SP 800-53 Rev. 5:

> **AC-7 Unsuccessful Logon Attempts**
>
> a. Enforce a limit of [Assignment: organization-defined number] consecutive invalid logon attempts
> by a user during a [Assignment: organization-defined time period]; and
>
> b. Automatically [Selection (one or more): lock the account or node for an [Assignment:
> organization-defined time period]; lock the account or node until released by an administrator;
> delay next logon prompt per [Assignment: organization-defined delay algorithm]; notify system
> administrator; take other [Assignment: organization-defined action]] when the maximum number of
> unsuccessful attempts is exceeded.

The brackets are **organization-defined parameters**: blanks the catalog leaves for you. An
**assignment** is a blank you fill with any value, such as a number or a period. A **selection**
gives a fixed list to pick from, and "(one or more)" means you may pick several. Once you fill them
in, SP 800-53 §2.2 says those values "become a part of the control". The assessor then judges your
system against your completed statement, not the blank one.

| Parameter | What it asks | What the organization decides |
|---|---|---|
| number | How many wrong passwords in a row are allowed | A count, such as three |
| time period (a.) | The window those failures must fall in | A period, such as 15 minutes |
| selection (b.) | What happens when the limit is exceeded | One or more of the five actions |
| time period (b.) | How long a temporary lock lasts, if chosen | A period, such as 30 minutes |
| delay algorithm | How the wait between prompts grows, if chosen | A rule, such as doubling each time |
| other action | Anything else, if chosen | For example, require a second factor |

The control statement is followed by four more parts, shown in SP 800-53's Figure 1.

```mermaid
flowchart TD
  S["Control statement<br/>with parameters"] --> D["Discussion<br/>why, and examples"]
  S --> R["Related controls<br/>AC-2, AC-9, AU-2, AU-6, IA-5"]
  S --> E["Control enhancements<br/>AC-7(2), AC-7(3), AC-7(4)"]
  S --> F["References"]
```

The **discussion** explains intent and is not itself a requirement. AC-7's discussion notes that the
limit applies "regardless of whether the logon occurs via a local or network connection". It also
warns: "Due to the potential for denial of service, automatic lockouts initiated by systems are
usually temporary". That is why the selection exists: a permanent lock lets an attacker lock out
every user just by guessing badly on purpose.

The same discussion also says that "automatically unlocking an account after a specified period of
time is generally not permitted", while allowing that "exceptions may be required based on
operational mission or need". The catalog leaves the two sentences side by side and doesn't say how
to weigh them; that weighing is what the organization's choice in part b records.

It also lists
alternatives to a full lock, such as a challenge that stops automated attempts, or "a lockdown mode
with limited user capabilities (instead of full lockout)" ([SP 800-53 Rev. 5.2.0, AC-7
discussion](https://github.com/usnistgov/oscal-content/tree/main/nist.gov/SP800-53/rev5)).

**Related controls** point to neighbors you should read alongside it. For AC-7 they are AC-2
(account management), AC-9, AU-2 and AU-6 (logging and reviewing logs) and IA-5 (authenticator
management, which covers passwords).

**Control enhancements** add strength or detail to the base control and carry its number with a
suffix in brackets. AC-7(3), biometric attempt limiting, applies the same idea to fingerprint
readers. AC-7(1), automatic account lock, is marked "Withdrawn: Incorporated into AC-7": Rev. 5
folded it into the base control. Elsewhere, AC-2(1) asks you to "Support the management
of system accounts using [Assignment: organization-defined automated mechanisms]". An enhancement is
never chosen alone: selecting AC-2(1) means implementing AC-2 too.

Filling in parameters is where a control turns from text into a setting. The card follows AC-7 from
the catalog to a server.

```show
title: AC-7's blanks become a setting
text: Step through an example organization filling in AC-7's parameters and putting them on srv1.
simplifies: The values are one example organization's choices, not NIST's. In real life the security plan and policy are written and approved by several people over weeks.
stage:
  nodes:
    cat: {at: [40, 40], icon: "📖", label: "SP 800-53 catalog"}
    pol: {at: [280, 40], icon: "📋", label: "security policy"}
    plan: {at: [280, 230], icon: "📄", label: "system security plan"}
    srv1: {at: [520, 230], kind: server, label: "server"}
  links:
    - cat-pol
    - pol-plan
    - plan-srv1
tables:
  "AC-7 parameters":
    columns: [parameter, value]
    rows:
      - [number, "(blank)"]
      - [time period, "(blank)"]
      - [action, "(blank)"]
      - [lock period, "(blank)"]
simulate:
  - caption: The organization copies AC-7 from the catalog with its blanks still open. On its own, the statement can't be tested.
    send:
      - {from: cat, to: pol, label: "AC-7 with blanks", color: "#1c7ed6"}
  - caption: The security policy fills the assignments in part a. The organization weighs password guessing against staff who mistype, and picks three failures in 15 minutes.
    tables: {"AC-7 parameters": {set: [[number, "3"], [time period, 15 minutes]]}}
  - caption: For part b it selects two actions, a temporary lock and an alert, because the discussion warns that permanent locks invite denial of service.
    tables: {"AC-7 parameters": {set: [[action, "lock for a period; notify admin"], [lock period, 30 minutes]]}}
  - caption: The completed statement goes into srv1's system security plan, with a line on how srv1 meets it, through the Linux login stack.
    send:
      - {from: pol, to: plan, label: "completed AC-7", color: "#2b8a3e"}
  - caption: "The administrator sets the matching values on srv1: three failures, a 15-minute window, a 30-minute lock. From now on the assessor tests srv1 against this completed statement, not against the blank catalog text."
    send:
      - {from: plan, to: srv1, label: "settings", color: "#2b8a3e"}
    ports: {srv1:plan: {text: "3 · 15m · 30m", tone: ok}}
```

On a Linux server, this control is usually set with `pam_faillock`, a Pluggable Authentication
Modules (PAM) module configured in `faillock.conf`. Its options match AC-7's blanks: `deny` is the
number, `fail_interval` is the window, and `unlock_time` is the lock period. In `faillock.conf`,
the manual page says `unlock_time` of 0 "has the same meaning as value never": locked until an
administrator releases it.

```quiz
question: "A control statement says '[Selection (one or more): ...]'. What does that allow an organization to do?"
choices:
  - text: "Pick one or several of the listed actions, and fill in any blanks inside the ones it picks"
    correct: true
    why: "A selection narrows the choice to the listed items; nested assignments, like the lock period, are filled only for the actions chosen."
  - text: "Write any action it likes in place of the list"
    why: "That is what an assignment allows. A selection limits you to its list, although some selections (like AC-7) include 'take other' action as one item."
  - text: "Skip that part of the control if it prefers"
    why: "Every part of a selected control applies; tailoring can adjust parameters, but removing part of a control needs a documented, risk-based reason."
```

## How bad would a loss be? FIPS 199 and FIPS 200

Before choosing any controls, you decide how much the system matters. FIPS 199 (February 2004) asks
one question three times: what harm would follow from losing **confidentiality** (data disclosed),
**integrity** (data wrongly changed or destroyed), or **availability** (access disrupted)?
`security-reading-threat-model` introduced these three; FIPS 199 grades each one.

| Impact | FIPS 199 wording | An illustration |
|---|---|---|
| Low | "a limited adverse effect" | The canteen menu page goes down for a day |
| Moderate | "a serious adverse effect" | Staff payroll records are leaked |
| High | "a severe or catastrophic adverse effect" | A water plant's control data is altered |

You grade each **information type** the system holds, then the system as a whole. For the system,
FIPS 199 takes "the highest values (i.e., high water mark)" for each objective across all the
information types on it. FIPS 199's own Example 4 is a contracting system holding sensitive contract
data and routine administrative data. The result is written as a **security category**:

```text
SC contract information       = {(confidentiality, MODERATE), (integrity, MODERATE), (availability, LOW)}
SC administrative information = {(confidentiality, LOW), (integrity, LOW), (availability, LOW)}
SC acquisition system         = {(confidentiality, MODERATE), (integrity, MODERATE), (availability, LOW)}
```

How to read it:

- `SC` stands for security category (not the SC control family). The words after it name what is
  being rated: one information type, or the whole system.
- Each pair inside the braces is one objective and its impact rating, always in the same order:
  confidentiality, integrity, availability.
- The first two lines rate the two information types. Contract information is moderate for
  confidentiality and integrity; administrative information is low for all three.
- The last line is the system, "acquisition system". Take each column and keep the highest value
  from the lines above: `MODERATE`, `MODERATE`, `LOW`. That is the high-water mark at work.

FIPS 200 (March 2006) turns those three ratings into a single **impact level**, again taking the
highest one:

- **Low-impact:** all three objectives are low.
- **Moderate-impact:** at least one objective is moderate, and none is high.
- **High-impact:** at least one objective is high.

Its footnote explains why: "In most cases, a compromise in one security objective ultimately affects
the other security objectives as well." FIPS 200 also sets minimum security requirements in
seventeen areas. SP 800-53 aligns 17 of its 20 families with them; Program Management, PII
Processing and Transparency, and Supply Chain Risk Management cover duties that arose after
FIPS 200.

```show
title: Categorizing FIPS 199's acquisition system
text: Step through FIPS 199's Example 4, from two information types to one impact level.
simplifies: Two information types only; a real system holds many, and NIST SP 800-60 gives guidance on categorizing each type.
stage:
  nodes:
    contract: {at: [40, 40], icon: "📑", label: "contract information"}
    admin: {at: [40, 240], icon: "🗂", label: "administrative info"}
    sys: {at: [300, 140], kind: server, label: "acquisition system"}
    base: {at: [560, 140], icon: "📚", label: "control baseline"}
  links:
    - contract-sys
    - admin-sys
    - sys-base
tables:
  "security category":
    columns: [objective, contract, admin, system]
    rows:
      - [confidentiality, "-", "-", "-"]
      - [integrity, "-", "-", "-"]
      - [availability, "-", "-", "-"]
simulate:
  - caption: "Managers grade the sensitive, pre-solicitation contract information. A leak or a change would do serious harm; a short outage less so. The dot's \"M, M, L\" is moderate, moderate, low, always in the order confidentiality, integrity, availability."
    tables: {"security category": {set: [[confidentiality, moderate, "-", "-"], [integrity, moderate, "-", "-"], [availability, low, "-", "-"]]}}
    send:
      - {from: contract, to: sys, label: "M, M, L", color: "#1c7ed6"}
  - caption: They grade the routine administrative information as low on all three.
    tables: {"security category": {set: [[confidentiality, moderate, low, "-"], [integrity, moderate, low, "-"], [availability, low, low, "-"]]}}
    send:
      - {from: admin, to: sys, label: "L, L, L", color: "#1c7ed6"}
  - caption: For each objective the system takes the highest value of any information type on it, the high-water mark.
    tables: {"security category": {set: [[confidentiality, moderate, low, moderate], [integrity, moderate, low, moderate], [availability, low, low, low]]}}
    ports: {sys:base: {text: "M, M, L", tone: info}}
  - caption: FIPS 200 takes the highest of those three. At least one is moderate and none is high, so this is a moderate-impact system, and it starts from the moderate baseline.
    send:
      - {from: sys, to: base, label: "moderate", color: "#2b8a3e"}
    ports: {sys:base: {text: "moderate", tone: ok}}
```

```quiz
question: "A system holds public web pages (low, low, low) and one table of staff medical notes (high, moderate, low). What is its impact level?"
choices:
  - text: "High"
    correct: true
    why: "The high-water mark takes the highest value per objective, so confidentiality is high, and FIPS 200 makes any system with one high objective a high-impact system."
  - text: "Moderate, because most of the data is low"
    why: "Categorization doesn't average or count records. One high information type raises the whole system."
  - text: "Low for availability and high for confidentiality, so two separate baselines"
    why: "FIPS 199 keeps all three values, but FIPS 200 combines them into one impact level, and the system gets one baseline."
```

## Baselines in SP 800-53B

A **control baseline** is a ready-made starting list of controls for one impact level. SP 800-53B
(October 2020) publishes three security baselines: low, moderate and high. It also publishes a
**privacy baseline**, applied whatever the impact level, for the privacy risks of processing
personal data. SP 800-53B is explicit that a baseline is "a starting point from which controls or
enhancements may be removed, added, or specialized".

SP 800-53B's tables mark each control with an "x" per baseline. Some real rows:

| Control | Privacy | Low | Moderate | High |
|---|---|---|---|---|
| AC-7 Unsuccessful logon attempts | | x | x | x |
| AC-2(1) Automated system account management | | | x | x |
| AU-2 Event logging | x | x | x | x |
| IA-2(1) Multi-factor authentication to privileged accounts | | x | x | x |
| SC-7(5) Deny by default, allow by exception | | | x | x |
| PT-2 Authority to process PII | x | | | |

Read the rows as answers. Every system, even a low one, limits wrong passwords. A low system may
manage accounts by hand, while a moderate one needs automation. Default-deny at the boundary starts at
moderate. PT-2 appears only in the privacy baseline, because it is about the law behind processing
personal data rather than about the system's security. SP 800-53B also warns that applying the
privacy baseline doesn't by itself meet every federal privacy duty.

```mermaid
flowchart TD
  L["Impact level<br/>from FIPS 200"] --> LO["low baseline"]
  L --> MO["moderate baseline"]
  L --> HI["high baseline"]
  P["Processes PII?"] --> PB["privacy baseline"]
  LO & MO & HI --> START["starting set of controls"]
  PB --> START
```

Release 5.2.0 changed the catalog and the assessment procedures but, NIST says, not the baselines in
SP 800-53B. New controls such as SI-2(7) are in the catalog but in no baseline, so a system only gets
them if it adds them.

## Tailoring and overlays

A baseline fits an average system of its impact level, and no real system is average. **Tailoring**
adjusts it to the system in front of you. It works like an off-the-peg suit taken to a tailor: you
start from the standard size and adjust it, but you can't cut off a sleeve because you don't like
it. SP 800-53B §2.4 lists the tailoring activities:

- **Identifying common controls.** A control provided once for many systems is inherited instead of
  repeated. A data center's guards and locks cover the Physical and Environmental Protection
  controls for every server inside it.
- **Applying scoping considerations.** Controls apply only where they make sense. A wireless
  control does not apply to a system with no wireless. Similarly, SP 800-53B notes that audit
  controls apply to the components that do the auditing, not to every user's device.
- **Selecting compensating controls.** When a baseline control is "technically infeasible, not cost
  effective" or would harm the mission, you choose another control from the catalog that gives
  equivalent protection, and explain why.
- **Assigning parameter values,** as you did for AC-7.
- **Supplementing** the baseline with extra controls or enhancements the risk calls for.
- **Providing specification information** for how each control is to be implemented.

Two rules hold this together. Tailoring decisions are documented, with the reason, in the system
security plan, and "Every control from the selected control baseline is accounted for". And an
organization may not tailor out controls that a law, regulation or policy requires.

```mermaid
flowchart TD
  B["moderate baseline"] --> O["overlay for a<br/>community, e.g. cloud"]
  O --> T["system tailoring<br/>scope, compensate, parameters"]
  T --> SSP["system security plan<br/>every control and why"]
```

An **overlay** is tailoring done once for a whole community rather than for one system. It bundles
additions, removals and parameter values for a shared domain, such as industrial control systems,
cloud services or systems handling classified information. SP 800-53B Appendix C describes how to
build one, and notes that individual systems use ordinary tailoring instead.

```quiz
question: "srv1 has no wireless interface and is in the moderate baseline. The team marks a wireless control as not applicable. What makes that acceptable tailoring?"
choices:
  - text: "It is a scoping decision with its reason written in the system security plan"
    correct: true
    why: "SP 800-53B lets technology-specific controls be scoped out when the technology isn't used, as long as every baseline control is accounted for with a rationale."
  - text: "Nothing: baseline controls may never be removed"
    why: "Tailoring exists to remove, add or specialize baseline controls, provided each decision is documented and risk-based."
  - text: "The administrator's agreement is enough; no record is needed"
    why: "Tailoring decisions are recorded in the plan and approved by the responsible officials."
```

## The Risk Management Framework's seven steps

SP 800-37 Revision 2, of December 2018, puts everything above into an order. In its words there is
"a preparatory step to ensure that organizations are ready to execute the process and six main
steps":

1. **Prepare** the organization and the system: assign roles, set a risk strategy, find what needs
   protecting and where the system's boundary is.
2. **Categorize** the system with FIPS 199.
3. **Select** the baseline and tailor it.
4. **Implement** the controls, and describe how each one is met.
5. **Assess** them: are they "implemented correctly, operating as intended, and producing the desired
   outcomes"?
6. **Authorize**: a senior official decides whether the remaining risk is acceptable.
7. **Monitor** the system and its controls for as long as it runs.

Four documents come out of the middle steps, and the last three travel together as the
**authorization package**:

- **System security plan**: the system's controls, the parameter values and how each control is met.
- **Assessment report**: the assessor's findings and recommendations, control by control.
- **Plan of Action and Milestones (POA&M)**: each weakness still to fix, with tasks, resources and dates.
- **Authorization decision**: the **authorizing official** grants or denies an Authorization to
  Operate (ATO). The official accepts the remaining risk in person; SP 800-37 says that acceptance
  "cannot be delegated".

```show
title: srv1 through the Risk Management Framework
text: "Step a staff file server through the seven steps. Each row is one step: its section of SP 800-37 Rev. 2, the purpose that section gives it, and what srv1's authorization package holds after it."
simplifies: "Each purpose is cut to a few words from its section's 'The purpose of the … step is to' sentence. Months of work are one step each, in order; SP 800-37 allows going back, and a significant change in Monitor does exactly that. srv1's package is this lesson's example."
scene:
  type: table
  from: "NIST SP 800-37 Rev. 2, §3.1-3.7 (each step's Purpose); srv1 is the lesson's example"
tables:
  "the RMF, step by step":
    columns: [step, "§", purpose, srv1's package]
    rows:
      - [Prepare, "3.1", get ready to manage risk, ""]
      - [Categorize, "3.2", impact of a loss of C-I-A, ""]
      - [Select, "3.3", "select, tailor, document", ""]
      - [Implement, "3.4", "implement, record the details", ""]
      - [Assess, "3.5", "correct, as intended, outcome?", ""]
      - [Authorize, "3.6", senior official decides risk, ""]
      - [Monitor, "3.7", ongoing awareness, ""]
simulate:
  - caption: "Prepare. The organization names srv1's owner and authorizing official, draws its boundary (srv1 and the staff network it serves) and lists the information it will hold."
    tables: {"the RMF, step by step": {set: [[Prepare, "3.1", get ready to manage risk, "roles, boundary"]]}}
    mark: {"the RMF, step by step": {Prepare: info}}
  - caption: "Categorize. srv1 holds staff files whose leak or alteration would do serious harm, so its category is moderate, moderate, low and its impact level moderate (FIPS 199)."
    tables: {"the RMF, step by step": {set: [[Categorize, "3.2", impact of a loss of C-I-A, "moderate (M, M, L)"]]}}
    mark: {"the RMF, step by step": {Categorize: info}}
  - caption: "Select. The team starts from the moderate baseline, tailors it and fills in the parameters, AC-7's among them. The security plan starts as a draft."
    tables: {"the RMF, step by step": {set: [[Select, "3.3", "select, tailor, document", "baseline tailored, plan draft"]]}}
    mark: {"the RMF, step by step": {Select: info}}
  - caption: "Implement. Administrators put the settings on srv1 and write in the plan how each control is met."
    tables: {"the RMF, step by step": {set: [[Implement, "3.4", "implement, record the details", plan as implemented]]}}
    mark: {"the RMF, step by step": {Implement: info}}
  - caption: "Assess. An assessor examines, interviews and tests. AC-7 passes; one logging setting doesn't (the logs miss the source address of failed logins), so it goes on the POA&M with a fix, an owner and a due date."
    tables: {"the RMF, step by step": {set: [[Assess, "3.5", "correct, as intended, outcome?", "report: 1 finding, POA&M"]]}}
    mark: {"the RMF, step by step": {Assess: {"srv1's package": warn}}}
  - caption: "Authorize. The authorizing official reads the package, judges the open item acceptable for now and grants an authorization to operate. SP 800-37 says that acceptance cannot be delegated."
    tables: {"the RMF, step by step": {set: [[Authorize, "3.6", senior official decides risk, authorized to operate]]}}
    mark: {"the RMF, step by step": {Authorize: {"srv1's package": ok}}}
  - caption: "Monitor. Controls are checked again on a schedule, and the POA&M item is followed until it is fixed. When srv1 later starts holding medical notes, its category may rise, so it goes back to Categorize: the cycle never ends while srv1 runs."
    tables: {"the RMF, step by step": {set: [[Monitor, "3.7", ongoing awareness, "rechecks; back to Categorize"]]}}
    mark: {"the RMF, step by step": {Monitor: info, Categorize: warn}}
```

```quiz
question: "The assessor found that srv1's logs miss the source address of failed logins. The authorizing official still grants an authorization to operate. Where is that weakness tracked?"
choices:
  - text: "In the plan of action and milestones, with the fix, who does it and by when"
    correct: true
    why: "The POA&M lists weaknesses from the assessment that will be remediated, with tasks, resources and scheduled dates."
  - text: "Nowhere, because the system was authorized"
    why: "Authorization accepts the remaining risk for now; it doesn't make the finding disappear, and Monitor checks the fix."
  - text: "In the baseline in SP 800-53B"
    why: "The baseline is NIST's generic starting list. System-specific findings live in the system's own package."
```

<details class="deeper"><summary>Going deeper: where the Cybersecurity Framework fits</summary>

The NIST Cybersecurity Framework (CSF) 2.0, which `compliance-primer` covers, describes outcomes
("what"), while SP 800-53 describes controls ("how"). NIST publishes an official crosswalk between
CSF 2.0's outcomes and SP 800-53 Rev. 5's controls in its catalog of informative references. SP
800-37 Rev. 2 predates CSF 2.0: it tags each task with categories from the earlier version of the
framework, and its Prepare task P-4 lets an organization publish tailored baselines or CSF profiles
for its systems to use.

</details>

## Assessing a control: SP 800-53A

An **assessment** answers one question per control: does it do what the completed statement says?
SP 800-53A Revision 5 (January 2022, with a Release 5.2.0 that matches the catalog's) gives a
procedure for every control. Each procedure breaks the control into **determination statements**,
one per checkable claim, and lists what to look at and how.

What the assessor looks at are the **assessment objects**, of four kinds:

- **Specifications**: documents such as policies, procedures, plans and designs.
- **Mechanisms**: the hardware, software or firmware that enforces the control, including locks and
  cameras.
- **Activities**: protection work people do, such as running backups or watching network traffic.
- **Individuals**: the people who apply all of the above.

How the assessor looks is one of three **methods**:

- **Examine:** review, inspect, observe or analyze documents, mechanisms or activities.
- **Interview:** discuss the controls with people.
- **Test:** exercise a mechanism or activity "under specified conditions to compare the actual
  state of the object to the desired state".

Each method also has a **depth** (how rigorous) and a **coverage** (how many objects). Both are
rated basic, focused or comprehensive, set higher for systems that need more assurance.

For AC-7, SP 800-53A first checks that every parameter has been defined, then makes two
determinations: that the limit is enforced (part a), and that the selected actions happen when it
is exceeded (part b). Each determination ends as **satisfied** or **other than satisfied**; the second
also covers "unable to obtain sufficient information".

| Method | AC-7's objects in SP 800-53A | What the assessor does on srv1 | Evidence produced |
|---|---|---|---|
| Examine | Access control policy, procedures, system security plan, configuration settings, audit records | Reads the policy's three in 15 minutes, finds the same values in `faillock.conf`, looks for lockouts in the logs | Copies of the policy and plan sections, the configuration file, log extracts |
| Interview | Staff with security duties, system developers, administrators | Asks the administrator who unlocks accounts, how the alert reaches them, what happens to the root account | Interview notes, named and dated |
| Test | Mechanisms implementing the policy for failed logons | Makes more bad attempts from ws1 than the limit allows, tries the right password, then waits out the lock | Session output, `faillock` records, the log lines, the alert |

```show
title: Assessing AC-7 on srv1
text: Step through an assessor's examine, interview and test, and watch the evidence list grow.
simplifies: One assessor, one account and one test run. Real assessments sample several accounts and components, and depth and coverage decide how many.
stage:
  nodes:
    assessor: {at: [40, 140], icon: "🕵", label: "assessor"}
    docs: {at: [260, 20], icon: "📄", label: "policy, plan, config"}
    admin: {at: [260, 260], icon: "👤", label: "srv1 administrator"}
    ws1: {at: [260, 140], kind: host, label: "ws1"}
    srv1: {at: [500, 140], kind: server, label: "srv1"}
  links:
    - assessor-docs
    - assessor-admin
    - assessor-ws1
    - ws1-srv1
tables:
  "AC-7 evidence":
    columns: [what is checked, evidence, result]
    rows: []
simulate:
  - caption: Examine. The assessor reads the policy and plan, which say three failures in 15 minutes and a 30-minute lock with an alert, and checks that each parameter is defined.
    send:
      - {from: assessor, to: docs, label: "examine", color: "#1c7ed6"}
    tables: {"AC-7 evidence": {set: [[parameters defined, policy and plan, satisfied]]}}
  - caption: Examine again. The configuration file on srv1 and the audit records match the plan. A document alone doesn't prove the lock works, so this is not the end.
    send:
      - {from: assessor, to: docs, label: "config + logs", color: "#1c7ed6"}
    tables: {"AC-7 evidence": {set: [[settings match plan, configuration file, satisfied]]}}
  - caption: Interview. The administrator explains who receives the lockout alert and how an early unlock is approved and recorded.
    send:
      - {from: assessor, to: admin, label: "interview", color: "#1c7ed6"}
      - {from: admin, to: assessor, label: "answers", color: "#2b8a3e", at: 0.9}
    tables: {"AC-7 evidence": {set: [[unlock procedure, interview notes, satisfied]]}}
  - caption: Test, part a. From ws1 the assessor makes bad SSH logins to a test account until the limit of three is passed, and srv1 locks the account.
    send:
      - {from: assessor, to: ws1, label: "run test", color: "#e8590c"}
      - {path: [ws1, srv1], label: "bad passwords", color: "#e8590c", at: 0.9}
    ports: {srv1:ws1: {text: locked, tone: bad}}
    tables: {"AC-7 evidence": {set: [[limit enforced, test output, satisfied]]}}
  - caption: Test, part b. The right password is refused while locked, the alert arrives, and after 30 minutes the account opens again. Each matches the completed statement.
    send:
      - {path: [ws1, srv1], label: "right password", color: "#c92a2a", drop: "locked"}
    tables: {"AC-7 evidence": {set: [[action on limit, test output and alert, satisfied]]}}
  - caption: "Every row is satisfied, so the assessment report records AC-7 on srv1 as satisfied, with this evidence attached. Had any row been other than satisfied, it would also become a plan of action and milestones item. The compliance-controls-failed-logins lab runs the same three methods on srv1."
    ports: {srv1:ws1: {text: unlocked, tone: ok}}
```

Notice that each method catches a different failure. The examine step finds a policy nobody wrote
down; the interview finds a lock nobody watches; only the test finds a configuration file with the
right values that the login stack never reads. That is why the lab `compliance-controls-failed-logins`
does all three on a real Linux server, with `pam_faillock` and SSH logins from `ws1`.

```quiz
question: "The plan, the policy and `faillock.conf` all say three failures. Why does the assessor still test?"
choices:
  - text: "Examining a document shows what was intended; only a test shows the mechanism behaves that way"
    correct: true
    why: "SP 800-53A's test method compares the actual state of a mechanism with the desired state, which reading a file can't do."
  - text: "Because SP 800-53A requires all three methods for every control"
    why: "The methods are listed as potential ones to select from; the organization and assessor choose based on the assurance needed."
  - text: "To find out what the parameter values should be"
    why: "The values come from the organization's policy and plan; the assessor checks the system against them."
```

## Summary

- SP 800-53 is a catalog of controls in 20 families. It lists what can be done; categorization and a baseline decide what a system must do.
- Every control has the same parts: a statement with parameters, a discussion, related controls, enhancements and references. Only the completed statement can be tested.
- FIPS 199 rates the harm of losing confidentiality, integrity and availability as low, moderate or high. FIPS 200 takes the highest of the three as the system's impact level.
- The impact level picks a baseline in SP 800-53B. Tailoring then removes, adds or adjusts controls, and each decision is written down with its reason.
- The Risk Management Framework runs in seven steps: Prepare, Categorize, Select, Implement, Assess, Authorize and Monitor.
- The authorizing official accepts the remaining risk in person. Weaknesses that are still open go into the plan of action and milestones.
- An assessor examines, interviews and tests. Each method catches a different failure, and only a test shows that a mechanism really works.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Control | One safeguard, written as a requirement you can check | What a control catalog is |
| Family | A group of controls on one topic, with a two-letter identifier | The 20 families |
| Organization-defined parameter | A blank in a control: an assignment takes any value, a selection picks from a list | Anatomy of a control: AC-7 |
| Control enhancement | An addition that strengthens a base control, never chosen without it | Anatomy of a control: AC-7 |
| Security category | A system's impact rating for confidentiality, integrity and availability | How bad would a loss be? FIPS 199 and FIPS 200 |
| High-water mark | The rule that the highest rating among the parts becomes the rating of the whole | How bad would a loss be? FIPS 199 and FIPS 200 |
| Baseline | A ready-made starting list of controls for one impact level, or for privacy | Baselines in SP 800-53B |
| Tailoring | Adjusting a baseline to one system, with every decision documented | Tailoring and overlays |
| Overlay | Tailoring done once for a whole community of systems | Tailoring and overlays |
| System security plan | The document that lists a system's controls, their values and how each is met | The Risk Management Framework's seven steps |
| Plan of action and milestones | Each weakness still to fix, with tasks, resources and dates | The Risk Management Framework's seven steps |
| Examine, interview, test | The three methods an assessor uses to collect evidence | Assessing a control: SP 800-53A |

## Check your understanding

1. AC-7 has a selection with five actions. Why does its discussion point organizations towards a
   temporary lock rather than a permanent one, and what does choosing "until released by an
   administrator" cost?
2. A system holds data rated (low, high, low) and (moderate, low, low). What is its security category,
   its impact level, and which SP 800-53B baseline does it start from?
3. Your team wants to drop a boundary-firewall control (such as SC-7(5)) from a moderate system
   because "the firewall is managed by another department". Which tailoring activity might really
   apply, and what must be written down?
4. Put these in RMF order and name the step each belongs to: the authorization decision, the FIPS 199
   category, the assessment report, filling in a control's parameters, checking controls again after
   a change.
5. For a patch-management control parameter that reads "within [time period] of the release of the
   updates" (such as SI-2), say one thing an assessor would examine, one question for an interview
   and one test.

## Where you'll see this

- `compliance-controls-failed-logins`: AC-7 on `srv1` with `pam_faillock`, tested from `ws1` and
  saved as evidence.
- `compliance-controls-audit-events`: AU-2, AU-3 and AU-8 with the journal and rsyslog.
- `compliance-controls-boundary`: SC-7 on `fw1` with nftables, deny by default.
- `compliance-reading-stigs`: STIG rules that trace back to SP 800-53 controls.
- `compliance-troubleshooting`: findings written as an assessor writes them.
- Later modules: `baseline-*` (hardening to a baseline with OpenSCAP).

## Reference

- [NIST SP 800-53 Rev. 5, Security and Privacy Controls for Information Systems and Organizations](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final) (September 2020, updated 10 December 2020; [PDF](https://doi.org/10.6028/NIST.SP.800-53r5)): §2.2 control structure, families and Table 1, parameters (assignment, selection), discussion, related controls, enhancements; abstract (Rev. 5 changes); AC-7 statement and discussion quoted; AC-2(1), AU-2, AU-3, IA-2, IA-2(1), SC-7, CM-6, SI-2, PT-2, PT-5 statements; footnote 25 on the 17 families aligned with FIPS 200
- [NIST, SP 800-53 Release 5.2.0](https://csrc.nist.gov/news/2025/nist-releases-revision-to-sp-800-53-controls) (27 August 2025) and the planning note on the SP 800-53 Rev. 5 page: current release, new SI-2(7), changes to SP 800-53A, no changes to SP 800-53B baselines
- [NIST oscal-content repository, SP 800-53 Rev. 5 catalog (JSON)](https://github.com/usnistgov/oscal-content/tree/main/nist.gov/SP800-53/rev5): release 5.2.0 text of AC-7 (including its discussion: temporary locks, automatic unlocking "generally not permitted", alternatives to a full lock), AC-2(1), SC-7, SI-2, SI-2(7) and AC-7's enhancements, checked against the PDF
- [NIST Cybersecurity and Privacy Reference Tool](https://csrc.nist.gov/projects/cprt/catalog): browsing the catalog by release
- [NIST SP 800-53B, Control Baselines for Information Systems and Organizations](https://csrc.nist.gov/pubs/sp/800/53/b/upd1/final) (October 2020): §2.2 baseline selection and the privacy baseline, §2.4 tailoring activities, scoping, compensating controls and documentation, Appendix C overlays, Tables 3-1 to 3-20 rows for AC-7, AC-2(1), AU-2, IA-2(1), SC-7(5), PT-2
- [FIPS 199, Standards for Security Categorization of Federal Information and Information Systems](https://csrc.nist.gov/pubs/fips/199/final) (February 2004): §1 Purpose (FISMA, Title III of the E-Government Act of 2002, signed December 2002, and its three tasks for NIST; consistent reporting to the Office of Management and Budget and Congress; FIPS 199 takes the first task) (Introduction; why the catalog exists); security objectives, low, moderate and high impact definitions, the security category notation, the high water mark and Example 4
- [FIPS 200, Minimum Security Requirements for Federal Information and Information Systems](https://csrc.nist.gov/pubs/fips/200/final) (March 2006): items 3, 8, 9 and 11 of the announcement (second of two standards mandated by FISMA; seventeen areas met through SP 800-53 controls; one year to comply; no waivers) (Introduction; why the catalog exists); §2 impact levels by high water mark and its footnote, the seventeen security-related areas
- [NIST SP 800-37 Rev. 2, Risk Management Framework for Information Systems and Organizations](https://csrc.nist.gov/pubs/sp/800/37/r2/final) (December 2018): §2.1 the seven steps and their order, Tasks S-4 (security and privacy plans), A-4 (assessment reports), A-6 (plan of action and milestones), R-1 (authorization package), R-4 (authorization decisions, risk acceptance not delegated), P-4 (tailored baselines and CSF profiles), M-1 to M-7 and their CSF tags
- [NIST SP 800-53A Rev. 5, Assessing Security and Privacy Controls in Information Systems and Organizations](https://csrc.nist.gov/pubs/sp/800/53/a/r5/final) (January 2022): §2.4.1 assessment objects, §2.4.2 methods, depth and coverage, §2.4.3 objectives, §3.3 findings satisfied and other than satisfied, the AC-07 assessment procedure and its examine, interview and test objects
- [NIST CSF 2.0 informative references](https://www.nist.gov/cyberframework/csf-20-informative-references): the official crosswalk from CSF 2.0 to SP 800-53 Rev. 5
- [faillock.conf(5) manual page](https://man7.org/linux/man-pages/man5/faillock.conf.5.html): `deny`, `fail_interval`, `unlock_time` and the meaning of 0
