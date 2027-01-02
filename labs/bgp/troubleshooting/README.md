# BGP troubleshooting

## Introduction

**BGP in brief.** The Border Gateway Protocol (BGP) is the protocol separately run networks use to
tell each other which addresses they can reach. Each network is an Autonomous System (AS), and each
applies its own policy to the routes it hears. The BGP basics lesson, `bgp-primer`, and the first
lab, `bgp-ebgp-fundamentals-fsm-session`, tell its story. Internet Service Providers run BGP at their
borders, and so does any network with its own routing policy and more than one provider: that is
when a network needs its own AS (Request for Comments (RFC) 1930 §4, §5).

**The problem: one symptom, many layers.** A route crosses several layers before a packet can follow
it. The session rides on the Transmission Control Protocol (TCP), the two routers agree on its
parameters in their `OPEN` messages, and then every route passes through import policy, validity
checks, best-path selection and export policy, each with its own table (RFC 4271 §3.2, §9). A
problem at any of these layers often looks the same from far away: a missing route, or traffic that
doesn't arrive. Troubleshooting BGP is mostly about finding the layer where things stop, by reading
what the routers report rather than guessing.

**How BGP tells you why.** BGP has reported its own errors since the first specification in 1989: a
router sent a notification message in response to errors or special conditions (RFC 1105). Today a
router that detects an error sends a `NOTIFICATION`, with an Error Code and an Error Subcode, before
it closes the connection (RFC 4271 §4.5, §6).

**Where this lab fits.** This is the module's last lab. It draws on the earlier labs and readings of
the module together, and it teaches a method: observe the live state, form a hypothesis, then verify
it with one targeted change. The Concepts section lays the method out as six stages, and each ticket
is a chance to walk them.

## Before you start

<!-- only: srl -->
Finish `bgp-convergence-route-flap-damping` first. You should be comfortable reading Border Gateway Protocol (BGP) Finite State Machine (FSM) transitions, `NOTIFICATION` codes and routing policy, on both Nokia SR Linux and FRRouting (FRR). You should also know the three Routing Information Bases (RIBs): `Adj-RIB-In`, `Loc-RIB` and `Adj-RIB-Out`. They hold the routes as received, the routes chosen, and the routes to be sent.
<!-- /only -->
<!-- only: frr -->
Finish `bgp-convergence-route-flap-damping-frr` first. You should be comfortable reading Border Gateway Protocol (BGP) Finite State Machine (FSM) transitions, `NOTIFICATION` codes and routing policy on FRRouting (FRR). You should also know the three Routing Information Bases (RIBs): `Adj-RIB-In`, `Loc-RIB` and `Adj-RIB-Out`. They hold the routes as received, the routes chosen, and the routes to be sent.
<!-- /only -->

The earlier labs of this module cover the rest of what you need: bringing a session up, import and export policy, internal BGP between loopbacks, and the best-path decision. Intermediate System to Intermediate System (IS-IS) carries the internal links here.

## Scenario

<!-- only: srl -->
You are the on-call engineer for **Autonomous System (AS) 65001**, which has two border routers: **edge1** (Nokia SR Linux) and **edge2** (FRR). They are linked by Intermediate System to Intermediate System (IS-IS) Level 2 and a loopback Internal Border Gateway Protocol (iBGP) session. Your network peers over External Border Gateway Protocol (eBGP) with three external partners (all FRR):
<!-- /only -->
<!-- only: frr -->
You are the on-call engineer for **Autonomous System (AS) 65001**, which has two border routers, **edge1** and **edge2**, both FRR. They are linked by Intermediate System to Intermediate System (IS-IS) Level 2 and a loopback Internal Border Gateway Protocol (iBGP) session. Your network peers over External Border Gateway Protocol (eBGP) with three external partners (all FRR):
<!-- /only -->

- **partner1 (`AS 65100`)** on `edge1`, announcing `198.51.100.0/24`
- **partner2 (`AS 65200`)** on `edge2`, announcing `192.168.2.0/24` (`h2`) and `198.51.200.0/24`
- **partner3 (`AS 65300`)** on `edge1`, announcing four `/26` service prefixes (`203.0.113.0/26`, `.64/26`, `.128/26`, `.192/26`)

After a maintenance window on `edge1` and `edge2`, four incident tickets opened at once. **All three external partners (`partner1`, `partner2`, `partner3`) and both hosts (`h1`, `h2`) are configured correctly: do not change them.** Every fault lives inside **AS 65001** (`edge1` or `edge2`).

Use structured BGP triage to isolate and fix all four faults: session state, `NOTIFICATION` diagnostics, RIB inspection, and packet captures.

| Node | Platform | Role / AS | Loopback | Interfaces |
|------|----------|-----------|----------|------------|
<!-- only: srl -->
| edge1 | SR Linux | West border, AS 65001 | 10.255.0.1/32 | `e1-1` 10.0.1.0/31 → edge2, `e1-2` 10.0.2.0/31 → partner1, `e1-3` 10.0.4.0/31 → partner3, `e1-4` 192.168.1.1/24 → h1 |
<!-- /only -->
<!-- only: frr -->
| edge1 | FRR | West border, AS 65001 | 10.255.0.1/32 | `eth1` 10.0.1.0/31 → edge2, `eth2` 10.0.2.0/31 → partner1, `eth3` 10.0.4.0/31 → partner3, `eth4` 192.168.1.1/24 → h1 |
<!-- /only -->
| edge2 | FRR | East border, AS 65001 | 10.255.0.2/32 | `eth1` 10.0.1.1/31 → edge1, `eth2` 10.0.3.0/31 → partner2 |
| partner1 | FRR | Partner 1, AS 65100 | 10.255.0.3/32 | `eth1` 10.0.2.1/31 → edge1 (originates `198.51.100.0/24`) |
| partner2 | FRR | Partner 2, AS 65200 | 10.255.0.4/32 | `eth1` 10.0.3.1/31 → edge2, `eth2` 192.168.2.1/24 → h2 (originates `192.168.2.0/24`, `198.51.200.0/24`) |
| partner3 | FRR | Partner 3, AS 65300 | 10.255.0.5/32 | `eth1` 10.0.4.1/31 → edge1 (originates `203.0.113.0/26`–`.192/26`) |
| h1 | Host | AS 65001 host | — | `eth1` 192.168.1.10/24 → edge1 (gw 192.168.1.1) |
| h2 | Host | Partner 2 host | — | `eth1` 192.168.2.10/24 → partner2 (gw 192.168.2.1) |

<!-- only: srl -->
Connect with `labctl connect bgp-troubleshooting edge1`, or click any node in the topology.
<!-- /only -->
<!-- only: frr -->
Connect with `labctl connect bgp-troubleshooting-frr edge1`, or click any node in the topology.
<!-- /only -->

## Concepts for this lab

### Observe first, then change

BGP failures look mysterious only when you jump straight to reading router configurations. People reading a config tend to see what they *intended* to type, not what the router is actually running. Effective troubleshooting follows a three-step loop: **observe live state, form a hypothesis, then verify with a targeted change**.

BGP handles every session and route in a fixed, deterministic pipeline of six stages. Walk it from the bottom up, and stop at the first stage that fails. Part 1 draws it as a flowchart.

### The six stages

1. **Internet Protocol (IP) and Transmission Control Protocol (TCP) reachability.** Before BGP exchanges a single byte, both peers must route to each other's peering addresses. Then they must complete a TCP three-way handshake on port `179`.

   A session stuck in `Connect` or `Active` (Request for Comments (RFC) 4271 §8) points to a transport-layer failure. Typical causes are unreachable peer addresses, a mismatched source interface, a Time to Live (TTL) limit, or a port-179 filter.
2. **The FSM, `OPEN` and `NOTIFICATION`.** Once TCP connects, the session moves through `OpenSent` to `OpenConfirm`. The peers exchange `OPEN` messages and check every handshake parameter: version, timers, BGP Identifier, and capabilities.

   A speaker that rejects a handshake, or tears down an established session, sends a **`NOTIFICATION`** message (RFC 4271 §4.5) before closing TCP. It carries a 1-byte Error Code and a 1-byte Subcode; the fold in Part 1 lists the codes.

   Always inspect **both** ends of a broken session. The peer that started the teardown records the local policy or validation rule that fired. The other peer records the exact `NOTIFICATION` code it received on the wire.
3. **`Adj-RIB-In` and import policy.** Every BGP speaker keeps received, active and advertised routes in three separate RIBs (RFC 4271 §3.2). Incoming `UPDATE`s land first in `Adj-RIB-In`. On External BGP (eBGP), **RFC 8212** blocks every received prefix from entering `Loc-RIB` unless an explicit import policy accepts it.

<!-- only: srl -->
   Compare `received-routes` with `active-routes`. That tells you at once whether a prefix never arrived on the wire, or arrived and was filtered at ingress.
<!-- /only -->
<!-- only: frr -->
   Compare what a peer advertised (its `advertised-routes`) with what you accepted (`show bgp ipv4 unicast neighbors <ip> routes`). That tells you at once whether a prefix never arrived on the wire, or arrived and was filtered at ingress.
<!-- /only -->
4. **Phase 2 validity, best path, and `Loc-RIB`.** Passing import policy doesn't automatically install a route. Before a candidate enters best-path selection (Phase 2 of the RFC's decision process), RFC 4271 requires a loop-free `AS_PATH` (§9.1.2) and a `NEXT_HOP` that resolves in the local routing table (§9.1.2.1).

<!-- only: srl -->
   Routes that fail Phase 2 stay visible in the BGP table, but without the active flags: `<Best,Valid,Used>` on SR Linux, `*>` on FRR. The detailed route output prints the exact reason the path was disqualified.
<!-- /only -->
<!-- only: frr -->
   Routes that fail Phase 2 stay visible in the BGP table, but without the `*>` (valid, best) flags. The per-prefix output marks the path that was disqualified, and why.
<!-- /only -->
5. **`Adj-RIB-Out` and export policy.** A valid, best route in `Loc-RIB` still won't leave the router unless two things allow it. The outbound policy for that neighbor must permit it (RFC 8212 on eBGP), and iBGP split horizon (RFC 4271 §9.2) must allow it.

   When a downstream router is missing a prefix, compare `advertised-routes` on the sender with `received-routes` on the receiver. That pinpoints the table boundary where the route stopped.
6. **The Forwarding Information Base (FIB) and the return path.** End-to-end connectivity needs valid FIB entries in **both** directions. A packet that reaches its destination still times out if any router on the return path lacks a route back to the source subnet.

<!-- only: srl -->
### Reading the same state on two platforms
<!-- /only -->
<!-- only: frr -->
### Reading the state on FRR
<!-- /only -->

<!-- only: srl -->
This network mixes SR Linux and FRR, so learn to read the same RFC 4271 state in both dialects:
<!-- /only -->
<!-- only: frr -->
FRR reports the same RFC 4271 state in a few commands:
<!-- /only -->

<!-- only: srl -->
| Platform | Command | What it shows |
|---|---|---|
| SR Linux | `info from state ... bgp neighbor` | `last-state`, `last-event`, message counters, and `[Rx/Active/Tx]` prefix counts |
| SR Linux | route `detail` | `Invalid Reason` |
| FRR | `show bgp ipv4 unicast neighbors` | decoded `Last reset` reasons |
| FRR | `show bgp ipv4 unicast <prefix>` | invalid paths, flagged inline |
<!-- /only -->
<!-- only: frr -->
| Command | What it shows |
|---|---|
| `show bgp ipv4 unicast summary` | every session's state and prefix count |
| `show bgp neighbors <ip>` | the decoded `Last reset` reason, with the `NOTIFICATION` code and subcode sent or received |
| `show bgp ipv4 unicast <prefix>` | invalid paths, flagged inline |
<!-- /only -->

When the Command-Line Interface (CLI) state is ambiguous, a packet capture on TCP port `179` is the ground truth. It shows the exact `OPEN`, `UPDATE`, and `NOTIFICATION` bytes crossing the wire.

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

When a router rejects a handshake, or closes a session that was `Established` because of an error or an operator action, it sends a **`NOTIFICATION`** message before closing TCP (RFC 4271 §4.5 and RFC 4486). It carries an Error Code and a Subcode. Check the last state, last event, and last `NOTIFICATION` on **both** ends: together they point straight to the layer that rejected the session.

<details class="deeper"><summary>Going deeper: BGP NOTIFICATION error codes (RFC 4271 §4.5)</summary>

Every `NOTIFICATION` carries a 1-byte Error Code and 1-byte Subcode:

| Code | Name | What layer rejected the session |
|---|---|---|
| `1` | Message Header Error | Malformed framing, length, or message type |
| `2` | `OPEN` Message Error | Handshake parameter rejected during `OpenSent` |
| `3` | `UPDATE` Message Error | Malformed path attribute or prefix encoding |
| `4` | Hold Timer Expired | No `KEEPALIVE` or `UPDATE` arrived before Hold Time |
| `5` | Finite State Machine Error | Unexpected message for the current FSM state |
| `6` | Cease (RFC 4486) | Operational or policy teardown (admin shut, connection collision, and other operational causes) |

</details>

<!-- only: srl -->
Here is what all six stages look like when nothing is wrong, read on a healthy two-router lab rather than this network. Knowing the healthy answer at each stage is what makes the first wrong one stand out.

```show
title: "The six stages on a healthy session"
text: Method only. A working session in bgp-ebgp-fundamentals-import-rfc8212 after its tasks, read bottom to top.
simplifies: Two SR Linux routers, r1 (AS 65001) and r2 (AS 65002), each with one LAN; one reading per stage and side.
scene:
  type: lanes
  from: "bgp-ebgp-fundamentals-import-rfc8212, VM run after the tasks, r1 and r2 state"
  lanes: [{r1: "r1 (AS 65001)"}, {r2: "r2 (AS 65002)"}]
  slots: [{s1: "1 IP / TCP"}, {s2: "2 FSM"}, {s3: "3 import"}, {s4: "4 Loc-RIB"}, {s5: "5 export"}, {s6: "6 FIB"}]
simulate:
  - caption: "Stage 1: each router pings the other's peering address from the default network instance. Three replies each way: IP works, so TCP to port 179 can."
    pins: {now: s1}
    mark: {r1.s1: {text: "ping 10.0.12.1: 0% loss", tone: ok}, r2.s1: {text: "ping 10.0.12.0: 0% loss", tone: ok}}
  - caption: "Stage 2: the neighbor summary on each side says established. Had it closed, the neighbor's state would hold the last NOTIFICATION's code and subcode on both ends."
    pins: {now: s2}
    mark: {r1.s2: {text: established, tone: ok}, r2.s2: {text: established, tone: ok}}
  - caption: "Stage 3: the afi-safi counters compare what arrived with what was accepted. Each side received 2 routes and has 2 active, 0 rejected: the import policy lets them in."
    pins: {now: s3}
    mark: {r1.s3: {text: "received 2, active 2", tone: ok}, r2.s3: {text: "received 2, active 2", tone: ok}}
  - caption: "Stage 4: the BGP route summary marks each peer's LAN u*>: used, valid and best. The detail view's Invalid Reason reads None."
    pins: {now: s4}
    mark: {r1.s4: {text: "192.168.2.0/24 u*>", tone: ok}, r2.s4: {text: "192.168.1.0/24 u*>", tone: ok}}
  - caption: "Stage 5: what each side sends. r1's advertised-routes lists 2 routes, its loopback and LAN, and r2's sent-routes counter says 2 as well."
    pins: {now: s5}
    mark: {r1.s5: {text: "advertised 2 routes", tone: ok}, r2.s5: {text: "sent-routes 2", tone: ok}}
  - caption: "Stage 6: each route table holds the other's LAN as an active bgp route, so the return path exists too. A ping from h1 to h2 got 3 replies out of 3."
    pins: {now: s6}
    mark: {r1.s6: {text: "192.168.2.0/24 in FIB", tone: ok}, r2.s6: {text: "192.168.1.0/24 in FIB", tone: ok}}
```

<!-- /only -->
### Baseline check

Start with a quick overview of all BGP sessions across AS 65001:

<!-- only: srl -->
```on:edge1
show network-instance default protocols bgp neighbor
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
show bgp ipv4 unicast summary
```
<!-- /only -->

```on:edge2
show bgp ipv4 unicast summary
```

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show ip bgp summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-bgp-summary.html
sros:
  cmd: show router bgp summary all
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-s-commands-stee-4.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-bgp-summary.html
sros:
  cmd: show router bgp summary
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-s-commands-stee-4.html
```
<!-- /only -->

<!-- only: srl -->
```show
title: Diagnostic flow on edge1–partner1
text: Live mode captures real BGP control traffic crossing edge1–partner1 while you investigate Ticket 1.
live: {link: "edge1:e1-2", filter: "tcp port 179", match: "OPEN|NOTIFICATION|KEEPALIVE", label: "BGP", color: "#c92a2a"}
simulate:
  - {from: edge1, to: partner1, label: "Inspect OPEN / NOTIFICATION", at: 0, color: "#1c7ed6"}
  - {from: partner1, to: edge1, label: "Compare peer state on both sides", at: 1.0, color: "#c92a2a"}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Diagnostic flow on edge1–partner1
text: Live mode captures real BGP control traffic crossing edge1–partner1 while you investigate Ticket 1.
live: {link: "edge1:eth2", filter: "tcp port 179", match: "OPEN|NOTIFICATION|KEEPALIVE", label: "BGP", color: "#c92a2a"}
simulate:
  - {from: edge1, to: partner1, label: "Inspect OPEN / NOTIFICATION", at: 0, color: "#1c7ed6"}
  - {from: partner1, to: edge1, label: "Compare peer state on both sides", at: 1.0, color: "#c92a2a"}
```
<!-- /only -->

**Ticket 1 symptom:** Partner 1 (`10.0.2.1`, AS 65100) reports that its eBGP session with `edge1` never stays `Established`, and `198.51.100.0/24` is absent from `edge1`'s route table.

**Predict:** When an eBGP session fails before reaching `Established`, which stage of the six-step pipeline will show the failure first — and why should you inspect both `edge1` and `partner1` instead of only one side?

Before editing anything, inspect the peer state on both `edge1` and `partner1`, and form a hypothesis. You can also open **Capture** on `edge1–partner1` with the **BGP** preset, to read the `NOTIFICATION` on the wire:

<!-- only: srl -->
```on:edge1
info from state network-instance default protocols bgp neighbor 10.0.2.1
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
show bgp neighbors 10.0.2.1
```
<!-- /only -->

```on:partner1
show bgp neighbors 10.0.2.0
```

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show ip bgp ipv4 unicast neighbors 10.0.2.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp neighbor 10.0.2.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-bgp-neighbor.html
sros:
  cmd: show router bgp neighbor 10.0.2.0
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.2.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp neighbor 10.0.2.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-bgp-neighbor.html
sros:
  cmd: show router bgp neighbor 10.0.2.0
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```
<!-- /only -->

<!-- only: srl -->
**Task 1.** Diagnose the cause of the `edge1–partner1` session failure, apply the fix on the affected AS 65001 router, and confirm that `edge1` reaches `established` with `10.0.2.1` and installs `198.51.100.0/24` in its Internet Protocol version 4 (IPv4) route table.
<!-- /only -->
<!-- only: frr -->
**Task 1.** Diagnose the cause of the `edge1–partner1` session failure, apply the fix on the affected AS 65001 router, and confirm that `edge1` reaches `Established` with `10.0.2.1` and installs `198.51.100.0/24` in its Internet Protocol version 4 (IPv4) route table.
<!-- /only -->

Verify after your fix:

<!-- only: srl -->
```on:edge1
show network-instance default protocols bgp neighbor
show network-instance default route-table ipv4-unicast prefix 198.51.100.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
show bgp ipv4 unicast summary
show ip route 198.51.100.0/24
```
<!-- /only -->

### Debrief

Explain to yourself what you observed: which FSM state did the session reach before failing, which `NOTIFICATION` error code and subcode closed TCP, and how did fixing the root cause allow the session to move through `OpenConfirm` to `Established`?

## Part 2 — Ticket 2 (`edge1–partner3`)

### Where to look

Suppose a session reaches `Established`, begins exchanging `UPDATE` messages, and then drops at once, sitting idle for a timer window before it retries. Then you already know that IP, TCP and `OPEN` negotiation succeeded. Read the `NOTIFICATION` the router logged: its error code and subcode (RFC 4271 §4.5, RFC 4486), which side sent it, and what the peer sent just before.

<!-- only: srl -->
```show
title: Diagnostic flow on edge1–partner3
text: Live mode captures BGP traffic on edge1–partner3 so you can watch session teardown and recovery during Ticket 2.
live: {link: "edge1:e1-3", filter: "tcp port 179", match: "OPEN|UPDATE|NOTIFICATION", label: "BGP", color: "#c92a2a"}
simulate:
  - {from: partner3, to: edge1, label: "UPDATE (4 x /26 prefixes)", at: 0, color: "#1c7ed6"}
  - {from: edge1, to: partner3, label: "Inspect teardown reason", at: 1.0, color: "#c92a2a"}
```

Here is where SR Linux keeps that record, shown on a healthy lab rather than this ticket: in `bgp-ebgp-fundamentals-timers-liveness` we silenced `r2` until `r1`'s hold timer ran out, then read both ends.

```show
title: "Where a router writes down why a session closed"
text: Method only. A hold-timer failure we caused in another lab, read on both ends; not this ticket's fault.
simplifies: About a dozen of the neighbor's state lines; capabilities, timers and the per-family counters are cut.
scene: {type: terminal, host: "r1, then r2 (SR Linux 25.10.1)", prompt: "A:#", from: "bgp-ebgp-fundamentals-timers-liveness, VM run: r2 silenced after Task 1, state on r1 and r2"}
simulate:
  - caption: "Start with the state lines at the top. session-state is where the session is now; last-state and last-event say what happened just before: it left Established because a timer ran out (holdTime). last-established says when."
    run:
      cmd: info from state network-instance default protocols bgp neighbor 10.0.12.1
      out: |
        session-state connect
        last-state idle
        last-event holdTime
        last-established "2026-12-21T23:18:25.400Z (11 seconds ago)"
        established-transitions 2
      hl: {"last-event holdTime": warn, "established-transitions 2": info}
  - caption: "Further down, sent-messages and received-messages each keep the last NOTIFICATION: when, the error code and the subcode. Here r1 sent one. It was r1 that gave up, with Hold Timer Error, subcode Unspecific (code 4, subcode 0)."
    run:
      cmd: ""
      out: |
        sent-messages {
            last-notification-time "2026-12-21T23:18:25.400Z (11 seconds ago)"
            last-notification-error-code "Hold Timer Error"
            last-notification-error-subcode Unspecific
            total-notifications 2
        }
      hl: {"last-notification-error-code \"Hold Timer Error\"": bad}
  - caption: "Now the other end. r2 left Established on an error, and it sent no NOTIFICATION at all. A peer may never receive the NOTIFICATION that closed its session, which is why you read both ends before you form a hypothesis."
    run:
      cmd: info from state network-instance default protocols bgp neighbor 10.0.12.0
      out: |
        session-state connect
        last-state idle
        last-event error
        sent-messages {
            total-notifications 0
        }
      hl: {"last-event error": warn, "total-notifications 0": info}
```
<!-- /only -->
<!-- only: frr -->
```show
title: Diagnostic flow on edge1–partner3
text: Live mode captures BGP traffic on edge1–partner3 so you can watch session teardown and recovery during Ticket 2.
live: {link: "edge1:eth3", filter: "tcp port 179", match: "OPEN|UPDATE|NOTIFICATION", label: "BGP", color: "#c92a2a"}
simulate:
  - {from: partner3, to: edge1, label: "UPDATE (4 x /26 prefixes)", at: 0, color: "#1c7ed6"}
  - {from: edge1, to: partner3, label: "Inspect teardown reason", at: 1.0, color: "#c92a2a"}
```
<!-- /only -->

**Ticket 2 symptom:** Partner 3 (`10.0.4.1`, AS 65300) is legitimately advertising four `/26` prefixes (`203.0.113.0/26`, `.64/26`, `.128/26`, `.192/26`). On `edge1`, the session with `10.0.4.1` drops repeatedly and none of Partner 3's prefixes remain installed.

**Predict:** The `edge1–partner3` session reaches `Established`, and drops only after `UPDATE` messages arrive. Which `NOTIFICATION` error code family do you expect `partner3` to record: Open, Update, Hold Timer, or Cease?

Inspect both ends of the session before forming a hypothesis:

<!-- only: srl -->
```on:edge1
info from state network-instance default protocols bgp neighbor 10.0.4.1
info network-instance default protocols bgp group partner3
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
show bgp neighbors 10.0.4.1
show running-config bgpd
```
<!-- /only -->

```on:partner3
show bgp neighbors 10.0.4.0
```

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show ip bgp ipv4 unicast neighbors 10.0.4.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp neighbor 10.0.4.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-bgp-neighbor.html
sros:
  cmd: show router bgp neighbor 10.0.4.0
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.4.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp neighbor 10.0.4.0
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-bgp-neighbor.html
sros:
  cmd: show router bgp neighbor 10.0.4.0
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```
<!-- /only -->

<!-- only: srl -->
**Task 2.** Identify why `edge1` is tearing down the `partner3` session, fix the configuration on AS 65001, and confirm that `edge1` stays `established` with `10.0.4.1` and installs all **4** active routes.
<!-- /only -->
<!-- only: frr -->
**Task 2.** Identify why `edge1` is tearing down the `partner3` session, fix the configuration on AS 65001, and confirm that `edge1` stays `Established` with `10.0.4.1` and accepts all **4** prefixes.
<!-- /only -->

Verify after your fix:

<!-- only: srl -->
```on:edge1
show network-instance default protocols bgp neighbor
info from state network-instance default protocols bgp neighbor 10.0.4.1 afi-safi ipv4-unicast
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
show bgp ipv4 unicast summary
show bgp ipv4 unicast neighbors 10.0.4.1 routes
```
<!-- /only -->

### Debrief

Explain to yourself what you observed: why did the session establish first and fail only *after* `UPDATE` processing began, which state flag and `NOTIFICATION` subcode revealed the trigger, and why did the session stay down instead of retrying right away?

## Part 3 — Ticket 3 (`edge2 → edge1` route installation)

### Where to look

<!-- only: srl -->
An `Established` session with routes sitting in `Adj-RIB-In` (Adjacent RIB In) still doesn't guarantee that a route enters `Loc-RIB` (Local RIB) or the FIB. Whenever a prefix shows up in `show ... bgp routes` without `<Best,Valid,Used>` (SR Linux) or `*>` (FRR), read the `detail` output. BGP tells you directly **why** Phase 2 rejected the path: `Invalid Reason` on SR Linux, and the flags next to the next hop on FRR.
<!-- /only -->
<!-- only: frr -->
An `Established` session with routes sitting in `Adj-RIB-In` (Adjacent RIB In) still doesn't guarantee that a route enters `Loc-RIB` (Local RIB) or the FIB. Whenever a prefix shows up in `show bgp ipv4 unicast` without `*>`, read the per-prefix output. BGP tells you directly **why** Phase 2 rejected the path, next to the next hop and in the path flags.
<!-- /only -->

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

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show bgp ipv4 unicast 192.168.2.0/24
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios-xe/ip-routing/b-ip-routing/m-support-bgp-vpn-evpn-nexthop.html
junos:
  cmd: show route 192.168.2.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp 192.168.2.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route 192.168.2.0/24 detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route.html
sros:
  cmd: show router bgp routes 192.168.2.0/24 detail
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-r-commands.html
```
<!-- /only -->

<!-- only: srl -->
```on:edge1
show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24 detail
show network-instance default route-table ipv4-unicast summary
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
show bgp ipv4 unicast 192.168.2.0/24
show ip route bgp
```
<!-- /only -->

```show
title: One prefix from partner2 to edge1's route table
text: Step through the tables 192.168.2.0/24 should pass through on its way to edge1, and where each one is shown. Simulated.
tables:
  "edge1: 192.168.2.0/24":
    columns: [table, healthy]
    rows:
      - [Adj-RIB-In, "—"]
      - [Loc-RIB, "—"]
      - [FIB, "—"]
simulate:
  - caption: "partner2 (AS 65200) originates its two prefixes and sends them to edge2 over eBGP in an UPDATE. edge2 runs its import policy, picks them as best and installs them; on edge2, show bgp ipv4 unicast 192.168.2.0/24 marks the path best."
    send:
      - path: [partner2, edge2]
        label: UPDATE
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE, ORIGIN: IGP, AS_PATH: "65200", NLRI: [192.168.2.0/24, 198.51.200.0/24]}
  - caption: "edge2 passes its best paths to its iBGP peer edge1 over the session between their loopbacks (10.255.0.2 to 10.255.0.1). The UPDATE crosses the edge1–edge2 link."
    send:
      - path: [edge2, edge1]
        label: iBGP UPDATE
        color: "#2b8a3e"
        pdu: {proto: BGP UPDATE, ORIGIN: IGP, AS_PATH: "65200", NLRI: [192.168.2.0/24, 198.51.200.0/24]}
    tables:
      "edge1: 192.168.2.0/24": {set: [[Adj-RIB-In, "path received from 10.255.0.2"]]}
  - caption: "On edge1 the path first lands in Adj-RIB-In. Import policy, the usability checks of RFC 4271 §9.1.2, and then the tie-breakers decide whether it becomes best and enters Loc-RIB; a path can stop at any of them."
    tables:
      "edge1: 192.168.2.0/24": {set: [[Loc-RIB, "best, valid, used"]]}
  - caption: "The best path is installed in the Forwarding Information Base (FIB), and edge1 can forward to h2's subnet. At the first table where the prefix is missing or not marked best, read the prefix's detail view on edge1 before changing anything."
    tables:
      "edge1: 192.168.2.0/24": {set: [[FIB, "route installed, protocol bgp"]]}
```

**Task 3.** Determine why `edge1` rejects Partner 2's prefixes learned from `edge2`, fix it inside AS 65001 without adding routes to IS-IS, and verify that `edge1` installs both `192.168.2.0/24` and `198.51.200.0/24`.

Verify after your fix:

<!-- only: srl -->
```on:edge1
show network-instance default protocols bgp routes ipv4 prefix 192.168.2.0/24 detail
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```
<!-- /only -->
<!-- only: frr -->
```on:edge1
show bgp ipv4 unicast 192.168.2.0/24
show ip route 192.168.2.0/24
```
<!-- /only -->

### Debrief

Explain to yourself what you observed: why was the route present in `edge1`'s BGP table yet missing from its IPv4 route table, and which RFC 4271 Phase 2 condition flipped from false to true after your fix?

## Part 4 — Ticket 4 (end-to-end reachability `h1 ↔ h2`)

### Where to look

A working forward route gets a packet to its destination. It doesn't bring the reply back home. When pings still time out after Ticket 3, walk the **return path** hop by hop, from the destination back to the source (`partner2` → `edge2` → `edge1`). At each border, inspect `Adj-RIB-Out` (`advertised-routes`) and `Adj-RIB-In`.

```show
title: End-to-end forwarding check between h1 and h2
text: Simulated. Once Tickets 3 and 4 are resolved, Internet Control Message Protocol (ICMP) echo and reply packets cross h1 → edge1 → edge2 → partner2 → h2, and back.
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

<!-- only: srl -->
```vendors
ios-xe:
  cmd: show ip bgp ipv4 unicast neighbors 10.0.3.1 advertised-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route advertising-protocol bgp 10.0.3.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-advertising-protocol.html
sros:
  cmd: show router bgp neighbor 10.0.3.1 advertised-routes
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```
<!-- /only -->
<!-- only: frr -->
```vendors
ios-xe:
  cmd: show ip bgp neighbors 10.0.3.1 advertised-routes
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show route advertising-protocol bgp 10.0.3.1
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-route-advertising-protocol.html
sros:
  cmd: show router bgp neighbor 10.0.3.1 advertised-routes
  doc: https://documentation.nokia.com/sr/24-10/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-n-commands.html
```
<!-- /only -->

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

<!-- only: srl -->
- **Diagnostic symmetry across SR Linux 25.10 and FRR 10.4:** On SR Linux, `info from state network-instance default protocols bgp neighbor <ip>` shows `last-state`, `last-event`, `received-messages`, `sent-messages`, and route counters per Address Family Identifier / Subsequent Address Family Identifier (AFI/SAFI) in one view. `show ... bgp routes ipv4 prefix <pfx> detail` prints an explicit `Invalid Reason` string. On FRR, `show bgp ipv4 unicast neighbors <ip>` prints the decoded `Last reset` reason, including the `NOTIFICATION` codes and subcodes received or sent. `show bgp ipv4 unicast <pfx>` flags invalid paths inline.
- **Policy re-evaluation without session flaps:** Both SR Linux 25.10 and FRR 10.4 re-evaluate outbound and inbound policies on commit, using Route Refresh or their stored copy of `Adj-RIB-In`. They don't reset established TCP sessions to do it. Session-level parameters carried in `OPEN` are different: they always need a fresh handshake.
- **Containerlab Next-Hop Tracking (NHT) hygiene on FRR:** Just like earlier FRR labs in this module, `no ip nht resolve-via-default` is configured on all FRR routers so Docker's management `0.0.0.0/0` route on `eth0` is never used to resolve a BGP next hop.
<!-- /only -->
<!-- only: frr -->
- **FRR 10.4 diagnostics:** `show bgp neighbors <ip>` prints the decoded `Last reset` reason, including whether the `NOTIFICATION` was sent or received and its code and subcode, plus the message counters and per-family prefix counters. `show bgp ipv4 unicast <pfx>` marks invalid paths inline.
- **Policy re-evaluation without session flaps:** FRR re-applies route-map and prefix-list changes to existing sessions after a short delay timer (or on `clear bgp ... soft`), without resetting TCP. Session-level parameters carried in `OPEN` always need a fresh handshake.
- **Containerlab Next-Hop Tracking (NHT) hygiene:** Just like earlier FRR labs in this module, `no ip nht resolve-via-default` is configured on all FRR routers so Docker's management `0.0.0.0/0` route on `eth0` is never used to resolve a BGP next hop.
<!-- /only -->

## Summary

- Read live state first, form a hypothesis, and then make one targeted change that tests it.
- BGP handles every session and route in six stages: reachability, session, import, selection, export, forwarding. Walk them in order and stop at the first stage that fails.
- Read both ends of a broken session. Each end records its own part: which rule fired on one side, which NOTIFICATION arrived on the other.
- A route passes several checks in order: import policy, the validity checks, best-path selection and export policy. A working session says nothing about which of them a given route passed.
- Comparing what the sender advertised with what the receiver holds shows the table boundary where a route stopped.
- Forwarding is the last stage. A ping crosses every earlier stage in both directions, so use it to confirm a result.
- When the command output is ambiguous, a capture on TCP port 179 shows the messages themselves.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Triage | Finding the failing stage before changing anything | Observe first, then change |
| NOTIFICATION | The message a router sends before it closes a session on an error, with a code and a subcode | The six stages |
| Adj-RIB-In | The table of routes as received from a neighbor | The six stages |
| Loc-RIB | The table of routes that were selected as best | The six stages |
| Adj-RIB-Out | The table of routes to be advertised to a neighbor | The six stages |
| Phase 2 validity | The checks a path must pass before best-path selection | The six stages |
| FIB | Forwarding Information Base: the table that forwards packets | The six stages |
| Table boundary | The point between two tables, such as Adj-RIB-In to Loc-RIB, where a route can stop | The six stages |

## Verify

From the **Checks** panel, or in a terminal:

<!-- only: srl -->
```console
labctl check bgp-troubleshooting
```
<!-- /only -->
<!-- only: frr -->
```console
labctl check bgp-troubleshooting-frr
```

When all four tickets are closed, every session on `edge1` is up and carrying prefixes. One run looked like this; the `MsgRcvd`, `MsgSent`, `TblVer` and `Up/Down` columns differ every run, while `State/PfxRcd` and `PfxSnt` should match:

```on:edge1
show bgp ipv4 unicast summary
```

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.0.2.1        4      65100        11        16        8    0    0 00:00:20            1        1 partner1
10.0.4.1        4      65300        13        10        8    0    0 00:00:29            4        1 partner3
10.255.0.2      4      65001         7         7        8    0    0 00:01:24            2        1 edge2
```
<!-- /only -->

## Further consideration

<!-- only: srl -->
1. **Automated triage at scale:** In this lab you logged into `edge1` and `edge2` by hand to compare `last-event`, `Invalid Reason`, and `advertised-routes`. How do large networks use **BGP Monitoring Protocol (BMP, RFC 7854)** (`inet-bmp-monitoring`) and streaming gRPC Network Management Interface (gNMI) telemetry to detect session teardowns, sudden prefix-count drops, and silent policy rejections across hundreds of routers in seconds?
<!-- /only -->
<!-- only: frr -->
1. **Automated triage at scale:** In this lab you logged into `edge1` and `edge2` by hand to compare `Last reset`, path validity, and `advertised-routes`. How do large networks use **BGP Monitoring Protocol (BMP, RFC 7854)** (`inet-bmp-monitoring`) and streaming gRPC Network Management Interface (gNMI) telemetry to detect session teardowns, sudden prefix-count drops, and silent policy rejections across hundreds of routers in seconds?
<!-- /only -->
2. **Preventing maintenance-window regressions:** All four tickets started right after a human config push. Which automated continuous integration and delivery pre-deployment checks (Batfish / containerlab digital twins, BGP session schema validation, automated Internet Routing Registry (IRR) / Resource Public Key Infrastructure (RPKI) prefix-list generation, and canary rollout) would have caught each class of fault *before* touching production?
3. **Protective guardrails vs availability:** Border guardrails protect router memory and global routing stability when a partner misbehaves, but every guardrail is a setting someone must choose. How do operators calibrate automated session guardrails, alerting thresholds, and recovery timers using PeeringDB and IRR telemetry?
4. **Control-plane vs data-plane faults:** Every ticket here broke either BGP session establishment or route propagation/validity. How does your troubleshooting checklist change when every router's BGP RIB and FIB look 100% healthy, yet `h1` still cannot ping `h2` (Maximum Transmission Unit (MTU) black holes, Unicast Reverse Path Forwarding (uRPF), Access Control Lists (ACLs), asymmetric Equal-Cost Multi-Path (ECMP) drops)?

## Reference

- [RFC 4271 §4.5 & §6](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.5): BGP `NOTIFICATION` message format and error handling
- [RFC 4271 §9.1–§9.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): BGP Decision Process, resolvability, and route dissemination
- [RFC 4486](https://www.rfc-editor.org/rfc/rfc4486.html): Subcodes for BGP Cease Notification Message
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212.html): Default External BGP Route Propagation Behavior without Policies
- [RFC 1930 §4, §5](https://www.rfc-editor.org/rfc/rfc1930.html#section-4): a network needs its own AS when it has a unique routing policy, usually when multihomed (Introduction)
- K. Lougheed and Y. Rekhter, ["A Border Gateway Protocol (BGP)"](https://www.rfc-editor.org/rfc/rfc1105.html), RFC 1105, June 1989: notification messages sent in response to errors or special conditions (Introduction)
- [RFC 4271 §3.2, §6 and §9](https://www.rfc-editor.org/rfc/rfc4271.html#section-6): the three RIBs, a NOTIFICATION with Error Code and Subcode before the connection closes, and the decision process (Introduction)
<!-- only: srl -->
- [Nokia SR Linux 25.10 BGP Operational State Reference](https://documentation.nokia.com/srlinux/): BGP neighbor state, route detail, and operational diagnostics
<!-- /only -->
- [FRRouting 10.4 BGP Troubleshooting Reference](https://docs.frrouting.org/en/latest/bgp.html): Neighbor reset reasons, `advertised-routes`, and routing policy diagnostics
- [RFC 4271 §9.1.2–9.1.2.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): Phase 2 route selection, AS loop check and next-hop resolvability
