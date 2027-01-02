# Data center fabric basics

## Introduction

**What a fabric is.** A data center holds thousands of servers, and most of their traffic goes from one server to another
inside the building: a web server asking a database, a backup copying to storage. This module
builds the network that carries that traffic, a **fabric**, in two layers: a routed core of
switches, and on top of it the virtual networks the servers actually see.

**The problem it solves.** The classic network is a tree of switches, which suits traffic going up
and out to the Internet. Once most traffic runs from server to server, the switches at the top of
the tree can no longer be bought big enough at a sensible price
([Request for Comments (RFC) 7938 §2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-2.1)).
A fabric replaces the few big boxes with many ordinary ones. It then has to give the servers the
shared networks they still expect, on top of a core that only routes.

**Where it came from.** The shape is older than data centers: Charles Clos described it in 1953 for
telephone exchanges, and the section "Leaf and spine" tells that story in a fold. The routed core
follows RFC 7938, on running the Border Gateway Protocol (BGP) in large data centers. It is by Petr Lapukhov, Ariff Premji and Jon Mitchell. They
published it in 2016, from operational experience.

The overlay's envelope is Virtual Extensible LAN (VXLAN). The authors of RFC 7348 came from Arista, Broadcom, Cisco, VMware and others. They
published it in 2014 as a record of something already deployed, not as an Internet standard.

**Where EVPN came from.** Ethernet Virtual Private Network (EVPN), the overlay's address book, grew out of a service that providers sell to join a customer's sites over Ethernet,
Virtual Private LAN Service (VPLS). With VPLS, only one of a customer's two links could be active at a
time. Engineers from vendors, and from AT&T, Verizon and Bloomberg, wrote down what they wanted
instead: both links in use, less flooding, and recovery that takes no longer when there are more MAC
addresses ([RFC 7209 §1](https://www.rfc-editor.org/rfc/rfc7209.html#section-1)). RFC 7432 answered
that in 2015, and RFC 8365 applied it to VXLAN fabrics in 2018.

**Where it's used today.** RFC 7938 reports on data centers of over one hundred thousand servers
that use BGP as their only routing protocol
([RFC 7938, Abstract](https://www.rfc-editor.org/rfc/rfc7938.html)). Google wrote in 2015 that it
had moved to Clos fabrics built from commodity switch chips
([Singh et al., 2015](https://conferences.sigcomm.org/sigcomm/2015/pdf/papers/p183.pdf)), and
Facebook described its own data center fabric in 2014
([Facebook, 2014](https://engineering.fb.com/2014/11/14/production-engineering/introducing-data-center-fabric-the-next-generation-facebook-data-center-network/)).
The overlay ships in ordinary switch software: Nokia documents EVPN with VXLAN for SR Linux
([Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html)),
and the open-source FRRouting (FRR) suite implements EVPN with its data center extensions
([FRR EVPN documentation](https://docs.frrouting.org/en/stable-10.4/evpn.html)).

**Where this lesson fits.** This lesson comes first in the data center module: the ideas and the
words, with no commands. `dc-reading-clos-underlay` goes deeper into the routed core, and the labs
start with `dc-leaf-spine-underlay-ebgp-underlay`. The readings `dc-reading-vxlan-evpn-l2`,
`dc-reading-evpn-irb-border` and `dc-reading-evpn-multihoming` each open one part of the overlay,
and "Where you'll see this" at the end lists every lab.

## Before you start

This is the first lesson of the module, and it needs no data center knowledge. It assumes four ideas
from earlier lessons:

- **Switching basics:** a switch learns which port each Media Access Control (MAC) address is on,
  floods a frame when it doesn't know the address, and can split its ports into Virtual LANs (VLANs).
- **The Address Resolution Protocol (ARP):** a host broadcasts a question to find the MAC address that
  belongs to an address in its own subnet.
- **Routing basics:** a router looks up a packet's destination address in its routing table and sends
  the packet to a next hop. A loopback is an address that belongs to the router itself.
- **Border Gateway Protocol (BGP) basics:** two routers open a session and send each other routes in
  UPDATE messages. Every route carries an AS path, the list of networks it has crossed.

## The problem with a tree of switches

The classic campus network is a tree: access switches, joined by bigger switches, joined by bigger
ones still, with Spanning Tree Protocol (STP) blocking every extra link so frames can't loop. That
suits traffic going up and out to the Internet.

It served data centers too, while most of their traffic entered or left the building. Then came
applications whose servers mostly talk to each other: compute clusters, copies between storage
systems, virtual machines moving around. The switches at the top of the tree could no longer be
bought big enough at a sensible price ([Request for Comments (RFC) 7938 §2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-2.1)).

So the tree now fits badly. Links sit idle, blocked by STP. Traffic between two racks
climbs to the top of the tree and back down, through whichever switch happens to be the root. And
one misbehaving switch can flood a whole layer 2 domain. Operators had seen that more than once: a
wrong cable or a software bug on one device upset the entire tree, and was hard to track down
([RFC 7938 §4.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-4.1)).

```show
title: A tree of switches wastes links and detours traffic
text: Step through one frame crossing a small Spanning Tree Protocol (STP) tree.
simplifies: Three switches and two servers; the STP election and its timers are not shown, only the result.
stage:
  nodes:
    core: {at: [500, 40], kind: switch, label: STP root}
    agg1: {at: [250, 200], kind: switch}
    agg2: {at: [750, 200], kind: switch}
    h1: {at: [250, 360], kind: host}
    h2: {at: [750, 360], kind: host}
  links: [core-agg1, core-agg2, agg1-agg2, h1-agg1, h2-agg2]
start:
  links: {agg1:agg2: blocked}
  ports: {agg1:agg2: {text: "STP · blocked", tone: warn}}
simulate:
  - caption: STP has made core the root and blocked the agg1–agg2 link, the shortest way between the two racks, so frames can't loop. That cable carries nothing.
  - caption: h1 sends a frame with destination h2. agg1 can't use its blocked link, so the frame climbs to the root and back down the other side, three switches instead of two.
    send: [{path: [h1, agg1, core, agg2, h2], label: "frame · dst h2", color: "#e8590c"}]
  - caption: Every rack-to-rack conversation squeezes through core. In a data center, where most traffic is server to server, the root becomes the bottleneck and half the cabling sits idle.
    ports: {core:agg1: {text: busy, tone: bad}, core:agg2: {text: busy, tone: bad}}
```

```quiz
question: "In the tree above, why does a frame between the two racks pass through the core switch even though agg1 and agg2 are cabled together?"
choices:
  - text: "STP blocks the agg1–agg2 link, so the only loop-free path climbs to the root"
    correct: true
    why: "STP keeps exactly one active path between any two switches; the extra link is blocked so frames can't circle forever."
  - text: "The core switch is faster, so the switches prefer it"
    why: "STP doesn't choose by speed of the switch; it blocks links to break loops, and the root is simply where the remaining tree meets."
  - text: "agg1 doesn't know h2's MAC address yet"
    why: "An unknown MAC would make agg1 flood the frame, but it still could only flood out unblocked ports, so the detour is STP's doing."
```

## Leaf and spine

The answer is a **leaf-spine** fabric, also called a Clos network after the engineer who described
it for telephone exchanges. It has two rows:

- **leaves**: one or two switches at the top of each rack, connecting its servers;
- **spines**: a few switches that connect every leaf.

Every leaf connects to every spine, and leaves never connect to each other, nor spines to spines.
So any two servers in different racks are exactly three switches apart: leaf, spine, leaf. Need more
bandwidth? Add a spine. More racks? Add leaves.

The idea behind it is that **many small, ordinary switches can replace a few huge ones**. A tree is
only as big as the largest switch you can buy for its top. A leaf-spine fabric is built from one kind
of modest switch, bought in quantity. It also changes what a failure means: with four spines, losing
one costs a quarter of the capacity, not half the building.

The price is more boxes and a great many more cables. And it only pays off if every switch can use
all its uplinks at once, which is the next section's job.

<details class="deeper"><summary>Going deeper: where the name comes from, and how big a Clos gets</summary>

Charles Clos described this shape in 1953 to build large telephone switches out of many small
ones ("A Study of Non-Blocking Switching Networks", Bell System Technical Journal). His aim was to
save on crosspoints, the costly contacts that join one line to another, and still guarantee every
caller a path ([Clos, 1953](https://archive.org/details/bstj32-2-406)). In 2008, researchers at the University
of California, San Diego, saw a similar price gap between small and large Ethernet switches, and
proposed the same cure for data centers ([Al-Fares et al., 2008](http://ccr.sigcomm.org/online/files/p63-alfares.pdf)).

The data center
version is a *folded* Clos: the input and output stages of his three-stage design are the same
switches, the leaves, so a packet goes up to a spine and folds back down.

**Size comes from the port count (the switch's radix).** With leaves of *k* ports, half facing
servers and half facing spines, each leaf has *k/2* uplinks, so the fabric has at most *k/2*
spines. With spines of *k* ports, a spine reaches *k* leaves. Example: 64-port switches give up to
32 spines and 64 leaves, 64 × 32 = 2,048 server ports, all of them three switches apart. Past that
you add a third tier (a five-stage Clos): pods of leaves and spines joined by "super-spines".

**Oversubscription** is the ratio of server-facing to fabric-facing bandwidth on a leaf. Take a leaf
with 48 × 25 Gb/s server ports (1,200 Gb/s) and 6 × 100 Gb/s uplinks (600 Gb/s). It is 2:1
oversubscribed: if every server sends at full rate across the fabric at once, half of it can't fit. 1:1 is called
*non-blocking*. The right ratio depends on how much traffic really crosses the fabric at once, so
it is a design choice, not a fixed rule. The reading lesson on Clos fabrics tells the longer story.

</details>

```show
title: Any rack to any rack in three switches
text: Two flows between the same two racks, each through a different spine.
simplifies: Two spines and three leaves; real fabrics have dozens of leaves, and the routing that chooses the spine comes in the next section.
stage:
  nodes:
    spine1: [300, 40]
    spine2: [700, 40]
    leaf1: [150, 220]
    leaf2: [500, 220]
    leaf3: [850, 220]
    h1: {at: [150, 380], kind: host}
    h2: {at: [500, 380], kind: host}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2, leaf3-spine1, leaf3-spine2, h1-leaf1, h2-leaf2]
simulate:
  - caption: Every leaf has a cable to every spine, and no leaf is cabled to another leaf. Nothing is blocked, because the links are routed, not bridged.
    ports: {leaf1:spine1: {text: active, tone: ok}, leaf1:spine2: {text: active, tone: ok}}
  - caption: h1 sends a packet with destination h2. It crosses exactly three switches, leaf1, spine1 and leaf2.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "flow A", color: "#e8590c"}]
  - caption: A second flow between the same racks takes spine2. Same length, different spine, so both spines carry traffic at once.
    send: [{path: [h1, leaf1, spine2, leaf2, h2], label: "flow B", color: "#c2255c"}]
  - caption: Adding a third spine would add a third equal path and more bandwidth; adding leaf4 would add a rack. Neither changes the three-switch distance.
```

```mermaid
flowchart TD
  S1["spine1"] --- L1["leaf1"]
  S1 --- L2["leaf2"]
  S1 --- L3["leaf3"]
  S2["spine2"] --- L1
  S2 --- L2
  S2 --- L3
```

```quiz
question: "A fabric has 2 spines and 3 leaves. A packet travels between h1 on leaf1 and a server on leaf3. How many switches does it cross?"
choices:
  - text: "Three: leaf1, one spine, leaf3"
    correct: true
    why: "Every leaf connects to every spine, so any two racks are always leaf, spine, leaf apart."
  - text: "Two: leaf1 and leaf3 directly"
    why: "Leaves never connect to each other in a leaf-spine fabric; all traffic between racks goes through a spine."
  - text: "It depends on how far apart the racks are in the room"
    why: "That is the tree's problem. In a Clos fabric the distance is the same for every pair of racks."
```

## A routed underlay with ECMP

The links between leaves and spines are routed, not bridged: each one is a tiny subnet, such as a
`/31`, so there's no STP and nothing to block. Each switch has a loopback address, such as
`10.255.0.11` on leaf1.

Why route instead of bridge? A bridged network protects itself from loops by switching links off. A
routed packet carries a hop limit and is never flooded, so redundant links are safe to use, and a
broadcast storm in one rack stays there. What you give up is the convenience of one big layer 2
network, where a server keeps its address wherever it's plugged in. The second half of this lesson
is about getting that back.

leaf1 then has one path to leaf2 through each spine, all the same length. It uses them all at once:
**Equal-Cost Multi-Path (ECMP)**. Each flow is hashed onto one path, so a flow's packets stay in
order, while different flows spread across every spine. Lose a spine and the flows on it move to
the others.

A **flow** here means every packet with the same **5-tuple**: source address, destination address,
protocol, source port and destination port. The switch feeds those five fields to a hash function
and uses the result, modulo the number of paths, to pick the next hop. Same 5-tuple, same hash,
same spine.

Sending packets to the spines in turn would balance better, but the paths aren't equally fast.
Packets would overtake each other, and the receiver's Transmission Control Protocol (TCP) would make
the sender repeat packets that were only late ([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)).
A hash avoids that without the switch having to remember a single flow. The cost is that it's blind:
it can't tell a tiny query from an all-night backup.

<details class="deeper"><summary>Going deeper: what ECMP hashing gets wrong</summary>

Hashing spreads *flows*, not *bytes*. Two large backups that happen to hash onto the same spine
share one link while the other idles. Such long, heavy flows are called **elephant flows**. A
handful of them can fill one link while the fabric as a whole is half empty.

**Rehashing on failure.** With plain modulo hashing (`hash mod N`), losing one of four paths changes
N from 4 to 3, and most flows land on a different path, even ones whose spine never failed. That
reorders packets in flight. **Resilient hashing** keeps a table of buckets and only moves the
buckets that pointed at the dead path. Some switches offer it, and so does the Linux
kernel, with resilient nexthop groups (`ip nexthop ... type resilient`).

**Hash polarization.** If every tier uses the same hash function on the same fields, the spine makes
the same choice the leaf did, and some links get nothing. Switches can mix in a per-device seed to
avoid this.

</details>

```show
title: ECMP hashes flows onto spines, then survives a spine failure
text: leaf1 has two equal routes to leaf2's loopback 10.255.0.12.
simplifies: Two flows only, and the hash is shown as a label; a real hash covers the source and destination addresses and ports of every flow.
stage:
  nodes:
    spine1: [300, 40]
    spine2: [700, 40]
    leaf1: [300, 260]
    leaf2: [700, 260]
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2]
tables:
  "leaf1: routes to 10.255.0.12/32":
    columns: [next hop, state]
    rows:
      - [spine1, ECMP member]
      - [spine2, ECMP member]
simulate:
  - caption: leaf1 has two paths of the same length to leaf2's loopback, one through each spine, and installs both.
  - caption: Flow A hashes onto spine1. Every packet of flow A gives the same hash, so they all take spine1 and arrive in order.
    send: [{path: [leaf1, spine1, leaf2], label: "flow A · hash→1", color: "#e8590c"}]
  - caption: Flow B, with different ports, hashes onto spine2. Two flows, two spines, both links busy.
    send: [{path: [leaf1, spine2, leaf2], label: "flow B · hash→2", color: "#c2255c"}]
  - caption: spine1 fails. leaf1 removes that next hop, and flow A now hashes onto the only member left.
    links: {leaf1:spine1: down, leaf2:spine1: down}
    tables: {"leaf1: routes to 10.255.0.12/32": {del: [spine1]}}
    send: [{path: [leaf1, spine2, leaf2], label: "flow A · moved", color: "#e8590c"}]
```

This routed layer is the **underlay**. Its only job is to move packets between switch loopbacks.

```quiz
question: "Why does leaf1 send all packets of one flow through the same spine instead of alternating spines packet by packet?"
choices:
  - text: "So the flow's packets arrive in order"
    correct: true
    why: "Two paths can have slightly different delays; hashing a flow onto one path keeps its packets in sequence, while different flows still spread out."
  - text: "Because only one spine can be active at a time"
    why: "Both spines carry traffic at once; it is per flow, not per fabric, that one path is chosen."
  - text: "Because the second spine is a backup until the first fails"
    why: "ECMP is active-active: every equal path is used. A backup-only design would waste half the bandwidth, like STP."
```

## Why BGP in the underlay

You might expect an Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) here.
That works too. But some very large fabrics run Border Gateway Protocol (BGP) instead, as External
BGP (eBGP) between every leaf and spine. RFC 7938 describes this design, for networks that a small
team has to look after.

Using the Internet's protocol inside one building looked strange, and the RFC's authors say so: BGP was
seen as slow, and as a lot of configuration. Their case for it is that it's simpler inside than a
link-state protocol, spreads less news when something fails, and makes it easy to see what each
neighbor sent ([RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)). It's also one protocol for underlay and
overlay alike. What it costs is planning: you must number every switch, and say what each one may
advertise.

The difference shows up when a link fails. A link-state IGP floods the change to every switch,
and every switch reruns its shortest-path calculation. eBGP only tells its direct neighbors, and
each passes on just the routes whose best path changed. So the news of many failures stops at a
switch that has another path ready. Not all of them: when a leaf loses a link to a spine, that spine
has no other way to the leaf, and the news still travels through the fabric
([RFC 7938 §7.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.4)).

Each leaf gets its own Autonomous System Number (ASN), say 65101 for leaf1 and 65102 for leaf2.
The spines share one, 65000, or get one each. With a shared spine ASN, BGP's own loop check helps:
a route that has passed through the spines' ASN is never accepted back by a spine.

```show
title: The AS path loop check stops a route climbing back up
text: The spines share AS 65000; leaf1 is AS 65101 and leaf2 is AS 65102.
simplifies: One prefix, leaf2's loopback 10.255.0.12/32, and one wrongly re-advertised copy; timers and the other prefixes are not shown.
stage:
  nodes:
    spine1: {at: [300, 40], label: AS65000}
    spine2: {at: [700, 40], label: AS65000}
    leaf1: {at: [300, 260], label: AS65101}
    leaf2: {at: [700, 260], label: AS65102}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2]
tables:
  "AS path to 10.255.0.12":
    columns: [router, AS path]
    rows: []
simulate:
  - caption: leaf2 advertises its loopback in an eBGP UPDATE out both uplinks. eBGP adds leaf2's own ASN, so the AS path is 65102.
    send:
      - {from: leaf2, to: spine1, label: "UPDATE · 65102", color: "#1c7ed6"}
      - {from: leaf2, to: spine2, label: "UPDATE · 65102", color: "#1c7ed6"}
    tables: {"AS path to 10.255.0.12": {set: [[spine1, "65102"], [spine2, "65102"]]}}
  - caption: spine1 passes it on to leaf1, adding AS 65000. leaf1 now reaches leaf2's loopback through a spine.
    send: [{from: spine1, to: leaf1, label: "UPDATE · 65000 65102", color: "#1c7ed6"}]
    tables: {"AS path to 10.255.0.12": {set: [[leaf1, "65000 65102"]]}}
  - caption: If leaf1 re-advertised that route out its other uplink, spine2 would see its own ASN, 65000, already in the path. BGP's loop check throws it away, so no path down through leaf1 and back up is ever learned.
    send: [{from: leaf1, to: spine2, label: "UPDATE · 65101 65000 65102", color: "#c92a2a", drop: "own AS 65000 in path"}]
```

```quiz
question: "Both spines are AS 65000. spine2 receives a route for 10.255.0.12 with AS path `65101 65000 65102`. What does spine2 do?"
choices:
  - text: "Rejects it, because its own ASN 65000 is already in the path"
    correct: true
    why: "eBGP's loop check discards any route whose AS path contains the receiver's own ASN."
  - text: "Accepts it as a backup path through leaf1"
    why: "It would be a path through a leaf, which the fabric never wants, and the loop check stops it before it is even a candidate."
  - text: "Accepts it, because it came over a different link than the original"
    why: "The loop check looks at the AS path, not at which link the UPDATE arrived on."
```

## Multipath relax, valley routes and fast failure detection

Two catches come with eBGP, and one more job: noticing a dead link quickly.

**Multipath relax.** BGP picks one best route, and sharing traffic over several is an addition. It
only shares over paths it considers equal, and the strict rule is that they also come from the same
neighboring AS. If the spines have different ASNs, leaf1's two paths to leaf2
read `65001 65102` and `65002 65102`: the same length, but from different neighboring ASes. Relaxing that rule to
"same length is enough" turns ECMP back on. Without it, nothing breaks: one spine carries everything,
the other sits idle, and only the traffic counters show it.

```show
title: Multipath relax turns two different AS paths into ECMP
text: spine1 is AS 65001 and spine2 is AS 65002, so leaf1's two paths to leaf2 differ.
simplifies: One prefix and the end result of best-path selection; the other tie-breakers are not shown.
stage:
  nodes:
    spine1: {at: [300, 40], label: AS65001}
    spine2: {at: [700, 40], label: AS65002}
    leaf1: {at: [300, 260], label: AS65101}
    leaf2: {at: [700, 260], label: AS65102}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2]
tables:
  "leaf1: paths to 10.255.0.12":
    columns: [via, AS path, used]
    rows: []
simulate:
  - caption: Each spine passes leaf2's loopback to leaf1 with its own ASN in front.
    send:
      - {from: spine1, to: leaf1, label: "65001 65102", color: "#1c7ed6"}
      - {from: spine2, to: leaf1, label: "65002 65102", color: "#1c7ed6"}
    tables: {"leaf1: paths to 10.255.0.12": {set: [[spine1, "65001 65102", "best"], [spine2, "65002 65102", "no"]]}}
  - caption: Both paths are two ASNs long, but they come from different neighboring ASes, 65001 and 65002. The strict rule shares traffic only between eBGP paths from the same neighboring AS, so leaf1 uses one spine and leaves the other idle.
    ports: {leaf1:spine2: {text: idle, tone: warn}}
  - caption: With multipath relax, equal length is enough. leaf1 installs both paths and hashes flows across both spines.
    ports: {leaf1:spine2: {text: ECMP, tone: ok}, leaf1:spine1: {text: ECMP, tone: ok}}
    tables: {"leaf1: paths to 10.255.0.12": {set: [[spine2, "65002 65102", "multipath"], [spine1, "65001 65102", "multipath"]]}}
```

<details class="deeper"><summary>Going deeper: the exact multipath rule</summary>

BGP picks a best path by walking a list of tie-breakers in order. Highest local preference comes
first, then shortest AS path, lowest origin, lowest Multi-Exit Discriminator (MED), eBGP over
Internal BGP (iBGP), lowest IGP cost to the next hop, and so on down to the lowest router ID
(RFC 4271 §9.1.1 for local preference, §9.1.2.2 for the rest).

Multipath asks a different question: which *other* paths are as good as the best one? A path
qualifies if it ties with the best on every step down to the IGP cost. The strict
rule adds that an eBGP path must come from the same neighboring AS. For iBGP paths, FRRouting (FRR)
wants the whole AS path to match ([FRR BGP documentation, Route Selection](https://docs.frrouting.org/en/stable-10.4/bgp.html)).

"Multipath relax" drops only that last condition. The AS path still has to be the same *length*,
just not the same ASNs. In FRR it is `bgp bestpath as-path multipath-relax`, off by default. In
SR Linux 25.10 it is `allow-multiple-as`, already on. There, what holds ECMP back is the maximum path
count, which starts at 1 ([SR Linux BGP data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang)).

</details>

**Valley routes.** If a leaf re-advertises what it learned from one spine to the other, a spine can
learn a path that dips down through a leaf and climbs back up: spine, leaf, spine. That's a
**valley**, and a leaf should never carry other racks' traffic. BGP isn't misbehaving here: passing on
what it has learned is its job. It just doesn't know that a leaf is the wrong way round. A shared spine ASN blocks it by the
loop check; otherwise each leaf exports only its own routes.

**Fast failure detection.** When a link dies, the fabric must stop sending traffic into it. A link
that goes *down* electrically is caught at once, because the interface state changes. Some failures
leave the interface up, such as a dead optic behind a media converter or a hung line card.

Bidirectional Forwarding Detection (BFD) catches those. Ethernet has no failure alarm of its own, and
routing protocols took at least a second to notice a silent failure
([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)). BFD does this one job for all of them.

Two neighbors exchange small packets at a configured interval. After a few missed packets, BFD
declares the link dead, and BGP drops that path at once. The trade-off is sensitivity: set the interval too short, and a busy moment on a switch
looks like a dead link.

Without BFD, BGP finds a dead neighbor only when its **hold timer** runs out. That is how long it
waits without hearing a KEEPALIVE or an UPDATE message before it closes the session. RFC 4271 §10
suggests 90 seconds with a keepalive every 30, which is SR Linux's default. In FRR, the traditional
default is 180 with keepalives every 60. Either way, a silently failed link could blackhole
traffic for a minute and a half, or for three.

<details class="deeper"><summary>Going deeper: how BFD decides a neighbor is dead</summary>

BFD (RFC 5880) sends small control packets in both directions at an agreed interval. Between
direct neighbors (single hop), they travel in User Datagram Protocol (UDP) to port 3784
(RFC 5881). Each side advertises the fastest rate it will send
(`Desired Min TX Interval`) and the fastest it can receive (`Required Min RX Interval`), and each
direction uses the slower of the two. The receiver declares the session down after
`Detect Mult` intervals with nothing heard. With 300 ms and a multiplier of 3, a failure is detected
in about 900 ms.

A session normally moves between three states: Down, Init and Up. A fourth, AdminDown, means that an
operator has switched it off. It comes up with a three-way
handshake, like a TCP connection. Each side reports the state it
sees, and the session comes Up only when both sides hear each other. When BFD goes Down, it tells its client (BGP here), and BGP tears down the session and
withdraws every route through that neighbor at once.

The observations about Ethernet and slow routing protocols are those of Dave Katz and Dave
Ward, the authors of RFC 5880.

</details>

```show
title: A valley route, and BFD dropping a dead link fast
text: Spines with different ASNs, so the loop check no longer protects the fabric.
simplifies: One prefix; the export policy and the BFD timers are summarized in captions.
stage:
  nodes:
    spine1: {at: [300, 40], label: AS65001}
    spine2: {at: [700, 40], label: AS65002}
    leaf1: {at: [300, 260], label: AS65101}
    leaf2: {at: [700, 260], label: AS65102}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2]
simulate:
  - caption: spine1 gives leaf1 a route to leaf2's loopback. If leaf1 re-advertises everything it learns, it passes this route on out its uplink to spine2.
    send:
      - {from: spine1, to: leaf1, label: "65001 65102", color: "#1c7ed6"}
      - {from: leaf1, to: spine2, label: "65101 65001 65102", color: "#c92a2a"}
  - caption: spine2's ASN, 65002, is not in that path, so spine2 accepts it. It now knows a valley path, spine2 down to leaf1 and up through spine1, longer than its direct one but kept as a backup.
    ports: {spine2:leaf1: {text: valley path, tone: bad}}
  - caption: The fix is an export policy, leaf1 advertises only its own prefixes. The valley route is withdrawn and leaves never carry other racks' traffic.
    send: [{from: leaf1, to: spine2, label: "WITHDRAW", color: "#2b8a3e"}]
    ports: {spine2:leaf1: {text: own routes only, tone: ok}}
  - caption: Separately, BFD packets run every few hundred milliseconds on each link. When the leaf1–spine1 link dies, BFD notices after a few missed packets and tells BGP to drop that path at once, instead of waiting for the BGP hold timer.
    links: {leaf1:spine1: down}
    ports: {leaf1:spine1: {text: "BFD down", tone: bad}, spine2:leaf1: null}
```

```quiz
question: "The spines are AS 65001 and AS 65002. Without multipath relax, how many of leaf1's paths to leaf2 carry traffic?"
choices:
  - text: "One, because the two paths come from different neighboring ASes"
    correct: true
    why: "`65001 65102` and `65002 65102` are the same length, but the strict rule also wants the same neighboring AS, and 65001 is not 65002."
  - text: "Two, because they are the same length"
    why: "Equal length is exactly what multipath relax accepts; without it BGP also compares the neighboring AS."
  - text: "None until BFD is configured"
    why: "BFD only speeds up failure detection; BGP routes and forwards without it."
```

```quiz
question: "Why is a valley route through leaf1 harmful even though it's only a backup?"
choices:
  - text: "On a failure, a spine would push other racks' traffic down through leaf1 and back up"
    correct: true
    why: "A leaf's uplinks are sized for its own servers; carrying transit traffic overloads them and the path is longer."
  - text: "It creates a forwarding loop immediately"
    why: "The valley path is a longer alternative, not a loop; the harm is that it may get used when the direct path fails."
  - text: "BGP refuses to start while a valley exists"
    why: "BGP happily learns it; only the loop check (shared spine ASN) or an export policy keeps it out."
```

## The overlay: layer 2 over layer 3

Routing solved the fabric's problems, but servers still need layer 2 neighbors: a virtual machine
that moves from rack 1 to rack 7 must keep its address, and some clusters expect to share one
subnet. So the fabric carries virtual layer 2 networks on top of the routed one: the **overlay**.

The move is the hard case. A virtual machine can move while it's running, but if its address changed,
its open connections would break. In a routed fabric the address belongs to the rack
([RFC 7364 §3.2](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.2)). The overlay separates two questions: *who* you are is the
inner address, and *where* you are is the outer one. It also keeps **tenants** apart, the customers who share
the fabric, so two of them can use the same private addresses without ever noticing each other.

The leaf takes the server's Ethernet frame and wraps it in a User Datagram Protocol (UDP) packet
addressed from its own loopback to the far leaf's loopback. The spines see an ordinary Internet Protocol (IP)
packet and route it. The far leaf unwraps it and delivers the original frame. It's like sending a letter
inside a courier's envelope: the courier reads only the outer address.

That keeps the spines simple. They need routes to the leaves, and nothing about the servers and
tenants behind them. The cost is paid at the edge: every packet grows, the leaves do more work, and
when something fails there are two networks to check instead of one. A good habit is to test the
underlay first, loopback to loopback, before suspecting the overlay.

```show
title: A frame rides in a UDP envelope across the routed fabric
text: h1 and h2 share a virtual layer 2 network, but leaf1 and leaf2 are routed apart.
simplifies: One frame, no ARP and no control plane; the outer header is shown as a label.
stage:
  nodes:
    spine1: [500, 40]
    leaf1: [250, 200]
    leaf2: [750, 200]
    h1: {at: [250, 360], kind: host}
    h2: {at: [750, 360], kind: host}
  links: [leaf1-spine1, leaf2-spine1, h1-leaf1, h2-leaf2]
simulate:
  - caption: h1 sends an ordinary Ethernet frame with destination MAC h2. It has no idea a router sits in between.
    send: [{from: h1, to: leaf1, label: "frame · dst MAC h2", color: "#e8590c"}]
  - caption: leaf1 wraps the whole frame in a new IP and UDP header, source address its loopback 10.255.0.11, destination address leaf2's loopback 10.255.0.12, and routes it.
    send: [{from: leaf1, to: spine1, label: "IP 10.255.0.11→.12 · UDP", color: "#1c7ed6"}]
    ports: {leaf1:h1: {text: wrap, tone: info}}
  - caption: spine1 reads only the outer destination address and routes it like any IP packet. The frame inside is invisible cargo.
    send: [{from: spine1, to: leaf2, label: "IP 10.255.0.11→.12 · UDP", color: "#1c7ed6"}]
  - caption: leaf2 sees the packet is addressed to its own loopback, strips the envelope, and delivers the original frame out its egress interface facing h2.
    send: [{from: leaf2, to: h2, label: "frame · dst MAC h2", color: "#e8590c"}]
    ports: {leaf2:h2: {text: unwrap, tone: info}}
```

## VXLAN: the envelope

The wrapping is **Virtual Extensible LAN (VXLAN)**. A switch that wraps and unwraps is a **VXLAN
Tunnel Endpoint (VTEP)**, here each leaf, named by its loopback address. Each virtual network has a
24-bit number, the **VXLAN Network Identifier (VNI)**, such as 10010 for one tenant's subnet:
room for 16 million networks, compared with 4,094 Virtual LANs (VLANs).

That number was one of the reasons for inventing it. A cloud provider with many customers, each
wanting several networks, can run out of VLANs. The VXLAN specification names two more problems: links
blocked by STP, and top-of-rack switches whose address tables overflow when every server holds many
virtual machines ([RFC 7348 §3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3)).

```mermaid
block-beta
  columns 1
  a["outer Ethernet · to spine"]
  b["outer IP · 10.255.0.11 → 10.255.0.12"]
  c["UDP · port 4789"]
  d["VXLAN · VNI 10010"]
  e["original frame · h1 → h2"]
```

The envelope adds 50 bytes, so the fabric's links need a Maximum Transmission Unit (MTU) a little
larger than the servers', for example 9,000-byte jumbo frames. A VTEP must not fragment a VXLAN packet
([RFC 7348 §4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3)), so a link left at the ordinary size gives an odd symptom:
small packets such as a ping get through, and large transfers hang.

| Header | Bytes | What it carries |
|---|---|---|
| Outer Ethernet | 14 (18 with a VLAN tag) | the next hop's Media Access Control (MAC) address, rewritten on every routed hop |
| Outer IPv4 | 20 | source address the sending VTEP, destination address the receiving VTEP |
| UDP | 8 | destination port 4789; source port a hash of the inner frame |
| VXLAN | 8 | a flags byte (bit `I` = "VNI is valid"), the 24-bit VNI, and reserved bits |
| **Total** | **50** | added in front of the original frame (the original frame's own Ethernet header rides inside) |

The UDP source port is the clever part. The leaf hashes the inner frame's addresses and ports into
it, so two different conversations inside one tunnel get different outer source ports. The spines,
which hash on the outer 5-tuple, then spread them across different paths. Without that, every
packet between two leaves would look like one flow and land on one spine (RFC 7348 §5).

<details class="deeper"><summary>Going deeper: the MTU arithmetic, exactly</summary>

MTU counts the IP packet, not the Ethernet frame. A server with a 1,500-byte MTU sends a 1,500-byte
IP packet inside a 1,514-byte frame (14 bytes of Ethernet header; the 4-byte checksum at the end is
never counted). VXLAN carries that whole frame, so the outer IP packet is
20 + 8 + 8 + 1,514 = 1,550 bytes. The underlay links need an IP MTU of at least 1,550 (1,554 if the
servers send VLAN-tagged frames, 1,570 for an IPv6 underlay with its 40-byte header).

RFC 7348 §4.3 says VTEPs must not fragment VXLAN packets, and a receiving VTEP may silently discard
fragments that routers in between created. Too-small an underlay MTU therefore doesn't slow things
down; it silently drops every big frame. The classic symptom: ping works, a Secure Shell (SSH)
login works, and then a file copy or a web page hangs, because only the small packets get through.

</details>

```show
title: VTEPs, a VNI, and the 50 extra bytes
text: The same hop as before, now with VXLAN's names on it.
simplifies: One VNI and one frame; the outer Ethernet header changes on every routed hop but is not shown.
stage:
  nodes:
    spine1: [500, 40]
    leaf1: {at: [250, 200], label: VTEP 10.255.0.11}
    leaf2: {at: [750, 200], label: VTEP 10.255.0.12}
    h1: {at: [250, 360], kind: host}
    h2: {at: [750, 360], kind: host}
  links: [leaf1-spine1, leaf2-spine1, h1-leaf1, h2-leaf2]
simulate:
  - caption: h1 sends a full-size 1,500-byte IP packet (a 1,514-byte frame). leaf1, a VXLAN Tunnel Endpoint (VTEP), looks up h1's port, finds it belongs to VNI 10010, and adds 50 bytes of headers, outer Ethernet, IP, UDP port 4789 and VXLAN with VNI 10010.
    send: [{from: h1, to: leaf1, label: "1514 B frame", color: "#e8590c"}]
  - caption: The outer IP packet is now 1,550 bytes. A fabric link with a 1,500-byte MTU would drop it, so the underlay links run jumbo frames.
    send: [{path: [leaf1, spine1, leaf2], label: "1550 B · VNI 10010", color: "#1c7ed6"}]
    ports: {spine1:leaf1: {text: MTU 9000, tone: ok}, spine1:leaf2: {text: MTU 9000, tone: ok}}
  - caption: leaf2, the far VTEP, reads VNI 10010, knows which virtual network the frame belongs to, and delivers it.
    send: [{from: leaf2, to: h2, label: "1514 B frame", color: "#e8590c"}]
```

```quiz
question: "A spine forwards a VXLAN packet between leaf1 and leaf2. What does it use to decide where it goes?"
choices:
  - text: "The outer destination IP address, leaf2's loopback"
    correct: true
    why: "To a spine, VXLAN is just UDP inside IP; it routes on the outer header and never opens the frame."
  - text: "The VNI, which tells it the tenant's network"
    why: "Only VTEPs (the leaves) read the VNI; the spine does not look past the outer IP header."
  - text: "h2's MAC address in the inner frame"
    why: "The inner frame is cargo to the spine; only leaf2 reads its MAC addresses after unwrapping."
```

```quiz
question: "Servers send 1,500-byte IP packets and a fabric link has a 1,500-byte MTU. What happens to h1's full-size packets?"
choices:
  - text: "After VXLAN adds 50 bytes they no longer fit, so they are dropped"
    correct: true
    why: "The encapsulated packet is about 1,550 bytes, larger than the link MTU; that's why fabrics use jumbo frames."
  - text: "They pass, because the VXLAN header replaces the original Ethernet header"
    why: "VXLAN keeps the whole original frame inside and adds its own headers around it."
  - text: "The spine strips the VXLAN header to make them fit"
    why: "Spines never touch the VXLAN header; only the VTEPs add and remove it."
```

## EVPN: telling VTEPs who is where

VXLAN is only the envelope. A leaf still has to know which VTEP each MAC address lives behind.
Early VXLAN learned it the way a switch does: it flooded unknown frames to every VTEP and watched
the replies. That floods the whole fabric.

In flood-and-learn VXLAN (RFC 7348's original model), the VTEPs join an underlay multicast group
per VNI. They flood unknown frames to it, and learn "MAC X is behind VTEP Y" from the outer source
address of what comes back. It works, but at three costs. It needs multicast routing in the
underlay. It learns only after traffic has been flooded. And anyone who can send a VXLAN packet can
teach a VTEP a false location ([RFC 7348 §7](https://www.rfc-editor.org/rfc/rfc7348.html#section-7)).

**Ethernet Virtual Private Network (EVPN)** is the address book. It replaces flood-and-learn with a
control plane: the leaves tell each other, in BGP, who is where. When
leaf1 learns h1's MAC on a port, it advertises it in BGP: "MAC `aa:c1:ab:00:00:01`, IP
`192.168.10.10`, VNI 10010, behind VTEP `10.255.0.11`". Every other leaf installs it before any
traffic arrives.

EVPN wasn't invented for VXLAN: it grew out of a service that joins a customer's sites over Ethernet
(the Introduction tells that story).

The gain is that a MAC address is known before it's needed, and can be filtered by policy like any
other route. The cost is a real routing protocol to run and understand.

The overlay sessions usually run as Internal BGP (iBGP), with the spines as
**Route Reflectors (RRs)**, so each leaf peers with two spines rather than every other leaf.

```show
title: EVPN advertises a MAC before any traffic needs it
text: The spines are route reflectors for the overlay sessions.
simplifies: One MAC route, reflected by spine1 only; spine2 does the same in parallel.
stage:
  nodes:
    spine1: {at: [500, 40], label: route reflector}
    leaf1: {at: [250, 200], label: VTEP 10.255.0.11}
    leaf2: {at: [750, 200], label: VTEP 10.255.0.12}
    h1: {at: [250, 360], kind: host}
    h2: {at: [750, 360], kind: host}
  links: [leaf1-spine1, leaf2-spine1, h1-leaf1, h2-leaf2]
tables:
  "leaf2: MAC table, VNI 10010":
    columns: [MAC, learned, next hop]
    rows:
      - ["h2's MAC", local port, "-"]
simulate:
  - caption: h1 sends any frame, perhaps a gratuitous ARP. leaf1 learns h1's MAC on its port, as any switch does.
    send: [{from: h1, to: leaf1, label: "src MAC aa:c1:ab:00:00:01", color: "#e8590c"}]
    ports: {leaf1:h1: {text: learned, tone: ok}}
  - caption: leaf1 advertises it in an iBGP UPDATE, a type 2 route, MAC aa:c1:ab:00:00:01, IP 192.168.10.10, VNI 10010, behind VTEP 10.255.0.11.
    send: [{from: leaf1, to: spine1, label: "type 2 · h1 MAC", color: "#1c7ed6"}]
  - caption: spine1, a route reflector, passes it on unchanged to every other leaf. leaf1 needed only two sessions, not one per leaf.
    send: [{from: spine1, to: leaf2, label: "type 2 · h1 MAC", color: "#1c7ed6"}]
  - caption: leaf2 installs h1's MAC with next hop VTEP 10.255.0.11. When h2 later sends to h1, leaf2 already knows where to tunnel it, with no flooding.
    tables: {"leaf2: MAC table, VNI 10010": {set: [["aa:c1:ab:00:00:01", EVPN type 2, "10.255.0.11"]]}}
```

```quiz
question: "With EVPN, how does leaf2 learn that h1's MAC is behind leaf1?"
choices:
  - text: "leaf1 advertises it in a BGP type 2 route, reflected by the spines"
    correct: true
    why: "EVPN is a control plane: the MAC is announced in BGP before any traffic for it arrives."
  - text: "leaf2 floods a frame to every VTEP and watches which one replies"
    why: "That is the old flood-and-learn behavior EVPN replaces."
  - text: "The spines learn it from the VXLAN packets they forward"
    why: "Spines never open the VXLAN payload, so they can't learn inner MACs; they only reflect leaf1's BGP route."
```

## EVPN route types

A leaf has several kinds of news for the others: which machines it has, which floods it wants, which
subnets it can reach, and which servers it shares with another leaf. EVPN gives each kind its own
numbered route type. The module uses five:

| Type | Name | What it says |
|---|---|---|
| 1 | Ethernet auto-discovery | "I'm attached to this Ethernet Segment" (multihoming) |
| 2 | MAC/IP advertisement | "this MAC, and maybe its IP, is behind me" |
| 3 | Inclusive Multicast Ethernet Tag (IMET) | "send me this VNI's flooded traffic" |
| 4 | Ethernet Segment | "I'm a candidate forwarder for this segment" (multihoming) |
| 5 | IP prefix | "this subnet is reachable through me" |

Some traffic still has to be flooded: Broadcast, Unknown Unicast, and Multicast (BUM) traffic, such
as an Address Resolution Protocol (ARP) request. Type 3 routes tell each leaf which VTEPs belong to a
VNI, and the sending leaf sends one copy to each: **ingress replication**, with no multicast needed
in the underlay. The trade-off is easy to count: with fifty leaves in a VNI, one broadcast becomes
forty-nine copies on the sending leaf's uplinks.

```show
title: Type 3 routes build the flood list; ingress replication uses it
text: Three leaves serve VNI 10010; h1 sends an ARP broadcast.
simplifies: Spines shown as one route reflector; the type 3 routes travel through it but are drawn as one step.
stage:
  nodes:
    spine1: [500, 40]
    leaf1: [200, 200]
    leaf2: [500, 200]
    leaf3: [800, 200]
    h1: {at: [200, 360], kind: host}
  links: [leaf1-spine1, leaf2-spine1, leaf3-spine1, h1-leaf1]
tables:
  "leaf1: flood list, VNI 10010":
    columns: [VTEP, learned by]
    rows: []
simulate:
  - caption: Each leaf in VNI 10010 advertises a type 3 IMET route, "send me this VNI's flooded traffic".
    send:
      - {from: leaf2, to: spine1, label: "type 3 · VNI 10010", color: "#1c7ed6"}
      - {from: leaf3, to: spine1, label: "type 3 · VNI 10010", color: "#1c7ed6"}
  - caption: The route reflector passes them to leaf1, which builds its flood list for the VNI.
    send: [{from: spine1, to: leaf1, label: "2 × type 3", color: "#1c7ed6"}]
    tables: {"leaf1: flood list, VNI 10010": {set: [["10.255.0.12", type 3], ["10.255.0.13", type 3]]}}
  - caption: h1 sends an ARP request, a broadcast. leaf1 makes one unicast VXLAN copy for each VTEP on the list. That is ingress replication, and the underlay needs no multicast.
    send:
      - {from: h1, to: leaf1, label: "ARP · broadcast", color: "#e8590c"}
      - {path: [leaf1, spine1, leaf2], label: "copy · dst .12", color: "#e8590c", at: 0.7}
      - {path: [leaf1, spine1, leaf3], label: "copy · dst .13", color: "#e8590c", at: 0.9}
```

EVPN borrows its bookkeeping from a Layer 3 Virtual Private Network (L3VPN), the BGP service that
keeps many customers' routes apart on one provider network. Each virtual network is a
**MAC-VRF**: a per-tenant MAC table, named after Virtual Routing and Forwarding (VRF) tables. Two
values go with it. A Route Distinguisher (RD) keeps its routes unique, and a Route Target (RT)
decides which leaves import them.

- The **RD** is an 8-byte value glued in front of each route, such as `10.255.0.11:100`. Two leaves
  can then advertise the same MAC in different tenants, or the same tenant, without BGP treating
  them as one route and keeping only the best.
- The **RT** is a BGP extended community, such as `target:65000:10010`. A leaf imports a route into
  a MAC-VRF only if the route carries an RT that MAC-VRF is configured to import. That's what keeps
  tenant A's MACs out of tenant B's table.

<details class="deeper"><summary>Going deeper: what an EVPN route carries</summary>

EVPN routes travel in ordinary BGP UPDATEs, as a new address family: Address Family Identifier
(AFI) 25, "layer 2 VPN", Subsequent Address Family Identifier (SAFI) 70, "EVPN" (RFC 7432 §7). Every route starts with a
1-byte route type and a length, then type-specific fields. A type 2 route, for example, carries:

| Field | Size | In the example above |
|---|---|---|
| Route Distinguisher | 8 bytes | `10.255.0.11:100` |
| Ethernet Segment Identifier | 10 bytes | all zeros: h1 is single-homed |
| Ethernet Tag ID | 4 bytes | 0 (one VLAN per MAC-VRF) |
| MAC address length, MAC | 1 + 6 bytes | 48, `aa:c1:ab:00:00:01` |
| IP address length, IP | 1 + 0, 4 or 16 bytes | 32, `192.168.10.10` |
| Multiprotocol Label Switching (MPLS) Label1 | 3 bytes | the VNI, 10010 (RFC 8365 reuses the label field for the VNI) |

The VTEP address isn't in the route itself: it's the BGP next hop. The tunnel type ("this is
VXLAN") rides in a BGP Encapsulation extended community, and the RT in another.

</details>

```quiz
question: "leaf3 is removed from VNI 10010 and withdraws its type 3 route. What changes when h1 next sends an ARP broadcast?"
choices:
  - text: "leaf1 sends one copy fewer: only leaf2 gets one"
    correct: true
    why: "leaf1's flood list for the VNI is built from type 3 routes; no route means no copy."
  - text: "Nothing, leaf1 floods to every VTEP in the fabric"
    why: "Ingress replication sends only to VTEPs that asked for that VNI with a type 3 route."
  - text: "leaf1 sends the broadcast as underlay multicast instead"
    why: "Ingress replication needs no underlay multicast; leaf1 keeps making unicast copies for the VTEPs still listed."
```

## Routing between subnets: the anycast gateway

Servers in different subnets need a router. The simple answer is one central gateway, but then two
servers in the same rack and different subnets send every packet across the building and back
([RFC 9135 §1](https://www.rfc-editor.org/rfc/rfc9135.html#section-1)). So in this fabric, every leaf is that router. Each leaf that
serves subnet `192.168.10.0/24` gets the same gateway address, `192.168.10.1`, and the same gateway
MAC: an **anycast gateway**. A server's first hop is always its own leaf, and a virtual machine that
moves racks finds the same gateway already waiting.

```show
title: Every leaf answers for the same gateway
text: Subnet 192.168.10.0/24 is served on leaf1 and leaf3, both with gateway 192.168.10.1.
simplifies: A virtual machine move is shown as a second ARP on another leaf; the move itself is not simulated.
stage:
  nodes:
    spine1: [500, 40]
    leaf1: {at: [250, 200], label: gw 192.168.10.1}
    leaf3: {at: [750, 200], label: gw 192.168.10.1}
    h1: {at: [250, 360], kind: host, label: 192.168.10.10}
    vm: {at: [750, 360], kind: host, label: after the move}
  links: [leaf1-spine1, leaf3-spine1, h1-leaf1, vm-leaf3]
simulate:
  - caption: h1 needs to leave its subnet, so it ARPs for its gateway, 192.168.10.1.
    send: [{from: h1, to: leaf1, label: "ARP who-has .1", color: "#e8590c"}]
  - caption: leaf1 answers itself, with the shared gateway MAC. h1's first hop is its own leaf, never a router across the fabric.
    send: [{from: leaf1, to: h1, label: "ARP reply · gw MAC", color: "#c2255c"}]
  - caption: The same machine moves to leaf3's rack, keeping its address and its cached gateway MAC. leaf3 owns the same address and MAC, so packets for the gateway are routed right there, with nothing to relearn.
    send: [{from: vm, to: leaf3, label: "dst MAC gw MAC", color: "#e8590c"}]
    ports: {leaf3:vm: {text: same gw, tone: ok}}
```

The interface that joins a bridged network to a routing table is the **Integrated Routing and
Bridging (IRB)** interface. Each tenant's routing table is an **IP-VRF**, a VRF table for that tenant
alone.

In an everyday router, the IRB is the "VLAN interface" or Switched Virtual Interface (SVI): an
interface with an IP address that sits *in* a bridged network. Frames whose destination MAC is the
gateway MAC go up into it and get routed; all others stay in the bridge.

```quiz
question: "Why does every leaf use the same gateway MAC as well as the same gateway IP address?"
choices:
  - text: "So a machine that moves racks can keep using the gateway MAC in its ARP cache"
    correct: true
    why: "The moved machine's cached entry still matches; its new leaf owns that MAC and routes the packet locally."
  - text: "So the spines can route on the gateway MAC"
    why: "Spines route on outer IP addresses; they never see the server's gateway MAC."
  - text: "Because only one leaf at a time can answer ARP for the gateway"
    why: "Every leaf answers ARP for its own servers; that is the point of an anycast gateway."
```

## Symmetric IRB

When h1 on leaf1 sends to a server in another subnet behind leaf2, both leaves route:

1. leaf1 routes h1's packet in the tenant's IP-VRF, finds the destination behind leaf2, and sends it
   in VXLAN with a **layer 3 VNI**, one VNI per tenant, such as 50000, rather than the subnet's VNI.
2. leaf2 sees VNI 50000, routes in the same IP-VRF, and bridges the packet to the server.

The inner frame is addressed to leaf2's own MAC, the **Router's MAC (RMAC)**, which leaf2
advertises with its routes. Because both ends route, it's called **symmetric**. Neither leaf needs
every subnet of the tenant, only the ones it serves, and type 5 routes carry whole subnets, not
just single hosts.

The second lookup is the price. The alternative, routing once and bridging the rest of the way, makes
every leaf know every subnet and every host of the tenant. RFC 9135 calls the choice a trade-off
between scale, where symmetric is better, and a simple control plane, where the alternative is
([RFC 9135 §4.2](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.2)).

The layer 3 VNI also has to agree. In the usual "global" mode, a leaf whose layer 3 VNI differs from the one in a received route must not use that route (RFC 9135 §5.4), so routed traffic to and from other leaves fails while traffic within a subnet, which uses the subnet's own VNI, keeps working there.

<details class="deeper"><summary>Going deeper: symmetric versus asymmetric IRB</summary>

In **asymmetric IRB**, leaf1 routes h1's packet straight into h2's subnet and sends it in *that
subnet's* layer 2 VNI; leaf2 only bridges it. Each direction is routed once, on the ingress leaf,
hence "asymmetric". It's simpler: no L3 VNI, no RMAC. But every leaf must carry every subnet of
the tenant, every IRB interface, and an ARP entry for every host in the tenant. So its tables grow
with the whole tenant rather than with what the leaf serves (RFC 9135 §4 compares the two).

**Symmetric IRB** (RFC 9135 §4) routes on both leaves. Each leaf needs only its own subnets, plus
host routes and prefixes learned in BGP. The cost is a second lookup at the egress leaf and a
per-tenant L3 VNI that, in global mode, must match on every leaf (RFC 9135 §5.4). Both SR Linux and FRR in this module use
symmetric IRB.

</details>

```show
title: Symmetric IRB, routed at both ends
text: h1 (192.168.10.10) sends to h2 (192.168.20.20), a different subnet behind leaf2.
simplifies: One packet; the EVPN routes that taught leaf1 about h2 and leaf2's RMAC are assumed already learned.
stage:
  nodes:
    spine1: [500, 40]
    leaf1: [250, 200]
    leaf2: [750, 200]
    h1: {at: [250, 360], kind: host, label: 192.168.10.10}
    h2: {at: [750, 360], kind: host, label: 192.168.20.20}
  links: [leaf1-spine1, leaf2-spine1, h1-leaf1, h2-leaf2]
simulate:
  - caption: h1 sends the packet with destination IP 192.168.20.20 and destination MAC the anycast gateway MAC, its own leaf.
    send: [{from: h1, to: leaf1, label: "dst 192.168.20.20 · gw MAC", color: "#e8590c"}]
  - caption: leaf1 routes in the tenant's IP-VRF, finds 192.168.20.20 behind VTEP 10.255.0.12, rewrites the inner destination MAC to leaf2's RMAC and sends it in L3 VNI 50000.
    send: [{path: [leaf1, spine1, leaf2], label: "VNI 50000 · RMAC leaf2", color: "#1c7ed6"}]
    ports: {leaf1:h1: {text: routed, tone: info}}
  - caption: leaf2 sees VNI 50000, the tenant's layer 3 VNI, routes again in the same IP-VRF and bridges the packet out its egress interface in h2's subnet.
    send: [{from: leaf2, to: h2, label: "dst 192.168.20.20", color: "#e8590c"}]
    ports: {leaf2:h2: {text: routed, tone: info}}
```

```mermaid
flowchart TD
  H1["h1 · 192.168.10.10"] --> L1["leaf1 routes in IP-VRF<br/>VNI 50000 · RMAC of leaf2"]
  L1 --> SP["spine routes the outer packet"]
  SP --> L2["leaf2 routes in IP-VRF<br/>bridges to the server"]
  L2 --> H2["server · 192.168.20.20"]
```

```quiz
question: "In symmetric IRB, which VNI does leaf1 put on h1's packet for 192.168.20.20 behind leaf2?"
choices:
  - text: "The tenant's layer 3 VNI, 50000"
    correct: true
    why: "Routed traffic between leaves rides the per-tenant L3 VNI, so leaf2 knows which IP-VRF to route it in."
  - text: "VNI 10010, h1's own subnet"
    why: "That's a layer 2 VNI for bridging within one subnet; routed packets use the tenant's L3 VNI."
  - text: "The VNI of h2's subnet, so leaf2 can bridge it straight away"
    why: "That would be asymmetric IRB, which needs every leaf to hold every subnet; symmetric IRB routes again on leaf2."
```

## Multihoming: one server, two leaves

A server usually plugs into two leaves, so a leaf failure doesn't cut it off. The server bonds its
two links into one Link Aggregation Group (LAG). The two leaves must look like one switch to it, a
**Multi-Chassis Link Aggregation Group (MC-LAG)**, and EVPN does that without the cable between the
leaves that older designs needed.

Those older designs weren't standardized. Most stopped at two switches, which had to keep each other's
state in step, one more thing that could fail ([RFC 7938 §4.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-4.1)). EVPN was
required to use both links *without* a dedicated link between the leaves
([RFC 7209 §4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3)). Its leaves coordinate through BGP routes instead. That moves
the work from a cable into the protocol, which is why this section has so many new words.

The links to one server are an **Ethernet Segment (ES)**, named by a 10-byte **Ethernet Segment
Identifier (ESI)**, such as `00:11:11:11:11:11:11:11:11:01`, configured the same on both leaves. In
**all-active** mode both leaves forward the server's traffic. That makes full use of the links, and it
raises four problems, each with its own answer:

- **Designated Forwarder (DF):** only one leaf may send flooded traffic down to the server, or it
  would get every broadcast twice. The leaves elect it, using type 4 routes.
- **Aliasing:** a remote leaf learns h1's MAC from leaf1 only, but the type 1 routes say leaf2 is on
  the same segment, so it shares traffic across both.
- **Mass withdraw:** when leaf1 loses the segment, one type 1 withdrawal moves every MAC behind it
  to leaf2 at once, rather than one route per MAC.
- **Split horizon:** a broadcast that h1 sends up to leaf2 is flooded to leaf1 too, which would send
  it straight back down to h1. leaf1 recognizes that it came from a leaf on the same segment and
  doesn't send it out that segment.

<details class="deeper"><summary>Going deeper: how the leaves elect the Designated Forwarder</summary>

The default election (RFC 7432 §8.5) is simple modulo arithmetic, so every leaf reaches the same
answer without talking further. Each leaf on the segment advertises a type 4 route; each collects
the list of their VTEP addresses, sorts it from lowest to highest and numbers it from 0. For VLAN
(or VNI) *V*, the DF is the leaf at position *V mod N*, where *N* is the number of leaves. With two
leaves, even VLANs go to the lower address and odd ones to the higher, which spreads the load.

When a leaf brings up the segment and advertises its own type 4 route, it waits 3 seconds by default
(the DF wait timer) before it elects, so that the other candidates' routes have time to arrive. After
that first election, a new or withdrawn type 4 route triggers a new one without the wait
([RFC 8584 §2.1](https://www.rfc-editor.org/rfc/rfc8584.html#section-2.1)).

The modulo rule has weak spots. If the VLAN numbers are all even, one leaf of two gets them all. And
when one leaf goes away, VLANs it never served can change hands too
([RFC 8584 §1.3.1](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.3.1)). RFC 8584
adds a better algorithm, Highest Random Weight, which moves fewer VLANs when a leaf joins or
leaves, and RFC 9785 adds a preference-based one an operator can steer.

There are two kinds of type 1 route. The **per-Ethernet-Segment** one (one per segment) is what mass
withdraw removes. The **per-EVI** one (one per segment and EVPN instance) is what aliasing uses, so
a remote leaf knows which tenants' traffic it can send to each leaf on the segment.

</details>

```show
title: One server on two leaves, DF, aliasing and mass withdraw
text: h1 is dual-homed to leaf1 and leaf2 on one Ethernet Segment (ES); h3 sits behind leaf3.
simplifies: The spines are left out and EVPN routes are drawn leaf to leaf, as the route reflectors pass them on unchanged.
stage:
  nodes:
    leaf1: [200, 60]
    leaf2: [500, 60]
    leaf3: [800, 60]
    h1: {at: [350, 260], kind: host, label: ESI ...:01}
    h3: {at: [800, 260], kind: host}
  links: [leaf1-leaf2, leaf2-leaf3, h1-leaf1, h1-leaf2, h3-leaf3]
tables:
  "leaf3: next hops for h1's MAC":
    columns: [VTEP, because]
    rows: []
simulate:
  - caption: Both leaves send a type 4 route for the segment. Each sees the same candidate list and runs the same election, leaf1 becomes the Designated Forwarder (DF).
    send: [{from: leaf2, to: leaf1, label: "type 4 · ESI ...:01", color: "#1c7ed6"}]
    ports: {leaf1:h1: {text: DF, tone: ok}, leaf2:h1: {text: non-DF, tone: muted}}
  - caption: h3 sends a broadcast. leaf3 replicates it to both leaves; leaf1, the DF, delivers it to h1, and leaf2 drops its copy, so h1 gets it once.
    send:
      - {path: [leaf3, leaf2, leaf1, h1], label: "BUM copy", color: "#e8590c"}
      - {path: [leaf3, leaf2, h1], label: "BUM copy", color: "#e8590c", drop: "not the DF"}
  - caption: leaf3 learned h1's MAC from leaf1 alone, but both leaves sent type 1 routes for the segment. Aliasing lets leaf3 share h1's traffic across both.
    tables: {"leaf3: next hops for h1's MAC": {set: [[leaf1, type 2], [leaf2, "type 1 (aliasing)"]]}}
  - caption: leaf1 loses its link to h1. One type 1 withdrawal moves every MAC on that segment off leaf1 at once, mass withdraw.
    links: {h1:leaf1: down}
    send: [{path: [leaf1, leaf2, leaf3], label: "withdraw type 1", color: "#c92a2a"}]
    tables: {"leaf3: next hops for h1's MAC": {del: [leaf1]}}
    ports: {leaf1:h1: null, leaf2:h1: {text: DF, tone: ok}}
```

```quiz
question: "h1 is dual-homed to leaf1 (the DF) and leaf2. A broadcast arrives at both leaves. What does leaf2 do with its copy?"
choices:
  - text: "Drops it, because it isn't the Designated Forwarder for that segment"
    correct: true
    why: "Only the DF sends flooded traffic down the segment, so the server sees each broadcast once."
  - text: "Sends it too, and h1's bond removes the duplicate"
    why: "A LAG doesn't deduplicate; h1 would receive every broadcast twice. That's why one DF is elected."
  - text: "Sends it back to leaf3"
    why: "Returning flooded traffic into the fabric would loop it; the non-DF simply doesn't forward it to the segment."
```

## The border leaf

Traffic for the outside world leaves through a **border leaf**: a leaf whose neighbors are routers,
not servers. It hands each tenant's IP-VRF to an external router over its own link and BGP session,
called **VRF-lite**. It re-advertises the routes it learns from outside into the fabric as type 5
routes, and often gives the tenant just a default route, `0.0.0.0/0`, so the leaves need no Internet
table.

VRF-lite is the plain way to keep tenants apart outside the fabric: no labels and no tunnels, just
one interface (usually one VLAN subinterface on a shared cable) and one BGP session per VRF. Ten
tenants means ten VLANs and ten sessions to the same external router. It's simple and widely supported (RFC 4364 §10 says it "just works"); the cost is that the configuration grows with every tenant.

A default route has a catch of its own. It says "send me anything", so a border leaf that has lost its
outside links but keeps advertising it attracts traffic it can only drop. RFC 7938 therefore prefers
passing on the default route learned from outside to creating one on the border with complicated
conditions ([RFC 7938 §5.2.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.4)). A learned route disappears with its session.

```show
title: The border leaf brings the outside world in as one route
text: The border leaf peers with an external router per tenant VRF.
simplifies: One tenant, one prefix, and the route reflector between the leaves drawn as spine1.
stage:
  nodes:
    ext: {at: [800, 40], label: external router}
    border: {at: [800, 220], label: border leaf}
    spine1: [500, 220]
    leaf1: [200, 220]
    h1: {at: [200, 380], kind: host}
  links: [ext-border, border-spine1, spine1-leaf1, h1-leaf1]
tables:
  "leaf1: tenant IP-VRF":
    columns: [prefix, next hop]
    rows:
      - [192.168.10.0/24, local]
simulate:
  - caption: The external router advertises a default route over its eBGP session in the tenant's VRF, VRF-lite, one link and session per tenant.
    send: [{from: ext, to: border, label: "eBGP · 0.0.0.0/0", color: "#1c7ed6"}]
  - caption: The border leaf re-advertises it into the fabric as an EVPN type 5 route, with itself as the VTEP.
    send: [{path: [border, spine1, leaf1], label: "type 5 · 0.0.0.0/0", color: "#1c7ed6"}]
    tables: {"leaf1: tenant IP-VRF": {set: [[0.0.0.0/0, border VTEP]]}}
  - caption: h1 sends to an Internet address. leaf1 matches only the default, tunnels it to the border leaf, which routes it out to the external router.
    send: [{path: [h1, leaf1, spine1, border, ext], label: "dst 8.8.8.8", color: "#e8590c"}]
```

```quiz
question: "Why does the border leaf often give the tenant just `0.0.0.0/0` rather than the full Internet table?"
choices:
  - text: "So ordinary leaves need one route for everything outside, not hundreds of thousands"
    correct: true
    why: "Every external destination is reached the same way, through the border leaf, so one default route says it all."
  - text: "Because EVPN type 5 routes can only carry a default route"
    why: "Type 5 carries any IP prefix; sending only the default is a design choice to keep leaf tables small."
  - text: "Because VRF-lite can't carry more than one route"
    why: "A VRF-lite BGP session can carry any number of routes; the default is chosen for simplicity."
```

## Seen in a running lab

In `dc-border-leaf-default-route-injection`, `border1` runs a VRF-lite BGP session inside
`tenant-a` to the external router `wan1`, which sends it a default route:

```text
A:border1# show network-instance tenant-a protocols bgp neighbor
...
|       Net-Inst       |              Peer              |        Group         | Flags  |  Peer-AS   |      State       |      Uptime      |    AFI/SAFI    |         [Rx/Active/Tx]         |
...
| tenant-a             | 10.0.100.1                     | external             | S      | 65200      | established      | 0d:0h:1m:17s     | ipv4-unicast   | [3/2/1]                        |
...
```

The session lives in the tenant's own network instance, not in `default`: that is VRF-lite.
`border1` re-advertises what it learns into the fabric as type 5 routes, and on `leaf1` they arrive
in `tenant-a` (trimmed to the external routes):

```text
A:leaf1# show network-instance tenant-a route-table ipv4-unicast summary
...
| 0.0.0.0/0                  | 0     | bgp-evpn   | bgp_evpn_mgr         | True     | tenant-a | 0       | 170        | 10.255.0.12/32  |                 |                 |                 |
|                            |       |            |                      |          |          |         |            | (indirect/vxlan |                 |                 |                 |
|                            |       |            |                      |          |          |         |            | )               |                 |                 |                 |
...
| 203.0.113.0/24             | 0     | bgp-evpn   | bgp_evpn_mgr         | True     | tenant-a | 0       | 170        | 10.255.0.12/32  |                 |                 |                 |
|                            |       |            |                      |          |          |         |            | (indirect/vxlan |                 |                 |                 |
|                            |       |            |                      |          |          |         |            | )               |                 |                 |                 |
...
A:leaf1# show network-instance default protocols bgp routes evpn route-type summary
...
0 MAC-IP Advertisement routes 0 used, 0 valid, 0 stale
...
6 IP Prefix routes 3 used, 6 valid, 0 stale
...
```

Both routes are of type `bgp-evpn` and point at `border1`'s VTEP address `10.255.0.12` through a
VXLAN tunnel (`indirect/vxlan`). `leaf1` knows nothing about the outside except what `border1`
sends it: here the default route and the one external subnet, with no Internet table. The
summary counts every IP Prefix route (type 5) `leaf1` holds: these two, and one more that the
route table above trims. Each arrives twice, once through each spine, and one copy is used. Hence
6 valid and 3 used.

## Summary

- In a leaf-spine fabric every leaf connects to every spine, so any two racks are three switches apart.
  Many small switches do the work of a few huge ones, and losing a spine costs only its share of the
  capacity.
- The links between switches are routed, so nothing is blocked. ECMP hashes each flow onto one of the
  equal paths, which keeps its packets in order while different flows use every spine.
- Some very large fabrics run eBGP between every leaf and spine. When the spines have different ASNs,
  they need multipath relax for ECMP and an export policy on the leaves to stop valley routes.
- A link that goes down is noticed at once. A silent failure needs BFD, or it lasts until BGP's hold
  timer runs out.
- The overlay carries virtual networks across the routed underlay. A leaf wraps each frame in VXLAN,
  addressed from loopback to loopback, and the spines read only the outer header. Test the underlay
  first when something fails.
- VXLAN adds 50 bytes, so the fabric's links need a larger MTU than the servers' links.
- EVPN tells the leaves in BGP which addresses are behind which VTEP. Type 2 carries a MAC address and
  maybe its IP address, type 3 asks for flooded traffic, type 5 carries a subnet, and types 1 and 4
  serve multihoming.
- Every leaf is the gateway for its own servers. In symmetric IRB both leaves route, over one layer 3
  VNI per tenant, and a border leaf connects the tenant to the outside.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Leaf and spine | The two rows of a Clos fabric: leaves connect the servers, spines connect every leaf | Leaf and spine |
| Equal-Cost Multi-Path (ECMP) | Using several paths of the same length at once, with each flow hashed onto one of them | A routed underlay with ECMP |
| Underlay | The routed layer whose only job is to move packets between switch loopbacks | A routed underlay with ECMP |
| Multipath relax | Lets paths of the same length share traffic even when they come from different neighboring ASes | Multipath relax, valley routes and fast failure detection |
| Valley route | A path that dips down through a leaf and climbs back up to a spine | Multipath relax, valley routes and fast failure detection |
| Overlay | The virtual layer 2 networks carried on top of the routed one | The overlay: layer 2 over layer 3 |
| VXLAN Tunnel Endpoint (VTEP) | A switch that wraps and unwraps frames, here each leaf, named by its loopback address | VXLAN: the envelope |
| VXLAN Network Identifier (VNI) | The 24-bit number of a virtual network | VXLAN: the envelope |
| Ethernet Virtual Private Network (EVPN) | The control plane in which leaves tell each other, in BGP, who is where | EVPN: telling VTEPs who is where |
| Anycast gateway | The same gateway address and MAC on every leaf that serves the subnet | Routing between subnets: the anycast gateway |
| Symmetric IRB | Both leaves route, and the packet crosses the fabric in the tenant's layer 3 VNI | Symmetric IRB |
| Ethernet Segment (ES) | The links from two leaves to one server, named by a 10-byte identifier | Multihoming: one server, two leaves |

## Check your understanding

1. A fabric has 4 spines and 20 leaves. How many paths does leaf1 have to leaf9, and how many switches
   does a packet cross?

   <details class="deeper"><summary>Answer</summary>

   Four equal-cost paths, one through each spine, and three switches on each: leaf1, a spine,
   leaf9.

   </details>

2. The spines are AS 65001 and AS 65002. Why doesn't leaf1 use both paths to leaf2 until multipath
   relax is on?

   <details class="deeper"><summary>Answer</summary>

   Under the strict rule, BGP only load-shares across eBGP paths from the same neighboring AS, and
   these start with different spine ASNs. Relaxing the rule accepts any paths of the same length.

   </details>

3. What does a spine see when it forwards a VXLAN packet from leaf1 to leaf2?

   <details class="deeper"><summary>Answer</summary>

   An ordinary IP packet from `10.255.0.11` to `10.255.0.12`, UDP port 4789. It routes on the outer
   addresses and never looks at the frame inside.

   </details>

4. h1 sends an ARP broadcast. Which EVPN route type told leaf1 where to send copies?

   <details class="deeper"><summary>Answer</summary>

   Type 3, IMET: each leaf in that VNI advertised one, so leaf1 knows the VTEPs to replicate to.

   </details>

5. A server is dual-homed to leaf1 and leaf2. Which leaf sends it a broadcast from elsewhere in the
   fabric?

   <details class="deeper"><summary>Answer</summary>

   Only the Designated Forwarder for that Ethernet Segment, elected with type 4 routes.

   </details>

## Where you'll see this

- `dc-leaf-spine-underlay-ebgp-underlay`: the Clos fabric and its eBGP underlay.
- `dc-leaf-spine-underlay-ecmp-multipath-relax`: ECMP and multipath relax.
- `dc-leaf-spine-underlay-valley-routes`: valley routes and ASN design.
- `dc-leaf-spine-underlay-fast-failover`: BFD and failover.
- `dc-evpn-vxlan-l2-evpn-overlay`, `dc-evpn-vxlan-l2-vxlan-mac-vrf`: the overlay, VTEPs, VNIs and the MAC-VRF.
- `dc-evpn-vxlan-l2-route-type-3-imet`, `dc-evpn-vxlan-l2-route-type-2-forwarding`: types 3 and 2.
- `dc-evpn-irb-anycast-gateways`, `dc-evpn-irb-tenant-ip-vrf`: anycast gateways and the IP-VRF.
- `dc-evpn-irb-symmetric-irb-l3vni`, `dc-evpn-irb-route-type-5-forwarding`: symmetric IRB and type 5.
- `dc-evpn-multihoming-mc-lag-no-peer-link`, `dc-evpn-multihoming-esi-type-4-type-1`: Ethernet Segments.
- `dc-evpn-multihoming-df-election`, `dc-evpn-multihoming-aliasing-mass-withdraw`: DF, aliasing, mass withdraw.
- `dc-border-leaf-vrf-lite-handoff`, `dc-border-leaf-external-ebgp-type-5`, `dc-border-leaf-default-route-injection`: the border leaf.
- `dc-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [Clos, C., "A Study of Non-Blocking Switching Networks"](https://archive.org/details/bstj32-2-406), Bell System Technical
  Journal, volume 32, number 2, March 1953: the original three-stage design
- [Al-Fares, M., Loukissas, A., and Vahdat, A., "A Scalable, Commodity Data Center Network Architecture"](http://ccr.sigcomm.org/online/files/p63-alfares.pdf),
  SIGCOMM 2008: Clos networks of cheap Ethernet switches
- [RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2): Multipath Issues in Unicast and Multicast Next-Hop Selection, why a flow stays on one path
- RFC 4271, A Border Gateway Protocol 4 (BGP-4):
  [§9.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.1) local preference,
  [§9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2) the other best-path tie-breakers,
  [§10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10) the hold and keepalive timers
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): Bidirectional Forwarding Detection (BFD);
  [§1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1) why it was needed
- [RFC 4364 §10](https://www.rfc-editor.org/rfc/rfc4364.html#section-10): BGP/MPLS IP Virtual Private Networks (VPNs), VRF-to-VRF handoff "just works"
- [RFC 5881](https://www.rfc-editor.org/rfc/rfc5881.html): BFD for IPv4 and IPv6 (Single Hop)
- RFC 7209, Requirements for Ethernet VPN (EVPN):
  [§1](https://www.rfc-editor.org/rfc/rfc7209.html#section-1) what the older service lacked,
  [§4.3](https://www.rfc-editor.org/rfc/rfc7209.html#section-4.3) no dedicated link between the leaves
- RFC 7348, Virtual eXtensible Local Area Network (VXLAN):
  [§3](https://www.rfc-editor.org/rfc/rfc7348.html#section-3) the problems it addresses,
  [§4.3](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.3) no fragmentation,
  [§5](https://www.rfc-editor.org/rfc/rfc7348.html#section-5) the header and the UDP source port,
  [§7](https://www.rfc-editor.org/rfc/rfc7348.html#section-7) security considerations
- [RFC 7364 §3.2](https://www.rfc-editor.org/rfc/rfc7364.html#section-3.2): Problem Statement: Overlays for Network Virtualization, moving virtual machines
- RFC 7432, BGP MPLS-Based Ethernet VPN:
  [§7](https://www.rfc-editor.org/rfc/rfc7432.html#section-7) the route format,
  [§8.5](https://www.rfc-editor.org/rfc/rfc7432.html#section-8.5) the Designated Forwarder election
- [RFC 7938](https://www.rfc-editor.org/rfc/rfc7938.html): Use of BGP for Routing in Large-Scale Data Centers;
  [§2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-2.1) traffic patterns,
  [§4.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-4.1) spanning tree and multi-chassis designs,
  [§5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1) why eBGP,
  [§5.2.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.4) default routes at the border,
  [§7.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.4) how far a failure spreads;
  Abstract, data centers of over one hundred thousand servers on BGP alone (Introduction)
- [RFC 8365](https://www.rfc-editor.org/rfc/rfc8365.html): A Network Virtualization Overlay Solution Using Ethernet VPN (EVPN)
- [RFC 8584](https://www.rfc-editor.org/rfc/rfc8584.html): Framework for Ethernet VPN Designated Forwarder Election Extensibility;
  [§1.3.1](https://www.rfc-editor.org/rfc/rfc8584.html#section-1.3.1) problems with the default election,
  [§2.1](https://www.rfc-editor.org/rfc/rfc8584.html#section-2.1) the election's states and timer
- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135.html#section-4): Integrated Routing and Bridging in Ethernet VPN (EVPN);
  [§1](https://www.rfc-editor.org/rfc/rfc9135.html#section-1) the central gateway problem,
  [§4.2](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.2) choosing between the two modes,
  [§5.4](https://www.rfc-editor.org/rfc/rfc9135.html#section-5.4) global and downstream VNI modes
- [RFC 9785](https://www.rfc-editor.org/rfc/rfc9785.html): Preference-Based EVPN Designated Forwarder (DF) Election
- [Singh et al., "Jupiter Rising"](https://conferences.sigcomm.org/sigcomm/2015/pdf/papers/p183.pdf), SIGCOMM 2015: Google's move to Clos fabrics of commodity switch chips (Introduction)
- [Facebook, "Introducing data center fabric"](https://engineering.fb.com/2014/11/14/production-engineering/introducing-data-center-fabric-the-next-generation-facebook-data-center-network/), 2014: Facebook's data center fabric (Introduction)
- [Nokia EVPN Layer 2 guide](https://documentation.nokia.com/srlinux/25-10/books/vpn-services/evpn-vxlan-tunnels-layer-2.html), SR Linux 25.10: EVPN with VXLAN on SR Linux (Introduction)
- [FRR EVPN documentation](https://docs.frrouting.org/en/stable-10.4/evpn.html), FRR 10.4: the EVPN RFCs FRR implements (Introduction)
- [FRR 10.4 BGP documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html): multipath rules under Route Selection
- [SR Linux 25.10.1 BGP data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang), Nokia: multipath defaults
- [ip-nexthop(8), iproute2](https://man7.org/linux/man-pages/man8/ip-nexthop.8.html): `type resilient` nexthop groups
