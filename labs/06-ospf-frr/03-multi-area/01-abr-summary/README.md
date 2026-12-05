# Why areas exist, ABRs, and Type 3 Summary-LSAs

## Scenario

Four FRRouting (FRR) routers span a multi-area Open Shortest Path First (OSPF) network. Area 1 (`r1–r2`) and Area 2 (`r3–r4`) are already up, and `r1` originates `h1`'s Local Area Network (LAN) (`192.168.1.0/24`) plus three `/24` subnets (`172.16.1–3.0/24`). `r2` has not yet enabled Area `0.0.0.0` toward `r3`; in this lab you bring `r2` into the backbone and watch Type 3 Summary Link-State Advertisements (Summary-LSAs) cross the area border.

| Node | Platform | Role | Loopback (Router ID) | Interfaces |
|------|----------|------|----------------------|------------|
| `r1` | FRR | Area 1 internal router | `10.255.0.1/32` (`lo`), `lo0` `172.16.1–3.1/24` | `eth1` `192.168.1.1/24` → h1, `eth2` `10.0.1.0/31` → r2 (Area 1) |
| `r2` | FRR | Area Border Router (ABR), Area 1 ↔ Area 0 | `10.255.0.2/32` (`lo`) | `eth1` `10.0.1.1/31` → r1 (Area 1), `eth2` `10.0.2.0/31` → r3 (Area 0) |
| `r3` | FRR | ABR (Area 0 ↔ Area 2) | `10.255.0.3/32` (`lo`) | `eth1` `10.0.2.1/31` → r2 (Area 0), `eth2` `10.0.3.0/31` → r4 (Area 2) |
| `r4` | FRR | Area 2 ↔ Area 3 border | `10.255.0.4/32` (`lo`) | `eth1` `10.0.3.1/31` → r3 (Area 2), `eth2` `192.168.2.1/24` → h2 (Area 3) |

## Concepts for this lab

For the full background on multi-area OSPF, summarization, virtual links, external routes, and stub areas, read `ospf-reading-areas-external-and-stubs`. Everything you need for this lab is taught here.

### Why areas exist and how ABRs work

In one flat area (`ospf-lsdb-spf-frr`), every link flap anywhere floods a new Router-LSA across the whole network and forces every router to re-run full Dijkstra Shortest Path First (SPF). Request for Comments (RFC) 2328 §3 limits that blast radius by splitting the network into **areas** arranged around a central **Backbone (Area `0.0.0.0`)**:

- Each area keeps its own isolated **Link-State Database (LSDB)** of Type 1 Router-LSAs and Type 2 Network-LSAs. `r1`'s Router-LSA never leaves Area 1, so a link flap inside Area 1 triggers full SPF only on Area 1 routers.
- An **Area Border Router (ABR, RFC 2328 §3.3)** connects Area 0 to one or more non-backbone areas, keeps a separate LSDB per attached area, sets the **`B`-bit** (`0x1`) in its Router-LSAs, and translates intra-area reachability into **Type 3 Summary-LSAs** (RFC 2328 §12.4.3).
- Under original RFC 2328, simply having interfaces in two areas made a router an ABR. FRR 10.4 follows **RFC 3509** by default (`ospf abr-type cisco`), which requires an **active Area `0.0.0.0` attachment** before a router originates Type 3 summaries — preventing a partitioned border router from blackholing inter-area traffic.

### Type 3 Summary-LSAs and distance-vector inter-area behavior

```figure
type: header
title: Type 3 Summary-LSA body (RFC 2328 Appendix A.4.3), for 172.16.1.0/24 advertised by r3
fields:
  - {name: Network Mask, bits: 32, value: "255.255.255.0", about: "Mask of the destination prefix; the prefix itself is the Link State ID in the LSA header"}
  - {name: TOS, bits: 8, value: 0, about: "Type of Service; always 0 in practice"}
  - {name: Metric, bits: 24, value: 30, highlight: true, about: "Cost from the ABR to the destination"}
```

A **Type 3 Summary-LSA** answers *"which prefix can this ABR reach, and at what cost?"* — it carries **zero link graph**, only the destination prefix (`Link State ID` + `Network Mask`) and a 24-bit cumulative `Metric`. Think of international mail: inside a country (one area) the postal service knows every street address; at the border (an ABR) it hands over a pouch labelled only *"for Country B — cost 30"*, hiding the street map inside.

When an internal router calculates an inter-area route (RFC 2328 §16.2), it does **not** re-run Dijkstra on the remote area. Instead, it performs one simple addition: `total cost = (intra-area SPF cost to the Advertising ABR) + (Metric inside the Type 3 Summary-LSA)`. For example, if `r4` in Area 2 has intra-area cost `10` to reach ABR `r3`, and `r3` advertises `172.16.1.0/24` in a Type 3 Summary-LSA with `Metric: 30`, `r4` installs `172.16.1.0/24` at total cost `10 + 30 = 40` via `r3`.

Because ABRs pass cumulative-cost rumors without link maps, **OSPF behaves like a distance-vector protocol between areas**. If Area 1, Area 2, and Area 3 were wired in a triangle without a central hub, an ABR could re-advertise a prefix around the ring and create a classic routing loop. To make inter-area loops impossible, **RFC 2328 §3.2** enforces the **Backbone Rule**:

1. Every non-backbone area must attach to Area `0.0.0.0`, forming a loop-free hub-and-spoke tree of areas.
2. All inter-area traffic must cross Area 0; an ABR never advertises a Type 3 Summary-LSA learned from a non-backbone area back into Area 0.
3. Every router strictly prefers **intra-area (`O`)** routes over **inter-area (`O IA`)** routes regardless of cost (RFC 2328 §16.2), so a router inside Area 1 never detours out through Area 0 to reach a prefix in its own area.

### Reading `show ip ospf database summary` on FRR

In `show ip ospf database summary 172.16.1.0`, notice the same prefix appears twice on ABR `r3` — once under `Area 0.0.0.0` (`Advertising Router: 10.255.0.2`, `Metric: 20`) and once re-originated under `Area 0.0.0.2` (`Advertising Router: 10.255.0.3`, `Metric: 30`). `Link State ID` is the prefix network address, `Network Mask` gives the prefix length (`/24`), `Advertising Router` changes to the re-originating ABR at each border, and `TOS 0 Metric` is the cumulative cost from that ABR. In the plain `show ip ospf database` table, the same LSAs appear under the heading `Summary Link States (Area 0.0.0.x)`, one line per prefix and ABR.

## Before you start

- `ospf-lsdb-spf-ecmp-frr`: inspecting OSPF Type 1 Router-LSAs, tracing flooding, and checking SPF costs.

## Why areas exist, ABRs, and Type 3 Summary-LSAs

Here is a real pair from `r3`'s database showing what happens as `172.16.1.0/24` crosses two ABRs:

```text
# Learned by r3 in Area 0 from ABR r2:
  Link State ID: 172.16.1.0 | Advertising Router: 10.255.0.2 | Mask: /24 | Metric: 20

# Re-originated by r3 into Area 2 (new Advertising Router, cumulative cost!):
  Link State ID: 172.16.1.0 | Advertising Router: 10.255.0.3 | Mask: /24 | Metric: 30
```

```mermaid
flowchart LR
  A1["Area 1<br/>(link-state)"] --- R2["r2 ABR"]
  R2 -- "Type 3 (Adv=r2)" --> A0["Area 0 Backbone<br/>(hub)"]
  A0 --- R3["r3 ABR"]
  R3 -- "Type 3 (Adv=r3)" --> A2["Area 2<br/>(link-state)"]
```

```show
title: "Type 3 Summary-LSA origination and re-origination across Area 0"
text: "Simulate shows r2 becoming an ABR, injecting Type 3 Summary-LSAs into Area 0, and r3 re-originating them into Area 2 with incremented cost. Live mode captures LS Updates on r2:eth2 during Task 1."
live: {link: "r2:eth2", filter: "proto 89", match: "LS Update", label: "Type 3 LSU", color: "#2b8a3e"}
simulate:
  - {from: r1, to: r2, label: "Area 1 Type 1 (192.168.1.0/24)", at: 0, color: "#1c7ed6"}
  - {from: r2, to: r3, label: "Area 0 Type 3 (Adv=r2, metric 20)", at: 1.0, color: "#2b8a3e"}
  - {from: r3, to: r4, label: "Area 2 Type 3 (Adv=r3, metric 30)", at: 2.0, color: "#e8590c"}
  - {from: r3, to: r2, label: "Area 0 Type 3 (10.255.0.4, metric 10)", at: 2.8, color: "#2b8a3e"}
  - {from: r2, to: r1, label: "Area 1 Type 3 (Adv=r2, metric 20)", at: 3.8, color: "#e8590c"}
```

Inspect `r1`'s Area 1 LSDB (only 2 Router-LSAs, zero Summary-LSAs) and `r3`'s Area 0 LSDB first:

```on:r1
show ip ospf database
```

```on:r3
show ip ospf database
```

Before `r2` joins, `r3`'s Area 0 holds only its own Router-LSA, and `r1` sees just the two Area 1 Router-LSAs:

```text
                Router Link States (Area 0.0.0.1)

Link ID         ADV Router      Age  Seq#       CkSum  Link count
10.255.0.1     10.255.0.1        23 0x80000007 0xffc9 7
10.255.0.2     10.255.0.2        24 0x80000002 0x9264 2
```

**Predict.** Once `r2` joins Area `0.0.0.0`, which `Advertising Router` and `Metric` will `r3` see for `172.16.1.0/24` in Area 0 versus Area 2 — and will `r1` learn `h2`'s Area 3 subnet (`192.168.2.0/24`) yet?

**Task 1.** On `r2`, add `lo` (passive) and `eth2` (`point-to-point`, cost `10`) to Area `0.0.0.0`, promoting `r2` into an ABR between Area 1 and Area 0:

```on:r2
configure terminal
interface lo
 ip ospf area 0.0.0.0
 ip ospf passive
exit
interface eth2
 ip ospf area 0.0.0.0
 ip ospf network point-to-point
 ip ospf cost 10
exit
end
```

Compare `172.16.1.0/24` in Area 0 vs Area 2 on `r3`, and inspect `r1`'s LSDB:

```on:r3
show ip ospf database
show ip ospf database summary 172.16.1.0
```

```vendors
ios-xe:
  cmd: show ip ospf database summary 172.16.1.0
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_ospf/command/iro-cr-book/ospf-s1.html
sros:
  cmd: show router ospf database type summary
  doc: https://infocenter.nokia.com/public/7750SR160R4A/topic/com.sr.unicast/html/ospf_show_cli.html
```

```on:r1
show ip ospf database
```

On `r3`, the same prefix now appears twice, once per area:

```text
                Summary Link States (Area 0.0.0.0)
  Link State ID: 172.16.1.0 (summary Network Number)
  Advertising Router: 10.255.0.2
  Network Mask: /24
        TOS: 0  Metric: 20

                Summary Link States (Area 0.0.0.2)
  Link State ID: 172.16.1.0 (summary Network Number)
  Advertising Router: 10.255.0.3
  Network Mask: /24
        TOS: 0  Metric: 30
```

### What happened

Enabling Area `0.0.0.0` promoted `r2` into an ABR. FRR 10.4 follows RFC 3509 (`ospf abr-type cisco` is its default) and acts as an ABR only once it has an active Area 0 interface; `show ip ospf` now says `This router is an ABR, ABR type is: Alternative Cisco`.

`r2` kept `r1`'s Type 1 Router-LSA inside Area 1 and injected individual Type 3 Summary-LSAs (`192.168.1.0/24`, `172.16.1–3.0/24`, `10.255.0.1/32`) into Area 0, each at its cost from `r2`: `10` for `r1`'s loopback, `20` for the subnets behind `r1` (the `r2–r1` link `10` plus the `10` that FRR gives an Ethernet or dummy interface, while a loopback costs `0`).

`r3` then re-originated every one into Area 2 with `Advertising Router: 10.255.0.3` and its own cost added (`172.16.1.0/24` goes from `20` to `30`). Notice `r1` received Type 3 summaries for Area 0 and Area 2 — **but still nothing from Area 3 (`192.168.2.0/24`)**, which we solve in lab 3.

> **Think about it:** If a router learns the same prefix via an intra-area Type 1 Router-LSA (cost `500`) and via an inter-area Type 3 Summary-LSA (cost `10`), RFC 2328 §16.2 always picks the intra-area route. Why?

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-multi-area-abr-summary-frr
```

## Security lens

- Because Type 3 Summary-LSAs carry no topology graph, a compromised ABR can inject forged inter-area prefixes with artificially low metrics into Area 0 and silently divert traffic from every other area.
- Notice it: `show ip ospf database summary` reveals which ABR (`Advertising Router`) originated each inter-area prefix.
- Stop it: apply prefix filtering (`filter-list` / import-export policy) at ABR boundaries so non-backbone areas can only advertise their assigned address blocks into Area 0, and authenticate Area 0 links.

## Further consideration

1. What forwarding loop would occur if an ABR preferred a lower-cost Type 3 Summary-LSA learned through Area 0 (`O IA`) over its own area's Type 1 intra-area path (`O`)?
2. Why does isolating Area 1 from Area 0 shrink SPF CPU (Central Processing Unit) load when a link flaps inside Area 1 — and what still leaks into Area 0 if you don't summarize (the next lab)?

## Reference

- [RFC 2328 §3.1–§3.3](https://www.rfc-editor.org/rfc/rfc2328#section-3): Areas, the Backbone Rule (§3.2), and ABRs (§3.3)
- [RFC 2328 §12.4.3](https://www.rfc-editor.org/rfc/rfc2328#section-12.4.3): Type 3 Summary-LSAs
- [RFC 2328 §16.2](https://www.rfc-editor.org/rfc/rfc2328#section-16.2): Inter-area route calculation
- [RFC 3509](https://www.rfc-editor.org/rfc/rfc3509): Alternative Implementations of OSPF Area Border Routers
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `show ip ospf database summary`
