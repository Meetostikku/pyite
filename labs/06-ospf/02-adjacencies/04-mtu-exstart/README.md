# Interface MTU mismatch in ExStart

## Scenario

In the last lab you configured the direct `r1–r2` `/31` link (`10.0.1.0/31`) as Open Shortest Path First version 2 (OSPFv2) `point-to-point`. Both routers passed `2-Way` and then froze in **`ExStart`**. In this lab you capture the repeating Database Description (DD) packets, find why both ends are stuck, fix the underlying Internet Protocol (IP) Interface Maximum Transmission Unit (MTU) on `r1`, and verify end-to-end loopback reachability across the whole Area 0 topology.

| Node | Platform | Loopback (Router ID) | Direct Point-to-Point (P2P) Interface | Current IP MTU |
|------|----------|----------------------|----------------------|----------------|
| `r1` | Nokia SR Linux | `10.255.0.1/32` (`system0`) | `e1-2` `10.0.1.0/31` → r2 | `1400` |
| `r2` | FRRouting (FRR) | `10.255.0.2/32` (`lo`) | `eth2` `10.0.1.1/31` → r1 | `1500` |

## Concepts for this lab

In `ospf-adjacencies-p2p` you configured `r1–r2` as `point-to-point` and watched both ends pass `2-Way` only to stall in `ExStart`; for the full neighbor state machine, read `ospf-reading-adjacencies-and-network-types`. This lab explains the **Database Description (DD) packet**, **Leader/Follower negotiation**, and the **Interface Maximum Transmission Unit (MTU) check**.

### Why OSPF checks MTU in ExStart

Older OSPF (Request for Comments (RFC) 1583) did not check MTU during peering. Two routers with mismatched MTUs reached `Full` happily — and then broke later whenever a large Link State Update (LSU) exceeded the smaller MTU and silently dropped.

**RFC 2328 §10.6** added a 16-bit **Interface MTU** field to every Database Description (DD) packet (Type 2, Appendix A.3.3) alongside three control flags (`I` Init, `M` More, `MS` Master/Slave — updated to **Leader/Follower** in RFC 9454) and a 32-bit `DD Sequence Number`.

```figure
type: header
title: OSPFv2 Database Description body (RFC 2328 Appendix A.3.3), as sent in ExStart
fields:
  - {name: Interface MTU, bits: 16, highlight: true, about: "Largest packet the sender's interface can carry without fragmenting"}
  - {name: DN, bits: 1, about: "Down bit: loop prevention for VPN routes"}
  - {name: O, bits: 1, about: "Opaque LSAs supported"}
  - {name: DC, bits: 1, about: "Demand circuits supported"}
  - {name: L, bits: 1, about: "Link-local signalling data follows"}
  - {name: "N/P", bits: 1, about: "N: NSSA-capable (Hello); P: translate to Type 5 (Type 7 LSA)"}
  - {name: MC, bits: 1, about: "Multicast extensions supported"}
  - {name: E, bits: 1, about: "External routing capable; 0 in a stub area or NSSA"}
  - {name: MT, bits: 1, about: "Multi-topology routing supported"}
  - {name: Reserved, short: Rsv, bits: 5, value: 0, about: "Unused, always zero"}
  - {name: I, bits: 1, value: 1, about: "Init: this is the first DD packet"}
  - {name: M, bits: 1, value: 1, about: "More: more DD packets follow"}
  - {name: MS, bits: 1, value: 1, about: "Master/Slave (Leader/Follower): 1 means the sender claims to lead the exchange"}
  - {name: DD Sequence Number, short: DD Seq, bits: 32, about: "Numbers each DD packet; the Leader chooses the start"}
  - {name: LSA Headers, bits: var, about: "20-byte headers listing the sender's LSAs (empty in ExStart)"}
```

### How `ExStart` and `Exchange` work step by step

When two neighbors enter `ExStart`, both send empty DD packets with `I=1, M=1, MS=1`, an initial sequence number, and their local Interface MTU. Two rules govern whether they advance to `Exchange`:

1. **Asymmetric MTU rejection:** If an incoming DD packet advertises an Interface MTU **larger** than the receiving interface can accept, the router silently drops the packet and increments its `Bad MTUs` counter. A smaller-or-equal MTU is accepted.
2. **Leader/Follower election:** The router with the **higher Router ID** becomes **Leader** and controls the `DD Sequence Number`. The Follower must accept the Leader's sequence number and reply with `I=0, MS=0` before either side enters `Exchange`.

Once in `Exchange`, the Leader sends DD packets carrying Link-State Advertisement (LSA) headers from its Link-State Database (LSDB) and increments the sequence number by `1` on each poll; the Follower acknowledges each packet by echoing that sequence number and attaching its own LSA headers. If either side does not receive an expected DD reply within **`RxmtInterval` (default `5 s`, RFC 2328 §9)**, it retransmits the last DD packet. After both clear `M=0`, any missing or newer LSAs are fetched via Link State Request and LSU packets in `Loading` until both reach `Full`.

```mermaid
sequenceDiagram
  participant A as Router A (RID 10.0.0.1, MTU 1400)
  participant B as Router B (RID 10.0.0.2, MTU 1500)
  B->>A: DD (I=1, M=1, MS=1, MTU 1500)
  Note over A: 1500 > 1400 -> drop! Bad MTUs++
  A->>B: DD (I=1, M=1, MS=1, MTU 1400)
  Note over B: 1400 <= 1500 OK, but B is Leader (waits for I=0, MS=0)
  Note over A,B: Both retransmit every 5 s (RxmtInterval) in ExStart
```

### Reading `show ... ospf neighbor detail` on SR Linux

In `show network-instance default protocols ospf neighbor detail`, `Neighbor State: exstart` shows the stuck Finite State Machine (FSM) state, and a steadily rising **`Bad MTUs`** counter (incrementing every 5-second `RxmtInterval`) proves the router is dropping incoming DD packets whose advertised MTU exceeds its own `ip-mtu`. On FRR, `show ip ospf neighbor` shows `ExStart/-`, while `show ip ospf interface eth2` confirms the local `MTU 1500 bytes`.

## Before you start

- `ospf-adjacencies-p2p`: point-to-point OSPF configuration on `r1–r2`.

## Interface MTU mismatch in `ExStart`

Right now `r1 ethernet-1/2.0` has `ip-mtu 1400`, while `r2 eth2` has Internet Protocol (IP) MTU `1500`:

1. `r1` (`1400`) receives `r2`'s DD packet advertising `Interface MTU: 1500`. Because `1500 > 1400`, `r1` drops it and increments `Bad MTUs`.
2. `r2` (`1500`) receives `r1`'s DD packet advertising `Interface MTU: 1400`. `1400 <= 1500` passes the MTU check!
3. Yet `r2` **still stays in `ExStart`** because `r2` has the higher Router ID (`10.255.0.2 > 10.255.0.1`). As **Leader**, `r2` waits for `r1` to echo its sequence number (`I=0, MS=0`). Because `r1` keeps dropping `r2`'s packets, `r1` never replies and both retransmit `I|M|MS` every 5 seconds forever.

```show
title: "MTU mismatch loop in ExStart on r1–r2"
text: "Live mode captures the repeating DB Description packets on r1:e1-2 every 5 s before Task 1. Simulate shows r1 rejecting r2's MTU 1500 packet while r2 waits for r1 to accept it as Leader."
live: {link: "r1:e1-2", filter: "proto 89", match: "DB Description", label: "DD (ExStart)", color: "#c92a2a"}
simulate:
  - {from: r2, to: r1, label: "DD (I|M|MS, MTU 1500) ✗ drop", at: 0, every: 5, count: 3, color: "#c92a2a"}
  - {from: r1, to: r2, label: "DD (I|M|MS, MTU 1400)", at: 0.4, every: 5, count: 3, color: "#1c7ed6"}
```

Confirm both clues before fixing the link: open **Capture** on `r1:e1-2` (**OSPF** preset) to see `Interface MTU: 1500` vs `Interface MTU: 1400` repeating every 5 seconds, and check `Bad MTUs` on `r1`:

```on:r1
show network-instance default protocols ospf neighbor detail
info from state interface ethernet-1/2 subinterface 0 ip-mtu
```

```vendors
ios-xe:
  cmd: show ip ospf neighbor detail
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
junos:
  cmd: show ospf neighbor detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/ospf/topics/ref/command/show-ospf-ospf3-neighbor.html
sros:
  cmd: show router ospf neighbor detail
  doc: https://infocenter.nokia.com/public/7750SR160R4A/topic/com.sr.unicast/html/ospf_show_cli.html
```

```text
Neighbor Rtr Id : 10.255.0.2 Interface: ethernet-1/2.0
Neighbor State   : exstart
Bad MTUs         : 11
```

**Predict.** When you raise `r1 ethernet-1/2.0` `ip-mtu` to `1500`, which router will act as Leader during `ExStart`, and how fast will the adjacency move from `ExStart` to `Full`?

**Task 1.** Fix the actual IP MTU on `r1` (`ethernet-1/2.0`) to `1500` so both ends of `r1–r2` match (do not mask the problem with `mtu-ignore`):

```on:r1
enter candidate
set / interface ethernet-1/2 subinterface 0 ip-mtu 1500
commit now
```

Verify that `r1–r2` reaches `full` / `Full/-` and run **Ping all loopbacks from r1** in the **Tests** panel:

```on:r1
show network-instance default protocols ospf neighbor
show network-instance default route-table ipv4-unicast summary
```

```on:r2
show ip ospf neighbor
```

### What happened

Raising `ip-mtu` to `1500` updated SR Linux's OSPF MTU immediately. `r1` accepted `r2`'s next `Interface MTU: 1500` DD packet, acknowledged `r2` as Leader (`10.255.0.2 > 10.255.0.1`), and both routers marched from `ExStart` to `Full` in under a second.

Fixing the real MTU beats adding `ip ospf mtu-ignore` because `mtu-ignore` only silences the control-plane check — large LS Updates or 1500-byte data packets with Don't Fragment set would still black-hole on the 1400-byte link.

<details class="deeper"><summary>Going deeper: containerlab veth MTU and default link costs</summary>

- **Containerlab veth MTU vs SR Linux `ip-mtu`:** Linux veth links created by containerlab default to MTU `9500`, whereas SR Linux 25.10 defaults to `ip-mtu 1500`. Without setting FRR interfaces to MTU `1500` at boot in `series.yaml`, every SR Linux ↔ FRR adjacency would immediately stall in `ExStart`.
- **Default link cost:** In `show ... ospf interface`, SR Linux shows `Oper Metric: 16` while FRR shows `Cost: 10`; we explain reference bandwidth and Shortest Path First (SPF) cost calculation in the `ospf-lsdb-spf` series.

</details>

> **Think about it:** If `r1` had Router ID `10.255.0.99` (higher than `r2`'s `10.255.0.2`) while still having MTU `1400` vs `1500`, what two states would `r1` and `r2` get stuck in instead of `ExStart` / `ExStart`?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-adjacencies-mtu-exstart
```

## Security lens

- Masking an MTU mismatch with `mtu-ignore` hides a broken data plane and can be exploited to cause silent fragmentation drops or stall Link-State Database (LSDB) synchronization once an area grows large enough to send full-MTU LS Updates.
- An attacker on a shared link can also flood bogus DD packets with oversized MTU fields to churn `Bad MTUs` counters and disrupt adjacency bring-up.
- Notice it: `show network-instance default protocols ospf neighbor detail` (SR Linux) shows rising `Bad MTUs`, and `show ip ospf neighbor` (FRR) stays stuck in `ExStart`.
- Stop it: authenticate OSPF packets and verify end-to-end Path MTU with `ping -M do -s 1472` rather than bypassing the RFC 2328 MTU check.

## Further consideration

1. Describe two concrete ways `ip ospf mtu-ignore` can later break either the OSPF control plane (as the LSDB grows) or the data plane (Path MTU Discovery, tunnels, Multiprotocol Label Switching (MPLS) labels).
2. Why does RFC 2328 §10.6 reject a DD packet only when the neighbor's MTU is *larger* than the local interface MTU, rather than requiring strict equality?

## Reference

- [RFC 2328 §10.6](https://www.rfc-editor.org/rfc/rfc2328#section-10.6): Receiving Database Description packets and Interface MTU rejection
- [RFC 2328 Appendix A.3.3](https://www.rfc-editor.org/rfc/rfc2328#appendix-A.3.3): Database Description packet wire format
- [RFC 9454](https://www.rfc-editor.org/rfc/rfc9454): Update to OSPF terminology (Leader/Follower for Master/Slave)
- [Nokia SR Linux 25.10 OSPF Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux `ip-mtu` and OSPF neighbor detail
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): FRR `ospfd` MTU detection
