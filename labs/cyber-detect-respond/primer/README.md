# What a security operations analyst does

## Introduction

**The problem.** Picture a small company: one web server facing the internet, a firewall in front of it, and an intrusion detection system (IDS) listening to a copy of the traffic. Every one of these devices writes a log line whenever something happens. Thousands of lines a day, most of them dull. Somewhere in those lines, now and then, is a sign that someone is breaking in.

**Who solves it.** A **security operations center (SOC)** is the team whose job is to find those signs and act on them. The people on it are **security operations analysts**. Their working day is a loop: a machine raises an alert, an analyst decides what it means, and either closes it with a reason or hands it on as an incident. This module teaches that loop on a lab network, from the log lines up.

**Where it came from.** In August 1986, at Lawrence Berkeley Laboratory in California, a computer's accounting program reported an error: a new account had appeared with no billing address behind it. Clifford Stoll, at the lab, followed it up and found an intruder. He told the story in "Stalking the Wily Hacker", a paper in the Association for Computing Machinery's magazine, May 1988.

Instead of locking the intruder out at once, the team watched. They attached printers and recorders to every incoming line and printed the traffic, set alarms that paged an operator when a stolen account name appeared, and kept a logbook. The monitors sat outside the computers being watched, where the intruder was unlikely to notice them. That mattered: whenever he could, he disabled accounting and audit trails to leave no trace. Over ten months they watched him try about 450 computers and get into more than 30.

Stoll's paper notes that only five sites, 1 to 2 percent, contacted the lab when they detected an attempted break-in. Among the paper's lessons: protect the audit trails, record failed logins, and watch with monitors and alarms. **In short: keep logs where an intruder can't erase them, let rules raise alarms, and have someone whose job is to read them.** That is the separate log server of `security-detection-central-logging`, the rules of a security information and event management (SIEM) system and the analyst's queue in this module. The first section below steps through the lab's watch as a card.

Watching instead of locking out is a trade-off, and today's guide still names it. The incident response guide of the National Institute of Standards and Technology (NIST), Special Publication (SP) 800-61 Rev. 3, notes that some teams lead an attacker into a sandbox to watch and gather evidence, and warns that this delays containment, that the attacker may reach further meanwhile, and that the legal department should be consulted first ([SP 800-61r3 §3.2, Table 3, RS.MI](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf)). Stoll's team took the watching side of that trade; this module contains first.

The products came later. IBM describes the first SIEM platforms as log management tools that combined both functions: real-time monitoring and analysis of security events, plus tracking and logging of security data for compliance or auditing. Gartner coined the term SIEM for that combination in 2005 ([IBM: What is SIEM?](https://www.ibm.com/think/topics/siem); [TechTarget: history of SIEM](https://www.techtarget.com/cybersecurity/tip/The-history-evolution-and-current-state-of-SIEM)).

**Where it's used today.** Governments now write guidance for this work. In May 2025 the US Cybersecurity and Infrastructure Security Agency (CISA), with the Australian Signals Directorate's Australian Cyber Security Centre and other partners, released guidance for organizations procuring SIEM platforms and security orchestration, automation and response platforms, whose purpose it gives as visibility into network activities for swift detection of and response to threats ([CISA, May 2025 guidance](https://www.cisa.gov/resources-tools/resources/guidance-siem-and-soar-implementation)). NIST's SP 800-61 Rev. 3, from April 2025, builds incident response on the same Detect, Respond and Recover work this module follows.

**Where this lesson fits.** This is the first lesson of the Detect and respond module, and the one that tells the story above. Three rules run through the whole module: keep logs where an intruder can't erase them, let rules raise the alarms, and make reading them someone's job. The next lesson, `soc-reading-correlation`, joins logs from many places; then the `soc-triage`, `soc-incident` and `soc-vuln` series put the loop to work, and `soc-troubleshooting` ends the module.

## Before you start

- `security-detection-mirroring` and `security-detection-central-logging` (security): an intrusion detection system (IDS) on a mirrored port, and logs sent to one collector. This module builds on both.
- `compliance-primer` (cyber-compliance) introduced the Cybersecurity Framework of the National Institute of Standards and Technology (NIST). This lesson only needs the three Functions it names below.
- Basics assumed throughout: addresses and ports, what a firewall does, and logging in to a server over Secure Shell (SSH).

## The SIEM, and the analyst's loop

The tool that collects the lines and raises the alerts is a **security information and event management (SIEM)** system. In this module it is a small open-source stack on a node called `siem`: Loki stores the lines, its ruler turns queries into alerts, Alertmanager holds the alert queue and Grafana shows it all in a browser. Large teams buy bigger products, but the ideas are the same.

The name joins two older kinds of product, security information management (SIM) and security event management (SEM). Both halves are in this module: Loki keeps and searches the lines, and the ruler and Alertmanager watch them as they arrive.

```show
title: The analyst's loop, from log line to decision
text: "Step through one log line on its way through the siem node's stack, to the moment an analyst decides."
simplifies: "One line and one alert; a real day has thousands of lines from fw1, ids and srv1, and most of them never raise an alert."
scene:
  type: lanes
  from: "this lesson: the siem node's stack in soc-triage (Loki, its ruler, Alertmanager, Grafana)"
  lanes: [{line: "one log line"}]
  slots: [{dev: "a device"}, {loki: "Loki"}, {ruler: "the ruler"}, {am: "Alertmanager"}, {who: "the analyst"}]
simulate:
  - caption: "Something happens on the network, and a device writes a log line about it: the firewall, the IDS or the web server. Most lines like it are dull."
    pins: {now: dev}
    mark: {line.dev: {text: "writes a line", tone: info}}
  - caption: "The line is sent to siem, where Loki stores it with every other line."
    pins: {now: loki}
    mark: {line.loki: {text: "stored", tone: info}}
  - caption: "Loki's ruler runs its queries over the stored lines. When one matches, the ruler raises an alert: a machine's claim that this might be an attack."
    pins: {now: ruler}
    mark: {line.ruler: {text: "alert raised", tone: warn}}
  - caption: "Alertmanager holds the alert in the queue, and Grafana shows the queue in a browser."
    pins: {now: am}
    mark: {line.am: {text: "in the queue", tone: warn}}
  - caption: "An analyst decides what the alert means: close it with a written reason, or hand it on as an incident. Then the loop starts again with the next alert."
    pins: {now: who}
    mark: {line.who: {text: "close or hand on", tone: ok}}
```

The three rules from the Introduction came from one watch. Step through how one odd log entry at the lab became ten months of monitoring:

```show
title: An accounting error that started a watch
text: Step through how one odd log entry at the lab became ten months of monitoring.
simplifies: "The trace across networks, the people involved and the intruder's methods are left out; numbers are the paper's own."
stage:
  nodes:
    lines: {at: [40, 130], kind: cloud, label: incoming lines}
    tap: {at: [280, 130], icon: "🖨", label: printers and recorders}
    lab: {at: [540, 130], kind: server, label: a lab computer}
    others: {at: [800, 130], kind: cloud, label: other sites}
    ops: {at: [410, 320], kind: operator, label: operator}
  links: [lines-tap, tap-lab, lab-others, tap-ops, lab-ops]
tables:
  "what the lab saw, and did":
    columns: [step, what happened, the defense it shows]
    rows: []
simulate:
  - caption: "August 1986: one of the lab's computers reports an accounting error. A new account has no billing address behind it (Stoll, CACM 1988)."
    send: [{from: lab, to: ops, label: accounting error, color: "#e8590c"}]
    ports: {lab:ops: {text: no billing addr, tone: warn}}
    tables: {"what the lab saw, and did": {set: [["1. notice", "accounting error, new account", "an odd log line, read"]]}}
  - caption: "The team attaches printers and recorders to every incoming line, outside the computers, and prints the traffic (Stoll, CACM 1988)."
    send: [{path: [lines, tap, lab], label: incoming session}]
    ports: {lab:ops: null, tap:lines: {text: printed, tone: ok}}
    tables: {"what the lab saw, and did": {set: [["2. record", "printers on incoming lines", "logs the intruder can't reach"]]}}
  - caption: "Alarms watch the incoming lines for stolen account names and page an operator, who can watch the session or cut it (Stoll, CACM 1988)."
    send: [{from: tap, to: ops, label: "alarm: stolen name", color: "#e8590c"}]
    ports: {ops:tap: {text: watch or cut, tone: ok}}
    tables: {"what the lab saw, and did": {set: [["3. alert", "alarms page an operator", "a rule raises an alert"]]}}
  - caption: "Whenever he can, the intruder disables accounting and audit trails on the computers he enters. The lab's printouts are on paper, out of his reach (Stoll, CACM 1988)."
    ports: {lab:tap: {text: audit trail off, tone: bad}, tap:lab: {text: on paper, tone: ok}}
    tables: {"what the lab saw, and did": {set: [["4. survive", "audit trails switched off", "keep logs elsewhere"]]}}
  - caption: "In the end: about 450 computers attacked over ten months, more than 30 entered, and only five sites, 1 to 2 percent, reported an attempt they had seen (Stoll, CACM 1988)."
    send: [{from: others, to: lab, label: 5 sites report, color: "#2b8a3e"}]
    ports: {others:lab: {text: 450 attacked, tone: bad}}
    tables: {"what the lab saw, and did": {set: [["5. result", "450 tried, 30+ entered, 5 told", "someone must read the logs"]]}}
```

## Events, alerts and incidents

Three words carry the whole job. They sound alike, and mixing them up causes real confusion in a team, so it pays to be exact.

An **event** is anything observable that happens on a system or network. NIST Special Publication (SP) 800-61 Rev. 3 defines it as "any observable occurrence" involving computing assets. An event is not good or bad. Examples from this module's network:

- `fw1` drops a packet from the internet to `srv1`'s port 23.
- `srv1` logs `Failed password for deploy from 203.0.113.66 port 41822 ssh2`.
- `mon1`, the monitoring server, checks that `srv1`'s website answers.

An **alert** is an event, or a pattern of events, that a rule has picked out as worth a person's attention. The rule says "more than 5 failed logins from one address in 5 minutes" and the SIEM raises an alert named `SSHBruteForce` for that address. An alert is a claim, not a fact: "this might be an attack." Someone must check it.

An **incident** is an event that actually or imminently harms the confidentiality, integrity or availability of a system or its data, or breaks the law or the organization's security policy. That is the definition NIST SP 800-61 Rev. 3 takes from United States federal law, the Federal Information Security Modernization Act (FISMA).

In this module, the incident is that `mallory`, an address on the internet, guessed the `deploy` account's password and logged in to `srv1`.

| Word | Question it answers | Example in this module | Who makes it |
|---|---|---|---|
| event | What happened? | one failed SSH login on `srv1` | every device, all the time |
| alert | Should a person look at this? | `SSHBruteForce` for 203.0.113.66 | a detection rule |
| incident | Is something being harmed? | `deploy` logged in from the attacker's address | an analyst's decision |

Most events never become alerts, and most alerts never become incidents. The analyst's skill is in the second step: deciding, quickly and with evidence, which alerts are the real thing.

```show
title: "Event, alert, incident: three words, three questions"
text: "Step from one failed login up to an incident, and see who makes each call."
simplifies: "One example per word, from this lesson's table; the many events that never become alerts are not drawn."
scene: {type: table, from: "this lesson's examples; NIST SP 800-61r3 and the CSRC glossary for the definitions"}
tables:
  "three words":
    columns: [word, question, example in this module, who makes it]
    rows: []
simulate:
  - caption: "An event is anything observable that happens. srv1 logs one failed SSH login: not good or bad by itself, just something that happened."
    tables: {"three words": {set: [[event, "What happened?", "one failed SSH login on srv1", "every device"]]}}
    mark: {"three words": {event: info}}
  - caption: "A rule picks out a pattern: more than 5 failed logins from one address in 5 minutes. The SIEM raises SSHBruteForce. It is a claim, not a fact, so someone must check it."
    tables: {"three words": {set: [[alert, "Should a person look?", "SSHBruteForce, 203.0.113.66", "a detection rule"]]}}
    mark: {"three words": {alert: warn}}
  - caption: "The analyst finds that deploy logged in from the attacker's address. Something is being harmed: an analyst decides this is an incident."
    tables: {"three words": {set: [[incident, "Is something harmed?", "deploy logged in: attacker", "an analyst's decision"]]}}
    mark: {"three words": {incident: bad}}
  - caption: "Most events never become alerts, and most alerts never become incidents. The skill is the middle step: deciding, with evidence, which alerts are the real thing."
    mark: {"three words": {alert: ok}}
```

## Where the analyst works: Detect, Respond, Recover

The **NIST Cybersecurity Framework (CSF) 2.0** sorts security work into six Functions: Govern, Identify, Protect, Detect, Respond and Recover. Module `cyber-compliance` used the first three. A SOC lives in the last three:

- **Detect** finds and analyses possible attacks. Its Categories are Continuous Monitoring (`DE.CM`: watching networks, systems and people for adverse events) and Adverse Event Analysis (`DE.AE`: looking at what was found to understand it). Collecting logs and writing rules is `DE.CM`; triaging an alert is `DE.AE`.
- **Respond** acts on a detected incident: Incident Management (`RS.MA`), Incident Analysis (`RS.AN`), Incident Response Reporting and Communication (`RS.CO`) and Incident Mitigation (`RS.MI`, containing and eradicating it).
- **Recover** brings back what the incident affected: Incident Recovery Plan Execution (`RC.RP`) and Incident Recovery Communication (`RC.CO`).

NIST SP 800-61 Rev. 3 builds its incident response model on these Functions. Govern, Identify and Protect are preparation, "not part of the incident response itself"; Detect, Respond and Recover are the response; and lessons learned from any of them feed back into improvement.

```mermaid
flowchart LR
  P["Preparation: Govern, Identify, Protect"] --> D["Detect: monitor, analyze"]
  D --> R["Respond: manage, analyze, report, mitigate"]
  R --> C["Recover: restore, communicate"]
  D -.lessons.-> P
  R -.lessons.-> P
  C -.lessons.-> P
```

This module follows that order. The `soc-triage` series is Detect: collect, normalize, correlate, alert, triage. The `soc-incident` series is Respond and Recover: scope, contain, collect evidence, eradicate, recover and learn. The `soc-vuln` series is back in Identify: finding the weaknesses before an attacker does.

## An alert's life

Every alert in a queue ends one of a few ways. Following one through makes the vocabulary concrete.

```mermaid
stateDiagram-v2
  [*] --> raised: a rule matches
  raised --> triage: an analyst picks it up
  triage --> closed_false_positive: the rule was wrong
  triage --> closed_benign: real, but harmless
  triage --> closed_duplicate: same as another alert
  triage --> escalated: a real attack
  escalated --> incident: incident response takes over
  closed_false_positive --> [*]
  closed_benign --> [*]
  closed_duplicate --> [*]
```

**Triage** is the word for that middle step, borrowed from hospitals: sorting arrivals so the urgent ones get seen first. An analyst triaging an alert asks four questions, in order:

1. **What does the alert claim?** Read its name, its labels (the source address, the server) and its time window.
2. **Is the claim true?** Find the events behind it. Did those failed logins really happen, from that address?
3. **Does it matter?** A real scan from a known research project is true but harmless. A real login from an attacker is not.
4. **What next?** Close it with a written reason, or escalate it with the evidence attached.

Here is one alert from this module, step by step.

```show
title: One alert, from raised to escalated
text: "Step through the life of the SSHBruteForce alert for 203.0.113.66: each row is who acts, each column a moment."
simplifies: "Times (UTC) are from a throwaway run of soc-triage-rules (Dec 21), its defense test: mallory's guesses and srv1's lines. The analyst's two steps are what soc-triage-queue has you do, and have no fixed time. The other alerts in the queue wait."
scene:
  type: lanes
  from: "throwaway run of soc-triage-rules (Dec 21): srv1's auth lines in Loki, Alertmanager API"
  lanes: [{log: "srv1's log"}, {rule: "the rule"}, {queue: "the queue"}, {analyst: "analyst"}]
  slots: [{e1: "10:50:14"}, {e6: "10:50:31"}, {acc: "10:50:43"}, {fire: "10:50:54"}, {tri: "triage"}, {esc: "escalate"}]
  items:
    - {id: l1, lane: log, at: e1, text: "Failed password", hidden: true}
    - {id: r6, lane: rule, at: e6, text: "6 in 5 min: over 5", hidden: true}
    - {id: lacc, lane: log, at: acc, text: "Accepted password", hidden: true}
    - {id: qf, lane: queue, at: fire, text: "SSHBruteForce .66", hidden: true}
    - {id: at, lane: analyst, at: tri, text: "9 failed, 1 accepted", hidden: true}
    - {id: ae, lane: analyst, at: esc, text: "escalated: SOC-1", hidden: true}
simulate:
  - caption: "mallory tries a password for the deploy account on srv1. Each try is an event: srv1 writes a Failed password line, and siem's log store gets it."
    pins: {now: e1}
    add: [l1]
    mark: {l1: warn}
  - caption: "With the sixth wrong guess, siem's rule counts more than 5 failed logins from one address in 5 minutes. The condition is met."
    pins: {now: e6}
    add: [r6]
    mark: {r6: warn}
  - caption: "The tenth guess is right: Accepted password for deploy. Nothing alerts on that line by itself."
    pins: {now: acc}
    add: [lacc]
    mark: {lacc: bad}
  - caption: "The rule raises its alert, SSHBruteForce for 203.0.113.66, and it lands in the analysts' queue (Alertmanager's receiver soc-queue)."
    pins: {now: fire}
    add: [qf]
    mark: {qf: bad}
  - caption: "The analyst picks it up. The claim checks out: 9 failed logins from that address in the auth log, then Accepted password for deploy."
    pins: {now: tri}
    add: [at]
    mark: {at: warn}
  - caption: "A real attacker logged in. This is no longer an alert to close; it is an incident. The analyst escalates it, with the evidence, to the incident responders."
    pins: {now: esc}
    add: [ae]
    mark: {ae: bad}
```

The last step matters as much as the first. A closed alert with no reason tells the next analyst nothing. An escalation with no evidence makes the incident team start again from scratch.

## Four outcomes, and why false alarms are dangerous

A detection rule can be right or wrong in two ways, so every alert (and every alert that didn't happen) falls into one of four boxes:

| | an attack really happened | nothing bad happened |
|---|---|---|
| **the rule raised an alert** | **true positive**: the rule caught it | **false positive**: a false alarm |
| **the rule stayed quiet** | **false negative**: the attack got past | **true negative**: quiet, correctly |

The words come from medical testing: "positive" means the test said yes, and "true" or "false" says whether it was right.

In this module's queue you'll meet one of each kind of alert you can see. `mallory`'s guessing is a true positive. `mon1`'s health check logs in with a password that was changed months ago, so it fails about every 18 seconds and trips the same rule: a false positive.

A research scanner, `scan1`, knocks on 15 ports of `srv1` every two minutes. Its alert is true (it really scanned) but **benign**: no harm is meant or done.

Many teams count benign alerts as a fifth outcome, because the right action differs from a false positive: you don't fix the rule, you note the reason.

False negatives are the ones you can't see in the queue, by definition. You find them later, in an incident review, or by testing your rules with an attack you control, as the Tests panel does in the labs.

```show
title: The same rule, four outcomes
text: "One threshold rule, more than 5 failed SSH logins per address in 5 minutes, meets four situations."
simplifies: "Four sources at once on one server; real queues mix them over hours. The guess counts are illustrative."
stage:
  nodes:
    mallory: {at: [40, 20], icon: "☠", label: "guesser"}
    mon1: {at: [40, 110], kind: server, label: "broken check"}
    slow: {at: [40, 200], icon: "☠", label: "slow guesser"}
    alice: {at: [40, 290], icon: "👤", label: "typo, then in"}
    srv1: {at: [300, 155], kind: server, label: "srv1"}
    rule: {at: [540, 155], icon: "⚖", label: "> 5 in 5 min?"}
  links:
    - mallory-srv1
    - mon1-srv1
    - slow-srv1
    - alice-srv1
    - srv1-rule
tables:
  "outcomes":
    columns: [source, "alert?", outcome]
    rows: []
simulate:
  - caption: "An attacker makes 9 failed guesses in under a minute. The rule fires, and it is right: a true positive."
    send: [{from: mallory, to: srv1, label: "9 fails"}, {from: srv1, to: rule, label: "count 9", at: 0.6}]
    tables: {outcomes: {set: [[guesser, "yes", "true positive"]]}}
  - caption: "A monitoring check with an old password fails 16 times in 5 minutes. The rule fires, but nobody is attacking: a false positive."
    send: [{from: mon1, to: srv1, label: "16 fails"}, {from: srv1, to: rule, label: "count 16", at: 0.6}]
    tables: {outcomes: {set: [[broken check, "yes", "false positive"]]}}
  - caption: "A patient attacker makes one guess every two minutes, so never more than 3 in any 5 minutes. The rule stays quiet while the attack goes on: a false negative."
    send: [{from: slow, to: srv1, label: "3 fails", color: "#c92a2a"}, {from: srv1, to: rule, label: "count 3", at: 0.6, drop: "below threshold"}]
    tables: {outcomes: {set: [[slow guesser, "no", "false negative"]]}}
  - caption: "A user mistypes her password once, then logs in. The rule stays quiet, correctly: a true negative. Every threshold is a trade between the second and third rows."
    send: [{from: alice, to: srv1, label: "1 fail"}, {from: srv1, to: rule, label: "count 1", at: 0.6}]
    tables: {outcomes: {set: [[typo, "no", "true negative"]]}}
```

**Alert fatigue** is what happens to a team when false positives and low-value alerts pile up. Analysts become numb to the queue, investigate more slowly, and start to dismiss alerts as routine. The real alert arrives looking like the hundred harmless ones before it, and it is waved through. So noise is not only a nuisance: it is a way for a real attack to get missed.

That is why this module treats closing alerts as real work. In `soc-triage-queue` you'll close the false positive with a **silence**: an instruction to Alertmanager to stop showing alerts that match exact labels, with a written reason and an end time. A silence that is too broad ("everything from SSH") is the worst kind of false negative, made by hand.

## Playbooks and case records

Two documents make an analyst's work repeatable and checkable.

A **playbook** is a written procedure for one kind of alert or incident: what to look at, in what order, what counts as evidence, and when to escalate. A playbook for `SSHBruteForce` might say:

1. Find every authentication line from the source address in the alert's window.
2. Look for an `Accepted` line from the same address. If there is one, escalate as a likely compromise.
3. Check whether the address is one of ours (monitoring, or a jump host that administrators log in through). If so, find its owner.
4. Check whether other sources saw the address (firewall, IDS) and add their first-seen times.
5. Close or escalate, and write down why.

A playbook doesn't replace judgment. It makes sure two analysts handling the same alert look at the same things, and that a tired analyst at 3 a.m. still checks for the `Accepted` line.

A **case record** is the written trace of one investigation. It holds who or what was involved, what was found, the times of the key events, what was decided and why. In this module it is a plain file on `siem`, `/root/cases/SOC-1.md`, which grows lab by lab: the attacker's address and first-seen time, a timeline of five events, a verdict for each alert in the queue and the escalation. A good case record lets someone who wasn't there check every claim against the logs.

Commercial SIEMs and ticketing systems keep case records in a database with fields and buttons. The content is the same, and writing it by hand in a file makes you decide what each field means.

```show
title: "A playbook's steps, and the case record they fill"
text: "Step through the SSHBruteForce playbook from this lesson, then the record its answers go into."
simplifies: "The playbook is this lesson's example of five steps; a team's real one also names who to call. The case record's contents are listed, not shown."
scene:
  type: tree
  from: "this lesson's example playbook for SSHBruteForce, and /root/cases/SOC-1.md on siem"
  nodes:
    - {id: pb, label: "playbook: SSHBruteForce"}
    - {id: p1, parent: pb, label: "1 auth lines from source", hidden: true}
    - {id: p2, parent: pb, label: "2 an Accepted line?", hidden: true}
    - {id: p3, parent: pb, label: "3 one of our addresses?", hidden: true}
    - {id: p4, parent: pb, label: "4 firewall and IDS too?", hidden: true}
    - {id: p5, parent: pb, label: "5 close or escalate", hidden: true}
    - {id: cr, label: "case record: SOC-1.md", hidden: true}
    - {id: c1, parent: cr, label: "address, first-seen time", hidden: true}
    - {id: c2, parent: cr, label: "timeline of five events", hidden: true}
    - {id: c3, parent: cr, label: "a verdict per alert", hidden: true}
    - {id: c4, parent: cr, label: "the escalation", hidden: true}
simulate:
  - caption: "A playbook is a written procedure for one kind of alert. Its first step: find every authentication line from the source address in the alert's time window."
    add: [p1]
    mark: {pb: {text: "same steps, every time", tone: info}}
  - caption: "Look for an Accepted line from the same address. If there is one, escalate it as a likely compromise. This is the check a tired analyst at 3 a.m. must not skip."
    add: [p2]
    mark: {p2: {text: "if yes: escalate", tone: bad}}
  - caption: "Check whether the address is one of ours, such as monitoring or a jump host. If it is, find its owner."
    add: [p3]
  - caption: "Check whether the firewall and the IDS saw the address too, and add their first-seen times."
    add: [p4]
  - caption: "Close the alert or escalate it, and write down why."
    add: [p5]
    mark: {p5: {text: "with a reason", tone: ok}}
  - caption: "The answers go into the case record, a plain file on siem that grows lab by lab. In the end it lets someone who wasn't there check every claim against the logs."
    add: [cr, c1, c2, c3, c4]
    mark: {cr: {text: "checkable later", tone: ok}}
```

## The module, at a glance

```mermaid
flowchart TD
  A["soc-reading-correlation: logs, time, joins, rules"] --> B["soc-triage: collect → time → timeline → rules → queue"]
  B --> C["soc-reading-incident-response"]
  C --> D["soc-incident: scope → contain → evidence → eradicate → lessons"]
  D --> R["soc-reading-backup-recovery"]
  R --> I["soc-reading-asset-inventory"]
  I --> E["soc-reading-vulnerabilities"]
  E --> F["soc-vuln: scan → rank → patch → rescan"]
  F --> G["soc-troubleshooting"]
```

The two halves share one story. The triage series ends when the analyst escalates `mallory`'s successful login. The incident series picks up the same compromise on `srv1` and follows it to the end. The vulnerability series asks the question every incident review ends with: what else on our servers would let the next attacker in? Two readings sit between them: backups that can really be restored, the defense recovery depends on most, and the inventory of devices and software that every scan and every alert is checked against.

## Summary

- An event is anything observable, an alert is a rule's claim that some events deserve a look, and an incident is real or imminent harm. Most events never become alerts, and most alerts never become incidents.
- A security operations analyst works in a loop: a rule raises an alert, the analyst checks it against the logs, and closes it with a reason or escalates it with evidence.
- The work sits in three Functions of the NIST Cybersecurity Framework: Detect, Respond and Recover.
- Triage asks four questions in order: what does the alert claim, is it true, does it matter, and what next?
- A rule can be right or wrong in two ways. A false positive wastes attention, and a false negative is an attack nobody was told about.
- A benign alert is true but harmless, so you note the reason and leave the rule alone.
- Noise is a danger in itself: a team numbed by false alarms waves the real one through.
- A playbook makes two analysts check the same things, and a case record lets someone who wasn't there check every claim.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Security operations center (SOC) | The team that finds signs of attack in the logs and acts on them | Introduction |
| SIEM | The system that collects log lines and raises alerts from them | The SIEM, and the analyst's loop |
| Event | Anything observable that happens on a system or network | Events, alerts and incidents |
| Alert | An event or pattern a rule picked out for a person; a claim, not a fact | Events, alerts and incidents |
| Incident | An event that actually or imminently harms confidentiality, integrity or availability, or breaks law or policy | Events, alerts and incidents |
| Triage | Sorting alerts so that the urgent ones are handled first | An alert's life |
| False positive | The rule raised an alert, but nothing bad happened | Four outcomes, and why false alarms are dangerous |
| False negative | An attack happened and the rule stayed quiet | Four outcomes, and why false alarms are dangerous |
| Benign | The alert's claim is true, but no harm is meant or done | Four outcomes, and why false alarms are dangerous |
| Alert fatigue | Analysts growing numb to the queue because of too much noise | Four outcomes, and why false alarms are dangerous |
| Playbook | A written procedure for one kind of alert or incident | Playbooks and case records |
| Case record | The written trace of one investigation: who, what, when, decision and reason | Playbooks and case records |

## Check your understanding

1. A firewall logs 4,000 dropped packets overnight, and no alert is raised. Which of these are events, which could be alerts, and what would you need to know before calling any of it an incident?
2. An alert fires for a source address that turns out to be your own backup server. Is it a false positive or benign? What would make you decide one way or the other, and what would you change in each case?
3. A colleague proposes raising the brute-force threshold from 5 to 50 failed logins to cut the queue in half. What do you gain, what do you risk, and how could you find out how big the risk is?
4. You close an alert at the end of a long shift with the comment "noise". What does the next analyst lose, and what would a useful comment contain?
5. Where would you look first to tell whether a burst of failed logins ended in a successful one?

## Where you'll see this

- `soc-reading-correlation`: the log sources behind these alerts, time as the join key, rules and Sigma.
- `soc-triage-collect`, `soc-triage-time`, `soc-triage-timeline`: events from three sources collected, timed and followed.
- `soc-triage-rules`: the threshold and correlation rules that raise the alerts above.
- `soc-triage-queue`: the four outcomes in a real queue, silences, and the escalation.
- `soc-reading-incident-response` and the `soc-incident` labs: what happens after the escalation.

## Reference

- Clifford Stoll, ["Stalking the Wily Hacker"](https://nsarchive.gwu.edu/document/17601-clifford-stoll-communications-acm), Communications of the ACM 31(5), May 1988 (copy held by the National Security Archive): the August 1986 accounting error, printers and recorders on incoming ports, alarms, off-line monitors, disabled audit trails, about 450 computers attacked and more than 30 entered over ten months, five sites (1 to 2 percent) reporting attempts (Introduction).
- [NIST SP 800-61 Rev. 3, Incident Response Recommendations and Considerations for Cybersecurity Risk Management](https://csrc.nist.gov/pubs/sp/800/61/r3/final) ([PDF](https://nvlpubs.nist.gov/nistpubs/SpecialPublications/NIST.SP.800-61r3.pdf)): §3.2, Table 3, RS.MI, redirecting an attacker to a sandbox delays containment, can let the attacker escalate, and needs the legal department first (Introduction); published April 2025 (Introduction); the incident response model built on CSF 2.0's Functions, preparation as Govern, Identify and Protect (where the analyst works).
- [CISA, Guidance for SIEM and SOAR Implementation](https://www.cisa.gov/resources-tools/resources/guidance-siem-and-soar-implementation), 27 May 2025: released with the Australian Signals Directorate's Australian Cyber Security Centre and other partners, for organizations procuring security information and event management and security orchestration, automation and response platforms; visibility into network activities for swift detection and response (Introduction).
- [IBM, What is SIEM?](https://www.ibm.com/think/topics/siem) and [TechTarget, The history, evolution and current state of SIEM](https://www.techtarget.com/cybersecurity/tip/The-history-evolution-and-current-state-of-SIEM): SIM and SEM combined into SIEM, a term Gartner coined in 2005; the first platforms as log management with real-time monitoring and analysis plus logging for compliance or auditing (Introduction).
- [NIST CSRC glossary, "event"](https://csrc.nist.gov/glossary/term/event) and ["incident"](https://csrc.nist.gov/glossary/term/incident): the SP 800-61r3 definition of an event, and the FISMA definition of an incident that SP 800-61r3 uses (events, alerts and incidents).
- [NIST CSWP 29, The NIST Cybersecurity Framework (CSF) 2.0](https://nvlpubs.nist.gov/nistpubs/CSWP/NIST.CSWP.29.pdf), Appendix A: the six Functions and the Detect (`DE.CM`, `DE.AE`), Respond (`RS.MA`, `RS.AN`, `RS.CO`, `RS.MI`) and Recover (`RC.RP`, `RC.CO`) Categories (where the analyst works).
- [Rapid7, What is alert fatigue?](https://www.rapid7.com/fundamentals/alert-fatigue-cybersecurity/): alert fatigue, its causes in false positives and noise, and its effect of missed threats and slower response (four outcomes).
- [Prometheus Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/): silences as matchers over a set time (four outcomes, the queue).
- [MITRE ATT&CK T1110.001, Password Guessing](https://attack.mitre.org/techniques/T1110/001/): repeated failed SSH logins followed by a success as the sign to look for (playbooks).
