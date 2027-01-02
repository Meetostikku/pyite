# Change troubleshooting

## Introduction

**What this lab is.** Changes go wrong in ways a window's checks don't always catch: a symptom shows up later, in
someone else's ticket, and the cause is somewhere in what changed.
This lab is troubleshooting practice for that: three tickets, each written by someone who saw a symptom, not a
cause. You find each cause, fix it the team's way, and close the ticket with evidence.

**Where it came from.** `chg-primer` tells where change management came from, and the labs before this one built
every tool you use here: the change request form, the pre-check and post-check, the pipeline's change gate, and a
revert through the pipeline.

**Where this lab fits.** This is the last lab of `ops-change`, after the window series and `chg-canary`. The next
module, `ops-oncall`, is about who gets paged when something breaks anyway.

## Before you start

- `chg-reading-window`: the change window, draining a router in Open Shortest Path First (OSPF), rollback triggers and rolling back first.
- `chg-window-request`, `chg-window-precheck`, `chg-window-run`, `chg-window-rollback`: the change request form, the pre-check and post-check, the pipeline's change gate, and a revert through the pipeline.
- Assumed: reading a router's OSPF and Border Gateway Protocol (BGP) command output, and Git's log and diffs.
- `cicd-pipe-runner`: which commit a pull request's run checks out.

## Scenario

It is the morning after a busy day at Copperleaf Outfitters. Three tickets wait for you in `ops/tracker`, each written by a colleague who saw a symptom, not a cause. Each one comes from a change: one planned for tonight, one that is refused, one that was rolled back yesterday. Find the cause of each, fix it the team's way (a change request, a pull request, the pipeline, or by hand where the team works by hand), and close it with the evidence the person who wrote the ticket would accept.

| Node | Role | Addresses |
|---|---|---|
| `ctl` | your workstation: `chg`, `chg-check`, `chg-watch`, `pr`, `/root/network` (your clone of netops/network), your Gitea token in `~/.config/gitea/token` | `eth1` `192.168.0.10/24` |
| `git` | Gitea with Gitea Actions and its runner, `http://git:3000/` (you: `you` / `you-lab-pw1`, test login for this lab only); sam, priya and lee answer as small programs | `eth1` `192.168.0.11/24` |
| `netbox` | NetBox, `http://netbox` (`admin` / `netbox-lab-pw`, test login) | `eth1` `192.168.0.20/24` |
| `edge1` | FRRouting (FRR) 10.4, autonomous system (AS) 64500, external Border Gateway Protocol (BGP) to isp1 | lo `10.255.0.1`; `eth2` `100.64.1.1/31`; `eth3` `10.0.0.0/31` to core1; `eth4` `10.0.0.6/31` to edge2 |
| `edge2` | FRR 10.4, AS 64500, external BGP to isp2 | lo `10.255.0.2`; `eth2` `100.64.2.1/31`; `eth3` `10.0.0.2/31` to core2; `eth4` `10.0.0.7/31` to edge1 |
| `core1` | FRR 10.4, the Harbor Street shop local area network (LAN) | lo `10.255.0.3`; `eth2` `10.0.0.1/31`; `eth3` `10.0.0.4/31` to core2; `eth4` `198.51.100.1/26` |
| `core2` | FRR 10.4, the Millbrook shop LAN | lo `10.255.0.4`; `eth2` `10.0.0.3/31`; `eth3` `10.0.0.5/31`; `eth4` `198.51.100.65/26` |
| `web1`, `web2` | the shop's web servers | `198.51.100.10` behind core1, `198.51.100.74` behind core2 |
| `isp1`, `isp2` | the providers, AS 64511 and AS 64512, peering with each other | `100.64.0.0/31` between them |
| `cust1`, `cust2` | customers behind isp1 and isp2; each asks web1 and web2 for `/healthz` every second | `203.0.113.10`, `192.0.2.10` |

The four Copperleaf routers run OSPF in area 0 on their point-to-point links (Hello 1 s, Dead 4 s); the link between the edges costs 100, so OSPF uses it only when the way through the cores is gone. The edges speak BGP to their providers and to each other on their loopbacks, and each offers the cores a default route.

Each router's management address on the ops LAN, `192.168.0.1` to `.4`, carries Secure Shell (SSH) (`ssh core2 '<command>'` from ctl lands in FRR's shell, `vtysh`, as netops) and the deploy application programming interface (API), netapply, on port 8080. Times in the tracker are in Coordinated Universal Time (UTC).

> **What's real here.** FRR, Gitea, Gitea Actions, Git and NetBox are the real programs, and every state you read comes from them. sam, priya and lee are rules of a small program on `git` (pyite-bots): sam reviews change requests and your pull requests, priya approves change requests, lee answers incidents.

## Concepts for this lab

### A method for a problem that came from a change

A ticket that follows a change has a suspect from the start. That helps, and it misleads: the change request says what someone meant to do, and the network holds what was done. The method is the same for each ticket:

1. **Read the ticket and the change request behind it.** Note what the plan says should be true now: what is drained, what is merged, what is undone.
2. **Ask the network, not the people.** The routers' running state, Git's history on `main`, the pipeline's runs and their logs. A colleague's comment is a claim; a router's configuration is a fact.
3. **Compare the plan with the facts, one party at a time.** The difference is the cause, or points at it.
4. **Fix it the way the team fixes that kind of thing.** A router's design goes through a pull request and the pipeline; a drain is operational state, set by hand in the window; whatever else you change goes through its own change request and a reviewed pull request.
5. **Confirm with the reporter's evidence**, and write it on the ticket and on the change request.

```mermaid
flowchart TD
  T[Ticket: a symptom after a change] --> P[Read the change request: what should be true now?]
  P --> F[Read the facts: routers, main's history, pipeline runs]
  F --> D{Plan and facts agree?}
  D -- no --> C[The difference is the cause, or the next place to look]
  D -- yes --> W[The change is not the cause: widen the search]
  C --> X[Fix it the team's way: by hand for a drain, a reviewed pull request for the rest]
  X --> V[Confirm with the reporter's evidence, then write it down]
```

### Where each piece of state lives

Each record answers one kind of question, and only that one. Read the record that owns the fact you need, not the one nearest to hand:

| Question | Where to ask |
|---|---|
| What a change request planned, and who said what | `chg show N`, or the issue in [Gitea](web:git:3000) |
| What the network looks like as a whole, drains included | `chg-check show` (the same snapshot the pre-check and post-check save) |
| What one router runs, advertises and selects | on the router: `show running-config`, `show ip ospf`, `show ip ospf database router`, `show bgp ipv4 unicast <prefix>`, `show ip route <prefix>` |
| Which way a packet goes | **Traceroute from cust2 to web1** and **Traceroute from web1 to cust2** in **Tests** |
| What the customers see | `chg-watch --once` (**What the customers see** in **Tests**) |
| What is on `main`, in which order, by whom | `git log --graph` in `/root/network` (**main's history** in **Tests**) |
| What a commit changed | `git show <commit>`; `git show <commit>:<file>` for a file as that commit has it |
| Why a pull request's check is red | `pr checks N`, then `pr runs` and `pr log JOB` |
| What the change gate reads | `tools/change-gate.py`, and the files of the commit the run checked out |

**The routers.** Two kinds of state live on a router. Its design (addresses, OSPF and BGP settings, policies) comes from `routers/<name>.conf` on `main`, deployed by the pipeline through netapply. A drain is the change window's state, set by hand in the window and never written in Git; netapply keeps it across deploys, and `chg-check` reports it on its `drained:` line.

In OSPF a drain is the stub router advertisement of RFC 6987 (Request for Comments 6987, OSPF Stub Router Advertisement): the router tells the others "not to use a specific router as a transit point but to still route to it" (RFC 6987, §1). As `chg-reading-window` showed on a run of `chg-window-drain`, `show ip ospf` on a drained router says `Originating stub / maximum-distance Router-LSA`, and its neighbors' `show ip ospf database router <its router ID>` lists its transit links at `Metric: 65535`.

**The pipeline.** netops/network's pipeline runs `tools/change-gate.py` before anything reaches a router: on every pull request (job `check`) and on every push to `main` (job `deploy`). It passes when three things hold, in this order, and prints `REFUSED:` with the reason at the first that doesn't:

1. the pull request's description has a line `Change: ops/tracker#N`;
2. that issue is open and carries `chg:approved`, `chg:standard` or `chg:emergency`;
3. no freeze in `change/freeze.yaml` is on now, unless the freeze's `allow:` list names the change's kind.

`main` takes nothing without one approval from someone other than the author and the check `pipeline / check (pull_request)` on the pull request's newest commit, and Gitea's **Dismiss stale approvals** is on (Gitea, Protected branches).

**The history.** `main` holds every commit that reached the routers, with its author and time. `git log --graph` draws that history, and `git show` opens one entry.

**The tracker.** Comments are what people said and when: a claim, worth comparing with the records above, not a fact about the network. The team's labels are its decisions, set out in `ops/tracker`'s README.

## Part 1 — Ticket 1: the drain before tonight's window

> **OPS-420, from sam.** "CHG-1010 is tonight: the technician powers core2 off at 04:00 UTC for the fan tray. jo drained core2 at lunch so the traffic is off it long before (see her comment on CHG-1010), and she's off now. I was about to give the go, and it doesn't look right to me: a traceroute from cust2 to web1 still goes through core2, and I expected it to go around. If core2 goes off like this, what happens to the shop's traffic? Can you look at it before tonight and make the network ready for CHG-1010 as the plan says?"

### Where to look

Read the ticket, the change request, and the snapshot the pre-check will compare against:

```bash on:ctl
chg show 5
chg show 2
chg-check show
```

Run **Traceroute from cust2 to web1** in **Tests**. Then ask the routers on and around that path what they advertise and what they select:

```on:core2
show ip ospf
show ip ospf database router 10.255.0.4
```

```on:edge2
show ip route 198.51.100.0/26
show ip ospf database router
```


```show
title: "What a drain on core2 does to cust2's way to web1"
text: "Step through it: cust2's request to web1 with nothing drained, then with core2 drained as CHG-1010 plans."
start:
  ports:
    edge2:eth4: {text: "cost 100", tone: muted}
simulate:
  - caption: "Nothing drained. cust2's request reaches Copperleaf at edge2, through isp2. To web1's LAN (198.51.100.0/26, on core1) the cheapest way is through core2: two core links, against the edge link at cost 100."
    send:
      - {path: [cust2, isp2, edge2, core2, core1, web1], label: "GET /healthz", color: "#e8590c"}
  - caption: "core2 is drained under router ospf. core2 floods a new Router-LSA in which its links to edge2 and core1 cost 65535. Its adjacencies stay Full."
    send:
      - {from: core2, to: edge2, label: "LS Update", color: "#1c7ed6"}
      - {from: core2, to: core1, label: "LS Update", color: "#1c7ed6"}
    ports:
      core2:eth2: {text: "65535", tone: warn}
      core2:eth3: {text: "65535", tone: warn}
  - caption: "Every router runs its shortest-path calculation again. For edge2, going on from core2 to core1 now costs 65535: the edge link at 100 wins. The request goes around core2."
    send:
      - {path: [cust2, isp2, edge2, edge1, core1, web1], label: "GET /healthz", color: "#e8590c"}
    ports:
      edge2:eth4: {text: "cost 100 · used", tone: ok}
  - caption: "web2, on core2's own LAN, still answers: a stub link keeps its cost. Tonight, when core2 powers off, only web2 goes away, and nothing that crosses core2 is lost."
    send:
      - {path: [cust2, isp2, edge2, core2, web2], label: "GET /healthz", color: "#e8590c"}
```

```show
title: "Live: OSPF between core1 and core2"
text: "Live, in Task 1: OSPF packets on core1–core2. Hellos arrive every second; when you turn a drain on or off on either router, it floods a new Router-LSA here as an LS Update, answered by an LS Ack."
live:
  link: core1:eth3
  filter: OSPF
  match: "LS Update|LS Ack"
```

**Predict.** The snapshot's `drained:` line and each router's `show ip ospf` give you one answer each. Before you read them, which router's Router-LSA would have to list `Metric: 65535` for sam's traceroute to look as he expected?

**Task 1.** Make the network ready for CHG-1010 as its plan says, then tell sam on OPS-420 what you found and what you changed (`chg comment 5 "..."`), and note the drain's state on CHG-1010 for tonight's engineer (`chg comment 2 "..."`). Test it with **Snapshot of the network now** and **Traceroute from cust2 to web1**.

**What the check confirms.** On each router, netapply's `/status` reports a drain exactly where CHG-1010's plan says; edge2's route to `198.51.100.0/26` leaves through `eth4`, the edge link, instead of through core2; and OPS-420 and CHG-1010 each have a comment from you.

## Part 2 — Ticket 2: an approved change the gate refuses

> **OPS-421, from sam.** "My pull request for CHG-1012 (the edge2 circuit description) can't merge: the pipeline's check is red, and the gate says `REFUSED`. priya approved CHG-1012 this morning and nothing is frozen that I know of: the holiday sale freeze ended last week. A description should go in any day. Can you find out why it's refused, fix what needs fixing the way we fix things, and get CHG-1012 merged and on edge2? It needs a review from someone other than me anyway."

### Where to look

Start where sam stopped: the pull request's checks, the run behind them, and what the gate printed.

```bash on:ctl
pr list
pr checks <the pull request's number>
pr runs 4
pr log <the check job's number>
chg show 4
```

Then read what the gate read, from the commit it read it in: the gate's code, and the files on sam's branch.

```bash on:ctl
cd /root/network && git fetch -q
sed -n '/^now = /,$p' tools/change-gate.py
git log --oneline -3 origin/sam/edge2-circuit-id
git show origin/sam/edge2-circuit-id:change/freeze.yaml
git log --format='%h %an %ad %s' --date=iso -- change/freeze.yaml
```


```show
title: "How the gate decides, call by call"
text: "One run of change-gate.py pr on a healthy pull request: what it asks, where, and what it prints."
simplifies: "The healthy path for an approved normal change with no freeze on; the job's checkout and the FRR dry run that follows are left out. Messages are the gate's own calls and printed lines."
scene:
  type: ladder
  from: "netops/network tools/change-gate.py and .gitea/workflows/pipeline.yaml in this lab"
  parties: [{job: "check job (runner)"}, {gitea: "Gitea API"}, {files: "checked-out commit"}]
simulate:
  - caption: "The job checks out gitea.sha, the pull request's newest commit, and runs the gate with the pull request's description in PR_BODY. The gate finds the line Change: ops/tracker#N in it."
    mark: {job: "Change: ops/tracker#N"}
  - caption: "It asks Gitea for that issue with ci's token (OPS_TOKEN), and prints its title, state and labels. Open, with chg:approved: a normal change, reviewed and approved."
    send:
      - {from: job, to: gitea, label: "GET /repos/ops/tracker/issues/N"}
      - {from: gitea, to: job, label: "open, chg:approved", color: "#2b8a3e", at: 0.7}
  - caption: "It reads change/freeze.yaml from the files of the commit it checked out, not from main, and compares each freeze's start and end with the time now, in UTC."
    send:
      - {from: job, to: files, label: "read change/freeze.yaml"}
      - {from: files, to: job, label: "each freeze: start, end, allow", color: "#2b8a3e", at: 0.7}
  - caption: "A freeze is on when start <= now < end. If one is on and its allow list doesn't name the change's kind (approved, here), the gate prints REFUSED with the freeze's name and dates and fails the step."
    mark: {files: {text: "start <= now < end?", tone: info}}
  - caption: "No freeze is on: the gate prints OK: ops/tracker#N is chg:approved, and no freeze stops it, and the job goes on to the dry run."
    mark: {job: {text: "OK", tone: ok}}
```

**Predict.** The gate checks three things in order and stops at the first that fails. From the line it printed in sam's run, which of the three failed, and which file or record holds the fact it read for that one?

**Task 2.** Get CHG-1012 merged and deployed to edge2 through the pipeline, with every freeze the team still plans left in force. Whatever you change on the way is a change like any other: it has its own change request (the form, or `chg open`), sam reviews it and priya approves it, and its pull request names it. Review sam's pull request yourself in [Gitea](web:git:3000) (**Files changed**, then **Review**, **Approve**). Close OPS-421 with what you found (`chg comment 6 "..."`, then `chg close 6`). Test it with **Open pull requests** and **Pipeline runs**.

**What the check confirms.** On `main`, the gate's data lets an approved change through today, and every freeze the team still plans is in force; what you changed on the way has a change request of your own, approved by priya, and a merged pull request that names it; sam's pull request from `sam/edge2-circuit-id` is merged; edge2 runs `description isp2 (AS64512) - circuit ISP2-MB-40117` on `eth2`; and OPS-421 is closed with your answer.

## Part 3 — Ticket 3: errors after a rollback

> **OPS-422, from priya.** "Customers on isp2's side are still getting errors from the shop this morning. jo told me CHG-1011 was rolled back yesterday when the probes went over its trigger, and cust1 looks fine, but our customer service line had two calls since then, both isp2 customers. Could you look? If CHG-1011 is really gone, I'd like to know what this is."

### Where to look

Measure first, then read what CHG-1011 meant to change and what main holds:

```bash on:ctl
chg-watch --once
chg show 3
cd /root/network && git fetch -q && git log --graph --format='%h %an %ad %s' --date=iso -8 origin/main
git show <a commit from that list>
```

Run **Traceroute from web1 to cust2** in **Tests**: the answers are the half of the conversation CHG-1011 was about. Then ask the edges how they choose the way to isp2's customers:

```on:edge2
show bgp ipv4 unicast 192.0.2.0/24
```

```on:edge1
show bgp ipv4 unicast 192.0.2.0/24
show running-config
```

In `show bgp ipv4 unicast <prefix>`, each path lists its attributes and FRR marks the best one. BGP first takes the paths with the highest degree of preference, then breaks any tie with criteria that "MUST be applied in the order specified", and stops "as soon as only one route remains" (RFC 4271, §9.1.2 and §9.1.2.2). So the attribute that decides is the first one in that order where the paths disagree.


```show
title: "Live: the shop's answers to cust2 on edge2's isp2 circuit"
text: "Live: web1's and web2's answers to cust2's probes, leaving Copperleaf on edge2 eth2 toward isp2. If none come, they leave somewhere else: find where. Play it again after Task 3: they cross here once more."
live:
  link: edge2:eth2
  after: 3
  filter: "tcp src port 80 and dst host 192.0.2.10"
  label: "answer → cust2"
  color: "#c2255c"
```

**Predict.** Read CHG-1011's **What changes** first. If CHG-1011 were completely gone, what would edge1's running configuration, `main`'s `routers/edge1.conf` and edge2's best path to `192.0.2.0/24` each show? Write the three down before you look.

**Task 3.** Finish CHG-1011's rollback through the pipeline (a branch, a pull request that names CHG-1011, sam's review, the merge), confirm with the probes and a post-check that cust2 is back to normal (`chg-check post CHG-1011`), then close CHG-1011 the way a rolled-back change ends, and answer priya on OPS-422 (`chg comment 7 "..."`). Test it with **What the customers see** and **BGP route on edge2 to isp2's customers**.

**What the check confirms.** edge2's best route to `192.0.2.0/24` goes to isp2 (`100.64.2.0`), and edge1's goes to edge2; `routers/edge1.conf` on `main` is as it was before CHG-1011, merged through a pull request that names CHG-1011; CHG-1011 has a post-check from you taken after that merge and is closed with `chg:rolled-back`; and OPS-422 has your answer.

## Summary

- A ticket that follows a change has a suspect from the start. That helps and misleads: the change request says what was meant, and the network holds what was done.
- Note what the plan says should be true now, read the facts from the records, and compare the two; the difference is the cause or points at it.
- If the plan and the facts agree, the change is not the cause, and the search widens.
- Each record answers one kind of question, so read the record that owns the fact you need, not the one nearest to hand.
- Fix a problem the way the team fixes that kind of thing, and treat anything else you change as a change of its own.
- Confirm with the evidence the reporter would accept, and write it on the ticket and the change request.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Claim | what someone says is true, to be checked against the records | A method for a problem that came from a change |
| Fact | what the records themselves show: the routers' running state, Git's history, the pipeline's runs | A method for a problem that came from a change |
| Design | a router's addresses, routing settings and policies, held in Git and deployed by the pipeline | Where each piece of state lives |
| Operational state | state set by hand for a window and never written in Git | A method for a problem that came from a change |
| Snapshot | what the pre-check and post-check save: the network as a whole at one moment | Where each piece of state lives |
| Change gate | the program the pipeline runs before anything reaches a router; it passes a change only when its conditions hold | Where each piece of state lives |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check chg-troubleshooting
```

## Security lens

- A drain is a lever over where traffic goes, applied by hand outside Git. Anyone with a login on a router can move traffic with it, so the snapshot's `drained:` line belongs in every pre-check, and `/var/log/frr/frr.log` and the SSH log say who did it and when.
- The change gate is only as strong as the data it reads. The files in netops/network that the gate reads and the `chg:` labels in the tracker are controls: changes to those files go through review like router changes, and the labels are worth restricting to the people whose decision they record.
- A green pipeline says that the steps ran, not that the network is where the plan says. Treat the post-check against the pre-check as the proof, and keep the snapshots attached to the change request where an auditor can find them.
- Approving a colleague's pull request is a second pair of eyes, not a formality: read the diff against its change request, as sam does for yours.

## Further consideration

1. sam noticed Ticket 1 because he read a traceroute before the go. What could `chg-check pre` compare against the change request by itself, so that a person reading output is not the only safeguard when the plan and the network disagree?
2. The pipeline checks router configurations with an FRR dry run before they deploy. Which of its other inputs deserve a check of their own before they are merged, what would such a check test, and who should see its result?
3. Each ticket closed with evidence its reporter would accept. For each of the three, what was that evidence, and which part of it would an auditor want attached to the change request?
4. The tracker has three ways for a change to end: `chg:done`, `chg:rolled-back` and `chg:failed`. Where would you draw the line between the last two, and who should decide which one a change gets?

## Reference

- [RFC 6987, OSPF Stub Router Advertisement](https://www.rfc-editor.org/rfc/rfc6987.html): §1 "not to use a specific router as a transit point but to still route to it"; §2 non-stub links at MaxLinkMetric, stub links unchanged (Concepts: the routers; Ticket 1)
- [FRR 10.4 documentation, OSPFv2](https://docs.frrouting.org/en/stable-10.4/ospfd.html): `max-metric router-lsa administrative`, the administrative Router-LSA drain (Concepts: the routers; Ticket 1)
- [RFC 4271, A Border Gateway Protocol 4 (BGP-4), §9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): §9.1.2 the highest degree of preference; §9.1.2.2 the tie-breaking criteria "applied in the order specified" (Ticket 3)
- [Gitea documentation, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): required approvals, Dismiss stale approvals, status checks on the pull request's head commit (Concepts: the pipeline; Ticket 2)
- [Git documentation, git-log](https://git-scm.com/docs/git-log): `--graph`, "a text-based graphical representation of the commit history" (Concepts: the history; Ticket 3)
