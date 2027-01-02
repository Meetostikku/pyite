# A change in stages: canary, bake, then the rest

## Introduction

**What a canary is, and the problem it solves.** A change tested on a bench can still fail on the live network,
because no test environment is identical to production. A **progressive rollout** puts a change on a small part of
the system first, watches it, and only then widens it. The first stage is the **canary**, and the time it is
watched before anyone decides is its **bake**. If the change is bad, the damage stays inside the small part, and
the way back is one stage to undo, not all of them.

**Where it came from.** `chg-primer` tells where change management came from, and why the Site Reliability
Engineering (SRE) book names progressive rollouts first among its three change practices. The name is borrowed
from mining. "The term canarying refers to the practice of bringing canaries into coal mines to determine if the
mine is safe for humans": the birds are smaller and breathe faster, so dangerous gases reach them first. The SRE
Workbook's chapter on it is by Alec Warner and Štěpán Davidovič, with others ([SRE Workbook, Canarying Releases:
What Is Canarying?](https://sre.google/workbook/canarying-releases/)).

**Where this lab fits.** This lab follows the window series of `ops-change`, whose labs `chg-window-run` and
`chg-window-rollback` it builds on. Each change here runs in stages, one edge at a time, and one of the two doesn't
get past its canary. `chg-troubleshooting` closes the module.

## Before you start

- `chg-window-run` and `chg-window-rollback`: a change window from pre-check to close, the pipeline's change gate,
  `chg-watch` and a revert through the pipeline. This lab uses all of them and doesn't teach them again.
- `chg-primer`: why most outages follow a change, and the three practices the Site Reliability Engineering (SRE) book
  names for changes. This lab practices the first of them.
- Assumed: a Border Gateway Protocol (BGP) router picks one best path when it knows several, and passes routes on to its peers.
- `bgp-policy-communities-communities-localpref-frr` (optional): communities and local preference in depth.

## Scenario

Copperleaf Outfitters' network is healthy: both edges have their session to their provider, and the customers'
probes are clean. sam wrote two change requests for today, both approved by priya, and both planned **in stages**:
first one edge, then, only if the first stage behaves, the other.

- **CHG-1020** (`ops/tracker` #2) marks every route each edge learns from its provider with a BGP
  community, a tag on the route, that says where it came in. Stage 1 is `edge1`, stage 2 is `edge2`.
- **CHG-1021** (`ops/tracker` #3) sends traffic through `isp1`, whose transit (carrying Copperleaf's traffic to the
  rest of the Internet) is cheaper. Stage 1 is `edge1`
  (outbound), stage 2 is `edge2` (inbound).

You make each stage's pull request, take it through the pipeline, bake it against the rollback trigger, and decide
whether the next stage goes. One of the two changes doesn't get past its canary.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | your workstation: `chg`, `chg-check`, `chg-watch`, `pr`, `/root/network` (your clone of netops/network), your Gitea token in `~/.config/gitea/token` | `eth1` `192.168.0.10/24` |
| `git` | Gitea with Gitea Actions and its runner, `http://git:3000/` (you: `you` / `you-lab-pw1`, test login for this lab only); sam and priya answer as small programs | `eth1` `192.168.0.11/24` |
| `netbox` | NetBox, `http://netbox` (`admin` / `netbox-lab-pw`, test login) | `eth1` `192.168.0.20/24` |
| `edge1` | FRRouting (FRR) 10.4, autonomous system (AS) 64500, external BGP (eBGP) to `isp1` (AS 64511) | lo `10.255.0.1`; `eth2` `100.64.1.1/31`; `eth3` `10.0.0.0/31` to core1; `eth4` `10.0.0.6/31` to edge2 |
| `edge2` | FRR 10.4, AS 64500, eBGP to `isp2` (AS 64512) | lo `10.255.0.2`; `eth2` `100.64.2.1/31`; `eth3` `10.0.0.2/31` to core2; `eth4` `10.0.0.7/31` to edge1 |
| `core1`, `core2` | the two site cores, Open Shortest Path First (OSPF) area 0 | lo `10.255.0.3`, `10.255.0.4`; shop local area networks (LANs) `198.51.100.1/26`, `198.51.100.65/26` |
| `web1`, `web2` | the shop's web servers | `198.51.100.10` behind core1, `198.51.100.74` behind core2 |
| `isp1`, `isp2` | the providers, peering with each other on `100.64.0.0/31` | lo `10.255.1.1`, `10.255.1.2` |
| `cust1`, `cust2` | customers behind `isp1` and `isp2`; each asks the shop for `/healthz` every second | `203.0.113.10`, `192.0.2.10` |

## Concepts for this lab

### Progressive rollout: the first change practice

Google's SRE book opens its change management advice with a number: "SRE has found that roughly 70% of outages are
due to changes in a live system". It names three practices that follow from it: "Implementing progressive rollouts",
"Quickly and accurately detecting problems", and "Rolling back changes safely when problems arise" (SRE book,
Introduction, Change Management).

A progressive rollout doesn't put a change everywhere at once. It puts it on a small part of the system first, watches
that part, and only then widens it. If the change is bad, the damage stays inside the small part, and the way back is
short: one stage to undo, not all of them. The window series ran each change on the whole network in one merge. Here
each change has stages, and each stage is its own pull request that changes one router's file.

The other two practices are the ones you already know from `chg-window-rollback`: `chg-watch` detects, a revert
through the pipeline rolls back. A progressive rollout makes both of them cheaper, because there is less to detect
and less to undo.

### A canary and its bake time

The SRE Workbook's chapter on canarying defines it as "a partial and
time-limited deployment of a change in a service and its evaluation". Three parts are in that sentence:

| Part | In the Workbook | In this lab |
|---|---|---|
| partial | the canary population: a small part of the service that gets the change first | stage 1: `edge1` only |
| time-limited | how long the canary runs before anyone decides; this lab calls it the **bake time** | 60 s with `chg-watch` |
| its evaluation | the canary's metrics, compared with what passing looks like | the rollback trigger, and the change's own intended effect |

The chapter is clear that size and length depend on the service: the canary should be "sizeable and last long enough
to be representative", and its worked example runs a 30-minute canary. This lab's bake is only 60 s, because the
customers' probes run every second and the lab has to stay short; a real network's bake has to be long enough to see
its real traffic.

The rule doesn't change with the length: the next stage starts only after the bake has
**passed**, and the change request says in advance what passing means.

Why put real traffic on it at all, when the change was tested? The chapter's reason is that testing runs out. "Your
test environments aren't 100% identical to production", so "you won't be able to detect all release-related defects
until real traffic is hitting the service" ([SRE Workbook, Canarying Releases: What Is
Canarying?](https://sre.google/workbook/canarying-releases/)). A dry run can't show how isp1 reaches cust2; only
the network carrying real probes can, and the canary lets it show that on one edge first.

The part that doesn't have the change yet is the **control**: what the canary is compared with. Here it is edge2,
until stage 2.

The Workbook gives a warning that matters here: "imperfect isolation means that bad behavior of the canary deployment
can also negatively impact the control". A canary limits what you change. It doesn't always limit who feels it. Part 3
shows why that is true of BGP in particular.

### What to watch during the bake: harm and intent

A bake asks two questions, and a canary needs both answered:

1. **Did it hurt anything?** The rollback trigger, written before the window: probe loss over 5 % for 30 s from
   `cust1` or `cust2`, or a BGP session to an Internet service provider (ISP) down. `chg-watch` measures the first part.
2. **Did it do what it should?** The change's own effect on the canary. A route-map that is never applied hurts
   nothing and does nothing; a bake that only watches for harm would pass it and promote it.

The Workbook suggests starting from the service's own service level indicators (SLIs) when choosing canary metrics,
and keeping them few: "Select the top few metrics to use in canary evaluations (perhaps no more than a dozen)". The
customers' probes are this shop's SLI; the second question is one `show` command on the canary.

### A route-map on an ISP session, and a BGP community

Both changes are route-maps on an edge's session from its provider (`neighbor … route-map NAME in`). FRR reads a
route-map entry by entry: on a `permit` entry that matches, it carries out the entry's `set` actions, then permits
the route. One fact makes every new inbound route-map risky: "The default action of a route-map, if no entries match,
is to deny" (FRR docs, Route Maps). A route-map whose only entry matches nothing drops every route from that
provider. Each route-map in this lab has one entry with no `match` line, which matches every route.

A **community** is a tag on a route: "A community is a group of destinations which share some common property", a
4-octet value whose first two octets are an AS number, written `AS:VALUE` (Request for Comments (RFC) 1997). CHG-1020
uses `64500:1001` for "came in from `isp1`" and `64500:1002` for "came in from `isp2`".

`set community 64500:1001 additive` adds the tag; without
`additive`, "the newly provided value replaces the old one" (FRR docs, BGP), and a provider's own communities would be
lost. The COMMUNITIES attribute is "optional transitive" (RFC 1997), and FRR sends communities to its peers by
default (FRR docs, BGP, `neighbor PEER send-community`, "Default: enabled").

Why a tag at all? RFC 1997 starts from the policy tools BGP had then: control over routing information was "presently
based" on address prefixes or on the value of the AS_PATH attribute, the list of networks a route has crossed. A
grouping of destinations, so that a decision "can
also be based on the identity of a group", was "expected to significantly simplify a BGP speaker's
configuration" ([RFC 1997, Introduction](https://www.rfc-editor.org/rfc/rfc1997.html)). CHG-1020 is that idea in
small: a later policy can ask "came in from isp1?" without a prefix list that someone must keep up to date.

<details class="deeper"><summary>Going deeper: who wrote RFC 1997</summary>

RFC 1997 is by Ravi Chandra and Paul Traina of cisco Systems and Tony Li, published in August 1996
([RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html)).

</details>

CHG-1021 uses **local preference** instead, a number that ranks a network's ways out. FRR's route selection prefers
"higher local preference routes to lower" before it looks at the AS path (FRR docs, BGP). RFC 4271 §5.1.5 requires a
BGP speaker to include local preference in every UPDATE message it sends to its internal peers.

### Why a canary on one BGP router reaches the other

`edge1` and `edge2` talk internal BGP (iBGP): each tells the other what it learned from its provider, with the
attributes it set. So a route-map on `edge1` changes `edge1`'s file only, and also what `edge2` sees:

- CHG-1020's mark travels with the route: `edge2` sees `64500:1001` on the routes `edge1` sends it.
- CHG-1021's local preference travels too. If `edge1` sets 200 on a route, `edge2` compares that 200 with its own
  route's 100 and picks `edge1`'s. `edge2`'s configuration hasn't changed; its choice has.

That is the Workbook's "imperfect isolation". The canary here is a stage of configuration, not a slice of the traffic.
What it buys is still real: if stage 1 is bad, stage 2 never runs, and the rollback is one revert of one file.

```show
title: "Two edges, one routing domain"
text: "What a route-map on edge1 changes, and how far it reaches."
simplifies: "Only the edges and the providers; the cores and the shop's LANs are left out."
simulate:
  - caption: "edge1 learns isp1's routes over eBGP. Stage 1's route-map runs here, on the way in."
    send: [{path: [isp1, edge1], label: "routes from isp1", color: "#1971c2"}]
  - caption: "edge1 sends them on to edge2 over iBGP, with what the route-map set: a community, or a local preference."
    send: [{path: [edge1, edge2], label: "same routes + attributes", color: "#1971c2"}]
  - caption: "edge2's own routes from isp2 are untouched by stage 1. But edge2 now compares them with what edge1 sent, attributes and all."
    send: [{path: [isp2, edge2], label: "routes from isp2", color: "#2f9e44"}]
```

## Part 1 — The canary: CHG-1020 on edge1 only

### Why

CHG-1020 is a low-risk change: a tag on routes, nothing filtered, no preference moved. It is still a new inbound
route-map on both of Copperleaf's provider sessions, and a route-map written wrong drops every route from that
provider. Rolling it out in stages costs a minute and a second pull request, and it turns "both edges wrong at once"
into "one edge wrong, for one bake".

### How

The plan in CHG-1020 says it in order: pre-check, stage 1 on `edge1`, bake, then stage 2 only if the bake passed. Each
stage is a pull request that changes **one** router's file in `routers/`. The pipeline's deploy job sends every
router's file, and netapply on each router applies only the difference, so a pull request that changes
`routers/edge1.conf` alone changes `edge1` alone.

```show
title: "CHG-1020's plan, in stages"
text: "Who acts when, and where the decision to promote sits."
simplifies: "CHG-1020's Plan field as sam wrote it."
scene:
  type: lanes
  from: "ops/tracker #2, CHG-1020: Plan (configs-src/canary/tracker-seed/chg-1020.md)"
  lanes: [{me: you}, {pipe: pipeline}, {e1: edge1}, {e2: edge2}]
  slots: [{pre: pre-check}, {s1: stage 1}, {bake: bake}, {s2: stage 2}, {post: post-check}]
simulate:
  - caption: "Step 1: chg-check pre CHG-1020. The snapshot goes on the request."
    pins: {now: pre}
    mark: {me.pre: {text: snapshot, tone: info}}
  - caption: "Step 2: stage 1. Your pull request changes routers/edge1.conf only; the pipeline deploys it."
    pins: {now: s1}
    mark: {me.s1: {text: merge, tone: info}, pipe.s1: {text: deploy, tone: info}, e1.s1: {text: route-map in, tone: warn}}
  - caption: "Step 3: the bake. 60 s of chg-watch, and edge1's routes from isp1 checked for the mark. edge2 waits."
    pins: {now: bake}
    mark: {me.bake: {text: chg-watch, tone: warn}, e2.bake: {text: waits, tone: info}}
  - caption: "Step 4: only if the bake passed, stage 2 on edge2, the same way."
    pins: {now: s2}
    mark: {me.s2: {text: promote, tone: ok}, pipe.s2: {text: deploy, tone: info}, e2.s2: {text: route-map in, tone: warn}}
  - caption: "Step 5: chg-check post CHG-1020, compared with the snapshot."
    pins: {now: post}
    mark: {me.post: {text: compare, tone: ok}}
```

**Task 1.** Read CHG-1020, take the pre-check, give go and open the window:

```bash on:ctl
chg show 2
chg-check pre CHG-1020
chg comment 2 "/go: pre-check clean (pre.json attached). Stage 1 (edge1) goes out now; stage 2 waits for its bake."
chg label 2 add chg:in-progress
```

| Part | Meaning |
|---|---|
| `chg show 2` | the request: its fields, its labels and priya's approval |
| `chg-check pre CHG-1020` | the snapshot of "before", saved as `~/changes/CHG-1020/pre.json` and attached to the request |
| `/go` | the team's word for "the window is open"; priya answers it |
| `chg:in-progress` | the request's state while the window is open |

```show
title: "CHG-1020's pre-check, on the request"
text: "The snapshot's summary as chg-check comments it on CHG-1020."
simplifies: "The comment as chg show 2 prints it; pre.json behind it holds every adjacency, session and route."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-canary, PYITE run 2026-12-25 (capture-chg-canary.txt)"}
simulate:
  - caption: "Every adjacency Full, every session Established, nothing drained, both customers clean: go."
    run:
      cmd: "chg show 2 | tail -12"
      out: |
        --- you, 2026-12-26T00:13:30Z
        **pre-check** (pre.json attached)

        Snapshot 2026-12-26T00:13:26Z
        - OSPF adjacencies: 8, not Full: none
        - BGP sessions: 4, not Established: none
        - routes selected: edge1 22, edge2 22, core1 18, core2 18
        - drained: none
        - cust1 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        - cust2 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
      hl: {"not Full: none": ok, "not Established: none": ok}
  - caption: "The last two lines are the customers' loss over the last 60 s: the numbers the bake is read against."
    run:
      hl: {"shop 0.0%, web1 0.0%, web2 0.0%": info}
```

**Task 2.** Stage 1: add the route-map to `edge1`'s file on a branch, read the diff, and take it through the pipeline:

```bash on:ctl
cd /root/network && git switch main && git pull -q
git switch -c chg-1020-edge1
sed -i 's/^router bgp 64500$/route-map FROM-ISP1 permit 10\n set community 64500:1001 additive\n!\nrouter bgp 64500/' routers/edge1.conf
sed -i 's/^  neighbor 100.64.1.0 prefix-list ISP-IN in$/&\n  neighbor 100.64.1.0 route-map FROM-ISP1 in/' routers/edge1.conf
git diff --stat; git diff
git commit -qam "edge1: mark routes from isp1 with 64500:1001 (CHG-1020 stage 1)"
N=$(pr open "CHG-1020 stage 1: edge1 marks routes from isp1" 2 | sed -n 's/^#\([0-9]*\) .*/\1/p'); echo "$N"
pr merge "$N"
sleep 45; pr runs 1
```

| Part | Meaning |
|---|---|
| first `sed` | before the line `router bgp 64500`, insert the route-map: entry `permit 10`, no `match` (every route), one `set` |
| `set community 64500:1001 additive` | add the community `64500:1001` to each route, keeping any it already has |
| second `sed` | after the session's `prefix-list ISP-IN in` line, apply the route-map to routes arriving from `isp1` (`100.64.1.0`) |
| `git diff --stat` | one file changed: `routers/edge1.conf`. That line is what makes this a canary |
| `pr open TITLE 2` | push the branch and open a pull request whose description is `Change: ops/tracker#2`; it prints `#N` |
| `pr merge "$N"` | waits for sam's approval and the green check, then merges; the push to `main` starts the deploy |

```show
title: "Stage 1 on main, and its deploy"
text: "What the merge brought to main, and the two pipeline runs it took."
simplifies: "git diff of the merge against its first parent (the stat's leading spaces, the first hunk header and most context lines cut), then pr runs 2 with long titles cut (…)."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-canary, PYITE run 2026-12-25 (capture-chg-canary.txt)"}
simulate:
  - caption: "One file changed, four lines added: that file list is the canary's population."
    run:
      cmd: "git diff --stat origin/main^1 origin/main"
      out: |
        routers/edge1.conf | 4 ++++
        1 file changed, 4 insertions(+)
      hl: {"1 file changed, 4 insertions(+)": info}
  - caption: "The four lines: the route-map before router bgp, and the line that applies it to routes from isp1."
    run:
      cmd: "git diff origin/main^1 origin/main"
      out: |
        +route-map FROM-ISP1 permit 10
        + set community 64500:1001 additive
        +!
         router bgp 64500
        @@ -57,6 +60,7 @@ router bgp 64500
           neighbor 100.64.1.0 prefix-list ISP-IN in
        +  neighbor 100.64.1.0 route-map FROM-ISP1 in
           neighbor 100.64.1.0 prefix-list ISP-OUT out
      hl: {"+  neighbor 100.64.1.0 route-map FROM-ISP1 in": warn}
  - caption: "The pull request's run checked it (gate and dry run); the push of the merge to main deployed it."
    run:
      cmd: "pr runs 2"
      out: |
        run 3: push main, c378fb3933 Merge pull request 'CHG-1020 stage 1: …' (#1) …: completed success
            job 5 check: completed skipped
            job 6 deploy: completed success
        run 2: pull_request , 1813133f7c edge1: mark routes from isp1 …: completed success
            job 3 check: completed success
            job 4 deploy: completed skipped
      hl: {"job 6 deploy: completed success": ok}
```

**Predict.** Stage 1 changes only `edge1`. Will `edge2` see the mark `64500:1001` on any route?

**Task 3.** Bake the canary. Check the intended effect on `edge1`, look at `edge2`, then wait out the bake and post the
result on the request:

```bash on:ctl
ssh -n edge1 'show bgp ipv4 unicast 203.0.113.0/24'
ssh -n edge2 'show bgp ipv4 unicast 203.0.113.0/24'
sleep 60
L=$(chg-watch --once --for 60) && chg comment 2 "Stage 1 bake passed (60 s, edge1 only): $L. edge1's routes from isp1 carry 64500:1001. Promoting to edge2."
echo "$L"
```

| Part | Meaning |
|---|---|
| `show bgp ipv4 unicast 203.0.113.0/24` | every path to `cust1`'s network, each with its `Community:` line, local preference and which one is best |
| `sleep 60` | the bake: CHG-1020 plans 60 s with stage 1 alone |
| `chg-watch --once --for 60` | one line: each customer's loss over the whole bake; exits 0 under the trigger, 3 over it |
| `&& chg comment …` | the comment is posted only when `chg-watch` exited 0: no clean line, no promotion |

```show
title: "The canary's effect, on edge1 and on edge2"
text: "Paths to cust1's network after stage 1, then the bake's chg-watch line."
simplifies: "Captured on edge1, edge2 and ctl after stage 1's deploy, shown as run from ctl over SSH, which prints the same."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-canary, PYITE run 2026-12-25 (capture-chg-canary.txt)"}
simulate:
  - caption: "On edge1, the path from isp1 carries 64500:1001: the change did what it should on the canary."
    run:
      cmd: "ssh -n edge1 'show bgp ipv4 unicast 203.0.113.0/24'"
      out: |
        BGP routing table entry for 203.0.113.0/24, version 4
        Paths: (1 available, best #1, table default)
          Advertised to peers:
          10.255.0.2
          64511
            100.64.1.0 from 100.64.1.0 (10.255.1.1)
              Origin IGP, metric 0, valid, external, best (First path received)
              Community: 64500:1001
              Last update: Sat Dec 26 00:17:03 2026
      hl: {"Community: 64500:1001": ok}
  - caption: "On edge2 (its file unchanged): the path learned from edge1 over iBGP carries the mark too. edge2's own path from isp2 carries none: it is still the control."
    run:
      cmd: "ssh -n edge2 'show bgp ipv4 unicast 203.0.113.0/24'"
      out: |
        BGP routing table entry for 203.0.113.0/24, version 4
        Paths: (2 available, best #1, table default)
          Not advertised to any peer
          64511
            10.255.0.1 from 10.255.0.1 (10.255.0.1)
              Origin IGP, metric 0, localpref 100, valid, internal, best (AS Path)
              Community: 64500:1001
              Last update: Sat Dec 26 00:16:58 2026
          64512 64511
            100.64.2.0 from 100.64.2.0 (10.255.1.2)
              Origin IGP, valid, external
              Last update: Sat Dec 26 00:10:13 2026
      hl: {"internal, best (AS Path)": info}
  - caption: "On ctl, the bake: no customer lost a probe in the last 60 s. That line goes on CHG-1020."
    run:
      cmd: "chg-watch --once --for 60"
      out: |
        00:21:39Z  shop loss over the last 60s: cust1   0.0% (0/61)   cust2   0.0% (0/61)
      hl: {"cust1   0.0% (0/61)   cust2   0.0% (0/61)": ok}
```

### What happened

The Predict: yes. `edge1` shows its path from `isp1` with `Community: 64500:1001`, the intended effect. `edge2` shows
the same mark on the path it learned from `edge1` over iBGP, because communities travel to peers by default. Its own
path from `isp2` carries nothing yet: `edge2` is still the control. Which path is best didn't change on either edge,
because a community alone takes no part in route selection here. `chg-watch` over the 60 s shows both customers clean,
and the comment on CHG-1020 records that, with the time, before anyone touches `edge2`.

```quiz
question: "The bake shows chg-watch clean for 60 s, but edge1's path from isp1 shows no Community line. What do you do?"
choices:
  - text: "Don't promote: the bake failed its second question, the change didn't do what it should"
    correct: true
    why: "A bake asks about harm and about intent. A route-map that isn't applied hurts nothing, and promoting it would only repeat the mistake on edge2."
  - text: "Promote: the trigger didn't fire, so the bake passed"
    why: "The trigger only answers whether customers were hurt. A change that did nothing passes it too."
  - text: "Roll back at once: the trigger is the only rule"
    why: "Nothing harmful happened, so there is nothing urgent to undo; the stage needs a look, and stage 2 waits."
```

```quiz
question: "Why does each stage's pull request change exactly one router's file?"
choices:
  - text: "The deploy job sends every router's file, and each router applies only its difference: one changed file is one changed router"
    correct: true
    why: "deploy.py sends all four files; netapply applies what differs. The diff's file list is the canary's population."
  - text: "Gitea refuses a pull request that changes two files"
    why: "It doesn't. The limit is the team's plan, written in the change request."
  - text: "The pipeline deploys only the files a pull request changes"
    why: "It sends every router's file every time; the other routers simply have nothing to apply."
```

## Part 2 — Promote to edge2, then post-check

### Why

The bake passed, and it was recorded on the request. Promoting means doing the next stage the same way: its own pull
request, its own file, the same pipeline. Then the change is checked as a whole, against the snapshot from before any
stage, and closed.

### How

Stage 2 is stage 1 with `edge2`'s names: `FROM-ISP2`, the session from `isp2` (`100.64.2.0`), the community
`64500:1002`. The post-check compares sessions, adjacencies and the routes each router selected. A community doesn't
change any of them, so the comparison should find nothing.

```show
title: "Canary and control, then both"
text: "Where the marks are after each stage of CHG-1020."
simplifies: "The two edges' paths to cust1's and cust2's networks; the values are this lab's plan."
scene: {type: table, from: "CHG-1020's What changes and Post-check (configs-src/canary/tracker-seed/chg-1020.md)"}
tables:
  "Marks on each edge's paths":
    columns: [path, before, after stage 1, after stage 2]
    rows:
      - ["edge1, from isp1", "none", "64500:1001", "64500:1001"]
      - ["edge2, via edge1", "none", "64500:1001", "64500:1001"]
      - ["edge2, from isp2", "none", "none", "64500:1002"]
      - ["edge1, via edge2", "none", "none", "64500:1002"]
simulate:
  - caption: "After stage 1: edge1's routes from isp1 carry the mark, on both edges. isp2's routes don't: they are the control."
    mark: {"Marks on each edge's paths": {"after stage 1": info}}
  - caption: "After stage 2: isp2's routes carry 64500:1002, on edge2 and, through iBGP, on edge1."
    mark: {"Marks on each edge's paths": {"after stage 1": null, "after stage 2": ok}}
```

**Task 4.** Stage 2: the same route-map on `edge2`, through the pipeline:

```bash on:ctl
cd /root/network && git switch main && git pull -q
git switch -c chg-1020-edge2
sed -i 's/^router bgp 64500$/route-map FROM-ISP2 permit 10\n set community 64500:1002 additive\n!\nrouter bgp 64500/' routers/edge2.conf
sed -i 's/^  neighbor 100.64.2.0 prefix-list ISP-IN in$/&\n  neighbor 100.64.2.0 route-map FROM-ISP2 in/' routers/edge2.conf
git diff --stat
git commit -qam "edge2: mark routes from isp2 with 64500:1002 (CHG-1020 stage 2)"
N=$(pr open "CHG-1020 stage 2: edge2 marks routes from isp2" 2 | sed -n 's/^#\([0-9]*\) .*/\1/p'); echo "$N"
pr merge "$N"
sleep 45; pr runs 1
ssh -n edge2 'show bgp ipv4 unicast 192.0.2.0/24'
```

**Predict.** Both edges now carry new communities on their routes. Will `chg-check post CHG-1020` find a difference
from the pre-check?

**Task 5.** Post-check, then close CHG-1020 as done:

```bash on:ctl
chg-check post CHG-1020
chg label 2 rm chg:in-progress
chg label 2 add chg:done
chg comment 2 "Done: both stages out, the post-check matches the pre-check. priya: the window is closed."
chg close 2
```

```show
title: "After stage 2, and CHG-1020's post-check"
text: "isp2's routes carry 64500:1002 on both edges; the post-check finds nothing changed."
simplifies: "Paths to cust2's network after stage 2, captured on each router and shown as run from ctl over SSH, then chg-check diff; one Last update line cut."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-canary, PYITE run 2026-12-25 (capture-chg-canary.txt)"}
simulate:
  - caption: "edge2's own path from isp2 now carries 64500:1002. It is still the best: a community chooses nothing here."
    run:
      cmd: "ssh -n edge2 'show bgp ipv4 unicast 192.0.2.0/24'"
      out: |
        BGP routing table entry for 192.0.2.0/24, version 5
        Paths: (1 available, best #1, table default)
          Advertised to peers:
          10.255.0.1
          64512
            100.64.2.0 from 100.64.2.0 (10.255.1.2)
              Origin IGP, metric 0, valid, external, best (First path received)
              Community: 64500:1002
              Last update: Sat Dec 26 00:25:24 2026
      hl: {"Community: 64500:1002": ok}
  - caption: "edge1 holds both marks: 64500:1002 on edge2's path (iBGP, best on AS path), 64500:1001 on its own from isp1."
    run:
      cmd: "ssh -n edge1 'show bgp ipv4 unicast 192.0.2.0/24'"
      out: |
        BGP routing table entry for 192.0.2.0/24, version 5
        Paths: (2 available, best #1, table default)
          Not advertised to any peer
          64512
            10.255.0.2 from 10.255.0.2 (10.255.0.2)
              Origin IGP, metric 0, localpref 100, valid, internal, best (AS Path)
              Community: 64500:1002
          64511 64512
            100.64.1.0 from 100.64.1.0 (10.255.1.1)
              Origin IGP, valid, external
              Community: 64500:1001
              Last update: Sat Dec 26 00:17:03 2026
      hl: {"internal, best (AS Path)": info}
  - caption: "On ctl: the post-check against CHG-1020's pre-check."
    run:
      cmd: "chg-check diff CHG-1020"
      out: |
        no difference between the pre-check and the post-check
      hl: {"no difference": ok}
```

### What happened

Stage 2's diff is again one file, now `routers/edge2.conf`. After its deploy, `edge2`'s path from `isp2` to
`192.0.2.0/24` carries `64500:1002`, and so does the copy `edge1` learns over iBGP. The post-check finds no
difference from the pre-check, the Predict's answer: the same sessions, the same adjacencies, the same best routes.
That is what CHG-1020's Post-check field promised, so the change closes as done.

Two stages took two pull requests and one minute of waiting.
If stage 1 had dropped `isp1`'s routes, `edge2` would have kept the shop on the Internet through `isp2` while you
reverted one file.

```quiz
question: "The post-check of CHG-1020 shows no difference, though both edges now carry new communities. Is the post-check blind to the change?"
choices:
  - text: "No: it compares sessions, adjacencies and selected routes, and a community changes none of them; the change's own effect was checked in the bake"
    correct: true
    why: "chg-check measures 'is the network as before'. 'Did the change do what it should' is the bake's second question, answered with show bgp on each stage."
  - text: "Yes: the post-check should have failed because the configuration changed"
    why: "A post-check against the pre-check looks for unintended differences. The change's file is in Git and its effect was seen in the bake."
  - text: "Yes: chg-check can't read BGP"
    why: "It reads every BGP session and every selected route; communities just don't change them."
```

## Part 3 — A canary that trips: CHG-1021

### Why

CHG-1021 is the change the staging is really for: its risk is medium, and its stage 1 moves traffic. Its first stage
sets local preference 200 on what `edge1` learns from `isp1`. Its second stage would have `edge2` prepend Copperleaf's
AS twice toward `isp2`, which makes that path look longer than it is, so the Internet prefers to reach the shop
through `isp1` too. The plan promotes to stage 2 only after a clean bake.

### How

Local preference travels over iBGP, so stage 1 changes `edge2`'s choice without touching its file. For `192.0.2.0/24`,
`cust2`'s network, `isp1` offers a path too, through its peering with `isp2`. With 200 on it, that path beats
`edge2`'s own route from `isp2`, on both edges. The replies to `cust2` then leave by `edge1` and cross `isp1`'s peering
with `isp2`.

```show
title: "The replies to cust2, before and after CHG-1021's stage 1"
text: "What local preference 200 on edge1 does to a customer behind the other provider."
simplifies: "Only the hops outside Copperleaf; the cores' part of the path is left out."
simulate:
  - caption: "Before: edge2's own route from isp2 is the shortest way to 192.0.2.0/24. Replies to cust2 go straight to its provider."
    send: [{path: [edge2, isp2, cust2], label: "reply", color: "#c2255c"}]
  - caption: "After stage 1: edge1 sets local preference 200 on isp1's path, and edge2 learns that over iBGP. Replies leave by edge1."
    send: [{path: [edge1, isp1], label: "reply", color: "#c2255c"}]
  - caption: "isp1 reaches cust2 only through its peering with isp2, and that peering is congested: some replies are lost on it."
    send: [{path: [isp1, isp2, cust2], label: "reply", color: "#c2255c"}, {path: [isp1, isp2], label: "reply", color: "#c92a2a", drop: "congested peering", at: 0.8}]
```

**Task 6.** Pre-check and go for CHG-1021, then stage 1: one line added to `edge1`'s route-map, through the pipeline:

```bash on:ctl
chg show 3
chg-check pre CHG-1021
chg comment 3 "/go: pre-check clean (pre.json attached). Stage 1 (edge1) goes out now; stage 2 waits for its bake."
chg label 3 add chg:in-progress
cd /root/network && git switch main && git pull -q
git switch -c chg-1021-edge1
sed -i 's/^ set community 64500:1001 additive$/&\n set local-preference 200/' routers/edge1.conf
git diff
git commit -qam "edge1: routes from isp1 at local preference 200 (CHG-1021 stage 1)"
N=$(pr open "CHG-1021 stage 1: edge1 prefers isp1" 3 | sed -n 's/^#\([0-9]*\) .*/\1/p'); echo "$N"
pr merge "$N"
sleep 45; pr runs 1
```

| Part | Meaning |
|---|---|
| `chg-check pre CHG-1021` | a new snapshot for this change, taken now, after CHG-1020: the rollback goes back to this state |
| `sed … &\n set local-preference 200` | a second `set` in `FROM-ISP1`'s one entry: every route from `isp1` gets the mark and 200 |

**Predict.** Which customer's loss will cross the trigger during stage 1's bake: `cust1`, `cust2`, or both?

**Task 7.** Watch the bake, and record the trigger on the request the moment it fires:

```bash on:ctl
chg-watch
L=$(chg-watch --once); echo "$L"
chg comment 3 "Rollback trigger fired on the canary (edge1, stage 1): $L. Rolling back stage 1 through the pipeline now. Stage 2 (edge2) will not run."
```

`chg-watch` prints a line every 5 s; stop it with Ctrl-C once a line ends in `TRIGGER`. The second command takes one
more reading for the comment.

```show
title: "CHG-1021's canary trips"
text: "chg-watch every 5 s after stage 1's deploy, then edge2's choice for cust2's network."
simplifies: "Six rounds of chg-watch --once, each line cut after the time (…), then edge2's BGP entry with one Last update line cut."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-canary, PYITE run 2026-12-27 (capture-chg-canary.txt)"}
simulate:
  - caption: "One lost probe, 3.2 to 3.4 %, stays under the trigger. When three of the last 29 are lost, 10.3 %, it is over 5 % and TRIGGER prints. cust1 stays at 0.0 %."
    run:
      cmd: "for i in 1 2 3 4 5 6; do chg-watch --once; sleep 5; done"
      out: |
        04:15:02Z  … cust1   0.0% (0/30)   cust2   0.0% (0/31)
        04:15:08Z  … cust1   0.0% (0/30)   cust2   3.2% (1/31)
        04:15:13Z  … cust1   0.0% (0/30)   cust2   3.4% (1/29)
        04:15:18Z  … cust1   0.0% (0/30)   cust2   3.3% (1/30)
        04:15:23Z  … cust1   0.0% (0/30)   cust2  10.3% (3/29)   TRIGGER: over 5.0% (cust2 10.3%)
        04:15:29Z  … cust1   0.0% (0/30)   cust2  13.8% (4/29)   TRIGGER: over 5.0% (cust2 13.8%)
      hl: {"cust2   3.2% (1/31)": warn, "TRIGGER: over 5.0% (cust2 10.3%)": bad}
  - caption: "Why: on edge2, whose file never changed, edge1's path through isp1 now wins on local preference, 200 over its own route's 100."
    run:
      cmd: "ssh -n edge2 'show bgp ipv4 unicast 192.0.2.0/24'"
      out: |
        BGP routing table entry for 192.0.2.0/24, version 6
        Paths: (2 available, best #1, table default)
          Not advertised to any peer
          64511 64512
            10.255.0.1 from 10.255.0.1 (10.255.0.1)
              Origin IGP, localpref 200, valid, internal, best (Local Pref)
              Community: 64500:1001
          64512
            100.64.2.0 from 100.64.2.0 (10.255.1.2)
              Origin IGP, metric 0, valid, external
              Community: 64500:1002
              Last update: Mon Dec 28 04:10:03 2026
      hl: {"best (Local Pref)": bad}
```

**Task 8.** Roll back stage 1: revert its merge commit on a branch and take the revert through the pipeline. `edge2`'s
file is not part of it:

```bash on:ctl
cd /root/network && git switch main && git pull -q
M=$(git log --format=%H --merges -1 --grep 'chg-1021-edge1')
git switch -c revert-chg-1021-edge1
git revert --no-edit -m 1 "$M"
git show --stat HEAD
N=$(pr open "Revert CHG-1021 stage 1 (rollback trigger fired on the canary)" 3 | sed -n 's/^#\([0-9]*\) .*/\1/p'); echo "$N"
pr merge "$N"
sleep 45; pr runs 1
ssh -n edge1 'show running-config' | grep -A3 '^route-map FROM-ISP1'
```

| Part | Meaning |
|---|---|
| `--merges -1 --grep 'chg-1021-edge1'` | the newest merge commit whose message names stage 1's branch |
| `git revert -m 1` | a new commit that undoes what the merge brought, measured against its first parent (git docs) |
| `git show --stat HEAD` | one file, `routers/edge1.conf`, one line removed: CHG-1020's mark stays |
| `grep -A3 '^route-map FROM-ISP1'` | the route-map on `edge1` with the three lines after it: the mark is there, local preference 200 is gone |

```show
title: "The revert, and edge2 back on its own route"
text: "What the revert changed, and what edge2 chose once it was deployed."
simplifies: "git show --stat of the revert commit (its subject cut, …), edge2's BGP entry and three chg-watch rounds, captured after Task 8."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-canary, PYITE run 2026-12-25 (capture-chg-canary.txt)"}
simulate:
  - caption: "One file, one line removed: the local preference. CHG-1020's mark stays."
    run:
      cmd: "git show --stat --format='%h %s%n%b' origin/main^2"
      out: |
        f85cd78 Revert "Merge pull request 'CHG-1021 stage 1: edge1 prefers isp1' (#3) …"
        This reverts commit a7f5b5898c0a3d7310eed414982340bbaa10f247, reversing
        changes made to 56ec2874466a4af0b1475421f8b8be65c5a2dc18.

         routers/edge1.conf | 1 -
         1 file changed, 1 deletion(-)
      hl: {"1 file changed, 1 deletion(-)": info}
  - caption: "edge2 is back on its own path through isp2, with no change of its own: edge1 no longer sends a path at 200."
    run:
      cmd: "ssh -n edge2 'show bgp ipv4 unicast 192.0.2.0/24'"
      out: |
        BGP routing table entry for 192.0.2.0/24, version 8
        Paths: (1 available, best #1, table default)
          Advertised to peers:
          10.255.0.1
          64512
            100.64.2.0 from 100.64.2.0 (10.255.1.2)
              Origin IGP, metric 0, valid, external, best (First path received)
              Community: 64500:1002
              Last update: Sat Dec 26 00:25:25 2026
      hl: {"best (First path received)": ok}
  - caption: "And the customers: clean again."
    run:
      cmd: "for i in 1 2 3; do chg-watch --once; sleep 5; done"
      out: |
        00:45:18Z  shop loss over the last 30s: cust1   0.0% (0/30)   cust2   0.0% (0/31)
        00:45:23Z  shop loss over the last 30s: cust1   0.0% (0/30)   cust2   0.0% (0/30)
        00:45:28Z  shop loss over the last 30s: cust1   0.0% (0/31)   cust2   0.0% (0/31)
      hl: {"cust2   0.0% (0/31)": ok}
```

**Task 9.** Wait until a full minute of probes is under the trigger, post-check, then close CHG-1021 as rolled back:

```bash on:ctl
chg-watch --once --for 60
chg-check post CHG-1021
chg label 3 rm chg:in-progress
chg label 3 add chg:rolled-back
chg comment 3 "Rolled back: stage 1 reverted and deployed, the post-check matches the pre-check. Stage 2 (edge2) never ran. priya: the shop is back as before."
chg close 3
```

If `chg-watch --once --for 60` exits 3, some of the bake's losses are still inside its 60 s window: wait and run it
again.

```show
title: "Both requests, closed"
text: "CHG-1021's post-check against its own pre-check, and the tracker's change requests."
simplifies: "chg-check diff and chg list all (titles cut, …), captured once Task 9 was done."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-canary, PYITE run 2026-12-25 (capture-chg-canary.txt)"}
simulate:
  - caption: "The rollback returned to CHG-1021's snapshot: nothing differs."
    run:
      cmd: "chg-check diff CHG-1021"
      out: |
        no difference between the pre-check and the post-check
      hl: {"no difference": ok}
  - caption: "Each request closed with its honest outcome: CHG-1020 done, CHG-1021 rolled back."
    run:
      cmd: "chg list all"
      out: |
        #3 [closed] CHG-1021 edges: cheaper transit …  {change, chg:approved, chg:rolled-back}
        #2 [closed] CHG-1020 edges: mark each route …  {change, chg:approved, chg:done}
        #1 [closed] CHG-1000 core1: new port …  {change, chg:approved, chg:done}
      hl: {"chg:rolled-back": warn, "chg:done}": ok}
```

```show
title: "CHG-1021, from TRIGGER to closed"
text: "Who acts between the canary tripping and the request closing, and what never happens."
simplifies: "The order of events in Tasks 7 to 9; the times are your run's."
scene:
  type: ladder
  from: "chg-canary, Tasks 7-9; CHG-1021's Rollback plan (configs-src/canary/tracker-seed/chg-1021.md)"
  parties: [{watch: chg-watch}, {me: you}, {trk: "ops/tracker #3"}, {pipe: pipeline}, {e1: edge1}, {e2: edge2}]
simulate:
  - caption: "chg-watch prints TRIGGER: cust2's loss over 5 % for 30 s, during stage 1's bake."
    send: [{from: watch, to: me, label: "TRIGGER"}]
  - caption: "You put the line on the request at once: rolling back stage 1, stage 2 cancelled."
    send: [{from: me, to: trk, label: "trigger fired"}]
  - caption: "The revert of stage 1's merge goes through its own pull request, naming CHG-1021. The deploy applies edge1's file without the 200."
    send: [{from: me, to: pipe, label: "merge the revert"}, {from: pipe, to: e1, label: "apply"}]
    mark: {e1: {text: mark only, tone: ok}}
  - caption: "edge2 gets nothing from this change: no stage 2, no file changed. Its routes move back by themselves, over iBGP."
    mark: {e2: {text: never touched, tone: ok}}
  - caption: "A minute under the trigger, the post-check against CHG-1021's own pre-check, and the request closes as rolled back."
    send: [{from: me, to: trk, label: "post.json, rolled back"}]
```

### What happened

The Predict: `cust2`. Its requests still arrive through `isp2` and `edge2`, but after stage 1 the replies leave by
`edge1`, because both edges now prefer the local preference 200 path, and cross `isp1`'s congested peering. `cust1`'s
replies always went out through `isp1`, so it sees nothing.

The trigger fired while only stage 1 was out: stage 2 was
never merged, and `edge2`'s file never changed for CHG-1021. The revert removed one line from one file, CHG-1020's
mark stayed, and once `edge1` stopped setting 200, `edge2` went back to its own route through iBGP, with no change of
its own.

This is also where the canary's limit shows. `edge2` was never touched, yet its traffic moved, because iBGP carries
the canary's attributes to it. The canary kept the change small and the rollback short. It didn't keep `cust2` from
losing replies for the length of the bake.

```quiz
question: "The trigger fires during stage 1's bake of CHG-1021. sam suggests skipping to stage 2, the prepend on edge2, since 'the inbound half might balance it'. What do you do?"
choices:
  - text: "Roll back stage 1 now; stage 2 doesn't start, and a new plan is a new request"
    correct: true
    why: "The plan promotes only after a clean bake. Stage 2 would change a second router while customers are losing replies, on a guess."
  - text: "Run stage 2: finishing the change is faster than undoing half of it"
    why: "Then two routers are changed and the trigger is still firing. The known way back is the snapshot from before stage 1."
  - text: "Wait for the bake to end before deciding"
    why: "The trigger is the decision, written in advance: 30 s over 5 % means roll back, whatever the bake's length."
```

```quiz
question: "edge2's configuration was never changed by CHG-1021, yet its best path to 192.0.2.0/24 moved to edge1 during stage 1. Why?"
choices:
  - text: "edge1 sent its isp1 path to edge2 over iBGP with local preference 200, and edge2 prefers it to its own route at 100"
    correct: true
    why: "Local preference is carried to internal peers (RFC 4271 §5.1.5) and compared before the AS path. A canary on one BGP speaker can move another's choice."
  - text: "The pipeline deployed edge2's file too"
    why: "It sent the file, but the file was the same, so netapply had nothing to apply on edge2."
  - text: "isp2 withdrew 192.0.2.0/24 from edge2"
    why: "isp2's session stayed up and kept offering it; edge2 still had that path, it just lost on local preference."
```

```quiz
question: "Why does the revert of stage 1 keep CHG-1020's community on edge1?"
choices:
  - text: "git revert -m 1 undoes only what that one merge brought: the local-preference line, not the lines merged before it"
    correct: true
    why: "The revert is measured against the merge's first parent, main just before stage 1, which already held CHG-1020's route-map."
  - text: "Because the route-map is named FROM-ISP1 in both changes"
    why: "The name doesn't decide it; Git undoes the diff the merge brought, line by line."
  - text: "It doesn't: the revert removes the whole route-map"
    why: "Then CHG-1020, closed as done, would be undone by a rollback of another change. git show --stat HEAD shows one line removed."
```

## Implementation notes

- FRR applies a changed inbound route-map without the session going down. In this lab's recorded run, `edge1`'s path
  from `isp1` showed the new community within the deploy, every pre-check and post-check found all four BGP sessions
  Established, and no customer lost a probe during CHG-1020's stages.
- The deploy job sends all four routers' files on every push to `main`; the routers whose file didn't change apply
  nothing. That is why the diff's file list is the canary's population in this lab. A pipeline that deploys only the
  routers a commit touched would do the same with fewer calls.
- FRR advertises only its best path to a peer. After stage 1 of CHG-1021, `edge1`'s best path to `192.0.2.0/24` is
  its own path from `isp1`, so that is the one `edge2` receives and compares with its route from `isp2`.

## Summary

- A progressive rollout puts a change on a small part of the network first, so a bad change does less damage and has a shorter way back.
- Each stage was its own pull request that changed one router's file, and the diff's file list showed how far it reached.
- A bake asks two questions: did it hurt anything, and did it do what it should? The next stage starts only when both answers are good.
- CHG-1020 passed its bake on edge1, went on to edge2, and closed as done with a post-check that found no difference.
- CHG-1021's first stage moved the replies to cust2 onto isp1's congested peering, its trigger fired, and stage 2 never ran.
- The rollback removed one line from one file, and CHG-1020's mark stayed.
- A canary limits what you change, not always who feels it: internal BGP carried edge1's local preference to edge2, whose file was never touched.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Progressive rollout | putting a change on a small part of the system first, then widening it | Progressive rollout: the first change practice |
| Canary | a partial, time-limited deployment of a change, and its evaluation | A canary and its bake time |
| Bake time | how long the canary runs before anyone decides on the next stage | A canary and its bake time |
| Control | the part without the change, which the canary is compared with | A canary and its bake time |
| Imperfect isolation | the canary's behavior also reaching the parts that weren't changed | A canary and its bake time |
| Promote | to take the change to its next stage after a passed bake | Part 2 — Promote to edge2, then post-check |
| Route-map | a list of entries that a router applies to routes, here as they arrive from a provider | A route-map on an ISP session, and a BGP community |
| BGP community | a tag on a route, written as an AS number and a value | A route-map on an ISP session, and a BGP community |
| Local preference | a number that ranks a network's ways out; the higher one wins, and it travels to internal peers | Why a canary on one BGP router reaches the other |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check chg-canary
```

## Security lens

- An inbound route-map on a provider session is a security control as much as a policy: it decides which routes from
  outside the network are believed. A staged rollout of such a change keeps one provider's routes as they were while
  the other edge is tested.
- The rollback went through the same review and gate as the stage it undid, and every stage, its bake line and its
  revert are on the request with who did them and when. A hand edit on `edge1` would have left none of that.
- Communities set on the way in are only as trustworthy as the edge that sets them. A provider can send communities
  of its own, including ones in Copperleaf's AS; a policy that later acts on `64500:1001` should be sure that only
  Copperleaf's edges set it, for example by removing Copperleaf's own communities from what arrives before adding the
  mark.

## Further consideration

1. The bake here was 60 s. What would you need to know about this shop's traffic (its busy hours, how often each
   customer's traffic changes path) to choose a bake length for CHG-1021 on a real network?
2. CHG-1021's canary still made `cust2` lose replies for the length of the bake, because iBGP carried the change to
   `edge2`. How could the change be staged so that its first stage reaches fewer customers, for example by matching
   only some prefixes in stage 1?
3. The bake compared the canary against the trigger, not against a control. What would a comparison between `edge1`
   (canary) and `edge2` (control) look like in this network, and what would the SRE Workbook's warning about
   before/after evaluation say about the bake you ran?
4. CHG-1021's goal, cheaper transit, is still valid. What measurement, taken before a new request, would show which
   destinations `isp1` reaches without crossing its congested peering?


## Reference

- [Google SRE book, Introduction](https://sre.google/sre-book/introduction/), Change Management: "roughly 70% of outages are due to changes in a live system"; progressive rollouts, quick detection, safe rollback (Introduction, Concepts)
- [Google SRE Workbook, Canarying Releases](https://sre.google/workbook/canarying-releases/) (Alec Warner and Štěpán Davidovič, with Alex Hidalgo, Betsy Beyer, Kyle Smith and Matt Duftler): the definition of canarying, population and duration, the 30-minute example, metric selection, imperfect isolation, pausing and rolling back; What Is Canarying?, the coal-mine origin of the term and why tests can't find every defect before real traffic (Introduction, Concepts, Parts 1 and 3)
- [FRR docs, Route Maps](https://docs.frrouting.org/en/stable-10.4/routemap.html): permit entries and set actions; the default action is deny (Concepts, Part 1)
- [FRR docs, BGP](https://docs.frrouting.org/en/stable-10.4/bgp.html): `set community … additive`, `neighbor PEER send-community` enabled by default, higher local preference before shorter AS path (Concepts, Parts 1 and 3)
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html): the COMMUNITIES attribute, optional transitive, an AS number in the first two octets; authors Ravi Chandra and Paul Traina (cisco Systems) and Tony Li, August 1996; the Introduction, policy based only on prefixes or AS_PATH, grouping destinations to simplify configuration (Concepts)
- [RFC 4271 §5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5): local preference is included in every UPDATE to internal peers (Concepts, Part 3)
- [git-revert documentation](https://git-scm.com/docs/git-revert): a new commit that undoes one, `-m parent-number` for merges (Part 3)
- Copperleaf's tracker and tools in this lab: CHG-1020 and CHG-1021's fields (`ops/tracker` #2 and #3), `chg-watch` and `chg-check` (`/opt/copperleaf/tools` on `ctl`), `deploy.py` and `change-gate.py` in `netops/network` (Parts 1–3)
