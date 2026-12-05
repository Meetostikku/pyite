# Aliasing and mass withdraw on the remote leaf

## Scenario

`leaf1` and `leaf2` now run All-Active Ethernet Virtual Private Network (EVPN) multihoming with preference-based Designated Forwarder (DF) election, and `leaf3` has received Route Type 1 Ethernet Auto-Discovery (A-D) updates from both leaves. Yet `leaf3` still sends all `h2 → h1` traffic to a single leaf because EVPN aliasing is off by default (`ecmp 1`). In this lab you enable aliasing on `leaf3` and see how **Mass Withdraw** protects against access-link failure.

| Node | Role | VTEP (Virtual Extensible Local Area Network Tunnel Endpoint) address | Forwarding target for `h1` |
|------|------|--------------|----------------------------|
| `leaf3` | Remote Leaf (`h2`) | `10.255.0.13` | `esi:00:11:11:11:11:11:11:11:01` (`ecmp 2`) |
| `leaf1`, `leaf2` | Multihomed Leaves (`h1`) | `10.255.0.11`, `.12` | Both advertise Type 1 A-D for `es-h1` |

## Concepts for this lab

`leaf1` and `leaf2` are now running All-Active multihoming with preference-based DF election (`dc-reading-evpn-multihoming` covers the full architecture). This lab completes the remote leaf (`leaf3`) by enabling **Aliasing** and demonstrating **Mass Withdraw**.

### How Aliasing load-balances toward an Ethernet Segment

When `h1` sends an Address Resolution Protocol (ARP) request, `bond0` hashes that single frame onto *one* link—say `eth1` to `leaf1`. `leaf1` learns `h1`'s Media Access Control (MAC) address and advertises a Route Type 2 (`MAC = h1`, Ethernet Segment Identifier (`ESI`) `00:11:...01`, Next-Hop `10.255.0.11`), while `leaf2` may not have seen a single frame from `h1` yet. Notice that `leaf2` also receives `leaf1`'s Route Type 2: because the route's ESI matches `leaf2`'s own local `es-h1`, `leaf2` programs `h1`'s MAC pointing locally out `lag1.0` rather than over VXLAN, ensuring return traffic arriving at `leaf2` goes straight down to `h1`.

On remote leaf `leaf3`, **Aliasing** (Request for Comments (RFC) 7432 §8.4) splits MAC resolution into two stages. First, `leaf3` sees that `h1`'s Route Type 2 carries non-zero `ESI 00:11:...01`, so it points `h1`'s MAC entry at the ESI rather than at `10.255.0.11` alone. Second, `leaf3` resolves `ESI 00:11:...01` against every VTEP advertising a valid **Route Type 1 (A-D per-EVI)** for `tenant-a` (`10.255.0.11` and `10.255.0.12`), building a two-VTEP Equal-Cost Multi-Path (ECMP) forwarding group even though `leaf2` never advertised `h1`'s MAC. On SR Linux, aliasing defaults to `ecmp 1` (off) and activates when you set `ecmp 2`.

### How Mass Withdraw achieves sub-second access-link failover

If `leaf1–h1` fails on a switch hosting thousands of virtual machines, withdrawing each Route Type 2 MAC one by one takes seconds and leaves `leaf3` blackholing traffic until every withdrawal arrives. With **Mass Withdraw** (RFC 7432 §8.2), the moment `lag1` goes down, `leaf1` withdraws its **single Route Type 1 (A-D per-ES)** (`Tag-ID = 0xFFFFFFFF`) for `es-h1`. The instant `leaf3` receives that single Border Gateway Protocol (BGP) withdrawal, it removes `10.255.0.11` from the `es-h1` ECMP next-hop group in one atomic Forwarding Information Base (FIB) update—shifting every MAC behind `es-h1` onto `leaf2` immediately, even before individual Route Type 2 MAC withdrawals finish arriving.

In the data plane, aliasing works hand in hand with VXLAN underlay ECMP. When `h2` opens four parallel `iperf3` Transmission Control Protocol (TCP) streams toward `h1`, `leaf3` hashes each flow across its two-VTEP aliasing ECMP group (`10.255.0.11` and `10.255.0.12`) so roughly half the streams go to `leaf1` and half to `leaf2`, while each VXLAN packet's outer User Datagram Protocol (UDP) source port spreads traffic across both spines simultaneously.

### Reading the `show` output in this lab

In `show network-instance tenant-a bridge-table mac-table all` on `leaf3`:

| Column | Single-homed MAC (`h2`) | Multihomed aliased MAC (`h1`) |
|---|---|---|
| `Destination` | `ethernet-1/3.0` | `vxlan-interface:vxlan1.10 esi:00:11:11:11:11:11:11:11:01` |
| `Type` | `learnt` (local port) | `evpn` (resolves via ESI ECMP group across both `10.255.0.11` and `10.255.0.12`) |
| `Aging` | `240` (local timer) | `N/A` (Border Gateway Protocol (BGP)-controlled) |

Seeing `esi:00:11:...01` instead of a single `vtep:10.255.0.11` is the direct proof that `leaf3` is forwarding via the aliased Ethernet Segment.

## Before you start

- `dc-evpn-multihoming-df-election`: preference-based DF election on `es-h1`.

## Why a remote leaf needs Aliasing to use both VTEPs

Once `ecmp 2` is enabled on `leaf3`, `leaf3` spreads `h2 → h1` flows across both `leaf1` and `leaf2` simultaneously:

```mermaid
flowchart LR
  H2["h2"] --> L3["leaf3 (ecmp 2)"]
  L3 -->|"VXLAN to 10.255.0.11"| L1["leaf1 (es-h1)"]
  L3 -->|"VXLAN to 10.255.0.12"| L2["leaf2 (es-h1)"]
  L1 --> H1["h1 (bond0)"]
  L2 --> H1
```

```show
title: Aliasing ECMP and Mass Withdraw failover
text: Simulate shows leaf3 hashing h2 → h1 flows across both leaf1 and leaf2, then shifting all traffic to leaf2 on a single Type 1 per-ES withdrawal.
simulate:
  - {path: [h2, leaf3, spine1, leaf1, h1], label: "Flow A → leaf1", at: 0, color: "#e8590c"}
  - {path: [h2, leaf3, spine2, leaf2, h1], label: "Flow B → leaf2", at: 0.4, color: "#2b8a3e"}
  - {path: [leaf1, spine1, leaf3], label: "WITHDRAW Type 1 per-ES", at: 2.2, color: "#c92a2a"}
  - {path: [h2, leaf3, spine2, leaf2, h1], label: "All flows → leaf2", at: 3.4, color: "#2b8a3e"}
```

**Predict.** Once you set `ecmp 2` on `leaf3`, what happens if you pull the `leaf1–h1` cable (`labctl link dc-evpn-multihoming leaf1:e1-3 down`)? Which single EVPN route does `leaf1` withdraw to shift all `es-h1` traffic to `leaf2`?

**Task 1.** On `leaf3`, enable EVPN aliasing by setting `ecmp 2` under `network-instance tenant-a protocols bgp-evpn bgp-instance 1`.

```on:leaf3
enter candidate
set / network-instance tenant-a protocols bgp-evpn bgp-instance 1 ecmp 2
commit now
```

Inspect `leaf3`'s MAC table and Virtual Extensible LAN (VXLAN) Tunnel Endpoint (VTEP) interfaces, then run **Multi-flow aliasing test h2 → h1 (4 flows, 5 s)** from **Tests**:

```on:leaf3
show network-instance tenant-a bridge-table mac-table all
show tunnel-interface vxlan1 vxlan-interface brief
```

```vendors
eos:
  cmd: |
    show bgp evpn route-type auto-discovery
    show mac address-table dynamic
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

Notice `h1`'s MAC on `leaf3` resolves to **`esi:00:11:11:11:11:11:11:11:01`** instead of a single VTEP address:

```text
| Address           | Destination                                             | Type   | Aging |
| AA:C1:AB:39:AE:98 | ethernet-1/3.0                                          | learnt | 240   |
| AA:C1:AB:3F:6C:4A | vxlan-interface:vxlan1.10 esi:00:11:11:11:11:11:11:11:01 | evpn | N/A |
```

Optional mass-withdraw drill: start a ping from `h2` to `h1`, take `leaf1:e1-3` down (`labctl link dc-evpn-multihoming leaf1:e1-3 down`), watch `leaf1` withdraw its Route Type 1 (A-D per-ES) while `h2 → h1` continues via `leaf2`, then bring `leaf1:e1-3` back up before checking your work.

### What happened

Setting `ecmp 2` on `leaf3` activated RFC 7432 aliasing: `h1`'s MAC entry on `leaf3` now resolves to the Ethernet Segment destination backed by both `10.255.0.11` (`leaf1`) and `10.255.0.12` (`leaf2`) via their Route Type 1 per-EVI advertisements. When `leaf1`'s access port drops, `leaf1` withdraws its single Route Type 1 per-ES (**Mass Withdraw**, RFC 7432 §8.2), letting `leaf3` move every MAC on `es-h1` onto `leaf2` in one update instead of withdrawing MACs one by one.

<details class="deeper"><summary>Going deeper: SR Linux aliasing default</summary>

In SR Linux, `bgp-evpn bgp-instance 1 ecmp` defaults to `1` (aliasing disabled). Raising `ecmp` to match the maximum number of leaves per Ethernet Segment (such as `2` or `4`) lets remote leaves install multi-VTEP ECMP next hops from Route Type 1 per-EVI updates.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-multihoming-aliasing-mass-withdraw
```

## Security lens

- If a remote leaf's `ecmp` setting is left at `1`, all return traffic for a dual-homed server hits one leaf while the second sits idle—making it easier to saturate one leaf uplink during a traffic spike or flood.
- A rogue peer advertising a forged Route Type 1 per-EVI for `es-h1` would join `leaf3`'s aliasing ECMP group and silently siphon half of the traffic destined for `h1`.
- Notice it: `show network-instance default protocols bgp routes evpn route-type 1 summary` on `leaf3` lists an unexpected next-hop VTEP for `es-h1`.
- Stop it: authenticate overlay Border Gateway Protocol (BGP) sessions and restrict which VTEPs may originate Type 1 routes for tenant ESIs.

## Further consideration

1. Why is Mass Withdraw (withdrawing one Route Type 1 per-ES) dramatically faster than withdrawing individual Route Type 2 MAC routes when an access switch with 2,000 virtual machines loses a link?
2. What happens to `leaf3`'s forwarding table if `leaf1` withdraws its Route Type 1 per-ES, even before `leaf1` withdraws `h1`'s Route Type 2 MAC route?

## Reference

- [RFC 7432 §8.2 & §8.4](https://www.rfc-editor.org/rfc/rfc7432#section-8.2): EVPN Mass Withdraw (Route Type 1 per-ES) and Aliasing (Route Type 1 per-EVI)
- [Nokia SR Linux 25.10 EVPN Multihoming Guide](https://documentation.nokia.com/srlinux/): `bgp-evpn ecmp` aliasing configuration
