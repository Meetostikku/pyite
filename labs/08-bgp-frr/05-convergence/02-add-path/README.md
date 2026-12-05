# Eliminating Route-Reflector path hiding with ADD-PATH

## Scenario

Both `pe2` and `pe3` now monitor `ce` with sub-second Bidirectional Forwarding Detection (BFD), yet `pe1` (Autonomous System (AS) 65000) still sees only **one** path to `192.168.2.0/24` (via `pe2`) because Route Reflector (RR) `rr1` hides `pe3`'s equal-cost backup. In this lab you enable Border Gateway Protocol (BGP) `ADD-PATH` (Request for Comments (RFC) 7911) from `rr1` to `pe1`, both Free Range Routing (FRR) routers, and install both exits as 2-way Internal Border Gateway Protocol (iBGP) Equal-Cost Multi-Path (ECMP).

| Node | Platform | Role / AS | Loopback | Interfaces |
|---|---|---|---|---|
| `pe1` | FRR | West Provider Edge (PE), AS 65000 | `10.255.0.1/32` | `eth1` → `rr1`, `eth2` → `pe2`, `eth3` → `pe3` |
| `rr1` | FRR | Route reflector, AS 65000 | `10.255.0.10/32` | `eth1` → `pe1`, `eth2` → `pe2`, `eth3` → `pe3` |
| `pe2`, `pe3` | FRR | North / South exit PEs, AS 65000 | `10.255.0.2/32`, `.3/32` | Both reach `ce` (`192.168.2.0/24`) |

## Concepts for this lab

With sub-second BFD protecting `pe2–ce` and `pe3–ce` (`bgp-convergence-bfd-frr`), `pe2` withdraws `192.168.2.0/24` in under a second if its customer link dies. Yet `pe1` still cannot load-share across `pe2` and `pe3` — and still suffers a control-plane convergence delay on failure — because of **Route-Reflector path hiding**.

Why does a Route Reflector hide backup paths? In standard BGP (Request for Comments (RFC) 4271), every route in an `UPDATE` is keyed solely by its Network Layer Reachability Information (NLRI, the prefix). If `rr1` sent a second `UPDATE` for `192.168.2.0/24`, `pe1` would treat it as an implicit replacement and overwrite the first path. Therefore `rr1` reflects **only its single best path** (`pe2`, winning on lower `ORIGINATOR_ID 10.255.0.2 < 10.255.0.3`) and hides `pe3`. If `pe2–ce` dies, `pe1` must wait for `pe2 → rr1` withdrawal, `rr1` best-path re-computation, `rr1 → pe1` new `UPDATE`, and `pe1` Forwarding Information Base (FIB) reprogramming.

**BGP Advertisement of Multiple Paths (`ADD-PATH`, RFC 7911)** eliminates path hiding in three steps:

1. **Negotiate Capability Code `69` (`ADD_PATH`) in `OPEN`:** Each peer advertises `(AFI, SAFI, Send/Receive)` flags (`1` = receive, `2` = send, `3` = both). Here `rr1` advertises *send* (`addpath-tx-all-paths`) and `pe1` advertises *receive* (`add-paths receive true`) for Internet Protocol version 4 (IPv4) unicast.
2. **Prepend a 4-byte Path Identifier (`Path-ID`) to every NLRI:** `rr1` assigns a locally unique 32-bit `Path-ID` to each candidate path — `(Path-ID 1, 192.168.2.0/24, NH=10.255.0.2)` and `(Path-ID 2, 192.168.2.0/24, NH=10.255.0.3)`. Because the keys differ, `pe1` stores **both** paths in `Adj-RIB-In` and can later receive a withdrawal for `Path-ID 1` without disturbing `Path-ID 2`.
3. **Install multiple exits in the FIB:** Because `pe1`'s Intermediate System to Intermediate System (IS-IS) cost to `pe2` (`20`) and `pe3` (`20`) is equal, enabling `maximum-paths ibgp 2` installs both exits for Equal-Cost Multi-Path (ECMP) load sharing (and in active/standby designs with different `LOCAL_PREF`, `ADD-PATH` feeds BGP Prefix Independent Convergence (PIC) Edge for sub-50 ms local failover).

```figure
type: header
title: One ADD-PATH NLRI entry (RFC 7911 §3)
fields:
  - {name: Path Identifier, bits: 32, highlight: true, about: "Number that tells apart several paths to the same prefix"}
  - {name: Length, bits: 8, about: "Prefix length in bits"}
  - {name: Prefix, bits: var, about: "The prefix itself, padded to a whole number of bytes"}
```

Keep the memory trade-off in mind: `addpath-tx-all-paths` multiplies Routing Information Base (RIB) state by the number of redundant exits, so large networks use `addpath-tx-bestpath-per-AS` or a path limit to capture failover diversity without flooding every client with 20 identical paths. Remember also that `ADD-PATH` is a capability negotiated in `OPEN`, with a direction per address family: FRR advertises "I can receive" on every session by default, so `pe1` needs no change to accept extra paths; `rr1` only has to start sending them. In `pe1`'s `show bgp ipv4 unicast 192.168.2.0/24`, watch the path count rise from `1` to `2`, each path now carrying an `AddPath ID`, and verify both `eth2` and `eth3` appear in `show ip route 192.168.2.0/24`. See `bgp-reading-mpbgp-and-convergence` for the full convergence toolkit.

## Before you start

- `bgp-convergence-bfd-frr`: BFD for BGP.

## Route-reflector path hiding and `ADD-PATH` (Advertisement of Multiple Paths)

Inspect `192.168.2.0/24` on `pe1` before changing anything:

```on:pe1
show bgp ipv4 unicast 192.168.2.0/24
```

```text
BGP routing table entry for 192.168.2.0/24, version 2
Paths: (1 available, best #1, table default)
  Not advertised to any peer
  65100
    10.255.0.2 (metric 20) from 10.255.0.10 (10.255.0.2)
      Origin IGP, metric 0, localpref 100, valid, internal, best (First path received)
      Originator: 10.255.0.2, Cluster list: 10.255.0.10
```

Even though `pe2` and `pe3` both advertise `192.168.2.0/24` to `rr1` with identical attributes, `pe1` sees **one path** (`1 available`, via `pe2` at `10.255.0.2`). `from 10.255.0.10` is the reflector that sent it; `Originator: 10.255.0.2` and `Cluster list: 10.255.0.10` are the two attributes route reflection adds (RFC 4456) so reflected routes can't loop. Standard BGP (RFC 4271) keys each route solely by its Network Layer Reachability Information (NLRI, the prefix), so sending a second `UPDATE` for the same prefix overwrites the first. `rr1` therefore picks one winner (`pe2`, lowest `ORIGINATOR_ID 10.255.0.2 < 10.255.0.3`) and hides `pe3`.

**BGP `ADD-PATH` (RFC 7911)** fixes path hiding by attaching a 4-byte **Path Identifier (`Path-ID`)** to every advertised prefix, so multiple paths for `192.168.2.0/24` coexist in `pe1`'s `Adj-RIB-In` (Adjacent Routing Information Base In):

```mermaid
flowchart LR
  PE2["pe2 (.2)"] -->|NH=.2| RR["rr1 (ADD-PATH tx)"]
  PE3["pe3 (.3)"] -->|NH=.3| RR
  RR -->|"id=1 NH=.2<br/>id=2 NH=.3"| PE1["pe1 (ADD-PATH rx)<br/>2-way iBGP ECMP"]
```

With both paths in `pe1`'s Routing Information Base (RIB) and `maximum-paths ibgp 2` enabled, `pe1` installs both `pe2` and `pe3` in its Forwarding Information Base (FIB) at once — delivering both ECMP load sharing and instant local failover if either exit fails.

```show
title: ADD-PATH eliminates RR path hiding (rr1 sends both Path-ID 1 and Path-ID 2 to pe1)
text: After Task 1, rr1 advertises both pe2 and pe3 to pe1 simultaneously, allowing pe1 to install both exits in its FIB.
simulate:
  - {from: pe2, to: rr1, label: "UPDATE 192.168.2.0/24 NH=.2", at: 0, color: "#1c7ed6"}
  - {from: pe3, to: rr1, label: "UPDATE 192.168.2.0/24 NH=.3", at: 0.2, color: "#1c7ed6"}
  - {from: rr1, to: pe1, label: "ADD-PATH id=1 NH=.2", at: 1.2, color: "#2b8a3e"}
  - {from: rr1, to: pe1, label: "ADD-PATH id=2 NH=.3", at: 1.5, color: "#2b8a3e"}
```

**Predict:** Once `rr1` sends both paths to `pe1`, which tie-breaker will pick the best of the two, and will `pe1` still forward over both?

**Task 1.** Enable `ADD-PATH` transmit on `rr1` toward `pe1` (`addpath-tx-all-paths`), and cap iBGP multipath at two paths on `pe1`:

```on:rr1
configure terminal
router bgp 65000
 address-family ipv4 unicast
  neighbor 10.255.0.1 addpath-tx-all-paths
 exit-address-family
exit
end
```

```on:pe1
configure terminal
router bgp 65000
 address-family ipv4 unicast
  maximum-paths ibgp 2
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     address-family ipv4 unicast
      bgp additional-paths select all
      neighbor 10.255.0.1 additional-paths send
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-9/irg-xe-16-9-book/irg-neighbor-options.html
```

On `pe1`, FRR's `maximum-paths ibgp` already defaults to `64`, so `maximum-paths ibgp 2` only documents the intent and caps the fan-out at two; once both paths arrive, `pe1` would use both anyway.

Inspect `192.168.2.0/24` in `pe1`'s BGP RIB and routing table:

```on:pe1
show bgp ipv4 unicast 192.168.2.0/24
show ip route 192.168.2.0/24
```

```text
Paths: (2 available, best #1, table default)
  Not advertised to any peer
  65100
    10.255.0.2 (metric 20) from 10.255.0.10 (10.255.0.2)
      Origin IGP, metric 0, localpref 100, valid, internal, multipath, best (Router ID)
      Originator: 10.255.0.2, Cluster list: 10.255.0.10
      AddPath ID: RX 3, TX-All 0 TX-Best-Per-AS 0 TX-Best-Selected 0
  65100
    10.255.0.3 (metric 20) from 10.255.0.10 (10.255.0.3)
      Origin IGP, metric 0, localpref 100, valid, internal, multipath
      Originator: 10.255.0.3, Cluster list: 10.255.0.10
      AddPath ID: RX 4, TX-All 0 TX-Best-Per-AS 0 TX-Best-Selected 0

Routing entry for 192.168.2.0/24
  Known via "bgp", distance 200, metric 0, best
    10.255.0.2 (recursive), weight 1
  *   10.0.2.1, via eth2, weight 1
    10.255.0.3 (recursive), weight 1
  *   10.0.3.1, via eth3, weight 1
```

Both paths came from the same neighbor, `10.255.0.10`, and are told apart by `AddPath ID: RX 3` and `RX 4`, the Path-IDs `rr1` chose (yours may differ). They tie through Interior Gateway Protocol (IGP) cost (`metric 20` each), so both are `multipath`; `best (Router ID)` picks `pe2` as the single best by the lower `ORIGINATOR_ID`, which is what BGP compares instead of the Router ID for reflected routes. The routing table shows recursion at work: each BGP next hop (`10.255.0.2`, `10.255.0.3`, marked `recursive`) resolves through IS-IS to a directly connected neighbor, `10.0.2.1` on `eth2` and `10.0.3.1` on `eth3`, and the `*` lines are what goes in the FIB. `distance 200` is FRR's administrative distance for iBGP.

**Try breaking it (optional):** Start **Steady ping h1 → h2 (60 s)** in **Tests**, right-click `pe2–ce` to **Take link down (pull the cable)**, watch traffic stay alive via `pe3`, then **Bring link up** before checking.

### What happened

`rr1` reset the session to renegotiate `OPEN` with Capability 69 (`ADD_PATH`), now saying it would send as well as receive, and `rr1` sent two separate `UPDATE` NLRIs with distinct 4-byte Path-IDs so `pe1` kept both in `Adj-RIB-In`. Because `pe1`'s Intermediate System to Intermediate System (IS-IS) cost to `10.255.0.2` (`20`) and `10.255.0.3` (`20`) is equal, `maximum-paths ibgp 2` installed both exits into the FIB immediately.

<details class="deeper"><summary>Going deeper: ADD-PATH capability negotiation</summary>

Peers enable `ADD-PATH` during `OPEN` via **Capability Code `69`** (`ADD_PATH`), declaring send, receive, or both per Address Family Identifier / Subsequent Address Family Identifier (AFI/SAFI). Here, `rr1` advertises *send* and `pe1` advertises *receive* for Internet Protocol version 4 (IPv4) unicast.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-convergence-add-path-frr
```

## Security lens

- Sending `addpath-tx-all-paths` on a route reflector multiplies RIB memory and update volume by the number of redundant exits; an attacker flapping routes on one edge can amplify control-plane churn across every `ADD-PATH` receiver.
- Notice it: inspect received path counts with `show bgp ipv4 unicast 192.168.2.0/24` on `pe1` (the `Paths: (N available` line).
- Stop it: cap advertised paths per prefix (such as `addpath-tx-bestpath-per-AS`) and never enable `ADD-PATH` on untrusted External Border Gateway Protocol (eBGP) sessions without strict `neighbor X maximum-prefix` caps.

## Further consideration

1. Sending `addpath-tx-all-paths` on a route reflector with 20 redundant exit routers multiplies RIB memory by 20×. How does `addpath-tx-bestpath-per-AS` (or a per-neighbor path limit) capture 99% of the failover benefit at a fraction of the cost?
2. When `pe2` has `LOCAL_PREF 200` and `pe3` has `LOCAL_PREF 100` (active/standby, not ECMP), how does BGP Prefix Independent Convergence (PIC) Edge use `ADD-PATH` to fail over 1,000,000 prefixes in sub-50 ms?

## Reference

- [RFC 7911](https://www.rfc-editor.org/rfc/rfc7911): Advertisement of Multiple Paths in BGP (`ADD-PATH`, Capability Code 69)
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#add-path): `addpath-tx-all-paths` and `addpath-tx-bestpath-per-AS`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `addpath-tx-all-paths`
