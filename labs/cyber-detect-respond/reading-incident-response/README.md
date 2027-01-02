# Incident response as a process

## Introduction

**The problem.** An alert says "something may be wrong". An incident says "something is wrong, and we must act". Between
the two is a decision, and after it comes a lot of work that must be done in the right order: find out
how far the attacker got, stop the damage without destroying the proof, remove every foothold, bring the
service back, and learn from it. This lesson is about that order, and about why it is the order it is.

**Where it came from.** On the evening of 2 November 1988 a self-copying program, the Internet worm, began spreading between
Unix computers on the early Internet. Within hours it had reached Stanford University and the
Massachusetts Institute of Technology (MIT). Mark Eichin and Jon Rochlis of MIT wrote up how the
response went, three months later.

Nobody was in charge of it. Defenders found each other through people they already knew, by phone and
by email, and through mailing lists and newsgroups. The first warning on the tcp-ip mailing list went out
at 2:28 a.m. on 3 November; another warning took about 20 hours to get out of one mail relay. Many
sites shut off their mail to stop the worm, which also cut them off from the fixes. The paper asks who
you call at 3 a.m., and says contact details must be accurate and widely known.

**After the worm, the Defense Advanced Research Projects Agency asked Carnegie Mellon's Software
Engineering Institute to set up a computer emergency response team, which grew into the institute's
Coordination Center.** That gave the paper's 3 a.m. question an answer, and the center became a
neutral party between the people who report flaws and the vendors who fix them. The same gap is why
this lesson's process starts before any incident: roles, contacts and playbooks are written down in
advance.

Teams multiplied, and the next gap was between them. The Forum of Incident Response and Security Teams
(FIRST) tells it this way in its own history: the reaction to the worm was isolated and uncoordinated,
with duplicated effort and conflicting solutions; the US Department of Energy soon formed its own team;
and the new teams had trouble working together across differences in language, time zone and
conventions.

In October 1989 the "Wank worm" highlighted the need for better communication and coordination between
them, and FIRST was formed in 1990 to answer it ([FIRST: History](https://www.first.org/about/history)).
It is the same FIRST that now looks after the Common Vulnerability Scoring System (CVSS) and the Exploit Prediction Scoring System (EPSS), which the vulnerabilities reading uses.

The first section below steps through that first day as a card.

**Where this lesson fits.** This is the reading between the two halves of the Detect and respond module. The `soc-triage` series ends with an escalated alert; the labs that follow, `soc-incident-scope` to `soc-incident-lessons`, run one real intrusion through
every step on a small network. This lesson gives you the map first. `soc-primer` told how watching the logs began; this lesson tells what happens once the logs show an incident.

## Before you start

- The module's primer, "What a security operations analyst does": how an alert is raised, triaged,
  closed or escalated.
- The alert triage labs, helpful but not required: the escalated alert this lesson continues comes from
  the last of them.
- Basics assumed: logging in to a server over Secure Shell (SSH), what a firewall does, and that
  programs on Linux run as processes.

## The process at a glance

Before the map, the night that showed why a response needs one. Step through it:

```show
title: One night without a response team
text: Step through the first day of the November 1988 response, as the MIT paper tells it.
simplifies: "Times are as the paper gives them; the worm's workings, the many other sites and the Berkeley and MIT code analysis are left out."
stage:
  nodes:
    stanford: {at: [40, 40], kind: server, label: Stanford}
    mit: {at: [40, 320], kind: server, label: MIT}
    tcpip: {at: [300, 180], icon: "✉", label: tcp-ip mailing list}
    relay: {at: [520, 40], kind: gateway, label: a mail relay}
    phage: {at: [520, 320], icon: "✉", label: "phage list, Purdue"}
    sites: {at: [720, 180], kind: cloud, label: sites on the Internet}
    team: {at: [960, 180], icon: "🏛", label: response team}
  links: [stanford-tcpip, mit-tcpip, tcpip-sites, relay-sites, phage-sites, sites-team]
tables:
  "the first day":
    columns: [when, what happened]
    rows: []
simulate:
  - caption: "Wednesday 2 November: the worm is loose by the evening. Stanford reports infection at about 9:00 p.m.; an MIT machine is infected at 9:30 p.m. (Eichin and Rochlis, 1989)."
    ports: {stanford:tcpip: {text: infected 9:00, tone: bad}, mit:tcpip: {text: infected 9:30, tone: bad}}
    tables: {"the first day": {set: [["Wed 9:00 p.m.", "Stanford reports infection"], ["Wed 9:30 p.m.", "an MIT machine infected"]]}}
  - caption: "Thursday 2:28 a.m.: the first warning goes to the tcp-ip mailing list. There is no one place to report to, only lists and people you know (Eichin and Rochlis, 1989)."
    send: [{from: tcpip, to: sites, label: first warning, color: "#e8590c"}]
    ports: {tcpip:sites: {text: Thu 2:28 a.m., tone: warn}}
    tables: {"the first day": {set: [["Thu 2:28 a.m.", "first warning on tcp-ip list"]]}}
  - caption: "Another warning waits about 20 hours in a mail relay, and sites that shut off mail to stop the worm can't get the fixes either (Eichin and Rochlis, 1989)."
    send: [{from: relay, to: sites, label: "warning, ~20 h late", color: "#e8590c"}]
    ports: {relay:sites: {text: held ~20 hours, tone: bad}, sites:relay: {text: mail shut off, tone: bad}}
    tables: {"the first day": {set: [["Thu", "a warning delayed ~20 hours"]]}}
  - caption: "Thursday 9:20 p.m.: Gene Spafford at Purdue starts the phage mailing list for the people he had been emailing since morning. Coordination is built on the night (Eichin and Rochlis, 1989)."
    send: [{from: phage, to: sites, label: phage list}]
    ports: {phage:sites: {text: Thu 9:20 p.m., tone: warn}}
    tables: {"the first day": {set: [["Thu 9:20 p.m.", "phage list started"]]}}
  - caption: "In the end, DARPA asked Carnegie Mellon's Software Engineering Institute to set up a computer emergency response team, which became the CERT Coordination Center (SEI)."
    ports: {team:sites: {text: CERT/CC, tone: ok}}
    tables: {"the first day": {set: [["after", "response team, Carnegie Mellon"]]}}
```

```mermaid
flowchart LR
  A[Alert triaged] --> B{Incident?}
  B -- no --> C[Close the alert]
  B -- yes --> D[Scope] --> E[Contain] --> F[Collect evidence]
  F --> G[Eradicate] --> H[Recover] --> I[Lessons learned]
  I -. improves .-> A
```

## Events, alerts and incidents

The National Institute of Standards and Technology (NIST) writes the guide most incident response teams
start from: Special Publication (SP) 800-61. Its third revision, from April 2025, defines the words
carefully.

An **event** is anything you can observe on a computer, a network or a service. A login, a software
update and a web server answering a request are all events. An **adverse event** is one with a bad
consequence, whatever the cause, from a power cut to an attack.

An **incident** is narrower. SP 800-61r3 takes its definition from United States federal law: an
occurrence that actually or imminently puts the confidentiality, integrity or availability of
information or a system at risk without lawful authority, or that breaks the law or the organization's
security policies. Its examples include an attacker sending a flood of connections that makes a service
unavailable, and an attacker getting administrator credentials at a service provider.

An **alert** sits between them. It is a detection rule saying "these events look adverse". An analyst
**triages** it: is it real, is it harmful, does it need more than closing? The triage series
`soc-triage-queue` ends with one alert escalated: many failed Secure Shell (SSH) passwords for the
account `deploy` on the web server `srv1`, then the failures stopped. Stopping is the worrying part. It
often means the guesser got in.

| Example from the labs | What it is |
|---|---|
| `sshd` writes "Failed password for deploy from 203.0.113.66" | an event (adverse) |
| the rule SSHBruteForce fires for 203.0.113.66 | an alert |
| the journal shows "Accepted password for deploy from 203.0.113.66" and a new timer calling out every 20 seconds | an incident: an outsider controls a company server |

```quiz
question: "An alert says 30 failed SSH logins came from one address. Which extra fact turns it into an incident?"
choices:
  - text: "A successful login from the same address afterwards"
    correct: true
    why: "Now an outsider has access to the system, which puts its confidentiality and integrity at risk: that is the definition of an incident."
  - text: "The address belongs to a cloud provider"
    why: "That tells you where the guesser rents machines, not whether anything was harmed. Failed guesses alone are adverse events."
  - text: "The alert fired at night"
    why: "Timing can raise suspicion, but an attempt that failed is still an attempt. The question is whether anything was actually put at risk."
```

```show
title: "From an event to an incident, on srv1"
text: "Step up SP 800-61r3's words, with the labs' example for each."
simplifies: "One example per word from the table above; the triage between the alert and the incident is soc-triage-queue's work and is not shown."
scene: {type: table, from: "NIST SP 800-61r3 §1 definitions; the labs' examples in this lesson's table"}
tables:
  "SP 800-61r3's words":
    columns: [word, what it is, in the labs]
    rows: []
simulate:
  - caption: "An event is anything you can observe on a computer, a network or a service: a login, a software update, a web server answering a request."
    tables: {"SP 800-61r3's words": {set: [[event, "anything you can observe", "a login, an update"]]}}
    mark: {"SP 800-61r3's words": {event: info}}
  - caption: "An adverse event has a bad consequence, whatever the cause. sshd writing Failed password for deploy from 203.0.113.66 is one."
    tables: {"SP 800-61r3's words": {set: [[adverse event, "an event with a bad outcome", "Failed password for deploy"]]}}
    mark: {"SP 800-61r3's words": {adverse event: warn}}
  - caption: "An alert is a detection rule saying these events look adverse. SSHBruteForce fires for 203.0.113.66, and an analyst triages it."
    tables: {"SP 800-61r3's words": {set: [[alert, "a rule: these look adverse", "SSHBruteForce, 203.0.113.66"]]}}
    mark: {"SP 800-61r3's words": {alert: warn}}
  - caption: "The journal shows Accepted password for deploy, and a new timer calling out every 20 seconds. An outsider controls a company server: confidentiality and integrity are at risk, so this is an incident."
    tables: {"SP 800-61r3's words": {set: [[incident, "C, I or A put at risk", "Accepted password, new timer"]]}}
    mark: {"SP 800-61r3's words": {incident: bad}}
```

## From four phases to the CSF Functions

For more than twenty years, from its first edition in 2004 through Revision 2, NIST's SP 800-61 described
incident response as a cycle of four phases: **Preparation**; **Detection and Analysis**; **Containment, Eradication and Recovery**; and
**Post-Incident Activity**. Many playbooks and job descriptions still use those names, so you will meet
them.

<details class="deeper"><summary>Going deeper: the editions of SP 800-61</summary>

The four phases date from the first edition. SP 800-61, published in January 2004 by Tim Grance, Karen
Kent and Brian Kim, already described preparation, detection and analysis, containment, eradication and
recovery, and post-incident activity as the incident response life cycle (§3, Figure 3-1;
[NIST CSRC: SP 800-61](https://csrc.nist.gov/pubs/sp/800/61/final)). Revision 2, in August 2012, by Paul
Cichonski, Thomas Millar, Tim Grance and Karen Scarfone, still used the same four phases
([NIST CSRC: SP 800-61 Rev. 2](https://csrc.nist.gov/pubs/sp/800/61/r2/final)).

</details>

NIST withdrew Revision 2 on 3 April 2025. Revision 3 explains why the old picture no longer fits: it
assumed incidents were fairly rare and usually handled within a day or two. Today recovery often takes
weeks or months, and a lesson should be shared as soon as it is found, not saved for a meeting at the
end.

The old circle fitted its time, Revision 3 says. When incidents were rare and narrow, it was realistic to
treat response as a separate set of activities done by a separate team, and to draw it as a loop that
starts again at preparation. Today Revision 3 calls incident response a critical part of cybersecurity
risk management, to be integrated across the organization's operations
([SP 800-61r3 §2.1](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf)). That is
the reason for the change of model, not just a change of names.

So Revision 3 maps incident response onto the six Functions of the NIST **Cybersecurity Framework (CSF)
2.0** instead. It is written as a CSF 2.0 "Community Profile": a set of CSF outcomes chosen for one shared
purpose, here incident response. Its model has three layers:

| Layer | CSF Functions | What happens there |
|---|---|---|
| Preparation (not part of the response itself) | Govern, Identify, Protect | policies, roles, asset lists, hardening, training, playbooks |
| Incident response | Detect, Respond, Recover | finding adverse events, handling the incident, restoring operations |
| Continuous improvement | the Improvement category of Identify (ID.IM) | lessons from every layer, fed back at once |

Revision 3's own table shows where each old phase went:

| Old phase (Rev. 2) | CSF 2.0 Functions (Rev. 3, Table 1) |
|---|---|
| Preparation | Govern, Identify (all categories), Protect |
| Detection and Analysis | Detect, Identify (Improvement) |
| Containment, Eradication and Recovery | Respond, Recover, Identify (Improvement) |
| Post-Incident Activity | Identify (Improvement) |

Notice that Improvement appears in three rows: in the new model, learning is not a last phase. NIST also
says plainly that an organization may use whichever life cycle model suits it best. The steps in this
module's labs are the same work under either name.

```show
title: The old four phases, placed on the CSF 2.0 Functions
text: Step through SP 800-61r3's Table 1, one old phase at a time, and see where each lands in Fig. 2's three levels.
simplifies: "Phase names are shortened from Table 1; the Functions' levels are from Fig. 2 and its text in §2.1. Each Function holds several categories, and real organizations do these things all the time, not one after another."
scene: {type: table, from: "NIST SP 800-61r3 (April 2025), §2.1, Fig. 2 and Table 1"}
tables:
  "Table 1: old phase → Functions":
    columns: [old phase (Rev. 2), "new: CSF 2.0 Functions"]
    rows: []
  "Fig. 2: the Functions":
    columns: [Function, level, takes old phase]
    rows:
      - [Govern (GV), "bottom: preparation", ""]
      - [Identify (ID), "bottom: preparation", ""]
      - [Protect (PR), "bottom: preparation", ""]
      - [Improvement (ID.IM), "middle: improvement", ""]
      - [Detect (DE), "top: incident response", ""]
      - [Respond (RS), "top: incident response", ""]
      - [Recover (RC), "top: incident response", ""]
simulate:
  - caption: "Preparation goes to Govern, Identify (all categories) and Protect: Fig. 2's bottom level. §2.1 says these are not part of the incident response itself, but broader risk management that supports it."
    tables:
      "Table 1: old phase → Functions": {set: [[Preparation, "GV, ID (all categories), PR"]]}
      "Fig. 2: the Functions": {set: [[Govern (GV), "bottom: preparation", Preparation], [Identify (ID), "bottom: preparation", Preparation], [Protect (PR), "bottom: preparation", Preparation]]}
    mark: {"Fig. 2: the Functions": {Govern (GV): info, Identify (ID): info, Protect (PR): info}}
  - caption: "Detection & Analysis goes to Detect, plus Identify's Improvement category: a detection that was missed or noisy becomes a lesson right away."
    tables:
      "Table 1: old phase → Functions": {set: [[Detection & Analysis, "DE, ID (Improvement)"]]}
      "Fig. 2: the Functions": {set: [[Detect (DE), "top: incident response", Detection & Analysis], [Improvement (ID.IM), "middle: improvement", "Detection & Analysis"]]}
    mark: {"Fig. 2: the Functions": {Detect (DE): warn, Improvement (ID.IM): ok}}
  - caption: "Containment, Eradication & Recovery is split over Respond and Recover, with Improvement again."
    tables:
      "Table 1: old phase → Functions": {set: [["Contain, Eradicate & Recover", "RS, RC, ID (Improvement)"]]}
      "Fig. 2: the Functions": {set: [[Respond (RS), "top: incident response", "Contain, Eradicate & Recover"], [Recover (RC), "top: incident response", "Contain, Eradicate & Recover"], [Improvement (ID.IM), "middle: improvement", "D&A, Contain/Eradicate/Recover"]]}
    mark: {"Fig. 2: the Functions": {Respond (RS): warn, Recover (RC): warn, Improvement (ID.IM): ok}}
  - caption: "Post-Incident Activity becomes Identify's Improvement category alone. Improvement appears in three of the four rows: in Rev. 3 learning is a level of its own, fed from every Function, not a last phase."
    tables:
      "Table 1: old phase → Functions": {set: [[Post-Incident Activity, "ID (Improvement)"]]}
      "Fig. 2: the Functions": {set: [[Improvement (ID.IM), "middle: improvement", "three of the four phases"]]}
    mark: {"Table 1: old phase → Functions": {Post-Incident Activity: ok}, "Fig. 2: the Functions": {Improvement (ID.IM): ok}}
```

### The Respond and Recover categories

CSF 2.0 (NIST CSWP 29) splits each Function into categories, each with a short identifier. These are the
ones an incident runs through, with the outcome NIST wrote for each and where you do it in this module:

| Category | CSF 2.0 outcome (paraphrased) | In the labs |
|---|---|---|
| RS.MA Incident Management | the plan is run once an incident is declared; reports are triaged and validated, categorized and prioritized, escalated as needed; recovery starts when its criteria are met | `soc-incident-scope`: severity from the playbook |
| RS.AN Incident Analysis | what happened and its root cause are found; actions are recorded; data is collected with its integrity and provenance preserved; the incident's size is estimated | `soc-incident-scope`, `soc-incident-evidence` |
| RS.CO Incident Response Reporting and Communication | stakeholders are notified; information is shared with the people designated | the record and the report |
| RS.MI Incident Mitigation | incidents are contained (RS.MI-01) and eradicated (RS.MI-02) | `soc-incident-contain`, `soc-incident-eradicate-recover` |
| RC.RP Incident Recovery Plan Execution | recovery actions are chosen and done; restored systems are checked; the end of recovery is declared on criteria | `soc-incident-eradicate-recover` |
| RC.CO Incident Recovery Communication | progress is told to the people designated; public updates use approved messages | the report |

```quiz
question: "A team holds its lessons-learned meeting only when an incident is closed. What does SP 800-61r3 suggest instead?"
choices:
  - text: "Feed each lesson back as soon as it is found, through Identify's Improvement category"
    correct: true
    why: "Revision 3 puts continuous improvement in the middle of the model, because recovery can take months and a lesson is most useful while it can still change the response."
  - text: "Skip the meeting: the CSF has no place for lessons learned"
    why: "It does: the Improvement category (ID.IM) of Identify, which three of the four old phases map to."
  - text: "Hold it before Detect, as part of Preparation"
    why: "Preparation uses the lessons, but SP 800-61r3 doesn't move the review to the start; it makes it continuous."
```

## People, severity and escalation

Incident response is a team sport. SP 800-61r3 lists the roles that take part, and only one of them is
the technical team:

| Role (SP 800-61r3 §2.2) | What they do |
|---|---|
| leadership | oversees the response, funds it, decides on high-impact actions such as shutting down a critical service |
| incident handlers | confirm the incident, collect and analyze evidence, limit the damage, find the root cause, restore operations; on staff, on contract (an outsourced Security Operations Center (SOC)) or called in when needed |
| technology professionals | the administrators, engineers and developers who know the systems |
| legal | checks plans against the law and privacy, advises when prosecution or lawsuits are possible |
| public affairs | talks to the media and the public when needed |
| human resources | involved when an employee may have caused the incident on purpose |
| physical security and facilities | doors, locked offices, attacks that mix physical and digital steps |
| asset owners | the people who own the system or data, who set recovery priorities and must be kept informed |

**Severity** decides how fast and how loud the response is. Every organization writes its own scale in
its incident response policy: SP 800-61r3 §2.3 lists "guidelines for prioritizing incidents, estimating
their severity" among a policy's key elements.

A severity row usually answers three questions: how much of the business is affected, how much control
the attacker has, and whether data has left. Then it says what happens next: who is called, how quickly
containment must be done, who must be told.

The labs use a small playbook table on `siem`. Its second row reads "one server under the attacker's
control: an administrator account used by the attacker, or an active command-and-control channel". When
the evidence matches a row, the severity isn't an opinion any more, and escalating (RS.MA-04) follows
from it.

```show
title: "From evidence to severity to who is called"
text: "Step through the playbook's severity check for srv1, and the escalation it leads to."
simplifies: "Two of a severity row's three questions; whether data has left is not needed for this row. Roles are a few of SP 800-61r3 §2.2's list."
scene: {type: table, from: "SP 800-61r3 §2.2 and §2.3; the labs' playbook table on siem, as quoted in this lesson"}
tables:
  "severity check, srv1":
    columns: [question, answer]
    rows: []
  "who acts":
    columns: [role, does now]
    rows: []
simulate:
  - caption: "A severity row asks how much of the business is affected. Here it is one server, srv1."
    tables: {"severity check, srv1": {set: [["how much is affected?", "one server: srv1"]]}}
  - caption: "It asks how much control the attacker has. The attacker logged in as deploy, an account that can run anything as root without a password, and a timer on srv1 calls out every 20 seconds: an active command-and-control (C2) channel."
    tables: {"severity check, srv1": {set: [["how much control?", "admin account, live C2"]]}}
    mark: {"severity check, srv1": {"how much control?": bad}}
  - caption: "That matches the playbook's second row: one server under the attacker's control. The severity is no longer an opinion: it is severity 2."
    tables: {"severity check, srv1": {set: [["severity", "2: playbook row two"]]}}
    mark: {"severity check, srv1": {severity: bad}}
  - caption: "Escalating follows from the row (RS.MA-04): call the incident manager. The incident handlers contain within 1 hour and keep the server running."
    tables: {"who acts": {set: [["incident handlers", "contain within 1 hour"]]}}
    mark: {"who acts": {"incident handlers": warn}}
  - caption: "Others take part too: leadership decides high-impact actions such as shutting down a critical service, and srv1's asset owners set recovery priorities and are kept informed."
    tables: {"who acts": {set: [["leadership", "decides high-impact steps"], ["asset owners", "set recovery priorities"]]}}
    mark: {"who acts": {leadership: info, "asset owners": info}}
```

## What a playbook holds

SP 800-61r3 recommends documented procedures for the most common incidents, and notes that many teams
write them as **playbooks**: actionable steps for a scenario. The Cybersecurity and Infrastructure
Security Agency (CISA) publishes example playbooks. A useful one is short, and holds:

- **the trigger**: which alerts or reports start it;
- **the severity table** and who to call for each row;
- **the steps**, each with what to check and what decision it leads to;
- **the constraints**: what not to do ("do not reboot"), and who may approve drastic steps;
- **the records** to keep: where the incident record lives, the evidence store, the custody log.

```mermaid
flowchart TD
  T[Trigger: SSH brute force, then silence] --> S{Successful login<br/>from the source?}
  S -- no --> L[Severity 4: close as an attempt]
  S -- yes --> A{Admin rights or<br/>outbound C2?}
  A -- yes --> H[Severity 2: call the incident manager]
  A -- no --> M[Severity 3: lock the account, investigate]
  H --> C[Contain within 1 hour, keep the server running]
```

## Containment: stop the damage, keep the evidence

**Containment** stops the incident from getting worse while you work on it (RS.MI-01). It is a choice
between several actions, and each one stops something, costs something and may destroy something. The
skill is choosing the one whose cost you can afford now.

Imagine `srv1` is calling an attacker's server every 20 seconds and the attacker still has an SSH
session open. The intruder's program that makes those calls is the **implant**, and each call home is a **beacon**.
These are the usual choices, from the gentlest:

| Action | Stops | Costs | Evidence |
|---|---|---|---|
| block the attacker's addresses at the firewall | the command-and-control (C2) channel and new logins from those addresses | almost nothing; but a new address gets past it | kept; the firewall's drop log adds evidence |
| isolate the server (quarantine) to the security team | everything except the analyst's access | the service is down while it lasts | kept: the server keeps running |
| disable the account, end its sessions | the attacker's foothold through that account | whatever legitimately used the account stops | the running processes of that account end: collect them first if they matter |
| power off | everything at once | the service, and every running process | **memory, connections and running programs are lost** |

Why does powering off come last? Request for Comments (RFC) 3227, the Internet Engineering Task Force's
guideline on collecting evidence, says not to shut a system down before collection is done: much
evidence lives only in memory, and an attacker may have changed the shutdown scripts to destroy evidence
(§2.2). NIST SP 800-86 adds that even a clean shutdown can make memory-resident malware disappear
(§5.2.2). CISA's guidance on forensic triage warns that premature containment "can destroy vital
evidence".

RFC 3227 §2.2 also warns that cutting a system off the network can set off a "deadman switch" that wipes
evidence. That is a reason to collect quickly once you isolate, not a reason to leave the attacker
connected.

```show
title: "Four ways to contain srv1, and what each breaks"
text: Step through the choices on a small network, gentlest first.
simplifies: One server, one attacker and one C2 server. Real containment often combines several of these, and a real attacker may react to each.
stage:
  nodes:
    mallory: {at: [40, 60], icon: "🕵", label: "attacker"}
    c2: {at: [40, 240], kind: server, label: "attacker's C2"}
    fw1: {at: [260, 150], kind: gateway, label: "firewall"}
    srv1: {at: [480, 60], kind: server, label: "web server"}
    siem: {at: [480, 240], kind: host, label: "analyst"}
  links:
    - mallory-fw1
    - c2-fw1
    - fw1-srv1
    - fw1-siem
tables:
  "srv1":
    columns: [what, state]
    rows:
      - [web site, up]
      - [C2 channel, open]
      - [attacker session, open]
      - [memory and processes, intact]
simulate:
  - caption: "Before anything: srv1 polls the attacker's C2 server every 20 seconds, and the attacker has an SSH session open."
    send:
      - {path: [srv1, fw1, c2], label: "poll", color: "#c92a2a"}
      - {path: [mallory, fw1, srv1], label: "SSH session", color: "#c92a2a", at: 1}
  - caption: "Block the C2 address at the firewall. The next poll is dropped there. The web site and the evidence on srv1 are untouched; the open SSH session is a different address and continues."
    send: [{path: [srv1, fw1, c2], label: "poll", color: "#c92a2a", drop: "C2 blocked"}]
    ports: {fw1:c2: {text: "C2 block", tone: bad}}
    tables: {"srv1": {set: [[C2 channel, blocked]]}}
  - caption: "Quarantine srv1: only the analyst may reach it. New connections from anyone else stop, and so does the web site. Connections already open may survive, if the rule lets established traffic through."
    send: [{path: [mallory, fw1, srv1], label: "new SSH", color: "#c92a2a", drop: "quarantine"}, {path: [siem, fw1, srv1], label: "analyst SSH", color: "#2b8a3e", at: 1}]
    ports: {fw1:srv1: {text: quarantine, tone: warn}}
    tables: {"srv1": {set: [[web site, down]]}}
  - caption: "Disable the account and end its sessions on srv1 itself. The attacker's open session closes. Its processes are gone too, so anything about them must be collected first."
    tables: {"srv1": {set: [[attacker session, closed]]}}
  - caption: "Power off would have done all of this at once, and also wiped memory, open connections and the running implant. In the end the gentle steps stopped the same damage and kept the server's memory and processes intact for evidence."
    tables: {"srv1": {set: [[memory and processes, "intact (not powered off)"]]}}
```

```quiz
question: "srv1 is beaconing to an attacker's server. Your manager says 'just pull the plug'. What is the strongest reason to block at the firewall first?"
choices:
  - text: "The block stops the beacon just as well, and keeps memory, connections and the running implant for evidence"
    correct: true
    why: "Containment's job is to stop the damage. Blocking the C2 address does that without destroying the volatile evidence, which powering off would lose for good (RFC 3227 §2.2)."
  - text: "Pulling the plug is illegal"
    why: "It isn't. It is sometimes the right call (a server wiping data right now), but it costs the evidence in memory."
  - text: "A firewall block also removes the malware"
    why: "No: the program and its timer are still on srv1 and keep trying. Removing them is eradication, a later step."
```

## Evidence: order of volatility, hashes and custody

Evidence answers three questions later: what happened, how sure are we, and can we prove it to someone
else? To be useful, RFC 3227 §2.4 says, it must be admissible, authentic (clearly tied to the incident),
complete, reliable (nothing in how it was collected casts doubt) and believable.

Collecting it is work, and reinstalling the system is easier. RFC 3227 was written for exactly that
temptation (the fold below).

<details class="deeper"><summary>Going deeper: the evidence guide and the hash standard</summary>

RFC 3227 was written by Dominique Brezinski and Tom Killalea and published in February 2002 as Best
Current Practice 55. Its introduction names the problem it was written for: reinstalling a system and
reverting it to a known state had become fast and easy, which made that "easy option" even more attractive,
while little had been done to make archiving evidence (the difficult option) easier. Done correctly, the RFC says,
collection is much more useful for finding the attacker and much more likely to be admissible
([RFC 3227 §1](https://www.rfc-editor.org/rfc/rfc3227.html#section-1)).

SHA-256 is part of SHA-2, which NIST published as a Federal Information Processing Standard (FIPS), FIPS
180-2, in August 2002.

</details>

### Collect what disappears first

Some evidence lasts milliseconds, some lasts years. **Order of volatility** means collecting the fastest
to vanish first. RFC 3227 §2.1 gives this order for a typical system:

1. registers and cache;
2. routing table, ARP cache, process table, kernel statistics, memory;
3. temporary file systems;
4. disk;
5. remote logging and monitoring data about the system;
6. physical configuration and network topology;
7. archival media.

NIST SP 800-86 §5.2.1.3 gives the order for an operating system's volatile data more finely: network
connections first (they time out), then login sessions, the contents of memory, running processes, open
files, network configuration, and the operating system's time.

An analogy: at a crime scene, footprints in snow are photographed before the furniture is moved, because
the snow melts. The analogy stops where computers differ: just looking at a running system changes it a
little (your own login is a new session), so every step is written down.

```show
title: "srv1's evidence, from first to vanish to last"
text: Step through what an analyst collects from srv1, in order of volatility. Each column is one item, with the time the custody log gave it.
simplifies: "Times (UTC) are custody.tsv's from a throwaway run of soc-incident-evidence's solution (Dec 21), which collects in three seconds; by hand it takes minutes. The five files on disk are one column. A lab container can't have its memory imaged, so the running program is hashed through /proc instead."
scene:
  type: lanes
  from: "throwaway run of soc-incident-evidence (Dec 21): custody.tsv on siem"
  lanes: [{srv1: "srv1: gone when"}, {siem: "siem: saved at"}]
  slots: [{c: "1 connections"}, {l: "2 login sessions"}, {x: "3 running program"}, {p: "4 processes"}, {f: "5 files on disk"}]
  items:
    - {id: sc, lane: srv1, at: c, text: "seconds later", hidden: true}
    - {id: vc, lane: siem, at: c, text: "11:03:48", hidden: true}
    - {id: sl, lane: srv1, at: l, text: "a logout", hidden: true}
    - {id: vl, lane: siem, at: l, text: "11:03:48", hidden: true}
    - {id: sx, lane: srv1, at: x, text: "the process ends", hidden: true}
    - {id: vx, lane: siem, at: x, text: "11:03:49", hidden: true}
    - {id: sp, lane: srv1, at: p, text: "a reboot", hidden: true}
    - {id: vp, lane: siem, at: p, text: "11:03:49", hidden: true}
    - {id: sf, lane: srv1, at: f, text: "deletion", hidden: true}
    - {id: vf, lane: siem, at: f, text: "11:03:50 to 11:03:51", hidden: true}
simulate:
  - caption: "First the network connections (ss -tanp): the implant's connection to its C2 server exists for seconds at a time."
    pins: {now: c}
    add: [sc, vc]
    mark: {sc: bad}
  - caption: "Then who is logged in (who, loginctl): sessions end when someone logs out or the account is disabled."
    pins: {now: l}
    add: [sl, vl]
    mark: {sl: warn}
  - caption: "Then the running implant itself: its program as the kernel runs it, hashed through /proc/PID/exe, and its command line."
    pins: {now: x}
    add: [sx, vx]
    mark: {sx: warn}
  - caption: "Then the full process list (ps), with start times and parents."
    pins: {now: p}
    add: [sp, vp]
  - caption: "Only now the files: the journal, the two unit files, the added key and the dropped program. They last until someone deletes them, so they come last, after the volatile picture is saved."
    pins: {now: f}
    add: [sf, vf]
    mark: {sf: muted, vf: ok}
```

### Prove nothing changed: hashes

A **hash** is a short fingerprint of a file's bytes. SHA-256 (from the Secure Hash Algorithm 2 family)
turns any file into 64 hexadecimal digits, and changing a single bit gives a completely different
result. SP 800-86 uses this to check that a copy is exact. A **manifest** is a list of every evidence
file with its hash, made when the evidence is collected; running `sha256sum -c` on it later proves each
file is still byte for byte what was collected.

This is the command you run in `soc-incident-evidence`, on the analyst's machine:

```text
sha256sum processes.txt connections.txt dbus-helper.bin > SHA256SUMS
sha256sum -c SHA256SUMS
```

| Part | Meaning |
|---|---|
| `sha256sum FILE...` | print one line per file: its SHA-256 hash, two spaces, its name |
| `> SHA256SUMS` | save those lines as the manifest |
| `-c SHA256SUMS` | check mode: read the manifest, hash each named file again, compare |

The output is one line per file, `processes.txt: OK`, or `FAILED` for a file that changed. A hash proves
integrity, not origin: anyone can re-hash a file they changed. That is why the manifest itself is
recorded and kept apart.

Why SHA-256, and not an older hash? RFC 3227's tool list from 2002 names sha1sum (§5). NIST has since
retired SHA-1: in December 2022 it said that more powerful computers can create fraudulent messages that
produce the same hash as the original, so-called collision attacks, and that SHA-1 should be phased out
by 31 December 2030 in favor of SHA-2 and SHA-3 ([NIST: NIST Retires
SHA-1](https://www.nist.gov/news-events/news/2022/12/nist-retires-sha-1-cryptographic-algorithm)).

A collision is exactly what a manifest must rule out: a changed file that still matches its line.
SHA-256 is part of SHA-2.

### Prove who handled it: chain of custody

The **chain of custody** answers "who had this, and when?" for every item, from the moment it was found.
RFC 3227 §4.1 says to document where, when and by whom the evidence was found and collected, where, when
and by whom it was handled or examined, who held it and how it was stored, and every hand-over. In the
lab this is one line per item in a custody log:

```text
item             collected_utc         collected_by  source  command
connections.txt  2026-12-18T04:44:47Z  analyst       srv1    ss -tanp
```

Times are written in Coordinated Universal Time (UTC) so that records from different machines and time
zones line up. RFC 3227 §3.2 also asks you to note the system clock's drift and the people present.

```quiz
question: "You collected srv1's journal first and its network connections ten minutes later. What did the order cost you?"
choices:
  - text: "The connections that existed at the start may be gone, so the list shows a later moment than the rest"
    correct: true
    why: "Connections time out or close within seconds; the journal lasts until someone deletes it. Volatile first means the fast-changing picture is caught before it changes (SP 800-86 §5.2.1.3)."
  - text: "Nothing: the journal records every connection"
    why: "The journal records what programs log. Most connections are never logged; only the kernel's live table shows them."
  - text: "The journal's hash is now invalid"
    why: "Collecting other items doesn't change an already collected file; the hash would still match."
```

## Eradicate, recover, and watch

**Eradication** (RS.MI-02) removes every foothold the attacker left: programs, scheduled tasks, added
keys and accounts, changed settings. The evidence is the shopping list: every item found in the journal
and the collected files must be accounted for. Missing one, a second timer or a second key, means the
attacker walks back in after you announce the all-clear.

Eradication also closes the **way in**, the root cause. On `srv1` that is three things together: a
guessable password, SSH accepting passwords from anywhere, and an account that can run anything as root
without a password. Changing the password alone fixes only the first.

**Recovery** (RC.RP) brings the service back in steps, checking each: the restored system's integrity is
verified (RC.RP-05), and the end of recovery is declared against criteria (RC.RP-06). "Watch for
recurrence" is part of it: in the labs, the firewall's drop counter for the C2 address must stand still
after eradication, which shows nothing on `srv1` is trying to call out any more.

```show
title: "Eradicate every foothold, close the way in, then watch"
text: "Step through srv1's list, from what the evidence found to the end of recovery."
simplifies: "The footholds are the items soc-incident-evidence collects; how each is removed is soc-incident-eradicate-recover's work and is not shown."
scene: {type: table, from: "this lesson: the evidence from srv1, RS.MI-02 and RC.RP-05/06 (CSF 2.0)"}
tables:
  "srv1":
    columns: [item, kind, state]
    rows:
      - [dropped program, foothold, found]
      - [two unit files, foothold, found]
      - [added SSH key, foothold, found]
      - [guessable password, way in, open]
      - [SSH passwords from anywhere, way in, open]
      - [root with no password, way in, open]
start:
  mark: {"srv1": {dropped program: bad, two unit files: bad, added SSH key: bad, guessable password: warn, SSH passwords from anywhere: warn, root with no password: warn}}
simulate:
  - caption: "The evidence is the shopping list. Every foothold it found on srv1 must be accounted for: the dropped program, the two unit files and the added key."
  - caption: "Eradication (RS.MI-02) removes each one. Missing one, a second timer or a second key, means the attacker walks back in after the all-clear."
    tables: {"srv1": {set: [[dropped program, foothold, removed], [two unit files, foothold, removed], [added SSH key, foothold, removed]]}}
    mark: {"srv1": {dropped program: ok, two unit files: ok, added SSH key: ok}}
  - caption: "Then close the way in, the root cause. It is three things together; changing the password alone fixes only the first."
    tables: {"srv1": {set: [[guessable password, way in, closed], [SSH passwords from anywhere, way in, closed], [root with no password, way in, closed]]}}
    mark: {"srv1": {guessable password: ok, SSH passwords from anywhere: ok, root with no password: ok}}
  - caption: "Recovery (RC.RP) brings the service back in steps, and the restored system's integrity is checked (RC.RP-05)."
    tables: {"srv1": {set: [[the service, recovery, "back, checked"]]}}
    mark: {"srv1": {the service: ok}}
  - caption: "Watch for recurrence: the firewall's drop counter for the C2 address must stand still, showing nothing on srv1 calls out any more. Then the end of recovery is declared against its criteria (RC.RP-06)."
    tables: {"srv1": {set: [[C2 drop counter, watch, stands still]]}}
    mark: {"srv1": {C2 drop counter: ok}}
```

## Communicate, report, learn

Throughout, people must be told the right things (RS.CO, RC.CO): the asset owner, leadership, sometimes
legal, regulators or the public, each with what they need and nothing more. The **incident record** is
the working file: facts with their times and sources, kept as the response goes. RS.AN-06 asks that
actions performed during an investigation are recorded and the records' integrity preserved.

The **post-incident report** is written at the end of each incident. It usually holds:

- a **timeline**: each event with its time and the source that shows it;
- the **root cause**, distinct from the symptoms;
- **what worked** and **what didn't**;
- **actions**, each with an owner and a due date, so it gets done.

The best actions turn a gap into a detection or a control. If no alert fired when the attacker installed
a timer, the action is a rule that does, and a test that proves it fires: that is Identify's Improvement
category (ID.IM) at work, feeding preparation for the next incident.

```quiz
question: "The report's action list says 'Improve SSH security'. Why is that a weak action?"
choices:
  - text: "It has no owner, no date and no testable end state, so nobody can tell when it's done"
    correct: true
    why: "An action is useful when someone owns it and you can check it: 'sshd on srv1 takes keys only (sshd -T), owner platform team, due 15 January'."
  - text: "SSH security can't be improved"
    why: "It can: key-only logins, an AllowGroups list and no passwordless sudo all close this incident's way in."
  - text: "Actions belong in the incident record, not the report"
    why: "The record holds the facts during the response; the report's actions are what changes afterwards."
```

```show
title: "What gets told, written and learned"
text: "Step through the records an incident leaves, from the first message to the action that improves the next response."
simplifies: "The parts this lesson names, in a few words each; the report's own text is written in soc-incident-lessons."
scene:
  type: tree
  from: "this lesson: CSF 2.0 RS.CO, RC.CO, RS.AN-06 and ID.IM; the labs' post-incident report"
  nodes:
    - {id: tell, label: "telling people"}
    - {id: t1, parent: tell, label: "asset owner, leadership", hidden: true}
    - {id: t2, parent: tell, label: "sometimes legal, public", hidden: true}
    - {id: rec, label: "the incident record", hidden: true}
    - {id: r1, parent: rec, label: "facts, times, sources", hidden: true}
    - {id: r2, parent: rec, label: "actions recorded", hidden: true}
    - {id: rep, label: "post-incident report", hidden: true}
    - {id: e1, parent: rep, label: "a timeline", hidden: true}
    - {id: e2, parent: rep, label: "the root cause", hidden: true}
    - {id: e3, parent: rep, label: "what worked, what didn't", hidden: true}
    - {id: e4, parent: rep, label: "actions: owner, due date", hidden: true}
    - {id: gap, label: "a gap, made a control", hidden: true}
    - {id: g1, parent: gap, label: "a rule that fires", hidden: true}
    - {id: g2, parent: gap, label: "a test that proves it", hidden: true}
simulate:
  - caption: "Throughout the response, people are told the right things (RS.CO, RC.CO): each gets what they need and nothing more."
    add: [t1, t2]
    mark: {tell: {text: "RS.CO, RC.CO", tone: info}}
  - caption: "The incident record is the working file: facts with their times and sources, kept as the response goes. RS.AN-06 asks that actions are recorded and the records' integrity preserved."
    add: [rec, r1, r2]
    mark: {r2: {text: "RS.AN-06", tone: info}}
  - caption: "At the end, the post-incident report: a timeline with each event's time and source, and the root cause, kept apart from the symptoms."
    add: [rep, e1, e2]
  - caption: "It says what worked and what didn't, and lists actions. Each action has an owner and a due date, so it gets done."
    add: [e3, e4]
    mark: {e4: {text: "testable end", tone: ok}}
  - caption: "The best actions turn a gap into a control. If no alert fired when the attacker installed a timer, the action is a rule that does and a test that proves it fires: Improvement (ID.IM), feeding the next incident's preparation."
    add: [gap, g1, g2]
    mark: {gap: {text: "ID.IM", tone: ok}}
```

## Summary

- An incident is an occurrence that puts confidentiality, integrity or availability at risk without
  lawful authority, or that breaks law or policy. A successful login by an outsider crosses that line,
  and failed guesses alone don't.
- SP 800-61 Revision 3 places incident response on the six Functions of the Cybersecurity Framework.
  Learning is continuous there, not a last phase.
- Severity comes from a written table: when the evidence matches a row, the severity and the escalation
  follow from it.
- Containment is a choice between actions. Weigh what each one stops, what it costs and what evidence it
  destroys, and leave powering off for last.
- Collect evidence in order of volatility: what disappears first is collected first.
- A hash manifest proves that a file hasn't changed, and a chain of custody records who had it and when.
  You need both.
- Eradication removes every foothold and closes the way in, and recovery ends when its criteria are met,
  after a watch for recurrence.
- A post-incident report ends in actions with an owner, a due date and an end state someone can test.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Adverse event | An event with a bad consequence, whatever the cause | Events, alerts and incidents |
| Incident | An occurrence that puts information or a system at risk without lawful authority, or breaks law or policy | Events, alerts and incidents |
| Severity | How fast and how loud the response must be, read from the organization's own scale | People, severity and escalation |
| Playbook | Actionable steps for one scenario, with its trigger, severity table, constraints and records | What a playbook holds |
| Containment | Stopping the incident from getting worse while you work on it | Containment: stop the damage, keep the evidence |
| Order of volatility | Collecting the evidence that vanishes fastest first | Evidence: order of volatility, hashes and custody |
| Hash | A short fingerprint of a file's bytes | Evidence: order of volatility, hashes and custody |
| Manifest | A list of every evidence file with its hash, made at collection | Evidence: order of volatility, hashes and custody |
| Chain of custody | The record of who had each item, and when | Evidence: order of volatility, hashes and custody |
| Eradication | Removing every foothold the attacker left, and closing the way in | Eradicate, recover, and watch |
| Recovery | Bringing the service back in steps, checking each | Eradicate, recover, and watch |
| Post-incident report | Timeline, root cause, what worked, what didn't, and actions | Communicate, report, learn |

## Check your understanding

1. A colleague says "it was only an alert, nothing happened". Which facts would you look for to decide
   whether it was an incident?
2. A playbook from 2015 has the four phases of SP 800-61 Revision 2. How would you map each of its
   sections onto the CSF 2.0 Functions, and where would you add continuous improvement?
3. A server is sending data out right now, and the firewall can't block the destination. Which
   containment step do you choose, and what evidence do you collect first?
4. Your evidence folder has a manifest but no custody log. What could someone challenge, and what would
   the log have answered?
5. After eradication, what would you watch, and for how long, before declaring recovery?

## Where you'll see this

- `soc-incident-scope`: the escalated alert becomes an incident record, with severity from the playbook.
- `soc-incident-contain`: a C2 block, a quarantine and a locked account, without a reboot.
- `soc-incident-evidence`: volatile items first, a SHA-256 manifest and a custody log.
- `soc-incident-eradicate-recover`: every foothold removed, the way in closed, the service back.
- `soc-incident-lessons`: the post-incident report and a new detection rule for the gap.

## Reference

- Mark W. Eichin and Jon A. Rochlis, ["With Microscope and Tweezers: An Analysis of the Internet Virus of November 1988"](https://web.mit.edu/eichin/www/virus/main.html), MIT, February 1989 (IEEE Symposium on Security and Privacy, 1989): the timeline of 2 and 3 November (§3.1, §3.2.3, §3.4.1), the informal response by phone, email and mailing lists, mail shut off and delayed, whom to call (§2.1.5, §4.1) (Introduction, and the card in the process at a glance)
- [RFC 1135, The Helminthiasis of the Internet](https://www.rfc-editor.org/rfc/rfc1135.html), December 1989: the worm unleashed the evening of 2 November 1988 on Berkeley UNIX systems (Introduction)
- [SEI, Fostering Growth in Professional Cyber Incident Management](https://www.sei.cmu.edu/history-of-innovation/fostering-growth-in-professional-cyber-incident-management/): DARPA asking the SEI to set up a computer emergency response team after the worm, the CERT/CC as a neutral third party (Introduction)
- [NIST SP 800-61 Rev. 3, Incident Response Recommendations and Considerations for Cybersecurity Risk Management: A CSF 2.0 Community Profile (April 2025)](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf): definitions of event, adverse event and incident (§1); why the old life cycle no longer fits, why a separate team in a circle was realistic then, incident response as part of risk management today, the CSF-based model and Table 1 (§2.1, Figures 1 and 2); roles (§2.2); policy elements and playbooks (§2.3)
- [NIST SP 800-61 Rev. 2 landing page](https://csrc.nist.gov/pubs/sp/800/61/r2/final): withdrawn on 3 April 2025; the four-phase life cycle; published August 2012 by Paul Cichonski, Thomas Millar, Tim Grance and Karen Scarfone
- [NIST SP 800-61, Computer Security Incident Handling Guide (January 2004)](https://csrc.nist.gov/pubs/sp/800/61/final),
  Tim Grance, Karen Kent and Brian Kim
  ([PDF](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-61.pdf)): the four phases
  and the life cycle figure already in the first edition (§3, Figure 3-1) (four phases, going deeper)
- [FIRST, History](https://www.first.org/about/history): the uncoordinated reaction to the 1988 worm,
  the Department of Energy's Computer Incident Advisory Capability (CIAC), the October 1989 "Wank worm",
  FIRST formed in 1990 (Introduction); [FIRST, CVSS v1](https://www.first.org/cvss/v1/) and [FIRST,
  EPSS](https://www.first.org/epss/): FIRST as custodian of CVSS, and EPSS maintained by a FIRST special
  interest group
- [NIST CSWP 29, The NIST Cybersecurity Framework (CSF) 2.0 (February 2024)](https://nvlpubs.nist.gov/nistpubs/CSWP/NIST.CSWP.29.pdf): the Functions, the Improvement category ID.IM, and the RS.MA, RS.AN, RS.CO, RS.MI, RC.RP and RC.CO categories and outcomes (Appendix A)
- [RFC 3227 (BCP 55), Guidelines for Evidence Collection and Archiving](https://www.rfc-editor.org/rfc/rfc3227.html), D. Brezinski and T. Killalea, February 2002: the problem it was written for, reinstalling as the easy option (§1); sha1sum in the tool list (§5); order of volatility (§2.1), things to avoid including shutdown and deadman switches (§2.2), legal properties of evidence (§2.4), collection steps (§3.2), chain of custody (§4.1)
- [NIST SP 800-86, Guide to Integrating Forensic Techniques into Incident Response (August 2006)](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-86.pdf): the four-phase forensic process (§3), message digests to verify copies (§4), the order of volatile operating system data (§5.2.1.3), the effect of shutdown (§5.2.2)
- [CISA BOD 26-04 Implementation Guidance](https://www.cisa.gov/news-events/directives/bod-26-04-implementation-guidance-prioritizing-security-updates-based-risk): forensic triage steps; "premature containment can destroy vital evidence"
- [CISA Cybersecurity Incident & Vulnerability Response Playbooks](https://www.cisa.gov/resources-tools/resources/federal-government-cybersecurity-incident-and-vulnerability-response-playbooks): example playbooks
- [FIPS 180-4, Secure Hash Standard](https://csrc.nist.gov/pubs/fips/180-4/upd1/final): SHA-256
- [FIPS 180-2, Secure Hash Standard (August 2002)](https://csrc.nist.gov/pubs/fips/180-2/final): the standard that specified SHA-256 alongside SHA-1, SHA-384 and SHA-512 (hashes)
- [NIST, NIST Retires SHA-1 Cryptographic Algorithm (15 December 2022)](https://www.nist.gov/news-events/news/2022/12/nist-retires-sha-1-cryptographic-algorithm):
  collision attacks, phase-out by 31 December 2030, move to SHA-2 and SHA-3 (hashes)
