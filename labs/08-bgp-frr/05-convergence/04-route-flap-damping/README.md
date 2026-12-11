# Route Flap Damping (RFC 2439) and modern operational reality

## Scenario

AS 65000 now has sub-second Bidirectional Forwarding Detection (BFD), `ADD-PATH` multipath, Graceful Restart in restart mode, and a 1-second Minimum Route Advertisement Interval (MRAI) toward the customer. However, `pe2` (FRRouting (FRR), Autonomous System (AS) 65000) still accepts unlimited edge route flaps from `ce` (AS 65100) without penalty. In this lab you configure Route Flap Damping (RFD, Request for Comments (RFC) 2439) on `pe2` and examine why RFC 7196 warns against legacy thresholds.

| Node | Platform | Role / AS | Damping scope |
|---|---|---|---|
| `pe2` | FRR | North exit Provider Edge (PE), AS 65000 | External Border Gateway Protocol (eBGP) prefixes from `ce` (`10.0.6.1`) |
| `ce` | FRR | Customer Edge (CE), AS 65100 | Originates `192.168.2.0/24` and `198.51.100.0/24` |

## Concepts for this lab

Fast convergence mechanisms (`bgp-convergence-bfd-frr`, `bgp-convergence-add-path-frr`, `bgp-convergence-graceful-restart-mrai-frr`) propagate route changes across an Autonomous System (AS) in seconds — which creates a flip side: a single loose optic flapping continuously at one edge site can force every router across the Internet to re-run best-path selection and reprogram its Forwarding Information Base (FIB) nonstop.

**Route Flap Damping (RFD, Request for Comments (RFC) 2439)** protects the control plane by tracking an independent instability **penalty** for every `(prefix, peer)` pair (a stable alternate path for the same prefix is never penalized). Follow the four-parameter exponential-decay algorithm step by step:

1. **Penalize flaps:** Every route withdrawal adds **`+1000`** penalty.
2. **Exponential decay:** During quiet periods with no flaps, the penalty decays by 50% every **`half-life`** minutes (`15` min here).
3. **Suppress:** When the penalty reaches **`suppress`** (`2000`; FRR tests `penalty >= suppress`), the router marks the path damped (`d`) and withdraws it from `Loc-RIB` and `Adj-RIB-Out`. Announcements from that peer still update the penalty, but the route isn't used or advertised.
4. **Reuse and ceiling:** Once quiet decay brings the penalty below **`reuse`** (`750`), the router restores the path. A **`max-suppress-time`** (`60` min) caps the maximum penalty at `reuse × 2^(max_suppress / half_life)` — here `750 × 2^(60/15) = 12000` — guaranteeing a prefix cannot be suppressed forever.

Walk through a concrete example on `pe2`: if `ce` withdraws and re-announces `198.51.100.0/24` three times in one minute, its penalty hits `3000`. In fact `pe2` suppresses it one flap earlier: two withdrawals less than 5 seconds apart already make exactly `2000`, which is enough. Further apart, the first penalty has started to decay and it takes a third. After 15 quiet minutes the penalty halves to `1500`; after 30 quiet minutes it reaches `750` and `pe2` restores the route.

Measurements uncovered a major catch: RFD severely penalizes well-connected sites, because a richer topology produces more Border Gateway Protocol (BGP) update messages for the same event (RFC 7196 §1). Many operators turned RFD off (`ripe-378`, 2006); later measurements led `ripe-580` to recommend it again with changed parameters, and RFC 7196 to adjust the thresholds. Notice also where FRR puts the knob: `bgp dampening` lives under an address family, with tunable `(half-life, reuse, suppress, max-suppress)` values, as RFC 2439 §4 intends for routes learned from eBGP peers; other platforms (Nokia SR Linux, for one) enable damping per peer or peer group instead. RFC 7196 §6 therefore recommends that operators who use damping set the suppress threshold to at least `6000`, or at least `12000` if they are conservative, while implementations keep their existing defaults.

In FRR's `show bgp ipv4 unicast dampening parameters`, verify `Half-life time: 15 min`, `Reuse penalty: 750`, `Suppress penalty: 2000`, `Max suppress time: 60 min`, and the computed `Max suppress penalty: 12000` (damped routes carry the `d` status flag in `show bgp ipv4 unicast`). See `bgp-reading-mpbgp-and-convergence` for the full convergence overview.

## Before you start

- `bgp-convergence-graceful-restart-mrai-frr`: Border Gateway Protocol (BGP) Graceful Restart and MRAI tuning.

## How Route Flap Damping works — and why legacy defaults backfired

One loose optic flapping every few seconds at the edge of the Internet can force hundreds of thousands of routers worldwide to re-run best-path selection nonstop. **Route Flap Damping (RFD, RFC 2439)** assigns every `(prefix, peer)` an instability penalty that climbs on every flap and decays exponentially during quiet periods — like a demerit-point system where too many violations suspend a license until enough clean months pass.

Walk through a concrete example with this lab's settings (`15` min half-life, `750` reuse, `2000` suppress, `60` min max suppress). If `198.51.100.0/24` flaps three times in a minute, its penalty jumps `+1000` per flap to **`3000`** — crossing `2000`, so `pe2` marks it `d` (damped) and withdraws it. After 15 quiet minutes the penalty halves to `1500`; after 30 quiet minutes it drops below `750` and `pe2` restores the route:

| Parameter | Value configured here | Meaning |
|---|---|---|
| **Flap penalty** | `1000` (fixed) | Added on each route withdrawal |
| **Half-life** | `15 min` | Penalty decays by 50% every 15 quiet minutes |
| **Suppress threshold** | `2000` | Penalty at or above `2000` suppresses (`d`) the route |
| **Reuse threshold** | `750` | Suppressed route is restored once penalty falls below `750` |
| **Max suppress time** | `60 min` | Hard cap on suppression duration (caps penalty at `12000`) |

```mermaid
flowchart LR
  F["3 flaps (+1000 each)<br/>penalty = 3000"] -->|">= 2000"| S["Suppressed (d)<br/>withdrawn from RIB"]
  S -->|"15 min quiet"| H1["penalty = 1500"]
  H1 -->|"15 min quiet"| R["penalty = 750<br/>Reused (restored)"]
```

Step through the same example on the lab's routers:

```show
title: 198.51.100.0/24 flaps three times on pe2
text: Simulated. ce's loopback route flaps; pe2 has dampening 15 750 2000 60 after Task 1.
tables:
  "pe2: 198.51.100.0/24 from ce":
    columns: [time, penalty, state]
    rows:
      - ["0 min", "0", usable]
simulate:
  - caption: ce withdraws 198.51.100.0/24 and announces it again. Each flap adds 1000 to the penalty pe2 keeps for this prefix from this peer.
    send:
      - {from: ce, to: pe2, label: "WITHDRAW", color: "#c92a2a"}
      - {from: ce, to: pe2, label: "UPDATE", color: "#2b8a3e", at: 0.6}
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["0 min", "1000", usable]]}}
  - caption: A second withdrawal within 5 seconds brings the penalty to exactly 2000, the suppress threshold, and pe2 marks the route d and stops using it (a little later, it stays just below 2000). A third brings it to about 3000.
    send:
      - {from: ce, to: pe2, label: "WITHDRAW", color: "#c92a2a"}
      - {from: ce, to: pe2, label: "WITHDRAW", color: "#c92a2a", at: 0.6}
    ports: {pe2:eth3: {text: "d · suppressed", tone: bad}}
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["0 min", "~3000", "suppressed (d)"]]}}
  - caption: pe2 withdraws the route toward rr1, so the rest of AS 65000 stops chasing ce's churn. The path via pe3 is unaffected.
    send: [{from: pe2, to: rr1, label: "WITHDRAW 198.51.100.0/24", color: "#c92a2a"}]
  - caption: The route stays quiet. After one 15-minute half-life the penalty is about 1500; after two it is about 750.
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["15 min", "~1500", suppressed], ["30 min", "~750", suppressed]]}}
  - caption: Once below the reuse threshold of 750, pe2 uses the route again and re-advertises it to rr1.
    ports: {pe2:eth3: {text: reused, tone: ok}}
    send: [{from: pe2, to: rr1, label: "UPDATE 198.51.100.0/24", color: "#2b8a3e"}]
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["30+ min", "< 750", usable]]}}
```

Operational studies (Mao et al., 2002) and Internet Protocol (IP) routing reports from Réseaux IP Européens (RIPE) (`ripe-378`, `ripe-580`) — formalized in **RFC 7196** — proved that default RFD settings often made outages worse. During a single upstream link failure, normal BGP **path exploration** produces 3–4 transient updates in seconds, pushing healthy prefixes past `2000` and blackholing them for up to an hour. Modern guidance (RFC 7196) therefore disables RFD on Default-Free Zone (DFZ) transit peers or raises the suppress threshold to `6000`.

```show
title: Path exploration looks like flapping
text: Simulated. One real failure behind ce, and the few updates normal BGP produces while it converges.
tables:
  "pe2: 198.51.100.0/24 from ce":
    columns: [update, penalty, state]
    rows: []
simulate:
  - caption: One link fails far away. While BGP tries the backup paths one after another, ce sends a few changed or withdrawn versions of the route within seconds.
    send:
      - {from: ce, to: pe2, label: "update 1", color: "#1c7ed6"}
      - {from: ce, to: pe2, label: "update 2", color: "#1c7ed6", at: 0.4}
      - {from: ce, to: pe2, label: "withdraw", color: "#c92a2a", at: 0.8}
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["3 in 10 s", ">= 2000", "suppressed"]]}}
  - caption: Seconds later the network has converged on a good, stable path. With the legacy threshold of 2000, pe2 keeps that healthy route suppressed for half an hour or more. RFC 7196 raises the threshold to 6000 so only real, repeated flapping is punished.
    ports: {pe2:eth3: {text: "healthy, but d", tone: bad}}
```

**Predict:** With `reuse = 750`, `half-life = 15 min`, and `max-suppress = 60 min`, what `Max suppress penalty` will FRR compute (`750 × 2^(60/15)`)?

**Task 1.** Configure Route Flap Damping (`bgp dampening 15 750 2000 60`) on `pe2` (FRR) under `address-family ipv4 unicast` (Internet Protocol version 4 (IPv4)):

```on:pe2
configure terminal
router bgp 65000
 address-family ipv4 unicast
  bgp dampening 15 750 2000 60
 exit-address-family
exit
end
```

Inspect the active damping parameters on `pe2`:

```on:pe2
show bgp ipv4 unicast dampening parameters
```

```vendors
ios-xe:
  cmd: show ip bgp dampening parameters
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
```

```text
Half-life time: 15 min
Reuse penalty: 750
Suppress penalty: 2000
Max suppress time: 60 min
Max suppress penalty: 12000
```

### See it happen (optional)

Make `ce` flap `198.51.100.0/24` by hand: withdraw it, wait a moment, and announce it again.

```on:ce
configure terminal
router bgp 65100
 address-family ipv4 unicast
  no network 198.51.100.0/24
 exit-address-family
end
```

```on:ce
configure terminal
router bgp 65100
 address-family ipv4 unicast
  network 198.51.100.0/24
 exit-address-family
end
```

After each step, look at the route on `pe2`:

```on:pe2
show bgp ipv4 unicast 198.51.100.0/24
```

We did three flaps, about 3 seconds apart, in this lab. The `Dampinfo` line told the story:

| After | `Dampinfo` on `pe2` | State of `ce`'s path |
|---|---|---|
| withdrawal 1 | `penalty 1000, flapped 1 times` | gone (`Paths: (1 available, no best path)`) |
| announcement 1 | `penalty 1000, flapped 1 times` | used again, `best` |
| withdrawal 2 | `penalty 2000, flapped 2 times` | gone |
| announcement 2 | `penalty 2000, flapped 2 times, reuse in 00:21:13` | `(suppressed due to dampening)` |
| withdrawal 3 | `penalty 3000, flapped 3 times` | gone |
| announcement 3 | `penalty 3000, flapped 3 times, reuse in 00:29:59` | suppressed |

Four things to notice:

- **Only withdrawals cost.** The penalty grew by 1000 at each withdrawal and not at all when the route came back, as RFC 2439 §5 asks: penalties apply when a route "is removed or replaced and not when a route is added".
- **Two flaps were enough, this time.** At exactly `2000` the route was suppressed: FRR's code tests `penalty >= suppress_value` (`bgp_damp.c`), the same boundary as RFC 2439 §4.8.3's pseudocode, which uses the route only while the figure of merit is below the cutoff.
- **No decay in seconds.** The penalty read a round `2000` and `3000`, not a little less: FRR decays in steps of 5 seconds (`DELTA_T 5` in `bgp_damp.h`), and between withdrawals 3 seconds apart no step had passed. Over longer gaps it does decay: a little later the 3000 read `2965`, which is 3000 × 2^(−15/900), three 5-second steps out of the 900 seconds of a half-life. So two flaps suppress only when they come less than 5 seconds apart: in a re-walk with flaps about 5 seconds apart, the second withdrawal read `penalty 1992`, the route stayed `best`, and only the third withdrawal (`2976`) got it suppressed.
- **The reuse timer is the formula.** `21:13` is 15 × log₂(2000/750) minutes and `29:59` is 15 × log₂(3000/750) = 30 minutes, the arithmetic in the fold below.

While `ce`'s path was suppressed, `pe2` still had a way to `198.51.100.0/24`: `Paths: (2 available, best #1)`, the best being the internal path through `pe3`, reflected by `rr1`, marked `internal, best`. Damping removed one unstable path, not the destination.

<details class="deeper"><summary>Going deeper: what FRR does beyond RFC 2439</summary>

- **Attribute changes cost half.** A route that is replaced with different attributes, not withdrawn, gets `DEFAULT_PENALTY / 2`, 500, in FRR (`bgp_damp_withdraw` with `attr_change`). RFC 2439 §4.8.4 treats a change as a full unreachable followed by an advertisement, and §5 lets an implementation stop penalizing AS path changes altogether. Implementations differ here; check yours.
- **Forgetting.** Once a route is usable again and its penalty has decayed to half the reuse value or less, FRR frees the damping record entirely (`bgp_damp_update`): the next flap starts from a clean slate, as `flapped 1 times`.
- **Reuse is checked in steps.** FRR keeps suppressed routes in reuse lists with a time granularity of 10 seconds (`DELTA_REUSE 10`), so a route can come back a few seconds after its exact reuse time.
- **History entries.** A withdrawn route with a damping record stays in the table as `(history entry)`, `h` in the status codes, so the penalty survives until the route returns.

</details>

### What happened

`pe2` computed `Max suppress penalty = 750 × 2^(60/15) = 12000` and now tracks a decaying instability penalty for every eBGP route learned from `ce`. Two rapid flaps bring a prefix to `2000`, suppressing it (`d`) and withdrawing it from `rr1` until it decays below `750` — protecting AS 65000 from edge churn while illustrating why overly sensitive thresholds punish legitimate convergence.

<details class="deeper"><summary>Going deeper: Route Flap Damping scope</summary>

FRR applies `bgp dampening` at the `address-family` level with customizable `(half-life, reuse, suppress, max-suppress)`, defaults 15/750/2000/60, and `neighbor PEER dampening` sets it for one peer; its documentation notes that dampening currently works only for IPv4 unicast and multicast and not per Virtual Routing and Forwarding (VRF) instance. Nokia SR Linux 25.10 enables RFD per neighbor or peer group with `route-flap-damping` (default `false`), and its Yet Another Next Generation (YANG) data model says it applies only to routes received from eBGP peers. Damping state is local to each router either way: nothing on the wire tells a neighbor that you suppressed a route.

</details>

<details class="deeper"><summary>Going deeper: route flap damping arithmetic</summary>

The penalty decays exponentially: after `t` quiet minutes, `P(t) = P₀ × 2^(−t / half-life)`. Turn it around to get the time until a suppressed route is reused:

`t = half-life × log₂(P₀ / reuse)`

With `half-life 15` and `reuse 750`:

| Penalty when the flapping stops | Minutes until reuse |
| --- | --- |
| 3000 (three withdrawals) | 15 × log₂(4) = 30 |
| 6000 (RFC 7196 §6 minimum suggested suppress threshold) | 15 × log₂(8) = 45 |
| 12,000 (the ceiling) | 15 × log₂(16) = 60, which is `max-suppress-time` |

That's why the ceiling formula exists: capping the penalty at `reuse × 2^(max-suppress / half-life)` guarantees no route stays suppressed longer than `max-suppress-time` after it stops flapping.

Two details from RFC 2439 §4: the figure of merit is kept per route as received from a peer, and damping is applied only to routes received from eBGP peers, because applying it to iBGP-learned routes can cause routing loops. And the effect of a damped prefix is invisible at the origin: the network that flapped sees nothing, while a remote AS quietly stops using its route.

</details>

```quiz
question: "With `bgp dampening 15 750 2000 60`, a prefix's penalty reaches 3000. If it stays stable, about how long until `pe2` uses it again?"
choices:
  - text: "15 minutes"
    why: "One half-life brings 3000 down to 1500, still above the reuse threshold of 750."
  - text: "About 30 minutes"
    correct: true
    why: "Two half-lives halve 3000 twice, to 750. Once below the reuse threshold, the route is used again."
  - text: "60 minutes, the max-suppress time, always"
    why: "60 minutes is the longest a route can stay suppressed, not a fixed wait. Here the penalty decays to the reuse level sooner."
```

```quiz
question: "Why does RFC 7196 warn against the classic suppress threshold of 2000?"
choices:
  - text: "Normal path exploration during one real failure can produce 3–4 updates, enough to suppress a healthy prefix"
    correct: true
    why: "The route then stays dark long after the network converged. A higher threshold (6000) only catches genuine repeated flapping."
  - text: "2000 is too high, so real flaps are never caught"
    why: "The problem was the opposite: the threshold was so low it caught ordinary convergence."
  - text: "Damping slows down KEEPALIVEs"
    why: "Damping acts on routes, not on the session's KEEPALIVEs."
```

```quiz
question: "Where does `pe2` keep the penalty for `198.51.100.0/24`?"
choices:
  - text: "Per prefix and per peer: this penalty belongs to `198.51.100.0/24` as learned from `ce`"
    correct: true
    why: "Each `(prefix, peer)` pair has its own penalty, so one flapping neighbor doesn't damp the same prefix learned elsewhere."
  - text: "One penalty for the whole session with `ce`"
    why: "Damping punishes individual unstable routes, not the session; other prefixes from `ce` stay usable."
  - text: "In the UPDATE, so `rr1` can see it"
    why: "The penalty is local state on `pe2`; it's never sent to anyone."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-convergence-route-flap-damping-frr
```

## Security lens

- Low RFD suppress thresholds (`2000`) create an asymmetric denial-of-service vector: an attacker who briefly flaps a competing path can trick routers into blackholing a victim's prefix for up to an hour.
- Conversely, disabling all churn controls on untrusted single-homed edge sessions lets a misbehaving peer burn Central Processing Unit (CPU) across your backbone.
- Notice it: inspect suppressed prefixes and flap counts with `show bgp ipv4 unicast dampening dampened-paths` and `show bgp ipv4 unicast dampening parameters` on `pe2`.
- Stop it: follow RFC 7196 — keep RFD off on DFZ transit peers (or raise suppress to `6000`) and pair edge sessions with prefix limits and BFD hold-down timers.

## Further consideration

1. Suppose `ce` withdraws and re-announces `198.51.100.0/24` 3 times in 10 seconds (penalty reaches `3000`, suppressed). Roughly how many minutes of complete stability must pass before `pe2` restores the route (`3000 → 1500 → 750`)?
2. Why did `ripe-378` initially recommend turning RFD off completely, and what specific parameter change (`suppress = 6000`) did `ripe-580` / RFC 7196 propose instead?

## Reference

- [RFC 2439](https://www.rfc-editor.org/rfc/rfc2439): BGP Route Flap Damping
- [RFC 7196](https://www.rfc-editor.org/rfc/rfc7196): Making Route Flap Damping Usable
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp dampening`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#route-flap-dampening): `bgp dampening`
- [RFC 7196 §1, §4, §6](https://www.rfc-editor.org/rfc/rfc7196): history and revised suppress thresholds
- [RFC 2439 §4](https://www.rfc-editor.org/rfc/rfc2439): damping applies to eBGP-learned routes
- [FRR BGP documentation, Route Flap Dampening](https://docs.frrouting.org/en/latest/bgp.html): defaults 15/750/2000/60
- [FRR source, bgpd/bgp_damp.h](https://github.com/FRRouting/frr/blob/master/bgpd/bgp_damp.h): `DEFAULT_PENALTY 1000`
- [FRR 10.4 source, bgpd/bgp_damp.c and bgp_damp.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_damp.c): suppress at `penalty >= suppress_value`, reuse at `penalty < reuse_limit`, half penalty on attribute change, `DELTA_T 5`, `DELTA_REUSE 10`, record freed at half the reuse value
- [RFC 2439 §4.8.3, §4.8.4, §5](https://www.rfc-editor.org/rfc/rfc2439): use while below the cutoff, changes as unreachable plus advertisement, no penalty when a route is added
- Live output from this lab (FRR 10.4): three hand-made flaps of 198.51.100.0/24 and `pe2`'s `Dampinfo` after each step
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): `route-flap-damping` default false, eBGP only
