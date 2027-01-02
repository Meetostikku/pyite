# Review a colleague's pull request, merge two ways, watch it land

## Introduction

**What this lab is about.** `gitops-primer` told the story of GitOps, and `gitops-repo-push` put the router repository
on Gitea with a locked `main`. A locked `main` only helps if the review behind each approval is real. A review is a
second person reading the diff before it reaches the network, and asking for a change when something is wrong. This
lab is that review, done for real, followed by two merges that leave different shapes in the history.

**Where it came from.** Reading a colleague's work before it ships is much older than forges. In 1976 M. E. Fagan published "Design and code inspections to reduce errors in program development" in the journal of International Business Machines (IBM), the IBM Systems Journal, volume 15, issue 3 ([Fagan, 1976](https://doi.org/10.1147/sj.153.0182)). The formal review method in it is known as the Fagan inspection, and Wikipedia's article on it cites that paper first ([Wikipedia, Fagan inspection](https://en.wikipedia.org/wiki/Fagan_inspection)). A Gitea review is a lighter, written form of the same idea.

**Where this lab fits.** This is the second hands-on lab of the GitOps module. It continues from `gitops-repo-push`,
puts into practice what `gitops-reading-review` described, and leads on to `gitops-repo-hooks`, where tools check a
change before any person reads it.

## Before you start

- `gitops-repo-push`: the repository on Gitea, the protected `main`, your pull request from `r1-customer`.
- `gitops-reading-review`: reading a diff, and the history each merge style leaves. This lab does both for real.

You also need to know that a Border Gateway Protocol (BGP) neighbor is another router that a router exchanges routes with, and that Git names a commit by its hash.

## Scenario

alex approved your pull request, so it can be merged; then r1 starts announcing `10.1.1.0/24` without anyone logging in to it. alex has also opened a pull request of his own: r2 should announce the new office local area network (LAN) `10.2.2.0/24`. You merge yours, review his line by line, ask for a fix, and merge the fixed version a different way, then compare what the two merges left in the history.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation, the repository in `/root/routers`, your token in `~/.config/gitea/token` | `eth1` `192.168.0.10/24` |
| `git` | Gitea on `http://git:3000/`, and alex-bot, the program that plays alex | `eth1` `192.168.0.20/24` |
| `r1` | FRRouting (FRR) 10.4, autonomous system (AS) 65001, loopback `10.255.0.1/32` | `eth1` `192.168.0.1/24`, `eth2` `10.0.1.0/31` |
| `r2` | FRR 10.4, AS65002, loopback `10.255.0.2/32` | `eth1` `192.168.0.2/24`, `eth2` `10.0.1.1/31` |

Both routers run a GitOps agent that applies their file from `main` every 10 seconds, and BGP between them carries what each announces.

## Concepts for this lab

### What a reviewer reads

A review is a second person reading the diff before it reaches the network. For a router change the questions are short and concrete:

- **Does the diff do what the description says?** The title says one thing; only the diff says what will happen.
- **Is the data consistent?** Here every change to `hosts/` must come with the matching change to the rendered `frr.conf`, because the agents apply the rendered file, not the data.
- **What else does it touch?** A change to one router's file should not move another router's lines.

In Gitea a review is written down: another person reads the change before it runs, and the forge keeps a record of what was asked and answered. That record is what this lab's Security lens uses to ask who approved what.

`git diff main...alex/r2-office` (three dots) shows what the branch changed since it left `main`: Git compares the branch with the commit where the two last met, the **merge base**, so changes merged to `main` meanwhile don't show up as if the branch removed them (git-diff(1)). Gitea's **Files changed** tab shows the same diff.

### Reviews in Gitea

A review has one of three outcomes: **Approve**, **Request changes**, or **Comment** (an opinion that neither blocks nor allows). It may carry comments on single lines of the diff.

A review by someone with write access counts as **official**: it counts towards `required_approvals`, and with `block_on_rejected_reviews` an official request for changes blocks the merge (Gitea docs, Protected branches).

Gitea's application programming interface (API), served over the Hypertext Transfer Protocol (HTTP) like everything else on port 3000, takes a review as one request: `POST /repos/{owner}/{repo}/pulls/{index}/reviews` with `event` set to `APPROVED`, `REQUEST_CHANGES` or `COMMENT`, and `comments`, each with a `path` and a `new_position`, the line number in the new version of the file (Gitea API, Create a review).

When the author pushes a new commit, Gitea marks every earlier review **stale**: it was about content that is no longer the pull request. `dismiss_stale_approvals` also dismisses the earlier *approvals*, so they stop counting: it "removes existing approvals whenever new commits that change the pull request content are pushed" (Gitea docs, Protected branches).

A request for changes is not dismissed. It stays official and keeps blocking the merge until that reviewer reviews again (measured on this lab's Gitea: merging with a stale request for changes is refused with `There are requested changes`). The author answers a request for changes with commits; the reviewer closes it with a new review.

### Two ways to merge

Gitea's merge endpoint takes `Do`: `merge`, `rebase`, `rebase-merge`, `squash`, `fast-forward-only` or `manually-merged` (Gitea API, Merge a pull request). This lab uses two:

| `Do` | What lands on `main` | What it keeps |
|---|---|---|
| `merge` | a **merge commit** with two parents: `main`'s last commit and the branch's last commit | every commit of the branch, as its author made them |
| `squash` | one new commit with one parent, holding the branch's whole diff | one commit per pull request; the branch's own commits stay only in the pull request |

`gitops-reading-review` draws all five shapes. With `"delete_branch_after_merge": true` Gitea deletes the branch once it is merged; the pull request keeps its commits under `refs/pull/<number>/head`.

## Part 1 — Merge yours, watch it land

### The idea

Your pull request has an approval. Merging it moves `main`, and the merge is all you do: within 10 seconds r1's agent sees a new `r1/frr.conf`, applies the difference, and r1's BGP tells r2.

```show
title: "From a merge to r2's routing table"
text: Step through Task 1 after you send the merge.
simplifies: "Each HTTP exchange is one dot, and the BGP UPDATE is the only BGP message drawn; the agent polls every 10 seconds, so its step can come up to 10 seconds after the merge."
simulate:
  - caption: "ctl asks Gitea to merge pull request 1 with a merge commit. Gitea checks the rule (one approval, no change requested) and moves main."
    send: [{path: [ctl, sw1, git], label: "POST /pulls/1/merge", color: "#e8590c"}, {path: [git, sw1, ctl], label: "200 merged", color: "#2b8a3e", at: 0.9}]
  - caption: "On its next poll r1's agent gets a different r1/frr.conf from main."
    send: [{path: [r1, sw1, git], label: "GET r1/frr.conf", color: "#1c7ed6"}, {path: [git, sw1, r1], label: "+ 10.1.1.0/24", color: "#2b8a3e", at: 0.9}]
  - caption: "frr-reload.py adds the two lines that differ: the blackhole route and the network statement. BGP now has the prefix to announce."
  - caption: "r1 sends r2 a BGP UPDATE for 10.1.1.0/24 with AS_PATH 65001. r2 installs it."
    send: [{from: r1, to: r2, label: "UPDATE 10.1.1.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 10.1.1.0/24, AS_PATH: "65001", NEXT_HOP: 10.0.1.0}}]
```

```show
title: "Live: the UPDATE r1 sends when its agent applies main"
text: "Start this card, then merge (Task 1). Within about 10 seconds of the merge, an UPDATE crosses r1–r2."
live:
  link: r1:eth2
  filter: BGP
  match: UPDATE
```

**Predict.** Nobody runs a command on r1 in this task. Which program changes r1's configuration, and how does it know to?

**Task 1.** Check alex's approval, merge your pull request with a merge commit, and bring your `main` up to date:

```bash on:ctl
cd /root/routers
T=$(cat ~/.config/gitea/token); A=http://git:3000/api/v1/repos/netops/routers
curl -sS -H "Authorization: token $T" "$A/pulls/1/reviews" | jq -c '.[] | {user: .user.login, state, body}'
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" \
  -X POST "$A/pulls/1/merge" -d '{"Do": "merge", "delete_branch_after_merge": true}' -w '%{http_code}\n'
git switch main && git pull --ff-only
```

| Part | What it does |
|---|---|
| `/pulls/1/reviews` | every review of pull request 1, with who wrote it and its `state` (Gitea API, List reviews) |
| `"Do": "merge"` | a merge commit (table above) |
| `-w '%{http_code}\n'` | curl prints the HTTP status after the body: 200 is merged |
| `git pull --ff-only` | fetch and move your `main` only if it can simply move forward; it refuses to make a merge of its own |

### What happened

```text
{"user":"alex","state":"APPROVED","body":"Read the diff, and tools/render.py --check passes on it. Looks right to me."}
200
```

Had alex not approved yet, Gitea would have answered 405 with `{"message":"Does not have enough approvals"}` and left `main` alone. Run *What r1's agent did* and *BGP routes on r2* from **Tests**:

```text
2026-12-19 02:26:42 applied r1/frr.conf from main@0757da0b16
```

```text
     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.1.1.0/24      10.0.1.0                 0             0 65001 i
```

The Predict: r1's own agent. It doesn't know about merges at all; it only noticed that `main`'s file differs from what it applied, which is all a pull-based agent needs. `0757da0` is your commit: the merge commit itself changed no file of its own, so it isn't the last commit to touch `r1/frr.conf`.

```quiz
question: "The merge went through at 10:00:00. When is r2 sure to have 10.1.1.0/24?"
choices:
  - text: "Within about 10 seconds plus the reload: the agent polls every 10 seconds, then FRR sends the UPDATE"
    correct: true
    why: "The delay is the polling interval, not Gitea or BGP; a webhook or a shorter interval would shorten it."
  - text: "At once, because Gitea sends the new configuration to r1"
    why: "Nothing in this lab pushes to the routers: r1 fetches when its own timer says so."
  - text: "Only after someone runs frr-reload.py on r1"
    why: "The agent runs frr-reload.py itself whenever main's file differs from what it applied."
```

## Part 2 — Review alex's pull request

### The idea

alex's pull request is number 2, from his branch `alex/r2-office`. Read its description, then its diff, and see whether they say the same thing. A typo in a prefix is exactly what a router won't catch: `10.2.20.0/24` is a valid prefix, and r2 would announce it happily.

```show
title: "A review that asks for a change"
text: Step through Task 2 and alex's answer.
simplifies: "Each HTTP exchange is one message, and the TCP connections are left out; alex is alex-bot, which polls Gitea every 5 seconds. The diff is trimmed to its added lines."
scene:
  type: ladder
  parties: [{ctl: "you (sam, on ctl)"}, {git: "Gitea"}, {alex: "alex (alex-bot)"}]
  from: "gitops-repo-review, Gitea 28.5 (What happened, Part 2)"
simulate:
  - caption: "You read the pull request first: its title and description promise 10.2.2.0/24."
    send:
      - {from: ctl, to: git, label: "GET /pulls/2"}
      - from: git
        to: ctl
        label: "pull 2: title and body"
        at: 0.8
        pdu: {proto: HTTP reply (pull 2), title: "r2: advertise … LAN 10.2.2.0/24", body: "The office behind r2 gets 10.2.2.0/24."}
  - caption: "git fetch brings alex's branch, and git diff main...origin/alex/r2-office shows what it adds: 10.2.20.0/24, in the data and the rendered file alike."
    send:
      - {from: ctl, to: git, label: git fetch origin}
      - from: git
        to: ctl
        label: "alex/r2-office: +  - 10.2.20.0/24"
        at: 0.8
        pdu: {proto: git diff (trimmed), hosts/r2.yaml: "+  - 10.2.20.0/24", r2/frr.conf: "+  network 10.2.20.0/24"}
    mark: {ctl: {text: "10.2.2 or 10.2.20?", tone: warn}}
  - caption: "You send one review: REQUEST_CHANGES, with a comment on line 16 of hosts/r2.yaml. Gitea stores it, and the merge is now blocked."
    send:
      - from: ctl
        to: git
        label: "POST /pulls/2/reviews"
        pdu: {proto: HTTP POST (review), event: REQUEST_CHANGES, path: hosts/r2.yaml, new_position: "16", body: "10.2.20.0/24 or 10.2.2.0/24?"}
        new: [event]
      - {from: git, to: ctl, label: "stored: changes requested, 1 comment", at: 0.8}
    mark: {ctl: null, git: {text: merge blocked, tone: bad}}
  - caption: "alex-bot finds the review on its next poll, answers \"Good catch, thanks: it is 10.2.2.0/24. Fixed in the new commit.\" and pushes a second commit to his branch, which is the pull request."
    send:
      - {from: alex, to: git, label: comment + push the fix}
    mark: {alex: {text: fixed 10.2.2.0/24, tone: ok}}
  - caption: "List the reviews again: yours shows stale true, dismissed false. It was about the first commit, and it still blocks the merge until you review the new one."
    send:
      - {from: ctl, to: git, label: "GET /pulls/2/reviews"}
      - {from: git, to: ctl, label: "sam: out of date (stale), still counts", at: 0.8}
    mark: {git: {text: still blocked, tone: warn}}
```

**Predict.** The rendered `r2/frr.conf` in his diff agrees with `hosts/r2.yaml`. So would the render check have caught this mistake?

**Task 2.** Read alex's pull request, then request changes with a comment on the line that is wrong:

```bash on:ctl
curl -sS -H "Authorization: token $T" "$A/pulls/2" | jq -r '.title, .body'
git fetch origin
git diff main...origin/alex/r2-office
git show origin/alex/r2-office:hosts/r2.yaml | grep -n "10.2"
```

The last command gives the line number of the prefix in alex's version of `hosts/r2.yaml`: put it in `new_position` (here it is 16).

```bash on:ctl
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$A/pulls/2/reviews" \
  -d '{"event": "REQUEST_CHANGES",
       "body": "The description says 10.2.2.0/24; the diff adds 10.2.20.0/24.",
       "comments": [{"path": "hosts/r2.yaml", "new_position": 16, "body": "10.2.20.0/24 or 10.2.2.0/24?"}]}' \
  | jq '{state, comments_count}'
```

In the web pages the same review is **Files changed**, the **+** beside the line, then **Review → Request changes**.

### What happened

```text
r2: advertise the new office LAN 10.2.2.0/24
The office behind r2 gets 10.2.2.0/24. This adds it to r2's originate list, so r2 routes it to a blackhole and announces it to r1 in BGP. Rendered with tools/render.py.
```

```text
-originate: []
+originate:
+  - 10.2.20.0/24
...
+ip route 10.2.20.0/24 blackhole
+  network 10.2.20.0/24
```

```json
{"state": "REQUEST_CHANGES", "comments_count": 1}
```

The Predict: no. The render check only proves that the rendered file matches the data. Both carry the same wrong prefix, consistently. Only a person comparing the diff with the intent could see it, which is the reason a review exists.

A few seconds later alex comments "Good catch, thanks: it is 10.2.2.0/24. Fixed in the new commit." and his branch has a second commit. List the reviews again: yours now shows `"stale": true` and `"dismissed": false`. It was about the first commit, and it still blocks the merge until you review the new one, which is Task 3.

```quiz
question: "alex pushed his fix. What has Gitea done with your request for changes?"
choices:
  - text: "Marked it stale, since it was about the first commit, and kept it blocking the merge until you review again"
    correct: true
    why: "dismiss_stale_approvals dismisses approvals only. A request for changes stands until its reviewer approves or dismisses it, which is what Task 3 does."
  - text: "Dismissed it, like an approval, so the pull request can be merged"
    why: "Only approvals are dismissed. Measured: the review shows dismissed false, and a merge is refused with There are requested changes."
  - text: "Nothing: alex only answered with a comment"
    why: "The comment changes nothing, but the new commit marks every earlier review stale."
```

## Part 3 — Approve the fix, squash it

### The idea

Read the new commit, approve it, and merge with `squash`. Your approval becomes your current review in place of your request for changes, which is what lets the merge through. alex's two commits (the typo and its fix) become one commit on `main`, so the history shows the change he meant, not how it got there. Then compare the shape with your merge commit.

```show
title: "Two merges, two shapes on main"
text: Step through what each merge style writes on main.
simplifies: "Short hashes and shortened messages. alex's two commits on his branch are left off: they are not on main, and refs/pull/2/head keeps them."
scene:
  type: tree
  layout: graph
  rows: [main, r1-customer]
  pins: {main: info, r1-customer: ok}
  from: "gitops-repo-review, git log --graph --oneline -6 (What happened, Part 3)"
  nodes:
    - {id: 9f2df30, row: main, label: BGP password out of Git}
    - {id: c01bb3a, row: main, parents: [9f2df30], label: README}
    - {id: 0757da0, row: r1-customer, parents: [c01bb3a], label: "r1: 10.1.1.0/24"}
    - {id: 1499c40, row: main, parents: [c01bb3a, 0757da0], label: "Merge #1", hidden: true}
    - {id: 6834004, row: main, parents: [1499c40], label: "r2: 10.2.2.0/24 (#2)", hidden: true}
start: {pins: {main: c01bb3a, r1-customer: 0757da0}}
simulate:
  - caption: "Before Task 1: main ends at c01bb3a. Your branch r1-customer has one commit, 0757da0, whose parent is c01bb3a."
  - caption: "Do merge: Gitea writes 1499c40 with two parents, c01bb3a and 0757da0, and deletes the branch. Your commit is now part of main's history, unchanged."
    add: [1499c40]
    pins: {main: 1499c40, r1-customer: null}
    mark: {1499c40: {text: 2 parents, tone: ok}, 0757da0: {text: same hash, tone: ok}}
  - caption: "Do squash on alex's pull request: Gitea writes the combined diff of his two commits as one new commit, 6834004, with one parent and (#2) in its title."
    add: [6834004]
    pins: {main: 6834004}
    mark: {0757da0: null, 6834004: {text: 1 parent, tone: info}}
  - caption: "main's history: a loop for #1, a straight line for #2. The commit with the typo appears nowhere on main."
    mark: {1499c40: {text: "loop: #1", tone: ok}, 6834004: {text: "straight: #2", tone: info}}
```

**Predict.** After both merges, `git log --graph` on `main`: where will alex's commit "r2: advertise the new office LAN" with the typo appear?

**Task 3.** Check the fix, approve, squash-merge and update `main`; then look at the history:

```bash on:ctl
git fetch origin
git diff main...origin/alex/r2-office | grep "10.2"
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" -X POST "$A/pulls/2/reviews" \
  -d '{"event": "APPROVED", "body": "10.2.2.0/24 now, in the data and the rendered file. Thanks."}' | jq -r .state
curl -sS -H "Authorization: token $T" -H "Content-Type: application/json" \
  -X POST "$A/pulls/2/merge" -d '{"Do": "squash", "delete_branch_after_merge": true}' -w '%{http_code}\n'
git pull --ff-only
git log --graph --oneline -6
```

### What happened

```text
* 6834004 r2: advertise the new office LAN 10.2.2.0/24 (#2)
*   1499c40 Merge pull request 'r1: announce the customer prefix 10.1.1.0/24' (#1) from r1-customer into main
|\
| * 0757da0 r1: announce the customer prefix 10.1.1.0/24
|/
* c01bb3a README: how a change reaches the routers
* 9f2df30 Keep the BGP password on the routers, not in Git
```

Your hashes differ from these: the commits were made at your own time.

Two shapes side by side. Your pull request is a loop: the merge commit `1499c40` has two parents, and your own commit `0757da0` is in `main`'s history as you made it. alex's is one straight commit, `6834004`, titled after the pull request with `(#2)`; it has one parent. The Predict: the commit with the typo appears nowhere on `main`. It survives only in pull request 2, under `refs/pull/2/head`.

Run *BGP routes on r1* from **Tests**: `10.2.2.0/24` is there from AS65002, and `10.2.20.0/24` never existed outside the branch.

| | Merge commit | Squash |
|---|---|---|
| `git log --first-parent main` | one line per pull request | one line per pull request |
| the author's own commits on `main` | yes | no |
| undo the whole pull request | `git revert -m 1 <merge>` | `git revert <commit>` |

```quiz
question: "Six months from now, someone wants to know why r2 announces 10.2.2.0/24. What does the squash commit give them?"
choices:
  - text: "One commit with the whole change and the pull request number, so they can open #2 for the discussion and the review"
    correct: true
    why: "The squash keeps the result on main and the story in the pull request; the (#2) in the message links the two."
  - text: "Nothing: squashing deletes the history"
    why: "It replaces the branch's commits with one on main; the change, its author and the link to the pull request are all there."
  - text: "Both of alex's commits, side by side on main"
    why: "A squash puts one commit on main; the typo commit and its fix stay only in the pull request."
```

## Summary

- A review of a router change asks three things: does the diff do what the description says, does the rendered file match the data, and what else does it touch.
- You found a typo that every tool accepts. The render check proves only that data and file agree, so only a person comparing the diff with the intent could see the wrong prefix.
- You merged your own approved pull request, and r1's agent did the rest: it noticed that the file on main differed from what it had applied, and r2 learned the prefix over BGP.
- A new commit makes earlier reviews stale. An earlier approval stops counting, but a request for changes keeps blocking the merge until that reviewer reviews again.
- A merge commit has two parents and keeps the author's commits on main. A squash writes one commit with one parent, and the branch's own commits stay only in the pull request.
- After alex's fix was squashed, the commit with the typo appears nowhere on main, but anyone with read access can still find it through the pull request.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Merge base | the commit where a branch and main last met; the three-dot diff compares against it | What a reviewer reads |
| Request changes | a review outcome that asks for a fix and, with the rule set, blocks the merge | Reviews in Gitea |
| Official review | a review by someone with write access, which counts towards the required approvals | Reviews in Gitea |
| Stale review | a review of content that is no longer what the pull request holds | Reviews in Gitea |
| Dismissed approval | an earlier approval that no longer counts, because the content changed | Reviews in Gitea |
| Merge commit | a commit with two parents: main's last commit and the branch's last commit | Two ways to merge |
| Squash | one new commit with one parent, holding the branch's whole diff | Two ways to merge |
| Render check | the test that each rendered file matches its data; it says nothing about intent | Part 2 — Review alex's pull request |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check gitops-repo-review
```

## Security lens

- An approval is only as good as the reading behind it. alex-bot approves when the render check passes, which proves consistency, not intent: Part 2's typo would have passed. A bot's approval should never count as the human one.
- Whoever can approve and merge can change the routers. Watch who does: `curl …/pulls?state=closed` lists each pull request with `merged_by`, and `git log --format='%h %an %cn %s' main` shows authors and committers.
- `delete_branch_after_merge` leaves `refs/pull/<n>/head` behind: anything ever pushed to a pull request stays readable by anyone with read access. That matters in `gitops-repo-secrets`.

## Further consideration

1. Your pull request touched only r1's files, alex's only r2's. What should a reviewer ask of a pull request that changes the template, which every router's file comes from?
2. When would you choose `rebase` (each commit replayed on `main`, no merge commit) over both styles used here, and what does it cost if a pull request's commits don't each work on their own?

## Reference

- M. E. Fagan, ["Design and code inspections to reduce errors in program development"](https://doi.org/10.1147/sj.153.0182), IBM Systems Journal 15(3), 1976 (Introduction)
- [Wikipedia, Fagan inspection](https://en.wikipedia.org/wiki/Fagan_inspection): the method's name, with Fagan's 1976 paper as its first reference (Introduction)
- [Gitea docs, Pull Request](https://docs.gitea.com/usage/issues-prs/pull-request/): reviews, requesting changes, new commits updating the pull request (Concepts, Part 2)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): official reviews, required approvals, dismissing stale approvals, blocking on rejected reviews (Concepts, Parts 2–3)
- [Gitea API, Create a review](https://docs.gitea.com/api/operations/repo-create-pull-review/): `event`, `comments`, `path`, `new_position` (Part 2)
- [Gitea API, List reviews](https://docs.gitea.com/api/operations/repo-list-pull-reviews/): `state`, `stale`, `dismissed` (Parts 1–2)
- [Gitea API, Merge a pull request](https://docs.gitea.com/api/operations/repo-merge-pull-request/): `Do` and its values, `delete_branch_after_merge` (Concepts, Parts 1, 3)
- [Gitea API, Get a pull request](https://docs.gitea.com/api/operations/repo-get-pull-request/) and [Add a comment](https://docs.gitea.com/api/operations/issue-create-comment/): title, body, `merged_by`; alex's comment (Part 2, Security lens)
- [git-diff(1)](https://git-scm.com/docs/git-diff): `A...B` against the merge base (Concepts, Part 2)
- [git-pull(1)](https://git-scm.com/docs/git-pull): `--ff-only` (Part 1)
- [git-log(1)](https://git-scm.com/docs/git-log): `--graph`, `--first-parent` (Part 3)
- [git-revert(1)](https://git-scm.com/docs/git-revert): `-m` for a merge commit (Part 3)
- [FRR docs, BGP](https://docs.frrouting.org/en/latest/bgp.html): `show bgp ipv4 unicast`, `network` (Parts 1, 3)
- [RFC 4271 §4.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3): the UPDATE message, its path attributes and NLRI (Part 1)
- [FRR docs, frr-reload.py](https://docs.frrouting.org/en/latest/frr-reload.html): only the difference is applied (Part 1)
