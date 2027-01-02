# Asking the network what it is connected to: LLDP, addresses and neighbor tables

## Introduction

**Where the module stands.** `docs-reading-discovery` explained discovery: ask every device what it sees
over the Link Layer Discovery Protocol (LLDP) and its own tables, and join the answers into one row per
link. It also told where LLDP came from. This lab runs that method on Copperleaf's network.

**What this lab is about.** `docs-asbuilt-tour` read what Copperleaf *recorded*. A record can only be
trusted once something independent of it agrees, and the independent witness here is the network itself.
So you collect its answers, by hand on one router first and then with a collector on every node, and keep
them as a dated record that the next labs compare with NetBox.

**Where the tool came from.** The LLDP speaker on Copperleaf's routers is lldpd, which its website
describes as an open-source implementation of LLDP for various Unix systems that also supports some
proprietary protocols ([lldpd](https://lldpd.github.io/)). It sends and receives LLDP, and includes a
subagent for the Simple Network Management Protocol (SNMP), so the same neighbor table can be read by a
poller. It runs on FreeBSD, GNU/Linux, macOS, NetBSD, OpenBSD and Solaris, but not on Windows, where
Windows Server has a built-in LLDP agent instead ([lldpd
README](https://github.com/lldpd/lldpd/blob/master/README.md)).

**Where this lab fits.** This is the second of the five `docs-asbuilt` labs. It comes after
`docs-asbuilt-tour` and before `docs-asbuilt-reconcile`, which compares the record you make today with
NetBox and fixes each difference on the side that is wrong.

## Before you start

- `docs-reading-discovery`: the four discovery sources, one row per link, and what discovery can't see. This lab runs it.
- `switching-lacp-lldp-lldp`: the Link Layer Discovery Protocol (LLDP) itself, its frames and `lldpcli`.
- `docs-asbuilt-tour`: Copperleaf's network as NetBox records it.

Part 4 also assumes you know how an Ethernet switch learns which Media Access Control (MAC) address is behind which port.

## Scenario

NetBox told you what Copperleaf *recorded*. Now ask the network what it *is*. sam left the team a collector, `docs-collect`, that logs in to every Copperleaf router and both web servers and writes down what each one sees. You start with one router by hand, so you know what the collector reads, then run it on all of them, and keep its answer in `netops/docs` as a dated record for lee's ticket `ops/tracker#2`.

The network is the one of `docs-asbuilt-tour`: Autonomous System (AS) 64500, four routers, two web servers, two providers. Every Copperleaf node also has an address on the ops local area network (LAN), `192.168.0.0/24`, through `sw1`.

| Node | Ops LAN `eth1` | Data links | Runs lldpd? | Login from `ctl` |
|---|---|---|---|---|
| `edge1` | `192.168.0.1` | `eth2` isp1, `eth3` core1, `eth4` edge2 | yes | `ssh edge1` |
| `edge2` | `192.168.0.2` | `eth2` isp2, `eth3` core2, `eth4` edge1 | yes | `ssh edge2` |
| `core1` | `192.168.0.3` | `eth2` edge1, `eth3` core2, `eth4` web1 | yes | `ssh core1` |
| `core2` | `192.168.0.4` | `eth2` edge2, `eth3` core1, `eth4` web2 | yes | `ssh core2` |
| `web1`, `web2` | `.31`, `.32` | `eth2` core1, core2 | no | `ssh web1`, `ssh web2` |
| `isp1`, `isp2` | none | `eth1` edge1, edge2; `eth2` each other | yes | none: not Copperleaf's |
| `sw1` | bridge | `eth1`–`eth11`: one port per ops LAN node | yes | none |
| `ctl`, `git`, `netbox`, `pg`, `valkey` | `.10`, `.11`, `.20`–`.22` | none | not asked | |

Work on `ctl` as `root`. `ssh <node>` logs in as the account `netops` with your lab-only test key; `netops` may ask lldpd for its neighbors and run FRRouting's (FRR's) shell, `vtysh`; this lab only reads. Your files go under `/root/docs`.

## Concepts for this lab

**lldpd and lldpcli.** Every router, both providers and `sw1` run lldpd, an open-source LLDP daemon. It sends a frame out of each port naming the device (its *system name*) and the port, and remembers what it hears from the other end. `lldpcli` asks it what it heard.

The lab sets two things (`configs/router-init.sh`, `isp-init.sh`, `sw1.sh`): the port ID is the interface name (`lldpcli configure lldp portidsubtype ifname`, instead of the default Media Access Control (MAC) address), and `eth0`, the platform's own management port, is left out. So a neighbor's port reads `eth3`, the name NetBox uses.

**lldpcli's JSON.** `lldpcli -f json show neighbors` prints JavaScript Object Notation (JSON): under `lldp.interface`, one entry per local port that heard someone, keyed by the local interface name. Inside, `chassis` is keyed by the neighbor's system name, and `port.id` has a `type` (`ifname` here) and a `value` (`eth3`). One trap: lldpd's manual says plain `json`'s structure changes with the number of interfaces and neighbors (`json0` doesn't), so a parser must accept one entry as an object and several as a list.

**The collector.** `docs-collect` logs in over Secure Shell (SSH) and asks each router five things (its own help text):

| Question | Command | What it adds |
|---|---|---|
| who is on each port? | `lldpcli -f json show neighbors` | the neighbor's name and port |
| what are my interfaces? | `ip -j addr show` | state and IPv4 addresses |
| which addresses answer on each port? | `ip -j neigh show` | the neighbor table (for IPv4, the Address Resolution Protocol (ARP) table) |
| how does FRR see each port? | `vtysh -c 'show interface json'` | its description |
| who are my routing neighbors? | `vtysh -c 'show ip ospf neighbor json'` | Open Shortest Path First (OSPF) adjacencies |

From the web servers it reads only `ip -j addr show`, after one ping to their gateway, so the core's neighbor table holds them. It then writes one row per link, the two ends in a fixed order, each marked with how it was seen: `lldp` (a neighbor said its name and port) or `neighbor-table` (lldpd heard nobody on that port, but exactly one known device's address answers there). `eth0` is skipped everywhere. A node that doesn't answer is listed under `errors`, and the collector exits with status 1.

## Part 1 — One router, by hand

### The idea

A collector is only as trustworthy as your understanding of what it reads. Before trusting `docs-collect`'s list of a dozen links, read one router's raw answer yourself and find each link in it. LLDP frames are on the wire right now, on every port lldpd uses:

```show
title: "LLDP between core1 and edge1, live"
text: "Press ▶ Live: each dot is an LLDP frame on the core1–edge1 link, one from each end."
live:
  link: core1:eth2
  filter: LLDP
```

**Predict.** core1 has three data ports and one ops LAN port. How many neighbors will lldpd on core1 report, and which port stays silent?

**Task 1.** Save core1's LLDP neighbors, as JSON, to `/root/docs/core1-lldp.json`:

```bash on:ctl
mkdir -p /root/docs && ssh -n core1 lldpcli -f json show neighbors > /root/docs/core1-lldp.json
```

```vendors
ios-xe:
  cmd: |
    # a plain table, not JSON
    show lldp neighbors
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/cdp-lldp-mac-udld/cdp-lldp-mac-udld-configuration-guide/c-configure-lldp.html
junos:
  cmd: |
    # a plain table, not JSON
    show lldp neighbors
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/multicast-l2/topics/concept/lldp-op-md-cmd-table.html
```

- `ssh -n core1`: log in to core1 as `netops` (from `/root/.ssh/config`) and run the rest of the line there; `-n`: ssh reads no input, so the rest of the block still runs.
- `lldpcli -f json show neighbors`: lldpd's neighbors, in JSON.
- `> /root/docs/core1-lldp.json`: the output lands on `ctl`, in the file the check reads.

Then pull out the three things a row needs, for each local port:

```bash on:ctl
jq -r '.lldp.interface[] | to_entries[] | "\(.key): \(.value.chassis | keys[0]) \(.value.port.id.value)"' /root/docs/core1-lldp.json
```

- `.lldp.interface[]`: each entry of the list (one per local port that heard someone).
- `to_entries[]`: turns `{"eth2": {…}}` into a key (the local port) and a value (what it heard).
- `.value.chassis | keys[0]`: the first key of `chassis`, the neighbor's system name.
- `.value.port.id.value`: the neighbor's port ID, its interface name.

<!-- CAPTURED: ctl: jq -r '.lldp.interface[] | to_entries[] | "\(.key): \(.value.chassis | keys[0]) \(.value.port.id.value)"' /root/docs/core1-lldp.json -->
```text
eth1: sw1 eth5
eth2: edge1 eth3
eth3: core2 eth3
```

To see the whole answer for one port, field by field:

```bash on:ctl
jq '.lldp.interface[] | select(has("eth2"))' /root/docs/core1-lldp.json
```

<!-- CAPTURED: ctl: jq '.lldp.interface[] | select(has("eth2"))' /root/docs/core1-lldp.json -->
```text
{
  "eth2": {
    "via": "LLDP",
    "rid": "3",
    "age": "0 day, 00:05:51",
    "chassis": {
      "edge1": {
        "id": {
          "type": "mac",
          "value": "aa:c1:ab:d4:e6:2d"
        },
        "descr": "Alpine Linux v3.20 Linux 6.8.0-163-generic #163-Ubuntu SMP PREEMPT_DYNAMIC Mon Dec  7 15:11:42 UTC 2026 x86_64",
        "mgmt-ip": [
          "192.168.0.1",
          "3fff:172:20:20::1f"
        ],
        "mgmt-iface": [
          "788",
          "802"
        ],
        "capability": [
          {
            "type": "Bridge",
            "enabled": false
          },
          {
            "type": "Router",
            "enabled": true
          },
          {
            "type": "Wlan",
            "enabled": false
          },
          {
            "type": "Station",
            "enabled": false
          }
        ]
      }
    },
    "port": {
      "id": {
        "type": "ifname",
        "value": "eth3"
      },
      "descr": "eth3",
      "ttl": "120"
    }
  }
}
```

```show
title: "core1's LLDP neighbors, read field by field"
text: "The command, its answer, and the three fields that become a row."
simplifies: "The JSON cut to one port and to the fields read here (descr, mgmt-ip, capability left out); the full file has one entry per port that heard someone."
scene: {type: terminal, host: "root@ctl: /root/docs", prompt: "#", from: "docs-asbuilt-discover, a captured run (lldpd on pyite/frr); trimmed to the fields read here"}
simulate:
  - caption: "ctl asks core1's lldpd for its neighbors over SSH, as JSON, and keeps the answer in a file."
    run:
      cmd: jq '.lldp.interface[] | select(has("eth2"))' /root/docs/core1-lldp.json
      out: "{\n  \"eth2\": {\n    \"via\": \"LLDP\",\n    \"chassis\": {\n      \"edge1\": {\"id\": {\"type\": \"mac\", \"value\": \"aa:c1:ab:d4:e6:2d\"}}\n    },\n    \"port\": {\"id\": {\"type\": \"ifname\", \"value\": \"eth3\"}, \"ttl\": \"120\"}\n  }\n}"
      hl: {"\"eth2\"": warn}
  - caption: "The key of the entry is core1's own port; the key inside chassis is the neighbor's system name; port.id.value is the neighbor's port."
    run:
      hl: {"\"edge1\"": info, "\"eth3\"": info}
```

### What happened

The Predict: three neighbors. `eth2` hears edge1 on its `eth3`, `eth3` hears core2 on its `eth3`, and `eth1` hears `sw1`, on the switch port core1 is plugged into. `eth4` stays silent: web1 runs no lldpd, so it sends nothing and core1 hears nobody there. `eth0` isn't in the answer at all, because lldpd doesn't use it.

The system name is the field that names the device, not the chassis ID: lldpd computes the chassis ID from a MAC address, which NetBox doesn't hold (`docs-reading-discovery`). With the port ID set to the interface name, each entry already reads like half of a NetBox cable: `core1 eth2 — edge1 eth3`.

```quiz
question: "core1's LLDP answer has no entry for eth4. What does that tell you about the core1–web1 link?"
choices:
  - text: "Nothing yet: web1 sends no LLDP, so another source (the neighbor table) has to place it"
    correct: true
    why: "Silence from LLDP means nobody spoke LLDP, not that the cable is gone. A device without lldpd is one of discovery's known blind spots."
  - text: "That the link is down"
    why: "A down link is one reason for silence, but web1 never sends LLDP, so the silence is there even when the link is up."
  - text: "That NetBox's cable on eth4 is wrong"
    why: "Nothing has been compared with NetBox yet, and missing LLDP can't prove a cable wrong."
```

## Part 2 — Every node, with the collector

### The idea

Doing Part 1 on six nodes, and joining the answers by hand, is slow and easy to get wrong. The collector does the same reads every time, writes them into one file with the raw answers kept, and tells you which node didn't answer.

**Predict.** The lab has 20 links in its topology file. How many links can the collector find, and which can it never see?

**Task 2.** Collect discovery from every Copperleaf router and both web servers into `/root/docs/discovery.json`:

```bash on:ctl
cd /root/docs && docs-collect -o discovery.json
```

- `docs-collect`: the team's collector, on the path on `ctl` (its source is `tools/docs-collect` in `netops/docs`).
- `-o discovery.json`: the file to write. The defaults `--routers edge1,edge2,core1,core2` and `--hosts web1,web2` name who is asked.

<!-- CAPTURED: ctl: cd /root/docs && docs-collect -o discovery.json -->
```text
docs-collect: 12 links from 6 nodes (core1, core2, edge1, edge2, web1, web2) -> discovery.json
```

The one line it prints counts links and nodes; a node that didn't answer would follow as `not collected: …`. Now list the links, each with how it was seen:

```bash on:ctl
jq -r '.links[] | "\(.a[0]) \(.a[1]) -- \(.b[0]) \(.b[1])   [\(.seen_by | join(", "))]"' /root/docs/discovery.json
```

- `.links[]`: each discovered link; `.a` and `.b` are its two ends, `[device, interface]`, in a fixed order.
- `.seen_by`: `lldp`, `neighbor-table`, or both.

<!-- CAPTURED: ctl: jq -r '.links[] | "\(.a[0]) \(.a[1]) -- \(.b[0]) \(.b[1])   [\(.seen_by | join(", "))]"' /root/docs/discovery.json -->
```text
core1 eth1 -- sw1 eth5   [lldp]
core1 eth2 -- edge1 eth3   [lldp]
core1 eth3 -- core2 eth3   [lldp]
core1 eth4 -- web1 eth2   [neighbor-table]
core2 eth1 -- sw1 eth6   [lldp]
core2 eth2 -- edge2 eth3   [lldp]
core2 eth4 -- web2 eth2   [neighbor-table]
edge1 eth1 -- sw1 eth3   [lldp]
edge1 eth2 -- isp1 eth1   [lldp]
edge1 eth4 -- edge2 eth4   [lldp]
edge2 eth1 -- sw1 eth4   [lldp]
edge2 eth2 -- isp2 eth1   [lldp]
```

Follow the web1 link back to what a node really said. It came from core1's neighbor table on `eth4`:

```bash on:ctl
jq '.raw.core1.neigh[] | select(.dev == "eth4")' /root/docs/discovery.json
```

- `.raw.core1.neigh`: core1's answer to `ip -j neigh show`, kept as it came.
- `select(.dev == "eth4")`: only the entries on eth4.

<!-- CAPTURED: ctl: jq '.raw.core1.neigh[] | select(.dev == "eth4")' /root/docs/discovery.json -->
```text
{
  "dst": "198.51.100.10",
  "dev": "eth4",
  "lladdr": "aa:c1:ab:72:c6:62",
  "state": [
    "REACHABLE"
  ]
}
{
  "dst": "fe80::a8c1:abff:fe72:c662",
  "dev": "eth4",
  "lladdr": "aa:c1:ab:72:c6:62",
  "state": [
    "STALE"
  ]
}
```

```show
title: "docs-collect's links, and how each was seen"
text: "The collector's run, then its link list read by how each link was found."
simplifies: "The terminal output of one run; the raw answers in the file are left out."
scene: {type: terminal, host: "root@ctl: /root/docs", prompt: "#", from: "docs-asbuilt-discover, a captured run"}
simulate:
  - caption: "The collector asks six nodes and prints one line: how many links, from which nodes."
    run:
      cmd: docs-collect -o discovery.json
      out: "docs-collect: 12 links from 6 nodes (core1, core2, edge1, edge2, web1, web2) -> discovery.json"
      hl: {"12 links": warn}
  - caption: "Most links were seen over LLDP; the two to the web servers came from the cores' neighbor tables."
    run:
      cmd: "jq -r '.links[] | …' discovery.json"
      out: "core1 eth1 -- sw1 eth5   [lldp]\ncore1 eth2 -- edge1 eth3   [lldp]\ncore1 eth3 -- core2 eth3   [lldp]\ncore1 eth4 -- web1 eth2   [neighbor-table]\ncore2 eth1 -- sw1 eth6   [lldp]\ncore2 eth2 -- edge2 eth3   [lldp]\ncore2 eth4 -- web2 eth2   [neighbor-table]\nedge1 eth1 -- sw1 eth3   [lldp]\nedge1 eth2 -- isp1 eth1   [lldp]\nedge1 eth4 -- edge2 eth4   [lldp]\nedge2 eth1 -- sw1 eth4   [lldp]\nedge2 eth2 -- isp2 eth1   [lldp]"
      hl: {"[neighbor-table]": info}
```

What the collector can't confirm, drawn on the lab's own topology:

```show
title: "The links discovery can't confirm"
text: "Step through the ops LAN, the providers and the web servers' management ports."
simplifies: "Only the links the collector misses are marked; its raw answers decide each case."
simulate:
  - caption: "The routers' eth1 ports hear sw1 over LLDP, so those four links are found, from the routers' side."
    ports: {core1:eth1: {text: hears sw1, tone: ok}, core2:eth1: {text: hears sw1, tone: ok}, edge1:eth1: {text: hears sw1, tone: ok}, edge2:eth1: {text: hears sw1, tone: ok}}
  - caption: "Nobody asks sw1, ctl, git or the NetBox nodes, and many devices answer on a router's eth1, so the neighbor table can't say which sw1 port each is on."
    ports: {sw1:eth1: {text: unconfirmed, tone: muted}, sw1:eth2: {text: unconfirmed, tone: muted}, sw1:eth9: {text: unconfirmed, tone: muted}}
  - caption: "web1 and web2 run no lldpd, so their eth1 ports to sw1 are unconfirmed too; only their eth2 links are placed, by the cores' neighbor tables."
    ports: {sw1:eth7: {text: unconfirmed, tone: muted}, sw1:eth8: {text: unconfirmed, tone: muted}, core1:eth4: {text: neighbor table, tone: info}}
  - caption: "The edges hear isp1 and isp2 over LLDP, but nobody can log in to the providers, so their own link isp1–isp2 is never seen."
    links: {isp1:eth2: none}
    ports: {isp1:eth2: {text: not ours, tone: muted}}
```

### What happened

The Predict: 12 links, from 6 nodes. Each of the six router-to-router and router-to-provider links was heard over LLDP, from one end or both. The four router-to-`sw1` links were heard from the routers' side, on the sw1 port each router is plugged into. The cores' `eth4` links to web1 and web2 were placed by the neighbor table: lldpd heard nobody there, and exactly one known address (web1's `198.51.100.10`, web2's `198.51.100.74`) answered.

The other 8 links are real but can't be confirmed. The ops LAN hosts (`ctl`, `git`, `netbox`, `pg`, `valkey`) and the web servers' `eth1` ports sit on `sw1`, which isn't asked, and too many addresses answer on a router's `eth1` for the neighbor table to pin any one of them to a switch port.

The `isp1–isp2` link is inside the providers' networks. These are exactly the blind spots of `docs-reading-discovery`: a device without LLDP, a node nobody can ask, a provider's network. When `docs-asbuilt-reconcile` compares this file with NetBox, it puts such cables in "not checked", never in "wrong".

```quiz
question: "The collector reports core1 eth4 -- web1 eth2 seen by neighbor-table. Why not lldp as well?"
choices:
  - text: "web1 runs no lldpd, so core1 hears nobody on eth4; the neighbor table is used only on ports where LLDP heard nobody"
    correct: true
    why: "That is the collector's rule: LLDP first, and the neighbor table on silent ports where exactly one known device answers."
  - text: "Because web1 is not a router"
    why: "sw1 is not a router either and was heard over LLDP. What matters is whether the device sends LLDP."
  - text: "Because the neighbor table is more reliable than LLDP"
    why: "It is weaker: it only says an address answered, not which port it is on at the far end; web1's port comes from web1's own address list."
```

## Part 3 — Keep it as a record

### The idea

`discovery.json` on `ctl` answers "what did the network say?" for one moment, and only for you. Committed to `netops/docs`, it becomes a dated record that anyone on the team can read, that the next run can be compared with (`git diff`), and that lee's ticket can point at. The collector stamps the file with `collected_at`, in Coordinated Universal Time (UTC), so the commit can say when the network said it.

```show
title: "From ctl to netops/docs"
text: "Clone, copy, commit, push: the discovery file becomes part of the docs repository's history."
simplifies: "The output of the four commands, trimmed; Git's progress lines are left out."
scene: {type: terminal, host: "root@ctl: /root/netops-docs", prompt: "#", from: "docs-asbuilt-discover, a captured run (Git on pyite/auto)"}
simulate:
  - caption: "The repository already holds jo's hand-made docs and the tools. Your commit adds discovery/discovery.json."
    run:
      cmd: git log --oneline -1
      out: "4d148fe Discovery: what the network said on 2026-12-24T18:17:10Z"
      hl: {"4d148fe": warn}
  - caption: "After the push, main's newest commit is yours, named after the moment the network was asked."
    run:
      hl: {"2026-12-24T18:17:10Z": ok}
```

**Task 3.** Commit the discovery file to `main` of `netops/docs`, as `discovery/discovery.json`:

```bash on:ctl
[ -d /root/netops-docs/.git ] || git clone -q http://git:3000/netops/docs.git /root/netops-docs
cd /root/netops-docs && git pull -q --rebase
mkdir -p discovery && cp /root/docs/discovery.json discovery/discovery.json
git add discovery/discovery.json
git diff --cached --quiet || git commit -q -m "Discovery: what the network said on $(jq -r .collected_at discovery/discovery.json)"
git push -q origin main
git log --oneline -1
```

| Line | What it does |
|---|---|
| `[ -d …/.git ] \|\| git clone -q …` | clones `netops/docs` from the lab's Gitea once; `-q` keeps it quiet. Your Gitea login (`you`, a test password) is in Git's credential store on `ctl` |
| `git pull -q --rebase` | takes any newer commits first, so the push isn't refused |
| `cp …` | the file goes where the check and the next labs look for it |
| `git diff --cached --quiet \|\|` | commits only if the file changed; a second run commits nothing |
| `$(jq -r .collected_at …)` | the collection time, in the commit message |
| `git push -q origin main` | publishes it; `main` of `netops/docs` takes direct pushes (only `netops/network` is protected) |

<!-- CAPTURED: ctl: cd /root/netops-docs && git log --oneline -1 -->
```text
4d148fe Discovery: what the network said on 2026-12-24T18:17:10Z
```

### What happened

`main` of `netops/docs` now has `discovery/discovery.json`; open it in [Gitea](web:git:3000) under `netops/docs` to see it rendered as JSON, with your commit beside it. Because the raw answers are inside, anyone can check a link against what a node said without logging in to the network. And the next time someone collects, `git diff` shows exactly which links appeared or vanished. `docs-asbuilt-pipeline` runs the same collection as a job, on every push and on a schedule, so that nobody has to remember it. That job publishes the pages; this raw record is still one you commit yourself.

```quiz
question: "Next month someone collects again and commits. git diff shows the link core2 eth2 -- edge2 eth3 removed. What is the first thing to check?"
choices:
  - text: "Whether that link was down, or lldpd stopped on core2 or edge2, when the collection ran"
    correct: true
    why: "Discovery can't see a link that is down or a silent daemon; a vanished link is a question for the network before it is a change to any record."
  - text: "Delete the cable from NetBox, since discovery shows it is gone"
    why: "NetBox is the reference. A missing link in discovery is a difference to explain, not an instruction to delete."
  - text: "Revert the commit, since the old file was right"
    why: "The file is a record of what the network said; reverting it would hide what happened."
```

## Part 4 — The ops LAN, from sw1's own tables

### The idea

Part 2 left eight links unconfirmed. Seven of them are on the ops LAN: `ctl`, `git`, `netbox`, `pg`, `valkey`, `web1` and `web2`, each on one port of `sw1`, and none of them sends LLDP. Nobody can confirm those cables by asking the hosts.

But the switch itself knows: every Ethernet bridge keeps a **forwarding database** (FDB), a table of which MAC address it last saw arrive on which port, so it knows where to send a frame for that address. The Linux bridge on `sw1` fills it by itself from the traffic, and `bridge fdb show` prints it (bridge(8)).

The FDB gives MAC address → port. The hosts are known by their Internet Protocol (IP) addresses, so you need one more table, which `ctl` already has: its own neighbor table, IP address → MAC address, for every host it has talked to on the ops LAN. Joined, the two answer the question Part 2 couldn't: which `sw1` port each host is on. Then compare with the cable NetBox records for that host's `eth1`.

| Step | Table | Answers |
|---|---|---|
| 1 | NetBox: the host's address on `eth1` | `web1` is `192.168.0.31` |
| 2 | `ctl`'s neighbor table (`ip -j neigh`) | `192.168.0.31` is MAC `aa:c1:ab:…` |
| 3 | `sw1`'s FDB (`bridge fdb show`) | that MAC arrived on `sw1` `eth7` |
| 4 | NetBox: the cable on `web1` `eth1` | NetBox says `sw1` `eth7` |

Two traps:

- **Learned entries expire.** An FDB entry that the bridge learned is *dynamic*, or "age-able": the bridge forgets an address it hasn't heard from for its ageing time, so a quiet host can vanish from the table (bridge(8); ip-link(8), `ageing_time`). Ping every host just before you read it.
- **Most of the table isn't learned at all.** The bridge lists its own ports' addresses and the multicast groups as `permanent`, a synonym for `local` (bridge(8)). Filter those out.

NetBox can keep the answer. Since NetBox 4.2, a MAC address is an object of its own, assigned to an interface, and one of an interface's MAC addresses can be its *primary* one (NetBox docs, MAC Address; v4.2 release notes). With the MAC recorded on each host's `eth1`, the next person can go straight from `sw1`'s table to NetBox's interface, without the neighbor table.

**Predict.** `sw1` runs lldpd too. Which of its eleven ports will `lldpcli` on `sw1` report a neighbor on, and which ports can only the FDB explain?

**Task 4.** Record each ops LAN host's MAC address on its `eth1` in NetBox, from `ctl`'s neighbor table, and print what NetBox says each one is cabled to:

```bash on:ctl
cat > /root/docs/ops-macs.py <<'EOF'
import json, os, subprocess
import pynetbox

nb = pynetbox.api(os.environ["NETBOX_URL"], token=os.environ["NETBOX_TOKEN"])   # from /root/docs/env
HOSTS = ["ctl", "git", "netbox", "pg", "valkey", "web1", "web2"]      # the ops LAN ports discovery can't confirm
for h in HOSTS:
    i = nb.dcim.interfaces.get(device=h, name="eth1")
    ip = str(next(iter(nb.ipam.ip_addresses.filter(interface_id=i.id))).address).split("/")[0]
    if h == "ctl":                                    # ctl's own port: its link, not its neighbor table
        mac = json.loads(subprocess.run(["ip", "-j", "link", "show", "eth1"], capture_output=True, text=True).stdout)[0]["address"]
    else:
        subprocess.run(["ping", "-c", "1", "-W", "1", ip], capture_output=True)
        mac = json.loads(subprocess.run(["ip", "-j", "neigh", "show", ip, "dev", "eth1"], capture_output=True, text=True).stdout)[0]["lladdr"]
    mac = mac.upper()
    m = next((x for x in nb.dcim.mac_addresses.filter(mac_address=mac) if x.assigned_object_id == i.id), None)
    if m is None:
        m = nb.dcim.mac_addresses.create({"mac_address": mac, "assigned_object_type": "dcim.interface",
                                          "assigned_object_id": i.id,
                                          "changelog_message": "ops/tracker#2: MAC from ctl's neighbor table, port from sw1's FDB"})
    i.update({"primary_mac_address": m.id})
    peer = dict(i)["link_peers"][0]
    print(f"{h} eth1  {ip:<13} {mac.lower()}  NetBox: {peer['device']['name']} {peer['name']}")
EOF
python3 /root/docs/ops-macs.py
```

| Line | What it does |
|---|---|
| `ip_addresses.filter(interface_id=i.id)` | the host's address on `eth1`, as NetBox records it (step 1) |
| `ip -j link show eth1` | for `ctl` itself: the port's own MAC address (`address`) |
| `ping -c 1 -W 1`, then `ip -j neigh show <ip> dev eth1` | one ping so the host is fresh in `ctl`'s neighbor table and in `sw1`'s FDB, then the MAC it answered from (`lladdr`, step 2) |
| `mac_addresses.filter(…)`, then `create(…)` | look first, then create a MAC address object assigned to the interface (`assigned_object_type` and `_id`) |
| `i.update({"primary_mac_address": m.id})` | makes it the interface's primary MAC; NetBox's `mac_address` field on the interface then shows it |
| `link_peers` | the far end of the interface's cable in NetBox (step 4) |

<!-- CAPTURED: ctl: python3 /root/docs/ops-macs.py (Task 4) -->
```text
ctl eth1  192.168.0.10  aa:c1:ab:26:7c:31  NetBox: sw1 eth1
git eth1  192.168.0.11  aa:c1:ab:53:25:3e  NetBox: sw1 eth2
netbox eth1  192.168.0.20  aa:c1:ab:3f:91:d5  NetBox: sw1 eth9
pg eth1  192.168.0.21  aa:c1:ab:f1:83:eb  NetBox: sw1 eth10
valkey eth1  192.168.0.22  aa:c1:ab:1c:eb:e2  NetBox: sw1 eth11
web1 eth1  192.168.0.31  aa:c1:ab:61:2c:f8  NetBox: sw1 eth7
web2 eth1  192.168.0.32  aa:c1:ab:b8:ac:aa  NetBox: sw1 eth8
```

Now ask the switch. Open a terminal on `sw1`:

```bash on:sw1
bridge fdb show br br0 | grep -v permanent
lldpcli -f json show neighbors | jq -r '.lldp.interface | if type == "array" then . else [.] end | .[] | to_entries[] | "\(.key) hears \(.value.chassis | keys[0]) \(.value.port.id.value)"'
```

- `bridge fdb show br br0`: the forwarding database of the bridge `br0`, every port; one line per entry, the MAC address first, then `dev <port>`.
- `grep -v permanent`: drops the bridge's own and multicast entries, leaving what it learned.
- `lldpcli -f json show neighbors`, then `jq`: who lldpd on `sw1` hears, on which port; the `if type == "array"` takes both shapes of lldpcli's JSON (Concepts).

<!-- CAPTURED: sw1: the two commands above (after Task 4) -->
```text
aa:c1:ab:61:2c:f8 dev eth7 master br0 
aa:c1:ab:1c:eb:e2 dev eth11 master br0 
aa:c1:ab:b8:ac:aa dev eth8 master br0 
aa:c1:ab:3f:91:d5 dev eth9 master br0 
aa:c1:ab:14:b7:fe dev eth6 master br0 
aa:c1:ab:f1:83:eb dev eth10 master br0 
aa:c1:ab:53:25:3e dev eth2 master br0 
aa:c1:ab:4c:76:1b dev eth3 master br0 
aa:c1:ab:26:7c:31 dev eth1 master br0 
aa:c1:ab:8b:f8:36 dev eth4 master br0 
aa:c1:ab:9f:2a:9d dev eth5 master br0 
eth3 hears edge1 eth1
eth4 hears edge2 eth1
eth5 hears core1 eth1
eth6 hears core2 eth1
```

```show
title: "Which sw1 port each ops LAN host is on"
text: "Step through the join: NetBox's address, ctl's neighbor table, sw1's FDB, NetBox's cable."
simplifies: "Four of the seven hosts; each MAC address is cut to its last three bytes."
scene:
  type: table
  from: "ops-macs.py on ctl and bridge fdb on sw1, capture 20261225-182036"
tables:
  join:
    columns: [host, address, MAC, sw1 FDB, NetBox cable]
    rows:
      - [ctl, 192.168.0.10, "…:26:7c:31", eth1, sw1 eth1]
      - [netbox, 192.168.0.20, "…:3f:91:d5", eth9, sw1 eth9]
      - [valkey, 192.168.0.22, "…:1c:eb:e2", eth11, sw1 eth11]
      - [web1, 192.168.0.31, "…:61:2c:f8", eth7, sw1 eth7]
simulate:
  - caption: "From NetBox: each host's address on eth1. From ctl's neighbor table: the MAC address that answered for it."
    mark: {join: {ctl: info, netbox: info, valkey: info, web1: info}}
  - caption: "From sw1's FDB: the port each MAC address arrived on. No host sent LLDP; the frames themselves gave them away."
    mark: {join: {netbox: warn, valkey: warn}}
  - caption: "NetBox's cable on each host's eth1 names the same sw1 port: the seven unconfirmed cables are confirmed."
    mark: {join: {ctl: ok, netbox: ok, valkey: ok, web1: ok}}
```

### What happened

Put the two outputs side by side. Every MAC address `ops-macs.py` printed is in `sw1`'s table, on the port NetBox's cable names: `web1`'s `aa:c1:ab:61:2c:f8` arrived on `eth7`, and NetBox says `web1 eth1 -- sw1 eth7`; the same for all seven. The four ports left over, `eth3` to `eth6`, are the routers, and `sw1`'s lldpd hears each of them by name. The Predict: `lldpcli` reports neighbors on those four ports only; the other seven can be explained by the FDB alone.

NetBox now holds each host's MAC address on its `eth1`, uppercase as NetBox writes it:

```bash on:ctl
curl -s -H "Authorization: Bearer $NETBOX_TOKEN" "$NETBOX_URL/api/dcim/mac-addresses/?limit=50" | jq -r '.results[] | "\(.assigned_object.device.name) \(.assigned_object.name) \(.mac_address)"'
```

<!-- CAPTURED: ctl: curl … /api/dcim/mac-addresses/ (after Task 4) -->
```text
valkey eth1 AA:C1:AB:1C:EB:E2
ctl eth1 AA:C1:AB:26:7C:31
netbox eth1 AA:C1:AB:3F:91:D5
git eth1 AA:C1:AB:53:25:3E
web1 eth1 AA:C1:AB:61:2C:F8
web2 eth1 AA:C1:AB:B8:AC:AA
pg eth1 AA:C1:AB:F1:83:EB
```

The reconcile's "not checked" list in `docs-asbuilt-reconcile` will still show these seven cables, because `docs-collect` doesn't ask `sw1`; what changed is that you checked them by hand, from evidence, and left the evidence in NetBox.

```quiz
question: "You read sw1's FDB and web2's MAC address is missing, though NetBox says web2 is on sw1 eth8. What do you do first?"
choices:
  - text: "Ping web2 from ctl and read the table again: a learned entry is dynamic and ages out when the host has been quiet"
    correct: true
    why: "bridge(8) calls learned entries age-able. A missing entry means 'not heard lately', not 'not plugged in', until fresh traffic says otherwise."
  - text: "Delete the cable web2 eth1 -- sw1 eth8 from NetBox"
    why: "An empty row in an ageing table is not evidence that the cable is gone; NetBox stays as it is until the evidence says it is wrong."
  - text: "Add the MAC address to the FDB by hand with bridge fdb add"
    why: "A static entry would make the table say what you wrote, not what the bridge saw: the opposite of discovery."
```

```quiz
question: "Why record each host's MAC address on its interface in NetBox, when the check could be done again any time?"
choices:
  - text: "So the next person can go from a MAC address in sw1's table straight to the NetBox interface it belongs to"
    correct: true
    why: "With the MAC on the interface, the FDB joins NetBox directly; the neighbor table is needed only once, to learn each MAC."
  - text: "Because NetBox refuses a cable to an interface without a MAC address"
    why: "Cables don't need MAC addresses; the seven cables were in NetBox before this Part."
  - text: "Because the bridge reads NetBox to fill its FDB"
    why: "The bridge learns from the frames it sees, and knows nothing of NetBox."
```

## Summary

- You read core1's LLDP answer by hand before trusting the collector: each entry gives the local port, the neighbor's system name and the neighbor's port ID.
- Silence from LLDP means only that nobody spoke LLDP. core1 hears nothing from web1 although the link is up.
- The collector found 12 links from 6 nodes: LLDP first, and the neighbor table on a silent port where exactly one known device answers.
- Eight of the lab's 20 links couldn't be confirmed, because neither end could be asked or the link belongs to the providers.
- A committed discovery file is a dated record: anyone can check a link against the raw answers and compare one run with the next.
- You confirmed seven of those eight links another way: the neighbor table gave each host's MAC address, and the switch's forwarding database gave the port it arrived on.
- A learned entry in the forwarding database expires, so a missing entry means a host not heard lately, not a host unplugged.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| lldpd | the open-source LLDP daemon that sends and hears the frames | Concepts for this lab |
| System name | the LLDP field that names the sending device | Concepts for this lab |
| Port ID | the LLDP field that names the sender's port; set to the interface name in this lab | Concepts for this lab |
| Collector | the script that asks every node the same questions and joins the answers into one list of links | Concepts for this lab |
| Neighbor table | the addresses that answer on each port, with their MAC addresses; for IPv4, the ARP table | Concepts for this lab |
| Discovery record | the collector's file, committed with the time the network was asked | Part 3 — Keep it as a record |
| Forwarding database (FDB) | a bridge's table of which MAC address it last saw arrive on which port | Part 4 — The ops LAN, from sw1's own tables |
| Dynamic entry | an entry the bridge learned from traffic and forgets after its ageing time | Part 4 — The ops LAN, from sw1's own tables |
| Primary MAC address | the one MAC address object NetBox shows as an interface's own | Part 4 — The ops LAN, from sw1's own tables |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check docs-asbuilt-discover
```

## Security lens

- LLDP tells anyone plugged into a port the device's name and port. edge1 tells isp1 just what isp1 tells edge1 (`ssh edge1 lldpcli show neighbors ports eth2`). Keep LLDP off ports facing networks you don't trust, as lldpd's `-I` interface pattern allows.
- `netops` may read lldpd and run `vtysh` on every router with one key. If that key leaks, an attacker can map the whole network and change it. It is a test key here; a real one belongs to one person or one job, and the routers' `authorized_keys` lists exactly who may log in (`ssh core1 cat .ssh/authorized_keys`).
- `discovery.json` in `netops/docs` is a full map of the network, with addresses. Keep the repository private (it is), and remember that its history keeps every old map.
- A forged LLDP frame can claim to be any device. Discovery is evidence for a person to weigh, never something that rewrites NetBox by itself (`docs-reading-discovery`).

## Further consideration

1. The collector logs in to each node. What would you lose, and gain, by reading LLDP from an SNMP (Simple Network Management Protocol) poller or a streaming-telemetry feed instead?
2. Part 4 read `sw1` by hand, in its own terminal. For the collector to ask it, `sw1` needs an address and a login. Which address, on which network, and what would that change about what `sw1` is?

## Reference

- [lldpd usage (lldpd(8), lldpcli(8))](https://lldpd.github.io/usage.html): `-f` formats and `json0`'s fixed structure, `show neighbors` and `details`, `configure lldp portidsubtype ifname` and the MAC address default, the system name from `uname -n` (Concepts, Part 1)
- [ip(8)](https://man7.org/linux/man-pages/man8/ip.8.html) and [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): `-j` JSON output, the neighbor table and its states (Concepts, Part 2)
- [FRR 10.4 ospfd](https://docs.frrouting.org/en/stable-10.4/ospfd.html): `show ip ospf neighbor json` (Concepts)
- `labs/ops-docs/asbuilt/configs/tools/docs-collect` (this repository): the five questions per router, the ping from each host, the `lldp` and `neighbor-table` rules, `eth0` skipped, `errors` and the exit status (Concepts, Part 2)
- `labs/ops-docs/asbuilt/configs/router-init.sh`, `isp-init.sh`, `sw1.sh`, `web.sh` and `docs-asbuilt.clab.yml` (this repository): where lldpd runs and with which port ID, the `netops` account, the lab's 20 links (Scenario, Parts 1 and 2)
- `labs/ops-docs/asbuilt/configs/git.sh` (this repository): `netops/docs` and its history, the protection on `netops/network` only (Part 3)
- [Git documentation: git-pull](https://git-scm.com/docs/git-pull) and [git-diff](https://git-scm.com/docs/git-diff): `--rebase`, `--cached --quiet` (Part 3)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge fdb show`, "the current forwarding table"; `permanent` as a synonym for `local`; `dynamic` entries, "age-able"; `-j` (Part 4)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): the bridge's `ageing_time`, how long a learned MAC address stays in the FDB (Part 4)
- [NetBox documentation: MAC Addresses](https://netboxlabs.com/docs/netbox/models/dcim/macaddress/): MAC addresses as objects assigned to interfaces, the interface's primary MAC address (Part 4)
- [NetBox v4.2 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-4.2/): MAC addresses as independent objects, `/api/dcim/mac-addresses/`, `primary_mac_address`, the interface's `mac_address` now read-only (Part 4)
- `labs/ops-docs/asbuilt/configs/sw1.sh` (this repository): `sw1` as a plain Linux bridge `br0` over `eth1`–`eth11`, with lldpd on its ports (Part 4)
- [lldpd](https://lldpd.github.io/) and [lldpd README](https://github.com/lldpd/lldpd/blob/master/README.md): an implementation of LLDP for various Unixes, with some proprietary protocols; reception and sending, the SNMP subagent, the supported systems, Windows not supported and its built-in agent on Windows Server (Introduction)
