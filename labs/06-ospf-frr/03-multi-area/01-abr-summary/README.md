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
- Under original RFC 2328, simply having interfaces in two areas made a router an ABR. FRR 10.4 follows **RFC 3509** by default (`ospf abr-type cisco`), which requires an **active Area `0.0.0.0` attachment** before a router acts as an ABR and originates Type 3 summaries — preventing a border router with no way into the backbone from advertising paths it can't deliver.

<details class="deeper"><summary>Going deeper: exactly what RFC 3509 requires</summary>

RFC 3509 §2.1 defines two levels of "attached", and they matter at different moments:

- An area is **actively attached** if the router has at least one interface in it that is not
  `Down`. Under the Cisco interpretation (FRR's default, `ospf abr-type cisco`), a router is an
  ABR when it has more than one actively attached area and one of them is Area 0. So the moment
  Task 1 brings `r2`'s Area 0 interface up in Area 0, `r2` is an ABR: it sets the B-bit and summarizes Area 1's
  **intra-area** routes into Area 0, even before `r3` answers.
- A router has an **active backbone connection** when Area 0 is actively attached *and* it has at
  least one `Full` neighbor there. Only then does it also summarize **inter-area** routes (learned
  from Area 0) into its other areas. That's the step that lets `r1` learn Area 2.

`r4`, with interfaces in Areas 2 and 3 and none in Area 0, is not an ABR at all: no B-bit and no
summaries. It still runs SPF over both areas and can use summaries it hears in Area 2 for its own
routing, but nothing it knows about Area 3 leaves it. The RFC's second interpretation differs
only in requiring Area 0 to be *configured* rather than actively attached.

</details>

Step through what makes `r2` an ABR under RFC 3509:

```show
title: Two areas aren't enough; an ABR needs Area 0
text: r2 has interfaces in Area 1 today. Watch when it starts summarizing.
simplifies: Shows one prefix, 192.168.1.0/24; the Hellos and database exchange on the new Area 0 link are compressed into one step.
start:
  ports:
    r2:eth2: {text: no Area 0 yet, tone: warn}
simulate:
  - caption: r1 floods its Router-LSA (Type 1) with 192.168.1.0/24. It stays in Area 1, where r2 holds the full Area 1 map.
    send: [{from: r1, to: r2, label: "Type 1 · Area 1", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.1, Area: 0.0.0.1, LSA: Router-LSA 10.255.0.1, Stub: 192.168.1.0/24}, tag: [Area, LSA], color: "#1c7ed6"}]
  - caption: Without an active Area 0 attachment, RFC 3509 says r2 is not an ABR, so it originates no Type 3 summaries at all. Nothing about Area 1 leaves r2.
    ports: {r2:eth1: {text: not an ABR, tone: muted}}
  - caption: Once eth2 runs in Area 0.0.0.0 and r2 goes Full with r3, r2 sets the B-bit in its Router-LSAs and starts summarizing Area 1 into Area 0 as Type 3 Summary-LSAs.
    send: [{from: r2, to: r3, label: "Type 3 · 192.168.1.0/24", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.0, LSA: Summary-LSA 192.168.1.0, Adv Router: 10.255.0.2, Mask: 255.255.255.0, Metric: 20}, tag: [LSA, Metric], color: "#2b8a3e"}]
    ports: {r2:eth2: {text: Area 0 · Full, tone: ok}, r2:eth1: {text: ABR · B-bit, tone: ok}}
```

### Type 3 Summary-LSAs and distance-vector inter-area behavior

```figure
type: header
title: Type 3 Summary-LSA body, for 172.16.1.0/24 advertised by r3
note: "Layout from RFC 2328 Appendix A.4.3."
fields:
  - {name: Network Mask, bits: 32, value: "255.255.255.0", about: "Mask of the destination prefix; the prefix itself is the Link State ID in the LSA header"}
  - {name: TOS, bits: 8, value: 0, about: "Type of Service; always 0 in practice"}
  - {name: Metric, bits: 24, value: 30, highlight: true, about: "Cost from the ABR to the destination"}
```

A **Type 3 Summary-LSA** answers *"which prefix can this ABR reach, and at what cost?"* — it carries **zero link graph**, only the destination prefix (`Link State ID` + `Network Mask`) and a 24-bit cumulative `Metric`. Think of international mail: inside a country (one area) the postal service knows every street address; at the border (an ABR) it hands over a pouch labelled only *"for Country B — cost 30"*, hiding the street map inside.

When an internal router calculates an inter-area route (RFC 2328 §16.2), it does **not** re-run Dijkstra on the remote area. Instead, it performs one simple addition: `total cost = (intra-area SPF cost to the Advertising ABR) + (Metric inside the Type 3 Summary-LSA)`. For example, if `r4` in Area 2 has intra-area cost `10` to reach ABR `r3`, and `r3` advertises `172.16.1.0/24` in a Type 3 Summary-LSA with `Metric: 30`, `r4` installs `172.16.1.0/24` at total cost `10 + 30 = 40` via `r3`.

Step through `r4`'s one addition:

```show
title: r4 adds two numbers instead of running SPF on Area 1
text: r4 in Area 2 prices 172.16.1.0/24 using only its own Area 2 map and r3's Type 3.
simplifies: Uses the costs from the example above; SPF over Area 2 itself is shown as its result only.
tables:
  "r4: inter-area route to 172.16.1.0/24":
    columns: [part, value]
    rows: []
simulate:
  - caption: r3 floods a Type 3 into Area 2, "I reach 172.16.1.0/24 at cost 30", with Advertising Router 10.255.0.3.
    send: [{from: r3, to: r4, label: "Type 3 · 172.16.1.0/24 · 30", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Area: 0.0.0.2, LSA: Summary-LSA 172.16.1.0, Adv Router: 10.255.0.3, Mask: 255.255.255.0, Metric: 30}, tag: [Adv Router, Metric], color: "#1c7ed6"}]
    tables: {"r4: inter-area route to 172.16.1.0/24": {set: [[Type 3 metric from r3, "30"]]}}
  - caption: r4's own SPF over Area 2 already says ABR r3 is 10 away, out eth1.
    tables: {"r4: inter-area route to 172.16.1.0/24": {set: [[r4's cost to r3, "10"]]}}
  - caption: r4 adds them and installs 172.16.1.0/24 as an inter-area route (O IA) at 40 via r3. It never saw r1's links or Area 0's.
    tables: {"r4: inter-area route to 172.16.1.0/24": {set: [[total, "40 via r3 (O IA)"]]}}
  - caption: A packet with destination address 172.16.1.1 follows that route via r3, which knows the next step.
    send: [{path: [r4, r3, r2, r1], label: "dst 172.16.1.1", color: "#e8590c"}]
```

Because ABRs pass cumulative-cost rumors without link maps, **OSPF behaves like a distance-vector protocol between areas**. If Area 1, Area 2, and Area 3 were wired in a triangle without a central hub, an ABR could re-advertise a prefix around the ring and create a classic routing loop. To make inter-area loops impossible, **RFC 2328 §3.2** enforces the **Backbone Rule**:

1. Every non-backbone area must attach to Area `0.0.0.0`, and Area 0 must be contiguous, forming a loop-free hub-and-spoke tree of areas.
2. Into Area 0, an ABR summarizes only routes **inside its own areas** (intra-area); into a non-backbone area it summarizes both intra-area and inter-area routes (RFC 2328 §12.4.3). A summary learned from a non-backbone area is therefore never advertised back into Area 0.
3. An ABR builds its inter-area routes only from summaries heard **in Area 0** (§16.2), so all inter-area traffic crosses the backbone.
4. Every router strictly prefers **intra-area (`O`)** routes over **inter-area (`O IA`)** routes regardless of cost (RFC 2328 §11), so a router inside Area 1 never detours out through Area 0 to reach a prefix in its own area.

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
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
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

Step through how summaries crossed both borders once `r2` became an ABR:

```show
title: "Type 3 Summary-LSA origination and re-origination across Area 0"
text: "Live mode captures LS Updates on r2:eth2 during Task 1. Simulate steps through one Area 1 prefix going out to Area 2, and one Area 2 prefix coming back to Area 1."
live: {link: "r2:eth2", filter: "proto 89", match: "LS Update", label: "Type 3 LSU", color: "#2b8a3e"}
simulate:
  - caption: "r1 floods its Router-LSA (Type 1), which lists 192.168.1.0/24 as a stub link. Its scope is Area 1, so it reaches r2 and stops there."
    send:
      - {from: r1, to: r2, label: "Area 1 Type 1 (192.168.1.0/24)", color: "#1c7ed6", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.1, Area: 0.0.0.1, LSA: Router-LSA 10.255.0.1, Stub: 192.168.1.0/24}, tag: [Area, LSA]}
  - caption: "With eth2 now in Area 0, r2 is an ABR. It doesn't pass r1's map on; it originates a Type 3 Summary-LSA into Area 0 instead: 192.168.1.0/24 at metric 20 (the r2–r1 link's 10 plus r1's 10 on eth1), Advertising Router 10.255.0.2."
    send:
      - {from: r2, to: r3, label: "Area 0 Type 3 (Adv=r2, metric 20)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.0, LSA: Summary-LSA 192.168.1.0, Adv Router: 10.255.0.2, Metric: 20}, tag: [Adv Router, Metric]}
  - caption: "r3, the ABR into Area 2, doesn't forward r2's summary. It originates its own for the same prefix, with itself as Advertising Router (10.255.0.3) and the cost added up: 10 to reach r2 plus r2's 20 = 30."
    send:
      - {from: r3, to: r4, label: "Area 2 Type 3 (Adv=r3, metric 30)", color: "#e8590c", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Area: 0.0.0.2, LSA: Summary-LSA 192.168.1.0, Adv Router: 10.255.0.3, Metric: 30}, new: [Adv Router, Metric], tag: [Adv Router, Metric]}
  - caption: "The same happens the other way. r3 summarizes r4's loopback 10.255.0.4/32 from Area 2 into Area 0 at metric 10, and r2 re-originates it into Area 1 at metric 20, so r1 now learns Area 2. Area 3's 192.168.2.0/24 still never appears: r4 has no Area 0 link, so it isn't an ABR."
    send:
      - {from: r3, to: r2, label: "Area 0 Type 3 (10.255.0.4, metric 10)", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.3, Area: 0.0.0.0, LSA: Summary-LSA 10.255.0.4, Adv Router: 10.255.0.3, Metric: 10}, tag: [LSA, Metric]}
      - {from: r2, to: r1, label: "Area 1 Type 3 (Adv=r2, metric 20)", color: "#e8590c", at: 0.9, pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.1, LSA: Summary-LSA 10.255.0.4, Adv Router: 10.255.0.2, Metric: 20}, tag: [Adv Router, Metric]}
```

> **Think about it:** If a router learns the same prefix via an intra-area Type 1 Router-LSA (cost `500`) and via an inter-area Type 3 Summary-LSA (cost `10`), RFC 2328 §16.2 always picks the intra-area route. Why?

```quiz
question: "Before Task 1, `r2` already had interfaces in Area 1. Why didn't it send any Type 3 summaries?"
choices:
  - text: "Area 1 had no prefixes worth summarizing"
    why: "Area 1 had 192.168.1.0/24 and the three 172.16 /24s. The blocker was r2's role, not the prefixes."
  - text: "Under RFC 3509, r2 isn't an ABR until it has an active Area 0 attachment"
    correct: true
    why: "FRR follows RFC 3509 (its default abr-type cisco): interfaces in several areas aren't enough without Area 0. Task 1 gave r2 that attachment."
  - text: "r3 had to send its summaries first"
    why: "ABRs summarize independently. r2 originates its own Type 3s as soon as it is an ABR."
```

```quiz
question: "On `r3`, `172.16.1.0/24` appears in Area 0 with metric 20 (Advertising Router r2) and in Area 2 with metric 30. Where does the 30 come from?"
choices:
  - text: "r3 added its own cost to r2 (10) to r2's metric (20)"
    correct: true
    why: "Each ABR re-originates a summary under its own name with its full cost to the prefix: its intra-area cost to r2 plus r2's advertised metric."
  - text: "r3 added the cost of its own Area 2 link to r4 (10)"
    why: "That link lies beyond r3, not between r3 and the prefix. r3's cost runs towards r2: a cost-15 link to r2 would give 35."
  - text: "Area 2 adds 10 to every Type 3 by default"
    why: "Areas don't add cost. Only links do, through the ABR's own SPF."
```

```quiz
question: "Which rule stops an ABR from advertising a summary learned in Area 2 back into Area 0, around a ring of areas?"
choices:
  - text: "The Backbone Rule: inter-area routes only flow through Area 0, never from a non-backbone area back into it"
    correct: true
    why: "Between areas OSPF trusts costs like a distance-vector protocol, so it needs a loop-free hub-and-spoke shape, with Area 0 as the hub."
  - text: "Split horizon on each interface"
    why: "Split horizon is a distance-vector technique. OSPF's equivalent between areas is the Backbone Rule."
  - text: "The higher sequence number on the original LSA"
    why: "Sequence numbers decide which copy of one LSA is newer. They can't stop a summary looping between areas."
```

<details class="deeper"><summary>Going deeper: what areas really save, and what they cost</summary>

Areas cut two things. **Flooding**: a Router- or Network-LSA change reaches only the routers in
its own area, and other areas see at most a Type 3 change (none at all if the prefix and its cost
are unchanged, or if the ABR summarizes, the next lab). **SPF**: a change in Area 1 makes Area 2's
routers recompute only the affected inter-area routes, a few additions each (RFC 2328 §16.5), not
a Dijkstra run.

What areas do *not* cut is the number of routes: without summarization, every prefix in Area 1
still appears in every other area as its own Type 3. And they cost something: an ABR trusts the
cost another ABR advertises, so with two ABRs into an area, traffic may take a path that is
shortest *to the ABR* but not end to end. That's the price of hiding the map.

Area IDs are 32-bit numbers written like addresses: `0.0.0.1` and `1` are the same area, and FRR
accepts either form. Only `0.0.0.0` is special.

</details>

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
- [RFC 3509 §2.1–2.2](https://www.rfc-editor.org/rfc/rfc3509#section-2.1): Alternative Implementations of OSPF Area Border Routers (actively attached, active backbone connection, ABR definition)
- [RFC 2328 §16.5](https://www.rfc-editor.org/rfc/rfc2328#section-16.5): incremental updates for summary-LSA changes
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `show ip ospf database summary`
