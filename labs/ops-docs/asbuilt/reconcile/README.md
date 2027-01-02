# NetBox against the network: which side is wrong, and fixing it there

## Introduction

**Where the module stands.** `docs-asbuilt-tour` read what NetBox records, and `docs-asbuilt-discover`
collected what the network says about itself. `docs-reading-discovery` set out the method for comparing
the two. This lab settles the differences.

**What this lab is about.** A reconcile lists where NetBox and the network disagree, but a list doesn't say
which side is wrong. That is a question about history: was a change approved that explains the difference,
or did the network move without one? Fix the wrong side, and the fix itself must leave a record, so the
next person can see what changed and why.

**Where it came from.** NetBox has recorded *what* changed for years longer than it has recorded *why*.
Change logging arrived in NetBox v2.4.0, on 6 August 2018: on every create, update or delete, NetBox began
to record a copy of the object together with the time and the user account
([NetBox v2.4 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-2.4/)). The reason
had nowhere to go until v4.4.0, on 2 September 2025, when users gained the option of "providing a short
message explaining the change", recorded on the resulting change records ([NetBox v4.4 release
notes](https://netboxlabs.com/docs/netbox/v4.4/release-notes/version-4.4)). Journal entries, which also
carry the why, are in `docs-asbuilt-tour`.

**Where this lab fits.** This is the third of the five `docs-asbuilt` labs. It comes after
`docs-asbuilt-discover` and leaves NetBox agreeing with the network, which `docs-asbuilt-generate` needs:
the documents it generates are only as right as NetBox.

## Before you start

- `docs-asbuilt-discover`: `docs-collect` and the `discovery.json` it writes on `ctl`.
- `docs-reading-discovery`: the three buckets, a moved cable seen twice, and which side to correct. This lab runs that method on Copperleaf's network.
- `sot-nb-reconcile`: the same question for addresses, in another network.
- `gitops-repo-push` and `gitops-repo-review`: a pull request to a protected `main`, reviewed and merged in Gitea.

Two more things come from the tour lab: NetBox's journal entries (Part 2) and custom fields (Part 4).

## Scenario

lee's ticket in the tracker, ops/tracker#2, asks the network team to check NetBox against what the network really runs, and to fix whatever differs on the side that is wrong, before new people go on call with the docs. In `docs-asbuilt-discover` you asked the network what it is connected to, over the Link Layer Discovery Protocol (LLDP) and the routers' own tables, from the management local area network (LAN) called the ops LAN. Today you compare that with NetBox, settle each difference, and end with a report that has nothing left to fix.

| Node | Role | Ops LAN `eth1` | Links in this lab |
|---|---|---|---|
| `ctl` | your workstation: `docs-collect`, `docs-reconcile`, `nw-deploy`, your clone of netops/network | `192.168.0.10/24` | |
| `git` | Gitea: netops/network, ops/tracker; sam's review bot | `192.168.0.11/24` | |
| `netbox` (`pg`, `valkey`) | NetBox 4.7, the record | `192.168.0.20/24` (`.21`, `.22`) | |
| `edge1` | FRRouting (FRR) 10.4, edge router, Harbor Street | `192.168.0.1/24` | `eth3` `10.0.0.0/31` to core1, `eth4` `10.0.0.6/31` to edge2 |
| `edge2` | FRR 10.4, edge router, Millbrook | `192.168.0.2/24` | `eth3` `10.0.0.2/31` to core2, `eth4` `10.0.0.7/31` to edge1 |
| `core1` | FRR 10.4, core router, Harbor Street | `192.168.0.3/24` | `eth2` `10.0.0.1/31` to edge1, `eth3` `10.0.0.4/31` to core2, `eth4` `198.51.100.1/26` to web1 |
| `core2` | FRR 10.4, core router, Millbrook | `192.168.0.4/24` | `eth2` `10.0.0.3/31` to edge2, `eth3` `10.0.0.5/31` to core1, `eth4` `198.51.100.65/26` to web2 |
| `web1`, `web2` | the shop's web servers, no LLDP daemon | `.31`, `.32` | `eth2` `198.51.100.10/26`, `198.51.100.74/26` |
| `isp1`, `isp2` | the providers' routers, autonomous systems (AS) 64511 and 64512 | | `eth1` to edge1 and edge2 |

The web interfaces: [Open NetBox](web:netbox:80) (lab login `admin` / `netbox-lab-pw`) and [Open Gitea](web:git:3000) (lab login `you` / `you-lab-pw1`). On `ctl`, `/root/docs/env` holds the same addresses and test credentials as `NETBOX_URL`, `NETBOX_TOKEN`, `GITEA_URL`, `GITEA_USER` and `GITEA_PASSWORD`, and every shell reads it.

## Concepts for this lab

### What the reconcile compares

`docs-reconcile` reads two things and changes neither: NetBox, through its application programming interface (API), and the `discovery.json` that `docs-collect` wrote. It turns both into links written the same way, `(device, interface) -- (device, interface)` with the two ends sorted, so a link seen from either end is one row (`docslib.link_key`). Only NetBox cables whose status is `connected` count: a planned cable isn't there yet.

Each link then lands in one of four lists. The first three are the buckets of the reading lesson; the fourth keeps apart the cables that discovery could not have seen:

| List | Means | Example of a cause |
|---|---|---|
| **in both** | documented and seen | nothing to do |
| **NetBox only** | documented, not seen, and at least one end could have seen it | the cable moved, is down, or is recorded on the wrong port |
| **discovered only** | seen, not documented | a cable nobody recorded, or recorded on the wrong port |
| **not checked** | documented, but neither end can be asked | `ctl`'s cable to sw1: `docs-collect` logs in to neither |

"Can be asked" means a router `docs-collect` read LLDP from: edge1, edge2, core1 and core2 (the file's `lldp_sources`). web1 and web2 are found through the routers' neighbor tables instead (`docs-reading-discovery`).

Then it compares **interfaces**, on every node it logged in to: the description (on the routers, FRR's), whether the interface is up, and its IPv4 addresses, NetBox's value beside the node's. A cable can be right while the interface around it is wrong, and the reverse.

### Evidence decides the side, not the report

The report says *what* differs. *Which side is wrong* is a fact about history, so it comes from records the report doesn't read:

- **The change records** in ops/tracker: was a change approved that explains the difference?
- **NetBox's journal**: notes people wrote on a device ("eth5's optic logs errors"), kept for history (NetBox documentation, Journaling).
- **LLDP from both ends**: if each end names the other, with the same ports, the cable is really there.

If an approved change explains it, the network is right and NetBox fell behind: fix NetBox. If nobody can show a change for what the network does, the record is right: fix the network, through the same review every change gets.

### NetBox's change log and `changelog_message`

NetBox records every create, update and delete as a **change record** (an object change): the time, the user, the action, a copy of the object before and after, and the ID (identifier) of the request that made it, so the changes from one request group together (NetBox documentation, Change logging; ObjectChange). Since NetBox 4.4.0, a write through the REST (Representational State Transfer) API may carry a `changelog_message` field; it isn't stored on the object but on its change records (release notes 4.4, #19713). That is where "why" goes: the ticket.

You read them on the web, in the **Changelog** tab of an object's page, or through the API at `/api/core/object-changes/` (moved from `/api/extras/` in NetBox 4.1).

### Fixing the network through the repository

netops/network holds each router's FRR configuration, `routers/<router>.conf`. Its `main` branch is protected in Gitea: no direct push, and a pull request (PR) needs one approval before it can merge (Gitea documentation, Protected branches). sam reviews them; in this lab a small bot answers for him. Once merged, `nw-deploy <router>` on `ctl` fetches that router's file from `main` and loads it with `vtysh -f`, which reads each line as if typed into vtysh: lines are added and changed, none removed (`ctl.sh`; FRR documentation, vtysh).

## Part 1 — The report, before anything changes

### The idea

A report is evidence, so keep the first one. Once you start fixing, each run shows less, and you lose the picture you started from: which differences there were, and which ones turned out to be one change seen twice.

```show
title: How docs-reconcile sorts Copperleaf's links
text: Step through four of its rows on the lab's topology.
simplifies: "Simulated: four example rows of the report, not every link. The report itself is text on ctl."
simulate:
  - caption: "edge1 eth3 to core1 eth2 is a connected cable in NetBox, and LLDP on both routers names the other end with these ports. In both: nothing to do."
    ports: {edge1:eth3: {text: in both, tone: ok}, core1:eth2: {text: in both, tone: ok}}
  - caption: "core1 and core2 hear each other over LLDP on eth3. NetBox's cable between them is on eth5 at both ends, so this link is discovered only, and NetBox's cable is NetBox only."
    ports: {core1:eth3: {text: discovered only, tone: warn}, core2:eth3: {text: discovered only, tone: warn}}
  - caption: "web1 eth1 to sw1 is documented, but docs-collect reads LLDP from neither end: web1 has no lldpd, and sw1 isn't asked. Not checked: discovery can't confirm it."
    ports: {web1:eth1: {text: not checked, tone: muted}}
  - caption: "The interfaces: NetBox says edge2 eth4's description is edge1; FRR on edge2 says core2. The cable agrees with NetBox, the description doesn't."
    ports: {edge2:eth4: {text: "desc: core2", tone: bad}}
```

**Predict.** NetBox records the core1–core2 cable on eth5, and the routers run it on eth3. How many rows of the report will that one fact produce, and in which lists?

**Task 1.** Collect a fresh discovery and save the reconcile report, before you change anything:

```bash on:ctl
cd /root/docs
docs-collect -o discovery.json
docs-reconcile discovery.json > reconcile-before.txt
cat reconcile-before.txt
```

- `docs-collect -o discovery.json`: asks edge1, edge2, core1, core2, web1 and web2 over the Secure Shell protocol (SSH) and writes what they answered (`docs-asbuilt-discover`).
- `docs-reconcile discovery.json`: compares that file with NetBox (the default `--source netbox`). It exits 1 when there is something to fix, which is expected here.
- `> reconcile-before.txt`: keeps the report; `cat` prints it.

### What happened

<!-- CAPTURED: ctl: cat /root/docs/reconcile-before.txt -->
```text
docs-reconcile: NetBox http://netbox against discovery of 2026-12-24T18:18:54Z

links in both: 11

NetBox only (documented, not seen): 1
  core1 eth5 -- core2 eth5

discovered only (seen, not documented): 1
  core1 eth3 -- core2 eth3   [lldp]

not checked (neither end can be asked): 7
  ctl eth1 -- sw1 eth1
  git eth1 -- sw1 eth2
  netbox eth1 -- sw1 eth9
  pg eth1 -- sw1 eth10
  sw1 eth11 -- valkey eth1
  sw1 eth7 -- web1 eth1
  sw1 eth8 -- web2 eth1

interfaces that differ: 5
  core1 eth3 description: NetBox '', network 'core2'
  core1 eth3 addresses: NetBox '(none)', network '10.0.0.4/31'
  core2 eth3 description: NetBox '', network 'core1'
  core2 eth3 addresses: NetBox '(none)', network '10.0.0.5/31'
  edge2 eth4 description: NetBox 'edge1', network 'core2'

to fix: decide for each difference which side is wrong
```

Read it list by list. Most links are **in both**: the ISP (internet service provider) circuits, the router links and the routers' cables to sw1. The ops LAN cables of `ctl`, `git`, the three NetBox nodes and the web servers are **not checked**. That is not a fault; the report says honestly what discovery can't see.

The Predict: the one fact gives six rows. `core1 eth5 -- core2 eth5` is **NetBox only**, `core1 eth3 -- core2 eth3` is **discovered only**, and under the interfaces four rows, core1 eth3 and core2 eth3 each differing in description and in addresses: NetBox has no address on eth3, the routers have `10.0.0.4/31` and `10.0.0.5/31` there. The two links share both devices, so they are one moved cable, as `docs-reading-discovery` warned. The last line stands alone: edge2 eth4's description, NetBox `'edge1'`, network `'core2'`.

```quiz
question: "The report lists core1 eth5 -- core2 eth5 as NetBox only. Why isn't it under not checked?"
choices:
  - text: "core1 and core2 were asked over LLDP, so the cable could have been seen; it wasn't"
    correct: true
    why: "A NetBox cable is not checked only when neither end can be asked. Here both ends were asked, so its absence means something."
  - text: "Because NetBox lists it as planned"
    why: "Planned cables are left out of the comparison altogether; this one is connected in NetBox."
  - text: "Because core1 has no eth5"
    why: "That is the reason it was not seen, not the reason it counts: the list depends on whether an end could be asked."
```

## Part 2 — The network is right: fix NetBox, with the reason

### The idea

Before touching NetBox, find the change that explains the moved link. Three records say the same thing:

```bash on:ctl
curl -s -u "$GITEA_USER:$GITEA_PASSWORD" "$GITEA_URL/api/v1/repos/ops/tracker/issues/1" | jq -r '.title, .state, .body'
ssh -n core1 lldpcli show neighbors ports eth3 summary
ssh -n core2 lldpcli show neighbors ports eth3 summary
```

- `curl -u user:password .../repos/ops/tracker/issues/1`: Gitea's API for ticket 1 of ops/tracker; `jq -r '.title, .state, .body'` prints its title, whether it is open or closed, and its text.
- `lldpcli show neighbors ports eth3 summary`: what lldpd heard on eth3 only, one line per neighbor: its name and port (lldpd usage).

<!-- CAPTURED: ctl: . /root/docs/env; curl -s -u "$GITEA_USER:$GITEA_PASSWORD" "$GITEA_URL/api/v1/repos/ops/tracker/issues/1" | jq -r '.title, .state, .body' -->
```text
CHG-0931 core1-core2: move the link from eth5 to eth3
closed
core1 eth5 logs CRC errors (its optic). Move the core1-core2 link to eth3 at both ends, same addresses (10.0.0.4/31), in the Wednesday window.

Plan: 1. cost the link out in OSPF; 2. move the patch at both sites; 3. move the addresses and descriptions in netops/network; 4. check OSPF full on eth3; 5. update NetBox.

— sam
```

<!-- CAPTURED: ctl: ssh -n core1 lldpcli show neighbors ports eth3 summary; ssh -n core2 lldpcli show neighbors ports eth3 summary -->
```text
-------------------------------------------------------------------------------
LLDP neighbors:
-------------------------------------------------------------------------------
Interface:    eth3, via: LLDP
  Chassis:     
    ChassisID:    mac aa:c1:ab:97:3e:df
    SysName:      core2
  Port:        
    PortID:       ifname eth3
    PortDescr:    eth3
    TTL:          120
-------------------------------------------------------------------------------
-------------------------------------------------------------------------------
LLDP neighbors:
-------------------------------------------------------------------------------
Interface:    eth3, via: LLDP
  Chassis:     
    ChassisID:    mac aa:c1:ab:c5:e7:70
    SysName:      core1
  Port:        
    PortID:       ifname eth3
    PortDescr:    eth3
    TTL:          120
-------------------------------------------------------------------------------
```

Ticket 1 is CHG-0931, sam's change: core1 eth5 logged errors on its optic, so the link moved to eth3 at both ends, same addresses; it is closed as done, and its plan ends with "5. update NetBox", the step nobody did. On NetBox's core1 page, the **Journal** tab has sam's two notes, the warning before the change and "CHG-0931 done". LLDP agrees: core1 eth3 hears core2 eth3, and the other way round. The network is right.

NetBox needs three corrections, all for CHG-0931: the cable's ends move from eth5 to eth3, the two addresses move with it, and the descriptions follow (eth3 gets the peer's name, eth5 none).

```show
title: "NetBox's records for the core1-core2 link, fixed for CHG-0931"
text: Step through the three writes and the change record each leaves.
simplifies: "core1's side only; core2 gets the same changes (eth3: core1, 10.0.0.5/31). NetBox's object IDs are left out, the cable is named by its label."
scene:
  type: table
  from: "copperleaf-netbox.yml as nb-seed loads it; docs-asbuilt-reconcile solution task 2"
  refs: {"core.object-changes": {object: dcim.cables}}
tables:
  dcim.cables:
    columns: [label, A end, B end, status]
    rows:
      - [core1-core2, core1 eth5, core2 eth5, connected]
  dcim.interfaces:
    columns: [interface, description, IPv4 address]
    rows:
      - [core1 eth3, "", ""]
      - [core1 eth5, core2, 10.0.0.4/31]
  "core.object-changes":
    columns: [change, object, message]
    rows: []
simulate:
  - caption: "Before: every record still says eth5, as on the day before CHG-0931."
    mark: {dcim.cables: {core1-core2: warn}, dcim.interfaces: {core1 eth5: warn}}
  - caption: "The address moves: the IP address object 10.0.0.4/31 gets core1 eth3 as its interface. The write carries the change's message, so the address's change record says why."
    tables: {dcim.interfaces: {set: [[core1 eth3, "", 10.0.0.4/31], [core1 eth5, core2, ""]]}, "core.object-changes": {set: [[update 1, 10.0.0.4/31, "CHG-0931: the core1-core2 link…"]]}}
  - caption: "The descriptions follow: eth3 says core2, eth5 nothing. Two more change records, same message."
    tables: {dcim.interfaces: {set: [[core1 eth3, core2, 10.0.0.4/31], [core1 eth5, "", ""]]}, "core.object-changes": {set: [[update 2, core1 eth3, "CHG-0931: the core1-core2 link…"], [update 3, core1 eth5, "CHG-0931: the core1-core2 link…"]]}}
  - caption: "The cable is re-terminated: new A and B ends on eth3. Its change record points at the cable, and that is the one Task 2's check reads."
    tables: {dcim.cables: {set: [[core1-core2, core1 eth3, core2 eth3, connected]]}, "core.object-changes": {set: [[update 4, core1-core2, "CHG-0931: the core1-core2 link…"]]}}
    mark: {dcim.cables: {core1-core2: ok}}
```

**Predict.** The script moves the addresses before it moves the cable. Would NetBox accept the cable on core1 eth3 if eth3 still had a different cable on it?

**Task 2.** Fix NetBox through its API, with a change-log message naming the change, then find it in the change log:

```bash on:ctl
cd /root/docs
/opt/pyite/venv/bin/python3 - <<'PY'
import sys; sys.path.insert(0, "/opt/copperleaf/tools")
import docslib
nb = docslib.connect()
MSG = "CHG-0931: the core1-core2 link moved to eth3 at both ends (ops/tracker#1); NetBox updated from discovery"
for dev, peer in (("core1", "core2"), ("core2", "core1")):
    e3 = nb.dcim.interfaces.get(device=dev, name="eth3")
    e5 = nb.dcim.interfaces.get(device=dev, name="eth5")
    for ip in nb.ipam.ip_addresses.filter(device=dev, interface="eth5"):
        ip.update({"assigned_object_type": "dcim.interface", "assigned_object_id": e3.id, "changelog_message": MSG})
    e3.update({"description": peer, "changelog_message": MSG})
    e5.update({"description": "", "changelog_message": MSG})
a5 = nb.dcim.interfaces.get(device="core1", name="eth5")
c1, c2 = (nb.dcim.interfaces.get(device=d, name="eth3") for d in ("core1", "core2"))
cable = nb.dcim.cables.get(a5.cable.id) if a5.cable else nb.dcim.cables.get(c1.cable.id)
cable.update({"a_terminations": [{"object_type": "dcim.interface", "object_id": c1.id}],
              "b_terminations": [{"object_type": "dcim.interface", "object_id": c2.id}],
              "changelog_message": MSG})
print(f"cable {cable.id} ({cable.label}): core1 eth3 -- core2 eth3")
PY
```

| Line | What it does |
|---|---|
| `docslib.connect()` | a pynetbox API object for `NETBOX_URL` with `NETBOX_TOKEN`, the same login the docs tools use |
| `MSG` | the reason, at most 200 characters (the change log's limit): the change, its ticket, and where the fix came from |
| `interfaces.get(device=..., name=...)` | exactly one interface, or an error if the filter matches more |
| `ip_addresses.filter(device=dev, interface="eth5")` | the addresses NetBox assigns to that interface |
| `ip.update({...})` | a `PATCH` of only the fields given (pynetbox `Record.update`): the address's assigned object becomes eth3 |
| `"changelog_message": MSG` | not a field of the object: NetBox writes it on the change record of this write |
| `a5.cable` | the cable on core1 eth5, if any; on a second run it is already on eth3, so the script takes that one and the run changes nothing new |
| `a_terminations`, `b_terminations` | the cable's two ends, each a list of objects (since NetBox 3.3); one interface each here |

Then read the cable's change log through the API. Or open the cable `core1-core2` in [NetBox](web:netbox:80) (search for its label) and choose its **Changelog** tab.

```bash on:ctl
CABLE=$(curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/dcim/cables/?label=core1-core2" | jq '.results[0].id')
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" \
  "$NETBOX_URL/api/core/object-changes/?changed_object_type=dcim.cable&changed_object_id=$CABLE" \
  | jq -r '.results[] | "\(.time)  \(.action.value)  \(.user_name)  \(.message)"'
```

- `Authorization: Bearer $NETBOX_TOKEN`: the header for NetBox's v2 tokens (the ones that start `nbt_`) (NetBox REST API documentation).
- `/api/dcim/cables/?label=core1-core2`: the cable found by its label; `jq '.results[0].id'` keeps its ID.
- `changed_object_type=dcim.cable&changed_object_id=$CABLE`: only the change records of that one object.
- `.action.value`, `.user_name`, `.message`: create, update or delete; who; and the change-log message.

### What happened

<!-- CAPTURED: ctl: the commands of reconcile/solution/task2/ctl.sh (its last line of output) -->

```text
cable 6 (core1-core2): core1 eth3 -- core2 eth3
```

<!-- CAPTURED: ctl: . /root/docs/env; CABLE=$(curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/dcim/cables/?label=core1-core2" | jq '.results[0].id'); curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/core/object-changes/?changed_object_type=dcim.cable&changed_object_id=$CABLE" | jq -r '.results[] | "\(.time)  \(.action.value)  \(.user_name)  \(.message)"' -->
```text
2026-12-24T20:25:37.122993Z  update  admin  CHG-0931: the core1-core2 link moved to eth3 at both ends (ops/tracker#1); NetBox updated from discovery
2026-12-24T20:17:30.719759Z  update  admin  nb-seed: Copperleaf fixture
2026-12-24T20:17:30.597344Z  create  admin  nb-seed: Copperleaf fixture
```

The cable's change log holds its create, from the day `nb-seed` loaded Copperleaf, and your update with the CHG-0931 message. On the web, the update's page shows the copies of the cable before and after it. Someone reading this cable next year sees not only that it moved but why, and which ticket to open.

The Predict: no. A single-position cable has one termination at each end (NetBox documentation, Cables), so an interface already cabled can't take a second cable. eth3 had none in NetBox, which is exactly the record being wrong.

Collect and reconcile again:

```bash on:ctl
cd /root/docs && docs-collect -o discovery.json && docs-reconcile discovery.json
```

<!-- CAPTURED: ctl: cd /root/docs && docs-collect -o discovery.json && docs-reconcile discovery.json -->
```text
docs-reconcile: NetBox http://netbox against discovery of 2026-12-24T20:29:00Z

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

interfaces that differ: 1
  edge2 eth4 description: NetBox 'edge1', network 'core2'

to fix: decide for each difference which side is wrong
exit 1
```

Both link rows are gone, and the four interface rows for core1 and core2 with them: one change explained six rows. One difference is left.

```quiz
question: "A colleague suggests deleting the eth5 cable and creating a new one on eth3, instead of re-terminating it. What does that lose?"
choices:
  - text: "The cable's own history: the new cable's change log starts at its create, with no trace that it is the same cable moved"
    correct: true
    why: "Change records belong to one object. Re-terminating keeps one cable whose log shows the move and the ticket."
  - text: "Nothing: the reconcile can't tell the difference"
    why: "The reconcile can't, which is why the record of why matters: only the change log shows it."
  - text: "NetBox refuses to delete a cable"
    why: "It allows it; deleting is the wrong tool here because of the history, not because of a rule."
```

## Part 3 — NetBox is right: fix the router, through a reviewed change

### The idea

edge2 eth4's description says `core2`. NetBox says `edge1`, and its cable from edge2 eth4 ends on edge1 eth4. Look at both ends before deciding:

```on:edge2
show interface eth4
```

<!-- CAPTURED: edge2: vtysh -c 'show interface eth4' -->
```text
Interface eth4 is up, line protocol is up
  Link ups:       0    last: (never)
  Link downs:     0    last: (never)
  vrf: default
  Description: core2
  index 810 metric 0 mtu 9500 speed 10000 txqlen 0
  flags: <UP,LOWER_UP,BROADCAST,RUNNING,MULTICAST>
  MPLS enabled Not specified by CLI
  Multicast config is Not specified by CLI
  Shutdown config is Not specified by CLI
  Type: Ethernet
  HWaddr: aa:c1:ab:af:b4:1f
  inet 10.0.0.7/31
  inet6 fe80::a8c1:abff:feaf:b41f/64
  Interface Type VETH
  Interface Slave Type None
  protodown: off 
  Parent ifindex: 811
```

```bash on:ctl
ssh -n edge2 lldpcli show neighbors ports eth4 summary
```

```vendors
ios-xe:
  cmd: show lldp neighbors
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/cdp-lldp-mac-udld/cdp-lldp-mac-udld-configuration-guide/c-configure-lldp.html
junos:
  cmd: show lldp neighbors
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast-l2/topics/concept/lldp-op-md-cmd-table.html
```

<!-- CAPTURED: ctl: ssh -n edge2 lldpcli show neighbors ports eth4 summary -->
```text
-------------------------------------------------------------------------------
LLDP neighbors:
-------------------------------------------------------------------------------
Interface:    eth4, via: LLDP
  Chassis:     
    ChassisID:    mac aa:c1:ab:d4:e6:2d
    SysName:      edge1
  Port:        
    PortID:       ifname eth4
    PortDescr:    eth4
    TTL:          120
-------------------------------------------------------------------------------
```

FRR on edge2 prints `Description: core2` for eth4; LLDP on edge2 hears edge1 on its eth4. NetBox and the wire agree, and no ticket moved this link, so the router's description is the mistake: a copy of the line above it, eth3's `core2`. A description is not cosmetic. It is what the person on call reads at 3 a.m. to know what an interface faces.

```show
title: LLDP on the edge1–edge2 link
text: "Live: LLDP frames on edge2 eth4. Each names the sender and the port it left by, whatever a description says."
live:
  link: edge2:eth4
  filter: LLDP
simulate:
  - caption: "edge1 sends an LLDP frame out of eth4: system name edge1, port ID eth4."
    send: [{from: edge1, to: edge2, label: "LLDP: edge1, eth4", color: "#1c7ed6"}]
    ports: {edge2:eth4: {text: hears edge1 eth4, tone: ok}}
  - caption: "edge2 answers out of its eth4. Both ends know the truth; only the description on edge2 says core2."
    send: [{from: edge2, to: edge1, label: "LLDP: edge2, eth4", color: "#1c7ed6"}]
    ports: {edge1:eth4: {text: hears edge2 eth4, tone: ok}}
```

Fixing it on the router by hand would work until the next `nw-deploy edge2`, which loads `main`'s file with the old line back in. The fix goes where the router's configuration lives.

```show
title: One description, from a branch to the router
text: Step through the change as it travels.
simplifies: "The bot's approval is instant; a real reviewer reads the diff. Gitea's checks of branch protection are not drawn."
scene:
  type: lanes
  from: "docs-asbuilt-reconcile: git.sh, ctl.sh (nw-deploy), solution task 3"
  lanes: [{you: you on ctl}, {sam: sam}, {gitea: Gitea main}, {edge2: edge2}]
  slots: [{branch: branch}, {pr: pull request}, {review: review}, {merge: merge}, {deploy: deploy}]
simulate:
  - caption: "You change one line in routers/edge2.conf on a branch, and push the branch. main is protected, so this is the only way in."
    pins: {now: branch}
    mark: {you.branch: {text: fix-edge2-eth4, tone: info}}
  - caption: "You open a pull request to main, citing the reconcile and ops/tracker#2."
    pins: {now: pr}
    mark: {you.pr: {text: PR opened, tone: info}}
  - caption: "sam reads it and approves: one approval is what main's protection requires."
    pins: {now: review}
    mark: {sam.review: {text: approved, tone: ok}}
  - caption: "You merge. main now says edge2 eth4 faces edge1."
    pins: {now: merge}
    mark: {gitea.merge: {text: "description edge1", tone: ok}}
  - caption: "nw-deploy edge2 loads main's file into FRR on edge2 with vtysh -f. The router now matches the repository and NetBox."
    pins: {now: deploy}
    mark: {edge2.deploy: {text: "eth4: edge1", tone: ok}}
```

**Predict.** After the merge but before `nw-deploy edge2`, what will the reconcile report say about edge2 eth4?

**Task 3.** Fix the description in netops/network through a pull request, merge it once sam approves, deploy it to edge2, and reconcile until nothing is left. First the branch:

```bash on:ctl
cd /root/network
git checkout main && git pull
git checkout -b fix-edge2-eth4
sed -i '/^interface eth4$/,/^!/ s/^ description core2$/ description edge1/' routers/edge2.conf
git diff
git commit -am "edge2 eth4: description edge1, as cabled (NetBox; ops/tracker#2)"
git push -u origin fix-edge2-eth4
```

- `git checkout -b fix-edge2-eth4`: a new branch for this one change.
- `sed -i '/^interface eth4$/,/^!/ s/.../.../'`: edits the file in place, only between the `interface eth4` line and the next `!`, so eth3's `description core2`, which is right, stays.
- `git diff`: check it is one line before you commit; `git push -u origin`: sends the branch to Gitea.

Open the pull request in [Gitea](web:git:3000) (netops/network, **New Pull Request**, base `main`, compare `fix-edge2-eth4`), or through Gitea's API:

```bash on:ctl
curl -s -u "$GITEA_USER:$GITEA_PASSWORD" -H 'Content-Type: application/json' -X POST \
  "$GITEA_URL/api/v1/repos/netops/network/pulls" \
  -d '{"title":"edge2 eth4: description edge1, as cabled","head":"fix-edge2-eth4","base":"main","body":"docs-reconcile: NetBox and LLDP say edge2 eth4 is cabled to edge1 eth4; the router says core2. ops/tracker#2"}' \
  | jq '.number'
```

- `-X POST .../pulls`: create a pull request; `head` is your branch, `base` the branch it merges into; `body` says why, with the evidence and the ticket.
- `jq '.number'`: its number, for the next steps.

Wait for sam's approval (the PR's **Files changed** and conversation show it within a few seconds), then merge with the **Merge** button, or with `curl -s -u "$GITEA_USER:$GITEA_PASSWORD" -H 'Content-Type: application/json' -X POST "$GITEA_URL/api/v1/repos/netops/network/pulls/<number>/merge" -d '{"Do":"merge"}'`, where `"Do":"merge"` asks for a merge commit. Then deploy and reconcile:

```bash on:ctl
nw-deploy edge2
cd /root/docs && docs-collect -o discovery.json && docs-reconcile discovery.json
```

### What happened

<!-- CAPTURED: ctl: nw-deploy edge2 && cd /root/docs && docs-collect -o discovery.json && docs-reconcile discovery.json -->

```text
[857|watchfrr] done
[843|zebra] done
[859|staticd] done
[842|mgmtd] done
[846|ospfd] done
[849|bgpd] done
nw-deploy: edge2 now runs main's routers/edge2.conf (10acac4540)
docs-reconcile: NetBox http://netbox against discovery of 2026-12-24T23:35:49Z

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

`nw-deploy` names the commit of `main` it loaded. The report ends with `nothing to fix` and exits 0: what remains is in both or not checked. The Predict: still different. Merging changes the repository, not the router; until the deploy, edge2 ran the old line, and the reconcile reads the router.

Both fixes left a record of why: a change-log message naming CHG-0931 in NetBox, and a reviewed pull request citing ops/tracker#2 in netops/network. Close lee's ticket with links to both.

```quiz
question: "Why not fix edge2 eth4 with a vtysh command on edge2 and stop there?"
choices:
  - text: "The next nw-deploy edge2 loads main's file, which still says core2, and puts the mistake back"
    correct: true
    why: "The repository is what each router should run. A hand fix that isn't in it is drift waiting to come back."
  - text: "vtysh can't change descriptions"
    why: "It can, in configure mode; the problem is the record of what edge2 should run."
  - text: "The reconcile reads the repository, so it would still report the difference"
    why: "The reconcile reads the router (FRR's interface descriptions), not the repository; it would show clean, until the next deploy."
```

## Part 4 — What each device runs: software versions against NetBox's platforms

### The idea

The reconcile compares cables, addresses and descriptions. It doesn't compare software, and software drifts too: a node is rebuilt from a newer image, a router is upgraded during a change window, and nobody updates the record. That matters on the day a security advisory names a version: whoever answers "which of our devices run it?" from NetBox answers from the record.

NetBox records software in two places. A **platform** is NetBox's object for "the type of software running on a device", and each device names one: here `FRR 10.4`, `Debian 13` or `Alpine Linux` (NetBox docs, Platforms). A platform is shared by many devices, so it is as exact as its name.

Anything finer, such as the patch release one device runs, needs a field of its own; NetBox has none built in, and a **custom field** on devices adds one, as `depends_on` does for services (NetBox docs, Custom Fields).

Each device can tell you what it runs. FRR's `show version` prints its release on the first line; a Linux host's `/etc/os-release` names its distribution and release (os-release(5): `PRETTY_NAME`, `VERSION_ID`). Ask the routers and the web servers from `ctl`, and NetBox what it records:

```bash on:ctl
for r in edge1 edge2 core1 core2; do echo "$r: $(ssh -n $r "vtysh -c 'show version'" | head -1)"; done
for h in web1 web2; do echo "$h: $(ssh -n $h '. /etc/os-release; echo $PRETTY_NAME')"; done
echo "ctl: $(. /etc/os-release; echo $PRETTY_NAME)"
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/dcim/devices/?limit=50" | jq -r '.results[] | "\(.name)\t\(.platform.name // "—")"'
```

- `vtysh -c 'show version'`, then `head -1`: FRR's first line, `FRRouting <release> (<host>) on Linux(<kernel>)`.
- `. /etc/os-release; echo $PRETTY_NAME`: the file is a list of shell variable assignments, so the shell can read it (os-release(5)).
- `.platform.name // "—"`: the device's platform, or a dash when it has none.

<!-- CAPTURED: ctl: the four reads above (before Task 4) -->
```text
edge1: FRRouting 10.4.1_git (edge1) on Linux(6.8.0-155-generic).
edge2: FRRouting 10.4.1_git (edge2) on Linux(6.8.0-155-generic).
core1: FRRouting 10.4.1_git (core1) on Linux(6.8.0-155-generic).
core2: FRRouting 10.4.1_git (core2) on Linux(6.8.0-155-generic).
web1: Debian GNU/Linux 13 (trixie)
web2: Debian GNU/Linux 13 (trixie)
ctl: Debian GNU/Linux 13 (trixie)
core1	FRR 10.4
core2	FRR 10.4
ctl	Debian 13
edge1	FRR 10.4
edge2	FRR 10.4
git	Debian 13
isp1	—
isp2	—
netbox	Debian 13
pg	Alpine Linux
sw1	Alpine Linux
valkey	Alpine Linux
web1	Debian 13
web2	Debian 13
```

`netbox`, `pg` and `sw1` can't be asked from `ctl`. Open a terminal on `netbox` and read the same file (on `pg` and `sw1` too, if you like):

```bash on:netbox
head -3 /etc/os-release
```

<!-- CAPTURED: netbox, then pg and sw1: head of /etc/os-release (before Task 4) -->
```text
PRETTY_NAME="Ubuntu 26.04.1 LTS"
NAME="Ubuntu"
VERSION_ID="26.04"
NAME="Alpine Linux"
ID=alpine
VERSION_ID=3.25.0
NAME="Alpine Linux"
ID=alpine
VERSION_ID=3.20.10
PRETTY_NAME="Alpine Linux v3.20"
```

```show
title: "NetBox's platforms against what each device runs"
text: "Step through the devices that answered: right, right but coarse, and wrong."
simplifies: "Six of NetBox's 14 devices, each with what it reported, cut to one line."
scene:
  type: table
  from: "show version and /etc/os-release on each node, capture 20261225-182036"
tables:
  versions:
    columns: [device, NetBox platform, the device says]
    rows:
      - [core1, FRR 10.4, FRRouting 10.4.1_git]
      - [web1, Debian 13, Debian GNU/Linux 13 (trixie)]
      - [ctl, Debian 13, Debian GNU/Linux 13 (trixie)]
      - [pg, Alpine Linux, Alpine 3.25.0]
      - [sw1, Alpine Linux, Alpine 3.20.10]
      - [netbox, Debian 13, Ubuntu 26.04.1 LTS]
simulate:
  - caption: "The routers and the Debian hosts agree with their platforms."
    mark: {versions: {core1: ok, web1: ok, ctl: ok}}
  - caption: "pg and sw1 run Alpine releases five apart, and NetBox can't tell them apart: Alpine Linux names no release."
    mark: {versions: {pg: warn, sw1: warn}}
  - caption: "The netbox node runs Ubuntu, not Debian: the record is wrong, and the device is right about itself."
    mark: {versions: {netbox: bad}}
```

**Predict.** An advisory names FRR 10.4.0, and only 10.4.0. From NetBox as it is now, can you tell whether Copperleaf's routers are affected?

**Task 4.** Give NetBox a `software_version` field on devices, record in it what each router runs, and put the `netbox` node on the platform it really runs:

```bash on:ctl
cat > /root/docs/versions.py <<'EOF'
import os, re, subprocess
import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])   # from /root/docs/env
MSG = "ops/tracker#2: what the device runs, from show version and /etc/os-release"
if not nb.extras.custom_fields.get(name="software_version"):
    nb.extras.custom_fields.create({"name": "software_version", "label": "Software version", "type": "text",
                                    "object_types": ["dcim.device"],
                                    "description": "the release the device reports, exactly as it reports it"})
for r in ["edge1", "edge2", "core1", "core2"]:
    first = subprocess.run(["ssh", "-n", r, "vtysh -c 'show version'"], capture_output=True, text=True,
                           check=True).stdout.splitlines()[0]
    release = re.match(r"FRRouting (\S+)", first).group(1)
    d = nb.dcim.devices.get(name=r)
    d.update({"custom_fields": {"software_version": f"FRRouting {release}"}, "changelog_message": MSG})
    print(f"{r}: platform {d.platform.name}, software_version FRRouting {release}")
generic = nb.dcim.manufacturers.get(name="Generic")
ubuntu = nb.dcim.platforms.get(slug="ubuntu-2604") or nb.dcim.platforms.create(
    {"name": "Ubuntu 26.04", "slug": "ubuntu-2604", "manufacturer": generic.id})
d = nb.dcim.devices.get(name="netbox")
d.update({"platform": ubuntu.id, "custom_fields": {"software_version": "Ubuntu 26.04.1 LTS"}, "changelog_message": MSG})
print(f"netbox: platform {ubuntu.name}, software_version Ubuntu 26.04.1 LTS")
EOF
python3 /root/docs/versions.py
```

| Line | What it does |
|---|---|
| `custom_fields.create({… "type": "text", "object_types": ["dcim.device"] …})` | a free-text field shown on every device; created once, so the script can run again |
| `re.match(r"FRRouting (\S+)", first)` | the release from the first line of `show version`: everything up to the next space |
| `d.update({"custom_fields": {…}, "changelog_message": MSG})` | a `PATCH` of the one field, with the reason in the change log (Part 2) |
| `platforms.get(slug=…) or platforms.create(…)` | the platform `Ubuntu 26.04`, made once; the manufacturer `Generic` is the one the other Linux platforms use |
| `"platform": ubuntu.id` | moves the `netbox` device to it; the release itself is the one its `/etc/os-release` printed above |

<!-- CAPTURED: ctl: python3 /root/docs/versions.py (Task 4) -->
```text
edge1: platform FRR 10.4, software_version FRRouting 10.4.1_git
edge2: platform FRR 10.4, software_version FRRouting 10.4.1_git
core1: platform FRR 10.4, software_version FRRouting 10.4.1_git
core2: platform FRR 10.4, software_version FRRouting 10.4.1_git
netbox: platform Ubuntu 26.04, software_version Ubuntu 26.04.1 LTS
```

### What happened

The Predict: no. `FRR 10.4` covers 10.4.0 and 10.4.1 alike, so NetBox alone could only say "maybe". With `software_version`, the answer is one field to read:

```bash on:ctl
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/dcim/devices/?limit=50" | jq -r '.results[] | select(.custom_fields.software_version != null) | "\(.name)\t\(.platform.name)\t\(.custom_fields.software_version)"'
```

- `.custom_fields.software_version != null`: only the devices that have a value; the others print nothing.

<!-- CAPTURED: ctl: the curl above (after Task 4) -->
```text
core1	FRR 10.4	FRRouting 10.4.1_git
core2	FRR 10.4	FRRouting 10.4.1_git
edge1	FRR 10.4	FRRouting 10.4.1_git
edge2	FRR 10.4	FRRouting 10.4.1_git
netbox	Ubuntu 26.04	Ubuntu 26.04.1 LTS
```

Filter on the client, as here, and check a server-side filter before you trust it: in the capture, `?cf_software_version__ic=10.4.1` returned all 14 devices, including those with no value, so that lookup was not applied to this field.

The `netbox` node was a plain error: its record was copied from the other Linux servers, and nothing ever compared it with the node. The two Alpine releases are a choice, not an error: a coarse platform can't be wrong about a release it doesn't name, but it can't answer the advisory question either.

```quiz
question: "Why record the router's release in a custom field instead of making a platform for each release, such as FRR 10.4.1?"
choices:
  - text: "Either works; a platform per release is shared and filterable, but every upgrade then needs a new platform object, while the field takes the exact string the device reports"
    correct: true
    why: "Both answer the advisory question. The field keeps the platform as the kind of software and the release beside it, as the device prints it."
  - text: "NetBox allows only three platforms"
    why: "There is no such limit; this lab just seeds three."
  - text: "A custom field is updated by NetBox itself from the device"
    why: "NetBox stores what someone writes; here the script writes what show version said. Keeping it current is the pipeline's job, or a person's."
```

```quiz
question: "The netbox node's record said Debian 13; the node says Ubuntu 26.04.1. Which side is wrong, and how do you know?"
choices:
  - text: "NetBox: the node's own /etc/os-release describes the image it runs, and nothing records a plan to run Debian there"
    correct: true
    why: "As in Part 2, the evidence decides: the device reporting itself, against a record nobody checked."
  - text: "The node: it should be rebuilt on Debian to match NetBox"
    why: "Only if a decision said so. Rebuilding a working node to fit an unchecked record would make the record the cause of an outage."
  - text: "Neither: the platform is only a label"
    why: "It is what an advisory search reads. A wrong label gives a wrong answer on the day it matters."
```

## Summary

- You kept the first report before fixing anything, because each fix shrinks the report and hides what belonged together.
- The report says what differs, not which side is wrong. The change records, the journal and LLDP from both ends decide that.
- One moved cable gave six rows of the report, and one correction in NetBox cleared all six.
- An approved change explained the move, so the network was right: you moved the cable, its addresses and its descriptions in NetBox, with the change's number in the change log.
- No change explained edge2's description, so NetBox was right: you fixed the router through a reviewed pull request and a deploy.
- A fix typed on the router would last only until the next deploy, and a merge changes nothing on the router until the deploy runs.
- The reconcile doesn't compare software. You recorded each router's release in a custom field and corrected the one platform that was wrong.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| In both | documented in NetBox and seen by discovery: nothing to do | What the reconcile compares |
| NetBox only | documented and not seen, although at least one end could have seen it | What the reconcile compares |
| Discovered only | seen and not documented | What the reconcile compares |
| Not checked | documented, but neither end can be asked, so discovery can't confirm it | What the reconcile compares |
| Change record | NetBox's entry for one create, update or delete: time, user, action, and copies from before and after | NetBox's change log and changelog_message |
| Change-log message | the reason sent with a write, stored on its change record and not on the object | NetBox's change log and changelog_message |
| Protected branch | a branch that takes no direct push and needs an approved pull request | Fixing the network through the repository |
| Re-terminate | give an existing cable new ends, so its history stays with it | Part 2 — The network is right: fix NetBox, with the reason |
| Platform | NetBox's object for the type of software a device runs, shared by many devices | Part 4 — What each device runs: software versions against NetBox's platforms |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check docs-asbuilt-reconcile
```

## Security lens

- An unexplained difference can be an attack, not an error: a link nobody recorded, or a description changed to hide what a port faces. Settle every row from the change records, never by copying either side over the other.
- The change log is evidence only if people can't rewrite it. Give the docs tools a NetBox token with only the rights they need, so a stolen token can't rewrite history; check who changed what with `/api/core/object-changes/?user_name=...`.
- A fix outside the repository is invisible to review. `main`'s protection, with one approval, is what makes the second pair of eyes mandatory; a bot approving everything, as in this lab, would make it a formality.

## Further consideration

1. The reconcile reports and never syncs. Which kinds of difference would you trust a script to fix by itself, and what would it need to read first?
2. Seven cables are not checked. What would it take to check each of them, and which would you do first?

## Reference

- [NetBox documentation: Change logging](https://netboxlabs.com/docs/netbox/features/change-logging/): before and after copies, time and user, the request ID, messages up to 200 characters (Concepts, Part 2)
- [NetBox documentation: ObjectChange](https://netboxlabs.com/docs/netbox/models/core/objectchange/): the change record's fields, `message` set by `changelog_message` (Concepts, Part 2)
- [NetBox v4.4 release notes](https://netboxlabs.com/docs/netbox/v4.4/release-notes/version-4.4): changelog comments, #19713, v4.4.0 (2025-09-02), "a short message explaining the change"; `changelog_message` on REST API writes (Introduction, Concepts)
- [NetBox v4.1 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-4.1/): change records moved from `/extras` to `/core`, `/api/core/object-changes/` (Concepts, Part 2)
- [NetBox documentation: REST API](https://netboxlabs.com/docs/netbox/integrations/rest-api/): `PATCH` with only the changed fields, `changelog_message`, `Authorization: Bearer nbt_...` (Part 2)
- [NetBox documentation: Cables](https://netboxlabs.com/docs/netbox/models/dcim/cable/): A and B ends, one termination per end on a single-position cable, the label (Part 2)
- [NetBox v3.3 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-3.3/): `a_terminations` and `b_terminations` as lists (Part 2)
- [NetBox documentation: Journaling](https://netboxlabs.com/docs/netbox/features/journaling/): journal entries as notes for history (Concepts, Part 2)
- [pynetbox documentation: Response](https://pynetbox.readthedocs.io/en/latest/response.html): `Record.update()` sends a `PATCH` of the changed fields (Part 2)
- [lldpd usage](https://lldpd.github.io/usage.html): `lldpcli show neighbors`, `ports`, `summary` (Parts 2 and 3)
- [Gitea documentation: Protected branches](https://docs.gitea.com/usage/access-control/protected-branches): no direct push, required approvals, stale approvals dismissed (Concepts, Part 3)
- [FRR documentation: vtysh](https://docs.frrouting.org/en/latest/vtysh.html): a configuration file read line by line as if typed into vtysh (Concepts, Part 3)
- `labs/ops-docs/asbuilt/configs/tools/docs-reconcile`, `docslib.py`, `ctl.sh` (`nw-deploy`) and `git.sh` (ops/tracker, branch protection, sam's bot) in this repository: what the tools compare and do (Concepts, all Parts)
- [NetBox documentation: Platforms](https://netboxlabs.com/docs/netbox/models/dcim/platform/): a platform as the type of software a device runs, with a manufacturer (Part 4)
- [NetBox documentation: Custom Fields](https://netboxlabs.com/docs/netbox/customization/custom-fields/): text fields, the object types a field applies to (Part 4)
- [NetBox documentation: Filtering](https://netboxlabs.com/docs/netbox/reference/filtering/): `cf_` before a custom field's name; `ic`, contains ignoring case, listed for string fields (Part 4)
- [os-release(5)](https://man7.org/linux/man-pages/man5/os-release.5.html): `/etc/os-release` as shell-compatible variable assignments, `PRETTY_NAME`, `VERSION_ID` (Part 4)
- [FRR documentation: Basic commands](https://docs.frrouting.org/en/stable-10.4/basic.html): `show version` (Part 4)
- [NetBox v2.4 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-2.4/): v2.4.0 (2018-08-06), Change Logging (#1898): a serialized copy of the object, the time and the user on every create, update and delete (Introduction)
