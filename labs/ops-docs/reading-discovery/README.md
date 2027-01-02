# Discovery: what the running network says about itself

## Introduction

**Where the module stands.** `docs-primer` set out what Copperleaf's documents must hold, and why they are
generated from one reference, NetBox, instead of written by hand. That only works while NetBox is right,
and NetBox can't check itself: it holds what people entered. This lesson is about the check.

**What discovery is, and the problem it solves.** Discovery means asking the running network what is
there, instead of reading what someone wrote down. Each router and switch can say who answers at the other
end of its ports, which addresses sit on its interfaces and which routers it runs Open Shortest Path First
(OSPF) with. No single answer describes a link, but together they do, and the result can be laid next to
NetBox's cables one row at a time. The problem discovery solves is trust: it is how a team learns whether
its documents still describe the network, before someone on call finds out the hard way.

**Where it came from.** The main source, the Link Layer Discovery Protocol (LLDP), was made to end a
split between vendors. In the words of lldpd, the open-source daemon these labs run, LLDP is "an industry
standard protocol designed to supplant proprietary Link-Layer protocols" such as Extreme's Extreme
Discovery Protocol (EDP) and the Cisco Discovery Protocol (CDP), so that neighbors could be found the same
way whoever built them ([lldpd README](https://github.com/lldpd/lldpd/blob/master/README.md)).

Its standard comes from the Institute of Electrical and Electronics Engineers (IEEE). The IEEE 802.1
working group (Higher Layer LAN Protocols) first published LLDP as 802.1AB-2005, then revised it in 2009,
2016 and 2026 ([IEEE SA, IEEE 802.1AB-2016](https://standards.ieee.org/ieee/802.1AB/6047/)). The protocol
itself, its frames and its timers, is `switching-reading-lacp-lldp`'s subject; here it is a documentation
source.

**Where this lesson fits.** This is the second lesson of `ops-docs`, and the last reading before the
hands-on `docs-asbuilt` series. It explains the method; `docs-asbuilt-discover` runs the collector on
Copperleaf's network, `docs-asbuilt-reconcile` settles the differences it finds, and `docs-troubleshooting`
ends the module with tickets where the documents, discovery and the network don't line up.

## Before you start

This lesson uses ideas taught elsewhere, and doesn't teach them again:

- `switching-reading-lacp-lldp` and `switching-lacp-lldp-lldp`: the Link Layer Discovery Protocol (LLDP)
  itself, its frames, its chassis ID and port ID, and `lldpcli`.
- `sot-primer`: intended state against actual state, and which side to fix when they differ.
- `sot-nb-reconcile`: a script that compares NetBox's addresses with the routers'. This lesson does the
  same for cables.
- `docs-primer`: why the diagram is generated from NetBox, and Copperleaf Outfitters' network.

You should also know what an Open Shortest Path First (OSPF) neighbor is, and that a router's Address Resolution
Protocol (ARP) table maps IP addresses to MAC addresses.

## The big picture

NetBox says how Copperleaf's network *should* be cabled. The routers know how it *is* cabled: each one
can tell you who answers at the other end of every port. If you ask every device, and join the answers,
you get a second picture of the network, drawn by the network itself. That is **discovery**.

The two pictures are useful precisely because they come from different places. Where they agree, the
documentation is right. Where they disagree, someone has to look: either the record is out of date, or
the network was changed in a way nobody approved. This lesson is about collecting the second picture,
comparing it with NetBox, and deciding what each difference means. It doesn't change anything by itself:
the `docs-asbuilt-discover` and `docs-asbuilt-reconcile` labs run it on the real network.

```show
title: "Two pictures of one network"
text: "NetBox's record and the network's own answers, compared link by link."
simplifies: "The four stages the docs-asbuilt labs run, drawn as one row each; the commands come later in this lesson."
scene:
  type: lanes
  lanes: [{rec: NetBox}, {net: the network}, {you: a person}]
  slots: [{read: read}, {join: one list}, {cmp: compare}, {fix: decide}]
simulate:
  - caption: "A collector asks every device what it sees, and a script reads NetBox's cables through the API."
    pins: {now: read}
    mark: {rec.read: {text: "cables, interfaces", tone: info}, net.read: {text: "LLDP, addresses, tables", tone: info}}
  - caption: "The network's answers are joined into one list of links, each written the same way as a NetBox cable."
    pins: {now: join}
    mark: {net.join: {text: one row per link, tone: info}}
  - caption: "The two lists are compared. Every link lands in one of three buckets."
    pins: {now: cmp}
    mark: {rec.cmp: {text: "in both / NetBox only", tone: warn}, net.cmp: {text: discovered only, tone: warn}}
  - caption: "The script stops there. A person decides, for each difference, whether the record or the network is wrong."
    pins: {now: fix}
    mark: {you.fix: {text: decides and records why, tone: ok}}
```

```mermaid
flowchart TD
  C["collector on ctl<br/>asks every node"] --> N["normalize<br/>one row per link"]
  B["NetBox cables<br/>A and B ends"] --> R
  N --> R["reconcile<br/>three buckets"]
  R --> P["report to a person"]
  P --> F1["fix NetBox<br/>(with the ticket)"]
  P --> F2["fix the network<br/>(by pull request)"]
```

## Concepts for this lesson

- **Discovery.** Asking the running network what is there, instead of reading what someone wrote down.
- **Neighbor.** A device directly at the other end of a link, as one protocol sees it: an LLDP neighbor, an
  Open Shortest Path First (OSPF) neighbor, an entry in the neighbor table.
- **JavaScript Object Notation (JSON).** A text format of named fields and lists that programs read
  easily; most tools here can print their answers in it.
- **Normalize.** Rewrite answers from different tools into one shape, so they can be compared.
- **Cable termination.** In NetBox, the interface at one end of a cable. A cable has an A end and a B end.
- **Reconcile.** Compare two records of the same thing and list where they differ.
- **Management port.** `eth0` on every lab node: the platform's own network for reaching the node, not
  part of Copperleaf's design.

## Four sources, four questions

No single command tells you everything about a link. Each source answers one question well:

| Source | Command | The question it answers | Blind spot |
|---|---|---|---|
| LLDP neighbors | `lldpcli -f json show neighbors` | who is at the other end of this port, and which of its ports? | devices that don't run LLDP |
| interface addresses | `ip -j addr show` | which addresses are on which of my interfaces, and is each up? | says nothing about the far end |
| neighbor table | `ip -j neigh show` | which addresses have I talked to on this interface? | an address, not a device or a port |
| OSPF neighbors | `vtysh -c "show ip ospf neighbor json"` | which routers am I running OSPF with, on which interface? | only routers in OSPF |

LLDP is the backbone, because it names both ends: "core1's eth2 hears edge1's eth3". The others fill gaps
and confirm. Copperleaf's routers run lldpd, but the shop servers web1 and web2 don't: the `pyite/linux`
image they use has no LLDP daemon. So core1's eth4 has no LLDP neighbor, yet its neighbor table holds
web1's address, 198.51.100.10, and web1's own address list puts that address on its eth2. Joined, those
two answers give the link core1 eth4 to web1 eth2, which no single source showed.

LLDP can carry the backbone because naming neighbors is the job it was written for. Its standard, IEEE
802.1AB, carries the formal title "Station and Media Access Control Connectivity Discovery", and its
scope is one sentence: it "defines a protocol and a set of managed objects that can be used for
discovering the physical topology from adjacent stations in IEEE 802 LANs" ([IEEE SA, IEEE
802.1AB-2016](https://standards.ieee.org/ieee/802.1AB/6047/)).

*Adjacent* is the word to notice: LLDP describes one hop, the station at the other end of the wire, and nothing behind it. That is
why the collector has to ask every device and join the answers itself.

```show
title: "What core1 learns, and from where"
text: "LLDP from edge1, nothing from web1, and the neighbor table filling the gap."
simplifies: "Two of core1's links; LLDP repeats every 30 seconds, and the neighbor table fills when core1 and web1 exchange traffic."
stage:
  nodes:
    edge1: [120, 40]
    edge2: [560, 40]
    core1: [120, 230]
    core2: [560, 230]
    web1: {at: [120, 420], kind: host, label: no lldpd}
  links:
    - {a: edge1, b: core1, a_if: eth3, b_if: eth2}
    - {a: edge1, b: edge2, a_if: eth4, b_if: eth4}
    - {a: edge2, b: core2, a_if: eth3, b_if: eth2}
    - {a: core1, b: core2, a_if: eth3, b_if: eth3}
    - {a: core1, b: web1, a_if: eth4, b_if: eth2}
simulate:
  - caption: "core1 sends an LLDP frame out of eth2. It names core1 and the port it left by."
    send: [{from: core1, to: edge1, label: "LLDP: core1, eth2", color: "#1c7ed6"}]
    ports: {edge1:eth3: {text: "hears core1 eth2", tone: ok}}
  - caption: "edge1 does the same out of eth3, so each end now knows the other's name and port."
    send: [{from: edge1, to: core1, label: "LLDP: edge1, eth3", color: "#1c7ed6"}]
    ports: {core1:eth2: {text: "hears edge1 eth3", tone: ok}}
  - caption: "core1 also sends out of eth4. web1 runs no LLDP daemon, so it never answers."
    send: [{from: core1, to: web1, label: LLDP, color: "#1c7ed6", drop: "no lldpd"}]
    ports: {core1:eth4: {text: no LLDP neighbor, tone: warn}}
  - caption: "But web1 sends core1 traffic as its gateway, so core1's neighbor table holds web1's address on eth4. With web1's own address list, that is enough to place the link."
    send: [{from: web1, to: core1, label: "from 198.51.100.10", color: "#e8590c"}]
    ports: {core1:eth4: {text: "198.51.100.10", tone: info}}
```

```quiz
question: "core1's LLDP shows no neighbor on eth4, but its neighbor table lists 198.51.100.10 on eth4. What can you conclude?"
choices:
  - text: "Something with address 198.51.100.10 is reachable on eth4; matching that address to a device's own address list tells you which device and port"
    correct: true
    why: "The neighbor table gives an address on a local interface, not a device name or a far port. Joining it with the device's ip addr output fills in the rest."
  - text: "The cable on eth4 is broken, since LLDP is silent"
    why: "Silence from LLDP only means nothing on the far end runs it. Traffic in the neighbor table shows the link works."
  - text: "eth4 connects to edge1"
    why: "The address is in the shop LAN, 198.51.100.0/26, which the address plan gives to web1, not to an edge router."
```

<details class="deeper"><summary>Going deeper: neighbors that don't speak LLDP</summary>

LLDP is a standard, IEEE 802.1AB, but it is not the only discovery protocol, and older or single-vendor
networks often run another one instead. lldpd knows four of them, each off by default and turned on by a
flag. In its manual's words:

| Flag | Turns on | "to deal with" |
|---|---|---|
| `-c` | the Cisco Discovery Protocol (CDP) | "Cisco routers that do not speak LLDP" |
| `-e` | Extreme's EDP | "Extreme routers and switches that do not speak LLDP" |
| `-f` | Foundry's FDP | "Foundry routers that do not speak LLDP" |
| `-s` | Nortel's SONMP | "Nortel routers and switches that do not speak LLDP" |

With a flag on, lldpd listens for that protocol and, once it hears a neighbor speaking it, answers in kind;
repeating the flag makes it send the protocol even before any peer is heard. `-c` can be repeated further
to choose between CDP versions 1 and 2. A collector that meets such neighbors needs testing against
their answers too: their fields are not LLDP's, so check what the port and system name look like before
trusting the rows.

That is the practical answer to "a device without LLDP" for network gear. A switch that only speaks CDP
isn't silent; it is speaking a protocol your daemon isn't listening for. Before you place a device by its
neighbor-table entry alone, ask whether one of these flags would let it name itself. Copperleaf's routers
don't need any: every device that runs a discovery daemon at all runs lldpd, and web1 and web2 run none.

</details>

## Reading LLDP as JSON

You met `lldpcli` in `switching-lacp-lldp-lldp`, where you read its plain table yourself. A collector
reads it as JSON instead:

```text
lldpcli -f json show neighbors
```

| Part | Meaning |
|---|---|
| `lldpcli` | the command-line client of lldpd, the LLDP daemon on each node |
| `-f json` | the output format. lldpd's manual lists `plain` (the default), `xml`, `json`, `json0` and `keyvalue` |
| `show neighbors` | one entry per neighbor lldpd has heard, per local interface; add `details` for every field |

In `docs-asbuilt-discover` you run it on one router, over Secure Shell (SSH) from `ctl`, and the collector then
runs it on all four.

Two settings on the lab's lldpd make the answer usable for documentation. First, the **port ID is the interface name**: by default
lldpd sends a MAC address as the port identifier, and `lldpcli configure lldp portidsubtype ifname`
makes it send `eth2` instead, which is what NetBox calls the interface. Second, **`eth0` is left out**:
lldpd's `-I` option takes an interface pattern, and a name prefixed with `!` is excluded, as in `eth*,!eth0`.

The collector drops `eth0` as well, so a daemon set up wrong can't add the platform's network to
Copperleaf's diagram.

One trap for a script: the manual says `json0` "is more verbose than json but the structure of the JSON
object is not affected by the number of interfaces", and so is "easier to parse". With plain `json`, the
same field can be shaped differently on a node with one neighbor than on one with several, so a parser
must handle both shapes.

```show
title: "core1's LLDP neighbors, as the collector reads them"
text: "The four fields that become one row of the link list."
simplifies: "A captured run, trimmed to the fields the collector keeps (… marks what was cut); the full answer also has the chassis ID, management addresses and capabilities."
scene: {type: terminal, host: "root@core1", prompt: "#", from: "docs-asbuilt-discover, a captured run (lldpd on pyite/frr)"}
simulate:
  - caption: "On core1, the collector asks lldpd for its neighbors as JSON."
    run:
      cmd: lldpcli -f json show neighbors
      out: "{\"lldp\": {\"interface\": [\n  {\"eth3\": {\"chassis\": {\"core2\": {…}}, \"port\": {\"id\": {\"type\": \"ifname\", \"value\": \"eth3\"}, …}}},\n  {\"eth1\": {\"chassis\": {\"sw1\": {…}}, \"port\": {\"id\": {\"type\": \"ifname\", \"value\": \"eth5\"}, …}}},\n  {\"eth2\": {\"chassis\": {\"edge1\": {…}}, \"port\": {\"id\": {\"type\": \"ifname\", \"value\": \"eth3\"}, …}}}\n]}}"
      hl: {"\"eth2\"": warn}
  - caption: "For each local interface it keeps four things: the local interface, the neighbor's system name, and the neighbor's port ID, whose type must be the interface name."
    run:
      hl: {"\"edge1\"": info, "\"ifname\"": info}
```

```quiz
question: "The collector's list shows core1 eth2 connected to \"edge1.copperleaf.lab\" port \"02:42:ac:14:00:05\". What two settings would make this row match NetBox?"
choices:
  - text: "Port ID as interface name on edge1's lldpd, and the collector shortening the system name to the device name"
    correct: true
    why: "lldpd sends a MAC address as the port ID by default, and its system name is the fully qualified name from uname -n. NetBox's names are edge1 and eth3."
  - text: "Running lldpd on core1 with -I eth0"
    why: "That would make lldpd use only the management port, the one interface the documentation leaves out."
  - text: "Switching the output from json to xml"
    why: "The format changes the shape of the answer, not the values in it: the port would still be a MAC address."
```

<details class="deeper"><summary>Going deeper: one field, two shapes, and how the collector copes</summary>

The trap the manual warns about is easy to fall into because a script usually works on the first node
you try. Look again at core1's answer above: `"interface"` holds a **list**, one entry per local interface
with a neighbor, because core1 hears three neighbors. On a node that hears only one, plain `json` gives
the same field as a single **object** instead of a list of one. Copperleaf's collector says so in its own
code: its LLDP reader is documented as handling "one neighbor: a dict; more: a list" (`docs-collect`,
`lldp_neighbors`).

A script written against core1 loops over `"interface"` expecting a list. Given a node with one neighbor,
it loops over the object's keys instead, and either crashes or, worse, quietly produces nothing for that
node. The second outcome is the dangerous one: the node's one link lands in the NetBox-only bucket, and
the report blames the record for a parser bug.

There are two defenses, and the collector uses the first:

- **Normalize the shape on the way in.** If the field is an object, wrap it in a list, then treat every
  node the same. `docs-collect` does exactly this before reading any neighbor.
- **Ask for the stable shape.** `json0` "is more verbose than json but the structure of the JSON object is
  not affected by the number of interfaces", so every field that can hold several items is always a list.

Either way, test the parser on both kinds of node. A collector that has only ever seen core1 has only been
tested on one shape. The same lesson applies to any tool's JSON: read what the manual promises about the
structure, not just one example of it.

</details>

## Addresses, the neighbor table and OSPF

The other three sources answer smaller questions, and each joins the list in its own way.

```text
ip -j addr show
ip -j neigh show
vtysh -c "show ip ospf neighbor json"
```

| Part | Meaning |
|---|---|
| `ip` | the Linux tool for interfaces, addresses and routes |
| `-j` | "Output results in JavaScript Object Notation (JSON)", in the ip manual's words |
| `addr show` | every interface with its addresses and its state |
| `neigh show` | the neighbor table; the manual notes that the IPv4 one "is also known by another name - the ARP table" (Address Resolution Protocol) |
| `vtysh -c "…"` | run one FRR command in FRR's shell and exit |
| `show ip ospf neighbor json` | each OSPF neighbor's router ID, its state and the interface it is on |

**Addresses** pair up links that LLDP misses. Copperleaf numbers each router-to-router link from a /31,
two addresses: core1's eth2 has 10.0.0.1/31 and edge1's eth3 has 10.0.0.0/31, so the two interfaces must
face each other.

**The neighbor table** gives an address seen on a local port, which the address lists turn
into a device and port. **OSPF neighbors** give a router ID on a local interface; Copperleaf's router IDs
are their loopbacks (10.255.0.1 is edge1), which NetBox records, so an OSPF neighbor confirms the LLDP
row and adds that the routing protocol, not just the cable, is up.

The /31 is what makes the address pairing so clean, and it was a deliberate change to IP practice. Until
Request for Comments (RFC) 3021, numbered links normally used a /30: four addresses per link, of which two were the network and
broadcast addresses, although a point-to-point link "can only possibly have two identifying endpoints
and don't support the notion of broadcast". The /31 was defined to "halve the amount of address space
assigned to point-to-point links" ([RFC 3021, Abstract and
§1](https://www.rfc-editor.org/rfc/rfc3021.html#section-1)).

The price is the directed broadcast to the link's subnet, which is no longer possible. RFC 3021 §2.2.1
treats that loss as a small gain, since it "slightly enhances the network's resistance" to one class of
denial-of-service attacks. For discovery, the result is simple: two addresses, two ends, so an address list
alone says which interfaces face each other.

<details class="deeper"><summary>Going deeper: who wrote the /31 rule, and why</summary>

Alvaro Retana and Russ White of Cisco Systems, with Vince
Fuller and Danny McPherson, wrote RFC 3021 in December 2000, under "ever-increasing pressure to conserve IP
address space" ([RFC 3021, Abstract and §1](https://www.rfc-editor.org/rfc/rfc3021.html#section-1)).

</details>

```show
title: "Three smaller answers from core1"
text: "Addresses, the neighbor table and OSPF, each read for the one thing it adds."
simplifies: "A captured run; each output trimmed to core1's data interfaces and the fields read here (… marks what was cut)."
scene: {type: terminal, host: "root@core1", prompt: "#", from: "docs-asbuilt-discover, a captured run (pyite/frr with FRR 10.4)"}
simulate:
  - caption: "core1's addresses: eth2 holds 10.0.0.1/31, so whichever interface holds 10.0.0.0/31 is at its other end."
    run:
      cmd: ip -j addr show
      out: "[{\"ifname\": \"eth3\", \"operstate\": \"UP\", \"addr_info\": [{\"local\": \"10.0.0.4\", \"prefixlen\": 31}, …]},\n {\"ifname\": \"eth2\", \"operstate\": \"UP\", \"addr_info\": [{\"local\": \"10.0.0.1\", \"prefixlen\": 31}, …]},\n {\"ifname\": \"eth4\", \"operstate\": \"UP\",\n  \"addr_info\": [{\"local\": \"198.51.100.1\", \"prefixlen\": 26}, …]}]"
      hl: {"10.0.0.1": warn}
  - caption: "The neighbor table on eth4: web1's address, the link LLDP couldn't see."
    run:
      cmd: ip -j neigh show dev eth4
      out: "[{\"dst\":\"198.51.100.10\",\"lladdr\":\"aa:c1:ab:47:a0:f8\",\"state\":[\"REACHABLE\"]},\n {\"dst\":\"fe80::a8c1:abff:fe47:a0f8\",\"lladdr\":\"aa:c1:ab:47:a0:f8\",\"state\":[\"STALE\"]}]"
      hl: {"198.51.100.10": warn}
  - caption: "OSPF neighbors: edge1 and core2 by router ID, each Full on the interface LLDP named."
    run:
      cmd: vtysh -c "show ip ospf neighbor json"
      out: "{\"neighbors\": {\n  \"10.255.0.1\": [{\"nbrState\": \"Full/-\", \"converged\": \"Full\", \"ifaceName\": \"eth2:10.0.0.1\", …}],\n  \"10.255.0.4\": [{\"nbrState\": \"Full/-\", \"converged\": \"Full\", \"ifaceName\": \"eth3:10.0.0.4\", …}]\n}}"
      hl: {"10.255.0.1": warn, "10.255.0.4": warn}
```

```quiz
question: "LLDP says core1 eth3 hears core2 eth3, but core1 has no OSPF neighbor on eth3. What does that tell you about the documentation?"
choices:
  - text: "The cable is where NetBox should say it is, but something above the cable (addressing or OSPF) is wrong; that's a network fault, not a record fault"
    correct: true
    why: "LLDP proves the physical link. A missing adjacency on a working cable points at configuration, which is fixed on the router, not in the cable record."
  - text: "The cable is missing, so delete it from NetBox"
    why: "LLDP just showed the cable is there. Deleting it would make the record wrong to match a routing fault."
  - text: "Nothing: OSPF neighbors never matter for documentation"
    why: "They do: they confirm the link carries routing, which is what the diagram promises the reader."
```

<details class="deeper"><summary>Going deeper: hosts behind a switch, from its forwarding table</summary>

Copperleaf's operations network hangs off one switch, sw1, "a plain Linux bridge for the ops LAN"
(`configs/sw1.sh`). sw1 runs lldpd, so the routers hear which sw1 port they are on: core1's LLDP answer
above shows sw1 port eth5 on core1's eth1. But `ctl`, `git` and the NetBox nodes reach sw1 too, and the
collector doesn't ask sw1. That is why `docs-asbuilt-reconcile`'s report lists seven sw1 cables as "not
checked (neither end can be asked)".

A switch knows more than LLDP tells. To forward frames it learns which Ethernet address sits behind which
port, and keeps the answers in its **forwarding database (FDB)**. On a Linux bridge, "fdb objects contain
known Ethernet addresses on a link", and `bridge fdb show` "displays the current forwarding table" (the
bridge(8) manual); like `ip`, it takes `-j` to "Output results in JavaScript Object Notation (JSON)".

The forwarding table gives (switch port, MAC address). The neighbor table of any router on the same LAN
gives (IP address, MAC address). Join the two on the MAC address and you get (switch port, IP address);
join that with each host's own `ip -j addr show` and you have the device and its interface. It is the same
trick as core1's eth4 and web1, one layer down: two partial answers that share one field.

The joins come with cautions. A learned FDB entry doesn't last forever: the bridge forgets an address it
hasn't seen for a while, as the neighbor table does, so a quiet host can drop out of both. A port that leads to another switch carries many MAC addresses, so a port with dozens of entries is
an uplink, not one host. And the bridge's own entries are marked local or permanent: local means "the
bridge will not forward frames with this destination MAC address", the switch's own addresses, which a
collector should skip.

</details>

## One link, one row

Every source answers in its own shape, so the collector rewrites them all into one: **(device, interface,
peer device, peer interface)**, the same four things a NetBox cable holds between its A end and its B end.

Two rules make the rows comparable. First, **one link, one row**: core1 reports "eth2 to edge1 eth3" and
edge1 reports "eth3 to core1 eth2". Those are the same cable, so the collector puts the two ends in a fixed
order (by device name, then interface) and keeps one row; a link heard from only one end is still a link.
Second, **names as NetBox writes them**: short device names, interface names, no `eth0`. After that, a
discovered link and a NetBox cable are just two rows to compare.

Which LLDP field names the device? Not the chassis ID, although it sounds like the right one. lldpd's
manual says it "will take the first MAC address from all the considered interfaces to compute the chassis
ID", so it is a MAC address that NetBox doesn't hold and that can change when interfaces do.

The system
name is better: by default it is "the FQDN found from the resolved value of `uname -n`", the node's fully
qualified domain name. Cut at the first dot, `edge1.copperleaf.lab` becomes `edge1`, which is the NetBox
device name. A script that keys on the wrong field reports every link as different, a reminder to check
the collector before believing its report.

```show
title: "Two reports of one cable become one row"
text: "core1's and edge1's views of the same link, normalized."
simplifies: "Three of Copperleaf's links; the full list is docs-asbuilt-discover's output."
scene:
  type: table
  from: "docs-asbuilt configs: copperleaf-netbox.yml cables, core1.conf and edge1.conf descriptions"
tables:
  "as reported":
    columns: [from, interface, peer, peer interface]
    rows:
      - [core1, eth2, edge1, eth3]
      - [edge1, eth3, core1, eth2]
      - [core1, eth4, "web1 (address)", eth2]
  links:
    columns: [device, interface, peer device, peer interface]
    rows: []
simulate:
  - caption: "core1 and edge1 each report the cable between them, from their own end."
    mark: {"as reported": {"core1": info, "edge1": info}}
  - caption: "The collector orders the ends by device name: core1 before edge1. Both reports become one row."
    tables: {links: {set: [[core1, eth2, edge1, eth3]]}}
    mark: {links: {core1: ok}}
  - caption: "The link to web1 came from the neighbor table and web1's address list, not LLDP. It gets the same shape."
    tables: {links: {set: [[core1, eth4, web1, eth2]]}}
    mark: {links: {core1: {peer device: info}}}
```

```quiz
question: "The collector's list has 14 rows for a network with 7 links. What is the most likely mistake?"
choices:
  - text: "Each link was kept once per end: the two ends were never put in a fixed order before removing duplicates"
    correct: true
    why: "Every link with LLDP on both ends is reported twice, once from each side. Ordering the ends makes the two reports identical, so one is dropped."
  - text: "LLDP counts every link twice on purpose"
    why: "Each device reports only its own ports; the doubling comes from collecting both devices."
  - text: "The management port eth0 was included"
    why: "eth0 rows would point at the platform's management network; they would not be exact duplicates of the data links."
```

<details class="deeper"><summary>Going deeper: the same row, read over SNMP</summary>

Copperleaf's collector logs in to each router and runs `lldpcli`. Much network gear can't be logged in to
that way, or a team doesn't want a script holding shell access to every device. The standard alternative
is the Simple Network Management Protocol (SNMP), and LLDP defines what an SNMP agent publishes about its
neighbors: the IEEE LLDP-V2-MIB, a Management Information Base (MIB), which is a list of the values an agent
offers.

Its remote systems table, `lldpV2RemTable`, "contains one or more rows per physical network connection
known to this agent". Four of its columns are the fields this section uses:

| Column | Holds | In the collector's row |
|---|---|---|
| `lldpV2RemChassisId` | "the chassis component associated with the remote system" | not used: a MAC address |
| `lldpV2RemPortId` | "the port component associated with the remote system" | peer interface |
| `lldpV2RemPortDesc` | the description of that remote port | (a fallback) |
| `lldpV2RemSysName` | "the system name of the remote system" | peer device |

Each row is indexed by, among others, `lldpV2RemLocalIfIndex`, the local interface that heard the
neighbor: the collector's *interface* field. So a poller reading this table builds exactly the
(device, interface, peer device, peer interface) row, with the same choices to make: the system name,
not the chassis ID, and a port ID that is an interface name only if the far end sends one.

lldpd can publish this table too. Its `-x` option will "enable an SNMP subagent using AgentX protocol",
which hands the LLDP data to the host's SNMP daemon. The Copperleaf labs don't use it, because every
router can be asked directly; on a network of switches and appliances, it is often the only way in.

</details>

## Comparing with NetBox's cables

The NetBox side comes from its API. Since NetBox v3.3 a cable's ends are lists, `a_terminations` and
`b_terminations`, so a script reads each cable's A-end interface and B-end interface and writes the same
four-field row. Then each link lands in one of three buckets:

| Bucket | Means | Common causes |
|---|---|---|
| **in both** | the record and the network agree | nothing to do |
| **discovered only** | the network has a link NetBox doesn't: *undocumented* | a cable added or moved and never recorded |
| **NetBox only** | NetBox has a cable discovery didn't see: *documented, not seen* | a link that is down; a far end without LLDP; or a cable that was really removed or moved |

The third bucket needs the most care, because "not seen" isn't "not there". The lab's report splits it: a
cable that no asked device could have seen goes into a fourth list, *not checked*, and NetBox only keeps the
cables that an asked device should have seen and didn't.

The reconcile in
`docs-asbuilt-reconcile` also compares each interface's description and enabled state in NetBox with what
the router reports, since a cable can be right while the interface around it is not.

Read the buckets together, not one row at a time. A cable that was **moved** shows up twice: its new place
is *discovered only* and its old place is *NetBox only*, and both rows share one end. Fixing either row
alone leaves the other wrong. When two differences share a device and interface, look for one change that
explains both.

```show
title: "Three buckets"
text: "NetBox's cables against the discovered links: one row of each bucket from the lab's own report."
simplifies: "Three rows of docs-asbuilt-reconcile's first report, as captured; the full report has every link."
scene:
  type: table
  from: "docs-asbuilt-reconcile, a captured run (docs-reconcile before any fix)"
tables:
  reconcile:
    columns: [link, NetBox, discovered, bucket]
    rows:
      - ["core1 eth2 – edge1 eth3", cable, LLDP, ""]
      - ["core1 eth5 – core2 eth5", cable, "(nothing)", ""]
      - ["core1 eth3 – core2 eth3", "(nothing)", LLDP, ""]
simulate:
  - caption: "core1 eth2 to edge1 eth3 is a cable in NetBox and an LLDP neighbor on both ends: in both."
    tables: {reconcile: {set: [["core1 eth2 – edge1 eth3", cable, LLDP, in both]]}}
    mark: {reconcile: {"core1 eth2 – edge1 eth3": ok}}
  - caption: "core1 eth5 to core2 eth5 is a cable in NetBox, but nothing answered on it: NetBox only. Down, or gone? The report can't tell."
    tables: {reconcile: {set: [["core1 eth5 – core2 eth5", cable, "(nothing)", NetBox only]]}}
    mark: {reconcile: {"core1 eth5 – core2 eth5": warn}}
  - caption: "core1 eth3 to core2 eth3 answers over LLDP at both ends, and NetBox has no cable there: discovered only. Same two routers as the row above: one change explains both."
    tables: {reconcile: {set: [["core1 eth3 – core2 eth3", "(nothing)", LLDP, discovered only]]}}
    mark: {reconcile: {"core1 eth3 – core2 eth3": bad}}
```

```quiz
question: "The reconcile puts edge1 eth4 to edge2 eth4 in the NetBox-only bucket. What should you check before touching the cable record?"
choices:
  - text: "Whether the link is simply down (both interfaces' state) or the far end stopped running LLDP, before concluding the cable was removed"
    correct: true
    why: "Discovery only sees links that are up and speak LLDP. A down link is still a real cable; deleting its record would make the documentation wrong when it comes back."
  - text: "Nothing: NetBox-only means the cable doesn't exist, so delete it"
    why: "Not seen isn't the same as not there. Down links and silent far ends land in the same bucket."
  - text: "Whether NetBox's API is up"
    why: "If the API were down the script couldn't have read the cable at all; the row came from NetBox."
```

## Which side to correct, and who decides

Every difference has the same question underneath it, the one `sot-primer` asked about addresses: is the
**record** wrong, or is the **network** wrong? The answer is a fact about history, not about the two
lists, so it comes from the change records, not from the script.

- **The network is right, the record is wrong.** The change was approved and done, and nobody updated
  NetBox: a link moved during last month's work, with a ticket to prove it. You fix NetBox, through its
  API or web interface, and say why. Since NetBox v4.4.0 a write can carry a `changelog_message` that
  is "recorded on the resulting changelog records", so the change log shows the ticket next to the
  before and after copies.
- **The record is right, the network is wrong.** Nobody can show a ticket for what the network does: a
  cable patched into the wrong port, a description typed by hand. NetBox stands, and the router is fixed
  through the normal route, a pull request in `netops/network`, reviewed like any change (`gitops-primer`).

Who decides is part of the documentation too. The device's contacts in NetBox name its owner, usually
sam for Copperleaf's routers, and the services that list the device in their dependencies name owners who
should hear about it, such as priya for the shop.

A NetBox fix with its reason looks like this, in the shape of the REST API documentation's own example:

```text
curl -s -X PATCH \
  -H "Authorization: Bearer $TOKEN" \
  -H "Content-Type: application/json" \
  http://netbox/api/dcim/interfaces/<id>/ \
  --data '{"description": "to core2 eth3", "changelog_message": "Recorded after ticket ops#12"}'
```

| Part | Meaning |
|---|---|
| `-X PATCH` | change only the fields sent, leave the rest of the object as it is |
| `Authorization: Bearer $TOKEN` | the API token, as in `sot-primer` |
| `/api/dcim/interfaces/<id>/` | the one interface being corrected, by its NetBox id |
| `description` | the field being fixed |
| `changelog_message` | not stored on the interface: written into the change record, naming the ticket |

```show
title: "Fixing the record, with the reason attached"
text: "A NetBox fix that names its ticket, and what the change log then holds."
simplifies: "One request; the token check and the database write are not shown. The ticket number is an example."
scene:
  type: ladder
  parties: [{you: "you, on ctl"}, {nb: NetBox API}, {log: change log}]
simulate:
  - caption: "The ticket shows the change was approved, so the network is right. You correct the interface in NetBox."
    send: [{from: you, to: nb, label: "PATCH /api/dcim/interfaces/<id>/", pdu: {proto: HTTP PATCH, description: "to core2 eth3", changelog msg: "Recorded after ticket ops#12"}, new: [changelog msg]}]
  - caption: "NetBox saves the change and writes a change record: before and after copies, the time, your user, and the message."
    send: [{from: nb, to: log, label: "before, after, user, message", color: "#2b8a3e"}]
    mark: {log: {text: names the ticket, tone: ok}}
  - caption: "NetBox answers that the change is done. Anyone who later asks why this interface changed finds the ticket in the log."
    send: [{from: nb, to: you, label: 200 OK, color: "#2b8a3e"}]
```

```quiz
question: "A link is in the discovered-only bucket. sam says it was moved during last month's approved work under a ticket. What do you do?"
choices:
  - text: "Update the cable in NetBox, with a changelog_message naming that ticket"
    correct: true
    why: "The network matches an approved change, so the record is what fell behind. The message ties the record fix to the change that caused it."
  - text: "Move the cable back to where NetBox says"
    why: "That undoes approved work to match an out-of-date record, which is the wrong direction."
  - text: "Add a journal entry and leave the cable record as it is"
    why: "A journal note explains, but the cable record would still be wrong, and the next reconcile would report the same difference."
```

## Why the script never syncs by itself

It would be easy to end the reconcile with "and now make NetBox match": a few more API calls. The script
in this module never does, and that is a design choice, not a missing feature.

An automatic sync hides the decision this lesson is about. If every discovered link is written into
NetBox, the unapproved cable becomes the plan, and the next person reads it as intended. NetBox's own
introduction is blunt about it: "automated import of live network state is strongly discouraged", and
data should "first be vetted by a human" (`sot-primer`). Syncing the other way, rewiring the network to
match NetBox without looking, would undo approved work whose record fell behind. So the script reports,
and its report goes to a person with the change history at hand.

```show
title: "Report, or sync?"
text: "The same difference handled two ways."
simplifies: "One undocumented cable; what happens in the weeks after is condensed to one step each."
scene:
  type: lanes
  lanes: [{sync: auto-sync}, {rep: report only}]
  slots: [{found: difference found}, {act: what happens}, {later: next month}]
simulate:
  - caption: "Both scripts find the same cable that nobody recorded or approved."
    pins: {now: found}
    mark: {sync.found: {text: undocumented cable, tone: warn}, rep.found: {text: undocumented cable, tone: warn}}
  - caption: "The syncing script writes it into NetBox. The report-only script hands it to a person, who finds no ticket and has the cable moved back."
    pins: {now: act}
    mark: {sync.act: {text: written to NetBox, tone: bad}, rep.act: {text: "no ticket: router fixed", tone: ok}}
  - caption: "A month later, a change is planned from NetBox. With the sync, it plans around a cable nobody approved; with the report, NetBox still holds only what people decided."
    pins: {now: later}
    mark: {sync.later: {text: plans on a mistake, tone: bad}, rep.later: {text: plans on the design, tone: ok}}
```

## The configuration as documentation

Discovery asks each device who it is connected to. A device can answer a bigger question too: what it
was told to do. Its **running configuration** lists every address, every routing neighbor, every filter
and every description, in the device's own words. Saved every day and kept with its history, it is the
most detailed document a network has, and the network writes it itself.

Network teams have kept configurations this way for a long time, with tools built for it:

- **RANCID**, the "Really Awesome New Cisco confIg Differ", "monitors a router's (or more generally a
  device's) configuration". It collects the configuration and the hardware details, filters out noise
  (output that differs on every read without anything having changed), emails the differences from the last collection to a
  mail list, and commits the result to CVS, Subversion or Git "to maintain history of changes".
- **Oxidized**, "a network device configuration backup tool", describes itself as "a RANCID
  replacement". Its Git output will "create a new commit on every configuration change", so the
  repository's history is the device's history, one commit per change. It is open source, under the
  Apache License 2.0.

The result answers questions no other document can: what did edge2's configuration say last Tuesday,
before the outage? Which line changed, and when? A diff between two collections is a precise record of a
change, whether or not anyone filed a ticket for it.

Copperleaf keeps configurations in Git as well, but in the other direction. `netops/network` holds the
**intended** configuration of each router, `routers/edge2.conf` and the rest. A change is a pull request,
reviewed by sam, and `nw-deploy` loads the merged file into the router (`docs-asbuilt-reconcile`). So the
repository's history is a documented history of every intended change, each commit tied to a pull request
that names its ticket.

The two directions catch different things. `nw-deploy` loads with `vtysh -f`, which "adds and changes
lines (it removes none)" (the lab's `ctl.sh`). A line someone typed into edge2 by hand, or one that the
repository has since dropped, stays in the running configuration and in no file. A backup of what edge2
*runs*, compared with what `netops/network` says it *should* run, shows exactly those lines. That
comparison is the reconcile of this lesson, done for configurations instead of cables.

Copperleaf's labs don't run a backup tool, but they keep one record the same way: the discovery itself.
`docs-asbuilt-discover` commits `discovery.json` to `netops/docs`, named for the moment the network was
asked, and a green pipeline run publishes to `site/`, among the other pages, a drawing of what that run
discovered. The Git
history is a dated record of what the network said about itself, and `git diff` between two commits
shows what changed in between.

A caution that comes with every configuration backup: configurations hold secrets, such as password
hashes, SNMP communities and keys. A backup repository deserves the same access control as the devices
it describes.

```show
title: "What the network said, kept in Git"
text: "netops/docs' history after the pipeline's first run: a discovery record, the pipeline, and the first publish."
simplifies: "One captured command's first lines; the rest of its output (the IP plan) is left out."
scene: {type: terminal, host: "root@ctl: /root/netops-docs", prompt: "#", from: "docs-asbuilt-pipeline, a captured run after Task 1"}
simulate:
  - caption: "Each line is one commit, newest first. The oldest of the three is a discovery record, named for the moment the network was asked."
    run:
      cmd: git log --oneline -3
      out: "e75947c docs: published from NetBox by run 1\n3acb251 The docs pipeline: discovery, reconcile, generate, publish\n1c9b1cb Discovery: what the network said on 2026-12-24T23:20:24Z"
      hl: {"1c9b1cb Discovery: what the network said on 2026-12-24T23:20:24Z": info}
  - caption: "The newest commit is ci's: the pipeline publishing what it generated. Every publish is a dated, diffable record."
    run:
      hl: {"e75947c docs: published from NetBox by run 1": ok}
  - caption: "git diff between any two of these commits shows what changed in between. A configuration backup gives the same, one commit per device change."
    run:
      hl: {"3acb251": muted}
```

<details class="deeper"><summary>Going deeper: how a backup tool knows when to look</summary>

A backup taken once a night misses a change made and undone during the day, and finds a change made at
09:00 only at midnight. Backup tools close that gap in two ways.

**On a timer.** Oxidized works through its device list continuously and "Automatically adds/removes
threads to meet configured retrieval interval": if a round of collections would take longer than the
interval, it collects more devices in parallel.

**On an event.** Many devices log a message when their configuration changes. Oxidized's documentation
includes a "Syslog udp+file example to catch config change events (IOS/JunOS) and trigger a config
fetch", and a REST API call that moves one device to the head of the queue. A change made at 09:00 is
then collected minutes later, with the time it happened.

Collection is only half the job. RANCID's step that filters noise matters more than it sounds: a
configuration dump that includes something like an uptime differs on every read, so every collection would
look like a change, and a reader soon ignores the diffs.

Good filtering makes every diff a real change.
And a diff nobody reads is no better than none, which is why RANCID emails each one to a list, and
Oxidized lists hooks with names such as `slackdiff` and `xmppdiff` for sending them on. The same three questions apply to
Copperleaf's discovery records: how often to collect, what to leave out so that a diff means something,
and who is told when it does.

</details>

```quiz
question: "edge2 runs a static route that isn't in routers/edge2.conf on main of netops/network. How can that be, and what would show it?"
choices:
  - text: "Someone added it by hand, and nw-deploy never removes lines; a backup of edge2's running configuration compared with the repository's file would show it"
    correct: true
    why: "vtysh -f adds and changes lines but removes none, so a line typed into the router survives every deploy. Only a record of what the router runs, set against what it should run, reveals it."
  - text: "It can't be: nw-deploy makes the router match the file exactly"
    why: "nw-deploy loads the file with vtysh -f, which adds and changes lines only. Lines that are not in the file are left as they are."
  - text: "LLDP discovery would show it as a discovered-only link"
    why: "LLDP reports neighbors on links, not routes. A static route changes forwarding, not cabling, so no discovery row moves."
```

## What discovery cannot see

Discovery is only as complete as what answers. Four gaps come up on every network:

- **A link that is down.** LLDP frames stop, and the neighbor entry ages out once its time to live (TTL) runs
  out (120 seconds by default, `switching-reading-lacp-lldp`). The cable still exists; it lands in
  NetBox only.
- **A device without LLDP.** Copperleaf's web1 and web2 are two; a printer or a camera is another. The
  neighbor table and address lists can place them, but only if they have an address and have sent traffic.
- **A firewall in bridge mode.** It forwards traffic between two ports without being a router hop. LLDP
  frames go to an address that bridges don't forward, so unless the firewall itself runs LLDP, the
  routers on both sides see nobody, and nothing places the firewall between them.
- **A provider's network.** edge1 may hear isp1's port, if the provider runs LLDP toward you, but you
  can't log in to isp1. Its link to isp2, and everything behind it, is not yours to discover or record.

The 120 seconds of the first gap isn't a setting of its own. The sender works it out and writes it into
each frame: "TTL = min(65535, (lldpV2MessageTxInterval * lldpV2MessageTxHoldMultiplier))", with a
default interval of 30 seconds and a default multiplier of 4 ([IEEE LLDP-V2-MIB,
lldpV2MessageTxHoldMultiplier](https://www.ieee802.org/1/files/public/MIBs/LLDP-V2-MIB-200906080000Z.txt)).
The MIB, the standard's list of LLDP's settings and values, gives the formula but not the reason for 4.

What it means for discovery is a lag: once the frames stop, the entry stays until the TTL runs out, up to two
minutes, so a collector run in that window can still report a link that is already gone.

These gaps are why NetBox stays the reference and discovery the check: the record can hold things
discovery can't see, as long as someone looks whenever the two disagree.

```show
title: "Four things the collector can't see"
text: "Copperleaf's edge, with each blind spot marked."
simplifies: "Not Copperleaf's exact cabling: a firewall and a camera are added to show where each blind spot hides. The time to live is the default."
stage:
  nodes:
    isp1: {at: [80, 40], label: provider}
    isp2: {at: [520, 40], label: provider}
    edge1: [80, 220]
    edge2: [520, 220]
    fw: {at: [300, 220], icon: "🧱", label: bridge-mode firewall}
    cam: {at: [80, 400], icon: "📷", label: camera}
  links:
    - {a: isp1, b: edge1, a_if: eth1, b_if: eth2}
    - {a: isp1, b: isp2, a_if: eth2, b_if: eth2}
    - {a: isp2, b: edge2, a_if: eth1, b_if: eth2}
    - {a: edge1, b: fw, a_if: eth4, b_if: p1}
    - {a: fw, b: edge2, a_if: p2, b_if: eth4}
    - {a: edge1, b: cam, a_if: eth5, b_if: port1}
simulate:
  - caption: "A provider's own links: you can't log in to isp1 or isp2, so the link between them is never discovered."
    links: {isp1:eth2: none}
    ports: {isp1:eth2: {text: not yours, tone: muted}}
  - caption: "A device without LLDP, like Copperleaf's web1 or this camera, never answers, so only the neighbor table can place it."
    send: [{from: edge1, to: cam, label: LLDP, drop: "no LLDP"}]
    ports: {edge1:eth5: {text: no LLDP neighbor, tone: warn}}
  - caption: "A bridge-mode firewall: LLDP frames from edge1 stop at it, and it sends none of its own. edge1 and edge2 each see nobody on eth4."
    send: [{from: edge1, to: fw, label: LLDP, drop: "not forwarded"}]
    ports: {edge1:eth4: {text: nobody, tone: warn}, edge2:eth4: {text: nobody, tone: warn}}
  - caption: "A link that is down: no frames, and after the time to live the neighbor is gone. The cable is still real."
    links: {isp2:eth1: down}
    ports: {edge2:eth2: {text: aged out, tone: muted}}
```

```quiz
question: "After a power cut at site 2, the reconcile lists six NetBox-only cables, all on edge2 and core2. What is the best first step?"
choices:
  - text: "Check whether those interfaces are up and lldpd is running on edge2 and core2, and run the reconcile again once they are"
    correct: true
    why: "A down link or a stopped daemon looks exactly like a missing cable to discovery. A whole site's links vanishing at once points at the site, not at six removed cables."
  - text: "Delete the six cables from NetBox, since discovery is the truth"
    why: "Discovery can't see a link that is down. NetBox is the reference; deleting would make it wrong as soon as site 2 is back."
  - text: "Turn on automatic sync so this doesn't happen again"
    why: "A sync would have deleted the six cables for you, which is the mistake the report exists to prevent."
```

## What goes wrong and how you'd see it

Discovery is a measurement, and measurements fail in two ways: the instrument is wrong, or the reading is
right and gets misread. Both look like a difference in the report, so the first question about any
surprising report is which of the two you are looking at.

- **The collector keys on the wrong field.** It names devices by chassis ID, a MAC address NetBox
  doesn't hold. *How you'd see it:* almost nothing is in both; every link appears twice, once in each of
  the other buckets, with a MAC address where a device name should be.
- **Names aren't normalized.** The system name keeps its domain (`edge1.copperleaf.lab`), or a far end
  sends its MAC address as the port ID. *How you'd see it:* the same doubling, but only for the links of
  one node, the one whose answers have the odd names. The fix is in the collector or that node's lldpd
  settings, never in NetBox.
- **The parser meets the other JSON shape.** A node with a single neighbor answers in the shape the
  parser didn't expect. *How you'd see it:* that node's link lands in NetBox only, yet `lldpcli show
  neighbors` on the node, read by eye, lists the neighbor. When a person can see what the script can't,
  suspect the script.
- **A neighbor entry outlives its host.** A removed server's address can stay in the router's neighbor
  table for a while: `stale` means "the neighbour entry is valid but suspicious" (ip-neighbour(8)).
  *How you'd see it:* a discovered link to a device that was decommissioned, placed only by the neighbor
  table, with no LLDP behind it. Check which source found the link, and the entry's state, before recording it.
- **One change, read as several.** A moved cable produces a NetBox-only row, a discovered-only row and
  interface differences at both ends. *How you'd see it:* rows that share a device and an interface. Fix
  them one at a time and you'll fix the wrong side for half of them.
- **A whole site goes quiet.** Power, a reboot, a failed uplink. *How you'd see it:* many NetBox-only rows
  at once, all on the same devices. The cables are still there; wait for the site and run again.

The fifth one is the classic, and `docs-asbuilt-reconcile` starts with it. NetBox records the core1-core2
cable on eth5; the routers have run it on eth3 since CHG-0931. Here is the lab's first report, as
captured.

```show
title: "One moved cable, six lines"
text: "The first reconcile report of docs-asbuilt-reconcile, read for the rows that belong together."
simplifies: "The captured report, trimmed: its header, blank lines and last line are left out, and … marks the seven not-checked ops LAN cables."
scene: {type: terminal, host: "root@ctl: /root/docs", prompt: "#", from: "docs-asbuilt-reconcile, a captured run (reconcile-before.txt)"}
simulate:
  - caption: "Most links agree. Then one link is NetBox only and one is discovered only, and they join the same two routers."
    run:
      cmd: cat reconcile-before.txt
      out: "links in both: 11\nNetBox only (documented, not seen): 1\n  core1 eth5 -- core2 eth5\ndiscovered only (seen, not documented): 1\n  core1 eth3 -- core2 eth3   [lldp]\n…\ninterfaces that differ: 5\n  core1 eth3 description: NetBox '', network 'core2'\n  core1 eth3 addresses: NetBox '(none)', network '10.0.0.4/31'\n  core2 eth3 description: NetBox '', network 'core1'\n  core2 eth3 addresses: NetBox '(none)', network '10.0.0.5/31'\n  edge2 eth4 description: NetBox 'edge1', network 'core2'"
      hl: {"core1 eth5 -- core2 eth5": warn, "core1 eth3 -- core2 eth3": warn}
  - caption: "Four interface rows are about eth3 on core1 and core2: NetBox has no description or address there, because it still thinks the link is on eth5."
    run:
      hl: {"core1 eth3 description": info, "core2 eth3 description": info, "core1 eth3 addresses": info, "core2 eth3 addresses": info}
  - caption: "So six lines are one change: the cable moved and NetBox wasn't updated. The journal names CHG-0931, so the record is what gets fixed."
    run:
      hl: {"core1 eth5 -- core2 eth5": info, "core1 eth3 -- core2 eth3": info}
  - caption: "The last row stands alone: edge2 eth4's description. It shares nothing with the move, so it is its own question, with its own answer."
    run:
      hl: {"edge2 eth4 description: NetBox 'edge1', network 'core2'": bad}
```

```quiz
question: "A new version of the collector is installed. The next report has 0 links in both, and every discovered-only row names devices like edge1.copperleaf.lab. What do you fix?"
choices:
  - text: "The collector: it no longer cuts the system name at the first dot, so no discovered row can match a NetBox device name"
    correct: true
    why: "Every link failing at once, right after the tool changed, points at the instrument. The network and NetBox didn't change; the names in the rows did."
  - text: "NetBox: rename every device to its fully qualified name"
    why: "That would make the record follow a collector bug, and break every other tool that uses NetBox's short names."
  - text: "Nothing: re-run until the links match"
    why: "The collector writes the same long names every run. The report won't change until the collector does."
```

## Summary

- Discovery asks the running network what is there. It gives a second picture to compare with NetBox, and the places where the two disagree are the ones to look at.
- LLDP is the backbone because it names both ends of a link; interface addresses, the neighbor table and OSPF neighbors fill its gaps and confirm it.
- A collector's rows match NetBox only if the port ID is the interface name, the system name is cut to the device name, and the management port is left out.
- Both ends report the same cable, so the collector puts the ends in a fixed order and keeps one row per link.
- Every link lands in one of three buckets, and a moved cable shows up in two of them at once.
- Which side is wrong is a fact about history: the change records decide it and a person acts on it, so the script reports and never syncs.
- Not seen doesn't mean not there: a link that is down, a device without LLDP, a firewall in bridge mode and a provider's network are all invisible to discovery.
- A surprising report is either a wrong reading or a real difference, so check the collector before believing it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Discovery | asking the running network what is there, instead of reading what someone wrote down | Concepts for this lesson |
| Neighbor | a device directly at the other end of a link, as one protocol sees it | Concepts for this lesson |
| Neighbor table | the addresses a device has talked to on each interface; for IPv4, the ARP table | Addresses, the neighbor table and OSPF |
| Port ID | the LLDP field that names the sender's port; a MAC address by default, the interface name here | Reading LLDP as JSON |
| System name | the LLDP field that names the sending device, by default its fully qualified domain name | One link, one row |
| Chassis ID | the LLDP field that identifies the device by a MAC address, which NetBox doesn't hold | One link, one row |
| Normalize | rewrite answers from different tools into one shape, so they can be compared | One link, one row |
| Reconcile | compare two records of the same thing and list where they differ | Comparing with NetBox's cables |
| Discovered only | the bucket for a link the network has and NetBox doesn't | Comparing with NetBox's cables |
| NetBox only | the bucket for a cable NetBox has and discovery didn't see | Comparing with NetBox's cables |
| Running configuration | everything a device was told to do, in its own words | The configuration as documentation |
| Time to live (TTL) | how long a neighbor entry stays after the last LLDP frame, 120 seconds by default | What discovery cannot see |

## Check your understanding

1. Which of the four discovery sources names both ends of a link, and what does each of the other three
   add?

   <details class="deeper"><summary>Answer</summary>

   LLDP names the neighbor device and its port. Interface addresses pair the ends of a /31 link, the
   neighbor table shows an address seen on a port (placing devices without LLDP), and OSPF neighbors
   confirm that routing runs over the link.

   </details>

2. Why does the collector keep only one row for core1 eth2 to edge1 eth3, and in what shape?

   <details class="deeper"><summary>Answer</summary>

   Both ends report the same cable. Putting the two ends in a fixed order makes the two reports identical,
   and the row is (device, interface, peer device, peer interface), the same four things a NetBox cable's A
   and B ends hold.

   </details>

3. A link is discovered only. Who decides what to fix, and what do they look at?

   <details class="deeper"><summary>Answer</summary>

   A person, usually the device's owner contact in NetBox, looks at the change history. With an approved
   ticket, NetBox is updated with a `changelog_message` naming it; without one, the network is fixed by
   pull request.

   </details>

4. Why does the reconcile script never write to NetBox?

   <details class="deeper"><summary>Answer</summary>

   Writing would turn every unapproved change into the plan and hide the decision a person must make.
   NetBox's own documentation discourages importing live state without human review.

   </details>

5. Name four things discovery can't see.

   <details class="deeper"><summary>Answer</summary>

   A link that is down, a device that doesn't run LLDP, a firewall in bridge mode between two routers, and
   a provider's network beyond the port you connect to.

   </details>

6. What does a backup of a router's running configuration show that `netops/network`'s history doesn't?

   <details class="deeper"><summary>Answer</summary>

   What the router actually runs, including lines nobody committed: a hand-typed line, or one the
   repository dropped that `vtysh -f` never removed. The repository shows what the router should run, and
   why each change was made.

   </details>

7. A report shows every link of one node twice, once in each bucket. Where do you look first?

   <details class="deeper"><summary>Answer</summary>

   At the collector and that node's answers, not at NetBox: names that aren't normalized (a domain on the
   system name, a MAC address as port ID) make every row from that node fail to match.

   </details>

## Where you'll see this

- `docs-asbuilt-discover`: the collector run on Copperleaf's four routers and both web servers, the raw JSON read, and the
  discovered link list built.
- `docs-asbuilt-reconcile`: the three buckets on the real network, one difference fixed in NetBox with a
  change-log message and one fixed on the router by pull request.
- `docs-asbuilt-generate`: the diagram drawn from NetBox and from discovery, and the differences drawn
  over it.
- `docs-asbuilt-pipeline`: discovery and the reconcile run on every push and on a schedule, failing the docs build when
  the two disagree.
- `docs-troubleshooting`: tickets where the documents, discovery and the network don't line up.

## Reference

- [lldpd README](https://github.com/lldpd/lldpd/blob/master/README.md): LLDP as "an industry standard protocol designed to supplant proprietary Link-Layer protocols" such as EDP and CDP, an inter-vendor mechanism (Introduction).
- [lldpd usage (lldpd(8), lldpcli(8))](https://lldpd.github.io/usage.html): the `-f` output formats (`plain`, `xml`, `json`, `json0`, `keyvalue`) and why `json0` is easier to parse; `show neighbors` with `summary` and `details`; `-I` with `!` exclusions and the `eth*,!eth1,!eth2` example; `configure lldp portidsubtype ifname` and the MAC address default; the system name from `uname -n`; all physical interfaces by default (reading LLDP as JSON).
- [ip(8)](https://man7.org/linux/man-pages/man8/ip.8.html): `-j`, "Output results in JavaScript Object Notation (JSON)" (addresses, the neighbor table and OSPF).
- [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): the neighbor table, the ARP table for IPv4, and its states (addresses, the neighbor table and OSPF).
- [FRR 10.4 ospfd: show ip ospf neighbor](https://docs.frrouting.org/en/stable-10.4/ospfd.html): `show ip ospf neighbor [json]` (addresses, the neighbor table and OSPF).
- `ntest-check-prepost` (this repository, `labs/auto-network-testing/check/prepost/README.md`): what `show ip ospf neighbor json` gives per neighbor (router ID, state, interface) on `pyite/frr` (addresses, the neighbor table and OSPF).
- `images/frr/Dockerfile`, `images/host/Dockerfile` and `images/linux/Dockerfile` (this repository): lldpd is installed in `pyite/frr` and `pyite/host`, not in `pyite/linux` (four sources; what discovery can't see).
- [NetBox documentation: Cables](https://netboxlabs.com/docs/netbox/models/dcim/cable/): "a direct physical connection between two sets of endpoints (A and B)" (comparing with NetBox's cables).
- [NetBox v3.3 release notes](https://netboxlabs.com/docs/netbox/release-notes/version-3.3/): multi-object cable terminations; `termination_a` and `termination_b` renamed to `a_terminations` and `b_terminations`, now lists (comparing with NetBox's cables).
- [NetBox v4.4 release notes](https://netboxlabs.com/docs/netbox/v4.4/release-notes/version-4.4): changelog messages (#19713), v4.4.0 (which side to correct).
- [NetBox documentation: REST API, changelog messages](https://netboxlabs.com/docs/netbox/integrations/rest-api/): `changelog_message` in the object representation, the curl example adapted above (which side to correct).
- [NetBox documentation: Change logging](https://netboxlabs.com/docs/netbox/features/change-logging/): before and after copies, time and user (which side to correct).
- [NetBox documentation: Journaling](https://netboxlabs.com/docs/netbox/features/journaling/): journal entries as human notes for historical context (which side to correct, quiz).
- [NetBox documentation: Introduction](https://netboxlabs.com/docs/netbox/introduction/): "automated import of live network state is strongly discouraged"; data "vetted by a human" (why the script never syncs).
- `switching-reading-lacp-lldp` (this repository): the Nearest Bridge address that bridges don't forward, one hop only; the 120-second time to live, from the IEEE LLDP-V2-MIB (what discovery can't see).
- [lldpd usage](https://lldpd.github.io/usage.html): `-c`, `-e`, `-f`, `-s` for CDP, EDP, FDP and SONMP "to deal with" devices "that do not speak LLDP"; `-x`, an SNMP subagent using AgentX (Going deeper: neighbors that don't speak LLDP; the same row, read over SNMP).
- `labs/ops-docs/asbuilt/configs/tools/docs-collect` (this repository): `lldp_neighbors`, "one neighbor: a dict; more: a list" (Going deeper: one field, two shapes).
- [bridge(8)](https://manpages.debian.org/bookworm/iproute2/bridge.8.en.html): "fdb objects contain known Ethernet addresses on a link", `bridge fdb show`, `-j`, local and permanent entries (Going deeper: hosts behind a switch). `labs/ops-docs/asbuilt/configs/sw1.sh` (this repository): sw1 is a plain Linux bridge running lldpd.
- [IEEE LLDP-V2-MIB (802.1AB-2009)](https://www.ieee802.org/1/files/public/MIBs/LLDP-V2-MIB-200906080000Z.txt): `lldpV2RemTable`, its columns `lldpV2RemChassisId`, `lldpV2RemPortId`, `lldpV2RemPortDesc`, `lldpV2RemSysName` and the index `lldpV2RemLocalIfIndex` (Going deeper: the same row, read over SNMP); lldpV2MessageTxHoldMultiplier, the TTL formula and the defaults of 30 seconds and 4 (what discovery cannot see).
- [IEEE SA: IEEE 802.1AB-2016, Station and Media Access Control Connectivity Discovery](https://standards.ieee.org/ieee/802.1AB/6047/): the title, the scope sentence, the 802.1 working group (Higher Layer LAN Protocols), the editions 802.1AB-2005, -2009, -2016 and its successor 802.1AB-2026 (Introduction; four sources, four questions).
- [RFC 3021, Using 31-Bit Prefixes on IPv4 Point-to-Point Links (A. Retana, R. White, V. Fuller, D. McPherson, December 2000)](https://www.rfc-editor.org/rfc/rfc3021.html): Abstract and §1 (the /30 practice, two endpoints and no broadcast, halving the address space), §2.2.1 (directed broadcast lost, a DoS benefit), §9 (authors' organizations) (addresses, the neighbor table and OSPF; Going deeper: who wrote the /31 rule).
- [RANCID](https://shrubbery.net/rancid/): the name, "monitors a router's (or more generally a device's) configuration", filtering, emailed differences, CVS, Subversion or Git "to maintain history of changes" (the configuration as documentation).
- [Oxidized](https://github.com/ytti/oxidized): "a network device configuration backup tool", "a RANCID replacement", a commit on every configuration change, the retrieval interval, syslog-triggered fetches, the REST API, hooks, Apache License 2.0 (the configuration as documentation; Going deeper: how a backup tool knows when to look).
- `labs/ops-docs/asbuilt/configs/ctl.sh` (this repository): `nw-deploy` loads `routers/ROUTER.conf` with `vtysh -f`, which "adds and changes lines (it removes none)" (the configuration as documentation).
- `docs-asbuilt-pipeline` and `docs-asbuilt-reconcile` (this repository): the captured `git log --oneline -3` after Task 1 and the captured `reconcile-before.txt` (the configuration as documentation; what goes wrong and how you'd see it).
- [ip-neighbour(8)](https://manpages.debian.org/bookworm/iproute2/ip-neighbour.8.en.html): the state stale, "the neighbour entry is valid but suspicious" (what goes wrong and how you'd see it).
