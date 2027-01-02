# Write it blameless: from sam's draft to contributing factors

## Introduction

**What this lab is about.** A postmortem is written in words, and the words decide what the team looks at next. A report that names a person as the cause ends the search there, and nothing changes for the next engineer who meets the same checks and the same review. The Site Reliability Engineering book (the SRE book) gives the short form: blameless postmortems fix systems and processes, not people ([SRE book, ch. 15](https://sre.google/sre-book/postmortem-culture/)). This lab writes the report of CHG-1014 that way, from the timeline, with contributing factors in place of a culprit.

**The story so far.** `pm-primer`'s Introduction tells where blameless reviews came from, healthcare and aviation, and where this lab's "first story" and "second story" came from: John Allspaw took the distinction from the safety book *Behind Human Error* ([The Infinite Hows](https://www.kitchensoap.com/2014/11/14/the-infinite-hows-or-the-dangers-of-the-five-whys/)). The sections of a full report, and a lint that catches blaming words, are this lab's own topic, taught in its Concepts.

**Where this lab fits.** This is the second lab of the postmortem module's review series. `pm-review-timeline` built the timeline this report is written from; `pm-review-actions` turns the contributing factors you write here into tracked actions, and `pm-review-problem` ends the series.

## Before you start

- `pm-review-timeline`: the timeline of CHG-1014 in Coordinated Universal Time (UTC), in `postmortems/CHG-1014.md`, which this lab builds on. **Next lab** starts each lab of this series from the reference state: it redeploys the topology and applies the earlier labs' solutions, so your own file from the earlier lab is replaced by the reference one.
- `soc-incident-lessons`: a post-incident report's basic parts (a timeline, the root cause, what worked and what didn't, actions).
- `pm-primer`: why the review is blameless, the trigger against the causes, and contributing factors.
- `pm-reading-actions`: the four kinds of action (prevent, detect, mitigate, process) the Action items section uses.

## Scenario

The timeline is done: ten rows, each in UTC and each with its source. Every other section of the postmortem is still the template's comment. Copperleaf's shop is reached through two Internet service providers (ISPs), isp1 and isp2. On the postmortem issue, sam has posted a first draft "so we don't lose it", and it names one cause: sam. Your job is to write the rest of the report from the timeline, turn that draft into contributing factors, and get the team's blameless-language lint to pass.

Each lab of this series starts its own run of the incident (the replay runs again at every start), so CHG-1014's times here differ from those in `pm-review-timeline` and from your own, by minutes or hours; the lengths between them stay close.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: `/root/ops` (netops/ops, the postmortems) and `/root/network`, Git user `you` | `192.168.0.10` |
| `git` | Gitea: netops/ops (the incident #5 and postmortem #6 issues), netops/network (CHG-1014 is #1) | `192.168.0.11` |
| `mon` | Prometheus, Alertmanager, the pager, Loki; `pm-check`, which grades this lab | `192.168.0.12` |
| `edge1` | the edge router toward isp1, where CHG-1014 was deployed | `192.168.0.1` |
| `cust1`, `cust2` | a customer behind isp1 and one behind isp2, each probing the shop | `192.168.0.41`, `.42` |

## Concepts for this lab

### The sections of a full report, and what fills each

`soc-incident-lessons` taught a basic report. The template in `postmortems/TEMPLATE.md` follows the fuller one in the SRE book: each section answers one question, and most answers come straight from the timeline.

| Section | The question it answers | Where the answer comes from |
|---|---|---|
| Summary | What broke, for whom, how long, what brought it back? | the other sections, in two or three sentences |
| Impact | Who couldn't do what, for how long, measured? | `impact-start` to `impact-end` (the probes) |
| Trigger | Which event set it off? | `deployed`: the change reaching edge1 |
| Contributing factors | Which conditions let the trigger hurt? | the review; each tied to a timeline key |
| Detection | How did we find out, how long after the impact began? | `impact-start` to `page` |
| Resolution | What brought it back, and why that? | `declared`, `mitigated`, `impact-end` and the incident's comments |
| What went well, What went wrong | What to keep, what to change | the review |
| Where we got lucky | What went right by chance? | the review |
| Action items | What will be different, of which kind, owned by whom? | one per factor (`pm-reading-actions`) |

A length is always two timeline rows subtracted, so it is only as good as those rows. That is why the last lab took each time from its own record.

### Trigger against conditions

The **trigger** is the one event that set the failure off. The **contributing factors** are the conditions, already there before it, that let that event become an outage or made it longer.

Remove one condition and the same trigger does less harm. The SRE book's example postmortem keeps the two apart: its trigger is a surge of traffic, and its causes are a leak and the load that the surge only exposed. For CHG-1014 the trigger is the deploy of a /24 where a /32 was meant; the conditions are why nothing between the commit and the customers noticed.

A blaming sentence is a condition seen from the wrong side. "jo should have caught the mask" is true in hindsight, but it changes nothing: the next reviewer will see the same one-line route. Ask how the review worked instead, and the condition appears: it showed a line of text and had nothing to compare the prefix with (Allspaw's "second story", see `pm-primer`).

Allspaw argues that asking why gets you first stories, the ones that end at a person's error, while asking how gives you a chance at second ones ([The Infinite Hows](https://www.kitchensoap.com/2014/11/14/the-infinite-hows-or-the-dangers-of-the-five-whys/)). That is why the factors in this lab are written as conditions, "the review showed …", and never as a person's failing.

### A lint for words

`tools/pm-lint.py` in netops/ops is a lint, a program that checks text against rules, like a spell checker. It checks the structure (every section filled, every timeline row with a time and a source, at least three contributing factors, each ending `(timeline: <key>)`) and five blaming patterns:

| Pattern | Example it catches | Why the team avoids it |
|---|---|---|
| `should have`, `should've` | "sam should have checked" | judges with hindsight |
| `human error`, `operator error`, `user error` | "Root cause: human error" | a label that ends the search |
| a person, then a verb of failure | "The reviewer missed", "sam forgot" | makes a person the cause |
| `caused by` a person | "caused by sam" | the same |
| `careless`, `negligent`, `sloppy`, `at fault`, `fault of`, `blame` | "It was careless to merge" | assigns blame |

The person list is the team's names and roles (sam, jo, priya, lee, you, the engineer, the reviewer, the operator, the on-call, someone); the verbs are words like `caused`, `forgot`, `failed to`, `didn't`, `missed`, `ignored`, and `pushed`, `merged` or `approved` followed by `without`. It skips fenced code blocks and lines that start with `>`: a quote is someone's words kept on the record, not the report's own judgment.

Why police words at all? The SRE workbook's critique of a bad postmortem answers in two lines: "Blameful language stifles collaboration between teams", and "animated language and dramatic descriptions of events distract from the key message and erode psychological safety" ([SRE workbook, ch. 10](https://sre.google/workbook/postmortem-culture/)). The lint is a cheap way to catch the obvious cases before a human reviewer has to.

A lint only knows patterns. "sam typed /24 where /32 was meant" passes, because `typed` is not on its list, and it still makes a person the cause. "Be more careful" passes too, and is no action at all. Passing the lint is the minimum; the reading is yours.

## Part 1 — Every section, from the timeline

### The idea

Start from the numbers. Each length in the report is the difference between two rows of your timeline, so write them down before any sentence. Your times differ from these: the replay runs at your lab's own clock. Subtract your own rows.

```show
title: "Each length in the report is two timeline rows"
text: "Step through the sections that carry a length, and the two rows each one subtracts."
simplifies: "Times are cut to the second, as in the Timeline table; one capture run's values (yours differ)."
scene: {type: table, from: "pm-review-write capture run, Dec 25 UTC: the Timeline of postmortems/CHG-1014.md on ctl"}
tables:
  "lengths":
    columns: [section, from, to, length]
    rows: []
simulate:
  - caption: "Impact: from cust1's first failed probe to its first good one. That is what customers lived through, and what priya asks for on the postmortem issue."
    tables: {"lengths": {set: [[Impact, "impact-start 02:49:07", "impact-end 02:51:16", "2 min 9 s"]]}}
    mark: {"lengths": {Impact: {length: bad}}}
  - caption: "Detection: from the first failed probe to the page. Part of it is the alert waiting to be sure, which `pm-review-timeline` followed record by record."
    tables: {"lengths": {set: [[Detection, "impact-start 02:49:07", "page 02:49:47", "40 s"]]}}
    mark: {"lengths": {Detection: {length: warn}}}
  - caption: "The page was acknowledged 36 seconds after it was sent: part of the response, worth a line in Detection."
    tables: {"lengths": {set: [[Acknowledged, "page 02:49:47", "ack 02:50:23", "36 s"]]}}
  - caption: "Resolution: from the declared incident to the first good probe. The revert reached edge1 at 02:51:14, two seconds before cust1 answered."
    tables: {"lengths": {set: [[Resolution, "declared 02:50:38", "impact-end 02:51:16", "38 s"]]}}
    mark: {"lengths": {Resolution: {length: ok}}}
  - caption: "The incident record ran 2 min 12 s, about as long as the impact, but it started 91 seconds later. A report that gives only the record's length starts the clock in the wrong place."
    tables: {"lengths": {set: [[Incident record, "declared 02:50:38", "resolved 02:52:50", "2 min 12 s"]]}}
    mark: {"lengths": {Incident record: {from: warn}}}
```

Then the sentences. Write what users saw, measured: "Every probe from cust1 (behind isp1) to the shop failed from 02:49:07 to 02:51:16 UTC", not "the shop was down". The Trigger names the change and what it did. Resolution says what brought the service back and why the team chose it: the incident's comments record "Decision: revert CHG-1014 now, through the normal path. Cause comes later." Action items get a kind (prevent, detect, mitigate, process, from `pm-reading-actions`) and an owner; their issues come in the next lab.

sam's draft is on the postmortem issue, #6. Read it with the Gitea application programming interface (API), or [open Gitea](web:git:3000) and go to netops/ops, issue #6 (your login is in `/root/gitea-login.txt` on ctl):

```bash on:ctl
curl -s -H "Authorization: token $(cat /root/.config/gitea/token)" \
  'http://git:3000/api/v1/repos/netops/ops/issues/6/comments' | jq -r '.[] | .user.login + ": " + .body'
```

| Part | What it does |
|---|---|
| `-H "Authorization: token …"` | your Gitea token, read from its file, so the API answers as `you` |
| `…/issues/6/comments` | Gitea API, "List all comments on an issue": every comment on issue 6 |
| `jq -r '.[] \| .user.login + ": " + .body'` | for each comment, who wrote it and its text, as plain lines |

```text
sam: I started a draft so we don't lose it. Paste it into the postmortem if it helps.

> **Root cause:** human error. The engineer who pushed the change (me) typed /24 instead of /32 and didn't
> test it properly. I should have checked from both ISPs, and jo should have caught the mask in review.
> ...
>
> **Action:** be more careful with masks. Double-check every change.

Sorry, everyone.
```

The line cut here now reads "It was careless to merge it in peak shopping hours." (the capture shows an older wording). priya's comment, posted after sam's, asks for the impact from the first failed probe to the first good one, not from the page.

**Predict.** For now you paste sam's draft, as he wrote it, into Contributing factors as a `>` quote, and his sentence about the checks and the review into What went wrong. What will pm-lint say about each?

**Task 1.** In `postmortems/CHG-1014.md`, fill every section from your timeline: Summary, Impact, Trigger (naming CHG-1014), Detection, Resolution, What went well, What went wrong, Where we got lucky and Action items, each with lengths from your own rows. Put sam's draft in Contributing factors as a quote, and "sam should have checked from both ISPs, and jo should have caught the mask in review." as a bullet under What went wrong. Delete the template's comments, then lint and push:

```bash on:ctl
cd /root/ops && git pull -q
nano postmortems/CHG-1014.md
python3 tools/pm-lint.py postmortems/CHG-1014.md; echo exit $?
git commit -qam "postmortems/CHG-1014: the sections" && git push -q
```

| Part | What it does |
|---|---|
| `git pull -q` | fetch and merge main first, quietly (`-q` silences both the fetch and the merge) |
| `python3 tools/pm-lint.py FILE` | the team's lint: one line per problem as `FILE:LINE: what`, then `ok` or the count |
| `echo exit $?` | the lint's exit status: 0 passes, 1 a problem, 2 a file it can't read |
| `git commit -qam` | `-a` stages every changed tracked file, `-m` gives the message, `-q` keeps it quiet |

You may push to netops/ops main directly; netops/network, where the routers' changes live, takes pull requests only. `pm-check` reads the file on main, so push each time.

### What happened

```text
postmortems/CHG-1014.md:51: 'should have': 'should have' judges with hindsight: say what the system let happen
postmortems/CHG-1014.md:32: contributing factors: 0 bullets, at least 3
postmortems/CHG-1014.md: 2 problems
exit 1
```

Line 51 is the What went wrong bullet: `should have`. Line 32 is the `## Contributing factors` heading: a quote is no bullet, so the section counts zero factors. "human error" and "careless", inside the quote, are not reported: the lint skips `>` lines, so the draft stays on the record without counting as the report's own words. Task 1's check doesn't wait for a clean lint. It asks only that no section is missing or empty and that the Trigger names CHG-1014, so it passes now. Parts 2 and 3 fix the two problems.

```quiz
question: "A teammate writes the Impact as \"The incident lasted 2 min 12 s (declared to resolved).\" What is wrong with it?"
choices:
  - text: "It measures the response, not the customers: cust1's probes failed from impact-start, 91 seconds before the incident was declared, to impact-end"
    correct: true
    why: "Impact is what users lived through, from the first failed probe to the first good one. The incident record starts when someone declares it."
  - text: "Nothing: an incident's length and its impact are the same thing"
    why: "They start at different events. Here they happen to be about as long, but they don't cover the same seconds."
  - text: "It should run from the page to the ack"
    why: "That is part of detection: how long the page waited for a person."
```

## Part 2 — From blame to contributing factors

### The idea

Read sam's draft one sentence at a time and ask, for each, how the system let it happen. Each answer is a condition that was there before the deploy, and each shows somewhere in the timeline: a condition at `merged` was in place when the change was approved, one at `deployed` when it reached edge1. The `(timeline: <key>)` at the end of each factor ties it to that row, so a reader can check it against the record.

```show
title: "sam's draft, one sentence at a time"
text: "Step through the draft's sentences and the condition behind each."
simplifies: "The draft's sentences shortened; the factors in short words, as the bullets below say them in full."
scene: {type: table, from: "sam's comment on netops/ops#6 (pyite-bots, sam-draft rule); the write lab's solution factors"}
tables:
  "draft → factor":
    columns: [the draft says, the condition, timeline]
    rows: []
simulate:
  - caption: "Root cause: human error. That is a label, not a cause: it says nothing the team can change, so it gets no factor of its own."
    tables: {"draft → factor": {set: [["human error", "a label: nothing to change", "-"]]}}
    mark: {"draft → factor": {"human error": {the draft says: bad}}}
  - caption: "typed /24 instead of /32. The typing is the trigger. The condition is that nothing compared the prefix with what the change said it does."
    tables: {"draft → factor": {set: [["typed /24 instead of /32", "no check of prefix vs intent", merged]]}}
    mark: {"draft → factor": {"typed /24 instead of /32": {the condition: ok}}}
  - caption: "jo should have caught the mask. The review showed one line of text, with no list of the prefixes Copperleaf owns. Same factor, same row: merged."
    tables: {"draft → factor": {set: [["jo should have caught it", "review: no list of our prefixes", merged]]}}
    mark: {"draft → factor": {"jo should have caught it": {the condition: ok}}}
  - caption: "should have checked from both ISPs. The pre-check and the post-check both probed from cust2 only, and passed when the change reached edge1."
    tables: {"draft → factor": {set: [["should have checked both ISPs", "pre/post-checks: cust2 only", deployed]]}}
    mark: {"draft → factor": {"should have checked both ISPs": {the condition: ok}}}
  - caption: "didn't test it properly. The rollback trigger watched cust2's probe too, so it stayed quiet from the first failed probe on."
    tables: {"draft → factor": {set: [["didn't test it properly", "rollback watched cust2 only", impact-start]]}}
    mark: {"draft → factor": {"didn't test it properly": {the condition: ok}}}
  - caption: "careless to merge in peak hours. The merge was at 21:40 shop time, and no rule kept changes out of those hours."
    tables: {"draft → factor": {set: [["careless to merge at peak", "no rule against peak hours", merged]]}}
    mark: {"draft → factor": {"careless to merge at peak": {the condition: ok}}}
```

```show
title: "The factors on the timeline"
text: "Step along CHG-1014's timeline and see where each condition shows."
simplifies: "Seven of the ten keys; alert and ack sit next to page, resolved after impact-end."
scene:
  type: lanes
  from: "pm-review-write capture run, Dec 25 UTC: postmortems/CHG-1014.md, Timeline and factors"
  lanes: [{ev: timeline (UTC)}, {cf: condition}]
  slots: [{merged: merged}, {deployed: deployed}, {istart: impact-start}, {page: page}, {declared: declared}, {mitig: mitigated}, {iend: impact-end}]
simulate:
  - caption: "merged, 03:40 UTC (21:40 shop time, -06:00 in Git). Two conditions are in place here: a review with nothing to compare the prefix with, and no rule against peak hours."
    pins: {now: merged}
    mark: {ev.merged: "03:40:00", cf.merged: {text: "review, peak hours", tone: bad}}
  - caption: "deployed, 02:49:05. The post-check probes from cust2, which still answers, and passes."
    pins: {now: deployed}
    mark: {ev.deployed: "02:49:05", cf.deployed: {text: "checks: cust2 only", tone: bad}}
  - caption: "impact-start, 02:49:07. cust1's probe fails. The rollback trigger, watching cust2, says nothing."
    pins: {now: istart}
    mark: {ev.istart: {text: "02:49:07", tone: bad}, cf.istart: {text: "rollback: cust2 only", tone: bad}}
  - caption: "page, 02:49:47. The alert on cust1's probe is what found it, not the change's checks. That is in What went well."
    pins: {now: page}
    mark: {ev.page: {text: "02:49:47", tone: warn}}
  - caption: "declared, mitigated, impact-end: 02:50:38, 02:51:14, 02:51:16. The response is fast; the conditions are all upstream of it, and none of them is a person."
    pins: {now: iend}
    mark: {ev.declared: "02:50:38", ev.mitig: "02:51:14", ev.iend: {text: "02:51:16", tone: ok}}
```

**Predict.** After Task 2, Contributing factors has four bullets and no quote. Which of Task 1's two lint problems is left, and on which line?

**Task 2.** Replace sam's quote under `## Contributing factors` with at least three bullets, each a condition of the system or the process, each ending with `(timeline: <key>)` for a key of your Timeline table. The reference solution writes four:

```text
- No pre-check or post-check probed from isp1's customers: both used cust2 only, and passed. (timeline: deployed)
- The rollback trigger watched cust2's probe only, so it stayed quiet while cust1 failed. (timeline: impact-start)
- The change was merged at 21:40 shop time, in peak shopping hours, with no rule keeping changes out of them. (timeline: merged)
- The review showed a one-line static route; nothing compares a prefix with what the change says it does, or with the prefixes Copperleaf owns. (timeline: merged)
```

Keep sam's quote if you like, below the heading of your choice; the factors are the bullets. Then lint and push as in Task 1:

```bash on:ctl
cd /root/ops && nano postmortems/CHG-1014.md
python3 tools/pm-lint.py postmortems/CHG-1014.md; echo exit $?
git commit -qam "postmortems/CHG-1014: contributing factors" && git push -q
```

### What happened

```text
postmortems/CHG-1014.md:54: 'should have': 'should have' judges with hindsight: say what the system let happen
postmortems/CHG-1014.md: 1 problem
exit 1
```

The factor count is fixed: four bullets, each with a key the lint found in the template's list. The `should have` line is the same bullet as before; it moved from line 51 to 54 because one quote line became four bullets above it. The lint checks that a key is real, not that it is the right one: `(timeline: resolved)` on the review factor would pass. Whether each factor shows where its key says is the reviewers' call, which is why every factor names a row they can check.

```quiz
question: "Why is \"The change was the trigger\" not one of the contributing factors?"
choices:
  - text: "The trigger is the event that set it off; the factors are the conditions that let that event hurt, and each can be changed before the next one"
    correct: true
    why: "Changes will keep happening. The checks that probe from cust2 only, the review without a prefix list and the peak-hours merge are what the team can change."
  - text: "Because the change was reverted, so it no longer matters"
    why: "The revert ended this outage; the conditions that let a /24 through are all still there."
  - text: "Because a factor must name who made the change"
    why: "It is the other way round: a factor describes a condition, whoever writes the next change."
```

## Part 3 — Make the lint pass, and mean it

### The idea

One bullet is left: "sam should have checked from both ISPs, and jo should have caught the mask in review." You could delete `should have` and keep the meaning ("sam didn't check from both ISPs"), but the lint catches that too: a name, then `didn't`. The real fix is to say what went wrong for the system: what the checks saw, and what the review could and couldn't see.

```show
title: "pm-lint, after each task"
text: "Step through the three lint runs on ctl, one after each task."
simplifies: "The lint's long messages are cut after the pattern's name."
scene: {type: terminal, host: "root@ctl: /root/ops", prompt: "#", from: "pm-review-write capture run, Dec 25 UTC: pm-lint after each task's solution"}
simulate:
  - caption: "After Task 1: the What went wrong bullet says should have, and Contributing factors has no bullets, only sam's quote."
    run:
      cmd: "python3 tools/pm-lint.py postmortems/CHG-1014.md; echo exit $?"
      out: |
        postmortems/CHG-1014.md:51: 'should have': 'should have' judges with hindsight: ...
        postmortems/CHG-1014.md:32: contributing factors: 0 bullets, at least 3
        postmortems/CHG-1014.md: 2 problems
        exit 1
      hl: {"'should have'": bad, "0 bullets": bad}
  - caption: "After Task 2: four factors, so one problem left, the same bullet three lines lower."
    run:
      cmd: "python3 tools/pm-lint.py postmortems/CHG-1014.md; echo exit $?"
      out: |
        postmortems/CHG-1014.md:54: 'should have': 'should have' judges with hindsight: ...
        postmortems/CHG-1014.md: 1 problem
        exit 1
      hl: {"1 problem": warn}
  - caption: "After Task 3: What went wrong says what the checks and the review let through. The lint is clean and exits 0."
    run:
      cmd: "python3 tools/pm-lint.py postmortems/CHG-1014.md; echo exit $?"
      out: |
        postmortems/CHG-1014.md: ok
        exit 0
      hl: {"ok": ok, "exit 0": ok}
```

**Predict.** You rewrite the bullet as "sam typed the wrong mask, and jo approved it." Does the lint pass? Is it blameless?

**Task 3.** Rewrite What went wrong without blame, run the lint until it prints `ok`, and push. The reference solution's two bullets:

```text
- No check covered isp1's customers, so the change looked healthy to every check while they were down.
- The review showed one line and had no way to compare the prefix with the change's intent.
```

```bash on:ctl
cd /root/ops && nano postmortems/CHG-1014.md
python3 tools/pm-lint.py postmortems/CHG-1014.md; echo exit $?
git commit -qam "postmortems/CHG-1014: what went wrong, blameless" && git push -q
```

### What happened

```text
postmortems/CHG-1014.md: ok
exit 0
```

On mon, `pm-check write`, the grader, runs the lint as the team first committed it on the file on main, so changing your copy of `tools/pm-lint.py` changes nothing. The Predict: "sam typed the wrong mask, and jo approved it" passes, because `typed` and a bare `approved` aren't on the lint's list, and it is still blame. Reread every section for sentences whose subject is a person and whose verb is a failure, and turn each into what the system showed or allowed. The lint catches the common slips; the rest is reading.

```quiz
question: "pm-lint passes. Does that make the postmortem blameless?"
choices:
  - text: "No: the lint matches a few patterns, and a sentence like \"sam typed the wrong mask\" passes it while still making a person the cause"
    correct: true
    why: "It knows names, roles and some verbs. Whether a sentence describes a condition or a person is the reviewers' judgment, which the lint only supports."
  - text: "Yes: the lint checks every way to blame someone"
    why: "It checks five patterns. typed, chose or approved (without the word without) are not among them."
  - text: "No, because sam's quote is still in the file"
    why: "Quoting the draft is fine: it is sam's words, kept on the record, and the lint skips quotes on purpose."
```

## Summary

- You wrote every section of the postmortem from the timeline. A length in the report is always two timeline rows subtracted, so it is only as good as those rows.
- Impact measures the customers, from the first failed probe to the first good one. The incident record measures the response, and here it started 91 seconds later.
- The trigger is the one event that set the failure off. The contributing factors are conditions that were there before it and let it hurt.
- A blaming sentence is a condition seen from the wrong side. Asking how the review or the check worked brings the condition out.
- Each factor names the timeline row where it shows, so a reader can check it against the record.
- The lint catches missing sections and five blaming patterns. It can't judge meaning: a sentence can pass and still make a person the cause.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Trigger | the one event that set the failure off, here the deploy of a /24 where a /32 was meant | Trigger against conditions |
| Contributing factor | a condition, already there, that let the trigger become an outage or made it longer | Trigger against conditions |
| Second story | how the work looked and why the action made sense, instead of who made an error | Trigger against conditions |
| Timeline key | the name of a timeline row, written at the end of a factor to tie the two together | Part 2 — From blame to contributing factors |
| Impact | what users lived through, measured from the probes | Part 1 — Every section, from the timeline |
| Lint | a program that checks text against rules, like a spell checker | A lint for words |
| Blaming pattern | words the lint refuses, such as a judgment made with hindsight or a person followed by a verb of failure | A lint for words |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check pm-review-write
```

## Security lens

- The postmortem tells a reader which customers no check probes and which prefixes nothing verifies: useful to an attacker planning to hide in the same gap. Keep netops/ops readable by the team only, and share a shortened summary outside it.
- Anyone who can push to netops/ops main can rewrite the record after the review. `git log --format='%h %an %aI %s' -- postmortems/CHG-1014.md` on ctl shows every change to the file and who made it; a pull request rule on main, as on netops/network, would make each one reviewed.
- Comments on the postmortem issue are posted with a user's token, as sam's draft was. A stolen token posts as that person: the comment's `.user.login` says whose token was used, not who typed it.

## Further consideration

1. The lint's person list is the team's names. What happens when someone joins, and how would you keep the list from turning into a list of people to watch?
2. sam blamed himself. In the review meeting, how would you thank him for the draft and still keep his sentences out of the report's own words?

## Reference

- [SRE book, Appendix D, Example Postmortem](https://sre.google/sre-book/example-postmortem/): the sections, the trigger against the root causes, where we got lucky (Concepts, Parts 1–2)
- [SRE book, ch. 15, Postmortem Culture](https://sre.google/sre-book/postmortem-culture/): blameless postmortems, fix systems and processes, not people (Introduction, Concepts, Part 2)
- [The Site Reliability Workbook, ch. 10, Postmortem Culture](https://sre.google/workbook/postmortem-culture/): blameful language in a bad postmortem; "Blameful language stifles collaboration between teams"; animated language erodes psychological safety (Concepts, Part 3)
- [John Allspaw, The Infinite Hows (2014)](https://www.kitchensoap.com/2014/11/14/the-infinite-hows-or-the-dangers-of-the-five-whys/): first and second stories, from *Behind Human Error*; why gets first stories, how second stories (Introduction, Concepts)
- [PagerDuty, the postmortem process step by step](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/step-by-step): contributing factors instead of a single root cause; impact length against response length (Concepts, Part 1)
- [John Allspaw, Blameless PostMortems and a Just Culture](https://www.etsy.com/codeascraft/blameless-postmortems): the second story (Concepts)
- [Richard I. Cook, How Complex Systems Fail](https://how.complexsystems.fail/): hindsight bias, point 8 (Concepts)
- [Gitea API (swagger.v1.json)](https://gitea.com/swagger.v1.json): "List all comments on an issue", `GET /repos/{owner}/{repo}/issues/{index}/comments`; the comment's `body` and `user.login` (Part 1)
- [git-commit](https://git-scm.com/docs/git-commit): `-a` stages modified and deleted tracked files, `-m` the message (Parts 1–3)
- [git-pull](https://git-scm.com/docs/git-pull): `-q` passed to the fetch and the merge (Part 1)
- `tools/pm-lint.py` in netops/ops (`python3 tools/pm-lint.py --help` on ctl): the sections, the timeline, the factor format and the blaming patterns (Concepts, Part 3)
