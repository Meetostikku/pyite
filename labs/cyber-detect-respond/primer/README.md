# What a security operations analyst does

## Before you start

- `security-detection-mirroring` and `security-detection-central-logging` (security): an intrusion detection system (IDS) on a mirrored port, and logs sent to one collector. This module builds on both.
- `compliance-primer` (cyber-compliance) introduced the NIST Cybersecurity Framework. This lesson only needs the three Functions it names below.

## The job in one paragraph

Picture a small company: one web server facing the internet, a firewall in front of it, and an IDS listening to a copy of the traffic. Every one of these devices writes a log line whenever something happens. Thousands of lines a day, most of them dull. Somewhere in those lines, now and then, is a sign that someone is breaking in.

A **security operations center (SOC)** is the team whose job is to find those signs and act on them. The people on it are **security operations analysts**. Their working day is a loop: a machine raises an alert, an analyst decides what it means, and either closes it with a reason or hands it on as an incident. This module teaches that loop on a lab network, from the log lines up.

The tool that collects the lines and raises the alerts is a **security information and event management (SIEM)** system. In this module it is a small open-source stack on a node called `siem`: Loki stores the lines, its ruler turns queries into alerts, Alertmanager holds the alert queue and Grafana shows it all in a browser. Large teams buy bigger products, but the ideas are the same.

## Events, alerts and incidents

Three words carry the whole job. They sound alike, and mixing them up causes real confusion in a team, so it pays to be exact.

An **event** is anything observable that happens on a system or network. NIST SP 800-61 Rev. 3 defines it as "any observable occurrence" involving computing assets. An event is not good or bad. Examples from this module's network:

- `fw1` drops a packet from the internet to `srv1`'s port 23.
- `srv1` logs `Failed password for deploy from 203.0.113.66 port 41822 ssh2`.
- `mon1`, the monitoring server, checks that `srv1`'s website answers.

An **alert** is an event, or a pattern of events, that a rule has picked out as worth a person's attention. The rule says "more than 5 failed logins from one address in 5 minutes" and the SIEM raises an alert named `SSHBruteForce` for that address. An alert is a claim, not a fact: "this might be an attack." Someone must check it.

An **incident** is an event that actually or imminently harms the confidentiality, integrity or availability of a system or its data, or breaks the law or the organisation's security policy. That is the definition NIST SP 800-61 Rev. 3 takes from United States federal law (FISMA). In this module, the incident is that `mallory`, an address on the internet, guessed the `deploy` account's password and logged in to `srv1`.

| Word | Question it answers | Example in this module | Who makes it |
|---|---|---|---|
| event | What happened? | one failed SSH login on `srv1` | every device, all the time |
| alert | Should a person look at this? | `SSHBruteForce` for 203.0.113.66 | a detection rule |
| incident | Is something being harmed? | `deploy` logged in from the attacker's address | an analyst's decision |

Most events never become alerts, and most alerts never become incidents. The analyst's skill is in the second step: deciding, quickly and with evidence, which alerts are the real thing.

## Where the analyst works: Detect, Respond, Recover

The **NIST Cybersecurity Framework (CSF) 2.0** sorts security work into six Functions: Govern, Identify, Protect, Detect, Respond and Recover. Module `cyber-compliance` used the first three. A SOC lives in the last three:

- **Detect** finds and analyses possible attacks. Its Categories are Continuous Monitoring (`DE.CM`: watching networks, systems and people for adverse events) and Adverse Event Analysis (`DE.AE`: looking at what was found to understand it). Collecting logs and writing rules is `DE.CM`; triaging an alert is `DE.AE`.
- **Respond** acts on a detected incident: Incident Management (`RS.MA`), Incident Analysis (`RS.AN`), Incident Response Reporting and Communication (`RS.CO`) and Incident Mitigation (`RS.MI`, containing and eradicating it).
- **Recover** brings back what the incident affected: Incident Recovery Plan Execution (`RC.RP`) and Incident Recovery Communication (`RC.CO`).

NIST SP 800-61 Rev. 3 builds its incident response model on these Functions. Govern, Identify and Protect are preparation, "not part of the incident response itself"; Detect, Respond and Recover are the response; and lessons learned from any of them feed back into improvement.

```mermaid
flowchart LR
  P["Preparation: Govern, Identify, Protect"] --> D["Detect: monitor, analyse"]
  D --> R["Respond: manage, analyse, report, mitigate"]
  R --> C["Recover: restore, communicate"]
  D -.lessons.-> P
  R -.lessons.-> P
  C -.lessons.-> P
```

This module follows that order. The `soc-triage` series is Detect: collect, normalise, correlate, alert, triage. The `soc-incident` series is Respond and Recover: scope, contain, collect evidence, eradicate, recover and learn. The `soc-vuln` series is back in Identify: finding the weaknesses before an attacker does.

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
text: "Step through the life of the SSHBruteForce alert for 203.0.113.66."
simplifies: "One alert and one analyst; the other alerts in the queue wait. Times are left out."
stage:
  nodes:
    mallory: {at: [40, 150], icon: "☠", label: "203.0.113.66"}
    srv1: {at: [220, 150], kind: server, label: "web server"}
    siem: {at: [420, 150], kind: server, label: "rules, queue"}
    analyst: {at: [620, 150], kind: operator, label: "on shift"}
    ir: {at: [620, 20], kind: operator, label: "incident response"}
  links:
    - mallory-srv1
    - srv1-siem
    - siem-analyst
    - analyst-ir
tables:
  "the alert":
    columns: [field, value]
    rows: []
simulate:
  - caption: "mallory tries passwords for the deploy account on srv1. Each try is an event: srv1 writes a Failed password line and sends it to siem."
    send:
      - {from: mallory, to: srv1, label: "guess", color: "#c92a2a"}
      - {from: srv1, to: siem, label: "Failed password", color: "#1c7ed6", at: 0.6}
  - caption: "siem's rule counts more than 5 failed logins from one address in 5 minutes. The count is crossed, so the rule raises an alert."
    tables: {"the alert": {set: [[name, SSHBruteForce], [src_ip, 203.0.113.66], [state, raised]]}}
  - caption: "The analyst picks it up. The claim checks out: 9 failed logins from that address in the auth log. Then one more line: Accepted password for deploy."
    send: [{from: siem, to: analyst, label: "alert", color: "#e8590c"}]
    tables: {"the alert": {set: [[state, triage], [evidence, "9 failed, then 1 accepted"]]}}
  - caption: "A real attacker logged in. This is no longer an alert to close; it is an incident. The analyst escalates it, with the evidence, to the incident responders."
    send: [{from: analyst, to: ir, label: "escalate SOC-1", color: "#c92a2a"}]
    tables: {"the alert": {set: [[state, escalated]]}}
```

The last step matters as much as the first. A closed alert with no reason tells the next analyst nothing. An escalation with no evidence makes the incident team start again from scratch.

## Four outcomes, and why false alarms are dangerous

A detection rule can be right or wrong in two ways, so every alert (and every alert that didn't happen) falls into one of four boxes:

| | an attack really happened | nothing bad happened |
|---|---|---|
| **the rule raised an alert** | **true positive**: the rule caught it | **false positive**: a false alarm |
| **the rule stayed quiet** | **false negative**: the attack got past | **true negative**: quiet, correctly |

The words come from medical testing: "positive" means the test said yes, and "true" or "false" says whether it was right.

In this module's queue you'll meet one of each kind of alert you can see. `mallory`'s guessing is a true positive. `mon1`'s health check logs in with a password that was changed months ago, so it fails about every 18 seconds and trips the same rule: a false positive. A research scanner, `scan1`, knocks on 15 ports of `srv1` every two minutes. Its alert is true (it really scanned) but **benign**: no harm is meant or done. Many teams count benign alerts as a fifth outcome, because the right action differs from a false positive: you don't fix the rule, you note the reason.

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
3. Check whether the address is one of ours (monitoring, a jump host). If so, find its owner.
4. Check whether other sources saw the address (firewall, IDS) and add their first-seen times.
5. Close or escalate, and write down why.

A playbook doesn't replace judgement. It makes sure two analysts handling the same alert look at the same things, and that a tired analyst at 3 a.m. still checks for the `Accepted` line.

A **case record** is the written trace of one investigation. It holds who or what was involved, what was found, the times of the key events, what was decided and why. In this module it is a plain file on `siem`, `/root/cases/SOC-1.md`, which grows lab by lab: the attacker's address and first-seen time, a timeline of five events, a verdict for each alert in the queue and the escalation. A good case record lets someone who wasn't there check every claim against the logs.

Commercial SIEMs and ticketing systems keep case records in a database with fields and buttons. The content is the same, and writing it by hand in a file makes you decide what each field means.

## The module, at a glance

```mermaid
flowchart TD
  A["soc-reading-correlation: logs, time, joins, rules"] --> B["soc-triage: collect → time → timeline → rules → queue"]
  B --> C["soc-reading-incident-response"]
  C --> D["soc-incident: scope → contain → evidence → eradicate → lessons"]
  D --> E["soc-reading-vulnerabilities"]
  E --> F["soc-vuln: scan → rank → patch → rescan"]
  F --> G["soc-troubleshooting"]
```

The two halves share one story. The triage series ends when the analyst escalates `mallory`'s successful login. The incident series picks up the same compromise on `srv1` and follows it to the end. The vulnerability series asks the question every incident review ends with: what else on our servers would let the next attacker in?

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

- [NIST SP 800-61 Rev. 3, Incident Response Recommendations and Considerations for Cybersecurity Risk Management](https://csrc.nist.gov/pubs/sp/800/61/r3/final): the incident response model built on CSF 2.0's Functions, preparation as Govern, Identify and Protect (where the analyst works).
- [NIST CSRC glossary, "event"](https://csrc.nist.gov/glossary/term/event) and ["incident"](https://csrc.nist.gov/glossary/term/incident): the SP 800-61r3 definition of an event, and the FISMA definition of an incident that SP 800-61r3 uses (events, alerts and incidents).
- [NIST CSWP 29, The NIST Cybersecurity Framework (CSF) 2.0](https://nvlpubs.nist.gov/nistpubs/CSWP/NIST.CSWP.29.pdf), Appendix A: the six Functions and the Detect (`DE.CM`, `DE.AE`), Respond (`RS.MA`, `RS.AN`, `RS.CO`, `RS.MI`) and Recover (`RC.RP`, `RC.CO`) Categories (where the analyst works).
- [Rapid7, What is alert fatigue?](https://www.rapid7.com/fundamentals/alert-fatigue-cybersecurity/): alert fatigue, its causes in false positives and noise, and its effect of missed threats and slower response (four outcomes).
- [Prometheus Alertmanager](https://prometheus.io/docs/alerting/latest/alertmanager/): silences as matchers over a set time (four outcomes, the queue).
- [MITRE ATT&CK T1110.001, Password Guessing](https://attack.mitre.org/techniques/T1110/001/): repeated failed SSH logins followed by a success as the sign to look for (playbooks).
