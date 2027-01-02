# Incident troubleshooting: the green page, the stuck notice and the silent bots

## Introduction

**What it is, and the problem it solves.** A team runs its incidents through tools: a tracker and its form, a
pager, a status page, scripts that write the timeline, colleagues' bots. Those tools are used mostly during
incidents, so a tool that has gone wrong can sit unnoticed until the night it is needed. This lab turns the
troubleshooting method on the incident process itself: each ticket reports a symptom someone saw, and you find
why the tool behaved that way and fix it without changing the design.

**Where it came from.** `inc-primer` tells how incident command came from fire crews to computers, and the drill
series `inc-drill` built the tools this lab looks at. The method is `tshoot-primer`'s: symptom, hypothesis, test,
one change at a time.

**Where this lab fits.** This is the last lab of module `ops-incident`, after `inc-escalate`. Module
`ops-postmortem` follows, where `pm-primer` reviews an incident, its process included.

## Before you start

- `inc-primer`: the incident record, its timeline and the roles.
- `inc-reading-comms`: what a status page is for, and why it must show the truth when it is bad.
- `inc-drill` (all four steps): Copperleaf's tracker `ops/tracker`, the incident form, the `inc` tool on `ctl`,
  the colleagues who answer in the ticket (`/ask sam status`), the pager on `mon` and the Gatus status page.
- `tshoot-primer`: the general method (symptom, hypothesis, test, one change at a time) this lab applies to
  the incident process instead of the network.
- Working in a Linux shell, and reading a configuration file, a log and a short script without having written them.

## Scenario

It is the morning after INC #2 at Copperleaf Outfitters. Last night, from about 21:46 US Pacific, customers
behind the Internet provider isp1 couldn't load the shop: last night's change CHG-1014 had put a blackhole route
on edge1. You were the commander. sam drained edge1, customers got the shop back, sam rolled CHG-1014 back through
the pipeline, and you resolved and closed the incident with a postmortem ticket (#3). The network has been fine
since.

The incident process itself is another matter. Three tickets wait for you in `ops/tracker`, each with the label
`ticket`:

1. **Ticket 1 (#5), priya, the shop's service owner:** "Two customers sent screenshots: during last night's
   outage our status page showed the shop green the whole time, while they could not load it. Please make the
   page show what customers get."
2. **Ticket 2 (#6), lee, the manager preparing the postmortem:** "Preparing the postmortem (#3), I put the
   status page next to INC #2. INC #2 has its final update and was closed last night, yet this morning the page
   still tells customers we are watching a fix. Please get the page to match the record, and make sure the next
   incident's updates all reach it."
3. **Ticket 3 (#7), jo:** "In INC #4 I asked sam for the status twice this morning and got nothing. They worked
   fine last night in INC #2. Nothing changed on the bots, as far as I know."

| Node | Role | Address on the ops local area network (LAN) |
|---|---|---|
| `ctl` | the team's workstation: `inc`, `ssh` to the routers | `192.168.0.10` |
| `git` | Gitea (`netops/network`, `netops/docs`, `ops/tracker`), its runner, and pyite-bots, which plays sam, priya, jo and lee | `192.168.0.11` |
| `mon` | Prometheus, Alertmanager, the pager (pyite-pager), ntfy and the Gatus status page | `192.168.0.12` |
| `edge1`, `edge2`, `core1`, `core2` | Copperleaf's routers (FRR) | `192.168.0.1` to `.4` |
| `isp1`, `isp2` | the two Internet providers | — |
| `web1`, `web2` | the shop's web servers | `192.168.0.31`, `.32` |
| `cust1`, `cust2` | a customer behind each provider, each running ops-probe against the shop every second | `192.168.0.41`, `.42` |

The design you must keep:

| Policy | Where you met it |
|---|---|
| the status page shows what customers get, from both providers | `inc-reading-comms` |
| every time in an incident record is in Coordinated Universal Time (UTC) | `inc-drill-declare` |
| customers see every status update an incident's record holds, through the last one | `inc-reading-comms`, `inc-drill-comms` |
| the colleagues' bots and their rules stay as they are | `inc-drill-declare` |
| a record is corrected openly, with a timeline entry that says what changed | `inc-reading-comms` |

You may change anything on `ctl` and `mon`, and the files in `ops/tracker`. Don't edit the bots' rules.

### What's real here, and what isn't

- **Every node is a container** on the lab's virtual machine (VM). Gitea, Gatus, Prometheus, Alertmanager and
  FRR are the real programs. pyite-bots and pyite-pager are small PYITE programs that do what a chat bot and a
  paging service do, through the same kinds of interfaces.
- **Last night happened before the lab started.** The lab writes INC #2, its comments (with the status
  page's confirmations), the pager's log and the revert in `netops/network` as they would be, with last night's
  times; nothing in the network is broken.
- **The people and tickets are a story.** The faults behind the tickets are real, and the checks look at the
  tools themselves.

## Concepts for this lab

### The process has failure modes too

The incident process is made of tools: a form, a tracker, a status page, a pager, scripts that write the
timeline, bots that answer in the ticket. Each of them can be wrong in a way nobody notices while the network
is fine, and each of these faults shows only during an incident, when nobody has time to look. That is why a
postmortem reviews the process as well as the cause (`pm-primer`, ops-postmortem).

The way to find such a fault is the same as for a network fault: start from the symptom, compare what the tool
says with what really happened, and look for the first place where the two part.

Two habits help with process tools in particular. First, compare a case that worked with one that didn't:
last night's incident against this morning's, one update against another. Whatever differs between the two is
where to look. Second, remember that a program which is already running keeps the code and settings it read
when it started. If you change a script or a file that a running program read once, check whether that
program needs a restart before you judge the change.

```show
title: "Where a process tool and reality part"
text: "Step through the three tickets as one question: what did the tool say, and what really happened?"
simplifies: "Which part of each tool is wrong is not shown: finding it is the ticket."
scene: {type: table, from: "the three tickets of this lab"}
tables:
  tickets:
    columns: [tool, it said, reality]
    rows:
      - [status page, "", ""]
      - [status page notice, "", ""]
      - [bots, "", ""]
simulate:
  - caption: "The status page said the shop was up. Customers behind isp1 couldn't load it. The page measures something: what, and from where?"
    tables: {tickets: {set: [[status page, "shop up", "isp1's customers down"]]}}
    mark: {tickets: {status page: bad}}
  - caption: "This morning the page still says the fix is being watched. The ticket has its final update and is closed. An update travels from the ticket to the page: where can it stop on the way?"
    tables: {tickets: {set: [[status page notice, "monitoring", "INC #2: final update, closed"]]}}
    mark: {tickets: {status page notice: bad}}
  - caption: "The bots answered last night and not this morning, with no change to the bots. What do they need from a ticket before they look at it?"
    tables: {tickets: {set: [[bots, "silence", "asked twice"]]}}
    mark: {tickets: {bots: bad}}
```

### Your tools

| Question | Tool, and where | What it prints |
|---|---|---|
| what does the status page check, and with what result? | **Status page (Gatus)** on `mon`'s **Web pages** row, or `curl -s 127.0.0.1:8080/api/v1/endpoints/statuses` on `mon` | each endpoint with its group, and its latest results: success, and for a checked web address (URL, uniform resource locator) the host it connected to |
| what is Gatus told to check? | `cat /etc/gatus/config.yaml` on `mon` | the endpoints (Gatus connects to them) and external endpoints (something else pushes results to Gatus) |
| what does each customer see? | `tail /var/log/ops-probe.jsonl` on `cust1` or `cust2` | one JavaScript Object Notation (JSON) object per probe, with its time in UTC and whether the shop answered |
| what did the pager do, and when? | `cat /var/log/pyite-pager.jsonl` on `mon` | one JSON object per event (page, send, ack, resolve), `ts` in UTC |
| what does the status page announce? | the status page's announcements, or `cat /etc/gatus/announcements.yaml` on `mon` | each announcement: its time, its type (its color), whether it is archived, its message |
| what runs on a machine, and since when? | `ps ax` and `ps -o pid,lstart,args -p PID` | the programs and their command lines; when one of them started |
| what did a program on `mon` log? | `tail /var/log/<program>.log` on `mon` | its own messages, errors included |
| what does `inc` write? | `cat /usr/local/bin/inc` on `ctl` | the script; `inc show -n 2` prints INC #2 with its timeline |
| what do the bots need? | `cat /etc/pyite-bots/rules.yaml` on `git` | each rule: the event, the repository, the labels and the text it matches |
| what changed in the tracker? | `ops/tracker` in Gitea, **History** of a file | each commit with its author and message |

## Part 1 — Ticket 1: the status page that stayed green

### Where to look

1. Open the status page: which rows does the shop's group have?
2. On `mon`, read each endpoint's latest result: what host did each one connect to?
3. On `mon`, read `/etc/gatus/config.yaml`: which entries are endpoints (Gatus connects to them) and which, if
   any, are external endpoints (another program pushes results to Gatus)?
4. Last night, which part of a customer's path to the shop was broken, and which of the page's checks crosses
   that part?
5. Is anything on `mon` already collecting what the customers see? `ps ax` lists the programs that run there.

Gatus's own interface lists every endpoint with its latest results. On `mon` (a run of this lab):

```console
$ curl -s http://127.0.0.1:8080/api/v1/endpoints/statuses \
    | jq -r '.[] | "\(.group)/\(.name): hostname=\(.results[-1].hostname // "-") success=\(.results[-1].success)"'
shop/web1: hostname=192.168.0.31 success=true
shop/web2: hostname=192.168.0.32 success=true
```

`curl -s` asks Gatus quietly; `jq -r` prints one line per endpoint: its group and name, the host its latest check
connected to (`-` when there is none), and whether that check succeeded.

```show
title: "Two places a check can start"
text: "Step through two requests for the same page: one from next to the servers, one from a customer."
simplifies: "No fault is shown, and which check the status page uses is not shown: finding it is the ticket."
stage:
  nodes:
    inside: {at: [80, 60], icon: "🖥", label: "a check inside"}
    web: {at: [330, 60], icon: "🛍", label: "web1, web2"}
    edge: {at: [330, 220], icon: "🚧", label: "edge1, edge2"}
    isp: {at: [560, 220], icon: "🌐", label: "isp1"}
    cust: {at: [560, 60], icon: "🛒", label: "cust1"}
  links:
    - inside-web
    - web-edge
    - edge-isp
    - isp-cust
simulate:
  - caption: "A check from inside asks a web server directly over the ops network. The server answers: the check is green."
    send: [{from: inside, to: web, label: "GET /healthz", color: "#2f9e44"}]
  - caption: "cust1's request crosses isp1 and the edge to reach the same server, and the server answers."
    send: [{from: cust, to: isp, label: "GET", color: "#1c7ed6"}, {from: isp, to: edge, label: "GET", color: "#1c7ed6"}, {from: edge, to: web, label: "GET", color: "#1c7ed6"}]
  - caption: "Each request crosses only its own path, and its answer comes back the same way. A check tells you about the path it crosses, and nothing about the other one."
    send: [{from: web, to: inside, label: "200 OK", color: "#2f9e44"}, {from: web, to: edge, label: "reply", color: "#1c7ed6"}]
```

**Predict.** A customer can't load the shop. Name two places along their path where the request could fail, and
for each one, say which of the page's rows would turn red.

**Task 1.** Make the shop's group on the status page show what customers on both providers get, using what `mon`
already has.

When it's done, every row in the shop's group turns red when, and only when, the customers it stands for can't
load the shop, and there is a row for each provider's customers. The **Checks** panel tests it.

### Looking back

- Which piece of evidence first showed you where the page and the customers parted: the page itself, its
  configuration, a log, or something a customer sees?
- What should the page show if one web server crashes while the other still serves every customer, and where
  would your team see that crash?
- Who else should know that the status page measures something different from yesterday? Write that down in
  ticket #5 when you close it.

## Part 2 — Ticket 2: the notice that never cleared

### Where to look

An update travels a path too: someone writes it in the ticket, something carries it to the page, and the page
shows it. Find the last place along that path where INC #2's final update can still be seen.

1. Open the status page: which announcement is current, and which are under Past Announcements?
2. In INC #2 (`inc show -n 2` on `ctl`, or Gitea), list the `/status` updates and statuspage's comments. Which
   updates did statuspage confirm, and which not?
3. Is there a difference between the updates that reached the page and the ones that didn't?
4. On `mon`, what carries updates from the tracker to the page? How was it started, and what does its log say?
5. Read that program. What decides whether a comment becomes an announcement?

The page's announcements are a file on `mon` that Gatus reads (a run of this lab, before the fix):

```console
$ cat /etc/gatus/announcements.yaml
announcements:
  - {timestamp: 2026-12-25T05:50:20Z, type: outage, archived: true, message: "Investigating: Some customers cannot load the shop. We are looking into it. Next update within 30 minutes."}
  - {timestamp: 2026-12-25T05:57:00Z, type: warning, archived: false, message: "Monitoring: The shop loads again for all customers. We are watching it closely. Next update within 30 minutes."}
```

`cat` prints the file: one announcement per line, with its time in UTC, its type (the color on the page),
whether it moved to Past Announcements (`archived`), and the message customers read.

```show
title: "One update, from the ticket to the page"
text: "Step through the path a status update takes, and what you can read at each stop."
simplifies: "One update and one sync loop; the real program reads every incident's comments every 3 seconds. Where INC #2's update stops is not shown: finding it is the ticket."
stage:
  nodes:
    you: {at: [70, 140], icon: "🧑", label: "you"}
    ticket: {at: [260, 140], icon: "🗂", label: "INC #2"}
    sync: {at: [450, 140], icon: "🔁", label: "status-sync"}
    page: {at: [640, 140], icon: "📢", label: "status page"}
  links:
    - you-ticket
    - ticket-sync
    - sync-page
simulate:
  - caption: "You comment /status <state>: <message> in the incident. Gitea stores the comment, with its time."
    send: [{from: you, to: ticket, label: "/status …", color: "#1c7ed6"}]
  - caption: "status-sync on mon reads the incident's comments and decides which of them are status updates."
    send: [{from: ticket, to: sync, label: "comments", color: "#e8590c"}]
  - caption: "Each update it takes becomes an announcement in the file Gatus reads; the newest one is current."
    send: [{from: sync, to: page, label: "announcements", color: "#2f9e44"}]
  - caption: "statuspage then confirms the update in the ticket. A confirmation in the ticket means the update reached the page; no confirmation means it stopped on the way."
    send: [{from: sync, to: ticket, label: "confirmed", color: "#2f9e44"}]
```

**Predict.** Before you change anything: if INC #2's final update reached the page now, which announcement would
be current, which color would it have, and what would appear in INC #2?

**Task 2.** Get INC #2's final update onto the status page, and make sure the next incident's updates reach it,
all of them.

When it's done, the status page shows INC #2's final update, statuspage has confirmed it in INC #2, and an
update in any of the four states in `ops/tracker`'s README would reach the page. The **Checks** panel tests it.

### Looking back

- Which comparison showed you where the update stopped: the page against the ticket, or one update against
  another?
- Customers saw a stale notice for a whole night. Which check during the incident's close would have caught it
  before you went to bed?
- The fix is in a program nobody watches. What would tell you, next time, that an update was taken but never
  shown?

## Part 3 — Ticket 3: the colleagues who stopped answering

### Where to look

Before you suspect the bots, compare a ticket where they answered with one where they didn't.

1. On `git`, read `/etc/pyite-bots/rules.yaml`: what must be true of a ticket and a comment before a rule acts?
2. Compare INC #2 and INC #4 in Gitea: title, body, labels, who opened them, and how.
3. Whatever differs between the two: where did it come from, and would the next incident have it too?
4. Where is the history of that source kept, and what does it show?

```show
title: "What a rule needs before it reads a comment"
text: "Step through one comment on a ticket, and the bot's two questions."
simplifies: "One rule; the real file has one per phrase. Which condition INC #4 fails is not shown: finding it is the ticket."
stage:
  nodes:
    jo: {at: [70, 140], icon: "🧑", label: "jo"}
    ticket: {at: [280, 140], icon: "🗂", label: "the ticket"}
    bot: {at: [500, 140], icon: "🤖", label: "pyite-bots"}
    sam: {at: [500, 280], icon: "🛠", label: "sam's answer"}
  links:
    - jo-ticket
    - ticket-bot
    - bot-sam
simulate:
  - caption: "jo comments /ask sam status. Gitea stores it on the ticket."
    send: [{from: jo, to: ticket, label: "/ask sam status", color: "#1c7ed6"}]
  - caption: "The bot reads new comments. First question: is this ticket one the rule follows at all (repository, kind of ticket, what it carries)? If not, the comment is ignored, whatever it says."
    send: [{from: ticket, to: bot, label: "in scope?", color: "#e8590c"}]
  - caption: "Only then the second question: does the comment's text match the rule? If yes, sam answers in the ticket."
    send: [{from: bot, to: sam, label: "match?", color: "#2f9e44"}]
```

**Predict.** If you fixed only INC #4, what would happen with the next incident opened from the form?

**Task 3.** Get the bots answering in INC #4, and make sure the next incident opened with the form reaches them
too. Don't edit the bots' rules.

When it's done, sam has answered in INC #4, and an incident opened with the form tomorrow would get answers too.
The **Checks** panel tests it; a bot answers new comments only, so ask again once the ticket is right.

### Looking back

- The bots weren't broken, yet they were where everyone looked first. What made the difference visible: the
  rules, the two tickets, or the history?
- jo's question went unanswered for a whole morning. How would anyone have noticed sooner, while it mattered?
- What did you tell jo in ticket #7, so the person who made the earlier change hears it too, without blame?

## Summary

- The incident process is made of tools, and each of them can be wrong in a way nobody notices while the network is fine.
- Such a fault shows only during an incident, when nobody has time to look for it.
- The method is the one for a network fault: start from the symptom, compare what the tool says with what really happened, and find the first place where the two part.
- The evidence comes from the tools themselves: what the status page checks, what each customer sees, what the pager did, and what a program logged.
- A postmortem reviews the process as well as the cause.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Incident process | the way a team runs an incident, and the tools it uses to do it | The process has failure modes too |
| Process tool | a form, a tracker, a status page, a pager, a script or a bot that the process relies on | The process has failure modes too |
| Failure mode | a way in which a tool can be wrong | The process has failure modes too |
| Symptom | what someone saw, where the search starts | The process has failure modes too |
| Where the two part | the first place where what a tool says and what really happened differ | The process has failure modes too |
| Probe log | one JSON line per probe, with its time in UTC and whether the shop answered | Your tools |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check inc-troubleshooting
```

## Further consideration

1. All three tickets were about tools that matter only during an incident. How would you test them while nothing is
   broken: which drill, how often, and who would notice the result?
2. A status page that lags the ticket is as misleading as one that is wrong. How long may it lag, who checks it
   at the close of an incident, and should the close itself depend on it?
3. Which of the process tools in this lab can anyone change without a review? Which of `ops-change`'s controls
   would fit them, and which would cost more than they save?

## Reference

- [Gatus README](https://github.com/TwiN/gatus): endpoints, and external endpoints pushed over the API (Part 1)
- [Atlassian, incident communication best practices](https://www.atlassian.com/incident-management/incident-communication): a status page as the primary channel for customers (Part 1)
- [Gatus README, Announcements](https://github.com/TwiN/gatus#announcements): the timestamp, type, message and
  archived fields of an announcement (Part 2)
- [ps(1), procps](https://manpages.debian.org/bookworm/procps/ps.1.en.html): `ax` for every process,
  `-o lstart` for when one started (Part 2)
- [Gitea, issue and pull request templates](https://docs.gitea.com/usage/issue-pull-request-templates): the
  incident form (Part 3)
- [SRE book, ch. 14, Managing Incidents](https://sre.google/sre-book/managing-incidents/): the living incident record (Concepts)
