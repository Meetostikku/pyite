# SCAP: how a scanner reads a baseline

## Before you start

- `compliance-reading-stigs` (35-cyber-compliance): what a Security Technical Implementation Guide (STIG) is, its rules, severities, and checklists.
- `compliance-reading-nist-controls` and `compliance-reading-pci`: the control catalogue and the card-industry standard the rules point back to.

## The problem: checking baselines at scale

A **hardening baseline** is a list of settings a system must have. Examples include "root may not log in over Secure Shell (SSH)", "a session locks after ten minutes", and "use only approved ciphers".

Module 35 showed where these lists come from:

- Security Technical Implementation Guides (STIGs) from the US Defense Information Systems Agency (DISA)
- Security controls from the National Institute of Standards and Technology (NIST) Special Publication (SP) 800-53
- Requirements from the Payment Card Industry (PCI) Data Security Standard (DSS)

The STIG for one operating system (OS) has hundreds of rules. Nobody checks hundreds of rules on hundreds of servers by hand every month. Even a careful engineer makes mistakes by server ninety.

This lesson explains the machine-readable form of those checklists. A scanner reads a checklist, tests a running server against each rule, and writes down the results. Another tool—or an auditor—can read that report back later.

The standard format for this is the **Security Content Automation Protocol (SCAP)**. In this module, the scanner is OpenSCAP's `oscap`, and the rule set comes from the **SCAP Security Guide (SSG)**. Every count, name, and excerpt below was measured on `srv1`, the AlmaLinux 10 server in this module's labs, using `scap-security-guide` 0.1.82 and `oscap` 1.4.6.

## One rule, one server, end to end

Before learning any format names, follow a single scan from start to finish. Take one requirement in plain English: *the operating system must not allow root to log in directly over SSH.*

For a person, that is one line to look up in a configuration file. For a machine, it raises several exact questions. Which files should it read? What spelling counts? What if the setting appears in two files? What if SSH is not even installed?

When you scan `srv1` against the STIG baseline, the scanner walks through five steps for that one rule:

1. **Pick the rule from a profile.** One rule file holds over a thousand rules for different baselines. You tell the scanner which baseline you want—here, the STIG profile (`stig`). That profile turns on 473 rules, including the SSH root-login rule.
2. **Check whether the rule applies to `srv1`.** Before testing SSH settings, the scanner asks whether this rule makes sense on this system (for example, whether an SSH server package is installed and whether the system has a kernel package). If not, it skips the rule and records `notapplicable`.
3. **Read the system.** The rule points to an exact machine-readable check (`oval:ssg-sshd_disable_root_login:def:1`). That check reads `/etc/ssh/sshd_config` and every `.conf` file in `/etc/ssh/sshd_config.d`, collecting every `PermitRootLogin` line it finds.
4. **Compare what it found with what the rule wants.** The check requires every collected `PermitRootLogin` line to say `no`. On `srv1` as installed, `25-permitrootlogin.conf` sets `PermitRootLogin yes`, so the check fails.
5. **Write the result to a file.** The scanner records `fail` for that rule—along with the lines it collected as evidence—into a results file such as `stig-1.xml`, and can also build a web report and a self-contained audit package.

```mermaid
flowchart TD
  A["Requirement in words: no direct root login over SSH"] --> B["XCCDF rule: title, rationale, references, fixes"]
  B --> C["OVAL definition: the test the machine runs"]
  C --> D["Collected items from srv1: the PermitRootLogin lines"]
  D --> E["Result: pass or fail, written to a results file"]
```

This is the command that runs that scan on `srv1` (you run this in `baseline-scan-first-scan`):

```bash
oscap xccdf eval --profile xccdf_org.ssgproject.content_profile_stig \
  --results stig-1.xml --results-arf stig-1-arf.xml --report stig-1.html \
  /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
```

It evaluates `srv1` against every rule in the STIG profile and writes three output files so both tools and people can read the results.

| Part of the command | What it means |
|---|---|
| `oscap xccdf eval` | Run OpenSCAP's checklist evaluator against the local host. |
| `--profile xccdf_org.ssgproject.content_profile_stig` | Choose the DISA STIG profile inside the content file. |
| `--results stig-1.xml` | Save the machine-readable checklist results (every rule's verdict). |
| `--results-arf stig-1-arf.xml` | Save a self-contained report package that bundles the rules, results, and collected evidence. |
| `--report stig-1.html` | Generate a HyperText Markup Language (HTML) report you can open in a browser. |
| `/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml` | The rule-content file to read from. |

## The pieces, and what each one carries

SCAP is not one giant language. Defined in NIST SP 800-126 (version 1.3 in Revision 3, which `srv1`'s content declares as `scap-version="1.3"`), SCAP is an agreement on how five smaller standards fit together and travel in one package. Each standard handles one step of the scan you just followed:

- **The list of rules and the profile you picked from:** **Extensible Configuration Checklist Description Format (XCCDF)**. It holds each rule's title, why it matters, how to fix it, which standards require it, and which rules a profile selects.
- **The exact check that read the file:** **Open Vulnerability and Assessment Language (OVAL)**. It tells the machine which files to read, which pattern to match, and what value counts as a pass.
- **The "does this apply here?" test:** **Common Platform Enumeration (CPE)**. It gives standard names to platforms—such as "AlmaLinux 10" or "a system with `openssh-server` installed"—so the scanner can skip rules that do not fit.
- **The questions a machine cannot answer:** **Open Checklist Interactive Language (OCIL)**. It holds questionnaires for rules that need a person, such as checking whether an SSH private key has a passphrase.
- **The packaged report:** **Asset Reporting Format (ARF)**. It wraps the scan results, the content that produced them, and a description of the scanned system into one file that can travel to an auditor without the scanner nearby.

Splitting the description (XCCDF) from the check (OVAL) lets one check serve many baselines. The SSH root-login check is reused, unchanged, by the STIG profile, the PCI DSS profile, and a Center for Internet Security (CIS) Benchmark profile inside the same file.

Think of a SCAP data stream like a recipe book. XCCDF is the text a cook reads: each recipe, why it works, and which dishes need it. OVAL is the measuring kit that defines what "a pinch" means in exact grams. A **profile** is a menu—the set of recipes chosen for one occasion.

The analogy stops at the results. A recipe book never writes down how your meal turned out, whereas SCAP has dedicated formats (`--results` and ARF) to record what the scan found.

| Piece | Question it answers | Example from `srv1`'s content |
|---|---|---|
| XCCDF benchmark | What are all the rules, and how are they grouped? | 1073 rules in 152 groups, with 165 values |
| XCCDF profile | Which rules apply for this baseline, with which values? | `stig` selects 473 rules and refines 56 values |
| OVAL definitions | How exactly is each rule checked? | `oval:ssg-sshd_disable_root_login:def:1` |
| CPE platforms | Does this rule apply to this system at all? | "the system has a kernel package", "the target is not a container" |
| Data stream | How are the pieces shipped together? | one file, `ssg-almalinux10-ds.xml`, 22 MB |
| Results and ARF | What did the scan find? | `stig-1.xml` and `stig-1-arf.xml` in the first lab |

All of those pieces ship together in a single **source data stream** file. Before running a scan, you can inspect what profiles a data stream holds with `oscap info` (you run this in `baseline-scan-first-scan`):

```bash
oscap info /usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml
```

`oscap info` reads a SCAP file without scanning the system and prints its document type, SCAP version, checklist ID, and every profile inside it. The only argument is the path to the data stream file. Here is the relevant part of its output on `srv1` (trimmed from 17 profiles to three):

```text
Document type: Source Data Stream
Stream: scap_org.open-scap_datastream_from_xccdf_ssg-almalinux10-xccdf.xml
Version: 1.3
Checklists:
	Ref-Id: scap_org.open-scap_cref_ssg-almalinux10-xccdf.xml
		Profiles:
			Title: CIS AlmaLinux OS 10 Benchmark for Level 2 - Server
				Id: xccdf_org.ssgproject.content_profile_cis
			Title: PCI-DSS v4.0.1 Control Baseline for AlmaLinux OS 10
				Id: xccdf_org.ssgproject.content_profile_pci-dss
			Title: DISA STIG for AlmaLinux OS 10
				Id: xccdf_org.ssgproject.content_profile_stig
```

Read the fields from top to bottom:

- `Document type` and `Version` confirm this is a SCAP 1.3 source data stream.
- `Stream` and `Ref-Id` name the data stream and its XCCDF checklist inside the file.
- Each profile lists a human-readable `Title` and the exact `Id` you pass to `--profile`.

The STIG profile aligns "to the DISA STIG for AlmaLinux OS 10 V1R2". Because AlmaLinux 10 is built from the same sources as Red Hat Enterprise Linux (RHEL) 10, its rules carry the RHEL 10 STIG IDs.

```figure
type: stack
title: What a source data stream bundles, outermost first
note: "As listed by oscap info on srv1; SCAP 1.3 (NIST SP 800-126 Rev. 3)."
layers:
  - {name: data stream collection, note: "ssg-almalinux10-ds.xml"}
  - {name: XCCDF benchmark, note: "rules, groups, values, profiles", group: checklist}
  - {name: OVAL definitions, note: "the checks", group: checks}
  - {name: OCIL questionnaires, note: "checks a person answers", group: checks}
  - {name: CPE dictionary and checks, note: "which platforms a rule is for", group: checks}
```

## Where the rules come from

The scanner and the rules are separate packages. On `srv1`, `openscap-scanner` 1.4.6 provides the `oscap` scanner and contains no rules of its own. The `scap-security-guide` 0.1.82 package (packaged by AlmaLinux) installs the rule content: one source data stream at `/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml`, plus 17 Ansible playbooks in `/usr/share/scap-security-guide/ansible/`, one per profile, such as `almalinux10-playbook-cis.yml`.

That content is built by the open-source **ComplianceAsCode** project (BSD-3-Clause licence). It started in 2011 as a collaboration between US government agencies and commercial operating system vendors under the name SCAP Security Guide (SSG), and was renamed ComplianceAsCode in September 2018. That history is why the package and file names still say `ssg`.

Inside the project, contributors write each rule once as a YAML Ain't Markup Language (YAML) file (`rule.yml`, which may contain Jinja macros) in a folder such as `linux_os/guide/<group>/<rule_id>/`. Next to it live the rule's OVAL check (`oval/`) and its fixes (`bash/shared.sh`, `ansible/shared.yml`). Many checks are generated from shared templates, following the project's goal: "Write once and generate security content in XCCDF, Ansible, and others". Security identifiers—Common Configuration Enumeration (CCE), NIST, and STIG IDs—are all sourced from those YAML rule files.

Each target operating system is a **product** folder under `products/` (for example `products/rhel9/`) with its own `product.yml` and `profiles/` directory. A profile is a YAML file that selects rules and sets variables aligned to a compliance standard. Building a product (`./build_product rhel9`, or `cmake` and `make rhel9-content`) compiles the YAML rules, templates, and OVAL 5.11 checks into SCAP files named `ssg-<product>-<type>.xml`—for example, `ssg-rhel9-ds.xml` as a SCAP 1.3 source data stream.

Linux distributions then package that built content:

- `scap-security-guide` on RHEL, Fedora, and derivatives such as AlmaLinux
- `ssg-debian`, `ssg-debderived`, `ssg-nondebian`, and `ssg-applications` on Debian
- Pre-built release zip archives on the ComplianceAsCode GitHub release page

Because the project updates rules, profiles, and STIG IDs over time, installing a newer `scap-security-guide` can change what a scan checks or reports. That is why this module pins and states its version (`0.1.82`).

## XCCDF: rules, groups, values, and profiles

Now look inside the XCCDF layer from step 1 of the worked scan. A **rule** represents one requirement. Here is the SSH root-login rule from `srv1`'s data stream, with its long text, extra references, and fix bodies shortened:

```text
<xccdf-1.2:Rule selected="false" id="xccdf_org.ssgproject.content_rule_sshd_disable_root_login" severity="medium">
  <xccdf-1.2:title>Disable SSH Root Login</xccdf-1.2:title>
  <description>…</description>  <rationale>…</rationale>
  <reference href="…unix-linux">RHEL-10-700620</reference>  <reference …/> (many)
  <fix system="urn:xccdf:fix:script:sh" …/>
  <fix system="urn:xccdf:fix:script:ansible" …/>
  <xccdf-1.2:check system="http://oval.mitre.org/XMLSchema/oval-definitions-5">
    <xccdf-1.2:check-content-ref href="ssg-almalinux10-oval.xml" name="oval:ssg-sshd_disable_root_login:def:1"/>
  </xccdf-1.2:check>
  <xccdf-1.2:check system="http://scap.nist.gov/schema/ocil/2"> … </xccdf-1.2:check>
</xccdf-1.2:Rule>
```

Read it from top to bottom:

- **`id`** is the rule's permanent name, used by every tool.
- **`severity="medium"`** maps to the STIG's Category II severity.
- **`selected="false"`** means the rule stays off unless a profile turns it on.
- **`fix`** entries provide ready-made remediations: a shell script and an Ansible automation task for the same change.
- **`check`** does not hold the test itself. Instead, it points by name to an OVAL definition for the machine, and to an OCIL check for a person.

**Groups** organize rules by subject, nested like folders: services, then SSH, then the SSH server. Groups do not change any pass/fail verdict. They keep a 1073-rule checklist navigable and form the tree you see in an HTML report.

A **value** is a blank a rule leaves open. "End idle sessions after N seconds" needs a number for N, and different baselines require different timeouts. The value `var_accounts_tmout` offers named choices called **selectors**:

| Selector | Value | Who picks it |
|---|---|---|
| `5_min` | 300 | |
| `10_min` | 600 | the STIG profile |
| `15_min` | 900 | |
| `30_min` | 1800 | |

A **profile** turns a benchmark into a specific baseline. It holds `select` lines that turn rules on and `refine-value` lines that pick a selector for each open value.

For example, the STIG profile includes `refine-value idref="…var_accounts_tmout" selector="10_min"`. That is why the STIG timeout rule expects 600 seconds. Another profile can select `15_min` and reuse the exact same rule and OVAL check.

```show
title: "One rule, two profiles"
text: "Step through how a profile turns a shared rule into its own requirement. The rule accounts_tmout ends idle sessions after N seconds, and the value var_accounts_tmout holds N."
simplifies: "Two profiles and one value are shown; the real data stream has 17 profiles and 165 values. 'Another profile' stands for any profile that picks 15_min."
stage:
  nodes:
    stig: {at: [60, 50], icon: "📋", label: "profile stig"}
    other: {at: [60, 230], icon: "📋", label: "another profile"}
    rule: {at: [300, 140], icon: "📄", label: "rule accounts_tmout"}
    value: {at: [540, 140], icon: "🔧", label: "value var_accounts_tmout"}
  links:
    - stig-rule
    - other-rule
    - rule-value
tables:
  "what each profile asks for":
    columns: [profile, "rule selected?", "idle timeout N"]
    rows: []
simulate:
  - caption: "The rule exists once in the benchmark, with selected=false. On its own it asks for nothing, and N is still a blank."
    tables: {"what each profile asks for": {set: [[stig, "not yet", "—"], [another, "not yet", "—"]]}}
  - caption: "The STIG profile selects the rule, and its refine-value line picks the selector 10_min for the rule's value, which means 600 seconds."
    send: [{from: stig, to: rule, label: "select", color: "#1c7ed6"}, {from: rule, to: value, label: "10_min", color: "#1c7ed6", at: 0.6}]
    tables: {"what each profile asks for": {set: [[stig, "yes", "600 s"]]}}
  - caption: "Another profile can select the same rule with its own selector, here 15_min, 900 seconds. The rule and its OVAL check stay the same; only the number filled into the blank changes."
    send: [{from: other, to: rule, label: "select", color: "#2b8a3e"}, {from: rule, to: value, label: "15_min", color: "#2b8a3e", at: 0.6}]
    tables: {"what each profile asks for": {set: [[another, "yes", "900 s"]]}}
  - caption: "One rule, one check, two requirements. A result for accounts_tmout only means something together with the profile it was scanned against, so always note which profile a result came from."
```

**Tailoring** is an organisation's own adjustment to a profile. Instead of editing the vendor's data stream, you keep a small separate tailoring file. It declares a new profile that `extends` an existing one and lists only the differences: a rule turned off, or a value switched to a different selector.

When the vendor ships an updated data stream, your tailoring file still applies cleanly on top. Lab `baseline-scan-deviations` writes a tailoring file for rules `srv1` cannot meet, along with the justification for each change.

## OVAL: objects, states, and tests

Steps 3 and 4 of the worked scan happen in OVAL. Every OVAL check is built from three parts. Learning their names pays off, because scan reports print them:

- An **object** names what to collect from the system, such as "every line in the `.conf` files of `/etc/ssh/sshd_config.d` that matches this pattern".
- A **state** defines what a collected item must look like, such as "the captured value is exactly `no`".
- A **test** pairs an object with a state and specifies how many items must match: all of them, at least one, or none.

A **definition** combines tests with AND and OR logic to produce the final verdict for one rule. Here are the real OVAL parts behind the SSH root-login rule:

```text
<ind:textfilecontent54_object id="oval:ssg-obj_sshd_disable_root_login_config_dir:obj:1">
  <ind:path>/etc/ssh/sshd_config.d</ind:path>
  <ind:filename operation="pattern match">.*\.conf$</ind:filename>
  <ind:pattern operation="pattern match">^[ \t]*(?i)PermitRootLogin(?-i)[ \t]+(.+?)[ \t]*(?:$|#)</ind:pattern>
  <ind:instance operation="greater than or equal" datatype="int">1</ind:instance>
</ind:textfilecontent54_object>
<ind:textfilecontent54_state id="oval:ssg-state_sshd_disable_root_login_config_dir:ste:1">
  <ind:subexpression operation="pattern match">^no$</ind:subexpression>
</ind:textfilecontent54_state>
<ind:textfilecontent54_test check="all" check_existence="any_exist" … >
```

The object collects every `PermitRootLogin` line across every drop-in file—small extra config files placed in `/etc/ssh/sshd_config.d`—and captures the word after it. The state requires that word to be `no`. The test sets `check="all"`, meaning **every** collected line must match. The full definition also checks `/etc/ssh/sshd_config` itself and verifies that the option is set somewhere.

That `check="all"` rule matters in practice. OpenSSH uses the **first** value it reads for any option (`sshd_config(5)`). Suppose one drop-in file sets `PermitRootLogin no` and a later file sets `PermitRootLogin yes`. `sshd` refuses root login, yet the scan still fails.

That strictness is intentional. If a later edit reorders the files, a leftover `PermitRootLogin yes` would silently turn root logins back on. Lab `baseline-scan-fix-by-hand` encounters this exact situation on `srv1`.

```show
title: "How oscap decides one rule"
text: "Step through sshd_disable_root_login on srv1 as it was installed."
simplifies: "Only the drop-in test is shown; the real definition also checks /etc/ssh/sshd_config, that the option is set somewhere, and whether sshd is installed and required at all."
stage:
  nodes:
    oscap: {at: [50, 140], kind: server, label: "oscap"}
    xccdf: {at: [250, 40], icon: "📄", label: "XCCDF rule"}
    oval: {at: [250, 240], icon: "📐", label: "OVAL test"}
    files: {at: [480, 240], icon: "📁", label: "sshd_config.d"}
    results: {at: [480, 40], icon: "🧾", label: "results file"}
  links:
    - oscap-xccdf
    - oscap-oval
    - oval-files
    - oscap-results
tables:
  "collected items":
    columns: [file, "word after PermitRootLogin", "matches the state (no)?"]
    rows: []
simulate:
  - caption: "The profile selected the rule, and its platform applies, so oscap follows the rule's check to its OVAL definition."
    send: [{from: xccdf, to: oscap, label: "check-content-ref", color: "#1c7ed6"}, {from: oscap, to: oval, label: "evaluate def", color: "#1c7ed6", at: 0.6}]
  - caption: "The object is collected: every PermitRootLogin line in the drop-in files. On srv1 as installed there is one, in 25-permitrootlogin.conf."
    send: [{from: oval, to: files, label: "collect object", color: "#1c7ed6"}, {from: files, to: oval, label: "1 item", color: "#2b8a3e", at: 0.7}]
    tables: {"collected items": {set: [["25-permitrootlogin.conf", "yes", "no"]]}}
  - caption: "The test needs every item to match the state. One doesn't, so the test is false, the definition is false and the rule fails."
    ports: {oval:files: {text: "check=all: false", tone: bad}}
  - caption: "oscap writes fail for the rule into the results, with the item it collected, so the evidence travels with the verdict. Anyone reading the results can see which file and which line failed; you fix this one and rescan it in lab baseline-scan-fix-by-hand."
    send: [{from: oscap, to: results, label: "rule-result: fail", color: "#c92a2a"}]
```

## CPE: does the rule apply here?

Step 2 of the worked scan uses CPE. Not every rule makes sense on every system. A rule requiring a boot-loader password means nothing inside a container, which never boots.

To handle this, a rule or group can name a **platform**. The scanner runs that platform's own small OVAL check first. If the platform does not match, the scanner skips the rule and marks it `notapplicable`.

In SSG's documentation, the `machine` platform matches only bare-metal servers and virtual machines (VMs). On `srv1`, SSG's container test checks for the marker files `/.dockerenv` and `/run/.containerenv`. Another platform, `system_with_kernel`, covers about 190 rules and groups; it matches whenever a `kernel` package is installed.

Here is what changed when we measured the module's container image with and without a kernel package:

| `srv1`'s image | pass | fail | notapplicable | notchecked |
|---|---|---|---|---|
| without a kernel package | 63 | 9 | 400 | 1 |
| with `kernel-core` installed | 130 | 150 | 186 | 7 |

Without a kernel package, SSG treated the image as a minimal container image and marked every SSH-server, password, and banner rule `notapplicable`. To let those rules run, the lab image installs `kernel-core`. That kernel is never booted—`srv1` still runs on the lab VM's kernel. Lesson `baseline-reading-what-a-container-cant-show` explains which findings that leaves behind.

## Results: more than pass and fail

Step 5 of the worked scan writes a result for every rule. Every selected rule finishes with one of nine XCCDF result types (listed in the OpenSCAP manual):

| Result | Means | On `srv1` |
|---|---|---|
| `pass` | the system meets the rule | `/var/log` has the right owner |
| `fail` | it doesn't | root may log in over SSH |
| `error` | the checker couldn't finish, so the outcome is uncertain | a probe crashed |
| `unknown` | the checker hit a problem and can't say | |
| `notapplicable` | the rule's platform doesn't match this system | a rule for the boot loader, in a container |
| `notchecked` | no automated check ran; a person must decide | "SSH private keys have a passphrase" |
| `notselected` | the profile didn't select the rule | the 600 rules the STIG profile leaves out |
| `informational` | checked, but only to report information | |
| `fixed` | it failed, and remediation during the scan made it pass | after `oscap xccdf eval --remediate` |

Two results commonly trip up newcomers:

- **`notapplicable` is not a pass.** It means the question did not apply, and an auditor will still ask why.
- **`notchecked` is not a pass either.** It means a human must check it. Seven `notchecked` rules mean seven open questions.

`oscap` also signals the outcome through its exit code (`oscap(8)`). It returns `0` when all rules pass, `2` when at least one rule failed or is unknown, and `1` when the evaluation itself hit an error.

That distinction matters in automation. A script or pipeline that treats any non-zero exit code as a crash will report the first real finding as a scanner failure. Lab `baseline-scan-drift` runs the scan from `systemd` and explicitly marks exit code `2` as success.

Finally, OpenSCAP calculates a **score** from 0 to 100 using the XCCDF default scoring model. `srv1` scores about 43.5 as installed. A score is useful for tracking trends over time, but it hides which findings are severe, so engineers work from the findings list instead.

## One finding, many names

Ask an auditor, a scanner, and a policy writer about the SSH root-login finding, and you will hear different names for the same issue. All of them live in the rule's references, and a clear report lists them side by side:

| Name | Value | Who uses it |
|---|---|---|
| SSG rule id | `sshd_disable_root_login` | the scanner, tailoring files, remediation |
| STIG ID | `RHEL-10-700620` | the STIG document and its checklists |
| Vulnerability ID | `V-281265` | DISA checklists and audit reports |
| Rule ID | `SV-281265r1184765_rule` | the exact revision of the STIG rule (`r` and a revision number) |
| Security Requirements Guide (SRG) | `SRG-OS-000109-GPOS-00056` | the general-purpose operating system requirement the STIG rule implements |
| NIST SP 800-53 | `AC-6(2)`, `AC-17(a)`, `IA-2`, `CM-7(a)` and more | the control catalogue the requirement serves |
| PCI DSS v4.0.1 | `2.2.6` | the card-industry requirement |

Two quirks show up when you inspect this content closely:

- The NIST references in SSG 0.1.82 point to SP 800-53 **Revision 4**, not the newer Revision 5. Double-check control numbers against Revision 5 before putting them in a report.
- DISA's **Control Correlation Identifiers (CCIs)**, which STIGs use to map each rule to SP 800-53, are not in this data stream at all. They are part of DISA's published STIGs, covered in `compliance-reading-stigs`.

## Fixes come with the rules

Most rules carry ready-made fixes, like the shell script and Ansible task shown in the rule above. Before applying any change, you choose whether to generate a fix file you can review first or let the scanner change the system in place. `oscap` supports three ways to use those fixes:

- **Generate a fix file for a whole profile** with `oscap xccdf generate fix` (passing `--fix-type ansible` or `--fix-type bash` and the profile ID). This writes a playbook or shell script without changing the system.
- **Generate fixes from a results file** with `oscap xccdf generate fix --fix-type ansible --result-id <id> --output <file> <results.xml>`, where `--result-id` selects the scan inside the results file and `--output` names the file to write. Because it reads the results file, it includes fixes only for rules that actually failed on that host.
- **Apply fixes during the scan** with `oscap xccdf eval --remediate`. The `--remediate` flag tells `oscap` to run each failed rule's fix right away and recheck the rule, recording `fixed` if it now passes.

Remember what a generated fix is: code someone else wrote, running as root on your server. It is well-tested against the same OVAL checks, but it does not know your environment. A fix that enforces account lockout can lock out a service account, and a fix that tightens SSH can disconnect the administrator running it.

You run both `oscap xccdf generate fix` and `oscap xccdf eval --remediate` in `baseline-scan-remediate`, where you inspect a generated task before anything runs and apply only the fixes approved in a change ticket.

## Where the scanner stops

A clean scan is useful evidence, not proof that a system is secure. A scanner only verifies what its content describes, at the moment the scan runs:

- **Settings only.** It can confirm that a password policy requires 15 characters. It cannot see whether the shared admin password is written on a sticky note.
- **Rules for people.** Any `notchecked` rule requires human judgment, such as verifying that an SSH private key has a passphrase or that a local account is still needed.
- **Platform guesses.** Applicability relies on the content's CPE platforms, which can misjudge unusual environments such as a lab container.
- **A point in time.** A scan is a photograph, not a live feed. Lab `baseline-scan-drift` schedules a daily scan, because one colleague's "quick fix" can undo yesterday's clean report.

## Check your understanding

1. A rule says "sessions must time out" without naming a duration. Where in SCAP does the number come from, and how can two baselines share the rule while requiring different timeouts?
2. `srv1` has `PermitRootLogin no` in its first drop-in file and `PermitRootLogin yes` in a later one. What does `sshd` do, what does the scan report, and why do they disagree?
3. A report shows 400 rules `notapplicable` on a new image. Is that good news? What would you check first?
4. Your pipeline marks the scan step red every time it runs, even though the scan finished and wrote its report. What might the pipeline be reading, and what should it check instead?
5. An auditor quotes a DISA Vulnerability ID (such as `V-281265`), while your scanner report lists SSG rule IDs. Where do you look to match the two up, and why do the auditor and the scanner use different names for the same finding?

## Where you'll see this

- `baseline-reading-what-a-container-cant-show`: the kernel, boot, and disk rules a lab container can't meet, and how they're checked on a real server.
- `baseline-scan-first-scan`: the data stream, the STIG profile, a full scan, the result types, and the score.
- `baseline-scan-read-findings`: a finding's STIG ID, vulnerability ID, NIST and PCI DSS references, and the PCI DSS profile.
- `baseline-scan-fix-by-hand`: the OVAL `check="all"` strictness on SSH drop-ins, and rescans of one rule.
- `baseline-scan-remediate`: fixes generated from results, and `--remediate` with its `fixed` result.
- `baseline-scan-deviations`: tailoring files, and `notselected`.
- `baseline-scan-drift`: the scan as a scheduled service, and exit code 2.
- `baseline-network-devices` and `baseline-troubleshooting`: the module's other labs.

## Reference

- [NIST SP 800-126 Rev. 3, The Technical Specification for SCAP Version 1.3](https://csrc.nist.gov/pubs/sp/800/126/r3/final): SCAP as NIST's specification, version 1.3 (the pieces).
- [NISTIR 7275 Rev. 4, Specification for the XCCDF Version 1.2](https://csrc.nist.gov/pubs/ir/7275/r4/final): rules, groups, values, profiles, tailoring, and the rule-result types (XCCDF, results).
- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): source and result data streams, ARF as the result data stream, the table of XCCDF results, tailoring without modifying the content (the pieces, results).
- [oscap(8)](https://www.mankier.com/8/oscap): `xccdf eval`, its options and return codes 0, 1, and 2, `xccdf generate fix` with `--fix-type`, `--result-id`, and `--output` (one rule end to end, results, fixes).
- [OVAL Community, OVAL language](https://github.com/OVAL-Community/OVAL): the OVAL 5.11.2 documentation used by SCAP 1.3 (OVAL).
- [ComplianceAsCode content repository](https://github.com/ComplianceAsCode/content): project history, BSD-3-Clause licence, packaging, pre-built release zip archives, and `scap-security-guide` 0.1.82 (`ssg-almalinux10-ds.xml` on `srv1`, source of every count, id, value, reference, and OVAL excerpt in this lesson) (where the rules come from, all sections).
- [ComplianceAsCode, Creating content](https://complianceascode.readthedocs.io/en/latest/manual/developer/03_creating_content.html): YAML rule files, products, profiles, and generating XCCDF and Ansible from one source (where the rules come from).
- [ComplianceAsCode, Contributing with content](https://complianceascode.readthedocs.io/en/latest/manual/developer/06_contributing_with_content.html): rule directory layout, OVAL definitions, tests, objects, and states in SSG; the `machine` platform for bare-metal or virtual machines; severity high, medium, and low as CAT I, II, and III (where the rules come from, OVAL, CPE, names).
- [sshd_config(5)](https://man7.org/linux/man-pages/man5/sshd_config.5.html): "the first obtained value will be used" for each keyword (OVAL, the drop-in example).
- DISA, RHEL 10 STIG and AlmaLinux OS 10 STIG: the STIG requirements and identifiers the profile's references point to (names).
