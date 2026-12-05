# The big labs: the life of a packet

Status: **Lab 3 and the viewer built** (2026-12-01: `labs/19-big-labs/03-three-data-centers`, 78 routers,
with `scripts/labgen` and `labctl/ui/viewer.html`); Labs 1 and 2 not started (after the release). Design
from 2026-12-01. Decided with the user: three labs, FRR and Linux only, as close to
real life as possible; showcase **and** tasks; a final course module; real applications, not simulated
traffic; the three-DC lab mixes fabric sizes; the viewer uses the story-sidebar layout, an "arrived vs
left" packet inspector and a start-up state where the map fills in (all below).

**First release: informational only (user, 2026-12-02).** The three labs ship with no challenges: each
starts healthy (the spec has no `overrides:` faults), its checks are all baselines, and it has no
solution. `scripts/test-labs.sh` treats a lab whose checks are all baselines as informational and
requires every check to pass. The challenges below are kept as design for a later release, built on the
`challenges:` list with a `setup:` per challenge (see "Challenge start state"); the removed checks,
faults and solutions are in git history (before the commit that descoped them).

## Why these three

They are where everything in the course meets: routing, BGP policy, MPLS/SR/SRv6, EVPN-VXLAN, QoS and
ECN, DNS and TCP. Each one shows real traffic end to end at a scale a learner never gets to touch at
home, on one laptop.

| Lab | Story | Nodes (FRR + hosts) | Size |
|---|---|---|---|
| **1. The Internet: from CDN to you** | A home user loads a web page served by an anycast CDN, across transit providers, an IXP and an access ISP | ~50 routers + ~20 hosts | M |
| **2. An AI data center** | A training job's collectives on a rail-optimized GPU fabric, with storage and a front-end network | ~30 routers + ~25 hosts | M |
| **3. Three data centers across the Internet** | Three sites of one company (2-, 3- and 4-tier fabrics) replicating and serving users through several ISPs | ~55 routers + ~15 hosts | M |

**Scale check (measured 2026-12-01):** a generated 100-router FRR eBGP fabric (384 links) deployed in 63 s
and converged within seconds on a Windows 11 laptop's 16 GB VM, at 61 MB per router (6.1 GB in all). So
each lab fits size M with room to spare; the limits are start-up time and CPU during convergence, not
memory.

## How a learner uses them

**The theme: the life of a packet.** Every flow follows one packet from where it's born (a home user's
browser, a GPU, a database) to where it lands, hop by hop through every network it crosses, with
everything that decided its path shown at each hop.

**What they are (user, 2026-12-01):** pseudo-real-life, full-scale demonstrations. Educational in a sense,
but mostly a place to **show off your skills**: no step-by-step workbook, little hand-holding. You get a
working Internet or data center, watch it run, then take on challenges on it the way an operator would.

Each lab has three parts, in the dedicated full-window viewer (ROADMAP: decided):

1. **Watch.** Predefined flows, each a short story with a start and an end. Seen three ways: drawn hop by
   hop on the map; live, from real captures on the routers it crosses; and as packets in flight you can
   stop and open (headers, labels, SIDs, VXLAN). At each hop, only the control-plane state that chose
   the path (the BGP route and its communities, the label, the VRF, the EVPN route).
2. **Investigate.** Guided questions answered from the live network ("why does this user reach the
   Frankfurt PoP and not London?"), with the commands to find out.
3. **Challenges.** Four to six per lab, graded by checks like every other lab: something breaks or a
   requirement changes, and you restore or improve service. Each states the goal and the symptom, not the
   fix or the commands (hints only on request); you choose how. Checks test the outcome (users reach the
   page, the hijack is dropped), not one particular config, so any working solution passes. Checks must
   still fail at the start and pass after the reference solution (`scripts/test-labs.sh`).

Flows and tasks are data in `lab.yaml` (as tests and checks are today), so more can be added without code.

## Lab 1: The Internet, from CDN to you

**The network** (each provider built the way real ones are; a provider may be smaller than life, never
simpler than life):

| Part | Routers | Inside |
|---|---|---|
| 3 tier-1 transit providers | 4 each | IS-IS + iBGP with route reflectors. Core transport differs: **MPLS LDP** (T1-A), **SR-MPLS** (T1-B), **SRv6** (T1-C). Full-mesh settlement-free peering between them |
| 2 regional (tier-2) providers | 3 each | OSPF + iBGP; buy transit from two tier-1s; sell to access ISPs |
| An IXP | route server + peering LAN (a Linux bridge) | Route server with communities for selective announcement; CDN, regionals and access ISPs peer here |
| 2 access (eyeball) ISPs | 3 each: edge/BNG, core, border | Home users on DHCP, **CGNAT** for IPv4 (Linux nftables), native **IPv6** |
| Anycast CDN | 3 PoPs, a router + a cache host each | The same prefix announced from all three PoPs; caches run a real web server with TLS; one **origin** behind a tier-1 |
| DNS | recursive resolver in each access ISP; authoritative for the CDN's zone | Real resolvers (unbound) and authoritative (nsd/knot) |
| RPKI | a validator feeding ROAs to the tier-1s and the IXP route server over RTR | ROV drops invalids |
| A misbehaving AS | 1 router | Announces a more-specific of the CDN's prefix (hijack) when a task turns it on |
| Home users | 4–6 hosts across both access ISPs | Browser-like clients (curl with timings), dual-stack |

**Flows:** loading a page (DNS lookup → anycast reaches the nearest PoP → TCP/TLS → HTTP from cache); a
cache miss fetching from the origin across transit; IPv6 vs IPv4 through CGNAT (happy eyeballs); peering
at the IXP vs paying for transit (local preference, communities); a provider's VPN customer carried over
MPLS and over SRv6.

**Tasks (draft):** stop the hijack (turn on ROV where it's missing); a PoP fails, users must land on the
next nearest within N seconds; steer traffic off a congested transit link with communities and
prepending; fix an access ISP's broken IPv6 so users stop falling back to CGNAT; make a regional ISP
peer at the IXP instead of paying transit.

### Lab 1 as built (2026-12-01)

`labs/19-big-labs/01-the-internet` (id `big-the-internet`), generated from its `spec.yaml` by `scripts/labgen`
with `internet_roles.py`. **70 FRR routers + 28 Linux hosts, 154 links, 14 ASes.** Grown from the draft in
widths, not in kinds of parts:

- **Tier-1s: 8 routers each** (4 P routers, `p1`/`p2` route reflectors; 4 PEs), IS-IS dual-stack. T1-A
  LDP (and an MPLS L3VPN for `acme`), T1-B SR-MPLS (prefix SIDs, SRGB 16000-23999), T1-C dual-stack with
  SRv6 locators and an SRv6 L3VPN for `globex` (Internet traffic crosses T1-C natively). The tier-1s
  peer in two places per pair (`pe3`, `pe4`).
- **3 regionals × 4 routers** (OSPF/OSPFv3, iBGP mesh), each buying from two tier-1s. **3 access ISPs ×
  6** (2 borders, 2 cores as route reflectors, 2 BNGs). BNGs: dnsmasq DHCP (added to `pyite/frr`),
  zebra router advertisements with RDNSS, nftables CGNAT to a /28. A resolver (unbound) per ISP.
- **2 IXPs**, each a Linux-bridge switch (a host node) and two FRR route servers with ROV.
  **CDN: 6 PoPs**, independent (no backbone), anycast 192.0.2.0/24 and 2001:db8:10::/48; caches run
  nginx with TLS (added to `pyite/host`) in front of the origin behind T1-B. `ns1` (origin LAN) and
  `ns2` (PoP 2) are authoritative for `shop.example`.
- **Policy everywhere is Gao-Rexford** with communities `x:100/200/300` and local preference
  200/150/100. ROV on the tier-1s, the route servers and Regionals 1 and 2. Dual-stack throughout; every
  infrastructure address has an IPv6 twin (`2001:db8:ffff::` + the IPv4 address).
- **The RPKI validator** (stayrtr, given a ROA list) has three NICs: T1-B's services LAN and both IXP LANs,
  so the route servers reach it without a route out of the IXP.
- **Challenges (5):** (1) a more-specific of the CDN's prefix spreads through the one regional without
  ROV (reference: ROV on Regional 3); (2) an access ISP's IPv6 isn't announced (happy eyeballs hides it);
  (3) a route leak (a regional sends one provider's routes to the other); (4) an MPLS VPN broken by a P
  router without LDP on one link; (5) a regional with an IXP port but no route-server sessions.
  "A PoP fails, users move" was left out: Lab 3's challenge 4 teaches the same health-tied announcement.
- **Multicast (added 2026-12-01, at the user's request: a receiver to join and prune, then PIM, anycast
  RP with MSDP, and inter-AS):** ISP 2 runs IPTV with PIM-SSM and IGMPv3 (a headend on `core2`
  sending 232.2.2.1-3, a set-top box per BNG). Regional 1 runs ASM with an anycast RP (198.18.64.100 on
  a dummy `rp` interface of `r1` and `r3`, MSDP peers; not a mesh group, which crashes FRR 10.4's pimd here, Gitea #56), a studio on `r2` (GLOP 233.251.243.1
  plus an admin-scoped 239.64.1.1) and a viewer on `r4`; three OSPF costs make the viewer's shared tree
  (via `r3`) and shortest-path tree (via `r1`) differ, so the switchover and RP-bit prune are visible.
  ISP 1 has its own RP (`border1`, IGMPv2 to the homes) and peers with `reg1-r3` on their transit link
  with PIM, MSDP (SA filter out: 239/8) and MBGP; unicast between them prefers IXP-1, which runs no PIM,
  so MBGP is what makes the channel arrive (`rpf-lookup-mode mrib-then-urib`). Receivers use a `tv`
  command (iperf joins). Eight flows: SSM join, the stream, a graft, a channel change (leave/prune), the
  shared-tree join, register and SA, the SPT switchover, the inter-AS join. FRR 10.4 checked first
  (mesh groups, `sa-filter`, ipv4 multicast SAFI, `rpf-lookup-mode`, extended access lists). In the
  deployed lab a mesh group crashed pimd (#56, worked around with plain peers), and an ipv4 multicast
  `network` is "inaccessible" the first time it is entered (#55): the init re-enters it a minute after boot.
  IPv6 multicast (pim6d, MLD) left out and said so.
- **Challenges (7, two over the 4-6 guideline because multicast was added to a finished lab):** the five
  above, plus (6) one ISP 2 neighbourhood never gets a channel and (7) ISP 1's homes never get the
  studio's channel although the MSDP session to ISP 1 is up.
- **Honest limits** in the workbook: documentation address ranges, no DNS root, a given ROA list,
  self-signed certificates (`curl -k`); multicast is 16 kbit/s per channel, IPv4 only, no IGMP snooping,
  and inter-domain ASM with MSDP is mostly found in research and education and wholesale networks.

## Lab 2: An AI data center

**The network:** a rail-optimized GPU cluster, the way large training clusters are built.

| Part | Size | Inside |
|---|---|---|
| GPU servers | 16 hosts, 8 NICs each (one per rail) | Linux hosts; traffic generators that run collective patterns (ring and tree all-reduce, all-to-all) across rails |
| Back-end (GPU) fabric | 2 pods × 8 rail leaves, 8 spines | eBGP unnumbered (RFC 5549), ECMP, ECN marking (RED with ECN) on every egress |
| Front-end fabric | 2 leaves, 2 spines | Normal DC traffic: job scheduler, checkpoints, users |
| Storage | 2 storage leaves, 4 storage hosts | Checkpoint bursts from all GPUs at once |
| Border | 2 routers | Out to the rest of the company |

**Flows:** one all-reduce step (same-rail traffic stays on the rail leaf; cross-rail goes over the spines);
an ECMP hash collision putting two elephant flows on one uplink; incast at a storage leaf during a
checkpoint; a rail leaf failing and the job slowing down.

**Tasks (draft):** spread elephant flows (hash on ports, or a flowlet policy); turn on ECN so incast
stops dropping; find why one rail is slower (a mis-set link speed or a lossy link); keep the job running
through a spine failure.

**Honest limits, said in the workbook:** Linux veth links can't do PFC (pause frames) or RDMA, so
lossless Ethernet is shown with ECN and DCTCP-style marking, and collectives with TCP traffic
generators. The fabric design, routing, ECMP and congestion behaviour are real. Builds on 16-ai-networking.

### Lab 2 as built (2026-12-01)

`labs/19-big-labs/02-ai-data-center` (id `big-ai-data-center`), generated from its `spec.yaml` by
`scripts/labgen` with `ai_roles.py`. **80 FRR routers + 26 Linux hosts, 406 links.** Grown from the
draft in widths:

- **Back-end: 5 pods** (scalable units) × (4 GPU servers, 8 rail leaves, 4 spines), and **4 planes × 2
  super-spines**: spine *k* of every pod meets plane *k*. eBGP unnumbered (RFC 8950) on every fabric
  link, one AS per rail leaf, `fib_multipath_hash_policy=1` on every switch.
- **GPU servers: 9 NICs** (NIC 1 front-end, NICs 2-9 rails 1-8), a route and a policy rule per rail.
  `nf-collective` runs a ring all-reduce on every rail (256 KB per step, every 2 s, step times in
  `/run/collective.json`); every server writes a 2 MB checkpoint to its storage server at the same
  instant every 30 s; `p1-gpu1` runs an 8-stream iperf3 elephant to `p3-gpu1` on rail 1.
- **Front-end:** 2 spines, a leaf per pod, 2 storage leaves (4 storage servers, the scheduler), all
  unnumbered; **2 borders** summarise to the company router (`corp`, a researcher behind it).
- **Rates scaled down 1000×:** rail host ports 100 Mbit/s, storage ports 50 Mbit/s, each HTB + RED with ECN.
- **Challenges (5):** a spine using one path of two (`maximum-paths`); a storage leaf whose RED drops
  instead of marking; one port slowing a whole ring; a pod's front-end subnet not announced; a leaf
  hashing on addresses only (the elephant on one uplink). "Keep the job running through a spine failure"
  became a further-consideration question; "find the lossy link" became the slow port.
- **Honest limits** in the workbook and `lab.yaml`: no PFC, RDMA or RoCE on veth; TCP traffic generators
  stand in for GPUs.

## Lab 3: Three data centers across the Internet

**The network:** one company, three sites, each built at a different size, so the same flows show what
each tier adds.

| Part | Routers | Inside |
|---|---|---|
| DC1: **2-tier** leaf-spine | 2 spines, 4 leaves, 2 border leaves | EVPN-VXLAN, symmetric IRB, anycast gateway |
| DC2: **3-tier** | 2 super-spines, 2 pods × (2 spines + 4 leaves), 2 border leaves | Same overlay; pods joined by super-spines |
| DC3: **4-tier** | 2 core, 4 super-spines in 2 planes, 2 pods × (2 spines + 3 leaves), 2 border leaves | Same overlay; planes as the largest operators build them |
| 3 ISPs | 3 each | ISP-A sells an **MPLS L3VPN** between sites; ISP-B and ISP-C are Internet transit; each DC is dual-homed to two of them |
| Users | an access router + 2 hosts | Reach the service on an anycast address |
| Servers | 2 per DC + a database pair across DC1 and DC2 | Real replication traffic (e.g. PostgreSQL streaming or rsync) |

**Inter-DC design:** EVPN Type-5 between sites through border gateways (VXLAN over the provider VPN),
with the Internet as the backup path; the service's anycast prefix announced from all three DCs.

**Flows:** two servers in different racks of one DC (VXLAN, the remote VTEP); routed between tenants
(symmetric IRB); DC1 to DC2 replication over the provider VPN; a user reaching the nearest DC; ECMP across
spines and planes, one flow pinned by its hash; the same east-west flow in DC1, DC2 and DC3 side by side.

**Tasks (draft):** ISP-A's VPN fails, replication must move to the Internet path (encrypted); a DC's
uplinks fail, users must drain to the next DC; a super-spine fails in DC2 without user impact; fix a
route-target mistake that leaks a tenant between sites; add a fourth pod to DC3.

### Lab 3 as built (2026-12-01)

`labs/19-big-labs/03-three-data-centers` (id `big-three-data-centers`), generated from its `spec.yaml` by
`scripts/labgen` (below). **78 FRR routers + 14 Linux hosts, 155 links** (first built with 52 routers; scaled
up the same day once the UI's capture overhead was gone: DC1 8 leaves, DC2 and DC3 four pods each).
Changes from the draft above:

- **Two border leaves with different jobs.** `border1` is the WAN gateway (CE of ISP-A's VPN, EVPN Type-5
  to the other gateways); `border2` is the Internet edge (ISP link in VRF `prod`, VRF-lite). The gateways
  re-originate: into the fabric a company aggregate per VRF, to the other DCs only their own DC's summary;
  routes from other DCs are tagged (64500:999) and never enter the fabric. So leaf-to-leaf VXLAN never
  crosses sites (RFC 9014 style), and the Internet backup is a challenge, not baseline.
- **Every DC uses ISP-A**, plus ISP-B (DC1, the users) or ISP-C (DC2, DC3); ISP-B and ISP-C peer.
- **Two tenants** (`prod`, `staging`) for the route-target challenge. Hosts: per DC a web server on the
  anycast VIP `198.51.100.80`, an app and a database (DC1 primary, DC2 standby, DC3 reporting replica;
  PostgreSQL 16 streaming, real WAL), a staging server; two users browsing.
- **Challenges (5):** (1) ISP-A lost DC3: reach DC1 over the Internet, encrypted (reference: GRE in VRF
  `prod` + manual-key ESP, BGP over it); (2) restore DC2's super-spine redundancy; (3) a tenant leak
  between sites; (4) announce the anycast prefix only while a DC has a healthy server (reference:
  `aggregate-address` over the VIP's EVPN /32); (5) drain DC1 for maintenance. "Add a fourth pod to DC3"
  was dropped: a learner can't add containers to a running lab (it fits a later "edit the spec" exercise).
  "A DC's uplinks fail" became challenges 4 and 5.
- **Measured** on the Mac's Lima VM (size M, 16 GB, 8 CPUs, aarch64): see "Lab 3 measurements" below.

## What the platform needs first

1. **The viewer** (decided: its own full window). **Layout: story sidebar** (user, 2026-12-01, chosen from
   three working demos: journey strip, story sidebar, map first):
   - **Left sidebar:** the flow as numbered story steps ("CGNAT rewrites the source", "peering beats
     transit"); click a step to jump the packet there. A flow picker sits above the steps.
   - **Centre:** the map. Each provider, DC, pod and tier is a box you open and close in place; closed
     boxes show their name and anchor the path. The path is drawn faint end to end, solid up to the packet.
   - **Under the map:** "at this hop": the packet's headers there, what chose the path (the BGP route and
     its local-pref or communities, the label, the VRF, the EVPN route) and the next interface.
   - Play, pause and step move one packet through the hops.
   - **Packet inspector: arrived vs left** (user, 2026-12-01). At each hop, the packet as it arrived beside
     the packet as it left, outer layer first; layers popped are marked red, pushed or rewritten green
     (MPLS labels, SIDs, VXLAN, CGNAT, TTL). Click a layer for all its fields. It shows what each router
     did to the packet, which is the point of "the life of a packet".
2. **A "converging" state** while a big lab starts: deploy takes about a minute for 100 routers and CPU
   spikes; show what's up and what's still converging, and hold the tasks until the baselines pass.
   **Decided (user, 2026-12-01): the map fills in.** While the lab starts, the story sidebar becomes a
   start-up checklist (routers up → IGP → BGP n/m sessions → EVPN → services), and each provider or DC box
   turns green when its own checks pass (in progress: accent outline; not started: dashed). Flows
   unlock when every box is green.
   **Built 2026-12-01 (items 1 and 2):** `labctl/ui/viewer.html` (+ `viewer.js`, `viewer.css`), opened by
   "Open the viewer" (on every lab's page since 2026-12-01: see "The viewer on any lab"). Plays `flows:` with the
   inspector, runs each hop's `why` commands live on that node (`/exec`), lights the links where the
   flow's real packets are seen (`/flows`, and says when they take the other ECMP path), and shows the
   start-up checklist (`/startup`: nodes up, BGP sessions per node, baseline checks) until every box is
   green, then opens the flows. Tests: `scripts/ui-tests/tests/viewer.spec.mjs`. **Decided (user,
   2026-12-01):** picking a flow opens the boxes it crosses, closes the others and zooms to the path; a
   box with no checks of its own turns green by the rule under "Checks for the converging state";
   **challenges are descoped from the viewer** (they stay checks on the lab page). Also: with no flow,
   every box starts closed; box open/closed and the last flow are remembered per lab in the browser.
   Not built yet: playing `compare:` flows side by side.
   **Second round (user, 2026-12-01):**
   - **Live instead of Play, snapshot on demand.** Nothing refreshes on its own. Picking a flow takes
     one look at its real packets; "● Live" (key L) takes a fresh look (`/flows`, then
     `/packets?flow=`), re-runs the `why` commands once, and walks the packet through the hops; a click
     while it walks pauses it. The header says when the capture was taken and its packets per second.
   - **Real packet fields.** Clicking a layer shows that header's fields from the last frame of this flow
     on the link it arrived by or left by, as the lab's capture thread decodes it (`flows.py`
     `keep_frame`, `pktparse.layers`), not tshark. Without a capture it says so instead of guessing.
   - **One packet, hop by hop (user).** The capture follows the same packet across the path: each link
     keeps its last 24 frames of the flow, and `flows.same_packet` picks the packet seen on the most links,
     matched by what no router changes (inner IP ID and addresses, TCP sequence and ack). The header names
     it ("following IPv4 id 0xf1ee · TCP seq …"). Real application traffic is enough for this, so the labs
     keep PostgreSQL and the web servers rather than crafted traffic (user, 2026-12-01). On Lab 3 the
     same packet was found on 10 of 10 links (replication), 4 of 4 and 7 of 7.
   - **Crafted traffic (user, 2026-12-01; [ADR-0015](adr/0015-crafted-traffic.md)).** Changed course:
     crafted flows are built after all, next to the real apps, for deterministic flows and later for
     NetFlow-driven load on imported topologies. A flow with `traffic.generator` (pps, size, sport, or a
     `schedule`) is sent by `pyite-traffic` (`labctl/pyite/tgen.py`, standard-library Python copied into
     the host) from the lab's start; every payload carries a flow id and a sequence number, so the
     capture follows packet N on every link and counts loss and reordering per link. The viewer says
     "following seq N (crafted flow X)", puts a red `−3 · 6%` label on links that lost packets, and gives
     the counts for the link in and out at each hop. `labctl traffic <lab> start|stop|status` (status
     includes the receiver's end-to-end count and one-way delay). Lab 3 keeps its real apps and adds
     one crafted flow, `replication-probe` (UDP 7001, 5 pkt/s, the replication path): measured 10 of 10
     links, 0 lost; with 10% loss put on dc1-border1's uplink, the loss showed from that link onward
     and on no link before it.
   - **Push and pop animated (demo option A).** The Left column starts as the packet that arrived; popped
     headers turn red and slide out, pushed ones drop on one at a time, rewrites flash. Deliberately slow:
     this is the teaching moment. Reduced-motion users get the final stack at once.
   - **Descriptions.** Each flow has `about:` (what you're watching, why it's interesting, what to watch
     for), shown above its story; each hop may have `say:`, shown at the top of "At this hop".
   - **Utilization.** The header shows the VM's CPU and memory bars, the same as the lab page
     (`/api/resources`, every 10 s; the tooltip gives GB and this lab's share).
   - **Faults (user, 2026-12-01).** Pull a cable or lose a node, and watch what happens to the flow.
     Decided with the user (from sketches): faults are triggered **on the map**; before and after are a
     **ghost path on one map** with a result card; downtime and loss come from a **probe during the
     fault**; a node can be lost **two ways**; every fault stays until **Restore**.
     - *Trigger.* Click a link: a menu lists every cable under the pointer (lines cross on a big map; a
       bundle between closed boxes lists its first eight), the flow's own marked "carries this flow",
       each with "✂ Pull this cable" (`core.set_link` down: both ends lose carrier). Click a node: **⏻
       Power off** (all its cables go dark, so its neighbours notice at once) or **❄ Hang** (`docker
       pause`: its cables stay up, so its neighbours notice only when BGP's hold timer runs out, 9 s
       with FRR's datacenter defaults). That contrast is why timers and BFD matter.
     - *Measuring.* With a flow picked, the server pings from the flow's source to its destination 100
       times a second, from 1 s before the fault until 6 s after it (20 s for a hang). Gaps in the
       sequence numbers give the downtime (the longest gap) and the probes lost; the last few still in
       flight at the deadline don't count. The lab's own apps send a packet every 1 to 3 s, too sparse to
       time a reroute that takes a fraction of a second. A **crafted flow** (ADR-0015) is also counted
       exactly from its own numbered packets, sent at the source host against delivered at the
       destination host, shown first, with the probe beside it. One probe runs per lab at a time.
     - *Before and after.* The flow's links in the 8 s before the fault (`/flows?since=&until=`) against
       its links in the last 3 s of the measurement, once routing has settled. The old path stays on the
       map as a red dashed ghost; the new one is the live overlay; the scripted path dims. Where the
       two part is the hop that rerouted (marked on the map), "next hop spine2 → spine1". When there
       is no path left, the card says the flow is still down and where it dies.
     - *The routing change.* `show ip route vrf all` is read on every router on the path just before the
       fault and again on the rerouting hop afterwards; the card shows the routes that changed, uptimes
       ignored, the one that covers the flow's destination first and the cut interface's own connected
       routes last (three, "all N routes" for the rest). "Show hop N" opens that hop's inspector and
       its `why` commands.
     - *Restore.* On the card, in the fault list over the map, or in the menu of the cable or node;
       "Restore all" when there are several. Restoring is measured the same way. A cable put back is used
       again only once the routing adjacency or BGP session over it is up again (IS-IS took about 25 s
       on ISP-A), so the card may say the flow hasn't moved back yet; **Look again** re-reads the path
       and the routes on demand (nothing refreshes on its own). Leaving the viewer with faults in place
       asks first. Faults are kept in `.run/faults/<lab>.json`, so a restart of the UI server still
       knows what to restore. A link that is down for another reason (a challenge's starting fault, a
       learner's `shutdown`) is never a fault here, so Restore all can't solve a challenge. Stopping or
       resetting the lab clears them (hung nodes are unpaused first).
     - *Honest limits.* Under ECMP the probe's pings may hash onto another path than the flow's
       connection; when the flow's old path used what broke and the probe's didn't, the card says so
       instead of claiming no outage. A crafted flow at 5 pkt/s times an outage only to 200 ms, and a
       shorter one can fall between two of its packets (the card says that too).
     - *API.* `GET /api/labs/<id>/faults[?scan=1]` (active faults and the last probe), `POST
       /api/labs/<id>/faults` `{op: apply|restore|restore_all, kind: link|node, target, mode: off|hang,
       id, probe: {node, src, dst, flow}}`; `labctl/pyite/faults.py`.
     - *Measured on Lab 3* (Dec 1), each restored afterwards:

       | Fault | Flow | Down | Lost | Rerouted at |
       |---|---|---|---|---|
       | ✂ dc1-leaf3 ⇄ dc1-spine2 | replication | 210 ms | 18 of 611 probes | dc1-leaf3: spine2 → spine1 |
       | ✂ ispa-pe1 ⇄ ispa-pe2 (ISP-A core) | replication | 160 to 180 ms | 16 of 610 | ispa-pe1: pe2 → pe3 (VRF route, new MPLS labels) |
       | ⏻ dc1-border2 (Internet border) | user-anycast | 5.2 s | 524 of 615 | ispb-r2: r1 → r3 (to another DC) |
       | ❄ dc1-spine1 hung | east-west-dc1 | flow moved after the hold timer | probe hashed to spine2: 0 lost | dc1-leaf2: spine1 → spine2 |
       | ✂ dc1-leaf3 ⇄ dc1-spine2 | replication-probe (crafted) | 0 of 30 numbered lost; probe 180 ms | | dc1-leaf3 |

       Restoring the border router cost 2.3 s more as BGP moved users back; restoring ISP-A's core link
       moved the flow back about 25 s later, once IS-IS was up again.
3. **Labs generated from a spec.** At this size configs are written by a generator committed with the lab
   (one YAML describing ASes, tiers and addressing → every router's config, the IPAM table and the
   topology positions), so a change is one edit, not fifty. Hand edits stay possible for the parts a task
   changes.
   **Built 2026-12-01: `scripts/labgen`** (engine + `frr_roles.py`; spec reference in its README). The
   engine knows blocks, tiers, link rules, pools, segments and hosts, nothing about BGP; role renderers
   write the files, and a lab may bring its own renderer. Hand edits are `overrides:` in the spec, so a
   regeneration keeps them. It also writes `groups:` (every block, pod and plane with its box and members)
   for the viewer, and checks each flow's hops against the topology.
4. **Size estimates:** **done (#45, 8e5a560):** labs with 8 or more nodes of a kind are counted at the
   kind's measured average plus 30%, so `labctl validate` puts Lab 3 at size M (6.1 GB).
5. **Host image:** add unbound, nsd or knot, nginx, a validator with RTR (e.g. Routinator or StayRTR),
   PostgreSQL client/server and traffic generators (all open source, pre-approved). PostgreSQL 16 is in
   (2026-12-01, for Lab 3); unbound, nsd and StayRTR were already there.

## Flow data (proposed schema, used by Lab 3)

Flows are data in `lab.yaml` under `flows:`, like checks; the viewer plays them (below).
`scripts/labgen` checks that every hop's interfaces exist and lead to the next hop.

```yaml
flows:
  - id: replication                      # unique in the lab
    title: "DC1 to DC2: database replication over the provider VPN"
    summary: one or two sentences for the flow picker
    compare: east-west                   # optional: flows with the same value play side by side
    from: {node: dc1-db, ip: 10.1.10.12}
    to:   {node: dc2-db, ip: 10.2.10.12}
    traffic: {proto: tcp, port: 5432, app: "PostgreSQL streaming replication", running: true}
                                         # running: true = a lab application already sends it;
                                         # otherwise cmd: what the viewer runs on `from` to start it
    capture: "tcp port 5432 or udp port 4789 or mpls"   # BPF for the live captures at each hop
    ecmp: {pinned_by: "the VXLAN source port, a hash of the inner flow"}   # optional note
    hops:                                # the path, in order; consecutive hops are linked
      - at: dc1-db
        out: eth1
        packet: {left: ["eth → anycast gateway", "ipv4 10.1.10.12 → 10.2.10.12", "tcp 5432 →"]}
      - at: dc1-leaf3
        in: eth3
        out: [eth1, eth2]                # several = ECMP; the next hop is the one drawn
        packet:                          # what this router did: the inspector's red and green
          rewrite: ["ipv4 ttl −1"]
          push: ["vxlan vni 50001", "udp → 4789", "ipv4 10.101.255.7 → 10.101.255.1"]
        why:                             # the control-plane state that chose the path ("at this hop")
          - {cmd: "show ip route vrf prod 10.2.10.12", shows: "10.0.0.0/8 from dc1-border1 (EVPN Type 5)"}
      - at: ispa-pe1
        in: eth3
        out: eth1
        packet: {push: ["mpls VPN label"]}
        say: "ISP-A's edge puts the customer's packet under a VPN label"   # shown at this hop
    about:                               # shown above the story
      watching: what the learner is looking at, in a sentence or two
      why: why it matters
      watch_for: the moment to look for
    story:                               # the sidebar's numbered steps; each points at a hop
      - {hop: 2, say: "The leaf knows nothing about DC2: it follows the company aggregate to its gateway"}
```

- **Layers** are strings, outer first: `<protocol> <the fields that matter>`. The first hop gives the
  whole packet as it `left`; every later hop gives only its operations: `pop` (red), `push`, `rewrite`
  (green). The viewer derives "arrived" (the previous hop's "left") and "left" (apply the operations),
  then fills real values from the live captures (`capture:`), so labels and checksums need not be written.
- **`why`** entries run on the hop's node (`via: sh` for a Linux command); `shows` is the one line the
  inspector puts under the command, so the learner knows what to look for.
- A hop without a story step is still drawn and inspectable; the story is the narrative only.
- **`why` entries narrow to this packet** (user, 2026-12-02): the one route, label, group, VNI or
  connection the hop used (`show mpls table 16006`, `show ip igmp sources | include Interface|232.2.2.1`,
  `conntrack -L -n -d 192.0.2.80`), never a whole table. An entry may set `layer:` (L2, L3, MPLS, VXLAN,
  SRv6, Multicast, NAT, QoS) when the command doesn't say which tab it belongs in.
- **`try:`** (optional) lists faults the flow suggests, each `{kind: link|node, target, mode?, say}`:
  the sidebar shows one button each ("✂ Cut a ⇄ b"), and a click applies it through the faults API, so
  the fault card measures the outage and draws the old and new paths. `say` tells the learner what to
  expect. Use faults the network survives: a cut the routing protocols route around, not a router whose
  loss just ends the traffic.

**Checks for the converging state.** Each check may carry `stage` (`routers`, `igp`, `bgp`, `evpn`,
`services`) and `box` (a group id). The start-up checklist groups the baseline checks by stage, and a
box turns green when its own baseline checks pass. The viewer reads both (`GET /api/labs/<id>/startup`); a
box with no checks of its own (a pod, a transit ISP) turns green when all its nodes are up and each of its
routers has a BGP session up, and never ahead of the box it sits in.

**Challenge start state.** Until the descope (2026-12-02) a challenge's fault was in the lab's starting configs (the spec's
`overrides:`), so every challenge was live from the start and the baseline checks had to avoid what the
faults touch. When challenges return, use instead: a
`challenges:` list with a `setup:` script per challenge, applied when the learner opens it, so "watch"
sees a healthy network and each challenge starts from a known break.

### The viewer on any lab (2026-12-01)

The viewer opens on every lab, not only big labs with boxes and hand-written flows. **Decided (user,
2026-12-01):** "Open the viewer" is in every lab page's header (the main button on a big lab, a plain one
elsewhere; not on reading lessons); flows the capture sees go in the same picker, under "Seen right now
(capture)", below the lab's own flows; saving one into `lab.yaml` is a CLI job, and the viewer only shows
the YAML and the command (it never edits repo files).

- **No `groups:`: a flat map.** Nodes at their `pos` (on a circle when a topology has none, e.g. an
  imported one); no boxes and no Open/Close all. The lab is ready, and the Flows tab opens, when every
  node is up; the BGP row of the checklist only shows when the lab has BGP sessions or `bgp` checks.
- **Flow skeletons from the capture** (`labctl/pyite/flowgen.py`, `GET /api/labs/<id>/skeleton?flow=<capture
  id>`). From a running lab:
  - *hops:* the links `/flows` saw the flow on, walked as the shortest path from the node owning the
    source address to the node owning the destination (both ECMP branches lit by several connections
    still give one path); `in`/`out` are the interfaces on those links.
  - *packet:* the same packet (`flows.same_packet`) on the link it arrived by and the link it left by,
    compared header by header from the inside out. A tunnel header (an outer IP with its UDP/VXLAN, GRE
    or SRH) with other addresses was popped and a new one pushed; headers only on one side were popped or
    pushed (MPLS labels, VXLAN); a TTL that dropped, a MAC, a swapped label or a NATed address is a
    rewrite. A tunnelled packet's per-link outer Ethernet header is left out, as in hand-written flows.
  - *why:* FRR `show ip route [vrf V] <dst>`, where dst is the header the node routed on and V the VRF
    of the arriving interface, or of the VNI it unwrapped, or of the leaving interface; plus the lookup
    for the new tunnel's destination when it pushed one. A host: `ip route get <dst>`; a Linux bridge
    that forwarded the frame unchanged: `bridge fdb show`. `shows` is left empty for the author.
  - *ECMP:* `out` becomes every interface FRR has for that lookup, when the captured one is among them.
  - The viewer plays a captured flow like any other, marked "generated", with a generated line per hop
    ("dc1-border1 unwraps IPv4, UDP, VXLAN, then rewrites …, then wraps it in …") where an author writes
    `say`, and "Copy as YAML" / "Copy CLI command".
- **Saving: `labctl flows capture <lab> --from <node> --to <node> [--port P] --id <id>`** watches the links
  (8 s by default), writes the skeleton into `lab.yaml`'s `flows:` as text (comments and layout kept;
  above labgen's generated part; `--replace` for an existing id, `--print` to only print it) and runs
  labgen's `check_flows` on it. `labctl flows list <lab>` shows what the capture sees. The author then
  adds `title`, `about`, `story` and each hop's `say`, and fills in `shows`.
- **Checked:** on Lab 3 the skeleton of the replication stream matches the hand-written `replication`
  flow (`labctl/tests/test_flowgen.py`, from a recorded capture): 11 hops, the same `in`/`out`, the same
  ECMP sets (`[eth1, eth2]` at dc1-leaf3 and dc2-border1, `[eth3, eth4]` at dc2-ss1), the same pops and
  pushes, the hand-written VRFs in the `why` lookups. It differs only where the capture is more exact:
  the other ECMP spine (dc1-spine2), and rewrites an author left out (the inner MAC and TTL at the
  gateways, the outer TTL at ispa-pe1). It also found a wrong `in` in the hand-written flow (Gitea #48);
  `check_flows` now checks each hop's `in` against the previous hop's links. On the FRR static-routes lab
  (`routing-static-frr`) h1 → h2 gives 5 hops, a routed rewrite at each router.
- Not done: IPv6/SRv6 and multi-leg flows are untested against real captures; kinds other than FRR and
  Linux get no default `why`.

### The hop panels (2026-12-02)

Under the map, the hop the packet is at fills three panels (user, 2026-12-02, after "too condensed"):

1. **The packet**: its headers as it arrived and as it left, popped in red, pushed and rewritten in
   green; click a header for its real captured fields.
2. **Lookups**, in tabs by layer: L2, L3, MPLS, VXLAN, SRv6, Multicast, NAT, QoS. "Every hop has a
   lookup, so the visualizer should too" (user): the flow's own `why` commands go into the tab that
   fits them (by command, or `layer:`), and `lookupTabs()` in `viewer.js` adds one for each other layer
   the hop works at, made from the hop's packet and always narrowed to it:
   - *L2:* `ip -br link show dev <egress>; ip neigh show dev <egress>`: the source MAC and the
     neighbours the destination MAC comes from.
   - *L3:* FRR `show ip[v6] route vrf all <dst>` on the address the node reads (the outer one under
     VXLAN; none when it switches on a label); a host `ip route get <dst>`; multicast `show ip rpf
     <source>`, and for a join the source in its words.
   - *MPLS:* `show mpls table <label>`, the label from the flow or the captured packet; the whole
     table only when neither names it.
   - *VXLAN:* `show evpn vni <vni>`, only at the VTEPs that push or pop it.
   - *Multicast:* `show ip mroute <group>`.
   A hop opens on the tab its own `why` is about, else where it does its work (MPLS when a label
   arrives, VXLAN at a VTEP, Multicast). A click keeps that layer from hop to hop; play follows each
   hop's own tab. Only the open tab's commands run.
3. **The explanation**: the hop's `say` as the headline, the next hop, and **What happened here**:
   numbered steps built by `viewer-explain.js` from the hop's packet operations and the node's role
   (arriving, the lookup or label operation or decapsulation, NAT, TTL, what it pushes, ECMP or
   multicast replication, the new Ethernet header), each linking to the lookup tab that shows it.
   **Wording rule (user, 2026-12-02): the headers' own terms.** Source and destination address, source
   and destination port, source and destination MAC, ingress and egress interface, never "from"/"to".
   The steps come out right only when the flow's `packet:` is complete: every rewrite listed (TTL,
   NAT, MACs), pushes and pops in order.

Play lingers on a hop until its commands return (at most 10 s), then 2 s plus 0.3 s a word of the
hop's `say` and story step, 1.5 s a "What happened here" step and 0.12 s a line of command output,
between 3 s and 30 s, at normal speed; slow is ×1.67, fast ×0.58. The packets-per-second readouts are
gone (user: "kinda useless"): the bar says the flow was seen on the wire, and the hop where the real
packets leave, which still flags a different ECMP path.

### Lab 3 measurements

Measured 2026-12-01 on the Mac's Lima VM (size M: 16 GB, 8 CPUs, aarch64), one clean `labctl start --keep`
each, for the lab as first built and as scaled up:

| What | 52 routers | 78 routers |
|---|---|---|
| Nodes | 66 containers (14 hosts), 103 links | 92 containers (14 hosts), 155 links |
| Deploy (`labctl start` until it returns) | 14 s (earlier runs 11 to 12 s) | 17 s |
| Fabric and ISP BGP sessions up | 3 s after deploy | 3 s |
| VPN, EVPN Type-5 between sites, users' anycast path | 26 s after deploy | 26 to 30 s |
| PostgreSQL replication streaming: all 8 baselines green | 36 s after deploy | 39 s |
| Container memory (`docker stats`) | 3.3 GB; routers average 58 MB | 4.8 GB; routers average 58 MB |
| VM memory used, converged, UI open | (12.2 GB before #44) | 8.2 GB of 16 |
| CPU once converged | | 29% of 8 CPUs |
| `labctl validate` estimate | 9.7 GB before #45 | 6.1 GB (58 MB average + 30%) |
| `scripts/test-labs.sh` | 9 of 17 checks fail at start, all pass after the solutions | informational since Dec 2: 8/8 baselines pass |

Hosts use about 15 MB each, the running PostgreSQL ones 30 to 50 MB.

**What made room.** With `labctl ui` running, the 52-router lab first pushed the VM's used memory to
12.2 GB: the live flow overlay ran one `tshark` per link (about 150 MB each, almost all of it tshark
loading its dissectors), and history ran one `tcpdump` per link (about 7 MB each). Both are now one
thread or process per lab reading raw sockets (`labctl/pyite/capture.py`): the overlay parses headers
with `pktparse.py` (same flows as tshark on this lab: 298, same hops and encapsulations) and the whole
UI server uses 43 MB; the history recorder (`recorder.py`) uses 31 MB (#44). The size estimate now uses
each kind's measured average for labs with many nodes (#45). Size M still has room for about 50 more
FRR routers by memory; CPU, not memory, is the next limit to watch.

### Labs 1 and 2 measurements

Measured 2026-12-02 on the same VM (size M: 16 GB, 8 CPUs), one clean `labctl start --keep` each, three
minutes after the deploy, UI server running, nothing else deployed:

| What | Lab 1, the Internet | Lab 2, an AI data center |
|---|---|---|
| Nodes | 98 containers (70 routers, 28 hosts), 154 links | 106 containers (80 routers, 26 hosts), 406 links |
| Deploy (`labctl start` until it returns) | 17 s (earlier runs 19 to 27 s) | 25 s |
| Converged | BGP, RPKI and DNS within 2 minutes; the multicast baselines once MBGP's boot re-entry has run (60 s) | every baseline within a minute |
| Container memory (`docker stats`) | 4.5 GB; 46 MB average | 5.2 GB; 49 MB average |
| VM memory used, converged | 6.6 GB of 16 | 7.5 GB of 16 |
| CPU once converged (sum over containers; 100% = one CPU) | 18% (23% before #61) | 43% (775% before #59, 70% before #60, 51% before #61) |
| `labctl validate` estimate | 6.3 GB | 6.9 GB |
| `scripts/test-labs.sh` (informational, Dec 2) | 14/14 baselines pass | 7/7 baselines pass |

**Lab 2's CPU.** At first Lab 2 kept every CPU busy (775%). Nearly all of it was one process: the elephant
flow's iperf3 client in `p1-gpu1`. iperf3 3.17 runs one thread per stream, and its `-b` rate limit
busy-waits in each thread, so 8 streams of 4 Mbit/s burned about 7 CPUs (#59). It now asks the kernel to
pace each stream (`--fq-rate`). That left about 70%, which #60 split up by pausing the traffic:

| Share of the 70% | Before #60 | After #60 |
|---|---|---|
| FRR idle on 80 routers (no traffic at all) | 40% | 40% |
| Ring all-reduce (`nf-collective` on 20 servers) | ~20% | ~7% |
| Elephant flow (sender, receiver, forwarding) | ~9% | ~3% |

- **The ring all-reduce:** the receiver read each chunk in small `recv()`s with a fresh buffer (about 275
  syscalls a second per server). It now takes one `recv_into(MSG_WAITALL)` per chunk, and the ring sends
  128 KB every 4 s per rail instead of 256 KB every 2 s. The slow rail of Challenge 3 still stands out
  (about 108 ms against 11 ms), because a step's time is set by the port's bandwidth.
- **The elephant:** 8 streams of 1 Mbit/s. That's still 30 times one ring's rate, and the rail leaf still
  hashes the streams over its uplinks for Challenge 5.
- **Checkpoints:** unchanged (2 MB from every server every 30 s). They cost almost nothing and are what
  shows incast and ECN marking.

**What's left.** Every router used to run all 15 FRR daemons under watchfrr, and each one
wakes on its timers. FRR's own `show event cpu` counts only milliseconds of work; the cost is the wake-ups
across 80 containers in a VM. Since #61 a router runs only the daemons its lab uses (LAB_FORMAT.md, "Which
FRR daemons run"): in Lab 2 that is zebra, mgmtd, staticd and bgpd, and the 80 routers went from 41% to
33% (the whole lab from 51% to 43%; measured as the cgroup `usage_usec` sum over 30 s, three minutes after
`labctl start --keep`). Lab 1's routers keep IS-IS, OSPF, LDP or PIM where they use them and went from 23%
to 18% for the lab. Two per-process profiles of Lab 2's routers (30 s each, Dec 2) show where it goes:

| Process (all 80 routers together) | First profile | Second, after #62 |
|---|---|---|
| zebra (router advertisements for BGP unnumbered, netlink) | 22% | 5.5% |
| `pyite-evpn-mh.sh`, the EVPN multihoming helper | 7% | 0.6% |
| watchfrr | 1% | 0.5% |
| bgpd | 2% | 0.3% |

The helper used to look for a VXLAN device every 2 s with four new processes, even in a lab with none;
since #62 it waits with shell builtins only and rereads sysfs only when the interface list changes.
zebra varies a lot between runs. The processes don't add up to the routers' cgroup sum (33 to 35%): the
rest is not in any router process, most likely kernel work such as forwarding the lab's traffic, charged
to the containers. Totals also move by several points when other labs share the VM. Outside the
containers, Lima's guest agent took another 13% in the first profile. **Rules for generators:**
rate-limit TCP iperf3 with `--fq-rate`, not `-b`; read fixed-size messages with one `recv_into` call.

Bugs found by the first deploys, all fixed: Lab 2's Challenge 3 check passed with a slow rail (#51); Lab 1's
tier-1s had duplicate IS-IS system IDs (#52), RPKI retried after 10 minutes (#53), users had no DNS (#54),
hosts sent IPv6 out of Docker's interface (#58), and a header check was case-sensitive (#57). Two are
FRR 10.4 gaps, worked around: an ipv4 multicast `network` is inaccessible the first time it's entered
(#55), and pimd segfaults with an MSDP mesh group (#56).

## Order

The data center comes first (G2, 2026-11-25: "a real-size EVPN fabric on FRR"), so **Lab 3**, then
**Lab 1**, then **Lab 2**. All three are after the Dec 22 release; the release gate is unchanged. Each lab
lands as: generator and topology → flows → tasks with checks → workbook → review, like any series.
