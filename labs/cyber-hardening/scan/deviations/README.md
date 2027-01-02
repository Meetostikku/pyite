# Deviations: when a rule doesn't apply, and how you record it

## Introduction

**What this lab is about.** Lesson `baseline-primer` tells how the Security Content Automation Protocol (SCAP) came about: one published checklist that every scanner runs the same way. But a checklist is written for the usual case, and some of its rules can't be met on a particular system, however hard you try. This lab is about those findings: proving why a rule doesn't fit, writing the decision down the way an auditor expects, and telling the scanner about it without editing its content.

**The problem: an exception nobody wrote down.** The baseline's source documents expect exceptions. Special Publication (SP) 800-53 of the National Institute of Standards and Technology (NIST) has a control for tracking them, CA-5, plan of action and milestones. Why does a missed setting need paperwork at all? Because the controls expect deviations and ask for them to be visible.

Control CM-6, configuration settings, asks an organization not only to set and apply its settings but to identify, document and approve any deviation from them. CA-5's own guidance adds that plans of action and milestones are required in authorization packages and subject to federal reporting requirements set by the Office of Management and Budget ([NIST SP 800-53 Rev. 5, CM-6 and CA-5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final)). A deviation nobody wrote down isn't a decision; it is a finding waiting to be found.

NIST's checklist guide takes the same view from the other side. A checklist is a starting point, it says, to be customized to the organization's risk posture, including specific deviations with documented justifications, risk acceptance and compensating controls ([NIST SP 800-70 Rev. 5 §2.4.3](https://csrc.nist.gov/pubs/sp/800/70/r5/final)). Those three appear in the record below as the reason, the risk owner's approval and the compensating control.

**Where this lab fits.** This is the fifth lab of the scan series in the module "Hardening to a baseline in practice", after `baseline-scan-remediate`. It builds on lesson `baseline-reading-what-a-container-cant-show`, which explains why a container can't meet the kernel, boot and hardware rules. The tailored profile you build here is the one the next lab, `baseline-scan-drift`, scans with every day.

## Before you start

- `baseline-scan-fix-by-hand`: the full rescan `/srv/scans/stig-2.xml` this lab reads, and the `rule-result` helper.
- `baseline-reading-what-a-container-cant-show`: why a container can't meet the kernel, boot and hardware rules. This lab gives the short version and builds on it.
- What the rules' IDs and severities mean, from the first two scan labs.
- `baseline-primer`, the Extensible Configuration Checklist Description Format (XCCDF) part: profiles, values and tailoring.

## Scenario

`srv1` now passes the rules you fixed. Some findings, though, will never go away however hard you try. Four of them stand out: the Federal Information Processing Standards (FIPS) mode check, Security-Enhanced Linux (SELinux), the audit system's package and USBGuard. All four are rules of the Security Technical Implementation Guide (STIG), of high or medium severity.

Leaving them as red lines in every report teaches everyone to ignore red lines. Quietly deleting them is worse. In this lab you prove why each one can't apply to `srv1`, write it down the way an auditor expects, list them in a **register**, and build a tailored profile that leaves them out on the record.

| Node | Platform | Role | Addresses |
|---|---|---|---|
| `srv1` | Linux (AlmaLinux 10, systemd) | the server to harden; the scanner runs here | `eth1` `192.168.1.10/24` |
| `ws1` | Linux (AlmaLinux 10, systemd) | the administrators' workstation | `eth1` `192.168.1.20/24` |

## Concepts for this lab

### What's real here: srv1 stands in for a server

This lab is about exactly the rules the lab itself can't meet, so start with what the lab is.

**What you're told `srv1` is:** a server to harden. **What it is:** a container. A container is a group of processes with its own files, users, process list and network, running on a kernel it borrows from the machine that hosts it.

Here that host is the lab's virtual machine (VM). The VM's kernel is an Ubuntu build; `srv1`'s files are AlmaLinux 10.

Picture a flat in a block: the flat has its own door, furniture and locks, but the foundations, the wiring and the boiler belong to the building. The picture breaks in one place: from inside, a container can still read many of the building's gauges, such as the kernel's settings, as if they were its own. That is why a scanner on `srv1` can report the host's values as `srv1`'s.

Most STIG rules are about the flat: Secure Shell (SSH), passwords, accounts, file permissions, packages. Those are real on `srv1`, and you fixed several of them in the last labs. A smaller set is about the building: the kernel, how the machine boots, and its hardware. A container can't change those, so on `srv1` these rules can't be met.

| What the rule wants | On a real server | On `srv1` |
|---|---|---|
| FIPS mode | the kernel is booted with `fips=1`, and its crypto is limited to validated modules | the kernel is the VM's, built without FIPS mode, and a container doesn't boot |
| SELinux enforcing | the kernel loads an SELinux policy that limits every process | the VM's kernel doesn't use SELinux (its security module is AppArmor), and a container can't load a policy of its own |
| the audit package | `auditd` writes the kernel's audit events to a log | the package isn't installed, and audit rules live in the shared kernel, which this course's containers aren't allowed to change |
| USBGuard installed | USBGuard allows only approved Universal Serial Bus (USB) devices on the machine's ports | the USB ports belong to the VM, not to `srv1` |

Three more stand-ins you should know about, all from earlier lessons:

- **A kernel package that never boots.** The image installs AlmaLinux's `kernel-core` package so that the content treats `srv1` as a full system and checks its SSH, password and banner rules. That kernel's files are on disk, but `srv1` still runs on the VM's kernel (lesson `baseline-primer`).
- **A read-only `/proc/sys`.** When `srv1` starts, the lab makes the kernel's settings read-only, except the network ones, which belong to `srv1`. Without that guard, a fix on `srv1` could change the VM and every other container. So the seven failing `kernel.` parameter rules stay failing on `srv1`, with values that depend on the machine the lab runs on. They are the same kind of case as the four above; this lab's register records the four, and the reading lesson explains the kernel parameters (lesson `baseline-reading-what-a-container-cant-show`).
- **The people.** The risk owner, the approval and the dates in your register are role-play. In a real organization they come from real people with the authority to accept a risk.

Everything else is real: the evidence you collect, the register, the tailoring file and the scan with it all work exactly as they would on a real server. And on a real server you wouldn't stop here. The honest way to cover a container's kernel rules is a second scan, of the host that runs it, with the full STIG (lesson `baseline-reading-what-a-container-cant-show`, "Scanning the real thing").

### Fix, deviate or accept

Every failed rule ends in one of three places:

| Outcome | Means | Example |
|---|---|---|
| fixed | the setting now meets the rule, and a rescan shows it | `PermitRootLogin no` |
| deviation | the rule doesn't fit this system, for a reason you can show, and something else covers its purpose | a container can't set its own boot options |
| accepted risk | the rule fits, but meeting it now would cost more than the risk, and someone with the authority says so, with a date | an old application that needs a weak cipher until its replacement ships |

The last two need the same kind of record, and in practice the words blur. The Defense Information Systems Agency (DISA) and many organizations track both in a Plan of Action and Milestones (POA&M). That record is control CA-5 of the National Institute of Standards and Technology's (NIST's) Special Publication (SP) 800-53.

What matters is that the decision is written down by someone allowed to make it. NIST's Risk Management Framework (RMF), SP 800-37, names that person the **Authorizing Official (AO)**. It is not the administrator who found the problem. The record below calls the person who accepts the risk the **risk owner**.

### What a deviation record holds

A useful record answers six questions. Leave one out and the deviation becomes "we just didn't".

| Field | Question |
|---|---|
| rule | which requirement? |
| reason | why can't or shouldn't it apply here, and what shows that? |
| compensating control | what covers the same risk instead, if anything? "none" is an honest answer |
| risk owner | who accepted it? |
| approved | when? |
| review by | when is it looked at again? Things change: the container may move to a host that can meet the rule |

### Tailoring: the record, in a form the scanner reads

The record is for people. The scanner needs the same decision in its own format, and that is a **tailoring file** (lesson `baseline-primer`, the XCCDF part).

A tailoring file is a small XCCDF file with one profile of your own in it. That profile **extends** a profile in the content: it says "the STIG profile, except these rules", or "with this value instead". The scanner then reports the left-out rules as `notselected`. That keeps the report honest: the rule was left out on purpose, not passed. The data stream itself is never edited, so the next content update still applies cleanly.

The XCCDF specification spells out why the format keeps tailoring separate: the benchmark may not be controlled by the organization changing it, it may carry digital signatures an edit would break, and its author keeps revising it, so local edits would become a fork. A tailoring file also captures manual tailoring actions in a well-defined format ([XCCDF 1.2 specification §6.7.1](https://csrc.nist.gov/pubs/ir/7275/r4/final)). In other words, the scanner's file and your register say the same thing twice, once for each audience.

`autotailor`, from the `openscap-utils` package, writes tailoring files. You'll use its options in Part 2.

## Part 1 — Prove it, then write it down

### Why

"It's a container" isn't evidence. An auditor will ask what you saw, and the honest answer is a command and its output. Collecting it also stops you from deviating a rule you could actually meet.

### How

For each rule, look at its result in your last full scan, and at the thing the rule checks:

```bash on:srv1
rule-result -f /srv/scans/stig-2.xml sysctl_crypto_fips_enabled selinux_state package_audit_installed package_usbguard_installed
cat /proc/sys/crypto/fips_enabled
ls /sys/fs/selinux
rpm -q audit usbguard
update-crypto-policies --show
```

| Command | What it shows |
|---|---|
| `rule-result -f FILE RULE…` | each rule's result, read from a results file you already have; it runs no scan |
| `cat /proc/sys/crypto/fips_enabled` | the file the FIPS rule reads; the kernel sets it to 1 when booted in FIPS mode |
| `ls /sys/fs/selinux` | the folder where the kernel shows SELinux's state, if SELinux is running |
| `rpm -q audit usbguard` | whether each package is installed, and which version |
| `update-crypto-policies --show` | the system-wide crypto policy for programs on `srv1` (a related rule, kept for later) |

On the lab machine:

```text
sysctl_crypto_fips_enabled fail
selinux_state fail
package_audit_installed fail
package_usbguard_installed fail
cat: /proc/sys/crypto/fips_enabled: No such file or directory
ls: cannot access '/sys/fs/selinux': No such file or directory
package audit is not installed
package usbguard is not installed
DEFAULT
```

Read it rule by rule:

| Rule | STIG ID, severity | Evidence above | Why `srv1` can't meet it |
|---|---|---|---|
| `sysctl_crypto_fips_enabled` | `RHEL-10-000500`, high | `fips_enabled` doesn't exist | FIPS mode is chosen when a kernel boots; the VM's kernel was built without it, and `srv1` boots no kernel |
| `selinux_state` | `RHEL-10-700420`, high | no `/sys/fs/selinux` | SELinux lives in the kernel; the VM's kernel doesn't use it |
| `package_audit_installed` | `RHEL-10-200660`, medium | `audit` not installed | the audit daemon would load its rules into the shared kernel, used by every container on the VM |
| `package_usbguard_installed` | `RHEL-10-200560`, medium | `usbguard` not installed | USB ports belong to the VM; USBGuard must run where the devices are attached |

The last line, `DEFAULT`, is a different case; the "What happened" below comes back to it. The reading lesson `baseline-reading-what-a-container-cant-show` explains each family in depth.

```show
title: "From a failed rule to a deviation"
text: "Step through one deviation, the FIPS mode rule, from finding to decision."
simplifies: "One risk owner is shown; organizations route approvals in their own ways."
stage:
  nodes:
    find: {at: [40, 140], icon: "🔴", label: "fail: FIPS mode"}
    ev: {at: [170, 40], icon: "🔎", label: "evidence"}
    rec: {at: [300, 140], icon: "📝", label: "deviations.csv"}
    ao: {at: [430, 40], icon: "👤", label: "risk owner"}
    dec: {at: [560, 140], icon: "✅", label: "decision on record"}
  links:
    - find-ev
    - ev-rec
    - rec-ao
    - ao-dec
simulate:
  - caption: "A high-severity rule fails. Before anything else, ask why: is it a setting you can change, or something srv1 can't control?"
    send: [{from: find, to: ev, label: "why?", color: "#c92a2a"}]
  - caption: "The evidence: /proc/sys/crypto/fips_enabled doesn't exist on this kernel, and srv1 doesn't boot one. That goes into the register as the reason."
    send: [{from: ev, to: rec, label: "reason", color: "#1c7ed6"}]
  - caption: "The record also names what covers the risk (here, honestly, nothing on srv1) and goes to the person allowed to accept it."
    send: [{from: rec, to: ao, label: "approve?", color: "#1c7ed6"}]
  - caption: "Outcome: approved, with a date to look again (2027-06-15 in the example row). The red line is now a decision someone owns. Part 2 turns it into a tailoring file."
    send: [{from: ao, to: dec, label: "approved", color: "#2b8a3e"}]
```

**Task 1.** Write `/srv/scans/deviations.csv`, a register of the four deviations. The first line is the header below; then one line per rule, with all six fields filled in and no comma inside a field (use `;` if you need one):

```text
rule,reason,compensating_control,risk_owner,approved,review_by
```

A comma-separated values (CSV) file is a table in plain text: one line per row, with commas between the fields. Write it in an editor, then check that it lines up:

```bash on:srv1
nano /srv/scans/deviations.csv
column -s, -t < /srv/scans/deviations.csv
```

`column -t` prints the file as a table, and `-s,` tells it the fields are split by commas. If a row has a stray comma, its columns come out shifted, which is the quickest way to spot it.

### What happened

A CSV register can be read by a person, a spreadsheet and a script; the next task reads its first column. One possible row:

```text
sysctl_crypto_fips_enabled,FIPS mode is a kernel boot setting and srv1 is a container on the VM's kernel which it can't boot,none on srv1: accepted until srv1 runs on a host booted in FIPS mode,system owner,2026-12-15,2027-06-15
```

Split at the commas, that is: the rule; the reason; the compensating control ("none", said honestly, with the condition that ends it); the risk owner; the approval date; the review date, six months later.

Two things to notice in a good register. First, a compensating control is only worth writing if it is real. "journald records logins and `sudo` use" can be checked. "The host takes care of it" can't, unless the host's own baseline says so.

Second, not every rule gets a deviation. `update-crypto-policies --show` said `DEFAULT`, and the rule `configure_crypto_policy` fails. But setting the crypto policy only changes files `srv1` owns, and it works fine in a container. That one is a fix, not a deviation.

```quiz
question: "A colleague wants to deviate configure_crypto_policy too, 'because FIPS is already deviated'. What do you say?"
choices:
  - text: "No: update-crypto-policies works in the container, so it can be fixed; a deviation needs a reason the rule can't apply"
    correct: true
    why: "Each deviation is judged on its own evidence. A related rule isn't a reason."
  - text: "Yes: related rules should be deviated together"
    why: "That turns deviations into a way to skip work. Fix what can be fixed."
  - text: "Yes, if the risk owner signs it"
    why: "Signing can accept a risk, but it shouldn't be asked to accept one that a command would remove."
```

## Part 2 — A tailored profile

### Why

The register is for people; the scanner needs the same decision in its own format. Keep one source and generate the other from it, so they can't drift apart. If a deviation is removed from the register, the next tailoring file selects the rule again.

### How

`autotailor` takes the data stream, the base profile's full id, and one `-u` per rule to leave out. Here the `-u` options come straight from the register's first column:

```bash on:srv1
ds=/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
autotailor --title "STIG for srv1, with its deviations" -p xccdf_lab.pyite_profile_stig_srv1 \
  $(tail -n +2 /srv/scans/deviations.csv | cut -d, -f1 | sed 's/^/-u xccdf_org.ssgproject.content_rule_/') \
  -o /srv/scans/srv1-tailoring.xml $ds xccdf_org.ssgproject.content_profile_stig
cat /srv/scans/srv1-tailoring.xml
```

| Piece | What it does |
|---|---|
| `--title "…"` | the new profile's title, which reports will show |
| `-p xccdf_lab.pyite_profile_stig_srv1` | the new profile's id |
| `tail -n +2 …` | the register from line 2 on, skipping the header |
| `cut -d, -f1` | keep only the first field of each line, the rule name |
| `sed 's/^/-u …_rule_/'` | turn each name into `-u` and the rule's full id |
| `-o /srv/scans/srv1-tailoring.xml` | where to write the tailoring file |
| `$ds` then `…_profile_stig` | the data stream, and the profile to extend, in that order at the end |

`autotailor` has more options than this lab uses: `-s RULE` selects a rule and `-v VAR=VALUE` changes a value.

```show
title: "A profile that extends a profile"
text: "Step through what autotailor wrote into srv1-tailoring.xml."
simplifies: "Rule names are shortened to fit (the package_ and sysctl_ prefixes are left out); a tailoring file can also change values and severities."
scene:
  type: tree
  from: "baseline-scan-deviations, autotailor (OpenSCAP 1.4.6) on srv1: srv1-tailoring.xml"
  nodes:
    - {id: ds, label: "ssg-almalinux10-ds.xml"}
    - {id: stig, parent: ds, label: "STIG profile: 473 rules"}
    - {id: tf, label: "srv1-tailoring.xml"}
    - {id: prof, parent: tf, label: "new profile: stig_srv1", hidden: true}
    - {id: d_audit, parent: prof, label: "audit_installed", hidden: true}
    - {id: d_usb, parent: prof, label: "usbguard_installed", hidden: true}
    - {id: d_selinux, parent: prof, label: "selinux_state", hidden: true}
    - {id: d_fips, parent: prof, label: "crypto_fips_enabled", hidden: true}
simulate:
  - caption: "autotailor reads the rule names from the register's first column: four names, four -u options. It writes a new file; the data stream isn't touched."
    mark: {tf: {text: "-u ×4", tone: info}}
  - caption: "The file holds one profile, xccdf_lab.pyite_profile_stig_srv1. Its Profile line says extends= the STIG profile, and its title overrides the STIG's."
    add: [prof]
    mark: {prof: {text: "builds on stig (extends)", tone: info}, stig: {text: "the base", tone: muted}}
  - caption: "Four select lines with selected=\"false\" leave the four deviations out, sorted by name."
    add: [d_audit, d_usb, d_selinux, d_fips]
    mark: {d_audit: {text: "left out: selected=false", tone: bad}, d_usb: {text: "left out: selected=false", tone: bad}, d_selinux: {text: "left out: selected=false", tone: bad}, d_fips: {text: "left out: selected=false", tone: bad}}
  - caption: "Everything else comes from the STIG profile unchanged: its other 469 rules (473 − 4) and all its values. A dozen lines of your own make a profile the scanner can use."
    mark: {stig: {text: "469 kept", tone: ok}}
```

**Task 2.** Build `/srv/scans/srv1-tailoring.xml` with a profile `xccdf_lab.pyite_profile_stig_srv1` that extends the STIG profile and deselects exactly the rules in your register.

### What happened

```text
	<xccdf-1.2:Profile id="xccdf_lab.pyite_profile_stig_srv1" extends="xccdf_org.ssgproject.content_profile_stig">
		<xccdf-1.2:title override="true">STIG for srv1, with its deviations</xccdf-1.2:title>
		<xccdf-1.2:select idref="xccdf_org.ssgproject.content_rule_package_audit_installed" selected="false"/>
		<xccdf-1.2:select idref="xccdf_org.ssgproject.content_rule_package_usbguard_installed" selected="false"/>
		<xccdf-1.2:select idref="xccdf_org.ssgproject.content_rule_selinux_state" selected="false"/>
		<xccdf-1.2:select idref="xccdf_org.ssgproject.content_rule_sysctl_crypto_fips_enabled" selected="false"/>
	</xccdf-1.2:Profile>
```

Read it line by line. The `Profile` line gives your profile's id and says it `extends` the STIG profile. The `title` line replaces the STIG profile's title with yours. Each `select … selected="false"` leaves one rule out: these are your four deviations, sorted by name.

The whole file is a dozen lines. The `benchmark href` at its top names the data stream it was made for, and its `version time` says when. Your profile id uses a namespace of your own (`xccdf_lab.pyite_…` here), so it can't collide with a profile the content adds later.

```quiz
question: "Why a tailoring file instead of editing the data stream to remove the four rules?"
choices:
  - text: "The content stays as shipped, so updates apply cleanly, and the tailoring file is a small, reviewable record of exactly what you changed"
    correct: true
    why: "Your decisions live in your file; the vendor's content lives in the package."
  - text: "oscap can't read an edited data stream"
    why: "It can, if it is still valid; the problem is that the next package update overwrites your edit."
  - text: "Edited rules still show as fail"
    why: "Removed rules wouldn't show at all, which is worse: nobody could tell they were left out."
```

## Part 3 — Scan with the tailoring

### Why

The register and the tailoring file are only proof once the scanner agrees with them. Scan with the tailored profile: the four rules should read `notselected`, and everything else should be unchanged.

### How

A tailored scan needs both the tailoring file and the tailored profile's id:

```bash on:srv1
cd /srv/scans
oscap xccdf eval --tailoring-file srv1-tailoring.xml --profile xccdf_lab.pyite_profile_stig_srv1 \
  --results stig-3.xml --report stig-3.html $ds > /dev/null
rule-result -f stig-3.xml sysctl_crypto_fips_enabled selinux_state package_audit_installed package_usbguard_installed
grep -o '<result>[a-z]*</result>' stig-3.xml | sort | uniq -c
```

- `--tailoring-file` loads your file on top of the data stream. Without it, `oscap` wouldn't know your profile id.
- `--profile` now names your profile, not the STIG one.
- `--results` and `--report` write the machine-readable results and the HyperText Markup Language (HTML) report, as in earlier scans.
- The last two lines read the four rules' results and count every result type in the file.

```mermaid
flowchart TD
  T["srv1-tailoring.xml: profile stig_srv1"] --> E["oscap xccdf eval --tailoring-file --profile"]
  D["data stream: the STIG profile and its rules"] --> E
  E --> R["stig-3.xml and stig-3.html"]
```

**Predict.** Four rules are deselected. How many more rules will read `notselected` in `stig-3.xml` than in an untailored scan?

**Task 3.** Scan `srv1` with the tailored profile into `/srv/scans/stig-3.xml` and `stig-3.html`, and check that the four deviations read `notselected`.

### What happened

```text
sysctl_crypto_fips_enabled notselected
selinux_state notselected
package_audit_installed notselected
package_usbguard_installed notselected
```

The four deviations read `notselected`, as planned. The counts hold a surprise. Measured on the lab, against an untailored scan of `srv1` in the same state:

| Scan | fail | notselected |
|---|---|---|
| STIG profile | 118 | 600 |
| your `stig_srv1` profile | 114 | 605 |

Fail went down by 4: your four deviations. But notselected went up by **five**, not four. (The 600 is the 1073 rules of the content minus the STIG profile's 473.)

The fifth is `service_auditd_enabled`, which was `notapplicable` before. In the content it has an XCCDF `requires` on `package_audit_installed`: "enable the service" depends on "install the package". When the package rule is deselected, the scanner leaves out the rule that depends on it too. So 4 fails plus 1 `notapplicable` became 5 `notselected`.

Open `stig-3.html` and the report's title is your tailored profile's title. Anyone reading it knows deviations were applied.

```show
title: "What tailoring changed in the results"
text: "Step through two scans of the same server, untailored and tailored."
simplifies: "Counts are measured on the lab after the earlier labs' fixes; pass and the other result types didn't change and aren't shown."
scene: {type: table, from: "baseline-scan-deviations, OpenSCAP 1.4.6 on srv1: stig vs stig_srv1 scans"}
tables:
  "same server, two profiles":
    columns: [profile, fail, notselected]
    rows: [[stig, "118", "600"]]
  "the rules that moved":
    columns: [rule, stig, stig_srv1]
    rows: []
simulate:
  - caption: "The untailored scan of srv1 in its current state: 118 rules fail, and the 600 rules the STIG profile leaves out are reported as not in the profile (notselected)."
  - caption: "The four deviations were fails. In the tailored scan they are left out of the profile: notselected."
    tables:
      "the rules that moved": {set: [[package_audit_installed, fail, notselected], [package_usbguard_installed, fail, notselected], [selinux_state, fail, notselected], [sysctl_crypto_fips_enabled, fail, notselected]]}
    mark: {"the rules that moved": {package_audit_installed: {stig_srv1: muted}, package_usbguard_installed: {stig_srv1: muted}, selinux_state: {stig_srv1: muted}, sysctl_crypto_fips_enabled: {stig_srv1: muted}}}
  - caption: "A fifth rule moves too: service_auditd_enabled requires package_audit_installed, so leaving out the package rule leaves it out as well. It was notapplicable."
    tables:
      "the rules that moved": {set: [[service_auditd_enabled, notapplicable, notselected]]}
    mark: {"the rules that moved": {service_auditd_enabled: warn}}
  - caption: "The counts: fail 118 − 4 = 114, notselected 600 + 5 = 605. Four rules are on your register, five left the report, so the fifth needs a line in the record too."
    tables:
      "same server, two profiles": {set: [[stig_srv1, "114", "605"]]}
    mark: {"same server, two profiles": {stig_srv1: {fail: ok, notselected: warn}}}
```

```quiz
question: "An auditor reads stig-3.html and asks why selinux_state isn't in the failed list. What do you show them?"
choices:
  - text: "The tailoring file, which deselects it, and the deviation record with its evidence, owner and review date"
    correct: true
    why: "notselected is honest only if the decision behind it can be shown."
  - text: "The scan result, which says notselected, so it isn't a finding"
    why: "notselected says it was left out, not why; the record is the why."
  - text: "Nothing: SELinux doesn't apply to containers"
    why: "That's the reason, but the auditor needs the evidence and the approval, not your word."
```

## Summary

- Every failed rule ends as a fix, a deviation or an accepted risk. The last two need a written record.
- You proved with commands and their output why four rules can't be met on this server. A container's kernel, boot and hardware belong to its host.
- A useful record holds the rule, the reason, the compensating control, the risk owner, the approval date and the review date. "None" is an honest compensating control.
- The person who accepts a risk must have the authority to. It isn't the administrator who found the problem.
- You generated the tailoring file from the register, so the people's record and the scanner's can't drift apart.
- In the tailored scan the four rules read as not selected, and so did a fifth that depends on one of them. Compare the counts, and record what else left the report.
- A rule that a command can fix on this server is a fix, even when a related rule is a deviation.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Deviation | A rule that doesn't fit this system, for a reason you can show | Concepts for this lab |
| Accepted risk | A rule that fits, but that someone with the authority decides not to meet yet | Concepts for this lab |
| Compensating control | Something else that covers the same risk | Concepts for this lab |
| Risk owner | The person who accepts the risk of a rule that isn't met | Concepts for this lab |
| Authorizing Official | The person NIST's Risk Management Framework names to make that decision | Concepts for this lab |
| POA&M | The plan in which many organizations track deviations and accepted risks, NIST control CA-5 | Concepts for this lab |
| Register | The list of deviations, one row for each rule | Part 1 — Prove it, then write it down |
| Tailoring file | A small file with your own profile, which extends one in the content | Concepts for this lab |
| Not selected | The result for a rule that the profile leaves out | Part 3 — Scan with the tailoring |

## Verify

```console
labctl check baseline-scan-deviations
```

The **Checks** panel runs the same checks.

## Security lens

- A deviation is a security decision made by people. The easiest way to hide a weakness is to deselect it; review deviations as carefully as code.
- The tailoring file controls what the scanner checks. Keep it in version control next to the register, and treat a change to it like a change to a firewall rule.
- Notice it: a report's profile title and id say whether a scan was tailored. A results file of the untailored profile next to the tailored one makes every deviation visible.
- Review dates matter. When `srv1`'s job moves to a real server, these four rules can be met there, and the deviations should end.

## Further consideration

1. The register says "system owner" as risk owner. In your organization, who should accept a high-severity deviation, and who should be told about it?
2. `service_auditd_enabled` dropped out because it requires a deselected rule. How would you make sure an auditor sees that fifth rule, which nobody wrote into the register?

## Reference

- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final): CA-5, Plan of Action and Milestones, and its guidance on authorization packages and federal reporting; CM-6, configuration settings, item c on deviations (Introduction, Concepts).
- [NIST SP 800-70 Rev. 5, National Checklist Program for IT Products (May 2026)](https://csrc.nist.gov/pubs/sp/800/70/r5/final), §2.4.3: a checklist as a starting point, deviations with documented justifications, risk acceptance and compensating controls (Introduction).
- [NIST SP 800-37 Rev. 2](https://csrc.nist.gov/pubs/sp/800/37/r2/final): the risk management framework and the authorizing official (Concepts).
- [NIST IR 7275 Rev. 4](https://csrc.nist.gov/pubs/ir/7275/r4/final): the XCCDF 1.2 specification, tailoring and `requires` (Concepts, Parts 2 and 3); §6.7.1, the reasons for a separate tailoring element, including capturing manual tailoring actions (Concepts).
- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): tailoring and `--tailoring-file` (Parts 2 and 3).
- [autotailor in the OpenSCAP repository](https://github.com/OpenSCAP/openscap/blob/main/utils/autotailor): the tool's options (Part 2).
- [column(1)](https://man7.org/linux/man-pages/man1/column.1.html): `-t` and `-s` (Part 1).
- Lesson `baseline-reading-what-a-container-cant-show`: the VM's kernel, AppArmor as its security module, FIPS mode at boot, the audit system and USB in a container, and the read-only `/proc/sys` (What's real here, Part 1).
- SCAP Security Guide 0.1.82 on `srv1`: the rules' STIG IDs, severities and `requires`, read from `ssg-almalinux10-ds.xml`; every output and count above measured on the lab (Parts 1 to 3).
