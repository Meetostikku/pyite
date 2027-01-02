# The window: drain core2, move its uplink, compare, close

## Introduction

**What the window is, and the problem it solves.** This lab is the change window itself: the time in which an
approved change is carried out, step by step, with the customers' traffic running throughout. CHG-1001 moves a
link on `core2`, and moving it takes `core2`'s uplink away for a few seconds. Traffic that crosses `core2` at that
moment would be lost, so the window drains `core2` first, moves the link through the pipeline, restores the drain
and checks that nothing else changed.

**Where it came from.** `chg-primer` tells where change management came from, and `chg-reading-window` tells where
the Open Shortest Path First (OSPF) drain, the stub router of Request for Comments (RFC) 3137 and RFC 6987, came from. One rule of this lab is
older than any tool in it: the National Institute of Standards and Technology (NIST) guide Special Publication (SP) 800-128 says a change
is not closed until it is verified "that the change was implemented correctly" (§3.3.2). Part 3 does that, and
updates NetBox with where the addresses are now.

**Where this lab fits.** This is the third lab of the window series in `ops-change`, after `chg-window-request`
wrote CHG-1001 and `chg-window-precheck` called go. `chg-window-rollback` runs the next change in the queue, whose
window doesn't go to plan.

## Before you start

- `chg-window-precheck`: CHG-1001 has a clean pre-check in `~/changes/CHG-1001/pre.json` and your `/go`. Next lab
  starts each lab of this series from the reference state, so the numbers in this workbook are the ones you get.
- `chg-reading-window`: draining with Open Shortest Path First (OSPF) max-metric, waiting for the drain to settle, and the post-check.
- Assumed: working with a Git branch and a pull request, and what an OSPF adjacency is. A **stub link** is a router's
  own network with no other router on it; a **transit link** leads to another router.
- `cicd-pipe-deploy` (optional): a pull request, its checks and the deploy that follows the merge.

## Scenario

Go is given. In the next hour you carry out CHG-1001 exactly as its plan says: drain `core2`, move the
`edge2`–`core2` link to the spare pair through the pipeline, restore `core2`, and show with the post-check that
the only difference is the one you intended.

`cust1` and `cust2` probe the shop every second all the way through. What you watch is the rollback trigger: probe
loss over 5 % for 30 s, or a Border Gateway Protocol (BGP) session to an Internet service provider (ISP) down.

In the table, AS is an autonomous system and LAN a local area network.

| Node | Role | Before CHG-1001 | After |
|---|---|---|---|
| `edge2` | Internet edge, AS 64500 | eth3 `10.0.0.2/31` → core2, eth5 spare | eth5 `10.0.0.2/31`, eth3 retired |
| `core2` | Millbrook core, OSPF area 0 | eth2 `10.0.0.3/31` → edge2, eth5 spare | eth5 `10.0.0.3/31`, eth2 retired |
| `core1` | Harbor Street core | eth2 `10.0.0.1/31` → edge1, eth3 `10.0.0.4/31` → core2, eth4 `198.51.100.1/26` | unchanged |
| `edge1` | Internet edge, AS 64500 | eth3 `10.0.0.0/31` → core1, eth4 `10.0.0.6/31` → edge2 (cost 100) | unchanged |
| `web1`, `web2` | the shop, behind `core1` and `core2` | `198.51.100.10`, `198.51.100.74` | unchanged |
| `ctl`, `git`, `netbox` | your workstation, Gitea and its pipeline, NetBox | ops LAN `.10`, `.11`, `.20` | unchanged |

## Concepts for this lab

### Drain first: OSPF max-metric

Moving the link takes `core2`'s uplink away for a few seconds. Traffic that crosses `core2` at that moment, such as
`cust2`'s probes to `web1`, would be lost. A **drain** moves that traffic away first, while `core2` still forwards.

OSPF's tool for it is the stub router advertisement, whose aim is "not to use a specific router as a
transit point but to still route to it" (Request for Comments (RFC) 6987 §1). The drained router re-advertises its
Router link-state advertisement (LSA), the list of its links, with "the cost of all non-stub links" set to
MaxLinkMetric, 65535 (RFC 6987 §2). Other routers then avoid paths
through it; its own networks, such as `web2`'s LAN, are still reached through it.

In FRRouting (FRR) the command goes under `router ospf`: `max-metric router-lsa administrative`. FRR's docs: other
routers "will avoid calculating transit paths through the router while still being able to reach networks through
the router", and the administrative form stays on "indefinitely" until you remove it.

### A drain is not finished when it is typed

The other routers must receive the new LSA, run their shortest-path calculation again and install the new paths.
Until they have, the traffic is still on `core2`. So you wait, and you know the wait is over by looking where the
traffic decides: on `edge2`, the route to `web1`'s LAN should leave through `edge1`, not `core2`.

### The change itself goes through the pipeline

The link move is a change to `routers/core2.conf` and `routers/edge2.conf` in `netops/network`. The pipeline's
check job runs the change gate (is the change request open and approved, is a freeze on?) and a dry run on each
router; `main` is protected and needs sam's approval and that check.

Once the pull request is merged, the deploy job sends each file to its router's deploy application programming
interface (API), which applies only the difference with FRR's `frr-reload.py`, and keeps a drain it finds.

## Part 1 — Open the window and drain core2

### Why

Today `edge2` reaches `web1`'s LAN, `198.51.100.0/26`, through `core2`: across `edge2 eth3`, then `core2`–`core1`.
That is the path the move interrupts. The other way, `edge2`–`edge1`–`core1`, costs more: the `edge1`–`edge2`
link is set to cost 100, a last resort, while the core links keep FRR's automatic cost. OSPF won't use it until
`core2`'s transit costs more still.

### How

Mark the window open on the change request (`chg:in-progress`), tell priya, then drain. Before and after the drain,
read `edge2`'s route to `198.51.100.0/26`: the next hop should move from `10.0.0.3` (`core2`, via `eth3`) to
`10.0.0.6` (`edge1`, via `eth4`).

```show
title: "core2 drains: cust2's probes to web1 move to edge1"
text: "The path from edge2 to web1's LAN, before and after max-metric on core2."
simplifies: "One probe each way, before and after; costs from the routers' configurations (edge1–edge2 set to 100, the others FRR's automatic cost). The route change itself is in Task 1's output."
simulate:
  - caption: "Before: cust2's probe to web1 enters at edge2 and crosses core2 to core1: two core links cost less than the 100 of the edge1–edge2 link alone."
    send:
      - {path: [cust2, isp2, edge2, core2, core1, web1], label: "GET /healthz", color: "#e8590c"}
  - caption: "core2 runs max-metric. Its Router-LSA now gives its links to edge2 and core1 the cost 65535; the adjacencies stay Full."
    ports: {core2:eth2: {text: "65535", tone: warn}, core2:eth3: {text: "65535", tone: warn}}
    send:
      - {from: core2, to: edge2, label: "Router-LSA, max-metric", color: "#1c7ed6"}
      - {from: core2, to: core1, label: "Router-LSA, max-metric", color: "#1c7ed6"}
  - caption: "edge2 recomputes: through core2 now costs more than 65535, through edge1 a little over 100. The probe goes edge2, edge1, core1."
    send:
      - {path: [cust2, isp2, edge2, edge1, core1, web1], label: "GET /healthz", color: "#e8590c"}
  - caption: "web2 is still reached through core2: its LAN is a stub link, which keeps its cost. Only web2's traffic still needs core2's uplink."
    send:
      - {path: [cust2, isp2, edge2, core2, web2], label: "GET /healthz", color: "#e8590c"}
```

**Predict.** After the drain, does `cust2` reach `web2` through `edge1` and `core1`, or still over the link you are
about to move?

**Task 1.** Open the window, tell priya, drain `core2`, wait for `edge2` to move, and record the drained state in
the change's folder:

```bash on:ctl
N=$(chg number CHG-1001)
chg label "$N" add chg:in-progress
chg comment "$N" "Window open: draining core2 now. priya, I'll tell you when it closes."
ssh -n edge2 'show ip route 198.51.100.0/26'
ssh -n core2 'configure terminal
router ospf
 max-metric router-lsa administrative
end'
sleep 5; ssh -n edge2 'show ip route 198.51.100.0/26'
chg-check show | tee ~/changes/CHG-1001/drained.txt
chg-watch --once
```

| Part | Meaning |
|---|---|
| `chg label N add chg:in-progress` | the change request's state: the window is open |
| `ssh core2 'configure terminal …'` | the quoted lines, typed into `core2`'s `vtysh` |
| `max-metric router-lsa administrative` | advertise `core2`'s transit links at 65535 until removed |
| `show ip route 198.51.100.0/26` | `edge2`'s route to `web1`'s LAN: protocol, metric, next hop and interface |
| `chg-check show \| tee FILE` | the snapshot of now, printed and saved: evidence of the drain for the record |

```show
title: "edge2's route to web1's LAN, before and after the drain"
text: "Where the traffic decides: edge2's next hop for 198.51.100.0/26."
simplifies: "Four commands of Task 1, each output whole."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-window-run, PYITE run 2026-12-24"}
simulate:
  - caption: "Before the drain: through core2, out of eth3."
    run:
      cmd: "ssh -n edge2 'show ip route 198.51.100.0/26'"
      out: |
        Routing entry for 198.51.100.0/26
          Known via "ospf", distance 110, metric 30, best
          Last update 00:01:14 ago
          * 10.0.0.3, via eth3, weight 1
      hl: {"* 10.0.0.3, via eth3": info}
  - caption: "After max-metric on core2: through edge1, out of eth4, at a higher metric."
    run:
      cmd: "ssh -n edge2 'show ip route 198.51.100.0/26'"
      out: |
        Routing entry for 198.51.100.0/26
          Known via "ospf", distance 110, metric 120, best
          Last update 00:03:10 ago
          * 10.0.0.6, via eth4, weight 1
      hl: {"metric 120": warn, "* 10.0.0.6, via eth4": warn}
  - caption: "The snapshot says so too: core2 drained, every adjacency still Full."
    run:
      cmd: "chg-check show | tee ~/changes/CHG-1001/drained.txt"
      out: |
        Snapshot 2026-12-25T00:39:38Z
        - OSPF adjacencies: 8, not Full: none
        - BGP sessions: 4, not Established: none
        - routes selected: edge1 22, edge2 22, core1 18, core2 18
        - drained: core2 (ospf max-metric)
        - cust1 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        - cust2 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
      hl: {"drained: core2 (ospf max-metric)": warn, "not Full: none": ok}
  - caption: "And the customers saw nothing: no loss over the last 30 s."
    run:
      cmd: chg-watch --once
      out: "00:39:41Z  shop loss over the last 30s: cust1   0.0% (0/30)   cust2   0.0% (0/30)"
      hl: {"cust1   0.0%": ok, "cust2   0.0%": ok}
```

### What happened

`edge2` now sends `cust2`'s traffic for `web1` through `edge1`, and `chg-check show` lists `core2` as drained, while
every adjacency is still `Full`. The Predict: still over the link you will move. `web2`'s LAN hangs off `core2` alone
and is a stub link, so the drain leaves its path as it was: the cheapest way in is still `edge2`–`core2`. That is
the part of the shop the move will touch, and why the shop as a whole stays up: `cust2`'s probe counts the shop up
when `web1` *or* `web2` answers, and `web1` no longer needs `core2`.

```quiz
question: "core2 is drained. Why does edge2 still reach web2 through the edge2-core2 link?"
choices:
  - text: "web2's LAN is a stub link of core2; max-metric raises only the transit links, so the direct way in stays the cheapest"
    correct: true
    why: "RFC 6987 sets the non-stub links to MaxLinkMetric. A network on the drained router is still reached through it."
  - text: "The drain hasn't settled yet"
    why: "The route to web1's LAN has already moved; web2's stays because of the link type, not the timing."
  - text: "max-metric only affects BGP"
    why: "It is an OSPF setting: core2's Router-LSA carries the new costs."
```

## Part 2 — Move the link through the pipeline

### Why

You could type the new addresses on both routers in a minute. Then Git would still say `eth2` and `eth3`, and the
next deploy would put them back, in the middle of somebody else's change. The move goes in as a pull request, so
the routers, the record and the change request agree.

### How

On a branch of `/root/network`: on `core2`, the address `10.0.0.3/31` and its four OSPF lines leave `eth2` for
`eth5`; on `edge2`, `10.0.0.2/31` and its OSPF lines leave `eth3` for `eth5`. The descriptions change with them.
`pr open TITLE 5` pushes the branch and opens the pull request with the line `Change: ops/tracker#5`, which the
change gate reads. sam approves within seconds; `pr merge` waits for his approval and the check, then merges, and
the deploy job applies `edge2` and `core2`.

```show
title: "From the branch to the routers"
text: "The pull request's way through the pipeline, and what the deploy does to the adjacency."
simplifies: "The job names are the pipeline's; the run's times and logs are the next card's capture."
scene:
  type: lanes
  from: "chg-window netops/network: .gitea/workflows/pipeline.yaml and tools/change-gate.py"
  lanes: [{pr: pull request}, {main: push to main}, {net: edge2 and core2}]
  slots: [{gate: change gate}, {dry: dry run}, {merge: "review, merge"}, {apply: deploy}]
simulate:
  - caption: "The check job asks the change gate: does the description name an open, approved change request, and is no freeze on? CHG-1001 is chg:approved."
    pins: {now: gate}
    mark: {pr.gate: {text: "OK: #5 chg:approved", tone: ok}}
  - caption: "Then each router dry-runs its new file: FRR must accept it. The check is green."
    pins: {now: dry}
    mark: {pr.dry: {text: FRR accepts, tone: ok}}
  - caption: "sam approves; the protected branch has its approval and its check, so the merge goes through."
    pins: {now: merge}
    mark: {pr.merge: {text: "sam: approved", tone: ok}, main.merge: {text: merged, tone: info}}
  - caption: "The push to main runs the gate again (the change request must still be open), then deploys. edge2 moves first, core2 a moment later; the adjacency comes up on eth5."
    pins: {now: apply}
    mark: {main.gate: {text: gate OK, tone: ok}, main.apply: {text: deploy, tone: info}, net.apply: {text: "Full on eth5", tone: ok}}
```

**Predict.** `edge2` is deployed a moment before `core2`. In between, how does `cust2` reach `web2`?

**Task 2.** Make the change on a branch, open the pull request for CHG-1001, merge it, and watch the deploy:

```bash on:ctl
cd /root/network && git switch main && git pull -q && git switch -c chg-1001-core2-eth5
python3 - <<'PY'
from pathlib import Path
ospf = " ip ospf network point-to-point\n ip ospf hello-interval 1\n ip ospf dead-interval 4\n ip ospf area 0\n"
c = Path("routers/core2.conf"); s = c.read_text()
s = s.replace("interface eth2\n description edge2\n ip address 10.0.0.3/31\n" + ospf,
              "interface eth2\n description retired by CHG-1001: facilities pull the optic\n")
s = s.replace("interface eth4\n", "interface eth5\n description edge2 (CHG-1001)\n ip address 10.0.0.3/31\n" + ospf + "!\ninterface eth4\n")
c.write_text(s)
e = Path("routers/edge2.conf"); s = e.read_text()
s = s.replace("interface eth3\n description core2\n ip address 10.0.0.2/31\n" + ospf,
              "interface eth3\n description retired by CHG-1001: facilities pull the optic\n")
s = s.replace("interface eth5\n description spare: second port to core2 (patched for CHG-1001)\n",
              "!\ninterface eth5\n description core2 (CHG-1001)\n ip address 10.0.0.2/31\n" + ospf)
e.write_text(s)
PY
git diff
git commit -qam "core2, edge2: the edge2-core2 link on eth5 (CHG-1001)"
pr open "core2: uplink to edge2 on eth5 (CHG-1001)" "$(chg number CHG-1001)"
pr checks 3
pr merge 3
```

In another terminal on `ctl`, keep `chg-watch` running while the deploy happens; **Ctrl-C** ends it. When the push
run is done, look at the adjacency:

```bash on:ctl
pr runs 2
ssh -n core2 'show ip ospf neighbor'
```

`pr open` printed `#3`: your pull request comes after sam's (#1) and jo's (#2). `pr checks 3` lists the check job's
state and sam's review; `pr log <job>` with a job number from `pr runs` prints a job's log, where the gate's line
starts `OK:` or `REFUSED:`.

```show
title: "The deploy, from the pipeline and from the customers"
text: "The gate's verdict, the deploy, and what chg-watch and core2 show after it."
simplifies: "Each output trimmed: pr runs 2 to the push run, its title cut (…); core2's neighbor table to the columns up to Interface. chg-watch is one reading after the deploy."
scene: {type: terminal, host: "root@ctl: /root/network", prompt: "#", from: "captured: chg-window-run, PYITE run 2026-12-24"}
simulate:
  - caption: "The pull request's check passed: the gate found CHG-1001 open and chg:approved, no freeze on. sam approved it."
    run:
      cmd: pr checks 3
      out: |
        pull request #3, head 8f8a842cde:
          check  pipeline / check (pull_request): success (Successful in 2s)
          check  pipeline / deploy (pull_request): skipped (Skipped)
          review sam: APPROVED on 8f8a842cde
      hl: {"check (pull_request): success": ok, "review sam: APPROVED": ok}
  - caption: "The end of that check job's log (job 7): core2's new eth5 lines, then Job succeeded."
    run:
      cmd: "pr log 7 | grep -v '^::' | tail -12"
      out: |
        …
        interface eth5
         ip ospf area 0
        exit
        Cleaning up container for job check
        Job succeeded
      hl: {"Job succeeded": ok}
  - caption: "The merge's push run: the deploy job succeeded and sent the two files to core2 and edge2."
    run:
      cmd: pr runs 2
      out: |
        run 5: push main, d165328634 Merge pull request 'core2: uplink to edge2 on eth5 (CHG-1001)' …
            job 9 check: completed skipped
            job 10 deploy: completed success
      hl: {"job 10 deploy: completed success": ok}
  - caption: "After the deploy, the customers' loss of the shop over the last 30 s: none, under the trigger's 5 %."
    run:
      cmd: chg-watch --once
      out: "00:43:17Z  shop loss over the last 30s: cust1   0.0% (0/30)   cust2   0.0% (0/30)"
      hl: {"cust2   0.0%": ok}
  - caption: "core2's neighbor edge2 (10.255.0.2) is Full again, now on eth5."
    run:
      cmd: "ssh -n core2 'show ip ospf neighbor'"
      out: |
        Neighbor ID     Pri State           Up Time         Dead Time Address         Interface
        10.255.0.3        1 Full/-          8m10s              3.694s 10.0.0.4        eth3:10.0.0.5
        10.255.0.2        1 Full/-          3m09s              3.560s 10.0.0.2        eth5:10.0.0.3
      hl: {"eth5:10.0.0.3": ok}
```

```show
title: "OSPF on the new link"
text: "Live, after Task 2: OSPF on core2 eth5, the port the deploy gave 10.0.0.3/31. Each dot is a Hello, one a second each way (hello-interval 1); before the move nothing crossed this link."
live:
  link: core2:eth5
  filter: OSPF
  match: Hello
  after: 2
simulate:
  - caption: "core2 sends a Hello out of eth5 every second, naming edge2 (10.255.0.2) as a neighbor it hears."
    send: [{from: core2, to: edge2, label: "Hello, nbr 10.255.0.2", color: "#1c7ed6"}]
    ports: {core2:eth5: {text: Full, tone: ok}}
  - caption: "edge2 answers on its eth5 the same way. If four seconds pass without one (dead-interval 4), the adjacency ends."
    send: [{from: edge2, to: core2, label: "Hello, nbr 10.255.0.4", color: "#1c7ed6"}]
    ports: {edge2:eth5: {text: Full, tone: ok}}
```

### What happened

The gate let the pull request through because CHG-1001 is open and approved, and it let the merge deploy for the
same reason: close the change request too early and the deploy job refuses. `core2`'s adjacency to `edge2` now runs
on `eth5`, and `edge2 eth3` and `core2 eth2` hold no address. Once facilities pull the optic, nothing will notice.

The Predict: through `edge1` and `core1`. When `edge2`'s address leaves `eth3`, its adjacency there ends at once,
and the only way left to `web2`'s LAN is `edge2`–`edge1`–`core1`–`core2`, a path that ends at `core2`'s stub and
so is not affected by the drain. When `core2` gets its address on `eth5` and the adjacency forms (its hello comes
every second), the direct path returns. The drain is still on through all of it: the deploy kept it.

```quiz
question: "A teammate suggests closing CHG-1001 as soon as the pull request is merged, to save time. What would happen?"
choices:
  - text: "The deploy job's change gate would refuse: a closed change request can't deploy anything more"
    correct: true
    why: "The push run asks the gate again; tools/change-gate.py fails a change request that is not open."
  - text: "Nothing: the merge already deployed the change"
    why: "The merge only starts the push run. The deploy job runs the gate before it applies anything."
  - text: "The pull request would be reverted"
    why: "Nothing reverts it automatically; the routers would just not get the merged files."
```

## Part 3 — Restore, post-check, record and close

### Why

The change is in, but the window isn't over. `core2` is still drained, and a drain someone forgets is a fault
waiting for the next failure. Then the post-check: NIST SP 800-128 (a National Institute of Standards and
Technology guide) says a change is not closed until it is verified "that the change was implemented correctly". And
the records: NetBox must say where the addresses are now. SP 800-53's CM-8(1) asks to "Update the inventory of
system components as part of component installations, removals, and system updates".

### How

Undrain with `no max-metric router-lsa administrative`, and wait until `edge2`'s route to `web1`'s LAN goes through
`core2` again. `chg-check post CHG-1001` takes the same snapshot as the pre-check, saves `post.json`, and lists every
difference from `pre.json`. The ones to expect are the intended ones: two adjacencies on a new interface, and the
routes that now leave by `eth5`. Anything else is a question to answer before closing.

In NetBox, an Internet Protocol (IP) address is
assigned to an interface by two fields, `assigned_object_type` and `assigned_object_id`, and a `PATCH` changes only
the fields it sends (NetBox docs, the representational state transfer (REST) API).

```show
title: "What the post-check should and should not find"
text: "The comparison of post.json with pre.json, read line by line."
simplifies: "Kinds of difference from chg-check's comparison (ospf, bgp, route, drain); the run's own list is in Task 3's output."
scene:
  type: table
  from: "chg-window chg-check: what diff() compares"
tables:
  "post against pre":
    columns: [difference, "expected?", why]
    rows:
      - ["ospf: core2 eth2 → eth5", "yes", the intended change]
      - ["ospf: edge2 eth3 → eth5", "yes", the intended change]
      - ["route: ... via ...%eth5", "yes", "routes follow the link"]
      - ["drain: core2 ...", "no", "restore not done"]
      - ["bgp: ... state", "no", "a session changed"]
simulate:
  - caption: "The adjacency between core2 and edge2 is Full on both sides, on new interfaces. That is CHG-1001."
    mark: {"post against pre": {"ospf: core2 eth2 → eth5": ok, "ospf: edge2 eth3 → eth5": ok}}
  - caption: "Routes that crossed the old link now name eth5 as their interface: a consequence of the change, also expected."
    mark: {"post against pre": {"route: ... via ...%eth5": ok}}
  - caption: "A drain line means core2 was not restored before the post-check: undrain, then take it again."
    mark: {"post against pre": {"drain: core2 ...": bad}}
  - caption: "A BGP line means a session differs from the snapshot. Nothing in CHG-1001 touches BGP, so it must be explained before closing."
    mark: {"post against pre": {"bgp: ... state": bad}}
```

**Predict.** The post-check lists route differences on `edge2` and `core2`, not only the two adjacencies. Is that a
reason to roll back?

**Task 3.** Restore `core2`, wait for the traffic to come back, and take the post-check:

```bash on:ctl
ssh -n core2 'configure terminal
router ospf
 no max-metric router-lsa administrative
end'
sleep 5; ssh -n edge2 'show ip route 198.51.100.0/26'
until chg-watch --for 60 --once; do sleep 10; done
chg-check post CHG-1001
```

```show
title: "CHG-1001's post-check"
text: "The snapshot after the restore, and its differences from the pre-check."
simplifies: "chg-check post's output trimmed: the attachment line, and 10 of its 16 differences, all route lines of the same kind."
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "captured: chg-window-run, PYITE run 2026-12-24"}
simulate:
  - caption: "After the restore, edge2 reaches web1's LAN through core2 again, now out of eth5."
    run:
      cmd: "ssh -n edge2 'show ip route 198.51.100.0/26'"
      out: |
        Routing entry for 198.51.100.0/26
          Known via "ospf", distance 110, metric 30, best
          Last update 00:00:10 ago
          * 10.0.0.3, via eth5, weight 1
      hl: {"* 10.0.0.3, via eth5": ok}
  - caption: "The post-check: the same snapshot as the pre-check, nothing drained."
    run:
      cmd: chg-check post CHG-1001
      out: |
        Snapshot 2026-12-25T00:43:37Z
        - OSPF adjacencies: 8, not Full: none
        - BGP sessions: 4, not Established: none
        - routes selected: edge1 22, edge2 22, core1 18, core2 18
        - drained: none
        - cust1 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        - cust2 probe loss, last 60 s: shop 0.0%, web1 0.0%, web2 0.0%
        saved /root/changes/CHG-1001/post.json
      hl: {"drained: none": ok}
  - caption: "Then what differs: the two adjacencies on their new interfaces, and routes that now leave by eth5. No drain line, no bgp line."
    run:
      out: |
        Compared with the pre-check:
          ospf: core2→10.255.0.2 interface eth2 → eth5
          ospf: edge2→10.255.0.4 interface eth3 → eth5
          route: edge2 0.0.0.0/0: ospf via 10.0.0.3%eth3 → ospf via 10.0.0.3%eth5
          route: edge2 198.51.100.0/26: ospf via 10.0.0.3%eth3 → ospf via 10.0.0.3%eth5
          route: core2 0.0.0.0/0: ospf via 10.0.0.2%eth2 → ospf via 10.0.0.2%eth5
          route: core2 10.255.0.2/32: ospf via 10.0.0.2%eth2 → ospf via 10.0.0.2%eth5
      hl: {"interface eth2 → eth5": ok, "interface eth3 → eth5": ok}
```

**Task 4.** Move the two addresses in NetBox to `eth5`, then close CHG-1001 with its outcome and tell priya:

```bash on:ctl
. /etc/copperleaf/env; H="Authorization: Bearer $NETBOX_TOKEN"
for m in core2:10.0.0.3/31 edge2:10.0.0.2/31; do
  d=${m%%:*}; a=${m#*:}
  ip=$(curl -sS -H "$H" "$NETBOX_URL/api/ipam/ip-addresses/?address=$a" | jq -r '.results[0].id')
  if=$(curl -sS -H "$H" "$NETBOX_URL/api/dcim/interfaces/?device=$d&name=eth5" | jq -r '.results[0].id')
  curl -sS -H "$H" -H "Content-Type: application/json" -X PATCH "$NETBOX_URL/api/ipam/ip-addresses/$ip/" \
    -d "{\"assigned_object_type\": \"dcim.interface\", \"assigned_object_id\": $if}" \
    | jq -r '"\(.address) on \(.assigned_object.device.name) \(.assigned_object.name)"'
done
N=$(chg number CHG-1001)
chg comment "$N" "Done. The edge2-core2 link runs on eth5 at both ends; core2 drained for the move and restored; the post-check differs from the pre-check only by the link's interfaces and the routes over it (post.json attached). Probe loss stayed under the trigger. NetBox updated. Follow-up for facilities: pull the optic in edge2 eth3 / core2 eth2, then remove that cable in NetBox. priya: the window is closed."
chg label "$N" rm chg:in-progress; chg label "$N" add chg:done
chg close "$N"
```

| Part | Meaning |
|---|---|
| `ip-addresses/?address=$a` | find the address's NetBox object by its value |
| `interfaces/?device=$d&name=eth5` | the target interface's object |
| `PATCH …/ip-addresses/<id>/` with `assigned_object_*` | reassign the address to that interface, leaving its other fields alone |
| `chg label N rm …` / `add chg:done` | the change request's last state: done |

### What happened

`core2` carries transit again, and `post.json` sits next to `pre.json` on CHG-1001 with the list of differences.
The Predict: no. The routes on `edge2` and `core2` that used the old link now name `eth5` as their interface:
the link prefix `10.0.0.2/31` itself, and the routes each learns from the other across it. That is the intended
change, seen in the route tables. A difference is a reason to roll back only if it crosses the trigger or wasn't
intended; neither is the case.

CHG-1001 closes as done, with the
evidence on it, and NetBox matches the network. The cable record for the old optic stays until facilities have
pulled it: that is their follow-up, written on the change.

```quiz
question: "The post-check is clean and NetBox is updated, but you forgot to undrain core2 before closing CHG-1001. Why does it matter?"
choices:
  - text: "core2 carries no transit: if core1 or the edge1-edge2 path fails, traffic has worse paths, and the next pre-check shows a drain nobody owns"
    correct: true
    why: "An administrative max-metric stays until removed; the network runs with less spare capacity than anyone thinks."
  - text: "It doesn't: deploys remove drains"
    why: "Copperleaf's deploy API keeps a drain it finds, on purpose. Only the window's engineer removes it."
  - text: "The post-check would have failed the deploy"
    why: "The post-check compares and reports; it changes nothing and doesn't stop deploys. It would show the drain as a difference."
```

## Summary

- You drained core2 first, and edge2's route to web1's LAN moved to edge1 before any link was touched.
- The drain left web2's path alone: its LAN is a stub link of core2, still reached over the link you were about to move.
- The link moved through a pull request, so the routers, Git and the change request agree afterward.
- The change gate ran on the pull request and again on the merge, which is why the change request stays open until the deploy is done.
- The deploy kept the drain it found, so undoing it was your job, as part of the window.
- The post-check differed from the pre-check only by the link's interfaces and the routes over it, which is the change you intended.
- CHG-1001 closed as done with both snapshots on it, and NetBox was updated in the same window.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Drain | moving traffic off a router first, while it still forwards | Drain first: OSPF max-metric |
| Max-metric | the setting that advertises a router's transit links at 65535 until it is removed | Drain first: OSPF max-metric |
| Stub link | a router's own network, which keeps its cost during the drain | Part 1 — Open the window and drain core2 |
| Change gate | the pipeline step that asks whether the change request is open and approved and no freeze is on | The change itself goes through the pipeline |
| Dry run | each router testing its new file before anything is applied | The change itself goes through the pipeline |
| Deploy job | the job that sends the merged files to the routers, where only the difference is applied | The change itself goes through the pipeline |
| Post-check | the pre-check's snapshot taken again, with every difference listed | Part 3 — Restore, post-check, record and close |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check chg-window-run
```

## Security lens

- A drain is a powerful lever: anyone who can type `max-metric router-lsa administrative` on a core can move the
  traffic of the whole site. Who may log in to `vtysh` on the routers is part of change control too.
- The pipeline deploys only with an open, approved change request. A merge that comes without one is refused at the
  gate; `pr runs` and the job logs show every refusal with its reason.
- NetBox drives the next change's blast radius and the documentation. An address left on the old interface in
  NetBox is a wrong answer waiting for the next engineer: update the record in the same window.

## Further consideration

1. The drain covered `web1`'s traffic but not `web2`'s, which needs `core2`'s uplink whatever you do. What would it
   take to make the move invisible to `web2`'s customers too, and is it worth it for a few seconds?
2. The post-check compares route lists, so a moved link always shows differences. How would you write a post-check
   that knows which differences a change intends, so that a reviewer reads only the unexpected ones?

## Reference

- [RFC 6987, OSPF Stub Router Advertisement](https://www.rfc-editor.org/rfc/rfc6987.html): §1 not a transit point but still routed to; §2 non-stub links set to MaxLinkMetric (Concepts, Part 1)
- [FRR 10.4 documentation, OSPFv2](https://docs.frrouting.org/en/stable-10.4/ospfd.html): `max-metric router-lsa administrative`, transit paths avoided while networks stay reachable, enabled administratively and indefinitely; `ip ospf dead-interval` (Concepts, Parts 1 and 2)
- [Gitea docs, Protected branches](https://docs.gitea.com/usage/access-control/protected-branches/): required approvals, status checks that must pass, push disabled (Concepts, Part 2)
- [NIST SP 800-128](https://csrc.nist.gov/pubs/sp/800/128/upd1/final) §3.3.2: verify that the change was implemented correctly before closing (Introduction, Part 3)
- [NIST SP 800-53 Rev. 5](https://csrc.nist.gov/pubs/sp/800/53/r5/upd1/final), control text from [NIST's OSCAL catalog](https://github.com/usnistgov/oscal-content): CM-8(1) update the inventory as part of installations, removals and updates (Part 3)
- [NetBox docs, IP addresses](https://netboxlabs.com/docs/netbox/models/ipam/ipaddress/): an address assigned to a device interface (Part 3)
- [NetBox docs, REST API](https://netboxlabs.com/docs/netbox/integrations/rest-api/): `PATCH` sends only the attributes being updated; v2 tokens with `Bearer` (Part 3)
- This series' `netops/network` (`configs/git.sh`): the pipeline's check and deploy jobs, `tools/change-gate.py` (an open change request labeled `chg:approved`, no freeze), and the routers' deploy API that keeps a drain (`configs/router-init.sh`) (Concepts, Part 2)
