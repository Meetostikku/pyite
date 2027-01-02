# Route Flap Damping (RFC 2439) and modern operational reality

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the routing protocol that runs between separately run networks, each an Autonomous System (AS). When a route changes in one place, every BGP router that carries it processes the change and passes it on. `bgp-ebgp-fundamentals-fsm-session` tells the protocol's full story, and `bgp-convergence-bfd` tells why convergence time matters.

**What Route Flap Damping is.** A route that is withdrawn and announced again, over and over, is said to flap. Route Flap Damping (RFD) keeps a fading penalty for each route that flaps, and stops using and passing on a route whose penalty grows too high until it has been quiet for a while. Curtis Villamizar, Ravi Chandra and Ramesh Govindan published it as Request for Comments (RFC) 2439 in November 1998.

**How the advice turned around.** RFD was developed in 1993, when route changes could overload routers badly enough to crash them, as the operators' group Réseaux IP Européens (RIPE) later recalled ([RIPE-378](https://www.ripe.net/publications/docs/ripe-378/)). In 2002 Mao and colleagues showed the side effect: a prefix withdrawn once and announced again could stay suppressed for up to an hour, because each backup path tried along the way counts as another flap ([Mao et al., 2002](http://conferences.sigcomm.org/sigcomm/2002/papers/routedampening.pdf)).

By 2006 routers had grown much more powerful, and RIPE judged the cure worse than the disease. What brought RFD back was a measurement of who makes the noise: in one week at one router, 3% of the prefixes caused 36% of the BGP messages. A high threshold aims at only those ([RFC 7196 §1](https://www.rfc-editor.org/rfc/rfc7196.html#section-1)).

**Where this lab fits.** This is the last of four labs in the scale and convergence series of the BGP module. `bfd`, `add-path` and `graceful-restart-mrai` made the network react to changes fast; this lab looks at the other side, a route that changes too often. You configure damping on `pe2`, watch a route's penalty grow and fade, and compare the old thresholds with the ones RFC 7196 recommends.

## Before you start

<!-- only: srl -->
- `bgp-convergence-graceful-restart-mrai`: Border Gateway Protocol (BGP) Graceful Restart and Minimum Route Advertisement Interval (MRAI) tuning.
<!-- /only -->
<!-- only: frr -->
- `bgp-convergence-graceful-restart-mrai-frr`: Border Gateway Protocol (BGP) Graceful Restart and Minimum Route Advertisement Interval (MRAI) tuning.
<!-- /only -->
- Which tables a BGP router keeps: the routes received from each peer, the routes it chose, and the routes it advertises.
- That a router compares several paths for one prefix and falls back to the next one when the best goes away.

## Scenario

<!-- only: srl -->
Autonomous System (AS) 65000 now has sub-second Bidirectional Forwarding Detection (BFD), `ADD-PATH` multipath, bilateral Graceful Restart, and 1-second MRAI timers. Yet `pe2` (FRRouting (FRR), AS 65000) still accepts unlimited route flaps (routes withdrawn and announced again) from `ce` (AS 65100) without penalty. In this lab you configure Route Flap Damping (RFD, Request for Comments (RFC) 2439) on `pe2`. Then you examine why RFC 7196 warns against the legacy thresholds.
<!-- /only -->
<!-- only: frr -->
Autonomous System (AS) 65000 now has sub-second Bidirectional Forwarding Detection (BFD), `ADD-PATH` multipath, Graceful Restart in restart mode, and a 1-second MRAI toward the customer. Yet `pe2` (FRRouting (FRR), AS 65000) still accepts unlimited route flaps (routes withdrawn and announced again) from `ce` (AS 65100) without penalty. In this lab you configure Route Flap Damping (RFD, Request for Comments (RFC) 2439) on `pe2`. Then you examine why RFC 7196 warns against the legacy thresholds.
<!-- /only -->

| Node | Platform | Role / AS | Damping scope |
|---|---|---|---|
| `pe2` | FRR | North exit Provider Edge (PE), AS 65000 | External Border Gateway Protocol (eBGP) prefixes from `ce` (`10.0.6.1`) |
| `ce` | FRR | Customer Edge (CE), AS 65100 | Originates `192.168.2.0/24` and `198.51.100.0/24` |

## Concepts for this lab

<!-- only: srl -->
**Where this lab starts.** Fast convergence (`bgp-convergence-bfd`, `bgp-convergence-add-path`, `bgp-convergence-graceful-restart-mrai`) carries route changes across an AS in seconds. That has a flip side. A single loose optic, flapping again and again at one edge site, can force every router across the Internet to re-run best-path selection. Each of them reprograms its Forwarding Information Base (FIB), nonstop.
<!-- /only -->
<!-- only: frr -->
**Where this lab starts.** Fast convergence (`bgp-convergence-bfd-frr`, `bgp-convergence-add-path-frr`, `bgp-convergence-graceful-restart-mrai-frr`) carries route changes across an AS in seconds. That has a flip side. A single loose optic, flapping again and again at one edge site, can force every router across the Internet to re-run best-path selection. Each of them reprograms its Forwarding Information Base (FIB), nonstop.
<!-- /only -->

**The idea: a penalty that fades.** RFD protects the control plane by keeping an instability **penalty** for every `(prefix, peer)` pair. A stable alternate path for the same prefix is never penalized. Four parameters drive an exponential-decay algorithm:

1. **Penalize flaps.** Every route withdrawal adds **`+1000`** to the penalty.
2. **Decay.** During quiet periods with no flaps, the penalty halves every **`half-life`** minutes (`15` min here).
3. **Suppress.** When the penalty reaches **`suppress`** (`2000`; FRR tests `penalty >= suppress`), the router marks the path damped (`d`). It withdraws the path from `Loc-RIB`, its table of chosen routes, and from `Adj-RIB-Out`, the routes it advertises. Further flaps from that peer still raise the penalty, but the route isn't used or advertised.
4. **Reuse, under a ceiling.** Once quiet decay brings the penalty below **`reuse`** (`750`), the router restores the path. A **`max-suppress-time`** (`60` min) caps the penalty at `reuse × 2^(max_suppress / half_life)`.

   That guarantees a prefix can't be suppressed forever. Part 1 asks you to work out the cap for this lab.

**Why a fading score, and not just a longer timer?** A fixed timer treats every route alike. To calm a flapping route it would have to run for tens of minutes or even hours, and it would slow every healthy route by as much.

RFC 2439 wanted to delay only the routes that misbehave. Nobody can predict which those are, so it uses recent history as the best guide: old flaps count less and less, and repeated ones add up. Exponential decay does that cheaply, because a router can work out any length of quiet time in one step ([RFC 2439 §2](https://www.rfc-editor.org/rfc/rfc2439.html#section-2), [§2.2](https://www.rfc-editor.org/rfc/rfc2439.html#section-2.2), [§2.3](https://www.rfc-editor.org/rfc/rfc2439.html#section-2.3)).

**A worked example on `pe2`.** Say `ce` withdraws and re-announces `198.51.100.0/24` three times in one minute. Its penalty hits `3000`.

In fact `pe2` suppresses the route one flap earlier. Two withdrawals less than 5 seconds apart already make exactly `2000`, which is enough. Further apart, the first penalty has started to decay, and it takes a third.

With all three flaps counted, after 15 quiet minutes the penalty halves to `1500`. After 30 quiet minutes it reaches `750`, and `pe2` restores the route.

**The catch: damping can punish healthy sites.** Measurements showed that RFD severely penalizes well-connected sites. After a failure, BGP tries its backup paths one after another before it settles, which is called **path exploration**. A richer topology produces more BGP update messages for the same event (RFC 7196 §1).

Many operators turned RFD off (`ripe-378`, 2006). Later measurements led `ripe-580` to recommend it again with changed parameters, and RFC 7196 to adjust the thresholds. RFC 7196 §6 recommends that operators who use damping set the suppress threshold to at least `6000`, or at least `12000` if they are conservative. The Introduction tells how the advice turned around. Implementations keep their existing defaults.

<!-- only: srl -->
**Where the knob lives.** FRR configures `bgp dampening` per address family, with tunable `(half-life, reuse, suppress, max-suppress)` values. SR Linux 25.10 turns it on per peer or peer group with `route-flap-damping`: default `false`, eBGP routes only, per its BGP Yet Another Next Generation (YANG) data model.
<!-- /only -->
<!-- only: frr -->
**Where the knob lives.** In FRR, `bgp dampening` lives under an address family, with tunable `(half-life, reuse, suppress, max-suppress)` values. Other platforms (Nokia SR Linux, for one) enable damping per peer or peer group instead.
<!-- /only -->

Damped routes carry the `d` status flag in FRR's `show bgp ipv4 unicast`. See `bgp-reading-mpbgp-and-convergence` for the full convergence overview.

## Part 1 — How Route Flap Damping works, and why legacy defaults backfired

One loose optic flapping every few seconds at the edge of the Internet can force hundreds of thousands of routers worldwide to re-run best-path selection nonstop. **RFD** gives every `(prefix, peer)` an instability penalty. The penalty climbs on every flap and decays exponentially during quiet periods. It works like a demerit-point system: too many violations suspend a license, until enough clean months pass.

Here is the Concepts example again, with this lab's settings (`15` min half-life, `750` reuse, `2000` suppress, `60` min max suppress). If `198.51.100.0/24` flaps three times in a minute, its penalty climbs `+1000` per flap to **`3000`**. It crosses `2000` on the way, so `pe2` marks it `d` (damped) and withdraws it. After 15 quiet minutes the penalty halves to `1500`. After 30 quiet minutes it drops below `750`, and `pe2` restores the route:

| Parameter | Value configured here | Meaning |
|---|---|---|
| **Flap penalty** | `1000` (fixed) | Added on each route withdrawal |
| **Half-life** | `15 min` | Penalty decays by 50% every 15 quiet minutes |
| **Suppress threshold** | `2000` | Penalty at or above `2000` suppresses (`d`) the route |
| **Reuse threshold** | `750` | Suppressed route is restored once penalty falls below `750` |
| **Max suppress time** | `60 min` | Hard cap on how long a route stays suppressed (it also caps the penalty) |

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

<!-- only: srl -->

We ran it: three flaps on `ce`, about 3.5 s apart, then pe2 read every minute for six minutes.

```show
title: "pe2's penalty, read from pe2 itself"
text: The penalty after each flap and while it decays, then pe2's own words about the suppressed route.
simplifies: Times count from the first flap, as pe2 prints them. We stopped reading at 5 min 41 s; the 15 and 30 minute values are 3000 halved once and twice, computed.
scene:
  - {type: table, from: "bgp-convergence-route-flap-damping, VM run: 3 flaps on ce, pe2 read for 6 min; 15/30 min by python3"}
  - {type: terminal, host: "pe2 (FRR 10.4)", prompt: "pe2#", from: "bgp-convergence-route-flap-damping, VM run: pe2 after the third flap"}
tables:
  "pe2: 198.51.100.0/24 from ce":
    columns: [when, penalty, state]
    rows: []
simulate:
  - caption: "Each withdrawal adds 1000. After the first, the route is a history entry: pe2 keeps the penalty although the route is gone. ce announces it again and pe2 uses it, 1000 being below the suppress limit of 2000."
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["flap 1", "1000", "used again"]]}}
  - caption: "The second withdrawal brings it to 2000. When ce announces again, pe2 suppresses the route and uses pe3's path instead; it prints reuse in 00:21:13, the time 2000 takes to decay to 750."
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["flap 2", "2000", "suppressed (d)"]]}}
    mark: {"pe2: 198.51.100.0/24 from ce": {"flap 2": {state: bad}}}
  - caption: "The third flap: 3000, and reuse in 00:29:59, two half-lives."
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["flap 3", "3000", "suppressed (d)"]]}}
    mark: {"pe2: 198.51.100.0/24 from ce": {"flap 3": {state: bad}}}
  - caption: "pe2 says it in its own words: the path from ce is valid but suppressed due to dampening, and the best path now comes from pe3 via rr1."
    run:
      cmd: show bgp ipv4 unicast 198.51.100.0/24
      out: |
        Paths: (2 available, best #1, table default)
          65100
            10.255.0.3 (metric 30) from 10.255.0.10 (10.255.0.3)
              Origin IGP, metric 0, localpref 100, valid, internal, best (First path received)
          65100, (suppressed due to dampening)
            10.0.6.1 from 10.0.6.1 (10.255.0.4)
              Origin IGP, metric 0, valid, external
              Dampinfo: penalty 3000, flapped 3 times in 00:00:10, reuse in 00:29:59
      hl: {"(suppressed due to dampening)": bad, "penalty 3000": warn}
  - caption: "The quiet route decays a little every minute: 2875, 2756, 2641, 2532, 2427, then 2326 at 5 min 41 s."
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["+1 min 5 s", "2875", suppressed], ["+5 min 41 s", "2326", suppressed]]}}
  - caption: "Half of 3000 after one 15-minute half-life, 1500; half again after 30 minutes, 750, the reuse limit. Only then does pe2 use ce's path again: half an hour for three flaps in eight seconds."
    tables: {"pe2: 198.51.100.0/24 from ce": {set: [["+15 min", "1500", suppressed], ["+30 min", "750", "reused"]]}}
    mark: {"pe2: 198.51.100.0/24 from ce": {"+30 min": {state: ok}}}
```

<!-- /only -->
Operational studies (Mao et al., 2002) and Internet Protocol (IP) routing reports from Réseaux IP Européens (RIPE) (`ripe-378`, `ripe-580`), summed up in **RFC 7196**, showed that default RFD settings often made outages worse.

During a single upstream link failure, normal BGP **path exploration** can produce several transient updates in seconds. In Mao et al.'s model, four such updates were enough to trigger suppression. That pushes healthy prefixes past `2000` and keeps them suppressed for up to an hour.

RFC 7196 §6 therefore keeps RFD but asks operators who use it to set the suppress threshold to no less than `6000`, or `12000` if they are conservative. It doesn't change the implementations' defaults.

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
  - caption: Seconds later the network has converged on a good, stable path. With the legacy threshold of 2000, pe2 keeps that healthy route suppressed for half an hour or more. RFC 7196 recommends a threshold of at least 6000 so only real, repeated flapping is punished.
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

<!-- only: srl -->
```vendors
ios-xe:
  cmd: |
    router bgp 65000
     address-family ipv4 unicast
      bgp dampening 15 750 2000 60
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-a1.html
junos:
  cmd: |
    set policy-options damping lab-damp half-life 15
    set policy-options damping lab-damp reuse 750
    set policy-options damping lab-damp suppress 2000
    set policy-options damping lab-damp max-suppress 60
    set policy-options policy-statement damp term 1 then damping lab-damp
    set protocols bgp damping
    set protocols bgp group ebgp import damp
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos/topics/topic-map/bgp-flap-damping.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: |
    router bgp 65000
     address-family ipv4 unicast
      bgp dampening 15 750 2000 60
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-int-features-0.html
junos:
  cmd: |
    # apply "damping rfd" from an import policy term, as on the page
    set policy-options damping rfd half-life 15
    set policy-options damping rfd reuse 750
    set policy-options damping rfd suppress 2000
    set policy-options damping rfd max-suppress 60
    set protocols bgp damping
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/concept/policy-using-routing-policies-to-damp-bgp-route-flapping.html
```
<!-- /only -->

Inspect the active damping parameters on `pe2`:

```on:pe2
show bgp ipv4 unicast dampening parameters
```

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show ip bgp dampening parameters
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show policy damping
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-policy-damping.html
sros:
  cmd: show router bgp damping detail
  doc: https://documentation.nokia.com/sr/26-7/7x50-shared/unicast-routing-protocols/bgp.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp dampening parameters
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show policy damping
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/routing-policy/topics/concept/policy-using-routing-policies-to-damp-bgp-route-flapping.html
```
<!-- /only -->

```text
Half-life time: 15 min
Reuse penalty: 750
Suppress penalty: 2000
Max suppress time: 60 min
Max suppress penalty: 12000
```

### See it happen (optional)

Make `ce` flap `198.51.100.0/24` by hand. Withdraw it, wait a moment, and announce it again.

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

<!-- only: srl -->
We did three flaps, about 3 seconds apart, in the FRR version of this lab (`bgp-convergence-route-flap-damping-frr`), whose `pe2` and `ce` configurations are identical to this one's. The `Dampinfo` line told the story:
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp 198.51.100.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route 198.51.100.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
sros:
  cmd: show router bgp routes 198.51.100.0/24 detail
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```

We did three flaps, about 3 seconds apart, in this lab. The `Dampinfo` line told the story:
<!-- /only -->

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
- **Two flaps were enough, this time.** At exactly `2000` the route was suppressed. FRR's code tests `penalty >= suppress_value` (`bgp_damp.c`). That is the same boundary as RFC 2439 §4.8.3's pseudocode, which uses the route only while the figure of merit (its name for the penalty) is below the cutoff (the suppress threshold).
- **No decay in seconds.** The penalty read a round `2000` and `3000`, not a little less. FRR decays in steps of 5 seconds (`DELTA_T 5` in `bgp_damp.h`), and between withdrawals 3 seconds apart no step had passed.

  Over longer gaps it does decay. A little later the 3000 read `2965`, which is 3000 × 2^(−15/900): three 5-second steps out of the 900 seconds of a half-life. So two flaps suppress only when they come less than 5 seconds apart. In a re-walk with flaps about 5 seconds apart, the second withdrawal read `penalty 1992` and the route stayed `best`. Only the third withdrawal (`2976`) got it suppressed.
- **The reuse timer is the formula.** `21:13` is 15 × log₂(2000/750) minutes and `29:59` is 15 × log₂(3000/750) = 30 minutes, the arithmetic in the fold below.

While `ce`'s path was suppressed, `pe2` still had a way to `198.51.100.0/24`: `Paths: (2 available, best #1)`. The best was the internal path through `pe3`, reflected by `rr1` and marked `internal, best`. Damping removed one unstable path, not the destination.

<details class="deeper"><summary>Going deeper: what FRR does beyond RFC 2439</summary>

- **Attribute changes cost half.** A route that is replaced with different attributes, not withdrawn, gets `DEFAULT_PENALTY / 2`, 500, in FRR (`bgp_damp_withdraw` with `attr_change`). RFC 2439 §4.8.4 treats a change as a full unreachable followed by an advertisement, and §5 lets an implementation stop penalizing AS path changes altogether. Implementations differ here; check yours.
- **Forgetting.** Once a route is usable again and its penalty has decayed to half the reuse value or less, FRR frees the damping record entirely (`bgp_damp_update`): the next flap starts from a clean slate, as `flapped 1 times`.
- **Reuse is checked in steps.** FRR keeps suppressed routes in reuse lists with a time granularity of 10 seconds (`DELTA_REUSE 10`), so a route can come back a few seconds after its exact reuse time.
- **History entries.** A withdrawn route with a damping record stays in the table as `(history entry)`, `h` in the status codes, so the penalty survives until the route returns.

</details>

### What happened

`pe2` computed `Max suppress penalty = 750 × 2^(60/15) = 12000`. It now tracks a decaying instability penalty for every eBGP route learned from `ce`. Two rapid flaps bring a prefix to `2000`. That suppresses it (`d`) and withdraws it from `rr1` until it decays below `750`. Damping protects AS 65000 from edge churn, and it also shows why overly sensitive thresholds punish legitimate convergence.

<!-- only: srl -->
<details class="deeper"><summary>Going deeper: Route Flap Damping scope (FRR vs SR Linux)</summary>
<!-- /only -->
<!-- only: frr -->
<details class="deeper"><summary>Going deeper: Route Flap Damping scope</summary>
<!-- /only -->

<!-- only: srl -->
FRR applies `bgp dampening` at the `address-family` level with customizable `(half-life, reuse, suppress, max-suppress)`, defaults 15/750/2000/60; its documentation notes that dampening currently works only for IPv4 unicast and multicast and not per Virtual Routing and Forwarding (VRF) instance. Nokia SR Linux 25.10 enables RFD per neighbor or peer group with `route-flap-damping` (default `false`), and its YANG model says it applies only to routes received from eBGP peers.
<!-- /only -->
<!-- only: frr -->
FRR applies `bgp dampening` at the `address-family` level with customizable `(half-life, reuse, suppress, max-suppress)`, defaults 15/750/2000/60, and `neighbor PEER dampening` sets it for one peer; its documentation notes that dampening currently works only for IPv4 unicast and multicast and not per Virtual Routing and Forwarding (VRF) instance. Nokia SR Linux 25.10 enables RFD per neighbor or peer group with `route-flap-damping` (default `false`), and its Yet Another Next Generation (YANG) data model says it applies only to routes received from eBGP peers. Damping state is local to each router either way: nothing on the wire tells a neighbor that you suppressed a route.
<!-- /only -->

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
  - text: "Normal path exploration during one real failure can produce several updates, enough to suppress a healthy prefix"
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

## Summary

- Route Flap Damping keeps a penalty for each prefix from each peer. In FRR, every withdrawal adds 1000.
- The penalty halves every half-life, 15 minutes here. Old flaps count less and less, and repeated ones add up.
- At the suppress threshold the router stops using and advertising the path. Below the reuse threshold it uses the path again.
- The maximum suppress time also caps the penalty. With this lab's values the cap is 12,000.
- One distant failure can look like flapping, because path exploration sends several updates while BGP converges. A threshold of 2000 can then suppress a healthy prefix.
- RFC 7196 asks operators who use damping to set the threshold to at least 6000, or 12,000 if they are conservative.
- You configured damping on pe2 toward ce and read its parameters back, including the computed maximum penalty.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Route flap | A route that is withdrawn and announced again | Scenario |
| Penalty | The instability score kept for one prefix from one peer; RFC 2439 calls it the figure of merit | Concepts for this lab |
| Half-life | The quiet time in which the penalty falls by half | Concepts for this lab |
| Suppress threshold | The penalty at which the router stops using the path | Concepts for this lab |
| Reuse threshold | The penalty below which a suppressed path is used again | Concepts for this lab |
| Maximum suppress time | The longest a path can stay suppressed after it stops flapping; it also caps the penalty | Concepts for this lab |
| Path exploration | BGP trying its backup paths one after another before it settles | Concepts for this lab |
| Damped (d) | The status of a path whose penalty reached the suppress threshold | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-convergence-route-flap-damping
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-convergence-route-flap-damping-frr
```
<!-- /only -->

## Security lens

- Low RFD suppress thresholds (`2000`) create an asymmetric denial-of-service vector. An attacker who briefly flaps a competing path can trick routers into blackholing a victim's prefix for up to an hour.
- Conversely, disabling all churn controls on untrusted single-homed edge sessions lets a misbehaving peer burn Central Processing Unit (CPU) across your backbone.
- Notice it: inspect suppressed prefixes and flap counts with `show bgp ipv4 unicast dampening dampened-paths` and `show bgp ipv4 unicast dampening parameters` on `pe2`.
- Stop it: if you damp, follow RFC 7196 §6 and set the suppress threshold to at least `6000` (`12000` to be conservative). Pair edge sessions with prefix limits and BFD hold-down timers.

## Further consideration

1. Suppose `ce` withdraws and re-announces `198.51.100.0/24` 3 times in 10 seconds (penalty reaches `3000`, suppressed). Roughly how many minutes of complete stability must pass before `pe2` restores the route (`3000 → 1500 → 750`)?
2. Why did `ripe-378` initially recommend turning RFD off completely, and what specific parameter change (`suppress = 6000`) did `ripe-580` / RFC 7196 propose instead?
3. Damping state is local to `pe2`, and nothing on the wire tells `ce`. How would the operator of a flapping network find out that a remote AS has suppressed its prefix?

## Reference

- [RFC 2439](https://www.rfc-editor.org/rfc/rfc2439.html): BGP Route Flap Damping, C. Villamizar, R. Chandra and R. Govindan, November 1998 (Introduction); §4: damping applies to eBGP-learned routes; §4.8.3, §4.8.4, §5: use while below the cutoff, changes as unreachable plus advertisement, no penalty when a route is added; [§2](https://www.rfc-editor.org/rfc/rfc2439.html#section-2) and [§2.3](https://www.rfc-editor.org/rfc/rfc2439.html#section-2.3): why not fixed timers, and why exponential decay
- [RFC 7196 §1, §4, §6](https://www.rfc-editor.org/rfc/rfc7196.html): Making Route Flap Damping Usable; §1: the one-week measurement, 3% of prefixes and 36% of messages (Introduction). §6: operators "SHOULD configure the Suppress Threshold to no less than 6,000" (12,000 for conservative operators), and implementations "SHOULD NOT change their default values"
- [RIPE-378](https://www.ripe.net/publications/docs/ripe-378) and [RIPE-580](https://www.ripe.net/publications/docs/ripe-580): the RIPE recommendations to turn damping off (RIPE-378, 10 May 2006) and to use it again with changed parameters (RIPE-580, 7 January 2013); RIPE-378: damping developed in 1993, and the cure judged worse than the disease (Introduction)
- Z. Morley Mao, Ramesh Govindan, George Varghese and Randy H. Katz, "Route Flap Damping Exacerbates Internet Routing Convergence", ACM SIGCOMM 2002: path exploration triggers damping, and a prefix withdrawn once can stay suppressed for up to an hour (Introduction); [paper](http://conferences.sigcomm.org/sigcomm/2002/papers/routedampening.pdf)
<!-- only: srl -->
- [FRRouting 10.4 BGP Documentation, Route Flap Dampening](https://docs.frrouting.org/en/latest/bgp.html): `bgp dampening`, defaults 15/750/2000/60
<!-- /only -->
<!-- only: frr -->
- [FRRouting 10.4 BGP Documentation, Route Flap Dampening](https://docs.frrouting.org/en/latest/bgp.html#route-flap-dampening): `bgp dampening`, defaults 15/750/2000/60
<!-- /only -->
- [FRR 10.4 source, bgpd/bgp_damp.c and bgp_damp.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_damp.c): `DEFAULT_PENALTY 1000`, suppress at `penalty >= suppress_value`, reuse at `penalty < reuse_limit`, half penalty on attribute change, `DELTA_T 5`, `DELTA_REUSE 10`, record freed at half the reuse value
<!-- only: srl -->
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `route-flap-damping`
<!-- /only -->
- [SR Linux 25.10 YANG, srl_nokia-bgp.yang](https://github.com/nokia/srlinux-yang-models): `route-flap-damping` default false, eBGP only
<!-- only: srl -->
- Live output from the FRR version of this lab (FRR 10.4): three hand-made flaps of 198.51.100.0/24 and `pe2`'s `Dampinfo` after each step
<!-- /only -->
<!-- only: frr -->
- Live output from this lab (FRR 10.4): three hand-made flaps of 198.51.100.0/24 and `pe2`'s `Dampinfo` after each step
<!-- /only -->
