# Roll back through the pipeline: revert, and let it apply

## Introduction

**The pipeline so far.** `cicd-primer` tells the story of continuous integration (CI), and the labs before
this one built it: every pull request is linted and dry-run, and `cicd-pipe-deploy` puts each merged change on
staging, checks it there, and on prod after an approval.

**What this lab is about: the way back.** A pipeline proves what its checks test, and nothing more, so sooner
or later a change passes every check and still breaks something. Then the change has to be undone, fast and
without losing track of what the routers run. This lab undoes it the way everything else moves: a
`git revert`, a new commit that applies the opposite of the bad one, merged and deployed through the same
pipeline and the same approval. Concepts explains why a revert, rather than a fix typed on the router, and
where Git's own advice on reverting a merge came from.

**Where this lab fits.** This is the fourth lab of the series *A pipeline from pull request to production* in
the module on pipelines for network changes (`auto-cicd`). It starts from the pipeline `cicd-pipe-deploy`
finished, and ends by turning the incident into a new check. `cicd-pipe-policy` then adds a stage for the
security team's rules.

## Before you start

- `cicd-pipe-deploy`: the staging and prod stages, the protected `prod` branch and promotions. Next lab starts each lab of this series from the reference state: it redeploys the topology and applies the earlier labs' solutions, so your own branches, pull requests and files from the earlier labs are replaced by the reference ones.
- `gitops-repo-review`: merge commits and reviews.
- `bgp-ebgp`: a Border Gateway Protocol (BGP) session, and prefix lists on a neighbor, which choose the prefixes a router announces to it.

## Scenario

The customer prefix is live on prod. alex has opened a follow-up: r1 should announce only customer space to r2, not everything it has. It passes lint, validate and staging's post-checks, you approve it, and it goes to prod.

Then the monitoring team calls: they can no longer reach p1's loopback from p2. Nobody wants to log in to p1 and fix it by hand: the next deploy would overwrite the fix, and Git would no longer say what prod runs. You roll back the way everything else moves: through the pipeline.

| Node | Role | Address |
|---|---|---|
| `ctl` | your workstation | `192.168.0.10` |
| `git` | Gitea 28.5 with Actions; alex-bot | `192.168.0.20` |
| `runner` | the runner, label `pyite` | `192.168.0.30` |
| `s1`, `s2` | staging, FRRouting (FRR) 10.4, loopbacks `10.255.1.1`, `10.255.1.2` | `192.168.0.11`, `.12` |
| `p1`, `p2` | prod, FRR 10.4, loopbacks `10.255.0.1`, `10.255.0.2` | `192.168.0.1`, `.2` |

## Concepts for this lab

### Green means "the checks passed", not "it works"

A pipeline proves what its checks test, and nothing more. The post-check here asks two questions: is every BGP session `Established`, and did every prefix the peer should announce arrive? A change can keep both true and still break something nobody asked about. Each incident shows a question the pipeline should have been asking, and the useful answer to one is a new check, so that the same mistake stops at staging next time.

### Revert: undo by adding a commit

`git revert C` makes a **new** commit that applies the opposite of C's changes, and writes `This reverts commit <C's id>.` into its message (git docs, git-revert). Nothing is removed from the history. So the branch only moves forward, and protected branches, which forbid force pushes, accept it like any other change. The history keeps both the mistake and its undo, with who did each and why.

A **merge commit** has two parents, so `git revert` must be told which side was the main line: `-m 1` means "undo what this merge brought in, compared with its first parent", the branch it was merged into. The revert of a merge has one catch the docs spell out: Git then considers that branch's commits already merged, so merging the same branch again later brings nothing back; you would revert the revert instead.

Git's own guide to that catch, by Linus Torvalds and Junio C Hamano, explains that a revert undoes the data, "but no, it doesn't undo history" ([Git how-to, 2008](https://github.com/git/git/blob/master/Documentation/howto/revert-a-faulty-merge.adoc)). Git decides what to merge by looking at history, and there the branch is still merged.

The same guide is candid about the price. From a workflow angle, it says, reverting a merge is "something that you generally should try to avoid": it is one large commit that undoes many small ones, which makes a later hunt for the real fault harder. Where possible, find the faulty commit inside the branch and revert or fix only that.

So why revert the whole merge here? alex's branch holds a single change, and prod is broken now. The guide allows for that case too: sometimes "I really need to undo _all_ of the merge".

<details class="deeper"><summary>Going deeper: where Git's guide to a reverted merge came from</summary>

**The guide to reverting a faulty merge.** The catch with a reverted merge has surprised people before you. Git's own guide to it is a mailing-list answer from December 2008 by Linus Torvalds, Git's creator, and Junio C Hamano. A user had reverted a faulty merge, his developers had fixed their branch, and the second merge brought only the fixes ([Git how-to, 2008](https://github.com/git/git/blob/master/Documentation/howto/revert-a-faulty-merge.adoc)).

</details>

### Roll back forward, through the same gates

The pipeline doesn't care whether a commit adds a feature or takes one away. A revert merged to `main` is deployed to staging and post-checked; promoted to `prod` it is deployed to prod, after the same approval. That is slower than an engineer typing on p1, and it is the point: the routers, `main` and `prod` keep agreeing, and every change, including the fix, has a run, a log and a reviewer.

Google's Site Reliability Engineering book names the three practices that matter here: "progressive rollouts", "Quickly and accurately detecting problems", and "Rolling back changes safely when problems arise". Automating them, it says, avoids "the normal problems of fatigue, familiarity/contempt, and inattention to highly repetitive tasks" ([Google, Site Reliability Engineering](https://sre.google/sre-book/introduction/)). A rollback is where those problems bite, since it is often typed by a tired person under pressure. Here it takes the same path, and the same few commands, as any other change.

This way of rolling back has one blind spot: it needs the runner to reach the router. A change that cuts off the management path also cuts off its own undo. NETCONF, the Network Configuration Protocol, has a mechanism on the device itself, the confirmed commit: unless a second commit confirms the change in time, "by default 600 seconds = 10 minutes", the device reverts by itself ([Request for Comments (RFC) 6241 §8.4.1](https://www.rfc-editor.org/rfc/rfc6241.html#section-8.4.1)).

The routers' deploy interface in this lab has nothing like it. Here the management network is separate from the links that BGP changes touch, which makes that accident less likely.

## Part 1 — A change that passes every check

### The idea

alex's pull request comes from his branch `alex/r1-export`. It adds `export:` to r1 in `network.yaml`, the list of prefixes r1 should announce, and the template turns it into a prefix list on r1's neighbor:

```text
ip prefix-list to-peer seq 5 permit 10.1.1.0/24
 neighbor 10.0.2.1 prefix-list to-peer out
```

**Predict.** r1's loopback, `10.255.0.1/32`, isn't in the prefix list. Will the staging post-check notice?

**Task 1.** Review alex's pull request, approve it, merge it, then promote `main` to `prod`:

```bash on:ctl
pr list
pr checks 9
T=$(cat ~/.config/gitea/token)
curl -sS -o /dev/null -w '%{http_code}\n' -H "Authorization: token $T" -H "Content-Type: application/json" \
  -X POST http://git:3000/api/v1/repos/netops/routers/pulls/9/reviews -d '{"event": "APPROVED", "body": "OK"}'
pr merge 9
sleep 40; pr runs 1
pr promote
pr merge 10 fast-forward-only
```

Every start of this lab is the same reference state, so the numbers in its commands are the ones you get: alex's pull request is #9. `pr list` shows it, and `pr open` and `pr promote` print the number of each new one: merge that number.

Read the diff on [Gitea](web:git:3000) first (**Pull requests**, alex's). `POST …/pulls/9/reviews` with `"event": "APPROVED"` is the Approve button as an application programming interface (API) call (Gitea API, Create a review).

### What happened

Every check went green: lint, validate, the staging post-check, and after the promotion the prod post-check. *BGP routes on p2* in **Tests** still shows `10.1.1.0/24`. Now run *Ping p1's loopback from p2's*:

```text
PING 10.255.0.1 (10.255.0.1) from 10.255.0.2 : 56(84) bytes of data.
--- 10.255.0.1 ping statistics ---
3 packets transmitted, 0 received, 100% packet loss, time 2080ms
```

The Predict: no. The session stays `Established`, and r2 originates nothing, so there is nothing missing on r1's side. p2 lost its route to `10.255.0.1/32`; the post-check never asks about that prefix.

```show
title: "What the checks saw, and what they missed"
text: Step through alex's change on prod.
simplifies: "BGP updates are drawn as one dot each."
tables:
  "p2's routes from p1":
    columns: [prefix, before, after alex's change]
    rows:
      - [10.1.1.0/24, bgp, bgp]
      - [10.255.0.1/32, bgp, bgp]
simulate:
  - caption: "The prod job applies p1's new configuration: a prefix list to-peer on the neighbor 10.0.2.1, outbound."
    send: [{path: [runner, sw1, p1], label: "POST /apply", color: "#e8590c"}]
  - caption: "p1 withdraws what the list doesn't permit. Only 10.1.1.0/24 is left in what it announces to p2."
    send: [{path: [p1, p2], label: "withdraw 10.255.0.1/32", color: "#c92a2a"}]
    tables: {"p2's routes from p1": {set: [[10.255.0.1/32, bgp, "— gone"]]}}
  - caption: "The post-check: session Established, and everything r1's peer should announce (nothing) has arrived. Green."
    send: [{path: [runner, sw1, p1], label: "GET /status", color: "#1c7ed6"}, {path: [runner, sw1, p2], label: "GET /status", color: "#1c7ed6", at: 0.5}]
  - caption: "A ping from p2's loopback to p1's has no route to follow. Nobody's check asked."
    send: [{path: [p2, p1], label: "ping 10.255.0.1", color: "#c92a2a", drop: true}]
```

```quiz
question: "Why not log in to p1 and remove the prefix list right now?"
choices:
  - text: "The next prod deploy renders prod's network.yaml again and puts the list back; and until then Git no longer says what p1 runs"
    correct: true
    why: "A hand fix lasts until the next deploy, and the record of what prod runs is wrong meanwhile. The fix has to be a commit."
  - text: "The deploy API would refuse the next deploy"
    why: "It would apply it happily, list included: frr-reload.py makes the router match the file."
  - text: "It is slower than a revert"
    why: "A hand fix is faster. The problem is that it doesn't last and leaves no record."
```

## Part 2 — Revert, and let the pipeline apply it

### The idea

Find alex's merge commit on `main`, revert it on a branch, and take the revert through the usual path.

```show
title: "Live: the revert reaches staging, then prod"
text: "Live: the runner's deploy traffic (port 8080) after Task 2. The revert's merge goes to s1 and s2 first; only after the approved promotion, to p1 and p2."
live:
  link: runner:eth1
  filter: tcp port 8080
```

```show
title: "The revert is a new commit; nothing is rewritten"
text: "main and prod around Task 2: alex's merge, the revert on its own branch, and the merge that takes the revert through the pipeline."
simplifies: "The ids are from a Dec 21 run of the series, whose solution gives the revert its own message; with --no-edit, Git's message starts Revert \"Merge pull request …\" instead."
scene:
  type: tree
  layout: graph
  rows: [main, alex/r1-export, revert-export]
  pins: {main: info, prod: warn}
  from: "cicd-pipe-rollback, git log --graph --oneline main prod (Dec 21 series run)"
  nodes:
    - {id: c6ce572, row: main, label: "Merge #7: customer"}
    - {id: 11115f2, row: alex/r1-export, parents: [c6ce572], label: "alex: export filter"}
    - {id: 676747d, row: main, parents: [c6ce572, 11115f2], label: "Merge #9"}
    - {id: 97d9dae, row: revert-export, parents: [676747d], label: "Revert the filter", hidden: true}
    - {id: 65e59fe, row: main, parents: [676747d, 97d9dae], label: "Merge #11", hidden: true}
start: {pins: {main: 676747d, prod: 676747d}}
simulate:
  - caption: "After Task 1, main and prod both point at alex's merge, #9. p2 has lost the route to p1's loopback."
    mark: {676747d: {text: "p2: no route to p1", tone: bad}}
  - caption: "git revert -m 1 makes one new commit on a branch: the exact opposite of what #9 brought in, measured against its first parent, c6ce572. 676747d itself stays in the history."
    add: [97d9dae]
  - caption: "The revert goes through a pull request like any change. Merging it moves main forward to 65e59fe, and the staging job deploys it."
    add: [65e59fe]
    pins: {main: 65e59fe}
    mark: {65e59fe: {text: "staging: success", tone: ok}}
  - caption: "The promotion is a fast-forward: prod moves to 65e59fe too. Its files equal those of c6ce572, and the history shows the change, the revert and who approved both."
    pins: {prod: 65e59fe}
    mark: {676747d: {text: "undone, still recorded", tone: muted}, 65e59fe: {text: "p1, p2: route back", tone: ok}}
```

**Predict.** After the revert is on `prod`, which commit will p1's `/status` report as applied: alex's merge, the revert, or the commit before alex's?

**Task 2.** Revert the merge with `-m 1`, open the pull request, merge it, then promote it:

```bash on:ctl
cd /root/routers && git switch main && git pull -q
git log --oneline --merges -3
M=$(git log --format=%H --merges -1 --grep 'alex/r1-export')
git switch -c revert-r1-export
git revert --no-edit -m 1 "$M"
git show --stat HEAD
pr open
pr merge 11
sleep 40; pr runs 1
pr promote
pr merge 12 fast-forward-only
sleep 30; pr runs 1
```

| Part | What it does |
|---|---|
| `--merges --grep 'alex/r1-export'` | the newest merge commit whose message names alex's branch |
| `-m 1` | undo the merge relative to its first parent, `main` before the merge (git docs) |
| `--no-edit` | keep the message Git writes, `Revert "…"` and `This reverts commit <id>, reversing changes made to <first parent>.` |

### What happened

```text
[revert-r1-export 6c0f9d2] Revert "Merge pull request 'r1: announce only customer space to r2' (#9) from alex/r1-export into main"
 Date: Sat Dec 19 16:28:57 2026 +0000
 2 files changed, 12 deletions(-)
```

Run *Ping p1's loopback from p2's* again:

```text
3 packets transmitted, 3 received, 0% packet loss, time 2070ms
```

The Predict: none of the three. A fast-forward promotion moves `prod` to the merge commit of your revert pull request, so *What prod applied* shows that commit, and its files equal those before alex's change.

alex-bot approved the promotion because staging was green on it, as for any change. On p1, `/var/log/netapply.log` has the whole story: the customer prefix, alex's change, the revert, each with its commit and the runner's address.

```quiz
question: "alex fixes his change on alex/r1-export (adding the loopback to export:) and opens a new pull request from the same branch. What will it contain?"
choices:
  - text: "Only the fix: Git considers his earlier commits merged, so the revert's undo isn't brought back"
    correct: true
    why: "After reverting a merge, a remerge brings only new commits. To bring the old ones back, revert the revert first (git docs, git-revert, and the how-to on reverting a faulty merge)."
  - text: "His whole change again, fix included"
    why: "Git sees his earlier commits as already in main's history; the revert undid their effect, not their merge."
  - text: "Nothing: Gitea refuses a branch that was reverted"
    why: "Gitea has no such rule; it shows what git merge would bring, which is only what is new."
```

## Part 3 — Turn the incident into a check

### The idea

The question nobody asked was "do the loopbacks still reach each other?". `deploy.py verify --ping` asks it: after the BGP checks, each router pings the other router's loopback from its own, through `GET /ping` on the deploy API, and the job fails on no reply. Add it to both stages.

```show
title: "With the new check, alex's change stops at staging"
text: Step through what the same change would do now.
simplifies: "Each HTTP exchange is one dot."
tables:
  "where alex's change gets":
    columns: [stage, result]
    rows: []
simulate:
  - caption: "lint and validate pass, as before: the configuration is valid."
    tables: {"where alex's change gets": {set: [["lint, validate", success]]}}
  - caption: "staging applies it to s1 and s2 and checks BGP: green."
    send: [{path: [runner, sw1, s1], label: "POST /apply", color: "#e8590c"}]
  - caption: "verify --ping asks s2 to ping s1's loopback from its own. No route, no reply: the staging job fails."
    send: [{path: [runner, sw1, s2], label: "GET /ping", color: "#1c7ed6"}, {path: [s2, s1], label: "ping 10.255.1.1", color: "#c92a2a", drop: true}]
    tables: {"where alex's change gets": {set: [[staging, failure]]}}
  - caption: "The promotion needs pipeline / staging (push) green on the commit: prod never sees it."
    tables: {"where alex's change gets": {set: [[prod, "not promoted"]]}}
```

```show
title: "alex's change again, with the ping check in place"
text: "A throwaway after Task 3: alex's change merged into main once more, with verify --ping in the staging job."
simplifies: "The run's four jobs and the promotion's one refusal; the staging job's log is cut to its result lines. One throwaway run."
scene:
  - type: lanes
    lanes: [{run: "run 31: main"}]
    slots: [lint, validate, staging, prod]
    from: "cicd-pipe-rollback throwaway: pr runs after the merge (Dec 21)"
  - {type: terminal, host: "root@ctl: /root/routers", prompt: "#", from: "cicd-pipe-rollback throwaway: pr log 107, pr merge 17 (Dec 21)"}
simulate:
  - caption: "lint and validate pass, as before: the configuration is valid."
    pins: {now: validate}
    mark: {run.lint: {text: success, tone: ok}, run.validate: {text: success, tone: ok}}
  - caption: "staging applies it to s1 and s2 and checks BGP: the sessions are up, nothing missing from the peer."
    pins: {now: staging}
    run:
      cmd: pr log 107
      out: |
        == s1 (http://192.168.0.11:8080): apply -> 200
        == s2 (http://192.168.0.12:8080): apply -> 200
        == s1: HTTP 200, sessions {'10.0.1.1': 'Established'}, missing from the peer: nothing
      hl: {"'Established'": ok}
  - caption: "Then the pings, each from a router's own loopback to the other's: no reply either way. The staging job fails; prod is skipped, as on every push to main."
    run:
      out: |
        == s1: ping from its loopback to s2's loopback 10.255.1.2: NO REPLY
        == s2: ping from its loopback to s1's loopback 10.255.1.1: NO REPLY
        ##[error]Process completed with exit code 1.
      hl: {"NO REPLY": bad}
    mark: {run.staging: {text: "job 107: failure", tone: bad}, run.prod: {text: skipped, tone: muted}}
  - caption: "The promotion needs pipeline / staging (push) green on its commit. It is red, so Gitea refuses the merge: prod never sees the change."
    run:
      cmd: pr merge 17 fast-forward-only
      out: "not yet: Not all required status checks successful"
      hl: {"Not all required status checks successful": warn}
```

**Predict.** Your workflow change itself goes through staging and prod. Will the prod run of it ping?

**Task 3.** In the workflow, change the two post-check steps to `deploy.py staging verify --ping` and `deploy.py prod verify --ping`, then take the change to prod:

```bash on:ctl
git switch main && git pull -q && git switch -c verify-ping
sed -i 's/deploy.py staging verify$/deploy.py staging verify --ping/; s/deploy.py prod verify$/deploy.py prod verify --ping/' .gitea/workflows/pipeline.yaml
git diff
git commit -am "pipeline: post-checks ping between the loopbacks"
pr open
pr merge 13
sleep 40; pr promote
pr merge 14 fast-forward-only
sleep 30; pr runs 1
```

### What happened

The prod job's log (`pr log` with its number) ends:

```text
== p1: HTTP 200, sessions {'10.0.2.1': 'Established'}, missing from the peer: nothing
== p1: ping from its loopback to p2's loopback 10.255.0.2: ok
== p2: HTTP 200, sessions {'10.0.2.0': 'Established'}, missing from the peer: nothing
== p2: ping from its loopback to p1's loopback 10.255.0.1: ok
```

The Predict: yes. A push run uses the workflow of the commit pushed, so the promotion that brings `--ping` to `prod` already runs it. The pipeline now asks the question the incident raised, on every change.

```quiz
question: "Why add the check to staging and not only to prod?"
choices:
  - text: "A failure at staging stops the change before the promotion, so prod never runs it"
    correct: true
    why: "Prod's check would still catch it, but only after prod had broken. Staging's check keeps it out."
  - text: "Staging's routers can ping and prod's can't"
    why: "Both run the same deploy API with GET /ping. The point is where the change is stopped."
  - text: "Gitea runs only the first post-check of a workflow"
    why: "Each job runs all its steps; both stages run their own post-checks."
```

## Summary

- A green pipeline proves only what its checks test. alex's change kept every BGP session up and still took away p2's route to p1's loopback, because no check asked about it.
- A revert is a new commit that applies the opposite of an earlier one. Nothing leaves the history, so a protected branch accepts it like any other change.
- To revert a merge you name the parent that counts as the main line. Git still considers the reverted branch merged, so merging it again brings back only what is new.
- A fix typed on the router lasts until the next deploy, and until then Git doesn't say what the router runs.
- You rolled back through the same pull request, staging, approval and prod as any change, and the ping between the loopbacks worked again.
- Rolling back through the pipeline needs the runner to reach the router, so a change that cuts the management path also cuts off its own undo.
- You turned the incident into a post-check that pings between the loopbacks. The same change would now stop at staging.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Revert | a new commit that applies the opposite of an earlier commit's changes | Revert: undo by adding a commit |
| Merge commit | a commit with two parents, made by merging one branch into another | Revert: undo by adding a commit |
| First parent | the branch a merge was made into, which the revert here compares with | Revert: undo by adding a commit |
| Reverting the revert | how to bring a reverted branch's commits back, since Git considers them merged | Revert: undo by adding a commit |
| Roll back forward | undoing a change with a new commit that passes the same gates as any other | Roll back forward, through the same gates |
| Confirmed commit | a NETCONF change that the device undoes by itself unless a second commit confirms it in time | Roll back forward, through the same gates |
| Post-check | a test that runs after a deployment and fails the job when its question gets the wrong answer | Part 3 — Turn the incident into a check |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cicd-pipe-rollback
```

## Security lens

- A revert goes through the same review as any change. In a real outage teams sometimes allow a faster path (a smaller approval rule for reverts, a person on call who may approve); write that path down before it is needed, and keep it inside Git.
- Every deploy, including the rollback, is in Gitea's run history and in each router's `/var/log/netapply.log` with the commit. During an incident those two logs answer "what changed, when, and who approved it".
- An outbound prefix list is a routing policy, and policy changes are where a correct configuration does unintended damage. Post-checks that test reachability are cheap insurance on them.

## Further consideration

1. `deploy.py verify --ping` tests two loopbacks. In a network of hundreds of routers, what would you test after every change, and what would make that test too slow to run each time?
2. Some teams deploy a last-known-good commit directly to prod when a deploy breaks it, outside the normal gates. What does that gain, and what has to happen afterwards so Git and the routers agree again?

## Reference

- [git-revert documentation](https://git-scm.com/docs/git-revert): a new commit that undoes one, `-m parent-number` for merges, the remerge note (Concepts, Part 2)
- [Git how-to, Reverting a faulty merge](https://github.com/git/git/blob/master/Documentation/howto/revert-a-faulty-merge.adoc): Linus Torvalds and Junio C Hamano, 19 December 2008: a revert undoes data, not history; why reverting the revert brings the change back; when to avoid reverting a merge; the December 2008 mailing-list answer (Concepts, Going deeper: where Git's guide to a reverted merge came from; Part 2)
- [Google, Site Reliability Engineering, "Introduction"](https://sre.google/sre-book/introduction/), Change Management: progressive rollouts, detecting problems, rolling back safely (Concepts)
- [RFC 6241, Network Configuration Protocol (NETCONF)](https://www.rfc-editor.org/rfc/rfc6241.html#section-8.4.1), June 2011, section 8.4.1: a confirmed commit reverts unless confirmed (Concepts)
- [git-log documentation](https://git-scm.com/docs/git-log): `--merges`, `--grep`, `--format` (Part 2)
- [Gitea API, Create a review](https://docs.gitea.com/api/operations/repo-create-pull-review/): `event: APPROVED` (Part 1)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): force pushes refused, approvals (Concepts)
- [FRR docs, BGP: prefix lists and neighbor prefix-list](https://docs.frrouting.org/en/latest/bgp.html): `neighbor PEER prefix-list NAME out` (Part 1)
- [FRR docs, Filtering: IP prefix list](https://docs.frrouting.org/en/latest/filter.html): `ip prefix-list NAME seq N permit PREFIX`, implicit deny at the end (Part 1)
- [GitHub Docs, Events that trigger workflows](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows): a push run uses the workflow file of the pushed commit (Part 3)
