# Postmortem troubleshooting

## Introduction

**What this lab is about.** A postmortem is only as useful as its records are true. Its timeline, its impact and its list of actions are read by people who were not in the room: a service owner reports the impact upward, and Monday's meeting trusts the action list to say what is still open. When one of those records says something other than what happened, nobody sees a broken router; someone sees a number or a list that doesn't match what they know, and files a ticket. This lab gives you three such tickets, each a symptom, and the original records to check them against.

**The story so far.** `pm-primer`'s Introduction tells where postmortems came from. The method here is the ordinary troubleshooting method applied to records instead of systems: propose a cause, test it against what the records hold, and fix the record where the team keeps it. Its Concepts give the method, and the source it is adapted from.

**Where this lab fits.** This is the last lab of the postmortem module, and of the IT operations area. It uses everything the review series built: the timeline's sources from `pm-review-timeline`, the report from `pm-review-write`, and the tracked actions from `pm-review-actions`.

## Before you start

- `pm-primer`: what a postmortem is, why it is blameless, and what a full report holds.
- `pm-review-timeline`: the ten keys of the timeline and the record each one comes from (Prometheus, the pager, Alertmanager, Loki, Git, Gitea), all in Coordinated Universal Time (UTC).
- `pm-review-actions` and `pm-reading-actions`: how a review's actions are written and tracked as issues, how the routers' repository is changed by pull request, and what a rehearsal of a change is.
- Assumed: Git's log and diffs, a Prometheus range query, and calls to Gitea with curl and jq, all used in the review labs.

## Scenario

It is the morning after the review of CHG-1014. lee wrote the postmortem, `postmortems/CHG-1014.md` on `netops/ops`, from the meeting's notes, and the meeting opened three actions, `#7`, `#8` and `#9`. A few hours later lee's own change, CHG-1019, cut off the customers behind isp1 again (incident `#11`), and every check of the deploy passed. Now three tickets are waiting. Each comes from someone who saw a symptom, not a cause. Find where each record went wrong, fix it where the team keeps it, and confirm the fix the way the person who filed the ticket would.

So that every record is real, the lab replays the story on the live network when it starts: CHG-1014's deploy, outage, page, incident and revert; the review, which writes the postmortem and opens the actions; then CHG-1019 and its incident. That takes about eight minutes. Run **The replay: how far it got** from **Tests** and wait for `done` before you start. The replay runs on the lab's own clock, so your times are today's and differ from any shown here.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: clones of `netops/network` in `/root/network` and `netops/ops` in `/root/ops`, Git, `curl`, `jq`, `nano`, `netops-deploy` | `eth1` `192.168.0.10/24` |
| `git` | Gitea 28.5, `http://git:3000/`: the routers' repository `netops/network` (`main` protected: changes by pull request) and the team's tracker `netops/ops` (takes a direct push to `main`) | `eth1` `192.168.0.11/24` |
| `mon` | Prometheus (the customers' probes), Alertmanager, the pager, ntfy, rsyslog, Loki and Grafana Alloy | `eth1` `192.168.0.12/24` |
| `edge1`, `edge2` | Copperleaf's edge routers, FRRouting (FRR) 10.4, autonomous system (AS) 64500, eBGP to isp1 and isp2; `netapply`, the deploy application programming interface (API), on port 8080 | `eth1` `.1`, `.2`; loopbacks `10.255.0.1`, `.2` |
| `core1`, `core2` | the site cores, Open Shortest Path First (OSPF) area 0 with the edges; web1 and web2 behind them | `eth1` `.3`, `.4` |
| `web1`, `web2` | the shop, nginx; it is up when either answers | `198.51.100.10`, `198.51.100.74` |
| `isp1`, `isp2` | the Internet service providers (ISPs), AS 64511 and 64512 | `100.64.1.0`, `100.64.2.0` |
| `cust1` | a customer behind isp1, runs `ops-probe` | `203.0.113.10` (ops network `192.168.0.41`) |
| `cust2` | a customer behind isp2, runs `ops-probe` | `192.0.2.10` (ops network `192.168.0.42`) |
| `sw1` | the ops local area network (LAN) joining every `eth1`, management only, never routed | `192.168.0.0/24` |

Your Gitea account is `you` (test password in `/root/gitea-login.txt` on ctl); ctl already has a token for it in `~/.config/gitea/token` and in Git's credential store. The colleagues are sam, jo, lee (the team's manager) and priya (the shop's service owner).

> **What's real here.** Gitea, Git, Prometheus, Alertmanager, Loki and FRR are the real programs, and every record you read was written by them during the replay. The colleagues are small programs that act through Gitea's API.

## Concepts for this lab

### A method for a records problem

These tickets aren't about a broken router: the network is fine now. They are about records that say something other than what happened. The method is the same for each ticket:

1. **Read the ticket's own evidence**: what the person saw, and in which record.
2. **Find the record that claims the opposite**, and where it got its claim from. Every row of the timeline names its source; every action has a history; every report has a filter.
3. **Go to the original record** and read it yourself: Prometheus for what customers saw, Git for what changed, Gitea's issue timeline for who did what to an issue and when.
4. **Fix the record where the team keeps it**, through the team's usual path, with a message that says why.
5. **Confirm** with the ticket's evidence: the number priya reports, a check that would now fail, the list Monday's meeting reads.

The method is a records version of the one the Site Reliability Engineering (SRE) book teaches for systems.

Its chapter "Effective Troubleshooting" describes troubleshooting as proposing possible causes and testing them against observations, and it lists the usual traps: looking at symptoms that aren't relevant, "latching on to causes of past problems", and "hunting down spurious correlations that are actually coincidences" ([SRE book, ch. 12](https://sre.google/sre-book/effective-troubleshooting/)).

### Where each piece of state lives

| Question | Where to ask |
|---|---|
| What the postmortem says, and who changed which line when | `postmortems/CHG-1014.md` in `/root/ops`; `git log` and `git log -p` on that file |
| When customers could not load the shop | Prometheus on mon: `ops_probe_success{target="shop",customer="cust1"}`, one sample a second |
| When the team was told | the pager's log on mon, `/var/log/pyite-pager.jsonl`; Alertmanager's log |
| What an issue says, and what was done to it | Gitea: the issue, its comments, and its timeline (`GET /repos/netops/ops/issues/N/timeline`) |
| What a file says now, and every change to it | `git log -- FILE` and `git show` in the clone; on `main` of the repository |
| What the deploy of a change checked | the change request's comment with `netops-deploy`'s output; `checks/change-checks.yaml` |
| What Monday's meeting sees | **The action tracker** in **Tests**: `tools/action-tracker.py` reading `tracker.yaml` |

### Checking a claim against its original record

A postmortem's timeline is a list of claims, and every row says where its claim came from: the **Source** column. The template asks for one record per key (the table in `pm-review-timeline`'s Concepts): the Git history for the merge, edge1's log in Loki for the deploy, the pager's log for the page, the incident issue for the declaration, and so on. A row is right when two things hold: it names the record the template asks for that key, and its time agrees with what that record holds. Either half can fail on its own, so a check of a row asks both questions.

The rows are not the end of it. **Summary** and **Impact** are written from the rows, and they are the parts that leave the team: a service owner reports them upward, to people who will never read the timeline, and a quarter's reliability report adds them up. So a records ticket is checked in three layers, from the outside in: the sentence someone reported, the rows it was built from, and the records those rows name.

Read the records yourself, with their own clock, and convert to UTC before you compare, as `pm-review-timeline` did.

```show
title: "Checking one timeline row against its record"
text: "Step through checking one row of the reviewed postmortem, the way this lab asks you to check each row a ticket is about: what the row says, which record it names, and what that record holds."
simplifies: "One row, the page, from a run of this lab on Dec 24 2026, in UTC; your run has its own times. The same questions apply to every row, and to the Summary and Impact built from the rows."
scene: {type: table, from: "pm-troubleshooting run Dec 24 2026: postmortems/CHG-1014.md, the pager log"}
tables:
  "one row, checked":
    columns: [question, answer]
    rows: []
simulate:
  - caption: "What the row says: the key page, at 2026-12-24 07:56:11 UTC."
    tables: {"one row, checked": {set: [[the row, "page, 07:56:11"]]}}
    mark: {"one row, checked": {the row: info}}
  - caption: "Which record it names, and whether that is the record the template asks for this key: the pager's log on mon, its send at step 0. For a page, it is."
    tables: {"one row, checked": {set: [[its source, "the pager's log: send, step 0"]]}}
    mark: {"one row, checked": {its source: info}}
  - caption: "What that record holds, read yourself: jq on the pager's log prints page P0001's first send with ts 2026-12-24T07:56:11.694Z, already UTC."
    tables: {"one row, checked": {set: [[the record, "07:56:11.694Z"]]}}
    mark: {"one row, checked": {the record: info}}
  - caption: "Right record, same second: this row stands. Do the same for each row the ticket is about, then check that Summary and Impact use those rows' times."
    tables: {"one row, checked": {set: [[verdict, "the row stands"]]}}
    mark: {"one row, checked": {the row: ok, its source: ok, the record: ok, verdict: ok}}
```

### What closes an action item

`pm-reading-actions` called "done" a claim that needs proof. An action has an end you can check, written in its body: "done when …". It is done when the change that does it is merged where the work lives, and the end is shown to be true; and the issue is closed by linking that change, so anyone can follow it from the tracker to the code.

Gitea keeps each issue's history: a timeline of events (comments, labels, assignees, closing and reopening, and references from commits and pull requests that name it), with who and when ([Gitea API, the issue's timeline](https://docs.gitea.com/api/1.25/)). A commit or pull request that names an issue as `netops/ops#7` shows up on that issue as a reference ([Gitea docs, Automatically linked references](https://docs.gitea.com/usage/automatically-linked-references)).

### How to read a report

A report doesn't see the tracker; it sees what its query returns. `tools/action-tracker.py` asks Gitea for open issues, one request per entry in `tracker.yaml`, and lists what comes back. The issues API's `labels` parameter fetches "issues that have any of" the label names given ([Gitea API, List a repository's issues](https://docs.gitea.com/api/operations/issue-list-issues)). So a report shows what its query selects, and the query is part of what you read.

Read a report in three steps: what it printed, what it asked for, and where that request is configured. Then confirm the result the way you confirm any claim, from the original records, with a query of your own.

## Part 1 — Ticket 1: the impact is shorter than what customers saw

> **Ticket.** "The postmortem's impact is about 40 seconds shorter than what my customers behind isp1 saw: cust1's probes were failing well before the time it gives. I report this number upward, so I need the one customers lived through. I asked for it in the review. — priya"

### Where to look

Start with what the postmortem says, who wrote it, and what priya asked for in the review, on ctl:

```bash on:ctl
cd /root/ops && git pull -q
less postmortems/CHG-1014.md
git log --format='%h %aI %an %s' -- postmortems/CHG-1014.md
T=$(cat ~/.config/gitea/token)
curl -sS -H "Authorization: token $T" http://git:3000/api/v1/repos/netops/ops/issues/6/comments | jq -r '.[] | .user.login + ": " + .body'
```

| Part | What it does |
|---|---|
| `git pull -q` | brings `main` of `netops/ops` into the clone, quietly |
| `less FILE` | pages through the file; `q` quits. Read **Summary**, **Impact** and **Timeline** |
| `git log --format='%h %aI %an %s'` | one line per commit: short hash, author date in strict ISO 8601 (the International Organization for Standardization date format), author, subject ([git-log](https://git-scm.com/docs/git-log)) |
| `-- postmortems/CHG-1014.md` | only the commits that changed this file |
| `curl -sS -H "Authorization: token $T"` | asks Gitea's API as you: `-s` no progress meter, `-S` but still show errors, `-H` adds the header ([curl](https://curl.se/docs/manpage.html)) |
| `…/issues/6/comments` | the comments of `#6`, the postmortem issue ([Gitea API, issue comments](https://docs.gitea.com/api/operations/issue-get-comments)) |
| `jq -r '.[] \| .user.login + ": " + .body'` | one line per comment: who, then the text; `-r` prints raw text, not JavaScript Object Notation (JSON) strings ([jq manual](https://jqlang.org/manual/)) |

The timeline's **Source** column says where each row's time came from. Check each impact row against the record the template asks for that key (the table in `pm-review-timeline`'s Concepts), and then against the record itself. On mon, ask Prometheus for cust1's shop probe from just before the deploy to the incident's end. Take both times from your timeline's `deployed` and `resolved` rows, written as Request for Comments (RFC) 3339 times in UTC:

```bash on:mon
START=2026-12-24T07:55:25Z   # your deployed time, a few seconds earlier (this run's was 07:55:29)
END=2026-12-24T07:59:12Z     # your resolved time
promtool query range --start=$START --end=$END --step=1s http://localhost:9090 'ops_probe_success{target="shop",customer="cust1"}' | less
date -u -d @1798098931 '+%F %T'
jq -c 'select(.event == "send" and .kind == "page")' /var/log/pyite-pager.jsonl
```

| Part | What it does |
|---|---|
| `promtool query range` | evaluates the expression at every step between start and end; each line is a value, then `@[`its time in Unix seconds`]` ([promtool](https://prometheus.io/docs/prometheus/latest/command-line/promtool/)) |
| `--start`, `--end` | the window; the `Z` makes them UTC. Start at the deploy, not "the last 15 minutes": the probe also read 0 while the lab was starting, before routing was up |
| `--step=1s` | one value a second, the scrape interval |
| `'ops_probe_success{…}'` | cust1's probe of the shop: 1 answered, 0 failed |
| `date -u -d @N '+%F %T'` | converts Unix seconds (put your own value after `@`) to a UTC date and time ([date(1)](https://man7.org/linux/man-pages/man1/date.1.html)) |
| `jq -c 'select(…)'` | the pager's page sends, one compact JSON line each; `ts` is UTC |

Mind the window's end: CHG-1019's outage follows soon after CHG-1014's was resolved, and it fails the same probe. Its deploy time is in lee's comment on its change request, `#10`.

```show
title: "Live: cust1's probes of the shop"
text: "Live: cust1 asks web1 and web2 for /healthz every second. These requests are what Prometheus records as ops_probe_success, the record of what this customer saw."
live:
  link: cust1:eth2
  filter: tcp port 80
```

[Open Prometheus](web:mon:9090) to draw the same series as a graph: the drop and the recovery are easy to see, and hovering shows each sample's time.

**Predict.** Before you open Prometheus: if a row's time agrees with the source the row names, is the row right? What else would you have to check?

To fix it, edit the file in `/root/ops` (`nano postmortems/CHG-1014.md`), keep every time in UTC as `YYYY-MM-DD HH:MM:SS`, make each changed row's **Source** name the record you read, and make **Summary** and **Impact** agree with the rows. `python3 tools/pm-lint.py postmortems/CHG-1014.md` checks the sections before you push. Then `git commit -am "…"` (`-a` stages the changed file, `-m` gives a message that says why) and `git push -q`: `netops/ops` takes a direct push to `main` ([git-commit](https://git-scm.com/docs/git-commit), [git-push](https://git-scm.com/docs/git-push)).

**Task 1.** Make the impact of `postmortems/CHG-1014.md` on `main` of `netops/ops` what cust1's customers saw: its impact rows, with their sources, and the duration in **Summary** and **Impact**. Test it with **What each customer sees now** and the Prometheus graph.

**What the check confirms.** On mon, the timeline's impact rows agree, within a few seconds, with the record of what cust1 saw and name it as their source, and the **Impact** section's minutes match the time between them.

## Part 2 — Ticket 2: the same incident happened again

> **Ticket.** "cust1 is back. We had an action for exactly this after CHG-1014: why didn't the checks catch it? Opening a ticket on the postmortem's actions. — you, on incident #11"

### Where to look

Start with the new incident and the change that caused it, then follow the action the postmortem opened for this gap. The postmortem issue's comment lists the actions; read each one's body (its end you can check), its comments and its timeline:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
API=http://git:3000/api/v1/repos/netops/ops
curl -sS -H "Authorization: token $T" "$API/issues/11/comments" | jq -r '.[] | .created_at + " " + .user.login + ": " + .body'
curl -sS -H "Authorization: token $T" "$API/issues/10/comments" | jq -r '.[] | .user.login + ": " + .body'
curl -sS -H "Authorization: token $T" "$API/issues/7" | jq -r '.title, .body, .state, .assignees[0].login'
curl -sS -H "Authorization: token $T" "$API/issues/7/comments" | jq -r '.[] | .created_at + " " + .user.login + ": " + .body'
curl -sS -H "Authorization: token $T" "$API/issues/7/timeline" | jq -r '.[] | [.created_at, .type, .user.login] | @tsv'
```

| Part | What it does |
|---|---|
| `…/issues/10/comments` | lee's comment on CHG-1019's change request holds `netops-deploy`'s output: one line per step, and the `probes=` each check used |
| `…/issues/7` | one action: `.title`, `.body` (its "done when …"), `.state` and its owner |
| `…/issues/7/timeline` | every event on the issue, oldest first ("List all comments and events on an issue"; the lab's own API reference is at `http://git:3000/api/swagger`) |
| `[.created_at, .type, .user.login] \| @tsv` | when, which kind of event (`comment`, `close`, `reopen`, `label`, a reference from a commit or pull request …) and who, tab-separated |

Try the other actions, `#8` and `#9`, the same way. Then follow the work to where it lives, `checks/change-checks.yaml` on `main` of `netops/network`, and its history:

```bash on:ctl
cd /root/network && git pull -q
git log --format='%h %aI %an %s' -- checks/change-checks.yaml
cat checks/change-checks.yaml
```

`git log -- FILE` shows "only commits that are enough to explain how the files … came to be" ([git-log](https://git-scm.com/docs/git-log)): every change to the file, and nothing else. Compare its dates with the action's.

```show
title: "An action, from opened to done"
text: "Step through how an action ends when its work is real, and what each step leaves in the records."
simplifies: "One action and one pull request, no times; the reviewers and the checks of the pull request are left out. The steps are the ones pm-review-actions followed."
scene:
  type: lanes
  from: "pm-review-actions steps; pm-reading-actions, closing only with evidence; Gitea's issue timeline"
  lanes: [{issue: "the action issue"}, {repo: "netops/network"}, {proof: "the evidence"}]
  slots: [{open: "opened"}, {work: "change merged"}, {test: "end checked"}, {close: "closed"}]
  items:
    - {id: io, lane: issue, at: open, text: "owner, date, done-when", hidden: true}
    - {id: rm, lane: repo, at: work, text: "PR merged, names it", hidden: true}
    - {id: ir, lane: issue, at: work, text: "a reference event", hidden: true}
    - {id: pt, lane: proof, at: test, text: "done-when shown true", hidden: true}
    - {id: ic, lane: issue, at: close, text: "closed, PR linked", hidden: true}
simulate:
  - caption: "The review opens the action: one owner, a due date, and an end anyone can check, in its body."
    pins: {now: open}
    add: [io]
    mark: {io: info}
  - caption: "The work happens where it lives: a pull request to netops/network, merged. Its commit names the action as netops/ops#N, and Gitea puts a reference on the action's timeline."
    pins: {now: work}
    add: [rm, ir]
    mark: {rm: ok, ir: info}
  - caption: "The end is checked: the body's 'done when' is made true and seen, for a check, by a run where it fails on the old fault."
    pins: {now: test}
    add: [pt]
    mark: {pt: ok}
  - caption: "Only now is it closed, with a comment that links the merged pull request. Each of these steps is an event on the issue's timeline, with who and when."
    pins: {now: close}
    add: [ic]
    mark: {ic: ok}
```

The tools for the issue itself, on `$API` as above:

| Request | What it does |
|---|---|
| `curl … -X PATCH "$API/issues/N" -H "Content-Type: application/json" -d '{"state": "open"}'` | changes an issue's state, `open` or `closed` ([Gitea API, Edit an issue](https://docs.gitea.com/api/operations/issue-edit-issue)); `-X` sets the method, `-d` sends the body |
| `curl … -X POST "$API/issues/N/comments" -H "Content-Type: application/json" -d '{"body": "…"}'` | adds a comment ([Gitea API, Create a comment](https://docs.gitea.com/api/operations/issue-create-comment)) |

A change to `netops/network` goes the way it went in `pm-review-actions` Part 2: a branch, a pull request, its merge (`main` is protected and refuses a direct push, [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/)). In Gitea a reference to another repository's issue is written `owner/repository#N`, for a pull request too. To see the action's end with your own eyes, rehearse the change that hurt cust1 against `main`'s checks, as you rehearsed CHG-1014 in `pm-review-actions` Part 3: `netops-deploy edge1 --ref <the merge commit's hash> --rehearse --ticket CHG-1019` judges that commit with the checks on `main` and gives edge1 `main`'s configuration back at the end. It puts CHG-1019's route back on edge1 for a few seconds, on purpose, and logs every step to `/var/log/deploy.log` on ctl.

**Predict.** lee's deploy output on `#10` lists the `probes=` each check used. If the action for this gap had been done, what would those lines have shown, and at which step would the deploy have stopped?

**Task 2.** Make the change checks catch a change like CHG-1019, through the postmortem's action for it: the work merged on `main` of `netops/network` the way the action's body says; a rehearsal of CHG-1019's merge commit against `main`'s checks that shows the end with your own eyes; and the action closed by that merged pull request, named as `netops/network#<n>` on the issue. Test it with **edge1's last deploys** and the action's timeline.

**What the check confirms.** On `main` of `netops/network`, the change checks probe the customers CHG-1019 cut off, before and after a change; on ctl, a rehearsal of CHG-1019's merge commit, run after the checks last changed on `main`, was stopped by them and rolled back; and the action is closed, with its body or comments naming a merged `netops/network` pull request that changes the checks.

## Part 3 — Ticket 3: the tracker shows no open actions

> **Ticket.** "I ran the action tracker for Monday's ops meeting and it says there are no open actions. The CHG-1014 review opened three, and I'm sure not all of them are done. If the meeting walks an empty list, nobody follows anything up. — lee"

### Where to look

Run the report as the meeting would (**The action tracker** in **Tests** runs the same), then read what it asks for and how:

```bash on:ctl
cd /root/ops && git pull -q && tools/action-tracker.py
cat tracker.yaml
less tools/action-tracker.py
```

Read the script's loop: for each name in `labels`, it calls `GET /repos/netops/ops/issues` with `state=open` and `labels=` that name, and keeps what comes back. Then count the open issues a second way, without the report's filter, with the labels each one carries, and read what each label is for:

```bash on:ctl
T=$(cat ~/.config/gitea/token)
API=http://git:3000/api/v1/repos/netops/ops
curl -sS -H "Authorization: token $T" "$API/issues?type=issues&state=open&limit=50" | jq -r '.[] | [.number, ([.labels[].name] | join(",")), .title] | @tsv'
curl -sS -H "Authorization: token $T" "$API/labels?limit=50" | jq -r '.[] | .name + "\t" + .description'
```

| Part | What it does |
|---|---|
| `type=issues` | issues only, not pull requests ([Gitea API, List a repository's issues](https://docs.gitea.com/api/operations/issue-list-issues)) |
| `state=open` | only open ones; `closed` and `all` are the other values |
| `limit=50` | up to 50 in one page, enough here |
| `[.labels[].name] \| join(",")` | the names of the issue's labels in one field |
| `…/labels` | the repository's labels, each with the description the team wrote ([Gitea API, list labels](https://docs.gitea.com/api/operations/issue-list-labels)) |

The report's configuration and the team's README are both files in the operations repository, with a history you can read:

```bash on:ctl
cd /root/ops
git log --format='%h %aI %an %s' -- tracker.yaml README.md
git show <a hash from that list>
```

`git show HASH` prints that commit's message and its diff: what changed, by whom, and the reason they gave.

```show
title: "How the action tracker builds Monday's list"
text: "Step through one run of tools/action-tracker.py: what it reads, what it asks Gitea, and what it prints."
simplifies: "One request per label is drawn as one exchange; the label names are left as placeholders, since they are yours to read in tracker.yaml."
scene:
  type: ladder
  from: "pm-troubleshooting: tools/action-tracker.py and tracker.yaml in netops/ops (git.sh)"
  parties: [{conf: "tracker.yaml"}, {script: "action-tracker.py"}, {gitea: Gitea}, {meeting: "Monday's meeting"}]
simulate:
  - caption: "The script reads tracker.yaml: Gitea's address, the repository, and a list of label names. Nothing else decides what it will show."
    send: [{from: conf, to: script, label: "labels: [ … ]"}]
  - caption: "For each name in the list it asks Gitea for the open issues carrying that label. Gitea answers with the matching issues."
    send: [{from: script, to: gitea, label: "GET issues?state=open&labels=<name>"}, {from: gitea, to: script, label: "the matching issues", at: 0.9}]
  - caption: "It merges the answers, counts them and prints one line per issue. This list is what the meeting sees."
    send: [{from: script, to: meeting, label: "open actions: N"}]
```

**Predict.** The second count has a number of its own. Would you expect it to equal the report's, and what would you read next if it differs?

The tracker's configuration lives in `netops/ops`, next to the issues it reports on. Change it there with a commit that says why, and push to `main`, as in Part 1.

**Task 3.** Make the action tracker list every open action, with the fix in `netops/ops` on `main`. Test it with **The action tracker**.

**What the check confirms.** On mon, `tracker.yaml` on `main` of `netops/ops` selects every open action, by the label the team's README gives actions.

## Summary

- These tickets are about records that say something other than what happened. The network itself is fine now.
- Start from the ticket's own evidence: what the person saw, and in which record.
- Then find the record that claims the opposite, and ask where it got its claim.
- Go to the original record and read it yourself. Each kind of question has its own place to ask, and the lesson's table lists them.
- Fix a record where the team keeps it, through the team's usual path, with a message that says why.
- Confirm with the ticket's own evidence.
- Troubleshooting means proposing possible causes and testing them against observations. The usual traps are symptoms that aren't relevant, causes remembered from past problems, and coincidences.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Records problem | a record says something other than what happened, while the system itself works | A method for a records problem |
| Ticket's evidence | what the person who filed it saw, and in which record | A method for a records problem |
| Claim | what a record says happened, to be compared with where it got it from | A method for a records problem |
| Original record | the record the claim came from, which you read yourself | A method for a records problem |
| Usual path | the way the team changes that kind of record, with a message that says why | A method for a records problem |
| Spurious correlation | two things that look linked and are only a coincidence | A method for a records problem |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check pm-troubleshooting
```

## Further consideration

1. Ticket 1's difference was under a minute. What would a difference like it do to a postmortem of a four-hour outage, and to a service-level report that adds up a quarter's outages?
2. What would let the team see, for every closed action, the change that did its work, without opening each issue: a rule in the tracker, a line in the meeting's agenda, or a report of its own? What would each cost?
3. Checks, alerts and reports select things by name: a probe's name in the change checks, a receiver in Alertmanager, a stream label in Loki. List the names this lab's tools depend on. How would you find what depends on a name before someone changes it?
4. All three tickets were found by people who knew the real answer: priya's dashboards, a second outage, lee's memory. Which of them could a check in the tracker have caught before the meeting?

## Security lens

- A team acts on what its reports show, security actions included, and stops asking about what it doesn't see. Count the open actions a second way now and then (the `state=open` list above), and compare it with the report.
- Anyone with write access to `netops/ops` can change an action's state. The issue's timeline (`GET …/issues/N/timeline`) records who changed it and when, and which commits and pull requests refer to it; read it before you trust any state.
- A postmortem's numbers travel upward and decide what is funded. `git log -p -- postmortems/CHG-1014.md` shows every change to them, by whom and why: keep the postmortem in a repository with history, and fix it there, not in a copy.
- The token in `~/.config/gitea/token` can reopen, close and edit issues as you. The commands read it into `$T` so it stays out of your shell history; it still travels in clear Hypertext Transfer Protocol (HTTP) on the ops LAN here, which a real tracker would not allow.

## Reference

- [PagerDuty, the postmortem process step by step](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/step-by-step): the timeline built from the incident log, monitoring, logs and deployments, each entry citing its source; tickets for every action (Concepts, Parts 1–2)
- [Google SRE workbook, ch. 10, Postmortem Culture](https://sre.google/workbook/postmortem-culture/): owners, tracking, verifiable end states, as taught in `pm-reading-actions` (Concepts, Part 2)
- [Atlassian Incident Management Handbook, Postmortems](https://www.atlassian.com/incident-management/handbook/postmortems): reports of open actions that someone reviews regularly (Concepts, Part 3)
- [Google SRE book, ch. 12, Effective Troubleshooting](https://sre.google/sre-book/effective-troubleshooting/): written by Chris Jones; proposing causes and testing them against observations; the common pitfalls (Concepts)
- [Prometheus, promtool](https://prometheus.io/docs/prometheus/latest/command-line/promtool/): `query range`, `--start`, `--end`, `--step` (Part 1)
- [date(1), GNU coreutils](https://man7.org/linux/man-pages/man1/date.1.html): `-u`, `-d`, `@` seconds since the Epoch (Part 1)
- [git-log documentation](https://git-scm.com/docs/git-log): `--format` with `%h`, `%aI`, `%an`, `%s`; `-- <path>`; `-p` (Parts 1–3)
- [git-commit](https://git-scm.com/docs/git-commit), [git-push](https://git-scm.com/docs/git-push): `-a`, `-m`; pushing `main` (Parts 1, 3)
- [curl man page](https://curl.se/docs/manpage.html): `-s`, `-S`, `-H`, `-X`, `-d` (Parts 1–3)
- [jq manual](https://jqlang.org/manual/): `-r`, `-c`, `select`, `join`, `@tsv` (Parts 1–3)
- [Gitea API, List a repository's issues](https://docs.gitea.com/api/operations/issue-list-issues): `type`, `state`, `labels` (issues with any of the names), `limit` (Concepts, Part 3)
- [Gitea API, Get all of a repository's labels](https://docs.gitea.com/api/operations/issue-list-labels): names and descriptions (Part 3)
- [Gitea API, List all comments on an issue](https://docs.gitea.com/api/operations/issue-get-comments) and [Create a comment](https://docs.gitea.com/api/operations/issue-create-comment): `body` (Parts 1–2)
- [Gitea API, Edit an issue](https://docs.gitea.com/api/operations/issue-edit-issue): `state` (Part 2)
- [Gitea API 1.25 reference](https://docs.gitea.com/api/1.25/), and the lab's own at `http://git:3000/api/swagger`: `GET /repos/{owner}/{repo}/issues/{index}/timeline`, "List all comments and events on an issue" (Concepts, Part 2)
- [Gitea docs, Automatically linked references](https://docs.gitea.com/usage/automatically-linked-references): `owner/repository#N` for another repository's issue (Concepts, Part 2)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): a protected `main` takes changes by pull request (Part 2)
- `tools/netops-deploy.py` in `netops/network` (the lab's `configs/git.sh`): pre-check, apply, post-check, trigger, `--rehearse` (Part 2)
- `tools/action-tracker.py` and `tracker.yaml` in `netops/ops` (the lab's `configs/git.sh`): one request per entry, open issues only (Concepts, Part 3)
