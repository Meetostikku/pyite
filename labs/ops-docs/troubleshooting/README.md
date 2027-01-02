# Documentation troubleshooting

## Introduction

**Where the module stands.** The `docs-asbuilt` series built Copperleaf's documentation chain: NetBox as
the reference, discovery from the running network, a reconcile between the two, documents generated from
NetBox, and a pipeline that runs it all and publishes. `docs-primer` told why operations depends on those
documents being right.

**What this lab is about.** A chain like that fails in its own way. Each part can keep working and pass
its output on, while what a reader finally sees is wrong. Someone notices the result, not
the cause, and writes a ticket. Troubleshooting documentation means starting from that symptom and walking
back along the chain, one record at a time, until you reach the first part whose output is wrong, then
fixing it there with the smallest change.

**Where this lab fits.** This is the last lab of `ops-docs`. It uses the tools of `docs-asbuilt-discover`,
`-reconcile`, `-generate` and `-pipeline` without teaching them again, and the method of
`cicd-troubleshooting` for a pipeline that misbehaves. After it, the information technology (IT)
operations area continues with `ops-runbooks`.

## Before you start

- `docs-asbuilt-discover`, `docs-asbuilt-reconcile`, `docs-asbuilt-generate`, `docs-asbuilt-pipeline`: the docs tools (`docs-collect`, `docs-reconcile`, `docs-generate`), what each reads and writes, and the docs pipeline in `netops/docs`. This lab uses them without teaching them again.
- `docs-reading-discovery`: Link Layer Discovery Protocol (LLDP) neighbors as JavaScript Object Notation (JSON), the neighbor table, the three buckets of a reconcile, and what discovery cannot see.
- `cicd-troubleshooting`: the method for a pipeline that misbehaves, run by run and step by step.

You should also know how to read an Open Shortest Path First (OSPF) neighbor list, and how to follow a file's history in Git.

## Scenario

A week has passed since Copperleaf's docs went automatic: NetBox is the reference, the `docs` workflow in `netops/docs` asks the network, compares and publishes the diagram, the Internet Protocol (IP) plan and the other documents, and a second edge1–edge2 link has been ordered since (CHG-0950). Three tickets are waiting in `ops/tracker`, from jo, priya and lee. Each describes what its author saw, not a cause. Find the cause by following the data, fix it where it is with the smallest change, and let the normal tools repair the documents. Work them in order: lee's ticket starts where jo's ends.

| Node | Role | Address on the ops local area network (LAN), `eth1` |
|---|---|---|
| `ctl` | your workstation: the docs tools, `docs-wait-run`, NetBox's address and token in `/root/docs/env`; clone `netops/docs` to `/root/netops-docs` | `192.168.0.10/24` |
| `git` | Gitea with Gitea Actions, `http://git:3000/` (you / `you-lab-pw1`): `netops/docs` with its `docs` workflow, `netops/network`, `ops/tracker`; the runner, in host mode as `ci`, label `pyite` | `192.168.0.11/24` |
| `netbox` | NetBox, `http://netbox/` (admin / `netbox-lab-pw`) | `192.168.0.20/24` |
| `edge1`, `edge2` | FRRouting (FRR) edge routers, autonomous system (AS) 64500; eth2 to isp1 and isp2, eth3 to core1 and core2, eth4 to each other | `.1`, `.2` |
| `core1`, `core2` | FRR core routers; eth2 to their edge, eth3 to each other, eth4 to the shop's servers | `.3`, `.4` |
| `web1`, `web2` | the shop's web servers | `.31`, `.32` |

Open Shortest Path First (OSPF) runs on every router-to-router link; the ops LAN is management only. You and the runner log in to the routers and web servers as `netops` over Secure Shell (SSH), each with your own key.

> **What's real here.** Gitea, its runner, NetBox, lldpd and FRR are the real programs, and every record you read comes from them. The docs tools are this module's own short Python scripts: on ctl in `/opt/copperleaf/tools`, and in `tools/` of `netops/docs`, which is the copy the workflow runs.

## Concepts for this lab

### A method: follow the data

A document here is the end of a chain, and every link of the chain keeps its own record:

1. **The routers** say who they are connected to: lldpd sends and hears LLDP frames; FRR's OSPF has its own neighbors.
2. **Discovery** (`docs-collect`) asks the routers and writes `discovery.json`: each link, and how it was seen (`lldp` or `neighbor-table`).
3. **NetBox** holds the documented cables and their status.
4. **The reconcile** compares 2 with 3 and exits 1 on any difference.
5. **The generator** (`tools/docs-generate`) draws and lists from NetBox.
6. **The workflow** runs 2, 4 and 5 and publishes what 5 wrote.
7. **The published files** on main of `netops/docs` are what readers see.

For each ticket, start at the symptom, then walk the chain toward the routers. At each link ask two questions: what did this part receive, and what did it produce? The first link whose output is wrong while its input is right is where the fault lives. A fix anywhere further along only hides it.

### Where each record lives

| Question | Where to ask |
|---|---|
| What lldpd on a router hears, and how it is set up | `lldpcli show neighbors`, `lldpcli show interfaces`, `lldpcli show configuration` on that router; the files it reads at start, `/etc/lldpd.conf` and `/etc/lldpd.d/*.conf` |
| Whether a link is up for routing | `vtysh -c "show ip ospf neighbor"` on the router |
| What discovery found, and how | `docs-collect -o FILE`, then `jq` on `.links[]` and its `seen_by` |
| What NetBox documents | NetBox's cables, with their status; pynetbox or the web interface |
| What the reconcile says | `docs-reconcile FILE`: the report, and its exit status |
| What a generator on main draws | run main's `tools/docs-generate -o DIR`, read `DIR/network.dot` |
| What a run did, step by step | **Actions** in Gitea: each step's log; `docs-wait-run` on ctl |
| What readers see | the files on main of `netops/docs`, and their history (`git log -- PATH`) |

### Where lldpd's settings come from

A Link Layer Discovery Protocol Data Unit (LLDPDU) is one frame of the protocol. lldpd, the daemon that sends and hears them, takes its settings from three places:

- **its command line**, when it starts: the image starts it the same way on every router here;
- **its start-up files**: `lldpd.conf` and every file in `lldpd.d/` ending in `.conf` (under `/etc` here) hold `lldpcli` commands, which "are executed by lldpcli(8) at start" (lldpd docs, Usage, its list of files);
- **`lldpcli configure …` at run time**, which changes the running daemon at once, until it stops.

So a run-time change is gone after a restart or a reboot, and a line in a start-up file comes back at every start.

The settings cover, among others, how often frames go out (`tx-interval`, 30 seconds by default, each frame with a time to live (TTL) of 120 seconds), how a port is named in the frame's port ID (`portidsubtype`: Copperleaf uses `ifname`, the interface name NetBox uses), and which interfaces lldpd works on (`interface pattern`) (lldpd docs, Usage). `lldpcli show configuration` prints the settings in force, wherever they came from; `lldpcli show interfaces` lists the local ports lldpd knows. To learn where a setting came from, compare what is in force with what the start-up files say.

### What a cable's status means

NetBox gives a cable one of three statuses: **Connected** ("Link is connected and in service"), **Planned** ("Planned for future connection") and **Decommissioning** ("Being removed from service") (NetBox, `LinkStatusChoices`). A planned cable is a promise: ports reserved, a cable ordered, nothing in the network yet.

### A green run

A run's conclusion is the sum of its steps' exit statuses: green says that every step exited 0, nothing more (`cicd-troubleshooting`, "Where each piece of state lives"). Whether the files readers look at changed is a question for those files and their history.

## Part 1 — Ticket 1: discovery has lost core2

> **Ticket.** "Since this morning's reboot of core2, discovery no longer hears core2 over LLDP: its links to edge2 and core1 come only from the neighbor tables now, and lldpcli on edge2 lists no core2. OSPF on core2 is full on both links, so the cables are there. The reconcile still passes, but only on the weaker evidence. What does LLDP miss? — jo"

### Where to look

Reproduce it: what discovery finds for core2, and how.

```bash on:ctl
mkdir -p /root/docs && cd /root/docs && docs-collect -o discovery.json
jq -r '.links[] | select(.a[0] == "core2" or .b[0] == "core2") | "\(.a[0]) \(.a[1]) -- \(.b[0]) \(.b[1])   [\(.seen_by | join(", "))]"' discovery.json
docs-reconcile discovery.json
```

<!-- CAPTURED: ctl: mkdir -p /root/docs && cd /root/docs && docs-collect -o discovery.json; jq -r '.links[] | select(.a[0] == "core2" or .b[0] == "core2") | "\(.a[0]) \(.a[1]) -- \(.b[0]) \(.b[1])   [\(.seen_by | join(", "))]"' discovery.json; docs-reconcile discovery.json (start of the lab, before Ticket 1) -->
```text
docs-collect: 12 links from 6 nodes (core1, core2, edge1, edge2, web1, web2) -> discovery.json
core1 eth3 -- core2 eth3   [neighbor-table]
core2 eth1 -- sw1 eth6   [lldp]
core2 eth2 -- edge2 eth3   [neighbor-table]
core2 eth4 -- web2 eth2   [neighbor-table]
docs-reconcile: NetBox http://netbox against discovery of 2026-12-25T00:10:29Z

links in both: 12

NetBox only (documented, not seen): 0

discovered only (seen, not documented): 0

not checked (neither end can be asked): 7
  ctl eth1 -- sw1 eth1
  git eth1 -- sw1 eth2
  netbox eth1 -- sw1 eth9
  pg eth1 -- sw1 eth10
  sw1 eth11 -- valkey eth1
  sw1 eth7 -- web1 eth1
  sw1 eth8 -- web2 eth1

interfaces that differ: 0

nothing to fix
```

Then ask the routers at both ends of one of those links what they hear, and how lldpd on core2 is set up:

```bash on:edge2
lldpcli show neighbors summary
vtysh -c "show ip ospf neighbor"
```

```bash on:core2
lldpcli show interfaces
lldpcli show configuration
lldpcli show neighbors summary
```

```show
title: "Live: LLDP on the edge2–core2 link"
text: "Live: every LLDP frame on the link between edge2 eth3 and core2 eth2. Watch which end each frame leaves from, over a minute: lldpd sends one about every 30 seconds by default."
live:
  link: edge2:eth3
  filter: LLDP
```

Compare three records for each of core2's links: what OSPF says, what each end's lldpd hears, and what discovery wrote down with its `seen_by`. A link can be up for routing and still be invisible to LLDP.

**Predict.** If the edge2–core2 cable really were gone, what would `show ip ospf neighbor` on edge2 show, and how would that differ from what you see?

**Task 1.** Make discovery see core2's links to edge2 and core1 over LLDP again, with the fix where the cause is, so that it still holds after core2's next reboot. Test it with **Discovery: what the network says it is connected to**.

**What the check confirms.** A fresh `docs-collect` on ctl lists `core2 eth2 -- edge2 eth3` and `core1 eth3 -- core2 eth3`, each with `lldp` in `seen_by`, and lldpd's start-up files on core2 would give the same result after a restart.

## Part 2 — Ticket 2: a line in the diagram that isn't a link

> **Ticket.** "I generated the docs from netops/docs (tools/docs-generate) to show the auditors our network, and the diagram has a second line between edge1 and edge2, on eth5. sam says that link is only on order. Why is it drawn, and can the diagram show only what exists? — priya"

### Where to look

Reproduce priya's diagram with the generator on main, then find the cable behind the extra line in NetBox:

```bash on:ctl
[ -d /root/netops-docs/.git ] || git clone -q http://git:3000/netops/docs.git /root/netops-docs
cd /root/netops-docs && git pull -q --rebase
tools/docs-generate -o /tmp/priya >/dev/null && grep -- '"edge1" -- "edge2"' /tmp/priya/network.dot
/opt/pyite/venv/bin/python3 - <<'PY'
import sys; sys.path.insert(0, "/opt/copperleaf/tools")
import docslib
for c in docslib.from_netbox()["cables"]:
    if {c["a"][0], c["b"][0]} == {"edge1", "edge2"}:
        print(c["label"], c["a"], c["b"], c["status"])
PY
```

| Part | What it does |
|---|---|
| `tools/docs-generate -o /tmp/priya` | main's generator, the copy the workflow runs, writing into a scratch folder |
| `grep -- '"edge1" -- "edge2"'` | the diagram's lines between edge1 and edge2: one per drawn cable, with each end's port |
| `docslib.from_netbox()["cables"]` | NetBox's cables as the docs tools read them: both ends, the status and the label |

<!-- CAPTURED: ctl: the whole Ticket 2 "Where to look" block above (start of the lab) -->
```text
  "edge1" -- "edge2" [taillabel="eth4", headlabel="eth4"];
  "edge1" -- "edge2" [taillabel="eth5", headlabel="eth5"];
edge1-edge2 ['edge1', 'eth4'] ['edge2', 'eth4'] connected
edge1-edge2 second ['edge1', 'eth5'] ['edge2', 'eth5'] planned
```

[Open NetBox](web:netbox:80) and open that cable too: its status, and the journal entry on edge1 that explains it.

```show
title: "NetBox's cables between edge1 and edge2"
text: "Step through what NetBox records between edge1 and edge2, which is what the generator reads."
simplifies: "Only the cables between edge1 and edge2, and four of their fields."
scene:
  type: table
  from: "docs-troubleshooting: NetBox's cables at the start of the lab (nb-seed --fixed and CHG-0950)"
tables:
  dcim.cables:
    columns: [label, a end, b end, status]
    rows:
      - [edge1-edge2, edge1 eth4, edge2 eth4, connected]
      - [edge1-edge2 second, edge1 eth5, edge2 eth5, planned]
simulate:
  - caption: "The cable edge1-edge2 joins eth4 at both ends; edge1 and edge2 run OSPF over it."
    mark: {dcim.cables: {edge1-edge2: info}}
  - caption: "CHG-0950 added a second cable on eth5 at both ends, recorded with its status, as sam's journal entry on edge1 says."
    mark: {dcim.cables: {edge1-edge2: null, edge1-edge2 second: info}}
  - caption: "tools/docs-generate reads both rows from NetBox's API and writes the diagram, one line per cable it draws."
    mark: {dcim.cables: {edge1-edge2 second: null}}
```

Follow the data one link at a time, as in the method: what did NetBox hand the generator, what did the generator write, and is each of those right for a diagram of the network as built? Each record has its own history to read, too: NetBox's change log and journal, and `git log` in `netops/docs`.

**Predict.** Which two records could each explain the extra line, and what would you expect to find in each if it were the cause?

**Task 2.** Make the diagram that main's generator writes show the links that exist and nothing more, with the fix where the cause is; a fix in `netops/docs` is committed to its main. Test it by running main's generator again, as above.

**What the check confirms.** A fresh clone of `netops/docs` on ctl runs `tools/docs-generate`, and its `network.dot` draws a line for every cable NetBox calls connected and none for any other status, while NetBox still records CHG-0950's second cable as it was ordered.

## Part 3 — Ticket 3: green runs, old site

> **Ticket.** "The pipeline runs green, but look at site/ in netops/docs: the IP plan still has the core1-core2 link on eth5, from before CHG-0931. The run says it published. Where did it publish to? — lee"

### Where to look

Fix Ticket 1 first, so the run's discovery is the one the reconcile should see. Start a run by hand and wait for it, then compare what the run says with what main holds:

```bash on:ctl
. /root/docs/env
before=$(curl -s -u "$GITEA_USER:$GITEA_PASSWORD" "$GITEA_URL/api/v1/repos/netops/docs/actions/runs?limit=1" | jq -r '.workflow_runs[0].id // 0')
curl -sS -u "$GITEA_USER:$GITEA_PASSWORD" -H 'Content-Type: application/json' -X POST \
  "$GITEA_URL/api/v1/repos/netops/docs/actions/workflows/docs.yaml/dispatches" -d '{"ref":"main"}'
docs-wait-run "$before"
cd /root/netops-docs && git pull -q --rebase && git log --oneline -4 && git log --oneline -2 -- site
grep 'core1 | eth' site/ip-plan.md
```

| Part | What it does |
|---|---|
| `POST …/workflows/docs.yaml/dispatches` | starts the `docs` workflow on main by hand (its `workflow_dispatch:`) |
| `docs-wait-run "$before"` | waits for the first run newer than `before` and prints its number and conclusion |
| `git log --oneline -4` | main's newest commits, with ci's publish commits among them |
| `git log --oneline -2 -- site` | the newest commits that changed anything under `site/` |
| `grep 'core1 \| eth' site/ip-plan.md` | core1's addresses in the published IP plan |

<!-- CAPTURED: ctl: the whole Ticket 3 "Where to look" block above (after Ticket 1's fix, before Ticket 3's) -->
```text
docs-wait-run: waiting (at most 600 s) for a run of netops/docs newer than 1
run 2: success
b64e3f5 docs: published from NetBox by run 2
3a90f9e The docs pipeline: discovery, reconcile, generate, publish
29310c3 docs-generate: tidy up before the pipeline
05770a1 Publish the network documentation (generated from NetBox by hand)
05770a1 Publish the network documentation (generated from NetBox by hand)
| 10.0.0.1/31 | core1 | eth2 |
| 10.0.0.4/31 | core1 | eth5 |
| 192.168.0.3/24 | core1 | eth1 |
| 198.51.100.1/26 | core1 | eth4 |
```

```show
title: "What the publish commits changed"
text: "Two questions to main's history after a green run: which commits are newest, and which ones touched site/."
simplifies: "Each output is trimmed to its commit lines."
scene: {type: terminal, host: "root@ctl: /root/netops-docs", prompt: "#", from: "docs-troubleshooting capture 20261225-133130, after Ticket 1's fix and a green run"}
simulate:
  - caption: "main's newest commits: the publish commits are ci's, each naming the run that made it."
    run:
      cmd: git log --oneline -4
      out: "b64e3f5 docs: published from NetBox by run 2\n3a90f9e The docs pipeline: discovery, reconcile, generate, publish\n29310c3 docs-generate: tidy up before the pipeline\n05770a1 Publish the network documentation (generated from NetBox by hand)"
  - caption: "The newest commits that changed a file under site/."
    run:
      cmd: git log --oneline -2 -- site
      out: "05770a1 Publish the network documentation (generated from NetBox by hand)"
```

Then read the run in Gitea ([Open Gitea](web:git:3000), **netops/docs → Actions**, the newest run, each step's log), and the workflow itself, step by step:

```bash on:ctl
cat /root/netops-docs/.gitea/workflows/docs.yaml
cat /root/netops-docs/README.md
```

For each step, write down what it reads and what it writes or changes. Then put that next to what readers open, as the repository's README describes it.

**Predict.** If the publish step had failed to push, how would the run's conclusion and main's history look different from what you see?

**Task 3.** Make a green run leave readers with documents that show the network as it is, with the fix where the cause is, and let a run publish them; don't edit `site/` by hand. Test it with a run as above, then `grep` the published IP plan again.

**What the check confirms.** The newest run of the `docs` workflow succeeded; the newest commit that changed `site/` on main is a publish commit by ci from a successful run; `site/ip-plan.md` on main shows `10.0.0.4/31` on core1 eth3, and `site/network.dot` on main draws no cable on eth5 at both ends.

## Summary

- A published document is the end of a chain: the routers, discovery, NetBox, the reconcile, the generator, the workflow and the published files, and each part keeps its own record.
- Start at the symptom and walk toward the routers. At each part, ask what it received and what it produced.
- The fault is in the first part whose output is wrong while its input is right. A fix further along only hides it.
- Each part of the chain keeps its own record, and the table "Where each record lives" says where to ask each one.
- The reconcile compares discovery with NetBox and exits 1 on any difference; the workflow runs it and publishes what the generator wrote.
- What readers see is the published files on main of the docs repository, so a document is judged where it ends, and traced back from there.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Chain | the parts a document's data passes through, from the routers to the published files | A method: follow the data |
| Discovery | the step that asks the routers and writes each link, and how it was seen | A method: follow the data |
| Reconcile | compares discovery with NetBox's cables and exits 1 on any difference | A method: follow the data |
| Generator | the tool that draws and lists from NetBox | A method: follow the data |
| Workflow | runs discovery, the reconcile and the generator, and publishes what the generator wrote | A method: follow the data |
| Published files | the files on main of the docs repository, which are what readers see | A method: follow the data |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check docs-troubleshooting
```

## Security lens

- Every published document here is generated, so a fault in a generator or a workflow is as wide as all of the docs. A change to `tools/` or `.gitea/workflows/` in `netops/docs` deserves the same review as a change to a router.
- Published docs are read by people who can't check them on the spot: an auditor, the on-call engineer at night. A wrong line costs them time or trust, so a change to what the docs show deserves a reviewer who reads the output, not only the code.
- The runner can log in to every router and holds NetBox's token. Treat what a workflow does with them, read step by step, as part of every review, not only whether its runs pass.

## Further consideration

1. Ticket 1 started with a reboot, and the reconcile never failed: the neighbor tables still matched NetBox, so only someone reading `seen_by` noticed. Which check on the routers themselves would have caught it right after the reboot, and who should it tell?
2. Ticket 2 was found by a person looking at a diagram, not by a run. Which automated test of the docs tools would catch a document that shows more than the network has, before it reaches an auditor?
3. Ticket 3's runs were green for days. What would you add to the workflow so that "published" is checked by the run, from the files readers actually open?

## Reference

- [lldpd docs, Usage](https://lldpd.github.io/usage.html): its list of files (`lldpd.conf` and `lldpd.d`, "executed by lldpcli(8) at start"), `configure system interface pattern`, `portidsubtype ifname`, `tx-interval` 30 seconds, the 120-second TTL, `show interfaces`, `show configuration` (Concepts, Ticket 1)
- [NetBox source, `dcim/choices.py`, LinkStatusChoices](https://github.com/netbox-community/netbox/blob/main/netbox/dcim/choices.py): a cable's statuses connected, planned, decommissioning and their descriptions (Concepts, Ticket 2)
- [NetBox docs, Cables](https://netboxlabs.com/docs/netbox/models/dcim/cable/): a cable's status and label (Ticket 2)
- [Gitea API](https://docs.gitea.com/api/): "Create a workflow dispatch event", "Lists all runs for a repository run" (Ticket 3)
- [Gitea docs, Gitea Actions overview](https://docs.gitea.com/usage/actions/overview): workflows run by runners, reusing GitHub Actions syntax (Ticket 3)
- [GitHub Docs, Workflow syntax for GitHub Actions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax): `on.push.paths-ignore`, `on.workflow_dispatch`, step exit codes (Ticket 3)
