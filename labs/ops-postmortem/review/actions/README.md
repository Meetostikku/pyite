# Actions: owners, dates, and one done now

## Introduction

**What this lab is about.** A contributing factor written in a report changes nothing by itself. Someone has to change the check, the runbook or the process, and the team has to be able to see when that is done. So each of the postmortem's actions becomes an issue in the team's tracker, with one owner, a due date, a kind and an end you can check. This lab opens CHG-1014's actions that way, does one of them by pull request, and proves it by running the old change again against the new checks.

**The story so far.** `pm-primer`'s Introduction tells where postmortems came from, and `pm-reading-actions` where the four kinds of action and the rules for writing them came from. Why an action needs all those fields is this lab's own topic, and its Concepts give the reasons from Google's own bad example; the rehearsal in Part 3 has a precedent there too, the exercise Google calls the Wheel of Misfortune.

**Where this lab fits.** This is the third lab of the postmortem module's review series. `pm-review-write` wrote the postmortem and its four contributing factors; this lab turns them into actions; `pm-review-problem` then asks whether anything like CHG-1014 happened before.

## Before you start

- `pm-review-write`: the postmortem `postmortems/CHG-1014.md` and its four contributing factors, which this lab turns into actions. Next lab starts each lab of this series from the reference state: it redeploys the topology and applies the earlier labs' solutions, so your own postmortem, issues and branches from the earlier labs are replaced by the reference ones, and the issue numbers this workbook names are the same for you.
- `pm-reading-actions`: the four kinds of action (prevent, detect, mitigate, process), tracking an action to done, and closing it only with evidence.
- Assumed: a Git branch, a pull request and its merge, and reading a small script. The calls to Gitea are explained line by line.

## Scenario

The postmortem of CHG-1014 is written, and pm-lint finds no blame left in it. Its contributing factors say what the system let happen: the pre-check and the post-check probed the shop only from `cust2`, behind isp2; the rollback trigger watched only that probe; the change ran in peak shopping hours; and the review had nothing that compares a prefix with what the change says it does, or with the prefixes Copperleaf owns.

None of that changes anything yet. lee, the team's manager, puts it plainly at the review meeting: each factor gets an action in `netops/ops` with one owner and a due date, linked to the postmortem, and one of them is done before the meeting ends. The one you take is the detection gap, because it is small and you can prove it: add `cust1` to the change checks, then run CHG-1014 again, on purpose, and watch the new checks catch it and put `main` back.

Each lab of this series starts its own run of the incident (the replay runs again at every start), so the times shown here differ from those in `pm-review-timeline` and `pm-review-write`, and from your own.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation: `/root/network` and `/root/ops` cloned, your Gitea token in `/root/.config/gitea/token`, `netops-deploy` and `check-rehearsal` | `192.168.0.10` |
| `git` | Gitea 28.5: `netops/network` (routers, `checks/change-checks.yaml`, `tools/netops-deploy.py`; `main` protected) and `netops/ops` (the tracker); the deploy window | `192.168.0.11` |
| `mon` | Prometheus (the customers' probes), Alertmanager, Loki, the pager, ntfy | `192.168.0.12` |
| `edge1`, `edge2` | Copperleaf's edges, FRRouting (FRR) 10.4, deploy application programming interface (API) on port 8080; edge1 to isp1, edge2 to isp2 | `192.168.0.1`, `.2`; loopbacks `10.255.0.1`, `.2` |
| `core1`, `core2` | the cores, FRR 10.4, Open Shortest Path First (OSPF) area 0 with the edges; the shop local area networks (LANs) | `192.168.0.3`, `.4`; `198.51.100.1`, `.65` |
| `isp1`, `isp2` | the two Internet service providers, FRR 10.4, Border Gateway Protocol (BGP) to the edges | `100.64.1.0`, `100.64.2.0`; loopbacks `10.255.1.1`, `.2` |
| `web1`, `web2` | the shop's web servers | `198.51.100.10`, `198.51.100.74` |
| `cust1` | a customer behind isp1: the one CHG-1014 cut off | `203.0.113.10` (ops LAN `192.168.0.41`) |
| `cust2` | a customer behind isp2: the only one the checks watched | `192.0.2.10` (ops LAN `192.168.0.42`) |
| `sw1` | the ops LAN switch (management only, never routed) | — |

The users in Gitea are `you` (on call that day, the postmortem's owner), `sam` (wrote CHG-1014), `jo` (reviewed it), `lee` (the team's manager) and `priya` (the shop's service owner). The IP Address Management (IPAM) panel, **IPAM**, has every address.

## Concepts for this lab

### An action is an issue, not a sentence

`pm-reading-actions` says why: an action written only in a document is forgotten. So each one becomes an issue in the tracker the team already works from, `netops/ops`, with fields that make it a commitment and not a wish:

| Field | In `netops/ops` | Why |
|---|---|---|
| one owner | the issue's **assignee** | one person answerable for it; the person who writes the issue (you) need not be the one who does it |
| a due date | the issue's **due date** | something to report against; Gitea keeps only the date and ignores the time of day (Gitea API, Create an issue) |
| a kind | the label `action` plus one of `kind:mitigate`, `kind:prevent`, `kind:detect`, `kind:process` | so the team can see which of the four questions the list answers, and which it left out |
| a link to the postmortem | the postmortem's number, `#6`, in the body | so each action can be traced back to the incident, and the postmortem's open actions can be found |
| an end you can check | the last sentence of the body: "done when …" | so closing it is a fact, not an opinion |

Why so much ceremony for a few sentences? Google's Site Reliability Engineering (SRE) workbook shows the cost of skipping it. Its critique of its own bad example finds "little or no ownership" in its action items and only one assigned a tracking bug, and warns that without a formal tracking process, action items are often forgotten, resulting in outages.

It also warns about incentives: "If you reward engineers for writing postmortems, but not for closing the associated action items", you risk "an unvirtuous cycle of unclosed postmortems" ([SRE workbook, ch. 10](https://sre.google/workbook/postmortem-culture/)). Each field in the table above is one of those lessons made into something the tracker can show.

The seed made these labels when it built the tracker. Their descriptions say the same as the reading: `kind:detect` is "we notice sooner", `kind:mitigate` "makes the next incident smaller or shorter".

### Detect and mitigate: the same file, two actions

`checks/change-checks.yaml` in `netops/network` holds three lists of probes, and `netops-deploy` reads them on every change:

```yaml
precheck:
  probes: [cust2]          # before the change: the shop answers from these customers
postcheck:
  probes: [cust2]          # after the change: it still does
rollback_trigger:
  probes: [cust2]          # watched for `watch` seconds after the deploy
  loss_over: 0.2           # roll back when more than this share of the probes fail over `window`
  window: 10
  watch: 60
```

`pm-reading-actions` sorted them: adding `cust1` to the pre-check and the post-check is **detect** (the change reports its own failure before a customer does), and adding it to the trigger is **mitigate** (the change rolls itself back within its own window, so the outage is shorter). The fix is the same word added to three lists in one file, and one pull request can do both.

They are still two answers to two questions, and a team that files them as one action loses sight of the second question. In Part 1 you open them as two actions; in Part 2 one pull request closes both.

### A rehearsal: proof that a check checks something

A check that has never failed may not check anything. The only proof that the new checks would have caught CHG-1014 is to run CHG-1014 again with them and watch them fail. `netops-deploy --rehearse` does exactly that, on the live lab, and always gives the router `main`'s configuration back at the end. Part 3 reads the tool's code before running it.

Replaying an old incident on purpose is an established habit. Google's SRE teams run an exercise called the Wheel of Misfortune, in which new engineers reenact a previous postmortem, with engineers playing the roles it lays out ([SRE book, ch. 15](https://sre.google/sre-book/postmortem-culture/)). That exercise trains people; a rehearsal tests a check, from the same material: an incident that really happened.

## Part 1 — The postmortem's actions, as tracked issues

### The idea

Four factors, four questions, four actions. Each gets the label `action`, one kind, one owner and a due date, and names the postmortem, `#6`, in its body.

| Kind | Action | Owner | Done when |
|---|---|---|---|
| detect | Probe from cust1 in every change's pre-check and post-check | you | a rehearsal of CHG-1014 fails its post-check from cust1 |
| mitigate | Watch the probes behind both ISPs in the rollback trigger | jo | the trigger lists cust1 on main, and the rehearsal rolls back |
| prevent | Refuse a static route to a prefix Copperleaf doesn't own | sam | CHG-1014's diff fails the new pull request check |
| process | No edge changes during peak shopping hours | lee | the change request template and the deploy window say it |

The owners are a choice, and a blameless one: sam owns the lint because he knows the routes best, not because he typed the /24. None of the actions asks anyone to be more careful.

The reference solution of this lab opens three of these: its detect action takes in the trigger too, so its list has no `kind:mitigate`. That is exactly the gap the reading warns about, and the first card shows it.

```show
title: "The reference run's action list, read by kind"
text: "Step through the three actions the reference solution opened, then ask the four questions again and see which one has no row."
simplifies: "Three of the issue's fields as columns; the bodies are left out. All three got the same due date, 14 days after the run."
scene: {type: table, from: "pm-review-actions, reference run (Dec 25 UTC capture): the action issues in netops/ops"}
tables:
  "action issues":
    columns: [issue, kind, owner, due]
    rows:
      - ["#7", "", "", ""]
      - ["#8", "", "", ""]
      - ["#9", "", "", ""]
  "the four questions":
    columns: [kind, answered by]
    rows:
      - [detect, ""]
      - [mitigate, ""]
      - [prevent, ""]
      - [process, ""]
simulate:
  - caption: "#7, 'Probe from cust1 in every change's checks and rollback trigger': kind:detect, owned by you, the postmortem's owner, who does it in Part 2."
    tables: {"action issues": {set: [["#7", "kind:detect", you, "2027-01-08"]]}, "the four questions": {set: [[detect, "#7"]]}}
    mark: {"action issues": {"#7": ok}, "the four questions": {detect: ok}}
  - caption: "#8, 'Refuse a static route to a prefix Copperleaf doesn't own': kind:prevent, owned by sam. A system change, not 'be more careful'."
    tables: {"action issues": {set: [["#8", "kind:prevent", sam, "2027-01-08"]]}, "the four questions": {set: [[prevent, "#8"]]}}
    mark: {"action issues": {"#8": ok}, "the four questions": {prevent: ok}}
  - caption: "#9, 'No edge changes during peak shopping hours': kind:process, owned by lee, who runs the change process."
    tables: {"action issues": {set: [["#9", "kind:process", lee, "2027-01-08"]]}, "the four questions": {set: [[process, "#9"]]}}
    mark: {"action issues": {"#9": ok}, "the four questions": {process: ok}}
  - caption: "Ask the four questions again: nothing answers 'how could it hurt less, or end sooner?'. #7 put the trigger inside a detect action, so the mitigate question has no owner of its own."
    mark: {"the four questions": {mitigate: bad}}
  - caption: "pm-check accepts three actions of two kinds or more, so this list passes. A good review still adds the fourth: the trigger, kind:mitigate, with its own owner and its own end."
    mark: {"the four questions": {mitigate: warn}}
```

An issue is opened with one Hypertext Transfer Protocol (HTTP) `POST` to Gitea's API. Two `GET`s come first: the postmortem's number, and the labels' ids, because the API takes labels as ids, not names.

```show
title: "Opening one action through Gitea's API"
text: Step through the calls Task 1 makes for each action.
simplifies: "One action; the other three repeat the last step. The token header is on every call and is not drawn."
scene:
  type: ladder
  from: "pm-review-actions, Task 1 on ctl (Gitea 28.5 API); numbers from the Dec 25 UTC capture"
  parties: [{ctl: "ctl: curl"}, {git: "Gitea API"}]
simulate:
  - caption: "Which issue is the postmortem? The list filter takes label names, so ask for the issues labeled postmortem."
    send: [{from: ctl, to: git, label: "GET issues?labels=postmortem"}, {from: git, to: ctl, label: "#6 Postmortem: shop down … (CHG-1014)"}]
  - caption: "The labels' ids: the create call wants a list of ids. jq picks action and the one kind: label."
    send: [{from: ctl, to: git, label: "GET labels"}, {from: git, to: ctl, label: "[{id, name}, …]"}]
  - caption: "The issue: title, body with #6 in it, the two label ids, one assignee and a due date, as one JSON object."
    send: [{from: ctl, to: git, label: "POST issues", pdu: {proto: HTTP POST, body: "title, body, label ids, assignees, due"}}]
  - caption: "Gitea answers with the new issue, number and all: #7 in the reference run. Its body names #6, which is the link pm-check and people follow."
    send: [{from: git, to: ctl, label: "the new issue: #7"}]
```

**Predict.** You give the due date as `2027-01-08T00:00:00Z`. What does Gitea keep?

**Task 1.** Open the postmortem's actions as issues in `netops/ops`: at least three, each with the label `action` and one `kind:` label, an assignee, a due date, and the postmortem's `#number` in its body. Through the API on ctl:

```bash on:ctl
T=$(cat /root/.config/gitea/token)
API=http://git:3000/api/v1/repos/netops/ops
pm=$(curl -sS -H "Authorization: token $T" "$API/issues?type=issues&state=all&labels=postmortem" | jq -r '.[0].number')
echo "postmortem: #$pm"
due=$(date -u -d '+14 days' +%Y-%m-%dT00:00:00Z)
act() {   # act KIND OWNER TITLE BODY
  ids=$(curl -sS -H "Authorization: token $T" "$API/labels?limit=50" \
        | jq -c --arg k "kind:$1" '[.[] | select(.name == "action" or .name == $k) | .id]')
  curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$API/issues" \
    -d "$(jq -n --arg t "$3" --arg b "$4 From the postmortem #$pm." --argjson l "$ids" --arg a "$2" --arg d "$due" \
          '{title: $t, body: $b, labels: $l, assignees: [$a], due_date: $d}')" \
    | jq -r '"#\(.number) \(.title)"'
}
act detect you "Probe from cust1 in every change's pre-check and post-check" \
  "checks/change-checks.yaml probes only cust2. Add cust1 to precheck and postcheck; done when a rehearsal of CHG-1014 fails its post-check from cust1."
act mitigate jo "Watch the probes behind both ISPs in the rollback trigger" \
  "The trigger watches cust2 only. Add cust1 to rollback_trigger; done when main's trigger lists cust1 and a rehearsal of CHG-1014 rolls back."
act prevent sam "Refuse a static route to a prefix Copperleaf doesn't own" \
  "A check on pull requests to netops/network: a route in routers/*.conf outside 198.51.100.0/24 and the ISP links fails. Done when CHG-1014's diff fails it."
act process lee "No edge changes during peak shopping hours" \
  "A change window rule in the change request template; done when the template and the deploy window say it."
```

| Part | What it does |
|---|---|
| `T=$(cat …/token)` | your Gitea token, read from the file so it never appears in what you type |
| `curl -sS` | `-s` hides the progress meter; `-S` still shows an error if the call fails (curl man page) |
| `-H "Authorization: token $T"` | `-H` adds a header; Gitea takes a token as `Authorization: token …` (Gitea docs, API usage) |
| `issues?type=issues&state=all&labels=postmortem` | the list filter: issues only (not pull requests), open and closed, with a label named `postmortem` (Gitea API, List a repository's issues) |
| `jq -r '.[0].number'` | the first issue's number, printed raw, without quotes (jq manual, `-r`) |
| `date -u -d '+14 days' +%Y-…Z` | the date 14 days from now in UTC (`date --help` on ctl: `-u` prints UTC, `-d` the time a string describes), in the form Gitea's `due_date` takes |
| `labels?limit=50` | every label with its `id` and `name` (Gitea API, Get all of a repository's labels) |
| `jq -c --arg k "kind:$1" '[… select(…) \| .id]'` | the ids of `action` and the one kind, as a JavaScript Object Notation (JSON) list like `[7,10]`; `--arg` passes a string into jq |
| `-X POST "$API/issues"` | `-X` sets the method; `POST …/issues` creates an issue (Gitea API, Create an issue) |
| `-d "$(jq -n … '{…}')"` | `-d` sends the body; `jq -n` builds it from nothing, so quotes and apostrophes in the title stay valid JSON; `--argjson l` passes the id list as JSON, not as a string |
| `labels: $l` | a list of label **ids** ("List of label ids") |
| `assignees: [$a]` | a list of user names; you, sam, jo and lee are members of the `netops` organization's Owners team |
| `due_date: $d` | a date-time; Gitea keeps the date only |
| `From the postmortem #$pm.` | the link: `pm-check` looks for `#6` in the body, and so do people |

The same in the web interface: open **Gitea** (user `you`, password in `/root/gitea-login.txt` on ctl), `netops/ops` → **Issues** → **New Issue**; set the title and body, then in the right-hand column **Labels** (`action` and one `kind:`), **Assignees** and the due date.

### What happened

Each `act` prints the new issue's number and title. Then list the open actions with their fields, one line each:

```bash on:ctl
curl -s -H "Authorization: token $(cat /root/.config/gitea/token)" 'http://git:3000/api/v1/repos/netops/ops/issues?type=issues&state=open&labels=action' | jq -r '.[] | [.number, .assignees[0].login, .due_date, ([.labels[].name] | join(",")), .title] | @tsv'
```

From the reference run, which opened the three actions of the first card:

```text
9	lee	2027-01-08T00:00:00Z	action,kind:process	No edge changes during peak shopping hours
8	sam	2027-01-08T00:00:00Z	action,kind:prevent	Refuse a static route to a prefix Copperleaf doesn't own
7	you	2027-01-08T00:00:00Z	action,kind:detect	Probe from cust1 in every change's checks and rollback trigger
```

Yours has four lines, `kind:mitigate` for jo among them, and a due date 14 days after the day you run it. The Predict: Gitea gives back `2027-01-08T00:00:00Z`, and its API docs say only the date is taken into account, time of day ignored: a due date is a day, not a moment. The check on mon reads the same issues and says what it counted:

```text
correct: 3 actions linked to #6, kinds kind:detect, kind:prevent, kind:process
```

Notice what is *not* on the list: the revert. It was the mitigation during the incident and is already done; the actions are what changes after it. And notice that the person who opened all four issues is you, while three of them belong to someone else: the postmortem's owner writes the actions down, the owners finish them.

```quiz
question: "A colleague opens the action 'Improve the change checks', assigns it to the whole team and gives no due date. Which of this lab's fields would have stopped it?"
choices:
  - text: "One assignee, a due date and a 'done when' sentence: each one turns a wish into something someone can finish and someone else can check"
    correct: true
    why: "pm-reading-actions: vague words give no way to tell when an action is done, and an action without one owner is less likely to be finished."
  - text: "The kind: label alone"
    why: "A kind says which question the action answers, not who does it or when it is finished. 'Improve the change checks' could carry kind:detect and still never close."
  - text: "Nothing: a team-wide action is the most blameless kind"
    why: "Blameless is about not naming a cause in a person. Owning an action is different: it is one person answerable for getting it done."
```

## Part 2 — The detect action, done by a pull request

### The idea

The detect and mitigate actions both live in `checks/change-checks.yaml`: `cust1` goes into `precheck`, `postcheck` and `rollback_trigger`. `main` of `netops/network` is protected: Gitea refuses a push straight to it, and a change goes in by a pull request (Gitea docs, Protected branches). That is the same path CHG-1014 took and the revert took, so the fix to the checks is reviewed and recorded like any other change. And it should be: a change to the checks decides what every later change is judged by.

```show
title: "netops/network's main: the change, the revert, the checks"
text: Step through the commits since CHG-1014, then Task 2's branch and merge.
simplifies: "One commit before CHG-1014 is drawn; the earlier history is left out. Each merge is a pull request on Gitea. The revert's own commit is drawn without its hash."
scene:
  type: tree
  layout: graph
  from: "pm-review-actions, reference run: git log --graph in /root/network on ctl (Dec 25 UTC)"
  rows: [main, sam/chg-1014, sam/revert-chg-1014, you/checks-cust1]
  pins: {main: info}
  nodes:
    - {id: 5d857f1, row: main, label: "before CHG-1014"}
    - {id: 20a9cf1, row: sam/chg-1014, parents: [5d857f1], label: "the /24 route"}
    - {id: 35126dc, row: main, parents: [5d857f1, 20a9cf1], label: "Merge #1 CHG-1014"}
    - {id: revert, row: sam/revert-chg-1014, parents: [35126dc], label: "Revert CHG-1014"}
    - {id: e782fbb, row: main, parents: [35126dc, revert], label: "Merge #2 revert"}
    - {id: 1053b48, row: you/checks-cust1, parents: [e782fbb], label: "checks: cust1 too", hidden: true}
    - {id: a9fa4f8, row: main, parents: [e782fbb, 1053b48], label: "Merge #3 checks", hidden: true}
start: {pins: {main: e782fbb}}
simulate:
  - caption: "CHG-1014 reached main as a merge, 35126dc, at 21:40 shop time the evening before. That merge commit is what the deploy window put on edge1, and what Part 3 rehearses."
    mark: {35126dc: {text: "deployed", tone: bad}}
  - caption: "The incident's mitigation was a revert, merged the same way: main is back to the configuration before CHG-1014. The checks file still probes cust2 only."
    mark: {e782fbb: {text: "edge1 runs this", tone: ok}}
  - caption: "Task 2: a branch with one commit that adds cust1 to the three lists."
    add: [1053b48]
    mark: {1053b48: info}
  - caption: "Pushing to main directly is refused; the pull request is merged on Gitea instead, and main moves to the merge."
    add: [a9fa4f8]
    pins: {main: a9fa4f8}
    mark: {a9fa4f8: {text: "checks on main", tone: ok}}
```

```show
title: "The change to the checks, as Git shows it"
text: "Task 2's result in /root/network: the last three commits on main, then the diff of the checks file."
simplifies: "The diff is shortened to the three changed lines and the trigger's other keys."
scene: {type: terminal, host: "root@ctl: /root/network", prompt: "#", from: "pm-review-actions, reference run (Dec 25 UTC capture)"}
simulate:
  - caption: "main after the merge: your merge on top, your commit, then the revert's merge."
    run:
      cmd: git log --oneline -3
      out: |
        a9fa4f8 Merge pull request 'checks: probe from cust1 too' (#3) from you/checks-cust1 into main
        1053b48 checks: probe from cust1 too, in the pre-check, the post-check and the rollback trigger
        e782fbb Merge pull request 'Revert CHG-1014 on edge1' (#2) from sam/revert-chg-1014 into main
      hl: {"(#3)": ok}
  - caption: "The diff: cust1 joins cust2 in all three lists. Nothing else changes: the trigger's thresholds are as before."
    run:
      cmd: git diff HEAD~1 -- checks/change-checks.yaml
      out: |
        -  probes: [cust2]          # before the change: the shop answers from these customers
        +  probes: [cust2, cust1]          # before the change: the shop answers from these customers
        -  probes: [cust2]          # after the change: it still does
        +  probes: [cust2, cust1]          # after the change: it still does
        -  probes: [cust2]          # watched for `watch` seconds after the deploy
        +  probes: [cust2, cust1]          # watched for `watch` seconds after the deploy
           loss_over: 0.2           # roll back when more than this share of the probes fail over `window`
      hl: {"[cust2, cust1]": ok}
```

**Predict.** You merge the pull request. Has anything changed on edge1?

**Task 2.** On a branch, add `cust1` to the pre-check, the post-check and the rollback trigger in `checks/change-checks.yaml`, open a pull request to `main` of `netops/network`, and merge it:

```bash on:ctl
cd /root/network && git switch main && git pull -q
git switch -c you/checks-cust1
sed -i 's/probes: \[cust2\]/probes: [cust2, cust1]/' checks/change-checks.yaml
git diff
git commit -am "checks: probe from cust1 too, in the pre-check, the post-check and the rollback trigger"
git push -q -u origin you/checks-cust1
T=$(cat /root/.config/gitea/token)
API=http://git:3000/api/v1/repos/netops/network
n=$(curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$API/pulls" \
  -d '{"title": "checks: probe from cust1 too", "head": "you/checks-cust1", "base": "main", "body": "Actions of the CHG-1014 postmortem (netops/ops#6): the checks and the trigger only probed from cust2."}' \
  | jq -r .number)
echo "pull request #$n"
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$API/pulls/$n/merge" -d '{"Do": "merge"}'
git switch main && git pull -q && git log --oneline -3 && git diff HEAD~1 -- checks/change-checks.yaml
```

| Part | What it does |
|---|---|
| `git switch -c you/checks-cust1` | creates the branch and switches to it (git-switch) |
| `sed -i 's/probes: \[cust2\]/probes: [cust2, cust1]/'` | changes the three `probes: [cust2]` lines in place; `\[` matches a literal bracket. `nano checks/change-checks.yaml` does the same by hand |
| `git commit -am "…"` | `-a` stages the modified file, `-m` gives the message (git-commit) |
| `git push -u origin you/checks-cust1` | pushes the branch and sets it as the upstream (git-push); a branch is not protected, so the push goes through |
| `POST …/pulls` with `head`, `base` | opens the pull request from `head` into `base` (Gitea API, Create a pull request) |
| `POST …/pulls/$n/merge` with `{"Do": "merge"}` | merges it with a merge commit; the field names the merge style, one of merge, rebase, rebase-merge, squash, fast-forward-only, manually-merged (Gitea API, Merge a pull request) |

Or on the web: push the branch, then **Gitea** → `netops/network` → **New Pull Request**, and merge it there. Then add a comment on each of the two actions (detect and mitigate) that links the pull request, `netops/network#3`: that is half of the evidence the reading asks for. Leave them open: the other half is Part 3.

### What happened

The output is the second card's: your merge on `main`, and `[cust2, cust1]` in all three lists. The check on mon reads the file on `main`, not on your branch:

```text
correct: cust1 is in precheck, postcheck, rollback_trigger
```

The Predict: nothing changed on edge1. The checks file is read by `netops-deploy` when a change is deployed, not pushed to any router; edge1 still runs the revert's configuration. That is why the merge alone isn't proof: a list with a typo in it (`cust 1`, or the probe's name wrong) would merge just as well and catch nothing.

```quiz
question: "Why is cust1 added to the trigger as well as to the post-check, when the post-check alone would have caught CHG-1014?"
choices:
  - text: "The post-check is one look, 5 seconds after the apply; the trigger keeps watching for 60 seconds, so it also catches a failure that starts a little later"
    correct: true
    why: "A change that breaks things after 20 seconds passes a check at 5. That is the trigger's job, and why the reading calls it a separate, mitigate action."
  - text: "Because pm-check requires it"
    why: "The check does ask for all three, but it asks because each list does a different job, not the other way round."
  - text: "The trigger is the only list netops-deploy reads"
    why: "It reads all three: the pre-check before the apply, the post-check after it, and the trigger while it watches."
```

## Part 3 — Rehearse CHG-1014 against the new checks

### The idea

Read the tool before you trust it. `netops-deploy` is `tools/netops-deploy.py` in `netops/network` (ctl installs it as `/usr/local/bin/netops-deploy`; its source is also in `review/configs/git.sh`). For one router and one commit it does five things, each logged as one JSON line in `/var/log/deploy.log`, in UTC:

| Step | What the code does |
|---|---|
| **precheck** | for each probe the `precheck` list names, asks Prometheus on mon for `ops_probe_success{target="shop",customer="…"}`; any probe not at 1 stops the deploy with nothing applied |
| **apply** | sends `routers/<router>.conf` at that commit to the router's deploy API (`POST /apply` on port 8080), with the commit's hash, and logs how many changes it made |
| **postcheck** | waits 5 seconds, then the same question for the `postcheck` list |
| **trigger** | if the post-check failed, the trigger fires at once; else, for `watch` seconds, it computes each trigger probe's loss over `window` seconds (`1 - avg_over_time(…)`) and fires when one is over `loss_over` |
| **rollback** | when the trigger fires, it applies the configuration of the commit before the change (its first parent) |

With `--rehearse`, two things differ. The checks are read from `main`, not from the commit being deployed, so an old change is judged by today's checks. And the router always gets `main`'s configuration back at the end: if the trigger fires, as a `rollback`; if it stays quiet, as a `restore`. A rehearsal puts the old fault back on edge1 for a few seconds, on purpose, so that the checks can be seen to catch it.

You rehearse the commit the deploy window deployed: the merge of pull request #1, not sam's own commit (the two carry the same `edge1.conf`, but the merge is what reached edge1 that day). Its hash differs per run of the lab; find yours with `git log`.

The lab keeps the original deploy's log on git, where the deploy window ran it. Read it next to your rehearsal: the same commit, the same router, the same tool, and only the checks file differs.

```show
title: "CHG-1014 twice: the deploy that day, and your rehearsal"
text: "Step through both runs of netops-deploy on commit 35126dc52c, side by side: the only difference is the checks file."
simplifies: "Each lane is one run's /var/log/deploy.log, cut to its events. Times are the reference run's; yours differ."
scene:
  type: lanes
  from: "pm-review-actions reference run, Dec 25 UTC: deploy.log on git (deploy) and ctl (rehearsal)"
  lanes: [{day: "deploy that day"}, {reh: "your rehearsal"}]
  slots: [{pre: precheck}, {apply: apply}, {post: "postcheck, +5 s"}, {trig: trigger}, {end: end}]
simulate:
  - caption: "Both pre-checks pass: before the change, the shop answers from every probe, cust2 alone that day, cust2 and cust1 now."
    pins: {now: pre}
    mark: {day.pre: {text: "cust2: pass", tone: ok}, reh.pre: {text: "cust2,cust1: pass", tone: ok}}
  - caption: "The same commit goes to edge1 both times, with one change: the discard route for 203.0.113.0/24."
    pins: {now: apply}
    mark: {day.apply: {text: "applied, changes=1", tone: warn}, reh.apply: {text: "applied, changes=1", tone: warn}}
  - caption: "Five seconds later: cust2's probe still answers, so that day's post-check passes. The rehearsal also asks cust1, whose replies edge1 now discards: down=cust1."
    pins: {now: post}
    mark: {day.post: {text: "cust2: pass", tone: ok}, reh.post: {text: "fail, down=cust1", tone: bad}}
  - caption: "That day the trigger watched cust2 for 60 s and stayed quiet: 03:00:37 to 03:01:37, while the page for cust1 had already gone out. Now it fires at once: postcheck failed from cust1."
    pins: {now: trig}
    mark: {day.trig: {text: "quiet after 60 s", tone: bad}, reh.trig: {text: "fired", tone: ok}}
  - caption: "That day the run ended ok, and the outage went on until the revert. The rehearsal rolls back to main, a9fa4f849b, 5.30 s after its apply."
    pins: {now: end}
    mark: {day.end: {text: "result=ok", tone: bad}, reh.end: {text: "rolled back", tone: ok}}
```

```show
title: "The rehearsal on ctl, line by line"
text: "Task 3's rehearsal as /var/log/deploy.log on ctl records it, then the check that reads that log."
simplifies: "Each line is cut before its time (the date was 2026-12-25); the times are UTC, the reference run's. Yours differ."
scene: {type: terminal, host: "root@ctl: /root/network", prompt: "#", from: "pm-review-actions, reference run (Dec 25 UTC capture), netops-deploy --rehearse"}
simulate:
  - caption: "A rehearsal of CHG-1014's merge commit on edge1. The pre-check now asks two customers, and both answer: edge1 runs main."
    run:
      cmd: tail -n 7 /var/log/deploy.log
      out: |
        …03:11:23.773Z", "event": "start", "mode": "rehearsal", … "ticket": "CHG-1014"}
        …03:11:23.807Z", "event": "precheck", "probes": "cust2,cust1", "result": "pass", "down": ""}
      hl: {"cust2,cust1": info, "pass": ok}
  - caption: "The old configuration goes on: one change, the /24 discard route."
    run:
      out: |
        …03:11:24.320Z", "event": "apply", … "commit": "35126dc52c", "result": "applied", "changes": 1}
      hl: {"\"changes\": 1": warn}
  - caption: "Five seconds on, cust1 doesn't load the shop. The post-check fails, and the trigger fires on it without waiting out its 60 s."
    run:
      out: |
        …03:11:29.331Z", "event": "postcheck", "probes": "cust2,cust1", "result": "fail", "down": "cust1"}
        …03:11:29.332Z", "event": "trigger", … "result": "fired", "why": "postcheck failed from cust1"}
      hl: {"\"down\": \"cust1\"": bad, "fired": ok}
  - caption: "main's configuration goes back on edge1, and the run ends as rolled back."
    run:
      out: |
        …03:11:29.618Z", "event": "rollback", "router": "edge1", "to": "a9fa4f849b", "result": "applied"}
        …03:11:29.618Z", "event": "end", "mode": "rehearsal", … "result": "rolled back"}
      hl: {"a9fa4f849b": info, "rolled back": ok}
  - caption: "check-rehearsal reads /var/log/deploy.log on ctl: a rehearsal of CHG-1014's merge that caught it from cust1 and rolled back."
    run:
      cmd: check-rehearsal
      out: "correct: the rehearsal caught CHG-1014 from cust1 and put main back"
      hl: {"correct": ok}
```

**Predict.** For how long will cust1 be cut off during the rehearsal?

**Task 3.** Rehearse CHG-1014's merge commit on edge1 with the new checks, then check the rehearsal:

```bash on:ctl
cd /root/network && git pull -q
git log --format='%h %s' | grep "Merge pull request 'CHG-1014"
netops-deploy --help
netops-deploy edge1 --ref <the hash from git log> --rehearse --ticket CHG-1014
check-rehearsal
```

| Part | What it does |
|---|---|
| `git log --format='%h %s'` | one line per commit: the short hash and the subject (git-log placeholders); `grep` keeps CHG-1014's merge |
| `netops-deploy --help` | the tool's own usage: `ROUTER`, `--ref`, `--ticket`, `--rehearse` |
| `edge1` | the router to deploy to |
| `--ref <hash>` | the commit whose `routers/edge1.conf` is applied; without it, `main` |
| `--rehearse` | judge the change with `main`'s checks, and give the router `main` back at the end, whatever the trigger does |
| `--ticket CHG-1014` | optional: written in the `start` line's `ticket` field, so the log says which change it was about (the reference run gave it: `"ticket": "CHG-1014"`) |
| `check-rehearsal` | ctl's check: finds the CHG-1014 merge on `origin/main` and a rehearsal of it in `/var/log/deploy.log` that saw cust1 fail and rolled back |

The `git log` line in the reference run was `35126dc Merge pull request 'CHG-1014: edge1: null-route the scanner hitting the shop's login' (#1) from sam/chg-1014 into main`; yours has another hash.

### What happened

The printed lines are the second card's. `tail -7 /var/log/deploy.log` shows the same events as the JSON lines the check reads:

```text
{"ts": "2026-12-25T03:11:23.807Z", "event": "precheck", "probes": "cust2,cust1", "result": "pass", "down": ""}
{"ts": "2026-12-25T03:11:24.320Z", "event": "apply", "router": "edge1", "commit": "35126dc52c", "result": "applied", "changes": 1}
{"ts": "2026-12-25T03:11:29.331Z", "event": "postcheck", "probes": "cust2,cust1", "result": "fail", "down": "cust1"}
{"ts": "2026-12-25T03:11:29.332Z", "event": "trigger", "probes": "cust2,cust1", "result": "fired", "why": "postcheck failed from cust1"}
{"ts": "2026-12-25T03:11:29.618Z", "event": "rollback", "router": "edge1", "to": "a9fa4f849b", "result": "applied"}
...
```

And the deploy that day, on git (`tail -n 12 /var/log/deploy.log` there), with only cust2 in its lists:

```text
{"ts": "2026-12-25T03:00:31.734Z", "event": "precheck", "probes": "cust2", "result": "pass", "down": ""}
{"ts": "2026-12-25T03:00:32.164Z", "event": "apply", "router": "edge1", "commit": "35126dc52c", "result": "applied", "changes": 1}
{"ts": "2026-12-25T03:00:37.182Z", "event": "postcheck", "probes": "cust2", "result": "pass", "down": ""}
{"ts": "2026-12-25T03:01:37.511Z", "event": "trigger", "probes": "cust2", "result": "quiet", "why": ""}
{"ts": "2026-12-25T03:01:37.511Z", "event": "end", "mode": "deploy", "router": "edge1", "commit": "35126dc52c", "result": "ok"}
...
```

The Predict: in the reference run, about five seconds. The apply was logged at 03:11:24.320 and the rollback at 03:11:29.618, 5.30 s apart, nearly all of it the tool's own 5-second wait before the post-check. That day, with the old checks, the same change ran for 2 minutes 10 seconds of impact (impact-start 03:00:34 to impact-end 03:02:44 in the postmortem's timeline), and the tool called it `ok`. The difference is one word in three lists.

Both runs show `changes=1`: the rehearsal applied exactly what was deployed, so the new checks were tested against the real fault, not a look-alike. Now the evidence is complete. Comment on the detect and the mitigate actions with the pull request and the rehearsal's lines, and close them: the merged change and a failing run of the old change, both linked. The prevent and process actions stay open with their owners; they are next week's work, and the postmortem's page shows them as open until they are done.

> **Think about it:** the rehearsal cut cust1 off for five seconds, on purpose, on a network customers use. When is that an acceptable price for proof, and where would you rehearse instead?

```quiz
question: "The rehearsal's trigger line says why=postcheck failed from cust1. What would it have said if CHG-1014 had broken cust1 only 20 seconds after the apply?"
choices:
  - text: "The post-check at 5 s would pass; the trigger, watching cust1's loss over 10 s windows, would fire once that loss went over 20 %, and say so in its why"
    correct: true
    why: "The code fires on the post-check first; when it passes, the trigger loop watches each listed probe for watch seconds and fires on loss over loss_over. That is why cust1 is in both lists."
  - text: "The trigger would stay quiet: it only fires when the post-check fails"
    why: "That is only the fast path. When the post-check passes, the trigger keeps watching for its 60 seconds."
  - text: "The rehearsal would restore main and call it rolled back anyway"
    why: "A rehearsal always gives the router main back, but a quiet trigger logs restore and ends ok: check-rehearsal would say not yet."
```

## Summary

- You turned the postmortem's factors into issues, each with one owner, a due date, a kind, a link to the postmortem and an end you can check.
- The person who writes an action down need not be the one who finishes it. An owner is answerable for the work, not to blame for the outage.
- Sorting actions by kind shows which question the list left out. The reference run's list had no mitigate action of its own.
- Adding cust1 to the pre-check and post-check is detection; adding it to the rollback trigger is mitigation. One pull request can do both, and they remain two actions.
- A merge is not proof. The checks file is read at the next deploy, and a wrong probe name would merge just as well.
- You rehearsed CHG-1014 against the new checks. The post-check failed from cust1 and the tool put main back in about five seconds, where the original outage lasted 2 minutes 10 seconds.
- Close an action with both halves of the evidence linked: the merged change, and the failing run of the old change.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Action | a tracked issue with an owner, a due date, a kind, a link to its postmortem and an end you can check | An action is an issue, not a sentence |
| Kind | the label that says which question an action answers: mitigate, prevent, detect or process | An action is an issue, not a sentence |
| Done when | the last sentence of an action's body, which makes closing it a fact and not an opinion | An action is an issue, not a sentence |
| Pre-check and post-check | probes of the shop before a change is applied and 5 seconds after it | Part 3 — Rehearse CHG-1014 against the new checks |
| Rollback trigger | probes watched for 60 seconds after a deploy; too much loss puts the old configuration back | Part 3 — Rehearse CHG-1014 against the new checks |
| Rehearsal | running an old change again, on purpose, to see the new checks fail on it | A rehearsal: proof that a check checks something |
| Protected branch | a branch that refuses a direct push, so a change goes in by a pull request | Part 2 — The detect action, done by a pull request |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check pm-review-actions
```

## Security lens

- The token in `/root/.config/gitea/token` can write issues and repositories as `you`. The commands read it into `$T` instead of typing it, so it stays out of your shell history; it still travels in clear HTTP on the ops LAN here, which is why a real tracker is reached only over encrypted HTTP.
- A protected `main` is what makes a change to the checks reviewable. The checks decide what every later change is judged by: whoever can edit them without review can make any change pass.
- `netops-deploy` holds the routers' deploy token (a lab-only test value in the script). Anyone who can run the tool on ctl can put any commit on a router; a rehearsal is a real deploy of an old fault, and belongs to the people trusted to deploy.
- An action closed without evidence is a quiet security gap too: the tracker says the check exists, and the next change is trusted to it. Link the pull request and the failing run before closing.

## Further consideration

1. The rehearsal ran on the production network and cut cust1 off for five seconds. What would a staging copy of edge1, isp1 and cust1 need for the same proof without any customer noticing?
2. The prevent action, a check that refuses routes to prefixes Copperleaf doesn't own, would have stopped CHG-1014 before it merged. If it had existed, would the detect and mitigate actions still be worth their cost? What kind of change would only they catch?
3. pm-check accepts three actions of two kinds. Should a tracker refuse a postmortem's action list that leaves out one of the four kinds, or is it enough that a reviewer asks?
4. The checks probe from two customers, one per ISP. What happens to the checks when Copperleaf adds a third ISP, and how would you keep the probe lists from falling behind the network again?

## Reference

- [Gitea API, Create an issue](https://docs.gitea.com/api/operations/issue-create-issue): `title`, `body`, `labels` as label ids, `assignees`, `due_date` (date-time; only the date is kept) (Concepts, Part 1)
- [Gitea API, List a repository's issues](https://docs.gitea.com/api/operations/issue-list-issues): `type`, `state`, `labels` as comma-separated label names, `limit` (Part 1)
- [Gitea API, Get all of a repository's labels](https://docs.gitea.com/api/operations/issue-list-labels): each label's `id` and `name` (Part 1)
- [Gitea API, Create a pull request](https://docs.gitea.com/api/operations/repo-create-pull-request): `head`, `base`, `title`, `body` (Part 2)
- [Gitea API, Merge a pull request](https://docs.gitea.com/api/operations/repo-merge-pull-request): the merge styles (Part 2)
- [Gitea docs, API usage](https://docs.gitea.com/development/api-usage): `Authorization: token …` (Parts 1–2)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): push disabled means a pull request is required (Part 2)
- [curl man page](https://curl.se/docs/manpage.html): `-s`, `-S`, `-H`, `-X`, `-d` (Parts 1–2)
- [jq manual](https://jqlang.org/manual/): `-n`, `--arg`, `--argjson`, `-r` (Parts 1–2)
- `date --help` on ctl (GNU coreutils): `-u`, `-d` (Part 1)
- [git-switch](https://git-scm.com/docs/git-switch), [git-commit](https://git-scm.com/docs/git-commit), [git-push](https://git-scm.com/docs/git-push), [git-log](https://git-scm.com/docs/git-log): `-c`; `-a`, `-m`; `-u`; `%h`, `%s` (Parts 2–3)
- `tools/netops-deploy.py` in `netops/network` (the lab's `review/configs/git.sh`, `EOF_DEPLOY_PY`): pre-check, apply, post-check, trigger, rollback, `--rehearse` (Part 3)
- [PagerDuty postmortem guide, step by step](https://docs.pagerduty.com/ops-guides/postmortem-best-practices/step-by-step) and [Google SRE workbook, ch. 10](https://sre.google/workbook/postmortem-culture/): the four questions, owners, tracking, closing with evidence, as taught in `pm-reading-actions`; the workbook's bad example (no owners, one tracking bug) and its warning on rewarding writing but not closing (Concepts, Part 1)
- [Google SRE book, ch. 15, Postmortem Culture](https://sre.google/sre-book/postmortem-culture/): the Wheel of Misfortune, reenacting a previous postmortem (Introduction, Concepts)
