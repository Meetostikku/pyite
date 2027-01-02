# Escalation, acknowledgment and the handover

## Introduction

**Where this lab picks up.** `oncall-primer` tells where on-call came from: the pager, Google's site reliability
engineering (SRE) books and PagerDuty's guide. `oncall-shift-route` sent each critical alert to whoever holds
the pager. This lab asks what happens next, when that one person doesn't answer.

**The problem escalation solves.** A page is only as good as the person it reaches. People sleep through phones,
lose signal and fall ill, and a page sent to one person fails silently when that person can't act. An escalation
policy answers that: an ordered list of people, each given a fixed time to say "I have
this" before the page moves on. The acknowledgment that stops it, and the written handover at the end of a
shift, are the two habits that keep a team from answering the same page twice or losing one between shifts.

**Where it comes from.** The rules this lab follows are the ones `oncall-primer` traces to their authors: the
SRE book's primary and secondary rotations, with the secondary as a fall-through for what the primary misses
([SRE book ch. 11](https://sre.google/sre-book/being-on-call/)), and PagerDuty's published advice on escalation
timeouts, acknowledging and handing off ([PagerDuty incident response guide: being
on-call](https://docs.pagerduty.com/ops-guides/incident-response-guide/being-oncall)). Concepts below quotes
both.

**Where this lab fits.** It is the second lab of the `oncall-shift` series in the module "On-call: who gets the
page". It keeps the routes and rotation of `oncall-shift-route`, and `oncall-shift-fatigue` after it plays a
whole shift through the escalation you build here.

## Before you start

- `oncall-shift-route`: the routes by severity, the five-minute rotation of you and jo, and test alerts with
  `amtool alert add`. This lab starts where it ended, with a page nobody has answered.
- `oncall-primer`: primary and secondary, acknowledgment and escalation, and the handover note.

## Scenario

At the end of `oncall-shift-route`, page `P0001` sat in the pager marked `OPEN`. Nobody had answered it, and
nobody would be told: as Copperleaf's pager is configured, a page stays with the one person who didn't
answer. If you are asleep, in a tunnel or ill, the shop stays down until someone happens to notice.

In this lab you give the pager an escalation policy (jo after one minute, lee after two), watch an
unacknowledged test page climb that list, acknowledge another page with a note so the team knows what you
are doing, and end your shift with a written handover in Gitea that lists what is still open.

> **The lab compresses time.** A lab day is 20 minutes of four 5-minute shifts (you, jo, you, jo), and its
> second half is the night. The escalation waits are compressed the same way: 60 and 120 seconds, short
> enough to watch. PagerDuty's own incident-response guide recommends an escalation timeout of 5 minutes,
> and the Google Site Reliability Engineering (SRE) book gives 5 minutes as a typical response time for
> user-facing services, and its staffing example assumes week-long shifts.

| Node | Role | Address |
|---|---|---|
| `mon` | your terminal: Alertmanager `:9093`, pyite-pager `:9095` (log `/var/log/pyite-pager.jsonl`), ntfy `:2586`, the lab's clock | `eth1` `192.168.0.12/24` |
| `git` | Gitea `:3000`, the tracker `netops/ops` (labels `alert`, `handover`, `incident`) | `eth1` `192.168.0.11/24` |
| routers, `web1`, `web2`, `cust1`, `cust2` | as in `oncall-shift-route`; nothing breaks in this lab | — |

| Person | Part in the rotation | ntfy topic |
|---|---|---|
| you | on call in your shifts | `page-you` |
| jo | on call in jo's shifts; the first escalation step | `page-jo` |
| lee | the operations manager; the last step | `page-lee` |

Gitea accounts use test passwords for this lab only: `you-lab-pw1`, `jo-lab-pw1` and so on.

## Concepts for this lab

### Escalation: a page that climbs

A page is a question to one person: "can you take this?" An **escalation policy** says what happens when the
answer doesn't come. After a wait, the page goes to the next person on a list, then the next, until somebody
acknowledges it or the list ends. The Google SRE book describes a common form of this, the **secondary** on
call, used "as a fall-through for the pages the primary on-call misses".

pyite-pager keeps the policy in `/etc/pyite-pager/pager.yaml`, as a list of steps:

```yaml
escalation:
  - {after: 60, to: jo}
  - {after: 120, to: lee}
```

| Field | Meaning |
|---|---|
| `after` | seconds since the page was made, with nobody's acknowledgment, before this step fires |
| `to` | the person this step pages, a name from `people:` |

Three rules, from the pager's documentation (`docs/ITOPS_COMPONENTS.md` §2.1). Escalation stops when the
page is acknowledged or resolved. A step whose person already has the page is skipped, so jo, if jo was the
primary, isn't paged twice. After the last step nothing more happens: the page stays open.

### What each step costs

An escalation list is a list of people you are prepared to interrupt. Each step has a price. jo is off shift
in your shifts and may be asleep, so a page to jo after 60 seconds wakes someone who isn't on call.

lee is
the manager, the last name: if lee's phone rings, two people have already missed it, which is itself worth a
conversation the next morning. A wait too short wakes the next person while you are still reaching for your
phone; too long and customers wait for the gap. That trade-off sets the number, not a rule of thumb.

A written list also helps the person who does answer. The SRE book's chapter "Being On-Call" names "Clear
escalation paths" first among the three resources that make on-call "less daunting", in a section about
stress: stress hormones, it says, "can impair cognitive functions and cause suboptimal decision making"
([SRE book ch. 11](https://sre.google/sre-book/being-on-call/)). A policy decided in daylight means nobody has
to work out at 3 a.m. who to wake next.

### Acknowledgment: what it promises

An **acknowledgment** (ack) says: "I have this page; stop looking for someone else." It stops the
escalation, and nothing more. It doesn't fix the shop, and it doesn't resolve the page: the page is resolved
when Alertmanager says the alert has ended. The first ack wins; a second one is refused.

A note makes the ack useful to everyone else. "On it: checking the shop from cust1 first" tells jo and lee
that someone is working, where, and that they need not start the same thing. PagerDuty's guide adds the
matching manners: don't acknowledge "out from under someone else" a page that wasn't sent to you; add a
note instead.

| Command | Does |
|---|---|
| `pyite-pager pages` | every page, who it went to, who acknowledged it, and its state |
| `pyite-pager ack ID --by you --note '…'` | acknowledge as you, with a note |
| `pyite-pager note ID --by you '…'` | add a note later, without acknowledging |
| `pyite-pager mark ID --by you acted` (or `no-action`) | say afterward whether the page needed anything (the next lab counts these) |
| `pyite-pager test --to you [--severity S] 'summary'` | a test page, `alertname=PagerTest`, that escalates like a real one |

### The pager's log

Everything the pager does is one line of JavaScript Object Notation (JSON) in `/var/log/pyite-pager.jsonl`.
The pager rebuilds its state from it on restart, and the checks and the next lab's counts read it too.

| `event` | Written when |
|---|---|
| `page` | a notification made a page: its alerts, the `primary`, `dup_of` |
| `send` | a message went to a person: `to`, `step` (0 the primary, 1 and up an escalation step), `kind` page or resolved |
| `escalate` | a step's wait ran out: `step`, `to`, `after`, `skipped` |
| `ack` | someone acknowledged: `by`, `note`, `via` (cli, api or ntfy's button) |
| `resolve` | Alertmanager said every alert of the page has ended |

### The handover note

At the end of a shift the next person inherits whatever is still going on. PagerDuty's guide asks for "a
quick summary to the next on-call": issues not yet resolved, and things like "a service has been flapping,
an issue is likely to reoccur". At Copperleaf the handover is an issue in `netops/ops`, labeled `handover`,
written so that jo can act on every line without having to ask you anything:

| Section | Holds |
|---|---|
| `## Open` | what is unresolved, each with where to look: a ticket number, a page id |
| `## Watch` | what may page or open a ticket during the next shift, and whether it should |
| `## Done this shift` | what changed, so nobody undoes it by accident |

## Part 1 — An escalation policy

As found, the pager's file has `escalation: []`. Your copy, `/root/oncall/pager.yaml`, is the same file;
the configuration in use stays yours from `oncall-shift-route`.

```show
title: "The policy you are about to write, and what each step costs"
text: "Two steps after the primary. The waits are the lab's compressed values."
simplifies: "The people and waits from this lab's pager.yaml; PagerDuty's 5 minutes is the real-world value it stands for."
scene:
  type: table
  from: "escalate lab's solution pager.yaml; PagerDuty incident response guide (escalation timeout)"
tables:
  policy:
    columns: [step, who, after, costs]
    rows:
      - ["0", "primary (you or jo)", "at once", ""]
      - ["1", jo, "60 s", ""]
      - ["2", lee, "120 s", ""]
simulate:
  - caption: "Step 0 is the primary: whoever Alertmanager's route named with ?to=. The page goes there at once."
    tables: {policy: {set: [["0", "primary (you or jo)", "at once", "the person on call"]]}}
    mark: {policy: {"0": ok}}
  - caption: "If nobody acknowledges in 60 s, step 1 pages jo. In your shifts jo is off duty and may be asleep: the step wakes someone who isn't on call."
    tables: {policy: {set: [["1", jo, "60 s", "wakes someone off duty"]]}}
    mark: {policy: {"1": warn}}
  - caption: "After 120 s, step 2 pages lee, the manager. If this fires, two people have missed a page: worth a talk in the morning."
    tables: {policy: {set: [["2", lee, "120 s", "two people missed it"]]}}
    mark: {policy: {"2": bad}}
  - caption: "If jo was the primary, step 1 is skipped (jo already has the page), and lee's 120 s still count from when the page was made."
    mark: {policy: {"1": muted}}
```

**Predict:** page `P0001` from `oncall-shift-route` may still be open when you put this policy in use. What
will the pager do with it?

**Task 1.** Write the escalation policy into your copy of the pager's file and put it in use. The whole file
goes in, so the block is safe to paste again.

```bash on:mon
cat > /root/oncall/pager.yaml <<'YML'
# pyite-pager (docs/ITOPS_COMPONENTS.md §2). Alertmanager says who is primary (?to=you or ?to=jo); a page nobody
# acknowledges goes on to jo after 60 s and to lee after 120 s. A step whose person already has the page is skipped.
listen: 0.0.0.0:9095
public_url: http://192.168.0.12:9095
ntfy: http://127.0.0.1:2586
log: /var/log/pyite-pager.jsonl
timezone: UTC
people:
  you: {topic: page-you}
  jo:  {topic: page-jo}
  lee: {topic: page-lee}
rotation:
  cycle: {minutes: 1440, people: [you], anchor: "00:00"}
escalation:
  - {after: 60, to: jo}
  - {after: 120, to: lee}
severity: {critical: 5, warning: 3, info: 2}
notify_resolved: true
YML
oncall-alerts use yours
oncall-check escalation
```

<details class="deeper"><summary>Going deeper: the rest of the pager's file</summary>

- `listen` and `public_url`: where the pager's application programming interface (API) listens, and the address ntfy's **Acknowledge** button
  calls, so it must be reachable from wherever the phone is.
- `ntfy` and `people`: the push server, and each person's topic on it.
- `rotation`: the pager's own idea of who is on call, used only for a page that arrives without `?to=`.
  Here it is you, all day; your routes always name the primary, so it never decides a real page.
- `severity`: Alertmanager's `severity` label as an ntfy priority, 1 to 5. ntfy calls 5 `max` or `urgent`.
- `notify_resolved`: when Alertmanager says the alert ended, everyone who was paged gets a "resolved" message.

</details>

```text
in use: yours (Alertmanager and Prometheus reloaded, the pager restarted)
correct: escalation jo after 60 s -> lee after 120 s
```

`oncall-alerts` ran `pyite-pager check` on your copy first. On its own, the check reads:

```text
pyite-pager: ok; on call now you until 2026-12-26T00:00:00.000Z, then you; 2 escalation steps
```

"On call now you until midnight, then you" is the pager's own rotation, which this lab doesn't use. Ask the
lab's clock instead:

```bash on:mon
pyite-pager oncall
oncall-clock show
```

```text
on call: you until 2026-12-26T00:00:00.000Z (UTC rotation), then you
now 23:54:54 UTC: you on call, working day; next shift at 23:55
```

### What happened

The pager restarted with two escalation steps, and rebuilt its pages from its log. The answer to the
prediction shows up in Part 2. In a run of the whole lab (Dec 25), `P0001`, the test critical alert from
`oncall-shift-route`, was still open when the new policy went in. `pyite-pager pages` later lists it as sent
to `you,jo` and `resolved`: the new policy's first step was already due, so the pager sent it to jo.

A policy applies to every open page, including ones made before it existed. The test alert then reached its
end, Alertmanager sent the resolved message, and the climb stopped before lee. ntfy's record of jo's topic
from that run holds both messages: `[P0001] critical: RouteTestCritical` with `escalated: jo, step 1`, then
`RESOLVED [P0001] critical: RouteTestCritical`.

There are now two answers to "who is on call?": the pager's rotation (you, all day) and Alertmanager's
intervals (`oncall-clock show`). Only the second decides a real page here. Two clocks that disagree are a
classic on-call trap; the Further consideration comes back to it.

```quiz
question: "A page has been open, unacknowledged, for 90 seconds when you put the new policy in use. What happens?"
choices:
  - text: "Step 1 is already due, so jo is paged at once; lee follows when the page is 120 s old"
    correct: true
    why: "Steps count from when the page was made, and the pager rebuilds open pages from its log on restart."
  - text: "Nothing: only pages made after the change escalate"
    why: "The policy applies to every open page; the run showed P0001 escalating a second after the restart."
  - text: "Both jo and lee are paged at once"
    why: "Only steps whose wait has passed fire; at 90 s that is step 1."
```

## Part 2 — An unanswered page, and an answered one

**Predict:** you send two test pages. You leave the first alone and acknowledge the second within a few
seconds. Which people will each page reach, and when?

```show
title: "Two pages, one left alone"
text: "P0002 nobody answers; P0003 you acknowledge with a note. Times from the pager's log in a run of the whole lab."
simplifies: "The send and escalate pairs are drawn as one step each; the ntfy messages are left out."
scene:
  type: lanes
  from: "oncall-shift-escalate Task 2, pyite-pager log, whole-lab dispatcher run (Dec 25)"
  lanes: [{you: you}, {jo: jo}, {lee: lee}]
  slots: [{t04: "23:55:04.5"}, {t12: "23:55:04.8"}, {t65: "23:56:05"}, {t124: "23:57:05"}]
simulate:
  - caption: "23:55:04.452. P0002, a test page, goes to you at step 0. A fifth of a second later P0003 does too."
    pins: {now: t04}
    mark: {you.t04: {text: "P0002, P0003", tone: warn}}
  - caption: "23:55:04.849. You acknowledge P0003 with a note (the solution does it at once). Its escalation stops; it will never reach jo or lee."
    pins: {now: t12}
    mark: {you.t12: {text: "ack P0003 + note", tone: ok}}
  - caption: "23:56:05, 60 s after P0002 was made. Nobody has acknowledged it, so step 1 fires: P0002 goes to jo."
    pins: {now: t65}
    mark: {jo.t65: {text: "P0002, step 1", tone: warn}}
  - caption: "23:57:05, 120 s. Still nobody: step 2 pages lee. That is the last step; P0002 stays open, now with three people."
    pins: {now: t124}
    mark: {lee.t124: {text: "P0002, step 2", tone: bad}}
```

**Task 2.** Send a test page and leave it unacknowledged; send a second one and acknowledge it with a note.

```bash on:mon
pyite-pager test --to you --severity critical "escalation drill: nobody answers this one"
id=$(pyite-pager test --to you --severity critical "ack drill" | awk '{print $1}')
pyite-pager ack "$id" --by you --note "on it: checking the shop from cust1 first"
```

- `--to you` makes you the primary, as Alertmanager's `?to=you` would. `--severity critical` gives ntfy
  priority 5.
- The quoted text is the page's summary, the line your phone shows.
- `awk '{print $1}'` keeps the first word of `P0003 sent to you`: the id, for the `ack`.

The first command prints the new page's id and who it went to; the `ack` prints when it was taken.

Now try to acknowledge `P0003` as jo, and, once two minutes have passed, look at the pages:

```bash on:mon
pyite-pager ack P0003 --by jo
pyite-pager pages
```

```text
pyite-pager: P0003 was already acknowledged by you at 2026-12-25T23:55:04.849Z
PAGE   CREATED (UTC)        SEV       ALERT                        TO             ACKED BY  MARK      STATE
P0001  2026-12-25 23:50:52  critical  RouteTestCritical            you,jo         -         -         resolved
P0002  2026-12-25 23:55:04  critical  PagerTest                    you,jo,lee     -         -         OPEN
P0003  2026-12-25 23:55:04  critical  PagerTest                    you            you       -         acked
```

Read `P0002`'s climb in the log, and what jo's phone was sent:

```bash on:mon
grep P0002 /var/log/pyite-pager.jsonl | grep -e escalate -e send
oncall-check escalated
oncall-check acked
```

```text
{"ts": "2026-12-25T23:55:04.547Z", "event": "send", "page": "P0002", "to": "you", "step": 0, "topic": "page-you", "ok": true, "error": null, "kind": "page"}
{"ts": "2026-12-25T23:56:05.117Z", "event": "escalate", "page": "P0002", "step": 1, "to": "jo", "after": 60.0, "skipped": false}
{"ts": "2026-12-25T23:56:05.246Z", "event": "send", "page": "P0002", "to": "jo", "step": 1, "topic": "page-jo", "ok": true, "error": null, "kind": "page"}
{"ts": "2026-12-25T23:57:05.065Z", "event": "escalate", "page": "P0002", "step": 2, "to": "lee", "after": 120.0, "skipped": false}
{"ts": "2026-12-25T23:57:05.141Z", "event": "send", "page": "P0002", "to": "lee", "step": 2, "topic": "page-lee", "ok": true, "error": null, "kind": "page"}
correct: P0002 went on to jo at 23:56:05 (step 1)
correct: you acknowledged P0003: on it: checking the shop from cust1 first
```

The message jo's topic got says where it came from: `[P0002] critical: PagerTest`, then the summary, then
`escalated: jo, step 1`, with an **Acknowledge** button that acknowledges as jo. [Open ntfy](web:mon:2586)
and subscribe to `page-jo` and `page-lee` to see them.

In the run of the whole lab (Dec 25), ntfy's own record of jo's topic held
`"title":"[P0002] critical: PagerTest","message":"escalation drill: nobody answers this one\nescalated: jo, step 1"`;
lee's topic got the same page a minute later with `escalated: lee, step 2`.

### What happened

`P0002` went to you at step 0. Nobody acknowledged it, so at 60 seconds the pager logged `escalate` step 1
and sent it to jo, and at 120 seconds step 2 to lee. Each escalation is two lines: the decision
(`escalate`, with the wait it used) and the delivery (`send`, with `ok: true` once ntfy took it). After lee
there are no steps left, and the page is still `OPEN`: a policy that ends is a policy that can fail
silently, which is why the last name is a manager.

`P0003` was acknowledged within a second of being sent, so it never left you. Your note is in the log next
to the ack and on the page, where jo can read it. jo's attempt to acknowledge it was refused: the first
acknowledgment wins, so there is never doubt about who has a page. Notice what the ack didn't do. `P0003` is
`acked`, not `resolved`: the alert behind it, if it were real, would still be firing.

```quiz
question: "You acknowledge a page within ten seconds. What have you promised?"
choices:
  - text: "That you have it: the pager stops looking for someone else; the problem and the alert are still there"
    correct: true
    why: "An ack stops the escalation. The page is resolved when Alertmanager says the alert ended."
  - text: "That the problem is fixed"
    why: "Nothing is fixed by an ack; that is what the note says you are doing."
  - text: "That the alert will be silenced in Alertmanager"
    why: "The pager doesn't touch Alertmanager; the alert keeps firing and keeps being counted."
```

```quiz
question: "P0002 reached lee at 120 s and is still OPEN. What happens next, with this policy?"
choices:
  - text: "Nothing more: after the last step the page stays open until someone acknowledges it or it resolves"
    correct: true
    why: "The pager documents that nothing happens after the last step."
  - text: "It starts again at you"
    why: "The policy doesn't loop; some paging services can, this one doesn't."
  - text: "It is resolved automatically"
    why: "Only Alertmanager's resolved message, or nothing, ends a page here."
```

## Part 3 — The handover note

Your shift ends at minute 5, and jo inherits the pager, and with it everything you leave open. Look at what
there is: `pyite-pager pages --open` for pages nobody has acknowledged, and the open issues labeled `alert`
in `netops/ops` for tickets. jo's handover from last Friday is issue #1 there, closed: a model of the shape.

```show
title: "A handover jo can act on"
text: "The note Task 3 writes, section by section, and what each line saves jo from asking."
simplifies: "Four lines of the note; the ticket number is from a run of the whole lab (Dec 25)."
scene:
  type: table
  from: "escalate lab's solution task 3 (the note's text); pyite-pager pages above (the drill page)"
tables:
  handover:
    columns: [section, line, saves jo]
    rows:
      - ["## Open", "the newest open alert ticket", ""]
      - ["## Open", "drill page: escalated, unacked", ""]
      - ["## Watch", "edge2–isp2 BGPPeerDown", ""]
      - ["## Done this shift", "routes by severity, escalation", ""]
simulate:
  - caption: "Open: the newest open alert ticket, by number and title, so jo can open it directly. In the lab's run (Dec 25) the line read #2 [alert] RouteTestWarning: route test: a warning."
    tables: {handover: {set: [["## Open", "the newest open alert ticket", "where to look"]]}}
    mark: {handover: {"## Open": warn}}
  - caption: "Watch: a BGP session to isp2 that drops is a ticket, not a page. Saying so means jo doesn't wonder why nothing paged."
    tables: {handover: {set: [["## Watch", "edge2–isp2 BGPPeerDown", "what silence means"]]}}
    mark: {handover: {"## Watch": info}}
  - caption: "Done: what changed this shift, so nobody puts the old routes back by accident."
    tables: {handover: {set: [["## Done this shift", "routes by severity, escalation", "what not to undo"]]}}
    mark: {handover: {"## Done this shift": ok}}
```

**Task 3.** Write your handover note as an issue in `netops/ops`, as you, labeled `handover`. The block
reads the newest open alert ticket from Gitea to name it, and opens the issue only if you haven't written one.

```bash on:mon
G=http://192.168.0.11:3000/api/v1
U=you:you-lab-pw1   # the lab's test account for you
if ! curl -sf -u $U "$G/repos/netops/ops/issues?type=issues&state=all&labels=handover&created_by=you&limit=50" | jq -e 'length > 0' >/dev/null; then
  lid=$(curl -sf -u $U "$G/repos/netops/ops/labels?limit=50" | jq '[.[] | select(.name == "handover") | .id]')
  body=$(printf '## Open\n- %s\n- the escalation drill page: escalated to jo, still unacknowledged\n\n## Watch\n- edge2 to isp2: a BGPPeerDown is a ticket, not a page\n\n## Done this shift\n- routes by severity, escalation to jo then lee\n' \
    "$(curl -sf -u $U "$G/repos/netops/ops/issues?type=issues&state=open&labels=alert&limit=1" | jq -r '.[0] | if . then "#\(.number) \(.title)" else "no open alert tickets" end')")
  curl -sf -u $U -H 'Content-Type: application/json' -X POST "$G/repos/netops/ops/issues" \
    -d "$(jq -n --arg b "$body" --argjson l "$lid" '{title: "Handover: you to jo", body: $b, labels: $l}')" | jq -r '"#\(.number) \(.title)"'
fi
```

- `-u $U` is Hypertext Transfer Protocol (HTTP) basic authentication with your lab account; Gitea's API accepts a user name and password.
- The first call asks whether you already wrote a handover (`labels=handover&created_by=you`).
- `labels` takes label **ids**, so the second call turns the name `handover` into its id.
- The third call fetches the newest open alert ticket (Gitea lists newest first) for the `## Open` line.
- `jq -n --arg b "$body"` builds the JSON body safely, whatever the note contains.

In a run of the whole lab (Dec 25), the note became issue #3 (#1 is jo's from last Friday, #2 the alert
ticket from `oncall-shift-route`), and `oncall-check handover` found it:

```text
correct: #3 Handover: you to jo
```

**In the browser.** [Open Gitea](web:git:3000), sign in as `you` and open `netops/ops`: your note is next to
jo's from last Friday. Reading it as jo would: could you act on every line without asking?

```bash on:mon
oncall-check handover
```

### What happened

The note is an issue, so it has an author, a time and a history, and anyone can comment on it: jo can reply
"seen, taking the ticket". The check reads it from Gitea's API and looks for a `## Open` section with at least
one list item, and the same for the watch and done sections. A handover with nothing open is either a quiet
shift or a forgotten one, and the reader can't tell which.

The drill page belongs in it: it is still open, three people were paged, and
somebody has to close it.

```quiz
question: "Which line makes a handover note most useful to the next person?"
choices:
  - text: "An open item with where to look: '#7 [alert] DiskFilling on web1: cleanup planned for Tuesday'"
    correct: true
    why: "The next person can act on it without asking you."
  - text: "'Quiet shift, nothing to report'"
    why: "It may be true, but the reader can't tell a quiet shift from a forgotten item."
  - text: "A list of every page of the shift"
    why: "The pager has that; the note is for what still needs someone."
```

## Security lens

- The pager's API takes acknowledgments without a login in this lab, and ntfy's **Acknowledge** button
  calls it. Anyone on the ops network could acknowledge a real page and stop its escalation: the outage then
  pages one person who doesn't know about it. In production, acknowledgment belongs behind
  authentication, and the log records who acked and how (`via`).
- ntfy topics here are open: anyone who knows `page-lee` can read lee's pages. A real paging setup gives
  each person their own authenticated channel; page titles and summaries should not carry secrets.
- The handover note is written with your password in a shell variable. Outside a lab, use a personal access
  token with only the scopes it needs, and keep it out of shell history.

## Summary

- You gave the pager an escalation policy: a page nobody acknowledges goes to jo after 60 seconds and to lee
  after 120.
- Each step has a price. A short wait wakes the next person while the first is still reaching for the phone; a
  long one leaves customers waiting.
- The waits count from when the page was made, and a new policy applies to pages that were already open.
- An unanswered test page climbed to jo and then to lee, and stayed open after the last step. A policy that ends
  can fail silently.
- An acknowledgment stops the escalation and nothing more: the page is resolved only when the alert ends. The
  first one wins, and a note tells the others what you are doing.
- The pager's log records every page, send, escalation, acknowledgment and resolve, and the pager rebuilds its
  state from it.
- You ended the shift with a written handover that jo can act on line by line without asking.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Escalation policy | the list of who a page goes to next, and after how long, when nobody acknowledges it | Escalation: a page that climbs |
| Primary | the person a page goes to first, at step 0 | The pager's log |
| Secondary | the person behind the primary, who gets the pages the primary misses | Escalation: a page that climbs |
| Escalation step | one entry of the policy: a wait and the person it pages | Escalation: a page that climbs |
| Skipped step | a step whose person already has the page, so nothing is sent | Escalation: a page that climbs |
| Acknowledgment (ack) | "I have this page; stop looking for someone else" | Acknowledgment: what it promises |
| Resolved page | a page whose alert has ended, as reported by Alertmanager | Acknowledgment: what it promises |
| Handover note | the written record of what is open, what to watch and what changed, for the next person on call | The handover note |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check oncall-shift-escalate
```

## Further consideration

1. Your pager says "on call: you until midnight" while the lab's clock says jo. What could go wrong when two
   systems each think they know who is on call, and how would you make one of them the only source?
2. Escalating to jo after 60 s pages someone off duty. Would you rather escalate first to a secondary who is
   on duty at the same time? What does that cost the rotation (the SRE book's minimum team sizes)?
3. An acknowledgment stops escalation. What should happen to a page that was acknowledged and then
   forgotten: should it re-alert after a while, and who decides?
4. Where should a handover live so that the next person is sure to read it: a tracker issue, a chat message,
   a call? What does each lose?

## Reference

- [Google SRE book, ch. 11 "Being On-Call"](https://sre.google/sre-book/being-on-call/): the secondary "as a
  fall-through for the pages the primary on-call misses" (Introduction, Concepts); 5 minutes as a typical response time for
  user-facing services; "clear escalation paths"; week-long shifts (Scenario, Concepts). The section "Feeling
  Safe": escalation paths among the resources that make on-call "less daunting", stress hormones that "can
  impair cognitive functions and cause suboptimal decision making" (Concepts: what each step costs). Read
  Dec 26.
- [PagerDuty incident response guide: being on-call](https://docs.pagerduty.com/ops-guides/incident-response-guide/being-oncall):
  "We recommend you set your escalation timeout to 5 minutes"; "Don't acknowledge an incident out from under
  someone else"; a handoff is "a quick summary to the next on-call", unresolved issues, "a service has been
  flapping" (Introduction, Scenario, Concepts, Part 3).
- [ntfy: publishing](https://docs.ntfy.sh/publish/): priority 5 (`max`, `urgent`), the `http` action button
  and `clear` (Part 1, Part 2).
- [Gitea API usage](https://docs.gitea.com/development/api-usage): basic authentication with a user name and
  a password or token; the API reference at `/api/swagger` (Task 3).
- `docs/ITOPS_COMPONENTS.md` §2 (PYITE): the pager's configuration, escalation rules (stops on ack or
  resolve, a step for someone already paged is skipped, nothing after the last step), the first ack wins
  (409), the log's events and the page object (Concepts, Parts 1–2).
- Captured for this workbook (Dec 25) in a run of the whole lab through the project's test dispatcher, with
  the real ntfy (every check passing in each lab): every output in Parts 1 to 3, the times in the Part 2 card,
  the issue numbers, and ntfy's record of jo's and lee's topics.
