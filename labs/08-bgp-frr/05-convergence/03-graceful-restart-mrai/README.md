# Graceful Restart (RFC 4724) and MRAI tuning

## Scenario

`pe1` and `rr1`, two Free Range Routing (FRR) routers in Autonomous System (AS) 65000, now run `ADD-PATH` with 2-way Internal Border Gateway Protocol (iBGP) multipath, yet `pe1–rr1` still runs Graceful Restart only in **helper** mode (each side would help the other through a restart but can't ask for help itself), and `pe2` sends updates to customer `ce` the instant anything changes. In this lab you negotiate full Border Gateway Protocol (BGP) Graceful Restart (Request for Comments (RFC) 4724) between `pe1` and `rr1` and set a 1-second Minimum Route Advertisement Interval (MRAI) on `pe2` toward `ce`.

| Node | Platform | Role / AS | What you tune |
|---|---|---|---|
| `pe1` | FRR | West Provider Edge (PE), AS 65000 | `bgp graceful-restart` (`stalepath-time 180`) |
| `rr1` | FRR | Route reflector, AS 65000 | `bgp graceful-restart` (`restart-time 120`) |
| `pe2` | FRR | North exit PE, AS 65000 | `advertisement-interval 1` toward `ce` (`10.0.6.1`) |

## Concepts for this lab

While Bidirectional Forwarding Detection (BFD) (`bgp-convergence-bfd-frr`) and `ADD-PATH` (`bgp-convergence-add-path-frr`) accelerate recovery from real link failures, two complementary mechanisms govern **hitless control-plane restarts** and **update pacing** (see `bgp-reading-mpbgp-and-convergence`).

**BGP Graceful Restart (GR, Request for Comments (RFC) 4724).** Modern routers separate the control plane (Central Processing Unit (CPU) running `bgpd`) from the forwarding plane (hardware Application-Specific Integrated Circuit (ASIC) or Linux kernel Forwarding Information Base (FIB)). During a software upgrade or routing-daemon restart, the FIB continues forwarding packets without dropping a single frame — yet without GR, neighbors immediately flush every route the moment Transmission Control Protocol (TCP) resets, turning a harmless daemon restart into a network-wide outage.

GR coordinates hitless restarts through **Capability Code `64`** in `OPEN`, which carries 4-bit `Restart Flags` (including the `R` bit indicating a restart), a 12-bit **`Restart Time`** (`120` s on `rr1`), and a per-Address Family Identifier / Subsequent Address Family Identifier (AFI/SAFI) **Forwarding State (`F`) bit** (`1` = the data plane survived). Walk through the four-step restart timeline:

1. **TCP drops:** The restarting peer's BGP process restarts and TCP closes.
2. **Stale preservation:** Instead of deleting routes, the **helper** (`pe1`) marks every route from `rr1` as **`stale`** in its FIB and starts its `Restart Time` timer; once the session is back, a second timer, `stalepath-time` (`180` s on `pe1`), caps how long stale routes may wait for a refresh.
3. **Reconnect and re-sync:** `rr1` reconnects with `F=1` and re-advertises its current table.
4. **End-of-RIB (EoR) sweep:** `rr1` sends an empty 23-byte `UPDATE` (RFC 4724 §2), telling `pe1` to clear `stale` on every refreshed prefix and purge any route that was not re-advertised.

Pairing GR with BFD's **Control Plane Independent (`C`) bit** (RFC 5882 §4.3) lets hardware BFD stay `Up` across a clean BGP restart while still tearing down immediately if the physical fiber actually breaks.

**Minimum Route Advertisement Interval (MRAI, RFC 4271 §9.2.1.1).** MRAI paces how often a router transmits updates for the same prefix to a peer so rapid churn batches into fewer TCP segments. RFC 4271 §10 suggested `30` s for External BGP (eBGP) and `5` s for iBGP, which stalls modern failover. FRR 10.4 goes to the other extreme and defaults to `0` s for both: every change goes out at once. That is fastest, but a flapping prefix then generates a stream of updates; a small MRAI such as `1` s batches simultaneous changes into one update while adding at most a second of delay.

FRR's Graceful Restart has three modes. By default every session runs in **helper** mode: FRR advertises Capability 64 (so `R bit` and the restart time appear in `show bgp neighbors`) and will keep a restarting neighbor's routes, but it never asks its neighbors to do the same for it. `bgp graceful-restart` switches the router to **restart** mode, and `bgp graceful-restart-disable` turns GR off. Changing the mode changes what goes in `OPEN`, so FRR resets the affected sessions by itself. In `pe1`'s `show bgp neighbors 10.255.0.10 graceful-restart`, verify that `Local GR Mode` and `Remote GR Mode` change from `Helper` to `Restart`, the received restart time is `120`, and the IPv4 unicast `Stale Path Time` is `180`. On `pe2`, `show bgp neighbors 10.0.6.1` reports `Minimum time between advertisement runs` going from `0` to `1` seconds.

## Before you start

- `bgp-convergence-add-path-frr`: BGP `ADD-PATH` and route-reflector path hiding.

## Graceful Restart and MRAI tuning

Two mechanisms control hitless maintenance and update pacing:

- **BGP Graceful Restart (GR, RFC 4724):** During a software upgrade, a router's BGP daemon restarts while its hardware forwarding plane keeps forwarding packets uninterrupted. Normally, neighbors flush every route the moment Transmission Control Protocol (TCP) drops. With Graceful Restart negotiated, neighbors keep the restarting router's routes marked **`stale`** in the Forwarding Information Base (FIB) for up to `Restart Time` (`120` s here) until BGP reconnects, re-sends its table, and sends an empty `UPDATE` (**End-of-RIB** — End of Routing Information Base) so only unrefreshed routes are purged.
- **MRAI (RFC 4271 §9.2.1.1):** The Minimum Route Advertisement Interval caps how often a router sends updates for the same prefix to a peer. RFC 4271's suggested 30 s on External Border Gateway Protocol (eBGP) delays failover on modern links, while FRR's default of 0 s sends every change at once; `1` s batches simultaneous changes without stalling convergence.

```show
title: BGP Graceful Restart timeline (stale routes preserved until End-of-RIB)
text: Simulate illustrates how Graceful Restart preserves forwarding across a control-plane restart instead of flushing routes immediately.
simulate:
  - {from: rr1, to: pe1, label: "OPEN (GR Cap 64, restart=120 s)", at: 0, color: "#1c7ed6"}
  - {from: pe1, to: rr1, label: "OPEN (GR Cap 64, restart mode)", at: 0.3, color: "#1c7ed6"}
  - {from: rr1, to: pe1, label: "Control-plane restart (routes STALE)", at: 1.5, color: "#e8590c"}
  - {from: rr1, to: pe1, label: "Re-sync UPDATEs + End-of-RIB", at: 2.7, color: "#2b8a3e"}
```

Before Task 1, inspect Graceful Restart on `pe1`:

```on:pe1
show bgp neighbors 10.255.0.10 graceful-restart
```

```text
Global BGP GR Mode :  Helper

BGP neighbor is 10.255.0.10
    Local GR Mode: Helper*
    Remote GR Mode: Helper
    R bit: True
    N bit: True
    Timers:
      Configured Restart Time(sec): 120
      Received Restart Time(sec): 120
      Configured LLGR Stale Path Time(sec): 0
    IPv4 Unicast:
      F bit: False
      End-of-RIB sent: Yes
      End-of-RIB sent after update: Yes
      End-of-RIB received: Yes
      Timers:
        Configured Stale Path Time(sec): 360
        LLGR Stale Path Time(sec): 0
```

Both ends are helpers. The `*` after `Helper` means the neighbor inherits the router-wide mode. The `End-of-RIB` lines show the marker that ends every initial table exchange, GR or not. `F bit: False` says that if `rr1` restarted, its forwarding state wouldn't be preserved; in this lab's containers the kernel FIB does survive a `bgpd` restart, but FRR only sets the bit when it's configured to (`bgp graceful-restart preserve-fw-state`). The default stale-path time is `360` s.

**Predict:** After enabling Graceful Restart on both `pe1` and `rr1`, what will `pe1` report for `Local GR Mode` and `Remote GR Mode`, and will the session stay up while you configure it?

**Task 1.** Switch `pe1` (with a `180` s stale-path time) and `rr1` (with a `120` s restart time) to Graceful Restart restart mode, and set a `1` s MRAI on `pe2` toward `ce`:

```on:pe1
configure terminal
router bgp 65000
 bgp graceful-restart
 bgp graceful-restart stalepath-time 180
exit
end
```

```on:rr1
configure terminal
router bgp 65000
 bgp graceful-restart
 bgp graceful-restart restart-time 120
exit
end
```

```on:pe2
configure terminal
router bgp 65000
 neighbor 10.0.6.1 advertisement-interval 1
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     bgp graceful-restart
     bgp graceful-restart restart-time 120
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-9/irg-xe-16-9-book/irg-neighbor-options.html
```

Inspect Graceful Restart on `pe1` and the update timer on `pe2`:

```on:pe1
show bgp summary
show bgp neighbors 10.255.0.10 graceful-restart
```

```on:pe2
show bgp neighbors 10.0.6.1
```

```text
Global BGP GR Mode :  Restart

BGP neighbor is 10.255.0.10
    Local GR Mode: Restart*
    Remote GR Mode: Restart
    ...
    Timers:
      Configured Restart Time(sec): 120
      Received Restart Time(sec): 120
    IPv4 Unicast:
      F bit: False
      ...
      Timers:
        Configured Stale Path Time(sec): 180
        Configured Selection Deferral Time(sec): 360
```

Both ends are now in restart mode, and `show bgp summary` shows the session's `Up/Down` timer restarted a few seconds ago: FRR reset it to send the new capability. `Selection Deferral Time` is new: after its own restart, a router in restart mode waits (up to `360` s) for End-of-RIB from its neighbors before running best-path selection, so it doesn't install a half-learned table. On `pe2`, `Minimum time between advertisement runs is 1 seconds`.

### What happened

Enabling Graceful Restart on `pe1` and `rr1` moved the session from helper to restart mode, and FRR reset it automatically to renegotiate Capability 64, confirming `rr1`'s 120 s restart time. Setting MRAI to `1` s on `pe2` toward `ce` makes `pe2` coalesce simultaneous changes into one update per second at most, instead of sending each change the moment it happens.

<details class="deeper"><summary>Going deeper: Capability 64, F bit, and vendor defaults</summary>

Graceful Restart uses **Capability Code `64`** in `OPEN`, carrying a 12-bit `Restart Time` and a per-Address Family Identifier / Subsequent Address Family Identifier (AFI/SAFI) **Forwarding State (`F`) bit** telling the helper whether forwarding survived the restart.

**Vendor defaults:** FRR 10.4 runs every session as a GR helper by default and resets sessions itself when the mode changes; Nokia SR Linux 25.10 also defaults to helper-only. MRAI defaults differ more: FRR uses `0` s for iBGP and eBGP, SR Linux `5` s, and Cisco Internetwork Operating System (IOS) keeps RFC 4271's `30` s for eBGP. Check the platform before you assume how quickly a change will reach a neighbor.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-convergence-graceful-restart-mrai-frr
```

## Security lens

- If a restarting peer's data plane actually died (not just its control plane), Graceful Restart holds stale routes in your FIB for up to `restart-time` seconds — turning a failure into a silent blackhole.
- An external peer advertising an absurdly long `restart-time` (or abusing Long-Lived Graceful Restart) can pin stale routes in your network after losing connectivity.
- Notice it: audit negotiated Graceful Restart modes and timers with `show bgp neighbors 10.255.0.10 graceful-restart`.
- Stop it: cap `stale-routes-time` locally and pair GR with Bidirectional Forwarding Detection (BFD) using the Control Plane Independent (`C`) bit (RFC 5882 §4.3) so real link failures flush routes immediately.

## Further consideration

1. BFD detects a dead neighbor in 900 ms and tears down BGP; Graceful Restart tries to *preserve* routes when BGP drops. How does the BFD Control Plane Independent (`C`) bit (RFC 5882 §4.3) distinguish a clean BGP restart from a cut fiber?
2. Why do some route-server operators pair Graceful Restart with Long-Lived Graceful Restart (LLGR, RFC 9494), and when is keeping stale routes worse than withdrawing them?

## Reference

- [RFC 4724](https://www.rfc-editor.org/rfc/rfc4724): Graceful Restart Mechanism for BGP (Capability Code 64, End-of-RIB)
- [RFC 4271 §9.2.1.1 & §10](https://www.rfc-editor.org/rfc/rfc4271#section-9.2.1.1): Minimum Route Advertisement Interval (MRAI)
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#graceful-restart): Graceful Restart modes and `advertisement-interval`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp graceful-restart` and `advertisement-interval`
