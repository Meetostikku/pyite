# SCAP: how a scanner reads a baseline

## Introduction

**What SCAP is.** The **Security Content Automation Protocol (SCAP)** is a suite of specifications from the US National Institute of Standards and Technology (NIST) for writing down security configuration and vulnerability information in one standard, machine-readable way, so that it can be exchanged and processed by any tool that supports it ([NIST SCAP project](https://csrc.nist.gov/projects/security-content-automation-protocol)). In practice, it is how a hardening checklist becomes something a scanner can run.

**The problem it solves.** A **hardening baseline** is a list of settings a system must have. Examples include "root may not log in over Secure Shell (SSH)", "a session locks after ten minutes", and "use only approved ciphers".

Module 35 showed where these lists come from:

- Security Technical Implementation Guides (STIGs) from the US Defense Information Systems Agency (DISA)
- Security controls from NIST Special Publication (SP) 800-53
- Requirements from the Payment Card Industry (PCI) Data Security Standard (DSS)

The STIG for one operating system (OS) has hundreds of rules. Nobody checks hundreds of rules on hundreds of servers by hand every month. Even a careful engineer makes mistakes by server ninety.

Why does a new server need a list like this at all? NIST's guide to checklists gives the plain answer: vendors may ship restrictive security settings turned off, so that a product works and interoperates for as many customers as possible. Many products are therefore vulnerable in their default configuration, and working out a sound set of settings is hard even for experienced administrators ([NIST SP 800-70 Rev. 5 §1](https://csrc.nist.gov/pubs/sp/800/70/r5/final)).

NIST runs a National Checklist Program to collect such lists. The same section adds a warning worth keeping in mind for the whole module: no checklist makes a system completely secure, and none replaces ongoing work such as patching.

**Where it came from.** The United States government met the problem of checking baselines at scale on its own desktops. In March 2007 the Office of Management and Budget, part of the Executive Office of the President, told every agency running Windows desktops (the Vista release and the one before it) to adopt one set of security settings: the Federal Desktop Core Configuration, developed by NIST, the Department of Defense and the Department of Homeland Security. That covered every federal desktop and laptop on those systems, and agencies had to report how they were doing.

A list of settings written for people has to be turned into a test before anyone can check it, and everyone turns it differently. The budget office's August 2008 follow-up (memorandum M-08-22) named the risk: converting the test procedures into many non-validated checklists and tools leaves significant room for translation error.

**The decision: publish the definitive configuration once, as a machine-readable SCAP checklist, and require tools validated to read it, so every agency runs the same test and reports it in the same format, the Extensible Configuration Checklist Description Format (XCCDF).** The memo also admitted a limit, the one behind the not-checked result: not every setting could be checked by an automated scanner.

The memo covered desktops and laptops, not servers; this module applies the same idea to a server. The card at the end of "The problem: checking baselines at scale" steps through the 2007 to 2008 milestones one at a time.

Two more pieces of the story sit behind everything in this module. The National Checklist Program was set up to meet the Cyber Security Research and Development Act of 2002 ([NIST SP 800-70 Rev. 5 §1](https://csrc.nist.gov/pubs/sp/800/70/r5/final)). And the content this module scans with has a history of its own: **ComplianceAsCode** started in 2011 as a collaboration between US government agencies and commercial operating system vendors, under the name SCAP Security Guide, and was renamed ComplianceAsCode in September 2018 ([ComplianceAsCode content repository](https://github.com/ComplianceAsCode/content)). Who wrote SCAP's own specifications, and when, is in the fold at the end of "The pieces, and what each one carries".

**Where it's used today.** SCAP is still maintained: NIST is working on SCAP 1.4, which it describes as building on earlier releases to preserve interoperability ([NIST SCAP project](https://csrc.nist.gov/projects/security-content-automation-protocol)). ComplianceAsCode builds security policy content for Red Hat Enterprise Linux (RHEL), Fedora, Ubuntu, Debian and SUSE Linux Enterprise Server, and for products such as Firefox. It ships that content as SCAP data streams, Ansible playbooks and Bash scripts, and as checks for Kubernetes and OpenShift clusters ([ComplianceAsCode content repository](https://github.com/ComplianceAsCode/content)). One part of the 2008 design is winding down: NIST has announced the phased conclusion of its SCAP Validation Program, the program that tested products against SCAP, and stopped taking new applications ([NIST SCAP Validation Program](https://csrc.nist.gov/projects/scap-validation-program)).

**Where this lesson fits.** This is the first lesson of the module "Hardening to a baseline in practice", the hands-on side of the compliance module, whose `compliance-reading-stigs` lesson explains the documents themselves. It takes the checklist format apart, piece by piece, on one real rule. `baseline-reading-what-a-container-cant-show` then covers the rules a lab container can't meet. The six labs of the scan series, from `baseline-scan-first-scan` to `baseline-scan-drift`, scan, fix and keep one server. `baseline-network-devices` does the same for two routers without a scanner, and `baseline-troubleshooting` closes the module.

## Before you start

- `compliance-reading-stigs` (35-cyber-compliance): what a Security Technical Implementation Guide (STIG) is, its rules, severities, and checklists.
- `compliance-reading-nist-controls` and `compliance-reading-pci`: the control catalog and the card-industry standard the rules point back to.
- Basic Linux administration: editing a configuration file, installing a package, and what the remote-login service does. The excerpts are in Extensible Markup Language (XML), but you don't need to know it: each one is explained line by line.

## The problem: checking baselines at scale

This lesson explains the machine-readable form of those checklists. A scanner reads a checklist, tests a running server against each rule, and writes down the results. Another tool—or an auditor—can read that report back later.

The authors of the checklist format make the same argument in their own words. Automation is necessary for consistent and rapid checking, they write, because of the sheer number of things to check and the number of hosts an organization must assess, often many thousands ([XCCDF 1.2 specification §5.1](https://csrc.nist.gov/pubs/ir/7275/r4/final)). The trade-off is the one this lesson keeps returning to: a machine checks exactly what the checklist describes, every time, and nothing else.

The standard format for this is SCAP.

In this module, the scanner is OpenSCAP's `oscap`, and the rule set comes from the **SCAP Security Guide (SSG)**. Every count, name, and excerpt below was measured on `srv1`, the AlmaLinux 10 server in this module's labs, using `scap-security-guide` 0.1.82 and `oscap` 1.4.6.

Why publish the checklist in a form machines read, instead of letting every tool maker turn the written list into tests? The Introduction's desktop story gives the answer: many separate, non-validated conversions of the same written tests leave room for translation error.

So the design is to publish the definitive checklist once and have every tool read the same file. That is the shape of everything below. The checklist and its tests are written once; `oscap` runs them; the results file is the common report; and rules a machine can't judge come back `notchecked`, for a person.

The card below steps through the desktop story from the Introduction, from the first memo to validated scanners.

```show
title: One desktop baseline for the whole federal government, 2007 to 2008
text: Step through how a written desktop configuration became a machine-readable checklist with required scanners.
simplifies: "Four parties stand for many: every agency, every vendor's scanner. Only the milestones the August 2008 memo describes are shown; minor releases and the change board are left out."
stage:
  nodes:
    omb: {at: [40, 40], icon: "🏛", label: budget office}
    nist: {at: [40, 300], icon: "🏛", label: NIST}
    agency: {at: [380, 170], icon: "🏢", label: each agency}
    tool: {at: [720, 170], kind: server, label: validated scanner}
  links: [omb-agency, nist-agency, agency-tool]
tables:
  "the desktop baseline":
    columns: [when, what happened]
    rows: []
simulate:
  - caption: "March 2007: memorandum M-07-11 tells agencies running Windows XP or Vista to adopt the Federal Desktop Core Configuration's security settings (OMB M-08-22)."
    send: [{from: omb, to: agency, label: "M-07-11: adopt the settings"}]
    tables: {"the desktop baseline": {set: [["Mar 2007", "M-07-11: adopt the settings"]]}}
  - caption: "NIST first posts the settings in July 2007 (OMB M-08-22)."
    send: [{from: nist, to: agency, label: "the settings, first version"}]
    tables: {"the desktop baseline": {set: [["Jul 2007", "the settings, first version"]]}}
  - caption: "Agencies report on their desktops on 31 March 2008. That analysis, public comment and expert review change 40 settings (OMB M-08-22)."
    send: [{from: agency, to: omb, label: agency reports}]
    ports: {agency:nist: {text: 40 changed, tone: warn}}
    tables: {"the desktop baseline": {set: [["31 Mar 2008", "agency reports; 40 settings changed"]]}}
  - caption: "On 20 June 2008 NIST publishes Major Version 1.0 together with SCAP content: the same settings as a checklist a machine can run (OMB M-08-22)."
    send: [{from: nist, to: agency, label: "Version 1.0 + SCAP content"}]
    ports: {agency:nist: {text: Version 1.0, tone: ok}}
    tables: {"the desktop baseline": {set: [["20 Jun 2008", "Version 1.0 + SCAP content"]]}}
  - caption: "On 11 August 2008, M-08-22 requires SCAP-validated tools: non-validated conversions of the tests leave too much room for translation error (OMB M-08-22)."
    send: [{from: omb, to: agency, label: "M-08-22: use validated tools"}]
    ports: {tool:agency: {text: SCAP-validated, tone: ok}}
    tables: {"the desktop baseline": {set: [["11 Aug 2008", "M-08-22: use validated tools"]]}}
  - caption: "Every agency now runs the same checklist through a validated scanner and gets the results in one format, XCCDF. Settings no scanner can check are still left to people (OMB M-08-22)."
    send:
      - {from: agency, to: tool, label: scan with the SCAP checklist}
      - {from: tool, to: agency, label: XCCDF report, color: "#2b8a3e", at: 0.8}
    ports: {agency:tool: {text: same checklist, tone: ok}}
```


## One rule, one server, end to end

Before learning any format names, follow a single scan from start to finish. Take one requirement in plain English: *the operating system must not allow root to log in directly over SSH.*

For a person, that is one line to look up in a configuration file. For a machine, it raises several exact questions. Which files should it read? What spelling counts? What if the setting appears in two files? What if SSH is not even installed?

When you scan `srv1` against the STIG baseline, the scanner walks through five steps for that one rule:

1. **Pick the rule from a profile.** One rule file holds over a thousand rules for different baselines. You tell the scanner which baseline you want—here, the STIG profile (`stig`). That profile turns on 473 rules, including the SSH root-login rule.
2. **Check whether the rule applies to `srv1`.** Before testing SSH settings, the scanner asks whether this rule makes sense on this system (for example, whether an SSH server package is installed and whether the system has a kernel package). If not, it skips the rule and records `notapplicable`.
3. **Read the system.** The rule points to an exact machine-readable check (`oval:ssg-sshd_disable_root_login:def:1`). That check reads `/etc/ssh/sshd_config` and every `.conf` file in `/etc/ssh/sshd_config.d`, collecting every `PermitRootLogin` line it finds.
4. **Compare what it found with what the rule wants.** The check requires every collected `PermitRootLogin` line to say `no`. On `srv1` as installed, `25-permitrootlogin.conf` sets `PermitRootLogin yes`, so the check fails.
5. **Write the result to a file.** The scanner records `fail` for that rule—along with the lines it collected as evidence—into a results file such as `stig-1.xml`, and can also build a web report and a self-contained audit package.

The diagram shows the same path. It uses two format names that the next section explains: the Extensible Configuration Checklist Description Format (XCCDF) carries the rule, and the Open Vulnerability and Assessment Language (OVAL) carries the test.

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

SCAP is not one giant language. Defined in NIST SP 800-126 (version 1.3 in Revision 3, which `srv1`'s content declares as `scap-version="1.3"`), SCAP is an agreement on how a set of smaller standards fit together and travel in one package. Five of them handle the steps of the scan you just followed:

- **The list of rules and the profile you picked from:** **Extensible Configuration Checklist Description Format (XCCDF)**. It holds each rule's title, why it matters, how to fix it, which standards require it, and which rules a profile selects.
- **The exact check that read the file:** **Open Vulnerability and Assessment Language (OVAL)**. It tells the machine which files to read, which pattern to match, and what value counts as a pass.
- **The "does this apply here?" test:** **Common Platform Enumeration (CPE)**. It gives standard names to platforms—such as "AlmaLinux 10" or "a system with `openssh-server` installed"—so the scanner can skip rules that do not fit.
- **The questions a machine cannot answer:** **Open Checklist Interactive Language (OCIL)**. It holds questionnaires for rules that need a person, such as checking whether an SSH private key has a passphrase.
- **The packaged report:** **Asset Reporting Format (ARF)**. It wraps the scan results, the content that produced them, and a description of the scanned system into one file that can travel to an auditor without the scanner nearby.

Splitting the description (XCCDF) from the check (OVAL) lets one check serve many baselines. The SSH root-login check is reused, unchanged, by the STIG profile, the PCI DSS profile, and a Center for Internet Security (CIS) Benchmark profile inside the same file.

The split is a stated design choice, not an accident. The XCCDF specification says rule-checking systems are defined separately from XCCDF itself so that both can evolve and be used independently; XCCDF may even point at checking systems other than OVAL and OCIL ([XCCDF 1.2 specification §6.4.4.1](https://csrc.nist.gov/pubs/ir/7275/r4/final)).

What that buys shows up in the version numbers. SCAP 1.3 pairs XCCDF 1.2 with OVAL 5.11 ([NIST SP 800-126 Rev. 3 §2](https://csrc.nist.gov/pubs/sp/800/126/r3/final)), and the two languages move on separately: the OVAL board has since released OVAL 5.12.3, meant to line up with NIST's coming SCAP 1.4.

The other side of the split is that a rule's text and its test are two separate pieces. The text says what is wanted; only the OVAL test says what is actually read, which is why the worked scan above follows both.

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

<details class="deeper"><summary>Going deeper: who wrote the pieces, and when</summary>

SCAP's specifications name their authors, who come from government agencies and from industry. The dates below are the ones the documents themselves give.

- **XCCDF 1.2** is specified in NIST Interagency Report 7275 Revision 4, September 2011. Its authors are David Waltermire of NIST, Charles Schmidt of The MITRE Corporation, Karen Scarfone of Scarfone Cybersecurity and Neal Ziring of the National Security Agency (NSA). They thank the DISA Field Security Office's Vulnerability Management System and Gold Disk team for extensive review ([XCCDF 1.2 specification](https://csrc.nist.gov/pubs/ir/7275/r4/final), Acknowledgments).
- **SCAP 1.2** was released in its final version on 28 September 2011, as SP 800-126 Revision 2. It added ARF and Asset Identification and moved to XCCDF 1.2, OVAL 5.10 and CPE 2.3 ([NIST SP 800-126 Rev. 3](https://csrc.nist.gov/pubs/sp/800/126/r3/final), Appendix E, Change Log).
- **SCAP 1.3**, the version the content on srv1 declares, is SP 800-126 Revision 3, February 2018. Its authors are David Waltermire, Stephen Quinn and Harold Booth of NIST, Karen Scarfone, and Dragos Prisaca of G2, Inc. It added Software Identification tags and moved the Common Vulnerability Scoring System (CVSS) from version 2.0 to 3.0.
- **OVAL** is now developed in the open on GitHub under an OVAL board, which keeps the 5.11.2 documentation for SCAP 1.3 alongside its newer releases ([OVAL Community](https://github.com/OVAL-Community/OVAL)).
- **OpenSCAP**, the scanner in this module, was awarded SCAP 1.2 certification by NIST in 2014, according to the project's portal ([OpenSCAP portal](https://www.open-scap.org/)).

NIST is now working on SCAP 1.4, which it describes as building on earlier releases to preserve interoperability ([NIST SCAP project](https://csrc.nist.gov/projects/security-content-automation-protocol)).

</details>

## Where the rules come from

The scanner and the rules are separate packages. On `srv1`, `openscap-scanner` 1.4.6 provides the `oscap` scanner and contains no rules of its own. The `scap-security-guide` 0.1.82 package (packaged by AlmaLinux) installs the rule content: one source data stream at `/usr/share/xml/scap/ssg/content/ssg-almalinux10-ds.xml`, plus 17 Ansible playbooks in `/usr/share/scap-security-guide/ansible/`, one per profile, such as `almalinux10-playbook-cis.yml`.

That content is built by the open-source **ComplianceAsCode** project (BSD-3-Clause license). It began under the name SCAP Security Guide (SSG), which is why the package and file names still say `ssg`.

Inside the project, contributors write each rule once as a YAML Ain't Markup Language (YAML) file (`rule.yml`, which may contain Jinja macros) in a folder such as `linux_os/guide/<group>/<rule_id>/`. Next to it live the rule's OVAL check (`oval/`) and its fixes (`bash/shared.sh`, `ansible/shared.yml`). Many checks are generated from shared templates, following the project's goal: "Write once and generate security content in XCCDF, Ansible, and others". Security identifiers—Common Configuration Enumeration (CCE), NIST, and STIG IDs—are all sourced from those YAML rule files.

Each target operating system is a **product** folder under `products/` (for example `products/rhel9/`) with its own `product.yml` and `profiles/` directory. A profile is a YAML file that selects rules and sets variables aligned to a compliance standard. Building a product (`./build_product rhel9`, or `cmake` and `make rhel9-content`) compiles the YAML rules, templates, and OVAL 5.11 checks into SCAP files named `ssg-<product>-<type>.xml`—for example, `ssg-rhel9-ds.xml` as a SCAP 1.3 source data stream.

Linux distributions then package that built content:

- `scap-security-guide` on RHEL, Fedora, and derivatives such as AlmaLinux
- `ssg-debian`, `ssg-debderived`, `ssg-nondebian`, and `ssg-applications` on Debian
- Pre-built release zip archives on the ComplianceAsCode GitHub release page

Because the project updates rules, profiles, and STIG IDs over time, installing a newer `scap-security-guide` can change what a scan checks or reports. That is why this module pins and states its version (`0.1.82`).

```show
title: From one rule file to a scan on srv1
text: Step through the path a rule takes, from a contributor's YAML file to the scanner on your server.
simplifies: "One rule, sshd_disable_root_login; the project's templates, tests and the other 16 profiles are left out."
scene:
  type: lanes
  from: "ComplianceAsCode developer manual; scap-security-guide 0.1.82 on srv1"
  lanes: [{rule: the SSH rule}]
  slots: [{yaml: rule.yml}, {build: build}, {ds: data stream}, {pkg: package}, {scan: oscap}]
simulate:
  - caption: "A contributor writes the rule once, as rule.yml, next to its OVAL check and its Bash and Ansible fixes, in the ComplianceAsCode repository."
    pins: {now: yaml}
    mark: {rule.yaml: {text: "rule.yml + oval/ + fixes", tone: info}}
  - caption: "Building a product compiles the YAML, templates and OVAL 5.11 checks for one operating system."
    pins: {now: build}
    mark: {rule.build: {text: "build_product", tone: info}}
  - caption: "The result is one SCAP 1.3 source data stream, such as ssg-almalinux10-ds.xml, holding every rule, check and profile."
    pins: {now: ds}
    mark: {rule.ds: {text: "ssg-almalinux10-ds.xml", tone: info}}
  - caption: "AlmaLinux packages it as scap-security-guide 0.1.82, which installs the data stream and 17 playbooks. A newer package can change what a scan checks."
    pins: {now: pkg}
    mark: {rule.pkg: {text: "scap-security-guide", tone: warn}}
  - caption: "On srv1, oscap (from openscap-scanner, which carries no rules of its own) reads the data stream and checks the rule."
    pins: {now: scan}
    mark: {rule.scan: {text: "fail on srv1", tone: bad}}
```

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
simplifies: "Two of the data stream's 17 profiles are shown; cis is the CIS Level 2 Server profile."
scene:
  type: tree
  from: "throwaway run of baseline-scan-first-scan on srv1, OpenSCAP 1.4.6, SSG 0.1.82"
  nodes:
    - {id: bench, label: "benchmark: 1073 rules"}
    - {id: rule, parent: bench, label: "rule: end idle shells"}
    - {id: value, parent: bench, label: "value: idle seconds"}
    - {id: sel5, parent: value, label: "5 min = 300 s (5_min)"}
    - {id: sel10, parent: value, label: "10 min = 600 s (10_min)"}
    - {id: sel15, parent: value, label: "15 min = 900 s (15_min)"}
    - {id: sel30, parent: value, label: "30 min = 1800 s (30_min)"}
    - {id: stig, label: "STIG profile (stig)", hidden: true}
    - {id: s_sel, parent: stig, label: "turns the rule on", hidden: true}
    - {id: s_ref, parent: stig, label: "picks 600 s (10_min)", hidden: true}
    - {id: cis, label: "CIS profile (cis)", hidden: true}
    - {id: c_sel, parent: cis, label: "turns the rule on", hidden: true}
    - {id: c_ref, parent: cis, label: "picks 900 s (15_min)", hidden: true}
simulate:
  - caption: "The rule accounts_tmout exists once in the benchmark, switched off (selected=false). On its own it asks for nothing. Its value, var_accounts_tmout, offers four named choices (selectors)."
    mark: {rule: {text: "off (selected=false)", tone: muted}}
  - caption: "The STIG profile turns the rule on (a select line), and its refine-value line picks the choice 10_min: 600 seconds."
    add: [stig, s_sel, s_ref]
    mark: {s_sel: ok, sel10: {text: "stig", tone: info}}
  - caption: "The CIS profile turns the same rule on and picks 15_min: 900 seconds. The rule and its OVAL check stay the same; only the number filled into the blank changes."
    add: [cis, c_sel, c_ref]
    mark: {c_sel: ok, sel15: {text: "cis", tone: info}}
  - caption: "Of the 17 profiles, 10 select accounts_tmout: five pick 10_min, the four CIS ones 15_min, and PCI DSS picks none, so it gets the value's default, 600. A result means something only with the profile it was scanned against."
    mark: {sel10: {text: "stig + 4 more", tone: info}, sel15: {text: "4 CIS profiles", tone: info}}
```

**Tailoring** is an organization's own adjustment to a profile. Instead of editing the vendor's data stream, you keep a small separate tailoring file. It declares a new profile that `extends` an existing one and lists only the differences: a rule turned off, or a value switched to a different selector.

When the vendor ships an updated data stream, your tailoring file still applies cleanly on top. Lab `baseline-scan-deviations` writes a tailoring file for rules `srv1` cannot meet, along with the justification for each change.

Why a separate file, and not a quick edit of the vendor's? The XCCDF specification lists the reasons itself ([XCCDF 1.2 specification §6.7.1](https://csrc.nist.gov/pubs/ir/7275/r4/final)):

- the benchmark may belong to someone else, so the organization adding a profile doesn't control it;
- the benchmark may carry digital signatures that any edit would break;
- the author keeps revising it, so a second party's edits become a fork that is hard to maintain;
- a tailoring file captures manual tailoring actions in a well-defined format.

The last reason shows up in the results. A results file that names its tailoring file says not only what passed, but against which adjusted baseline.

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

Two of OVAL's published design principles explain the shape of all this. Its capabilities should not require changes to the scanned system, the example given being read-only; and an OVAL item must model the data collected from the system, one structure at a time ([OVAL Community Guidelines, Design Principles](https://oval-community-guidelines.readthedocs.io/en/5.11.2_release/oval-design-principles.html)). So a check observes and records, and its evidence is the list of items it collected.

The same page lists what OVAL offers configuration management: it removes the need for people to translate paper configuration documents into something that can be applied and enforced. It is the same kind of translation the 2008 memo warned leaves room for error.

```show
title: "How oscap decides one rule"
text: "Step through sshd_disable_root_login on srv1 as it was installed, from the rule to its result."
simplifies: "The definition's other branch (sshd not installed) is left out, and the test names are shortened. In the scan command, … stands for the profile's and the rule's id prefixes."
scene:
  - type: tree
    from: "throwaway run of baseline-scan-first-scan on srv1, OpenSCAP 1.4.6, SSG 0.1.82"
    nodes:
      - {id: rule, label: "sshd_disable_root_login"}
      - {id: chk, parent: rule, label: "its check (OVAL def)", hidden: true}
      - {id: inst, parent: chk, label: "all three hold (AND)", hidden: true}
      - {id: t_main, parent: inst, label: "main file: sshd_config", hidden: true}
      - {id: t_dir, parent: inst, label: "drop-ins: sshd_config.d", hidden: true}
      - {id: obj, parent: t_dir, label: "reads: PermitRootLogin", hidden: true}
      - {id: ste, parent: t_dir, label: "wants: no (state ^no$)", hidden: true}
      - {id: t_pres, parent: inst, label: "the option is set", hidden: true}
  - {type: terminal, host: "root@srv1: ~", prompt: "#", from: "throwaway run of baseline-scan-first-scan on srv1, OpenSCAP 1.4.6, SSG 0.1.82"}
simulate:
  - caption: "The rule is medium severity and off by default (selected=false); the STIG profile turns it on. Its check holds no test itself: it names an OVAL definition, the test written in the OVAL language."
    add: [chk]
    mark: {rule: {text: "medium", tone: info}}
  - caption: "sshd is installed, so the definition takes its AND branch: three tests must all be true: the main file, the drop-ins, and the option being set somewhere."
    add: [inst, t_main, t_dir, t_pres]
  - caption: "The drop-in test reads (its object) every PermitRootLogin line in sshd_config.d/*.conf; what it wants (its state) is the word no after it; check=all means every line must match. On srv1 as installed there is one line, and it says yes."
    add: [obj, ste]
    run:
      cmd: "grep -ri permitrootlogin /etc/ssh/sshd_config /etc/ssh/sshd_config.d/"
      out: |
        /etc/ssh/sshd_config:#PermitRootLogin prohibit-password
        /etc/ssh/sshd_config:# the setting of "PermitRootLogin prohibit-password".
        /etc/ssh/sshd_config.d/25-permitrootlogin.conf:PermitRootLogin yes
      hl: {"PermitRootLogin yes": bad}
    mark: {t_dir: {text: "check=all: false", tone: bad}, obj: {text: "1 item: yes", tone: bad}}
  - caption: "One false test makes the AND false, the definition false and the rule fail. oscap exits with 2, and the results file keeps the item it collected as evidence."
    run:
      cmd: "oscap xccdf eval --profile …_stig --rule …_sshd_disable_root_login $ds; echo \"exit $?\""
      out: "Title\n\tDisable SSH Root Login\nRule\n\txccdf_org.ssgproject.content_rule_sshd_disable_root_login\nResult\n\tfail\nexit 2"
      hl: {"\tfail": bad}
    mark: {inst: {text: "false", tone: bad}, rule: {text: "fail", tone: bad}}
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

```show
title: One image, with and without a kernel package
text: Step through how one platform check changes what the same scan reports on srv1's image.
simplifies: "Totals from the two measured scans in the table above; which rules moved between columns is not drawn."
scene:
  type: table
  from: "srv1 in this module, OpenSCAP 1.4.6, SSG 0.1.82 (as measured for this lesson)"
tables:
  "STIG scan of srv1's image":
    columns: [image, pass, fail, notapplicable, notchecked]
    rows: []
simulate:
  - caption: "Without a kernel package, SSG judges the image a minimal container: 400 rules are skipped as notapplicable, among them every SSH-server, password and banner rule."
    tables: {"STIG scan of srv1's image": {set: [["no kernel package", "63", "9", "400", "1"]]}}
    mark: {"STIG scan of srv1's image": {"no kernel package": warn}}
  - caption: "With kernel-core installed (never booted), system_with_kernel matches and about 190 rules and groups come back into play: fails rise from 9 to 150."
    tables: {"STIG scan of srv1's image": {set: [["kernel-core installed", "130", "150", "186", "7"]]}}
    mark: {"STIG scan of srv1's image": {"kernel-core installed": info}}
  - caption: "Same rules, same server: only the platform test changed. A low fail count can mean the rules didn't run, which is why notapplicable is never read as a pass."
```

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
- **`notchecked` is not a pass either.** It means a human must check it. Seven `notchecked` rules mean seven open questions. The XCCDF specification says the result exists for rules with no automated check, or with a check written for a checking system the tool doesn't support ([XCCDF 1.2 specification §6.6.4](https://csrc.nist.gov/pubs/ir/7275/r4/final)). That echoes a limit the 2008 memo admitted (see the Introduction): the format has an honest answer for a rule the tool did not evaluate.

`oscap` also signals the outcome through its exit code (`oscap(8)`). It returns `0` when all rules pass, `2` when at least one rule failed or is unknown, and `1` when the evaluation itself hit an error.

That distinction matters in automation. A script or pipeline that treats any non-zero exit code as a crash will report the first real finding as a scanner failure. Lab `baseline-scan-drift` runs the scan from `systemd` and explicitly marks exit code `2` as success.

Finally, OpenSCAP calculates a **score** from 0 to 100 using the XCCDF default scoring model. `srv1` scores about 43.5 as installed. A score is useful for tracking trends over time, but it hides which findings are severe, so engineers work from the findings list instead.

```show
title: Reading one scan's results, and its exit code
text: Step through the results that matter most on srv1 and what each asks of you.
simplifies: "Four of the nine result types, with srv1's own examples; error, unknown, notselected, informational and fixed are in the table above."
scene:
  type: table
  from: "srv1 in this module, OpenSCAP 1.4.6, SSG 0.1.82 (as measured for this lesson)"
tables:
  "what each result asks of you":
    columns: [result, example on srv1, next step]
    rows: []
simulate:
  - caption: "pass: the system meets the rule, as /var/log's owner does. Nothing to do until the next scan."
    tables: {"what each result asks of you": {set: [[pass, "/var/log owner", none]]}}
    mark: {"what each result asks of you": {pass: ok}}
  - caption: "fail: root may log in over SSH. Fix it, or record a deviation."
    tables: {"what each result asks of you": {set: [[fail, "root SSH login", "fix or deviation"]]}}
    mark: {"what each result asks of you": {fail: bad}}
  - caption: "notapplicable: a boot-loader rule in a container. Not a pass: an auditor will ask why it doesn't apply."
    tables: {"what each result asks of you": {set: [[notapplicable, "boot loader rule", "explain why"]]}}
    mark: {"what each result asks of you": {notapplicable: warn}}
  - caption: "notchecked: does each SSH private key have a passphrase? Only a person can answer."
    tables: {"what each result asks of you": {set: [[notchecked, "SSH key passphrase", "a person checks"]]}}
    mark: {"what each result asks of you": {notchecked: warn}}
  - caption: "With any fail, oscap exits with 2, not 0. A pipeline that reads 2 as a crash reports the first real finding as a broken scanner; 1 is the real error."
    tables: {"what each result asks of you": {set: [["exit code 2", "at least one fail", "not a crash"]]}}
    mark: {"what each result asks of you": {"exit code 2": info}}
```

## One finding, many names

Ask an auditor, a scanner, and a policy writer about the SSH root-login finding, and you will hear different names for the same issue. All of them live in the rule's references, and a clear report lists them side by side:

| Name | Value | Who uses it |
|---|---|---|
| SSG rule id | `sshd_disable_root_login` | the scanner, tailoring files, remediation |
| STIG ID | `RHEL-10-700620` | the STIG document and its checklists |
| Vulnerability ID | `V-281265` | DISA checklists and audit reports |
| Rule ID | `SV-281265r1184765_rule` | the exact revision of the STIG rule (`r` and a revision number) |
| Security Requirements Guide (SRG) | `SRG-OS-000109-GPOS-00056` | the general-purpose operating system requirement the STIG rule implements |
| NIST SP 800-53 | `AC-6(2)`, `AC-17(a)`, `IA-2`, `CM-7(a)` and more | the control catalog the requirement serves |
| PCI DSS v4.0.1 | `2.2.6` | the card-industry requirement |

Two quirks show up when you inspect this content closely:

- The NIST references in SSG 0.1.82 point to SP 800-53 **Revision 4**, not the newer Revision 5. Double-check control numbers against Revision 5 before putting them in a report.
- DISA's **Control Correlation Identifiers (CCIs)**, which STIGs use to map each rule to SP 800-53, are not in this data stream at all. They are part of DISA's published STIGs, covered in `compliance-reading-stigs`.

```show
title: One finding, followed through its names
text: Step outward from the scanner's rule id to the standards that require the same setting.
simplifies: "Four of the NIST references are shown; the rule carries more."
scene:
  type: tree
  from: "srv1 in this module, OpenSCAP 1.4.6, SSG 0.1.82 (as measured for this lesson)"
  nodes:
    - {id: ssg, label: "sshd_disable_root_login"}
    - {id: stig, label: "STIG ID: RHEL-10-700620", parent: ssg, hidden: true}
    - {id: vid, label: "Vuln ID: V-281265", parent: stig, hidden: true}
    - {id: sv, label: "SV-281265r1184765_rule", parent: vid, hidden: true}
    - {id: srg, label: "SRG-OS-000109-GPOS-00056", parent: stig, hidden: true}
    - {id: nist, label: "NIST SP 800-53 controls", parent: ssg, hidden: true}
    - {id: pci, label: "PCI DSS v4.0.1: 2.2.6", parent: ssg, hidden: true}
simulate:
  - caption: "The scanner, tailoring files and remediation all use the SSG rule id, sshd_disable_root_login."
    mark: {ssg: info}
  - caption: "The STIG document names the same rule RHEL-10-700620; DISA checklists and audit reports use its vulnerability id, V-281265."
    add: [stig, vid]
    mark: {vid: info}
  - caption: "The Rule ID, SV-281265r1184765_rule, adds the revision (r1184765), so you can tell which version of the STIG rule a report used."
    add: [sv]
  - caption: "The SRG id names the general operating-system requirement the STIG rule implements."
    add: [srg]
  - caption: "The same rule also serves NIST SP 800-53 controls (AC-6(2), AC-17(a), IA-2, CM-7(a) and more) and a PCI DSS requirement. SSG 0.1.82 cites Revision 4 control numbers: check them against Revision 5 before a report."
    add: [nist, pci]
    mark: {nist: warn}
```

## Fixes come with the rules

Most rules carry ready-made fixes, like the shell script and Ansible task shown in the rule above. Before applying any change, you choose whether to generate a fix file you can review first or let the scanner change the system in place. `oscap` supports three ways to use those fixes:

- **Generate a fix file for a whole profile** with `oscap xccdf generate fix` (passing `--fix-type ansible` or `--fix-type bash` and the profile ID). This writes a playbook or shell script without changing the system.
- **Generate fixes from a results file** with `oscap xccdf generate fix --fix-type ansible --result-id <id> --output <file> <results.xml>`, where `--result-id` selects the scan inside the results file and `--output` names the file to write. Because it reads the results file, it includes fixes only for rules that actually failed on that host.
- **Apply fixes during the scan** with `oscap xccdf eval --remediate`. The `--remediate` flag tells `oscap` to run each failed rule's fix right away and recheck the rule, recording `fixed` if it now passes.

Remember what a generated fix is: code someone else wrote, running as root on your server. It is well-tested against the same OVAL checks, but it does not know your environment. A fix that enforces account lockout can lock out a service account, and a fix that tightens SSH can disconnect the administrator running it.

NIST's checklist guide asks for the same caution in general terms. Back up the product's configuration before applying a checklist, validate its impact on a test system where possible, and roll it out to pilot groups, with a cooling-off period, before deploying it everywhere. It even asks you to test a tool that only verifies settings, so that it doesn't disrupt the system or change its configuration by accident ([NIST SP 800-70 Rev. 5 §4.3–4.4](https://csrc.nist.gov/pubs/sp/800/70/r5/final)).

You run both `oscap xccdf generate fix` and `oscap xccdf eval --remediate` in `baseline-scan-remediate`, where you inspect a generated task before anything runs and apply only the fixes approved in a change ticket.

```show
title: Three ways to use a rule's fixes
text: Step through the three ways oscap applies fixes, from the most review to the least.
simplifies: "The commands' other options are left out; baseline-scan-remediate runs them."
scene:
  type: lanes
  from: "oscap(8); the fixes in SSG 0.1.82 on srv1"
  lanes: [{profile: whole profile}, {results: from results}, {eval: during scan}]
  slots: [{what: writes}, {review: "reviewed first?"}, {change: changes srv1}]
simulate:
  - caption: "generate fix for a whole profile writes a playbook or script for every selected rule, without touching the system."
    mark: {profile.what: {text: "fix file, all rules", tone: info}, profile.review: {text: yes, tone: ok}, profile.change: {text: "only when run", tone: ok}}
  - caption: "generate fix with --result-id reads a results file, so it holds fixes only for the rules that failed on that host."
    mark: {results.what: {text: "fix file, failed rules", tone: info}, results.review: {text: yes, tone: ok}, results.change: {text: "only when run", tone: ok}}
  - caption: "eval --remediate runs each failed rule's fix at once as root, then rechecks it and records fixed. Nobody reviews it first: a lockout or SSH fix can cut off the person running it."
    mark: {eval.what: {text: "changes now", tone: warn}, eval.review: {text: no, tone: bad}, eval.change: {text: "yes, as root", tone: bad}}
```

## Where the scanner stops

A clean scan is useful evidence, not proof that a system is secure. A scanner only verifies what its content describes, at the moment the scan runs:

- **Settings only.** It can confirm that a password policy requires 15 characters. It cannot see whether the shared admin password is written on a sticky note.
- **Rules for people.** Any `notchecked` rule requires human judgment, such as verifying that an SSH private key has a passphrase or that a local account is still needed.
- **Platform guesses.** Applicability relies on the content's CPE platforms, which can misjudge unusual environments such as a lab container.
- **A point in time.** A scan is a photograph, not a live feed. Lab `baseline-scan-drift` schedules a daily scan, because one colleague's "quick fix" can undo yesterday's clean report.

```show
title: What a clean scan does not tell you
text: Step through four limits of a scan that reports every rule as pass.
simplifies: "Examples from this lesson; each limit has many more."
scene:
  type: table
  from: "this lesson's sections; baseline-scan-drift's daily scan"
tables:
  "a clean report, and what it can't see":
    columns: [limit, example, what covers it]
    rows: []
simulate:
  - caption: "Settings only: the policy requires 15 characters, but the scan can't see the admin password on a sticky note."
    tables: {"a clean report, and what it can't see": {set: [[settings only, "a written-down password", "policy, training"]]}}
  - caption: "Rules for people: every notchecked rule is an open question until someone answers it."
    tables: {"a clean report, and what it can't see": {set: [[rules for people, "SSH key passphrase", "a person checks"]]}}
  - caption: "Platform guesses: CPE can misjudge an unusual system, such as a lab container."
    tables: {"a clean report, and what it can't see": {set: [[platform guesses, "a lab container", "review notapplicable"]]}}
  - caption: "A point in time: one quick fix tomorrow undoes today's clean report."
    tables: {"a clean report, and what it can't see": {set: [[a point in time, "tomorrow's quick fix", "a daily scan"]]}}
    mark: {"a clean report, and what it can't see": {a point in time: warn}}
```

## Summary

- A hardening baseline is a list of settings a system must have. SCAP is the standard, machine-readable way to publish one, so that every scanner runs the same test and reports it in the same form.
- XCCDF holds the rules, values and profiles, OVAL holds the exact tests, CPE decides whether a rule applies, OCIL holds the questions for a person, and ARF packages the results.
- The scanner carries no rules of its own. They come from a separate content package, so a result means something only together with the content version and the profile it was scanned against.
- A profile turns shared rules on and picks a value for each blank. A tailoring file records an organization's own changes without editing the vendor's file.
- An OVAL test can demand that every matching line in every file is right. That is stricter than the SSH server, which uses only the first value it reads.
- Not applicable and not checked are not passes: the first needs a reason, and the second needs a person.
- One finding has many names, and the rule's references tie them together: a rule id, a STIG ID, a vulnerability ID, NIST controls and PCI DSS requirements.
- Most rules carry fixes, but a generated fix is someone else's code running as root. A clean scan shows only that the described settings were right at that moment.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hardening baseline | A list of settings a system must have | Introduction |
| SCAP | NIST's agreement on how the checklist standards fit together in one package | The pieces, and what each one carries |
| Data stream | The single file that ships rules, checks, questionnaires and platforms together | The pieces, and what each one carries |
| Rule | One requirement, with its severity, references, fixes and a pointer to its check | XCCDF: rules, groups, values, and profiles |
| Profile | The rules turned on for one baseline, and the value chosen for each blank | XCCDF: rules, groups, values, and profiles |
| Selector | A named choice for a value, such as ten minutes | XCCDF: rules, groups, values, and profiles |
| Tailoring | An organization's own adjustment to a profile, kept in a separate file | XCCDF: rules, groups, values, and profiles |
| Object, state, test | What to collect, what it must look like, and how many items must match | OVAL: objects, states, and tests |
| Definition | Tests joined with AND and OR to give one rule's verdict | OVAL: objects, states, and tests |
| Platform | The kind of system a rule is for, checked before the rule itself | CPE: does the rule apply here? |
| Not checked | A result meaning that no automated check ran, so a person must decide | Results: more than pass and fail |
| SRG | The general requirement that a product's STIG rule implements | One finding, many names |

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

- [Office of Management and Budget, Memorandum M-08-22, Guidance on the Federal Desktop Core Configuration (FDCC)](https://www.whitehouse.gov/wp-content/uploads/legacy_drupal_files/omb/memoranda/2008/m08-22.pdf) (11 August 2008): M-07-11 of March 2007 and the agencies it covered; settings developed by NIST, DoD and DHS; first posted July 2007; Major Version 1.0 and its SCAP content on 20 June 2008, 40 settings changed after the 31 March 2008 agency reports and public comment; the SCAP-validated tools requirement, translation error, XCCDF reports; not all settings can be checked automatically; desktops and laptops, not servers (Introduction, the problem).
- [NIST SP 800-70 Rev. 5, National Checklist Program for IT Products: Guidelines for Checklist Users and Developers (May 2026)](https://csrc.nist.gov/pubs/sp/800/70/r5/final): §1, settings disabled by default for functionality and interoperability, the National Checklist Program and the Cyber Security Research and Development Act of 2002, no checklist makes a system completely secure (Introduction, the problem); §4.3–4.4, testing a checklist and its tools, backups, test systems and pilot groups (fixes).
- [NIST SP 800-126 Rev. 3, The Technical Specification for SCAP Version 1.3](https://csrc.nist.gov/pubs/sp/800/126/r3/final): SCAP as NIST's specification, version 1.3 (the pieces); §2, XCCDF 1.2 and OVAL 5.11 in SCAP 1.3; the title page's authors; Appendix E, the change log for SCAP 1.2 (28 September 2011) and 1.3 (who wrote the pieces).
- [NISTIR 7275 Rev. 4, Specification for the XCCDF Version 1.2](https://csrc.nist.gov/pubs/ir/7275/r4/final) (D. Waltermire, C. Schmidt, K. Scarfone, N. Ziring, September 2011): rules, groups, values, profiles, tailoring, and the rule-result types (XCCDF, results); §5.1, why checklists need automation; §6.4.4.1, checking systems defined separately from XCCDF; §6.6.4, the notchecked result; §6.7.1, the reasons for a separate tailoring element; Acknowledgments (who wrote the pieces).
- [NIST, Security Content Automation Protocol project](https://csrc.nist.gov/projects/security-content-automation-protocol): SCAP as a suite of interoperable specifications for expressing, exchanging and processing security configuration and vulnerability information (Introduction); SCAP 1.4 in development (Introduction, who wrote the pieces).
- [NIST, SCAP Validation Program](https://csrc.nist.gov/projects/scap-validation-program): the announced phased conclusion of the program, and no new applications for SCAP accreditation (Introduction).
- [OpenSCAP portal](https://www.open-scap.org/): SCAP 1.2 certification by NIST in 2014 (who wrote the pieces).
- [OpenSCAP User Manual](https://static.open-scap.org/openscap-1.3/oscap_user_manual.html): source and result data streams, ARF as the result data stream, the table of XCCDF results, tailoring without modifying the content (the pieces, results).
- [oscap(8)](https://www.mankier.com/8/oscap): `xccdf eval`, its options and return codes 0, 1, and 2, `xccdf generate fix` with `--fix-type`, `--result-id`, and `--output` (one rule end to end, results, fixes).
- [OVAL Community Guidelines 5.11.2, OVAL Design Principles](https://oval-community-guidelines.readthedocs.io/en/5.11.2_release/oval-design-principles.html): read-only capabilities, items that model collected data, and the configuration-management use case (OVAL).
- [OVAL Community, OVAL language](https://github.com/OVAL-Community/OVAL): the OVAL 5.11.2 documentation used by SCAP 1.3 (OVAL); the OVAL board's release of OVAL 5.12.3, meant to align with SCAP 1.4 (the pieces).
- [ComplianceAsCode content repository](https://github.com/ComplianceAsCode/content): project history and the platforms and formats it builds content for (Introduction), BSD-3-Clause license, packaging, pre-built release zip archives, and `scap-security-guide` 0.1.82 (`ssg-almalinux10-ds.xml` on `srv1`, source of every count, id, value, reference, and OVAL excerpt in this lesson) (where the rules come from, all sections).
- [ComplianceAsCode, Creating content](https://complianceascode.readthedocs.io/en/latest/manual/developer/03_creating_content.html): YAML rule files, products, profiles, and generating XCCDF and Ansible from one source (where the rules come from).
- [ComplianceAsCode, Contributing with content](https://complianceascode.readthedocs.io/en/latest/manual/developer/06_contributing_with_content.html): rule directory layout, OVAL definitions, tests, objects, and states in SSG; the `machine` platform for bare-metal or virtual machines; severity high, medium, and low as CAT I, II, and III (where the rules come from, OVAL, CPE, names).
- [sshd_config(5)](https://man7.org/linux/man-pages/man5/sshd_config.5.html): "the first obtained value will be used" for each keyword (OVAL, the drop-in example).
- DISA, RHEL 10 STIG and AlmaLinux OS 10 STIG: the STIG requirements and identifiers the profile's references point to (names).
