# Incident response as a process

An alert says "something may be wrong". An incident says "something is wrong, and we must act". Between
the two is a decision, and after it comes a lot of work that must be done in the right order: find out
how far the attacker got, stop the damage without destroying the proof, remove every foothold, bring the
service back, and learn from it. This lesson is about that order, and about why it is the order it is.

The labs that follow, `soc-incident-scope` to `soc-incident-lessons`, run one real intrusion through
every step on a small network. This lesson gives you the map first.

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
information or a system at risk without lawful authority, or that breaks the law or the organisation's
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

## From four phases to the CSF Functions

For almost twenty years, incident response was taught as a cycle of four phases from SP 800-61's second
revision: **Preparation**; **Detection and Analysis**; **Containment, Eradication and Recovery**; and
**Post-Incident Activity**. Many playbooks and job descriptions still use those names, so you will meet
them.

NIST withdrew Revision 2 on 3 April 2025. Revision 3 explains why the old picture no longer fits: it
assumed incidents were fairly rare and usually handled within a day or two. Today recovery often takes
weeks or months, and a lesson should be shared as soon as it is found, not saved for a meeting at the
end.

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
says plainly that an organisation may use whichever life cycle model suits it best. The steps in this
module's labs are the same work under either name.

```show
title: The old four phases, placed on the CSF 2.0 Functions
text: Step through SP 800-61r3's Table 1, one old phase at a time.
simplifies: Only the mapping is shown. Each CSF Function holds several categories, and real organisations do these things all the time, not one after another.
stage:
  nodes:
    gv: {at: [60, 40], icon: "🏛", label: "Govern"}
    id: {at: [260, 40], icon: "🗂", label: "Identify"}
    pr: {at: [460, 40], icon: "🛡", label: "Protect"}
    de: {at: [60, 240], icon: "🔍", label: "Detect"}
    rs: {at: [260, 240], icon: "🚒", label: "Respond"}
    rc: {at: [460, 240], icon: "🔧", label: "Recover"}
  links:
    - gv-id
    - id-pr
    - de-rs
    - rs-rc
    - id-de
    - id-rs
tables:
  "Old phase → CSF 2.0":
    columns: [old phase, where it went]
    rows: []
simulate:
  - caption: "Preparation becomes the bottom layer: Govern (policy, roles), Identify (all of it, including knowing your assets) and Protect (hardening). NIST says this layer is not part of the response itself, but the response depends on it."
    tables: {"Old phase → CSF 2.0": {set: [[Preparation, "Govern, Identify, Protect"]]}}
    ports: {gv:id: {text: prepare, tone: info}, id:gv: {text: prepare, tone: info}, pr:id: {text: prepare, tone: info}}
  - caption: "Detection and Analysis becomes Detect, plus Identify's Improvement category: each detection that was missed or noisy becomes a fix right away."
    tables: {"Old phase → CSF 2.0": {set: [["Detection and Analysis", "Detect + ID.IM"]]}}
    send: [{from: de, to: id, label: "lesson", color: "#2b8a3e"}]
  - caption: "Containment, Eradication and Recovery is split in two Functions: Respond (contain, eradicate, analyse, communicate) and Recover (restore and tell people), with Improvement again."
    tables: {"Old phase → CSF 2.0": {set: [["Contain, Eradicate, Recover", "Respond, Recover + ID.IM"]]}}
    send: [{from: rs, to: rc, label: "hand over", color: "#1c7ed6"}, {from: rs, to: id, label: "lesson", color: "#2b8a3e", at: 1}]
  - caption: "Post-Incident Activity becomes Improvement alone. In the end, every Function both sends and receives lessons, instead of one meeting at the end of the cycle."
    tables: {"Old phase → CSF 2.0": {set: [["Post-Incident Activity", "Identify (Improvement)"]]}}
    send: [{from: rc, to: rs, label: "lesson", color: "#2b8a3e"}]
```

### The Respond and Recover categories

CSF 2.0 (NIST CSWP 29) splits each Function into categories, each with a short identifier. These are the
ones an incident runs through, with the outcome NIST wrote for each and where you do it in this module:

| Category | CSF 2.0 outcome (paraphrased) | In the labs |
|---|---|---|
| RS.MA Incident Management | the plan is run once an incident is declared; reports are triaged and validated, categorised and prioritised, escalated as needed; recovery starts when its criteria are met | `soc-incident-scope`: severity from the playbook |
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
| incident handlers | confirm the incident, collect and analyse evidence, limit the damage, find the root cause, restore operations; on staff, on contract (an outsourced Security Operations Center (SOC)) or called in when needed |
| technology professionals | the administrators, engineers and developers who know the systems |
| legal | checks plans against the law and privacy, advises when prosecution or lawsuits are possible |
| public affairs | talks to the media and the public when needed |
| human resources | involved when an employee may have caused the incident on purpose |
| physical security and facilities | doors, locked offices, attacks that mix physical and digital steps |
| asset owners | the people who own the system or data, who set recovery priorities and must be kept informed |

**Severity** decides how fast and how loud the response is. Every organisation writes its own scale in
its incident response policy: SP 800-61r3 §2.3 lists "guidelines for prioritizing incidents, estimating
their severity" among a policy's key elements. A severity row usually answers three questions: how much
of the business is affected, how much control the attacker has, and whether data has left. Then it says
what happens next: who is called, how quickly containment must be done, who must be told.

The labs use a small playbook table on `siem`. Its second row reads "one server under the attacker's
control: an administrator account used by the attacker, or an active command-and-control channel". When
the evidence matches a row, the severity isn't an opinion any more, and escalating (RS.MA-04) follows
from it.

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
session open. These are the usual choices, from the gentlest:

| Action | Stops | Costs | Evidence |
|---|---|---|---|
| block the attacker's addresses at the firewall | the command-and-control (C2) channel and new logins from those addresses | almost nothing; but a new address gets past it | kept; the firewall's drop log adds evidence |
| isolate the server (quarantine) to the security team | everything except the analyst's access | the service is down while it lasts | kept: the server keeps running |
| disable the account, end its sessions | the attacker's foothold through that account | whatever legitimately used the account stops | the running processes of that account end: collect them first if they matter |
| power off | everything at once | the service, and every running process | **memory, connections and running programs are lost** |

Why does powering off come last? RFC 3227, the Internet Engineering Task Force's guideline on collecting
evidence, says not to shut a system down before collection is done: much evidence lives only in memory,
and an attacker may have changed the shutdown scripts to destroy evidence (§2.2). NIST SP 800-86 adds that
even a clean shutdown can make memory-resident malware disappear (§5.2.2). CISA's guidance on forensic
triage warns that premature containment "can destroy vital evidence".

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
text: Step through what an analyst collects from srv1, in order of volatility.
simplifies: The items from soc-incident-evidence, grouped. A lab container can't have its memory imaged, so the running program is hashed through /proc instead.
stage:
  nodes:
    srv1: {at: [60, 150], kind: server, label: "srv1 (running)"}
    siem: {at: [460, 150], kind: host, label: "siem: evidence store"}
  links:
    - {srv1-siem: SSH}
tables:
  "Collected":
    columns: [order, item, lost when]
    rows: []
simulate:
  - caption: "First the network connections: the implant's connection to its C2 server exists for seconds at a time."
    send: [{from: srv1, to: siem, label: "ss -tanp"}]
    tables: {"Collected": {set: [["1", connections, seconds later]]}}
  - caption: "Then who is logged in: sessions end when someone logs out or the account is disabled."
    send: [{from: srv1, to: siem, label: "who, loginctl"}]
    tables: {"Collected": {set: [["2", login sessions, logout]]}}
  - caption: "Then the running implant itself: its program as the kernel runs it, hashed, and its command line."
    send: [{from: srv1, to: siem, label: "/proc/PID/exe"}]
    tables: {"Collected": {set: [["3", running program, process ends]]}}
  - caption: "Then the full process list, with start times and parents."
    send: [{from: srv1, to: siem, label: "ps"}]
    tables: {"Collected": {set: [["4", processes, reboot]]}}
  - caption: "Only now the files: the journal, the unit files, the added key and the dropped program. They last until someone deletes them, so they come last, and the volatile picture above is saved."
    send: [{from: srv1, to: siem, label: "journal, files"}]
    tables: {"Collected": {set: [["5", files on disk, deletion]]}}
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

- [NIST SP 800-61 Rev. 3, Incident Response Recommendations and Considerations for Cybersecurity Risk Management: A CSF 2.0 Community Profile (April 2025)](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf): definitions of event, adverse event and incident (§1); why the old life cycle no longer fits, the CSF-based model and Table 1 (§2.1, Figures 1 and 2); roles (§2.2); policy elements and playbooks (§2.3)
- [NIST SP 800-61 Rev. 2 landing page](https://csrc.nist.gov/pubs/sp/800/61/r2/final): withdrawn on 3 April 2025; the four-phase life cycle
- [NIST CSWP 29, The NIST Cybersecurity Framework (CSF) 2.0 (February 2024)](https://nvlpubs.nist.gov/nistpubs/CSWP/NIST.CSWP.29.pdf): the Functions, the Improvement category ID.IM, and the RS.MA, RS.AN, RS.CO, RS.MI, RC.RP and RC.CO categories and outcomes (Appendix A)
- [RFC 3227 (BCP 55), Guidelines for Evidence Collection and Archiving](https://www.rfc-editor.org/rfc/rfc3227): order of volatility (§2.1), things to avoid including shutdown and deadman switches (§2.2), legal properties of evidence (§2.4), collection steps (§3.2), chain of custody (§4.1)
- [NIST SP 800-86, Guide to Integrating Forensic Techniques into Incident Response (August 2006)](https://nvlpubs.nist.gov/nistpubs/Legacy/SP/nistspecialpublication800-86.pdf): the four-phase forensic process (§3), message digests to verify copies (§4), the order of volatile operating system data (§5.2.1.3), the effect of shutdown (§5.2.2)
- [CISA BOD 26-04 Implementation Guidance](https://www.cisa.gov/news-events/directives/bod-26-04-implementation-guidance-prioritizing-security-updates-based-risk): forensic triage steps; "premature containment can destroy vital evidence"
- [CISA Cybersecurity Incident & Vulnerability Response Playbooks](https://www.cisa.gov/resources-tools/resources/federal-government-cybersecurity-incident-and-vulnerability-response-playbooks): example playbooks
- [FIPS 180-4, Secure Hash Standard](https://csrc.nist.gov/pubs/fips/180-4/upd1/final): SHA-256
