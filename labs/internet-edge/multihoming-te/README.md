# Two upstreams: multihoming and traffic engineering

## Introduction

**What it is.** A network with two upstream providers is **multihomed**: if one fails, the other
still connects it to the Internet. Choosing which provider each direction of traffic uses is
**traffic engineering**. The two directions are not alike. Your own routers pick the way out, but
every other network picks its own way in, so for inbound traffic you can only ask.

**The problem it solves.** Buying a second link doesn't move any traffic by itself. The Border
Gateway Protocol (BGP) keeps choosing by its own rules, and a cheaper, bigger link can sit idle
while the bill grows on the other one. This lab starts from exactly that bill.

**Where it came from.** `inet-reading-multihoming-and-peering` told where these levers came from:
LOCAL_PREF in BGP version 4, and provider community menus in 1996. Part 4 adds the problem those
menus were meant to solve.

**Where this lab fits.** This is the first hands-on lab of the second half of the Internet edge
module, after `inet-reading-multihoming-and-peering`. You steer outbound traffic with local
preference and inbound traffic with prepending and communities, and keep the backup working.
`inet-ixp-route-servers` comes next and adds peering at an exchange.

## Before you start

- `bgp-best-path-decision-localpref`: local preference, and the fixed order in which Border Gateway Protocol (BGP) compares paths.
- `bgp-best-path-as-path-prepending`: how repeating your own Autonomous System (AS) number makes a path look longer.
- `bgp-policy-communities-ingress-filters`: attaching a route-map to a neighbor, and setting and matching communities.
- General networking: reading a traceroute, and why the longest matching prefix wins.

## Scenario

You run `edge` (Autonomous System (AS) 65001). Your network, `203.0.113.0/24`, used to buy Internet
access from one provider, `up2` (AS 65003). Last month you added a second, `up1` (AS 65002). It's a
bigger link and a third of the price, so the plan is simple: **use `up1` for everything, keep `up2`
as the backup**.

The finance team has just sent the first bill. Almost every byte still went through `up2`, in both
directions. Your job: find out why, then make traffic leave *and* arrive over `up1`, without losing
the backup.

| Node | Role | AS | Addresses |
|---|---|---|---|
| `edge` | your border router (FRR) | 65001 | lo `10.255.0.1`, eth1 `10.0.1.0/31` → up1, eth2 `10.0.2.0/31` → up2, eth3 `203.0.113.1/24` → client |
| `up1` | new upstream: cheap, big (FRR) | 65002 | eth1 `10.0.1.1/31`, eth2 `10.0.3.0/31` → t1 |
| `t1` | the network `up1` buys from (FRR) | 65020 | eth1 `10.0.3.1/31`, eth2 `10.0.5.0/31` → inet |
| `up2` | old upstream: expensive (FRR) | 65003 | eth1 `10.0.2.1/31`, eth2 `10.0.4.0/31` → inet |
| `inet` | the rest of the Internet (FRR) | 65010 | eth1 `10.0.5.1/31`, eth2 `10.0.4.1/31`, eth3 `198.51.100.1/24`; originates `198.51.100.0/24` |
| `client` | a host in your network | | `203.0.113.10` |
| `far` | a server out on the Internet | | `198.51.100.10` |

Notice that `up1` is one AS further from the Internet than `up2`: it buys its own transit from `t1`.
That small detail is the whole story of the bill.

## Concepts for this lab

For the full picture of edge traffic engineering and peering, read
`inet-reading-multihoming-and-peering`. Everything you need for this lab is taught here.

### Out is yours, in is theirs

A **multihomed** network connects to two or more upstream providers. It does this for backup and
to control cost. Every flow crosses your border twice, once each way, and a different router makes
each choice. **Outbound**, *your* edge router picks the exit, so you have full control. **Inbound**,
*other people's* routers pick how to reach your prefix (`203.0.113.0/24`). You can only influence
them through what you announce in the Border Gateway Protocol (BGP). Part 1 shows both choices
on the lab.

That split is built into BGP. Routers forward on the destination address alone, so an AS can't hand traffic to a
neighbor and dictate the route it takes from there ([Request for Comments (RFC) 4271 §1](https://www.rfc-editor.org/rfc/rfc4271.html#section-1)). Each network keeps full control of its own
forwarding. The price is that nobody, you included, controls a path from end to end.

The two choices are made separately. So traffic often leaves by one link and comes back by the
other. This is called **asymmetric routing**. It is normal on the Internet. Transmission Control
Protocol (TCP) copes with it fine, unless a stateful firewall on one border drops the flows it
only sees half of.

### How a router picks one path

First, the most specific route always wins. A router forwards by **Longest-Prefix Match (LPM)** in
its Forwarding Information Base (FIB), so a `/25` beats a `/24` every time.

When two paths lead to the *same* prefix, BGP walks a fixed list, top to bottom. The first step
that tells the paths apart decides. The core of the list is the decision process in RFC
4271 §9.1. Vendors add steps of their own. Weight, locally originated and oldest path below are in
FRR's list, not in the RFC:

```mermaid
flowchart TD
  A["FIB: Longest-Prefix Match (LPM)"] --> B["Step 1: Weight (router-local, highest)"]
  B --> C["Step 2: LOCAL_PREF (AS-wide, highest, default 100)"]
  C --> D["Step 3: Locally originated"]
  D --> E["Step 4: AS_PATH length (Internet-wide, shortest)"]
  E --> F["Step 5-6: Origin, then MED (same peer AS, lowest)"]
```

1. **Weight.** A vendor setting that lives on one router only. Higher wins.
2. **LOCAL_PREF** (local preference). Shared by the routers inside your AS, and never sent outside
   it. Higher wins. The default is `100`.
3. **Locally originated.** A route this router created itself beats one it learned.
4. **AS_PATH length.** The list of ASes the route passed through, as seen across the Internet.
   Shorter wins.
5. **Origin.** How the route first entered BGP: Interior Gateway Protocol (IGP) `i` beats `e`,
   which beats Incomplete `?`.
6. **Multi-Exit Discriminator (MED).** Lower wins. By default it is compared only between two links
   to the *same* neighboring AS. Between two different upstreams it is ignored.
7. **External BGP (eBGP) over internal BGP (iBGP).**
8. **IGP metric to the next hop.** Lower wins.
9. **Oldest eBGP path.**
10. **Router ID.** The lowest wins.

Notice what's missing: price and capacity. BGP knows nothing about either. It simply obeys the
list. Part 1 shows what that means for your bill.

Notice the order, too. Your own policy (Step 2) comes before what everyone can see (Step 4), and a neighbor's wish
(MED, Step 6) comes later still. The BGP working group wanted it that way: a number set by a remote operator should
matter only when the local network has no preference of its own ([RFC 4277 §7.1](https://www.rfc-editor.org/rfc/rfc4277.html#section-7.1)). That's good news on the way
out, where you're the one with the policy. It's also why asking for something on the way in is so hard.

### Four levers

You have four ways to move traffic. One works on the way out; three only ask for a change on the
way in.

| Lever | Direction | What it changes | Decision step |
|---|---|---|---|
| Local preference | outbound | your own routers' choice | Step 2 |
| AS-path prepending | inbound (a request) | how long your path looks | Step 4 |
| Upstream action communities | inbound (a request) | what the upstream does for you | depends on the upstream |
| More-specific prefixes | inbound (last resort) | which route is most specific | LPM |

- **Local preference.** Raise it (say to `200`) on routes learned from one upstream. That beats a
  shorter AS path, because Step 2 comes before Step 4. The other upstream's route stays in the
  Routing Information Base (RIB) as a warm backup. If the preferred session drops, the router
  switches to it on its own.
- **AS-path prepending.** You repeat your own Autonomous System Number (ASN) on announcements to
  one upstream, for example `65001 65001 65001`. That makes the path look longer at Step 4. It is
  only a request. Local preference is compared first (Step 2). So any network that gives customer
  routes a higher local preference ignores your prepending completely. That includes `up2` itself
  and its direct customers.
  Don't overdo it. The IETF Global Routing Operations (GROW) working group's draft on prepending
  (draft-ietf-grow-as-path-prepending) observes that more than 5 copies rarely helps. Long paths
  also make it easier for a hijacker with a shorter path to win.
- **Upstream action communities** (RFC 1998). A community is a 32-bit tag on a route, written
  `ASN:value` (RFC 1997, path attribute code `8`). Many upstreams publish a list of tags that ask
  them to act for you. One tag might ask them to prepend only toward certain neighbors; another
  might lower the local preference inside their network. Always add a community with `additive`,
  so you don't overwrite tags already on the route.
- **More-specific prefixes** (last resort). You announce two smaller prefixes only on the primary
  link, and the covering larger prefix on both. For example, two `/24`s on the primary and their
  covering `/23` on both. Longest-prefix match then pulls inbound traffic to the primary, whatever
  the remote networks' local preference. The cost is more routes in every router on the Internet.
  Most networks accept nothing longer than `/24` in IPv4 (RFC 7454 §6.1.3). Never leave out the covering prefix, or
  failover breaks.

One rule ties the levers together: **steer with preferences, never with filters**. Keep announcing
your prefix on the backup link, and keep accepting its routes. Then failover happens on its own
when the primary fails.

MED isn't among the four because it can't help here. It chooses between several links to the *same* neighboring AS,
and up1 and up2 are different ones. The reason for the limit is that MED values are often copied from a
network's internal routing costs, so numbers from two networks don't share a scale ([RFC 4277 §7.1](https://www.rfc-editor.org/rfc/rfc4277.html#section-7.1)).

### Reading the `show` output in this lab

`show bgp ipv4 unicast <prefix>` lists each candidate path. Its first line is the `AS_PATH`. The
leftmost AS is your direct neighbor; the rightmost is the AS that created the route. Below that
come the next hop and `localpref` (shown whenever it isn't the default). Then any `Community:` tags,
and on the winner, `best (<reason>)`. The reason names the decision step that picked it, such as
`AS Path`, `Local Pref` or `Router ID`.

## Part 1 — Out is yours, in is theirs

### The idea

A network with two upstreams is **multihomed**. Every packet crosses your border in one of two
directions, and they're decided by different routers:

- **Outbound** (your users to the Internet): *your* router picks the exit, from the routes the
  upstreams send it. You have full control.
- **Inbound** (the Internet to your users): *other people's* routers pick the path toward your
  prefix, from what your upstreams and their neighbors tell them. You can only influence it.

Both halves start from the same BGP rule you already know: with nothing
else set, the shorter AS path wins.

### See it happen

**Predict:** `edge` hears `198.51.100.0/24` from `up1` (path `65002 65020 65010`) and from `up2`
(path `65003 65010`). Which way does `client`'s traffic leave? And `inet` hears your prefix from
`t1` and from `up2`. Which way does `far`'s traffic come back?

Run the commands below on each node. The two traceroutes are also one-click buttons in **Tests**:
**Path out (client → far)** and **Path in (far → client)**. Read the hop after the first router.
In `client`'s traceroute that hop is an address of `up1` or `up2`; in `far`'s it is one of `t1` or
`up2`. The node table above tells you whose address it is.

```on:edge
show bgp ipv4 unicast 198.51.100.0/24
```

```vendors
ios-xe:
  cmd: show ip bgp 198.51.100.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp 198.51.100.0/24
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```bash on:client
traceroute -n -q1 -w1 198.51.100.10
```

```on:inet
show bgp ipv4 unicast 203.0.113.0/24
```

```bash on:far
traceroute -n -q1 -w1 203.0.113.10
```

```show
title: Shorter AS path wins in both directions
text: Step through the two traceroutes. With default local preference, both edge and inet choose the two-AS path through up2 over the three-AS path through up1 and t1.
simulate:
  - caption: Outbound. edge's best path to far's 198.51.100.0/24 is the two-AS path 65003 65010 through up2, so client's packet leaves edge on eth2.
    send:
      - {path: [client, edge, up2, inet, far], label: "outbound via up2 (2 hops)", color: "#e8590c", pdu: {proto: ICMP echo request, Source IP: 203.0.113.10, Destination IP: 198.51.100.10}, tag: [Destination IP]}
    ports: {edge:eth2: {text: best exit, tone: info}}
  - caption: Inbound. inet makes its own choice for your 203.0.113.0/24, 65003 65001 through up2 against 65020 65002 65001 through t1. The shorter path wins again, so far's packet comes back through up2 as well.
    send:
      - {path: [far, inet, up2, edge, client], label: "inbound via up2 (2 hops)", color: "#c2255c", pdu: {proto: ICMP echo reply, Source IP: 198.51.100.10, Destination IP: 203.0.113.10}, tag: [Destination IP]}
    ports: {inet:eth2: {text: best entry, tone: info}}
```

### What happened

Both directions use `up2`. Going out, `edge` compares a three-AS path through `up1` with a two-AS
path through `up2`, and the shorter one wins. Coming in, `inet` makes the same comparison in
reverse: `65020 65002 65001` against `65003 65001`. Nothing is broken. BGP did exactly what it
does by default, and the default doesn't know what you pay for each link.

<details class="deeper"><summary>Going deeper: outbound engineering with more than one border router</summary>

This lab has one border router. Real networks have several, each with its own upstream, and then
the outbound choice involves internal BGP (iBGP) too.

Each border router learns routes from its own upstream and passes them to the others over iBGP.
LOCAL_PREF travels with them, so a value set on `edge-a` for its upstream is seen by every router
in the AS: they all send traffic towards `edge-a`, even if it is far away. Without LOCAL_PREF,
step 7 (external before internal) and step 8 (lowest interior cost to the next hop) make each router
use its *nearest* exit: **hot-potato routing**, handing traffic to someone else as soon as possible.

Two details trip people up. The next hop of an external route is the upstream's address, which the
internal routers can't reach unless the border router rewrites it to its own loopback
(`next-hop-self`) or the link subnet is in the interior routing protocol. And hot potato is the
normal behavior; carrying traffic across your own backbone to a preferred exit ("cold potato")
is a deliberate choice that costs backbone capacity.

</details>

```show
title: Two decisions, two routers
text: Step through edge choosing an exit and inet choosing the way back, both on AS path length.
tables:
  "edge: 198.51.100.0/24":
    columns: [via, AS path, result]
    rows: []
  "inet: 203.0.113.0/24":
    columns: [via, AS path, result]
    rows: []
simulate:
  - caption: Outbound. edge hears far's prefix from up1 with three ASes and from up2 with two. The shorter wins.
    send:
      - {from: up1, to: edge, label: UPDATE, color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65002 65020 65010, NEXT_HOP: 10.0.1.1}, tag: [AS_PATH]}
      - {from: up2, to: edge, label: UPDATE, color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65003 65010, NEXT_HOP: 10.0.2.1}, tag: [AS_PATH]}
    tables: {"edge: 198.51.100.0/24": {set: [[up1, "65002 65020 65010", lost], [up2, "65003 65010", best]]}}
  - caption: Inbound. inet hears your prefix through t1 with three ASes and from up2 with two. It makes the same choice, independently.
    send:
      - {from: t1, to: inet, label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65020 65002 65001}, tag: [AS_PATH]}
      - {from: up2, to: inet, label: UPDATE, color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65003 65001}, tag: [AS_PATH]}
    tables: {"inet: 203.0.113.0/24": {set: [[t1, "65020 65002 65001", lost], [up2, "65003 65001", best]]}}
  - caption: Both directions use the expensive backup up2. BGP's default knows nothing about prices.
    send:
      - {path: [client, edge, up2, inet, far], label: "dst 198.51.100.10", color: "#e8590c"}
      - {path: [far, inet, up2, edge, client], label: "dst 203.0.113.10", color: "#c2255c", at: 1.2}
```

```quiz
question: "Which router decides how far's replies reach your network?"
choices:
  - text: "inet, using its own view of the paths to 203.0.113.0/24"
    correct: true
    why: "Inbound traffic follows other networks' choices. edge only decides where its own packets leave."
  - text: "edge, because it owns 203.0.113.0/24"
    why: "Owning the prefix lets you announce it, not choose how others reach it."
  - text: "up1, because it's the primary"
    why: "Nobody outside your network knows which upstream you call primary."
```

## Part 2 — Choosing the exit: local preference

### The idea

Local preference is compared *before* AS-path length, and it only exists inside your AS. Setting it
on routes from `up1` tells every router in your network: "whatever the path looks like, leave by
`up1`". The upstreams never see it, so it costs nothing outside.

It was added for exactly this. Without it, an operator who wanted to override BGP's normal choice would have to
configure the same policy separately on each router. With it, the border router sets the number once and the others
follow ([RFC 4277 §8](https://www.rfc-editor.org/rfc/rfc4277.html#section-8)). Keeping it private is a rule, not a habit: a router must not send it to an external
peer, and must ignore one that arrives from there ([RFC 4271 §5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5)).

```mermaid
flowchart TD
  A["edge compares 198.51.100.0/24"] --> B["via up1: LocalPref 200, 3 AS hops"]
  A --> C["via up2: LocalPref 100, 2 AS hops"]
  B --> D["Step 2 (LocalPref) wins -> exit via up1"]
```

**Predict:** once you raise `LOCAL_PREF` to `200` on `up1`, will `client`'s traffic leave via
`up1`? And will `far`'s return traffic change direction too, or stay on `up2`?

**Task 1.** Raise the local preference of everything learned from `up1`:

```on:edge
configure terminal
route-map FROM-UP1 permit 10
 set local-preference 200
exit
end
```

FRR applies a changed route-map a few seconds later, so wait a moment, then look:

```on:edge
show bgp ipv4 unicast 198.51.100.0/24
```

```vendors
ios-xe:
  cmd: |
    route-map FROM-UP1 permit 10
     set local-preference 200
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_pi/command/iri-cr-book/iri-cr-s1.html
eos:
  cmd: |
    route-map FROM-UP1 permit 10
     set local-preference 200
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

```bash on:client
traceroute -n -q1 -w1 198.51.100.10
```

### What happened

The path through `up1` now shows `localpref 200` and `best (Local Pref)`, even though its AS path is
longer. `client`'s traceroute leaves through `10.0.1.1`. The path through `up2` is still in the
table, just not chosen, so if `up1` goes away `edge` falls back to it at once.

FRR re-ran the inbound route-map on its own about 3 seconds after the change in this lab. On routers
that don't, `clear bgp ipv4 unicast 10.0.1.1 soft in` does it without resetting the session.

```show
title: Task 1, local preference picks the exit
text: Step through FROM-UP1 setting local preference 200 on every route from up1.
tables:
  "edge: 198.51.100.0/24":
    columns: [via, LocalPref, AS path, result]
    rows: [[up1, "100", "3 ASes", lost], [up2, "100", "2 ASes", best]]
simulate:
  - caption: Routes from up1 enter edge on eth1 and pass route-map FROM-UP1, which sets local preference 200.
    send: [{from: up1, to: edge, label: UPDATE, color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 198.51.100.0/24, AS_PATH: 65002 65020 65010, NEXT_HOP: 10.0.1.1}, tag: [AS_PATH]}]
    ports: {edge:eth1: {text: "LP 200", tone: ok}}
    tables: {"edge: 198.51.100.0/24": {set: [[up1, "200", "3 ASes", "best (Local Pref)"], [up2, "100", "2 ASes", kept]]}}
  - caption: Local preference is compared before AS path length, so client's traffic now leaves on eth1.
    send: [{path: [client, edge, up1, t1, inet, far], label: "dst 198.51.100.10", color: "#e8590c"}]
  - caption: far's replies still come back through up2. Local preference never leaves your AS, so inet hasn't heard about it.
    send: [{path: [far, inet, up2, edge, client], label: "dst 203.0.113.10", color: "#c2255c"}]
```

```quiz
question: "After Task 1, client's traffic leaves via up1. Why do far's replies still come back via up2?"
choices:
  - text: "Local preference stays inside AS 65001, so inet's choice hasn't changed"
    correct: true
    why: "Local preference is never sent to eBGP neighbors. Inbound needs a different lever."
  - text: "up1 is filtering your prefix"
    why: "up1 still carries your prefix; inet just prefers the shorter path via up2."
  - text: "Local preference takes a few minutes to reach inet"
    why: "It never reaches inet at all."
```

```quiz
question: "After Task 1, what happened to the path through up2 in edge's table?"
choices:
  - text: "It's still there, valid but not best, ready if up1 fails"
    correct: true
    why: "Preferences rank paths; they don't remove them. That's what makes failover automatic in Part 5."
  - text: "It was deleted by the route-map"
    why: "FROM-UP1 only sets local preference on routes from up1."
  - text: "It was moved to up1"
    why: "Paths belong to the neighbor that sent them; nothing moves."
```

## Part 3 — Asking for the entrance: AS-path prepending

### The idea

Inbound is the hard half. `inet` doesn't know or care what you pay `up1`; it follows its own policy
and, here, the shortest AS path. The one thing you control is **what you announce**. Prepending
your own AS number to the announcement toward `up2` makes that path look longer to everyone who
hears it.

The trick rests on a detail of the rule. BGP compares how many AS numbers are in the path, not how many *different*
ones ([RFC 4271 §9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2)). Repeating yourself is enough, and it reaches networks that you have no agreement
with. That distance is what makes prepending popular, and it's also why you can't aim it
([prepending draft, §2](https://www.ietf.org/archive/id/draft-ietf-grow-as-path-prepending-19.txt)).

**Predict:** today `inet` compares `65003 65001` (2) with `65020 65002 65001` (3). How many extra
copies of `65001` do you need on the `up2` side before `inet` switches?

```show
title: Prepending lengthens the up2 path
text: Step through edge adding two extra copies of 65001 toward up2, and the way in that inet picks afterwards.
simulate:
  - caption: edge's announcement of 203.0.113.0/24 to up2 now carries 65001 three times. up2 adds its own 65003, so inet hears a path four ASes long through up2.
    send:
      - {path: [edge, up2, inet], label: "UPDATE [65003 65001 65001 65001]", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65003 65001 65001 65001}, tag: [AS_PATH]}
  - caption: The path through t1 and up1, 65020 65002 65001, is now the shorter one at three ASes. inet switches, and far's traffic for client arrives on edge's eth1.
    send:
      - {path: [far, inet, t1, up1, edge, client], label: "inbound shifts to up1", color: "#2b8a3e", pdu: {proto: ICMP echo reply, Source IP: 198.51.100.10, Destination IP: 203.0.113.10}, tag: [Destination IP]}
    ports: {inet:eth1: {text: best entry, tone: ok}}
```

**Task 2.** Prepend toward `up2`:

```on:edge
configure terminal
route-map TO-UP2 permit 10
 set as-path prepend 65001 65001
exit
end
```

```on:inet
show bgp ipv4 unicast 203.0.113.0/24
```

```bash on:far
traceroute -n -q1 -w1 203.0.113.10
```

### What happened

`inet` now sees `65003 65001 65001 65001` (4) against `65020 65002 65001` (3), and picks the path
through `t1` and `up1`. Two copies were needed, because one would only have made a tie, and ties
fall through to later steps that your announcement doesn't control.

Prepending is a **request**, not a command. It works here because `inet` uses plain AS-path
length. Real upstreams usually rank their own customers' routes above everything else with local
preference, the same tool you used in Task 1. A network that buys from `up2` would keep reaching you
through `up2` however long you make the path, because local preference is compared first.

Why would they rank by customer first? Mostly cost: a network commonly prefers routes from customers over routes from
peers, and both over routes from its own providers ([RFC 4264 §2](https://www.rfc-editor.org/rfc/rfc4264.html#section-2)). So ask an upstream whether prepending has any
effect inside its network before you rely on it. The draft on prepending gives the same advice, to avoid wasted effort
([§5](https://www.ietf.org/archive/id/draft-ietf-grow-as-path-prepending-19.txt)).

<details class="deeper"><summary>Going deeper: why long prepends are a liability</summary>

Once a path is already longer than the alternatives, further copies move no more traffic, because
the other routers have already switched. The extra copies still have costs.

- **Hijack bait.** A prefix announced with `65001 65001 65001 65001 65001 65001` towards most of the
  Internet loses to any forged path shorter than six ASes, including `x 65001`. A forged origin
  passes Route Origin Validation, so the long prepend makes your own hijack easier.
- **Memory.** Every copy is stored by every router that holds the route, and a network that
  filters on AS path length drops long paths first.
- **Surprise during failure.** When the primary link fails, the heavily prepended path is the only
  one left. A network that filters on AS path length (the draft's §7 advises guards against long
  paths) may already have dropped it, and then no usable path remains through that network.

The usual advice: prepend as few times as the measurement in Task 2 needs, and prefer upstream
communities where they exist.

One pattern has no upside at all: prepending toward *every* upstream. Nothing is steered, because all your paths grow
together, yet any false route now looks better than the real one. The draft cites a 2019 analysis in which about
8% of the IPv4 table was announced that way, partly by networks that had dropped a provider and forgotten to remove
the prepend toward the other ([§3.2.2](https://www.ietf.org/archive/id/draft-ietf-grow-as-path-prepending-19.txt)).

</details>

```show
title: Task 2, why two prepends and not one
text: Step through inet's comparison with one, then two, extra copies of 65001 toward up2.
tables:
  "inet: 203.0.113.0/24":
    columns: [via, AS path, length, result]
    rows: [[t1, "65020 65002 65001", "3", ""], [up2, "65003 65001", "2", best]]
simulate:
  - caption: With one extra copy, up2's path is three ASes long, a tie with t1's. Later steps decide, and your prepends no longer count.
    send: [{from: edge, to: up2, label: "prepend ×1", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001 65001}, tag: [AS_PATH]}]
    tables: {"inet: 203.0.113.0/24": {set: [[t1, "65020 65002 65001", "3", "tie"], [up2, "65003 65001 65001", "3", "tie"]]}}
  - caption: With two extra copies, as in TO-UP2, up2's path is four ASes long. inet now prefers t1.
    send: [{from: edge, to: up2, label: "prepend ×2", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001 65001 65001}, new: [AS_PATH], tag: [AS_PATH]}]
    tables: {"inet: 203.0.113.0/24": {set: [[t1, "65020 65002 65001", "3", best], [up2, "65003 65001 65001 65001", "4", lost]]}}
  - caption: far's replies now enter through t1 and up1.
    send: [{path: [far, inet, t1, up1, edge, client], label: "dst 203.0.113.10", color: "#c2255c"}]
```

```quiz
question: "Why does prepending work on inet in this lab but often fail with real upstreams?"
choices:
  - text: "inet compares plain AS path length, but real upstreams usually give their customers' routes a higher local preference first"
    correct: true
    why: "Local preference is compared before path length, so a network that ranks your route by relationship never looks at your prepends."
  - text: "Real routers strip prepends"
    why: "They keep your path as sent; they just may not compare it."
  - text: "Real upstreams don't allow more than one prepend"
    why: "There's no such limit; long prepends just rarely help."
```

```quiz
question: "Toward whom does TO-UP2's prepend make your path look longer?"
choices:
  - text: "Everyone who hears your route through up2, including up2's own customers"
    correct: true
    why: "The longer path is what up2 receives and passes on. That bluntness is why Part 4 uses a community instead."
  - text: "Only inet"
    why: "edge can't choose who beyond up2 sees the prepended path."
  - text: "Only up1"
    why: "TO-UP2 applies to announcements toward up2, not up1."
```

## Part 4 — Asking politely: upstream action communities

### The idea

Prepending toward `up2` changes the path for *everyone* behind `up2`, including `up2`'s own
customers, who are one hop away and should reach you directly. Most upstreams offer something
finer: **action communities**. You tag a route with a community the upstream publishes, and the
upstream changes how *it* announces the route onward. `up2`'s documentation says:

| Community | `up2` does |
|---|---|
| `65003:2` | prepends `65003` twice when announcing to the rest of the Internet |

So `up2` keeps the short path for its own customers and lengthens it only for the rest of the
Internet.

Why would a provider hand customers such a control? To save itself work. Without a menu, a customer that wants a
backup link has to ask its provider to change router settings, and ask again after each change. With one published
menu, the provider runs one policy for all, and the customer does the tagging
([RFC 1998 §2](https://www.rfc-editor.org/rfc/rfc1998.html#section-2)). The customer gains too: it knows its own network
best, and it can treat each prefix differently ([§3.2](https://www.rfc-editor.org/rfc/rfc1998.html#section-3.2)).

<details class="deeper"><summary>Going deeper: where action communities came from</summary>

**Where action communities came from.** Enke Chen and Tony Bates described the scheme in 1996. In the mid-1990s, every
backup link meant a request to the provider and a change on its routers. They called it "a serious scalability issue
for providers" ([RFC 1998 §2](https://www.rfc-editor.org/rfc/rfc1998.html#section-2)).

</details>

```mermaid
sequenceDiagram
  participant edge
  participant up2
  participant inet
  edge->>up2: UPDATE 203.0.113.0/24 [65001] + comm 65003:2
  Note over up2: keeps [65001] locally, prepends 65003 x2 to inet
  up2->>inet: UPDATE 203.0.113.0/24 [65003 65003 65003 65001]
```

**Predict:** once you replace your own prepend with community `65003:2`, what `AS_PATH` will `up2`
see locally, and what `AS_PATH` will `inet` see?

**Task 3.** Replace your prepend with `up2`'s community:

```on:edge
configure terminal
route-map TO-UP2 permit 10
 no set as-path prepend
 set community 65003:2 additive
exit
end
```

```on:up2
show bgp ipv4 unicast 203.0.113.0/24
```

```vendors
ios-xe:
  cmd: show ip bgp 203.0.113.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp 203.0.113.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:inet
show bgp ipv4 unicast 203.0.113.0/24
```

### What happened

`up2` now receives your prefix with a plain `65001` path and the community `65003:2`. Its outbound
route-map toward `inet` matches the community and prepends itself, so `inet` sees
`65003 65003 65003 65001` and still prefers the way through `up1`. The result at `inet` is the same
as Task 2. The difference is who did the lengthening, and where it applies: only past `up2`.

Communities only work if the upstream implements them, and every provider publishes its own list.
Many also support communities that stop an announcement to a particular peer, or set the local
preference *inside* their network, which beats any prepending.

The arrangement also needs a guard. A tag is only a request, and anyone along the way could have written it. The
usual practice is for a provider to strip its own values from arriving routes, except the ones it offers customers as signals, and to leave
other networks' communities alone, because they may be meant for someone further on ([RFC 7454 §11](https://www.rfc-editor.org/rfc/rfc7454.html#section-11)).

On the wire, a community is just a 4-byte number. It travels in the COMMUNITIES path attribute
(type code 8) of the BGP UPDATE message.

By convention the first two bytes are the AS that defines the meaning and the last
two are that AS's own code, so `65003:2` travels as `0xFDEB0002` (65003 is `0xFDEB`). Nothing in the
packet says "prepend twice": the meaning lives only in `up2`'s documentation and in the
`community-list` that `up2`'s outbound route-map matches. This is the attribute `edge` sends:

```figure
type: header
title: COMMUNITIES attribute in edge's UPDATE to up2, carrying 65003:2
note: "Attribute header from RFC 4271 §4.3; COMMUNITIES from RFC 1997; flags as FRR's bgp_packet_attribute() writes them."
fields:
  - {name: Attribute Flags, short: Flags, bits: 8, value: "0xC0", about: "Optional and Transitive set; Extended Length only above 255 bytes of communities"}
  - {name: Attribute Type Code, short: Type, bits: 8, value: 8, about: COMMUNITIES}
  - {name: Attribute Length, short: Length, bits: 8, value: 4, about: "4 bytes per community"}
  - {name: "Community (AS part)", bits: 16, value: 65003, highlight: true, about: "the AS that defines what the low half means"}
  - {name: "Community (value part)", bits: 16, value: 2, highlight: true, about: "up2's code for prepend twice toward the Internet"}
```

The two flag bits explain why the trick works across the Internet. **Optional** means a BGP speaker
doesn't have to understand the attribute; **Transitive** means one that doesn't understand it must
still pass it on (RFC 4271 §5). A route can carry many communities (the length grows by 4 for each),
and each AS acts on the ones in its own number space and ignores the rest.

RFC 1997 reserves two ranges: `0x00000000`–`0x0000FFFF` and `0xFFFF0000`–`0xFFFFFFFF`. Inside the
second range it defines well-known communities that every implementation must honor. Two examples:

- `NO_EXPORT` (`0xFFFFFF01`): don't advertise outside this AS or confederation.
- `NO_ADVERTISE` (`0xFFFFFF02`): don't advertise to any peer.

<details class="deeper"><summary>Going deeper: when the AS number doesn't fit in 16 bits</summary>

A standard community has only 16 bits for the AS, so a network with a 4-byte AS number (above 65535,
RFC 6793) can't put its own number in the first half. RFC 8092 adds **Large Communities**, path
attribute type 32, also optional and transitive: each value is 12 bytes, a 4-byte Global
Administrator (normally the AS number) and two 4-byte fields the operator defines, written
`ASN:value1:value2`. Many providers publish their action communities in both forms. In FRR you set
one with `set large-community`, next to `set community` in the route-map.

The 64 bits after the owner's number are deliberate. They leave room for both an action and a 4-byte AS number to
apply it to, such as "prepend" and "toward this neighbor" ([Snijders, 2016](https://blog.apnic.net/2016/11/08/large-bgp-communities-start/)).

</details>

```show
title: Task 3, up2 lengthens the path only beyond itself
text: Step through community 65003:2 on your announcement to up2.
simulate:
  - caption: edge sends a plain path with community 65003:2, added with additive so other communities stay.
    send: [{from: edge, to: up2, label: "+ 65003:2", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65001, COMMUNITY: "65003:2"}, new: [COMMUNITY], tag: [AS_PATH, COMMUNITY]}]
    ports: {up2:eth1: {text: "path 65001", tone: ok}}
  - caption: up2 keeps the one-AS path for itself and its customers. Its policy toward inet matches 65003:2 and prepends 65003 twice.
    send: [{from: up2, to: inet, label: "prepended by up2", color: "#1c7ed6", pdu: {proto: BGP UPDATE, NLRI: 203.0.113.0/24, AS_PATH: 65003 65003 65003 65001, COMMUNITY: "65003:2"}, tag: [AS_PATH]}]
  - caption: inet sees four ASes via up2 and three via t1, the same result as Task 2. far's replies still come in through up1.
    send: [{path: [far, inet, t1, up1, edge, client], label: "dst 203.0.113.10", color: "#c2255c"}]
```

```quiz
question: "With community 65003:2 instead of your own prepend, what AS path does up2 itself store for 203.0.113.0/24?"
choices:
  - text: "65001: the plain path, because up2 only prepends when announcing to the rest of the Internet"
    correct: true
    why: "The community asks up2 to act on its outbound policy, so its own view and its customers' stay short."
  - text: "65001 65001 65001, as in Task 2"
    why: "Task 3 removed edge's prepend."
  - text: "65003 65003 65003 65001"
    why: "That's what inet sees after up2 has prepended itself on the way out."
```

```quiz
question: "Why does TO-UP2 use `set community 65003:2 additive`?"
choices:
  - text: "Without additive, the set would replace every community already on the route"
    correct: true
    why: "Other tags, such as region or customer markers, would silently disappear and break policies downstream."
  - text: "Without additive, the community isn't sent to eBGP neighbors"
    why: "Sending communities is a separate neighbor setting; additive is about keeping existing ones."
  - text: "additive makes up2 prepend more times"
    why: "The community value decides what up2 does; additive only affects the list on the route."
```

## Part 5 — A preference is not a cut-off

### See it happen

Everything now prefers `up1`, but both paths are still announced and learned. Break `up1` and watch
what happens.

**Predict:** if the link between `edge` and `up1` fails, does `client` lose the Internet? How long
until traffic flows through `up2`, in each direction?

```show
title: Primary link fails, backup takes over
text: Simulated. Because up2's routes stayed in both tables, both directions fail over automatically.
start:
  links: {edge:eth1: up}
simulate:
  - caption: The edge–up1 link fails. Both edge and up1 tear down the session immediately.
    links: {edge:eth1: down}
  - caption: up1 withdraws 203.0.113.0/24 through t1 to inet; edge falls back to up2's route for 198.51.100.0/24.
    send:
      - {path: [up1, t1, inet], label: "WITHDRAW 203.0.113.0/24", color: "#c92a2a", pdu: {proto: BGP UPDATE, Withdrawn: 203.0.113.0/24, NLRI: none}, tag: [Withdrawn]}
  - caption: Both outbound and inbound traffic now ride the backup link through up2.
    send:
      - {path: [client, edge, up2, inet, far], label: "outbound via up2", color: "#e8590c"}
      - {path: [far, inet, up2, edge, client], label: "inbound via up2", color: "#c2255c", at: 1.5}
```

Take the link down from your own shell (not a router's Command-Line Interface (CLI)):

```console
labctl link inet-multihoming-te edge:eth1 down
```

```bash on:client
traceroute -n -q1 -w1 198.51.100.10
```

```bash on:far
traceroute -n -q1 -w1 203.0.113.10
```

You can also press **Path out (client → far)** and **Path in (far → client)** in **Tests**. Then
bring the link back:

```console
labctl link inet-multihoming-te edge:eth1 up
```

### What happened

With the link down, `edge` withdraws the `up1` routes and uses the `up2` path it had kept all along.
`inet` loses the path through `t1` and falls back to `up2`'s longer one: a long path is still a
path. Both directions fail over without any change from you. When the link returns, the session
comes back and traffic moves back to `up1`.

That's the design rule for multihoming: **steer with preferences, never with filters**. If you had
stopped announcing your prefix to `up2` to force traffic onto `up1`, the backup would have been
useless exactly when you needed it.

<details class="deeper"><summary>Going deeper: when traffic doesn't come back</summary>

Here, traffic returned to the primary by itself, because the routers beyond your border compare AS path length and the
short path came back. With a different community menu, that isn't guaranteed.

Suppose you had tagged your route to the backup provider with a community that lowers its local preference. During the
failure, the backup provider announces your route to *its* provider. That network now has a route to you from a
customer. When the primary returns, it also hears the better path from a peer, but it prefers routes from
customers, so it stays where it is. Your inbound traffic sticks to the backup link, with every router configured as
intended.

Timothy Griffin and Geoff Huston named this a **BGP wedgie** in 2005 ([RFC 4264 §3](https://www.rfc-editor.org/rfc/rfc4264.html#section-3)). In their example, the way out
is to take the backup session down briefly, although it's carrying traffic. So after a real failover, run the inbound
check again once the primary is back. Don't assume it recovered.

</details>

<details class="deeper"><summary>Going deeper: how long failover really takes on the Internet</summary>

Your own outbound switch is fast. Inbound is slower, because the news has to spread.

1. **Detecting the failure.** With the interface going down, FRR closes external sessions on that
   interface at once (fast external failover). If the failure is somewhere the router can't see,
   it waits for the hold timer (FRR's default hold time is 180 s), or for Bidirectional Forwarding
   Detection (BFD), whose detection time is the configured transmit interval times the detect
   multiplier (FRR defaults: 300 ms × 3).
2. **Withdrawing.** `up1` sends a withdrawal for `203.0.113.0/24`. Routers may batch updates per
   neighbor with a Minimum Route Advertisement Interval (MRAI). RFC 4271 §10 suggests 30 s for
   external neighbors and 5 s for internal ones; FRR's default is 0 for both, and other
   implementations choose their own.
3. **Path hunting.** A router that loses its best path picks the next best, which may itself be
   about to be withdrawn, and announces that first. Each wrong guess costs another round of
   updates. Labovitz and colleagues injected over 250,000 faults into the Internet over two years and
   found a long tail of convergence times, extending up to fifteen minutes for a small but
   tangible share of events.

How long inbound failover takes depends on how the failure is detected, the MRAI settings along
the path, and how many alternative paths routers explore first; it is not a fixed figure. Keeping
the backup path announced all along, as here, means the backup is already known everywhere.

</details>

```quiz
question: "When the edge-up1 link fails, why does client keep its Internet access without any change from you?"
choices:
  - text: "up2's routes were kept in edge's table all along, and your prefix was still announced to up2, so both directions just fall back"
    correct: true
    why: "Preferences only ranked the paths. Removing the best one leaves the backup in place."
  - text: "edge automatically rewrites its route-maps"
    why: "Nothing is reconfigured; the backup paths were always there."
  - text: "inet detects the link failure directly"
    why: "inet learns of it through up1's withdrawal over t1."
```

```quiz
question: "You stopped announcing 203.0.113.0/24 to up2 to force inbound traffic onto up1. What happens when the up1 link fails?"
choices:
  - text: "Your prefix vanishes from the Internet, so nobody can reach you until up1 returns"
    correct: true
    why: "A filter removes the backup. That's why the rule is steer with preferences, never with filters."
  - text: "inet switches to up2 as before"
    why: "inet has no path via up2 if you never announced one."
  - text: "Outbound traffic stops too"
    why: "Outbound could still use up2's routes; it's the inbound direction that dies."
```

## Implementation notes

- **Session-down detection.** Here the link going down is seen at once, so failover is fast. When a
  link fails somewhere the router can't see (a switch in between), BGP waits for its hold timer
  (180 s by default in FRR). Bidirectional Forwarding Detection (BFD) on upstream sessions cuts that
  to 900 ms with FRR's BFD defaults (300 ms × 3) (`routing-bfd`).
- **`additive`.** Without it, `set community` replaces every community on the route, including
  ones other policies added. Keep `additive` unless you mean to clear them.
- **More-specifics.** Announcing `203.0.113.0/25` and `203.0.113.128/25` only to `up1`, plus the
  `/24` to both, pulls inbound traffic to `up1` regardless of anyone's policy, because the longest
  prefix wins. It also adds two routes to every router on the Internet, and many networks filter
  anything longer than `/24`. Use it as a last resort, and never without the covering `/24`.

  The gain is yours and the cost is shared: an Internet Architecture Board workshop report noted in 2007 that traffic
  engineering of this kind may pay off for one operator while raising the cost of Internet routing as a
  whole ([RFC 4984 §3.1.3](https://www.rfc-editor.org/rfc/rfc4984.html#section-3.1.3)).

## Summary

- A multihomed network chooses its own exit. Other networks choose the way in, each with its own policy.
- BGP knows nothing about price or capacity. With nothing else set, the shorter AS path won in both directions, and that was the expensive link.
- You raised local preference to 200 on routes from up1. It is compared before AS path length, so outbound traffic moved, while inbound traffic stayed where it was.
- You prepended your AS twice toward up2, and inet switched to the path through up1. One copy would only have made a tie.
- Prepending is a request. A network that ranks its customers' routes first with local preference ignores it.
- With up2's action community, up2 lengthened the path only beyond itself, so its own customers kept the short path.
- You took the up1 link down, and both directions moved to up2 with no change from you. That works because you steered with preferences and never filtered the backup.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Multihoming | Connecting to two or more upstream providers, for backup and to control cost | Out is yours, in is theirs |
| Asymmetric routing | Traffic leaves by one link and comes back by another | Out is yours, in is theirs |
| Longest-Prefix Match (LPM) | The most specific route always wins, before BGP compares any paths | How a router picks one path |
| Local preference | A value shared inside your AS and compared before AS path length; higher wins | Part 2 — Choosing the exit: local preference |
| AS-path prepending | Repeating your own AS number in an announcement so that the path looks longer | Part 3 — Asking for the entrance: AS-path prepending |
| Action community | A tag published by an upstream that asks it to treat your route in a certain way | Part 4 — Asking politely: upstream action communities |
| More-specific prefix | A smaller prefix announced on one link to pull traffic there; a last resort | Four levers |
| Hot-potato routing | Using the nearest exit, so that someone else carries the traffic as soon as possible | Part 1 — Out is yours, in is theirs |
| BGP wedgie | A state in which traffic stays on the backup link after the primary has returned | Part 5 — A preference is not a cut-off |

## Verify

```console
labctl check inet-multihoming-te
```

## Further consideration

1. Your two upstreams are now in different cities, and half your users are near each one. Would you
   still send everything out through `up1`? How would you split outbound traffic, and what would you
   measure to decide?
2. A large content network sends you most of your inbound traffic and ignores your prepends
   completely. Why might it do that, and what options do you have left?
3. With prepending, three copies are as good as ten for `inet` here. Why do some networks prepend
   ten times anyway, and what does that cost the rest of the Internet?

## Reference

- [RFC 1998](https://www.rfc-editor.org/rfc/rfc1998.html): using communities so a customer can tell its provider how to handle its routes (Part 4)
- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): the decision process, local preference before AS-path length (Parts 1–3)
- [RFC 1997](https://www.rfc-editor.org/rfc/rfc1997.html): COMMUNITIES, type code 8, optional transitive, 4-byte values, reserved ranges and well-known communities (Part 4)
- [RFC 4271 §4.3, §5](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3): path attribute flags, type code and length; optional transitive attributes are passed on (Part 4)
- [FRR source, bgpd/bgp_attr.c, `bgp_packet_attribute()`](https://github.com/FRRouting/frr/blob/master/bgpd/bgp_attr.c): COMMUNITIES written with Optional and Transitive, Extended Length only above 255 bytes (Part 4)
- [RFC 8092](https://www.rfc-editor.org/rfc/rfc8092.html): Large Communities, type 32, 12-byte values for 4-byte AS numbers (Part 4, Going deeper)
- [RFC 6793](https://www.rfc-editor.org/rfc/rfc6793.html): four-octet AS numbers (Part 4, Going deeper)
- [FRR: BGP Large Communities](https://docs.frrouting.org/en/latest/bgp.html#large-communities-attribute): `set large-community` (Part 4, Going deeper)
- [RFC 4384](https://www.rfc-editor.org/rfc/rfc4384.html): BGP communities for data collection, an example of a published community scheme (Part 4)
- [RFC 7454 §6](https://www.rfc-editor.org/rfc/rfc7454.html#section-6) (BCP 194): prefix filtering and the usual maximum prefix length (Implementation notes)
- [FRR: BGP route-maps](https://docs.frrouting.org/en/latest/bgp.html#route-maps): `set local-preference`, `set as-path prepend`, `set community` (Tasks 1–3)
- [RFC 4271 §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10): suggested MRAI 30 s (external) and 5 s (internal), hold time 90 s (Going deeper: failover)
- [FRR source, bgpd/bgpd.h](https://github.com/FRRouting/frr/blob/master/bgpd/bgpd.h) and [bfdd/bfd.h](https://github.com/FRRouting/frr/blob/master/bfdd/bfd.h): default hold time 180 s, keepalive 60 s, MRAI 0; BFD 300 ms intervals, multiplier 3 (Going deeper: failover)
- C. Labovitz, A. Ahuja, A. Bose, F. Jahanian, [Delayed Internet Routing Convergence](https://pages.cs.wisc.edu/~suman/courses/740/papers/labovitz01ton.pdf), IEEE/ACM Transactions on Networking 9(3), 2001, results section (Going deeper: failover)
- [RFC 4271 §1](https://www.rfc-editor.org/rfc/rfc4271.html#section-1), [§5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5) and [§9.1.2.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2.2): what destination-based forwarding lets a policy do; LOCAL_PREF is never sent to or accepted from external peers; counting AS numbers in the path (Concepts, Parts 2 and 3)
- [FRR: route selection](https://docs.frrouting.org/en/latest/bgp.html#route-selection): FRR's full list, including the weight, local route and already-selected checks (Concepts)
- D. McPherson and K. Patel, [RFC 4277 §7.1, §8](https://www.rfc-editor.org/rfc/rfc4277.html#section-7.1), "Experience with the BGP-4 Protocol", January 2006: why MED is weak and why LOCAL_PREF was added (Concepts, Part 2)
- T. Griffin and G. Huston, [RFC 4264 §2, §3](https://www.rfc-editor.org/rfc/rfc4264.html#section-2), "BGP Wedgies", November 2005: preferring customer routes, and backups that don't fail back (Parts 3 and 5)
- M. McBride and others, [draft-ietf-grow-as-path-prepending-19](https://www.ietf.org/archive/id/draft-ietf-grow-as-path-prepending-19.txt), "AS Path Prepending", April 2026 (work in progress): uses, prepending to all, best practices (Concepts, Part 3)
- Enke Chen and Tony Bates, [RFC 1998 §2, §3.2](https://www.rfc-editor.org/rfc/rfc1998.html#section-2), August 1996: the problem with per-customer configuration, and the benefits of tagging (Part 4 and its fold)
- [RFC 7454 §11](https://www.rfc-editor.org/rfc/rfc7454.html#section-11): which communities to strip and which to keep (Part 4)
- Job Snijders, ["Where did Large BGP Communities start?"](https://blog.apnic.net/2016/11/08/large-bgp-communities-start/), APNIC Blog, 8 November 2016: why each operator gets 64 bits (Part 4, Going deeper)
- [RFC 4984 §3.1.3](https://www.rfc-editor.org/rfc/rfc4984.html#section-3.1.3), September 2007: the shared cost of traffic engineering with more-specifics (Implementation notes)
