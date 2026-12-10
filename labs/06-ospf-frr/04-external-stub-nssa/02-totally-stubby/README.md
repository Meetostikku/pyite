# Stub and Totally Stubby areas

## Scenario

In the last lab `r3` redistributed two external routes as Type 5 Link-State Advertisements (LSAs), which flooded all the way into Area 1 alongside Type 3 and Type 4 summaries. `r1` now holds a dozen LSAs even though it has only **one** exit (`r2`) to the rest of the network. In this lab you convert Area 1 into a **Totally Stubby area**, shrinking `r1`'s Link-State Database (LSDB) down to 3 LSAs and a single `0.0.0.0/0` default route.

| Node | Platform | Role | Area 1 Config |
|------|----------|------|---------------|
| `r1` | FRRouting (FRR) | Area 1 internal router | `area 0.0.0.1 stub` |
| `r2` | FRR | Area Border Router (ABR) (Area 1 ↔ Area 0) | `area 0.0.0.1 stub no-summary` |

## Concepts for this lab

In `ospf-external-stub-nssa-asbr-external-frr` you saw Type 4 and Type 5 Link-State Advertisements (LSAs) flood into every normal area; for the full comparison of area types, read `ospf-reading-areas-external-and-stubs`. This lab adds **Stub** and **Totally Stubby** areas, the Hello Options **`E`-bit**, and ABR default-route injection.

### Stub vs Totally Stubby areas (RFC 2328 §3.6)

Think of a cul-de-sac with one exit road: you do not need a map of every city in the country — one sign saying *"All other destinations → Main Highway"* is enough. Open Shortest Path First (OSPF) offers two levels of filtering on such single-exit areas. Request for Comments (RFC) 2328 §3.6 defines the stub area; §12.4.3.1 lets an ABR send only some, or none, of its summaries into a stub area "under configuration control", and vendors call the none-at-all choice **totally stubby**:

- **Stub area:** The Area Border Router (ABR) blocks **Type 4** and **Type 5** external LSAs from entering the area and automatically injects a **`0.0.0.0/0` Type 3 Summary-LSA default**. No Autonomous System Boundary Router (ASBR) is allowed inside a Stub area, and Area `0.0.0.0` itself can never be configured as a stub.
- **Totally Stubby area** (`area <id> stub no-summary` on the ABR only; Nokia calls it `summaries false`, in the vendor tabs): blocks **Type 3** inter-area summaries as well, leaving only intra-area Type 1/2 LSAs plus the single `0.0.0.0/0` Type 3 default.

For example, imagine an enterprise with 500 redistributed external routes and 80 inter-area prefixes feeding a single-exit branch area containing 2 routers. As a **normal** area, the branch holds `582+` LSAs and recalculates external routes on every Internet or partner flap. As a **Stub** area, it drops to `83` LSAs (Type 1/2 + 80 Type 3 + 1 default). As a **Totally Stubby** area, it shrinks to just **`3` LSAs** (2 Router-LSAs + `0.0.0.0/0`).

Step through that branch area as it goes from normal to stub to totally stubby:

```show
title: Each step of stubbiness removes LSA types at the ABR
text: The enterprise example above, a two-router branch area behind one ABR.
simplifies: The text's example counts, not this lab's; LSAs are drawn as one frame per type.
stage:
  nodes:
    core: {at: [40, 130], label: "Area 0 · ASBRs"}
    abr: {at: [300, 130], label: ABR}
    br1: {at: [560, 60], label: branch router}
    br2: {at: [560, 200], label: branch router}
  links: [core-abr, abr-br1, abr-br2, br1-br2]
tables:
  "Branch area LSDB":
    columns: [LSA type, normal, stub, totally stubby]
    rows:
      - [Type 1 (routers), "2", "-", "-"]
      - [Type 3 (inter-area), "80", "-", "-"]
      - [Type 4 (ASBR summary), "a few", "-", "-"]
      - [Type 5 (external), "500", "-", "-"]
      - [Type 3 default, "0", "-", "-"]
simulate:
  - caption: As a normal area, the ABR passes in 80 Type 3 summaries, the Type 4 signposts and all 500 Type 5 externals. Every external flap reaches the branch, though it can only ever leave via the ABR.
    send: [{path: [core, abr, br1], label: "Types 3, 4, 5", pdu: {proto: OSPF LS Update, LSAs: "Type 3 ×80, Type 4, Type 5 ×500", Into: normal branch area}, tag: [LSAs], color: "#1c7ed6"}]
  - caption: As a stub area, the ABR blocks Types 4 and 5 and injects one Type 3 default route, 0.0.0.0/0. External flaps no longer reach the branch.
    send: [{from: abr, to: br1, label: "Type 3 · 0.0.0.0/0", pdu: {proto: OSPF LS Update, LSA: Summary-LSA 0.0.0.0, Mask: 0.0.0.0, Adv Router: the ABR}, tag: [LSA, Mask], color: "#2b8a3e"}]
    ports: {abr:br1: {text: no 4 or 5, tone: info}, abr:br2: {text: no 4 or 5, tone: info}}
    tables: {"Branch area LSDB": {set: [[Type 1 (routers), "2", "2", "-"], [Type 3 (inter-area), "80", "80", "-"], [Type 4 (ASBR summary), "a few", "0", "-"], [Type 5 (external), "500", "0", "-"], [Type 3 default, "0", "1", "-"]]}}
  - caption: As a totally stubby area, the ABR also stops the 80 inter-area summaries. The branch keeps its own two Router-LSAs and the default, three LSAs in all.
    ports: {abr:br1: {text: default only, tone: ok}, abr:br2: {text: default only, tone: ok}}
    tables: {"Branch area LSDB": {set: [[Type 1 (routers), "2", "2", "2"], [Type 3 (inter-area), "80", "80", "0"], [Type 4 (ASBR summary), "a few", "0", "0"], [Type 5 (external), "500", "0", "0"], [Type 3 default, "0", "1", "1"]]}}
  - caption: A branch router's packet with any destination outside the area follows the default route to the ABR, which holds the full table and forwards it on.
    send: [{path: [br2, abr, core], label: "dst 203.0.113.9", color: "#e8590c"}]
```

```mermaid
flowchart LR
  A0["Area 0<br/>(Types 3, 4, 5)"] --> ABR["r2 ABR<br/>(stub no-summary)"]
  ABR -- "Blocks Types 3, 4, 5<br/>Injects 0.0.0.0/0 only" --> R1["r1 (Area 1)<br/>3 LSAs total"]
```

### The default route and its cost

The default that the ABR injects is an ordinary Type 3 Summary-LSA with Link State ID `0.0.0.0` (RFC 2328 calls it DefaultDestination) and mask `0.0.0.0`. Its metric is a per-area setting called **StubDefaultCost** (RFC 2328 Appendix C.2); FRR sets it to `1` unless you change it with `area <id> default-cost`. `r1` adds its own cost to `r2` (`10`) to that, which is why its default route shows metric `11`.

On the wire the default is small: the standard 20-byte LSA header, then a 4-byte network mask and a 4-byte metric word, 28 bytes in all. The header fields are the ones every LSA has; the Link State ID and the mask are both `0.0.0.0`, which is what makes this summary "the default" rather than a route to some network:

```figure
type: header
title: The default Summary-LSA that r2 originates into Area 1
note: "Layout from RFC 2328 §A.4.1 (LSA header) and §A.4.4 (Summary-LSA)."
fields:
  - {name: LS Age, bits: 16, about: "seconds since origination; starts near 0 right after the conversion"}
  - {name: Options, bits: 8, about: "E-bit clear: originated into a stub area"}
  - {name: LS Type, bits: 8, value: 3, about: "3 Summary-LSA (network); 4 would be an ASBR summary"}
  - {name: Link State ID, bits: 32, value: 0.0.0.0, highlight: true, about: "DefaultDestination"}
  - {name: Advertising Router, bits: 32, value: 10.255.0.2, about: "r2, the ABR"}
  - {name: LS Sequence Number, bits: 32}
  - {name: LS Checksum, bits: 16}
  - {name: Length, bits: 16, value: 28, about: "bytes, header included"}
  - {name: Network Mask, bits: 32, value: 0.0.0.0, highlight: true}
  - {name: "0", bits: 8, value: 0, about: "unused, sent as zero"}
  - {name: Metric, bits: 24, value: 1, about: "StubDefaultCost"}
```

Two details follow from that layout. The metric is 24 bits, the same units as interface costs, and `r1` adds its own cost to `r2` to it, exactly as for any other Type 3. And because the LSA is a Type 3, a totally stubby area does not mean "no Type 3 at all": `no-summary` stops every Type 3 *except* this one (RFC 2328 §12.4.3.1).

With two ABRs, each originates its own default and every router in the area picks the one with the lower total cost. Giving one ABR a higher StubDefaultCost makes it the backup exit. What the area gives up is a choice per destination: with only defaults, a router can't see that one ABR is closer to some networks than the other, so part of the traffic takes the longer way out. RFC 2328 §12.4.3.1 names that trade-off, sub-optimal inter-area routing that still works.

### Why the `E`-bit must match on every router, while `no-summary` is ABR-only

Every OSPF Hello packet carries an 8-bit **Options** field (RFC 2328 Appendix A.2) containing the **`E`-bit** (External Routing Capability, bit `0x02`). Normal areas advertise `E=1`; Stub areas advertise `E=0`. Under RFC 2328 §10.5, a router silently drops any Hello whose `E`-bit disagrees with its own area type before the neighbor even reaches `Init` — preventing a half-stub area where some routers accept Type 5 LSAs and others reject them.

Because both Stub and Totally Stubby areas advertise the exact same `E=0` in Hellos, internal routers (`r1`) only need `stub`. Only the ABR (`r2`) needs `no-summary` because only the ABR decides which Type 3 Summary-LSAs to originate into the area.

<details class="deeper"><summary>Going deeper: everywhere the E-bit is checked</summary>

The `E`-bit sits in the Options byte, which OSPF carries in three places, and stub areas are enforced at each:

| Where | Rule | Source |
|-------|------|--------|
| Hello | A Hello whose `E`-bit disagrees with the receiving interface's area is dropped. | RFC 2328 §10.5 |
| Database Description (DD) packet | A neighbor in a stub area that lists a Type 5 in its DD packets triggers the SeqNumberMismatch event, and the database exchange restarts. | RFC 2328 §10.6 |
| LSA header | LSAs originated into a stub area carry `E=0`; a Type 5 is never flooded into one. | RFC 2328 §3.6, §13 |

The first check is the one you will meet in practice: a half-configured stub area shows no neighbor at all, because the Hellos are dropped before the neighbor is even created. FRR does log a warning for each dropped Hello, showing both Options bytes (`[Hello:RECV]: my options: …, his options: …`, from `ospfd/ospf_packet.c`).

RFC 2328 §3.6 adds two restrictions that follow from the same idea. No ASBR may sit inside a stub area, since it would have nowhere to flood its Type 5 LSAs. And no virtual link may cross a stub area, since the backbone's Type 5 LSAs would have to cross it too. The next lab's Not-So-Stubby Area (NSSA) lifts the first restriction.

</details>

### Reading `show ip ospf database` after stub conversion

In `show ip ospf database` on `r1`, every area heading gains a `[Stub]` tag (`Router Link States (Area 0.0.0.1 [Stub])`). Under `Summary Link States`, the line with `Link ID 0.0.0.0`, `ADV Router 10.255.0.2` and `Route 0.0.0.0/0` is the ABR's automatic default route (`Age` starts near `0` right after conversion). Lines with `Age 3600` are old LSAs being flushed (MaxAge); ignore them. Two Router-LSAs plus that single `0.0.0.0` summary, with no live `ASBR-Summary` entries, confirm Area 1 is Totally Stubby. The `AS External Link States` section is AS-wide rather than per area, so the two old Type 5 LSAs linger there until they age out; `show ip route ospf` proves `r1` no longer uses them.

## Before you start

- `ospf-external-stub-nssa-asbr-external-frr`: Type 4 ASBR-Summary and Type 5 AS-External LSAs.

## Stub and Totally Stubby areas

Count the entries in `r1`'s LSDB right now (`show ip ospf database`): 12 LSAs: 2 Router, 7 Summary (Type 3), 1 ASBR-Summary (Type 4) and 2 AS-External (Type 5), even though `r1` has only **one** exit (`r2`). In a real company with thousands of external routes, flooding all of them into single-homed branch areas wastes memory and Central Processing Unit (CPU) cycles for zero benefit.

**Predict.** Once Area 1 becomes Totally Stubby, how many total LSAs will remain in `r1`'s LSDB, and what happens to the `r1–r2` adjacency if you configure `stub` on `r1` before `r2`?

**Task 1.** Convert Area `0.0.0.1` into a **Totally Stubby area** by setting `stub` on `r1` and `stub no-summary` on ABR `r2`:

```on:r1
configure terminal
router ospf
 area 0.0.0.1 stub
exit
end
```

```on:r2
configure terminal
router ospf
 area 0.0.0.1 stub no-summary
exit
end
```

```vendors
ios-xe:
  cmd: |
    router ospf 1
     area 1 stub no-summary
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr3-fwd/ospf/ospf-configuration-guide/ospf.html
sros:
  cmd: |
    /configure router "Base" ospf 0 area 0.0.0.1 stub summaries false
  doc: https://documentation.nokia.com/sr/23-10-2/books/unicast-routing-protocols/ospf-unicast-routing-protocols.html
```

Inspect `r1`'s shrunken LSDB and route table, and open **Capture** on `r1:eth2` (**OSPF** preset) to confirm `External Routing: Not capable (0)` in the Hello Options:

```on:r1
show ip ospf database
show ip route ospf
```

Area 1 now counts **3 LSAs** in `r1`'s LSDB (2 Router + the `0.0.0.0` summary). The old Type 3 and Type 4 entries still show for a moment at Age `3600` (MaxAge) while they are flushed:

```text
       OSPF Router with ID (10.255.0.1)

                Router Link States (Area 0.0.0.1 [Stub])

Link ID         ADV Router      Age  Seq#       CkSum  Link count
10.255.0.1     10.255.0.1        15 0x80000006 0xda7c 4
10.255.0.2     10.255.0.2        16 0x80000004 0xaf46 2

                Summary Link States (Area 0.0.0.1 [Stub])

Link ID         ADV Router      Age  Seq#       CkSum  Route
0.0.0.0        10.255.0.2        16 0x80000001 0x2d25 0.0.0.0/0
10.0.2.0       10.255.0.2      3600 0x80000001 0xca71 10.0.2.0/31
10.0.3.0       10.255.0.2      3600 0x80000001 0x240d 10.0.3.0/31
10.0.4.0       10.255.0.2      3600 0x80000001 0x7da8 10.0.4.0/31
10.255.0.2     10.255.0.2      3600 0x80000001 0x6ed6 10.255.0.2/32
10.255.0.3     10.255.0.2      3600 0x80000001 0xc871 10.255.0.3/32
10.255.0.4     10.255.0.2      3600 0x80000001 0x230c 10.255.0.4/32
10.255.0.5     10.255.0.2      3600 0x80000001 0x7da6 10.255.0.5/32

                ASBR-Summary Link States (Area 0.0.0.1 [Stub])

Link ID         ADV Router      Age  Seq#       CkSum
10.255.0.3     10.255.0.2      3600 0x80000001 0xba7e

                AS External Link States

Link ID         ADV Router      Age  Seq#       CkSum  Route
198.51.100.0   10.255.0.3        31 0x80000001 0x1a9b E1 198.51.100.0/24 [0x0]
203.0.113.0    10.255.0.3        31 0x80000001 0x3323 E2 203.0.113.0/24 [0x0]
```

### What happened

Clearing the `E`-bit on both `r1` and `r2` rebuilt their adjacency in stub mode. Because `r2` had `no-summary`, it suppressed every Type 3, 4, and 5 LSA and injected only `0.0.0.0/0` (`metric 11` on `r1`), keeping `r1`'s LSDB tiny and immune to external churn. The two Type 5 LSAs that `r1` learned before the change stay in its AS-wide table until they age out, but `r2` no longer floods them and `r1` ignores them: its route table holds only the default.

Step through the end state, once both sides are stub:

```show
title: "Converting Area 1 into a Totally Stubby area (E-bit = 0)"
text: "After Task 1, Live mode on r1:eth2 shows Hellos with the E-bit clear. Simulate steps through the matching Hellos and r2 swapping Area 1's Type 3, 4 and 5 LSAs for one default route."
live: {link: "r1:eth2", filter: "proto 89", match: "Hello", label: "Stub Hello (E=0)", color: "#1c7ed6"}
tables:
  "r1: LSDB":
    columns: [LSA type, count]
    rows:
      - [Type 1 Router, "2"]
      - [Type 3 Summary, "7"]
      - [Type 4 ASBR-Summary, "1"]
      - [Type 5 External, "2"]
simulate:
  - caption: "Both r1 and r2 now treat Area 1 as stub, so both send Hellos with the E-bit clear (External Routing: Not capable). The bit matches on both sides, so the adjacency comes back to Full."
    send:
      - {from: r1, to: r2, label: "Hello (Options E=0, Stub)", color: "#1c7ed6", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area: 0.0.0.1, Options E-bit: 0 (stub), Hello/Dead: 10/40 s}, tag: [Options E-bit]}
      - {from: r2, to: r1, label: "Hello (Options E=0, Stub)", color: "#1c7ed6", at: 0.6, pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area: 0.0.0.1, Options E-bit: 0 (stub), Hello/Dead: 10/40 s}, tag: [Options E-bit]}
  - caption: "As the stub ABR, r2 no longer floods Type 4 or Type 5 LSAs into Area 1. With no-summary it drops the inter-area Type 3s too, and originates just one Type 3 for the default route, 0.0.0.0/0."
    send:
      - {from: r2, to: r1, label: "Type 3 Default 0.0.0.0/0 only", color: "#2b8a3e", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.1, LSA: Summary-LSA 0.0.0.0, Mask: 0.0.0.0, Adv Router: 10.255.0.2}, tag: [LSA, Mask]}
    tables: {"r1: LSDB": {set: [[Type 3 Summary, "1 (default)"], [Type 4 ASBR-Summary, "0"], [Type 5 External, "2 (ageing out, unused)"]]}}
  - caption: "Area 1 in r1's database is down to 3 LSAs. The two old Type 5s sit in its AS-wide table until they age out, but r1 no longer uses them. Everything outside Area 1 now follows 0.0.0.0/0 via r2, its only exit anyway, at metric 11. An external route flapping elsewhere no longer reaches r1 at all."
```

Step through the order of Task 1 as it played out on the wire:

```show
title: Stub on r1 first, then on r2
text: Watch the E-bit in the r1–r2 Hellos while only one side is stub.
simplifies: Hellos every 10 seconds are compressed into single steps; the database exchange after the fix is one step.
start:
  ports:
    r1:eth2: {text: Full, tone: ok}
    r2:eth1: {text: Full, tone: ok}
simulate:
  - caption: You commit stub on r1. Its Hellos now carry E=0, while r2, still normal, sends E=1.
    send:
      - {from: r1, to: r2, label: "Hello · E=0", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area: 0.0.0.1, Options E-bit: 0 (stub)}, tag: [Options E-bit], new: [Options E-bit], color: "#1c7ed6", drop: "E-bit mismatch"}
      - {from: r2, to: r1, label: "Hello · E=1", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area: 0.0.0.1, Options E-bit: 1 (normal)}, tag: [Options E-bit], color: "#1c7ed6", drop: "E-bit mismatch", at: 0.4}
  - caption: Each side silently drops the other's Hellos. After the 40-second dead interval the adjacency is gone and r1 has no routes beyond r2.
    ports: {r1:eth2: {text: Down, tone: bad}, r2:eth1: {text: Down, tone: bad}}
  - caption: You commit stub no-summary on r2. Both now send E=0, the Hellos are accepted and the pair goes Full again.
    send:
      - {from: r2, to: r1, label: "Hello · E=0", pdu: {proto: OSPF Hello, Router ID: 10.255.0.2, Area: 0.0.0.1, Options E-bit: 0 (stub)}, tag: [Options E-bit], new: [Options E-bit], color: "#1c7ed6"}
      - {from: r1, to: r2, label: "Hello · E=0", pdu: {proto: OSPF Hello, Router ID: 10.255.0.1, Area: 0.0.0.1, Options E-bit: 0 (stub)}, tag: [Options E-bit], color: "#1c7ed6", at: 0.4}
    ports: {r1:eth2: {text: Full · stub, tone: ok}, r2:eth1: {text: Full · stub, tone: ok}}
  - caption: r2 sends only the Type 3 default into Area 1. h1's traffic with destination h2 follows 0.0.0.0/0 towards r2, which has the specific routes.
    send:
      - {from: r2, to: r1, label: "Type 3 · 0.0.0.0/0", pdu: {proto: OSPF LS Update, Router ID: 10.255.0.2, Area: 0.0.0.1, LSA: Summary-LSA 0.0.0.0, Mask: 0.0.0.0, Adv Router: 10.255.0.2}, tag: [LSA, Mask], color: "#2b8a3e"}
      - {path: [h1, r1, r2, r3], label: "dst 192.168.2.10", color: "#e8590c", at: 0.6}
```

```quiz
question: "Only `r2` was given `no-summary`. Why didn't `r1` need it too?"
choices:
  - text: "r1 inherits it from r2 through the Hello Options"
    why: "Hellos carry only E=0 for both stub and totally stubby; there is no bit that says 'no summaries'."
  - text: "Only the ABR originates Type 3 summaries, so only the ABR decides whether to send them"
    correct: true
    why: "r1 is an internal router; it never originates Type 3s into Area 1. Blocking them is the ABR's choice alone."
  - text: "FRR ignores no-summary on internal routers by mistake"
    why: "This is the same on every vendor: the setting means something only on the router that originates summaries."
```

```quiz
question: "During Task 1, `r1` was stub and `r2` was still normal. What did `r1`'s neighbor table show for `r2`?"
choices:
  - text: "Full, but without external routes"
    why: "They never stay Full: each drops the other's Hellos because the E-bit differs, and the dead interval removes the neighbor."
  - text: "Nothing: r2 dropped out after the dead interval"
    correct: true
    why: "A Hello whose E-bit disagrees with the area type is dropped before Init, so the existing adjacency times out."
  - text: "ExStart, because the databases differ"
    why: "Mismatched area types stop the Hellos, so the pair never reach the database exchange."
```

```quiz
question: "`r1` keeps three LSAs. How does it still reach `203.0.113.0/24`, an external route?"
choices:
  - text: "It doesn't; totally stubby areas can't reach external networks"
    why: "They reach everything; they just don't store the details. The default route covers it."
  - text: "Via the Type 3 default from r2; r2 holds the Type 5 and forwards the traffic on"
    correct: true
    why: "Any destination r1 has no specific route for matches 0.0.0.0/0 and goes to the single exit, r2, which has the full table."
  - text: "r2 tunnels the Type 5 to r1 inside the default LSA"
    why: "The default is a plain Type 3 with prefix 0.0.0.0/0; it carries no external routes."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check ospf-external-stub-nssa-totally-stubby-frr
```

## Security lens

- Converting branch areas to Stub or Totally Stubby limits blast radius: an external route-flooding attack in Area 0 cannot exhaust branch router memory or trigger Shortest Path First (SPF) storms on `r1`, and a compromised router inside Area 1 cannot inject Type 5 external routes into Area 0.
- Notice it: `show ip ospf database` on `r1` should show only Router LSAs and a single `0.0.0.0` summary in Area 1, and `show ip route ospf` should show no `E1`/`E2` routes.
- Stop it: combine Totally Stubby areas at single-exit edges with OSPF authentication and passive host-facing interfaces.

## Further consideration

1. Why must *every* router in a Stub area agree on the `E`-bit in Hellos, whereas only the ABR needs `no-summary` to make the area Totally Stubby?
2. If a branch area has **two** ABRs to Area 0, when does a Totally Stubby area cause suboptimal exit selection compared to a normal Stub area?

## Reference

- [RFC 2328 §A.2, §A.4.1, §A.4.4](https://www.rfc-editor.org/rfc/rfc2328#appendix-A.4.4): the Options field, the LSA header and the Summary-LSA layout, including the default (DefaultDestination, mask 0.0.0.0)
- [RFC 2328 §3.6](https://www.rfc-editor.org/rfc/rfc2328#section-3.6): Stub areas (`E`-bit clearing and default summary injection)
- [RFC 2328 §12.4.3.1](https://www.rfc-editor.org/rfc/rfc2328#section-12.4.3.1): Originating summary-LSAs into stub areas, StubDefaultCost
- [RFC 2328 §10.5–§10.6](https://www.rfc-editor.org/rfc/rfc2328#section-10.5): Hello and DD checks on the `E`-bit
- [FRR `ospfd/ospf_packet.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospf_packet.c): `flog_warn` on an E-bit mismatch in a received Hello
- [FRR `ospfd/ospfd.c`](https://github.com/FRRouting/frr/blob/stable/10.4/ospfd/ospfd.c): StubDefaultCost defaults to 1
- [FRRouting 10.4 OSPFv2 Documentation](https://docs.frrouting.org/en/latest/ospfd.html): `area stub` and `area stub no-summary`
