# Two upstreams: multihoming and traffic engineering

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

### Outbound control versus inbound influence

A **multihomed** network connects to two or more upstream transit providers for redundancy and
cost control. Every flow crosses your border in two directions, and completely different routers
make each decision:

- **Outbound (your users → Internet):** *your* edge router chooses the exit from the routes both
  upstreams advertise to you. Because you own the router making that choice, you have complete
  control.
- **Inbound (Internet → your users):** *remote* routers across the Internet choose how to reach
  your prefix (`203.0.113.0/24`). You do not administer those routers, so you can only influence
  their choice through the Border Gateway Protocol (BGP) attributes you advertise—you cannot
  command them.

Because outbound and inbound are decided independently, **asymmetric routing** (leaving via `up1`
and returning via `up2`) is normal on the Internet and works fine for Transmission Control Protocol
(TCP) as long as no stateful firewall on one border drops half-seen flows.

### BGP best-path selection at the edge

Before BGP compares attributes, every router obeys **Longest-Prefix Match (LPM)** in the
Forwarding Information Base (FIB): a `/25` always beats a `/24`. For two paths to the exact same
prefix, routers walk the BGP decision process (Request for Comments (RFC) 4271 §9.1) top to bottom
until one attribute breaks the tie:

```mermaid
flowchart TD
  A["FIB: Longest-Prefix Match (LPM)"] --> B["Step 1: Weight (router-local, highest)"]
  B --> C["Step 2: LOCAL_PREF (AS-wide, highest, default 100)"]
  C --> D["Step 3: Locally originated"]
  D --> E["Step 4: AS_PATH length (Internet-wide, shortest)"]
  E --> F["Step 5-6: Origin, then MED (same peer AS, lowest)"]
```

1. **Weight** (vendor-local to one router; higher wins).
2. **LOCAL_PREF** (propagated inside your Autonomous System (AS) only; higher wins; default `100`).
3. **Locally originated** routes beat learned routes.
4. **AS_PATH length** (Internet-wide; shorter wins).
5. **Origin** (Interior Gateway Protocol (IGP) `i` beats `e` beats Incomplete `?`).
6. **Multi-Exit Discriminator (MED)** (compared only between two links to the *same* neighbouring
   AS by default; lower wins; ignored across two different upstreams).
7. **eBGP over iBGP**, then **IGP metric to next hop**, then **oldest eBGP path**, then **lowest
   Router ID**.

Walk through a concrete example on `edge`: `up1` advertises `198.51.100.0/24` with `LOCAL_PREF 100`
and `AS_PATH 65002 65020 65010` (length 3), while `up2` advertises the same prefix with
`LOCAL_PREF 100` and `AS_PATH 65003 65010` (length 2). Steps 1–3 tie, so Step 4 picks `up2` because
2 is shorter than 3. BGP knows nothing about link price or capacity; it simply obeys the list.

### The four traffic-engineering levers

- **LOCAL_PREF (outbound):** raising `LOCAL_PREF` to `200` on routes learned from `up1` overrides
  `up2`'s shorter `AS_PATH` at Step 2. Crucially, `up2`'s route remains in the Routing Information
  Base (RIB) as a warm backup: if the `up1` session drops, `edge` switches to `up2` automatically.
- **AS-path prepending (inbound):** repeating your own Autonomous System Number (ASN) (for
  example `65001 65001 65001`) on announcements toward `up2` lengthens that path at Step 4.
  Prepending is only a request: because `LOCAL_PREF` is evaluated at Step 2, any remote network
  (including `up2` itself and its direct customers) that assigns a higher `LOCAL_PREF` to customer
  routes ignores prepending completely. Avoid excessive prepends (more than 3–5 copies), which
  rarely help further and can expose your prefix to hijackers with shorter paths.
- **Upstream action communities (inbound, RFC 1998):** standard 32-bit BGP communities
  (`ASN:value`, RFC 1997, path attribute code `8`) let you signal an upstream to act on your
  behalf—for example, tagging `65003:2` tells `up2` to keep the clean path `[65001]` for its own
  customers while prepending `65003` twice only toward `inet`, or to lower `LOCAL_PREF` inside its
  own AS. Always use `additive` when attaching a community so you do not overwrite existing tags.
- **More-specific prefixes (inbound, last resort):** announcing two `/24`s on the primary link
  and a covering `/23` on both pulls inbound traffic onto the primary via LPM regardless of remote
  `LOCAL_PREF`, at the cost of global routing table growth. Never announce longer than `/24` in
  IPv4 (RFC 7454 §6), and never omit the covering aggregate or failover breaks.

The cardinal rule of multihoming is **steer with preferences, never with filters**: keep announcing
your prefix on the backup link and accepting its routes so failover happens automatically when the
primary link fails.

### Reading the `show` output in this lab

In `show bgp ipv4 unicast <prefix>`, each candidate path prints its `AS_PATH` on the first line
(leftmost = direct neighbour, rightmost = origin AS), followed by the next hop, `localpref` (shown
whenever non-default), `Community:` tags, and `best (<reason>)` naming the exact decision step that
picked the winner (`ASPath`, `Local Pref`, `Router ID`).

## Before you start

- `bgp-best-path-decision-localpref`: local preference and the order of the decision process.
- `bgp-best-path-as-path-prepending`: what prepending does to a path.
- `bgp-policy-communities-ingress-filters`: route-maps on a neighbor.

## Part 1 — Out is yours, in is theirs

### The idea

A network with two upstreams is **multihomed**. Every packet crosses your border in one of two
directions, and they're decided by different routers:

- **Outbound** (your users to the Internet): *your* router picks the exit, from the routes the
  upstreams send it. You have full control.
- **Inbound** (the Internet to your users): *other people's* routers pick the path toward your
  prefix, from what your upstreams and their neighbours tell them. You can only influence it.

Both halves start from the same Border Gateway Protocol (BGP) rule you already know: with nothing
else set, the shorter AS path wins.

### See it happen

**Predict:** `edge` hears `198.51.100.0/24` from `up1` (path `65002 65020 65010`) and from `up2`
(path `65003 65010`). Which way does `client`'s traffic leave? And `inet` hears your prefix from
`t1` and from `up2`. Which way does `far`'s traffic come back?

```on:edge
show bgp ipv4 unicast 198.51.100.0/24
```

```vendors
ios-xe:
  cmd: show ip bgp 198.51.100.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp 198.51.100.0/24
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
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
text: With default local preference, both edge and inet choose the 2-hop path through up2 over the 3-hop path through up1 and t1.
simulate:
  - {path: [client, edge, up2, inet, far], label: "outbound via up2 (2 hops)", color: "#e8590c"}
  - {path: [far, inet, up2, edge, client], label: "inbound via up2 (2 hops)", color: "#c2255c", at: 2.2}
```

### What happened

Both directions use `up2`. Going out, `edge` compares a three-AS path through `up1` with a two-AS
path through `up2`, and the shorter one wins. Coming in, `inet` makes the same comparison in
reverse: `65020 65002 65001` against `65003 65001`. Nothing is broken. BGP did exactly what it
does by default, and the default doesn't know what you pay for each link.

## Part 2 — Choosing the exit: local preference

### The idea

Local preference is compared *before* AS-path length, and it only exists inside your AS. Setting it
on routes from `up1` tells every router in your network: "whatever the path looks like, leave by
`up1`". The upstreams never see it, so it costs nothing outside.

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
show bgp ipv4 unicast 198.51.100.0/24
```

```vendors
ios-xe:
  cmd: |
    route-map FROM-UP1 permit 10
     set local-preference 200
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
```

```bash on:client
traceroute -n -q1 -w1 198.51.100.10
```

### What happened

The path through `up1` now shows `LocalPref 200` and is marked best, even though its AS path is
longer. `client`'s traceroute leaves through `10.0.1.1`. The path through `up2` is still in the
table, just not chosen, so if `up1` goes away `edge` falls back to it at once.

FRR re-ran the inbound route-map on its own a few seconds after the change. On routers that
don't, `clear bgp ipv4 unicast 10.0.1.1 soft in` does it without resetting the session.

## Part 3 — Asking for the entrance: AS-path prepending

### The idea

Inbound is the hard half. `inet` doesn't know or care what you pay `up1`; it follows its own policy
and, here, the shortest AS path. The one thing you control is **what you announce**. Prepending
your own AS number to the announcement toward `up2` makes that path look longer to everyone who
hears it.

**Predict:** today `inet` compares `65003 65001` (2) with `65020 65002 65001` (3). How many extra
copies of `65001` do you need on the `up2` side before `inet` switches?

```show
title: Prepending lengthens the up2 path
text: edge adds two extra copies of 65001 toward up2, so inet picks the 3-hop path through t1 and up1.
simulate:
  - {path: [edge, up2, inet], label: "UPDATE [65003 65001 65001 65001]", color: "#1c7ed6"}
  - {path: [far, inet, t1, up1, edge, client], label: "inbound shifts to up1", color: "#2b8a3e", at: 2.0}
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
fall through to later, less predictable steps.

Prepending is a **request**, not a command. It works here because `inet` uses plain AS-path
length. Real upstreams usually rank their own customers' routes above everything else with local
preference, the same tool you used in Task 1. A network that buys from `up2` would keep reaching you
through `up2` however long you make the path, because local preference is compared first.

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
junos:
  cmd: show route protocol bgp 203.0.113.0/24 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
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
      - {path: [up1, t1, inet], label: "WITHDRAW 203.0.113.0/24", color: "#c92a2a"}
  - caption: Both outbound and inbound traffic now ride the backup link through up2.
    send:
      - {path: [client, edge, up2, inet, far], label: "outbound via up2", color: "#e8590c"}
      - {path: [far, inet, up2, edge, client], label: "inbound via up2", color: "#c2255c", at: 1.5}
```

Take the link down from your own shell (not a router CLI (Command-Line Interface)):

```console
labctl link inet-multihoming-te edge:eth1 down
```

```bash on:client
traceroute -n -q1 -w1 198.51.100.10
```

```bash on:far
traceroute -n -q1 -w1 203.0.113.10
```

Then bring it back:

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

## Implementation notes

- **Session-down detection.** Here the link going down is seen at once, so failover is fast. When a
  link fails somewhere the router can't see (a switch in between), BGP waits for its hold timer
  (180 s by default in FRR). Bidirectional Forwarding Detection (BFD) on upstream sessions cuts that to under a second
  (`routing-bfd`).
- **`additive`.** Without it, `set community` replaces every community on the route, including
  ones other policies added. Keep `additive` unless you mean to clear them.
- **More-specifics.** Announcing `203.0.113.0/25` and `203.0.113.128/25` only to `up1`, plus the
  `/24` to both, pulls inbound traffic to `up1` regardless of anyone's policy, because the longest
  prefix wins. It also adds two routes to every router on the Internet, and many networks filter
  anything longer than `/24`. Use it as a last resort, and never without the covering `/24`.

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

- [RFC 1998](https://www.rfc-editor.org/rfc/rfc1998): using communities so a customer can tell its provider how to handle its routes (Part 4)
- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.1): the decision process, local preference before AS-path length (Parts 1–3)
- [RFC 4384](https://www.rfc-editor.org/rfc/rfc4384): BGP communities for data collection, an example of a published community scheme (Part 4)
- [RFC 7454 §6](https://www.rfc-editor.org/rfc/rfc7454#section-6) (BCP 194): prefix filtering and the usual maximum prefix length (Implementation notes)
- [FRR: BGP route-maps](https://docs.frrouting.org/en/latest/bgp.html#route-maps): `set local-preference`, `set as-path prepend`, `set community` (Tasks 1–3)
