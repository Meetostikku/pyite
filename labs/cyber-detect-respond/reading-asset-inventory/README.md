# Knowing what you have: hardware and software inventory

## Introduction

**The problem.** A vulnerability scanner scans the addresses it is given. A patch process patches the servers on its list. An alert about 10.0.4.17 means little if nobody knows what 10.0.4.17 is, who owns it or what it should be doing. Every defensive process in this course quietly assumes a list of what is on the network and what runs on it. That list is the **asset inventory**.

When the list is wrong, the gaps are where trouble lives: the test server someone set up and forgot, which never gets patched; the old printer with a default password; the laptop a contractor plugged in. The Center for Internet Security (CIS) puts inventory first among its 18 Controls for this reason: Control 1 covers enterprise assets (the devices), Control 2 the software on them.

**Where it came from.** The CIS Controls didn't come from one agency. CIS says they were developed starting in 2008 by an international, grass-roots consortium of companies, government agencies, institutions and individuals: analysts, people who find vulnerabilities, vendors, auditors and academics, writing down the actions they had seen work in defense ([CIS Controls FAQ](https://www.cisecurity.org/controls/cis-controls-faq)). Their list starts with knowing what you have.

**Where this lesson fits.** This reading sits between `soc-reading-backup-recovery` and `soc-reading-vulnerabilities` in the Detect and respond module. Every alert of the `soc-triage` series and every scan of the `soc-vuln` series is checked against the list it describes. No lab runs in it.

## Before you start

- `soc-primer`: events, alerts and incidents. This lesson is about the list every one of them is checked against.
- Basics assumed: IP and hardware addresses, and that the Dynamic Host Configuration Protocol (DHCP) hands out addresses to devices.
- No lab runs here. The ideas come back in `soc-vuln`, whose scanner is pointed at a list of servers, and in `soc-troubleshooting`, which works on a site with several servers and owners.

## The problem: you can't defend what you don't know about

The Cybersecurity Framework (CSF) 2.0 of the National Institute of Standards and Technology (NIST) places it in the Identify Function, in the Asset Management (AM) category, ID.AM. Its outcomes read like a checklist:

| Outcome | In the CSF's words |
|---|---|
| ID.AM-01 | inventories of hardware managed by the organization are maintained |
| ID.AM-02 | inventories of software, services, and systems managed by the organization are maintained |
| ID.AM-03 | representations of the organization's authorized network communication and internal and external network data flows are maintained |
| ID.AM-04 | inventories of services provided by suppliers are maintained |
| ID.AM-05 | assets are prioritized based on classification, criticality, resources, and impact on the mission |
| ID.AM-07 | inventories of data and corresponding metadata for designated data types are maintained |
| ID.AM-08 | systems, hardware, software, services, and data are managed throughout their life cycles |

This lesson covers the first two and the last: what devices there are, what runs on them, and how the list stays true over time. Data inventories (ID.AM-07) came up in `compliance-reading-pii`, and network flows (ID.AM-03) in `firewall-reading-policy-design`.

```mermaid
flowchart LR
  A["discover: what answers on the network?"] --> B["compare with the inventory"]
  B -->|"known"| C["update the record: last seen, address, software"]
  B -->|"unknown"| D["find the owner, then approve, quarantine or remove"]
  C --> E["feeds: vulnerability scans, patching, alert triage"]
  D --> B
```

## What an asset record holds

An inventory is more than a list of addresses. Addresses change; an address alone says nothing about who to call. CIS Safeguard 1.1 asks for an accurate, detailed inventory of every asset that can store or process data, reviewed and updated at least twice a year. A useful record holds:

| Field | Why it matters |
|---|---|
| a name and a stable identifier (serial number, hardware address, cloud instance id) | the address changes; this doesn't |
| network addresses and where it is connected | how to find it, and which alerts are about it |
| owner (a person or team) | who approves a patch, who to call in an incident |
| role and criticality (ID.AM-05) | which finding to fix first; which outage matters |
| operating system and its version | which advisories apply, and whether it is still supported |
| approved or not | whether it should be on the network at all |
| first seen, last seen | a device not seen for months may be gone; a new one needs a look |

Who keeps it current matters as much as what it holds. An inventory kept by hand in a spreadsheet is out of date within weeks. Real ones are fed by tools: the virtual machine platform and cloud accounts report what they run, the configuration management system reports what it manages, and discovery (next section) catches what nobody reported.

## Finding what is really there: three kinds of discovery

The inventory says what *should* be there. Discovery finds what *is*. There are three common ways, and CIS names all three in Control 1:

| Method | How it works | CIS Safeguard | Misses |
|---|---|---|---|
| **active discovery** | a tool sends probes across the address ranges and records what answers | 1.3, at least daily | devices that are switched off, or that drop the probes |
| **DHCP logging** | the Dynamic Host Configuration Protocol (DHCP) server logs every address it hands out, with the device's hardware address | 1.4, at least weekly | devices with fixed addresses |
| **passive discovery** | a sensor listens to traffic, for example on a mirror port (a switch port that gets a copy of the traffic), and notes every device it hears | 1.5, at least weekly | devices that don't talk on the links it can see |

No one method catches everything, which is why mature programs combine them. Active discovery is the most common, and the best-known open-source tool for it is **Nmap** (the fold below tells how it began).

<details class="deeper"><summary>Going deeper: how Nmap began</summary>

Nmap began small. Gordon Lyon, who writes as Fyodor, first published it on 1 September 1997 in issue 51 of *Phrack* magazine: a Linux-only port scanner of about 2,000 lines, with no version number because no further releases were planned. Popular demand brought version 1.25 four days later, and operating system detection arrived with version 2.00 in December 1998 ([Nmap: The History and Future of Nmap](https://nmap.org/book/history-future.html)).

</details>

A host discovery sweep looks like this:

```bash
nmap -sn -oX sweep-2026-12-23.xml 192.168.10.0/24
```

What each part does:

- `nmap`: the scanner.
- `-sn`: host discovery only. Nmap finds which addresses answer and stops there, without probing their ports. It is the lightest kind of sweep, and the one to schedule often.
- `-oX sweep-2026-12-23.xml`: also write the results as XML (Extensible Markup Language) to that file, so a script can compare them with the inventory instead of a person reading the screen.
- `192.168.10.0/24`: the range to sweep, here the 256 addresses of one subnet.

Adding `-sV` instead of `-sn` probes the open ports and asks each service what it is and which version it runs, which is how discovery fills in the software side of a record.

Scanning is only for networks you own or are allowed to scan. Nmap's own guidance is to get written authorization from the network's owners first, and in an organization that permission belongs in the inventory program's documents, so that a scan is never a surprise to the security team watching for scans.

## Known, unknown, and what to do about it

Discovery is only useful when its results are compared with the inventory. Every device found lands in one of three places: known and as expected (update its "last seen"), known but changed (a new address, a new service: update and check), or **unknown**. CIS Safeguard 1.2 asks for a process that deals with unauthorized assets at least weekly, by removing the device, denying it remote connection, or quarantining it.

An unknown device is not automatically hostile. Most are mundane: a new printer, a team's test server. The analyst's job is to find out which, quickly, without breaking someone's legitimate work.

```show
title: A sweep finds a device nobody listed
text: Step through one weekly comparison of a discovery sweep with the inventory.
simplifies: "Four devices on one subnet; the names and addresses are an example. A real comparison runs as a script over the sweep's XML file and the inventory's export."
scene:
  type: table
  from: "CIS Safeguards 1.1 to 1.3 (cas.docs.cisecurity.org); an example sweep, not a measured run"
tables:
  "sweep against inventory":
    columns: [address, "in inventory?", verdict]
    rows: []
simulate:
  - caption: "The sweep found four addresses that answer. Each is looked up in the inventory by its hardware address, not only its IP address."
    tables: {"sweep against inventory": {set: [["192.168.10.5", "yes: file server", known]]}}
    mark: {"sweep against inventory": {"192.168.10.5": ok}}
  - caption: "The second matches too, but at a new address. The record is updated, and alerts about the old address are no longer about this machine."
    tables: {"sweep against inventory": {set: [["192.168.10.31", "yes: printer, new IP", updated]]}}
    mark: {"sweep against inventory": {"192.168.10.31": info}}
  - caption: "A server the inventory lists did not answer. Off for maintenance, or gone? Its record stays, with a last-seen date that starts to age."
    tables: {"sweep against inventory": {set: [["192.168.10.12", "yes: not seen", "check owner"]]}}
    mark: {"sweep against inventory": {"192.168.10.12": warn}}
  - caption: "One address is in no record. Its switch port and DHCP lease give a location and a hardware address; the owner of that area is asked before anything is blocked."
    tables: {"sweep against inventory": {set: [["192.168.10.77", "no", "unknown: find owner"]]}}
    mark: {"sweep against inventory": {"192.168.10.77": bad}}
  - caption: "It is a team's new test server. It is added to the inventory with an owner, which puts it on the scan and patch lists. Unknown devices nobody claims are quarantined or removed (Safeguard 1.2)."
    tables: {"sweep against inventory": {set: [["192.168.10.77", "now: test server", "approved, added"]]}}
    mark: {"sweep against inventory": {"192.168.10.77": ok}}
```

> **Think about it:** the unknown device's owner says it is temporary and will be gone in a week. What is the risk of leaving it out of the inventory for that week?

## Software inventory: what runs, and is it still supported?

Knowing the devices is half the job. CIS Control 2 asks for the same care with software: an inventory of the software installed (Safeguard 2.1), a check at least monthly that each piece is still supported by its vendor (2.2), and a process to remove unauthorized software or record a documented exception for it (2.3). Unsupported software the business can't do without gets an exception that records the controls that make up for it and who accepts the remaining risk. Later safeguards go further, to allowing only approved programs, libraries and scripts to run.

"Still supported" matters because an unsupported program gets no more security fixes. A vulnerability found in it next month stays open for good, and no amount of patching discipline helps. The inventory is where end-of-support dates are seen in time to plan a replacement.

On a Linux server the package manager already knows what it installed (`rpm -qa` or `dpkg -l` lists every package and its version), and configuration management or an agent reports that list to the inventory. Software that didn't come from a package, such as an application copied into `/opt` or a container image, is the hard part, and it is where a **Software Bill of Materials (SBOM)** helps.

An SBOM is a list of the components a piece of software is built from: the libraries it bundles, their versions and who supplies them.

The US National Telecommunications and Information Administration (NTIA) set out minimum elements in July 2021, such as supplier, component name, version, a unique identifier and dependency relationships ([NTIA: SBOM minimum elements](https://www.ntia.gov/report/2021/minimum-elements-software-bill-materials-sbom)). The Cybersecurity and Infrastructure Security Agency (CISA) has since published updated minimum elements. Two common formats are SPDX (Software Package Data Exchange) and CycloneDX.

<details class="deeper"><summary>Going deeper: why the NTIA published the minimum elements</summary>

The NTIA published them because Executive Order 14028, on Improving the Nation's Cybersecurity, directed the Department of Commerce, with the NTIA, to publish them ([NTIA: SBOM minimum elements](https://www.ntia.gov/report/2021/minimum-elements-software-bill-materials-sbom)).

</details>

```show
title: A new vulnerability, matched against the inventory
text: A flaw is announced in a widely used library. Step through who can answer "are we affected?", and how fast.
simplifies: "Three systems and one library; the names are an example. The match is by component name and version, as an SBOM records them."
scene:
  type: table
  from: "NTIA SBOM minimum elements (July 2021); CIS Safeguards 2.1 and 2.2; an example, not a measured run"
tables:
  "are we affected?":
    columns: [system, what we know, answer]
    rows: []
simulate:
  - caption: "A web server's packages come from the distribution. The package list in the inventory shows the library's version, and the distribution's advisory says which version fixes it."
    tables: {"are we affected?": {set: [["web server", "package list", "yes: patch"]]}}
    mark: {"are we affected?": {"web server": warn}}
  - caption: "A vendor application in /opt bundles its own copy of the library. Its vendor supplied an SBOM, which names the library and its version: affected, and the vendor's fix is needed."
    tables: {"are we affected?": {set: [["vendor app", "SBOM from vendor", "yes: vendor fix"]]}}
    mark: {"are we affected?": {"vendor app": warn}}
  - caption: "An old appliance has no SBOM and its vendor stopped support last year. Nobody can say whether it carries the library, and no fix will come."
    tables: {"are we affected?": {set: [["old appliance", "nothing", "unknown: no support"]]}}
    mark: {"are we affected?": {"old appliance": bad}}
  - caption: "The first two are answered in minutes. The third is the inventory's real finding: an unsupported system to isolate now and replace (Safeguard 2.2)."
```

## How the inventory feeds the rest of the work

The inventory is not a project that ends; it is an input to almost everything else in this module:

- **Vulnerability management** scans the inventory's systems, and ranks findings with its criticality and exposure fields. A server missing from the inventory is missing from the scan.

  In the United States federal government, CISA's Binding Operational Directive (BOD) 23-01 made this explicit: agencies must run automated asset discovery every 7 days and look for vulnerabilities on everything discovered every 14 days. Its reason, in its own words, is that continuous and comprehensive asset visibility is "a basic pre-condition" for managing cybersecurity risk ([CISA: BOD 23-01, 3 October 2022](https://www.cisa.gov/news-events/directives/bod-23-01-improving-asset-visibility-and-vulnerability-detection-federal-networks)).
- **Alert triage** looks up the source and destination of an alert to learn what they are, who owns them and how critical they are. An alert about an unknown device is itself a finding.
- **Incident response** scopes an intrusion by asking which other systems run the same software or share the same accounts, a question only a software inventory can answer.
- **Backups and recovery** need to know which systems exist and how critical each is, to set their recovery objectives (`soc-reading-backup-recovery`).

## Summary

- Every defensive process assumes a list of what is on the network and what runs on it. A server missing from the inventory is missing from the scans and the patches too.
- An asset record needs an identifier that doesn't change, an owner, a role and criticality, and first-seen and last-seen dates. An address alone isn't enough.
- Active discovery, DHCP logs and passive listening each miss some devices, so mature programs combine them.
- Discovery is useful only when its results are compared with the inventory.
- An unknown device is not automatically hostile. Find its owner first, then approve, quarantine or remove it.
- Software needs an inventory too, with a check that each piece is still supported, because unsupported software gets no more security fixes.
- A software bill of materials answers "are we affected?" for components bundled inside other software.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Asset inventory | The list of what is on the network and what runs on it | The problem: you can't defend what you don't know about |
| Owner | The person or team who approves changes and is called in an incident | What an asset record holds |
| Criticality | How much an asset matters, which decides what is fixed first | What an asset record holds |
| Active discovery | Sending probes across address ranges and recording what answers | Finding what is really there: three kinds of discovery |
| Passive discovery | Listening to traffic and noting every device heard | Finding what is really there: three kinds of discovery |
| DHCP logging | Finding devices from the log of addresses handed out | Finding what is really there: three kinds of discovery |
| Unknown device | A device discovery found that is in no record | Known, unknown, and what to do about it |
| Documented exception | A record of the controls that make up for a gap, and who accepts the remaining risk | Software inventory: what runs, and is it still supported? |
| Software Bill of Materials (SBOM) | A list of the components a piece of software is built from | Software inventory: what runs, and is it still supported? |

## Check your understanding

1. A vulnerability scan reports no critical findings. What would you need to know about the inventory before you believed that the network has none?
2. Your active sweep runs daily, but a group of laptops is never in it. Which other discovery method would most likely catch them, and why?
3. A sweep finds an unknown device on a server network. What do you do first, and what do you avoid doing until you know more?
4. Why does "still supported by its vendor" belong in a software inventory, next to the version?
5. A vendor application bundles its own libraries. How would you answer "are we affected?" when a flaw is announced in one of them?

## Where you'll see this

- `soc-reading-vulnerabilities` and `soc-vuln`: scans pointed at the inventory's servers, ranked with exposure.
- `soc-troubleshooting`: three tickets on a small site with several servers and owners.
- `soc-triage`: alerts whose addresses are looked up to learn what the hosts are.
- `soc-reading-backup-recovery`: recovery objectives set per system, from its criticality.

## Reference

- [NIST CSWP 29, The NIST Cybersecurity Framework (CSF) 2.0 (February 2024)](https://nvlpubs.nist.gov/nistpubs/CSWP/NIST.CSWP.29.pdf): the Identify Function, Asset Management category, ID.AM-01 to ID.AM-08 (Appendix A)
- [CIS Controls Assessment Specification, Control 1](https://cas.docs.cisecurity.org/en/latest/source/Controls1/): Safeguards 1.1 (detailed inventory, reviewed bi-annually), 1.2 (address unauthorized assets weekly), 1.3 to 1.5 (active, DHCP and passive discovery)
- [CIS Controls Assessment Specification, Control 2](https://cas.docs.cisecurity.org/en/latest/source/Controls2/): Safeguards 2.1 (software inventory, reviewed bi-annually), 2.2 (supported software, checked monthly; a documented exception otherwise), 2.3 (unauthorized software, monthly) and 2.4 to 2.7
- [CIS Controls FAQ](https://www.cisecurity.org/controls/cis-controls-faq): developed starting in 2008 by an international, grass-roots consortium (Introduction)
- [Nmap Network Scanning, The History and Future of Nmap](https://nmap.org/book/history-future.html): first release in Phrack 51, 1 September 1997, Linux-only, about 2,000 lines, no version number; 1.25 on 5 September 1997; OS detection in 2.00, 12 December 1998 (going deeper); [Wikipedia, Nmap](https://en.wikipedia.org/wiki/Nmap): Gordon Lyon (Fyodor) as its author
- [Nmap reference guide, Host Discovery](https://nmap.org/book/man-host-discovery.html): `-sn`, no port scan after host discovery
- [Nmap reference guide, Output](https://nmap.org/book/man-output.html): `-oX`, XML output
- [Nmap reference guide, Service and Version Detection](https://nmap.org/book/man-version-detection.html): `-sV`
- [Nmap Network Scanning, Legal Issues](https://nmap.org/book/legal-issues.html): get written authorization before scanning
- [CISA BOD 23-01, Improving Asset Visibility and Vulnerability Detection on Federal Networks](https://www.cisa.gov/news-events/directives/bod-23-01-improving-asset-visibility-and-vulnerability-detection-federal-networks): asset discovery every 7 days, vulnerability enumeration every 14 days; 3 October 2022; asset visibility as "a basic pre-condition"
- [NTIA, The Minimum Elements for a Software Bill of Materials (July 2021)](https://www.ntia.gov/report/2021/minimum-elements-software-bill-materials-sbom): the SBOM definition and baseline data fields; Executive Order 14028 directing Commerce, with the NTIA, to publish the minimum elements
- [CISA, Software Bill of Materials](https://www.cisa.gov/sbom): SBOM resources and updated minimum elements
- [CycloneDX, SBOM capabilities](https://cyclonedx.org/capabilities/sbom/): one SBOM format
