# Edge traffic engineering and IXP peering

Connecting your network to the Internet with a single upstream link creates a single point of
failure and gives you zero leverage over price or path quality. Most serious edge networks buy
transit from two or more providers (**multihoming**) and join a local **Internet Exchange Point
(IXP)** to exchange traffic directly with nearby networks for free. This lesson explains how
Border Gateway Protocol (BGP) steers traffic in both directions and how IXP route servers scale
peering from dozens to hundreds of neighbours.

## Outbound is yours, inbound is theirs

Every packet crossing your border travels in one of two directions, and completely different
routers make the decision in each direction:

- **Outbound traffic** (from your users to the Internet) is routed by *your* routers. You receive
  routes from both upstreams, run the BGP decision process inside your own Autonomous System (AS),
  and pick whichever exit you prefer. You have complete control.
- **Inbound traffic** (from the Internet back to your users) is routed by *everyone else's*
  routers. You announce your Internet Protocol (IP) prefixes to both upstreams, those upstreams
  propagate your announcements across the Internet, and each remote network runs its own BGP
  policy to decide which way to reach you. You can only **influence** their choice, never force it.

As a result, Internet traffic is routinely **asymmetric**: packets to a server leave through
Upstream 1 while the server's replies return through Upstream 2. Asymmetric routing is normal on
the Internet, though it surprises engineers who expect a single symmetric path — and it becomes
critical when you deploy stateful firewalls or strict reverse-path checks.

## The BGP decision process at the edge

Whether your router is picking an exit or a remote router is picking an entrance, both follow the
same BGP best-path selection algorithm (Request for Comments (RFC) 4271 §9.1). Before BGP even
runs, forwarding always obeys **Longest-Prefix Match (LPM)**: a `/25` always beats a `/24` in the
Forwarding Information Base (FIB), regardless of any BGP attribute.

For two paths to the *exact same prefix*, routers compare attributes from top to bottom until one
breaks the tie:

| Step | Attribute | Scope | Edge engineering role |
|---|---|---|---|
| 1 | **Weight** (vendor-local) | Single router only | Overrides everything on one router; never leaves the box |
| 2 | **LOCAL_PREF** | Inside one AS | Primary outbound lever; higher wins (default `100`) |
| 3 | **Locally originated** | Single router | Prefers routes this router originated itself |
| 4 | **AS_PATH length** | Internet-wide | Primary inbound lever via prepending; shorter wins |
| 5 | **Origin** | Internet-wide | `IGP` (`i`) beats `EGP` (`e`) beats `Incomplete` (`?`) |
| 6 | **Multi-Exit Discriminator (MED)** | Between two adjacent ASes | Suggests which link into your AS a single peer should use; lower wins |
| 7 | **eBGP over iBGP** | Inside one AS | Hot-potato routing: exit the AS as soon as possible |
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

## Controlling outbound traffic: LOCAL_PREF

To steer outbound traffic onto your preferred upstream (say a cheaper or larger link to Upstream
1), you raise `LOCAL_PREF` on routes learned from Upstream 1 — for example from the default `100`
to `200`. Because `LOCAL_PREF` is compared at Step 2, it beats a shorter `AS_PATH` from Upstream 2.

`LOCAL_PREF` is a well-known discretionary attribute carried over internal BGP (iBGP) to every
router in your AS, and stripped before advertising to external BGP (eBGP) peers. Upstream 2's
routes remain in your Routing Information Base (RIB) as a live backup: if Upstream 1's session
drops, your router withdraws the `LOCAL_PREF 200` routes and fails over to Upstream 2 immediately.

That illustrates the golden rule of multihoming: **steer with preferences, never with filters**.
Dropping Upstream 2's routes to keep traffic off it would destroy your backup when Upstream 1
fails.

## Influencing inbound traffic: four levers and their trade-offs

Because you cannot set `LOCAL_PREF` on someone else's router directly, edge engineers rely on four
inbound tools, from gentlest to most aggressive:

### 1. AS-path prepending

When advertising your prefix `203.0.113.0/24` to your backup upstream, you repeat your own AS
number in the `AS_PATH` (for example `65001 65001 65001` instead of `65001`). Remote networks
comparing AS-path length at Step 4 see a longer path via your backup and prefer your primary.

**Worked example:** Suppose Upstream 1 is 3 AS hops from a remote network (`65020 65002 65001`)
while your backup Upstream 2 is 2 AS hops away (`65003 65001`). Adding one extra copy of `65001`
toward Upstream 2 creates a 3-vs-3 tie, which falls through to unpredictable late tie-breakers.
Adding **two** extra copies makes Upstream 2's path 4 hops (`65003 65001 65001 65001`), cleanly
losing to Upstream 1's 3 hops.

**The catch:** Prepending is a *request*, not a command. Most providers assign a higher
`LOCAL_PREF` to direct customer routes (say `200`) than to routes learned from peers (`100`).
Upstream 2 itself — and any customer of Upstream 2 — compares `LOCAL_PREF` at Step 2 and never
even reaches Step 4. You could prepend ten times and Upstream 2 would still send traffic straight
down your backup link. Worse, excessive prepending (more than 3–5 copies) rarely shifts extra
traffic and makes your prefix easier to hijack with a shorter forged path.

### 2. Multi-Exit Discriminator (MED)

The **Multi-Exit Discriminator (MED)** is an optional non-transitive metric (lower wins) used when
you have **two or more links to the same provider** (for example, one in New York and one in
London). By default, a router only compares MED between paths learned from the *same* neighbouring
AS (RFC 4271 §9.1.2.2). MED has no effect between two *different* upstreams, and many providers
reset or ignore customer MEDs unless you agree on it in advance.

### 3. Upstream action communities (RFC 1998)

Most transit providers publish a menu of **action communities** — tags you attach to your outbound
announcement that instruct the provider's own routers how to treat your route:

- *Lower local preference inside the provider's AS* (e.g. `65003:80`): makes your backup link a
  true backup even for Upstream 2's own customers, beating Upstream 2's default customer
  `LOCAL_PREF`!
- *Selective prepending* (e.g. `65003:2`): tells Upstream 2 to prepend its own AS twice only when
  advertising to external peers, keeping the short path for its direct customers.
- *Selective no-export*: tells Upstream 2 not to advertise your prefix to a specific peer or
  region.

Communities are far cleaner than blind prepending because they let you act *inside* the upstream's
decision process, including Step 2 (`LOCAL_PREF`).

### 4. More-specific prefixes (de-aggregation)

If you hold a `/23` (`203.0.112.0/23`), you can announce the covering `/23` to both upstreams and
announce the two halves (`203.0.112.0/24` and `203.0.113.0/24`) only to Upstream 1. Because LPM
runs before BGP best-path selection, every router on the Internet sends traffic to Upstream 1,
overriding every remote `LOCAL_PREF`. If Upstream 1 fails, the `/24`s withdraw and the covering
`/23` on Upstream 2 takes over.

The cost is global routing table bloat: every router on the Internet must store extra prefixes,
and almost every network drops IPv4 prefixes longer than `/24` (RFC 7454 §6). De-aggregation is a
last resort, and you must never split a `/24` into `/25`s for the public Internet.

## Standard versus large BGP communities

A **standard BGP community** (RFC 1997) is a 32-bit value written as two 16-bit numbers:
`AS:value` (each `0`–`65535`). That worked when AS numbers were 16 bits wide.

Since RFC 6793 introduced **4-byte Autonomous System Numbers (ASNs)** (up to `4,294,967,295`), a 4-byte ASN such as
`4200000005` no longer fits in the 16-bit half of a standard community. Operators could not even
write "do not announce to AS 4200000005" in a standard community.

**Large BGP Communities** (RFC 8092) solve this with a 96-bit (12-byte) attribute (path attribute
code `32`, optional transitive) divided into three 32-bit unsigned integers:

```figure
type: header
title: BGP Large Community (RFC 8092 §3), 65100:0:4200000005
fields:
  - {name: Global Administrator, bits: 32, value: 65100, about: "The AS that defines the meaning: the route server's AS"}
  - {name: Local Data Part 1, bits: 32, value: 0, highlight: true, about: "The function, here 0: do not announce to"}
  - {name: Local Data Part 2, bits: 32, value: 4200000005, highlight: true, about: "The parameter, here the peer to skip: isp"}
```

| Field | Size | Role | Example (`65100:0:4200000005`) |
|---|---|---|---|
| Global Administrator | 32 bits | The AS defining the meaning (e.g. the IXP route server) | `65100` |
| Local Data Part 1 | 32 bits | The action or function code (RFC 8195 §4.4: `0` = do not announce) | `0` |
| Local Data Part 2 | 32 bits | The target parameter (e.g. the peer's 4-byte AS number) | `4200000005` |

Large communities give 2-byte and 4-byte ASNs identical expressive power and are now the standard
control language at modern IXPs.

## Peering at an IXP: bilateral versus multilateral

Paying a transit provider to reach a content network or broadband Internet Service Provider (ISP) in the same city wastes
money and adds latency. An **Internet Exchange Point (IXP)** is a shared Layer 2 Ethernet fabric
(a large switch or switched fabric) in one or more data centres. Each member connects a border
router port to the peering **Local Area Network (LAN)** and receives an IP address on the shared
subnet.

Networks exchange routes across that shared LAN in two ways:

- **Bilateral peering:** two members agree directly and configure a dedicated eBGP session between
  their router addresses on the peering LAN. With $N$ members all peering bilaterally, the exchange
  needs $N(N-1)/2$ sessions: 100 members require 4,950 sessions (99 per router); 1,000 members
  require 499,500 sessions.
- **Multilateral peering via a route server (RFC 7947, RFC 7948):** the IXP operates one or two
  redundant **route servers**. Each member configures a single eBGP session to the route server,
  sends its routes once, and receives the routes of every other route-server participant. Session
  count drops from $O(N^2)$ to $O(N)$.

```mermaid
sequenceDiagram
  participant M1 as Member A (AS 65001, .1)
  participant RS as Route Server (AS 65100, .100)
  participant M2 as Member B (AS 4200000005, .5)
  M2->>RS: UPDATE 192.0.2.0/24, AS_PATH [4200000005], NEXT_HOP .5
  RS->>M1: UPDATE 192.0.2.0/24, AS_PATH [4200000005], NEXT_HOP .5
  Note over M1,M2: Data packets go directly .1 -> .5 across the IXP switch
```

## How a route server stays transparent

A route server lives strictly in the **control plane**; it never forwards customer data packets.
RFC 7947 §2.2 defines two rules that make it invisible to the data plane and to BGP path lengths:

1. **Unchanged `NEXT_HOP` (§2.2.1):** when the route server re-advertises Member B's prefix to
   Member A, it preserves Member B's peering LAN IP address (`.5`) as `NEXT_HOP` instead of
   rewriting it to `.100`. Member A's packets flow straight across the Ethernet switch to Member B.
2. **Unchanged `AS_PATH` (§2.2.2):** the route server does *not* prepend its own AS (`65100`) to
   `AS_PATH`. Member A sees path `4200000005` — the exact same length as a bilateral session.

That second rule triggers a classic BGP safety check: **first-AS enforcement** (RFC 4271 §6.3).
By default, many BGP implementations verify that the leftmost AS in a received eBGP `AS_PATH`
matches the peer's configured remote AS. Because a transparent route server (AS `65100`) sends
paths starting with each member's AS (`4200000005`), a client with first-AS enforcement enabled
silently discards every route from the route server! Clients must disable this check on the route
server session (RFC 7948 §4.5).

### Route server filtering and path hiding

Because one member's typo on a route server reaches hundreds of networks at once, production IXPs
enforce strict per-member inbound filtering using **Internet Routing Registry (IRR)** databases
and Resource Public Key Infrastructure (RPKI) Route Origin Validation (ROV) (RFC 7948 §4.3).

Route servers also face a subtle scaling problem called **path hiding** (RFC 7947 §2.3). If a
route server keeps a single global best path per prefix and Member A tags its preferred route with
"do not announce to Member C", Member C receives *nothing* — even if Member B also announced a
valid backup path for the same prefix. Production route servers solve this by maintaining a
**per-client RIB** (running best-path selection after applying each client's export filters) or by
advertising multiple paths with **Advertisement of Multiple Paths (ADD-PATH)** (RFC 7911).

## What goes wrong and how you'd see it

- **Prepending ignored by an upstream:** you prepend three times toward Backup Upstream 2, yet
  traffic from Upstream 2's customers still arrives on the backup link. Looking at Upstream 2's
  BGP table shows `best (Local Pref)` — its customer `LOCAL_PREF` won before `AS_PATH` length was
  even checked.
- **Forgetting `additive` when setting communities:** setting a community without the `additive`
  keyword wipes out every existing community on the route (such as region or customer tags),
  breaking downstream policies silently.
- **Route server session `Established` with `0` prefixes received:** the Transmission Control Protocol (TCP) and BGP `OPEN`
  succeeded, but `enforce-first-as` rejected every `UPDATE` because the route server's AS is
  missing from the start of `AS_PATH`.
- **Asymmetric blackhole after selective withdrawal:** telling an IXP route server "do not
  announce my prefix to Member B" stops Member B from sending traffic to you over the IXP, while
  you still send traffic to Member B over the IXP. If Member B has no alternate transit route back
  to you, replies disappear.

## Check your understanding

1. Your network is multihomed to Provider A (3 AS hops from a popular destination) and Provider B
   (2 AS hops). You want outbound traffic to use Provider A. Should you use AS-path prepending or
   `LOCAL_PREF`, and why?

   <details class="deeper"><summary>Answer</summary>

   **`LOCAL_PREF`.** Outbound traffic is decided by your own router, and raising `LOCAL_PREF` on
   routes from Provider A beats Provider B's shorter `AS_PATH`. Prepending only affects outbound
   announcements (inbound traffic).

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
- `inet-ipv6-edge`: apply multihoming and edge filtering to IPv6, where Network Address Translation (NAT) cannot rescue a failed
  provider.
- `inet-troubleshooting-2`: diagnose why prepending was ignored by an upstream's `LOCAL_PREF`.
