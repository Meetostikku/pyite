# When the incident gets bigger

## Introduction

**What it is, and the problem it solves.** A mitigation can make an incident feel finished while it is not. The
customers are served again, the status page says so, and the team relaxes, yet the fix usually gave something up,
and what was given up can fail next. When it does, the incident grows: more customers, a higher severity, and
people who weren't needed before. Escalating well means seeing that coming, raising the severity when the impact
grows, paging the person you need by name, and closing only when the exit criteria you set are met.

**Where it came from.** `inc-primer` tells how incident command came from fire crews to computers, and the drill
series `inc-drill` ran one incident from the page to the close. Escalation has its own rules in the public guides.
PagerDuty's says that if you are unsure between two severities, treat it as the higher one, and "Never hesitate to
page" ([PagerDuty: Severity Levels](https://docs.pagerduty.com/ops-guides/incident-response-guide/severity-levels),
[During an Incident](https://docs.pagerduty.com/ops-guides/incident-response-guide/during-an-incident)).

**Where this lab fits.** This lab comes after the four drill labs in module `ops-incident`, on its own network, built
like the drill's. It starts where `inc-drill-command` ended, and `inc-troubleshooting` follows it.

## Before you start

- `inc-drill` (all four labs): declaring, commanding through the ticket, the drain, the status page and the close.
  This lab starts where `inc-drill-command` ended, and plays those first minutes for you.
- `inc-primer`: severity by customer impact, the roles, mitigation before cause.
- `inc-reading-comms`: who needs to know what, and the status page's states.
- `bgp-primer` or any Border Gateway Protocol (BGP) lab: what a BGP session is and what happens to its routes when
  it goes down.

You should also remember what a drain does: it moves traffic off an edge router without cutting anything off.

## Scenario

Half an hour ago Copperleaf Outfitters' change CHG-1014 went out in the deploy window, and customers behind isp1
stopped loading the shop. You declared a SEV-2 incident, and sam drained `edge1`: every customer reaches the shop
again, all of them through `edge2` and its circuit to `isp2`. Nobody knows yet whether CHG-1014 is the cause.

The shop is up, so the incident feels nearly over. It isn't. In this lab the one path that is left starts to fail,
and the incident grows from "some customers, mitigated" to "every customer". You run it as commander: record the
risk, decide the severity, escalate, tell customers, bring back the path you control, and close only when the
numbers say it is over.

| Node | Role | Address on the ops network |
|---|---|---|
| `ctl` | your workstation: `inc`, `pr`, `ssh` to the routers | `192.168.0.10` |
| `git` | Gitea with its runner (the deploy pipeline) and the colleagues (pyite-bots) | `192.168.0.11` |
| `mon` | Prometheus, Alertmanager, the pager (pyite-pager), ntfy, the status page (Gatus), dana's pager app | `192.168.0.12` |
| `edge1`, `edge2` | the edge routers (FRR), BGP to isp1 and isp2, autonomous system (AS) 64500 | `192.168.0.1`, `.2` |
| `core1`, `core2` | the core routers (FRR), Open Shortest Path First (OSPF), one shop local area network (LAN) each | `192.168.0.3`, `.4` |
| `isp1`, `isp2` | the Internet providers, AS 64511 and AS 64512; they peer with each other | — |
| `web1`, `web2` | the shop's web servers, `198.51.100.10` and `198.51.100.74` | `192.168.0.31`, `.32` |
| `cust1`, `cust2` | a customer behind each provider (`203.0.113.10`, `192.0.2.10`), running ops-probe | `192.168.0.41`, `.42` |

| Link | Addresses | What runs on it |
|---|---|---|
| edge1–isp1 | `100.64.1.1`, `100.64.1.0` (/31) | eBGP, AS 64500–AS 64511 |
| edge2–isp2 | `100.64.2.1`, `100.64.2.0` (/31) | eBGP, AS 64500–AS 64512 |
| isp1–isp2 | `100.64.0.0`, `100.64.0.1` (/31) | eBGP between the providers |
| edge1–edge2 | `10.0.0.6`, `10.0.0.7` (/31) | OSPF area 0; iBGP between the loopbacks `10.255.0.1` and `10.255.0.2` |

### What's real here, and what isn't

- **The first minutes are a replay.** When the lab starts, `ctl` runs `inc-replay`: it waits for the deploy
  window to break the shop for cust1, then declares, acknowledges the page, asks sam to drain edge1 and posts the
  status update, as you did in `inc-drill`. It takes three to four minutes. Every comment is real and was written
  at the time it shows. Watch it with `inc show`, or the **Tests** entry **The incident ticket**. The Baseline
  check passes when the incident is yours.
- **The colleagues are rules** (pyite-bots on `git`, `cat /etc/pyite-bots/rules.yaml` there), and sam's answers run
  real commands. **dana** is a script too: `dana-phone` on `mon` acknowledges the pages sent to her, joins the
  ticket and relays what isp2's network operations center (NOC) tells her. What she says is fixed text; *when* she
  says it comes from the pager and the probes.
- **isp2's trouble is the lab's.** In real life a provider's fault arrives when it likes, and you can't see inside
  their network. Here the **Tests** entry **Part 2: isp2's trouble begins** starts one when you are ready; it lasts
  about 15 minutes. You fix nothing on isp2, and you don't need to know what is wrong there: you see what customers
  and your own routers see, and you run the incident around it.

## Concepts for this lab

### A mitigation leaves a risk behind

A **mitigation** stops the customers' pain without removing the cause (`inc-drill-command`). It is almost always a
trade: you give something up to get customers back. The drain gave up edge1. Before it, Copperleaf had two ways into
the shop, one per provider; any one could fail and customers would still get in. After it, every customer, on
either provider, comes in through one path:

| Before the drain | After the drain |
|---|---|
| isp1's customers: isp1 → edge1 | isp1's customers: isp1 → isp2 → edge2 |
| isp2's customers: isp2 → edge2 | isp2's customers: isp2 → edge2 |
| one path can fail, the other carries on | edge2, its circuit or isp2 fails: nobody gets in |

That is the **residual risk**: what can still go wrong while the mitigation holds. It is not a guess about
something unlikely. It is a plain statement of what the incident now depends on, so that everyone reading the record
knows what would make it worse, and the commander can decide whether to accept it, watch it, or remove it.

Writing it down matters for three readers. The next commander, if you hand over, needs it to know what to watch. The
people on the providers' side need it if you call them. And the postmortem needs it: "we ran on one path for forty
minutes" is often the most useful line in a review, because it is where the next outage would have come from.

```show
title: "Two ways in, then one"
text: "Step through the paths into the shop before and after the drain."
simplifies: "Only the traffic into the shop is drawn; the replies leave through the same edge in each case."
scene: {type: table, from: "configs/edge1.conf, edge2.conf, isp1.conf, isp2.conf; ops/edge-drain.sh in netops/network"}
tables:
  paths:
    columns: [customers, before the drain, after the drain]
    rows:
      - [isp1's (cust1), "", ""]
      - [isp2's (cust2), "", ""]
      - [if edge2 or isp2 fails, "", ""]
simulate:
  - caption: "Before the drain each provider's customers come in through their own provider and edge."
    tables: {paths: {set: [["isp1's (cust1)", "isp1 → edge1", ""], ["isp2's (cust2)", "isp2 → edge2", ""]]}}
    mark: {paths: {"isp1's (cust1)": ok, "isp2's (cust2)": ok}}
  - caption: "The drain makes isp1 prefer the way through isp2, so isp1's customers come in through isp2 and edge2 as well."
    tables: {paths: {set: [["isp1's (cust1)", "isp1 → edge1", "isp1 → isp2 → edge2"], ["isp2's (cust2)", "isp2 → edge2", "isp2 → edge2"]]}}
    mark: {paths: {"isp1's (cust1)": warn}}
  - caption: "With one path left, a failure of edge2, its circuit or isp2 takes the shop away from every customer: that is the residual risk."
    tables: {paths: {set: [["if edge2 or isp2 fails", "isp1's customers still get in", "nobody gets in"]]}}
    mark: {paths: {"if edge2 or isp2 fails": bad}}
```

### Severity follows the impact, and doesn't fall while you are mitigated

Copperleaf's severity table (`ops/tracker`'s README) picks the first row that is true for what customers see now.
PagerDuty's public incident response guide, which many teams copy, defines its levels the same way: a SEV-1 is a
critical issue "that warrants public notification and liaison with executive teams", a SEV-2 one "actively impacting
many customers' ability to use the product". It adds two rules a commander uses all the time: when unsure between
two levels, "treat it as the higher one", and anything above a SEV-3 is a major incident.

Read literally, the table gets awkward once the mitigation works: no probe fails, so the first true row is SEV-4
("no customer impact yet; a risk to watch"). Lowering the severity there would be a mistake, for three reasons:

| If you lowered it to SEV-4 now | What goes wrong |
|---|---|
| the cadence | SEV-4 needs no updates, so priya and the status page go quiet while the cause is still unknown |
| the attention | a SEV-4 is a risk to watch; people leave, and the incident's roles empty out |
| the record | the incident's peak impact (SEV-2) disappears from the field the postmortem and the metrics read |

So the tracker adds a rule under the table: **mitigated is not resolved**. The severity stays at the highest the
impact reached until the incident is resolved, and it goes *up* at once when the impact grows. PagerDuty's guide
says the same about the other direction: severities are not argued during an incident; a downgrade can happen in the
postmortem. Either way, the decision is a timeline entry with its reason, because "we kept SEV-2" is a decision too.

### Escalating: paging someone by name

The pager's rotation decides who is on call: here, you, then jo after 5 minutes without an acknowledgment, then
lee after 10 (`cat /etc/pyite-pager/pager.yaml` on `mon`). That chain exists for one purpose: making sure *somebody*
answers. It is not how a commander gets *more* people. When an incident grows, the commander pages the people the
incident now needs, by name, whether or not they are on call. PagerDuty's guide puts it bluntly: "Never hesitate to
page", and its commander's job description includes having the deputy page whoever is needed.

At Copperleaf the tracker's README says who: a SEV-1 pages **dana**, the head of infrastructure. She is in neither the
rotation nor the escalation chain. She holds the contracts with isp1 and isp2 and the providers' escalation contacts
above their NOCs, and she tells the business.

A page to her is an ordinary page with one difference: it is addressed
to her. `inc page dana '…'` on `ctl` sends the pager an alert with `?to=dana`, so the pager skips the rotation and
sends it to her ntfy topic; if she didn't acknowledge it, the pager's escalation would carry on to jo and lee as with
any page.

```show
title: "The rotation answers; the commander escalates"
text: "Step through who gets a page: the rotation for the alert, and a page by name for the SEV-1."
simplifies: "One alert and one page by name; a flapping fault really pages again and again."
stage:
  nodes:
    am: {at: [80, 150], icon: "🔔", label: "Alertmanager"}
    pager: {at: [280, 150], icon: "📟", label: "pyite-pager"}
    you: {at: [500, 60], icon: "🧭", label: "you (on call)"}
    jo: {at: [500, 150], icon: "👤", label: "jo, lee (escalation)"}
    dana: {at: [500, 250], icon: "🏢", label: "dana (by name)"}
    ctl: {at: [280, 290], icon: "💻", label: "ctl: inc page"}
  links:
    - am-pager
    - pager-you
    - pager-jo
    - pager-dana
    - ctl-pager
simulate:
  - caption: "The shop alert fires: the pager sends it to whoever the rotation has on call, you."
    send: [{from: am, to: pager, label: "ShopDownFromCustomer", color: "#e8590c"}, {from: pager, to: you, label: "page", color: "#e8590c"}]
  - caption: "You acknowledge it, so the escalation to jo and lee stops. Acknowledging means: I have it."
    send: [{from: you, to: pager, label: "ack", color: "#2f9e44"}]
  - caption: "The incident is now a SEV-1. You page dana by name from ctl: the pager skips the rotation and sends it to her."
    send: [{from: ctl, to: pager, label: "?to=dana", color: "#1c7ed6"}, {from: pager, to: dana, label: "page", color: "#1c7ed6"}]
  - caption: "dana acknowledges and joins the ticket. jo and lee are never paged: nobody left a page unanswered."
    send: [{from: dana, to: pager, label: "ack", color: "#2f9e44"}]
```

### Someone else's outage

isp2's trouble is a **third-party incident**: the fault is in a network Copperleaf doesn't run and can't see into.
You can't fix it, and you can't even confirm what it is, only what it does: BGP sessions that time out, probes that
fail. The commander's work changes shape:

- **Get the provider working on it**, through the contact path the contract gives (the NOC, and above it, the
  account's escalation contacts: dana's job here).
- **Plan as if it lasts.** A provider's "we're looking" gives no time. Whatever you control that removes your
  dependence on them (here: the path through isp1) is worth doing now, not after they call back.
- **Tell customers what they see, not whose fault it is.** "One of our Internet providers" is fine; a provider's
  name, a blame, or a guess about their cause is not (the tracker's status page rule: no internal names, no
  guesses, no blame).

### A flap, seen from your side

A BGP session is kept alive by KEEPALIVE messages. Each side offers a **hold time** in the message that opens the
session, and the session uses the lower of the two. If nothing arrives from the neighbor within it, the session is
given up and every route learned over it is withdrawn. The suggested hold time is 90 seconds, with keepalives at a
third of it (Request for Comments (RFC) 4271 §4.2, §4.4, §10).

When the neighbor is heard again, the session comes back and the routes are announced again. A session going down
and up again and again is a **flap**.

The hold timer is how a router notices that a neighbor has gone silent: when no KEEPALIVE, UPDATE or
NOTIFICATION message arrives within the hold time, the router sends a Hold Timer Expired notification and closes
the connection ([RFC 4271 §6.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.5)).

<details class="deeper"><summary>Going deeper: where the rules for the hold time are written</summary>

RFC 4271, the core specification of BGP version 4, was edited by Y. Rekhter, T. Li and S. Hares and
published in January 2006, replacing RFC 1771. Its acknowledgments trace the text back to RFC 1267 of
October 1991, by Kirk Lougheed and Yakov Rekhter ([RFC 4271 §2](https://www.rfc-editor.org/rfc/rfc4271.html#section-2)).

</details>

From Copperleaf's side a provider's flap has only symptoms, and the commander works from them:

| Where you look | What a flap looks like there |
|---|---|
| `show bgp summary` on edge2 (**BGP on edge2** in **Tests**) | the session to isp2 is Established for a short time, then not, then again; its up-time keeps restarting |
| the customer probes (**What cust1 sees**, **What cust2 sees**) | failures and successes taking turns, not one clean outage |
| the pager | the shop alert fires, resolves and fires again: several pages for one incident |
| the status page | the customers' view goes red and green |

A flap is worse than an outage in two ways. It hides from a quick look ("it works now"), and every time the routes
come back they can draw traffic onto the path that is about to fail again. Which customers it hurts depends on your
own routing, not on the provider: with edge1 drained, the path through isp2 is everybody's path.

### Exit criteria and the soak

To **resolve** is to say the customers' impact is over; the Site Reliability Engineering (SRE) Workbook defines
resolving as "mitigating the impact and/or restoring the service to its previous condition". After a flap, "it works
now" is the least reliable thing you can say: a flapping path works for twenty seconds of every minute.

So before resolving, the commander writes the
**exit criteria**: the conditions that must all be true to close, one per line, written down before you look at
whether they are met. Copperleaf's tracker asks for a comment that starts `Exit criteria:`.

Good exit criteria are things the probes or the network can show, not feelings:

| Weak | Measurable |
|---|---|
| "the shop seems fine" | "both customer probes load the shop at every probe for 10 minutes in a row" |
| "isp2 is fixed" | "isp2 confirms the fix, and both BGP sessions to isp2 have stayed up through the soak" |
| "edge1 is back" | "CHG-1014 reverted on main and on edge1; edge1 not drained" |

The **soak** is the clean period the first line names: how long customers must stay unaffected before you believe
it. Pick it against the fault: much longer than the quiet gaps you have seen between its failures, so a fault that
comes back can't hide inside the soak. In this lab's compressed time the checks accept 60 seconds or more and verify,
in Prometheus, that the probes really were clean for the soak you wrote before the moment you closed.

### Your tools

| Command (on `ctl`) or comment | What it does |
|---|---|
| `inc show`, `inc tl [--at time] text`, `inc say text` | read the incident, add a timeline entry, comment (as in `inc-drill`) |
| `inc sev SEV-n` | sets the ticket's Severity field (or edit the description in Gitea) |
| `inc page who text` | pages that person by name through the pager on `mon`, with the text as the page's summary |
| `inc ack` | acknowledges, as you, every open page the pager sent you |
| `/ask sam status`, `/ask sam rollback?` | sam reports the network's state, or what changed lately |
| `/sam roll back CHG-n`, `/sam restore edge1` | sam reverts a change through the pipeline, or undoes the drain |
| `/status state: text` | an update on the public status page (investigating, identified, monitoring, resolved) |
| `inc close` | closes the incident |

## Part 1 — The risk the mitigation left

### The idea

When the replay hands over (the Baseline check passes), the incident is mitigated: both probes answer. Read where
things stand before deciding anything:

```console
inc say '/ask sam status'
```

`inc say` posts its argument as a comment on the open incident; sam's bot answers with `inc-status`: each edge's BGP
sessions, the route each edge uses towards each customer, and each customer's probe success over the last minute.

| In sam's answer | What it tells you now |
|---|---|
| edge2's session to isp2: Established | the one path left is up |
| edge1's route towards `203.0.113.10` (cust1): blackhole | the drain moved the traffic, it didn't remove the suspect route |
| cust1 and cust2: 100 % | no customer impact right now |

```show
title: "What the record should say now"
text: "Step through the three facts the record needs after the mitigation."
simplifies: "Three facts; a real record would add who is doing what next."
scene: {type: table, from: "inc-status (sam's answer); ops/tracker README (severity, the rule under the table)"}
tables:
  now:
    columns: [question, answer]
    rows:
      - ["customers affected now?", ""]
      - ["what are we standing on?", ""]
      - ["severity?", ""]
simulate:
  - caption: "Both probes answer: no customer is affected right now."
    tables: {now: {set: [["customers affected now?", "none (both probes clean)"]]}}
    mark: {now: {"customers affected now?": ok}}
  - caption: "Every customer comes in through edge2 and isp2: one path, nothing left to drain to."
    tables: {now: {set: [["what are we standing on?", "one path: edge2, isp2"]]}}
    mark: {now: {"what are we standing on?": warn}}
  - caption: "The table alone would say SEV-4, but mitigated is not resolved: SEV-2 stays, and the record says why."
    tables: {now: {set: [["severity?", "SEV-2 stays (decision recorded)"]]}}
    mark: {now: {"severity?": info}}
```

**Predict.** If edge2's circuit to isp2 failed right now, which customer probes would fail, and could sam drain
anything to save them?

### Do it

**Task 1.** Record the residual risk in the incident's timeline: the one path every customer depends on now, and
what happens if it fails.

A timeline entry starts with the time in Coordinated Universal Time (UTC), which `inc tl` adds for you:

```console
inc tl 'residual risk: since the drain every customer reaches the shop through one path, edge2 and isp2. If it fails, the shop is down for everyone, with nothing left to drain to.'
```

| Part | Meaning |
|---|---|
| `inc tl` | a timeline entry on the open incident, at the time now (UTC) |
| the quoted text | your entry: name the path (edge2, isp2) and say it is the only one |

**Task 2.** Decide what the residual risk and the mitigation do to the severity, and record the decision with its
reason in the timeline.

Read the severity table and the paragraph under it in `ops/tracker`'s README (**Gitea** in the topology's web
links, repository `ops/tracker`). Then write one entry that says which severity the incident keeps and why, for
example starting `severity: SEV-2 stays …`.

When both are done, the **Checks** panel tests them: each entry must be yours, and the probes must have been clean
when you wrote it.

### What happened

In a run of this lab, the replay handed over at 00:14:55 (`cat /var/log/pyite/replay.log` on ctl), and the two
entries followed (`inc show`):

```text
00:14:55 replay: done: the incident is yours (#2, comments after 22)
```

```text
--- you, 2026-12-26T00:14:56Z:
2026-12-26T00:14:56Z residual risk: since the drain every customer reaches the shop through one path, edge2 and its circuit to isp2. If edge2, the circuit or isp2 fails, the shop is down for everyone and there is no other path to drain to until edge1 is fixed. Both customer probes clean now.

--- you, 2026-12-26T00:15:01Z:
2026-12-26T00:15:01Z severity: SEV-2 stays. No customer probe fails now, so the table's first true row alone would say SEV-4, but the incident is mitigated, not resolved: the cause is unknown and the shop runs on one path. The tracker's rule keeps the severity until it is resolved.
```

Both entries are claims about a moment, and the checks hold them against that moment: Prometheus is asked for both
customers' shop probes over the 30 seconds before each entry was written. A risk entry written while a probe was
failing would be about a different situation; so would a "SEV-2 stays" written during an outage.

The table's literal answer (SEV-4) and the tracker's rule (SEV-2 stays) disagree on purpose. A table can only
describe one moment; the rule under it keeps the severity tied to the incident, which is not over. The decision
costs nothing to record and settles the question for everyone who reads the ticket later, including you in ten
minutes.

```quiz
question: "After the drain, both probes are clean. Why is the shop more fragile than before the outage, not just as fragile?"
choices:
  - text: "Because CHG-1014's route is still on edge1"
    why: "The route is still there, but the drain keeps traffic away from it; it is not what makes the remaining path a single point of failure."
  - text: "Because every customer, on either provider, now comes in through edge2 and isp2"
    correct: true
    why: "The drain moved isp1's customers onto isp2's path, so one failure there takes the shop from everyone, with nothing left to drain to."
  - text: "Because isp1's customers now have a longer AS path"
    why: "The path is longer, but a longer path still works; the fragility is that it shares edge2 and isp2 with everyone else."
```

```quiz
question: "No probe fails now, so the table's first true row is SEV-4. Why does the incident stay SEV-2?"
choices:
  - text: "Because the tracker's rule keeps the highest severity the impact reached until the incident is resolved"
    correct: true
    why: "Mitigated is not resolved: the cause is unknown and the risk is high, so the cadence, the roles and the record keep the SEV-2."
  - text: "Because severities can never change once an incident is declared"
    why: "They change: up at once when the impact grows (Part 2). Only lowering waits until the incident is resolved, or the postmortem."
  - text: "Because SEV-4 is only for problems without a customer"
    why: "SEV-4 is for no customer impact yet, which is the situation's literal state; the reason to keep SEV-2 is that the incident isn't resolved."
```

## Part 2 — The incident gets bigger

### The idea

Start Part 2 now: in the **Tests** panel run **Part 2: isp2's trouble begins** (once). Then watch, before you act:
**What cust1 sees** and **What cust2 sees** in **Tests**, **BGP on edge2**, and the status page. Give it a minute or
two: the symptoms come and go.

Three things change at once, and each has its own owner in the record:

| What changed | Where it goes | Who acts |
|---|---|---|
| the impact: every customer, not some | the Severity field and a timeline entry: SEV-1, and why | you |
| the people the incident needs | a page to dana, by name, and a timeline entry | you page; dana acts with isp2 |
| what customers must be told | the status page goes back from monitoring to identified (or investigating), and priya gets an update | you, as communications lead |

The status page's states follow the incident, not a one-way road. Atlassian's Statuspage describes them so:
investigating means "you are seeing the symptoms of an issue" without the cause, identified that "you have found the
root cause of the incident and are working on a fix", monitoring that you believe it is fixed and "are waiting for the
symptoms to subside".

Your last update said monitoring; it is no longer true, so the page goes back. Leaving it at
monitoring while every customer fails is the worst thing a status page can do: customers check it *because* the shop
is down, and it would tell them it is nearly fine.

A higher severity also changes the cadence: the table gives SEV-1 updates every 15 minutes, so each update now says
"Next update in 15 minutes".

```show
title: "What the commander sees"
text: "Step through the symptoms, from the probes to the pager, and what each one means for the record."
simplifies: "The symptoms only: what is wrong inside isp2 is for isp2 to find."
scene: {type: table, from: "Tests: What cust1 sees, What cust2 sees, BGP on edge2, Pages; ops/tracker README (severity table)"}
tables:
  seen:
    columns: [where, what it shows, for the record]
    rows:
      - [the probes, "", ""]
      - [edge2's BGP, "", ""]
      - [the pager, "", ""]
simulate:
  - caption: "Both customers' probes fail, recover and fail again: the shop doesn't load for any customer. That is the SEV-1 row."
    tables: {seen: {set: [["the probes", "both fail, on and off", "SEV-1, and why"]]}}
    mark: {seen: {"the probes": bad}}
  - caption: "edge2's session to isp2 keeps going down and coming back: the one path left is unstable, and the fault is past Copperleaf's edge."
    tables: {seen: {set: [["edge2's BGP", "isp2's session flaps", "a provider's fault: escalate"]]}}
    mark: {seen: {"edge2's BGP": warn}}
  - caption: "The pager pages you again for the wider outage, several times. You acknowledge; the commander's own page goes to dana."
    tables: {seen: {set: [["the pager", "pages again and again", "ack, and page dana"]]}}
    mark: {seen: {"the pager": info}}
```

**Predict.** When isp2's sessions are down, why does cust1, who is isp1's customer and whose provider is fine, lose the
shop too?

### Do it

**Task 3.** When both customers' probes have failed, raise the incident to SEV-1 and record why in the timeline.

```console
inc sev SEV-1
inc tl 'severity raised to SEV-1: both customer probes fail; the one path left (edge2, isp2) is failing'
```

| Command | What it does |
|---|---|
| `inc sev SEV-1` | rewrites the Severity section of the ticket's description (the form's field) |
| `inc tl '…'` | the timeline entry: the raise and its reason, at the time you wrote it |

The check asks Prometheus whether both customers had failed probes in the three minutes before your entry: a raise
written before the probes showed it is a guess, not a measurement.

**Task 4.** Page dana for the SEV-1, see that she acknowledges, acknowledge your own page for the wider outage, and
record the page in the timeline.

```console
inc page dana 'SEV-1: the shop does not load for any customer; isp2, our one path left, keeps failing. Please call isp2.'
```

| Part | Meaning |
|---|---|
| `inc page dana` | a page sent to dana by name (the pager's `?to=dana`), outside the rotation |
| the quoted text | the page's summary: what she reads on her phone. Say the severity, the impact and what you need |

Acknowledge your own page: the **Acknowledge** button on the push message in ntfy (**Pager (ntfy)** in the
topology's web links, topic `page-you`), or `inc ack` on `ctl`, which acknowledges every open page sent to you.
The **Pages** test shows who has acknowledged what. Then add a timeline entry such as `paged dana for the SEV-1: she
calls isp2's NOC`.

**Task 5.** Tell customers and priya the wider scope: a status page update back at identified (or investigating),
for every customer, and an update for priya, both with the next update in 15 minutes.

The status update is written for customers: what they see, what you are doing, when they hear next. No internal
names (routers, providers by name, people, changes):

```console
inc say '/status identified: The shop is down for all customers again. A problem in one of our Internet providers'"'"' networks affects every visitor now. We are working with the provider. Next update in 15 minutes.'
```

The `'"'"'` in the middle is how a shell puts one single quote inside single-quoted text. priya's update has the three
lines she asks for (`Impact:`, `Doing:`, `Next update:`), as in `inc-drill-comms`; use `inc say "$(printf …)"` for the
line breaks, or comment in Gitea.

When all three tasks are done, the **Checks** panel tests them.

### What happened

Each check reads what the record says and the time it says it. The raise must come after both probes failed; dana's
page must have been sent while every customer was affected, and acknowledged by her; the status update must come
after the raise, say "all customers" or the like, name nothing internal and promise the next update in 15 minutes,
and appear on the status page (statuspage confirms each one in the ticket).

In a run of this lab, the page to dana and her answers (`inc show`, shortened to the lines that matter):

```text
--- dana, 2026-12-26T00:21:01Z:
dana here: I have your page (P0003, "SEV-1 INC #2: the shop doesn't load for any customer; our one path left, isp2, keeps failing. Please call isp2's NOC."). I'm calling isp2's NOC (+1 555 0102, netops/docs Contacts) and going over their heads if I must; I'll post what they say here. You stay commander. I'll also tell the business this is a SEV-1.

--- you, 2026-12-26T00:21:19Z:
/status identified: The shop is down for all customers again. A problem in one of our Internet providers' networks affects every visitor now, not only some. We are working with the provider and on a second way in. Next update in 15 minutes.

--- statuspage, 2026-12-26T00:21:21Z:
Status page updated (2026-12-26T00:21:19Z, shown as "outage"): Identified: The shop is down for all customers again. A problem in one of our Internet providers' networks affects every visitor now, not only some. We are working with the provider and on a second way in. Next update in 15 minutes.

--- dana, 2026-12-26T00:21:42Z:
dana: isp2's NOC confirms a fault inside their own network. They are working on it and give no time yet. Nothing for us to change on our side for their part; plan as if it lasts.
```

and the pager's view of the same minutes (the **Pages** test, `pyite-pager pages` on mon):

```text
PAGE   CREATED (UTC)        SEV       ALERT                        TO             ACKED BY  MARK      STATE
P0001  2026-12-26 00:14:14  critical  ShopDownFromCustomer         you            you       -         resolved
P0002  2026-12-26 00:15:39  critical  ShopDownFromCustomer         you            -         -         resolved
P0003  2026-12-26 00:20:56  critical  IncidentPage                 dana           dana      -         acked
```

`P0001` is the first outage's page, acknowledged in the replay. `P0002` is the shop alert for the wider outage; here it
resolved before anyone acknowledged it, which the check for Task 4 does not accept: acknowledge the page that is in
front of you. `P0003` is your page to dana: sent to her by name, acknowledged by her, never escalated.

Your pager also went off: the shop alert fires again for each customer, and with a flapping fault it fires, resolves
and fires again, so the **Pages** test lists several pages. That is what a flap feels like from the pager. You
acknowledge the one in front of you; the others resolve on their own each time the shop answers for a moment.

dana's two comments tell the third-party side of it: the first when she acknowledges, the second when isp2's NOC
confirms the fault is theirs and gives no time. That second comment is the reason for Part 3: you can't wait for
them, so you bring back the path that only you are blocking.

```quiz
question: "You raised the incident to SEV-1. Why page dana by name instead of waiting for the pager's escalation to reach someone?"
choices:
  - text: "The escalation would page her after 10 minutes anyway"
    why: "dana is in neither the rotation nor the escalation chain: no amount of waiting pages her."
  - text: "The escalation only makes sure somebody answers the alert; a page by name brings in the people the bigger incident needs"
    correct: true
    why: "You already acknowledged, so the escalation stops. Getting the provider's escalation contacts and the business involved is the commander's call."
  - text: "Because pages by name can't be escalated if she doesn't answer"
    why: "They can: a page to dana that nobody acknowledges escalates to jo and lee like any other page."
```

```quiz
question: "Your last status update said monitoring. Every customer now fails again. Which update is right?"
choices:
  - text: "Leave monitoring: going back to an earlier state confuses customers"
    why: "Monitoring tells customers the fix is in and you are watching; it is no longer true, and they check the page because the shop is down."
  - text: "Identified or investigating, saying every customer is affected and when the next update comes"
    correct: true
    why: "The state follows the incident. The wider scope and SEV-1's 15-minute cadence go in the message, with no internal names."
  - text: "Resolved, then a new incident for the provider's fault"
    why: "Nothing is resolved: customers can't buy. A new public incident would split the story they are trying to follow."
```

```quiz
question: "When isp2's sessions are down, why does cust1, whose provider isp1 is healthy, lose the shop too?"
choices:
  - text: "Because isp1's customers come in through isp2 since the drain"
    why: "That is true while isp2 works; when it is down, isp1 falls back to edge1's route, and the packets do reach the shop."
  - text: "Because isp1 falls back to edge1, and edge1 still holds the route that drops the replies to isp1's customers"
    correct: true
    why: "The drain kept traffic away from edge1's CHG-1014 route; without isp2, traffic is back on edge1 and the replies to 203.0.113.0/24 are dropped there."
  - text: "Because isp1's session to isp2 is down, and isp1 has no other route to the shop"
    why: "isp1 still has edge1's route: drained routes are announced, just less preferred. The problem is what edge1 does with the replies."
```

## Part 3 — Bring back what you control, then close

### The idea

There are two paths into the shop, and each is blocked by one thing:

| Path | Blocked by | Who can remove it | How long |
|---|---|---|---|
| through isp2 and edge2 | isp2's fault | only isp2 | unknown: their NOC gives no time |
| through isp1 and edge1 | the drain and CHG-1014's route on edge1 | you, through sam and the pipeline | a few minutes |

Undoing the drain alone would bring the first outage back: edge1 still drops the replies to isp1's customers. The
path through isp1 needs the suspect change gone first.

You have a stronger reason to roll it back now than you had
an hour ago: then, the drain got customers back without it; now, the drain's path is failing, and the rollback is the
only thing that gives Copperleaf a second way in. The rollback goes through the pipeline (a pull request, jo's
review, the merge and the deploy), and the deploy writes edge1's configuration from main, which also takes out the
drain that sam typed in by hand (`inc-drill-handover`).

isp2's own customers are a different matter. cust2's provider is isp2: while isp2 is broken, cust2 can't reach
anything on the Internet, Copperleaf's shop included. No change of yours fixes that. The incident can't close while
cust2 fails, because the exit criteria say so, but your status updates can say the truth: most customers are back,
those on one provider are still affected by their provider's network.

```show
title: "Rollback first, then the soak"
text: "Step through Part 3: the path you control comes back, the other one recovers on its own time, then the soak."
simplifies: "The order of events; times differ from run to run."
scene: {type: table, from: "ops/tracker README (closing, exit criteria); inc-drill-handover (the deploy)"}
tables:
  close:
    columns: [step, cust1, cust2]
    rows:
      - [CHG-1014 rolled back, "", ""]
      - [isp2 fixed, "", ""]
      - [soak over, "", ""]
simulate:
  - caption: "The revert's deploy takes the blackhole route and the drain off edge1: isp1's customers come in through edge1 again, whatever isp2 does."
    tables: {close: {set: [["CHG-1014 rolled back", "answers", "fails with isp2"]]}}
    mark: {close: {"CHG-1014 rolled back": ok}}
  - caption: "isp2's fault ends in its own time, and dana relays their word. cust2 answers again."
    tables: {close: {set: [["isp2 fixed", "answers", "answers"]]}}
    mark: {close: {"isp2 fixed": info}}
  - caption: "Both probes clean for the whole soak your exit criteria set: only now resolve and close."
    tables: {close: {set: [["soak over", "clean", "clean"]]}}
    mark: {close: {"soak over": ok}}
```

**Predict.** With CHG-1014 rolled back and isp2 still failing, which probe recovers, and does the incident still meet
the SEV-1 row of the table?

### Do it

**Task 6.** Bring back the path through isp1: find what changed, have CHG-1014 rolled back, and restore edge1 if the
deploy leaves it drained. Verify with cust1's probe.

```console
inc say '/ask sam rollback?'
inc say '/sam roll back CHG-1014'
```

| Comment | What sam does |
|---|---|
| `/ask sam rollback?` | lists the changes to the routers on main of `netops/network` and the last deploys, in UTC |
| `/sam roll back CHG-1014` | reverts the change's merge through the pipeline and reports `Rolled back:` when its deploy has finished (a minute or two) |
| `/sam restore edge1` | undoes the drain, if `Is edge1 drained?` in **Tests** still says it is |

Then watch **What cust1 sees**: it loads the shop at every probe, even while isp2 flaps. Add a timeline entry for it.

**Task 7.** Write the exit criteria in the ticket: one comment that starts `Exit criteria:`, then one condition per
line, including the soak.

```console
inc say "$(printf 'Exit criteria:\n- both customer probes load the shop at every probe for 5 minutes in a row\n- edge1 back in service: CHG-1014 reverted on main and on edge1, edge1 not drained\n- isp2 confirms its fault is fixed')"
```

| Part | Meaning |
|---|---|
| `printf '…\n…'` | prints the text with each `\n` as a line break, so each condition is its own line |
| `"$( … )"` | hands what printf printed to `inc say` as one comment |
| `5 minutes` | the soak; the check reads this number (60 seconds or more) and holds you to it |

**Task 8.** When every exit criterion holds, resolve and close: a `resolved` timeline entry that links a postmortem
issue, the last status update (`/status resolved: …`), and `inc close`.

The postmortem issue is an ops/tracker issue with the label `postmortem`, as in `inc-drill-handover`; link it from the
resolved entry as `#N`. Don't close early: the check asks Prometheus whether both probes were clean for the whole soak
before the moment the ticket closed.

When all three are done, the **Checks** panel tests them.

### What happened

edge1's own log (`cat /var/log/frr-apply.log` on edge1) shows the rollback from the router's side, in a run of this
lab: the deploy window's line adding CHG-1014's route, then the revert's deploy taking it out, and with it the two
drain lines sam had typed by hand:

```text
2026-12-26T00:13:42Z edge1 commit=e2dcea530b applied: + ip route 203.0.113.0/24 blackhole
2026-12-26T00:27:00Z edge1 commit=128b8c49e5 applied: - ip route 203.0.113.0/24 blackhole
2026-12-26T00:27:00Z edge1 commit=128b8c49e5 applied: -  bgp graceful-shutdown
2026-12-26T00:27:00Z edge1 commit=128b8c49e5 applied: -  max-metric router-lsa administrative
```

The rollback brought back the path that only Copperleaf was blocking, and it did so in the open: a revert in Git, a
review by someone else, a deploy, and the record of each in the same place as the change it undid. cust1 recovered
as soon as edge1 carried traffic again; cust2 recovered only when isp2's trouble ended, which is why the exit criteria
and not your impatience decided when to close.

The close check is the strictest one in the lab, because it is where incidents most often go wrong in real life: a
ticket closed during a quiet minute of a flapping fault reopens an hour later, and the second outage is worse than the
first because everyone stood down. Here the record carries the number (the soak in your exit criteria), Prometheus
carries the measurement, and the check holds one against the other at the time the ticket closed.

```quiz
question: "Why roll back CHG-1014 now, when the drain was chosen over the rollback earlier?"
choices:
  - text: "Because the rollback has become the only way to give Copperleaf a path that doesn't depend on isp2"
    correct: true
    why: "Earlier the drain got customers back without knowing the cause. Now the drain's path is failing, and the path through isp1 needs the suspect route gone."
  - text: "Because it is now proven that CHG-1014 caused the first outage"
    why: "Nothing new proves it; the suspect is the same. What changed is that you need the path it blocks."
  - text: "Because undoing the drain is not allowed during a SEV-1"
    why: "Undoing the drain is allowed; it would just bring the first outage back, since edge1 still drops the replies to isp1's customers."
```

```quiz
question: "Both probes have answered for the last 45 seconds, and your exit criteria say 5 minutes. isp2 says it's fixed. What do you do?"
choices:
  - text: "Close: isp2 confirmed the fix, and the probes agree"
    why: "45 clean seconds are far short of the 5 minutes you wrote; the probes don't agree yet, they just haven't failed lately."
  - text: "Wait until the probes have been clean for the 5 minutes you wrote, then resolve and close"
    correct: true
    why: "The exit criteria were written before you could be tempted. A soak longer than the fault's gaps is what makes \"it works\" believable."
  - text: "Shorten the exit criteria to 45 seconds, since the lab accepts 60"
    why: "Changing the criteria to fit the moment defeats them. The lab's minimum is for compressed time, not a target."
```

## Implementation notes

- The revert's deploy (frr-apply, FRR's `frr-reload.py`) makes edge1's running configuration equal to its file on
  main, so it also removes the drain sam typed by hand. That is why `/sam restore edge1` is usually not needed.
- FRR sets a neighbor's keepalive and hold time with `neighbor PEER timers KEEPALIVE HOLD`, and how long it waits
  between connection attempts with `neighbor PEER timers connect SECONDS` (FRR's BGP guide).

## Summary

- A mitigation is a trade. What can still go wrong while it holds is the residual risk, and it belongs in the record.
- Mitigated is not resolved: the severity stays at the highest the impact reached until the incident is resolved, and goes up at once when the impact grows.
- The pager's rotation makes sure somebody answers. When the incident grows, the commander pages the people it needs by name.
- In a third-party incident, get the provider working on it, plan as if it lasts, and tell customers what they see, not whose fault it is.
- BGP gives up a session when nothing arrives within the hold time. A session that keeps going down and coming back is a flap, which hides from a quick look.
- The status page follows the incident, so it goes back to an earlier state when the later one is no longer true.
- Exit criteria are conditions the probes or the network can show, written before you check whether they are met.
- The soak must be much longer than the quiet gaps between a fault's failures, or the fault can hide inside it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Residual risk | what can still go wrong while the mitigation holds | A mitigation leaves a risk behind |
| Mitigated is not resolved | the tracker's rule that keeps the severity up until the incident is resolved | Severity follows the impact, and doesn't fall while you are mitigated |
| Major incident | in PagerDuty's guide, anything above a SEV-3 | Severity follows the impact, and doesn't fall while you are mitigated |
| Rotation | who is on call, and so who the pager tries first | Escalating: paging someone by name |
| Page by name | a page addressed to one person, whether or not they are on call | Escalating: paging someone by name |
| Third-party incident | an incident whose fault is in a network you don't run and can't see into | Someone else's outage |
| Hold time | how long a BGP session waits to hear from its neighbor before it is given up | A flap, seen from your side |
| Flap | a session going down and up again and again | A flap, seen from your side |
| Exit criteria | the conditions that must all be true to close, one per line | Exit criteria and the soak |
| Soak | how long customers must stay unaffected before you believe the fix | Exit criteria and the soak |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check inc-escalate
```

## Security lens

- A page by name reaches a person's phone at any hour. Whoever can send one (`inc page`, the pager's application programming interface (API), which has
  no authentication on the lab's LAN) can wake people and train them to ignore pages. In a real service, sending
  pages takes an account, and the pager's log (`/var/log/pyite-pager.jsonl` on `mon`) shows who paged whom.
- The status page is public. A message that names a provider, a router or a change tells an attacker what your
  network depends on and what is weak in it right now; the tracker's rule (no internal names) is a security rule too.
- During an incident a provider's "NOC" may call *you*. Verify an inbound caller through the contact you already
  hold (netops/docs Contacts) before you change anything on their word.
- A SEV-1 is when people are most willing to skip a step. The rollback still went through review and the pipeline;
  an emergency that bypasses review is the moment a malicious or mistaken change gets through unseen.

## Further consideration

1. The drain removed one risk (the blackhole) and created another (one path). How would you decide, in the first
   minutes, whether a mitigation's residual risk is worth taking, and who besides the commander should hear about it?
2. Copperleaf's two providers peer with each other, so a failure in one reaches the other's customers. What would you
   ask a provider about its own paths before signing a contract that is meant to give you redundancy?
3. A flap pages again and again. How would you change the alert or the pager so that a flapping fault reaches a person
   once per incident, without hiding a second, different fault?
4. The exit criteria here were written by the commander, under pressure. Which of them would you rather have written
   in advance, in the runbook, for every incident of this kind?

## Reference

- [PagerDuty Incident Response, Severity Levels](https://docs.pagerduty.com/ops-guides/incident-response-guide/severity-levels): SEV-1 and SEV-2 definitions, "treat it as the higher one", major incident above SEV-3 (Introduction, Concepts)
- [PagerDuty Incident Response, Incident Commander](https://docs.pagerduty.com/ops-guides/incident-response-guide/incident-commander): the deputy pages whoever is needed; severity downgrades in the postmortem, not during the incident (Concepts)
- [PagerDuty Incident Response, During an Incident](https://docs.pagerduty.com/ops-guides/incident-response-guide/during-an-incident): "Never hesitate to page" (Introduction, Concepts)
- [Atlassian Statuspage, Create an incident](https://support.atlassian.com/statuspage/docs/create-an-incident/): what investigating, identified, monitoring and resolved mean (Part 2)
- [SRE Workbook, ch. 9, Incident Response](https://sre.google/workbook/incident-response/): resolving as mitigating the impact or restoring the service (Concepts)
- [SRE book, ch. 14, Managing Incidents](https://sre.google/sre-book/managing-incidents/): stop the bleeding, restore service (Concepts)
- [RFC 4271, BGP-4, §4.2, §4.4 and §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4): the hold time, keepalives at a third of it, the suggested 90 seconds (Concepts, Part 2)
- [RFC 4271, header and §2, Acknowledgements](https://www.rfc-editor.org/rfc/rfc4271.html#section-2): editors Rekhter, Li, Hares; January 2006; obsoletes RFC 1771; originally RFC 1267 (October 1991) by Lougheed and Rekhter (Concepts)
- [RFC 4271, §6.5, Hold Timer Expired Error Handling](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.5): no KEEPALIVE, UPDATE or NOTIFICATION within the hold time, so the connection is closed (Concepts)
- [RFC 8326, Graceful BGP Session Shutdown](https://www.rfc-editor.org/rfc/rfc8326.html): drained routes are still announced, with the GRACEFUL_SHUTDOWN community (Part 2)
- [FRR, BGP](https://docs.frrouting.org/en/latest/bgp.html): `neighbor PEER timers` and `neighbor PEER timers connect` (Implementation notes)
