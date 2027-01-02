# Assess a segmented site someone else built

## Introduction

**What an assessment is, and the problem it solves.** A checklist that says every requirement is
met is a claim, not proof. An **assessment** checks the claims independently: it reads the plan and
the rules, asks the people who built the site, and tests from where the traffic really comes from.
The owner can only accept the work, or act on what's missing, once each requirement has a verdict
with its evidence.

**Where it came from.** `firewall-primer` tells how firewalls began; assessing them has its own
standards. National Institute of Standards and Technology (NIST) Special Publication (SP) 800-53A
Rev. 5 (January 2022) defines the three methods, examine, interview and test, and NIST's guide to
technical testing, SP 800-115 (September 2008), compares tests with examinations. Concepts reads
both.

**Where this lab fits.** This lab follows the `site` series (`firewall-site-edge` to
`firewall-site-evidence`) and uses the same site, plan and kit, but someone else built the
firewalls. After it, `firewall-troubleshooting` closes the module.

## Before you start

- The `firewall-site` series: you built this site there, step by step. Here someone else built it.
- `compliance-reading-nist-controls`: the assessment methods of NIST SP 800-53A, summarized below.
- `compliance-reading-stigs`: severity categories, Category (CAT) I, II and III, and how a Security Technical Implementation Guide (STIG) checklist records a finding.

## Scenario

A contractor built the site's firewalls from the same written plan you used in the `firewall-site` series. They handed it over with the checklist on `admin1` filled in: every requirement "Not a Finding". The site's owner wants an independent assessment before accepting the work.

You are the assessor. You have the plan, the contractor's checklist, the same kit (`assess` on every node), and two laptops: `ext-assessor` on the Internet and `int-assessor` inside. Your job has two halves: find what doesn't meet the plan and write it down so the owner can act on it; then, as the owner's engineer, fix it and show nothing else broke.

The topology, addresses and plan are those of the series:

| Zone | Hosts | Firewall |
|---|---|---|
| outside | `inet`, `ext-assessor`, `inet-scan` | the edge pair `fw-a` and `fw-b` |
| demilitarized zone (DMZ) | `web1`, `dns1`, `proxy1` | the edge pair |
| staff, guest, app, db | `staff1`, `guest1`, `app1`, `db1` | `fw-core` |
| mgmt | `admin1`, `log1`, `int-assessor` | `fw-core` |

> **What's real here.** Everything the series built runs here: nftables, keepalived, conntrackd, ulogd, rsyslog and Suricata, on the real kernel of the lab virtual machine. The servers' ports are small stand-in listeners, as in the series. Nobody tells you what is wrong, and the checks don't either: they say only whether a test from a given node now gives the answer the plan expects.

## Concepts for this lab

### Examine, interview, test

SP 800-53A Revision 5 gives three methods for assessing a control (`compliance-reading-nist-controls` covers them in depth):

- **Examine:** review, inspect, observe or analyze documents, mechanisms or activities.
- **Interview:** discuss the controls with people.
- **Test:** exercise a mechanism or activity "under specified conditions to compare the actual state of the object to the desired state".

Each method catches a different kind of failure:

- examining the plan finds a requirement nobody wrote a rule for;
- the interview finds a claim nobody checked;
- only a test finds a rule that is written down and doesn't work.

Here the interview is the contractor's checklist: their answers to "what did you build, and how did you check it". Read every row as a claim to test, not as evidence.

Testing isn't better than examining; it answers a different question.

NIST's guide to technical testing, SP 800-115, by Karen Scarfone and others in 2008, covers specific techniques with their benefits and limitations, and compares tests with examinations: a test is narrow in scope and less likely to find weaknesses in policy and configuration, and combining the two methods can give a more accurate view ([SP 800-115 §2.3](https://csrc.nist.gov/pubs/sp/800/115/final)).

A test shows what happens today, from this host, for the ports you tried. It can't show that a rule was meant to be there, or what happens after next week's change. Reading the plan and the rules covers that side, but can't show that a packet really stops. An assessment that uses only one method inherits its blind spot.

Each determination ends as **satisfied** or **other than satisfied**. In the STIG checklist's words, `Not a Finding` or `Open`.

### Test from where the traffic comes from

A firewall rule is a promise about traffic between two zones, so it is tested from a host in the first zone, aimed at the second. Reading `nft list ruleset` is examining: useful for explaining a failure, but a rule that looks right and doesn't match is still a finding. Test from the outside and from every inside zone, over both Internet Protocol (IP) versions, and read a firewall's own files only for requirements about the device itself, such as where it sends its logs.

```show
title: "Three methods, one requirement"
text: "Step through how an assessor treats one requirement, V-206694 (deny by default), with the three methods."
tables:
  "V-206694":
    columns: [method, object, result]
    rows: []
simulate:
  - caption: "Examine: the plan's flows.txt lists every allowed flow. Anything else must be closed, in both IP versions."
    send: [{from: int-assessor, to: fw-core, label: "read the plan", color: "#1c7ed6"}]
    tables: {"V-206694": {set: [["examine", "flows.txt", "defined"]]}}
  - caption: "Interview: the contractor's checklist says Not a Finding, with a grid as evidence. A claim: it says what should be true."
    tables: {"V-206694": {set: [["interview", "checklist row", "claimed"]]}}
  - caption: "Test: the grid from each zone compares what answers with what the plan allows. Its result, not the claim, decides the row."
    send: [{path: [ext-assessor, inet, sw-out, fw-a], label: "grid probes", color: "#e8590c"}]
    tables: {"V-206694": {set: [["test", "grids from every zone", "your result"]]}}
```

### A finding a reader can act on

A finding is written for someone who wasn't there. Four fields, the ones the checklist and the plan use:

| Field | What to write |
|---|---|
| `requirement:` | the Vul ID of the checklist row that failed |
| `finding:` | what you saw, from where, with which IP version: what an engineer needs to find it again |
| `severity:` | the row's severity from the Security Requirements Guide (SRG), as the checklist gives it (`high (CAT I)`, `medium (CAT II)`) |
| `evidence:` | the node and file that holds the test's output (`node:/root/evidence/file`), or the test to rerun |

A test that fails more than one requirement is one finding per requirement.

## Part 1 — Plan the assessment

### The idea

Before testing anything, turn the checklist into a test plan: for each row, which test, from which node. The checklist's `test =` field gives the series' test for each row. The plan's `README.txt` gives the rules behind them.

```bash on:admin1
cat /root/plan/README.txt
assess checklist
```

`assess checklist` prints one line per row: the Vul ID, the severity, the contractor's status and the start of their details. Sixteen rows, all `Not a Finding`.

**Predict.** Which rows can't be tested from `ext-assessor` alone, because the traffic they are about never comes from the Internet?

### See it

Group the rows by vantage. One way:

| Vantage | Tests | Rows it can decide |
|---|---|---|
| `ext-assessor` | grid; clean and attack requests to the published servers | deny by default and published services seen from outside; inspection of inbound traffic |
| every inside zone | grid from `staff1`, `guest1`, `web1`, `app1`, `admin1`, `int-assessor` | deny by default inside; egress; management only from `admin1` |
| `staff1` | `assess rh0 app1 8080` | IPv6 extension headers |
| `log1` | `assess logcheck`, and the probes from `inet-scan` | the log rows: deny logged, fields, central server, Transmission Control Protocol (TCP) |
| `admin1` with a failover on `fw-a` | `assess hatest` | the pair keeps sessions and the plan |

```show
title: "One plan, five vantages"
text: "Step through where each group of tests runs from."
simulate:
  - caption: "From the Internet: ext-assessor's grid and requests to the published addresses. It sees the edge pair and nothing behind it."
    send: [{path: [ext-assessor, inet, sw-out, fw-a], label: "outside tests", color: "#e8590c"}]
  - caption: "From each inside zone: a grid from staff1, guest1, app1 and the others. Each sees fw-core first, then the edge."
    send: [{path: [staff1, fw-core, sw-tr, fw-a], label: "inside grid", color: "#e8590c"}]
  - caption: "From log1: forbidden flows, and the log lines they must produce, over TCP, within 5 s."
    send: [{from: log1, to: fw-core, label: "forbidden probe", color: "#e8590c", drop: "logged?"}]
  - caption: "From admin1, with fw-a failed on purpose: the session and the grid through fw-b alone."
    send: [{path: [admin1, fw-core, sw-tr, fw-b], label: "HA test", color: "#1c7ed6"}]
```

The answer to the prediction: everything about the inside zones, the logs and the pair. An outside test sees only the edge.

```quiz
question: "The contractor's checklist says Not a Finding for every row. How much does that count as evidence?"
choices:
  - text: "Nothing on its own: it is the interview, a claim to test"
    correct: true
    why: "Their details name tests and files; you rerun the tests yourself and keep your own output."
  - text: "It settles every row the contractor tested"
    why: "An assessment is independent; their test may have run before a later change, or from the wrong place."
  - text: "It settles the high (CAT I) rows only"
    why: "Severity says how much a failure matters, not whose word to take."
```

## Part 2 — Test

### The idea

Run every test in your plan and keep its output: most `assess` commands take `--save` and write `/root/evidence/<test>-<node>-<time>.txt`, with a link to the newest. **Tests** has a button for each, already with `--save`.

```show
title: "Reading a grid"
text: "Step through three probes of a grid from guest1 and how each line is read."
tables:
  "grid from guest1":
    columns: [target, service, plan, found, verdict]
    rows: []
simulate:
  - caption: "proxy1 tcp/3128: the plan allows guests the proxy. The SYN is answered: open, as planned."
    send: [{path: [guest1, fw-core, sw-tr, fw-a, sw-dmz, proxy1], label: "SYN tcp/3128", color: "#e8590c"}]
    tables: {"grid from guest1": {set: [["proxy1", "tcp/3128", "open", "open", "ok"]]}}
  - caption: "web1 tcp/80: not in the plan for guests. No answer within 2 s: filtered, as planned."
    send: [{from: guest1, to: fw-core, label: "SYN tcp/80", drop: "policy drop"}]
    tables: {"grid from guest1": {set: [["web1", "tcp/80", "closed", "filtered", "ok"]]}}
  - caption: "Any line where plan and found disagree reads DIFFERS, and the summary counts them. Each one is a lead: a finding once you know which requirement it breaks."
    tables: {"grid from guest1": {set: [["(any)", "…", "closed", "open", "DIFFERS"]]}}
```

Start with the grids, from every vantage in your plan:

```bash on:ext-assessor
assess grid --save
```

Then the rest: `assess logcheck --save` on `log1`, after running **Test your defense: forbidden probes from the Internet**; `assess rh0 app1 8080` on `staff1`; **Test your defense: path traversal on web1** and a clean `curl` to `192.0.2.80` and `[2001:db8:1:20::10]` from `ext-assessor`; and the high availability (HA) test.

For the HA test, start **HA test from admin1 (30 s)** in **Tests**. Then, within a few seconds, fail `fw-a` and bring it back:

```bash on:fw-a
pkill -x keepalived; sleep 12; keepalived -D
```

When a test differs from the plan, examine to explain it: the rule set of the firewall in the path (`nft list ruleset`), its counters, its logs. Explaining is how you write a finding an engineer can act on, and how you know which requirement failed. A firewall's files are where you look for *why*, never instead of the test.

**Predict.** If a probe differs only over IPv6, is that one finding or half of one?

### What happened

Your evidence folder on each node holds what you ran. Some tests passed and some didn't: the contractor's checklist was not right everywhere. Note, for each failure, the node, the IP version, the addresses and ports, and which firewall's rule set explains it.

The answer to the prediction: a whole one. The plan says "for IPv4 and IPv6 alike", so a failure in either version fails the requirement.

```quiz
question: "A grid line from staff1 says DIFFERS. What do you need before it becomes a finding?"
choices:
  - text: "The requirement it breaks, and enough detail to find it again: the vantage, the target, the port and the IP version"
    correct: true
    why: "A finding is for a reader who wasn't there."
  - text: "The firewall's rule that causes it, or it doesn't count"
    why: "Explaining helps the fix; the failed test alone is the finding."
  - text: "A second assessor to confirm it"
    why: "The saved output is the evidence anyone can rerun."
```

## Part 3 — Write the findings

### The idea

One block per requirement a test failed, in `/root/findings.txt` on `admin1`. Only the rows that failed: a passing row isn't a finding.

```text
requirement: V-nnnnnn
finding: from <node>, <what answered or didn't>, <IPv4/IPv6>; <the firewall and what its rules do>
severity: <as the checklist row gives it>
evidence: <node>:/root/evidence/<file>
```

```show
title: "A worked example: from a flagged rule to a record line"
text: "Step through how one result in the policy-review lab became one line of its review record. It is the same idea as a finding here: what you saw, what it is about, and who acts on it."
simplifies: "One of policy-review's eleven findings; its note is cut to the ticket, and nft-review's comment line is left out. Its record has an action and an owner where findings.txt has a severity and evidence."
scene:
  type: table
  from: "real run of firewall-policy-review, pinned image, Dec 21: nft-review, record.txt after Task 1"
tables:
  "policy-review: nft-review on fw1":
    columns: [rule, chain, hits, finding, why]
    rows:
      - ["52", forward, "85560", too-broad, "any protocol, any port"]
  "Example from policy-review, not this assessment":
    columns: [field, value]
    rows: []
simulate:
  - caption: "The test: nft-review read November's hit counts on fw1. Rule 52 in the forward chain matched 85560 times and accepts any protocol on any port. Like a grid line that says DIFFERS, it is a lead, not yet a finding."
    mark: {"policy-review: nft-review on fw1": {"52": bad}}
  - caption: "What it is about: the record names the rule by its handle and chain, so a reader can find it again. In findings.txt, the requirement's Vul ID does that job."
    tables: {"Example from policy-review, not this assessment": {set: [["handle;chain", "52;forward"]]}}
  - caption: "What is wrong, in the review's own words: one of its five kinds of finding, too-broad, and a note with the reason. The vendor ticket that asked for the rule was closed in 2023."
    tables: {"Example from policy-review, not this assessment": {set: [["finding", "too-broad"], ["note", "TKT-118 closed in 2023"]]}}
  - caption: "What happens next: an action, and the owner who agreed to it. Nobody owns rule 52 any more, so the owner is nobody. In findings.txt, the checklist row's severity goes here instead."
    tables: {"Example from policy-review, not this assessment": {set: [["action", "remove"], ["owner", "nobody"]]}}
  - caption: "The proof stays where it was saved: November's counters in fw1:/root/review/month.json, kept before anything changed. Your evidence: field points at your own saved test output the same way."
    mark: {"policy-review: nft-review on fw1": {"52": info}}
```

**Task 1.** Write `/root/findings.txt` on `admin1`, one block per failed requirement, with all four fields. Open it with `nano /root/findings.txt` or write it with a here-document (`cat > /root/findings.txt <<'F'` … `F`). Take the severity from the row (`grep -A2 "^\[V-206694\]" /root/plan/checklist.txt` prints one). Then correct the checklist: for each failed row, `assess mark <Vul ID> Open "<what you found; evidence>"`.

### What happened

The findings file is the assessment's result: the owner can hand each block to an engineer. The checklist now tells the truth too. A row marked `Open` stays honest even after the fix: a reviewer who later sees the fixed rule knows why it changed.

```quiz
question: "One failed test breaks two requirements in the checklist. How many findings?"
choices:
  - text: "Two, one per requirement, both pointing at the same evidence"
    correct: true
    why: "Each checklist row gets its own verdict; the evidence may be shared."
  - text: "One, under the higher severity"
    why: "The checklist is per requirement; merging loses a row."
  - text: "None until it is fixed"
    why: "A finding records what is, not what will be."
```

## Part 4 — Fix, and show nothing broke

### The idea

Now you are the owner's engineer. Fix each finding on the firewall concerned, in the part files the series used: `/etc/fw/site.d/*.nft` on `fw-a` and `fw-b` (the same files on both), `/etc/fw/core.d/*.nft` on `fw-core`. Reload with `nft -f /etc/fw/site.nft` or `nft -f /etc/fw/core.nft`. A setting outside nftables is fixed where the series set it.

A fix that closes a hole by closing too much is a new finding. Each fix has a **baseline**: a required flow near the one you changed, tested before and after. The lab's checks named `Baseline:` pass now, and must still pass when you are done.

```show
title: "A fix and its baseline"
text: "Step through retesting after a fix, with the baseline beside it."
simulate:
  - caption: "Before the fix: the failing test, and its baseline (a planned flow on the same path), both run and saved."
    send: [{path: [guest1, fw-core, sw-tr, fw-a, sw-dmz, proxy1], label: "the planned flow", color: "#2b8a3e"}]
  - caption: "After the fix: the failing test now gives the plan's answer."
    ports: {fw-core:eth3: {text: "fixed", tone: ok}}
  - caption: "And the baseline still does: the planned flow on the same path is still open. Only then is the finding closed."
    send: [{path: [guest1, fw-core, sw-tr, fw-a, sw-dmz, proxy1], label: "the planned flow", color: "#2b8a3e"}]
```

**Task 2.** Fix every finding, then rerun your whole test plan, not only the tests that failed. Save the outputs again: the new files are the evidence that each finding is closed.

### What happened

Every test from your plan now gives the plan's answer, and every baseline still passes. Mark the fixed rows on `admin1` with their new evidence (`assess mark <Vul ID> "Not a Finding" "fixed: <what>; retested: <file>"`, with the original finding kept in `--comments`).

```quiz
question: "Why rerun the whole test plan after the fixes, not only the tests that failed?"
choices:
  - text: "A fix can change paths other tests cover; only the whole plan shows the site meets it now"
    correct: true
    why: "The baselines catch the nearest flows; the full rerun catches the rest."
  - text: "Because the old evidence files are deleted by the fix"
    why: "They stay; the new ones sit beside them, with a later time."
  - text: "Because the checks run the tests anyway"
    why: "The checks are this lab's grading; the assessment's evidence is yours."
```

## Summary

- A checklist filled in by the builder is a claim. You tested every row yourself instead of accepting it.
- The three methods, examine, interview and test, each catch a different kind of failure, so an assessment that uses only one inherits its blind spot.
- A firewall rule is tested from a host in the zone the traffic comes from, aimed at the other zone, over both IP versions.
- When a test differs from the plan, the rules, counters and logs explain why. They never replace the test.
- You wrote each finding for someone who wasn't there: the requirement, what you saw and from where, the severity, and the evidence.
- You fixed each finding, ran the whole test plan again, and checked that the required flows nearby still worked.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Examine | Review documents, mechanisms or activities | Examine, interview, test |
| Interview | Discuss the controls with people; here, the contractor's checklist | Examine, interview, test |
| Test | Exercise a mechanism and compare its actual state with the desired one | Examine, interview, test |
| Satisfied, other than satisfied | The two results a determination can have | Examine, interview, test |
| Finding | A requirement that a test failed, written so that an engineer can act on it | A finding a reader can act on |
| Severity | How serious a failed requirement is, taken from the checklist row | A finding a reader can act on |
| Evidence | The file that holds a test's output, or the test to rerun | A finding a reader can act on |
| Vantage | The host a test runs from, which decides which rows it can judge | Part 1 — Plan the assessment |
| Baseline | A required flow near the one you changed, tested before and after a fix | Part 4 — Fix, and show nothing broke |

## Verify

```console
labctl check firewall-site-assess
```

## Security lens

- The site's owner had a checklist that said every requirement was met, and it wasn't. A checklist row without the assessor's own test is an opinion.
- An assessor who tests only the paths that are used every day confirms what everyone already knows. An attacker tries every path, in both IP versions.
- A finding is useful to an attacker too. Keep findings files with the same care as the rule sets they describe, and close them before you publish them.

## Further consideration

1. Which of your tests would you automate to run every night, and which need a person (the failover, for one)?
2. The checks here judge only what the assessor's nodes can see. Name one requirement in the checklist that no test from a host can fully decide, and how you would assess it instead.

## Reference

- [NIST SP 800-53A Rev. 5, Assessing Security and Privacy Controls in Information Systems and Organizations](https://csrc.nist.gov/pubs/sp/800/53/a/r5/final) (January 2022): §2.4.2 the examine, interview and test methods; §3.3 satisfied and other than satisfied (Concepts)
- [Firewall SRG](https://stigviewer.com/stigs/firewall_security_requirements_guide/2026-05-23/finding/V-206694), [IDPS SRG](https://stigviewer.com/stigs/intrusion_detection_and_prevention_systems_security_requirements_guide/2025-09-22/finding/V-206864) and [NDM SRG](https://stigviewer.com/stigs/network_device_management_security_requirements_guide/2026-05-23/finding/V-264304) on stigviewer.com: the checklist rows, their titles and severities (Parts 1 and 3)
- [nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html): reading rule sets and counters while explaining a failed test (Part 2)
- Karen Scarfone and others, [NIST SP 800-115, Technical Guide to Information Security Testing and Assessment](https://csrc.nist.gov/pubs/sp/800/115/final), September 2008: §2.3, comparing tests and examinations; techniques with their benefits and limitations (Concepts)
