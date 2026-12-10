# Node protection vs link protection (node-protection link-fallback)

## Scenario

Both edge routers (`r1` and `r3`) now run Intermediate System to Intermediate System (IS-IS) Topology-Independent Loop-Free Alternate (TI-LFA) with `100.00%` link-protection coverage. That protects traffic if the cable `r1–r2` breaks while `r2` stays alive — but not if `r2` itself crashes. In this lab you upgrade both edges to node protection with link fallback and watch how Free Range Routing (FRR) rewrites the repair stack for `r3`.

| Node | Role | Loopback | Current TI-LFA mode | Target TI-LFA mode |
|------|------|----------|---------------------|--------------------|
| `r1` | Edge · Point of Local Repair (PLR) | 10.255.0.1/32 | Link protection (`eth1`, `eth2`) | `node-protection link-fallback` |
| `r2` | Adjacent neighbor to bypass | 10.255.0.2/32 | — | Falls back to link protection for `10.255.0.2/32` |
| `r3` | Edge (Site B) | 10.255.0.3/32 | Link protection (`eth1`, `eth2`) | `node-protection link-fallback` |

## Before you start

- `srmpls-reading-fast-reroute`: link protection vs node protection, per-destination Q-space, and `link-fallback`.
- `srmpls-ti-lfa-ti-lfa-basics`: link-protecting TI-LFA and 3-label repair stacks on `r1` and `r3`.

## Concepts for this lab

In the previous lab you enabled link-protecting TI-LFA on `r1` and `r3`, pre-computing repair stacks that bridge P-space (`r5`) to Q-space (`r4`) when link `r1–r2` fails (`srmpls-reading-fast-reroute` covers P-space and Q-space math in full). This lab upgrades that protection to survive the loss of an entire neighboring router, not just a single cable.

**Why link protection fails when a router dies (Request for Comments, RFC 9855 §4; RFC 5286 §3.2).** Link protection removes only the failed link `r1–r2` from the Shortest Path First (SPF) graph and assumes adjacent router `r2` is still healthy and forwarding. If `r2` itself crashes, loses power, or reloads, any repair path computed against link-only Q-space `Q(destination, link r1–r2)` is allowed to enter a router whose shortest path to the destination still traverses `r2` — blackholing traffic into the dead node until global IS-IS convergence completes.

Step through what changes when the whole router `r2` disappears, not just its link to `r1`.

```show
title: Link-only Q-space can include the dead router
text: Step through r2 crashing, then the Q-space computed with r2 removed.
simplifies: Shown as a comparison of sets; FRR computes them in its SPF runs. Adj-SID values are shown by name.
tables:
  "Q-space for destination r3":
    columns: [computed against, members]
    rows:
      - ["link r1–r2", "r2, r3, r4"]
simulate:
  - caption: r2 crashes. Both of its links, r1–r2 and r2–r3, go dark at once.
    links: {r1:eth1: down, r2:eth2: down}
    ports: {r1:eth1: {text: r2 dead, tone: bad}, r3:eth1: {text: r2 dead, tone: bad}}
  - caption: Link protection assumed r2 still forwards, so r2 itself is in its Q-space. Any repair that relies on r2, or on a router whose path runs through r2, now ends in a dead router.
    send: [{path: [r1, r6], label: "repair via r2?", color: "#e8590c", drop: "r2 is gone"}]
  - caption: Node protection removes r2 and every link of r2 before computing. Only r3 and r4 are left in Q-space, and the repair lands on r3 with r4's Adj-SID toward it.
    tables: {"Q-space for destination r3": {set: [["node r2", "r3, r4"]]}}
    send: [{path: [r1, r6, r5, r4, r3], label: "16005·Adj·Adj", color: "#2b8a3e"}]
```

**How node protection recomputes Q-space and rewrites the repair stack.** Under **`node-protection`**, the PLR (`r1`) excises the entire adjacent router `r2` **and every link attached to `r2`** (`r1–r2` and `r2–r3`) before computing both the post-convergence SPF tree and per-destination reverse-SPF Q-space `Q(D, node r2)`. Because `r2` is gone from the graph, the repair list must deliver traffic directly into a node whose path to `D` avoids `r2` completely. On this ring for `10.255.0.3/32` (`r3`), FRR replaces the bottom Node Segment Identifier (Node-SID) `16003` with `r4`'s local Adjacency Segment Identifier (Adj-SID) toward `r3`, building `[16005 (r5), Adj(r5→r4), Adj(r4→r3)]` so the repair path lands directly on `r3` without ever risking a transit hop through `r2`.

**Why `link-fallback` is essential.** Excising `r2` creates one unavoidable edge case: `r2`'s own loopback (`10.255.0.2/32`) does not exist in a topology without `r2`. Strict `node-protection` alone therefore leaves `10.255.0.2/32` **unprotected** even against a plain fiber cut on `r1–r2` while `r2` is still alive. Adding **`link-fallback`** instructs FRR to compute a node-protecting stack for every prefix beyond `r2` and automatically fall back to link protection (`[16005, Adj(r5→r4), 16002]`) for `r2`'s own prefixes, preserving `100.00%` coverage.

**Worked example on this ring.** Compare the backup paths for `r3` (`10.255.0.3/32`) and `r2` (`10.255.0.2/32`) when `r1` sends repaired traffic around `r1 → r6 → r5 → r4`:

- For **`10.255.0.3/32`**, `r1` pushes `[16005, Adj(r5→r4), Adj(r4→r3)]` (backup metric `140`). `r6` pops `16005` by Penultimate Hop Popping (PHP) as the hop before `r5`, `r5` pops `Adj(r5→r4)` to cross `r5–r4`, and `r4` pops `Adj(r4→r3)` to deliver directly onto `r3` — guaranteeing `r2` is never traversed even if `r2` is dead.
- For **`10.255.0.2/32`**, `link-fallback` installs `[16005, Adj(r5→r4), 16002]` (backup metric `150`, one hop farther because packets must reach `r3` and then cross `r3–r2`).

On the wire the node-protecting repair is three 4-byte label stack entries in front of the IPv4 header, and the stack gets one entry shorter at every hop. The values below are from the sample output in Task 1 (`16005/15001/15000`): `15001` is `r5`'s Adj-SID toward `r4`, `15000` is `r4`'s toward `r3`. Only the bottom entry has the Bottom of Stack bit (S) set.

```figure
type: stack
title: A repaired packet for r3 after r2 dies, hop by hop round the south of the ring
note: "Label stack entries from RFC 3032 §2.1; labels from the sample show isis route backup output."
layers:
  - {name: Ethernet, bytes: 14}
  - {name: Top label, bytes: 4, about: "Node-SID of the P-node r5"}
  - {name: Middle label, bytes: 4, about: "r5's Adj-SID for its link to r4"}
  - {name: Bottom label, bytes: 4, about: "r4's Adj-SID for its link to r3"}
  - {name: IPv4, bytes: 20}
hops:
  - {at: "r1 → r6", values: {Top label: "16005", Middle label: "15001", Bottom label: "15000, S=1", IPv4: "dst 10.255.0.3"}}
  - {at: "r6 → r5", values: {Middle label: "15001", Bottom label: "15000, S=1", IPv4: "dst 10.255.0.3"}, drop: [Top label]}
  - {at: "r5 → r4", values: {Bottom label: "15000, S=1", IPv4: "dst 10.255.0.3"}, drop: [Top label, Middle label]}
  - {at: "r4 → r3", values: {IPv4: "dst 10.255.0.3"}, drop: [Top label, Middle label, Bottom label]}
```

An Adj-SID label means "send this out of one particular link", and only the router that advertised it knows which link. Each router announces its Adj-SIDs in its own Link State Protocol Data Unit (LSP), one Adj-SID sub-TLV (type-length-value, type 31 on a point-to-point link, RFC 8667 §2.2.1) inside the neighbor entry for that link. This is how `r1` learns the two values it pushes:

```figure
type: header
title: Adj-SID sub-TLV that r4 advertises for its link to r3
note: "Layout from RFC 8667 §2.2.1; flags as FRR sets them in isisd/isis_sr.c, sr_adj_sid_add_single(); value from the sample output."
fields:
  - {name: Type, bits: 8, value: 31}
  - {name: Length, bits: 8, value: 5, about: "flags, weight and a 3-byte label"}
  - {name: Flags, bits: 8, value: "V, L", highlight: true, about: "F B V L S P: FRR sets V and L, F for IPv6, never P"}
  - {name: Weight, bits: 8, about: "a load-balancing weight, defined in RFC 8402"}
  - {name: SID/Label, bits: 24, value: 15000, about: "a local label; the 20 rightmost bits carry it"}
```

The flags explain the warning under Task 1. **V** (Value) and **L** (Local) set together mean the field is a label that only `r4` understands, not an index into the Segment Routing Global Block (SRGB) like a Node-SID (RFC 8667 §2.1.1.1). **P** (Persistent) would promise that the value survives a restart or an interface flap; FRR never sets it, and takes each Adj-SID from its Segment Routing Local Block (SRLB) as the adjacency comes up. That is why a node-protecting stack that ends in Adj-SIDs can change after `r4` or `r5` restarts, while a Node-SID such as `16003` can't.

Step through the two backups side by side: node protection for `r3`, and link-fallback for `r2`'s own loopback.

```show
title: Node-protecting stack for r3, link fallback for r2
text: Step through each backup's labels as the packet goes round the ring.
simplifies: Adj-SID values are shown by name. The r2 backup is drawn for a cable cut, the only failure it can help with.
tables:
  "r1: show isis route backup":
    columns: [prefix, labels, metric]
    rows:
      - ["10.255.0.3/32", "16005 / Adj(r5→r4) / Adj(r4→r3)", "140"]
      - ["10.255.0.2/32", "16005 / Adj(r5→r4) / 16002", "150"]
simulate:
  - caption: For r3, r6 pops 16005 as the hop before r5, r5 pops its Adj-SID across the metric-100 link, and r4 pops its Adj-SID onto r3. No step can lead into r2.
    links: {r1:eth1: down}
    send: [{path: [r1, r6, r5, r4, r3], label: "16005·Adj·Adj", color: "#2b8a3e"}]
  - caption: For r2's loopback, the cable r1–r2 is cut but r2 is alive. The packet follows the same south path, then r2's Node-SID 16002 takes it from r4 through r3 to r2, one hop more (metric 150).
    send: [{path: [r1, r6, r5, r4, r3, r2], label: "16005·Adj·16002", color: "#2b8a3e"}]
  - caption: If r2 were really dead this second backup would go nowhere, but nothing could reach a dead router's loopback anyway. With link-fallback, coverage stays at 100%.
```

**What it looks like in `show` output.** In `show isis route backup`, `10.255.0.3/32` changes from `16005/<adj>/16003` to `16005/<adj>/<adj>` while `10.255.0.2/32` keeps `16005/<adj>/16002`. In `show ip route 10.255.0.3/32`, the primary nexthop (`* 10.0.1.1, via eth1, label 16003`) displays **`backup 0`**, pointing to the pre-installed backup line **`b 10.0.6.0, via eth2, label 16005/15001/15000`**, and `show mpls table json` exposes the same stack under `backupNexthops` inside Zebra.

## Protecting against a dead neighbor router

Watch how FRR's decision logic handles `r2`'s own loopback versus destinations beyond `r2`:

```mermaid
flowchart TD
  A[Primary nexthop r2 fails] --> B{Destination is r2 itself?}
  B -->|yes| C[link-fallback: protect link r1-r2 only]
  B -->|no| D[node-protection: remove r2 and all its links]
  D --> E[Compute Q-space avoiding node r2]
  E --> F[Install repair stack bypassing r2]
```

**Predict.** After upgrading `r1` to `node-protection link-fallback`, compare `10.255.0.3/32` (`r3`) and `10.255.0.2/32` (`r2`) in `show isis route backup`. Why does `10.255.0.3/32`'s bottom label change from Node Segment Identifier (Node-SID) `16003` to `r4`'s local Adjacency Segment Identifier (Adj-SID) toward `r3`, while `10.255.0.2/32` keeps `16002`?

**Task 1.** Upgrade TI-LFA to `node-protection link-fallback` on `eth1` and `eth2` on both `r1` and `r3`:

```on:r1
configure terminal
interface eth1
 isis fast-reroute ti-lfa node-protection link-fallback
exit
interface eth2
 isis fast-reroute ti-lfa node-protection link-fallback
exit
end
```

```vendors
ios-xr:
  cmd: |
    router isis core
     interface GigabitEthernet0/0/0/1
      address-family ipv4 unicast
       fast-reroute per-prefix ti-lfa
       fast-reroute per-prefix tiebreaker node-protecting index 100
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/24xx/configuration/guide/b-segment-routing-cg-ncs5500-24xx/configuring-topology-independent-loop-free-alternate.html
junos:
  cmd: |
    set protocols isis interface ge-0/0/1.0 level 2 post-convergence-lfa node-protection
  doc: https://apps.juniper.net/feature-explorer/feature/5767
sros:
  cmd: |
    configure router isis loopfree-alternates ti-lfa node-protect
  doc: https://documentation.nokia.com/sar-gen-2/26-7/7705-sar/books/segment-routing-pce-user/segment-rout-with-mpls-data-plane-sr-mpls.html
```

```on:r3
configure terminal
interface eth1
 isis fast-reroute ti-lfa node-protection link-fallback
exit
interface eth2
 isis fast-reroute ti-lfa node-protection link-fallback
exit
end
```

Inspect the updated backup routes and Zebra Routing Information Base (RIB) and Multiprotocol Label Switching (MPLS) Label Forwarding Information Base (LFIB) backup nexthops on `r1`:

```on:r1
show isis route backup
show ip route 10.255.0.3/32
show mpls table json
```

```vendors
ios-xr:
  cmd: |
    show isis fast-reroute 10.255.0.3/32 detail
    show mpls forwarding
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/24xx/configuration/guide/b-segment-routing-cg-ncs5500-24xx/configuring-topology-independent-loop-free-alternate.html
```

```text
IS-IS L2 IPv4 routing table:

 Prefix         Metric  Interface  Nexthop   Label(s)
 ---------------------------------------------------------------
 10.255.0.2/32  150     eth2       10.0.6.0  16005/15001/16002
 10.255.0.3/32  140     eth2       10.0.6.0  16005/15001/15000
 10.255.0.4/32  130     eth2       10.0.6.0  16005/15001

Routing entry for 10.255.0.3/32
  Known via "isis", distance 115, metric 30, best
  * 10.0.1.1, via eth1, label 16003, weight 1, backup 0
      b 10.0.6.0, via eth2, label 16005/15001/15000, weight 1
```

*(Because FRR allocates dynamic Adj-SIDs from `15000–15999` in neighbor bring-up order, `15000` and `15001` may swap across restarts; verify exact values in `show isis database detail r4.00-00` and `r5.00-00`.)*

### What happened

Under `node-protection`, FRR excised node `r2` completely and computed per-destination Q-space `Q(r3, node r2)`. To guarantee the repair path lands directly on `r3` without ever touching `r2`, FRR built `[16005 (r5), Adj(r5→r4), Adj(r4→r3)]` (`16005/15001/15000`). Meanwhile `10.255.0.2/32` automatically fell back via `link-fallback` to `[16005, Adj(r5→r4), 16002]`, preserving `100.00%` total coverage.

In `show ip route 10.255.0.3/32`, the primary nexthop (`* 10.0.1.1, via eth1, label 16003`) carries **`backup 0`**, pointing to backup entry index `0` on the next line (**`b 10.0.6.0, via eth2, label 16005/15001/15000`**). In `show mpls table json`, Zebra stores the same stack under `backupNexthops`, ready for immediate activation on failure.

<details class="deeper"><summary>Going deeper: why the stack ends in an Adj-SID, and how the network learns r2 died</summary>

**An encoding choice, not a requirement.** On this ring `r4`'s own shortest path to `r3` is the
direct `r4–r3` link, so pushing `16003` underneath would also have kept the repair away from `r2`.
RFC 9855 §3 only requires the repair list to be loop-free along the post-convergence path and lets
each implementation choose how to encode it ("free to use any local optimization"). FRR's node
protection encodes the last hop with `r4`'s Adj-SID; another vendor might push `16003` and reach
the same path. What you can rely on is the path, not the exact labels. The cost of FRR's choice is
that it depends on a dynamic Adj-SID, which can change if `r4` restarts.

**What the rest of the network sees.** A dead `r2` can't flood anything, so its last Link State Protocol Data Unit (LSP) stays
in every link-state database (LSDB), still claiming links to `r1` and `r3`. Two things stop routers from using it. First,
`r1` and `r3` lose their adjacencies (after Bidirectional Forwarding Detection (BFD) or the IS-IS hold time) and re-originate their own
LSPs without `r2`. Second, SPF runs the Interior Gateway Protocol (IGP)'s **two-way connectivity check** (RFC 9350 §13 refers to it as the existing check): a link is used only if both
ends list each other, so `r2`'s one-sided claims are ignored at once. `r2`'s LSP then counts down
its Remaining Lifetime (FRR's default maximum LSP lifetime, set with `max-lsp-lifetime`, is 1200 s) and is purged. TI-LFA covers
traffic during the first part of that sequence, before the new LSPs have reached everyone.

</details>

<details class="deeper"><summary>Going deeper: Zebra backup nexthops vs hardware ASICs</summary>

Hardware router Application-Specific Integrated Circuits (ASICs) install both primary and TI-LFA backup nexthop groups directly in silicon for sub-50 ms switchover. The Linux kernel Internet Protocol (IP) version 4 (IPv4) and MPLS Forwarding Information Base (FIB) does not natively store an inactive backup nexthop group; FRR `zebra` holds `backupNexthops` in userspace and reprograms the kernel route as soon as link-down or Bidirectional Forwarding Detection (BFD) triggers, while the control-plane calculation and label stacks are identical.

</details>

```quiz
question: "Under node-protection, why does r3's backup end in r4's Adj-SID toward r3 rather than 16003?"
choices:
  - text: "With r2 removed from the graph, the repair must land on r3 directly so no step can lead into r2"
    correct: true
    why: "The Adj-SID pins the last hop to the r4–r3 link. FRR builds the repair against Q(r3, node r2) and so avoids relying on any path through r2."
  - text: "Because 16003 is unreachable when r2 is up"
    why: "16003 works fine; node protection just avoids any instruction that might use r2."
  - text: "Because r4 has no Node-SID"
    why: "r4 has 16004; the question is about the last hop onto r3."
```

```quiz
question: "Without link-fallback, what happens to 10.255.0.2/32 on r1?"
choices:
  - text: "It is left unprotected, even against a simple cable cut on r1–r2"
    correct: true
    why: "Node protection removes r2 from the graph, so its loopback has no node-protecting path. link-fallback adds a link-protecting backup for it."
  - text: "It gets a node-protecting backup through r3"
    why: "With r2 removed from the graph, its loopback doesn't exist there; no path can be computed."
  - text: "It is protected by classic LFA instead"
    why: "There is no LFA on this ring, as the previous lab showed."
```

```quiz
question: "In `show ip route 10.255.0.3/32`, the primary nexthop shows `backup 0`. What is entry 0?"
choices:
  - text: "The pre-installed TI-LFA backup: via eth2, labels 16005/15001/15000"
    correct: true
    why: "Zebra holds the backup nexthop ready, so it can switch the instant eth1 or the neighbor fails."
  - text: "A second equal-cost primary path"
    why: "An equal-cost path would be another starred primary nexthop; the 'b' line is a backup only used after a failure."
  - text: "The route IS-IS will compute after convergence, not yet known"
    why: "It is known now: TI-LFA computed it in advance, and it happens to be the post-convergence path."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-ti-lfa-node-protection
```

## Security lens

- Without `link-fallback`, enabling strict `node-protection` silently drops protection on every adjacent router's own loopback, leaving management and Internal Border Gateway Protocol (iBGP) sessions to `r2` vulnerable to a single link flap.
- Node-protecting stacks replace global Node-SIDs with local Adj-SIDs; if an attacker spoofs an IS-IS Link State Protocol Data Unit (LSP) with a stale or wrong Adj-SID on `r4`, node-protected backup traffic is blackholed during a `r2` failure.
- Notice it: `show isis fast-reroute summary` shows `Unprotected > 0` if `link-fallback` is omitted, and `show isis route backup` reveals the exact Adj-SIDs used in each repair stack.
- Stop it: always pair `node-protection` with `link-fallback`, authenticate IS-IS LSPs, and verify `100.00%` coverage in automated checks.

## Further consideration

1. **Central Processing Unit (CPU) cost of node protection vs link protection:** Both modes need a post-convergence SPF per protected resource and reverse SPFs for Q-space, but node protection removes a whole neighbour and all its links, so more destinations need a deeper repair and a fresh Q-space check against that node. How does that scale in a dense spine-leaf or carrier core with hundreds of routers, and why do operators use prefix prioritization (`Critical / High / Medium / Low`)?
2. **Dual-homed edge routers and node protection:** Suppose `h2` were dual-homed to `r3` and `r4`. How does TI-LFA node protection interact with Border Gateway Protocol (BGP) Prefix Independent Convergence (PIC) Edge when `r3` itself fails?

## Reference

- [RFC 9855 §4–§6](https://www.rfc-editor.org/rfc/rfc9855#section-4): TI-LFA node protection, per-destination Q-space, and repair lists
- [RFC 5286 §3.2](https://www.rfc-editor.org/rfc/rfc5286#section-3.2): node-protecting LFA criterion
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032#section-2.1): the 4-byte label stack entry and its Bottom of Stack bit
- [RFC 8667 §2.1.1.1, §2.2.1](https://www.rfc-editor.org/rfc/rfc8667#section-2.2.1): Adj-SID sub-TLV (type 31), its F/B/V/L/S/P flags, and V+L meaning a 3-byte local label
- [FRR isisd/isis_sr.c, `sr_adj_sid_add_single()`](https://github.com/FRRouting/frr/blob/master/isisd/isis_sr.c): FRR sets V and L (F for IPv6, B for a backup Adj-SID), never P, and takes the label from the SRLB
- [RFC 9855 §3](https://www.rfc-editor.org/rfc/rfc9855#section-3): implementations may choose any loop-free encoding of the repair path
- [FRR IS-IS Fast Reroute documentation](https://docs.frrouting.org/en/latest/isisd.html#fast-reroute): `isis fast-reroute ti-lfa node-protection link-fallback`
- [FRR isisd/isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): `DEFAULT_LSP_LIFETIME` 1200, `DEFAULT_HELLO_INTERVAL` 3, `DEFAULT_HELLO_MULTIPLIER` 10 (Going deeper)
- [RFC 9350 §13](https://www.rfc-editor.org/rfc/rfc9350#section-13): mentions the IGP's existing two-way connectivity check (Going deeper)
