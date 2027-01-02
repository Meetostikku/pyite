# Node protection vs link protection (node-protection link-fallback)

## Introduction

**The story so far.** `srmpls-reading-fast-reroute` tells the story of fast reroute, from the
Loop-Free Alternate (LFA) to Topology-Independent LFA (TI-LFA). In `srmpls-ti-lfa-ti-lfa-basics`
you gave two routers a prepared detour for when one link fails.

**The problem this lab solves.** A detour computed for a broken link assumes the router at the far
end of the link still works. When that whole router dies, the detour may lead straight into it.

**Where it came from.** The problem is as old as LFA itself. RFC 5286, the Request for Comments that
defined LFA in September 2008, already showed two link-protecting backups that loop when their
shared neighbor dies, and defined a stricter, node-protecting test. The Concepts section walks
through both.

**Where this lab fits.** This is the second of three labs in the TI-LFA series, after
`srmpls-ti-lfa-ti-lfa-basics`. Here you upgrade the protection to survive a dead neighbor, and fall
back to link protection where that isn't possible. The next lab, `srmpls-ti-lfa-bfd-failover`,
makes the routers notice a failure fast.

## Before you start

- `srmpls-reading-fast-reroute`: the fast-reroute reading lesson. It covers link protection and node protection, per-destination Q-space, and `link-fallback`.
- `srmpls-ti-lfa-ti-lfa-basics`: the previous lab, with link-protecting Topology-Independent Loop-Free Alternate (TI-LFA) and 3-label repair stacks on `r1` and `r3`.

## Scenario

Both edge routers (`r1` and `r3`) now run Intermediate System to Intermediate System (IS-IS) TI-LFA with `100.00%` link-protection coverage. That protects traffic if the cable `r1–r2` breaks while `r2` stays alive. It does not help if `r2` itself crashes. In this lab you upgrade both edges to node protection with link fallback. Then you watch how FRRouting (FRR) rewrites the repair stack for `r3`.

| Node | Role | Loopback | Current TI-LFA mode | Target TI-LFA mode |
|------|------|----------|---------------------|--------------------|
| `r1` | Edge · Point of Local Repair (PLR) | 10.255.0.1/32 | Link protection (`eth1`, `eth2`) | `node-protection link-fallback` |
| `r2` | Adjacent neighbor to bypass | 10.255.0.2/32 | — | Falls back to link protection for `10.255.0.2/32` |
| `r3` | Edge (Site B) | 10.255.0.3/32 | Link protection (`eth1`, `eth2`) | `node-protection link-fallback` |

## Concepts for this lab

In the previous lab you enabled link-protecting TI-LFA on `r1` and `r3`. They pre-computed repair stacks that bridge P-space (`r5`) to Q-space (`r4`) when link `r1–r2` fails. (`srmpls-reading-fast-reroute` covers the P-space and Q-space maths in full.) This lab upgrades that protection to survive the loss of a whole neighboring router, not just one cable.

### Why link protection fails when a router dies

**The assumption.** Link protection removes only the failed link, `r1–r2`, from the Shortest Path First (SPF) graph. It assumes the neighbor `r2` is still healthy and forwarding (Request for Comments (RFC) 9855 §4; RFC 5286 §3.2).

**When it breaks.** Now suppose `r2` itself crashes, loses power, or reloads. The repair path was computed against the link-only Q-space, `Q(destination, link r1–r2)`. That Q-space may include routers whose shortest path to the destination still runs through `r2`. So the repair can send traffic into the dead router, where it is blackholed (lost without any error) until IS-IS convergence completes.

It can be worse than a blackhole. RFC 5286 shows a case where two routers both lose the same neighbor, and each has the other as its link-protecting backup. They pass the packet back and forth until the network converges ([RFC 5286 §1.1](https://www.rfc-editor.org/rfc/rfc5286.html#section-1.1)). Each backup was right for one broken link. Neither expected two links to fail together, and a dead router takes all of its links down at once.

The PLR could try to find out whether the cable or the router died, for example with Bidirectional Forwarding Detection (BFD). But doing that before repairing adds to the packet loss, unless it is part of failure detection itself ([RFC 5714 §5.2.3](https://www.rfc-editor.org/rfc/rfc5714.html#section-5.2.3)). So the design question is which failure to prepare for in advance.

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

### How node protection rewrites the repair stack

Under **`node-protection`**, the PLR (`r1`) cuts out the whole neighboring router `r2`, **and every link attached to `r2`** (`r1–r2` and `r2–r3`). It computes the post-convergence SPF tree without them. In the terms of RFC 9855, the repair must then end inside `Q(D, node r2)`, the routers that reach the destination without crossing `r2`. The repair list must deliver traffic into a node whose path to `D` avoids `r2` completely.

On this ring, for `10.255.0.3/32` (`r3`), FRR changes the bottom label. The Node Segment Identifier (Node-SID) `16003` is replaced by `r4`'s local Adjacency Segment Identifier (Adj-SID) toward `r3`. The stack becomes `[16005 (r5), Adj(r5→r4), Adj(r4→r3)]`. The repair path then lands directly on `r3`, with no chance of a transit hop through `r2`.

Why does the label change, if r4's shortest path to r3 is safe anyway? Because FRR takes a cautious shortcut. In the 10.4 source, node protection doesn't try to find out where it is safe to stop steering. It pins every hop from the P-node to the destination with an Adj-SID.

When the last one lands on the destination itself, that router's own Node-SID has nothing left to do and is dropped, as long as its No-PHP flag is not set ([isis_lfa.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lfa.c)). That is how the code reads; the source gives no reason for it. The lesson's own reading is that it keeps the logic simple. The cost is one more label for every extra hop beyond the P-node, which counts on routers that can push only a few. (Read in the source, not run.)

### Why `link-fallback` is essential

Cutting out `r2` creates one unavoidable edge case. `r2`'s own loopback (`10.255.0.2/32`) does not exist in a topology without `r2`. So strict `node-protection` alone leaves `10.255.0.2/32` **unprotected**, even against a plain fiber cut on `r1–r2` while `r2` is still alive.

Adding **`link-fallback`** fixes that. FRR computes a node-protecting stack for every prefix beyond `r2`. For `r2`'s own prefixes it falls back to link protection (`[16005, Adj(r5→r4), 16002]`). Coverage stays at `100.00%`.

RFC 5714 states the general rule: a repair against a node failure also covers a link failure, except for destinations that can only be reached through that node ([RFC 5714 §5.2.3](https://www.rfc-editor.org/rfc/rfc5714.html#section-5.2.3)). The neighbor's own loopback is exactly such a destination, and the fallback fills exactly that gap.

### What the stronger protection costs

- **More computation.** With the fallback, FRR runs the calculation twice for each protected interface: once without the neighbor, then once without only the link, for whatever is still unprotected.

- **Longer stacks and detours.** In RFC 9855's survey of nine real networks, node protection needed two or more SIDs more often than link protection did in six of them ([RFC 9855 Appendix B](https://www.rfc-editor.org/rfc/rfc9855.html#appendix-B)). And the node-avoiding path is used even when only the cable broke, although a shorter way through the healthy neighbor might exist ([RFC 9855 Appendix A](https://www.rfc-editor.org/rfc/rfc9855.html#appendix-A)).

- **A fallback that bets on the cable.** If the neighbor really is dead, the fallback repair for its loopback goes nowhere.
  - It can even loop, when another neighbor of the dead router tries to repair the same packet back the other way. RFC 7490 describes this danger for remote LFA repairs ([RFC 7490 §7](https://www.rfc-editor.org/rfc/rfc7490.html#section-7)); the lesson applies it here by analogy.
  - No traffic is lost that could have been saved.
  - But the coverage figure says 100% either way, so read it as "every destination has a backup", not "every failure is survived".

### Worked example on this ring

Compare the backup paths for `r3` (`10.255.0.3/32`) and `r2` (`10.255.0.2/32`) when `r1` sends repaired traffic around `r1 → r6 → r5 → r4`:

- For **`10.255.0.3/32`**, `r1` pushes `[16005, Adj(r5→r4), Adj(r4→r3)]` (backup metric `140`). `r6`, the hop before `r5`, pops `16005` by Penultimate Hop Popping (PHP). `r5` pops `Adj(r5→r4)` to cross `r5–r4`. `r4` pops `Adj(r4→r3)` to deliver directly onto `r3`. `r2` is never crossed, even if `r2` is dead.
- For **`10.255.0.2/32`**, `link-fallback` installs `[16005, Adj(r5→r4), 16002]` (backup metric `150`). It is one hop farther, because packets must reach `r3` and then cross `r3–r2`.

On the wire the node-protecting repair is three 4-byte label stack entries in front of the IPv4 header. The stack gets one entry shorter at every hop. The values below are from the sample output in Task 1 (`16005/15001/15000`): `15001` is `r5`'s Adj-SID toward `r4`, and `15000` is `r4`'s toward `r3`. Only the bottom entry has the Bottom of Stack bit (S) set.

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

The two Adj-SIDs in that stack raise a question: how can r1 push a label that only another router understands? An Adj-SID label means "send this out of one particular link". Only the router that advertised it knows which link. Each router announces its Adj-SIDs in its own Link State Protocol Data Unit (LSP). There is one Adj-SID sub-TLV (type-length-value, type 31 on a point-to-point link, RFC 8667 §2.2.1) inside the neighbor entry for each link. This is how `r1` learns the two values it pushes:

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

The flags explain the warning under Task 1:

- **V** (Value) and **L** (Local) set together mean the field is a label that only `r4` understands. It is not an index into the Segment Routing Global Block (SRGB), as a Node-SID is (RFC 8667 §2.1.1.1).
- **P** (Persistent) would promise that the value survives a restart or an interface flap. FRR never sets it. It takes each Adj-SID from its Segment Routing Local Block (SRLB) as the adjacency comes up.

That is why a node-protecting stack that ends in Adj-SIDs can change after `r4` or `r5` restarts, while a Node-SID such as `16003` can't.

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

### What it looks like in `show` output

- In `show isis route backup`, `10.255.0.3/32` changes from `16005/<adj>/16003` to `16005/<adj>/<adj>`. `10.255.0.2/32` keeps `16005/<adj>/16002`.
- In `show ip route 10.255.0.3/32`, the primary nexthop (`* 10.0.1.1, via eth1, label 16003`) displays **`backup 0`**. That points to the pre-computed backup line, **`b 10.0.6.0, via eth2, label 16005/15001/15000`**.
- `show mpls table json` exposes the same stack under `backupNexthops`, held inside Zebra, FRR's routing-table process.

## Protecting against a dead neighbor router

Watch how FRR's decision logic handles `r2`'s own loopback versus destinations beyond `r2`:

```mermaid
flowchart TD
  A[Primary nexthop r2 fails] --> B{Destination is r2 itself?}
  B -->|yes| C[link-fallback: protect link r1-r2 only]
  B -->|no| D[node-protection: remove r2 and all its links]
  D --> E[Pin each hop after the P-node with an Adj-SID]
  E --> F[Install repair stack bypassing r2]
```

**Predict.** The concepts above explain why the backups for `r3` and `r2` change. Now think about a third prefix, `10.255.0.4/32` (`r4`). Will its backup on `r1` change under `node-protection`? Reason from where its repair path ends before you look at `show isis route backup`.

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

Inspect the updated backup routes on `r1`. Also look at the backup nexthops in Zebra's Routing Information Base (RIB) and in the Multiprotocol Label Switching (MPLS) Label Forwarding Information Base (LFIB):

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

*(FRR allocates dynamic Adj-SIDs from `15000–15999` in neighbor bring-up order, so `15000` and `15001` may swap across restarts. Verify the exact values in `show isis database detail r4.00-00` and `r5.00-00`.)*

### What happened

Under `node-protection`, FRR cut out node `r2` completely. A repair that merely entered `Q(r3, node r2)` would have been enough, but FRR pins the whole way from the P-node. To make the repair path land directly on `r3` without touching `r2`, FRR built `[16005 (r5), Adj(r5→r4), Adj(r4→r3)]` (`16005/15001/15000`). Meanwhile `10.255.0.2/32` fell back through `link-fallback` to `[16005, Adj(r5→r4), 16002]`, keeping total coverage at `100.00%`.

`10.255.0.4/32` kept `16005/15001`. Its repair already ends on `r4` when `r5` pops its Adj-SID, so it never goes near `r2`.

In `show ip route 10.255.0.3/32`, the primary nexthop (`* 10.0.1.1, via eth1, label 16003`) carries **`backup 0`**. That points to backup entry `0` on the next line (**`b 10.0.6.0, via eth2, label 16005/15001/15000`**). In `show mpls table json`, Zebra stores the same stack under `backupNexthops`. When the failure is detected, the IS-IS daemon makes that backup the route's new next hop.

Step through `r1`'s backup table before and after Task 1, and then the moment `r2` dies:

```show
title: r1's backups before and after Task 1
text: Step through the change from link to node protection, then r2 failing with the new backup installed.
simplifies: The labels are the sample outputs of this lab and the previous one; Adj-SID values can differ on your run. The time Zebra takes to switch is not shown.
start:
  ports: {r1:eth1: {text: link-protect, tone: info}}
tables:
  "r1: show isis route backup":
    columns: [prefix, metric, labels]
    rows:
      - ["10.255.0.2/32", "150", "16005/15001/16002"]
      - ["10.255.0.3/32", "140", "16005/15001/16003"]
      - ["10.255.0.4/32", "130", "16005/15001"]
simulate:
  - caption: Before Task 1, with link protection. r1 sends traffic for r3 the short way, through r2 with label 16003. Its backup for r3 ends in r3's Node-SID 16003, computed with only the r1–r2 link removed.
    send:
      - {path: [r1, r2, r3], label: "16003", color: "#e8590c", pdu: {proto: "MPLS + IPv4", Label: "16003, S=1", Dst address: "10.255.0.3"}, tag: [Label]}
  - caption: Task 1 switches eth1 and eth2 to node-protection link-fallback. r1 removes r2 and all its links and computes again. r3's backup now ends in r4's Adj-SID toward r3 (15000); r2's own loopback keeps 16002 through link-fallback, and 10.255.0.4/32 is unchanged.
    ports: {r1:eth1: {text: node-protect, tone: ok}}
    tables: {"r1: show isis route backup": {set: [["10.255.0.3/32", "140", "16005/15001/15000"]]}}
  - caption: r2 crashes. Both of its links go dark, and r1's primary next hop 10.0.1.1 on eth1 is gone.
    links: {r1:eth1: down, r2:eth2: down}
    ports: {r1:eth1: {text: r2 dead, tone: bad}, r3:eth1: {text: r2 dead, tone: bad}}
  - caption: Zebra already holds backup 0 for 10.255.0.3/32, so r1 pushes 16005/15001/15000 out of eth2 toward 10.0.6.0. The two Adj-SIDs pin the r5–r4 and r4–r3 links, so the path never enters r2.
    send:
      - {path: [r1, r6, r5, r4, r3], label: "16005·15001·15000", color: "#2b8a3e", pdu: {proto: "MPLS + IPv4", Top label: "16005", Middle label: "15001", Bottom label: "15000, S=1", Dst address: "10.255.0.3"}, tag: [Top label, Bottom label]}
    ports: {r1:eth2: {text: backup 0, tone: ok}}
```

The same change in `r1`'s own output, next to the three backups before and after:

```show
title: "r1's backup labels, before and after node protection"
text: Step through show isis route backup on r1 after Task 1, one row at a time.
simplifies: "Output from one run of this lab, and the before values from ti-lfa-basics in series order. Adj-SIDs (15000, 15001) can swap across restarts."
scene:
  - {type: terminal, host: "r1 (vtysh)", prompt: "#", from: "srmpls-ti-lfa-node-protection, show isis route backup on r1 after Task 1 (this README)"}
  - type: table
    from: "srmpls-ti-lfa-ti-lfa-basics and -node-protection, show isis route backup on r1"
tables:
  "r1's backup stacks":
    columns: [prefix, before (link), after (node)]
    rows:
      - ["10.255.0.2/32", "16005/15001/16002", "-"]
      - ["10.255.0.3/32", "16005/15001/16003", "-"]
      - ["10.255.0.4/32", "16005/15001", "-"]
simulate:
  - caption: "Before Task 1, r1's backups protect only the r1–r2 link: they remove that link and compute again. All three take the south path (16005 to r5, then r5's link to r4, 15001)."
    mark: {"r1's backup stacks": {"10.255.0.3/32": info}}
  - caption: "After Task 1 (node protection), r1 removes r2 itself and computes again. For r3, the stack now ends in r4's link to r3 (15000) instead of r3's own label 16003, so it can't pass through r2."
    run:
      cmd: show isis route backup
      out: |
        IS-IS L2 IPv4 routing table:

         Prefix         Metric  Interface  Nexthop   Label(s)
         ---------------------------------------------------------------
         10.255.0.2/32  150     eth2       10.0.6.0  16005/15001/16002
         10.255.0.3/32  140     eth2       10.0.6.0  16005/15001/15000
         10.255.0.4/32  130     eth2       10.0.6.0  16005/15001
      hl: {"16005/15001/15000": ok}
    tables: {"r1's backup stacks": {set: [["10.255.0.3/32", "16005/15001/16003", "16005/15001/15000"]]}}
    mark: {"r1's backup stacks": {"10.255.0.3/32": {after (node): ok}}}
  - caption: "r2's own loopback keeps 16002: no path can avoid r2 to reach r2, so FRR falls back to link protection there (link-fallback)."
    tables: {"r1's backup stacks": {set: [["10.255.0.2/32", "16005/15001/16002", "16005/15001/16002"]]}}
    mark: {"r1's backup stacks": {"10.255.0.2/32": {after (node): warn}}}
  - caption: "r4's loopback is unchanged: its repair already ends on r4 when r5 pops its link label, so it never goes near r2."
    tables: {"r1's backup stacks": {set: [["10.255.0.4/32", "16005/15001", "16005/15001"]]}}
    mark: {"r1's backup stacks": {"10.255.0.4/32": {after (node): ok}}}
```

<details class="deeper"><summary>Going deeper: why the stack ends in an Adj-SID, and how the network learns r2 died</summary>

**An encoding choice, not a requirement.** On this ring `r4`'s own shortest path to `r3` is the
direct `r4–r3` link, so pushing `16003` underneath would also have kept the repair away from `r2`.
RFC 9855 §3 only requires the repair list to be loop-free along the post-convergence path and lets
each implementation choose how to encode it ("free to use any local optimization"). FRR's node
protection encodes the last hop with `r4`'s Adj-SID; another vendor might push `16003` and reach
the same path. What you can rely on is the path, not the exact labels. The cost of FRR's choice is
that it depends on a dynamic Adj-SID, which can change if `r4` restarts. r1 then has to learn the new value
from the LSP and rebuild the stack.

**What the rest of the network sees.** A dead `r2` can't flood anything, so its last Link State Protocol Data Unit (LSP) stays
in every link-state database (LSDB), still claiming links to `r1` and `r3`. Two things stop routers from using it. First,
`r1` and `r3` lose their adjacencies (after Bidirectional Forwarding Detection (BFD) or the IS-IS hold time) and re-originate their own
LSPs without `r2`. Second, SPF runs the Interior Gateway Protocol (IGP)'s **two-way connectivity check** (RFC 9350 §13 refers to it as the existing check): a link is used only if both
ends list each other, so `r2`'s one-sided claims are ignored at once. `r2`'s LSP then counts down
its Remaining Lifetime (FRR's default maximum LSP lifetime, set with `max-lsp-lifetime`, is 1200 s) and is purged. TI-LFA covers
traffic during the first part of that sequence, before the new LSPs have reached everyone.

</details>

<details class="deeper"><summary>Going deeper: Zebra backup nexthops vs hardware chips</summary>

RFC 9855 says TI-LFA pre-installs a backup forwarding entry for each protected destination, ready to be activated when the failure is detected ([RFC 9855 §1](https://www.rfc-editor.org/rfc/rfc9855.html#section-1)). The RFC doesn't say how a platform does this, for example in the application-specific integrated circuits (ASICs) of a hardware router. How fast the switch is depends on the platform.

The Linux kernel's Internet Protocol (IP) version 4 (IPv4) and MPLS Forwarding Information Base (FIB) does not natively store an inactive backup nexthop group. Instead, FRR's `zebra` holds `backupNexthops` in userspace. When link-down or Bidirectional Forwarding Detection (BFD) triggers, the IS-IS daemon makes the backup each route's new next hop, one route after another, and passes it to zebra for the kernel ([isis_route.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_route.c)). The control-plane calculation and the label stacks are identical.

</details>

```quiz
question: "Under node-protection, why does r3's backup end in r4's Adj-SID toward r3 rather than 16003?"
choices:
  - text: "FRR's node protection pins every hop after the P-node r5, and the last Adj-SID already lands on r3"
    correct: true
    why: "Under node protection FRR pins every hop after the P-node, so the repair doesn't rely on any router's own path. r3's own Node-SID then has nothing left to do and is dropped."
  - text: "Because 16003 is unreachable when r2 is up"
    why: "16003 is reachable while r2 is up. The change comes from how FRR encodes a node-protecting repair."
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
  - text: "The pre-computed TI-LFA backup: via eth2, labels 16005/15001/15000"
    correct: true
    why: "The backup is computed in advance and zebra holds the entry. When eth1 goes down or BFD reports the neighbor lost, the IS-IS daemon makes it the route's new next hop and passes it to zebra."
  - text: "A second equal-cost primary path"
    why: "An equal-cost path would be another starred primary nexthop; the 'b' line is a backup only used after a failure."
  - text: "The route IS-IS will compute after convergence, not yet known"
    why: "It is known now: TI-LFA computed it in advance, and it happens to be the post-convergence path."
```

## Summary

- Link protection assumes that the neighbor is alive. If r2 itself dies, a link repair may lead straight into it.
- Node protection removes r2 and all its links before it computes the backup.
- FRR then pins every hop after r5 with an Adj-SID, so r3's stack ends in r4's Adj-SID instead of 16003.
- No path can avoid r2 to reach r2, so node protection alone leaves r2's loopback unprotected. Link fallback gives it a link-protecting backup.
- Full coverage means that every destination has a backup, not that every failure is survived.
- The price is more computation, often longer stacks, and Adj-SIDs that can change after a restart.
- You upgraded r1 and r3, and saw r3's backup change while the backups for r2 and r4 stayed the same.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Link protection | A backup computed with only the failed link removed, assuming the neighbor still forwards | Why link protection fails when a router dies |
| Node protection | A backup computed without the neighbor and every link attached to it | How node protection rewrites the repair stack |
| Link fallback | Link protection for destinations that have no node-protecting path, such as the neighbor's own loopback | Why link-fallback is essential |
| Coverage | The share of destinations that have a backup; it says nothing about which failures are survived | What the stronger protection costs |
| P-node | The router whose Node-SID starts the repair; r5 on this ring | How node protection rewrites the repair stack |
| Adjacency Segment Identifier (Adj-SID) | A label that means one link of the router that advertised it | Worked example on this ring |
| V and L flags | Set together, they say that the field is a label only the advertising router understands | Worked example on this ring |
| P flag (Persistent) | A promise that an Adj-SID survives a restart; FRR never sets it | Worked example on this ring |
| Backup entry | The backup next hop and labels that zebra holds beside the primary next hop | What it looks like in show output |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-ti-lfa-node-protection
```

## Security lens

- Without `link-fallback`, strict `node-protection` silently drops protection on every adjacent router's own loopback. Management and internal Border Gateway Protocol (iBGP) sessions to `r2` are then exposed to a single link flap.
- Node-protecting stacks replace global Node-SIDs with local Adj-SIDs. If an attacker spoofs an IS-IS LSP with a stale or wrong Adj-SID for `r4`, node-protected backup traffic is blackholed during an `r2` failure.
- Notice it: `show isis fast-reroute summary` shows `Unprotected > 0` if `link-fallback` is omitted, and `show isis route backup` reveals the exact Adj-SIDs used in each repair stack.
- Stop it: always pair `node-protection` with `link-fallback`, authenticate IS-IS LSPs, and verify `100.00%` coverage in automated checks.

## Further consideration

1. **Central processing unit (CPU) cost of node protection vs link protection:** Both modes need a post-convergence SPF per protected resource and reverse SPFs for Q-space, but node protection removes a whole neighbor and all its links, so more destinations need a deeper repair and a fresh Q-space check against that node. How does that scale in a dense spine-leaf or carrier core with hundreds of routers, and why do operators use prefix prioritization (`Critical / High / Medium / Low`)?
2. **Dual-homed edge routers and node protection:** Suppose `h2` were dual-homed to `r3` and `r4`. How does TI-LFA node protection interact with BGP Prefix Independent Convergence (PIC) Edge when `r3` itself fails?
3. **The view from `r3`:** `r3` also runs `node-protection link-fallback` on both its interfaces. Which neighbors does it try to bypass, and which loopbacks on `r3` rely on `link-fallback`?

## Reference

- [RFC 9855 §3–§6](https://www.rfc-editor.org/rfc/rfc9855.html#section-4): TI-LFA node protection, per-destination Q-space, and repair lists (§4–§6); implementations may choose any loop-free encoding of the repair path (§3)
- [RFC 5286 §3.2](https://www.rfc-editor.org/rfc/rfc5286.html#section-3.2): September 2008: node-protecting LFA criterion (Introduction)
- [RFC 5286 §1.1](https://www.rfc-editor.org/rfc/rfc5286.html#section-1.1): two link-protecting alternates that loop when the shared neighbor dies
- [RFC 5714 §5.2.3](https://www.rfc-editor.org/rfc/rfc5714.html#section-5.2.3): link or node repair, what node repair can't cover, and the time lost by telling them apart
- [RFC 7490 §7](https://www.rfc-editor.org/rfc/rfc7490.html#section-7): neighbors of a dead node repairing via each other
- [RFC 9855 §1, Appendices A and B](https://www.rfc-editor.org/rfc/rfc9855.html#appendix-A): pre-installed backups, the node-protecting path used for a mere link failure, and measured repair-list lengths
- [FRR isisd/isis_lfa.c (10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lfa.c): node protection pins every hop after the P-node with Adj-SIDs and drops the destination's Node-SID; link fallback runs second
- [FRR isisd/isis_route.c (10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_route.c): the switch to backup next hops, route by route
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): the 4-byte label stack entry and its Bottom of Stack bit
- [RFC 8667 §2.1.1.1, §2.2.1](https://www.rfc-editor.org/rfc/rfc8667.html#section-2.2.1): Adj-SID sub-TLV (type 31), its F/B/V/L/S/P flags, and V+L meaning a 3-byte local label
- [FRR isisd/isis_sr.c, `sr_adj_sid_add_single()`](https://github.com/FRRouting/frr/blob/master/isisd/isis_sr.c): FRR sets V and L (F for IPv6, B for a backup Adj-SID), never P, and takes the label from the SRLB
- [FRR IS-IS Fast Reroute documentation](https://docs.frrouting.org/en/latest/isisd.html#fast-reroute): `isis fast-reroute ti-lfa node-protection link-fallback`
- [FRR isisd/isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): `DEFAULT_LSP_LIFETIME` 1200, `DEFAULT_HELLO_INTERVAL` 3, `DEFAULT_HELLO_MULTIPLIER` 10 (Going deeper)
- [RFC 9350 §13](https://www.rfc-editor.org/rfc/rfc9350.html#section-13): mentions the IGP's existing two-way connectivity check (Going deeper)
