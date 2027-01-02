# Edge traffic engineering and IXP peering

## Introduction

**What it is.** A network with a single upstream link has a single point of failure. It also has no leverage over
price or path quality. So most serious edge networks buy transit (a paid connection to the whole Internet) from two or more providers: that's
**multihoming**. Many also join a local **Internet Exchange Point (IXP)** to swap traffic directly
with nearby networks for free.

This lesson explains two things. First, how the Border Gateway Protocol (BGP) steers traffic in
each direction. Second, how IXP route servers let one network peer with hundreds of others.

**Where it came from.** `inet-primer` told the module's story, from BGP's trust in its neighbors to
the checks added around it. The tools in this lesson are older than most of those checks.
Communities and the provider menus built on them date from 1996, and the folds in the sections on
LOCAL_PREF, MED, communities and more-specifics tell those stories.

**The first route servers.** The idea dates from the mid-1990s. In 1994 the US National Science Foundation funded the Routing Arbiter
project, run by Merit and the University of Southern California's Information Sciences Institute, for the
Internet that would replace its own backbone ([Merit](https://www.merit.edu/research/projects/the-routing-arbiter-project/)). The project's route servers were installed in pairs
at the Network Access Points, the exchanges of the day, and took their policy from the Internet Routing
Registry ([Merit](https://www.merit.edu/research/projects/route-coordination-at-network-access-points/)).

**Where this lesson fits.** This is the deep-dive reading for the second half of the Internet edge
module, after the routing-security labs and `inet-troubleshooting`. The labs that build each idea
follow it: `inet-multihoming-te` for the levers in both directions, and `inet-ixp-route-servers` for
peering at an exchange.

## Before you start

- The internet edge primer: hijacks and leaks, what an upstream, a peer and a customer are, and the first look at
  multihoming and exchanges.
- BGP best-path selection: a router that has several paths to one prefix compares their attributes in a fixed order.
- Internal and external BGP: routes learned from another network are passed on to the other routers inside your own.
- Prefix lengths, such as why a /25 is half of a /24.

## Outbound is yours, inbound is theirs

Every packet crossing your border travels in one of two directions. Completely different routers
decide each direction:

- **Outbound traffic** (from your users to the Internet) is routed by *your* routers. You receive
  routes from both upstreams, run the BGP decision process inside your own Autonomous System (AS),
  and pick whichever exit you prefer. You have complete control.
- **Inbound traffic** (from the Internet back to your users) is routed by *everyone else's*
  routers. You announce your Internet Protocol (IP) prefixes to both upstreams, and they pass your
  announcements across the Internet. Each remote network then runs its own BGP policy to decide
  which way to reach you. You can only **influence** their choice, never force it.

So Internet traffic is often **asymmetric**: requests to a server leave through Upstream 1, and the
server's replies come back through Upstream 2. That's normal on the Internet, though it surprises
engineers who expect one symmetric path. It matters most when you deploy stateful firewalls or
strict reverse-path checks, which expect to see both directions.

Why can't BGP simply let you choose both ways? Because each router forwards on the destination address alone, and
each AS announces only the routes it uses itself. The specification spells out the consequence: BGP doesn't let
one AS send traffic to a neighbor and insist that it take a different route from the neighbor's own
traffic ([Request for Comments (RFC) 4271 §1](https://www.rfc-editor.org/rfc/rfc4271.html#section-1)). Every network keeps control of its own forwarding, and the price is that nobody controls
the whole path.

It also explains why inbound tools feel awkward. You can't set another network's policy, so you work with what you
know of it. RFC 3221 describes more-specific prefixes this way: they use limited knowledge of the remote network's route
selection to limit its choices ([RFC 3221 §7.3](https://www.rfc-editor.org/rfc/rfc3221.html#section-7.3)). All four inbound levers below work around that.

<details class="deeper"><summary>Going deeper: whose addresses do you announce?</summary>

To be reachable through two providers, the same prefix has to be announced by both. There are two ways to get
one, and RFC 4116 compares them (§3.1.1).

- **Provider-independent addresses** come from a registry, not from a provider. Both providers announce them,
  and you can change provider without renumbering. The cost falls on everyone else: each such site
  adds a prefix of its own to the global table. Small sites may not qualify for a block large enough to be
  accepted.
- **Provider-aggregatable addresses** are a slice of one provider's block. The other provider must announce your
  slice as a more-specific route. If you leave the first provider, you usually have to renumber.

The second kind has a trap. Networks that filter out your small slice still follow the first provider's large
block, so they reach you only through that provider. In some cases that quietly rebuilds the single point of
failure you were paying to remove.

There's a third choice, two links to the *same* provider. It adds nothing to the global table, but it doesn't
protect you if that provider fails (§3.2).

</details>

```show
title: Out one way, back the other
text: Step through a request leaving AS 65001 and its reply coming back.
simplifies: One router stands for each network; each makes its own BGP choice.
stage:
  nodes:
    me: {at: [40, 150], label: "AS 65001 (you)"}
    up1: {at: [230, 40], label: "Upstream 1 AS 65002"}
    up2: {at: [230, 260], label: "Upstream 2 AS 65003"}
    srv: {at: [450, 150], kind: host, label: "server AS 65020"}
  links: [me-up1, me-up2, up1-srv, up2-srv]
simulate:
  - caption: Outbound. Your own router picks Upstream 1 for the server's prefix, so the request leaves that way.
    ports: {me:up1: {text: "your choice", tone: ok}}
    send: [{path: [me, up1, srv], label: "request", color: "#e8590c"}]
  - caption: Inbound. AS 65020's router picks its own best path to your prefix, here through Upstream 2, and the reply comes back that way.
    ports: {srv:up2: {text: "their choice", tone: info}}
    send: [{path: [srv, up2, me], label: "reply", color: "#c2255c"}]
  - caption: A stateful firewall on the Upstream 1 link would see the request but never the reply. Asymmetry is normal; your design has to expect it.
    ports: {me:up1: {text: "no reply seen", tone: warn}}
```

```quiz
question: "AS 65001 wants inbound traffic to arrive on Upstream 1. Who makes the final decision?"
choices:
  - text: "Each remote network's routers, running their own BGP policy"
    correct: true
    why: "Inbound traffic is routed by everyone else. You can only influence their choice through what you announce."
  - text: "AS 65001's border router, with LOCAL_PREF"
    why: "LOCAL_PREF only affects AS 65001's own routers, so it controls outbound traffic."
  - text: "Upstream 1, because it's the primary"
    why: "Upstream 1 decides only for itself; every other network chooses independently."
```

## The BGP decision process at the edge

Your router picking an exit and a remote router picking an entrance both follow the same BGP
best-path algorithm (RFC 4271 §9.1).

One rule comes before BGP: forwarding always uses **Longest-Prefix Match (LPM)**. The Forwarding
Information Base (FIB), the table that actually forwards packets, always prefers a `/25` over a
`/24` that contains it, whatever their BGP attributes. BGP only compares paths for the *exact same
prefix*.

The order of the list matters more than any single step, because it decides whose wish counts first. Your own policy
(LOCAL_PREF) comes before anything the outside world says. Path length, a rough measure that everyone can see, comes
next. A neighbor's request, the Multi-Exit Discriminator (MED), comes late, and that was intended: the BGP working group wanted a value set by a
remote operator to matter only when the local network had no preference of its own ([RFC 4277 §7.1](https://www.rfc-editor.org/rfc/rfc4277.html#section-7.1)).

For two paths to the same prefix, routers compare attributes from top to bottom until one breaks
the tie:

| Step | Attribute | Scope | Edge engineering role |
|---|---|---|---|
| 1 | **Weight** (vendor-local) | Single router only | Overrides everything on one router; never leaves the box |
| 2 | **LOCAL_PREF** | Inside one AS | Primary outbound lever; higher wins (default `100`) |
| 3 | **Locally originated** | Single router | Prefers routes this router originated itself |
| 4 | **AS_PATH length** | Internet-wide | Primary inbound lever via prepending; shorter wins |
| 5 | **Origin** | Internet-wide | `IGP` (`i`) beats `EGP` (`e`) beats `Incomplete` (`?`) |
| 6 | **Multi-Exit Discriminator (MED)** | Between two adjacent ASes | Suggests which link into your AS a single peer should use; lower wins |
| 7 | **eBGP over iBGP** (external over internal BGP) | Inside one AS | Hot-potato routing: exit the AS as soon as possible |
| 8 | **Interior Gateway Protocol (IGP) cost** | Inside one AS | Closest border router to the next hop wins |
| 9 | **Oldest eBGP path** | Single router | Keeps the existing stable path to avoid churn |
| 10 | **Lowest Router ID** | Single router | Deterministic final tie-breaker |

```mermaid
flowchart TD
  A["Two paths for same prefix"] --> B{"Different LOCAL_PREF?"}
  B -->|yes| C["Higher LOCAL_PREF wins"]
  B -->|no| D{"Different AS_PATH length?"}
  D -->|yes| E["Shorter AS_PATH wins"]
  D -->|no| F{"Different Origin or MED?"}
  F -->|yes| G["Lower Origin / lower MED wins"]
  F -->|no| H["eBGP > iBGP, IGP cost, oldest, Router ID"]
```

```show
title: Longest match first, then best path
text: Step through a remote router choosing between your routes.
simplifies: One remote router; the /23 and /24 are both yours.
stage:
  nodes:
    up1: {at: [40, 40], label: "Upstream 1"}
    up2: {at: [40, 260], label: "Upstream 2"}
    rem: {at: [260, 150], label: "remote router"}
    host: {at: [460, 150], kind: host, label: "user"}
  links: [up1-rem, up2-rem, rem-host]
tables:
  "rem: routes to 203.0.113.10":
    columns: [prefix, via, LOCAL_PREF, AS path, result]
    rows: []
simulate:
  - caption: Two paths for the same /24. LOCAL_PREF ties at 100, so the shorter AS path via Upstream 2 wins at step 4.
    send:
      - {from: up1, to: rem, label: "/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65002 65001}, tag: [AS_PATH]}
      - {from: up2, to: rem, label: "/24", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65003 65001 65001 65001}, tag: [AS_PATH]}
    tables: {"rem: routes to 203.0.113.10": {set: [["/24 a", "Upstream 1", "100", "2 ASes", "best: shorter"], ["/24 b", "Upstream 2", "100", "4 ASes", lost]]}}
  - caption: Now only Upstream 2 also carries a /25 covering 203.0.113.10. Longest match picks the /25 before any BGP attribute is looked at.
    send: [{from: up2, to: rem, label: "/25", color: "#c92a2a", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/25, AS_PATH: 65003 65001 65001 65001}, new: [NLRI], tag: [NLRI]}]
    tables: {"rem: routes to 203.0.113.10": {set: [["/25", "Upstream 2", "100", "4 ASes", "used: longest match"]]}}
  - caption: Traffic for 203.0.113.10 follows the /25, even though its AS path is longer.
    send: [{path: [host, rem, up2], label: "dst 203.0.113.10", color: "#e8590c"}]
```

```show
title: Longest match, then best path, in a real run
text: "inet, a router two networks away, in a run of inet-multihoming-te (Task 2 solved). Then edge also announces 203.0.113.0/25, to Upstream 2 only."
simplifies: "show bgp trimmed to AS path and the deciding word; LOCAL_PREF is the default 100 on both paths. Next hops are inet's neighbors."
scene:
  type: table
  from: "inet-multihoming-te, FRR 10.4 show bgp and show ip route on inet, traceroute on far"
tables:
  "inet: routes covering 203.0.113.10":
    columns: [prefix, AS path, result]
    rows: []
simulate:
  - caption: "Two paths for the same /24. The one through Upstream 1 crosses 3 ASes, the one through Upstream 2 crosses 4 (edge prepends 65001 twice there). show bgp says why the first wins: best (AS Path)."
    tables: {"inet: routes covering 203.0.113.10": {set: [["/24 via 65020", "65020 65002 65001", "best (AS Path)"], ["/24 via 65003", "65003 65001 65001 65001", "not best"]]}}
    mark: {"inet: routes covering 203.0.113.10": {"/24 via 65020": ok}}
  - caption: "edge adds 203.0.113.0/25 and sends it to Upstream 2 only. inet has one path for it, with the long AS path."
    tables: {"inet: routes covering 203.0.113.10": {set: [["/25 via 65003", "65003 65001 65001 65001", "best (only path)"]]}}
    mark: {"inet: routes covering 203.0.113.10": {"/25 via 65003": info}}
  - caption: "show ip route 203.0.113.10 now names the /25, via eth2 toward Upstream 2: longest match is decided before any BGP attribute is looked at. traceroute from far goes through up2 (10.0.4.0), then edge's up2 link (10.0.2.0)."
    mark: {"inet: routes covering 203.0.113.10": {"/25 via 65003": ok, "/24 via 65020": muted}}
```

```quiz
question: "Two paths for 203.0.113.0/24: one with LOCAL_PREF 200 and a 4-AS path, one with LOCAL_PREF 100 and a 1-AS path. Which wins?"
choices:
  - text: "The LOCAL_PREF 200 path, because LOCAL_PREF is compared before AS_PATH length"
    correct: true
    why: "Step 2 settles it; step 4 is never reached."
  - text: "The 1-AS path, because shorter paths always win"
    why: "Path length only matters when LOCAL_PREF (and weight) tie."
  - text: "Both are used equally"
    why: "Without multipath, BGP picks one best path."
```

## Controlling outbound traffic: LOCAL_PREF

Say Upstream 1 is the cheaper or larger link, and you want outbound traffic on it. Raise
`LOCAL_PREF` on routes learned from Upstream 1, for example from the default `100` to `200`.
`LOCAL_PREF` is compared at Step 2, so it beats a shorter `AS_PATH` from Upstream 2.

Every BGP router understands `LOCAL_PREF` (it is "well-known"), but it stays inside your AS. It is
carried over internal BGP (iBGP) to every router in your AS, and removed before routes go to
external BGP (eBGP) peers.

Why have a separate number at all? Picture a network with fifty routers that wants to prefer one provider. Without
a shared value, the same policy would have to be set on each of them. LOCAL_PREF was added so that an operator can
override the normal choice once, where the route enters, and have the rest of the AS follow ([RFC 4277 §8](https://www.rfc-editor.org/rfc/rfc4277.html#section-8)).

The value is purely an internal matter: a router must not send it to an external peer,
and must ignore it if one sends it anyway ([RFC 4271 §5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5)). One surprise for mixed-vendor networks is that the
specification defines no default. The usual 100 is only common practice ([RFC 4277 §8](https://www.rfc-editor.org/rfc/rfc4277.html#section-8)).

<details class="deeper"><summary>Going deeper: exit preferences before LOCAL_PREF</summary>

**Exit preferences before LOCAL_PREF.** LOCAL_PREF was new in BGP version 4, introduced to simplify configuration
([RFC 4271, Appendix B](https://www.rfc-editor.org/rfc/rfc4271.html#appendix-B)). The idea is older than the attribute. The National Science Foundation Network (NSFNET), the United States research backbone, kept a policy database that
listed each network's preferred exit points, and its tools generated the router configurations from it
([RFC 4277 §20](https://www.rfc-editor.org/rfc/rfc4277.html#section-20)).

</details>

Upstream 2's routes stay in your Routing Information Base (RIB), the table of every route BGP
learned, as a live backup. If Upstream 1's session drops, your router withdraws the `LOCAL_PREF
200` routes and fails over to Upstream 2 at once.

That illustrates the golden rule of multihoming: **steer with preferences, never with filters**.
Dropping Upstream 2's routes to keep traffic off it would destroy your backup when Upstream 1
fails.

```show
title: Steer with preferences, keep the backup
text: Step through LOCAL_PREF 200 on Upstream 1 routes, then a failure of Upstream 1.
simplifies: One border router in AS 65001; Upstream 2 offers a shorter path to the destination.
stage:
  nodes:
    me: {at: [40, 150], label: "AS 65001 border"}
    up1: {at: [250, 40], label: "Upstream 1"}
    up2: {at: [250, 260], label: "Upstream 2"}
    dst: {at: [460, 150], kind: host, label: "198.51.100.0/24"}
  links: [me-up1, me-up2, up1-dst, up2-dst]
tables:
  "me: 198.51.100.0/24":
    columns: [via, LOCAL_PREF, AS path, result]
    rows: [[Upstream 1, "200", "3 ASes", best], [Upstream 2, "100", "2 ASes", backup]]
simulate:
  - caption: LOCAL_PREF 200 on Upstream 1's routes beats Upstream 2's shorter path. All outbound traffic uses Upstream 1.
    ports: {me:up1: {text: "LP 200", tone: ok}, me:up2: {text: "LP 100", tone: muted}}
    send: [{path: [me, up1, dst], label: outbound, color: "#e8590c"}]
  - caption: Upstream 1's session drops. Its routes are withdrawn, and Upstream 2's, still in the RIB, take over at once.
    links: {me:up1: down}
    tables: {"me: 198.51.100.0/24": {del: [Upstream 1], set: [[Upstream 2, "100", "2 ASes", best]]}}
    send: [{path: [me, up2, dst], label: outbound, color: "#e8590c"}]
  - caption: Had you filtered Upstream 2's routes to keep traffic off it, there would be no backup now.
```

```quiz
question: "Why is it a mistake to drop every route from Upstream 2 to keep outbound traffic off it?"
choices:
  - text: "If Upstream 1 fails, there are no routes left to fail over to"
    correct: true
    why: "Preferences rank the paths while keeping the backup in the RIB. Filters throw the backup away."
  - text: "Upstream 2 would stop sending traffic to you"
    why: "Your import filter doesn't change what Upstream 2 sends you or how others reach you."
  - text: "Filters are slower than LOCAL_PREF"
    why: "Speed isn't the issue; losing the backup path is."
```

## Influencing inbound traffic: four levers and their trade-offs

Because you cannot set `LOCAL_PREF` on someone else's router directly, edge engineers rely on four
inbound tools, from gentlest to most aggressive:

### 1. AS-path prepending

When advertising your prefix `203.0.113.0/24` to your backup upstream, you repeat your own AS
number in the `AS_PATH` (for example `65001 65001 65001` instead of `65001`). Remote networks
comparing AS-path length at Step 4 see a longer path via your backup and prefer your primary.

**Worked example:** Suppose Upstream 1 is 3 AS hops from a remote network (`65020 65002 65001`)
while your backup Upstream 2 is 2 AS hops away (`65003 65001`). Adding one extra copy of `65001`
toward Upstream 2 creates a 3-vs-3 tie, which falls through to the later tie-breakers.
Adding **two** extra copies makes Upstream 2's path 4 hops (`65003 65001 65001 65001`), cleanly
losing to Upstream 1's 3 hops.

**The catch:** prepending is a *request*, not a command. Most providers give direct customer
routes a higher `LOCAL_PREF` (say `200`) than routes learned from peers (`100`). Upstream 2 itself
compares `LOCAL_PREF` at Step 2 and never reaches Step 4. You could prepend ten times, and Upstream
2 would still send its customers' traffic straight down your backup link.

Upstream 2 isn't being awkward. Networks commonly prefer routes from customers over routes from peers, and both over
routes from their own providers, to optimize cost ([RFC 4264 §2](https://www.rfc-editor.org/rfc/rfc4264.html#section-2)). Your prepends ask it to act against that.

Even where path length does decide, the result isn't guaranteed. Your *primary* provider may prepend toward one of
its own upstreams, and then the path through your backup can still come out shortest ([RFC 4264 §2](https://www.rfc-editor.org/rfc/rfc4264.html#section-2)). You
control how many copies you add, not how many others add.

So why is it so popular? It works at a distance: networks that aren't your neighbors, and with whom you have no
agreement, see the longer path ([prepending draft, §2](https://www.ietf.org/archive/id/draft-ietf-grow-as-path-prepending-19.txt)). It also works when a provider accepts no traffic-engineering communities, a case the draft lists. The
trick relies on how the rule is written. BGP counts the AS numbers in the path, and it doesn't ask whether they're
all different ([RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2)).

Long prepends also cost you. They rarely shift extra traffic: the Internet Engineering Task Force
(IETF) Global Routing Operations (GROW) working group's draft on prepending observes that more than
5 copies rarely helps. And they make your prefix easier to hijack with a shorter forged path.

A worse form is prepending toward *every* provider. All your paths get longer by the same amount, so nothing is
steered, and any false route now looks better than yours. The draft cites a 2019 analysis in which about 8% of the
IPv4 table was announced like that. One reason it gives is plain forgetfulness: a provider was
dropped and the prepend toward the other one stayed ([prepending draft, §3.2.2](https://www.ietf.org/archive/id/draft-ietf-grow-as-path-prepending-19.txt)).

```show
title: Prepending, and the upstream that ignores it
text: Step through AS 65001 prepending twice toward Upstream 2.
simplifies: The remote network AS 65020 reaches Upstream 1 through AS 65020's own path; Upstream 2 gives customer routes LOCAL_PREF 200.
stage:
  nodes:
    me: {at: [40, 150], label: "AS 65001"}
    up1: {at: [230, 40], label: "Upstream 1 AS 65002"}
    up2: {at: [230, 260], label: "Upstream 2 AS 65003"}
    rem: {at: [450, 40], label: "remote AS 65020"}
    c2: {at: [450, 260], kind: host, label: "Upstream 2 customer"}
  links: [me-up1, me-up2, up1-rem, up2-rem, up2-c2]
simulate:
  - caption: AS 65001 announces 203.0.113.0/24 plainly to Upstream 1 and with two extra copies of 65001 to Upstream 2.
    send:
      - {from: me, to: up1, label: "path 65001", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001}, tag: [AS_PATH]}
      - {from: me, to: up2, label: "path 65001 ×3", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001 65001 65001}, tag: [AS_PATH]}
  - caption: The remote AS 65020 now sees 3 hops via Upstream 1 and 4 via Upstream 2. It picks Upstream 1, as you hoped.
    send: [{path: [rem, up1, me], label: inbound, color: "#c2255c"}]
  - caption: Upstream 2 itself gives your route LOCAL_PREF 200 as a customer route. It never reaches step 4, so its own customers' traffic still comes down your backup link.
    ports: {up2:me: {text: "LP 200: prepend ignored", tone: warn}}
    send: [{path: [c2, up2, me], label: "inbound anyway", color: "#c2255c"}]
```

```quiz
question: "Upstream 1 is 3 AS hops from a remote network and your backup Upstream 2 is 2 hops. How many extra copies of your AS must you add toward Upstream 2 so the remote network clearly prefers Upstream 1?"
choices:
  - text: "Two, making the backup path 4 hops against 3"
    correct: true
    why: "One copy only makes a 3-3 tie, which falls to the later tie-breakers (origin, MED, eBGP over iBGP, IGP cost, path age, router ID), and those don't follow your wishes."
  - text: "One, making it 3 against 3"
    why: "A tie doesn't steer anything; later steps decide."
  - text: "Ten, to be sure"
    why: "Long prepends rarely move more traffic and make forged shorter paths more attractive."
```

```quiz
question: "You prepend three times toward Upstream 2, yet traffic from Upstream 2's own customers still arrives on that link. Why?"
choices:
  - text: "Upstream 2 gives customer routes a higher LOCAL_PREF, which is compared before AS_PATH length"
    correct: true
    why: "Its table shows best (Local Pref). Only an action community that lowers that LOCAL_PREF can change it."
  - text: "Upstream 2 removes prepends"
    why: "It keeps your path as sent; it just never compares lengths."
  - text: "Prepending only works on IPv6"
    why: "It works on both; it is simply a request that LOCAL_PREF can override."
```

### 2. Multi-Exit Discriminator (MED)

Say you have **two or more links to the same provider**, for example one in New York and one in
London. The **Multi-Exit Discriminator (MED)** tells that provider which link you'd like it to use.
It is a number, and lower wins. It is optional and non-transitive: the provider doesn't pass it on
to anyone else.

By default, a router only compares MED between paths learned from the *same* neighboring AS (RFC
4271 §9.1.2.2). So MED has no effect between two *different* upstreams. Many providers also reset or
ignore customer MEDs unless you agree on it in advance.

Why that restriction? MED values are often copied from a network's internal routing costs. Within one AS those
numbers share a scale, so 10 against 50 means something. Another AS may use a different routing protocol with a
wildly different scale, so comparing the two can give a bad answer ([RFC 4277 §7.1](https://www.rfc-editor.org/rfc/rfc4277.html#section-7.1)).

And why so weak a tool? The designers' main
goal was that a neighbor shouldn't be able to shed traffic onto you, or absorb it, through routes it
advertises ([RFC 4277 §7.1](https://www.rfc-editor.org/rfc/rfc4277.html#section-7.1)). RFC 4451 puts the risk bluntly: accepting MEDs "allows other people to
traffic engineer your network" ([§4](https://www.rfc-editor.org/rfc/rfc4451.html#section-4)). Many operators reset them on
arrival anyway, because implementations have disagreed about missing and extreme values ([§3.2](https://www.rfc-editor.org/rfc/rfc4451.html#section-3.2)).

Honoring MED also uses more of the provider's own network. Normally it hands traffic over at the nearest exit (hot potato). To
follow your MED, it carries the traffic across its own backbone to the exit you asked for (cold potato), which
depends on the business relationship ([RFC 4451 §2.2](https://www.rfc-editor.org/rfc/rfc4451.html#section-2.2)).

<details class="deeper"><summary>Going deeper: how MED got its name</summary>

**How MED got its name.** In BGP version 3 it was called the inter-AS metric; version 4 renamed it
([RFC 4271, Appendix B](https://www.rfc-editor.org/rfc/rfc4271.html#appendix-B)).

</details>

<details class="deeper"><summary>Going deeper: the MED knobs and why MED can oscillate</summary>

MED looks simple, but four details decide what it really does.

- **A missing MED counts as 0**, the best possible value: RFC 4271 §9.1.2.2 says routes without it
  "are considered to have the lowest possible MULTI_EXIT_DISC value". A provider that sees MED 10 on one link and no MED on the other prefers the one with
  none. FRR, for example, offers `bgp bestpath med missing-as-worst` to reverse that. The knob is there because the
  rule changed: earlier versions of the specification treated a missing MED as the *worst* value, and
  implementations disagreed ([RFC 4451 §3.2](https://www.rfc-editor.org/rfc/rfc4451.html#section-3.2)).
- **Only between routes from the same neighboring AS.** `always-compare-med` compares MEDs from
  different ASes too. It only makes sense if every neighbor uses the same scale, which is rare.
- **Order matters.** Because MED only compares within groups, the result can depend on the order
  routes arrived in. `deterministic-med` groups the paths by neighboring AS first, so the answer is
  the same every time.
- **Oscillation (RFC 3345).** With route reflectors or confederations (two ways to avoid a full mesh of iBGP sessions), routers may each see only
  part of the paths; MED can then make them change their choice in a loop forever. RFC 3345 §2.3
  and §3.2 list workarounds, among them making links between clusters cost more in the interior
  routing protocol than links inside a cluster, not accepting MEDs from peers, and meshing the
  clients. It calls always comparing MEDs from different ASes "probably a bad idea".

</details>

```show
title: MED picks between two links to the same provider
text: Step through AS 65001 sending different MEDs on its New York and London links to Upstream 1.
simplifies: Upstream 1 honors customer MEDs; both of its routers share one iBGP view.
stage:
  nodes:
    ny: {at: [40, 40], label: "AS 65001 New York"}
    ldn: {at: [40, 260], label: "AS 65001 London"}
    u1a: {at: [280, 40], label: "Upstream 1 NY"}
    u1b: {at: [280, 260], label: "Upstream 1 London"}
    rem: {at: [470, 150], kind: host, label: "remote user"}
  links: [ny-u1a, ldn-u1b, u1a-u1b, u1a-rem, u1b-rem]
simulate:
  - caption: Both links announce 203.0.113.0/24 with the same AS path. New York sends MED 10, London MED 50.
    send:
      - {from: ny, to: u1a, label: "MED 10", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001, MED: 10}, tag: [MED]}
      - {from: ldn, to: u1b, label: "MED 50", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001, MED: 50}, tag: [MED]}
  - caption: Both paths come from the same neighboring AS, so Upstream 1 compares MED. Lower wins, and all its routers hand traffic over in New York.
    send: [{path: [rem, u1b, u1a, ny], label: inbound, color: "#c2255c"}]
```

```quiz
question: "AS 65001 sends MED 10 to Upstream 1 and MED 50 to Upstream 2, a different AS. What effect does this have on remote networks' choice between the two?"
choices:
  - text: "None by default: MED is only compared between paths from the same neighboring AS"
    correct: true
    why: "MED is for choosing among several links to one provider. Across providers it is ignored unless always-compare-med is set."
  - text: "Everyone prefers Upstream 1 because 10 is lower"
    why: "Routers don't compare MEDs from different ASes by default."
  - text: "MED is transitive, so the whole Internet sees it"
    why: "MED is non-transitive; it isn't passed beyond the neighboring AS."
```

### 3. Upstream action communities (RFC 1998)

A **community** is a tag attached to a route. Many transit providers publish a menu of **action
communities**: tags you attach to your announcement that tell the provider's own routers how to
treat your route.

The provider publishes a few community values, each mapped to an action such as a LOCAL_PREF, and applies one uniform
policy to every customer. The customer tags its own routes, prefix by prefix. RFC 1998 described this in 1996 because
providers were changing router configurations by hand for each customer (the fold after the menu tells the story). The cost, in the
lesson's own reading, is that the values are private to each provider, so your configuration has to be rewritten when
you change provider.

Typical entries on a menu are:

- *Lower local preference inside the provider's AS* (e.g. `65003:80`): makes your backup link a
  true backup even for Upstream 2's own customers, beating Upstream 2's default customer
  `LOCAL_PREF`.
- *Selective prepending* (e.g. `65003:2`): tells Upstream 2 to prepend its own AS twice only when
  advertising to external peers, keeping the short path for its direct customers.
- *Selective no-export*: tells Upstream 2 not to advertise your prefix to a specific peer or
  region.

Communities are far cleaner than blind prepending because they let you act *inside* the upstream's
decision process, including Step 2 (`LOCAL_PREF`).

<details class="deeper"><summary>Going deeper: where action communities came from</summary>

**Where action communities came from.** Providers didn't always publish a menu. In the mid-1990s a customer with two providers who wanted one link as a
backup usually had to ask its provider to set a special LOCAL_PREF for its routes, and the
provider's engineers changed their own router configuration to match, customer by customer.
Providers usually set preference per AS, not per prefix, and gave customer routes a higher
LOCAL_PREF than routes from other ISPs, which is exactly what makes a backup link hard. Every change, such as a new AS, meant calling the provider
again. For providers with many customers, it had become a serious scalability problem.

In August 1996 Enke Chen of MCI Communications Corporation (MCI) and Tony Bates of Cisco described the way out in RFC 1998, from
MCI's own network. **The provider publishes a few community values, each mapped to a LOCAL_PREF,
and applies one uniform policy to every customer; the customer tags its own routes.** MCI gave
customer routes LOCAL_PREF 100 and other ISPs' routes 80; a customer that tagged a route `3561:70`
got 70, below both, a true backup. The customer could tag per prefix, and change its mind without a
phone call. The provider menus described earlier are the same idea, extended.

Communities themselves were brand new, published that same month as RFC 1997. Until then, policy could match only on
prefixes or on the AS path, which meant long lists to maintain. A tag lets a route say which group it belongs to, so
the policy can be about the group ([RFC 1997, Introduction](https://www.rfc-editor.org/rfc/rfc1997.html)).

RFC 1998 names a rival, too. A proposed "Destination Preference Attribute" would have carried a customer's preference
across the whole Internet, but it wasn't available in routers ([RFC 1998 §2](https://www.rfc-editor.org/rfc/rfc1998.html#section-2)). Communities needed no new
attribute with a fixed meaning, only an agreement between two parties.

```show
title: Backup links before and after RFC 1998
text: Step through a customer asking MCI to treat its link as a backup, first by a configuration change, then with a community.
simplifies: One customer and one MCI router; the community values are MCI's from RFC 1998, the prefix is a documentation one.
stage:
  nodes:
    cust: {at: [40, 130], label: multihomed customer}
    mci: {at: [300, 130], label: "MCI AS 3561"}
    net: {at: [560, 130], label: rest of MCI}
  links: [cust-mci, mci-net]
tables:
  "mci: 203.0.113.0/24 from the customer":
    columns: [how set, LOCAL_PREF]
    rows:
      - [customer default, "100"]
simulate:
  - caption: Before 1996. MCI gives customer routes LOCAL_PREF 100, above the 80 of other ISPs' routes, so the customer's backup link wins anyway. The customer has to ask for a change.
    ports: {mci:cust: {text: "backup link still preferred", tone: bad}}
  - caption: MCI's engineers change the router configuration for this one customer, usually per AS, not per prefix. Every later change means another request.
    tables: {"mci: 203.0.113.0/24 from the customer": {set: [[hand-made config, lowered]]}}
    ports: {mci:cust: {text: "per-customer config", tone: warn}}
  - caption: RFC 1998. MCI publishes communities mapped to LOCAL_PREF and runs one policy for all customers. The customer tags its own route 3561:70.
    send:
      - {from: cust, to: mci, label: "+ 3561:70", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, COMMUNITY: "3561:70"}, tag: [COMMUNITY]}
    tables: {"mci: 203.0.113.0/24 from the customer": {set: [[community 3561:70, "70 (below 80)"]]}}
  - caption: The backup works, per prefix, with no phone call. Upstream 2's menu in this lesson works the same way.
    ports: {mci:cust: {text: "backup, set by the customer", tone: ok}}
```

</details>

<details class="deeper"><summary>Going deeper: BGP wedgies, or why traffic may not come back</summary>

Lowering LOCAL_PREF through a community is powerful enough to cause a fault with no wrong line of configuration
anywhere. Timothy Griffin and Geoff Huston described it in 2005 and called it a **BGP wedgie** (RFC 4264).

Suppose your backup provider B buys transit from X, and your primary provider A is a peer of X. You tag your route
to B as "backup only".

1. **Normal.** X hears you from its peer A and passes that route down to B. B prefers it to your tagged route. All
   traffic uses A, as you wanted.
2. **A's link fails.** B falls back to your direct route and announces it up to X. This is also as planned.
3. **A's link returns.** X now has two routes: one from its *customer* B, and one from its *peer* A. It prefers
   the customer's, so it never switches back and never tells B about the better path.

Traffic stays on your backup link although the primary is healthy. The usual way out is to take down the backup
session yourself for a moment, even though it's carrying traffic (§3).

Both states are stable, and which one you
get depends on the order in which routes arrived. RFC 8195 §4.3.3 repeats the warning for large communities: be
careful with any tag that lowers a route below another class of route.

So after a failover, check which way traffic comes in again. Don't assume it moved back.

</details>

```show
title: An action community reaches inside the upstream
text: Step through AS 65001 tagging its announcement to Upstream 2 with 65003:80.
simplifies: Upstream 2's published menu says 65003:80 sets LOCAL_PREF 80 on the route.
stage:
  nodes:
    me: {at: [40, 150], label: "AS 65001"}
    up1: {at: [250, 40], label: "Upstream 1 AS 65002"}
    up2: {at: [250, 260], label: "Upstream 2 AS 65003"}
    c2: {at: [460, 260], kind: host, label: "Upstream 2 customer"}
  links: [me-up1, me-up2, up1-up2, up2-c2]
tables:
  "up2: 203.0.113.0/24":
    columns: [via, LOCAL_PREF, result]
    rows: []
simulate:
  - caption: AS 65001 attaches 65003:80 to its route toward Upstream 2.
    send:
      - {from: me, to: up2, label: "+ 65003:80", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001, COMMUNITY: "65003:80"}, tag: [COMMUNITY]}
      - {from: me, to: up1, label: plain, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001}, tag: [AS_PATH]}
  - caption: Upstream 2's import policy matches the community and sets LOCAL_PREF 80, below the 100 it gives peer routes. Its route via Upstream 1 now wins.
    tables: {"up2: 203.0.113.0/24": {set: [[Upstream 1, "100", best], ["AS 65001 direct", "80", backup]]}}
  - caption: Even Upstream 2's own customers now reach you through Upstream 1. Your backup link stays idle until the primary fails.
    send: [{path: [c2, up2, up1, me], label: inbound, color: "#c2255c"}]
```

```quiz
question: "Why can an action community like 65003:80 succeed where prepending failed?"
choices:
  - text: "It makes Upstream 2 lower the LOCAL_PREF of your route inside its own AS, so step 2 itself changes"
    correct: true
    why: "Prepending works at step 4, which Upstream 2 never reaches. The community acts at step 2."
  - text: "Communities are compared before LOCAL_PREF"
    why: "Communities aren't a best-path step; they trigger policy that sets attributes."
  - text: "It withdraws your route from Upstream 2"
    why: "The route stays as a backup; only its preference drops."
```

### 4. More-specific prefixes (de-aggregation)

If you hold a `/23` (`203.0.112.0/23`), you can announce the covering `/23` to both upstreams and
announce the two halves (`203.0.112.0/24` and `203.0.113.0/24`) only to Upstream 1. LPM runs
before BGP best-path selection, so every router on the Internet sends traffic to Upstream 1. That
overrides every remote `LOCAL_PREF`. If Upstream 1 fails, the `/24`s are withdrawn and the covering
`/23` on Upstream 2 takes over.

The cost is a bigger global routing table: every router on the Internet must store your extra
prefixes. And most networks drop IPv4 prefixes longer than `/24` (RFC 7454 §6). So
de-aggregation is a last resort, and you must never split a `/24` into `/25`s for the public
Internet.

The wider objection is about who pays. In the early 1990s the global table was growing faster than routers, and the
people running them, could handle. Classless Inter-Domain Routing (CIDR), published in September 1993, was the
rescue: hand out addresses in blocks, so that one route can stand for many networks ([RFC 1519 §1](https://www.rfc-editor.org/rfc/rfc1519.html#section-1)).
De-aggregation undoes that, one network at a time.

It's a classic shared-resource problem. The Internet Architecture Board (IAB) held a workshop on it, whose 2007 report says that an
individual operator may gain from this kind of traffic engineering, while the overall cost of the Internet's
routing goes up ([RFC 4984 §3.1.3](https://www.rfc-editor.org/rfc/rfc4984.html#section-3.1.3)).

The /24 limit is part of the same story, but it isn't in the BGP protocol. It's a habit among operators, and RFC
7454 records it as existing practice that "may change in the future"
([§6.1.3](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.3)).

<details class="deeper"><summary>Going deeper: more-specifics in 2001</summary>

**More-specifics in 2001.** By 2001 Geoff Huston counted some 59,000 announcements, 55% of
the table, that were more-specifics cut out of a larger block that was also announced ([RFC 3221 §4.5](https://www.rfc-editor.org/rfc/rfc3221.html#section-4.5)).

</details>

```show
title: More specifics override everyone's preferences
text: Step through AS 65001 announcing its /23 everywhere and the two /24 halves only to Upstream 1.
simplifies: One remote router stands for the Internet; it prefers Upstream 2 by LOCAL_PREF.
stage:
  nodes:
    me: {at: [40, 150], label: "AS 65001"}
    up1: {at: [250, 40], label: "Upstream 1"}
    up2: {at: [250, 260], label: "Upstream 2"}
    rem: {at: [460, 150], label: "remote router"}
  links: [me-up1, me-up2, up1-rem, up2-rem]
simulate:
  - caption: The /23 goes to both upstreams; the two /24s go only to Upstream 1.
    send:
      - {from: me, to: up1, label: "/23 + two /24s", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: "203.0.112.0/23 + both /24s", AS_PATH: 65001}, tag: [NLRI]}
      - {from: me, to: up2, label: "/23 only", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.112.0/23, AS_PATH: 65001}, tag: [NLRI]}
  - caption: The remote router prefers Upstream 2 for the /23, but longest match uses the /24s, which only Upstream 1 offers.
    ports: {rem:up2: {text: "LP 200 /23 only", tone: muted}}
    send: [{path: [rem, up1, me], label: "dst 203.0.113.10", color: "#c2255c"}]
  - caption: Upstream 1 fails and the /24s are withdrawn. The /23 via Upstream 2 takes over.
    links: {me:up1: down}
    send: [{path: [rem, up2, me], label: "dst 203.0.113.10", color: "#c2255c"}]
```

```quiz
question: "Why would announcing your /24 as two /25s not work on the public Internet?"
choices:
  - text: "Almost every network drops IPv4 prefixes longer than /24, so the /25s wouldn't travel far"
    correct: true
    why: "The /24 limit keeps the global table manageable. Your /25s would be filtered and gain nothing."
  - text: "/25s lose on AS path length"
    why: "Longest match runs before path length; the problem is that they're filtered."
  - text: "/25s can't carry communities"
    why: "Any prefix can carry communities; the length is what gets filtered."
```

## Standard versus large BGP communities

A **standard BGP community** (RFC 1997) is a 32-bit value written as two 16-bit numbers:
`AS:value` (each `0`–`65535`). That worked when AS numbers were 16 bits wide.

RFC 6793 then introduced **4-byte Autonomous System Numbers (ASNs)**, up to `4,294,967,295`. A
4-byte ASN such as `4200000005` doesn't fit in the 16-bit half of a standard community. Operators
can't even write "do not announce to AS 4200000005" in one.

**Large BGP Communities** (RFC 8092) solve this. Each is 96 bits (12 bytes), split into three
32-bit numbers. They travel in their own path attribute (code `32`, optional transitive):

```figure
type: header
title: BGP Large Community, 65100:0:4200000005
note: "Layout from RFC 8092 §3."
fields:
  - {name: Global Administrator, bits: 32, value: 65100, about: "The AS that defines the meaning: the route server's AS"}
  - {name: Local Data Part 1, bits: 32, value: 0, highlight: true, about: "The function, here 0: do not announce to"}
  - {name: Local Data Part 2, bits: 32, value: 4200000005, highlight: true, about: "The parameter, here the peer to skip: isp"}
```

| Field | Size | Role | Example (`65100:0:4200000005`) |
|---|---|---|---|
| Global Administrator | 32 bits | The AS defining the meaning (e.g. the IXP route server) | `65100` |
| Local Data Part 1 | 32 bits | The action or function code (in RFC 8195 §4.4's route-server example, `0` = do not announce to) | `0` |
| Local Data Part 2 | 32 bits | The target parameter (e.g. the peer's 4-byte AS number) | `4200000005` |

Large communities give 2-byte and 4-byte ASNs identical expressive power and are widely used
as the control language at IXPs; RFC 8195 §4.4 gives a route-server example.

Why three fields and not two? A request such as "don't announce to AS 4200000005" names two networks and one action:
who should act, what to do, and to whom. An 8-byte extended community was already too short to hold two
4-byte AS numbers ([RFC 8092 §1](https://www.rfc-editor.org/rfc/rfc8092.html#section-1)).

The owner gets 32 bits, and the other 64 are free for each operator to use as it likes (the fold below has the origin of the size).

What the design doesn't buy is security. Any AS along the way can add, change or delete a community, so acting on one
means trusting every network in the path ([RFC 8092 §7](https://www.rfc-editor.org/rfc/rfc8092.html#section-7)). The usual guard is for a provider to strip its own
values from arriving routes, except those it offers customers and peers as signals ([RFC 7454 §11](https://www.rfc-editor.org/rfc/rfc7454.html#section-11)).

Step through the two formats side by side, with tags the PYITE labs really use:

```show
title: A standard and a large community, field by field
text: The same kind of request written in each format, and why the standard one runs out of room.
simplifies: "Only the two formats this lesson compares; extended communities (RFC 4360) are left out. The size limits were worked out with python3."
scene:
  type: table
  from: "RFC 1997, RFC 8092 §3; examples from bgp-policy-communities and inet-ixp-route-servers configs"
tables:
  formats:
    columns: [format, size, fields, largest AS it can hold]
    rows: []
  tags in the labs:
    columns: [tag, format, used in, means]
    rows: []
simulate:
  - caption: "A standard community is 32 bits: two 16-bit numbers, written AS:value. The AS half holds at most 65535."
    tables:
      formats: {set: [["standard (RFC 1997)", 32 bits, "AS : value, 16 + 16", "65535"]]}
      tags in the labs: {set: [["65001:100", standard, bgp communities-localpref, "AS 65001: from a customer"]]}
  - caption: "A large community is 96 bits: three 32-bit numbers, Global Administrator, Local Data 1 and Local Data 2. Each part holds up to 4294967295."
    tables:
      formats: {set: [["large (RFC 8092)", 96 bits, "ASN : data 1 : data 2, 32 x 3", "4294967295"]]}
      tags in the labs: {set: [["65001:1:65300", large, bgp customer-signaling, "AS 65001: do not send to 65300"]]}
  - caption: "The route server in inet-ixp-route-servers runs AS 65100, and its member isp is AS 4200000005. 4200000005 is larger than 65535, so no standard community can name it; a large one can."
    tables:
      tags in the labs: {set: [["65100:0:4200000005", large, inet-ixp-route-servers, "route server: not to isp"]]}
    mark: {tags in the labs: {"65100:0:4200000005": {tag: ok}}, formats: {"standard (RFC 1997)": {largest AS it can hold: warn}}}
```

<details class="deeper"><summary>Going deeper: why a large community is 96 bits</summary>

**Why a large community is 96 bits.** The size came out of a remark at the RIPE 72 meeting in May 2016. Ruediger Volk of Deutsche Telekom said that years
of talks about extending communities had gone nowhere, because every extra function restarted the argument. He
suggested keeping them as opaque as RFC 1997's: first who owns the number space, then free bits. That led to 96
bits: 32 for the owner, and 64 that every operator can use as it likes. Volk warned it would take five years even
on a fast track ([Snijders, 2016](https://blog.apnic.net/2016/11/08/large-bgp-communities-start/)). RFC 8092 was published in February 2017.

</details>

<details class="deeper"><summary>Going deeper: the well-known communities and the three community formats</summary>

A few community values mean the same thing on every router, without any agreement:

| Name | Value | Meaning |
|---|---|---|
| NO_EXPORT | 65535:65281 (0xFFFFFF01) | don't send outside this AS (or confederation) |
| NO_ADVERTISE | 65535:65282 (0xFFFFFF02) | don't send to any neighbor at all |
| NO_EXPORT_SUBCONFED | 65535:65283 (0xFFFFFF03) | don't send outside this member AS of a confederation |
| GRACEFUL_SHUTDOWN | 65535:0 (RFC 8326) | this path is about to go away; lower its preference now |
| BLACKHOLE | 65535:666 (RFC 7999) | drop traffic to this prefix |

There are three formats, each its own path attribute, and a route can carry all three:

- **Standard** (RFC 1997, attribute 8): a list of 4-byte values, `AS:value`.
- **Extended** (RFC 4360, attribute 16): 8 bytes each, a type field then 6 bytes of value. Route
  targets for Virtual Private Networks (VPNs) and FlowSpec actions use this format.
- **Large** (RFC 8092, attribute 32): 12 bytes each, `global:local1:local2`.

For large communities, RFC 8092 §3 says duplicates must not be sent and a receiver removes them.
A route-map that sets communities
replaces the whole set unless told to add (FRR's `additive`), the mistake described below.

</details>

```quiz
question: "Why can't a standard community say 'route server AS 65100: don't announce to AS 4200000005'?"
choices:
  - text: "Each half of a standard community is 16 bits, and 4200000005 needs 32"
    correct: true
    why: "A large community has three 32-bit fields: 65100:0:4200000005."
  - text: "Standard communities can only be read by the originating AS"
    why: "Communities are read by anyone whose policy matches them."
  - text: "Route servers don't support communities"
    why: "IXP route servers rely on communities for exactly this control."
```

## Peering at an IXP: bilateral versus multilateral

Paying a transit provider to reach a content network or a broadband Internet Service Provider
(ISP) in the same city wastes money and adds latency. An IXP is a shared Layer 2 Ethernet network,
one large switch or a set of switches, in one or more data centers. Each member connects a router
port to this peering **Local Area Network (LAN)** and gets an IP address on the shared subnet.

Networks exchange routes across that shared LAN in two ways:

- **Bilateral peering:** two members agree directly and configure a dedicated eBGP session between
  their router addresses on the peering LAN. With $N$ members all peering bilaterally, the exchange
  needs $N(N-1)/2$ sessions: 100 members require 4,950 sessions (99 per router); 1,000 members
  require 499,500 sessions.
- **Multilateral peering via a route server (RFC 7947, RFC 7948):** the IXP operates redundant
  **route servers** (RFC 7948 §4.4 recommends more than one). Each member configures a single eBGP session to the route server.
  It sends its routes once, and receives the routes of every other member on the route server. The
  total number of sessions grows with $N$, instead of with $N^2$.

Sessions are only the visible part of the cost. For each bilateral peer, you have to find the right person, agree, and
configure both ends. A newcomer therefore does a lot of work before its port is worth anything, and every member
already there has work to do for each newcomer ([RFC 7948 §2](https://www.rfc-editor.org/rfc/rfc7948.html#section-2)). With a route server, the newcomer reaches
everyone on it at once, and the others may not have to change anything ([§3](https://www.rfc-editor.org/rfc/rfc7948.html#section-3)).

<details class="deeper"><summary>Going deeper: what you give up with a route server</summary>

One session for everything is convenient, and it removes some things a bilateral session gave you.

- **Your own outbound filter.** On a bilateral session, you decide what each peer hears. On a route server only the
  server can filter toward another member, so you depend on it to do so (RFC 7947 §2.3.1). That's why the action
  communities exist.
- **A warning when the switch breaks.** With a bilateral session, BGP messages usually cross the same switches as the
  packets, so a broken path takes the session down with it. With a route server, two members can both reach the
  server but not each other. The routes stay up and the traffic is dropped (RFC 7948 §4.7). You'd see an
  Established session, good routes, and no replies.
- **Independence.** One faulty server could affect every member, so exchanges are advised to run several, set up to
  give identical routes (RFC 7948 §4.4).

The two kinds can run side by side, and it's not unusual to have both (RFC 7948 §3). The extra paths simply enter the
normal decision process.

</details>

<details class="deeper"><summary>Going deeper: what an IXP does to keep the shared LAN healthy</summary>

One big Ethernet segment with hundreds of routers on it has its own failure modes, so IXPs are
strict about what members may send. Rules differ per IXP; the Amsterdam Internet Exchange (AMS-IX)
allowed-traffic policy is a typical public example.

- **One Media Access Control (MAC) address per port.** AMS-IX requires every frame from a member's
  port to carry the same source MAC address, so a member can't bridge its own network into the
  IXP by mistake.
- **Only IPv4, Address Resolution Protocol (ARP) and IPv6.** AMS-IX accepts only those three
  Ethertypes, and bars link-local protocols such as Spanning Tree, Cisco Discovery Protocol,
  Dynamic Host Configuration Protocol (DHCP) and IPv6 router advertisements.
- **No proxy ARP.** Every member's router hears the address queries of every other member. A router
  that answers for addresses it doesn't own (proxy ARP) can draw in traffic meant for others, and
  AMS-IX forbids it.
- **Next-hop hijacking** (RFC 7948 §4.8): a member could announce a route with another member's
  address as the next hop. RFC 7948 says route servers SHOULD check that the next hop matches the
  interface address of the member that sent the route, and drop it if it belongs to another AS.

</details>

```mermaid
sequenceDiagram
  participant M1 as Member A (AS 65001, .1)
  participant RS as Route Server (AS 65100, .100)
  participant M2 as Member B (AS 4200000005, .5)
  M2->>RS: UPDATE 192.0.2.0/24, AS_PATH [4200000005], NEXT_HOP .5
  RS->>M1: UPDATE 192.0.2.0/24, AS_PATH [4200000005], NEXT_HOP .5
  Note over M1,M2: Data packets go directly .1 -> .5 across the IXP switch
```

```show
title: Bilateral sessions versus one route server
text: Step through four members of an IXP exchanging routes both ways.
simplifies: Four members on one peering LAN; the switch itself is not drawn.
stage:
  nodes:
    a: {at: [40, 40], label: "A AS 65001 .1"}
    b: {at: [460, 40], label: "B AS 4200000005 .5"}
    c: {at: [40, 260], label: "C AS 65030 .3"}
    d: {at: [460, 260], label: "D AS 65040 .4"}
    rs: {at: [250, 150], label: "route server .100"}
  links: [a-b, a-c, a-d, b-c, b-d, c-d, a-rs, b-rs, c-rs, d-rs]
simulate:
  - caption: Bilaterally, every pair needs its own session. Four members need 6; 100 would need 4,950.
    ports: {a:b: {text: "3 sessions each", tone: warn}}
  - caption: With a route server, B sends its prefix once.
    send: [{from: b, to: rs, label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: 4200000005, NEXT_HOP: .5}, tag: [AS_PATH, NEXT_HOP]}]
  - caption: The route server passes it to every other member with AS_PATH and NEXT_HOP untouched.
    send:
      - {from: rs, to: a, label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: 4200000005, NEXT_HOP: .5}, tag: [AS_PATH, NEXT_HOP]}
      - {from: rs, to: c, label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: 4200000005, NEXT_HOP: .5}, tag: [AS_PATH, NEXT_HOP]}
      - {from: rs, to: d, label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: 4200000005, NEXT_HOP: .5}, tag: [AS_PATH, NEXT_HOP]}
  - caption: A's packets for 192.0.2.0/24 go straight to .5 across the peering LAN. The route server never carries data.
    send: [{path: [a, b], label: "dst 192.0.2.10", color: "#e8590c"}]
```

```quiz
question: "An IXP has 100 members. How many BGP sessions does each member need with a route server, compared with full bilateral peering?"
choices:
  - text: "One (or two, for redundant route servers) instead of 99"
    correct: true
    why: "Each member peers only with the route server, which redistributes everyone's routes."
  - text: "99 either way"
    why: "The route server's point is to replace those 99 sessions."
  - text: "4,950"
    why: "That's the total for the whole IXP with bilateral peering, not per member."
```

## How a route server stays transparent

A route server only handles routes (the **control plane**); it never forwards members' data
packets. RFC 7947 §2.2 defines two rules that keep it out of the data path and out of BGP path
lengths:

1. **Unchanged `NEXT_HOP` (§2.2.1):** when the route server re-advertises Member B's prefix to
   Member A, it preserves Member B's peering LAN IP address (`.5`) as `NEXT_HOP` instead of
   rewriting it to `.100`. Member A's packets flow straight across the Ethernet switch to Member B.
2. **Unchanged `AS_PATH` (§2.2.2):** the route server does *not* prepend its own AS (`65100`) to
   `AS_PATH`. Member A sees path `4200000005` — the exact same length as a bilateral session.

Why go to such lengths to stay invisible? The route server is a broker. If it changed an attribute, a member could
pick a different path than it would have picked from the original, and the broker would have overruled the members'
own policies ([RFC 7947 §2.2](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2)). The same reasoning covers MED, which a normal router doesn't pass on, but a
route server should ([§2.2.3](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2.3)).

The two rules don't have the same force. Keeping the next hop is a MUST. Leaving out the AS number is only a SHOULD,
solely because some older client routers can't turn off the check described next
([§2.2.2.1](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2.2.1)). Some exchanges may therefore show up in your paths.

That second rule trips a classic BGP safety check: **first-AS enforcement** (RFC 4271 §6.3). By
default, many BGP implementations check that the leftmost AS in a received eBGP `AS_PATH` is the
peer's own AS. A transparent route server (AS `65100`) sends paths that start with each member's AS
(`4200000005`). So a client with first-AS enforcement on silently discards every route from the
route server. Clients must turn this check off on the route server session (RFC 7948 §4.5).

Turn it off there and nowhere else. The check catches malformed paths, and RFC 7947 warns that without it, corrupted
updates can spread and routing loops could form. It says the check should stay on except where a route server
needs it off ([§3](https://www.rfc-editor.org/rfc/rfc7947.html#section-3)).

<details class="deeper"><summary>Going deeper: the first design for a transparent route server</summary>

In 1995 Dimitry Haskin of Bay Networks proposed route servers as a cure for the full mesh, relaying routes "unmodified"
so that members see what direct peering would show them ([RFC 1863, §1](https://www.rfc-editor.org/rfc/rfc1863.html#section-1)). By 2005 no
implementation of that exact design existed ([RFC 4223 §1](https://www.rfc-editor.org/rfc/rfc4223.html#section-1)), but the principle is the one in today's standard, RFC 7947 of 2016.

</details>

```show
title: First-AS enforcement versus a transparent route server
text: Step through member A receiving B's route via the route server.
simplifies: A's session to the route server is configured with remote-as 65100.
stage:
  nodes:
    b: {at: [40, 150], label: "B AS 4200000005"}
    rs: {at: [250, 150], label: "route server AS 65100"}
    a: {at: [460, 150], label: "A AS 65001"}
  links: [b-rs, rs-a]
simulate:
  - caption: The route server passes B's route on without adding 65100, so the path starts with 4200000005.
    send: [{from: rs, to: a, label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: 4200000005, NEXT_HOP: .5}, tag: [AS_PATH]}]
  - caption: With first-AS enforcement on, A expects the path to start with 65100, the peer's AS. It doesn't, so every route is discarded. The session stays Established with 0 prefixes.
    send: [{from: rs, to: a, label: UPDATE, color: "#c92a2a", drop: "first AS ≠ 65100", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: 4200000005}, tag: [AS_PATH]}]
    ports: {a:rs: {text: "Established, 0 pfx", tone: bad}}
  - caption: A turns off first-AS enforcement on this one session. B's route is accepted.
    send: [{from: rs, to: a, label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 192.0.2.0/24, AS_PATH: 4200000005}, tag: [AS_PATH]}]
    ports: {a:rs: {text: "1 pfx", tone: ok}}
```

```quiz
question: "Why does a route server keep the members' NEXT_HOP instead of putting its own address there?"
choices:
  - text: "So traffic goes directly between members across the switch; the route server stays out of the data path"
    correct: true
    why: "If NEXT_HOP were .100, every packet would have to go through a box that isn't built to forward traffic."
  - text: "Because NEXT_HOP can't be changed on eBGP"
    why: "eBGP normally does rewrite NEXT_HOP; route servers deliberately don't."
  - text: "To hide which member owns the prefix"
    why: "AS_PATH still shows the member; NEXT_HOP is about where packets go."
```

### Route server filtering and path hiding

One member's typo on a route server reaches hundreds of networks at once. So production IXPs
filter what each member sends, using **Internet Routing Registry (IRR)** databases (RFC 7948 §4.3,
§4.6.2). Many also use Resource Public Key Infrastructure (RPKI) Route Origin Validation (ROV),
which checks each route's origin AS against signed records. The Mutually Agreed Norms for Routing
Security (MANRS) program for IXPs asks for route server filtering "based on routing information
data (IRR and/or RPKI)".

Route servers also face a subtle problem called **path hiding** (RFC 7947 §2.3). Suppose a route
server keeps one global best path per prefix. Member A's path is best, and A tags it "do not
announce to Member C". Member C then receives *nothing* for that prefix, even if Member B announced
a perfectly good path too. Production route servers solve this in one of two ways:

- a **per-client RIB**: run best-path selection separately for each client, after that client's
  export filters;
- **Advertisement of Multiple Paths (ADD-PATH)** (RFC 7911): send more than one path per prefix.

The cause is ordinary BGP behavior in an unusual place. A normal router picks one best path (the lesson's own gloss: it needs only one
to forward by). A route server makes that choice once *on behalf of everyone*, although its members have
different policies ([RFC 7947 §2.3.1](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.3.1)). With no per-member policy, nothing would ever be hidden.

Each fix has its price:

- The per-client RIB needs nothing from the members, which is why RFC 7947 calls it the most portable
  ([§2.3.2.1](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.3.2.1)). The server pays instead: processor and memory needs grow roughly with paths
  times clients ([RFC 7948 §4.2](https://www.rfc-editor.org/rfc/rfc7948.html#section-4.2)).
- ADD-PATH lets each member choose for itself, but both ends must support it. In plain BGP, a second announcement for
  the same prefix replaces the first ([§2.3.2.2.2](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.3.2.2.2)).

Path hiding is a security matter too. A member could announce a prefix with an attractive path, tag it so that nobody
receives it, and so remove everyone else's path from view ([RFC 7948 §5](https://www.rfc-editor.org/rfc/rfc7948.html#section-5)).

```show
title: Path hiding at a route server
text: Step through two members announcing the same prefix, one asking not to be sent to C.
simplifies: A single global best path, then a per-client RIB; communities shown as chips.
stage:
  nodes:
    a: {at: [40, 40], label: "Member A"}
    b: {at: [40, 260], label: "Member B"}
    rs: {at: [250, 150], label: "route server"}
    c: {at: [460, 150], label: "Member C"}
  links: [a-rs, b-rs, rs-c]
simulate:
  - caption: A and B both announce 198.51.100.0/24. A's path is best, and A tags it do not announce to C.
    send:
      - {from: a, to: rs, label: "best, not to C", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, LARGE_COMMUNITY: "65100:0:C's AS"}, tag: [LARGE_COMMUNITY]}
      - {from: b, to: rs, label: "backup", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24}, tag: [NLRI]}
  - caption: With one global best path, the route server would send A's path to C, but A forbids that, so C gets nothing, although B's path was fine.
    send: [{from: rs, to: c, label: "A's path", color: "#c92a2a", drop: "hidden", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24}}]
  - caption: With a per-client RIB, the route server picks the best path C may receive, which is B's, and sends that.
    send: [{from: rs, to: c, label: "B's path", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, Path from: B}, tag: [Path from]}]
```

## What goes wrong and how you'd see it

- **Prepending ignored by an upstream:** you prepend three times toward Backup Upstream 2, yet
  traffic from Upstream 2's customers still arrives on the backup link. Looking at Upstream 2's
  BGP table shows `best (Local Pref)` — its customer `LOCAL_PREF` won before `AS_PATH` length was
  even checked.
- **Forgetting `additive` when setting communities:** setting a community without the `additive`
  keyword wipes out every existing community on the route (such as region or customer tags),
  breaking downstream policies silently.
- **Route server session `Established` with `0` prefixes received:** the Transmission Control
  Protocol (TCP) connection and the BGP `OPEN` succeeded, but `enforce-first-as` rejected every `UPDATE` because the route server's AS is
  missing from the start of `AS_PATH`.
- **Asymmetric blackhole after selective withdrawal:** telling an IXP route server "do not
  announce my prefix to Member B" stops Member B from sending traffic to you over the IXP, while
  you still send traffic to Member B over the IXP. If Member B has no alternate transit route back
  to you, replies disappear.

```quiz
question: "A route server session is Established but you receive 0 prefixes and the rejected counter climbs. What's the most likely cause?"
choices:
  - text: "First-AS enforcement is rejecting routes whose path doesn't start with the route server's AS"
    correct: true
    why: "A transparent route server never adds its own AS, so this check must be off on that session."
  - text: "The route server is forwarding traffic instead of routes"
    why: "Route servers never forward data, and that wouldn't stop routes being received."
  - text: "The TCP session is down"
    why: "The session is Established; the UPDATEs arrive and are then rejected."
```

```quiz
question: "You tell the route server 'don't announce my prefix to Member B'. Why can replies go missing?"
choices:
  - text: "B no longer sends traffic to you via the IXP, but you still send to B via the IXP; if B has no other route back to you, its replies are lost"
    correct: true
    why: "Selective announcements change one direction only, creating an asymmetric path that may have no return."
  - text: "The route server also stops your traffic to B"
    why: "It only stops your announcement reaching B; your routes from B are unaffected."
  - text: "B's router crashes"
    why: "Nothing crashes; B simply lacks a route back to you through the IXP."
```

## Seen in a running lab

In `inet-ixp-route-servers`, `edge` (AS 65001) peers bilaterally with `cdn` (Task 1) and then with the
exchange's route server `rs` (AS 65100, Task 2, including `no neighbor 192.168.1.100
enforce-first-as`). On `edge`:

```text
edge# show bgp summary
...
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
192.168.1.4     4      65004         4         4        4    0    0 00:00:19            1        1 cdn (bilateral)
192.168.1.100   4      65100        11         7        4    0    0 00:00:19            3        1 IXP route server

edge# show bgp ipv4 unicast
...
     Network          Next Hop            Metric LocPrf Weight Path
 *>  192.0.2.0/24     192.168.1.5              0             0 4200000005 i
 *>  198.51.100.0/24  192.168.1.4              0             0 65004 i
 *                    192.168.1.4              0             0 65004 i
 *>  198.51.100.0/25  192.168.1.5              0             0 4200000005 i
 *>  203.0.113.0/24   0.0.0.0                  0         32768 i
```

One session to `rs` brings routes from every member: 3 prefixes, against 1 from the bilateral
session with cdn. The route server is transparent. No path contains its AS 65100, and the next hops
are the members' own addresses on the peering LAN: `192.168.1.5` for `isp`, `192.168.1.4` for cdn.
Traffic goes straight from member to member across the exchange LAN; `rs` only handles the BGP.
cdn's `/24` arrives twice, over the bilateral session and through `rs`, with identical next hop and
AS path. The `/25` from `isp` is a leak: isp has no right to announce part of cdn's block, and as a
more specific route it pulls half of cdn's traffic through isp. Filtering it once, on the route
server, is the lab's Part 3.

## Summary

- Your own routers decide how traffic leaves. Everyone else's routers decide how it arrives, so inbound you can only influence the choice.
- Forwarding uses the longest matching prefix first. Only between paths for the same prefix does BGP compare LOCAL_PREF, then AS path length, then MED and the later steps.
- LOCAL_PREF steers outbound traffic for the whole AS and is never sent to an external peer.
- Steer with preferences, never with filters. A path you filtered out can't take over when the primary fails.
- The four inbound tools are prepending, MED, action communities and more-specific prefixes. A network that prefers its customers' routes ignores your prepends, while a community can change its LOCAL_PREF.
- A standard community has two 16-bit halves, so it can't name a 4-byte AS number. A large community has three 32-bit numbers.
- Bilateral peering needs a session with every peer. A route server needs one session, keeps the next hop and AS path unchanged, and never carries traffic.
- Because the route server leaves its AS out of the path, first-AS enforcement must be off on that one session. A server with one shared best path can also hide valid paths from members.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Multihoming | Buying transit from two or more providers | Outbound is yours, inbound is theirs |
| Longest-Prefix Match (LPM) | The forwarding rule that the most specific prefix containing the destination wins, before any BGP attribute | The BGP decision process at the edge |
| LOCAL_PREF | A preference shared inside one AS; the higher value wins | Controlling outbound traffic: LOCAL_PREF |
| AS-path prepending | Repeating your own AS number in an announcement so that the path looks longer | 1. AS-path prepending |
| Multi-Exit Discriminator (MED) | A number that asks one neighboring AS to use a particular link; the lower value wins | 2. Multi-Exit Discriminator (MED) |
| Action community | A tag you attach to a route to ask the provider's routers to treat it in a published way | 3. Upstream action communities (RFC 1998) |
| De-aggregation | Announcing more-specific pieces of a block so that longest match pulls traffic to one link | 4. More-specific prefixes (de-aggregation) |
| Large community | A 96-bit tag: who defines it, the action, and the target, 32 bits each | Standard versus large BGP communities |
| Bilateral peering | A dedicated BGP session agreed between two members | Peering at an IXP: bilateral versus multilateral |
| Route server | The exchange's BGP speaker: each member has one session to it and receives every other member's routes | Peering at an IXP: bilateral versus multilateral |
| First-AS enforcement | The check that a received path starts with the peer's own AS | How a route server stays transparent |
| Path hiding | A member receives nothing for a prefix because the server's one best path is barred to it, though another path exists | Route server filtering and path hiding |

## Check your understanding

1. Your network is multihomed to Provider A (3 AS hops from a popular destination) and Provider B
   (2 AS hops). You want outbound traffic to use Provider A. Should you use AS-path prepending or
   `LOCAL_PREF`, and why?

   <details class="deeper"><summary>Answer</summary>

   **`LOCAL_PREF`.** Outbound traffic is decided by your own router, and raising `LOCAL_PREF` on
   routes from Provider A beats Provider B's shorter `AS_PATH`. Prepending changes what you
   announce, so it only affects inbound traffic.

   </details>

2. Why can a standard 32-bit BGP community not encode the instruction "route server AS 65100: do
   not announce this prefix to peer AS 4200000005"?

   <details class="deeper"><summary>Answer</summary>

   A standard community (RFC 1997) only has two 16-bit fields (`0`–`65535`). A 4-byte AS number
   like `4200000005` overflows 16 bits. A 96-bit Large Community (RFC 8092) provides three 32-bit
   fields (`65100:0:4200000005`).

   </details>

3. Your new BGP session to an IXP route server reaches `Established`, but your router installs
   zero prefixes from it and its rejected/withdrawn counter climbs. What is the most likely cause?

   <details class="deeper"><summary>Answer</summary>

   **First-AS enforcement.** A transparent route server omits its own AS from `AS_PATH`, so the
   leftmost AS belongs to another member. Disabling `enforce-first-as` on the route server session
   allows the routes to be accepted.

   </details>

4. If an IXP route server crashes, do active data flows between two members stop immediately?

   <details class="deeper"><summary>Answer</summary>

   Not immediately, because the route server is not in the data path (`NEXT_HOP` points straight
   at the other member's router). Packets keep flowing across the switch until the BGP hold timer
   expires and the routers withdraw the routes learned from the dead route server.

   </details>

## Where you'll see this

- `inet-multihoming-te`: steer outbound traffic with `LOCAL_PREF`, steer inbound traffic with
  AS-path prepending and upstream action communities, and test failover by pulling the primary
  link.
- `inet-ixp-route-servers`: build a bilateral session, join a transparent route server, disable
  first-AS enforcement, filter a member's leak, and steer announcements with large communities.
- `inet-ipv6-edge`: apply multihoming and edge filtering to IPv6, where Network Address
  Translation (NAT) cannot rescue a failed provider.
- `inet-troubleshooting-2`: diagnose why a backup link still carries traffic although it is
  prepended three times.

## Reference

- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): the decision process; §9.1.2.2 for MED
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html), [RFC 4360](https://www.rfc-editor.org/rfc/rfc4360.html), [RFC 8092](https://www.rfc-editor.org/rfc/rfc8092.html): standard, extended and large communities
- Enke Chen and Tony Bates, ["An Application of the BGP Community Attribute in Multi-home Routing"](https://www.rfc-editor.org/rfc/rfc1998.html), RFC 1998, August 1996: communities for multihoming policy; AS-based LOCAL_PREF customization and its drawbacks (§2); one uniform community-based policy (§3.2); MCI's LOCAL_PREF values 100, 90, 80, 70 and communities 3561:70 to 3561:90 (§4) (3. Upstream action communities and its fold)
- [RFC 8195 §4.4](https://www.rfc-editor.org/rfc/rfc8195.html#section-4.4): large community examples, including route-server announcement control
- [RFC 8326](https://www.rfc-editor.org/rfc/rfc8326.html): GRACEFUL_SHUTDOWN
- [RFC 7947 §2.2, §2.3](https://www.rfc-editor.org/rfc/rfc7947.html): route server attribute transparency and path hiding
- [RFC 7948 §4.3, §4.5, §4.6.2, §4.8](https://www.rfc-editor.org/rfc/rfc7948.html): route server filtering with IRR data, the AS_PATH consistency check, BGP NEXT_HOP hijacking at route servers (Going deeper: what an IXP does)
- [RFC 7911](https://www.rfc-editor.org/rfc/rfc7911.html): ADD-PATH
- [RFC 7454 §6](https://www.rfc-editor.org/rfc/rfc7454.html#section-6): prefix filtering and length limits
- [RFC 3345 §2.3, §3.2](https://www.rfc-editor.org/rfc/rfc3345.html#section-2.3): persistent MED oscillation and its workarounds (Going deeper: the MED knobs)
- [RFC 8092 §3](https://www.rfc-editor.org/rfc/rfc8092.html#section-3): duplicate large communities (Going deeper: well-known communities)
- [MANRS for IXPs, Action 1](https://manrs.org/ixps/): route server filtering with IRR and/or RPKI data (Route server filtering)
- [FRR BGP documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp bestpath med missing-as-worst`, `always-compare-med`, `deterministic-med`, `set community ... additive` (Going deeper folds)
- [AMS-IX allowed traffic](https://www.ams-ix.net/ams/documentation/allowed-traffic): Ethertypes, one MAC per port, no proxy ARP, banned link-local protocols (Going deeper: what an IXP does)
- MCI Communications Corporation (the company name behind "MCI" in RFC 1998), [Wikipedia](https://en.wikipedia.org/wiki/MCI_Communications)
- [RFC 4271 §1](https://www.rfc-editor.org/rfc/rfc4271.html#section-1), [§5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5), [§9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2) and [Appendix B](https://www.rfc-editor.org/rfc/rfc4271.html#appendix-B): destination-based forwarding and what policy it allows; LOCAL_PREF stays inside the AS; how path length is counted; LOCAL_PREF and the renamed MED as version 4 changes (Going deeper: exit preferences before LOCAL_PREF; how MED got its name)
- G. Huston, [RFC 3221 §4.5, §7.3](https://www.rfc-editor.org/rfc/rfc3221.html#section-4.5), "Commentary on Inter-Domain Routing in the Internet", December 2001: more-specifics as a share of the table; more-specifics use limited knowledge of remote route selection
- J. Abley and others, [RFC 4116 §3](https://www.rfc-editor.org/rfc/rfc4116.html#section-3), "IPv4 Multihoming Practices and Limitations", July 2005: provider-independent and provider-aggregatable addresses (Going deeper: whose addresses)
- D. McPherson and K. Patel, [RFC 4277 §7.1, §8, §20](https://www.rfc-editor.org/rfc/rfc4277.html#section-7.1), "Experience with the BGP-4 Protocol", January 2006: why MED is weak and compared within one AS; why LOCAL_PREF was added; the NSFNET policy database
- D. McPherson and V. Gill, [RFC 4451 §2.2, §3.2, §4](https://www.rfc-editor.org/rfc/rfc4451.html#section-2.2), "BGP MULTI_EXIT_DISC (MED) Considerations", March 2006: hot and cold potato, the history of the missing MED, operators resetting MEDs
- T. Griffin and G. Huston, [RFC 4264 §2, §3](https://www.rfc-editor.org/rfc/rfc4264.html#section-2), "BGP Wedgies", November 2005: customer, peer and provider preference; prepending isn't deterministic; wedged backup states. [RFC 8195 §4.3.3](https://www.rfc-editor.org/rfc/rfc8195.html#section-4.3.3): the same caution for large communities
- M. McBride and others, [draft-ietf-grow-as-path-prepending-19](https://www.ietf.org/archive/id/draft-ietf-grow-as-path-prepending-19.txt), "AS Path Prepending", April 2026 (work in progress; the datatracker lists this version as expired since October 2026): uses, prepending to all, the 5-copy guideline (1. AS-path prepending)
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html), Introduction: why routes are grouped by a tag
- V. Fuller, T. Li, J. Yu and K. Varadhan, [RFC 1519 §1](https://www.rfc-editor.org/rfc/rfc1519.html#section-1), September 1993: the problems CIDR was meant to solve (4. More-specific prefixes)
- [RFC 4984 §3.1.3](https://www.rfc-editor.org/rfc/rfc4984.html#section-3.1.3), "Report from the IAB Workshop on Routing and Addressing", September 2007: individual gain, overall cost (4. More-specific prefixes)
- [RFC 7454 §6.1.3, §11](https://www.rfc-editor.org/rfc/rfc7454.html#section-6.1.3): the /24 limit as existing practice; stripping your own communities on arrival
- [RFC 8092 §1, §7](https://www.rfc-editor.org/rfc/rfc8092.html#section-1): why extended communities were too short; trust in every AS on the path
- Job Snijders, ["Where did Large BGP Communities start?"](https://blog.apnic.net/2016/11/08/large-bgp-communities-start/), APNIC Blog, 8 November 2016: the origin of the 96-bit format (Going deeper: why a large community is 96 bits)
- [RFC 7947 §2.2, §2.3, §3](https://www.rfc-editor.org/rfc/rfc7947.html#section-2.2): the reasons for transparency, path hiding and its fixes, the cost of disabling the AS path check
- [RFC 7948 §2, §3, §4.2, §4.4, §4.7, §5](https://www.rfc-editor.org/rfc/rfc7948.html#section-2): the work of bilateral peering, server scaling, redundancy, switch faults a route server hides, path hiding as an attack
- D. Haskin, [RFC 1863 §1](https://www.rfc-editor.org/rfc/rfc1863.html#section-1), "A BGP/IDRP Route Server alternative to a full mesh routing", October 1995, and [RFC 4223 §1](https://www.rfc-editor.org/rfc/rfc4223.html#section-1), which made it historic
- Merit Network, [The Routing Arbiter Project](https://www.merit.edu/research/projects/the-routing-arbiter-project/) and [Route Coordination at Network Access Points](https://www.merit.edu/research/projects/route-coordination-at-network-access-points/): early route servers at US exchanges (Introduction)
