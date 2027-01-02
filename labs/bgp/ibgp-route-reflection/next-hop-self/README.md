# Fixing reachability with next-hop-self and iBGP split horizon

## Introduction

**BGP and iBGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol that runs
between separately run networks, each an Autonomous System (AS); `bgp-ebgp-fundamentals-fsm-session`
tells its story. Internal BGP (iBGP) carries the routes a network learns at its borders to all its
other routers. `loopback-nexthop`, the previous lab, tells why iBGP exists and brings its sessions up.

**The problem: an address nobody inside knows.** Every BGP route names a next hop, the address to
send the traffic to. Across iBGP, Request for Comments (RFC) 4271 says a router should leave that
address alone unless it has been explicitly configured to announce its own address instead
(§5.1.3). So a route learned from a customer arrives inside the network still pointing at the
customer's router, an address the rest of the network may have no route to. That explicit
exception, announcing your own address, is what routers call `next-hop-self`.

**The second rule: no relaying.** BGP has forbidden passing a route from one internal peer to
another since its first version, because the routers of one AS were expected to be directly
connected to each other (RFC 1105 §5). RFC 4271 keeps the rule, with one exception: a route
reflector (§9.2). So fixing the next hop is not enough on its own, and this lab shows the next wall.

**Where it's used today.** Provider VPNs rely on the same idea: in a BGP/Multiprotocol Label
Switching (MPLS) Internet Protocol (IP) Virtual Private Network (VPN), the edge router that sends a
customer route uses its own address as the BGP next hop (RFC 4364 §4.3.2).

**Where this lab fits.** This is the second of three labs in the iBGP and route reflection series.
You rewrite the next hop with `next-hop-self` so `rr1` can use the routes, then watch `rr1` refuse
to pass them on. The last lab, `route-reflection`, lifts that rule.

## Before you start

- `bgp-ibgp-route-reflection-loopback-nexthop`: loopback Border Gateway Protocol (BGP) sessions and `NEXT_HOP` preservation.

You should also know that a router looks a next hop up in its own routing table, and that a BGP path whose next hop isn't found there can't be used.

## Scenario

All three Provider Edge (PE) routers (`pe1`, `pe2`, `pe3`) now have `Established` Internal BGP (iBGP) sessions to `rr1`, which will become the route reflector (RR) of Autonomous System (AS) 65000: the one router allowed to relay internal routes. Today it is a plain iBGP peer. But `rr1` marks `ce1`'s and `ce3`'s prefixes `inaccessible`, because their external `NEXT_HOP` addresses are absent from Intermediate System to Intermediate System (IS-IS). In this lab you rewrite those next hops with `next-hop-self`, and run straight into the iBGP split-horizon rule, which forbids relaying.

| Node | Role / AS | Loopback | iBGP peer |
|---|---|---|---|
| `rr1` | Route reflector, AS 65000 | `10.255.0.10/32` | `pe1`, `pe2`, `pe3` (`CLIENTS`) |
| `pe1`, `pe2`, `pe3` | PEs, AS 65000 | `10.255.0.1/32`, `.2/32`, `.3/32` | `rr1` (`10.255.0.10`, peer-group `RR`) |

## Concepts for this lab

In the previous lab (`bgp-ibgp-route-reflection-loopback-nexthop`), `pe1` and `pe3` sent customer routes to `rr1` over loopback iBGP. They kept the External BGP (eBGP) `NEXT_HOP` addresses, `172.31.1.1` and `172.31.3.1`, so `rr1` marked the routes `inaccessible`. This lab adds two iBGP mechanisms: **`next-hop-self`** and **iBGP split horizon**. For the full picture, see `bgp-reading-ibgp-and-best-path`.

### `next-hop-self`: point at an address everyone knows

The plain idea: if nobody inside the AS can reach the customer's address, hand them an address they can reach. There are two ways to make an external `NEXT_HOP` reachable inside an AS:

- **Carry the customer link in IS-IS.** Advertise every external customer `/31` into IS-IS as a passive interface, one that is advertised but forms no IS-IS adjacency. Carrying these links in the Interior Gateway Protocol (IGP) adds one prefix per customer link to the link-state database. It also makes customer-facing interfaces reachable from inside the network.
- **Configure `next-hop-self` on the border router.** `pe1` then replaces `172.31.1.1` with its own iBGP loopback, `10.255.0.1`. It does this whenever it advertises an eBGP-learned or locally originated route into iBGP.

`rr1` then makes a **recursive IGP lookup**. `172.16.1.1/32` arrives with `NEXT_HOP = 10.255.0.1`, so `rr1` looks up `10.255.0.1/32` in IS-IS. It finds it via `10.1.1.0` out `eth1`, at IS-IS metric `110`: `100` for the `rr1–pe1` link plus `10` for `pe1`'s loopback. The path becomes `valid, internal, best`.

Standard `next-hop-self` leaves iBGP-learned routes untouched ([FRRouting documentation](https://docs.frrouting.org/en/latest/bgp.html)). The effect, in this lesson's own reasoning, is that a route reflector never pulls the data plane through itself. Rewriting iBGP routes takes `next-hop-self force`.

**What the rewrite gives up.** In Request for Comments (RFC) 4271 the rewrite is an exception you configure. The default is to keep the received address, and the RFC says the next hop is normally chosen so that packets take the shortest available path ([§5.1.3](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.3)).

On the point-to-point link to a customer you lose nothing, because every packet for that customer has to cross its PE anyway.

On a shared exchange network you can lose a direct path. Suppose two of your routers sit on that network, and one of them learns a route from an outside router there. With the original next hop, the second router sends packets straight across. With the rewrite, it sends them to your first router, which has to forward them again.

### Split horizon: why a valid route still goes nowhere

The plain idea: iBGP can't see a loop inside its own AS, so it simply forbids relaying. Inside AS `65000`, `AS_PATH` doesn't change across iBGP hops: `172.16.1.1/32` carries `[65101]` everywhere in the AS. So `AS_PATH` can't catch internal routing loops. If iBGP routers re-advertised iBGP routes freely, an update could circulate `pe1 → rr1 → pe2 → pe1` forever.

**Request for Comments (RFC) 4271 §9.2** sets the **iBGP split-horizon rule**. An iBGP speaker **never** re-advertises a route learned from one iBGP peer to another iBGP peer. (The RFC does not state the reason; preventing the loop above is this lesson's own reasoning.) So even when `rr1` selects `172.16.1.1/32` as `best`, it won't advertise it to `pe2` or `pe3`.

Without route reflection, every router in an AS must keep a direct iBGP session to every other router. That's a **full mesh** of `n(n-1)/2` sessions: `6` sessions for `4` routers, `190` for `20`, and `4,950` for `100`.

```mermaid
flowchart LR
  PE1["pe1 (iBGP)"] -->|"172.16.1.1/32<br/>NH=10.255.0.1"| RR1["rr1 (plain iBGP)"]
  RR1 -.->|"BLOCKED by<br/>iBGP split horizon"| PE3["pe3 (iBGP)"]
```

Split horizon is not a policy filter. Even with wide-open iBGP policies, RFC 4271 §9.2 forbids `rr1` from relaying an iBGP-learned route to `pe2` or `pe3`. Route reflection, in the next lab, is what lifts it.

## `next-hop-self` and the iBGP split-horizon rule

`neighbor RR next-hop-self` tells `pe1` to rewrite `NEXT_HOP` on eBGP routes before sending them into iBGP. Instead of `172.31.1.1`, `pe1` writes its own iBGP source address, `10.255.0.1`. Every router in AS 65000 already reaches `10.255.0.1/32` via IS-IS. So the route becomes valid across the backbone, without adding customer links to the IGP.

Even after `rr1` marks `172.16.1.1/32` valid and best, it still will **not** pass the route to `pe2` or `pe3`. Every router inside AS 65000 shares AS `65000`, so `AS_PATH` can't catch internal loops. That's the situation RFC 4271 §9.2 addresses with the **iBGP split-horizon rule**. In plain words: a BGP speaker that receives an `UPDATE` from an internal peer must not pass its routing information on to other internal peers. The one exception is a speaker acting as a route reflector.

Without route reflection, every router in AS 65000 would need a direct iBGP session to every other router: a **full mesh** of `n(n-1)/2` sessions. Four routers need `6` sessions; 100 routers need `4,950`.

Step through what `next-hop-self` fixes and what split horizon still blocks, on this lab's routers:

```show
title: Valid on rr1, but stuck there
text: Simulated. pe1's route after next-hop-self, with rr1 still a plain iBGP peer.
tables:
  "172.16.1.1/32":
    columns: [router, NEXT_HOP, status]
    rows:
      - [rr1, "-", "-"]
      - [pe3, "-", "-"]
simulate:
  - caption: With next-hop-self, pe1 writes its own loopback, 10.255.0.1, as NEXT_HOP before sending the route into iBGP.
    ports: {pe1:eth1: {text: next-hop-self, tone: ok}}
    send: [{from: pe1, to: rr1, label: "UPDATE NH 10.255.0.1", color: "#2b8a3e"}]
  - caption: rr1 resolves 10.255.0.1 through IS-IS at metric 110, so the path is valid and best.
    tables: {"172.16.1.1/32": {set: [[rr1, "10.255.0.1", "valid, best"]]}}
  - caption: rr1 learned the route from iBGP peer pe1. Split horizon forbids passing it to another iBGP peer, so pe2 and pe3 get nothing.
    send:
      - {from: rr1, to: pe3, label: "172.16.1.1/32", color: "#c92a2a", drop: "iBGP split horizon"}
      - {from: rr1, to: pe2, label: "172.16.1.1/32", color: "#c92a2a", drop: "iBGP split horizon"}
    tables: {"172.16.1.1/32": {set: [[pe3, "-", "not in table"]]}}
```

This is how it reads on the routers, before and after Task 1:

```show
title: "rr1's own words: best, but not advertised"
text: The same FRR command on rr1 before and after next-hop-self, then on pe3.
simplifies: The entries as printed in this lab, with the version line cut from the first.
scene: {type: terminal, host: "rr1, then pe3 (FRR 10.4)", prompt: "#", from: "bgp-ibgp-route-reflection-next-hop-self, before and after Task 1 (this README)"}
simulate:
  - caption: "Before Task 1 the next hop is ce1's address, 172.31.1.1, which rr1 can't reach. The path is invalid and there is no best path."
    run:
      cmd: show bgp ipv4 unicast 172.16.1.1/32
      out: |
        Paths: (1 available, no best path)
          Not advertised to any peer
          65101
            172.31.1.1 (inaccessible, import-check enabled) from 10.255.0.1 (10.255.0.1)
              Origin IGP, metric 0, localpref 100, invalid, internal
      hl: {"inaccessible": bad, "no best path": bad}
  - caption: "After next-hop-self on pe1, the next hop is pe1's loopback, 10.255.0.1, which IS-IS reaches at metric 110, so the path is valid and best. Yet it is still not advertised to any peer: rr1 learned it from an iBGP peer, and split horizon forbids passing it to another."
    run:
      cmd: show bgp ipv4 unicast 172.16.1.1/32
      out: |
        BGP routing table entry for 172.16.1.1/32, version 5
        Paths: (1 available, best #1, table default)
          Not advertised to any peer
          65101
            10.255.0.1 (metric 110) from 10.255.0.1 (10.255.0.1)
              Origin IGP, metric 0, localpref 100, valid, internal, best (First path received)
      hl: {"10.255.0.1 (metric 110)": ok, "valid, internal, best": ok, "Not advertised to any peer": warn}
  - caption: "So on pe3 the same command finds nothing: pe3 has never heard of the route."
    run:
      cmd: show bgp ipv4 unicast 172.16.1.1/32
      out: |
        % Network not in table
      hl: {"% Network not in table": bad}
```

Without a reflector, the only way round split horizon is a session between every pair of routers:

```show
title: A full mesh means every router talks to every other
text: Simulated. The sessions pe1 alone would need if AS 65000 used a full mesh instead of a reflector.
simulate:
  - caption: pe1 needs its own iBGP session with rr1.
    send: [{from: pe1, to: rr1, label: "iBGP session 1", color: "#1c7ed6"}]
  - caption: And with pe2.
    send: [{from: pe1, to: pe2, label: "iBGP session 2", color: "#1c7ed6"}]
  - caption: And with pe3, across pe2, since the session runs between loopbacks. Every router needs the same, 6 sessions for 4 routers, and each new router means touching every other one.
    send: [{path: [pe1, pe2, pe3], label: "iBGP session 3", color: "#1c7ed6"}]
```

Before Task 1, `rr1`'s copy of the route reads like this (from a fresh start of the lab):

```text
Paths: (1 available, no best path)
  Not advertised to any peer
  65101
    172.31.1.1 (inaccessible, import-check enabled) from 10.255.0.1 (10.255.0.1)
      Origin IGP, metric 0, localpref 100, invalid, internal
```

`invalid` and `no best path` mean the route can't be used: its next hop can't be resolved (RFC 4271 §9.1.2.1). `show isis route` on `rr1` lists `10.255.0.1/32` at metric 110, but nothing for `172.31.1.0/31`.

```show
title: What rr1 hears, and what it says
text: Live. Keep this card active while you commit Task 1 on the PEs, and watch which BGP messages arrive at rr1 and which go back.
live:
  link: rr1:eth1
  filter: tcp port 179
  label: BGP
  color: "#1c7ed6"
```

**Predict:** The first card in this Part followed `ce1`'s route. Task 1 also turns on `next-hop-self` on `pe3`, for `ce3`'s route `172.16.3.1/32`. Will `pe1` then learn `ce3`'s route from `rr1`? And on the live card, will `rr1` send any `UPDATE` back to `pe1`?

**Task 1.** On `pe1`, `pe2`, and `pe3`, enable `next-hop-self` for the `RR` peer-group. It goes under `address-family ipv4 unicast`, the family of Internet Protocol version 4 (IPv4) unicast routes:

```on:pe1
configure terminal
router bgp 65000
 address-family ipv4 unicast
  neighbor RR next-hop-self
 exit-address-family
exit
end
```

```on:pe2
configure terminal
router bgp 65000
 address-family ipv4 unicast
  neighbor RR next-hop-self
 exit-address-family
exit
end
```

```on:pe3
configure terminal
router bgp 65000
 address-family ipv4 unicast
  neighbor RR next-hop-self
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     address-family ipv4 unicast
      neighbor 10.255.0.10 next-hop-self
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-m1.html
junos:
  cmd: |
    set policy-options policy-statement set_nh_self then next-hop self
    set protocols bgp group ibgp neighbor 10.255.0.10 export set_nh_self
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/bgp/topics/example/bgp-add-path.html
sros:
  cmd: /configure router "Base" bgp group "ibgp" next-hop-self true
  doc: https://documentation.nokia.com/sr/26-7/7x50-shared/unicast-routing-protocols/bgp.html
```

Check `172.16.1.1/32` on both `rr1` and `pe3`:

```on:rr1
show bgp ipv4 unicast 172.16.1.1/32
```

```on:pe3
show bgp ipv4 unicast 172.16.1.1/32
```

On `rr1`, the next hop is now `10.255.0.1 (metric 110)`, and the path is `valid, internal, best`. Yet look at `Not advertised to any peer`. And `pe3` returns `% Network not in table`:

```text
BGP routing table entry for 172.16.1.1/32, version 5
Paths: (1 available, best #1, table default)
  Not advertised to any peer
  65101
    10.255.0.1 (metric 110) from 10.255.0.1 (10.255.0.1)
      Origin IGP, metric 0, localpref 100, valid, internal, best (First path received)
```

Two things changed on `rr1`. `(metric 110)` is the recursive IS-IS cost to reach `10.255.0.1`, and with it the path became `valid, internal, best`. Yet `Not advertised to any peer` shows that split horizon still stops `rr1` from passing an iBGP route to `pe2` or `pe3`.

Step through what the two PEs sent and what `rr1` did with it:

```show
title: next-hop-self makes the route valid on rr1, but iBGP split horizon blocks re-advertisement
text: After Task 1, pe1 rewrites NEXT_HOP to 10.255.0.1 so rr1 accepts the path as best — yet rr1 refuses to advertise an iBGP route to pe2 or pe3.
simulate:
  - caption: With next-hop-self, pe1 re-sends ce1's route with NEXT_HOP rewritten to its own loopback, 10.255.0.1.
    send:
      - {from: pe1, to: rr1, label: "UPDATE 172.16.1.1/32 NH=10.255.0.1", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 172.16.1.1/32, AS_PATH: "65101", NEXT_HOP: 10.255.0.1}, new: [NEXT_HOP], tag: [NLRI, NEXT_HOP]}
  - caption: pe3 does the same for ce3's route, with NEXT_HOP 10.255.0.3.
    send:
      - {from: pe3, to: rr1, label: "UPDATE 172.16.3.1/32 NH=10.255.0.3", color: "#2b8a3e", pdu: {proto: BGP UPDATE, NLRI: 172.16.3.1/32, AS_PATH: "65103", NEXT_HOP: 10.255.0.3}, new: [NEXT_HOP], tag: [NLRI, NEXT_HOP]}
  - caption: rr1 resolves both loopbacks through IS-IS (metric 110 for pe1's), so both paths are valid and best.
    ports:
      rr1:eth1: {text: valid · best, tone: ok}
      rr1:eth3: {text: valid · best, tone: ok}
  - caption: But rr1 learned both over iBGP, and split horizon forbids passing an iBGP route to another iBGP peer. pe3 never hears of 172.16.1.1/32, and pe1 never hears of 172.16.3.1/32.
    send:
      - {from: rr1, to: pe3, label: "172.16.1.1/32", color: "#c92a2a", drop: "iBGP split horizon"}
      - {from: rr1, to: pe1, label: "172.16.3.1/32", color: "#c92a2a", drop: "iBGP split horizon"}
```

### What happened

`next-hop-self` fixed next-hop resolution. `rr1` resolved `10.255.0.1` via IS-IS and promoted `172.16.1.1/32` to `best`. The `metric 110` is the link cost `100` plus `pe1`'s loopback cost `10`; both are visible in `show isis interface detail` on `pe1`.

Yet `rr1` sent zero updates to `pe2` or `pe3`. RFC 4271 §9.2 forbids an ordinary iBGP speaker from re-advertising an iBGP route to another iBGP peer.

**What crossed the wire.** A capture on all of `rr1`'s interfaces during Task 1 caught two UPDATE messages, both arriving at `rr1`:

| From | Interface | Prefixes | Attributes |
|---|---|---|---|
| `pe1` | `eth1` | `172.16.1.1/32`, `172.16.101.0/24` | `ORIGIN IGP`, `AS_PATH 65101`, `NEXT_HOP 10.255.0.1`, `MULTI_EXIT_DISC 0`, `LOCAL_PREF 100` |
| `pe3`, 76 ms later | `eth3` | `172.16.3.1/32`, `172.16.103.0/24` | the same, with `NEXT_HOP 10.255.0.3` |

In the following ten seconds, `rr1` sent only KEEPALIVEs. `show bgp summary` on `rr1` still shows `PfxSnt 0` for all three PEs. This is the only attribute `next-hop-self` changed:

```figure
type: header
title: "NEXT_HOP attribute in pe1's UPDATE to rr1 after Task 1"
note: "Layout from RFC 4271 §4.3, §5.1.3."
fields:
  - {name: Optional, short: O, bits: 1, value: 0, about: "Well-known: every BGP speaker must understand it"}
  - {name: Transitive, short: T, bits: 1, value: 1}
  - {name: Partial, short: P, bits: 1, value: 0}
  - {name: Extended Length, short: E, bits: 1, value: 0}
  - {name: Unused, bits: 4, value: 0}
  - {name: Type Code, bits: 8, value: "3 (NEXT_HOP)"}
  - {name: Length, bits: 8, value: 4}
  - {name: Next hop, bits: 32, value: "10.255.0.1 (was 172.31.1.1)", highlight: true, about: "pe1's loopback, the session's source address"}
```

The flag byte is `0x40`. The attribute is well-known, so every router must understand it. It's also mandatory in every UPDATE that carries IPv4 routes (RFC 4271 §5). `LOCAL_PREF 100` rides along because this is an iBGP session; on the eBGP session to `ce1` it would be absent.

<details class="deeper"><summary>Going deeper: next-hop-self vs next-hop-self force across vendors</summary>

In FRRouting (FRR) 10.4, `neighbor <peer> next-hop-self` rewrites `NEXT_HOP` only for eBGP-learned and locally originated routes. Rewriting iBGP or reflected routes requires `next-hop-self force`.

Nokia SR Linux 25.10 differs. `next-hop-self true` on an iBGP group or neighbor rewrites the next hop of every route advertised to those iBGP peers, whatever its origin: eBGP, iBGP client or non-client, or redistributed. So it behaves like FRR's `force`. A separate setting, `next-hop-self-route-reflector`, applies to Virtual Private Network (VPN) and Ethernet Virtual Private Network (EVPN) routes. It keeps them and re-advertises them to the other route reflector clients with a local next hop and VPN label (SR Linux 25.10 Yet Another Next Generation (YANG) data model).

</details>

<details class="deeper"><summary>Going deeper: what next-hop-self writes, and the other ways to fix the next hop</summary>

**Which address.** `next-hop-self` writes the local address of the BGP session the route is sent on.
Because Task 1 of the previous lab set `update-source lo`, that is the loopback `10.255.0.1`. Without
`update-source`, it would be the interface address facing `rr1`, `10.1.1.0`, which IS-IS also
carries here but which disappears with that one link. That is one more reason the loopback and
`update-source` go together.

**Which routes.** FRR rewrites only routes learned over eBGP (and routes `pe1` originated itself).
Routes learned from another iBGP peer keep their next hop unless you add `force`, because rewriting
them on a reflector would pull traffic through the reflector.

**Three ways to make an external next hop reachable**, and what each costs:

| Fix | How | Cost |
|---|---|---|
| `next-hop-self` on the border router | rewrite to the loopback | one line per iBGP peer group; the IGP stays small |
| Carry the external link in the IGP | make `pe1 eth3` a passive IS-IS interface | every customer link becomes an IGP prefix, and a flapping customer link now churns the IGP |
| Rewrite with policy | an outbound route-map that sets the next hop | flexible but easy to get wrong; used for special cases such as a shared exchange network |

The first is the usual choice, because it keeps the IGP small. In Multiprotocol Label Switching (MPLS) networks the
loopback next hop does more work still: it's the address the label-switched path is built to, which
the MPLS modules return to.

</details>

<details class="deeper"><summary>Going deeper: exactly what iBGP split horizon allows and forbids</summary>

The rule is about where a route was *learned*, not where it's going:

| Learned from | May be sent to eBGP peers | May be sent to iBGP peers |
|---|---|---|
| eBGP peer | yes | yes |
| iBGP peer | yes | **no** (unless this router is a route reflector) |
| originated locally | yes | yes |

So `pe1` may pass `ce1`'s route to `rr1` (eBGP-learned), and `rr1` may pass it to an eBGP customer
of its own, but not to `pe2` or `pe3`. The rule assumes the full mesh: if every router talks to every
other, each router hears each route straight from the border router that learned it, so nobody needs
to relay.

**What a full mesh costs beyond the session count.** Each router keeps a copy of every route from
every peer that sent it, so with three exits for a prefix each router holds three copies, and
every new router means a configuration change on all existing ones. Each session also carries its
own `KEEPALIVE`s and its own `UPDATE` stream. Route reflection, in the next lab, cuts both the
configuration and the session count, at the cost of hiding paths.

</details>

```quiz
question: "After Task 1, `rr1` shows `172.16.1.1/32` as `valid, internal, best`, yet `pe3` says `Network not in table`. Why?"
choices:
  - text: "`pe3` can't reach NEXT_HOP `10.255.0.1`"
    why: "`pe3` never received the route at all, so its next hop was never checked. IS-IS does carry pe1's loopback."
  - text: "`rr1` learned the route over iBGP, and iBGP split horizon forbids passing it to another iBGP peer"
    correct: true
    why: "RFC 4271 §9.2. That's why `rr1` shows `Not advertised to any peer`, and why the next lab makes it a route reflector."
  - text: "`pe3` needs `next-hop-self` too"
    why: "Every PE already has `next-hop-self`. It changes what a router sends, not what it may receive."
```

```quiz
question: "What NEXT_HOP does `pe1` put on `172.16.1.1/32` once `next-hop-self` is on, and why does that fix `rr1`?"
choices:
  - text: "`10.1.1.0`, its interface on the `pe1–rr1` link"
    why: "`next-hop-self` uses the session's source address, which is the loopback because of `update-source lo`."
  - text: "`10.255.0.1`, its loopback, which IS-IS carries to every router"
    correct: true
    why: "A next hop that IS-IS knows can be resolved, so `rr1` marks the path valid (metric 110) and best."
  - text: "`172.31.1.1`, but now flagged as reachable"
    why: "Without the rewrite NEXT_HOP stays `172.31.1.1`, which is exactly the address `rr1` can't reach."
```

```quiz
question: "How many iBGP sessions would a full mesh of 10 routers in one AS need?"
choices:
  - text: "9"
    why: "That's how many sessions each router needs. Counting every pair once gives 10 × 9 / 2."
  - text: "45"
    correct: true
    why: "n(n-1)/2 = 10 × 9 / 2 = 45. A route reflector cuts that to one or two sessions per router."
  - text: "90"
    why: "That counts each session twice, once from each end."
```

## Summary

- With next-hop-self, a border router replaces the customer's address with its own loopback when it passes an external route into iBGP. The IGP already carries that loopback.
- It rewrites only routes learned over eBGP or originated locally. On FRR, rewriting iBGP routes takes the force option, which would pull traffic through a reflector.
- You turned it on at the three PEs. On rr1 the route for 172.16.1.1/32 became valid and best, with an IS-IS cost of 110 to its next hop.
- Yet pe3 never received the route. iBGP split horizon forbids passing a route from one iBGP peer to another.
- AS_PATH doesn't grow inside an AS, so it can't catch internal loops. Not relaying at all avoids them.
- Split horizon makes every router peer with every other. A full mesh of n routers needs n(n-1)/2 sessions: 6 for 4 routers and 4,950 for 100.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| next-hop-self | The setting that makes a router write its own address as NEXT_HOP in the routes it sends into iBGP | next-hop-self: point at an address everyone knows |
| next-hop-self force | The FRR form that also rewrites routes learned over iBGP | next-hop-self: point at an address everyone knows |
| Passive interface | A link the IGP advertises without forming neighbors on it | next-hop-self: point at an address everyone knows |
| iBGP split horizon | The rule that a route learned from one iBGP peer is never sent to another | Split horizon: why a valid route still goes nowhere |
| Full mesh | An iBGP session between every pair of routers in the AS | Split horizon: why a valid route still goes nowhere |
| Route reflector | A router allowed to relay iBGP routes; the next lab builds one | Split horizon: why a valid route still goes nowhere |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ibgp-route-reflection-next-hop-self
```

## Security lens

- Leaving external customer peering subnets (`172.31.1.0/31`) out of the IGP shrinks your internal attack surface. External interfaces aren't reachable from inside the backbone by default.
- Mistakenly forcing `next-hop-self` on a route reflector does the opposite harm. It drags all customer data-plane traffic onto the control-plane box, turning a misconfiguration into a self-inflicted Denial of Service (DoS).
- Notice it: inspect the `Next Hop` field in `show bgp ipv4 unicast 172.16.1.1/32` to confirm it points to the ingress PE (`10.255.0.1`), never the RR.
- Stop it: apply `next-hop-self` only on edge PEs facing iBGP, never `next-hop-self force` on a dedicated route reflector.

## Further consideration

1. Suppose `pe1` and `pe3` had a direct iBGP session to each other (without `pe2`), and both used `next-hop-self`. Both would install each other's customer prefixes. Yet would `ce1` be able to ping `ce3`? Trace what `pe2` does when a packet for `172.16.3.1` arrives.
2. Why does the number of iBGP sessions in a full mesh grow as `n(n-1)/2`, and what operational problems appear when you add a single new PE to a 50-router full mesh?

## Reference

- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): `next-hop-self` (all routes to iBGP peers, any origin) and `next-hop-self-route-reflector` (VPN-IPv4/IPv6 and EVPN)
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `next-hop-self` and `next-hop-self force` (eBGP-learned routes only unless `force`)
- [RFC 4271 §4.3, §5](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.3): attribute flags and type codes, NEXT_HOP well-known mandatory (the figure)
- Live output from this lab (FRR 10.4.1): `rr1`'s route before and after, `show isis route`, the capture of the two UPDATE messages and the silence after them, `PfxSnt 0`
- [RFC 4271 §5.1.3, §9.1.2.1, §9.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.2): `NEXT_HOP` resolvability and the iBGP split-horizon rule; the next hop normally chosen for the shortest available path, and announcing your own address as an explicitly configured exception (Concepts)
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `next-hop-self` behavior
- K. Lougheed and Y. Rekhter, ["A Border Gateway Protocol (BGP)"](https://www.rfc-editor.org/rfc/rfc1105.html), RFC 1105, June 1989, §5: an update from an internal link isn't passed over another internal link (Introduction)
- [RFC 4271 §5.1.3, §9.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.3): the next hop kept on iBGP unless a router is configured to announce its own address; no relaying between internal peers except by a route reflector (Introduction)
- [RFC 4364 §4.3.2](https://www.rfc-editor.org/rfc/rfc4364.html#section-4.3.2): a PE distributing a VPN-IPv4 route uses its own address as the BGP next hop (Introduction)
