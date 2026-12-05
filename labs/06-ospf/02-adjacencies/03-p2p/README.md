# Point-to-point network type on transit links

## Scenario

All four routers are now running Open Shortest Path First version 2 (OSPFv2) on the shared Area 0 Ethernet Local Area Network (LAN). `r1` (Nokia SR Linux) and `r2` (FRRouting (FRR)) also have a direct `/31` Ethernet cable (`10.0.1.0/31`) between them that is not yet in OSPF. In this lab you enable OSPF on that direct link as **point-to-point** so both routers skip Designated Router (DR) election — and discover a surprise waiting in the next state.

| Node | Platform | Loopback (Router ID) | Direct P2P Interface |
|------|----------|----------------------|----------------------|
| `r1` | SR Linux | `10.255.0.1/32` (`system0`) | `e1-2` `10.0.1.0/31` → r2 |
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `eth2` `10.0.1.1/31` → r1 |

## Concepts for this lab

In `ospf-adjacencies-dr-bdr` you watched four routers elect a Designated Router (DR) and Backup Designated Router (BDR) on a shared Ethernet Local Area Network (LAN); for the full overview of OSPF network types, read `ospf-reading-adjacencies-and-network-types`. This lab adds the **`point-to-point`** network type, explains how it changes both adjacency bring-up and Link-State Advertisement (LSA) graph representation, and shows why every dedicated two-router transit link should use it.

### Broadcast vs point-to-point on Ethernet

Ethernet interfaces default to OSPF network type **`broadcast`**, even when a cable connects just two routers on a `/31` subnet (Request for Comments (RFC) 3021). Leaving a two-router link as `broadcast` has three concrete costs:

- **Wait Timer delay:** When the first router comes up alone on a broadcast segment, it sits in `Waiting` for `40` seconds (`RouterDeadInterval`, RFC 2328 §9.2) before electing itself DR.
- **Extra Link-State Advertisement (LSA) overhead:** The DR must originate a Type 2 Network-LSA for a segment with only two endpoints, bloating the Link-State Database (LSDB) and adding an extra pseudonode vertex to Shortest Path First (SPF).
- **Network-mask strictness:** Broadcast links reject Hellos whose Network Mask does not match (RFC 2328 §10.5), whereas point-to-point links skip the mask check.

Setting **`point-to-point`** on both ends tells OSPF there are only two routers on the wire. Both sides set `DR = 0.0.0.0` and `BDR = 0.0.0.0`, skip the 40-second Wait Timer, send every OSPF packet directly to multicast **`224.0.0.5` (AllSPFRouters)** (RFC 2328 §8.1), and move straight from `2-Way` to `ExStart`.

Inside the Type 1 Router-LSA, a point-to-point link eliminates the Type 2 Network-LSA entirely. Instead, each router advertises two link entries in its own Router-LSA (RFC 2328 §12.4.1.1): a **Type 1 (point-to-point)** link whose Link ID is the neighbor's Router ID and Link Data is the local interface Internet Protocol (IP) address, plus a **Type 3 (stub network)** link carrying the interface's IP subnet and mask.

```mermaid
flowchart LR
  subgraph Broadcast["Broadcast (3 vertices)"]
    direction LR
    B1["Router A"] --- N["Network-LSA<br/>(DR pseudonode)"] --- B2["Router B"]
  end
  subgraph P2P["Point-to-point (2 vertices)"]
    direction LR
    P1["Router A"] --- P2["Router B"]
  end
```

### Why both ends must match

Be careful to configure **both** ends as `point-to-point`. Because `broadcast` and `point-to-point` share default `10 s` Hello and `40 s` Dead timers, a mismatched pair still exchanges Hellos, completes Database Description (DD) exchange, and reaches **`Full`**!

Yet the two routers describe incompatible graphs in the LSDB. For example, if Router A (`broadcast`) elects itself DR, it advertises a **Type 2 (transit network)** link pointing to a Network-LSA whose attached-router list contains only itself, while Router B (`point-to-point`) advertises a **Type 1 (point-to-point)** link pointing directly to Router A's Router ID. When SPF runs its mandatory two-way connectivity check (RFC 2328 §16.1), neither vertex points back to the other through matching link types, so SPF silently installs **zero** routes across the link.

### Reading `show ip ospf neighbor` and `interface` on point-to-point links

On a point-to-point link, FRR `show ip ospf neighbor` prints **`-`** for the DR/BDR role (for example `ExStart/-` or `Full/-`), and `RXmtL` / `RqstL` / `DBsmL` report how many LSAs sit on the retransmission, request, and database-summary lists. In `show ip ospf interface eth2`, look for `Network Type POINTOPOINT`, `State Point-To-Point`, and `No backup designated router`. On SR Linux, `show network-instance default protocols ospf neighbor` prints lowercase state (`exstart`, `full`) and `show ... ospf interface` confirms `Interface Type: point-to-point`.

## Before you start

- `ospf-adjacencies-dr-bdr`: broadcast networks, DR/BDR election, and the Wait Timer.

## Point-to-point network type on transit links

```show
title: "Point-to-point bring-up on r1–r2 (10.0.1.0/31)"
text: "Simulate shows a clean P2P handshake skipping DR election. Watch what actually happens in Task 1 when you run Live mode on r1:e1-2."
live: {link: "r1:e1-2", filter: "proto 89", match: "Hello|DB Description", label: "OSPF P2P", color: "#1c7ed6"}
simulate:
  - {from: r1, to: r2, label: "Hello → 224.0.0.5 (DR=0.0.0.0)", at: 0, color: "#1c7ed6"}
  - {from: r2, to: r1, label: "Hello → 224.0.0.5 (2-Way)", at: 0.8, color: "#1c7ed6"}
  - {from: r1, to: r2, label: "DB Desc → 224.0.0.5 (ExStart)", at: 1.6, color: "#2b8a3e"}
  - {from: r2, to: r1, label: "DB Desc → 224.0.0.5 (ExStart)", at: 2.0, color: "#2b8a3e"}
```

**Predict.** Once you enable OSPF `point-to-point` on both `r1 ethernet-1/2.0` and `r2 eth2`, what DR/BDR role will `show ip ospf neighbor` display on `r2`, and will the adjacency wait 40 seconds before starting Database Description (DD) exchange?

**Task 1.** Enable OSPFv2 Area `0.0.0.0` with network type **`point-to-point`** on both ends of `r1–r2` (`r1 ethernet-1/2.0` and `r2 eth2`):

```on:r1
enter candidate
set / network-instance default protocols ospf instance main area 0.0.0.0 interface ethernet-1/2.0 interface-type point-to-point
commit now
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet2
     ip ospf 1 area 0
     ip ospf network point-to-point
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
junos:
  cmd: set protocols ospf area 0.0.0.0 interface ge-0/0/1.0 interface-type p2p
  doc: https://juniper.net/documentation/us/en/software/junos/ospf/topics/ref/statement/interface-edit-protocols-ospf.html
sros:
  cmd: /configure router "Base" ospf 0 area 0.0.0.0 interface "to-r2" interface-type point-to-point
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

```on:r2
configure terminal
interface eth2
 ip ospf area 0.0.0.0
 ip ospf network point-to-point
exit
end
```

Wait 10–15 seconds and check the new adjacency on `r1` and `r2`:

```on:r1
show network-instance default protocols ospf neighbor
```

```on:r2
show ip ospf neighbor
show ip ospf interface eth2
```

Something is wrong: `r1–r2` (`10.0.1.0/31`) did **not** reach `Full` — both routers are stuck in **`exstart`** / **`ExStart/-`**!

```text
Neighbor ID     Pri State           Up Time         Dead Time Address         Interface                        RXmtL RqstL DBsmL
10.255.0.1        1 ExStart/-       13.061s           37.130s 10.0.1.0        eth2:10.0.1.1                        0     0     0
```

### What happened

Setting `point-to-point` worked as designed: `r2` reports `State Point-To-Point`, `No backup designated router`, and `-` for the neighbor role, and both routers skipped the Wait Timer and passed `2-Way` immediately. They stopped at the next gate in the neighbor state machine: **`ExStart`**, where OSPF checks the **Interface Maximum Transmission Unit (MTU)** — which you will diagnose and fix in the next lab.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-adjacencies-p2p
```

## Security lens

- Point-to-point links shrink the attack surface compared to shared LANs because there is no switch fabric for a third host to plug into, and no DR election to hijack.
- However, a misconfigured or tampered network type (one side `point-to-point`, the other `broadcast`) creates a silent black hole where monitoring sees `Full` adjacencies while SPF installs no routes across the link.
- Notice it: `show ip ospf interface eth2` (FRR) or `show network-instance default protocols ospf interface detail` (SR Linux) shows the active network type; compare both ends.
- Stop it: enforce identical `point-to-point` configuration on both ends via automation/templates and authenticate OSPF packets even on dedicated transit cables.

## Further consideration

1. Because `broadcast` and `point-to-point` share default `10 s / 40 s` timers, a mismatched pair still reaches `Full`. Explain at the Link-State Advertisement (LSA) level why neither router installs routes across the link.
2. When a `/31` Ethernet transit link is left as `broadcast` instead of `point-to-point`, what concrete costs does it add to the Link-State Database (LSDB) and to failover time?

## Reference

- [RFC 2328 §8.1](https://www.rfc-editor.org/rfc/rfc2328#section-8.1): Multicast `224.0.0.5` on point-to-point links
- [RFC 2328 §9.2](https://www.rfc-editor.org/rfc/rfc2328#section-9.2): Skipping the Wait Timer on point-to-point interfaces
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux `interface-type point-to-point`
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): FRR `ip ospf network point-to-point`
