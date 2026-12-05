# Route Flap Damping (RFC 2439) and modern operational reality

## Scenario

AS 65000 now has sub-second Bidirectional Forwarding Detection (BFD), `ADD-PATH` multipath, Graceful Restart in restart mode, and a 1-second Minimum Route Advertisement Interval (MRAI) toward the customer. However, `pe2` (Free Range Routing (FRR), Autonomous System (AS) 65000) still accepts unlimited edge route flaps from `ce` (AS 65100) without penalty. In this lab you configure Route Flap Damping (RFD, Request for Comments (RFC) 2439) on `pe2` and examine why RFC 7196 warns against legacy thresholds.

| Node | Platform | Role / AS | Damping scope |
|---|---|---|---|
| `pe2` | FRR | North exit Provider Edge (PE), AS 65000 | External Border Gateway Protocol (eBGP) prefixes from `ce` (`10.0.6.1`) |
| `ce` | FRR | Customer Edge (CE), AS 65100 | Originates `192.168.2.0/24` and `198.51.100.0/24` |

## Concepts for this lab

Fast convergence mechanisms (`bgp-convergence-bfd-frr`, `bgp-convergence-add-path-frr`, `bgp-convergence-graceful-restart-mrai-frr`) propagate route changes across an Autonomous System (AS) in seconds — which creates a flip side: a single loose optic flapping continuously at one edge site can force every router across the Internet to re-run best-path selection and reprogram its Forwarding Information Base (FIB) nonstop.

**Route Flap Damping (RFD, Request for Comments (RFC) 2439)** protects the control plane by tracking an independent instability **penalty** for every `(prefix, peer)` pair (a stable alternate path for the same prefix is never penalized). Follow the four-parameter exponential-decay algorithm step by step:

1. **Penalize flaps:** Every route withdrawal adds **`+1000`** penalty (attribute-only changes add `0` or `+500` depending on implementation).
2. **Exponential decay:** During quiet periods with no flaps, the penalty decays by 50% every **`half-life`** minutes (`15` min here).
3. **Suppress:** When the penalty crosses **`suppress`** (`2000`), the router marks the path damped (`d`) and withdraws it from `Loc-RIB` and `Adj-RIB-Out`, ignoring further announcements from that peer until it stabilizes.
4. **Reuse and ceiling:** Once quiet decay brings the penalty below **`reuse`** (`750`), the router restores the path. A **`max-suppress-time`** (`60` min) caps the maximum penalty at `reuse × 2^(max_suppress / half_life)` — here `750 × 2^(60/15) = 12000` — guaranteeing a prefix cannot be suppressed forever.

Walk through a concrete example on `pe2`: if `ce` withdraws and re-announces `198.51.100.0/24` three times in one minute, its penalty hits `3000` (crossing `2000`, so `pe2` suppresses it). After 15 quiet minutes the penalty halves to `1500`; after 30 quiet minutes it reaches `750` and `pe2` restores the route.

Real-world measurements (`ripe-378`, `ripe-580`, formalized in **RFC 7196**) uncovered a major catch: during a single legitimate upstream failure, normal Border Gateway Protocol (BGP) **path exploration** generates 3–4 transient updates within seconds, pushing healthy prefixes past the classic `2000` threshold and blackholing them for up to an hour. Notice also where FRR puts the knob: `bgp dampening` lives under an address family, with tunable `(half-life, reuse, suppress, max-suppress)` values, and applies to routes learned from eBGP peers; other platforms (Nokia SR Linux, for one) enable damping per peer or peer group instead. Modern operational guidance (RFC 7196) therefore keeps RFD **disabled** on Default-Free Zone (DFZ) transit peers or raises `suppress` to `6000`.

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
| **Suppress threshold** | `2000` | Penalty above `2000` suppresses (`d`) the route |
| **Reuse threshold** | `750` | Suppressed route is restored once penalty falls below `750` |
| **Max suppress time** | `60 min` | Hard cap on suppression duration (caps penalty at `12000`) |

```mermaid
flowchart LR
  F["3 flaps (+1000 each)<br/>penalty = 3000"] -->|"> 2000"| S["Suppressed (d)<br/>withdrawn from RIB"]
  S -->|"15 min quiet"| H1["penalty = 1500"]
  H1 -->|"15 min quiet"| R["penalty = 750<br/>Reused (restored)"]
```

Operational studies (Mao et al., 2002) and Internet Protocol (IP) routing reports from Réseaux IP Européens (RIPE) (`ripe-378`, `ripe-580`) — formalized in **RFC 7196** — proved that default RFD settings often made outages worse. During a single upstream link failure, normal BGP **path exploration** produces 3–4 transient updates in seconds, pushing healthy prefixes past `2000` and blackholing them for up to an hour. Modern guidance (RFC 7196) therefore disables RFD on Default-Free Zone (DFZ) transit peers or raises the suppress threshold to `6000`.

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/irg-cr-chap05-show_ip.html
```

```text
Half-life time: 15 min
Reuse penalty: 750
Suppress penalty: 2000
Max suppress time: 60 min
Max suppress penalty: 12000
```

### What happened

`pe2` computed `Max suppress penalty = 750 × 2^(60/15) = 12000` and now tracks a decaying instability penalty for every eBGP route learned from `ce`. Three rapid flaps push a prefix past `2000`, suppressing it (`d`) and withdrawing it from `rr1` until it decays below `750` — protecting AS 65000 from edge churn while illustrating why overly sensitive thresholds punish legitimate convergence.

<details class="deeper"><summary>Going deeper: Route Flap Damping scope</summary>

FRR applies `bgp dampening` at the `address-family` level (affecting routes from eBGP peers) with customizable `(half-life, reuse, suppress, max-suppress)`; `bgp dampening route-map <name>` narrows it to selected prefixes, and `neighbor X dampening` (FRR 8 and later) sets it per peer. Nokia SR Linux 25.10 enables RFD per neighbor or group (`route-flap-damping true`) using RFC 2439 defaults. Damping state is local to each router either way: nothing on the wire tells a neighbor that you suppressed a route.

</details>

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
