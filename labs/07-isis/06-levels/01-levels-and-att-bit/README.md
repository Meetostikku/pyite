# Hierarchical levels, the ATT bit, and suboptimal exits

## Before you start

- `isis-reading-levels-hierarchy`: the two-level hierarchy, borders on links, the attached bit, and suboptimal exits.
- `isis-broadcast-dis-p2p-over-lan`: Level 2 link-state flooding, wide metrics, and point-to-point circuits on SR Linux and FRR.

## Scenario

An enterprise campus runs a stub **Level 1 (L1)** area, `49.0001`. Inside it sit access router `r1` (Nokia Service Router Linux, SR Linux) and host `h1` (`192.168.1.10/24`). Two border routers, `r2` and `r3` (both SR Linux), run both levels. They connect Area `49.0001` to a **Level 2 (L2)** backbone, Area `49.0002`. The backbone is `r4` (FRRouting, FRR) and server `h2` (`192.168.2.10/24`).

The metrics pull in opposite directions. Inside Area `49.0001`, `r2` is closer to `r1` (`metric 10`, against `20` to `r3`). On the backbone, `r2–r4` is a slow backup Wide Area Network (WAN) link (`metric 100`) and `r3–r4` is fast fiber (`metric 10`). At startup `r1` and `r4` already run Intermediate System to Intermediate System (IS-IS). In this lab you bring up `r2` and `r3` as L1/L2 borders. Then you watch how the Attached (ATT) bit's default route creates a suboptimal exit.

| Node | Platform | Role | Network Entity Title (NET) | Transit interfaces |
|------|----------|------|-----|--------------------|
| `r1` | SR Linux | L1 (`49.0001`) | `49.0001.0000.0000.0001.00` | `e1-1` `10.0.1.0/31` → r2 (m10), `e1-2` `10.0.2.0/31` → r3 (m20) |
| `r2` | SR Linux | L1/L2 (`49.0001`) | `49.0001.0000.0000.0002.00` | `e1-1` `10.0.1.1/31` → r1 (L1 m10), `e1-2` `10.0.3.0/31` → r4 (L2 m100) |
| `r3` | SR Linux | L1/L2 (`49.0001`) | `49.0001.0000.0000.0003.00` | `e1-1` `10.0.2.1/31` → r1 (L1 m20), `e1-2` `10.0.4.0/31` → r4 (L2 m10) |
| `r4` | FRR | L2 (`49.0002`) | `49.0002.0000.0000.0004.00` | `eth1` `10.0.3.1/31` → r2 (L2 m100), `eth2` `10.0.4.1/31` → r3 (L2 m10) |

## Concepts for this lab

This is the first lab in the IS-IS hierarchy series. The reading lesson `isis-reading-levels-hierarchy` is the full deep dive on levels, area borders and route leaking. Everything this lab needs is taught below.

**Why two levels exist.** In a flat Level 2 network, every link flap anywhere floods a new Link State Protocol Data Unit (LSP) to every router. Every router then reruns Shortest Path First (SPF). IS-IS contains that churn by splitting the domain into layers. Local **Level 1** areas are joined by one unbroken **Level 2** backbone. If a link flaps inside Area `49.0001`, only Level 1 LSPs flood, and only inside `49.0001`. Backbone router `r4` never even sees that link (Request for Comments (RFC) 1195, §3.2 and §4).

Step through a flap inside the area once the borders are up, and see how far it travels:

```show
title: A flap inside 49.0001 stays inside
text: The r1–r3 link goes down and comes back. Watch which LSPs move.
simplifies: The flap is shown once; real flaps repeat, which is exactly the churn levels contain.
simulate:
  - caption: The r1–r3 link fails. r1 and r3 flood new Level 1 LSPs without that link, and only inside area 49.0001.
    links: {r1:e1-2: down}
    send:
      - {from: r1, to: r2, label: "L1 LSP r1 (no r3)", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r1.00-00"}}
  - caption: r2 and r3 rerun their Level 1 SPF. The Level 1 LSPs are never copied into Level 2, so r4 never learns that the r1–r3 link exists, let alone that it failed.
    ports: {r4:eth1: {text: "no L1 LSPs", tone: info}, r4:eth2: {text: "no L1 LSPs", tone: info}}
  - caption: At most r3's Level 2 LSP shows a new cost for 192.168.1.0/24, since r3 now reaches it through r2. r4 updates one prefix; it doesn't re-flood or redraw the area's topology.
    send: [{from: r3, to: r4, label: "L2 LSP: 192.168.1/24 new cost", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.1/24"}}]
  - caption: The link comes back and the same small ripple repeats inside the area.
    links: {r1:e1-2: up}
    send: [{from: r1, to: r3, label: "L1 LSP r1", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r1.00-00"}}]
```

**Borders sit on links, not inside routers.** In Open Shortest Path First (OSPF), an Area Border Router (ABR) sits *inside* two areas at once: some of its interfaces are in Area 0, others in Area 1. IS-IS works differently. A router's NET puts the **whole router** in one area: `49.0001` on `r2` and `r3`, `49.0002` on `r4`. So the area boundary falls **on the links** between routers, here `r2–r4` and `r3–r4`. And because each router sits in one area, the Level 2 backbone must be an unbroken chain of L2 or L1/L2 routers that reaches every area.

**Two databases, and who may peer.** A border router runs both levels (L1/L2). It keeps two completely separate Link-State Databases (LSDBs), one per level, and runs SPF over each. Adjacency rules keep the levels apart:
- **Level 1 adjacencies** need matching Area IDs (`49.0001` ↔ `49.0001`). So `r1` can only peer with `r2` and `r3`.
- **Level 2 adjacencies** ignore Area IDs (`49.0001` ↔ `49.0002`). That is how the backbone stitches different areas together.
- **One level per interface:** two L1/L2 routers in the same area would form *both* an L1 and an L2 adjacency. You prevent that by disabling the unneeded level on each interface. That is why Tasks 1 and 2 set `level 2 disable true` toward `r1` and `level 1 disable true` toward `r4`.

Step through the adjacencies Tasks 1 and 2 will build, and the two databases each border keeps:

```show
title: One level per link, two databases per border
text: The chips show the level each interface runs after Tasks 1 and 2.
simplifies: One Hello per adjacency; flooding is summed up in the table.
tables:
  "LSDBs on each router":
    columns: [router, Level 1, Level 2]
    rows:
      - [r1, "r1 only", none]
      - [r2, "-", "-"]
      - [r3, "-", "-"]
      - [r4, none, "r4 only"]
simulate:
  - caption: Toward r1, r2 and r3 run Level 1 only (level 2 disabled). r1 and both borders are in area 49.0001, so Level 1 adjacencies form.
    send:
      - {from: r2, to: r1, label: "L1 IIH 49.0001", color: "#1c7ed6", pdu: {proto: "IS-IS L1 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "27 s", Area: "49.0001"}}
      - {from: r3, to: r1, label: "L1 IIH 49.0001", color: "#1c7ed6", pdu: {proto: "IS-IS L1 P2P IIH", "Source ID": "0000.0000.0003", "Holding Time": "27 s", Area: "49.0001"}}
    ports: {r2:e1-1: {text: L1 only, tone: info}, r3:e1-1: {text: L1 only, tone: info}}
  - caption: Toward r4, they run Level 2 only (level 1 disabled). r4 is in 49.0002, which Level 2 doesn't check, so Level 2 adjacencies form.
    send:
      - {from: r2, to: r4, label: "L2 IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0002", "Holding Time": "27 s"}}
      - {from: r3, to: r4, label: "L2 IIH", color: "#1c7ed6", pdu: {proto: "IS-IS L2 P2P IIH", "Source ID": "0000.0000.0003", "Holding Time": "27 s"}}
    ports: {r2:e1-2: {text: L2 only, tone: info}, r3:e1-2: {text: L2 only, tone: info}}
  - caption: Each border now keeps two independent databases and runs SPF over each. r1 sees only Level 1, and r4 only Level 2.
    tables: {"LSDBs on each router": {set: [[r1, "r1 r2 r3", none], [r2, "r1 r2 r3", "r2 r3 r4"], [r3, "r1 r2 r3", "r2 r3 r4"], [r4, none, "r2 r3 r4"]]}}
```

**Prefixes go up by default, not down.** Level 1 prefixes climb into Level 2 automatically. `r2` and `r3` copy every L1 prefix, here `192.168.1.0/24`, into their L2 LSPs. Each border attaches its own L1 cost to reach it: `20` on `r2`, `30` on `r3`. So `r4` learns the full end-to-end cost (`10 + 20 + 10 = 40` via `r3`). Level 2 prefixes do **not** come down into Level 1 by default. That keeps L1 routing tables small, just like an OSPF totally stubby area.

Step through `192.168.1.0/24` climbing into the backbone, and what `r4` makes of it:

```show
title: 192.168.1.0/24 goes up into Level 2
text: r1 advertises h1's subnet in Level 1; the borders copy it into Level 2 with their own cost.
simplifies: Prefix metric on r1 taken as 10, so the borders' costs come out at 20 and 30 as in the text.
tables:
  "r4's paths to 192.168.1.0/24":
    columns: [via, link, border's cost, total]
    rows:
      - [r2, "100", "-", "-"]
      - [r3, "10", "-", "-"]
simulate:
  - caption: r1 floods its Level 1 LSP listing 192.168.1.0/24 to both borders.
    send:
      - {from: r1, to: r2, label: "L1 LSP: 192.168.1/24", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r1.00-00", "IP Reach": "192.168.1/24"}}
      - {from: r1, to: r3, label: "L1 LSP: 192.168.1/24", color: "#2b8a3e", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r1.00-00", "IP Reach": "192.168.1/24"}}
  - caption: r2 reaches it at 10 + 10 = 20 and r3 at 20 + 10 = 30. Each copies the prefix into its Level 2 LSP with that cost.
    send:
      - {from: r2, to: r4, label: "L2: 192.168.1/24 m20", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r2.00-00", "IP Reach": "192.168.1/24 m20"}}
      - {from: r3, to: r4, label: "L2: 192.168.1/24 m30", color: "#2b8a3e", pdu: {proto: "IS-IS L2 LSP", "LSP ID": "r3.00-00", "IP Reach": "192.168.1/24 m30"}}
    tables: {"r4's paths to 192.168.1.0/24": {set: [[r2, "100", "20", "120"], [r3, "10", "30", "40"]]}}
  - caption: r4 picks r3 at 40. Nothing comes back down into Level 1, so r1 still has no route to 192.168.2.0/24.
    send: [{path: [h2, r4, r3, r1, h1], label: "dst 192.168.1.10", color: "#c2255c"}]
```

**The ATT bit, and the suboptimal exit.** So how does `r1` reach anything outside its area, with no L2 prefixes? The borders tell it they have a way out. The International Organization for Standardization (ISO) IS-IS standard, ISO/IEC 10589 §7.2.9 (RFC 1142 §7.2.9), defines the **ATT bit** for this. It is a flag in the Level 1 LSP header's flags byte; SR Linux calls it `attached-default`. An L1/L2 router sets `ATT = 1` **only when its Level 2 SPF can reach a different area** (ISO/IEC 10589 §7.2.9.2). Here that means its Level 2 adjacency to `r4` in `49.0002`. The rule stops a cut-off border from pulling traffic into a black hole.

Every L1 router (here `r1`) then installs `0.0.0.0/0` toward its **nearest** border with `ATT = 1`, by Level 1 cost. It is like taking the nearest highway on-ramp without checking whether the traffic beyond it is gridlocked. `r2` is closer in L1 (`metric 10`, against `20` to `r3`), so `r1` points its default at `r2`. It is blind to the slow metric-100 WAN behind `r2`. The trip out costs `10 + 100 + 10 = 120`, while the return via `r3` costs `40`.

Step through how `r1` gets its default route, and why an isolated border must not set ATT:

```show
title: ATT = 1 only with a way out
text: The chips on the borders' links to r1 show the ATT bit in their Level 1 LSPs.
simplifies: The last step is a what-if (r2 losing its backbone link), not part of the tasks.
tables:
  "r1's default route":
    columns: [prefix, next hop, why]
    rows:
      - ["0.0.0.0/0", none, "-"]
simulate:
  - caption: r2 and r3 each have a Level 2 adjacency with r4, in a different area, so each sets ATT = 1 in its Level 1 LSP.
    send:
      - {from: r2, to: r1, label: "L1 LSP r2, ATT=1", color: "#1c7ed6", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r2.00-00", "ATT bit": "1"}}
      - {from: r3, to: r1, label: "L1 LSP r3, ATT=1", color: "#1c7ed6", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r3.00-00", "ATT bit": "1"}}
    ports: {r2:e1-1: {text: ATT=1, tone: ok}, r3:e1-1: {text: ATT=1, tone: ok}}
  - caption: r1 installs 0.0.0.0/0 toward the nearest one by Level 1 cost. r2 (10) beats r3 (20); r1 can't see the 100 behind r2.
    tables: {"r1's default route": {set: [["0.0.0.0/0", "10.0.1.1 (r2)", "nearest ATT, cost 10"]]}}
  - caption: Suppose r2's link to r4 failed. With no Level 2 adjacency to another area, r2 clears its ATT bit, so r1 moves its default to r3 instead of sending traffic to a border with no way out.
    links: {r2:e1-2: down}
    send: [{from: r2, to: r1, label: "L1 LSP r2, ATT=0", color: "#c92a2a", pdu: {proto: "IS-IS L1 LSP", "LSP ID": "r2.00-00", "ATT bit": "0"}}]
    ports: {r2:e1-1: {text: ATT=0, tone: muted}}
    tables: {"r1's default route": {set: [["0.0.0.0/0", "10.0.2.1 (r3)", "only ATT left"]]}}
```

```figure
type: header
title: "LSP flags byte, in the Level 1 LSPs of r2 and r3"
note: "Layout from ISO/IEC 10589."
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

<details class="deeper"><summary>Going deeper: exactly when ATT is set, and what the Level 1 router does with it</summary>

**Setting it.** ISO/IEC 10589 §7.2.9.2 ties the ATT bit to the border's Level 2 route computation:
after each Level 2 SPF, the border asks "can I reach at least one area other than my own?" If yes,
it sets ATT in its Level 1 LSP (fragment 0); if the answer changes, it reissues the LSP. Here both
`r2` and `r3` reach area `49.0002` through `r4`. A Level 2 neighbor in your *own* area proves
nothing by itself; what counts is a Level 2 path to a different area.

**Using it.** A Level 1 router runs its Level 1 SPF as usual, then looks at the routers it reached
whose LSPs carry ATT and IS Type 3 (a Level 1/2 router). It installs `0.0.0.0/0` toward the nearest
of them by Level 1 cost, and toward all of them if several tie (Equal-Cost Multi-Path, ECMP). The
default's metric is just the Level 1 cost to that border; nothing beyond the border counts. That is
the whole cause of the suboptimal exit you will watch.

**Four bits, one used.** The flags byte has four ATT bits, one per ISO metric type (default, delay,
expense, error). Internet Protocol (IP) routers only ever use **ATT default**, which is what SR Linux shows as
`attached-default`.

**What ATT can't say.** It is one bit for "the rest of the world". If area `49.0003` became
unreachable but `49.0002` didn't, `r2` would keep ATT set and `r1` would keep sending traffic for
`49.0003` to it, where it is dropped. Specific leaked routes (next lab) don't have that blind spot.

**Knobs.** FRR's `attached-bit` command has `send` and `receive ignore` options: they control
whether a border sets the bit and whether a Level 1 router installs a default from it. They are used
when an area gets its default some other way, for example a default route originated with a
deliberate metric.

</details>

## Building the L1/L2 boundary and observing the ATT bit

<details class="deeper"><summary>Going deeper: L1/L2 compatibility matrix and ATT-bit container note</summary>

| Peer A | Peer B | Area IDs must match? | Adjacency formed |
|---|---|---|---|
| L1 | L1 or L1/L2 | **Yes** | Level 1 only |
| L2 | L2 or L1/L2 | **No** | Level 2 only |
| L1/L2 | L1/L2 (same Area) | Same area | Both L1 and L2 (unless restricted per interface) |
| L1/L2 | L1/L2 (different Area) | Different area | Level 2 only |
| L1 | L2 | — | **None** (incompatible levels) |

On SR Linux, `mgmt0` lives in `network-instance mgmt`. So the `default` network instance installs IS-IS's ATT-bit `0.0.0.0/0` as active straight away. FRR containers are different. Docker's `eth0` installs a kernel `0.0.0.0/0` in the default Virtual Routing and Forwarding (VRF) table, with Administrative Distance (AD) `0`. It shadows IS-IS's `0.0.0.0/0` (AD `115`) in the Forwarding Information Base (FIB).

</details>

**Predict.** The Concepts cards showed which border each direction should use. Before configuring `r2` and `r3`, predict what the two traceroutes will print. For each hop of **Traceroute h1 → h2** and **Traceroute h2 → h1**: which router answers, and from which of its addresses?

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
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_isis/command/irs-cr-book/irs-a1.html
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
info from state network-instance default protocols isis instance core level 1 link-state-database lsp 0000.0000.0002.00-00 flags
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

`r2` and `r3` formed L1 adjacencies inside `49.0001` and L2 adjacencies across `49.0001 ↔ 49.0002`. They copied `192.168.1.0/24` up into L2 on their own, so `r4` chose the better south fiber (`10.0.4.0`, cost `40`). Both borders also set `attached-default` in their L1 LSPs. `r1` picked its nearest L1 exit (`r2`, cost `10`) for `0.0.0.0/0`. So `h1 → h2` crossed `r2`'s metric-100 WAN (cost `120`), while `h2 → h1` came back via `r3` (cost `40`).

**What the commands showed.** On `r1`, `show network-instance default protocols isis database` lists `r2`'s and `r3`'s Level 1 LSPs. Its `Attributes` column stays empty (SR Linux 25.10.1, in our runs). The bit lives in each LSP's state instead. `info from state network-instance default protocols isis instance core level 1 link-state-database lsp 0000.0000.0002.00-00` shows `flags [ attached-default ]` and `is-type 3` (a Level 1/2 router). `show network-instance default route-table ipv4-unicast summary` shows `0.0.0.0/0` pointing to `10.0.1.1` (`r2`). On `r4`, `show ip route isis` installs `192.168.1.0/24 [115/40]` via `10.0.4.0` (`r3`). Together they make the asymmetric split that `traceroute` shows. The next lab fixes it with route leaking.

**Reading the traceroutes.** In our run, `h1`'s traceroute read `192.168.1.1`, `10.0.1.1` (`r2`), `10.0.4.1`, `192.168.2.10`. Hop 2, `10.0.1.1`, is what shows the north exit. The third hop is `r4`, but it shows `r4`'s address on the `r3` link, even though the probe arrived on the `r2` link. Why? Linux sends an Internet Control Message Protocol (ICMP) error from the address of the interface it leaves by (`net.ipv4.icmp_errors_use_inbound_ifaddr` is `0` by default). `r4`'s route back to `h1` leaves by `eth2`.

`h2`'s traceroute read `192.168.2.1`, `10.0.4.0` (`r3`), `10.0.1.0`, `192.168.1.10`. Here `r1` (SR Linux) answered from `10.0.1.0`, its address on `ethernet-1/1`. That is the interface its reply to `h2` leaves by (the default route), not the `r3` link the probe came in on.

Step through both traceroutes, one direction at a time:

```show
title: Suboptimal ATT-bit exit (north) vs optimal return path (south)
text: After Tasks 1 and 2, r1's ATT-bit default route sends h1 → h2 over r2–r4 (cost 120) while r4 returns via r3 (cost 40).
simulate:
  - caption: "r1 is Level 1 only, so it knows nothing outside area 49.0001. Both r2 and r3 set the ATT bit in their L1 LSPs, and r1 turns that into a default route, 0.0.0.0/0, via the nearest one: r2 at cost 10 rather than r3 at 20."
  - caption: "h1's traffic with destination address 192.168.2.10 follows that default to r2, which then crosses its metric-100 Level 2 link to r4. Total cost 10 + 100 + 10 = 120. r1 can't see that the exit behind r3 is far better."
    send:
      - {path: [h1, r1, r2, r4, h2], label: "h1 → h2 via 0.0.0.0/0 (cost 120)", color: "#e8590c", pdu: {proto: ICMP Echo request, Dst address: 192.168.2.10}}
  - caption: "r4 is in Level 2 and has the real route to 192.168.1.0/24, which both borders carried up from Level 1. Via r3 it costs 10 + 20 + 10 = 40, via r2 120, so the reply goes south. The two directions take different paths."
    send:
      - {path: [h2, r4, r3, r1, h1], label: "h2 → h1 via L2 route (cost 40)", color: "#c2255c", pdu: {proto: ICMP Echo reply, Src address: 192.168.2.10}}
```

> **Think about it:** Why is suppressing the ATT bit on `r2` (`attached-bit suppress true`) dangerous compared to L2→L1 route leaking?

```quiz
question: "After Tasks 1 and 2, which path does h1's traffic for 192.168.2.10 take, and why?"
choices:
  - text: "r1 → r2 → r4: r1's only route is the default toward the nearest ATT border, r2"
    correct: true
    why: "r1 has no Level 2 prefixes. It compares only Level 1 costs to the ATT routers (10 vs 20), so it picks r2 and pays the slow 100 link it can't see."
  - text: "r1 → r3 → r4: SPF finds the cheapest path, 40"
    why: "That's the cheapest path, but r1 can't see it: the backbone metrics never reach Level 1."
  - text: "It is dropped: r1 has no route to 192.168.2.0/24"
    why: "r1 has no specific route, but the ATT bit gives it a default route, which matches."
```

```quiz
question: "And the reply from h2 to h1: which path, and why is it different?"
choices:
  - text: "r4 → r3 → r1: r4 learned 192.168.1.0/24 from both borders with their real costs"
    correct: true
    why: "Level 1 prefixes go up into Level 2 with each border's cost, so r4 compares 120 and 40 and picks r3."
  - text: "r4 → r2 → r1, the same path as the request"
    why: "Routers choose each direction separately. r4 has full cost information and picks the cheaper r3."
  - text: "r4 → r2 → r1, because r2 is the area's nearest exit"
    why: "'Nearest exit' is how r1 chooses with its default route. r4 has the real prefix and real costs."
```

```quiz
question: "Why does an L1/L2 router clear its ATT bit when it loses every Level 2 adjacency to other areas?"
choices:
  - text: "So L1 routers don't send default traffic to a border that has no way out of the area"
    correct: true
    why: "ATT means 'I can reach other areas'. Without a Level 2 path out, setting it would attract traffic into a black hole."
  - text: "Because it can no longer hold a Level 1 database"
    why: "Its Level 1 database is unaffected; only its link to the rest of the domain is gone."
  - text: "To force r1 to run Level 2"
    why: "r1 is Level 1 only and stays that way; it simply moves its default to another router with ATT set."
```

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

- [Linux ip-sysctl, `icmp_errors_use_inbound_ifaddr`](https://docs.kernel.org/networking/ip-sysctl.html): ICMP errors are sent from the exiting interface's address by default
- [RFC 1195 §3.2 & §4](https://www.rfc-editor.org/rfc/rfc1195#section-3.2): Two-level hierarchy, automatic L1→L2 propagation, and L1/L2 adjacency rules
- [RFC 1142 §7.2.9](https://www.rfc-editor.org/rfc/rfc1142#section-7.2.9): Attached (ATT) bit semantics and nearest-attached-router default routing
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): `level-capability L1L2` and per-interface level disabling
