# Postmortems: learning from an incident without blame

## Introduction

**What a postmortem is.** Google's book *Site Reliability Engineering* (the SRE book) defines a postmortem as a written record of an
incident: its impact, what was done to mitigate or resolve it, its causes, and the follow-up actions that stop
it coming back ([SRE book, Postmortem Culture](https://sre.google/sre-book/postmortem-culture/)). Atlassian
calls the same thing a post-incident review, held to be blameless by design ([Atlassian, Incident
postmortems](https://www.atlassian.com/incident-management/postmortem)).

**The problem it solves.** The incident is over. In `inc-drill` the shop came back the moment the bad commit was reverted, and the
incident record was closed. Nothing has changed, though, that would stop the same kind of commit next
week. The change process, the checks and the review are exactly as they were on the day. A **postmortem**
is where that changes: the team writes down what happened, what it cost the users, how it was possible,
and what will be different, and then makes sure the differences happen.

**Where it came from.** Software teams didn't invent the blameless review. The SRE book's chapter on postmortem culture, written by
John Lunney and Sue Lueder, says so in one line: "Blameless culture originated in the healthcare and avionics
industries where mistakes can be fatal" ([SRE book, Postmortem
Culture](https://sre.google/sre-book/postmortem-culture/)). The chapter's reason is the one "Why blameless" explains below: where finger-pointing prevails, people stop bringing issues to light for fear of punishment.

**Aviation.** The answer there was to separate reporting from punishment by design. In the United States, the
Federal Aviation Administration started a voluntary Aviation Safety Reporting Program on April 30, 1975. The
Administration funds it, but the National Aeronautics and Space Administration runs it as the Aviation Safety
Reporting System, and the reason given is anonymity: a third party with no enforcement role keeps reporters
and everyone in their reports unnamed.

The aviation regulator's rules say it won't use the reports in enforcement actions, except for criminal
offenses and accidents. A pilot whose violation was inadvertent, who has had no enforcement finding in the
previous 5 years and who files a report within 10 days gets no civil penalty or suspension, because the
regulator treats the report as a sign of a "constructive attitude" ([Aviation Safety Reporting System,
Immunity policies](https://asrs.arc.nasa.gov/overview/immunity.html)).

The trade-off is in those exceptions. Immunity doesn't cover crimes, accidents or deliberate violations, so
the system isn't "no blame". Safety research has a name for a culture that ties discipline to behavior and not
to harm: a **just culture**. The first fully developed theory of it is usually credited to James Reason's
*Managing the Risks of Organizational Accidents* (1997), and David Marx carried it into healthcare in 2001.
Its rule is that discipline is linked to inappropriate behavior rather than to harm ([Wikipedia, Just
culture](https://en.wikipedia.org/wiki/Just_culture)). That is close to the line John Allspaw draws in "Why blameless" below: the engineers stay accountable.

**Medicine.** It supplied much of the vocabulary. Richard Cook (1953–2022) was an anesthesiologist and, from
1994 to 2012, director of the Cognitive Technologies Laboratory at the University of Chicago. He wrote *How
Complex Systems Fail*, which was later republished in the O'Reilly book *Web Operations* ([Wikipedia, Richard
Cook](https://en.wikipedia.org/wiki/Richard_Cook_(safety_researcher))). The "first story" and "second story"
this lesson uses come from the same research: Allspaw's 2014 essay on the five whys takes the distinction from
the book *Behind Human Error* ([The Infinite
Hows](https://www.kitchensoap.com/2014/11/14/the-infinite-hows-or-the-dangers-of-the-five-whys/)).

**Software.** Allspaw studied the same field. He was chief technology officer at Etsy and holds a master's
degree in Human Factors and Systems Safety from Lund University. He co-founded Adaptive Capacity Labs with
Cook and David Woods, whose site credits Woods with founding resilience engineering as an approach to safety
in 2000–2003 ([Adaptive Capacity Labs](https://www.adaptivecapacitylabs.com/)). His Etsy post on blameless
postmortems is dated May 22, 2012, as his own later essay's link to it shows.

At Google, the SRE book's preface gives its citation with a 2016 copyright ([SRE book,
preface](https://sre.google/sre-book/preface/)). Its Workbook followed in 2018 ([SRE Workbook,
preface](https://sre.google/workbook/preface/)), and that book's postmortem chapter says Google holds
"thousands of postmortems stored, dating back to 2009" ([SRE workbook, Postmortem
Culture](https://sre.google/workbook/postmortem-culture/)).

**Where it's used today.** Postmortems are routine in operations teams now, and several companies publish how they run them; Google's, above, is one. PagerDuty's public guide holds one for every severity 1 and 2 incident, even when the severity later turns out lower or it was a false alarm ([PagerDuty, What is a postmortem](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/what-is-a-postmortem)). Atlassian's incident handbook says one is always held for severity 1 and 2 incidents ([Atlassian handbook, PDF, 2019](https://pages.eml.atlassian.com/rs/594-ATC-127/images/Atlassian-incident-management-handbook-.pdf)). Security teams work the same loop: the National Institute of Standards and Technology (NIST) incident response guide of April 2025 feeds the lessons learned from all of incident response into one Improvement category, and treats improvement as continuous ([NIST SP 800-61r3](https://csrc.nist.gov/pubs/sp/800/61/r3/final)), as a fold in "A postmortem is not a fault write-up" explains.

**Where this lesson fits.** This is the first lesson of the postmortem module, the last module of the IT operations area. The docs, runbooks, change, on-call and incident modules come before it, and `inc-drill` ran the incident this module reviews, CHG-1014. "The big picture" below steps through the postmortem's definition one part at a time for that incident. Next, `pm-reading-actions` is about the actions; the review series `pm-review-timeline`, `pm-review-write`, `pm-review-actions` and `pm-review-problem` does the review of CHG-1014 hands-on; and `pm-troubleshooting` ends the module.

## Before you start

- `inc-drill`: the Copperleaf incident, from the page to the revert and the closed incident record.
- `soc-incident-lessons`: a post-incident report's basic parts (a timeline from sources in Coordinated Universal Time (UTC), the root cause, what worked and what didn't, actions with an owner and a date).
- `soc-reading-incident-response`: an action has an owner, a date and an end you can check.
- Assumed: what a service level objective (SLO) is, from the incident module's primer, and in outline what a router's
  static route does. No commands are run here.

## The big picture

This lesson has nothing to run. It explains why the review is blameless, when one is required, what a full
report holds, which incident metrics you can trust, how an error budget can trigger a review, why "the root
cause" is the wrong question, and how the review meeting runs and is facilitated. The next lesson,
`pm-reading-actions`, is about the actions themselves: their kinds, tracking them to done, and problems and
known errors.

```mermaid
flowchart LR
  D[Docs] --> R[Runbooks] --> C[Change] --> O[On-call] --> I[Incident] --> P[Postmortem]
  P -. actions .-> D
  P -. actions .-> R
  P -. actions .-> C
  P -. new checks .-> O
```

```show
title: What a postmortem records
text: "Step through the SRE book's definition one part at a time, with what each part holds for CHG-1014."
simplifies: "The book's four parts in short words; the CHG-1014 column says what the labs fill in, not the values themselves."
scene: {type: table, from: "SRE book, Postmortem Culture (definition of a postmortem); the CHG-1014 incident of inc-drill"}
tables:
  "a postmortem":
    columns: [part, for CHG-1014]
    rows: []
simulate:
  - caption: "Its impact: who couldn't do what, and for how long. For CHG-1014, customers behind isp1, from cust1's first failed probe to its first good one."
    tables:
      "a postmortem": {set: [["impact", "cust1 can't load the shop"]]}
  - caption: "What was done to mitigate or resolve it: here, the revert of CHG-1014 through the same deploy path."
    tables:
      "a postmortem": {set: [["mitigation", "revert, deployed"]]}
  - caption: "Its causes: the change that triggered it, and the conditions that let it hurt, which the labs call contributing factors."
    tables:
      "a postmortem": {set: [["causes", "the /24, and why it got through"]]}
  - caption: "The follow-up actions that stop it coming back. They are what turns the record into a change, and the part pm-reading-actions is about."
    tables:
      "a postmortem": {set: [["actions", "owned, dated, checked"]]}
    mark: {"a postmortem": {"actions": {part: ok}}}
```

### The running example: CHG-1014

You met it in `inc-drill`. Copperleaf's shop is reached through two Internet service providers (ISPs), isp1
and isp2. A scanner at 203.0.113.66 was hitting the shop's login page, so sam, a network engineer, wrote
change CHG-1014, "edge1: null-route the scanner hitting the shop's login": a discard route on the edge router
edge1. A discard route, also called a null route or a blackhole, makes the router throw away every packet that
matches it.

The intent was the one address, a /32. The commit says `ip route 203.0.113.0/24 blackhole`: the whole /24,
which is isp1's customer network. jo, sam's on-call partner, reviewed and approved it, and it went in at peak
shopping hours.

From then on edge1 threw away every reply to isp1's customers. cust1, behind isp1, couldn't load the shop;
cust2, behind isp2, could. The change had a pre-check and a post-check, which test the shop before and after
the deploy, and a rollback trigger, which watches for a while and undoes the change if the shop fails. All of
them probed only from cust2, so they stayed green. An alert on the probe from cust1 paged the on-call
engineer, you were the incident commander, and the revert brought cust1 back. The shop's service owner is
priya; lee is the manager.

### Concepts for this lesson

- **Postmortem.** The written review of an incident, and the meeting about it. Also called a post-incident review.
- **Blameless.** Looking for how the system let something happen, not for who to punish.
- **Impact.** The effect on users (and on revenue): who couldn't do what, and for how long.
- **Trigger.** The event that set the failure off, such as a change going live.
- **Contributing factor.** One of the conditions that together made the failure possible. Each alone wasn't enough.
- **Near miss.** Something that could have made it worse, and by luck didn't.
- **Facilitator.** The person who runs the review meeting and keeps their own opinions out of it.
- **Hindsight bias.** Knowing the outcome makes the warning signs look more obvious than they were at the time.
- **Error budget.** The failure a service level objective (SLO) allows: 100% minus the SLO, spent by every failed request.
- **MTTR.** Mean time to recovery: the average length of many incidents. Easy to compute, and easy to misread.

## A postmortem is not a fault write-up

`tshoot-primer` taught the troubleshooting write-up: the symptom, what you tested, the fault and the fix.
It answers "what was broken on the device, and how did we fix it?". For CHG-1014 that write-up is two
lines long: a static route for 203.0.113.0/24 to a blackhole on edge1, removed by a revert.

A postmortem asks different questions. Who was hurt, and for how long? How could a wrong prefix pass a
review, a pre-check and a post-check? Why did the rollback trigger stay quiet? What will change, who
owns each change, and how will we know it's done? The SRE book's list of what a postmortem records
(impact, mitigation, causes and follow-up actions) is mostly about the organization and its process,
not about one device. And it closes the operations loop: its actions go back into the docs, the
runbooks, the change process and the on-call checks of the earlier modules.

<details class="deeper"><summary>Going deeper: the same loop in security incident response (NIST SP 800-61r3)</summary>

Security teams have their own version of this loop, and it changed recently. NIST SP 800-61 Revision 3,
published in April 2025, replaced Revision 2 of 2012, whose cycle ran preparation, detection and
analysis, containment, eradication and recovery, then post-incident activity
([NIST SP 800-61r3](https://csrc.nist.gov/pubs/sp/800/61/r3/final)). The old model, it explains,
fit a time when incidents were rare and narrow and response was finished in a day or two.

Revision 3 maps incident response onto the six Functions of the Cybersecurity Framework (CSF) 2.0
(February 2024): Govern, Identify, Protect, Detect, Respond and Recover. Lessons learned from every
activity in every Function feed one place, the **Improvement** category of Identify, ID.IM, and are
used to inform all the Functions. Its old "post-incident activity" phase maps to ID.IM. The
subcategories say where improvements come from: evaluations (ID.IM-01); tests and exercises
(ID.IM-02); the execution of operational processes, which includes all incident response and
recovery (ID.IM-03); and the plans themselves, kept up to date (ID.IM-04).

For a postmortem the lesson is the shape, not the security detail: improvement is continuous, not a
meeting at the end, and what the review finds goes back into the plans, the safeguards and the
detection, the way CHG-1014's actions go back into the change process and the checks. The framing
is defensive throughout: the point is to find gaps in your own protections and close them.

</details>

```show
title: CHG-1014 around the operations loop
text: "Step through the incident module by module, then see where the postmortem's actions go."
simplifies: "Six stages of the loop, one chip each; the incident's own times are in the labs, not here."
scene:
  type: lanes
  from: "the CHG-1014 incident of inc-drill (ops-incident), replayed in ops-postmortem"
  lanes: [{mod: module}, {cl: Copperleaf}]
  slots: [{docs: docs}, {rb: runbooks}, {chg: change}, {oc: on-call}, {inc: incident}, {pm: postmortem}]
simulate:
  - caption: "The change: sam writes CHG-1014 to null-route one scanner, jo reviews and approves it, and it goes in at peak shopping hours with a /24 where a /32 was meant."
    pins: {now: chg}
    mark: {mod.chg: ops-change, cl.chg: {text: /24 instead of /32, tone: bad}}
  - caption: "On call: the checks watched cust2 only and stay green, but the alert on cust1's probe fires and pages the on-call engineer."
    pins: {now: oc}
    mark: {mod.oc: ops-oncall, cl.oc: {text: page from cust1's probe, tone: warn}}
  - caption: "The incident: you take command, the commit is reverted through the same path, cust1 loads the shop again and the incident is closed."
    pins: {now: inc}
    mark: {mod.inc: ops-incident, cl.inc: {text: "revert, closed", tone: ok}}
  - caption: "The postmortem: the service is back, but the process that let the /24 through is unchanged. This module is where that is worked on."
    pins: {now: pm}
    mark: {mod.pm: ops-postmortem, cl.pm: {text: "what lets it happen?", tone: info}}
  - caption: "Its actions flow back into the earlier stages: a check in the change process, a step in a runbook, a line in the docs. Which ones, for CHG-1014, is what you decide in this module's labs."
    pins: {now: pm}
    mark: {mod.docs: {text: "← actions", tone: ok}, mod.rb: {text: "← actions", tone: ok}, mod.chg: {text: "← actions", tone: ok}}
```

## Why blameless

The SRE book says a blameless postmortem assumes that everyone involved had good intentions and did
the right thing with the information they had. The reason is practical, not kind: where people are
shamed for doing the "wrong" thing, they stop bringing problems to light, for fear of punishment. The
book's short form is that you can't fix people, but you can fix systems and processes
([SRE book, Postmortem Culture](https://sre.google/sre-book/postmortem-culture/)).

John Allspaw, then at Etsy, described what blame costs in detail. An engineer who expects to be punished holds
back exactly what you need: what they did and when, what they saw, what they expected, what they assumed, and
how they understood the timeline. Then management stops learning how work is really done, the hidden
conditions for failure stay hidden, and the next error is more likely.

He asks instead for the **second story**: not "a person made an error" but how the action made sense to them
at the time, because if it hadn't, they wouldn't have taken it ([Etsy Code as Craft, Blameless PostMortems and
a Just Culture](https://www.etsy.com/codeascraft/blameless-postmortems)).

The trap is **hindsight**. Richard Cook's paper *How Complex Systems Fail* points out that knowing the
outcome makes the events before it look far more obvious than they were to the people living them, so
after-the-fact judgments of what people "should have known" are unreliable
([How Complex Systems Fail](https://how.complexsystems.fail/), point 8). On the day, a one-line static
route in a reviewed change looked like a one-line static route.

<details class="deeper"><summary>Going deeper: the view from inside the tunnel</summary>

Etsy's *Debriefing Facilitation Guide*, by John Allspaw, Morgan Evans and Daniel Schauenberg, opens
with a criticism of traditional accident investigations: they mostly find things that never
happened. The finding is what someone did *not* do (pay attention, make the right decision), the
event that never happened is called the cause, and the recommendation writes itself: next time, do
what you should ([Etsy, Debriefing Facilitation Guide, PDF](https://extfiles.etsy.com/DebriefingFacilitationGuide.pdf)).

The guide's alternative borrows from safety science. It quotes Erik Hollnagel's book *Safety-I and
Safety-II* on the purpose of an investigation: understand how things usually go right, as the basis for
explaining how they occasionally go wrong. And it quotes Sidney Dekker's image of the **view from
inside the tunnel**: to the people in an unfolding situation, the outcome was not known, or they
would have done something else. To understand what they did, you take their perspective, not the
reader's, who already knows the ending.

Applied to CHG-1014: from outside the tunnel, the /24 is glaring. From inside, sam was answering a live scan
against the shop's login page, and jo was reviewing a one-line static route. The questions that matter are
about that inside view: what the change looked like, what a normal change looks like, and what nothing in the
process compared.

</details>

Blameless doesn't mean nobody is accountable. Allspaw's point is that the engineers involved are very much "on
the hook": they are the experts in what happened, and they help design the fixes. Atlassian puts it the same
way: removing the fear is what lets people be honest about their missteps ([Atlassian, blameless
postmortems](https://www.atlassian.com/incident-management/postmortem/blameless)). Safety research calls this
a **just culture**: discipline follows inappropriate behavior, not harm. The idea is older than software:
blameless reviews began in healthcare and aviation, where mistakes can be fatal, and the Introduction tells that story.

Blame is easy to write without noticing. In this module the first draft of CHG-1014's postmortem, posted by
sam's bot, says the outage was caused by "the engineer who pushed the change". That engineer is sam. Blaming
yourself is still blame: it ends the search at a person, so the checks, the review and the timing never get
looked at.

PagerDuty's guide gives the cure as a habit of questions: ask "what" and "how", not "who" or "why", and when
you ask about an action, ask what could have led *any* responder to take it ([PagerDuty, The Postmortem
Meeting](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/postmortem-meeting)).

```show
title: The same facts, said two ways
text: "Step through four sentences a first draft might contain, and the sentence about the system each one hides."
simplifies: "Four sentences; a real draft has more. The right-hand column is CHG-1014's contributing factors, in short."
scene: {type: table, from: "the CHG-1014 incident of inc-drill (ops-incident), its contributing factors"}
tables:
  "two ways to say it":
    columns: [blame (first story), system (second story)]
    rows: []
simulate:
  - caption: "The draft says the engineer who pushed the change caused it. The system sentence says what the change was: one scanner was meant, a /32, and the line held a /24."
    tables:
      "two ways to say it": {set: [["the engineer pushed a bad change", "meant /32, the line said /24"]]}
    mark: {"two ways to say it": {"the engineer pushed a bad change": {"blame (first story)": bad}}}
  - caption: "The reviewer should have seen it? The review showed a one-line route, and nothing in the process compares the prefix with what the change says it does."
    tables:
      "two ways to say it": {set: [["the reviewer should have seen it", "nothing flags /24 when /32 meant"]]}
    mark: {"two ways to say it": {"the reviewer should have seen it": {"blame (first story)": bad}}}
  - caption: "They should have tested from isp1? Both the pre-check and the post-check probed from cust2 only, and so did the rollback trigger."
    tables:
      "two ways to say it": {set: [["should have tested from isp1", "all checks probed from cust2"]]}
    mark: {"two ways to say it": {"should have tested from isp1": {"blame (first story)": bad}}}
  - caption: "They should have waited? The change went in at peak shopping hours, so more customers met the outage."
    tables:
      "two ways to say it": {set: [["should have waited", "change ran at peak hours"]]}
    mark: {"two ways to say it": {"should have waited": {"blame (first story)": bad}}}
  - caption: "Read only the right-hand column: each line is something the team can change, whoever writes the next change. The left-hand column ends at a person and changes nothing."
    mark: {"two ways to say it": {"the engineer pushed a bad change": {"system (second story)": ok}, "the reviewer should have seen it": {"system (second story)": ok}, "should have tested from isp1": {"system (second story)": ok}, "should have waited": {"system (second story)": ok}}}
```

```quiz
question: "The postmortem draft says: \"Root cause: the engineer who pushed CHG-1014 entered the wrong prefix.\" sam wrote the change and agrees with it. Why should the review still change that sentence?"
choices:
  - text: "It ends the search at a person, so the checks, the review and the timing that let the /24 through are never examined"
    correct: true
    why: "A blameless review asks how the system allowed the action. CHG-1014's checks probed only from cust2 and the review couldn't flag a /24: those are the things to fix."
  - text: "Because blaming yourself is fine, but the sentence should name jo, who approved it"
    why: "Moving the blame to the reviewer is still blame. Neither name tells you what to change in the process."
  - text: "Because a postmortem never mentions what anyone did"
    why: "It does: the timeline records every action. Blameless means the actions are explained by the situation, not used as the cause."
```

## When a postmortem is required

Writing a postmortem takes time, so teams agree in advance which events need one. The SRE book's
triggers are: user-visible downtime or degradation beyond a threshold; data loss of any kind; an on-call
engineer having to intervene (a release rollback, rerouting traffic); a resolution time above a
threshold; and a monitoring failure, which usually means the incident was found by hand. The book adds
two rules: define the criteria *before* an incident, so everyone knows when one is needed, and let any
stakeholder ask for a postmortem anyway
([SRE book, Postmortem Culture](https://sre.google/sre-book/postmortem-culture/)).

Other teams tie it to severity. Atlassian's example is that every incident of severity 1 triggers one,
smaller ones are optional, and team leads may ask for one below the threshold
([Atlassian](https://www.atlassian.com/incident-management/postmortem)). PagerDuty does one for every
severity 1 and 2 incident, even when the severity later turns out lower or it was a false alarm, because
the response itself is worth reviewing
([PagerDuty, What is a postmortem](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/what-is-a-postmortem)).

Timing matters as much as the decision. PagerDuty's own rule is 3 calendar days for a severity 1 and 5
business days for a severity 2
([PagerDuty, What is a postmortem](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/what-is-a-postmortem));
Atlassian aims for a review meeting within 24 to 48 hours of resolution, and no more than five business
days ([Atlassian](https://www.atlassian.com/incident-management/postmortem)). The SRE workbook shows why:
its bad example was published four months after the incident, when the team would likely have forgotten key details
([SRE workbook, Postmortem Culture](https://sre.google/workbook/postmortem-culture/)).

<details class="deeper"><summary>Going deeper: three companies' triggers and deadlines, side by side</summary>

The public guides agree on the idea and differ on the numbers, and even one company's own documents
can differ:

| Source | Which incidents get a postmortem | How soon |
|---|---|---|
| [SRE book, ch. 15](https://sre.google/sre-book/postmortem-culture/) | the five triggers above, with thresholds each team sets; any stakeholder may ask | not fixed; the workbook's good example was circulated less than a week after the incident closed |
| [PagerDuty](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/what-is-a-postmortem) | every severity 1 and 2, even if later downgraded or a false alarm | meeting within 3 calendar days (SEV-1) or 5 business days (SEV-2) |
| [Atlassian, online guide](https://www.atlassian.com/incident-management/postmortem) | its example: any Sev-1 or higher; optional below | review meeting within 24 to 48 hours of resolution, at most five business days |
| [Atlassian handbook, PDF, 2019](https://pages.eml.atlassian.com/rs/594-ATC-127/images/Atlassian-incident-management-handbook-.pdf) | always for severity 1 and 2 ("major") incidents; optional for minor ones | not stated |

The table is a reminder of what the triggers really are: a decision a team makes and writes down.
Atlassian's own guide and handbook draw the line in different places, and both are reasonable. What
matters is that your team picked one before the incident, so nobody argues about it afterward with
the people involved in the room.

</details>

```show
title: Does CHG-1014 need a postmortem?
text: "Step through the SRE book's triggers one by one against what happened."
simplifies: "The triggers are the SRE book's list, shortened. Thresholds are each organization's own; Copperleaf's aren't set in the labs."
scene: {type: table, from: "SRE book ch. 15 triggers; the CHG-1014 incident of inc-drill (ops-incident)"}
tables:
  "SRE book triggers":
    columns: [trigger, CHG-1014]
    rows:
      - [user-visible downtime, "?"]
      - [data loss of any kind, "?"]
      - [on-call intervention, "?"]
      - [resolution over a threshold, "?"]
      - [monitoring failure, "?"]
      - [a stakeholder asks, "?"]
simulate:
  - caption: "User-visible downtime: yes. Customers behind isp1, like cust1, couldn't load the shop at all."
    tables: {"SRE book triggers": {set: [[user-visible downtime, "yes: cust1 lost the shop"]]}}
    mark: {"SRE book triggers": {user-visible downtime: ok}}
  - caption: "Data loss: nothing in the incident record says any data was lost. Not this trigger."
    tables: {"SRE book triggers": {set: [[data loss of any kind, none recorded]]}}
    mark: {"SRE book triggers": {data loss of any kind: muted}}
  - caption: "On-call intervention: yes. The fix was a rollback, a revert of the commit, which the SRE book names as its example."
    tables: {"SRE book triggers": {set: [[on-call intervention, "yes: the commit was reverted"]]}}
    mark: {"SRE book triggers": {on-call intervention: ok}}
  - caption: "Resolution time: that depends on a threshold agreed in advance. Without one, the row can't be answered, which is the book's point about setting criteria first."
    tables: {"SRE book triggers": {set: [[resolution over a threshold, depends on the agreed limit]]}}
    mark: {"SRE book triggers": {resolution over a threshold: warn}}
  - caption: "Monitoring failure: no. The alert on cust1's probe found it, not a customer's phone call. The change's own checks were blind to isp1, but that is a contributing factor, not this trigger."
    tables: {"SRE book triggers": {set: [[monitoring failure, "no: the alert found it"]]}}
    mark: {"SRE book triggers": {monitoring failure: muted}}
  - caption: "Any stakeholder may ask: priya, the shop's service owner, could ask even if no trigger fired. Two triggers fired, so CHG-1014 gets a postmortem."
    tables: {"SRE book triggers": {set: [[a stakeholder asks, "priya may ask in any case"]]}}
    mark: {"SRE book triggers": {a stakeholder asks: info}}
```

```quiz
question: "Why does the SRE book want the postmortem triggers agreed before any incident happens?"
choices:
  - text: "So that everyone knows in advance when one is needed"
    correct: true
    why: "Agreed criteria make the postmortem routine instead of a judgment on the people involved; a stakeholder can still ask for one when no trigger fires."
  - text: "Because the monitoring system writes the postmortem automatically when a trigger fires"
    why: "A trigger only says a postmortem is due. People write it, starting from the incident record."
  - text: "So that small incidents never get a postmortem"
    why: "Triggers set a minimum, not a maximum: any stakeholder may request one, and PagerDuty reviews even false alarms."
```

## An error budget as a trigger

Some teams let a number decide. A **service level objective (SLO)**, which `inc-primer` introduced, is a
target for how well a service works, measured in what users feel: for example, the share of requests that
succeed. The SRE workbook defines the **error budget** from it: the SLO is a target percentage, and the error
budget is 100% minus the SLO.

Its worked example: with a 99.9% success SLO, a service that receives 3 million requests in four weeks has a
budget of 3,000 failed requests in that time, so an outage that causes 1,500 errors costs 50% of the budget
([SRE workbook, Implementing SLOs](https://sre.google/workbook/implementing-slos/)).

The workbook's example **error budget policy** turns that into postmortem triggers
([SRE workbook, Example Error Budget Policy](https://sre.google/workbook/error-budget-policy/)):

- If a single incident consumes more than 20% of the error budget over four weeks, the team must
  conduct a postmortem, and it must contain at least one P0 action item (the highest priority) to
  address the root cause.
- If a single *class* of outage consumes more than 20% of the budget over a quarter, the team must put
  a P0 item on its quarterly plan to address it in the next quarter.
- If the service exceeded its budget over the preceding four weeks, all changes and releases stop,
  except P0 fixes and security fixes, until the service is back within its SLO.

The policy also says what it is not: it is not meant as a punishment for missing an SLO.

Why it makes a good trigger: it is agreed before any incident, which is the SRE book's own rule for
triggers, and it is counted in what users felt, not in how dramatic the response was. The class rule
catches what single triggers miss: many small incidents of one kind, none big enough alone. At
Copperleaf the labs define no SLO for the shop, so this trigger can't be applied to CHG-1014. It got
its postmortem from user-visible downtime and an on-call rollback, as the table above showed.

```show
title: "The workbook's budget, spent by one outage"
text: "Step through the SRE workbook's example numbers and its example policy, and see the trigger fire."
simplifies: "The numbers are the workbook's own worked example (a 99.9% SLO, 3 million requests in four weeks); Copperleaf's labs set no SLO."
scene: {type: table, from: "SRE workbook, Implementing SLOs (worked example); Example Error Budget Policy"}
tables:
  "four weeks":
    columns: [item, value]
    rows: []
simulate:
  - caption: "The SLO: 99.9% of requests succeed. Over four weeks the service receives 3 million requests."
    tables: {"four weeks": {set: [["SLO", "99.9% succeed"], ["requests", "3,000,000"]]}}
  - caption: "The error budget is 100% minus the SLO: 0.1% of 3 million, so 3,000 requests may fail in the four weeks."
    tables: {"four weeks": {set: [["error budget", "3,000 failed requests"]]}}
    mark: {"four weeks": {"error budget": info}}
  - caption: "One outage causes 1,500 failed requests: half of the budget, gone in one incident."
    tables: {"four weeks": {set: [["one outage", "1,500 errors = 50%"]]}}
    mark: {"four weeks": {"one outage": bad}}
  - caption: "The policy's line is 20% in four weeks from a single incident. 50% is over it, so a postmortem is required, with at least one P0 action for the root cause. Nobody had to argue for it."
    tables: {"four weeks": {set: [["policy", "> 20%: postmortem + P0"]]}}
    mark: {"four weeks": {"policy": ok}}
```

<details class="deeper"><summary>Going deeper: reading a budget as time, and the two kinds of P0</summary>

The workbook counts the budget in requests, but the same idea works in time. A 99.9% target over
four weeks (28 days, 40,320 minutes) allows 0.1% of it, about 40 minutes, of the service not meeting
its target. That arithmetic is only this lesson's illustration; which way you count depends on how
the service level indicator (SLI) is defined, and the workbook generally recommends a ratio: good events
divided by all events.

The policy's footnote defines P0 as the highest priority of bug: all hands on deck, drop everything
else until it is fixed. It appears twice in the policy with different scopes. For a single incident,
the P0 is an action item inside that postmortem. For a class of outage over a quarter, the P0 goes on
the team's quarterly planning document, which is closer to a problem record (`pm-reading-actions`)
than to one incident's action. The policy's goals name the trade it manages: protect customers from
repeated SLO misses, and give the team an incentive to balance reliability with features.

</details>

```quiz
question: "Under the SRE workbook's example policy, three incidents of the same kind this quarter together used 25% of the quarter's error budget. None of them alone used more than 20% of a four-week budget. What does the policy require?"
choices:
  - text: "No postmortem from the single-incident rule, but a P0 item on the quarterly plan, because one class of outage used more than 20% in the quarter"
    correct: true
    why: "The single-incident rule needs more than 20% from one incident. The class rule adds incidents of one kind over the quarter: 25% is over its line."
  - text: "A postmortem for each of the three incidents, from the 20% rule"
    why: "None of them reached 20% alone. Other triggers, like user-visible downtime, might still call for one."
  - text: "A halt to all changes"
    why: "The halt applies when the whole budget for the preceding four weeks is exceeded, not a fifth of it."
```

## What the full report holds

`soc-incident-lessons` taught the basic report: a timeline, the root cause, what worked and what didn't,
and actions. The SRE book's example postmortem, of an outage of a "Shakespeare search" service,
has more sections: a summary, **impact**, root causes, **trigger**, resolution, detection, action items,
lessons learned (what went well, what went wrong, **where we got lucky**), a timeline and supporting
information ([SRE book, Example Postmortem](https://sre.google/sre-book/example-postmortem/)). Three of
them are what the basic report most often lacks.

**Impact** is the effect on users and revenue, as the example's own note says. Its impact line is an estimate
of the queries lost, with no revenue impact.

The SRE workbook criticizes a bad postmortem whose only figure is the duration, and argues that a
well-informed estimate beats no number at all ([SRE
workbook](https://sre.google/workbook/postmortem-culture/)). PagerDuty adds that how long the impact was
visible can differ from how long the response took: impact may start before anyone notices ([PagerDuty, step
by step](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/step-by-step)).

For CHG-1014: customers behind isp1 couldn't load the shop, those behind isp2 could, and it happened at peak
shopping hours.

**Trigger against causes.** In the Shakespeare example the trigger is a sudden rise in traffic; the root
causes are a resource leak plus exceptionally high load, a bug that had sat unnoticed until the traffic
came. The trigger is what set it off; the causes are why setting it off was enough. For CHG-1014 the
trigger is the change going live. The causes are everything that let a /24 reach edge1 unnoticed.

**Where we got lucky** is for near misses: things that went right by chance and might not next time. In
the example, a mailing list of enthusiasts happened to have the text the service was missing. Luck is
not a control. Naming it turns an accident in your favor into an action.

```show
title: The outage and the incident are not the same length
text: "Step through the timeline of the SRE book's example postmortem (incident #465), all times UTC. One row is what users saw, the other what the responders did."
simplifies: "Eight of the example's timeline entries, shortened. The service and the outage are the book's own example."
scene:
  type: lanes
  from: "SRE book, Appendix D, Example Postmortem, incident #465 timeline (2015-10-21, UTC)"
  lanes: [{users: users}, {team: responders}]
  slots: [{t1453: "14:53"}, {t1454: "14:54"}, {t1501: "15:01"}, {t1502: "15:02"}, {t1518: "15:18"}, {t1536: "15:36"}, {t1600: "16:00"}, {t1630: "16:30"}]
simulate:
  - caption: "14:53. A forum post sends people to the search to find a new sonnet; traffic rises 88 times. This is the trigger."
    pins: {now: t1453}
    mark: {users.t1453: {text: traffic x88, tone: warn}}
  - caption: "14:54. The timeline's own words: OUTAGE BEGINS. Backends start failing under the load. The impact clock starts here, not when anyone reacts."
    pins: {now: t1454}
    mark: {users.t1454: {text: outage begins, tone: bad}}
  - caption: "15:01. The on-call engineer declares the incident and names an incident commander: INCIDENT BEGINS, seven minutes after the outage did."
    pins: {now: t1501}
    mark: {team.t1501: {text: incident declared, tone: info}}
  - caption: "15:02. Someone coincidentally emails a mailing list about the sonnet, and it lands at the top of a responder's inbox. The list had the missing text: a lucky break."
    pins: {now: t1502}
    mark: {team.t1502: {text: lucky email, tone: warn}}
  - caption: "15:18. A developer finds file descriptor exhaustion in the logs and confirms the leak in the code: a cause, not the trigger."
    pins: {now: t1518}
    mark: {team.t1518: {text: leak found in logs, tone: info}}
  - caption: "15:36. OUTAGE MITIGATED: an updated index, with the new sonnet, reaches all clusters."
    pins: {now: t1536}
    mark: {users.t1536: {text: mitigated, tone: warn}}
  - caption: "16:00. OUTAGE ENDS: all traffic is balanced across all clusters again."
    pins: {now: t1600}
    mark: {users.t1600: {text: outage ends, tone: ok}}
  - caption: "16:30. INCIDENT ENDS, after 30 minutes of normal performance, the exit criterion. Users were hurt for 66 minutes (14:54 to 16:00); the response ran from 15:01 to 16:30. The report needs both."
    pins: {now: t1630}
    mark: {team.t1630: {text: incident ends, tone: ok}}
```

```quiz
question: "For CHG-1014, which line belongs under **Trigger**, and which under the causes?"
choices:
  - text: "Trigger: the change going live on edge1. Causes: the conditions that let a /24 reach edge1 unnoticed, such as checks that probed only from cust2"
    correct: true
    why: "The trigger set the failure off at one moment; the causes are why that moment was enough. In the SRE book's example the trigger is a traffic surge and the causes are a leak plus high load."
  - text: "Trigger: the alert on cust1's probe. Causes: the static route"
    why: "The alert is detection, its own section in the report. It came after the failure had started."
  - text: "Trigger and root cause are the same thing here, because there was only one change"
    why: "One change can be the trigger and still need several conditions to do harm: a review that couldn't flag the /24, checks blind to isp1, peak hours."
```

## Incident metrics, and what they can't tell you

Teams like to sum incidents up in numbers, and the usual numbers are intervals on the timeline.
Štěpán Davidovič, a Google site reliability engineer, names the points they run between: first
product impact, detection, mitigation (no more severe impact) and recovery
([Incident Metrics in SRE, O'Reilly, 2021](https://sre.google/resources/practices-and-processes/incident-metrics-in-sre/)).
Time to detect, time to mitigate and time to recover, averaged over many incidents, become the
**mean time to recovery (MTTR)** and its relatives, which he calls MTTx together.

For one incident the intervals are useful facts. In `pm-review-timeline`'s reference run, CHG-1014's first
failed probe was at 00:11:50 UTC, the page at 00:12:31, the revert reached edge1 at 00:14:00 and the first
good probe came at 00:14:02. So: 41 seconds to detect, 2 minutes 10 seconds to mitigate, 2 minutes 12 seconds
of impact. Each interval points at something the team can change; 30 of those 41 seconds are the alert rule's
own wait.

Across incidents, the average misleads. Davidovič studied the public status data of three companies and
Google's own incidents. In each, durations were positively skewed: most incidents short, a few very long. His
conclusion is that MTTx can't be used to evaluate reliability trends, the results of a policy or product, or
overall reliability, and that the median fails the same way, because the incidents are few and vary so much.

The Verica Open Incident Database (VOID), a collection of public incident reports, found the same skew, and
found no correlation between an incident's duration and its severity ([Courtney Nash on the VOID, InfoQ,
2023](https://www.infoq.com/articles/incident-metrics-void)).

Copperleaf's own tracker shows the effect in miniature. Its four incident issues ran 95, 70 and 40 minutes,
and then CHG-1014's 2 minutes 14 seconds. The mean time from declared to resolved was 68 minutes before
CHG-1014 and 52 after. Did the response get 16 minutes better? Nothing changed but the mix: one short incident
arrived. And the issue's times measure the response, not the impact, which began 92 seconds before the issue
existed.

What to use instead depends on the question. Davidovič suggests narrower measures matched to what
you want to know (time to detection on its own, say), direct reliability indicators such as SLOs, and
studies of a sample of incidents. The VOID's report points to SLOs, customer feedback, and the
qualitative findings of the reviews themselves, near misses included.

```show
title: "Copperleaf's mean time to resolve, before and after CHG-1014"
text: "Step through the four incident issues in Copperleaf's tracker, and watch the mean move."
simplifies: "Durations are each issue's created_at to closed_at, rounded to minutes; three incidents are seeded, CHG-1014's is the capture run's."
scene: {type: table, from: "pm-review-timeline reference run, Part 3: Gitea issues #1, #2, #3 and #5"}
tables:
  "incident issues":
    columns: [issue, title, minutes]
    rows: []
  "mean":
    columns: [after, mean minutes]
    rows: []
simulate:
  - caption: "Issue #1, 9 October: checkout hangs for some customers. Declared at 18:20, closed at 19:55: 95 minutes."
    tables: {"incident issues": {set: [["#1", "checkout hangs", "95"]]}}
  - caption: "Issue #2, 4 November: edge2's BGP session to isp2 flaps. 09:05 to 10:15: 70 minutes."
    tables: {"incident issues": {set: [["#2", "BGP session flaps", "70"]]}}
  - caption: "Issue #3, 4 December: product images missing for some customers. 19:40 to 20:20: 40 minutes. The mean of the three is 68 minutes."
    tables: {"incident issues": {set: [["#3", "images missing", "40"]]}, "mean": {set: [["#1-#3", "68"]]}}
  - caption: "Issue #5, CHG-1014: declared 00:13:22, closed 00:15:36, 2 minutes 14 seconds. The mean drops to 52 minutes."
    tables: {"incident issues": {set: [["#5", "shop down via isp1", "2.2"]]}, "mean": {set: [["#1-#5", "52"]]}}
    mark: {"mean": {"#1-#5": warn}}
  - caption: "In the end the mean improved by 16 minutes and nothing about the response changed: one short incident joined three long ones. This is Davidovič's point, at Copperleaf's scale."
    mark: {"mean": {"#1-#3": muted, "#1-#5": bad}}
```

<details class="deeper"><summary>Going deeper: how Davidovič tested MTTR</summary>

Davidovič used a Monte Carlo simulation: a computer experiment repeated many times with random
draws. He took real incident durations, split them at random into two groups, and
shortened every incident in one group by 10%, as if a new tool or process really worked. Then he
compared the MTTR of the two groups, over many runs.

The improvement was real in every run, and still hard to see. Looking for at least a 15-minute
improvement in MTTR, the odds of seeing one were only 49%, 50% and 64% for the three companies. Then
he ran it with no change at all: the incidents were left as they were. There was still a 19% chance
(23% and 10% at the other two) of seeing an MTTR improvement of half an hour or more, from chance
alone.

He also names the exceptions. An average works when there are very many similar items, as with
Backblaze's published hard drive statistics, tens of thousands of drives per model; and a truly
dramatic change, such as cutting durations to a fifth, shows up anyway, in MTTR and in other ways.
His advice for any metric: decide what size of change matters to you, then test whether the data
could show it.

</details>

```quiz
question: "After a new paging tool arrives, a team's MTTR for the quarter falls from 70 to 50 minutes. What does Davidovič's report say about concluding that the tool works?"
choices:
  - text: "It can't be concluded from MTTR: with few, highly varied incidents, changes that size happen by chance even when nothing changed"
    correct: true
    why: "His simulations showed sizable MTTR improvements with no change to the incidents at all. Measure the step the tool affects, such as time to detection, instead."
  - text: "It works: a 20-minute drop is too large to be chance"
    why: "In his simulation of unchanged incidents, one company still had a 19% chance of a half-hour MTTR improvement."
  - text: "Use the median instead, and the conclusion holds"
    why: "He showed the median fails the same way. The problem is the small number of incidents and their spread, not the kind of average."
```

## Root cause, contributing factors and the five whys

The vocabulary is not settled. The SRE book's sections say "root causes", in the plural, and its note suggests
the **five whys** to understand the contributing factors ([SRE book, Example
Postmortem](https://sre.google/sre-book/example-postmortem/)). The five whys is simple: agree on the problem,
ask why it happened, ask why again of the answer, and keep going, about five times. Atlassian's guide uses it
in the review meeting, and its playbook notes it may take fewer or more than five ([Atlassian, 5
Whys](https://www.atlassian.com/team-playbook/plays/5-whys)). The method comes from Toyota's factories, where
it later had critics too (the fold below tells that story).

<details class="deeper"><summary>Going deeper: where the five whys come from, and its critics</summary>

The method comes from manufacturing. Taiichi Ohno, credited with designing the Toyota
Production System, called repeating why five times "the basis of Toyota's scientific approach", and said that
by doing so "the nature of the problem as well as its solution becomes clear".

Others at Toyota later criticized it: Teruyuki Minoura, a former managing director of global purchasing, said
it was too basic a tool to analyze root causes at the depth needed to ensure an issue is fixed. The article
also lists two criticisms, stopping at symptoms and isolating a single root cause ([Wikipedia, Five
whys](https://en.wikipedia.org/wiki/Five_whys), citing Ohno's 1988 book and a 2003 Toyota publication).

</details>

Try it on CHG-1014. Why couldn't cust1 load the shop? edge1 dropped the replies. Why? It had a blackhole
route for isp1's whole /24. Why? The change said /24 where /32 was meant. Why? The person who wrote it
typed the wrong length. The chain is short, every step is true, and it ends at a person.

Others reject the single root cause. Cook argues that a failure in a complex system needs several faults
at once, each harmless alone, so there is no isolated cause; naming one reflects a social need to blame,
not how the failure worked (points 3 and 7 of [How Complex Systems Fail](https://how.complexsystems.fail/)).
PagerDuty's guide follows him: there is no single root cause, find contributing factors instead, and an
individual's action is never a root cause
([PagerDuty, step by step](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/step-by-step)).

Allspaw's essay on the five whys names what the chain misses ([The Infinite
Hows](https://www.kitchensoap.com/2014/11/14/the-infinite-hows-or-the-dangers-of-the-five-whys/)). Each "why"
takes one answer and drops the others, so you get one line where there was a web.

"Why" pushes toward "who". The answers are judged with hindsight ("used in the wrong way" is only wrong
because we know the outcome). And the cause isn't found but built: you have "found the root cause" at the
moment you stop asking. He suggests asking "how": how the engineer judged the change safe, where their
confidence came from, what pressure they were under. Those answers describe conditions you can change.

For CHG-1014 the labs work from four contributing factors, not one cause: no check probed from isp1's
customers; the rollback trigger watched one probe, cust2's; the change went in at peak shopping hours;
the review didn't flag a /24 where a /32 was intended. Remove any one and the outage is smaller, shorter
or caught before it reached a customer.

```show
title: Five whys on CHG-1014, and what it leaves out
text: "Step down the chain of whys, then see the conditions the chain never asked about."
simplifies: "One chain and four factors, in short labels; the factors are the ones this module's labs work from."
scene:
  type: tree
  layout: outline
  from: "the CHG-1014 incident of inc-drill (ops-incident), its contributing factors"
  nodes:
    - {id: top, label: "cust1 can't reach shop"}
    - {id: w1, parent: top, label: edge1 drops replies}
    - {id: w2, parent: w1, label: "blackhole for isp1's /24", hidden: true}
    - {id: w3, parent: w2, label: "/24 typed, /32 meant", hidden: true}
    - {id: w4, parent: w3, label: "ends at a person: sam", hidden: true}
    - {id: how, parent: top, label: "how did it get through?", hidden: true}
    - {id: cf1, parent: how, label: checks probed cust2 only, hidden: true}
    - {id: cf2, parent: how, label: rollback watched cust2, hidden: true}
    - {id: cf3, parent: how, label: went in at peak hours, hidden: true}
    - {id: cf4, parent: how, label: "review: no /24 vs /32", hidden: true}
simulate:
  - caption: "The problem everyone agrees on: cust1, behind isp1, can't load the shop. Why? edge1 drops the replies to it."
    mark: {top: bad, w1: {text: why 1, tone: warn}}
  - caption: "Why? edge1 has a static blackhole route for 203.0.113.0/24, isp1's customer network."
    add: [w2]
    mark: {w2: {text: why 2, tone: warn}}
  - caption: "Why? The change said /24 where the scanner's /32 was meant."
    add: [w3]
    mark: {w3: {text: why 3, tone: warn}}
  - caption: "Why? Because the person who wrote it typed it. The chain stops at sam, the same place as the bot's draft, and there is nothing left to fix but a person."
    add: [w4]
    mark: {w4: {text: blame, tone: bad}}
  - caption: "Ask how instead: how did a wrong /24 get through a review, two checks and a rollback trigger, at the busiest time of day?"
    add: [how]
    mark: {how: info}
  - caption: "Four conditions appear, each of which the team can change. None of them is on the chain of whys, because each why kept only one answer."
    add: [cf1, cf2, cf3, cf4]
    mark: {cf1: ok, cf2: ok, cf3: ok, cf4: ok}
```

```quiz
question: "A colleague runs five whys on CHG-1014 and reports one root cause: \"insufficient care when typing prefixes\". What is the main problem with that result?"
choices:
  - text: "The chain kept one answer at each step and ended at a person, so the conditions that let the /24 through, like checks only from cust2, never came up"
    correct: true
    why: "Each why drops the other answers. Asking how the change passed review and checks finds the contributing factors the team can change."
  - text: "Five whys should have been stopped at three"
    why: "The number isn't the problem; Atlassian's own playbook says it may take more or fewer. The single line of answers is."
  - text: "Nothing: a root cause about care is fine as long as it names no one"
    why: "It still points at a person's attribute, and its only fix is \"be more careful\", which changes nothing in the process."
```

## How a review meeting runs

The written postmortem comes first; the meeting deepens it. PagerDuty's guide is the most detailed public
description ([PagerDuty, The Postmortem Meeting](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/postmortem-meeting)).
The owner sends the document to everyone 24 hours ahead, so the meeting doesn't spend its time reading
it aloud. PagerDuty books 30 minutes to an hour, depending on the incident
([step by step](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/step-by-step)).

Who comes: the incident commander, the service owners and the engineers who responded, the engineering
manager and the product manager of the affected systems, and for the worst incidents a customer
liaison. For CHG-1014 that is you (the incident commander), sam, jo, priya and lee.

The **facilitator** runs it, and is not one of the people who were active in the incident: they need to talk,
so they shouldn't also be steering. The facilitator makes sure everyone is heard, asks questions, keeps time,
cuts tangents, and speaks as little as possible. They don't make decisions, take sides, share their own ideas
or comment on what people say.

Ground rules come first: everyone speaks, nobody dominates, the review is blameless. Some PagerDuty teams
agree a safe phrase for when the talk drifts: "enough, let's move on". The guide quotes Norm Kerth's prime
directive: everyone did the best job they could, given what they knew at the time.

<details class="deeper"><summary>Going deeper: where the Prime Directive comes from</summary>

The line PagerDuty quotes is Norm Kerth's **Retrospective Prime Directive**, from his book *Project
Retrospectives: A Handbook for Team Reviews* ([Retrospective Wiki, The Prime
Directive](https://retrospectivewiki.org/index.php?title=The_Prime_Directive)). The book, by Norman L. Kerth
with a foreword by Gerald M. Weinberg, was published by Dorset House in 2001 ([Dorset House, Project
Retrospectives](https://dorsethouse.com/books/pr.html)), so the directive began in reviews of whole projects,
not of incidents.

It asks the team to believe, whatever the review finds, that everyone did the best job they could with what
they knew at the time, their skills and abilities, the resources they had and the situation they were in.

Two things make it useful in a postmortem. It is read out at the start, so it is a ground rule
everyone heard, not the facilitator's opinion. And its list is a checklist for the second story:
what did they know, what could they do, what did they have, what was going on. Each item points at
something outside the person that the review can examine. It doesn't claim that nobody made a
mistake; it claims that the mistake makes sense once you know those four things.

</details>

The agenda has three parts: the owner summarizes the causes and the timeline, and the facilitator asks
about the larger cultural and structural factors; the owner presents the action items, and the
facilitator asks whether the team is confident they will reduce a repeat and whether leadership will
commit to them; the customer liaison covers customer impact and approves any outside message. The most
important outcome, in PagerDuty's words, is buy-in for the action plan.

Allspaw's advice for getting the stories is to let each person tell theirs first, without replaying the data
at them, tell it back to check you understood, then rebuild step by step how the world looked to them at each
moment ([The Infinite
Hows](https://www.kitchensoap.com/2014/11/14/the-infinite-hows-or-the-dangers-of-the-five-whys/)).

The SRE book adds a review of the written draft by a group of senior engineers: was the impact assessed in
full, did the analysis go deep enough, is the action plan right and at the right priority? An unreviewed
postmortem, it says, might as well never have existed ([SRE book, Postmortem
Culture](https://sre.google/sre-book/postmortem-culture/)).

```show
title: CHG-1014's review meeting, agenda item by agenda item
text: "Step through PagerDuty's sample agenda with Copperleaf's people in the roles."
simplifies: "The customer-impact item is left out (it is for the worst incidents, with a customer liaison); a real meeting has far more talk than these lines."
scene:
  type: ladder
  from: "PagerDuty Ops Guides, The Postmortem Meeting (sample agenda, attendees, facilitation tips)"
  parties: [{owner: postmortem owner}, {fac: facilitator}, {room: "you, sam, jo, priya"}, {lead: "lee, manager"}]
simulate:
  - caption: "A day before, the owner sends the written postmortem to everyone, so the meeting is for talking, not reading."
    send: [{from: owner, to: room, label: "the draft, 24 h ahead"}]
  - caption: "The facilitator, someone who wasn't active in the incident, opens with the ground rules."
    send: [{from: fac, to: room, label: "blameless; everyone speaks, no one hogs"}]
  - caption: "Agenda item 1: the owner summarizes the causes and the timeline."
    send: [{from: owner, to: room, label: causes and timeline}]
  - caption: "The facilitator asks a what question, not a who or a why: what larger factors got us here? This is where checks only from cust2, and peak hours, come up."
    send: [{from: fac, to: room, label: "what structural factors got us here?"}]
  - caption: "Agenda item 2: the owner presents the proposed action items."
    send: [{from: owner, to: room, label: proposed action items}]
  - caption: "The facilitator asks whether the team is confident the plan will reduce a repeat, and what more might be needed."
    send: [{from: fac, to: room, label: "confident this stops a repeat?"}]
  - caption: "Then the question to leadership: will you commit to prioritizing these actions?"
    send: [{from: fac, to: lead, label: "will you prioritize these?"}]
  - caption: "lee commits. Buy-in for the action plan is the meeting's most important outcome; tracking the actions to done is the subject of pm-reading-actions."
    send: [{from: lead, to: fac, label: "yes: buy-in for the plan"}]
```

```quiz
question: "You were CHG-1014's incident commander, and you know the timeline best. Should you facilitate the review meeting?"
choices:
  - text: "No: you need to contribute your account, and the facilitator keeps their own views out, so someone who wasn't active in the incident should run it"
    correct: true
    why: "PagerDuty's guide says the owner, the incident commander and other active responders should contribute, not facilitate; the facilitator asks, times and speaks as little as possible."
  - text: "Yes: the person who knows most should run the meeting"
    why: "Knowing most is a reason to speak, not to steer. A facilitator doesn't need to be an expert in the system, only in the process and in blamelessness."
  - text: "Yes, as long as you also make the final decision on each action"
    why: "The facilitator makes no decisions. Commitment to the actions comes from leadership, here lee."
```

## Facilitating: descriptions, not explanations

The meeting's agenda is the easy part; the questions are the hard part. Etsy's *Debriefing
Facilitation Guide*, by John Allspaw, Morgan Evans and Daniel Schauenberg, is a public handbook for
exactly that ([Etsy, Debriefing Facilitation Guide, PDF](https://extfiles.etsy.com/DebriefingFacilitationGuide.pdf)).
Its starting point is that a debriefing exists to learn how people normally do their work, not to
produce a list of fixes.

The work starts before the meeting. The facilitator reads the timeline in advance and marks the
pivot points. They talk beforehand to the people closest to the action, who know most and may fear
being blamed, or already blame themselves; the guide asks the facilitator to make them feel safe to
tell their story. They write down open questions, ones without a yes or no answer. And they make sure
there is a dedicated note-taker, because one of the most important outcomes is the annotated
timeline that everyone in the room agrees on.

In the room, the guide's rule of thumb is to ask *how* instead of *why*. Asking why creates a story of our
own, it says, and draws out only the evidence for it; asking how lets you hear other people's stories. The aim
is **descriptions, not explanations**: explanations tend to be reductive or defensive, while descriptions
build the context.

So the facilitator asks about the cues someone noticed, how they judged the situation, what options they
considered, how they knew what they knew, what pressure they were under, and when they decided to ask for
help.

Two habits help. **Ask dumb questions**: the facilitator can ask what a term means without risking
ridicule, and the expert who answers shows the room knowledge it didn't know it lacked. And **zoom
in** when someone says a step was "obvious": ask what makes it obvious, and whether the rest of the
room agrees. That is often where the hidden expertise, or the hidden gap, is.

```show
title: "Asking how, in CHG-1014's review"
text: "Step through four things people might say in the review, and the question the guide's patterns suggest for each."
simplifies: "The statements are written for this lesson; the kinds of question are the Etsy guide's (cues, judgments, decisions, knowing)."
scene: {type: table, from: "Etsy Debriefing Facilitation Guide, question patterns; the CHG-1014 incident of inc-drill"}
tables:
  "in the room":
    columns: [someone says, ask about, a question]
    rows: []
simulate:
  - caption: "jo: \"The diff looked fine.\" That is a judgment. Ask how they arrived at it: what did jo look at, and what does a fine diff usually look like?"
    tables: {"in the room": {set: [["the diff looked fine", "the judgment", "what did you look at?"]]}}
  - caption: "sam: \"I knew the scanner had to be stopped right away.\" Someone says I knew. Ask how they knew: was it something they'd been told, or had seen before?"
    tables: {"in the room": {set: [["it had to stop right away", "how they knew", "where did that come from?"]]}}
  - caption: "sam: \"I added the route the way I always do.\" A mental model of normal work. Ask what normal looks like, and whether there are other ways."
    tables: {"in the room": {set: [["the way I always do", "normal work", "what usually happens next?"]]}}
  - caption: "You: \"I decided to revert rather than fix the route in place.\" A decision. Ask about the options: what else was possible, and what brought you to this one?"
    tables: {"in the room": {set: [["I decided to revert", "the options", "what else could you do?"]]}}
  - caption: "In the end no question asks why someone made a mistake. Each one asks for a description, and each answer is a fact about the system: what review shows, what normal looks like, which options there were."
    mark: {"in the room": {"the diff looked fine": ok, "it had to stop right away": ok, "the way I always do": ok, "I decided to revert": ok}}
```

<details class="deeper"><summary>Going deeper: how Etsy knows a debriefing worked</summary>

The guide sets two plain success measures for a facilitator: did the meeting produce new information
that affects future work, and are people willing to come to the next one? It turns them into two
thresholds. Did at least one person learn one thing that will change how they work? Did at least half
of the attendees say they would attend another debriefing? If both answers are yes, the facilitator
did the job.

It also offers a trick for the room: pause now and then and ask people to raise a hand if they've
learned something they didn't know before. Hands go up, and the room sees that the time is well
spent. The guide's warning is the other side of the same coin: fear of retribution or punishment,
even the subtle social kind, silences people, and without safety in the room and in the wider
community, effective debriefings are nearly impossible.

Notice what neither measure counts: the number of action items. That is deliberate, and it is where
the guide and the PagerDuty agenda differ in emphasis. PagerDuty wants buy-in for the actions; Etsy
wants learning first. A team can ask for both, as long as the actions come out of the learning.

</details>

```quiz
question: "In CHG-1014's review, jo says the change \"obviously\" looked safe. What does the Etsy guide suggest the facilitator do?"
choices:
  - text: "Zoom in: ask what made it look obvious, and whether the rest of the room sees it the same way"
    correct: true
    why: "The guide calls a claim of common knowledge a solid cue to dig deeper. The answer describes what review showed and what was missing."
  - text: "Ask why jo didn't check the prefix"
    why: "A why question invites an explanation and a defense. The guide asks how instead, to get a description."
  - text: "Move on: a reviewer's judgment isn't a fact about the system"
    why: "How the judgment was made is exactly the fact: it shows what the review process let a reviewer see."
```

## What goes wrong and how you'd see it

A postmortem process fails quietly. These are the common ways, each with the trace it leaves.

- **The review stops at a person.** The draft says "human error" or names who pushed the change, and
  every action is a version of "be more careful". You see it in the words, which is why this
  module's labs lint the draft for them.
- **The postmortem comes too late.** Written weeks after, its timeline says "around ten" and "a bit
  later", and nobody can find the records. The SRE workbook's bad example was published four months
  after the incident.
- **Nobody agreed the triggers.** Some incidents get a review and similar ones don't, depending on
  who argues. You see it as incidents in the tracker with no postmortem linked.
- **The meeting has a dominant voice.** The incident commander, or the most senior person in the room,
  tells the story and others nod. Few people speak, and fewer come back next time.
- **A metric becomes the scoreboard.** MTTR on a dashboard swings from quarter to quarter and gets
  credited to whatever changed last. Davidovič showed such swings happen with no change at all.
- **The error budget burns without a review.** The SLO dashboard shows a fifth of the budget gone in
  one incident, and no postmortem was opened, because the policy was never written down.

The common thread is that each failure ends the learning early: at a name, a guess, a loud voice or a
number. Each fix is one this lesson has given: the second story, a prompt timeline from the records,
triggers agreed in advance, a facilitator who asks how, and a measure matched to its question.

```show
title: "Four warning signs, and where they show"
text: "Step through four signs that the review process is failing, and the record that shows each one."
simplifies: "Four of the six signs above; the records are the kinds this module's labs use (the draft, the tracker, the meeting, the metrics)."
scene: {type: table, from: "SRE workbook ch. 10; Etsy Debriefing Facilitation Guide; Davidovič 2021; Error Budget Policy"}
tables:
  "warning signs":
    columns: [sign, where you'd see it]
    rows: []
simulate:
  - caption: "The review stops at a person: the draft's cause is a name or \"human error\", and the actions all ask people to be careful."
    tables: {"warning signs": {set: [["stops at a person", "the draft's cause and actions"]]}}
    mark: {"warning signs": {"stops at a person": bad}}
  - caption: "Too late: the postmortem's date is weeks after the incident, and its timeline has times with no source."
    tables: {"warning signs": {set: [["written too late", "dates; rows with no source"]]}}
    mark: {"warning signs": {"written too late": warn}}
  - caption: "A dominant voice: the meeting notes hold one person's account, and Etsy's second measure fails, people don't want to come back."
    tables: {"warning signs": {set: [["one voice in the room", "notes; who comes next time"]]}}
    mark: {"warning signs": {"one voice in the room": warn}}
  - caption: "In the end, the metric as scoreboard: MTTR moves, and the change gets credited without any study of the step it was meant to improve."
    tables: {"warning signs": {set: [["MTTR as a scoreboard", "a dashboard and its claims"]]}}
    mark: {"warning signs": {"MTTR as a scoreboard": warn}}
```

```quiz
question: "A team's postmortems all arrive about three weeks after their incidents. What will you most likely see in them?"
choices:
  - text: "Timelines with gaps and guessed times, because details were forgotten and records were not gathered while they were fresh"
    correct: true
    why: "The SRE workbook warns that a late postmortem loses key details; its good example was circulated less than a week after the incident closed."
  - text: "Better actions, because the team had longer to think"
    why: "Time helps the thinking only if the facts were captured. Late postmortems usually lose the facts first."
  - text: "Nothing different: the incident record holds all the times anyway"
    why: "The incident record holds the response, not the impact or the detection, as the timeline lab shows."
```

## Summary

- A troubleshooting write-up says what broke on the device. A postmortem says who was hurt and for how long,
  how it was possible, and what will change, and its actions go back into the docs, runbooks, changes and
  on-call checks.
- Blameless is practical: people who expect punishment hold back what you need to know. The engineers stay
  accountable as the experts who explain what happened and help design the fixes.
- Ask for the second story, how the action made sense at the time. Hindsight makes the warning signs look
  clearer than they were.
- Agree the triggers before any incident, and let any stakeholder ask anyway. An error budget policy can be
  one of them: more than 20% of a four-week budget spent by one incident requires a postmortem.
- Impact is measured on the users, not on the response. The trigger is the event that set the failure off;
  the causes are the conditions that made that event enough.
- A chain of five whys keeps one answer at each step and tends to end at a person. Asking how finds several
  contributing factors, each of which the team can change.
- Time to detect and time to mitigate are useful facts about one incident. Averaged over a few varied
  incidents, as MTTR, they move by chance and can't show a trend.
- The facilitator wasn't active in the incident, asks how instead of why, and makes no decisions. The
  meeting's most important outcome is buy-in for the action plan.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Postmortem | the written review of an incident, and the meeting about it; also called a post-incident review | The big picture |
| Blameless | looking for how the system let something happen, not for who to punish | Why blameless |
| Second story | how an action made sense to the person at the time, instead of "a person made an error" | Why blameless |
| Hindsight bias | knowing the outcome makes the events before it look more obvious than they were | Why blameless |
| Just culture | a culture in which discipline follows inappropriate behavior, not harm | Why blameless |
| Error budget | 100% minus the SLO: the failure the objective allows | An error budget as a trigger |
| Impact | the effect on users and revenue: who couldn't do what, and for how long | What the full report holds |
| Trigger | the event that set the failure off, such as a change going live | What the full report holds |
| Near miss | something that went right by chance and might not next time | What the full report holds |
| MTTR | mean time to recovery: the average, over many incidents, of the time to recover | Incident metrics, and what they can't tell you |
| Contributing factor | one of several conditions that together made the failure possible | Root cause, contributing factors and the five whys |
| Facilitator | the person who runs the review meeting and keeps their own opinions out of it | How a review meeting runs |

## Check your understanding

1. In a sentence, what does a postmortem of CHG-1014 cover that its troubleshooting write-up doesn't?
2. A teammate says "blameless means nobody is responsible". What would you answer, using what Allspaw
   says engineers are "on the hook" for?
3. Your team has no postmortem criteria yet. Write three triggers you'd agree on, and say which of them
   CHG-1014 met.
4. The outage lasted from when cust1's first probe failed to when it passed again; the incident from the
   page to the closed record. Why does the report need both lengths?
5. Rewrite "sam should have double-checked the prefix" as one or more contributing factors.
6. A manager wants MTTR on the team's dashboard as the measure of incident response. What would you propose
   instead, and why?

## Where you'll see this

- `pm-reading-actions`: kinds of action, which a review tends to miss, tracking to done, problems and known errors.
- `pm-review-timeline`: CHG-1014's timeline rebuilt from the real records, in UTC, impact against response, and the intervals this lesson's metrics section reads.
- `pm-review-write`: the bot's blaming draft rewritten, with impact, trigger, contributing factors and where you got lucky.

## Reference

- [Site Reliability Engineering, ch. 15, Postmortem Culture: Learning from Failure](https://sre.google/sre-book/postmortem-culture/): what a postmortem is, the triggers, blameless culture, review criteria, "no postmortem left unreviewed"
- [Site Reliability Engineering, Appendix D, Example Postmortem](https://sre.google/sre-book/example-postmortem/): the sections (impact, root causes, trigger, resolution, detection, action items, lessons learned, where we got lucky, timeline) and their notes
- [The Site Reliability Workbook, ch. 10, Postmortem Culture](https://sre.google/workbook/postmortem-culture/): a bad and a good postmortem of one incident, blameful language, publishing promptly
- [PagerDuty Postmortem Best Practices](https://docs.pagerduty.com/ops-guides/postmortem-best-practices) (Apache-2.0): [what a postmortem is](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/what-is-a-postmortem), [the process step by step](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/step-by-step), [blameless postmortems](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/blameless-postmortem), [the meeting](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/postmortem-meeting)
- [Atlassian, Incident postmortems](https://www.atlassian.com/incident-management/postmortem): severity triggers, timing, the five whys in the meeting, specific timestamps
- [Atlassian, How to run a blameless postmortem](https://www.atlassian.com/incident-management/postmortem/blameless): best intentions, accountability
- [Atlassian Team Playbook, 5 Whys](https://www.atlassian.com/team-playbook/plays/5-whys): the method step by step
- [John Allspaw, Blameless PostMortems and a Just Culture (Etsy Code as Craft, 2012)](https://www.etsy.com/codeascraft/blameless-postmortems): what blame hides, second stories, accountability
- [John Allspaw, The Infinite Hows (or, the Dangers of the Five Whys) (2014)](https://www.kitchensoap.com/2014/11/14/the-infinite-hows-or-the-dangers-of-the-five-whys/): what a chain of whys misses, asking how, debriefing
- [Richard I. Cook, How Complex Systems Fail](https://how.complexsystems.fail/): multiple failures (3), no root cause (7), hindsight bias (8)
- [Atlassian Incident Management Handbook, PDF edition (2019)](https://pages.eml.atlassian.com/rs/594-ATC-127/images/Atlassian-incident-management-handbook-.pdf): postmortems always for severity 1 and 2 incidents
- [The Site Reliability Workbook, ch. 2, Implementing SLOs](https://sre.google/workbook/implementing-slos/): the error budget as 100% minus the SLO; the 3 million requests, 3,000 errors, 1,500 = 50% example; SLIs as good events over all events
- [The Site Reliability Workbook, Appendix B, Example Error Budget Policy](https://sre.google/workbook/error-budget-policy/): the 20% single-incident and class-of-outage rules, the P0 action item, the change halt, the policy's goals and non-goals
- [Štěpán Davidovič, Incident Metrics in SRE: Critically Evaluating MTTR and Friends (O'Reilly, 2021)](https://sre.google/resources/practices-and-processes/incident-metrics-in-sre/): the incident stages, MTTx, skewed durations, the Monte Carlo test, exceptions and better options
- [Courtney Nash and Matt Campbell, Moving Past Simple Incident Metrics: Courtney Nash on the VOID (InfoQ, 2023)](https://www.infoq.com/articles/incident-metrics-void): the VOID's findings on skewed durations, duration against severity, and what to measure instead
- [John Allspaw, Morgan Evans, Daniel Schauenberg, Debriefing Facilitation Guide (Etsy)](https://extfiles.etsy.com/DebriefingFacilitationGuide.pdf): preparing a debriefing, how instead of why, descriptions not explanations, question patterns, dumb questions, zooming in, success measures; Hollnagel and Dekker quoted
- [Retrospective Wiki, The Prime Directive](https://retrospectivewiki.org/index.php?title=The_Prime_Directive): Norm Kerth's wording
- [NIST SP 800-61 Rev. 3 (April 2025)](https://csrc.nist.gov/pubs/sp/800/61/r3/final): the CSF 2.0 incident response life cycle model, the Improvement category ID.IM and its subcategories, the mapping of the old phases
- The SRE book's ch. 15, above, also: "Written by John Lunney and Sue Lueder"; blameless culture "originated in the healthcare and avionics industries where mistakes can be fatal" (Introduction)
- The SRE workbook's ch. 10, above, also: "thousands of postmortems stored, dating back to 2009" (Introduction)
- [Site Reliability Engineering, Preface](https://sre.google/sre-book/preface/): edited by Betsy Beyer, Chris Jones, Jennifer Petoff and Niall Richard Murphy, O'Reilly, copyright 2016 (Introduction)
- [The Site Reliability Workbook, Preface](https://sre.google/workbook/preface/): O'Reilly, copyright 2018 (Introduction)
- [Aviation Safety Reporting System, Immunity policies](https://asrs.arc.nasa.gov/overview/immunity.html): the Federal Aviation Administration's voluntary program from April 30, 1975; funded by it, run by the National Aeronautics and Space Administration for anonymity; no use of reports in enforcement except criminal offenses and accidents; the conditions of AC 00-46F (inadvertent, no finding in the previous 5 years, report within 10 days) (Introduction)
- [Wikipedia, Just culture](https://en.wikipedia.org/wiki/Just_culture): Reason (1997) and Marx (2001), as the article cites them; discipline linked to inappropriate behavior, not harm (Introduction)
- [Wikipedia, Richard Cook (safety researcher)](https://en.wikipedia.org/wiki/Richard_Cook_(safety_researcher)): 1953–2022, anesthesiologist, the Cognitive Technologies Laboratory 1994–2012, *How Complex Systems Fail* republished in *Web Operations* (Introduction)
- [Adaptive Capacity Labs](https://www.adaptivecapacitylabs.com/): Allspaw as Etsy's chief technology officer and his Lund University degree; the company co-founded by Cook, Allspaw and Woods; Woods and resilience engineering, 2000–2003 (Introduction)
- The Infinite Hows, above, also: first and second stories taken from *Behind Human Error*; the link to the Etsy post of May 22, 2012 (Introduction)
- [Wikipedia, Five whys](https://en.wikipedia.org/wiki/Five_whys): Ohno and the Toyota Production System (citing Ohno, 1988); Minoura's criticism, stopping at symptoms, a single root cause (citing Toyota, 2003) (the five whys fold)
- [Dorset House, Project Retrospectives](https://dorsethouse.com/books/pr.html): Norman L. Kerth, foreword by Gerald M. Weinberg, ©2001 (the Prime Directive fold)
