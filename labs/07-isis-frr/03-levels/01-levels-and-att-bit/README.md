# Hierarchical levels, the ATT bit, and suboptimal exits

## Scenario

An enterprise campus runs a stub **Level 1 (L1)** area (`49.0001`) anchored by access router `r1` and host `h1` (`192.168.1.10/24`). Two dual-level border routers, `r2` and `r3`, connect Area `49.0001` to a **Level 2 (L2)** backbone (`49.0002`) represented by `r4` and server `h2` (`192.168.2.10/24`). All four routers run FRRouting (FRR).

Inside Area `49.0001`, `r2` is closer to `r1` (`metric 10` vs `20` to `r3`), while on the backbone `r2–r4` is a slow backup Wide Area Network (WAN, `metric 100`) and `r3–r4` is fast fiber (`metric 10`). At startup `r1` and `r4` already run Intermediate System to Intermediate System (IS-IS); in this lab you bring up `r2` and `r3` as L1/L2 borders and watch how the Attached (ATT) bit default route picks an exit.

| Node | Role | Network Entity Title (NET) | Transit interfaces |
|------|------|-----|--------------------|
| `r1` | L1 (`49.0001`) | `49.0001.0000.0000.0001.00` | `eth1` `10.0.1.0/31` → r2 (m10), `eth2` `10.0.2.0/31` → r3 (m20) |
| `r2` | L1/L2 (`49.0001`) | `49.0001.0000.0000.0002.00` | `eth1` `10.0.1.1/31` → r1 (L1 m10), `eth2` `10.0.3.0/31` → r4 (L2 m100) |
| `r3` | L1/L2 (`49.0001`) | `49.0001.0000.0000.0003.00` | `eth1` `10.0.2.1/31` → r1 (L1 m20), `eth2` `10.0.4.0/31` → r4 (L2 m10) |
| `r4` | L2 (`49.0002`) | `49.0002.0000.0000.0004.00` | `eth1` `10.0.3.1/31` → r2 (L2 m100), `eth2` `10.0.4.1/31` → r3 (L2 m10) |

## Concepts for this lab

This is the first lab in the IS-IS hierarchy series. For the complete deep dive on levels, area borders, and route leaking, see the reading lesson `isis-reading-levels-hierarchy`; everything you need for this lab is taught below.

**Why two levels exist, and why borders sit on links.** In a flat Level 2 network, every link flap anywhere floods a Link State Protocol Data Unit (LSP) to every router and triggers Shortest Path First (SPF) everywhere. Splitting the domain into **Level 1 (L1)** local areas linked by a contiguous **Level 2 (L2)** backbone isolates local churn: if a link flaps inside Area `49.0001`, only L1 LSPs flood inside `49.0001`, and backbone router `r4` never even sees the topology edge (Request for Comments, RFC 1195 §3.2 & §4).

Unlike Open Shortest Path First (OSPF) — where an Area Border Router (ABR) sits *inside* two areas at once by assigning interfaces to Area 0 and Area 1 — an IS-IS router's Network Entity Title (NET) places the **entire router** in one Area ID (`49.0001` on `r2` and `r3`, `49.0002` on `r4`). Area boundaries therefore sit **on the links** (`r2–r4` and `r3–r4`) between routers. Because a router belongs to one area, the L2 backbone must form an unbroken chain of L2 or L1/L2 routers connecting every area.

**Two separate LSDBs and adjacency rules.** An **L1/L2** border router (`is-type level-1-2` in FRR) maintains two completely independent Link-State Databases (LSDBs) and runs two separate SPF trees — one for Level 1, one for Level 2. Adjacency rules enforce the boundary:
- **Level 1 adjacencies** require matching Area IDs (`49.0001` ↔ `49.0001`), so `r1` can only peer with `r2` and `r3`.
- **Level 2 adjacencies** ignore Area IDs (`49.0001` ↔ `49.0002`), letting the backbone stitch different areas together.
- **Per-interface level restriction:** Two L1/L2 routers in the same area would form *both* L1 and L2 adjacencies unless you restrict each interface to the level it needs (which is why Tasks 1–2 set `isis circuit-type level-1` toward `r1` and `isis circuit-type level-2-only` toward `r4`).

**L1→L2 propagation: what the RFC expects, and what FRR does.** RFC 1195 expects a border router to copy every L1 prefix (`192.168.1.0/24`) into its L2 LSP, with its L1 cost to reach it (`20` on `r2`, `30` on `r3`), so the backbone can reach the area. Most implementations do this automatically. **FRR 10.4 does not**: its L2 LSP carries only the border's own interfaces, so `r4` will have no route back to `192.168.1.0/24` in this lab. You will see the gap with your own eyes and close it in the third lab. **L2→L1 propagation does not happen by default** on any implementation, keeping L1 routing tables small — just like OSPF totally stubby areas.

**The Attached (ATT) bit and suboptimal exits.** Because L1 routers hold no L2 prefixes, International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.2.9 (RFC 1142 §7.2.9) defines the **ATT bit** (`attached-default`) in the Level 1 LSP header flags byte. An L1/L2 router sets `ATT = 1` **if and only if** it has an active Level 2 adjacency to a *different* Area ID — preventing an isolated border from attracting traffic into a blackhole.

Every L1 router (`r1`) then installs `0.0.0.0/0` pointing to its **nearest** `ATT = 1` border in L1 — like taking the nearest highway on-ramp without checking whether traffic is gridlocked beyond it. Here, `r2` is closer in L1 (`metric 10` vs `20` to `r3`), so `r1` installs `0.0.0.0/0` via `r2`, completely blind to `r2–r4`'s slow metric-100 WAN (`10 + 100` against `20 + 10` via `r3`).

In `show` output on `r1`, `show isis database` displays `1/0/0` in the `ATT/P/OL` column of `r2` and `r3`'s L1 LSPs, and `show ip route 0.0.0.0/0` shows the default pointing to `10.0.1.1` (`r2`) at metric `10`: the ATT-bit default costs only the L1 distance to the border.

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

- `isis-reading-levels-hierarchy`: levels, area borders, the ATT bit, route leaking, and summarization.
- `isis-broadcast-dis-p2p-over-lan-frr`: IS-IS Level 2 Link State Protocol Data Units (LSPs), wide metrics, and point-to-point circuits.

## Building the L1/L2 boundary and observing the ATT bit

<details class="deeper"><summary>Going deeper: L1/L2 compatibility matrix and the management default route</summary>

| Peer A | Peer B | Area IDs must match? | Adjacency formed |
|---|---|---|---|
| L1 | L1 or L1/L2 | **Yes** | Level 1 only |
| L2 | L2 or L1/L2 | **No** | Level 2 only |
| L1/L2 | L1/L2 (same Area) | Same area | Both L1 and L2 (unless restricted per interface) |
| L1/L2 | L1/L2 (different Area) | Different area | Level 2 only |
| L1 | L2 | — | **None** (incompatible levels) |

Every FRR container gets a kernel default route through its management interface `eth0`. A kernel route beats IS-IS (Administrative Distance, AD `115`), so it would hide the ATT-bit default. The lab deletes that route on `r1` at boot, which is why `r1` has no `0.0.0.0/0` until a border router sets the ATT bit.

</details>

```show
title: Suboptimal ATT-bit exit (north), and no way back
text: After Tasks 1 and 2, r1's ATT-bit default route sends h1 → h2 over r2–r4 (cost 110 from r1), but r4 has no route back to 192.168.1.0/24.
simulate:
  - {path: [h1, r1, r2, r4, h2], label: "h1 → h2 via 0.0.0.0/0", color: "#e8590c", every: 3.5}
  - {from: h2, to: r4, label: "reply: no route to h1", color: "#c92a2a", every: 3.5, at: 1.6}
```

**Predict.** Before configuring `r2` and `r3`, predict how many LSPs `r1` will hold in Level 1, which next hop `r1` will install for `0.0.0.0/0`, and whether `r4` will learn `192.168.1.0/24`.

**Task 1.** On `r2`, configure IS-IS `level-1-2` in Area `49.0001` (`49.0001.0000.0000.0002.00`), passive `lo`, `eth1` Level 1 only with metric `10` (toward `r1`), and `eth2` Level 2 only with metric `100` (toward `r4`):

```on:r2
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
 isis circuit-type level-1
 isis network point-to-point
 no isis hello padding
 isis metric 10
exit
interface eth2
 ip router isis core
 isis circuit-type level-2-only
 isis network point-to-point
 no isis hello padding
 isis metric 100
exit
router isis core
 net 49.0001.0000.0000.0002.00
 is-type level-1-2
 metric-style wide
 log-adjacency-changes
exit
end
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

**Task 2.** On `r3`, configure the same with NET `49.0001.0000.0000.0003.00`, `eth1` Level 1 only with metric `20` (toward `r1`), and `eth2` Level 2 only with metric `10` (toward `r4`):

```on:r3
configure terminal
interface lo
 ip router isis core
 isis passive
exit
interface eth1
 ip router isis core
 isis circuit-type level-1
 isis network point-to-point
 no isis hello padding
 isis metric 20
exit
interface eth2
 ip router isis core
 isis circuit-type level-2-only
 isis network point-to-point
 no isis hello padding
 isis metric 10
exit
router isis core
 net 49.0001.0000.0000.0003.00
 is-type level-1-2
 metric-style wide
 log-adjacency-changes
exit
end
```

Give it about 30 seconds: an FRR router that has just built its LSP waits before building the next one. Then inspect `r1`'s Level 1 LSDB and default route:

```on:r1
show isis database
show ip route 0.0.0.0/0
```

```text
IS-IS Level-1 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r1.00-00             *    120   0x00000002  0xb21d    1128    0/0/0
r2.00-00                  101   0x00000002  0xb471    1151    1/0/0
r3.00-00                  101   0x00000002  0xb9aa    1129    1/0/0
    3 LSPs

Routing entry for 0.0.0.0/0
  Known via "isis", distance 115, metric 10, best
  * 10.0.1.1, via eth1, weight 1
```

Both borders set `ATT` (`1/0/0`), and `r1` takes the nearer one, `r2`. Now look at the backbone side. On `r2`, compare its two LSPs, and on `r4`, list the IS-IS routes:

```on:r2
show isis database detail r2.00-00
```

```on:r4
show ip route isis
```

```text
IS-IS Level-2 link-state database:
LSP ID                  PduLen  SeqNumber   Chksum  Holdtime  ATT/P/OL
r2.00-00             *    101   0x00000002  0xd9f6    1127    0/0/0
  Hostname: r2
  Extended Reachability: 0000.0000.0004.00 (Metric: 100)
  Extended IP Reachability: 10.0.1.0/31 (Metric: 10)
  Extended IP Reachability: 10.255.0.2/32 (Metric: 10)
  Extended IP Reachability: 10.0.3.0/31 (Metric: 100)
```

`r2`'s Level 2 LSP carries only `r2`'s own interfaces. `r1`'s loopback and `192.168.1.0/24` are missing, and `r4`'s routing table has no route to them either. Run both traceroutes:

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

```bash on:h2
traceroute -n -q1 -w1 192.168.1.10
```

```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  0.062 ms
 2  10.0.1.1  0.032 ms
 3  *
 4  *
```

The probes from `h1` leave through `r2` toward `r4`, but no reply comes back past `r2`: `r4` and `h2` cannot route to `192.168.1.0/24`. The `h2 → h1` traceroute stops after its first hop for the same reason.

### What happened

`r2` and `r3` formed L1 adjacencies inside `49.0001` and L2 adjacencies across `49.0001 ↔ 49.0002`. Both set the ATT bit in their L1 LSPs, and `r1` picked its nearest exit (`r2`, cost `10`) for `0.0.0.0/0`, sending `h1 → h2` over `r2`'s metric-100 WAN even though the path through `r3` is far cheaper (`20 + 10` against `10 + 100`). The ATT bit says *"I can reach other areas"*, never *"at what cost"*.

The second problem is FRR's: RFC 1195 expects a border router to announce the area's prefixes into Level 2, but FRR 10.4 does not, so the backbone has no route to the area. The next two labs fix both, using what FRR does offer.

> **Think about it:** Why is stopping `r2` from setting the ATT bit a fragile way to force `r1` through `r3`? What happens to `r1` if `r3` then fails?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-levels-levels-and-att-bit-frr
```

Then continue with **Next lab ▶**.

## Security lens

- An attacker who compromises a Level 1 router (or spoofs a Level 1 LSP) with the ATT bit set and a lower L1 metric can attract all inter-area default traffic (`0.0.0.0/0`) from every L1 router in the area (blackhole or interception).
- Notice it: `show isis database` on an L1 router shows `ATT/P/OL 1/0/0` on an unexpected System ID, or `show ip route 0.0.0.0/0` shifts to a non-border router.
- Stop it: authenticate L1 LSPs (RFC 5304), and on L1 routers that must never trust the ATT bit use `attached-bit receive ignore`.

## Further consideration

1. Because IS-IS places area boundaries on *links* rather than inside *routers*, a single router can never belong to two different Level 1 areas at once (unlike an OSPF ABR). How does this simplify Level 1 LSDB isolation, and what constraint does it impose when merging two IS-IS networks?
2. Some operators leak backbone loopbacks into L1 and stop L1 routers from using the ATT bit, so they never install a catch-all `0.0.0.0/0`. What failure does that avoid when an L1/L2 router loses its Border Gateway Protocol (BGP) peering while still holding an L2 adjacency?

## Implementation notes

- **No Level 1 → Level 2 propagation in FRR 10.4.** A `level-1-2` router puts only its own interface prefixes into its Level 2 LSP. Prefixes it learns from Level 1 neighbors (`r1`'s `192.168.1.0/24` and loopback) stay inside the area. `router isis` in FRR 10.4.1 has no `leak` or `summary-address` command, and `redistribute ipv4` cannot take `isis` as a source. Newer FRR documentation describes `leak level-1 into level-2`; FRR 10.4.1 rejects it. Lab 3 of this series shows the FRR way around it.
- FRR sets the ATT bit on a `level-1-2` router with a Level 2 adjacency without any configuration. The `attached-bit` command (`send`, `receive ignore`) changes that behaviour; see the FRR documentation.

## Reference

- [RFC 1195 §3.2 and §4](https://www.rfc-editor.org/rfc/rfc1195#section-3.2): Two-level hierarchy, L1→L2 announcement, and L1/L2 adjacency rules
- [RFC 1142 §7.2.9](https://www.rfc-editor.org/rfc/rfc1142#section-7.2.9): Attached (ATT) bit semantics and nearest-attached-router default routing
- [FRRouting IS-IS documentation](https://docs.frrouting.org/en/latest/isisd.html): `is-type level-1-2`, `isis circuit-type`, `attached-bit`
