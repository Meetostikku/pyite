# From two sites to many: overlay topologies and routes

## Introduction

**What this lesson is about.** `wan-sd-wan-by-hand` built a Software-Defined Wide Area Network (SD-WAN) between two sites: a tunnel over
each link, probes, and a script that moves voice when a path goes bad. Two sites need two tunnels. A company
with fifty branches needs a plan: which sites get tunnels to which, which ports may pair, where each edge
learns the routes to the others, how segments stay apart, what the tunnels cost in packet size, and who
types all of it. This lesson is about everything but the last question. The next,
`wan-reading-overlay-control`, is about the last.

Every number below is either worked out from a formula on the page, read
from the `wan-overlay-mesh` labs' own files and recorded output, or quoted from a named source.

**Where it came from.** The reading `wan-reading-sd-wan` tells where SD-WAN came from and where it
is used today; this lesson adds the story of the standards it borrows from. The vendor-neutral
words in the first part come from MEF 70.2, which dates from October 2023; the MEF Forum renamed
itself the Mplify Alliance in June 2025 ([Mplify](https://www.mplify.net/about-mef)).

The Border Gateway Protocol (BGP) design in "Where routes come from" follows Request for Comments
(RFC) 10090 (Informational, November 2026). It was written by Dunbar of Futurewei and four
co-authors in the Internet Engineering Task Force's (IETF) BGP Enabled ServiceS working group
([IETF Datatracker: RFC 10090](https://datatracker.ietf.org/doc/rfc10090/)).

Most of the other mechanisms here are older than SD-WAN and were built for other networks: path
Maximum Transmission Unit (MTU) discovery in 1990, Network Address Translation (NAT) in 1994, route
reflection in 1996, tunnels on demand with the Next Hop Resolution Protocol (NHRP) in 1998, and
carrier Virtual Private Networks (VPNs) in 1999. Each one's story is in a "Going deeper" fold in the
part that teaches it.

**Where this lesson fits.** This is the third lesson of the SD-WAN overlays module, after the lab
`wan-sd-wan-by-hand`. The next reading, `wan-reading-overlay-control`, is about the controller that
types the plan in. The `wan-overlay-mesh` series then builds each topology here, from
`wan-overlay-mesh-hub-spoke` to `wan-overlay-mesh-mtu`.

## Before you start

- `wan-reading-sd-wan`: the parts of an SD-WAN, tunnels over each transport, and what a WireGuard packet adds.
- Border Gateway Protocol (BGP): sessions between Autonomous Systems (ASes), the AS path, and the next hop.
- Network Address Translation (NAT): a device that lets many hosts share one public address.

## The standard words for the same picture

Every vendor names the parts of an SD-WAN differently. The MEF Forum, an industry group,
wrote a vendor-neutral standard, MEF 70.2, with one set of words. This
course uses them where it helps to compare products.

| MEF 70.2 term | What it is | In the `wan-overlay-mesh` labs |
|---|---|---|
| SD-WAN Edge | the network functions between the site's Local Area Network (LAN) and its underlay links | `hq`, `hub2`, `br1`…`br4` |
| Underlay Connectivity Service (UCS) | a service that connects sites, or a site and the Internet, that the SD-WAN runs over; "for example, a private IP Service" | `mpls` and `inet`, the two providers |
| Tunnel Virtual Connection (TVC) | a point-to-point forwarding relationship between two edges, over one UCS, or over two Internet UCSs | one WireGuard interface pair, such as `wgm-br1` on `hq` and `wgm-hq` on `br1` |
| Path | one TVC, or a chain of TVCs, between two edges | `br1` to `br2` through `hq` is a path of two TVCs |
| Virtual Topology | which sites may forward to which, for some application flows | the intent's `topology:` line |

Two details of these definitions shape everything below. A TVC lives inside one underlay: there is no
tunnel from `br1`'s private WAN port to `br2`'s broadband port, because the private WAN has no route to the
Internet. The exception is the Internet itself: a branch on one Internet provider can reach a branch on
another, so MEF lets a TVC join two Internet services.

And a Path can be longer than one tunnel, which is
how hub and spoke works.

The LAN of each site is called a Subscriber Network in MEF 70.2; this course keeps
saying LAN.

```mermaid
flowchart LR
  subgraph b1[branch 1]
    l1[LAN] --- e1[SD-WAN Edge]
  end
  subgraph b2[branch 2]
    e2[SD-WAN Edge] --- l2[LAN]
  end
  e1 -- "TVC over the private WAN" --- e2
  e1 -- "TVC over the Internet" --- e2
  e1 -. "no TVC: private WAN port to Internet port" .- e2
```

```show
title: Two edges, two underlays, two TVCs
text: Step through which tunnels can exist between br1 and br2, in MEF 70.2's words.
simplifies: One pair of sites from the wan-overlay-mesh labs; the tunnel handshakes and BGP are left out.
stage:
  nodes:
    pc1: {at: [80, 440], kind: host, label: "pc1 (LAN)"}
    br1: {at: [180, 250], label: "br1 (SD-WAN Edge)"}
    mpls: {at: [500, 70], kind: cloud, label: "mpls (a UCS)"}
    inet: {at: [500, 430], kind: cloud, label: "inet (a UCS)"}
    br2: {at: [820, 250], label: "br2 (SD-WAN Edge)"}
    pc2: {at: [920, 440], kind: host, label: "pc2 (LAN)"}
  links:
    - pc1-br1
    - {br1-mpls: 172.16.1.2}
    - {br1-inet: 203.0.113.2}
    - {mpls-br2: 172.16.2.2}
    - {inet-br2: 203.0.113.6}
    - br2-pc2
simulate:
  - caption: "br1's private WAN port reaches br2's private WAN port across the mpls provider: one TVC, the interface wgm-br2 on br1."
    send:
      - {path: [br1, mpls, br2], label: "TVC 1: wgm-br2", color: "#1c7ed6"}
  - caption: "br1's Internet port reaches br2's Internet port across inet: a second TVC, wgi-br2. Same two edges, a different underlay."
    send:
      - {path: [br1, inet, br2], label: "TVC 2: wgi-br2", color: "#1c7ed6"}
  - caption: "A tunnel from br1's private WAN port to br2's Internet address 203.0.113.6 can't exist: the mpls provider has no route to it."
    send:
      - {path: [br1, mpls], label: "→ 203.0.113.6", color: "#c92a2a", drop: "no route"}
  - caption: "In the end the pair has exactly two TVCs, one per shared UCS, and pc1's packets to pc2 take a Path of one TVC over either. That is what the tunnel formulas below count."
    send:
      - {path: [pc1, br1, inet, br2, pc2], label: "Path: 1 TVC", color: "#2b8a3e"}
```

```quiz
question: "br5 has broadband only; br1 has a private line to mpls and broadband. How many TVCs can br1 and br5 have between them, by MEF 70.2's definition?"
choices:
  - text: "One, over the Internet"
    correct: true
    why: "A TVC runs inside one UCS, or between two Internet UCSs. br5 has no port on mpls, so only the Internet pair is possible."
  - text: "Two, one per transport on br1"
    why: "br1's private WAN port would need a peer port on mpls; br5 has none, and mpls has no route to the Internet."
  - text: "None, because they don't share every transport"
    why: "They need to share one UCS (or both be on the Internet), not all of them."
```

## Topologies: who gets a tunnel to whom

Every overlay topology is a trade-off between two competing pressures: keeping paths short so
branch-to-branch traffic does not detour through a distant hub, and keeping the number of tunnels
small enough that edges, probes, and security policies remain manageable. Choosing a topology means
deciding where you want to pay that cost.

### Full mesh

In a full mesh every edge has a tunnel to every other edge on every transport they share. Every path is one
tunnel long: branch to branch traffic goes straight there. The cost is the count. For n sites on k
transports, the number of tunnels is

    k · n(n − 1) / 2

| Sites (n) | Tunnels, 1 transport | Tunnels, 2 transports | Interfaces on each edge, 2 transports |
|---|---|---|---|
| 4 | 6 | 12 | 6 |
| 10 | 45 | 90 | 18 |
| 50 | 1,225 | 2,450 | 98 |
| 200 | 19,900 | 39,800 | 398 |

The count grows with the square of the number of sites. Every tunnel needs keys on both ends, a peer
entry with an address and port, a routing session or a route, and probes if paths are measured. Adding the
fifty-first branch means touching all fifty other edges.

Nobody does that by hand; a controller removes
the typing cost, but it cannot remove the runtime cost. On 200 sites with two transports, every small
branch appliance still holds 398 tunnels, runs 398 sessions of keepalives or of Bidirectional Forwarding Detection (BFD, a fast test that a path still works), and processes probes for
peers it may never talk to. Worse, a compromised branch has direct encrypted paths to every other site.

### Hub and spoke

In hub and spoke every branch (a spoke) has tunnels only to the hub. For n sites, one of them the hub, on
k transports:

    k · (n − 1)

Fifty sites on two transports need 98 tunnels in all, and each branch holds two. Adding a branch touches the
new branch and the hub. The price is the path: branch to branch traffic crosses the hub, two tunnels and two
underlay trips. If both branches are in Chicago and the hub is in Dallas, every packet goes to Dallas and
back. The hub's links carry all branch-to-branch traffic as well as their own, and if the hub fails, branches
reach nobody.

A second hub, with every branch tied to both, removes that single point of failure. It doubles the branch
tunnels and adds the hubs' own link: 2 · k · (n − 2) + k. Fifty sites, two of them hubs, on two transports:
2 · 2 · 48 + 2 = 194 tunnels, each branch holding four. Cisco's design guide makes the same kind of
choice for controllers, which run "in an active/active fashion" with each edge connected to two.

MEF 70.2 calls a topology where some sites (roots) reach everyone and the others (leaves) reach only the
roots a rooted-multipoint Virtual Topology. Its example is a store chain whose point-of-sale traffic may go
only to the data center: there, the limited path is the point.

### Regional hubs

Regional hubs sit between the two. Sites are grouped into regions; inside a region the sites form a full
mesh (or a hub and spoke), and only the hubs of different regions have tunnels to each other. Fifty sites in
five regions of ten, with one hub per region, on two transports:

- inside each region: 2 · 10 · 9 / 2 = 90 tunnels, so 450 for five regions
- between the hubs: 2 · 5 · 4 / 2 = 20 tunnels
- in all: 470 tunnels, against 2,450 for a full mesh and 98 for one hub

Traffic in a region goes straight; traffic between regions crosses two hubs (branch, its hub, the other hub,
the other branch). That fits a company whose branches mostly talk to sites nearby, where the long trip is a
long trip anyway; `sdwan-reading-design` takes the same idea to several continents.

```show
title: The same branch-to-branch packet in three topologies
text: Step through where a packet from branch 1 to branch 2 goes in each topology.
simplifies: One transport, four sites; hub2 is the second region's hub, only used in the last step.
stage:
  nodes:
    hq: {at: [500, 60], label: hub (region A)}
    br1: {at: [120, 250], label: branch 1}
    br2: {at: [880, 250], label: branch 2}
    br3: {at: [500, 440], label: branch 3 (region B)}
    hub2: {at: [880, 440], label: hub2 (region B)}
  links:
    - {hq-br1: tunnel}
    - {hq-br2: tunnel}
    - {br1-br2: tunnel}
    - {hq-hub2: tunnel}
    - {hub2-br3: tunnel}
simulate:
  - caption: Hub and spoke. branch 1 has a tunnel only to the hub, so the packet crosses two tunnels and the hub routes it.
    send:
      - {path: [br1, hq, br2], label: "branch 1 → branch 2", color: "#e8590c"}
  - caption: Full mesh. branch 1 has its own tunnel to branch 2, one tunnel and no hub.
    send:
      - {path: [br1, br2], label: "branch 1 → branch 2", color: "#2b8a3e"}
  - caption: Regional hubs. branch 1 and branch 2 are in region A and meshed; branch 3 is in region B, so a packet to it crosses both hubs.
    send:
      - {path: [br1, br2], label: "same region", color: "#2b8a3e"}
      - {path: [br1, hq, hub2, br3], label: "to region B", color: "#1971c2"}
```

### Comparing them

| | Full mesh | Hub and spoke | Regional hubs |
|---|---|---|---|
| Tunnels, 50 sites, 2 transports | 2,450 | 98 | 470 (five regions of ten) |
| Tunnels on one branch edge | 98 | 2 | 18 |
| Branch to branch, same region | 1 tunnel | 2 tunnels via the hub | 1 tunnel |
| Branch to branch, other region | 1 tunnel | 2 tunnels via the hub | 3 tunnels via both hubs |
| A hub fails | nothing changes | all branch-to-branch traffic stops | that region's links to others stop |
| Where to inspect all traffic | nowhere | the hub | the hubs, for traffic between regions |

The last row is why hub and spoke is not only for small networks. A segment whose traffic must pass a
firewall, such as guest Wi-Fi in `wan-overlay-mesh-segments`, can be hub and spoke while staff traffic is
meshed in the same overlay: MEF's Virtual Topology is per application flow for this reason.

### Tunnels on demand

A fourth answer avoids choosing: start as hub and spoke, and build a direct tunnel between two branches only
when they start talking, then tear it down when they stop. Dynamic Multipoint Virtual Private Network
(DMVPN) does this with the Next Hop Resolution Protocol (NHRP): the hub tells a branch the other branch's
underlay address, and the first packets go through the hub while the direct tunnel comes up. `wan-dmvpn-*`
in the `wan-vpn` module builds it. The cost is a moment of extra delay for the first packets and state that
changes all day, which makes "why did this call go through the hub?" harder to answer.

<details class="deeper"><summary>Going deeper: where NHRP came from</summary>

NHRP is older than SD-WAN. Its RFC, 2332, was published in April 1998 by Luciani of Bay Networks,
Katz of Cisco and three co-authors. It was written for Non-Broadcast, Multi-Access (NBMA)
subnetworks, ones that cannot broadcast, such as X.25, so a station uses NHRP to find the NBMA
address of the next hop toward a destination ([RFC 2332](https://www.rfc-editor.org/rfc/rfc2332.html)).

</details>

```quiz
question: "60 sites on 2 transports: six regions of ten, each meshed inside, one hub per region, the six hubs meshed. How many tunnels?"
choices:
  - text: "570"
    correct: true
    why: "Each region: 2 · 10 · 9 / 2 = 90, so 540 for six. Between the hubs: 2 · 6 · 5 / 2 = 30. 540 + 30 = 570, against 3,540 for one full mesh of 60."
  - text: "540"
    why: "That is the six regional meshes only; the hubs still need their own mesh, 2 · 6 · 5 / 2 = 30 more."
  - text: "3,540"
    why: "That is a full mesh of all 60 sites, 2 · 60 · 59 / 2: what regions are there to avoid."
```

```quiz
question: "In hub and spoke, what happens to branch-to-branch traffic when the hub fails?"
choices:
  - text: "It stops, unless the branches also have tunnels to a second hub"
    correct: true
    why: "Every branch-to-branch path crosses the hub. A second hub, with every branch tied to both, gives each pair another path of two tunnels."
  - text: "The branches build direct tunnels automatically"
    why: "Only a design with tunnels on demand or a mesh does that, and both need something still working to tell them where the other branch is."
  - text: "Nothing changes, because the underlay is still up"
    why: "The underlay is up, but the branches have no tunnel to each other and no route over it."
```

## Transport colors: which ports may pair

The tunnel formulas assume an edge only pairs a port with a peer's port on the same kind of transport. Left
alone, products don't assume that. Cisco Catalyst SD-WAN, for one, gives every WAN port a **color**, a fixed
keyword that names the kind of transport (`mpls`, `biz-internet`, `lte`, `private1`…), and its design guide
calls one edge's port on one transport a transport locator, identified by the edge's system IP address, the
color and the encapsulation. By default, the guide says, an edge tries to connect to every remote transport
locator over each of its own transports, "including" those "that belong to other transports marked with
different colors".

Every attempt between a private line and broadband fails, as the MEF definitions predicted, and keeps
failing. Why would a product try cross-color pairs by default? The guide gives one reason: it "is helpful
when you have different Internet transports at different locations" that "should communicate directly with
each other". Two different color labels do not always mean unreachable networks.

Between a private line and broadband, though, those attempts can never succeed. The guide's answer is the **restrict** keyword on a color, "commonly used on private
transports to prevent forming sessions with public transports". The labs' controller does the same without
a keyword: it builds a tunnel only between two sites' ports on the same transport (`configs/ctl.sh` skips
a peer that isn't on it) and names it by that transport, `wgm-*` for the private WAN and `wgi-*` for the
Internet. No edge ever tries a pairing that can't work.

Color also decides which address a tunnel aims at. Colors are either private (`mpls`, `metro-ethernet`,
`private1` to `private6`) or public (the rest). Between two private colors each side uses the peer's own
interface address; when a public color is involved, it uses the peer's public address, "the Post-NAT address
detected by" the controller that edges first contact. That is the address at which an edge behind NAT
(next section) is reached.

```show
title: br1 tries every port on br2, then only matching colors
text: Step through an edge's tunnel attempts with no restriction, and with restrict on the private color.
simplifies: Two sites, two transports; colors named as in Cisco Catalyst SD-WAN, addresses from the wan-overlay-mesh labs. Attempts are drawn as one packet each.
stage:
  nodes:
    br1: {at: [150, 250], label: br1}
    mpls: {at: [500, 70], kind: cloud, label: "color mpls"}
    inet: {at: [500, 430], kind: cloud, label: "color biz-internet"}
    br2: {at: [850, 250], label: br2}
  links:
    - br1-mpls
    - br1-inet
    - mpls-br2
    - inet-br2
start:
  ports:
    br1:mpls: {text: mpls, tone: info}
    br1:inet: {text: biz-internet, tone: info}
simulate:
  - caption: "Same color, same transport: br1's mpls port reaches br2's mpls port (172.16.2.2), and its biz-internet port reaches br2's (203.0.113.6). Two tunnels come up."
    send:
      - {path: [br1, mpls, br2], label: "mpls → mpls", color: "#2b8a3e"}
      - {path: [br1, inet, br2], label: "inet → inet", color: "#2b8a3e", at: 0.3}
  - caption: "With no restriction br1 also tries the cross pairs: its mpls port toward br2's Internet address, its Internet port toward br2's private address. Neither underlay has a route to the other's addresses."
    send:
      - {path: [br1, mpls], label: "→ 203.0.113.6", color: "#c92a2a", drop: "no route"}
      - {path: [br1, inet], label: "→ 172.16.2.2", color: "#c92a2a", drop: "no route", at: 0.3}
  - caption: "restrict on the mpls color: br1 now pairs mpls only with mpls. The cross pairs are never tried."
    ports:
      br1:mpls: {text: mpls restrict, tone: ok}
  - caption: "In the end br1 holds the two tunnels the formula counts and makes no attempts that can't work. The labs' wgm/wgi names do the same job."
    send:
      - {path: [br1, mpls, br2], label: "wgm-br2", color: "#2b8a3e"}
      - {path: [br1, inet, br2], label: "wgi-br2", color: "#2b8a3e", at: 0.3}
```

<details class="deeper"><summary>Going deeper: carrier, and colors in RFC 10090</summary>

Two private ports are sometimes joined through NAT after all, for example two private networks of different
providers that are joined at a gateway. Cisco's guide gives each port a **carrier** setting for that: "if the
carrier setting is the same between the interfaces, the private IP address is used between them", and if it
differs, the public one.

Request for Comments (RFC) 10090 (*BGP Usage for SD-WAN Overlay Networks*) carries the same kind of tag in BGP: in §5.3 an edge
advertises its WAN ports with "associated Color values", so receivers know which port belongs to which
transport. The RFC doesn't define the values; each network chooses its own.

</details>

```quiz
question: "50 sites, every edge on mpls and broadband, a full mesh, no restrict. How many tunnel attempts does one edge make, and how many can come up?"
choices:
  - text: "196 attempts, 98 can come up"
    correct: true
    why: "Each of 49 peers has 2 ports and br1 has 2: 2 × 2 = 4 pairings per peer, 196 in all. Only the 2 same-color pairings per peer work, 98."
  - text: "98 attempts, all of them come up"
    why: "That is the restricted case. By default an edge tries every remote port over each of its transports, cross pairs included."
  - text: "2,450 attempts"
    why: "That is the number of working tunnels in the whole network, not attempts from one edge."
```

## A branch behind NAT

A branch on broadband often has a private address behind the provider's NAT, like `br3` behind `nat3` in the
labs. A NAT creates a mapping when an outbound packet leaves the branch, and a mapping expires after a quiet
period without packets ([RFC 4787 §4.1 and §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.1)). The branch can open tunnels out, but nobody
can open one in: the NAT device drops unsolicited packets that match no mapping. Three operational rules
follow directly from that behavior and shape every topology:

- The NATed branch has to send first, and keep sending so the mapping stays: WireGuard's `PersistentKeepalive`
  is set on the NATed end only, 25 seconds in the labs, the interval `wg(8)` suggests.
- Its peers learn its outside address and port from the packets it sends, so they leave its endpoint empty.
- Two branches both behind NAT can't reach each other at all without help (a relay, or a hub, or tricks to
  open both mappings at once). The lab's controller leaves that pair out of a full mesh and says why; Cisco's
  guide says the same: sites "which cannot connect directly should be set up to reach each other through the
  data center or other centralized site".

`wan-wireguard-roaming` showed the mechanism on two hosts; `wan-overlay-mesh-hub-spoke` uses it at a branch.

The "tricks to open both mappings at once" are called **hole punching**: a public server that both
ends have registered with tells each the other's outside address, and both send to it at about the
same time, so each one's outgoing packet makes the mapping that lets the other's in. It works through
many NATs but not all ([Ford et al., 2005](https://www.usenix.org/legacy/event/usenix05/tech/general/full_papers/ford/ford_html/)).

<details class="deeper"><summary>Going deeper: where NAT and hole punching came from</summary>

NAT was meant to be temporary. Egevang and Francis proposed it in RFC 1631, in May
1994, as "another short-term solution", address reuse, for the address depletion and routing scale problems its introduction names ([RFC 1631](https://www.rfc-editor.org/rfc/rfc1631.html)).
It stayed, and RFC 4787 (January 2007), by Audet of Nortel
Networks and Jennings of Cisco, notes that NAT implementations "vary widely" (§2) and sets requirements so that applications such as
multimedia communications and online gaming work consistently ([RFC 4787](https://www.rfc-editor.org/rfc/rfc4787.html)).

Hole punching is younger. RFC 5128 (March
2008, Srisuresh, Ford and Kegel) says Kegel first described it, in July 1999 ([RFC 5128](https://www.rfc-editor.org/rfc/rfc5128.html)).
Ford, Srisuresh and Kegel's 2005 paper found that about 82% of the NATs they tested supported it for
UDP ([Ford et al., 2005](https://www.usenix.org/legacy/event/usenix05/tech/general/full_papers/ford/ford_html/)).

</details>

```show
title: hq can't call br3; br3 calls hq
text: Step through the first packets between the hub and the branch behind NAT.
simplifies: The Internet tunnel only; addresses and ports from wan-overlay-mesh-hub-spoke. The handshake is shown as two messages.
stage:
  nodes:
    br3: {at: [80, 250], label: "br3 192.168.3.2"}
    nat3: {at: [340, 250], label: "nat3 203.0.113.10"}
    inet: {at: [620, 250], kind: cloud, label: inet}
    hq: {at: [900, 250], label: "hq 198.51.100.2"}
  links:
    - br3-nat3
    - nat3-inet
    - inet-hq
simulate:
  - caption: "hq has br3's key but no endpoint: there is nothing to aim at, and a packet to nat3's address would match no mapping."
    send:
      - {path: [hq, inet, nat3], label: "→ br3?", color: "#c92a2a", drop: "no mapping"}
  - caption: "br3 sends first. nat3 rewrites the source to its own address and makes a mapping; hq learns 203.0.113.10:52000 from this packet."
    send:
      - {path: [br3, nat3, inet, hq], label: "Initiation", color: "#1c7ed6", pdu: {proto: "WireGuard Initiation", Src address: "203.0.113.10", Src port: "UDP 52000", Dst port: "UDP 52003"}, new: [Src address]}
  - caption: "hq answers to the address it learned. nat3 has the mapping, so the reply reaches br3."
    send:
      - {path: [hq, inet, nat3, br3], label: "Response", color: "#1c7ed6"}
  - caption: "br3 sends a keepalive every 25 seconds, so nat3 never forgets the mapping. In the end the tunnel stays up even when nobody at br3 is talking."
    send:
      - {path: [br3, nat3, inet, hq], label: "keepalive", color: "#1c7ed6"}
```

```quiz
question: "A new branch br5 is also behind NAT. The intent asks for a full mesh. What happens to traffic between br3 and br5?"
choices:
  - text: "It goes through a site both can reach, such as hq: neither can be called first, so there is no direct tunnel"
    correct: true
    why: "Each NAT drops packets that match no mapping, and each branch's only way to make one is to send to a known address. So the pair goes through the hub."
  - text: "They build a direct tunnel; whoever sends first wins"
    why: "Whoever sends first sends to the other's NAT, which has no mapping for it and drops the packet."
  - text: "Keepalives every 25 seconds let them reach each other"
    why: "Keepalives keep an existing mapping alive. They can't make the first mapping on the far NAT."
```

## Where routes come from

Tunnels are only links. An edge also needs to know which LAN is behind which tunnel. There are two families
of answers.

### Routing over the overlay

Run a routing protocol over the tunnels, as you would over any links. RFC 10090 describes how to do it
with BGP, as a standards-based alternative to what "may otherwise be exchanged
using proprietary SD-WAN control plane mechanisms" (its abstract).

Its model: each edge advertises its
"client routes", the prefixes of its LANs. A BGP **route reflector** (RR), a router that passes on the routes
it learns from its clients, sends each edge's updates to the others. The SD-WAN controller chooses the RR,
which is often part of it. The RFC lists what that buys:

- the RR authenticates peers, so each edge needs one trusted session instead of one per peer
- the RR passes an edge's updates "only to other edges within the same SD-WAN VPN", so segments stay apart
- Route Targets, as in a Multiprotocol Label Switching (MPLS) Virtual Private Network (VPN), mark which
  segment a route belongs to
- BGP attributes can carry each edge's underlay ports and tunnel parameters, so peers learn where to build
  tunnels from the same updates

The RFC notes that "a hub-and-spoke overlay model … can be manageable" in small networks, and that larger
ones need these mechanisms.

The labs use a simpler version of the same idea: eBGP (external BGP, between different ASes)
over every tunnel, one AS per site. The hub's BGP passes a branch's routes on to other branches, because
eBGP always does, and a route's AS path shows which sites it came through. With regional hubs the AS path
grows by one hub per region crossed.

This design keeps one protocol, the one `wan-sd-wan-by-hand` used, and makes
every hop visible in the AS path; the table shows what it gives up.

| | eBGP between sites (the labs) | internal BGP (iBGP) through a route reflector (RFC 10090) |
|---|---|---|
| Sessions on a branch, hub and spoke | one per tunnel to the hub | one to the RR |
| Sessions on a branch, full mesh | one per tunnel | still one to the RR |
| Who stops a route reaching the wrong segment | each edge's configuration | the RR's policy |
| What a route's path shows | the sites it crossed (AS path) | the RR's cluster list and the originator |

In a full mesh the route reflector design wins clearly: a branch holds one BGP session, not 98. The tunnels
still exist; only the routing sessions are fewer.

Why did BGP need route reflectors in the first place?
Standard iBGP forbids a router from re-advertising a route learned from one internal peer to
another (RFC 4271 §9.2), unless it acts as a route reflector. RFC 4456 §1 describes the result: every
internal speaker must be fully meshed, which takes n(n − 1) / 2 sessions and "does not scale". Route
reflection lets a route reflector relay routes between its clients, and adds two optional attributes to
detect and avoid the loops that misconfigured reflectors can create (the fold below names them).

<details class="deeper"><summary>Going deeper: how a route reflector prevents loops (RFC 4456)</summary>

RFC 4456 §8 says that when a route is reflected, a misconfiguration can form route re-distribution loops.
It defines two optional non-transitive attributes to detect and avoid them:

- **ORIGINATOR_ID**: a 4-byte attribute created by a route reflector when it reflects a route, carrying the
  BGP Identifier of the route's originator in the local AS. A router that sees a route with its own BGP
  Identifier as the ORIGINATOR_ID should ignore it.
- **CLUSTER_LIST**: a sequence of 4-byte Cluster IDs. Each route reflector prepends its own Cluster ID
  when reflecting a route. If a reflector finds its own Cluster ID in the list, it should ignore the
  advertisement.

**Where it came from.** Route reflection came out of Cisco: Bates and Chandra published it as RFC 1966 in June
1996, and their introduction says the full mesh "clearly does not scale" given finite bandwidth and
router processing ([RFC 1966](https://www.rfc-editor.org/rfc/rfc1966.html)). RFC 4456 (April 2006), by
Bates, Chen and Chandra, replaced it; its design criteria, it says, were "motivated by operational
experiences of a very large and topology-rich network" ([RFC 4456 §3](https://www.rfc-editor.org/rfc/rfc4456.html#section-3)).

</details>

Here is what the labs' design looks like on `br1` in `wan-overlay-mesh-hub-spoke`, once `br2` has joined the
hub. You run `show ip bgp 10.2.0.0/24` in FRR's shell, `vtysh`; the argument is the prefix to show, `br2`'s
LAN. The output lists every path `br1` holds for it, one block per path.

```show
title: "Reading br1's routes to br2's LAN"
text: Step through the BGP table entry field by field.
simplifies: The two path blocks of the output; the header lines above them are trimmed.
scene: {type: terminal, host: "br1 (FRR)", prompt: "br1#", from: "wan-overlay-mesh-hub-spoke workbook, Part 2 output on br1"}
simulate:
  - caption: "Two paths, both with AS path 65100 65102: the route was made by AS 65102 (br2) and passed on by AS 65100 (hq). The hub is in the path."
    run:
      cmd: show ip bgp 10.2.0.0/24
      out: |2
          65100 65102
            10.201.0.2 from 10.201.0.2 (10.0.0.1)
              Origin IGP, valid, external, multipath, best (Older Path)
          65100 65102
            10.202.0.2 from 10.202.0.2 (10.0.0.1)
              Origin IGP, valid, external, multipath
      hl: {"65100 65102": info}
  - caption: "The next hops are hq's two tunnel ends: 10.201.0.2 over the private WAN, 10.202.0.2 over the Internet. Both came from the same router, ID 10.0.0.1."
    run: {hl: {"10.201.0.2 from 10.201.0.2": info, "10.202.0.2 from 10.202.0.2": info, "(10.0.0.1)": muted}}
  - caption: "Both are marked multipath, so br1 sends pc1's traffic to br2 over both transports. In the end br2's LAN is reachable, two tunnels away, through the hub."
    run: {hl: {"multipath, best (Older Path)": ok}}
```

<details class="deeper"><summary>Going deeper: more than one route reflector, and how fast a lost hub is noticed</summary>

**Several RRs.** One RR is a single point of failure for learning routes. RFC 10090 §1 allows for "a set of
distributed controller/RR instances" and leaves "the mechanisms for coordination and state synchronization
among multiple RR instances" out of scope. Products answer in their own way; Cisco's guide runs controllers
"in an active/active fashion", and by default each edge keeps sessions with two of them over each transport.
Edges that hold the same routes from two RRs lose nothing when one goes.

**How fast BGP notices.** A WireGuard interface has no link state: it stays up when the far end is gone. The
labs' edges run FRRouting (FRR), which resets an eBGP session when its interface goes down. Here that never
happens, and the session lasts until its hold timer runs out without a message from the peer (RFC 4271 §6.5).

FRR's traditional profile, which every lab configuration names (`frr defaults traditional`), keeps 60 seconds
between keepalives and a 180-second hold time (`bgpd/bgpd.h`, `bgpd/bgp_vty.h`); the labs set no other
timers. A hub that dies can take up to three minutes to be routed around. BFD (RFC 5880) over each tunnel
detects the loss far sooner; `wan-overlay-mesh-mtu` turns it on and times the failover.

</details>

```quiz
question: "On br1, the route to br3's LAN has AS path 65100 65200 65103 (hq is 65100, hub2 65200). Which sites does pc1's traffic to pc3 cross?"
choices:
  - text: "hq, then hub2, then br3"
    correct: true
    why: "Each eBGP site adds its AS in front as it passes a route on, so the AS path reads in the order a packet travels: hq first, br3 last."
  - text: "br3, then hub2, then hq"
    why: "That is the order the route traveled. Traffic flows the other way: toward the AS that made the route, which is last."
  - text: "Only hq; hub2 just relayed the route"
    why: "In the labs every site's BGP sets itself as the next hop, so hub2 also forwards the packets."
```

### Routes pushed by a controller

The other family has no routing protocol between edges at all. The controller knows every site's LANs (from
its intent or from reports), computes each edge's routes and pushes them, over a protocol of its own. That is
the "proprietary SD-WAN control plane" RFC 10090's abstract mentions.

It is simple to reason about, as the
controller's view is the network's view, but an edge that loses the controller can't learn anything new. BGP
over the overlay keeps working without the controller; `wan-reading-overlay-control` compares the two at
that moment.

The labs mix them: the controller generates the BGP configuration, BGP carries the routes.

## Segments: a tunnel set per segment, or a label inside one tunnel

A segment (also called a VPN, a virtual routing and forwarding instance (VRF) or a virtual network) is a set
of LANs that share one routing table and see no other: staff and guests, or payments and everything else.
Keeping segments apart over the overlay has two parts: the routes (who learns which LANs) and the packets
(how the far edge knows which table a packet belongs to).

The idea is borrowed from carriers, which keep their customers apart this way on a shared backbone
([RFC 4364](https://www.rfc-editor.org/rfc/rfc4364.html)).

<details class="deeper"><summary>Going deeper: where VRFs and carrier VPNs came from</summary>

Rosen and Rekhter of Cisco described BGP/MPLS VPNs
in RFC 2547 (March 1999), for an enterprise "outsourcing its backbone to a service provider"
([RFC 2547](https://www.rfc-editor.org/rfc/rfc2547.html)). RFC 4364 (February 2006) replaced it, and there
VRF stands for "VPN Routing and Forwarding table" ([RFC 4364](https://www.rfc-editor.org/rfc/rfc4364.html)).

</details>

For the routes, RFC 10090 §3.1.1 does what an MPLS VPN does: each segment is a VRF on every edge, and a
**Route Target** on each route "can differentiate the routes belonging to different SD-WAN VPNs". The RR
passes a route only to edges that import its Route Target.

For the packets there are two designs:

- **One tunnel set per segment.** Each segment gets its own tunnels, and the tunnel a packet arrives on says
  its segment. The labs do this, because a WireGuard packet has no field for a segment: guest tunnels are
  `gu<t>-<peer>`, enslaved to the `guest` VRF, with their own BGP instance (`wan-overlay-mesh-segments`).
  It costs no bytes, but multiplies the tunnel count by the number of segments meshed that way.
- **A label inside one tunnel.** One tunnel per peer carries every segment, and an inner header names the
  segment. It keeps the tunnel count, and costs the header's bytes on every packet.
  - RFC 10090 §6.1.2: one IP Security (IPsec) tunnel "can carry traffic for multiple client services", which are
    "distinguished using a unique key or identifier in the inner encapsulation header".
  - That can be an MPLS label (4 bytes, RFC 3032) or a GRE key (Generic Routing Encapsulation, a 4-byte
    header plus a 4-byte key, RFC 2784 and RFC 2890).
  - Cisco's overlay protocol likewise sends "VPN labels" in its route updates.

```show
title: Two ways to keep guests apart across one Internet link
text: Step through a staff packet and a guest packet in each design.
simplifies: br1 and br2 over one transport, addresses from wan-overlay-mesh-segments; the label design's header is shown, not its exact bytes.
stage:
  nodes:
    pc1: {at: [80, 100], kind: host, label: "pc1 (staff)"}
    g1: {at: [80, 400], kind: host, label: "g1 (guest)"}
    br1: {at: [330, 250], label: br1}
    br2: {at: [670, 250], label: br2}
    pc2: {at: [920, 100], kind: host, label: "pc2 (staff)"}
    g2: {at: [920, 400], kind: host, label: "g2 (guest)"}
  links:
    - pc1-br1
    - g1-br1
    - {br1-br2: Internet}
    - br2-pc2
    - br2-g2
simulate:
  - caption: "Tunnel per segment, as in the labs: staff traffic to 10.2.0.10 goes into wgi-br2, guest traffic to 10.102.0.10 into gui-br2. Two tunnels over the same Internet link."
    send:
      - {path: [pc1, br1, br2, pc2], label: "wgi-br2 (staff)", color: "#2b8a3e"}
      - {path: [g1, br1, br2, g2], label: "gui-br2 (guest)", color: "#e8590c", at: 0.3}
  - caption: "A guest packet to staff's 10.2.0.10 is looked up in VRF guest on br1, which has no route to it. It never reaches a staff tunnel."
    send:
      - {path: [g1, br1], label: "→ 10.2.0.10", color: "#c92a2a", drop: "no route in VRF guest"}
  - caption: "Label inside one tunnel: br1 adds a segment identifier inside the encryption, and br2 reads it to pick the guest table."
    send:
      - {path: [g1, br1, br2, g2], label: "one tunnel + label", color: "#e8590c", pdu: {proto: "Inner encapsulation", Segment id: "guest's label or key", Inner dst: "10.102.0.10"}}
  - caption: "In the end both designs keep guests out of the staff table. The tunnel-per-segment design pays in tunnels, the label design in bytes per packet and an encapsulation that has the field."
```

```quiz
question: "20 sites, 2 transports, a full mesh, and 3 segments that are all meshed. How many tunnels with one tunnel set per segment, and with a label inside one tunnel?"
choices:
  - text: "1,140 per segment, 380 with a label"
    correct: true
    why: "One mesh is 2 · 20 · 19 / 2 = 380 tunnels. A set per segment triples it, 1,140; the label design keeps 380 and adds the label's bytes to every packet."
  - text: "380 in both"
    why: "Only the label design shares tunnels between segments. With a tunnel set per segment each segment has its own 380."
  - text: "1,140 in both"
    why: "A label inside one tunnel lets the three segments share the same 380 tunnels."
```

## The overlay's packet-size cost

Every tunnel packet carries extra headers, so the largest packet a tunnel can take, its Maximum Transmission
Unit (MTU), is smaller than its underlay's. `wan-reading-sd-wan` counted WireGuard's: 60 bytes with an IPv4
outer header, 80 with IPv6. Linux gives a new WireGuard interface an MTU of 1500 minus the worst case, 80:
**1420** (the kernel's `drivers/net/wireguard/device.c`: the 32-byte data-message overhead, an 8-byte User Datagram Protocol (UDP)
header and a 40-byte IPv6 header).

The labs create their tunnels with `ip link add … type wireguard` and set
no MTU, so every tunnel in `wan-overlay-mesh` is 1420.

Hosts on the LAN still send up to 1500 bytes, because each host knows the MTU of its own local
Ethernet link, not the tighter tunnel MTU further along the path. When a packet bigger than 1420 reaches an
edge, one of three things happens:

- **Path MTU discovery works.** The packet has "don't fragment" (DF) set, as most Transmission Control Protocol (TCP) traffic does. The edge
  drops it and returns an Internet Control Message Protocol (ICMP) message, "fragmentation needed", with the
  MTU 1420 (RFC 1191). The host sends smaller packets from then on.
- **A black hole.** Path MTU discovery needs those ICMP errors to get back, but RFC 2923 notes that firewalls are often
  misconfigured to suppress all ICMP messages. The host never learns, keeps sending 1500
  bytes, and they keep vanishing. Pings and the start of a connection are small and work; the first full-size
  packet never arrives. RFC 2923 §2.1 describes this "black hole" and says that hosts that detect it and
  fall back to smaller packets may leave the problem unnoticed and unfixed.
- **MSS clamping on the edge avoids both.** In the TCP handshake, each host
  announces its Maximum Segment Size (MSS), the most data it accepts in one packet.
  - The MSS is the local MTU minus 40 bytes, for the minimum 20-byte IPv4 and 20-byte TCP headers: 1460 bytes
    on standard Ethernet (RFC 879; RFC 9293 §3.7.1).
  - With clamping, the edge rewrites that MSS in transit to the tunnel MTU minus 40: 1380. Neither end then
    sends a TCP packet too big for the tunnel, whether ICMP gets through or not.
  - On Linux it is the nftables rule `tcp flags syn tcp option maxseg size set rt mtu` (nft(8)), which
    `wan-overlay-mesh-mtu` uses, or the older iptables rule `TCPMSS --clamp-mss-to-pmtu` (iptables-extensions(8)).
  - The trade-off is scope: MSS exists only in TCP, so clamping does nothing for UDP
    or QUIC traffic. QUIC endpoints can probe the path size themselves (RFC 9000 §14).

The topology changes how the cost adds up. A hub decrypts each packet and encrypts it again for the next
tunnel, so hub and spoke pays the overhead once per tunnel, never twice in one packet. A segment label inside
the tunnel adds its bytes on top, and a tunnel inside another tunnel adds both headers: RFC 10090 §6.3.2 asks
operators to "take encapsulation overhead and MTU considerations into account". `wan-overlay-mesh-mtu` makes
the black hole and fixes it with MSS clamping.

<details class="deeper"><summary>Going deeper: where path MTU discovery and the MSS came from</summary>

Path MTU discovery's RFC 1191 (November 1990), by Mogul of Digital Equipment
Corporation's Western Research Laboratory and Deering, was a product of the IETF MTU Discovery Working
Group. It credits Geof Cooper with first suggesting the mechanism, and points to Kent and Mogul's 1987
paper "Fragmentation Considered Harmful" for the case against fragmenting ([RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html)).
The MSS option is older still: Postel's RFC 879, of November 1983, set the default MSS at 536
bytes, the 576-byte default datagram minus the two 20-byte headers ([RFC 879](https://www.rfc-editor.org/rfc/rfc879.html)).

</details>

```show
title: A 1500-byte packet meets a 1420-byte tunnel
text: Step through path MTU discovery working, failing, and MSS clamping.
simplifies: One tunnel from br1 to br2 over IPv4; the LANs have an MTU of 1500. Retries and timers are not shown.
stage:
  nodes:
    pc1: {at: [60, 250], kind: host, label: pc1}
    br1: {at: [280, 250], label: br1}
    inet: {at: [500, 250], kind: cloud, label: inet}
    br2: {at: [720, 250], label: br2}
    pc2: {at: [940, 250], kind: host, label: pc2}
  links:
    - {pc1-br1: MTU 1500}
    - br1-inet
    - inet-br2
    - {br2-pc2: MTU 1500}
start:
  ports:
    br1:inet: {text: wgi-br2 1420, tone: info}
simulate:
  - caption: "pc1 sends a 1500-byte packet with DF set. It doesn't fit br1's 1420-byte tunnel, and br1 may not fragment it, so br1 drops it."
    send:
      - {path: [pc1, br1], label: "1500 B, DF", color: "#e8590c", drop: "1500 > 1420"}
  - caption: "br1 tells pc1 why: ICMP fragmentation needed, MTU 1420. pc1 sends 1420-byte packets from then on, and they pass."
    send:
      - {from: br1, to: pc1, label: "ICMP: MTU 1420", color: "#1c7ed6"}
      - {path: [pc1, br1, inet, br2, pc2], label: "1420 B", color: "#2b8a3e", at: 0.6}
  - caption: "If a firewall drops that ICMP message, pc1 never learns. It keeps sending 1500 bytes and every one is dropped: a black hole."
    send:
      - {from: br1, to: pc1, label: "ICMP: MTU 1420", color: "#c92a2a", drop: "ICMP filtered"}
  - caption: "With MSS clamping, br1 rewrites pc1's SYN from MSS 1460 to 1380. In the end no TCP packet of the connection is larger than 1380 + 40 = 1420, with or without ICMP."
    send:
      - {path: [pc1, br1, inet, br2, pc2], label: "SYN, MSS 1380", color: "#2b8a3e", pdu: {proto: "TCP SYN", MSS: "1460 → 1380"}, new: [MSS]}
```

```quiz
question: "Over the overlay, ping and SSH logins work, but a file copy stalls as soon as it starts. Which is the most likely cause, and the fix that works even if ICMP stays blocked?"
choices:
  - text: "A path MTU black hole; clamp the TCP MSS on the edges"
    correct: true
    why: "Small packets fit the 1420-byte tunnel, the first full-size data packets don't, and the ICMP that would say so is lost. A clamped MSS keeps TCP's packets small from the first SYN."
  - text: "Packet loss on the underlay; steer the copy to the other transport"
    why: "Loss would hurt pings and SSH too, and would slow the copy, not stop it at the first big packet."
  - text: "A missing route; add the LAN to BGP"
    why: "With no route, ping and SSH would fail too."
```

## Two edges at one site

A site whose only edge fails is cut off, however many lines it has. Important sites get two edges, and Cisco's
guide recommends a second edge "for redundancy". In the formulas, each edge counts as a site of its own: a
branch with two edges, each on both transports, holds twice the tunnels to each hub.

When each edge has only one of the site's lines, losing one edge also loses one transport. A **cross-link**
between the two edges fixes that: each edge reaches the other's line through it. Cisco calls it extending
the transport locator: the extensions "allow each WAN Edge router to access the opposite transport". The LAN side, how hosts find the
working edge (the Virtual Router Redundancy Protocol, VRRP, with tracking), is in `sdwan-reading-design`,
"Two edges at one site"; `sdwan-dual-edge` builds it.

```show
title: Two edges, one line each, and a cross-link
text: Step through a site with two edges losing one line, without and with the cross-link.
simplifies: One hub on both transports; the LAN side (VRRP) is left out.
stage:
  nodes:
    hq: {at: [500, 50], label: hq (hub)}
    mpls: {at: [220, 230], kind: cloud, label: mpls}
    inet: {at: [780, 230], kind: cloud, label: inet}
    ea: {at: [220, 430], label: "edge A (mpls)"}
    eb: {at: [780, 430], label: "edge B (inet)"}
  links:
    - mpls-hq
    - inet-hq
    - ea-mpls
    - eb-inet
    - {ea-eb: cross-link}
simulate:
  - caption: "Each edge has one tunnel to hq, over its own line: A over mpls, B over inet."
    send:
      - {path: [ea, mpls, hq], label: "A: wgm-hq", color: "#1c7ed6"}
      - {path: [eb, inet, hq], label: "B: wgi-hq", color: "#1c7ed6", at: 0.3}
  - caption: "Edge A fails. Without a cross-link the site keeps only B and the Internet: the private line is still up but nobody can use it."
    links: {ea:mpls: down}
    send:
      - {path: [eb, inet, hq], label: "B only", color: "#e8590c"}
  - caption: "Back to normal, now with the cross-link: each edge also builds a tunnel over the other's line, B through A to mpls, A through B to inet."
    links: {ea:mpls: up}
    send:
      - {path: [eb, ea, mpls, hq], label: "B via A", color: "#2b8a3e"}
      - {path: [ea, eb, inet, hq], label: "A via B", color: "#2b8a3e", at: 0.3}
  - caption: "In the end each edge holds two tunnels to hq instead of one. Losing either edge now leaves the other with tunnels over both lines, so the site keeps both transports."
```

```quiz
question: "A branch has two edges with one line each and a cross-link, so each edge has tunnels over both transports. The hub has both transports. How many tunnels does the branch hold to the hub?"
choices:
  - text: "4"
    correct: true
    why: "Each edge counts as its own site in the formula: 2 transports × 1 hub = 2 tunnels per edge, 4 for the branch."
  - text: "2"
    why: "That is one edge on both transports, or two edges without the cross-link, one tunnel each."
  - text: "8"
    why: "Each edge pairs its port on a transport with the hub's port on the same transport: 2 per edge, not 4."
```

## What goes wrong and how you'd see it

- **A missing tunnel in a mesh.** One pair has no tunnel, so their traffic takes a path through a hub or a
  third site. Nothing is down; `traceroute` shows an extra hop. Count interfaces on each edge against the
  formula.
- **A hub that can't carry the load.** In hub and spoke, the hub's broadband carries all branch-to-branch
  traffic twice (in and out). Its links fill first; branches see delay to each other, not to head office.
- **A dead hub that still looks alive.** A tunnel stays up when the far end is gone, so BGP keeps its routes
  through the hub until the hold timer runs out, three minutes with FRR's defaults, unless BFD runs.
- **Asymmetric paths.** With two transports and a mesh, a packet may go over the private WAN and its answer
  over broadband. That is fine for routing and breaks stateful firewalls that see only one direction.
- **A NATed branch nobody can reach.** Its keepalive is missing or longer than the NAT's timeout: the tunnel
  works while the branch is talking and dies after a quiet minute.
- **Big transfers stall, small packets don't.** A path MTU black hole: MSS clamping on the edges is missing.

`traceroute -n <address>` (on a host, `-n` prints addresses without looking up names) lists every router a
packet crosses, so it shows the topology a packet really took. Here are the three topologies, each in its own
lab, from `pc1`.

```show
title: The same traceroute in three topologies
text: Step through pc1's traceroutes in three labs and count the transit hops.
simplifies: Three runs from three labs' workbooks, trimmed to the hop lines.
scene: {type: terminal, host: "pc1", prompt: "$"}
simulate:
  - caption: "Hub and spoke (wan-overlay-mesh-hub-spoke), to pc2: after br1 (10.1.0.1) comes 10.201.0.2, hq's end of br1's tunnel. One transit hop, the hub."
    run:
      cmd: traceroute -n 10.2.0.10
      from: "wan-overlay-mesh-hub-spoke workbook, Part 2"
      out: |2
         1  10.1.0.1  1.728 ms
         2  10.201.0.2  4.163 ms
         3  10.201.0.5  4.075 ms
         4  10.2.0.10  3.834 ms
      hl: {"10.201.0.2": warn}
  - caption: "Full mesh (wan-overlay-mesh-full-mesh), to pc2: br1 sends straight into its tunnel to br2, whose end is 10.201.1.5. No transit hop."
    run:
      cmd: traceroute -n 10.2.0.10
      from: "wan-overlay-mesh-full-mesh workbook, Part 1"
      out: |2
         1  10.1.0.1  0.037 ms
         2  10.201.1.5  0.802 ms
         3  10.2.0.10  0.993 ms
      hl: {"10.201.1.5": ok}
  - caption: "Regional hubs (wan-overlay-mesh-regional-hubs), to pc3 in region B: hq (10.202.0.2), then hub2 (10.201.0.41), then br3. In the end, two transit hops, as the AS path 65100 65200 65103 said."
    run:
      cmd: traceroute -n 10.3.0.10
      from: "wan-overlay-mesh-regional-hubs workbook, Part 2"
      out: |2
         1  10.1.0.1  0.199 ms
         2  10.202.0.2  6.559 ms
         3  10.201.0.41  6.636 ms
         4  10.202.3.40  7.350 ms
         5  10.3.0.10  7.361 ms
      hl: {"10.202.0.2": warn, "10.201.0.41": warn}
```

```quiz
question: "The intent says full mesh, but pc1's traceroute to pc2 shows hq's tunnel address as hop 2. What do you check first?"
choices:
  - text: "Whether br1 and br2 have their direct tunnels and BGP sessions to each other"
    correct: true
    why: "Traffic falls back to the path through hq when the direct pair is missing: a tunnel never built, never handshaked, or with no BGP session over it."
  - text: "Whether hq is overloaded"
    why: "Load would show as delay, not as hq appearing in the path."
  - text: "The tunnel MTU"
    why: "An MTU problem drops big packets; it doesn't change which routers a packet crosses."
```

## Security lens

- **Every edge in a full mesh trusts every other.** A compromised branch has direct tunnels to every site.
  Hub and spoke lets a firewall at the hub see and filter branch-to-branch traffic; a mesh needs that filter on
  every edge.
- **The route reflector or controller decides who learns what.** RFC 10090 puts segment isolation in the
  RR's policy and its Route Targets: an error there leaks routes between segments everywhere at once. Its
  configuration deserves review like a firewall rule set. A tunnel set per segment adds a second wall: a
  leaked route still needs a tunnel in the right VRF.
- **Every edge listens on the Internet.** Each tunnel endpoint is a port open to the world. WireGuard sends no
  response to an unauthenticated packet, so it is "invisible to illegitimate peers and network scanners" (the
  WireGuard paper, §5.1), but the edge's other services must still be closed.
- **Blocking all ICMP is not free.** Dropping "fragmentation needed" makes black holes; allow that message, or
  clamp the MSS, rather than filtering ICMP wholesale.

## Summary

- A tunnel lives inside one underlay, or between two Internet services, so a private WAN port never pairs with a broadband port.
- A full mesh needs k · n(n − 1) / 2 tunnels for n sites on k transports. Hub and spoke with one hub needs k · (n − 1).
- A full mesh gives every pair a path of one tunnel. Hub and spoke sends all branch-to-branch traffic through the hub, which costs path length and makes the hub a point to inspect traffic and a point of failure.
- Regional hubs mesh the sites inside each region and join the regions at their hubs, so the tunnel count falls between the two.
- A branch behind NAT must send first and keep sending. Two branches that are both behind NAT need a relay, a hub or hole punching.
- Edges learn routes either from a routing protocol over the tunnels or from a controller that pushes them. The labs run eBGP between sites; RFC 10090 describes BGP through a route reflector.
- Segments stay apart either with a set of tunnels each, which multiplies tunnels, or with a label inside one tunnel, which costs bytes on every packet.
- A WireGuard tunnel's default MTU on Linux is 1420. When the ICMP message about a too-big packet is lost, big packets vanish, and clamping the TCP MSS to 1380 avoids that for TCP.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Underlay Connectivity Service (UCS) | A service that connects sites, or a site and the Internet, that the SD-WAN runs over | The standard words for the same picture |
| Tunnel Virtual Connection (TVC) | A point-to-point tunnel between two edges, over one UCS or two Internet UCSs | The standard words for the same picture |
| Path | One TVC, or a chain of them, between two edges | The standard words for the same picture |
| Full mesh | Every edge has a tunnel to every other edge on every transport they share | Topologies: who gets a tunnel to whom |
| Hub and spoke | Every branch has tunnels only to the hub | Topologies: who gets a tunnel to whom |
| Regional hub | The one site of a region that has tunnels to the other regions' hubs | Topologies: who gets a tunnel to whom |
| Color | A keyword on a WAN port that names its kind of transport | Transport colors: which ports may pair |
| Hole punching | Both ends behind NAT send at about the same time, with help from a public server, to open both mappings | A branch behind NAT |
| Route reflector (RR) | A BGP router that passes routes between its clients, so each edge needs one session instead of one per peer | Where routes come from |
| Segment | A set of LANs that share one routing table and see no other | Segments: a tunnel set per segment, or a label inside one tunnel |
| MSS clamping | An edge lowering the MSS in a TCP handshake to what its tunnel fits | The overlay's packet-size cost |
| Cross-link | A link between two edges at one site, so each can use the other's WAN line | Two edges at one site |

## Check your understanding

1. A company has 30 sites on two transports. How many tunnels does a full mesh need, and how many does hub and
   spoke with one hub need?

   <details class="deeper"><summary>Answer</summary>

   Full mesh: 2 · 30 · 29 / 2 = 870 tunnels. Hub and spoke: 2 · 29 = 58 tunnels.

   </details>

2. Two branches in the same city talk all day, and the hub is far away. Which topology change helps, and what
   does it cost?

   <details class="deeper"><summary>Answer</summary>

   A direct tunnel between them: a full mesh, a region with those two branches meshed, or tunnels on demand.
   It costs more tunnels (or, on demand, more changing state) and branch-to-branch traffic no longer passes the
   hub's firewall.

   </details>

3. Why is there no tunnel from one branch's private WAN port to another's broadband port, and what keeps an
   edge from trying?

   <details class="deeper"><summary>Answer</summary>

   A tunnel's packets travel over the underlay, and the private WAN has no route to broadband addresses: MEF
   70.2 defines a TVC within one underlay service, or between two Internet services. A product left alone may
   still try; restricting the private color (or, in the labs, pairing `wgm` only with `wgm`) stops it.

   </details>

4. You add a payments segment to a WireGuard overlay. Why does it need its own tunnels, and what would a
   label design cost instead?

   <details class="deeper"><summary>Answer</summary>

   WireGuard has no field for a segment, so only the tunnel a packet arrives on can say which table it
   belongs to: a set of tunnels per segment. A label inside one tunnel needs an inner encapsulation that has
   the field (an MPLS label or a GRE key) and costs its bytes on every packet, which lowers the usable MTU.

   </details>

## Where you'll see this

- `wan-overlay-mesh-hub-spoke`, `-full-mesh` and `-regional-hubs`: the three topologies built by hand at five
  sites, with the tunnel count and traceroute in each.
- `wan-overlay-mesh-controller`: the same tunnels generated from one intent file, and a topology change in one
  line.
- `wan-overlay-mesh-segments`: a guest segment with its own tunnels and its own topology beside the staff one.
- `wan-overlay-mesh-mtu`: the tunnel MTU, a path MTU black hole, MSS clamping, and BFD's failover time.
- `wan-reading-overlay-control`: what the controller does, and what edges do without it.
- `sdwan-reading-design` and `sdwan-dual-edge`: two edges at one site, and regions across continents.
- `wan-dmvpn-*` in `wan-vpn`: tunnels on demand with NHRP.
- `wan-reading-ipsec-ike` in `wan-vpn`: the IPsec tunnels most products use instead of WireGuard.

## Reference

- MEF 70.2, [*SD-WAN Service Attributes and Service Framework*](https://www.mplify.net/resources/mef-70-2-sd-wan-service-attributes-and-service-framework/) (October 2023): definitions of SD-WAN Edge, Underlay Connectivity Service, Tunnel Virtual Connection, Path; §7.13 and §9.6 Virtual Topology (multipoint-to-multipoint, rooted-multipoint)
- Mplify, [About Mplify](https://www.mplify.net/about-mef): "In June 2025, MEF Forum became Mplify Alliance"
- [RFC 10090](https://datatracker.ietf.org/doc/rfc10090/): *BGP Usage for Software-Defined WAN (SD-WAN) Overlay Networks*: abstract (proprietary control planes), §1 (distributed controller/RR instances), §3.1.1 (segments as VRFs, Route Targets), §5.1 (why BGP, the route reflector's role, hub and spoke in small networks), §5.3 (WAN ports with Color values), §6.1.2 (several client services in one IPsec tunnel, an identifier in the inner header), §6.3.2 (encapsulation overhead and MTU, NAT traversal)
- Cisco, [*Cisco Catalyst SD-WAN Design Guide*](https://www.cisco.com/c/en/us/td/docs/solutions/CVD/SDWAN/cisco-sdwan-design-guide.html): transport locators (TLOC), private and public colors, restrict, carrier, controller redundancy, a second WAN Edge, TLOC extension, NAT recommendations
- [RFC 4456](https://www.rfc-editor.org/rfc/rfc4456.html) §1 (the full-mesh scaling problem), §8 (ORIGINATOR_ID and CLUSTER_LIST): BGP route reflection; [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html) §9.2: no re-advertising internal-peer routes to internal peers
- [RFC 4364](https://www.rfc-editor.org/rfc/rfc4364.html): BGP/MPLS IP VPNs (Route Targets, VRFs)
- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html) §6.5: the BGP hold timer; FRR's defaults in [`bgpd/bgpd.h`](https://github.com/FRRouting/frr/blob/master/bgpd/bgpd.h) (`BGP_DEFAULT_KEEPALIVE` 60, `BGP_DEFAULT_HOLDTIME` 180) and `bgpd/bgp_vty.h` (the datacenter profile's 3 and 9)
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): BFD
- [RFC 3032](https://www.rfc-editor.org/rfc/rfc3032.html) §2.1 (the 4-byte MPLS label stack entry), [RFC 2784](https://www.rfc-editor.org/rfc/rfc2784.html) and [RFC 2890](https://www.rfc-editor.org/rfc/rfc2890.html) (GRE and its key field)
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html): path MTU discovery; [RFC 2923](https://www.rfc-editor.org/rfc/rfc2923.html) §2.1: the PMTUD black hole; [RFC 879](https://www.rfc-editor.org/rfc/rfc879.html) and [RFC 9293](https://www.rfc-editor.org/rfc/rfc9293.html) §3.7.1: the TCP MSS option and the 40 bytes of minimum IPv4 and TCP headers; [RFC 9000](https://www.rfc-editor.org/rfc/rfc9000.html) §14: QUIC datagram size and path MTU discovery; [RFC 4787](https://www.rfc-editor.org/rfc/rfc4787.html) §4.1, §4.3: NAT mappings and their timers
- [RFC 1191](https://www.rfc-editor.org/rfc/rfc1191.html) header and Acknowledgements: J. Mogul (DECWRL) and S. Deering, November 1990; "a product of the IETF MTU Discovery Working Group"; the mechanism "first suggested by Geof Cooper"; reference [5], Kent and Mogul, "Fragmentation Considered Harmful", 1987 (Going deeper: where path MTU discovery and the MSS came from)
- [RFC 879](https://www.rfc-editor.org/rfc/rfc879.html): J. Postel (ISI), November 1983, default MSS 536 from the 576-byte default datagram minus 20 + 20 (Going deeper: where path MTU discovery and the MSS came from)
- [RFC 1966](https://www.rfc-editor.org/rfc/rfc1966.html): *BGP Route Reflection: An alternative to full mesh IBGP*, T. Bates and R. Chandra (cisco Systems), June 1996, introduction; [RFC 4456](https://www.rfc-editor.org/rfc/rfc4456.html) header (T. Bates, E. Chen, R. Chandra, April 2006, obsoletes RFC 1966 and RFC 2796) and §3 (Going deeper: how a route reflector prevents loops)
- [IETF Datatracker: RFC 10090](https://datatracker.ietf.org/doc/rfc10090/): produced by the BGP Enabled ServiceS working group, from the Internet-Draft draft-ietf-bess-bgp-sdwan-usage; authors L. Dunbar (Futurewei), A. Sajassi, J. Drake, B. Najem, S. Hares (Introduction)
- [RFC 2547](https://www.rfc-editor.org/rfc/rfc2547.html): *BGP/MPLS VPNs*, E. Rosen and Y. Rekhter (Cisco Systems), March 1999, introduction; [RFC 4364](https://www.rfc-editor.org/rfc/rfc4364.html) (E. Rosen and Y. Rekhter, February 2006, obsoletes RFC 2547): "VPN Routing and Forwarding tables", or "VRFs" (Going deeper: where VRFs and carrier VPNs came from)
- [RFC 2332](https://www.rfc-editor.org/rfc/rfc2332.html): NHRP, J. Luciani (Bay Networks), D. Katz (cisco Systems), D. Piscitello, B. Cole, N. Doraswamy, April 1998, introduction (NBMA subnetworks such as X.25) (Going deeper: where NHRP came from)
- [RFC 1631](https://www.rfc-editor.org/rfc/rfc1631.html): *The IP Network Address Translator (NAT)*, K. Egevang and P. Francis, May 1994, abstract ("another short-term solution") and introduction (address depletion, scaling in routing); [RFC 4787](https://www.rfc-editor.org/rfc/rfc4787.html) header, abstract and §2 ("vary widely"): F. Audet (Nortel Networks) and C. Jennings (Cisco Systems), January 2007, BCP 127 (Going deeper: where NAT and hole punching came from)
- [RFC 5128](https://www.rfc-editor.org/rfc/rfc5128.html): P. Srisuresh, B. Ford, D. Kegel, March 2008; §3.3 and §3.3.1 (UDP hole punching through a public server); hole punching first described in Kegel, "NAT and Peer-to-Peer Networking", July 1999 (Going deeper: where NAT and hole punching came from)
- B. Ford, P. Srisuresh and D. Kegel, [*Peer-to-Peer Communication Across Network Address Translators*](https://www.usenix.org/legacy/event/usenix05/tech/general/full_papers/ford/ford_html/), USENIX Annual Technical Conference, 2005: abstract, about 82% of tested NATs support UDP hole punching (Going deeper: where NAT and hole punching came from)
- [iptables-extensions(8)](https://man7.org/linux/man-pages/man8/iptables-extensions.8.html): `TCPMSS --clamp-mss-to-pmtu`
- Linux [`drivers/net/wireguard/device.c`](https://github.com/torvalds/linux/blob/master/drivers/net/wireguard/device.c) (`wg_setup`: the default MTU, 1500 minus the overhead) and `messages.h` (`MESSAGE_MINIMUM_LENGTH`: the 16-byte header and 16-byte tag)
- [RFC 2332](https://www.rfc-editor.org/rfc/rfc2332.html): NHRP, used for tunnels on demand
- [wg(8)](https://man7.org/linux/man-pages/man8/wg.8.html): `persistent-keepalive` for an interface behind NAT
- J. A. Donenfeld, [*WireGuard: Next Generation Kernel Network Tunnel*](https://www.wireguard.com/papers/wireguard.pdf), §5.1 "Silence is a Virtue" (Security lens)
- Tunnel counts: from the formulas k · n(n − 1)/2, k · (n − 1) and 2 · k · (n − 2) + k, not from a product
