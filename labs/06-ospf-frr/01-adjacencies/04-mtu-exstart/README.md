# Interface MTU mismatch in ExStart

## Scenario

In the last lab you configured the direct `r1–r2` `/31` link (`10.0.1.0/31`) as Open Shortest Path First version 2 (OSPFv2) `point-to-point`. Both routers passed `2-Way` and then froze in **`ExStart`**. In this lab you capture the repeating Database Description (DD) packets, find why both ends are stuck, fix the underlying Interface Maximum Transmission Unit (MTU) on `r1`, and verify end-to-end loopback reachability across the whole Area 0 topology.

| Node | Platform | Loopback (Router ID) | Direct Point-to-Point (P2P) Interface | Current MTU |
|------|----------|----------------------|----------------------|----------------|
| `r1` | FRRouting (FRR) | `10.255.0.1/32` (`lo`) | `eth2` `10.0.1.0/31` → r2 | `1400` |
| `r2` | FRR | `10.255.0.2/32` (`lo`) | `eth2` `10.0.1.1/31` → r1 | `1500` |

## Concepts for this lab

In `ospf-adjacencies-p2p-frr` you configured `r1–r2` as `point-to-point` and watched both ends pass `2-Way` only to stall in `ExStart`; for the full neighbor state machine, read `ospf-reading-adjacencies-and-network-types`. This lab explains the **Database Description (DD) packet**, **Leader/Follower negotiation**, and the **Interface Maximum Transmission Unit (MTU) check**.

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

1. **Asymmetric MTU rejection:** If an incoming DD packet advertises an Interface MTU **larger** than the receiving interface can accept, the router silently drops the packet. A smaller-or-equal MTU is accepted. Some implementations count these drops (a `Bad MTUs` counter on some vendors); FRR keeps no counter and logs nothing at the default log level, so the packet capture is your proof.
2. **Leader/Follower election:** The router with the **higher Router ID** becomes **Leader** and controls the `DD Sequence Number`. The Follower must accept the Leader's sequence number and reply with `I=0, MS=0` before either side enters `Exchange`.

Once in `Exchange`, the Leader sends DD packets carrying Link-State Advertisement (LSA) headers from its Link-State Database (LSDB) and increments the sequence number by `1` on each poll; the Follower acknowledges each packet by echoing that sequence number and attaching its own LSA headers. If either side does not receive an expected DD reply within **`RxmtInterval` (default `5 s`, RFC 2328 §9)**, it retransmits the last DD packet. After both clear `M=0`, any missing or newer LSAs are fetched via Link State Request and LSU packets in `Loading` until both reach `Full`.

```mermaid
sequenceDiagram
  participant A as Router A (RID 10.0.0.1, MTU 1400)
  participant B as Router B (RID 10.0.0.2, MTU 1500)
  B->>A: DD (I=1, M=1, MS=1, MTU 1500)
  Note over A: 1500 > 1400 -> drop!
  A->>B: DD (I=1, M=1, MS=1, MTU 1400)
  Note over B: 1400 <= 1500 OK, but B is Leader (waits for I=0, MS=0)
  Note over A,B: Both retransmit every 5 s (RxmtInterval) in ExStart
```

### Reading FRR's `ExStart` clues

FRR spreads the evidence over three commands, so read them together:

- `show ip ospf neighbor` prints **`ExStart/-`** for the `eth2` neighbor, and its `Up Time` keeps growing while the state never changes. The Finite State Machine (FSM) is stuck, not flapping.
- `show ip ospf interface eth2` prints the MTU `ospfd` puts in its own DD packets (**`MTU 1400 bytes`** on `r1`, `1500` on `r2`), `MTU mismatch detection: enabled` (the check is on), and **`Adjacent neighbor count is 0`**: the neighbor is known but not adjacent.
- `show ip ospf neighbor 10.255.0.2 detail` prints **`Thread Database Description Retransmision on`** for the `eth2` neighbor: the 5-second DD retransmit timer is running because no reply ever arrives. (The typo `Retransmision` is FRR's own.)

The capture ties it together: the same `DD Flags [Init, More, Master]` packets repeat every 5 seconds from both ends.

## Before you start

- `ospf-adjacencies-p2p-frr`: point-to-point OSPF configuration on `r1–r2`.

## Interface MTU mismatch in `ExStart`

Right now the Linux interface `r1 eth2` has MTU `1400`, while `r2 eth2` has MTU `1500`. FRR's `ospfd` takes the Interface MTU straight from the kernel interface (there is no separate OSPF MTU knob):

1. `r1` (`1400`) receives `r2`'s DD packet advertising `Interface MTU: 1500`. Because `1500 > 1400`, `r1` drops it.
2. `r2` (`1500`) receives `r1`'s DD packet advertising `Interface MTU: 1400`. `1400 <= 1500` passes the MTU check!
3. Yet `r2` **still stays in `ExStart`** because `r2` has the higher Router ID (`10.255.0.2 > 10.255.0.1`). As **Leader**, `r2` waits for `r1` to echo its sequence number (`I=0, MS=0`). Because `r1` keeps dropping `r2`'s packets, `r1` never replies and both retransmit `I|M|MS` every 5 seconds forever.

```show
title: "MTU mismatch loop in ExStart on r1–r2"
text: "Live mode captures the repeating DB Description packets on r1:eth2 every 5 s before Task 1. Simulate shows r1 rejecting r2's MTU 1500 packet while r2 waits for r1 to accept it as Leader."
live: {link: "r1:eth2", filter: "proto 89", match: "DB Description", label: "DD (ExStart)", color: "#c92a2a"}
simulate:
  - {from: r2, to: r1, label: "DD (I|M|MS, MTU 1500) ✗ drop", at: 0, every: 5, count: 3, color: "#c92a2a"}
  - {from: r1, to: r2, label: "DD (I|M|MS, MTU 1400)", at: 0.4, every: 5, count: 3, color: "#1c7ed6"}
```

Confirm both clues before fixing the link: open **Capture** on `r1:eth2` (**OSPF** preset) to see `MTU: 1500` vs `MTU: 1400` in the DD packets repeating every 5 seconds, then compare the MTU each end uses and the stuck neighbor:

```on:r1
show ip ospf interface eth2
show ip ospf neighbor
show ip ospf neighbor 10.255.0.2 detail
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
    10.0.1.0 > 224.0.0.5: OSPFv2, Database Description, length 32
	Options [External], DD Flags [Init, More, Master], MTU: 1400, Sequence: 0x510bdb67
    10.0.1.1 > 224.0.0.5: OSPFv2, Database Description, length 32
	Options [External], DD Flags [Init, More, Master], MTU: 1500, Sequence: 0x58fd4e23
```

The `eth2` entry of `show ip ospf neighbor 10.255.0.2 detail` on `r1` (the first entry is the same neighbor on `eth1`) shows the stuck state and the running DD retransmit timer:

```text
 Neighbor 10.255.0.2, interface address 10.0.1.1
    In the area 0.0.0.0 via interface eth2 local interface IP 10.0.1.0
    Neighbor priority is 1, State is ExStart/-, Role is DROther,    2 state changes
    0 LSA retransmissions
    Most recent state change statistics:
      Progressive change 52.750s ago
    No designated router on this network
    No backup designated router on this network
    Options 2 *|-|-|-|-|-|E|-
    Dead timer due in 37.253s
    Database Summary List 0
    Link State Request List 0
    Link State Retransmission List 0
    Thread Inactivity Timer on
    Thread Database Description Retransmision on
```

**Predict.** When you raise `r1 eth2`'s MTU to `1500`, which router will act as Leader during `ExStart`, and how fast will the adjacency move from `ExStart` to `Full`?

**Task 1.** In `r1`'s Linux shell, fix the actual interface MTU on `eth2` to `1500` so both ends of `r1–r2` match (do not mask the problem with `mtu-ignore`):

```sh on:r1
ip link set eth2 mtu 1500
```

Verify that `r1–r2` reaches `Full/-` and run **Ping all loopbacks from r1** in the **Tests** panel:

```on:r1
show ip ospf neighbor
show ip route ospf
```

```on:r2
show ip ospf neighbor
```

### What happened

Zebra told `ospfd` about the new MTU at once, and `ospfd` reset the interface: the `eth2` neighbor starts over from `Down` (its `Up Time` restarts near zero). This time `r1` accepted `r2`'s `MTU: 1500` DD packet, acknowledged `r2` as Leader (`10.255.0.2 > 10.255.0.1`), and both routers marched from `ExStart` to `Full` in about a second.

Fixing the real MTU beats adding `ip ospf mtu-ignore` (FRR's `MTU mismatch detection: enabled` line in `show ip ospf interface` turns off) because `mtu-ignore` only silences the control-plane check — large LS Updates or 1500-byte data packets with Don't Fragment set would still black-hole on the 1400-byte link.

<details class="deeper"><summary>Going deeper: containerlab veth MTU and default link costs</summary>

- **Containerlab veth MTU:** Linux veth links created by containerlab default to MTU `9500`. This lab sets every router interface to `1500` at boot (the `exec:` lines in `series.yaml`) except `r1 eth2`, which it sets to `1400` on purpose. Any two OSPF routers whose interface MTUs differ stall in `ExStart` the same way.
- **Default link cost:** `show ip ospf interface` shows `Cost: 10` on every link; the `ospf-lsdb-spf-frr` series explains where that number comes from (reference bandwidth and interface bandwidth).

</details>

> **Think about it:** If `r1` had Router ID `10.255.0.99` (higher than `r2`'s `10.255.0.2`) while still having MTU `1400` vs `1500`, what two states would `r1` and `r2` get stuck in instead of `ExStart` / `ExStart`?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-adjacencies-mtu-exstart-frr
```

## Security lens

- Masking an MTU mismatch with `mtu-ignore` hides a broken data plane and can be exploited to cause silent fragmentation drops or stall Link-State Database (LSDB) synchronization once an area grows large enough to send full-MTU LS Updates.
- An attacker on a shared link can also flood bogus DD packets with oversized MTU fields to keep neighbors stuck in `ExStart` and disrupt adjacency bring-up.
- Notice it: `show ip ospf neighbor` stays stuck in `ExStart`, and a capture shows DD packets with different `MTU:` values from each end.
- Stop it: authenticate OSPF packets and verify end-to-end Path MTU with `ping -M do -s 1472` rather than bypassing the RFC 2328 MTU check.

## Further consideration

1. Describe two concrete ways `ip ospf mtu-ignore` can later break either the OSPF control plane (as the LSDB grows) or the data plane (Path MTU Discovery, tunnels, Multiprotocol Label Switching (MPLS) labels).
2. Why does RFC 2328 §10.6 reject a DD packet only when the neighbor's MTU is *larger* than the local interface MTU, rather than requiring strict equality?

## Reference

- [RFC 2328 §10.6](https://www.rfc-editor.org/rfc/rfc2328#section-10.6): Receiving Database Description packets and Interface MTU rejection
- [RFC 2328 Appendix A.3.3](https://www.rfc-editor.org/rfc/rfc2328#appendix-A.3.3): Database Description packet wire format
- [RFC 9454](https://www.rfc-editor.org/rfc/rfc9454): Update to OSPF terminology (Leader/Follower for Master/Slave)
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): FRR `ospfd` MTU detection and `ip ospf mtu-ignore`
