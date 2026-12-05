# Hierarchical levels, the ATT bit, and suboptimal exits

## Scenario

An enterprise campus runs a stub **Level 1 (L1)** area (`49.0001`) anchored by access router `r1` (Nokia Service Router Linux, SR Linux) and host `h1` (`192.168.1.10/24`). Two dual-level border routers — `r2` and `r3` (both SR Linux) — connect Area `49.0001` to a **Level 2 (L2)** backbone (`49.0002`) represented by `r4` (FRRouting, FRR) and server `h2` (`192.168.2.10/24`).

Inside Area `49.0001`, `r2` is closer to `r1` (`metric 10` vs `20` to `r3`), while on the backbone `r2–r4` is a slow backup Wide Area Network (WAN, `metric 100`) and `r3–r4` is fast fiber (`metric 10`). At startup `r1` and `r4` already run Intermediate System to Intermediate System (IS-IS); in this lab you bring up `r2` and `r3` as L1/L2 borders and watch how the Attached (ATT) bit default route creates a suboptimal exit.

| Node | Platform | Role | Network Entity Title (NET) | Transit interfaces |
|------|----------|------|-----|--------------------|
| `r1` | SR Linux | L1 (`49.0001`) | `49.0001.0000.0000.0001.00` | `e1-1` `10.0.1.0/31` → r2 (m10), `e1-2` `10.0.2.0/31` → r3 (m20) |
| `r2` | SR Linux | L1/L2 (`49.0001`) | `49.0001.0000.0000.0002.00` | `e1-1` `10.0.1.1/31` → r1 (L1 m10), `e1-2` `10.0.3.0/31` → r4 (L2 m100) |
| `r3` | SR Linux | L1/L2 (`49.0001`) | `49.0001.0000.0000.0003.00` | `e1-1` `10.0.2.1/31` → r1 (L1 m20), `e1-2` `10.0.4.0/31` → r4 (L2 m10) |
| `r4` | FRR | L2 (`49.0002`) | `49.0002.0000.0000.0004.00` | `eth1` `10.0.3.1/31` → r2 (L2 m100), `eth2` `10.0.4.1/31` → r3 (L2 m10) |

## Concepts for this lab

This is the first lab in the IS-IS hierarchy series. For the complete deep dive on levels, area borders, and route leaking, see the reading lesson `isis-reading-levels-hierarchy`; everything you need for this lab is taught below.

**Why two levels exist, and why borders sit on links.** In a flat Level 2 network, every link flap anywhere floods a Link State Protocol Data Unit (LSP) to every router and triggers Shortest Path First (SPF) everywhere. Splitting the domain into **Level 1 (L1)** local areas linked by a contiguous **Level 2 (L2)** backbone isolates local churn: if a link flaps inside Area `49.0001`, only L1 LSPs flood inside `49.0001`, and backbone router `r4` never even sees the topology edge (Request for Comments, RFC 1195 §3.2 & §4).

Unlike Open Shortest Path First (OSPF) — where an Area Border Router (ABR) sits *inside* two areas at once by assigning interfaces to Area 0 and Area 1 — an IS-IS router's Network Entity Title (NET) places the **entire router** in one Area ID (`49.0001` on `r2` and `r3`, `49.0002` on `r4`). Area boundaries therefore sit **on the links** (`r2–r4` and `r3–r4`) between routers. Because a router belongs to one area, the L2 backbone must form an unbroken chain of L2 or L1/L2 routers connecting every area.

**Two separate LSDBs and adjacency rules.** An **L1/L2** border router maintains two completely independent Link-State Databases (LSDBs) and runs two separate SPF trees — one for Level 1, one for Level 2. Adjacency rules enforce the boundary:
- **Level 1 adjacencies** require matching Area IDs (`49.0001` ↔ `49.0001`), so `r1` can only peer with `r2` and `r3`.
- **Level 2 adjacencies** ignore Area IDs (`49.0001` ↔ `49.0002`), letting the backbone stitch different areas together.
- **Per-interface level restriction:** Two L1/L2 routers in the same area would form *both* L1 and L2 adjacencies unless you disable the unneeded level per interface (which is why Tasks 1–2 set `level 2 disable true` toward `r1` and `level 1 disable true` toward `r4`).

By default, **L1→L2 prefix propagation is automatic**: `r2` and `r3` copy every L1 prefix (`192.168.1.0/24`) into their L2 LSPs alongside each border's L1 cost to reach it (`20` on `r2`, `30` on `r3`), so `r4` learns the full end-to-end cost (`10 + 20 + 10 = 40` via `r3`). **L2→L1 propagation does not happen by default**, keeping L1 routing tables small — just like OSPF totally stubby areas.

**The Attached (ATT) bit and suboptimal exits.** Because L1 routers hold no L2 prefixes, International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.2.9 (RFC 1142 §7.2.9) defines the **ATT bit** (`attached-default`) in the Level 1 LSP header flags byte. An L1/L2 router sets `ATT = 1` **if and only if** it has an active Level 2 adjacency to a *different* Area ID — preventing an isolated border from attracting traffic into a blackhole.

Every L1 router (`r1`) then installs `0.0.0.0/0` pointing to its **nearest** `ATT = 1` border in L1 — like taking the nearest highway on-ramp without checking whether traffic is gridlocked beyond it. Here, `r2` is closer in L1 (`metric 10` vs `20` to `r3`), so `r1` installs `0.0.0.0/0` via `r2`, completely blind to `r2–r4`'s slow metric-100 WAN (`10 + 100 + 10 = 120` outbound vs `40` return via `r3`).

In `show` output on `r1`, `show network-instance default protocols isis database` displays `attached-default` on `r2` and `r3`'s L1 LSPs, and `show network-instance default route-table ipv4-unicast summary` shows `0.0.0.0/0` pointing to `10.0.1.1` (`r2`). Meanwhile, `show ip route isis` on `r4` installs `192.168.1.0/24 [115/40]` via `10.0.4.0` (`r3`), creating the asymmetric forward/return split you will observe with `traceroute` and fix with route leaking in the next lab.

```figure
type: header
title: "LSP flags byte (ISO/IEC 10589), in the Level 1 LSPs of r2 and r3"
width: 8
fields:
  - {name: "Partition Repair", short: "P", bits: 1, about: "Whether the router supports repairing a partitioned Level 1 area"}
  - {name: "ATT Error", bits: 1, about: "Attached via the error metric; IP routers do not use it"}
  - {name: "ATT Expense", bits: 1, about: "Attached via the expense metric; IP routers do not use it"}
  - {name: "ATT Delay", bits: 1, about: "Attached via the delay metric; IP routers do not use it"}
  - {name: "ATT Default", bits: 1, value: 1, highlight: true, about: "Attached via the default metric: this router reaches other areas through Level 2"}
  - {name: "LSP Database Overload", short: "OL", bits: 1, about: "Overload: other routers must not send transit traffic through this router"}
  - {name: "IS Type", bits: 2, about: "Level of the originating router: 1 means Level 1, 3 means Level 2"}
```

```mermaid
flowchart LR
  r1["r1 (L1)"] ---|"L1 m10"| r2["r2 (L1/L2, ATT=1)"]
  r1 ---|"L1 m20"| r3["r3 (L1/L2, ATT=1)"]
  r2 ---|"L2 m100 (WAN)"| r4["r4 (L2, Area 49.0002)"]
  r3 ---|"L2 m10 (fiber)"| r4
```

## Before you start

- `isis-reading-levels-hierarchy`: L1/L2 hierarchy, link-based borders, ATT bit, and suboptimal exits.
- `isis-broadcast-dis-p2p-over-lan`: IS-IS Level 2 LSPs, wide metrics, and point-to-point circuits on SR Linux and FRR.

## Building the L1/L2 boundary and observing the ATT bit

<details class="deeper"><summary>Going deeper: L1/L2 compatibility matrix and ATT-bit container note</summary>

| Peer A | Peer B | Area IDs must match? | Adjacency formed |
|---|---|---|---|
| L1 | L1 or L1/L2 | **Yes** | Level 1 only |
| L2 | L2 or L1/L2 | **No** | Level 2 only |
| L1/L2 | L1/L2 (same Area) | Same area | Both L1 and L2 (unless restricted per interface) |
| L1/L2 | L1/L2 (different Area) | Different area | Level 2 only |
| L1 | L2 | — | **None** (incompatible levels) |

On SR Linux, `mgmt0` lives in `network-instance mgmt`, so `default` installs IS-IS's ATT-bit `0.0.0.0/0` as active immediately. On FRR containers, Docker's `eth0` installs a kernel `0.0.0.0/0` (Administrative Distance, AD `0`) in the default Virtual Routing and Forwarding (VRF) table, shadowing IS-IS's `0.0.0.0/0` (AD `115`) in the Forwarding Information Base (FIB).

</details>

```show
title: Suboptimal ATT-bit exit (north) vs optimal return path (south)
text: After Tasks 1 and 2, r1's ATT-bit default route sends h1 → h2 over r2–r4 (cost 120) while r4 returns via r3 (cost 40).
simulate:
  - {path: [h1, r1, r2, r4, h2], label: "h1 → h2 via 0.0.0.0/0 (cost 120)", color: "#e8590c", every: 3.5}
  - {path: [h2, r4, r3, r1, h1], label: "h2 → h1 via L2 route (cost 40)", color: "#c2255c", every: 3.5, at: 1.6}
```

**Predict.** Before configuring `r2` and `r3`, predict how many LSPs `r2` will hold in Level 1 versus Level 2, which next hop `r1` will install for `0.0.0.0/0`, and which path **Traceroute h1 → h2** versus **Traceroute h2 → h1** will take.

**Task 1.** On `r2` (SR Linux), configure IS-IS `L1L2` in Area `49.0001` (`49.0001.0000.0000.0002.00`), passive `system0.0`, `ethernet-1/1.0` L1-only with metric `10` (toward `r1`), and `ethernet-1/2.0` L2-only with metric `100` (toward `r4`):

```on:r2
enter candidate
set / network-instance default protocols isis instance core admin-state enable
set / network-instance default protocols isis instance core level-capability L1L2
set / network-instance default protocols isis instance core net [ 49.0001.0000.0000.0002.00 ]
set / network-instance default protocols isis instance core ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface system0.0 passive true
set / network-instance default protocols isis instance core interface system0.0 ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/1.0 circuit-type point-to-point
set / network-instance default protocols isis instance core interface ethernet-1/1.0 ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/1.0 level 1 metric 10
set / network-instance default protocols isis instance core interface ethernet-1/1.0 level 2 disable true
set / network-instance default protocols isis instance core interface ethernet-1/2.0 circuit-type point-to-point
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/2.0 level 1 disable true
set / network-instance default protocols isis instance core interface ethernet-1/2.0 level 2 metric 100
commit now
```

```vendors
ios-xe:
  cmd: |
    router isis core
     net 49.0001.0000.0000.0002.00
     is-type level-1-2
    interface GigabitEthernet1
     isis circuit-type level-1
     isis metric 10 level-1
    interface GigabitEthernet2
     isis circuit-type level-2-only
     isis metric 100 level-2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/iri-cr-book/iri_i1.html
eos:
  cmd: |
    router isis core
     net 49.0001.0000.0000.0002.00
     is-type level-1-2
    interface Ethernet1
     isis circuit-type level-1
     isis metric 10 level-1
    interface Ethernet2
     isis circuit-type level-2
     isis metric 100 level-2
  doc: https://www.arista.com/en/um-eos/eos-is-is
```

**Task 2.** On `r3` (SR Linux), configure IS-IS `L1L2` in Area `49.0001` (`49.0001.0000.0000.0003.00`), passive `system0.0`, `ethernet-1/1.0` L1-only with metric `20` (toward `r1`), and `ethernet-1/2.0` L2-only with metric `10` (toward `r4`):

```on:r3
enter candidate
set / network-instance default protocols isis instance core admin-state enable
set / network-instance default protocols isis instance core level-capability L1L2
set / network-instance default protocols isis instance core net [ 49.0001.0000.0000.0003.00 ]
set / network-instance default protocols isis instance core ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface system0.0 passive true
set / network-instance default protocols isis instance core interface system0.0 ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/1.0 circuit-type point-to-point
set / network-instance default protocols isis instance core interface ethernet-1/1.0 ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/1.0 level 1 metric 20
set / network-instance default protocols isis instance core interface ethernet-1/1.0 level 2 disable true
set / network-instance default protocols isis instance core interface ethernet-1/2.0 circuit-type point-to-point
set / network-instance default protocols isis instance core interface ethernet-1/2.0 ipv4-unicast admin-state enable
set / network-instance default protocols isis instance core interface ethernet-1/2.0 level 1 disable true
set / network-instance default protocols isis instance core interface ethernet-1/2.0 level 2 metric 10
commit now
```

Give it about 30 seconds: an FRR router that has just built its LSP waits before building the next
one, so `r4`'s routes can lag the adjacencies. Then inspect `r1`'s L1 LSDB and routing table, `r4`'s
L2 routes, and run both traceroutes:

```on:r1
show network-instance default protocols isis database
show network-instance default route-table ipv4-unicast summary
```

```on:r4
show ip route isis
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

```bash on:h2
traceroute -n -q1 -w1 192.168.1.10
```

### What happened

`r2` and `r3` formed L1 adjacencies inside `49.0001` and L2 adjacencies across `49.0001 ↔ 49.0002`, automatically propagating `192.168.1.0/24` into L2 so `r4` chose the optimal south fiber (`10.0.4.0`, cost `40`). Both borders also set `attached-default` in their L1 LSPs; `r1` picked its nearest L1 exit (`r2`, cost `10`) for `0.0.0.0/0`, sending `h1 → h2` over `r2`'s metric-100 WAN (cost `120`) while `h2 → h1` returned via `r3` (cost `40`).

> **Think about it:** Why is suppressing the ATT bit on `r2` (`attached-bit suppress true`) dangerous compared to L2→L1 route leaking?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-levels-levels-and-att-bit
```

Then continue with **Next lab ▶**.

## Security lens

- An attacker who compromises a Level 1 router (or spoofs a Level 1 LSP) with the ATT bit set and a lower L1 metric can attract all inter-area default traffic (`0.0.0.0/0`) from every L1 router in the area (blackhole or interception).
- Notice it: `info from state network-instance default protocols isis instance core level 1 link-state-database` on SR Linux shows `attached-default` on an unexpected System ID, or `show network-instance default route-table ipv4-unicast prefix 0.0.0.0/0` shifts to a non-border router.
- Stop it: authenticate L1 LSPs (RFC 5304) and restrict border interfaces to explicit `level 1` or `level 2` roles.

## Further consideration

1. Because IS-IS places area boundaries on *links* rather than inside *routers*, a single router can never belong to two different Level 1 areas simultaneously (unlike an OSPF ABR). How does this simplify Level 1 LSDB isolation, and what constraint does it impose when merging two IS-IS networks?
2. Some operators leak backbone loopbacks into L1 and suppress the ATT bit so L1 routers never install a catch-all `0.0.0.0/0`. What failure mode does suppressing `0.0.0.0/0` avoid when an L1/L2 router loses its Border Gateway Protocol (BGP) peering while still holding an L2 adjacency?

## Reference

- [RFC 1195 §3.2 & §4](https://www.rfc-editor.org/rfc/rfc1195#section-3.2): Two-level hierarchy, automatic L1→L2 propagation, and L1/L2 adjacency rules
- [RFC 1142 §7.2.9](https://www.rfc-editor.org/rfc/rfc1142#section-7.2.9): Attached (ATT) bit semantics and nearest-attached-router default routing
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `level-capability L1L2` and per-interface level disabling
