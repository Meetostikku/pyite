# Defending a network: threats, layers and zones

## Introduction

**What this module is about.** Most of this course teaches how a network moves packets. This module
teaches how to stop the packets that shouldn't move, and how to notice the ones that got through
anyway. Before any firewall rule, a defender answers three plain questions: what am I protecting,
from whom, and what would it look like if it went wrong? This lesson gives you a way to answer them,
the vocabulary the rest of the module uses, and an honest picture of how real breaches move through
a network.

Every test in this module that plays the attacker, such as a scan or a forged address, runs from a
lab node you started yourself, inside the lab, so you can watch what the defense stops. That is the
only place to run one: the same packet sent to a network you don't own is a crime in most countries.

**Where it came from.** The two tools this lesson leans on came out of two organizations' work on
their own security. STRIDE, Microsoft's list of six kinds of threat, was developed at Microsoft by Loren
Kohnfelder and Praerit Garg, whose paper "The threats to our products" is dated April 1, 1999
([Kohnfelder and Garg, 1999](https://threatmodelingbook.com/files/microsoft/The-Threats-To-Our-Products.docx)),
a title that points at Microsoft's own software.

ATT&CK (Adversarial Tactics, Techniques and Common Knowledge), MITRE's catalog of how attackers
behave, began inside MITRE's own network. A research environment MITRE set up in 2010 gave
researchers a production enclave of the corporate network in which to work out how to detect
advanced attackers more quickly, under an "assume breach" mentality. ATT&CK was created out of the
need to categorize adversary behavior systematically for the emulation exercises run there, and both
the emulation team and the defenders used it.

The first model was created in September 2013 and released publicly in May 2015, with 96 techniques
under 9 tactics
([Strom et al., 2020](https://attack.mitre.org/docs/ATTACK_Design_and_Philosophy_March_2020.pdf)).
The goal of that work was better detection after a compromise.

**Where it's used today.** Both ideas are how defense is organized now. MITRE describes ATT&CK as a
foundation for specific threat models and methods in the private sector, in government, and in the
security product and service community ([MITRE ATT&CK](https://attack.mitre.org/)). The United
States National Institute of Standards and Technology (NIST) Cybersecurity Framework 2.0, written
for industry, government and other organizations to reduce cybersecurity risk
([NIST Cybersecurity Framework](https://www.nist.gov/cyberframework)), sorts the work into six
functions; "Defense in depth" below shows where a network engineer fits in them.

**Where this lesson fits.** This is the first lesson of the Network security module, the first
module of the Cybersecurity area. No lab runs here. The labs that follow build what it describes, in
order: the firewall series from `security-firewalls-stateful`, the segmentation series from
`security-segmentation-vlan-zones`, `security-reading-authentication`, the access control series
from `security-access-control-dot1x`, the detection series from `security-detection-mirroring`,
`security-reading-zero-trust`, and last `security-troubleshooting`.

## Before you start

This is the first lesson of the module, and no lab runs here. You need three ideas from earlier in the
course:

- an IP address names a machine, and a port number names a service on it;
- a switch can split its ports into Virtual Local Area Networks (VLANs), and a router joins them;
- a connection has a side that opens it and a side that answers.

## What are we protecting?

Start with the **assets**: the things that would hurt if they were stolen, changed or stopped. In a
small company that's the customer database, the payroll system, the email, the file server, the
building's cameras, and the network itself (if the core switch dies, everything else stops too).

For each asset, ask which of three properties matters most:

| Property | Means | Broken when | Example |
|---|---|---|---|
| **Confidentiality** | only the right people can read it | someone copies it | the customer database leaks |
| **Integrity** | nobody can change it unnoticed | someone alters it | a payment's bank account is swapped |
| **Availability** | it works when needed | someone stops it | the web shop is flooded offline |

Network controls touch all three. A firewall rule keeps the database unreadable from the Internet
(confidentiality). Media Access Control security (MACsec) stops a frame being changed on a cable
(integrity). A rate limit keeps a flood from filling a link (availability).

```show
title: Three properties, three network controls
text: Step through the three properties an asset can need, and one network control for each.
simplifies: "One example per property, from the table above; most assets need all three in some measure."
scene:
  type: table
  from: "this lesson's examples; the controls are built in this module's labs"
tables:
  "what each control protects":
    columns: [property, broken when, a network control]
    rows: []
simulate:
  - caption: "Confidentiality: the customer database is copied. A firewall rule keeps it unreachable from the Internet."
    tables: {"what each control protects": {set: [[confidentiality, "data is copied", "firewall rule"]]}}
  - caption: "Integrity: a payment's bank account is swapped in transit. MACsec stops a frame being changed on a cable."
    tables: {"what each control protects": {set: [[integrity, "data is altered", "MACsec"]]}}
  - caption: "Availability: the web shop is flooded offline. A rate limit keeps a flood from filling a link."
    tables: {"what each control protects": {set: [[availability, "service is stopped", "rate limit"]]}}
```

## A threat model in four questions

A **threat model** is a written answer to "what could go wrong, and what are we doing about it?".
It doesn't need special software. Adam Shostack's four questions are the shortest useful method:

1. **What are we working on?** Draw the network: zones, links, the servers that hold the assets,
   where users and the Internet come in. A whiteboard sketch is fine.
2. **What can go wrong?** Walk the drawing and ask, for each place data flows, what an attacker
   could do there.
3. **What are we going to do about it?** For each threat: prevent it, detect it, accept it, or
   move it somewhere else (insurance, a provider).
4. **Did we do a good job?** Test it: try the attack in a lab, review the rules, look for the
   threat in the logs.

For question 2, use Microsoft's **STRIDE** mnemonic: Spoofing, Tampering, Repudiation, Information
disclosure, Denial of service, Elevation of privilege. It is a checklist, so you don't forget a
whole class of threat.

Two Microsoft engineers wrote STRIDE down in 1999 (see Introduction). Because the list is fixed at six
classes, a team that walks all six has at least looked at every class, which a free-form brainstorm
doesn't guarantee. Each letter is the opposite of a property you want:

| Threat | Violates | On a network, for example | Where this module meets it |
|---|---|---|---|
| **S**poofing | who you are | a forged source address, a laptop pretending to be another | firewalls (anti-spoofing), 802.1X |
| **T**ampering | integrity | changing a frame on a cable, a man in the middle | MACsec |
| **R**epudiation | accountability | "I never connected to that server", and no log says otherwise | logging, central collector |
| **I**nformation disclosure | confidentiality | reading the database from the guest network, sniffing a link | zones, MACsec |
| **D**enial of service | availability | a flood, a scan that fills a firewall's tables | rate limits, connection tracking |
| **E**levation of privilege | authorization | a camera that reaches the payroll server | segmentation, default deny |

**Default deny**, in the last row, means that traffic nobody expressly permitted is blocked
([NIST SP 800-41 Rev. 1, Glossary](https://csrc.nist.gov/pubs/sp/800/41/r1/final)); a later section
builds on it. A *man in the middle* sits on the path between two machines, intercepts what they send
and can change it ([RFC 4949](https://www.rfc-editor.org/rfc/rfc4949.html), "man-in-the-middle
attack").

A threat model is never finished. Rewrite it when the network changes: a new site, a cloud
service, a merger.

```show
title: The four questions, on one flow
text: Step through Shostack's four questions for one flow from this lesson's one-page model.
simplifies: "One row of the one-page threat model below; a real model has a row per flow that crosses a zone boundary."
scene:
  type: table
  from: "Shostack's four questions and STRIDE; the staff laptop → database row of this lesson's model"
tables:
  "staff laptop → database, TCP 5432":
    columns: [question, answer]
    rows: []
simulate:
  - caption: "What are we working on? A staff laptop and the customer database, in the same VLAN."
    tables: {"staff laptop → database, TCP 5432": {set: [["1 working on", "laptop and db, same VLAN"]]}}
  - caption: "What can go wrong? Walk STRIDE: Information disclosure (the data is read) and Elevation of privilege (a laptop reaches what it never needed)."
    tables: {"staff laptop → database, TCP 5432": {set: [["2 can go wrong", "I, E"]]}}
    mark: {"staff laptop → database, TCP 5432": {"2 can go wrong": bad}}
  - caption: "What are we going to do? Prevent it: move the database to a server zone with default deny. The network team owns the change."
    tables: {"staff laptop → database, TCP 5432": {set: [["3 what we do", "server zone, default deny"]]}}
    mark: {"staff laptop → database, TCP 5432": {"3 what we do": ok}}
  - caption: "Did we do a good job? Test it: from the laptop, the database port must now be refused, and the refusal logged."
    tables: {"staff laptop → database, TCP 5432": {set: [["4 good job?", "test: refused and logged"]]}}
```

## How breaches actually move

Films show attackers breaking straight into the crown jewels. Real breaches are slower and
duller, and that's good news for defenders, because every step is a chance to stop or see them.
The `ATT&CK` knowledge base (Adversarial Tactics, Techniques and Common Knowledge) names the
steps from thousands of real incidents. Four of its tactics matter most to a network defender:

| Tactic | What the attacker does | What the network can do |
|---|---|---|
| **Initial Access** | gets a foothold: a phished laptop, an unpatched Virtual Private Network (VPN) appliance, a plugged-in device | 802.1X on access ports, a firewall in front of everything published |
| **Lateral Movement** | uses the foothold to reach the next machine, and the next | zones, default deny, host firewalls, isolated ports |
| **Command and Control** | the compromised machine calls home for instructions | egress filtering, logging new outbound connections |
| **Exfiltration** | copies the data out | egress policy, detection of unusual volumes |

*Egress* filtering is filtering of outgoing network traffic
([NIST SP 800-41 Rev. 1, Glossary](https://csrc.nist.gov/pubs/sp/800/41/r1/final)).

ATT&CK came from MITRE's own work on detecting an attacker who is already inside (see Introduction). That
is the stretch of an attack where segmentation and monitoring do their work.

<details class="deeper"><summary>Going deeper: all fifteen tactics, and three breaches that followed them</summary>

The `ATT&CK` Enterprise matrix is at content version 20.1, released October 2026. It lists fifteen
tactics, roughly in the order an intrusion uses them: Reconnaissance, Resource Development, Initial Access, Execution, Persistence, Privilege
Escalation, Stealth, Defense Impairment, Credential Access, Discovery, Lateral Movement, Collection,
Command and Control, Exfiltration and Impact. MITRE revises the list from time to time, so check the
current matrix rather than an old poster. Under each tactic sit techniques, each with a numbered
identifier that detection teams use to say which techniques their rules cover.

Three public cases show the network-facing tactics at work:

- **Target, 2013.** A U.S. Senate Commerce Committee staff report analyzed, step by step, the
  breach that exposed the financial and personal information of as many as 110 million consumers,
  and the opportunities Target missed to stop it.
- **NotPetya, 2017.** According to the U.S. Cybersecurity and Infrastructure Security Agency (CISA),
  the outbreak was traced to a compromised update of M.E.Doc, a Ukrainian tax accounting package.
  Inside each victim it spread by itself: first with Windows credentials stolen by a modified
  Mimikatz and reused with remote administration tools, then with the EternalBlue and EternalRomance
  exploits against the Server Message Block (SMB) version 1 file-sharing protocol.
- **Colonial Pipeline, 2021.** The company's chief executive told a U.S. Senate committee that the
  attackers entered through a legacy Virtual Private Network account that had only single-factor
  authentication: a password, with no second factor.

In each case the first foothold was only the start. The damage came from what the attacker could
reach afterwards.
</details>

```show
title: A breach, step by step, then the same breach against layered controls
text: Step through how an attacker moves from one phished laptop to the database, then what each layer does.
simplifies: Five machines stand for a whole company, and each step is one frame. Real attacks take days or months between steps and send thousands of packets.
stage:
  nodes:
    attacker: {at: [40, 40], label: "attacker's server", kind: host}
    fw: {at: [240, 40], label: "fw · edge firewall"}
    laptop: {at: [40, 220], label: "laptop · phished", kind: host}
    core: {at: [240, 220], label: "core switch", kind: switch}
    db: {at: [460, 220], label: "db · customer data", kind: host}
  links:
    - attacker-fw
    - fw-core
    - laptop-core
    - core-db
simulate:
  - caption: Initial access. A user opens a phishing attachment, and the laptop runs the attacker's program. No network control saw it; it arrived as an ordinary email.
    ports: {laptop:core: {text: "compromised", tone: bad}}
  - caption: Command and control. The program opens an outbound connection to the attacker's server. A flat network with an allow-all outbound rule lets it straight out.
    send:
      - {path: [laptop, core, fw, attacker], label: "HTTPS: any tasks?", color: "#c92a2a"}
  - caption: Lateral movement. The attacker scans the internal network from the laptop and finds the database, which the laptop never needed to reach.
    send:
      - {path: [laptop, core, db], label: "SYN :5432", color: "#c92a2a"}
      - {path: [db, core, laptop], label: "SYN-ACK", color: "#c2255c", at: 0.8}
  - caption: Exfiltration. Data leaves through the same outbound path, a few megabytes at a time.
    send:
      - {path: [db, core, laptop], label: "rows", color: "#c2255c"}
      - {path: [laptop, core, fw, attacker], label: "upload", color: "#c92a2a", at: 0.8}
  - caption: Now with layers. Zones with default deny on the core. The staff zone has no reason to reach the database port, so the scan is dropped, and the drop is logged.
    ports: {core:db: {text: "staff → db: deny", tone: ok}}
    send:
      - {path: [laptop, core, db], label: "SYN :5432", color: "#c92a2a", drop: "zone policy: deny, logged"}
  - caption: Egress policy on fw lets staff reach the Internet only through the web proxy, so the direct call home fails, and a new outbound connection to an unknown server is an alert.
    ports: {fw:attacker: {text: "egress: proxy only", tone: ok}}
    send:
      - {path: [laptop, core, fw], label: "HTTPS direct", color: "#c92a2a", drop: "egress deny, alert"}
```

Notice what the layers did *not* do: they didn't stop the phishing email. Initial access usually
succeeds somewhere, so a design that only guards the perimeter has already lost when it happens.
The goal is to make every *next* step hard and loud.

## Defense in depth

**Defense in depth** means several independent layers, so that one failure isn't a breach. A
common picture is slices of Swiss cheese: every layer has holes, but the holes rarely line up.

```mermaid
flowchart LR
  I[Internet] --> E[edge firewall: what may come in and go out]
  E --> Z[zones and default deny: who may talk to whom]
  Z --> A[port access control: which device is plugged in]
  A --> H[host firewall: what this server accepts]
  H --> S[the service: patched, logged in, least privilege]
  M[monitoring: mirrored traffic, logs, alerts] -.watches.-> E & Z & A & H
```

Layers are only independent if they fail differently. Two firewalls from the same vendor with the
same rule set are one layer twice. A network firewall and a host firewall are better: an attacker
with root on the host can switch off the host's rules, but not the switch's.

The United States National Institute of Standards and Technology (NIST) Cybersecurity Framework
2.0 sorts the work into six functions: **Govern**, **Identify**, **Protect**, **Detect**,
**Respond** and **Recover**. A network engineer mostly lives in Protect (firewalls, segmentation,
access control, encryption) and Detect (logging, intrusion detection), and is called in for
Respond (which port is the infected laptop on? block it now). The labs in this module follow that
order: protect first, then detect.

<details class="deeper"><summary>Going deeper: a threat model on one page</summary>

A useful threat model for a small site fits in one table. Draw the data flows first, then fill one
row per flow that crosses a zone boundary. Ports are Transmission Control Protocol (TCP) ports.
"Same VLAN" means both sit in one broadcast domain, with no router between them. SSH is Secure
Shell.

| Flow | Asset | STRIDE threats | Control today | Gap and owner |
|---|---|---|---|---|
| Internet → web server, TCP 443 | shop availability, customer data | D, I, T | edge firewall allows only 443; patched web server | no rate limit; network team |
| staff laptop → database, TCP 5432 | customer data | I, E | none: same VLAN | move database to server zone; network team |
| camera → recorder, video | camera footage | S, I | none | camera zone, default deny; facilities |
| admin → switches, SSH | the network itself | S, E, R | passwords, no logging | central accounts and logs; network team |

Three habits make it last. Rate each gap by likelihood and impact (a simple high/medium/low is
enough) so the worst ones are fixed first. Give every row an owner, because a gap without one is
never closed. And keep it next to the network diagrams, so a change to one prompts a change to the
other. Keep the table current: an accurate one-page model is worth more than a detailed one that is
never updated.
</details>

## Zones and default deny

A **zone** is a group of machines that need the same access and share the same risk: staff
laptops, servers, the demilitarized zone (DMZ) of published servers, guests, cameras and other
Internet of Things (IoT) devices, and the management network. From the management zone, admins
log in to devices with Secure Shell (SSH) and poll them with the Simple Network Management Protocol
(SNMP). Between zones, the rule is **default
deny**: nothing crosses unless a rule says it may, and each rule names a reason.

```mermaid
flowchart TB
  INET[Internet] -- "TCP 443 to the web server only" --> DMZ[DMZ: published web server]
  STAFF[staff] -- "web, SSH to servers" --> SRV[servers]
  STAFF -- "TCP 443" --> DMZ
  IOT[cameras] -- "video to the recorder only" --> SRV
  GUEST[guests] -- "Internet only" --> INET
  MGMT[management] -- "SSH, SNMP to every device" --> SRV & DMZ
```

Two practical tips. First, write the policy as a table of zone pairs before writing a single rule:
"staff to servers: web and SSH; cameras to servers: video to the recorder only;
everything else: deny". The rules are then a translation of the table, and a reviewer can check the
table. Second, make zones match how people already think about the network. A zone nobody can name
will collect exceptions until it means nothing.

```show
title: Default deny between zones
text: Step through three flows meeting a zone policy on the core.
simplifies: One router stands for the whole policy, and each flow is one packet. A real firewall tracks connections, so replies are allowed without rules of their own.
stage:
  nodes:
    staff: {at: [40, 60], label: "staff laptop", kind: host}
    cam: {at: [40, 220], label: "camera", kind: host}
    core: {at: [250, 140], label: "core · zone policy"}
    srv: {at: [460, 60], label: "web server", kind: host}
    pay: {at: [460, 220], label: "payroll server", kind: host}
  links:
    - staff-core
    - cam-core
    - core-srv
    - core-pay
simulate:
  - caption: A staff laptop opens the web server. The table says staff to servers, web, so the core accepts it.
    send:
      - {path: [staff, core, srv], label: "HTTPS", color: "#2b8a3e"}
  - caption: The same laptop tries the payroll server's database port. No row allows it, so the default applies, and the attempt is dropped and logged.
    send:
      - {path: [staff, core], label: "SYN :5432", color: "#c92a2a", drop: "no rule: deny, logged"}
  - caption: A camera tries the web server. Cameras may only send video to the recorder, so this is denied too, and in a quiet zone that log line is worth an alert.
    send:
      - {path: [cam, core], label: "SYN :443", color: "#c92a2a", drop: "cameras: recorder only"}
```

Default deny has a cost: everything that legitimately crosses must be found and written down,
and the first week will break something. That's why the logging lab comes in the firewall series:
the drop log is how you find what you missed.

## Who is on the port, and what is on the wire

Zones assume you know which zone a device belongs to. On most networks that is decided by which
switch port it's plugged into, so anyone who can reach a network socket in a meeting room is inside.
**802.1X** makes the port ask for credentials first. A Remote Authentication Dial-In User Service
(RADIUS) server checks them and decides. It can also tell the switch which VLAN, and so which zone,
to put the device in.

802.1X proves who connected; it doesn't protect the frames afterwards. Anyone who can tap the
cable between two switches can read or change them. **MACsec** encrypts and authenticates every
frame on a link, hop by hop. It is the Institute of Electrical and Electronics Engineers (IEEE)
standard 802.1AE. It protects links you don't fully control: a
riser through a shared building, a fiber to another site.

```show
title: 802.1X decides who connects; MACsec protects the link
text: Step through a laptop joining an access port, then frames crossing a shared riser.
simplifies: "One laptop, two switches and one RADIUS server; the EAP exchange is one step here."
stage:
  nodes:
    pc: {at: [40, 60], label: "laptop", kind: host}
    sw1: {at: [260, 60], label: "access switch", kind: switch}
    rad: {at: [260, 230], label: "RADIUS", kind: host}
    sw2: {at: [500, 60], label: "core switch", kind: switch}
  links:
    - pc-sw1
    - sw1-rad
    - sw1-sw2
simulate:
  - caption: "The laptop plugs in. The port lets nothing through until it has proved who it is."
    ports: {sw1:pc: {text: "blocked", tone: warn}}
  - caption: "The switch relays the laptop's credentials to RADIUS, which checks them and says which VLAN, and so which zone, the laptop goes in."
    send: [{path: [sw1, rad], label: "Access-Request"}, {path: [rad, sw1], label: "Accept, VLAN", at: 0.8}]
    ports: {sw1:pc: {text: "staff VLAN", tone: ok}}
  - caption: "Frames to the core cross a riser shared with other tenants. 802.1X said nothing about them; MACsec on this link encrypts and authenticates each one, hop by hop."
    send: [{path: [sw1, sw2], label: "MACsec frame", color: "#2b8a3e"}]
    ports: {sw2:sw1: {text: "MACsec", tone: ok}}
```

## Seeing what happens

Prevention fails sometimes. Detection is how you find out before the attacker finishes. Three
sources, all built in the detection series:

- **Firewall logs**: what was dropped, and what new connections were allowed.
- **An intrusion detection system (IDS)** on a mirrored port: it reads copies of the traffic and
  matches it against rules that describe attacks or policy violations.
- **A central log collector**: every device sends its logs to one place the attacker can't erase,
  so you can line up events from many devices by time.

The best detections are about behavior in *your* network: "a camera opened a connection to a
server it never talks to" is a better alert than any generic signature, because in a segmented
network it should never happen.

<details class="deeper"><summary>Going deeper: how long attackers stay unnoticed</summary>

The time between initial access and discovery is called **dwell time**. Mandiant's M-Trends 2025
report put the global median at 11 days for 2024 (up from 10), and M-Trends 2026 at 14 days for 2025.
The 2025 report also splits the 2024 figure by who found the intrusion: 26 days when an outside party told the
victim, 10 days when the victim found it internally, and 5 days when the attacker announced itself,
as ransomware does.

Two lessons follow for a network team. Internal detection shortens dwell time, so logging and
alerting decide how long an attacker has. And the network sees steps that endpoints can hide: a
compromised host can disable its own logging, but not the switch's mirror port or the firewall's
connection log. That's why the detection series sends copies to places the attacker doesn't control.
</details>

```show
title: Three places to see an attack
text: Step through the three detection sources the detection series builds, and where their records end up.
simplifies: "One firewall, one IDS on a mirror port and one collector; the alerts they raise are left out."
stage:
  nodes:
    fw: {at: [60, 60], label: "firewall", kind: gateway}
    sw: {at: [60, 230], label: "switch", kind: switch}
    ids: {at: [300, 230], label: "IDS (mirror)", kind: host}
    log: {at: [520, 140], label: "log collector", kind: server}
  links:
    - fw-log
    - sw-ids
    - ids-log
simulate:
  - caption: "The firewall logs what it dropped, and the new connections it allowed."
    send: [{path: [fw, log], label: "drops, new conns"}]
  - caption: "The switch mirrors a copy of the traffic to the IDS, which matches it against rules."
    send: [{path: [sw, ids], label: "copy of traffic"}]
  - caption: "Both send their records to one collector the attacker can't erase, where events from many devices line up by time."
    send: [{path: [ids, log], label: "alerts"}]
    ports: {log:ids: {text: "one timeline", tone: ok}}
```

## Zero trust, briefly

**Zero trust** is the idea that being on the inside of the network shouldn't grant trust by itself.
NIST Special Publication 800-207 puts it as: access is decided per request, from the user's
identity, the device's state and the resource asked for, not from the network location. A laptop
in the head office gets the same checks as one in a café.

Two candid points. Zero trust is an approach, not a product you can buy in one box, whatever the
datasheet says. And it doesn't replace what this module teaches: segmentation, default deny,
logging and patching are how zero trust is built on a real network. The zero trust reading near
the end of the module goes further, including the product categories sold under its name.

```show
title: Trust by location, against trust per request
text: Step through the same request from two places, decided the old way and the zero trust way.
simplifies: "One user and one resource; NIST SP 800-207's policy engine and enforcement point are one box here."
scene:
  type: table
  from: "NIST SP 800-207: access per request, from identity, device state and resource"
tables:
  "a laptop asks for the payroll app":
    columns: [where, by location, per request]
    rows: []
simulate:
  - caption: "From the head office: the old model trusts it because it is inside. Zero trust checks the user, the device and the resource anyway."
    tables: {"a laptop asks for the payroll app": {set: [[head office, "allowed: inside", "checked"]]}}
  - caption: "From a café: the old model refuses or forces a VPN, after which it trusts it as if inside. Zero trust runs the same checks as in the office."
    tables: {"a laptop asks for the payroll app": {set: [[café, "VPN, then trusted", "same checks"]]}}
    mark: {"a laptop asks for the payroll app": {café: ok}}
```

## Seen in a running lab

In `security-firewalls-logging`, the Linux router `fw` joins three zones: inside (`eth1`, `pc1`),
the DMZ (`eth2`, the `web` server) and outside (`eth3`, `inet`). Its forwarding policy is the zone
table from this lesson, written in nftables, the rule language of the Linux kernel's firewall. The
other tables are trimmed:

```text
fw$ nft list ruleset
...
table inet fw {
	set web_ports {
		type inet_service
		elements = { 80, 443 }
	}

	map zones {
		type ifname . ifname : verdict
		elements = { "eth1" . "eth2" : jump inside_to_dmz,
			     "eth3" . "eth2" : jump outside_to_dmz,
			     "eth1" . "eth3" : jump inside_to_outside,
			     "eth2" . "eth3" : jump dmz_to_outside }
	}

	chain inside_to_outside {
		tcp dport @web_ports accept
		icmp type echo-request accept
	}

	chain inside_to_dmz {
		tcp dport { 22, 80 } accept
		icmp type echo-request accept
	}

	chain dmz_to_outside {
		tcp dport @web_ports accept
	}

	chain forward {
		type filter hook forward priority filter; policy drop;
		ct state invalid counter packets 0 bytes 0 drop
		ct state established,related accept
		iifname . oifname vmap @zones
		limit rate 10/minute burst 5 packets counter packets 0 bytes 0 log prefix "fw-drop " group 1
	}
...
```

Start with the `forward` chain: `policy drop` is default deny. The `zones` map is the zone-pair
table. The interface a packet came in on and the one it leaves by pick one chain per pair. Each
chain lists the only services allowed for that pair, the reason for each rule. A pair with no
entry, such as DMZ to inside, has no rules at all. Replies pass on `ct state established,related`,
so return traffic needs no rule. Anything that falls through is logged, at most 10 a minute, and
then dropped by the policy.

Then three tries:

1. `pc1` fetches `http://192.168.2.10/`. It is allowed: Hypertext Transfer Protocol (HTTP) status
   `200`.
2. `pc1` tries Telnet, port 23, on `web`.
3. `web` tries SSH to `inet`.

Here is the drop log, read from netfilter log (NFLOG) group 1:

```text
fw$ tcpdump -ni nflog:1 -c 3
04:43:48.480976 IP 192.168.1.10.44847 > 192.168.2.10.23: Flags [S], seq 405044633, win 56760, options [mss 9460,sackOK,TS val 3808450836 ecr 0,nop,wscale 7], length 0
04:43:49.503393 IP 192.168.1.10.44847 > 192.168.2.10.23: Flags [S], seq 405044633, win 56760, options [mss 9460,sackOK,TS val 3808451858 ecr 0,nop,wscale 7], length 0
04:43:51.361324 IP 192.168.2.10.33653 > 203.0.113.10.22: Flags [S], seq 2817742567, win 56760, options [mss 9460,sackOK,TS val 148991520 ecr 0,nop,wscale 7], length 0
...
```

The allowed web request never appears; only what the policy refused does. Each refused connection
shows up as its opening synchronize (SYN) segment, `Flags [S]`. It repeats when the client
retransmits: the second line is `pc1` trying again after one second. This is the "what did we miss?" list this lesson describes:
a real service that appears here is one the zone table forgot.

```show
title: Reading the drop log
text: Step through the three refused connections fw logged, line by line.
simplifies: "The three lines from the capture above, with the TCP options cut."
scene:
  type: terminal
  from: "security-firewalls-logging, tcpdump -ni nflog:1 on fw"
simulate:
  - caption: "pc1's Telnet to web, port 23: inside to DMZ allows only 22 and 80, so its SYN falls through and is logged."
    run: {cmd: "tcpdump -ni nflog:1 -c 3", out: "04:43:48.480976 IP 192.168.1.10.44847 > 192.168.2.10.23: Flags [S]", hl: {"192.168.2.10.23": bad}}
  - caption: "The same connection again one second later: pc1 retransmits its SYN, and the drop is logged again."
    run: {cmd: "tcpdump -ni nflog:1 -c 3", out: "04:43:48.480976 IP 192.168.1.10.44847 > 192.168.2.10.23: Flags [S]\n04:43:49.503393 IP 192.168.1.10.44847 > 192.168.2.10.23: Flags [S]", hl: {"04:43:49.503393": warn}}
  - caption: "web's SSH to inet, port 22: DMZ to outside allows only the web ports. The allowed web request never appears; only refusals do."
    run: {cmd: "tcpdump -ni nflog:1 -c 3", out: "04:43:48.480976 IP 192.168.1.10.44847 > 192.168.2.10.23: Flags [S]\n04:43:49.503393 IP 192.168.1.10.44847 > 192.168.2.10.23: Flags [S]\n04:43:51.361324 IP 192.168.2.10.33653 > 203.0.113.10.22: Flags [S]", hl: {"203.0.113.10.22": bad}}
```

## What goes wrong

- **A flat network.** Everything in one VLAN and one subnet. One foothold reaches everything.
- **Rules without owners.** A rule nobody can explain stays forever. Record a reason and an owner
  for each.
- **Allow-all outbound.** Most firewalls are strict inbound and wide open outbound, which is the
  direction command and control and exfiltration use.
- **Logs that nobody reads**, or that live only on the device the attacker controls.
- **Security that breaks the network.** A control that causes outages gets switched off. Test in a
  lab first; that's what this module is for.

```show
title: Five mistakes, and the layer each one removes
text: Step through the common mistakes, and what they cost.
simplifies: "One line per mistake from the list above."
scene:
  type: table
  from: "this lesson's What goes wrong list"
tables:
  "what goes wrong":
    columns: [mistake, what it costs]
    rows: []
simulate:
  - caption: "A flat network: one foothold reaches everything."
    tables: {"what goes wrong": {set: [[flat network, "no lateral barrier"]]}}
    mark: {"what goes wrong": {flat network: bad}}
  - caption: "Rules without owners stay forever, and nobody can say if they are still needed."
    tables: {"what goes wrong": {set: [[rules without owners, "rules never removed"]]}}
  - caption: "Allow-all outbound leaves open the direction command and control and exfiltration use."
    tables: {"what goes wrong": {set: [[allow-all outbound, "C2 and data leave"]]}}
    mark: {"what goes wrong": {allow-all outbound: bad}}
  - caption: "Logs nobody reads, or kept only on the device the attacker controls, detect nothing."
    tables: {"what goes wrong": {set: [[unread logs, "nothing detected"]]}}
  - caption: "A control that breaks the network gets switched off. Test it in a lab first."
    tables: {"what goes wrong": {set: [[breaks the network, "switched off"]]}}
```

## Summary

- Start with the assets, and ask whether each needs confidentiality, integrity or availability most.
- A threat model answers four questions: what are we working on, what can go wrong, what do we do
  about it, and did we do a good job?
- STRIDE is a checklist of six classes of threat, so that you don't forget a whole class.
- A breach moves in steps: initial access, lateral movement, command and control, exfiltration. Each
  step is a chance to stop it or see it.
- Defense in depth needs layers that fail differently. Two identical firewalls are one layer twice.
- Put machines with the same needs and the same risk in one zone. Between zones, nothing crosses
  unless a rule with a reason allows it.
- Prevention fails sometimes, so log what the firewall drops, watch a copy of the traffic, and keep
  the logs where the attacker can't erase them.
- Zero trust decides access per request and not by network location. It still needs segmentation,
  logging and patching.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Asset | something that would hurt if it were stolen, changed or stopped | What are we protecting? |
| Threat model | a written answer to what could go wrong and what you do about it | A threat model in four questions |
| STRIDE | spoofing, tampering, repudiation, information disclosure, denial of service, elevation of privilege | A threat model in four questions |
| Lateral movement | using one foothold to reach the next machine | How breaches actually move |
| Command and control | a compromised machine calling home for instructions | How breaches actually move |
| Exfiltration | copying the data out | How breaches actually move |
| Defense in depth | several independent layers, so that one failure isn't a breach | Defense in depth |
| Zone | machines that need the same access and share the same risk | Zones and default deny |
| Default deny | nothing crosses unless a rule says it may | Zones and default deny |
| 802.1X | makes a switch port ask for credentials first | Who is on the port, and what is on the wire |
| MACsec | encrypts and authenticates every frame on one link | Who is on the port, and what is on the wire |
| Zero trust | being inside the network grants no trust by itself | Zero trust, briefly |

## Check your understanding

1. A hospital's infusion pumps sit in the same VLAN as staff laptops. Using STRIDE, name two threats
   this creates and one network control for each.

   <details class="deeper"><summary>Answer</summary>

   Elevation of privilege and tampering: a phished laptop can reach a pump's management interface
   and change its settings. Put the pumps in their own zone with default deny, allowing only the
   pump management server. Denial of service: a scan or flood from a laptop can knock pumps offline;
   the same zone separation, and rate limits on the zone's gateway. Spoofing is also fair: a laptop
   can pretend to be the management server; 802.1X and anti-spoofing filters help.

   </details>

2. Your edge firewall is strict inbound and allows all outbound traffic. Which steps of a breach does
   that leave open?

   <details class="deeper"><summary>Answer</summary>

   Command and control and exfiltration, which both travel outbound from a compromised inside
   machine. An egress policy (only the proxy and named services may go out) and logging of new
   outbound connections close or reveal them.

   </details>

3. Why is a host firewall on each server *and* port isolation on the switch defense in depth, while
   two identical firewalls in a row are not?

   <details class="deeper"><summary>Answer</summary>

   The host firewall and the switch fail differently: root on the server can switch off its own rules,
   but not the switch's. Two identical firewalls share the same mistakes and the same weaknesses, so
   an attack that passes one passes both.

   </details>

```quiz
question: "A vendor says its product makes your network zero trust, so you can remove the internal zones. What's the best answer?"
choices:
  - text: "Zero trust is an approach; segmentation, default deny and logging stay part of how you build it"
    correct: true
    why: "NIST SP 800-207 describes architectures and principles, not a product, and network segmentation is one of its deployment models."
  - text: "Agree: with per-request checks, the network location no longer matters at all"
    why: "Location no longer grants trust, but limiting what a compromised device can reach still matters."
  - text: "Disagree: zero trust only applies to cloud services"
    why: "Zero trust applies to any resource, on premises or in a cloud."
```

```quiz
question: "Which breach step is the network best placed to make hard and loud, even when the phishing email gets through?"
choices:
  - text: "Lateral movement from the compromised laptop to other zones"
    correct: true
    why: "Zones, default deny and logged drops stop or reveal the scans and connections the attacker needs next."
  - text: "Initial access through the email attachment"
    why: "An attachment arrives over normal, allowed email; that step is for email filtering and the endpoint."
  - text: "None: once a machine is compromised, the network can't help"
    why: "Every later step crosses the network, which is exactly where segmentation and detection work."
```

## Where you'll see this

- `security-firewalls-stateful` to `security-firewalls-logging`: a zone firewall with nftables,
  connection tracking, default deny, a published server, and logged drops.
- `security-segmentation-vlan-zones` to `security-segmentation-microsegmentation`: zones as VLANs
  and Virtual Routing and Forwarding (VRF) instances, anti-spoofing, host firewalls and isolated
  ports against lateral movement.
- `security-access-control-dot1x` to `security-access-control-macsec`: 802.1X with a RADIUS server,
  ending a session, and MACsec on an uplink.
- `security-detection-mirroring` to `security-detection-central-logging`: mirroring traffic to an
  IDS, writing and tuning a rule, and a central log collector.
- `security-reading-zero-trust`: zero trust in more depth.

## Reference

- [Adam Shostack: The Four Question Framework for threat modeling](https://shostack.org/resources/threat-modeling): the four questions
- [Microsoft: Threat Modeling Tool threats (STRIDE)](https://learn.microsoft.com/en-us/azure/security/develop/threat-modeling-tool-threats): the STRIDE categories
- Blake E. Strom, Andy Applebaum, Doug P. Miller, Kathryn C. Nickels, Adam G. Pennington and Cody B. Thomas, [MITRE ATT&CK: Design and Philosophy](https://attack.mitre.org/docs/ATTACK_Design_and_Philosophy_March_2020.pdf), The MITRE Corporation, July 2018, revised March 2020: §1.1, the 2010 research environment, "assume breach", post-compromise detection, the first model in September 2013, public release in May 2015
- Loren Kohnfelder and Praerit Garg, ["The threats to our products"](https://threatmodelingbook.com/files/microsoft/The-Threats-To-Our-Products.docx), April 1, 1999 (the copy hosted at threatmodelingbook.com): dated April 1, 1999; says the Microsoft Security Task Force defined the S.T.R.I.D.E. threat model for all Microsoft product teams to use in design
- [Shostack, "20 Years of STRIDE"](https://shostack.org/blog/20-years-of-stride-looking-back-looking-forward/): the paper appeared in Microsoft's internal "Interface" journal
- [MITRE ATT&CK versions](https://attack.mitre.org/resources/versions/): v20.1, released October 13, 2026 (fold)
- [MITRE ATT&CK Enterprise tactics](https://attack.mitre.org/tactics/enterprise/): the fifteen tactics, including Initial Access, Lateral Movement, Command and Control, Exfiltration
- [NIST SP 800-41 Rev. 1: Guidelines on Firewalls and Firewall Policy](https://csrc.nist.gov/pubs/sp/800/41/r1/final): Glossary, "Deny by Default" and "Egress Filtering"
- [RFC 4949: Internet Security Glossary, Version 2](https://www.rfc-editor.org/rfc/rfc4949.html): "man-in-the-middle attack"
- [NIST Cybersecurity Framework 2.0](https://www.nist.gov/cyberframework): Govern, Identify, Protect, Detect, Respond, Recover; for industry, government and organizations to reduce cybersecurity risks (Introduction)
- [MITRE ATT&CK](https://attack.mitre.org/): a knowledge base of adversary tactics and techniques, used as a foundation for threat models and methods in the private sector, government and the security product and service community (Introduction)
- [U.S. Senate Commerce Committee: staff report on the 2013 Target breach](https://www.commerce.senate.gov/2014/3/rockefeller-staff-report-details-target-s-missed-opportunities-to-stop-massive-data-breach): as many as 110 million consumers, missed opportunities (fold)
- [CISA alert: Petya ransomware (2017)](https://www.cisa.gov/news-events/alerts/2017/07/01/petya-ransomware): M.E.Doc, credential theft, EternalBlue and EternalRomance (fold)
- [U.S. Senate HSGAC: Portman presses Colonial Pipeline CEO (June 2021)](https://www.hsgac.senate.gov/media/reps/portman-presses-president-and-ceo-of-colonial-pipeline-on-gaps-in-cybersecurity-practices/): the legacy VPN profile with single-factor authentication (fold)
- [Mandiant M-Trends 2025](https://cloud.google.com/blog/topics/threat-intelligence/m-trends-2025/) and [M-Trends 2026](https://cloud.google.com/blog/topics/threat-intelligence/m-trends-2026): median dwell time (fold)
- [NIST SP 800-207: Zero Trust Architecture](https://csrc.nist.gov/pubs/sp/800/207/final): trust per request, not per network location
