# Broadcast networks, DR/BDR election, and 2-Way state

## Scenario

`r2` and `r4` (FRRouting (FRR)) are now `Full` on the shared Area 0 Ethernet Local Area Network (LAN) (`10.0.10.0/24`): `r2` is the Designated Router (DR) with `priority 50`, and `r4` is a DROther with `priority 0`. Now you bring the two Nokia SR Linux routers (`r1` and `r3`) onto the LAN and watch how Open Shortest Path First version 2 (OSPFv2) elects a Backup Designated Router (BDR) without disrupting the live DR.

| Node | Platform | Role | Loopback (Router ID) | LAN Interface |
|------|----------|------|----------------------|---------------|
| `r1` | SR Linux | Area 0 router (`priority 100`) | `10.255.0.1/32` (`system0`) | `e1-1` `10.0.10.1/24` → sw1 |
| `r2` | FRR | Area 0 DR (`priority 50`) | `10.255.0.2/32` (`lo`) | `eth1` `10.0.10.2/24` → sw1 |
| `r3` | SR Linux | Area 0 router (`priority 0`) | `10.255.0.3/32` (`system0`) | `e1-1` `10.0.10.3/24` → sw1 |
| `r4` | FRR | Area 0 DROther (`priority 0`) | `10.255.0.4/32` (`lo`) | `eth1` `10.0.10.4/24` → sw1 |

## Concepts for this lab

In `ospf-adjacencies-hellos` you saw how matching Hellos walk a neighbor from `Down` to `Full`; for the full theory on all network types, read `ospf-reading-adjacencies-and-network-types`. This lab adds **broadcast DR/BDR election**, **`2-Way` state**, and the **`224.0.0.5` / `224.0.0.6` multicast split**.

### Why shared LANs elect a DR and BDR

Imagine 10 routers plugged into one Ethernet switch. If every router formed a `Full` adjacency with every other router, the LAN would carry `10 × 9 / 2 = 45` adjacencies, and every single Link-State Advertisement (LSA) would flood across the same switch 45 times. In general, `N` routers need `N × (N − 1) / 2` full-mesh adjacencies.

On broadcast LANs, OSPF elects one **Designated Router (DR)** and one **Backup Designated Router (BDR)** (Request for Comments (RFC) 2328 §7.2, §9.4). Think of a meeting with a chair (DR) and a deputy (BDR): instead of 10 people talking over each other, everyone reports to the chair and deputy, and the chair announces updates once to the room.

- Every other router (**DROther**) forms `Full` adjacencies **only** with the DR and BDR, cutting adjacencies from `N × (N − 1) / 2` down to `2N − 3`.
- Two DROthers see each other in Hellos and deliberately stop in **`2-Way`** (RFC 2328 §10.4). Seeing `2-Way/DROther` between two DROthers is **healthy**.
- DROthers send Link State Updates (LSUs) to **`224.0.0.6`** (AllDRouters — only DR and BDR join this multicast group). The DR floods updates to everyone on **`224.0.0.5`** (AllSPFRouters).

### Election rules and non-preemption

1. **Wait Timer (`40 s`):** A newly enabled broadcast interface enters `Waiting` and runs a Wait Timer equal to `RouterDeadInterval` (`40 s`, RFC 2328 §9.2) before running election, unless it receives a Hello from a neighbor already advertising a DR or BDR (the `BackupSeen` event).
2. **Highest Router Priority wins** (`0`–`255`, default `1`; highest Router ID breaks ties). **`priority 0`** means ineligible — the router can never become DR or BDR.
3. **BDR is elected first, then DR (RFC 2328 §9.4):** OSPF actually runs a two-stage calculation. First, among eligible routers that have not declared themselves DR, it picks the best candidate as **BDR** (preferring routers already declaring themselves BDR, then highest priority, then highest Router ID). Next, it picks the **DR** among routers declaring themselves DR; if nobody has declared itself DR yet, the newly elected BDR is immediately promoted to DR and the election runs a second pass to choose a new BDR.
4. **Non-preemptive:** A higher-priority router joining a stable LAN later **cannot** take over from the live DR or BDR. Preempting a working DR would tear down adjacencies across the LAN, force a new Type 2 Network-LSA, and trigger a network-wide Shortest Path First (SPF) recalculation.

For example, suppose Router A (`priority 10`) boots alone on a LAN and becomes DR after `40 s`. Router B (`priority 20`) joins next and takes the open BDR slot without disturbing Router A. If Router C (`priority 50`) joins later, it becomes a DROther. Only when Router A fails does Router B immediately promote from BDR to DR — with zero Wait Timer delay because B is already `Full` with every router — and Router C then wins the open BDR slot.

```mermaid
stateDiagram-v2
  [*] --> Down
  Down --> Waiting: InterfaceUp
  Waiting --> DROther: BackupSeen / WaitTimer
  Waiting --> Backup: elected BDR
  Waiting --> DR: elected DR
  DROther --> Backup: DR/BDR change
  Backup --> DR: DR fails (instant)
```

### Reading SR Linux vs FRR neighbor and interface output

When comparing `r1`/`r3` (SR Linux) and `r2`/`r4` (FRR), note two display differences: FRR `show ip ospf neighbor` combines state and role (`Full/DR`, `Full/Backup`, `2-Way/DROther`), while SR Linux prints lowercase state (`full`, `two-way`) and shows DR/BDR roles in `show network-instance default protocols ospf interface`. In `show ip ospf interface eth1` on FRR, `Multicast group memberships:` proves who joined `OSPFDesignatedRouters` (`224.0.0.6`), and `Adjacent with neighbor` counts only `Full` adjacencies (not `2-Way` DROthers).

## Before you start

- `ospf-adjacencies-hellos`: OSPF Hello parameters and the neighbor state machine.

## Broadcast networks, DR/BDR election, and `2-Way` state

<details class="deeper"><summary>Going deeper: the 40-second Wait Timer, Type 2 Network-LSA, and SR Linux vs FRR display</summary>

When a broadcast interface first comes up and hears no existing DR or BDR, it starts a **Wait Timer** equal to `RouterDeadInterval` (`40 s`, RFC 2328 §9.2) before running election so it doesn't crown itself DR before hearing neighbors. Once elected, the DR also originates a single **Type 2 Network Link-State Advertisement (Network-LSA)** representing the entire LAN as one vertex in the topology graph (explored in `ospf-lsdb-spf-lsa-flooding`).

**SR Linux vs FRR differences you will see here:**
- **Neighbor output format:** FRR `show ip ospf neighbor` prints `<State>/<Role>` (`Full/DR`, `Full/Backup`, `2-Way/DROther`). SR Linux prints lowercase state only (`full`, `two-way`) and puts DR/BDR roles in `show ... ospf interface`.
- **DR/BDR display:** OSPF Hello packets carry DR/BDR as Internet Protocol (IP) interface addresses (`10.0.10.2`). FRR displays both Router ID and interface IP; SR Linux's `show ... ospf interface` table displays Router IDs (`10.255.0.2`).
- **Passive loopback state:** FRR shows passive `lo` as `Network Type LOOPBACK, Cost: 0`; SR Linux shows passive `system0.0` as `Oper: DR` (cost `0`, no Hellos).
- **Hello Options bits:** SR Linux sets the Opaque-LSA `O`-bit (`--O--E-`) in Hellos, while FRR sends `-----E-` in Hellos and negotiates Opaque capability in Database Description (DD) packets per RFC 5250 §3.1.

</details>

```show
title: "DR/BDR multicast split on the shared LAN"
text: "Simulate shows DROther r3 sending an LS Update to 224.0.0.6 (DR and BDR only), followed by DR r2 flooding it to 224.0.0.5 (all routers). Live mode captures OSPF packets on r1:e1-1 after Task 1."
live: {link: "r1:e1-1", filter: "proto 89", match: "Hello|LS Update", label: "OSPF LAN", color: "#1c7ed6"}
simulate:
  - {path: [r3, sw1, r2], label: "LSU → 224.0.0.6 (DR)", at: 0, color: "#e8590c"}
  - {path: [r3, sw1, r1], label: "LSU → 224.0.0.6 (BDR)", at: 0.05, color: "#e8590c"}
  - {path: [r2, sw1, r1], label: "LSU → 224.0.0.5 (flood)", at: 1.2, color: "#2b8a3e"}
  - {path: [r2, sw1, r3], label: "LSU → 224.0.0.5 (flood)", at: 1.25, color: "#2b8a3e"}
  - {path: [r2, sw1, r4], label: "LSU → 224.0.0.5 (flood)", at: 1.3, color: "#2b8a3e"}
```

**Predict.** `r2` is currently DR with `priority 50`, and `r4` is DROther with `priority 0` (so no BDR exists yet). When `r1` joins with **`priority 100`** and `r3` joins with **`priority 0`**, who ends up as DR, who becomes BDR, and what state will `r3` and `r4` reach with each other?

**Task 1.** Enable OSPFv2 Area `0.0.0.0` on `r1` (`ethernet-1/1.0` broadcast with `priority 100`, passive `system0.0`) and `r3` (`ethernet-1/1.0` broadcast with `priority 0`, passive `system0.0`):

```on:r1
enter candidate
set / network-instance default protocols ospf instance main admin-state enable
set / network-instance default protocols ospf instance main version ospf-v2
set / network-instance default protocols ospf instance main router-id 10.255.0.1
set / network-instance default protocols ospf instance main area 0.0.0.0 interface system0.0 passive true
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/1.0 interface-type broadcast
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/1.0 priority 100
commit now
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     router-id 10.255.0.1
     passive-interface Loopback0
    interface Loopback0
     ip ospf 1 area 0
    interface GigabitEthernet1
     ! Ethernet is broadcast by default
     ip ospf 1 area 0
     ip ospf priority 100
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
junos:
  cmd: |
    set routing-options router-id 10.255.0.1
    set protocols ospf area 0.0.0.0 interface lo0.0 passive
    # Ethernet is broadcast by default
    set protocols ospf area 0.0.0.0 interface ge-0/0/0.0 priority 100
  doc: https://juniper.net/documentation/us/en/software/junos/ospf/topics/ref/statement/interface-edit-protocols-ospf.html
sros:
  cmd: |
    # MD-CLI; Ethernet is broadcast by default
    /configure router "Base" router-id 10.255.0.1
    /configure router "Base" ospf 0 admin-state enable
    /configure router "Base" ospf 0 area 0.0.0.0 interface "system" passive true
    /configure router "Base" ospf 0 area 0.0.0.0 interface "to-r4" priority 100
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r3
enter candidate
set / network-instance default protocols ospf instance main admin-state enable
set / network-instance default protocols ospf instance main version ospf-v2
set / network-instance default protocols ospf instance main router-id 10.255.0.3
set / network-instance default protocols ospf instance main area 0.0.0.0 interface system0.0 passive true
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/1.0 interface-type broadcast
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/1.0 priority 0
commit now
```

Wait ~15 seconds for convergence, then inspect interface roles and neighbors on `r1`, `r3`, and `r4`:

```on:r1
show network-instance default protocols ospf interface
show network-instance default protocols ospf neighbor
```

```on:r3
show network-instance default protocols ospf neighbor
```

```vendors
ios-xe:
  cmd: show ip ospf neighbor
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
junos:
  cmd: show ospf neighbor
  doc: https://www.juniper.net/documentation/us/en/software/junos/ospf/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: show router ospf neighbor
  doc: https://infocenter.nokia.com/public/7750SR160R4A/topic/com.sr.unicast/html/ospf_show_cli.html
```

```on:r4
show ip ospf neighbor
show ip ospf interface eth1
```

On `r4`, confirm both the non-preempted DR/BDR roles and the healthy `2-Way/DROther` state with `r3`:

```text
Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.1      100 Full/Backup     22.418s           37.582s 10.0.10.1       eth1:10.0.10.4                       0     0     0
10.255.0.2       50 Full/DR         1m42s             34.119s 10.0.10.2       eth1:10.0.10.4                       0     0     0
10.255.0.3        0 2-Way/DROther   18.904s           31.096s 10.0.10.3       eth1:10.0.10.4                       0     0     0
```

Also compare `Multicast group memberships:` in `show ip ospf interface eth1` on `r2` versus `r4`: `r2` (DR) joins both `OSPFAllRouters` (`224.0.0.5`) and `OSPFDesignatedRouters` (`224.0.0.6`), while `r4` (DROther) joins only `OSPFAllRouters`.

### What happened

Even though `r1` arrived with `priority 100` — double `r2`'s `50` — `r2` stayed **DR** and `r1` took the open **BDR** slot because RFC 2328 §9.4 never preempts a live DR. Meanwhile, `r3` and `r4` (`priority 0`) became DROthers, reaching `Full` with both DR and BDR while stopping at `2-Way` with each other.

**Try a quick "what if":** run `clear ip ospf interface eth1` on `r2`. Watch `r1` immediately promote from BDR to DR with zero 40-second delay, while `r2` rejoins as BDR (either DR/BDR order passes the lab checks).

> **Think about it:** Why does OSPF keep a BDR already `Full` with every router on the LAN instead of simply running a fresh election when the DR crashes?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-adjacencies-dr-bdr
```

## Security lens

- A rogue router on the LAN that advertises `priority 255` can win BDR immediately and become DR as soon as the legitimate DR restarts, putting the attacker in control of flooding and the Type 2 Network-LSA for the entire segment.
- Notice it: `show ip ospf interface eth1` (FRR) or `show network-instance default protocols ospf interface` (SR Linux) shows an unexpected DR or BDR IP/Router ID.
- Stop it: use cryptographic OSPF authentication on broadcast segments, set `priority 0` on routers that should never be DR/BDR, and prefer point-to-point links over shared LANs between routers (the next lab).

## Further consideration

1. If an access switch on a shared LAN boots faster than two core routers and wins DR with `priority 1`, core routers with `priority 100` will not preempt it. How should priorities (`priority 0` on non-core nodes) make DR placement boot-order-independent?
2. Why does RFC 2328 §9.2 require `Wait Timer = RouterDeadInterval` (`40 s`) on broadcast links, and why do modern routed fabrics avoid broadcast segments altogether?

## Reference

- [RFC 2328 §7.2](https://www.rfc-editor.org/rfc/rfc2328#section-7.2): Designated Router role and adjacency reduction on broadcast networks
- [RFC 2328 §8.1](https://www.rfc-editor.org/rfc/rfc2328#section-8.1): Multicast `224.0.0.5` and `224.0.0.6` on broadcast links
- [RFC 2328 §9.2 & §9.4](https://www.rfc-editor.org/rfc/rfc2328#section-9.4): Wait Timer and non-preemptive DR/BDR election
- [RFC 2328 §10.4](https://www.rfc-editor.org/rfc/rfc2328#section-10.4): `AdjOK?` and why DROthers stop in `2-Way`
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux `network-instance protocols ospf` hierarchy
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): FRR `ospfd` neighbor and interface output
