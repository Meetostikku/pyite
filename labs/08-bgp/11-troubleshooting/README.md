# BGP troubleshooting

## Before you start

Finish `bgp-convergence-route-flap-damping`; you should be comfortable reading Border Gateway Protocol (BGP) Finite State Machine (FSM) transitions, `NOTIFICATION` codes, `Adj-RIB-In` / `Loc-RIB` / `Adj-RIB-Out` Routing Information Bases (RIBs), and routing policy on both Nokia SR Linux and FRRouting (FRR).

## Scenario

You are the on-call engineer for **Autonomous System (AS) 65001**, which spans two border routers — **edge1** (Nokia SR Linux) and **edge2** (FRR) — linked by Intermediate System to Intermediate System (IS-IS) Level 2 and loopback Internal Border Gateway Protocol (iBGP). Your network peers over External Border Gateway Protocol (eBGP) with three external partners (all FRR):

- **partner1 (`AS 65100`)** on `edge1`, announcing `198.51.100.0/24`
- **partner2 (`AS 65200`)** on `edge2`, announcing `192.168.2.0/24` (`h2`) and `198.51.200.0/24`
- **partner3 (`AS 65300`)** on `edge1`, announcing four `/26` service prefixes (`203.0.113.0/26`, `.64/26`, `.128/26`, `.192/26`)

After a maintenance window on `edge1` and `edge2`, four incident tickets opened at once. **All three external partners (`partner1`, `partner2`, `partner3`) and both hosts (`h1`, `h2`) are configured correctly — do not change them.** Every fault lives inside **AS 65001** (`edge1` or `edge2`).

Use structured BGP triage — session state, `NOTIFICATION` diagnostics, RIB inspection, and packet captures — to isolate and fix all four faults.

| Node | Platform | Role / AS | Loopback | Interfaces |
|------|----------|-----------|----------|------------|
| edge1 | SR Linux | West border, AS 65001 | 10.255.0.1/32 | `e1-1` 10.0.1.0/31 → edge2, `e1-2` 10.0.2.0/31 → partner1, `e1-3` 10.0.4.0/31 → partner3, `e1-4` 192.168.1.1/24 → h1 |
| edge2 | FRR | East border, AS 65001 | 10.255.0.2/32 | `eth1` 10.0.1.1/31 → edge1, `eth2` 10.0.3.0/31 → partner2 |
| partner1 | FRR | Partner 1, AS 65100 | 10.255.0.3/32 | `eth1` 10.0.2.1/31 → edge1 (originates `198.51.100.0/24`) |
| partner2 | FRR | Partner 2, AS 65200 | 10.255.0.4/32 | `eth1` 10.0.3.1/31 → edge2, `eth2` 192.168.2.1/24 → h2 (originates `192.168.2.0/24`, `198.51.200.0/24`) |
| partner3 | FRR | Partner 3, AS 65300 | 10.255.0.5/32 | `eth1` 10.0.4.1/31 → edge1 (originates `203.0.113.0/26`–`.192/26`) |
| h1 | Host | AS 65001 host | — | `eth1` 192.168.1.10/24 → edge1 (gw 192.168.1.1) |
| h2 | Host | Partner 2 host | — | `eth1` 192.168.2.10/24 → partner2 (gw 192.168.2.1) |

Connect with `labctl connect bgp-troubleshooting edge1`, or click any node in the topology.

## Concepts for this lab

BGP failures look mysterious only when you jump straight to reading router configurations. Engineers reading configs tend to see what they *intended* to type rather than what the router is actually executing. Effective troubleshooting follows a three-step loop — **observe live state, form a hypothesis, then verify with a targeted change** — walking BGP's own deterministic six-stage pipeline from bottom to top and stopping at the first stage that fails.

1. **Internet Protocol (IP) and Transmission Control Protocol (TCP) port `179` reachability:** Before BGP exchanges a single byte, both peers must route to each other's peering addresses and complete a TCP three-way handshake. A session stuck in `Connect` or `Active` (Request for Comments (RFC) 4271 §8) indicates a transport-layer failure: unreachable peer addresses, a mismatched source interface, a Time to Live (TTL) limit, or a port-179 filter.
2. **Finite State Machine (FSM) and `OPEN` / `NOTIFICATION`:** Once TCP connects (`OpenSent` → `OpenConfirm`), peers exchange `OPEN` messages and verify every handshake parameter (version, timers, BGP Identifier, and capabilities). Whenever a speaker rejects a handshake or tears down an established session, it transmits a **`NOTIFICATION`** message (RFC 4271 §4.5) carrying a 1-byte Error Code (`1` Message Header, `2` `OPEN` Message Error, `3` `UPDATE` Message Error, `4` Hold Timer Expired, `5` FSM Error, `6` Cease, RFC 4486) and a 1-byte Subcode before closing TCP. Always inspect **both** ends of a broken session: the peer that initiated the teardown records the local policy or validation rule that fired, while the remote peer records the exact `NOTIFICATION` code it received on the wire.
3. **`Adj-RIB-In` and import policy:** Every BGP speaker separates received, active, and advertised routes across three Routing Information Bases (RIBs) (RFC 4271 §3.2). Incoming `UPDATE`s land first in `Adj-RIB-In`. On External BGP (eBGP), **RFC 8212** blocks every received prefix from entering `Loc-RIB` unless an explicit import policy accepts it. Comparing `received-routes` against `active-routes` immediately tells you whether a prefix never arrived on the wire or was filtered at ingress.
4. **Phase 2 validity, best-path selection, and `Loc-RIB`:** Passing import policy does not automatically install a route. Before a candidate enters best-path selection, RFC 4271 §9.1.2 requires a loop-free `AS_PATH` and §9.1.2.1 a resolvable `NEXT_HOP` in the local routing table. Routes that fail Phase 2 remain visible in the BGP table without active flags (`<Best,Valid,Used>` on Nokia SR Linux; `*>` on FRRouting (FRR)), and detailed route output prints the exact reason the path was disqualified.
5. **`Adj-RIB-Out` and export policy:** A valid, best route in `Loc-RIB` still will not leave the router unless the outbound policy for that neighbor permits it (RFC 8212 on eBGP) and Internal BGP (iBGP) split horizon (RFC 4271 §9.2) allows propagation. When a downstream router is missing a prefix, compare `advertised-routes` on the sender against `received-routes` on the receiver to pinpoint the exact table boundary where the route stopped.
6. **Forwarding Information Base (FIB) and bidirectional reachability:** End-to-end connectivity requires valid FIB entries in **both** directions. A packet that reaches its destination still times out if any router along the return path lacks a route back to the source subnet.

Because this network mixes SR Linux and FRR, learn to read the same RFC 4271 state in both dialects: SR Linux groups `last-state`, `last-event`, message counters, and `[Rx/Active/Tx]` prefix counts under `info from state ... bgp neighbor`, and prints `Invalid Reason` in route `detail`; FRR reports decoded `Last reset` reasons in `show bgp ipv4 unicast neighbors` and flags invalid paths inline in `show bgp ipv4 unicast <prefix>`. Whenever Command-Line Interface (CLI) state is ambiguous, a packet capture on TCP port `179` is ground truth — it shows the exact `OPEN`, `UPDATE`, and `NOTIFICATION` bytes crossing the wire.

For the full message formats, `NOTIFICATION` code tables, and iBGP rules, see `bgp-reading-sessions-and-ribs` and `bgp-reading-ibgp-and-best-path`.

## Part 1 — Triage methodology and Ticket 1 (`edge1–partner1`)

### The method

Guessing at router configs wastes time during an outage. Effective BGP troubleshooting walks the protocol's own pipeline from bottom to top and stops at the first stage that fails:

```mermaid
flowchart TD
  S1["1. IP / TCP reachability"] --> S2["2. FSM & OPEN / NOTIFICATION"]
  S2 --> S3["3. Adj-RIB-In & import policy"]
  S3 --> S4["4. Phase 2 validity & Loc-RIB"]
  S4 --> S5["5. Adj-RIB-Out & export policy"]
  S5 --> S6["6. FIB & return path"]
```

Whenever a session fails to reach or stay in `Established`, one of the two routers sends a **`NOTIFICATION`** message (Request for Comments (RFC) 4271 §4.5 and RFC 4486) with an Error Code and Subcode before closing Transmission Control Protocol (TCP). Checking the last state, last event, and last `NOTIFICATION` on **both** ends points straight to the layer that rejected the session.

<details class="deeper"><summary>Going deeper: BGP NOTIFICATION error codes (RFC 4271 §4.5)</summary>

Every `NOTIFICATION` carries a 1-byte Error Code and 1-byte Subcode:

| Code | Name | What layer rejected the session |
|---|---|---|
| `1` | Message Header Error | Malformed framing, length, or message type |
| `2` | `OPEN` Message Error | Handshake parameter rejected during `OpenSent` |
| `3` | `UPDATE` Message Error | Malformed path attribute or prefix encoding |
| `4` | Hold Timer Expired | No `KEEPALIVE` or `UPDATE` arrived before Hold Time |
| `5` | Finite State Machine Error | Unexpected message for the current FSM state |
| `6` | Cease (RFC 4486) | Operational or policy teardown (admin shut, connection collision, resource limits) |

</details>

### Baseline check

Start with a quick overview of all BGP sessions across AS 65001:

```on:edge1
show network-instance default protocols bgp neighbor
```

```on:edge2
show bgp ipv4 unicast summary
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp summary
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```show
title: Diagnostic flow on edge1–partner1
text: Live mode captures real BGP control traffic crossing edge1–partner1 while you investigate Ticket 1.
live: {link: "edge1:e1-2", filter: "tcp port 179", match: "OPEN|NOTIFICATION|KEEPALIVE", label: "BGP", color: "#c92a2a"}
simulate:
  - {from: edge1, to: partner1, label: "Inspect OPEN / NOTIFICATION", at: 0, color: "#1c7ed6"}
  - {from: partner1, to: edge1, label: "Compare peer state on both sides", at: 1.0, color: "#c92a2a"}
```

**Ticket 1 symptom:** Partner 1 (`10.0.2.1`, AS 65100) reports that its eBGP session with `edge1` never stays `Established`, and `198.51.100.0/24` is absent from `edge1`'s route table.

**Predict:** When an eBGP session fails before reaching `Established`, which stage of the six-step pipeline will show the failure first — and why should you inspect both `edge1` and `partner1` instead of only one side?

Before editing anything, inspect peer state on both `edge1` and `partner1` (or open **Capture** on `edge1–partner1` with the **BGP** preset to read the wire-level `NOTIFICATION`) and form a hypothesis:

```on:edge1
info from state network-instance default protocols bgp neighbor 10.0.2.1
```

```on:partner1
show bgp neighbors 10.0.2.0
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast neighbors 10.0.2.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp neighbor 10.0.2.0
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

**Task 1.** Diagnose the cause of the `edge1–partner1` session failure, apply the fix on the affected AS 65001 router, and confirm that `edge1` reaches `established` with `10.0.2.1` and installs `198.51.100.0/24` in its Internet Protocol version 4 (IPv4) route table.

Verify after your fix:

```on:edge1
show network-instance default protocols bgp neighbor
show network-instance default route-table ipv4-unicast prefix 198.51.100.0/24
```

### Debrief

Explain to yourself what you observed: which FSM state did the session reach before failing, which `NOTIFICATION` error code and subcode closed TCP, and how did fixing the root cause allow the session to move through `OpenConfirm` to `Established`?

## Part 2 — Ticket 2 (`edge1–partner3`)

### Where to look

If a session reaches `Established`, begins exchanging `UPDATE` messages, and then immediately drops — sitting idle for a timer window before retrying — you already know Internet Protocol (IP), TCP, and `OPEN` negotiation succeeded. Look instead at **Cease `NOTIFICATION` subcodes** (RFC 4486) and per-Address Family Identifier / Subsequent Address Family Identifier (AFI/SAFI) neighbor state counters (`received-routes`, `active-routes`, state flags, and timers).

```show
title: Diagnostic flow on edge1–partner3
text: Live mode captures BGP traffic on edge1–partner3 so you can watch session teardown and recovery during Ticket 2.
live: {link: "edge1:e1-3", filter: "tcp port 179", match: "OPEN|UPDATE|NOTIFICATION", label: "BGP", color: "#c92a2a"}
simulate:
  - {from: partner3, to: edge1, label: "UPDATE (4 x /26 prefixes)", at: 0, color: "#1c7ed6"}
  - {from: edge1, to: partner3, label: "Inspect teardown reason", at: 1.0, color: "#c92a2a"}
```

**Ticket 2 symptom:** Partner 3 (`10.0.4.1`, AS 65300) is legitimately advertising four `/26` prefixes (`203.0.113.0/26`, `.64/26`, `.128/26`, `.192/26`). On `edge1`, the session with `10.0.4.1` drops repeatedly and none of Partner 3's prefixes remain installed.

**Predict:** Since the `edge1–partner3` session reaches `Established` and drops only after `UPDATE` messages arrive, which `NOTIFICATION` error code family (Open, Update, Hold Timer, or Cease) do you expect to see recorded on `partner3`?

Inspect both ends of the session before forming a hypothesis:

```on:edge1
info from state network-instance default protocols bgp neighbor 10.0.4.1
info network-instance default protocols bgp group partner3
```

```on:partner3
show bgp neighbors 10.0.4.0
```

**Task 2.** Identify why `edge1` is tearing down the `partner3` session, fix the configuration on AS 65001 (allow comfortable headroom above Partner 3's four `/26` prefixes), and confirm that `edge1` stays `established` with `10.0.4.1` and installs all **4** active routes.

Verify after your fix:

```on:edge1
show network-instance default protocols bgp neighbor
info from state network-instance default protocols bgp neighbor 10.0.4.1 afi-safi ipv4-unicast
```

### Debrief

Explain to yourself what you observed: why did the session establish first and fail only *after* `UPDATE` processing began, which state flag and `NOTIFICATION` subcode revealed the trigger, and why did the session stay down instead of retrying right away?

## Part 3 — Ticket 3 (`edge2 → edge1` route installation)

### Where to look

An `Established` session with routes sitting in `Adj-RIB-In` (Adjacent RIB In) still does not guarantee a route enters `Loc-RIB` (Local RIB) or the Forwarding Information Base (FIB). Whenever a prefix shows up in `show ... bgp routes` without `<Best,Valid,Used>` (SR Linux) or `*>` (FRR), read the `detail` output: BGP tells you directly **why** Phase 2 rejected the path (`Invalid Reason` on SR Linux; `(inaccessible)` or missing `*` on FRR).

```mermaid
flowchart TD
  A["edge2 advertises 192.168.2.0/24 (iBGP)"] --> B["edge1 Adj-RIB-In"]
  B --> C{"Phase 2 validity check<br/>(resolvability, loop check)"}
  C -->|pass| D["Loc-RIB -> FIB"]
  C -->|fail| E["Held in BGP table<br/>(not Best / not Used)"]
```

**Ticket 3 symptom:** `edge2` receives `192.168.2.0/24` and `198.51.200.0/24` from Partner 2 and installs both in its RIB. The loopback iBGP session `edge1–edge2` is `Established`, yet `edge1` does **not** install either prefix in its IPv4 route table.

**Predict:** When you inspect `192.168.2.0/24` on `edge1`, will it be missing from `Adj-RIB-In` altogether, or present in `Adj-RIB-In` and rejected during Phase 2?

Inspect the prefix on both `edge2` and `edge1` before changing anything:

```on:edge2
show bgp ipv4 unicast 192.168.2.0/24
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 192.168.2.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route protocol bgp 192.168.2.0/24 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:edge1
show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24 detail
show network-instance default route-table ipv4-unicast summary
```

**Task 3.** Determine why `edge1` rejects Partner 2's prefixes learned from `edge2`, apply the standard AS 65001 fix without leaking external partner `/31` subnets into IS-IS, and verify that `edge1` installs both `192.168.2.0/24` and `198.51.200.0/24`.

Verify after your fix:

```on:edge1
show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24 detail
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

### Debrief

Explain to yourself what you observed: why was the route present in `edge1`'s BGP table yet missing from its IPv4 route table, and which RFC 4271 Phase 2 condition flipped from false to true after your fix?

## Part 4 — Ticket 4 (end-to-end reachability `h1 ↔ h2`)

### Where to look

A working forward route gets a packet to the destination, never back home. When pings still time out after Ticket 3, walk the **return path** hop by hop from the destination back to the source (`partner2` → `edge2` → `edge1`), inspecting `Adj-RIB-Out` (`advertised-routes`) and `Adj-RIB-In` at each border.

```show
title: End-to-end forwarding check between h1 and h2
text: Once Tickets 3 and 4 are resolved, ICMP echo and reply packets traverse h1 → edge1 → edge2 → partner2 → h2.
simulate:
  - {path: [h1, edge1, edge2, partner2, h2], label: "ICMP echo (192.168.1.10 → .2.10)", color: "#e8590c", every: 3}
  - {path: [h2, partner2, edge2, edge1, h1], label: "echo reply", color: "#c2255c", every: 3, at: 1.5}
```

**Ticket 4 symptom:** `h1` (`192.168.1.10`) still cannot ping `h2` (`192.168.2.10`).

**Predict:** Both `edge1` and `edge2` now know how to reach `192.168.2.0/24`, yet `h1`'s pings still time out. Which router's RIB and which table (`Adj-RIB-In`, `Loc-RIB`, or `Adj-RIB-Out`) will show where the return path breaks?

Trace `192.168.1.0/24` across `edge1`, `edge2`, and `partner2`:

```on:edge2
show bgp ipv4 unicast 192.168.1.0/24
show bgp ipv4 unicast neighbors 10.0.3.1 advertised-routes
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast neighbors 10.0.3.1 advertised-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route advertising-protocol bgp 10.0.3.1
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:partner2
show bgp ipv4 unicast
```

**Task 4.** Find where `192.168.1.0/24` stops propagating toward AS 65200, fix the configuration on AS 65001, and verify that `partner2` installs `192.168.1.0/24` and `h1` reaches `h2` with `0% packet loss`.

Verify with **Traceroute h1 → h2** and **Steady ping h1 → h2 (30 s)** in the **Tests** panel, or run Internet Control Message Protocol (ICMP) checks directly from `h1`:

```bash on:h1
ping -c3 -W1 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
```

### Debrief

Explain to yourself what you observed: at which table boundary (`Adj-RIB-In`, `Loc-RIB`, or `Adj-RIB-Out`) did `192.168.1.0/24` disappear, why did the existing config fail silently without dropping the eBGP session, and how did checking both forward and return paths close the outage?

## Implementation notes

- **Diagnostic symmetry across SR Linux 25.10 and FRR 10.4:** On SR Linux, `info from state network-instance default protocols bgp neighbor <ip>` exposes `last-state`, `last-event`, `received-messages`, `sent-messages`, and per-AFI/SAFI route counters in one view, while `show ... bgp routes ipv4 prefix <pfx> detail` prints an explicit `Invalid Reason` string. On FRR, `show bgp ipv4 unicast neighbors <ip>` prints the decoded `Last reset` reason (including received/sent `NOTIFICATION` codes and subcodes), and `show bgp ipv4 unicast <pfx>` flags invalid paths inline.
- **Policy re-evaluation without session flaps:** Both SR Linux 25.10 and FRR 10.4 re-evaluate outbound and inbound policies dynamically on commit (using Route Refresh or local Adj-RIB-In retention) without resetting established TCP sessions — unlike session-level parameters in `OPEN`, which always require a fresh handshake.
- **Containerlab Next-Hop Tracking (NHT) hygiene on FRR:** Just like earlier FRR labs in this module, `no ip nht resolve-via-default` is configured on all FRR routers so Docker's management `0.0.0.0/0` route on `eth0` never masks real BGP resolvability failures.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-troubleshooting
```

## Further consideration

1. **Automated triage at scale:** In this lab you logged into `edge1` and `edge2` by hand to compare `last-event`, `Invalid Reason`, and `advertised-routes`. How do large networks use **BGP Monitoring Protocol (BMP, RFC 7854)** (`inet-bmp-monitoring`) and streaming gRPC Network Management Interface (gNMI) telemetry to detect session teardowns, sudden prefix-count drops, and silent policy rejections across hundreds of routers in seconds?
2. **Preventing maintenance-window regressions:** All four tickets started right after a human config push. Which automated continuous integration and delivery pre-deployment checks (Batfish / containerlab digital twins, BGP session schema validation, automated Internet Routing Registry (IRR) / Resource Public Key Infrastructure (RPKI) prefix-list generation, and canary rollout) would have caught each class of fault *before* touching production?
3. **Protective guardrails vs availability:** Border guardrails protect router memory and global routing stability when a partner misbehaves, yet overly strict thresholds can disrupt legitimate growth. How do operators calibrate automated session guardrails, alerting thresholds, and recovery timers using PeeringDB and IRR telemetry?
4. **Control-plane vs data-plane faults:** Every ticket here broke either BGP session establishment or route propagation/validity. How does your troubleshooting checklist change when every router's BGP RIB and FIB look 100% healthy, yet `h1` still cannot ping `h2` (Maximum Transmission Unit (MTU) black holes, Unicast Reverse Path Forwarding (uRPF), Access Control Lists (ACLs), asymmetric Equal-Cost Multi-Path (ECMP) drops)?

## Reference

- [RFC 4271 §4.5 & §6](https://www.rfc-editor.org/rfc/rfc4271#section-4.5): BGP `NOTIFICATION` message format and error handling
- [RFC 4271 §9.1–§9.2](https://www.rfc-editor.org/rfc/rfc4271#section-9.1): BGP Decision Process, resolvability, and route dissemination
- [RFC 4486](https://www.rfc-editor.org/rfc/rfc4486): Subcodes for BGP Cease Notification Message
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212): Default External BGP Route Propagation Behavior without Policies
- [Nokia SR Linux 25.10 BGP Operational State Reference](https://documentation.nokia.com/srlinux/): BGP neighbor state, route detail, and operational diagnostics
- [FRRouting 10.4 BGP Troubleshooting Reference](https://docs.frrouting.org/en/latest/bgp.html): Neighbor reset reasons, `advertised-routes`, and routing policy diagnostics
- [RFC 4271 §9.1.2–9.1.2.1](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2): Phase 2 route selection, AS loop check and next-hop resolvability
