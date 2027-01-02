# Clos fabrics and the eBGP underlay

## Introduction

**What the underlay is.** Before any virtual network can stretch across a data center, the switches underneath must move Internet Protocol (IP) packets between racks. They must do it quickly, predictably, and without wasted links. That routed foundation is the **underlay**.

This lesson covers four things:

- how a leaf-spine Clos topology works;
- why large data centers run External Border Gateway Protocol (eBGP) on every switch link;
- how Equal-Cost Multi-Path (ECMP) spreads flows across spines;
- what goes wrong when routing policy or timers are misconfigured.

**Where it came from.** In 1953 the expensive part of an electronic telephone exchange was the **crosspoint**, the contact that can join one incoming line to one outgoing line. The obvious exchange is a square grid with a crosspoint for every pair, so 10,000 lines need 100 million of them. Charles Clos asked how few you could use and still guarantee that an idle caller can always reach an idle line. His answer was three stages of small switches. At 36 lines it already needs fewer crosspoints than the grid (1,188 against 1,296), and at 10,000 lines it needs just under 6 million ([Clos, 1953](https://archive.org/details/bstj32-2-406)).

That's the situation data centers found themselves in fifty years later: the switch they needed was one nobody could afford to build.

**From papers to production.** In 2008 Mohammad Al-Fares, Alexander Loukissas and Amin Vahdat of the University of California, San Diego, compared the two approaches. A tree is limited by the largest switch on the market, and the largest switches cost far more per port. They drew the parallel to Clos themselves, and showed how to build the network from identical, cheap 48-port switches. By their estimate, full bandwidth for 27,648 hosts would cost about $8.64 million, against roughly $37 million for some 20,000 hosts the traditional way (the paper leaves cabling out of the traditional figure) ([Al-Fares et al., 2008](http://ccr.sigcomm.org/online/files/p63-alfares.pdf)). They built on the **fat-tree**, a special case of Clos that Charles Leiserson had described in 1985, and the name is still used for this shape.

Large operators came to the same place. In 2009 a Microsoft Research team described VL2 (their name for a "Virtual Layer 2": the illusion that each service's servers share one big Ethernet switch), a Clos network of low-cost switches, so that any server could be given to any service ([Greenberg et al., 2009](https://www.cs.princeton.edu/courses/archive/fall10/cos597B/papers/vl2-sigcomm09.pdf)). Google wrote in 2015 that it had moved to Clos fabrics of commodity switch chips because the largest switches on sale limited its network's size and cost too much ([Singh et al., 2015](https://conferences.sigcomm.org/sigcomm/2015/pdf/papers/p183.pdf)). Facebook's 2014 account adds an everyday reason: huge switches come from few vendors, need special knowledge to troubleshoot, and take a large area down with them when they fail ([Facebook, 2014](https://engineering.fb.com/2014/11/14/production-engineering/introducing-data-center-fabric-the-next-generation-facebook-data-center-network/)).

The thread through all four is the trade that the first section of this lesson describes: many plain boxes instead of a few big ones.

**From a draft to RFC 7938.** In July 2012 Petr Lapukhov of Microsoft and Ariff Premji of Arista Networks submitted a draft describing data centers of more than 100,000 servers that ran the Border Gateway Protocol (BGP) as their only routing protocol ([draft version 00](https://datatracker.ietf.org/doc/draft-lapukhov-bgp-routing-large-dc/00/)). It became Request for Comments (RFC) 7938 in August 2016, with Jon Mitchell as editor.

**Where this lesson fits.** `dc-primer` introduced the whole fabric, the routed core and the
overlay on top of it, and told how the design came about. This reading is the second lesson of the
data center module and goes deep into the routed core alone. The leaf-spine underlay labs
build it: `dc-leaf-spine-underlay-ebgp-underlay`, `dc-leaf-spine-underlay-ecmp-multipath-relax`,
`dc-leaf-spine-underlay-valley-routes` and `dc-leaf-spine-underlay-fast-failover`. After it,
`dc-reading-vxlan-evpn-l2` starts the overlay.

## Before you start

The data center primer introduces leaves, spines, ECMP and valley routes without going deep. This lesson builds on it, and on these ideas from earlier lessons:

- **Switching:** how a switch learns addresses and floods frames, and why a loop in a bridged network needs Spanning Tree Protocol.
- **IP routing:** a router looks up the destination in its table and sends the packet to a next hop. A prefix such as a /24 or a /31 says how many addresses a route covers, and a loopback is an address that belongs to the router itself.
- **Border Gateway Protocol (BGP) basics:** two neighbors open a session and advertise routes to each other. Each route lists the networks it has crossed, and each router picks a best path.

## From Spanning Tree to a Clos fabric

Traditional campus networks were built as three-tier trees: access switches plugged into distribution switches, which plugged into core switches. Ethernet frames have no Time to Live (TTL) field, so nothing stops a frame that goes round a loop. In a Layer 2 (L2) network with a physical loop, broadcasts are copied round and round until they crowd out everything else. Switches therefore ran Spanning Tree Protocol (STP) to block redundant links until a failure occurred.

That design breaks down in a modern data center. There, most traffic is **east-west** (server to server inside the building) rather than **north-south** (server to the Internet). If each access switch has two uplinks and STP blocks one, half the bandwidth you paid for sits idle. What's left funnels toward one root bridge. And a fault on one device can reach every switch in the same spanning tree.

This wasn't always a bad fit. Request for Comments (RFC) 7938 recalls that until recently most traffic entered or left the building, and a tree handled that well even with far less bandwidth at the top than at the bottom. If you needed more, you bought a bigger box for the top. Then came applications whose servers mostly talk to each other: compute clusters, large-scale data replication between clusters, virtual machines moving about. The boxes at the top could no longer be bought big enough, at any sensible price ([RFC 7938 §2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-2.1)).

The other lesson was about blast radius. Operators had repeatedly seen one wrong cable, one configuration slip or one buggy switch disturb an entire spanning-tree domain, and such faults were very hard to trace ([RFC 7938 §4.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-4.1)). So the new design had two jobs: use every link, and keep a fault small.

A **Clos fabric** replaces the Layer 2 tree with a routed graph of two tiers of switches. It is named after Charles Clos, who published the idea for telephone exchanges in 1953. RFC 7938 §3.2 describes it for data centers, as a *folded three-stage* Clos. A packet's path, leaf → spine → leaf, crosses three stages. The first and last stage are the same row of switches, folded together.

- **Leaves** sit at the top of each rack and connect directly to servers.
- **Spines** sit in the middle and connect to every leaf.
- Every leaf connects to every spine; leaves never connect to other leaves, and spines never connect to other spines.

```mermaid
flowchart TD
  S1["spine1 · AS 65001"]
  S2["spine2 · AS 65002"]
  L1["leaf1 · AS 65101"]
  L2["leaf2 · AS 65102"]
  L3["leaf3 · AS 65103"]
  S1 --- L1
  S1 --- L2
  S1 --- L3
  S2 --- L1
  S2 --- L2
  S2 --- L3
```

Every leaf-spine link is a routed Layer 3 (L3) point-to-point subnet, often a `/31` prefix (RFC 3021), which spends two addresses on a link that has two ends instead of four. So there are no Layer 2 loops and no STP. Every path between servers in different racks crosses exactly three switches: `leaf → spine → leaf`. No pair of racks is closer or farther than another, so it doesn't matter where you place a server. (Equal distance isn't identical delay: a busy queue or a longer fiber still adds its own.)

The design has costs. There are many more switches and cables to buy, label and monitor than in a tree with two big boxes. And the redundancy is worth nothing unless the switches can use many equal paths at once, so support for equal-cost multipath is a requirement of the topology, not an extra ([RFC 7938 §3.2.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-3.2.2)).

```show
title: No loops to block, so every link carries traffic
text: Three racks on two spines, every link a routed /31.
simplifies: Three leaves and two spines; the routing that fills the tables is the next section's job.
stage:
  nodes:
    spine1: {at: [300, 40], label: AS65001}
    spine2: {at: [700, 40], label: AS65002}
    leaf1: {at: [150, 240], label: AS65101}
    leaf2: {at: [500, 240], label: AS65102}
    leaf3: {at: [850, 240], label: AS65103}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2, leaf3-spine1, leaf3-spine2]
simulate:
  - caption: Each leaf-spine link is its own little routed subnet. A routed packet carries a TTL and is never flooded, so there is nothing for STP to block.
    ports: {leaf1:spine1: {text: /31 routed, tone: ok}, leaf1:spine2: {text: /31 routed, tone: ok}}
  - caption: Traffic between leaf1's rack and leaf3's rack crosses three switches, through either spine.
    send:
      - {path: [leaf1, spine1, leaf3], label: "east-west flow", color: "#e8590c"}
      - {path: [leaf1, spine2, leaf3], label: "another flow", color: "#c2255c", at: 0.3}
  - caption: leaf2 to leaf3 is also three switches. Every pair of racks is the same number of switches apart. Queues and cable lengths still differ, so the delay isn't identical.
    send: [{path: [leaf2, spine2, leaf3], label: "east-west flow", color: "#e8590c"}]
```

Clos's original insight is about economics: **many small switches, wired cleverly, can do the work of one switch nobody can afford to build.** You give up a few big, clever, highly available boxes, and accept many plain ones that are *expected* to fail. Losing one spine of eight costs an eighth of the capacity, not the network. (The Introduction follows the idea from telephone exchanges to today's data centers.)

### Scaling, oversubscription, and super-spines

Two numbers govern the size of a two-tier Clos fabric: the port count of each spine and the uplink count of each leaf.

Suppose every switch has 32 ports of 100 Gbit/s. Each spine can connect to at most 32 leaves.

**Oversubscription** compares a leaf's server-facing capacity with its spine-facing capacity. Say each leaf uses 8 ports as uplinks to 8 spines and 24 ports for servers. It then has 2,400 Gbit/s toward servers and 800 Gbit/s toward spines: a **3:1 oversubscription ratio**. If you instead connect 16 ports to 16 spines and 16 ports to servers, the ratio is **1:1 (non-blocking)**. There is then enough uplink capacity for every server to transmit at full line rate at once, provided the flows spread evenly.

Few networks pay for that everywhere. Facebook's fabric reserved uplink capacity equal to each rack's downlinks, yet it started at 4:1, with 12 of a possible 48 spines per plane. That already matched the capacity the old clusters had inside them, and the passive cabling was prebuilt so that spines could be added later ([Facebook, 2014](https://engineering.fb.com/2014/11/14/production-engineering/introducing-data-center-fabric-the-next-generation-facebook-data-center-network/)). When there is oversubscription, RFC 7938 puts it all in one place, the leaf. An application then has one bandwidth limit to think about, inside the rack or outside it, rather than a different one at each layer ([RFC 7938 §3.2.3](https://www.rfc-editor.org/rfc/rfc7938.html#section-3.2.3)). If you get the ratio wrong, it shows as drops on every uplink of a busy leaf at once, while the spines look fine.

When a data center needs more than 32 leaves, you add a third tier. Leaves and spines are grouped into **pods**, and **super-spines** join the pods together (RFC 7938 §3.2.3, which calls the result a five-stage Clos and calls a pod a "cluster").

The pod spines now need ports facing up as well as down. If a 32-port spine splits its ports evenly, it serves 16 leaves and has 16 uplinks, so each pod is smaller than the two-tier fabric was, but there can be many pods. Traffic within a pod still crosses three switches; traffic between pods crosses five (`leaf → spine → super-spine → spine → leaf`).

```show
title: Three switches inside a pod, five between pods
text: Two pods joined by a super-spine.
simplifies: One spine per pod and one super-spine; a real pod has several spines and the super-spine layer several switches.
stage:
  nodes:
    super1: {at: [500, 40], label: super-spine}
    spineA: {at: [250, 180], label: pod A spine}
    spineB: {at: [750, 180], label: pod B spine}
    leafA1: [100, 340]
    leafA2: [400, 340]
    leafB1: [750, 340]
  links: [super1-spineA, super1-spineB, spineA-leafA1, spineA-leafA2, spineB-leafB1]
simulate:
  - caption: Inside pod A, leafA1 reaches leafA2 through its pod spine, three switches as before.
    send: [{path: [leafA1, spineA, leafA2], label: "in-pod · 3 switches", color: "#e8590c"}]
  - caption: Between pods, the packet climbs one more stage. leafA1 to leafB1 is five switches, leaf, spine, super-spine, spine, leaf.
    send: [{path: [leafA1, spineA, super1, spineB, leafB1], label: "cross-pod · 5 switches", color: "#c2255c"}]
```

<details class="deeper"><summary>Going deeper: what "non-blocking" really promises</summary>

Clos proved a strict guarantee. Suppose an input switch has *n* lines and an output switch has *m*. In the worst case, the other *n − 1* and *m − 1* lines are all busy, each through a different middle switch. One more middle switch must still be free for the new call. So with *n + m − 1* middle switches, a new call *always* gets through, whatever is already running ([Clos, 1953](https://archive.org/details/bstj32-2-406)).

A data center fabric doesn't buy that many spines. RFC 7938 calls a leaf with at least as many uplink ports as server ports non-blocking, "or more accurately non-interfering" ([RFC 7938 §3.2.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-3.2.2)). The fat-tree paper is more exact: its network is *rearrangeably* non-blocking. For any traffic pattern, some arrangement of paths exists that fits everything, but nobody promises that you're using it.

And you usually aren't. A telephone exchange could choose a path for each call. A leaf picks one by hashing, with no idea how large the flow is, and it can't move packets freely between paths without reordering them. The authors name that as the reason 1:1 is hard to reach in practice ([Al-Fares et al., 2008 §2.2](http://ccr.sigcomm.org/online/files/p63-alfares.pdf)). So read "1:1" as "enough capacity exists", not as "no link will ever be full".

</details>

```quiz
question: "Each leaf has 24 server ports and 8 spine uplinks, all 100 Gbit/s. Every server sends at full rate to other racks. What happens?"
choices:
  - text: "The uplinks can carry only a third of it: the fabric is 3:1 oversubscribed"
    correct: true
    why: "2,400 Gbit/s of server traffic must squeeze into 800 Gbit/s of uplinks, so queues fill and packets are dropped or delayed."
  - text: "It all fits, because ECMP spreads it over 8 spines"
    why: "ECMP spreads traffic over the uplinks, but the 8 uplinks together still total only 800 Gbit/s."
  - text: "STP blocks half the uplinks, making it 6:1"
    why: "A Clos fabric is routed, not bridged; no STP runs on the leaf-spine links, so all 8 uplinks are active."
```

```quiz
question: "Why is a Clos fabric free of layer 2 loops even though every leaf has several paths through the spines?"
choices:
  - text: "Every leaf-spine link is a routed point-to-point subnet, so frames are never bridged across it"
    correct: true
    why: "Routing decrements TTL and never floods unknown destinations, so the redundant paths can't form a broadcast storm."
  - text: "STP blocks all but one spine"
    why: "That's the old tree design; in a Clos fabric nothing is blocked and every spine carries traffic."
  - text: "Leaves never connect to each other, so there is no cycle in the cabling"
    why: "There are cycles: leaf1–spine1–leaf2–spine2–leaf1. What prevents trouble is that the links are routed."
```

## Why eBGP in the underlay

Routing a Clos fabric needs a dynamic protocol to advertise every switch's `/32` loopback address, and any directly attached server subnets. You could run a link-state Interior Gateway Protocol (IGP) such as Open Shortest Path First (OSPF) or Intermediate System to Intermediate System (IS-IS). That is a sound choice, and RFC 7938 §4.3 names it as the common one for routed fabrics. The RFC then argues for something that looked odd at the time: **eBGP**, the protocol that joins separate companies on the Internet, on every leaf-spine link inside one building (RFC 7938 §5.1).

The difference is like a shared whiteboard versus memos between neighboring desks. In a link-state IGP, every switch floods its link state to every other switch in the area, as if writing on one whiteboard everyone reads. A single flapping cable is news for every switch, and each one recomputes its Shortest Path First (SPF) tree. In eBGP, switches sit in different Autonomous Systems (AS), usually one per leaf, and talk only to their direct neighbors. It passes on only its best paths, so a failure that a neighbor can route around stops there. Policy can be applied at every hop. And the operator uses one protocol, Border Gateway Protocol (BGP), for both the underlay and the overlay.

```show
title: A link flap in eBGP touches only the routes behind that link
text: Every switch is its own AS; the leaf1–spine1 link flaps.
simplifies: Only leaf1's loopback is shown; in an IGP the same flap would make every switch rerun SPF, which this card only describes.
stage:
  nodes:
    spine1: {at: [300, 40], label: AS65001}
    spine2: {at: [700, 40], label: AS65002}
    leaf1: {at: [150, 240], label: AS65101}
    leaf2: {at: [500, 240], label: AS65102}
    leaf3: {at: [850, 240], label: AS65103}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2, leaf3-spine1, leaf3-spine2]
tables:
  "leaf3: next hops for 10.255.0.11":
    columns: [via, state]
    rows:
      - [spine1, ECMP]
      - [spine2, ECMP]
simulate:
  - caption: The leaf1–spine1 cable drops. Only spine1 and leaf1 notice, because only their session ran over it.
    links: {leaf1:spine1: down}
  - caption: spine1 withdraws the prefixes it had learned across that link, leaf1's own loopback and subnet, and nothing else.
    send:
      - {from: spine1, to: leaf2, label: "WITHDRAW 10.255.0.11", color: "#c92a2a"}
      - {from: spine1, to: leaf3, label: "WITHDRAW 10.255.0.11", color: "#c92a2a"}
    tables: {"leaf3: next hops for 10.255.0.11": {del: [spine1]}}
  - caption: leaf2 and leaf3 keep reaching leaf1 through spine2. Routes between leaf2 and leaf3 never changed, and no switch reran a whole-fabric calculation.
    send: [{path: [leaf3, spine2, leaf1], label: "traffic for leaf1", color: "#e8590c"}]
```

### Who chose this, and why

The design came from operators, not from a protocol committee. RFC 7938 is an Informational document: a record of a design that worked, not a standard you must follow.

Its starting point was a small team looking after a very large network. So the wish list was plain: grow by adding more of the same boxes, use few features that many vendors support, choose a protocol that is simple to run, keep failures small, and keep some control over where traffic goes ([RFC 7938 §1](https://www.rfc-editor.org/rfc/rfc7938.html#section-1), [§2.5](https://www.rfc-editor.org/rfc/rfc7938.html#section-2.5)). BGP was measured against that list ([RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)):

- **Simpler inside.** BGP leaves reliable delivery to the Transmission Control Protocol (TCP). A link-state protocol has to build its own neighbor handling and flow control.
- **Less flooding.** A link-state change reaches the whole area, whatever failed. A BGP router tells its neighbors only when its own best path changes.
- **Easier to question.** With little routing policy, eBGP is easier to troubleshoot. In most implementations you can list what each neighbor sent you and what you sent it, and compare both ends of a session.
- **Control per hop.** BGP supports third-party next hops, so a controller can peer with the fabric and inject a route with a next hop of its choosing.

The authors also listed why people *didn't* use BGP here: it was seen as a protocol for wide-area networks, slow to converge, heavy to configure, and dependent on an IGP. The last objection is really about Internal BGP (iBGP). Large iBGP networks normally need an IGP underneath to reach each other's next hops. The eBGP design sidesteps that. On directly connected links, every switch puts itself in as the next hop, so nothing else has to run ([RFC 7938 §5.2.3](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.3)).

#### What eBGP doesn't fix

"A flap stays local" has limits. If the link between two upper tiers fails, the leaves hardly notice. If a link between a leaf and a spine fails, that spine has lost its only path to the leaf, and the news about the leaf's few prefixes still has to reach the whole network. RFC 7938 says so plainly, and blames the Clos shape rather than BGP ([RFC 7938 §7.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.4)).

The same single path sets a trap. It's tempting to let a spine advertise one summary route instead of a subnet for every rack. But a spine that has lost its link to one leaf would go on advertising the summary, attract that leaf's traffic and drop it. That's why server subnets are advertised one by one in this design ([RFC 7938 §5.2.3](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.3)). By this lesson's own reasoning, a likely sign of that mistake is a rack that some flows reach and others don't, depending on which spine they hash to.

Nor did everyone agree. Google looked at the same choice, decided that the existing protocols had poor multipath support at the time and that hundreds of separate BGP configurations looked daunting, and wrote its own control plane ([Singh et al., 2015 §5.1](https://conferences.sigcomm.org/sigcomm/2015/pdf/papers/p183.pdf)). Facebook used BGP as its only fabric protocol, with a central controller able to override paths ([Facebook, 2014](https://engineering.fb.com/2014/11/14/production-engineering/introducing-data-center-fabric-the-next-generation-facebook-data-center-network/)).

<details class="deeper"><summary>Going deeper: the debate isn't closed</summary>

The debate isn't closed. In July 2025 the IETF (Internet Engineering Task Force) published RFC 9815, a variant that keeps BGP's sessions and messages but computes routes with a link-state algorithm. Its companion, RFC 9816, describes its use in data centers. One stated reason is that in ordinary BGP each hop must finish choosing its best path before it tells the next one, which delays convergence across a Clos ([RFC 9816 §4](https://www.rfc-editor.org/rfc/rfc9816.html#section-4)).

</details>

### Private ASN allocation schemes

Every eBGP design has to answer one question first: who counts as "another network"? Each switch needs an **Autonomous System Number (ASN)**. The numbers never leave the building, so they come from the private ranges that RFC 6996 §5 reserves, which can't clash with a real network's number:

- the 16-bit range `64512–65534`, 1,023 numbers;
- in fabrics larger than a thousand switches, the 32-bit range `4200000000–4294967294`, about 95 million numbers.

The plan matters because BGP's loop check reads these numbers. A router refuses a route that already carries its own ASN, so the switches you give the *same* number are the switches that will refuse each other's routes. Here are two patterns for a two-tier fabric. The first follows RFC 7938 §5.2.1. The table names two things that later sections explain: a **valley route** dips down through a leaf and climbs back up to another spine, and **multipath relax** lets paths with different ASNs share traffic.

| Scheme | Spine ASNs | Leaf ASNs | Built-in valley protection? | Needs multipath relax? |
|---|---|---|---|---|
| **Shared spine ASN** | One ASN for all spines (e.g., `65000`) | Unique per leaf (`65101`, `65102`, …) | Yes (AS_PATH loop check) | No |
| **Unique spine ASNs** | Unique per spine (`65001`, `65002`, …) | Unique per leaf (`65101`, `65102`, …) | No (must enforce leaf export policy) | Yes |

Both patterns work. With unique spine ASNs, the `AS_PATH` attribute shows which spine advertised a route, which is useful in multi-pod fabrics. But they need two extra safeguards: multipath relax for ECMP, and strict leaf export policies to block valley routes. Both come later in this lesson.

When private numbers leave the building by accident, they stop being harmless, because other networks use the same ones. RFC 6996 requires that they be removed from the path before a route reaches the global Internet ([RFC 6996 §4](https://www.rfc-editor.org/rfc/rfc6996.html#section-4)).

<details class="deeper"><summary>Going deeper: ASN plans for multi-pod fabrics</summary>

RFC 7938 §5.2.1 gives the reference plan for a five-stage fabric: one ASN for all the super-spines (its "Tier 1"), one ASN per pod's spines ("Tier 2"), and one ASN per leaf ("Tier 3"). By this lesson's reading of the plan, the loop check then does two jobs: a pod's spines never accept a route that has already passed through their own pod, and the super-spines never accept a route back from below.

With 1,023 private 16-bit ASNs and thousands of leaves, you run out. RFC 7938 §5.2.2 offers two answers. One is four-byte private ASNs, which give room for any fabric. When the RFC was written (2016) not every BGP implementation supported them, and it warned that this could limit which equipment you buy.

The other answer reuses the same leaf ASNs in every pod (RFC 7938 §5.2.2). A leaf then needs `allowas-in`: permission to accept a route with its own ASN in the path, because another pod's leaf may share it. That knob also switches off the protection the loop check gives at the leaf, so it's set as narrowly as possible. RFC 7938 argues that this doesn't make loops more likely, for three reasons. The path grows at every tier, and BGP prefers short ones. The super-spines still reject routes carrying their own ASN. And a pod's spines have no direct links to each other.

FRRouting (FRR) can avoid per-link addressing entirely with **BGP unnumbered**. Each session runs over the interface's IPv6 link-local address, and FRR can turn on IPv6 router advertisements on the interface for it ([FRR BGP documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html)). It can carry IPv4 routes with an IPv6 next hop (RFC 8950). It changes how neighbors are addressed, not how BGP chooses routes, and the configuration shrinks to "peer on interface swp1".

</details>

### RFC 8212: default deny on eBGP

Imagine a new switch that comes up and at once believes everything it hears and repeats it to everyone. For years many BGP routers behaved that way by default. The habit dates from the early Internet, when operators were permissive so that all networks could reach each other. As the Internet grew denser, one misconfigured router became a risk to many ([RFC 8212 §1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1)).

**RFC 8212 §3** (July 2017) turned the default round: no routes are used from an external peer, and none are advertised to it, until an explicit import policy and export policy are configured. A session can then reach the `established` state (the last of six, listed in the fold below) and still exchange zero routes until both policies are attached.

What this buys you is that forgetting a policy now fails safe, and visibly. The cost is an extra step on every session, and a symptom that puzzles people the first time. In a fabric where you own both ends, the trade-off is less clear, and implementations differ. SR Linux 25.10 rejects in both directions by default ([its BGP data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang)). FRR 10.4 does so in its traditional profile but turns the check off in its datacenter profile ([FRR BGP documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html)). RFC 8212 allows such an option. So check the setting instead of assuming it.

Precisely, RFC 8212 adds two sentences to BGP's decision process:

- Routes from an eBGP peer are not *eligible* for best-path selection without an import policy.
- Nothing is placed in the Adj-RIB-Out for an eBGP peer without an export policy. A router keeps its routes in Routing Information Bases (RIBs); the Adj-RIB-Out is the one kept per neighbor, the list of routes to send it.

The routes still arrive and can be listed as received; they just never become candidates. That's why the symptom is "established, 0 accepted" rather than a session error.

<details class="deeper"><summary>Going deeper: the six states a BGP session passes through</summary>

A BGP session is a small state machine (RFC 4271 §8.2.2). It runs over a Transmission Control Protocol (TCP) connection. The first message each side sends is a BGP OPEN message with its settings. Routes travel later, in BGP UPDATE messages. Knowing the states tells you where a broken session is stuck.

| State | What's happening | Stuck here usually means |
|---|---|---|
| Idle | Not trying yet, or waiting after an error before retrying | The neighbor is shut down, or no route to its address |
| Connect | Waiting for the TCP three-way handshake to port 179 to finish | Nothing answers on port 179: wrong address, filter, peer not configured |
| Active | The TCP attempt failed; listening and retrying | Same as Connect; the two often alternate |
| OpenSent | TCP is up; our OPEN is sent, waiting for theirs | The peer rejects us, often with a NOTIFICATION |
| OpenConfirm | Both OPENs are accepted; waiting for the first KEEPALIVE | Rare; a timer or one-way problem |
| Established | UPDATEs flow | Healthy, even if no routes are exchanged |

A peer rejects an OPEN with a NOTIFICATION message that names the reason (RFC 4271 §6.2). Three common reasons:

- the peer's AS number isn't the one configured (`Bad Peer AS`);
- the BGP identifier is not a valid unicast address (`Bad BGP Identifier`);
- the proposed hold time is 1 or 2 seconds (`Unacceptable Hold Time`).

After a NOTIFICATION the session drops back to Idle and retries.

</details>

```show
title: RFC 8212, established but silent until policies are attached
text: leaf1's eBGP session with spine1 is up, with no import or export policy yet.
simplifies: One session and one prefix; the OPEN and KEEPALIVE exchange that brings the session up is summarized.
stage:
  nodes:
    spine1: {at: [500, 40], label: AS65001}
    leaf1: {at: [250, 240], label: AS65101}
    leaf2: {at: [750, 240], label: AS65102}
  links: [leaf1-spine1, leaf2-spine1]
tables:
  "spine1: leaf1 session":
    columns: [item, value]
    rows:
      - [state, established]
      - [received routes, "0"]
simulate:
  - caption: The session is established and KEEPALIVEs flow, but leaf1 has no export policy, so under RFC 8212 it advertises nothing.
    send: [{from: leaf1, to: spine1, label: KEEPALIVE, color: "#1c7ed6"}]
    ports: {leaf1:spine1: {text: no policy, tone: warn}}
  - caption: The operator attaches an export policy on leaf1 that allows its loopback. leaf1 now sends an UPDATE.
    send: [{from: leaf1, to: spine1, label: "UPDATE 10.255.0.11/32", color: "#2b8a3e"}]
    ports: {leaf1:spine1: {text: export ok, tone: ok}}
  - caption: spine1 still needs its own import policy. With one attached it accepts the route and counts it.
    tables: {"spine1: leaf1 session": {set: [[received routes, "1"]]}}
```

```quiz
question: "leaf1's eBGP session to spine1 shows `established`, but spine1 has received 0 routes. What's the most likely cause?"
choices:
  - text: "No import or export policy is attached, so RFC 8212 default deny blocks the routes"
    correct: true
    why: "An eBGP speaker following RFC 8212 neither sends nor accepts routes until explicit policies say so, even on a working session."
  - text: "The hold timer hasn't expired yet"
    why: "The hold timer only matters for detecting a dead peer; it doesn't hold routes back on a healthy session."
  - text: "The two switches have the same ASN"
    why: "Equal ASNs would make it an Internal BGP (iBGP) session (or refuse it if configured as eBGP); it wouldn't explain an eBGP session up with zero routes."
```

```quiz
question: "Why does a link flap disturb less of an eBGP fabric than of a single-area link-state IGP?"
choices:
  - text: "Only the prefixes reachable across that link are withdrawn; other switches don't recompute the whole graph"
    correct: true
    why: "In eBGP each switch only hears changes to the routes that changed, while a link-state IGP floods the change and every router reruns SPF."
  - text: "eBGP sessions ignore link failures until the hold timer expires"
    why: "On a direct link, losing carrier tears the eBGP session down as soon as the interface goes down; eBGP reacts, it just reacts locally."
  - text: "eBGP has no routes for the failed link"
    why: "The routes learned over that link are exactly what gets withdrawn."
```

## ECMP, multipath relax, and 5-tuple hashing

`leaf1` learns `leaf2`'s loopback (`10.255.0.12/32`) through both `spine1` and `spine2`. Its BGP table, the RIB, now holds two valid paths.

By default, BGP picks only **one** best path per prefix (RFC 4271 §9.1.2.2), and only that path goes into the Forwarding Information Base (FIB), the table the switch forwards with. Here all the attributes tie: Local Preference, `AS_PATH` length, Origin, and Multi-Exit Discriminator (MED). So BGP breaks the tie on the lowest BGP router ID (`10.255.0.1 < 10.255.0.2`). `spine2` sits completely idle.

(Some implementations stop one step earlier and keep whichever external path is already the best, to avoid needless changes: [RFC 5004 §3](https://www.rfc-editor.org/rfc/rfc5004.html#section-3) proposes that, and FRR does it by default.)

BGP's decision process is built to pick one winner per prefix (RFC 4271 §9.1.2). In a fabric that throws away the very thing you built: a leaf with eight spines would use one of them.

Raising the eBGP maximum-paths limit turns on **ECMP**: BGP may install several next hops in the FIB at once. But **strict multipath**, the classic rule, adds a requirement: matching length isn't enough, the paths must also come from the same place. How strictly that's read depends on the software. FRR 10.4 and SR Linux 25.10 compare the **neighboring AS**, the first number in an eBGP path; for paths learned over iBGP, FRR wants the whole `AS_PATH` to match ([FRR BGP documentation, Route Selection](https://docs.frrouting.org/en/stable-10.4/bgp.html)).

RFC 7938 asks implementations to be able to drop the requirement, though for a different case than ours. The same service address may be advertised from several racks, each with its own leaf ASN, and traffic should be shared among them ([RFC 7938 §6.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.2)).

Consider a worked example with unique spine ASNs:

- Path via `spine1`: `AS_PATH [65001, 65102]`, length 2, next hop `10.0.1.1`.
- Path via `spine2`: `AS_PATH [65002, 65102]`, length 2, next hop `10.0.2.1`.

Both paths are two hops long, but `65001 ≠ 65002`. Strict BGP multipath rejects the second path and keeps `spine2` idle. **Multipath relax** loosens that single check. Paths with the **same `AS_PATH` length** then qualify for ECMP even when their ASN lists differ, provided Local Preference, Origin, and MED still tie. SR Linux calls the knob `allow-multiple-as`; FRRouting (FRR) calls it `as-path multipath-relax`.

Their defaults differ. SR Linux 25.10 has the relaxed rule on already, and what holds it back is the maximum number of paths, which starts at 1 ([data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang)). In FRR you have to turn the relaxed rule on. Either way the failure is quiet: everything is reachable, and some of your uplinks carry nothing. Only the interface counters or the forwarding table give it away.

```show
title: From one best path to an ECMP group on leaf1
text: leaf1's two paths to leaf2's loopback 10.255.0.12/32, step by step through the multipath rules.
simplifies: The table shows only the attributes that matter here; Local Preference, Origin and MED tie.
stage:
  nodes:
    spine1: {at: [300, 40], label: "AS65001 · 10.255.0.1"}
    spine2: {at: [700, 40], label: "AS65002 · 10.255.0.2"}
    leaf1: {at: [300, 260], label: AS65101}
    leaf2: {at: [700, 260], label: AS65102}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2]
tables:
  "leaf1: paths to 10.255.0.12/32":
    columns: [via, AS path, in FIB]
    rows:
      - [spine1, "65001 65102", "yes (best)"]
      - [spine2, "65002 65102", "no"]
simulate:
  - caption: Every attribute ties, so BGP falls through to the router ID and picks the lower one, spine1's 10.255.0.1. Only that path enters the FIB.
    ports: {leaf1:spine2: {text: idle, tone: warn}}
  - caption: Maximum-paths is raised to 2. spine2's path still doesn't qualify, because it comes from a different neighboring AS, 65002 instead of 65001.
    ports: {leaf1:spine2: {text: "idle · AS diff", tone: warn}}
  - caption: Multipath relax is turned on. Same length is now enough, and both next hops enter the FIB.
    ports: {leaf1:spine2: {text: ECMP, tone: ok}, leaf1:spine1: {text: ECMP, tone: ok}}
    tables: {"leaf1: paths to 10.255.0.12/32": {set: [[spine1, "65001 65102", "yes (ECMP)"], [spine2, "65002 65102", "yes (ECMP)"]]}}
```

```mermaid
flowchart TD
  P["Two valid eBGP paths"] --> T{"Same Local-Pref, Origin,<br/>MED, and AS_PATH length?"}
  T -->|No| S["Install 1 best path"]
  T -->|Yes| E{"Same neighboring AS?"}
  E -->|Yes| M["Install ECMP group"]
  E -->|No| R{"Multipath relax on?"}
  R -->|No| S
  R -->|Yes| M
```

### How the forwarding plane picks an uplink

Once `leaf1` installs both `spine1` and `spine2` in its FIB, it does not round-robin individual packets across them. Round-robin would send packet 1 via `spine1` and packet 2 via `spine2`. If one path had slightly more queueing delay, packets would arrive out of order. After three or more later packets overtake a slow one, TCP concludes that it was lost and sends it again for nothing ([RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)).

Instead, the switch typically hashes each packet's **5-tuple**: source IP, destination IP, IP protocol number, source port, and destination port. The hash picks the uplink, in the simplest scheme by taking it modulo the number of ECMP next hops (RFC 2991 §4 calls this "modulo-N"). Every packet of one TCP stream hashes to the same uplink and arrives in order. Meanwhile, hundreds of concurrent server flows spread roughly evenly across the spines.

The appeal of a hash is that the switch remembers nothing. It keeps no table of flows, and any packet can be placed by looking at the packet alone. The price is that the choice is blind. The hash doesn't know whether a flow is a tiny query or an all-night backup, nor how full the uplink already is. It works well when there are many flows of similar size. Facebook reported almost ideal balance for that reason, and still built the links between switches four times faster than a server's port, so that an occasional large flow would not take over a path ([Facebook, 2014](https://engineering.fb.com/2014/11/14/production-engineering/introducing-data-center-fabric-the-next-generation-facebook-data-center-network/)).

```show
title: The 5-tuple hash pins each flow to one spine
text: Three TCP flows from leaf1's rack to leaf2's rack; the bucket number is the hash modulo 2.
simplifies: Hash results are made up for the example; a real switch also mixes in a per-switch seed.
stage:
  nodes:
    spine1: [300, 40]
    spine2: [700, 40]
    leaf1: [300, 260]
    leaf2: [700, 260]
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2]
simulate:
  - caption: Flow A, source port 40001 to destination port 443, hashes to bucket 0, spine1.
    send: [{path: [leaf1, spine1, leaf2], label: "A · sport 40001 · b0", color: "#e8590c"}]
  - caption: Flow B, source port 40002, hashes to bucket 1, spine2. One changed port is enough to move a flow.
    send: [{path: [leaf1, spine2, leaf2], label: "B · sport 40002 · b1", color: "#c2255c"}]
  - caption: Flow A's next packet has the same 5-tuple, so it hashes to bucket 0 again and stays in order behind the first.
    send: [{path: [leaf1, spine1, leaf2], label: "A · next packet · b0", color: "#e8590c"}]
  - caption: Flow C also lands in bucket 0. With few flows the split is uneven; with hundreds it evens out.
    send: [{path: [leaf1, spine1, leaf2], label: "C · sport 40003 · b0", color: "#2b8a3e"}]
```

```mermaid
flowchart TD
  P["Packet 5-tuple<br/>src IP, dst IP, protocol,<br/>src port, dst port"] --> H["Hash function<br/>+ per-switch seed"]
  H --> B["Hash mod 2"]
  B -->|bucket 0| S1["spine1"]
  B -->|bucket 1| S2["spine2"]
```

<details class="deeper"><summary>Going deeper: hashing in real switches and in Linux</summary>

**What gets hashed is configurable.** The Linux kernel, which forwards for FRR, hashes only source and destination address by default (`net.ipv4.fib_multipath_hash_policy = 0`). Policy 1 adds the protocol and ports (the 5-tuple), policy 2 uses the inner addresses of an encapsulated packet when there is one, and policy 3 lets you choose the fields (`fib_multipath_hash_fields`).

**Weighted and consistent hashing.** RFC 7938 §6.3 and §6.4 describe two refinements. Weighted ECMP sends more traffic over a path that has more capacity, for example after another path has lost a link. Consistent (resilient) hashing keeps flows on their path when another path is added or removed. The next-hop group is a table of, say, 128 buckets, and a failure reassigns only the dead path's buckets. With plain `hash mod N`, a change in N moves most flows (RFC 2991 §4 puts it at (N-1)/N of them). Going from 4 paths to 3 moves most flows, including many whose spine never failed, and can reorder their packets. RFC 7938 names the cost of the consistent kind: it usually takes more of the switch's scarce lookup memory.

**How ECMP fails in practice.** A single heavy flow can't be split, and the hash ignores how big each flow is ([Al-Fares et al., 2008 §2.1.3](http://ccr.sigcomm.org/online/files/p63-alfares.pdf)). Artificial intelligence (AI) training traffic has few, huge, repetitive flows, and Meta reported that plain ECMP performed poorly for it because of that low flow entropy ([Gangidi and Zeng, 2024](https://engineering.fb.com/2024/08/05/data-center-engineering/roce-network-distributed-ai-training-at-scale/)). Such a fabric can show one busy uplink beside an idle one with no fault anywhere. One fix Meta used was to create more flows and add a field to the hash. Another approach is to move bursts of one flow, called flowlets, between paths ([Sinha et al., 2004](http://conferences.sigcomm.org/hotnets/2004/HotNets-III%20Proceedings/sinha.pdf)).

</details>

```quiz
question: "leaf1 has maximum-paths 2 and multipath relax on. One large file copy between h1 and h2 is the only traffic. How much of each uplink does it use?"
choices:
  - text: "It all goes over one spine; the other uplink stays idle"
    correct: true
    why: "ECMP hashes per flow, and one flow has one 5-tuple, so it always lands in the same bucket."
  - text: "Half over each spine, packet by packet"
    why: "Switches don't round-robin packets, because uneven delays would reorder a TCP stream."
  - text: "It alternates spines every second to balance load"
    why: "The hash is stateless and fixed per 5-tuple; nothing moves a flow unless the set of next hops changes."
```

```quiz
question: "Maximum-paths is 2 but multipath relax is off. Paths via spine1 `[65001, 65102]` and spine2 `[65002, 65102]` tie on everything else. What's in leaf1's FIB?"
choices:
  - text: "Only the path via spine1, chosen by the lower router ID"
    correct: true
    why: "Strict multipath needs the same neighboring AS, so spine2's path is excluded and the router-ID tie-break picks spine1."
  - text: "Both paths, because maximum-paths is 2"
    why: "Maximum-paths is the upper limit; each path still has to qualify, and these come from different neighboring ASes."
  - text: "Only the path via spine2, because 65002 is higher"
    why: "ASN values aren't compared as numbers in best-path selection; here the lower router ID breaks the tie."
```

## Valley routes and BGP path hunting

When a leaf uses an unrestricted export policy, it re-advertises routes learned from `spine1` right back up to `spine2`. Trace what happens to `leaf2`'s subnet `192.168.2.0/24`:

1. `leaf2` (AS `65102`) advertises `192.168.2.0/24` to `spine1` (`AS_PATH [65102]`).
2. `spine1` (AS `65001`) advertises it down to `leaf1` (`AS_PATH [65001, 65102]`).
3. `leaf1` (AS `65101`) advertises it back up to `spine2` (`AS_PATH [65101, 65001, 65102]`).

If `spine2` has a unique ASN (`65002`), it does not see `65002` in `[65101, 65001, 65102]` and accepts the 3-hop path as a valid backup route. That path dips down through `leaf1` and climbs back up to `spine1`: a **valley route**. RFC 7938 §5.1 points out that a well-planned ASN scheme, plus BGP's own loop check, is what keeps this kind of path out of the fabric.

Nothing here is a bug. BGP was built to find *any* working path between networks that don't know each other's layout, and passing on what you've learned is how it does that. In a fabric you know the layout, and you know that a leaf is never a sensible way through. BGP can't guess that, so you have to say it, either with the numbering plan or with a policy. RFC 7938 counts it as an advantage that BGP makes this easy to say. In a link-state IGP with one flooding domain, a failure can produce such long paths too, and preventing them is harder ([RFC 7938 §5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1)).

```mermaid
flowchart LR
  S2["spine2 · 65002"] -.->|"valley [65101 65001 65102]"| L1["leaf1 · 65101"]
  L1 -.-> S1["spine1 · 65001"]
  S1 -.-> L2["leaf2 · 65102"]
  S2 -->|"direct [65102]"| L2
```

Valley routes cause two severe operational failures:

- **Transit through a top-of-rack switch:** If the direct `spine2–leaf2` link fails, `spine2` switches to the 3-hop valley route. It pushes inter-rack transit traffic down through `leaf1`, competing with the rack's own traffic for uplinks that were sized for that rack alone.
- **BGP path hunting:** When `leaf2` fails completely, `spine2` loses the direct route. It then switches for a while to the stale valley route via `leaf1`, advertises it, and waits for `leaf1`'s withdrawal. That repeats across every leaf in the fabric. Each round adds updates, and time, before the prefix is finally gone. This is the lesson's reading of the mechanism; the measurements are in the deeper box below.

```show
title: Path hunting through a stale valley route
text: Spines have unique ASNs and leaf1 exports everything, so spine2 holds a valley backup for leaf2's 192.168.2.0/24.
simplifies: Three leaves; on a larger fabric the hunt could repeat once per leaf that leaked the route (this lesson's reasoning).
stage:
  nodes:
    spine1: {at: [300, 40], label: AS65001}
    spine2: {at: [700, 40], label: AS65002}
    leaf1: {at: [150, 240], label: AS65101}
    leaf2: {at: [500, 240], label: AS65102}
    leaf3: {at: [850, 240], label: AS65103}
  links: [leaf1-spine1, leaf1-spine2, leaf2-spine1, leaf2-spine2, leaf3-spine1, leaf3-spine2]
tables:
  "spine2: paths to 192.168.2.0/24":
    columns: [via, AS path, state]
    rows:
      - [leaf2, "65102", best]
      - [leaf1, "65101 65001 65102", backup (valley)]
simulate:
  - caption: leaf2 fails completely. spine2 loses its direct path.
    links: {leaf2:spine1: down, leaf2:spine2: down}
    tables: {"spine2: paths to 192.168.2.0/24": {del: [leaf2]}}
  - caption: Instead of giving up, spine2 promotes the stale valley path through leaf1 and advertises it to leaf3 as if leaf2 were still reachable.
    send: [{from: spine2, to: leaf3, label: "UPDATE · via valley", color: "#c92a2a"}]
    tables: {"spine2: paths to 192.168.2.0/24": {set: [[leaf1, "65101 65001 65102", "best (stale)"]]}}
  - caption: Only when spine1's withdrawal has reached leaf1, and leaf1 withdraws its copy, does spine2 finally withdraw the prefix. Each leaked copy can add another round of this.
    send:
      - {from: leaf1, to: spine2, label: WITHDRAW, color: "#c92a2a"}
      - {from: spine2, to: leaf3, label: WITHDRAW, color: "#c92a2a", at: 0.7}
    tables: {"spine2: paths to 192.168.2.0/24": {del: [leaf1]}}
```

Two defenses stop valley routing. First, a **shared spine ASN** (`65000` on every spine) lets BGP's built-in `AS_PATH` loop check discard `[65101, 65000, 65102]` automatically at `spine2`. Second, a **scoped leaf export policy** permits a leaf to advertise only its own loopback and local server prefixes, rejecting everything learned from a spine. Using both is cheap insurance, in this lesson's view, because each covers a different mistake: the numbering plan still protects you when someone attaches the wrong policy to one leaf, and the policy still protects you when a spine is added with the wrong ASN.

The two choices also fail differently. Forget the policy with unique spine ASNs, and the fabric looks healthy until the day a link fails. That's why it's worth reading a spine's BGP table for three-hop paths *before* anything breaks.

<details class="deeper"><summary>Going deeper: why path hunting is slow, and the advertisement timer</summary>

Path hunting is what a path-vector protocol such as BGP does when a prefix disappears: each router that held a backup path promotes it and advertises it before learning that the backup also depended on the dead prefix. It surprised the Internet's own engineers. In 2000 Craig Labovitz, Abha Ahuja, Abhijit Bose and Farnam Jahanian reported, after two years of measurements, that Internet routers could take tens of minutes to settle after a fault, where fast failover had been taken for granted. In theory, they showed, the number of states BGP may work through grows with the factorial of the number of autonomous systems ([Labovitz et al., 2000](https://conferences.sigcomm.org/sigcomm/2000/conf/paper/sigcomm2000-5-2.pdf)). A fabric with a valley policy avoids the problem by leaving no alternatives to hunt through.

BGP slows this down further with the **Minimum Route Advertisement Interval (MRAI)**: the minimum gap between two UPDATEs for the same prefix to the same neighbor. RFC 4271 §9.2.1.1 defines the timer, and §10 suggests 30 seconds for eBGP and 5 for Internal BGP (iBGP). So each round of hunting can cost up to one MRAI. While it runs, if the route changes several times, only the last choice goes out. RFC 7938 §7.2 warns that the timer can add significant convergence delay when a speaker is waiting for a new path and has no backup. SR Linux 25.10 starts from 5 seconds for both kinds of session ([data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang)), and FRR 10.4 from 0 ([FRR BGP documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html)). Even with no timer, the rounds still cost messages and work.

RFC 4271 lets MRAI apply to withdrawals too. But RFC 7938 §7.2 notes that the first UPDATEs carrying withdrawals after an event are commonly not delayed by it. (SR Linux does delay them unless its rapid-withdrawal option is set, according to the same data model.) That's why a fabric with no valley paths, where every spine simply withdraws, can converge faster than one that hunts.

</details>

```quiz
question: "Spines use unique ASNs and leaf1 exports every route. Which defense alone stops spine2 learning a valley path through leaf1?"
choices:
  - text: "A leaf export policy that advertises only leaf1's own loopback and server subnets"
    correct: true
    why: "If leaf1 never re-advertises spine-learned routes, spine2 has no valley path to learn."
  - text: "Enabling multipath relax on spine2"
    why: "Multipath relax only decides which equal-length paths share traffic; it doesn't filter routes."
  - text: "BGP's AS_PATH loop check on spine2"
    why: "spine2's ASN 65002 isn't in `[65101, 65001, 65102]`, so the loop check lets the route in; it only works with a shared spine ASN."
```

```quiz
question: "leaf2 fails. Why can a valley route make the fabric take seconds to converge?"
choices:
  - text: "spine2 falls back to the stale path through a leaf and advertises it, then waits for that leaf's withdrawal, round after round"
    correct: true
    why: "That's BGP path hunting: each leaked copy is tried before the prefix is finally withdrawn."
  - text: "spine2 has to wait for the 90-second hold timer"
    why: "leaf2's links went down, so the sessions drop at once; the delay is from trying stale alternatives."
  - text: "ECMP rehashing takes several seconds"
    why: "Rehashing happens in the forwarding hardware almost instantly; the delay is in the control plane."
```

## Timers, hold-time negotiation, and fast failure detection

How does a switch know that its neighbor is still there? If the cable is cut, the port tells it. In every other case it can only listen, and decide how much silence is too much. Decide quickly and a short hiccup looks like a failure. Decide slowly and traffic disappears in the meantime. All the timers below are positions on that one scale.

A BGP session stays alive by exchanging periodic `KEEPALIVE` messages (RFC 4271 §4.4). During session setup, each peer proposes a **Hold Time** inside its `OPEN` message (§4.2). Both peers compare the two proposed values and negotiate the **smaller** one as the active hold time. (A proposal of `0` therefore wins too, and disables keepalives.) The more cautious side decides, so neither waits longer than it asked to. Each router then sends `KEEPALIVE` messages at a suggested one-third of the negotiated hold time (RFC 4271 §4.4 and §10).

| Setting | Suggested default (RFC 4271 §10) | Tightened fabric timers | With Bidirectional Forwarding Detection (BFD) |
|---|---|---|---|
| Keepalive / Hello | 30 s | 3 s | 50–300 ms |
| Detection time | 90 s | 9 s | 150–900 ms |
| Runs in | BGP control plane | BGP control plane | Hardware / dedicated process |

```figure
type: header
title: BGP OPEN message
note: "Layout from RFC 4271 §4.1, §4.2."
fields:
  - {name: Marker, bits: 128, about: "All ones; a fixed pattern that marks the start of every BGP message"}
  - {name: Length, bits: 16, about: "Total size of the message in bytes, header included"}
  - {name: Type, bits: 8, value: 1, about: "Message type: 1 means OPEN"}
  - {name: Version, bits: 8, value: 4, about: "BGP version number"}
  - {name: My Autonomous System, short: My AS, bits: 16, about: "The sender's Autonomous System Number (ASN)"}
  - {name: Hold Time, bits: 16, highlight: true, about: "Seconds the sender will wait without hearing from its peer before declaring the session dead"}
  - {name: BGP Identifier, bits: 32, about: "The sender's Router ID"}
  - {name: Optional Parameters Length, short: Opt Param Len, bits: 8, about: "Size in bytes of the optional parameters (such as capabilities) that follow"}
  - {name: Optional Parameters, bytes: var, about: "Optional parameters, such as capabilities"}
```

**Hard failures are easy.** On a direct copper or fiber link, pulling the cable drops carrier, and the interface goes down. With fast external fallover (tear down an eBGP session the moment its interface goes down), the session drops at once. How quickly that happens depends on the platform; RFC 7938 says a failed fiber link is often detected in milliseconds ([RFC 7938 §7.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.1)). With one session per direct point-to-point link, as in this design, the port itself becomes the failure detector.

**Soft failures are the problem.** A unidirectional optical fault, a patch switch in between failing silently, or a wedged routing process all leave carrier up. With the `30 s / 90 s` timers that RFC 4271 §10 suggests, traffic hashes into a blackhole for up to 90 seconds. SR Linux 25.10 starts from a 90-second hold time ([data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang)); FRR 10.4 starts from 60 and 180 seconds, so its window is up to 180 ([FRR source, bgpd.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h)).

Tightening BGP timers to `3 s / 9 s` cuts that window tenfold. Because BGP negotiates the lower value, configuring it on the leaves lowers both ends automatically. Going lower than `3 s / 9 s` in BGP itself runs into limits: RFC 7938 §7.1 notes that on many implementations the minimum configurable hold time is three seconds. In this lesson's reasoning, such short timers also leave little room for a busy router to delay a `KEEPALIVE` without flapping every BGP session at once.

For sub-second detection without risking control-plane flaps, fabrics pair moderate BGP timers with **BFD** (RFC 5880). BFD runs lightweight hellos in hardware or a dedicated fast path. When a set number of hellos in a row go missing (three in this lesson's examples), it tells BGP at once.

BFD starts from two observations. Ethernet has no built-in alarm like those of Synchronous Optical Network (SONET) links. And routing protocols' own hellos took at least a second to notice a failure, which is a lot of lost data at gigabit speeds. BFD is one small mechanism that every protocol can share, rather than a fast hello in each. It is also meant to run in the forwarding hardware where possible, so that it tests the path packets really take ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1), [§2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2)).

BFD isn't free. It's one more feature that every switch must support, which RFC 7938 notes adds requirements to vendor software and possibly hardware ([RFC 7938 §7.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.1)). And timers set too tight turn a busy moment into an outage. If BFD sessions drop while the ports stay up and error-free, suspect the timers or the load on the switch before you suspect the cable.

<details class="deeper"><summary>Going deeper: the BFD control packet and its timers</summary>

A BFD control packet is 24 bytes. For a single-hop session it is sent in User Datagram Protocol (UDP) to destination port 3784 (RFC 5881 §4, §5). Its IP Time to Live is 255, so a receiver can reject anything that crossed a router. Its main fields (RFC 5880 §4.1):

| Field | Size | Meaning |
|---|---|---|
| Version, Diagnostic | 3 + 5 bits | version 1; a code saying why the session last went down (1 = detection time expired, 3 = neighbor signaled down) |
| State | 2 bits | 0 AdminDown, 1 Down, 2 Init, 3 Up: the sender's view of the session |
| Detect Mult | 8 bits | how many intervals the receiver may miss before declaring down |
| My / Your Discriminator | 32 bits each | session IDs, so many sessions can share one address pair |
| Desired Min TX, Required Min RX | 32 bits each | intervals in microseconds |

The detection time on one side is the remote side's Detect Mult times the agreed interval, where the agreed interval is the larger of "how fast the remote wants to send" and "how fast I can receive". With 300 ms both ways and a multiplier of 3, the answer is 900 ms. A session comes up through a three-way handshake: Down → Init when it hears a Down peer, Init → Up when it hears a peer in Init or Up.

On hardware switches BFD can run on the line card or in the forwarding chip; on FRR it runs in the `bfdd` daemon, in software, unless you hand the work to a separate BFD data plane (FRR calls this distributed BFD; [FRR BFD documentation](https://docs.frrouting.org/en/stable-10.4/bfd.html)). In this lesson's reasoning, that is why a software router can't safely go as low as a hardware switch: a scheduling hiccup in `bfdd` looks the same as a dead link.

Dave Katz and Dave Ward wrote RFC 5880, published in June 2010. The two observations it starts from, and the wish for one mechanism to share, are theirs ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)).

</details>

```show
title: Hold-time negotiation in OPEN, then a silent failure
text: leaf1 proposes 9 s, spine1 proposes 90 s; later leaf1's packets to spine1 vanish while the link stays up.
simplifies: "One session. The silent failure was made with tc netem (100% loss on leaf1's side of the link) for this capture; TCP's own acknowledgments and a connection collision on reconnect are left out."
scene:
  type: ladder
  from: "two throwaway runs of dc-leaf-spine-underlay-fast-failover, captures on leaf1 and spine1 e1-1"
  parties: [{leaf1: "leaf1 (AS 65101)"}, {spine1: "spine1 (AS 65001)"}]
start: {mark: {leaf1: {text: "configured hold 9 s", tone: info}, spine1: {text: "configured hold 90 s", tone: muted}}}
simulate:
  - caption: "Each side proposes its own hold time in its OPEN message: spine1 90 s, leaf1 9 s."
    send:
      - {from: spine1, to: leaf1, label: "OPEN: hold time 90 s", time: "+13 ms", pdu: {proto: BGP OPEN, My AS: "65001", Hold Time: 90 s}, tag: [Hold Time]}
      - {from: leaf1, to: spine1, label: "OPEN: hold time 9 s", time: "+24 ms", pdu: {proto: BGP OPEN, My AS: "65101", Hold Time: 9 s}, tag: [Hold Time]}
  - caption: "Both pick the smaller value, 9 s, and send a KEEPALIVE every third of it, 3 s. Setting the timer on the leaf alone tightened both ends: spine1 reports negotiated-hold-time 9 with 90 still configured."
    send:
      - {from: leaf1, to: spine1, label: KEEPALIVE, time: "+25 ms"}
      - {from: spine1, to: leaf1, label: KEEPALIVE, time: "+37 ms"}
    mark: {leaf1: {text: "hold 9 s, every 3 s", tone: ok}, spine1: {text: "hold 9 s, every 3 s", tone: ok}}
  - caption: "Later, in a second run. Times from here count from the last KEEPALIVE spine1 hears from leaf1. 1.7 s after it, everything leaf1 sends toward spine1 starts to vanish, yet ethernet-1/1 still shows oper state up: no carrier loss, nothing tears the session down."
    send:
      - {from: leaf1, to: spine1, label: "KEEPALIVE (the last one heard)", time: "0 s"}
    mark: {leaf1: {text: "link up, sends lost", tone: warn}}
  - caption: "spine1 keeps sending KEEPALIVEs, and they arrive, but leaf1's TCP acknowledgments don't come back. spine1's TCP sends the same KEEPALIVE five more times, further apart each time."
    send:
      - {from: spine1, to: leaf1, label: "KEEPALIVE (unacknowledged)", time: "+3.04 s"}
      - {from: spine1, to: leaf1, label: "same KEEPALIVE, 5th TCP retry", time: "+6.39 s"}
  - caption: "No message from leaf1 for 9 s: spine1's hold timer expires. It sends a NOTIFICATION, Hold Timer Expired, and closes the connection. Both sides drop to connect, and every route through this link is withdrawn. With BFD at 300 ms x 3 this would have taken under a second."
    send:
      - {from: spine1, to: leaf1, label: "NOTIFICATION: Hold Timer Expired", time: "+8.66 s", pdu: {proto: BGP NOTIFICATION, Error: 4 Hold Timer Expired}, tag: [Error]}
    mark: {leaf1: {text: "connect (down)", tone: bad}, spine1: {text: "connect (down)", tone: bad}}
  - caption: "spine1 retries TCP every 1 to 8 s. Once the loss is removed, its next SYN is answered and fresh OPEN messages bring the session back up, 28 s after the last KEEPALIVE."
    send:
      - {from: spine1, to: leaf1, label: "TCP SYN, answered at last", time: "+27.96 s"}
      - {from: spine1, to: leaf1, label: "OPEN", time: "+27.96 s"}
    mark: {leaf1: {text: "established again", tone: ok}, spine1: {text: "established again", tone: ok}}
```

```quiz
question: "Why do fabrics pair BFD with 3 s / 9 s BGP timers rather than setting BGP itself to sub-second timers?"
choices:
  - text: "A brief CPU spike could delay a BGP KEEPALIVE and flap every session; BFD runs apart from BGP, in hardware or its own process"
    correct: true
    why: "BGP keepalives wait for the routing process. BFD is built for fast, steady hellos, though in software it too can be delayed if the timers are set too tight."
  - text: "BGP can't negotiate a hold time below 9 seconds"
    why: "BGP accepts hold times down to 3 seconds (or 0 for none); the problem is fragility, not a protocol limit."
  - text: "BFD replaces BGP's need for KEEPALIVEs entirely"
    why: "BGP still sends KEEPALIVEs; BFD only gives it a faster signal that the path is dead."
```

```quiz
question: "A cable is pulled on a direct leaf–spine link with default 30 s / 90 s timers and no BFD. How long until the session drops?"
choices:
  - text: "Milliseconds, because the interface loses carrier"
    correct: true
    why: "Losing carrier takes the interface down and the eBGP session over it with it; the hold timer only matters when carrier stays up."
  - text: "Up to 90 seconds, the hold time"
    why: "That's the soft-failure case, a one-way optic or wedged process, where the link still looks up."
  - text: "30 seconds, one keepalive interval"
    why: "Missing one keepalive never drops a session; and here the interface itself goes down first."
```

## Seen in a running lab

In `dc-leaf-spine-underlay-ecmp-multipath-relax`, the spines use different ASNs (`65001`,
`65002`), so `leaf1` depends on both knobs from this lesson. (On SR Linux 25.10 the first is already on by default, so the lab turns it off and on again to show its effect.)

```text
A:leaf1# info network-instance default protocols bgp afi-safi ipv4-unicast
    admin-state enable
    multipath {
        allow-multiple-as true
        ebgp {
            maximum-paths 2
        }
    }
```

With them set, both paths to `leaf2`'s server subnet are used:

```text
A:leaf1# show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24
...
Network: 192.168.2.0/24
Received Paths: 2
  Path 1: <Best,Valid,Used,>
    Route source    : neighbor 10.0.1.1
    Route Preference: MED is -, No LocalPref
    BGP next-hop    : 10.0.1.1
    Path            :  i [65001, 65102]
    Communities     : None
  Path 2: <Best,Valid,Used,>
    Route source    : neighbor 10.0.2.1
    Route Preference: MED is -, No LocalPref
    BGP next-hop    : 10.0.2.1
    Path            :  i [65002, 65102]
    Communities     : None
...
A:leaf1# show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
...
| 192.168.2.0/24             | 0     | bgp        | bgp_mgr              | True     | default  | 0       | 170        | 10.0.1.0/31 (in | ethernet-1/1.0  |                 |                 |
|                            |       |            |                      |          |          |         |            | direct/local)   | ethernet-1/2.0  |                 |                 |
|                            |       |            |                      |          |          |         |            | 10.0.2.0/31 (in |                 |                 |                 |
|                            |       |            |                      |          |          |         |            | direct/local)   |                 |                 |                 |
...
```

The two AS paths have the same length but different first ASNs, exactly the worked example above;
`Used` on both means both joined the ECMP group. The route table confirms it: one BGP route with two next hops, resolved
over the two directly connected `/31` uplinks `ethernet-1/1.0` and `ethernet-1/2.0`. Its preference
is `170`; `info from state network-instance default protocols bgp preference` shows that as this
leaf's value for both eBGP and iBGP. The same lab's neighbor detail shows
the default timers this lesson warns about, `keepalive-interval 30` and `hold-time 90`, both
configured and negotiated.

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| eBGP session is `established`, but `received-routes` and `sent-routes` are both `0` | Missing import/export policy (RFC 8212 default deny) | BGP peer-group policy configuration and neighbor route counts |
| Both spine sessions are `established` and BGP holds 2 valid paths, but the FIB installs only 1 next hop | `maximum-paths` is still `1`, or `allow-multiple-as` is `false` with unique spine ASNs | BGP multipath state and IPv4 route-table next hops |
| A spine shows a 3-hop `AS_PATH` (`[leaf, spine, leaf]`) for another rack's prefix | Leaf export policy is too broad (`accept-all`) and spines use unique ASNs | Spine BGP table `AS_PATH` and leaf `sent-routes` count |
| A single flow uses only one spine even with ECMP active | Normal 5-tuple hashing (not a fault) | Test with multiple parallel flows (different TCP ports) and compare uplink counters |
| Soft link failure blackholes traffic for 90 seconds | Default BGP `30 s / 90 s` timers with no BFD | Negotiated BGP hold time and BFD session state |

## Summary

- A Clos fabric replaces the spanning tree with routed links from every leaf to every spine. Nothing is blocked, and any two racks are exactly three switches apart.
- The fabric is worth its extra switches and cables only if the switches can use many equal paths at once. The oversubscription ratio, server-facing against spine-facing capacity, belongs in one place, the leaf.
- RFC 7938 runs eBGP on every leaf-spine link. Many failures then stay local, but a spine that loses its link to a leaf still has to tell the whole network.
- The ASN plan is a design choice. A shared spine ASN blocks valley routes by itself. Unique spine ASNs show which spine sent a route, but need multipath relax and a strict export policy on the leaves.
- Under RFC 8212 an eBGP session can be established and still carry no routes, until an import and an export policy are attached.
- BGP installs one best path unless you raise the maximum number of paths. Strict multipath also wants the same neighboring AS; multipath relax asks only for the same path length.
- A leaf hashes each packet's 5-tuple, so a flow stays on one uplink and in order. The hash doesn't know how big a flow is, so one large flow can fill one uplink.
- A dead port is noticed at once. When the port stays up, the hold timer decides, 90 or 180 seconds by default, so fabrics tighten the BGP timers and add BFD.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Clos fabric | A routed graph of two tiers in which every leaf connects to every spine | From Spanning Tree to a Clos fabric |
| East-west traffic | Traffic from server to server inside the building | From Spanning Tree to a Clos fabric |
| Oversubscription | A leaf's server-facing capacity compared with its spine-facing capacity | Scaling, oversubscription, and super-spines |
| Super-spine | A switch in the third tier that joins pods together | Scaling, oversubscription, and super-spines |
| Private ASN | An Autonomous System Number from a range reserved for use inside a network | Private ASN allocation schemes |
| Default deny (RFC 8212) | No routes are used from or sent to an external peer until policies are configured | RFC 8212: default deny on eBGP |
| Multipath relax | Lets paths of the same AS path length share traffic even when their ASN lists differ | ECMP, multipath relax, and 5-tuple hashing |
| 5-tuple | Source and destination address, protocol, source port and destination port; the usual input to the hash | How the forwarding plane picks an uplink |
| Valley route | A path that dips down through a leaf and climbs back up to a spine | Valley routes and BGP path hunting |
| Path hunting | Trying stale backup paths one after another before a dead prefix is withdrawn | Valley routes and BGP path hunting |
| Hold time | How long a router waits without hearing from its peer; the smaller proposal wins | Timers, hold-time negotiation, and fast failure detection |
| Bidirectional Forwarding Detection (BFD) | Lightweight hellos that tell BGP at once when a set number in a row go missing | Timers, hold-time negotiation, and fast failure detection |

## Check your understanding

1. A two-tier Clos fabric uses 64-port switches. Each leaf connects 16 ports to spines and 48 ports to servers. How many spines can the fabric hold, how many leaves at most, and what is the oversubscription ratio?

   <details class="deeper"><summary>Answer</summary>

   16 spines (one per leaf uplink), at most 64 leaves (one per spine port), and a 3:1 oversubscription ratio (48 server ports to 16 uplinks).

   </details>

2. `leaf1` learns `192.168.2.0/24` with `AS_PATH [65001, 65102]` from `spine1` and `[65002, 65102]` from `spine2`. You raise `ebgp maximum-paths` to `2` but leave multipath relax off. How many next hops enter `leaf1`'s FIB?

   <details class="deeper"><summary>Answer</summary>

   One. An equal `AS_PATH` length isn't enough for strict BGP multipath: here the neighboring AS differs too. Until multipath relax (`allow-multiple-as`) is enabled, `spine2` stays out of the FIB.

   </details>

3. Why does giving every spine the same ASN (`65000`) prevent valley routes without any export filter, whereas unique spine ASNs (`65001`, `65002`) require a leaf export policy?

   <details class="deeper"><summary>Answer</summary>

   With a shared spine ASN, any route reflected from `spine1` through `leaf1` to `spine2` carries `65000` in its `AS_PATH`, so `spine2` drops it via standard BGP loop detection. With unique spine ASNs, `spine2` (`65002`) does not see its own ASN in `[65101, 65001, 65102]` and accepts the valley route unless `leaf1`'s export policy blocks re-advertisement.

   </details>

4. `leaf1` proposes a BGP hold time of `9 s` and `spine1` proposes `90 s`. What hold time and keepalive interval do they negotiate?

   <details class="deeper"><summary>Answer</summary>

   Hold time `9 s` and keepalive interval `3 s` (one-third of the lower proposed hold time, per RFC 4271 §4.4 and §10).

   </details>

## Where you'll see this

- `dc-leaf-spine-underlay-ebgp-underlay`: bringing up the two-tier Clos fabric and RFC 8212 eBGP policies.
- `dc-leaf-spine-underlay-ecmp-multipath-relax`: observing strict BGP multipath reject different spine ASNs, then enabling `allow-multiple-as` and testing 5-tuple hashing.
- `dc-leaf-spine-underlay-valley-routes`: inspecting a live 3-hop valley route on `spine2` and eliminating it with `export-local`.
- `dc-leaf-spine-underlay-fast-failover`: negotiating `3 s / 9 s` BGP timers and running a spine link failure drill.
- `dc-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021.html): Using 31-Bit Prefixes on IPv4 Point-to-Point Links
- [Clos, C., "A Study of Non-Blocking Switching Networks"](https://archive.org/details/bstj32-2-406), Bell System Technical Journal, volume 32, number 2, March 1953: crosspoint counts, the three-stage design and the non-blocking rule
- [Al-Fares, M., Loukissas, A., and Vahdat, A., "A Scalable, Commodity Data Center Network Architecture"](http://ccr.sigcomm.org/online/files/p63-alfares.pdf), ACM SIGCOMM 2008 (Association for Computing Machinery, Special Interest Group on Data Communication): §2.1.3 ECMP and flow sizes, §2.2 the fat-tree (credited to Leiserson, 1985), its cost estimate, and rearrangeably non-blocking
- [Gangidi, A., and Zeng, J., "RoCE networks for distributed AI training at scale"](https://engineering.fb.com/2024/08/05/data-center-engineering/roce-network-distributed-ai-training-at-scale/), Engineering at Meta, August 2024, Routing section: ECMP and low flow entropy, more flows through queue pair scaling
- [Sinha, S., Kandula, S., and Katabi, D., "Harnessing TCP's Burstiness with Flowlet Switching"](http://conferences.sigcomm.org/hotnets/2004/HotNets-III%20Proceedings/sinha.pdf), Workshop on Hot Topics in Networks (HotNets) 2004: the flowlet
- [Greenberg, A., et al., "VL2: A Scalable and Flexible Data Center Network"](https://www.cs.princeton.edu/courses/archive/fall10/cos597B/papers/vl2-sigcomm09.pdf), SIGCOMM 2009: Microsoft Research's Clos design
- [Singh, A., et al., "Jupiter Rising: A Decade of Clos Topologies and Centralized Control in Google's Datacenter Network"](https://conferences.sigcomm.org/sigcomm/2015/pdf/papers/p183.pdf), SIGCOMM 2015: why Google chose Clos fabrics and its own control plane (§5.1)
- [Introducing data center fabric, the next-generation Facebook data center network](https://engineering.fb.com/2014/11/14/production-engineering/introducing-data-center-fabric-the-next-generation-facebook-data-center-network/), Engineering at Meta, November 2014: limits of large cluster switches, starting at 4:1, BGP with a central controller, flow balance
- [Labovitz, C., Ahuja, A., Bose, A., and Jahanian, F., "Delayed Internet Routing Convergence"](https://conferences.sigcomm.org/sigcomm/2000/conf/paper/sigcomm2000-5-2.pdf), SIGCOMM 2000: how long BGP can hunt for a path
- [Lapukhov, P., and Premji, A., draft-lapukhov-bgp-routing-large-dc-00](https://datatracker.ietf.org/doc/draft-lapukhov-bgp-routing-large-dc/00/), July 2012: the first version of what became RFC 7938
- RFC 2991, Multipath Issues in Unicast and Multicast Next-Hop Selection: [§2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2) why packets of one flow stay on one path, [§4](https://www.rfc-editor.org/rfc/rfc2991.html#section-4) modulo-N hashing and how many flows move
- RFC 4271, A Border Gateway Protocol 4 (BGP-4): [§4.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.1) message header format, [§4.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2) OPEN and hold time, [§4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.4) KEEPALIVE, [§6.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-6.2) OPEN message error handling, [§8.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-8.2.2) the session state machine, [§9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2) one best route per prefix, [§9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2) best-path tie-breakers, [§9.2.1.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2.1.1) MRAI, [§10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10) BGP timers and suggested defaults
- [RFC 5004 §3](https://www.rfc-editor.org/rfc/rfc5004.html#section-3): Avoid BGP Best Path Transitions from One External to Another
- Bidirectional Forwarding Detection (BFD), RFC 5880: [§1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1) why it was needed, [§2](https://www.rfc-editor.org/rfc/rfc5880.html#section-2) design
- [RFC 5880 §4.1](https://www.rfc-editor.org/rfc/rfc5880.html#section-4.1): Bidirectional Forwarding Detection (BFD)
- RFC 5881, BFD for IPv4 and IPv6 (Single Hop): [§4](https://www.rfc-editor.org/rfc/rfc5881.html#section-4) UDP port, [§5](https://www.rfc-editor.org/rfc/rfc5881.html#section-5) TTL 255
- [RFC 6996 §5](https://www.rfc-editor.org/rfc/rfc6996.html#section-5): Autonomous System (AS) Reservation for Private Use; [§4](https://www.rfc-editor.org/rfc/rfc6996.html#section-4) removing private numbers before the Internet
- RFC 7938, Use of BGP for Routing in Large-Scale Data Centers: [§1](https://www.rfc-editor.org/rfc/rfc7938.html#section-1) a small team and a large network, [§2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-2.1) traffic patterns, [§2.5](https://www.rfc-editor.org/rfc/rfc7938.html#section-2.5) requirements, [§3.2.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-3.2.2) Clos properties, [§3.2.3](https://www.rfc-editor.org/rfc/rfc7938.html#section-3.2.3) five-stage Clos and oversubscription, [§4.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-4.1) problems with spanning tree, [§4.3](https://www.rfc-editor.org/rfc/rfc7938.html#section-4.3) routed designs with an IGP, [§5.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.1) why eBGP, and valley routes, [§5.2.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.1) ASN plan, [§5.2.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.2) ASN reuse, [§5.2.3](https://www.rfc-editor.org/rfc/rfc7938.html#section-5.2.3) next hops and why not to summarize, [§6.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.2) multipath, [§6.3](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.3) and [§6.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-6.4) weighted and consistent hashing, [§7.1](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.1) fault detection, [§7.2](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.2) the advertisement timer and withdrawals, [§7.4](https://www.rfc-editor.org/rfc/rfc7938.html#section-7.4) how far a failure spreads
- [RFC 8212 §3](https://www.rfc-editor.org/rfc/rfc8212.html#section-3): Default External BGP (EBGP) Route Propagation Behavior without Policies; [§1](https://www.rfc-editor.org/rfc/rfc8212.html#section-1) why the default changed
- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950.html): Advertising IPv4 Network Layer Reachability Information (NLRI) with an IPv6 Next Hop
- [RFC 9815](https://www.rfc-editor.org/rfc/rfc9815.html): BGP Link State (BGP-LS) Shortest Path First (SPF) Routing, the variant itself
- [RFC 9816 §4](https://www.rfc-editor.org/rfc/rfc9816.html#section-4): Usage and Applicability of BGP Link State (BGP-LS) Shortest Path First (SPF) Routing in Data Centers
- [FRR 10.4 BGP documentation](https://docs.frrouting.org/en/stable-10.4/bgp.html): route selection and multipath rules, RFC 8212 enforcement per profile, default advertisement interval, unnumbered peers
- [FRR 10.4 BFD documentation](https://docs.frrouting.org/en/stable-10.4/bfd.html): the BFD daemon and distributed BFD
- [FRR 10.4 source, bgpd/bgpd.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h): default hold time 180 and keepalive 60 seconds
- [SR Linux 25.10.1 BGP data model](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-bgp.yang), Nokia: defaults for eBGP policy, multipath, hold time and advertisement interval
- [ip-nexthop(8), iproute2](https://man7.org/linux/man-pages/man8/ip-nexthop.8.html): nexthop objects and `type resilient` groups
- [Linux kernel ip-sysctl documentation](https://docs.kernel.org/networking/ip-sysctl.html): `fib_multipath_hash_policy` and `fib_multipath_hash_fields`
