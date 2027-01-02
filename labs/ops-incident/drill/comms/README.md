# Comms: the service owner, the status page and a correction

## Introduction

**What it is, and the problem it solves.** While the engineers work, the people who depend on the shop are
waiting to hear. The service owner has her own team and the customer service desk asking her questions, and
customers read the public status page. If nobody tells them, they fill the silence themselves, and a wrong
first note stays wrong until someone corrects it in the open. This lab is the communications lead's half of the
incident: updates on a cadence, a status page whose state claims no more than you know, and a correction.

**Where it came from.** `inc-primer` tells how incident command came from fire crews to computers, and
`inc-reading-comms` tells where the public guides and the status page as a service came from. The status page
in this lab is Gatus, an open-source (Apache-2.0) health-check and status page program
([Gatus](https://github.com/TwiN/gatus)).

**Where this lab fits.** This is the third of the four labs of the drill series `inc-drill` in module
`ops-incident`. It follows `inc-drill-command`, where customers got the shop back, on the same network and the
same incident, and `inc-drill-handover` follows it.

## Before you start

- `inc-drill-command`: customers are back since sam drained edge1 (moved its traffic to edge2); the cause is not
  confirmed.
- `inc-reading-comms`: the three parts of an update, cadence by severity, the status page's four states, and
  correcting an update openly.

## Scenario

The shop loads again for every customer, because all traffic now goes through edge2. Nobody has confirmed the
cause. You are still commander, and communications lead too: nobody else has that role.

Two audiences are waiting. priya, the shop's service owner, has the shop team and the customer service desk asking
her what is going on. Customers are reading the public status page, where priya put a first note when the phones
started ringing: "The shop is down." That note was posted before anyone knew who was affected, and it is not
quite true.

The nodes are the same as in `inc-drill-declare`. The status page is **Status page (Gatus)** on `mon`'s **Web
pages** row.

### What's real here, and what isn't

- **The status page is Gatus**, an open-source status page. Its two shop rows ("customers on isp1", "customers on
  isp2") are fed every 10 seconds from the customer probes, so the page shows what customers get, not what the
  servers think of themselves.
- **The link from the ticket to the page is small.** `status-sync` on `mon` reads the incident ticket's
  `/status <state>: <message>` comments and turns the newest one into Gatus's announcement; older ones move to
  the page's history. The `statuspage` account confirms each one in the ticket. A real team uses its status
  page's own editor or interface the same way.

## Concepts for this lab

### Two audiences, one truth

The service owner and the customers need the same facts, written for different readers:

| | priya (service owner) | customers (status page) |
|---|---|---|
| what she or they need | enough to answer the shop team and plan: who is affected, what you are doing, when she hears next | whether to wait or try later, and that someone is on it |
| names | internal names are fine (edge1, isp1, change numbers) | no internal names, no guesses, no blame: PagerDuty's customer liaison guide puts it as "never lie, and never guess" |
| where | a comment `Update for @priya` with `Impact:`, `Doing:` and `Next update:` | a comment `/status <state>: <message>` |
| how often | the cadence of the severity: every 30 minutes at SEV-2 | the same |

Both carry the three parts from `inc-reading-comms`: the impact now, what is being done, and when the next update
comes. The third part matters most when nothing has changed: the reader knows when to look again, instead of
asking you.

### A state that claims no more than you know

The status page's four states each make a claim (Atlassian Statuspage's definitions, `inc-reading-comms`):

| State | It claims |
|---|---|
| investigating | we see the symptoms; the cause is not known |
| identified | the cause is found; a fix is being worked on |
| monitoring | a fix is in place, and we are watching |
| resolved | the cause is gone and the service is back to normal |

Copperleaf's status page shows investigating and identified as an outage, monitoring as a warning, and resolved as
operational. Right now customers are served again but the cause isn't confirmed: "identified" would claim more
than you know, and the check of Task 2 refuses it until the cause is dealt with. Say what is true in the message
("the shop loads again for every customer; we are watching it closely while we finish the fix") under the state
that fits it.

### Correcting the record

priya's first note says the shop is down. For customers on isp2 it never was. The fix is not a quiet edit: those
who read the first note would keep believing it. Post a new update that says what was wrong and what is right.
On a status page whose history stays visible, the correction sits next to what it corrects.

```show
title: "The status page, update by update"
text: "Step through the updates of this incident's status page, and what each one claims."
simplifies: "Messages shortened. Each new update becomes the announcement; the earlier ones stay in the page's history."
scene: {type: table, from: "inc-reading-comms; Atlassian Statuspage incident states; Gatus announcements"}
tables:
  page:
    columns: [update, state, says]
    rows:
      - ["1 (priya)", "", ""]
      - ["2 (you)", "", ""]
      - ["3 (you)", "", ""]
simulate:
  - caption: "priya's first note: the shop is down. Posted fast, before anyone knew the scope. Right that something is wrong, wrong about who."
    tables: {page: {set: [["1 (priya)", investigating, "the shop is down"]]}}
    mark: {page: {"1 (priya)": warn}}
  - caption: "Your correction: not everyone is affected; customers of some providers can't load the shop. Same state, because the cause is still unknown."
    tables: {page: {set: [["2 (you)", investigating, "correction: only some"]]}}
    mark: {page: {"2 (you)": ok}}
  - caption: "Once customers are served again: monitoring, with a message that says the shop loads and you are watching, and when the next update comes."
    tables: {page: {set: [["3 (you)", monitoring, "loads again; next in 30 min"]]}}
    mark: {page: {"3 (you)": ok}}
```

### Your tools

| Command (on `ctl`) or page | What it does |
|---|---|
| `inc say "$(printf 'Update for @priya\nImpact: …\nDoing: …\nNext update: …')"` | an update for priya; `printf` turns each `\n` into a new line. priya answers whether it has all three parts |
| `inc say '/status monitoring: …'` | a status page update; `statuspage` confirms it in the ticket with what the page now shows |
| **Status page (Gatus)** on `mon` | the shop's two rows and the announcement; **Past Announcements** holds the earlier ones |
| `inc show` | the ticket, with priya's and statuspage's answers |

## Part 1 — Updates for priya

### See it

priya asked in the ticket who the communications lead is. An update for her is a comment that starts with
`Update for @priya` and has three lines. `printf` turns each `\n` into a new line, so one command posts it:

```console
inc say "$(printf 'Update for @priya\nImpact: …\nDoing: …\nNext update: …')"
```

| Part | Meaning |
|---|---|
| `"$( … )"` | run the command inside and use what it prints as one argument |
| `printf '…\n…'` | print the text, with `\n` as a line break |
| `Impact:` | who can't do what now, and since when |
| `Doing:` | what is being done, without guesses |
| `Next update:` | when priya hears next, at the cadence of the severity or sooner |

```show
title: "One update, three parts"
text: "Step through an update for priya, part by part."
simplifies: "Example wording; write your own from the ticket."
scene: {type: table, from: "inc-reading-comms (the three parts); ops/tracker README"}
tables:
  update:
    columns: [part, says]
    rows:
      - [Impact, ""]
      - [Doing, ""]
      - [Next update, ""]
simulate:
  - caption: "Impact: who, what, since when. The scope is the probes', not a guess."
    tables: {update: {set: [[Impact, "isp1's customers, since …Z"]]}}
    mark: {update: {Impact: bad}}
  - caption: "Doing: what is true now. Customers are back through edge2; the cause is not confirmed, so say so."
    tables: {update: {set: [[Doing, "traffic moved; cause open"]]}}
    mark: {update: {Doing: warn}}
  - caption: "Next update: SEV-2 means every 30 minutes, or sooner if anything changes."
    tables: {update: {set: [[Next update, "in 30 minutes"]]}}
    mark: {update: {Next update: ok}}
```

### Do it

**Task 1.** Send priya two updates, each with its three parts: one now, and one later in the incident that says
what has changed since (here, at least 30 seconds later: the drill compresses time).

When it's done, two different updates for priya, at least 30 seconds apart and each with all three parts, are in
the ticket. The **Checks** panel tests it.

### What happened

Two updates in the ticket, and priya's answers (from `inc show` in a run of this lab, where the reference solution
sent the second update 36 seconds after the first):

```text
--- you, 2026-12-25T22:10:41Z:
Update for @priya
Impact: customers whose Internet provider is isp1 could not load the shop from 2026-12-25T21:49:28Z; customers on isp2 were not affected.
Doing: we moved all traffic to our second Internet connection, and the shop loads for every customer again. We are still looking for the cause.
Next update: in 30 minutes, or sooner if anything changes.

--- priya, 2026-12-25T22:10:45Z:
Thanks, that's what I need; I'll pass it to the shop team and wait for the next one.

--- you, 2026-12-25T22:11:17Z:
Update for @priya
Impact: none right now; the shop has answered every customer probe since the traffic moved.
Doing: we are checking last night's change to edge1 before we undo the traffic move.
Next update: in 30 minutes, or when the cause is confirmed.

--- priya, 2026-12-25T22:11:21Z:
Thanks, that's what I need; I'll pass it to the shop team and wait for the next one.
```

Each update answers priya's three questions without network words: who can't load the shop (customers of one
provider), what is being done, and when she hears next. The second one is shorter, because less has changed.

```quiz
question: "Thirty minutes after your last update to priya, nothing has changed. What do you send?"
choices:
  - text: "Nothing: an update with no news wastes her time"
    why: "Your last update promised the next one. Silence makes priya ask you, or guess, and the shop team asks her."
  - text: "An update that says the impact is unchanged, what you are doing, and when the next one comes"
    correct: true
    why: "The three parts still hold. \"No change\" is news to someone waiting, and the next-update line tells her when to look again."
  - text: "Only an update once the cause is found"
    why: "The cadence follows the severity (every 30 minutes at SEV-2), not the diagnosis; the cause may take hours."
```

```quiz
question: "Why does the check refuse two updates for priya with the same text, or two sent in the same second?"
choices:
  - text: "Because each update must report what changed since the one before"
    correct: true
    why: "An update is a report on the incident at a point in time. A copy, or two at once, gives priya nothing new to pass on."
  - text: "Because Gitea rejects duplicate comments"
    why: "Gitea accepts any comment, copies included; the rule is the team's, not the tracker's."
  - text: "Because priya's bot only answers the first update"
    why: "priya answers updates that have all three parts; the rule about change over time is about what she needs."
```

## Part 2 — The status page

### See it

Open **Status page (Gatus)**. The two shop rows are the customers' view; the announcement at the top is the
newest `/status` comment. A status update is one comment:

```console
inc say '/status monitoring: The shop loads again for every customer. We are watching it closely while we finish the fix. Next update in 30 minutes.'
```

| Part | Meaning |
|---|---|
| `/status` | the start status-sync looks for |
| `monitoring` | the state: investigating, identified, monitoring or resolved |
| after the colon | the message customers read: no internal names, no guesses, no blame, and when the next update comes |

```show
title: "From a comment to the status page"
text: "Step through one /status comment on its way to the page."
simplifies: "status-sync polls every few seconds; the page reloads its configuration by itself."
stage:
  nodes:
    you: {at: [70, 140], icon: "🧑", label: "you"}
    ticket: {at: [260, 140], icon: "🗂", label: "the ticket"}
    sync: {at: [450, 140], icon: "🔁", label: "status-sync"}
    page: {at: [640, 140], icon: "📢", label: "Gatus page"}
  links:
    - you-ticket
    - ticket-sync
    - sync-page
simulate:
  - caption: "You comment /status monitoring: … on the incident."
    send: [{from: you, to: ticket, label: "/status", color: "#1c7ed6"}]
  - caption: "status-sync on mon reads the newest /status comment of the incidents labeled incident."
    send: [{from: ticket, to: sync, label: "read", color: "#868e96"}]
  - caption: "It writes Gatus's announcement (monitoring shows as a warning); the earlier one moves to Past Announcements. statuspage confirms in the ticket."
    send: [{from: sync, to: page, label: "announce", color: "#2f9e44"}, {from: sync, to: ticket, label: "confirmed", color: "#2f9e44"}]
```

### Do it

**Predict.** Customers are served again, the cause is not confirmed. Which state is true, and which would claim
too much?

**Task 2.** Take the status page from priya's first note to monitoring, in order, each update in customers' words
(no internal names) and saying when the next one comes.

When it's done, your status updates go in order up to monitoring, claim no more than is known, name nothing
internal, and each says when the next one comes. The **Checks** panel tests it.

### What happened

On `mon`, `status-sync` turned each `/status` comment into a Gatus announcement. `cat /etc/gatus/announcements.yaml`
in a run of this lab, after the updates of this Part and the next:

```text
announcements:
  - {timestamp: 2026-12-25T21:49:56Z, type: outage, archived: true, message: "Investigating: The shop is down. We are looking into it."}
  - {timestamp: 2026-12-25T22:11:18Z, type: outage, archived: true, message: "Investigating: Correction: the shop is not down for everyone. Some customers, depending on their Internet provider, cannot load it; others can. We are working on it. Next update in 30 minutes."}
  - {timestamp: 2026-12-25T22:11:24Z, type: warning, archived: false, message: "Monitoring: The shop loads again for every customer. We are watching it closely while we finish the fix. Next update in 30 minutes."}
```

Only the newest is current (`archived: false`); the earlier ones stay on the page under past announcements, so a
reader can follow what was said and when. Monitoring shows as a warning, not as an outage: customers are served,
the incident is not over. The page's own rows agree (`curl -s http://mon:8080/api/v1/endpoints/statuses | jq -c
'.[] | [.name, [.results[-3:][] | .success]]'`, the last three results of each row):

```text
["web1",[true,true,true]]
["web2",[true,true,true]]
["customers on isp1",[true,true,true]]
["customers on isp2",[true,true,true]]
```

```quiz
question: "Why does Copperleaf's status page show monitoring as a warning, not as operational?"
choices:
  - text: "Because cust1's probe still fails now and then"
    why: "Both probes answer since the drain: the page's own rows show three successes each."
  - text: "Because Gatus shows the newest announcement as a warning, whatever its state"
    why: "The type follows the state: investigating and identified show as an outage, resolved as operational."
  - text: "Because customers are served again, but the incident isn't over: the fix is still being worked on"
    correct: true
    why: "Monitoring claims a fix is in place and being watched. Operational would claim it is over, which isn't true yet."
```

```quiz
question: "A draft status update reads: \"web1 and web2 are fine and sam is on it; next update in 30 minutes.\" What is wrong with it?"
choices:
  - text: "Nothing: it is precise, and it says when the next update comes"
    why: "Precise for the team, but customers don't know web1, web2 or sam, and the page is public."
  - text: "It uses internal names, and it says nothing about what customers see"
    correct: true
    why: "The page gets no internal names, no guesses and no blame. Say what customers see, in their words: some customers can't load the shop."
  - text: "It should use the state identified, since someone is working on it"
    why: "Identified claims the cause is found. Someone working on it is true in every state."
```

## Part 3 — Correct the first note

### The idea

priya's note said the shop is down. The probes say it was down only for customers behind isp1. The correction is a
new update that says what was wrong, under the state that was true then (investigating: the cause was unknown),
before or alongside the newer state.

```show
title: "A correction, not an edit"
text: "Step through what readers of the page see with a quiet edit and with a correction."
simplifies: "Two readers: one who saw the first note, one who comes later."
scene: {type: table, from: "inc-reading-comms (correcting an earlier update)"}
tables:
  readers:
    columns: [reader, quiet edit, correction]
    rows:
      - [saw the first note, "", ""]
      - [comes later, "", ""]
simulate:
  - caption: "Someone who saw 'the shop is down': after a quiet edit, they still believe it. A correction tells them it changed."
    tables: {readers: {set: [[saw the first note, "still believes it", "learns it changed"]]}}
    mark: {readers: {saw the first note: warn}}
  - caption: "Someone who comes later sees the right scope either way, and with a correction, the history that explains it."
    tables: {readers: {set: [[comes later, "right scope", "scope and history"]]}}
    mark: {readers: {comes later: ok}}
```

### Do it

**Task 3.** Correct priya's first note on the status page with an update that says it is a correction, what was
wrong and what is right: who is really affected.

When it's done, one of your status updates, posted after priya's note, corrects it and says who is affected. The **Checks** panel tests it.

```quiz
question: "Why post a correction instead of quietly changing priya's first note?"
choices:
  - text: "Readers of the first note keep believing it unless something tells them it changed"
    correct: true
    why: "A quiet edit fixes the page for newcomers only. A correction reaches those who saw the first note, and the history shows what was said when."
  - text: "Corrections count toward the update cadence, and edits don't"
    why: "The cadence is about how often readers hear from you; a correction can be one of those updates, but that isn't why it is a new update."
  - text: "The status page can't change an update once it is posted"
    why: "Many status pages can edit text. The reason is the readers, not the tool."
```

```quiz
question: "Which state does the correction go under?"
choices:
  - text: "identified, because you now know who is affected"
    why: "Knowing the scope isn't knowing the cause. Identified claims the cause is found."
  - text: "investigating, because the cause was still unknown"
    correct: true
    why: "The state says what is known about the cause. The correction fixes the scope, under the state that was true when it was posted."
  - text: "resolved, because it closes priya's wrong note"
    why: "Resolved says the incident is over for customers. A correction of one note isn't the end of the incident."
```

## Summary

- The service owner and the customers need the same facts, written for different readers.
- Every update carries the impact now, what is being done, and when the next one comes.
- The cadence follows the severity, not the diagnosis. An update with no news still goes out, because the last one promised it.
- A later update says what has changed since the one before.
- A status page state claims something about the cause and the fix. Pick the one that claims no more than you know.
- Internal names are fine for the service owner. The public page gets none, and no guesses and no blame.
- A wrong update is corrected by a new one that says what was wrong and what is right, next to it in the history.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Service owner | the person between the team and the business, who needs to know who is affected, what is being done and when the next update comes; here priya | Two audiences, one truth |
| Investigating | the state that says we see the symptoms and the cause is not known | A state that claims no more than you know |
| Identified | the state that says the cause is found and a fix is being worked on | A state that claims no more than you know |
| Monitoring | the state that says a fix is in place and we are watching | A state that claims no more than you know |
| Resolved | the state that says the cause is gone and the service is back to normal | A state that claims no more than you know |
| Correction | a new update that says what was wrong and what is right | Correcting the record |
| Quiet edit | changing an old update in place, so its first readers never learn it changed | Correcting the record |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check inc-drill-comms
```

## Security lens

- A status page is public. Never put internal names, addresses, or details of a security weakness on it; an
  attacker reads status pages too. If an outage turns out to be an attack, the security team decides what is said
  (`soc-reading-incident-response`).
- Only the accounts that may speak for the company should be able to post `/status` comments. Here anyone with
  access to `ops/tracker` can: a real team limits it.

## Further consideration

1. priya posted the first note before there was a communications lead. Was that wrong? What would you put in the
   process so the first note is fast and right?
2. The status page shows the two providers' customers as separate rows. What does that tell customers that a
   single "shop" row wouldn't, and is any of it too much?

## Reference

- [Atlassian Statuspage, create an incident](https://support.atlassian.com/statuspage/docs/create-an-incident/): the four states (Concepts)
- [Atlassian, incident communication best practices](https://www.atlassian.com/incident-management/incident-communication): audiences, cadence, saying when the next update comes (Concepts)
- [PagerDuty incident response guide: Customer Liaison](https://docs.pagerduty.com/ops-guides/incident-response-guide/customer-liaison): "never lie, and never guess" (Concepts)
- [Gatus README](https://github.com/TwiN/gatus): Apache-2.0; health checks and a status page (Introduction); external endpoints and announcements (Part 2)
