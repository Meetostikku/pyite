# Graceful Restart (RFC 4724) and MRAI tuning

## Scenario

`pe1` (Nokia SR Linux) and `rr1` (Free Range Routing (FRR)) in Autonomous System (AS) 65000 now run `ADD-PATH` with 2-way Internal Border Gateway Protocol (iBGP) multipath, yet `pe1–rr1` still operates in `HELPER_ONLY` Graceful Restart mode and waits up to SR Linux's 5-second Minimum Route Advertisement Interval (MRAI) between updates. In this lab you negotiate bilateral Border Gateway Protocol (BGP) Graceful Restart (Request for Comments (RFC) 4724) and tune MRAI to `1` second on `pe1` and `pe2`.

| Node | Platform | Role / AS | What you tune |
|---|---|---|---|
| `pe1` | SR Linux | West Provider Edge (PE), AS 65000 | Bilateral Graceful Restart (`stale-routes-time 180`), MRAI `1` s toward `rr1` |
| `rr1` | FRR | Route reflector, AS 65000 | `bgp graceful-restart` (`restart-time 120`) |
| `pe2` | FRR | North exit PE, AS 65000 | `advertisement-interval 1` toward `ce` (`10.0.6.1`) |

## Concepts for this lab

While Bidirectional Forwarding Detection (BFD) (`bgp-convergence-bfd`) and `ADD-PATH` (`bgp-convergence-add-path`) accelerate recovery from real link failures, two complementary mechanisms govern **hitless control-plane restarts** and **update pacing** (see `bgp-reading-mpbgp-and-convergence`).

**BGP Graceful Restart (GR, Request for Comments (RFC) 4724).** Modern routers separate the control plane (Central Processing Unit (CPU) running `bgpd`) from the forwarding plane (hardware Application-Specific Integrated Circuit (ASIC) or Linux kernel Forwarding Information Base (FIB)). During a software upgrade or routing-daemon restart, the FIB continues forwarding packets without dropping a single frame — yet without GR, neighbors immediately flush every route the moment Transmission Control Protocol (TCP) resets, turning a harmless daemon restart into a network-wide outage.

GR coordinates hitless restarts through **Capability Code `64`** in `OPEN`, which carries 4-bit `Restart Flags` (including the `R` bit indicating a restart), a 12-bit **`Restart Time`** (`120` s on `rr1`), and a per-Address Family Identifier / Subsequent Address Family Identifier (AFI/SAFI) **Forwarding State (`F`) bit** (`1` = the data plane survived). Walk through the four-step restart timeline:

1. **TCP drops:** The restarting peer's BGP process restarts and TCP closes.
2. **Stale preservation:** Instead of deleting routes, the **helper** (`pe1`) marks every route from `rr1` as **`stale`** in its FIB and starts its `Restart Time` / `stale-routes-time` timer (`180` s cap on `pe1`).
3. **Reconnect and re-sync:** `rr1` reconnects with `F=1` and re-advertises its current table.
4. **End-of-RIB (EoR) sweep:** `rr1` sends an empty 23-byte `UPDATE` (RFC 4724 §2), telling `pe1` to clear `stale` on every refreshed prefix and purge any route that was not re-advertised.

Pairing GR with BFD's **Control Plane Independent (`C`) bit** (RFC 5882 §4.3) lets hardware BFD stay `Up` across a clean BGP restart while still tearing down immediately if the physical fiber actually breaks.

**Minimum Route Advertisement Interval (MRAI, RFC 4271 §9.2.1.1).** MRAI paces how often a router transmits updates for the same prefix to a peer so rapid churn batches into fewer TCP segments. RFC 4271 §10 suggested `30` s for External BGP (eBGP), which stalls modern failover; SR Linux defaults to `5` s and FRR defaults to `0` s. Tuning MRAI to `1` s batches simultaneous changes without delaying convergence.

Note the platform difference in Graceful Restart defaults: SR Linux enables `HELPER_ONLY` mode by default and resets the peer automatically when you commit `admin-state enable`, whereas FRR runs every session as a GR helper by default and moves to restart mode, resetting the session itself, once you configure `bgp graceful-restart`. In `pe1`'s `info from state ... graceful-restart` and `timers`, verify that `mode` changes from `HELPER_ONLY` to `BILATERAL`, `neighbor-capability { restart-time 120 }` appears, and `minimum-advertisement-interval` drops from `5` to `1`.

## Before you start

- `bgp-convergence-add-path`: BGP `ADD-PATH` and route-reflector path hiding.

## Graceful Restart and MRAI tuning

Two mechanisms control hitless maintenance and update pacing:

- **BGP Graceful Restart (GR, RFC 4724):** During a software upgrade, a router's BGP daemon restarts while its hardware forwarding plane keeps forwarding packets uninterrupted. Normally, neighbors flush every route the moment Transmission Control Protocol (TCP) drops. With Graceful Restart negotiated, neighbors keep the restarting router's routes marked **`stale`** in the Forwarding Information Base (FIB) for up to `Restart Time` (`120` s here) until BGP reconnects, re-sends its table, and sends an empty `UPDATE` (**End-of-RIB** — End of Routing Information Base) so only unrefreshed routes are purged.
- **MRAI (RFC 4271 §9.2.1.1):** The Minimum Route Advertisement Interval caps how often a router sends updates for the same prefix to a peer. Long defaults (30 s on External Border Gateway Protocol (eBGP)) delay failover on modern links; setting MRAI to `1` s batches simultaneous changes without stalling convergence.

```show
title: BGP Graceful Restart timeline (stale routes preserved until End-of-RIB)
text: Simulate illustrates how Graceful Restart preserves forwarding across a control-plane restart instead of flushing routes immediately.
simulate:
  - {from: rr1, to: pe1, label: "OPEN (GR Cap 64, restart=120 s)", at: 0, color: "#1c7ed6"}
  - {from: pe1, to: rr1, label: "OPEN (GR Cap 64, BILATERAL)", at: 0.3, color: "#1c7ed6"}
  - {from: rr1, to: pe1, label: "Control-plane restart (routes STALE)", at: 1.5, color: "#e8590c"}
  - {from: rr1, to: pe1, label: "Re-sync UPDATEs + End-of-RIB", at: 2.7, color: "#2b8a3e"}
```

Before Task 1, inspect `info from state network-instance default protocols bgp neighbor 10.255.0.10 graceful-restart` on `pe1`: notice it starts in `mode HELPER_ONLY` (`admin-state disable`) with `minimum-advertisement-interval 5`.

**Predict:** After enabling Graceful Restart on both `pe1` and `rr1`, what `mode` and `neighbor-capability restart-time` will `pe1` report?

**Task 1.** Enable bilateral Graceful Restart on `pe1` (SR Linux, `stale-routes-time 180`) and `rr1` (FRR, `restart-time 120`), and lower MRAI to `1` s on `pe1` (toward `rr1`) and `pe2` (toward `ce`):

```on:pe1
enter candidate
set / network-instance default protocols bgp group rr graceful-restart admin-state enable
set / network-instance default protocols bgp group rr graceful-restart stale-routes-time 180
set / network-instance default protocols bgp group rr timers minimum-advertisement-interval 1
commit now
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

Inspect Graceful Restart and timers state on `pe1`:

```on:pe1
info from state network-instance default protocols bgp neighbor 10.255.0.10 graceful-restart
info from state network-instance default protocols bgp neighbor 10.255.0.10 timers
```

`pe1` now reports `mode BILATERAL`, `neighbor-capability { restart-time 120 }`, and `minimum-advertisement-interval 1`.

### What happened

Enabling Graceful Restart on `pe1` moved the session from `HELPER_ONLY` to `BILATERAL` and automatically reset the session to renegotiate Capability 64 with `rr1`, confirming `rr1`'s 120 s `restart-time`. Lowering MRAI to `1` s on both `pe1` and `pe2` cut worst-case batching delay while still coalescing simultaneous updates into single TCP segments.

<details class="deeper"><summary>Going deeper: Capability 64, F bit, and SR Linux vs FRR defaults</summary>

Graceful Restart uses **Capability Code `64`** in `OPEN`, carrying a 12-bit `Restart Time` and a per-Address Family Identifier / Subsequent Address Family Identifier (AFI/SAFI) **Forwarding State (`F`) bit** telling the helper whether forwarding survived the restart.

**SR Linux vs FRR:** SR Linux 25.10 enables Graceful Restart in `HELPER_ONLY` mode by default and resets the session automatically when `admin-state enable` is committed. FRR 10.4 also runs every session as a GR helper by default (`Local GR Mode: Helper*` in `show bgp neighbors <peer> graceful-restart`); `bgp graceful-restart` moves it to restart mode, and FRR resets the affected sessions itself. For MRAI, SR Linux defaults to `5` s globally while FRR defaults `advertisement-interval` to `0` s.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-convergence-graceful-restart-mrai
```

## Security lens

- If a restarting peer's data plane actually died (not just its control plane), Graceful Restart holds stale routes in your FIB for up to `restart-time` seconds — turning a failure into a silent blackhole.
- An external peer advertising an absurdly long `restart-time` (or abusing Long-Lived Graceful Restart) can pin stale routes in your network after losing connectivity.
- Notice it: audit negotiated Graceful Restart modes and timers with `info from state network-instance default protocols bgp neighbor 10.255.0.10 graceful-restart`.
- Stop it: cap `stale-routes-time` locally and pair GR with Bidirectional Forwarding Detection (BFD) using the Control Plane Independent (`C`) bit (RFC 5882 §4.3) so real link failures flush routes immediately.

## Further consideration

1. BFD detects a dead neighbor in 900 ms and tears down BGP; Graceful Restart tries to *preserve* routes when BGP drops. How does the BFD Control Plane Independent (`C`) bit (RFC 5882 §4.3) distinguish a clean BGP restart from a cut fiber?
2. Why do some route-server operators pair Graceful Restart with Long-Lived Graceful Restart (LLGR, RFC 9494), and when is keeping stale routes worse than withdrawing them?

## Reference

- [RFC 4724](https://www.rfc-editor.org/rfc/rfc4724): Graceful Restart Mechanism for BGP (Capability Code 64, End-of-RIB)
- [RFC 4271 §9.2.1.1 & §10](https://www.rfc-editor.org/rfc/rfc4271#section-9.2.1.1): Minimum Route Advertisement Interval (MRAI)
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): `graceful-restart` and `minimum-advertisement-interval`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `bgp graceful-restart` and `advertisement-interval`
