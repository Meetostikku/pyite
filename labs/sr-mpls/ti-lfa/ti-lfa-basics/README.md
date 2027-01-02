# TI-LFA: bridging P-space and Q-space

## Introduction

**The story so far.** `srmpls-primer` tells why segment routing exists, and
`srmpls-reading-fast-reroute` tells the story of fast reroute, from the Loop-Free Alternate (LFA)
to Topology-Independent LFA (TI-LFA), with its authors and dates. This lab puts it on routers.

**The problem.** When a backbone link fails, the whole Interior Gateway Protocol (IGP) has to converge. That takes four steps, one after the other:

1. Detect that the link is lost.
2. Flood a new Link State Protocol Data Unit (LSP) across the domain.
3. Run Shortest Path First (SPF) on every router.
4. Reprogram every Forwarding Information Base (FIB).

Request for Comments (RFC) 5714 says such disruptions traditionally lasted at least several seconds, and that carefully configured link-state networks had brought that under a second, which is still too long for services that are sensitive to loss ([RFC 5714 §1](https://www.rfc-editor.org/rfc/rfc5714.html#section-1)).

**Where it came from.** RFC 5714, the Internet Protocol (IP) Fast Reroute Framework, dates from January 2010 ([RFC 5714](https://www.rfc-editor.org/rfc/rfc5714.html)). This lab takes from it the argument that a distributed network can't converge faster than some built-in minimum, which is why the repair is local. The Concepts section starts from there.

**Where this lab fits.** This is the first of three labs in the TI-LFA fast reroute series, after
the segment routing labs that end with `srmpls-segment-routing-php-flags`. On an asymmetric ring
you compare classic LFA, Remote LFA and TI-LFA. The next labs, `srmpls-ti-lfa-node-protection` and
`srmpls-ti-lfa-bfd-failover`, protect against a whole router failing and detect a failure fast.

## Before you start

- `srmpls-reading-fast-reroute`: the fast-reroute reading lesson. It covers the classic Loop-Free Alternate (LFA) inequality, P-space and Q-space, reverse Shortest Path First (SPF), and how a Topology-Independent LFA (TI-LFA) repair list is built.
- `srmpls-segment-routing-php-flags`: Intermediate System to Intermediate System (IS-IS) Segment Identifiers (SIDs), meaning Node-SIDs and local Adjacency-SIDs (Adj-SIDs), and Multiprotocol Label Switching (MPLS) Label Forwarding Information Base (LFIB) tables.

## Scenario

Six FRRouting (FRR) routers form an asymmetric metro ring. It links Site A (`h1`, behind `r1`) to Site B (`h2`, behind `r3`). Every ring link has IS-IS metric `10` except `r4–r5`, which has metric `100`. That keeps bulk traffic on the north path (`r1–r2–r3`, cost `20`).

IS-IS Level 2 is up. So is Segment Routing over MPLS (SR-MPLS), with Segment Routing Global Block (SRGB) `16000–23999` and SIDs, and internal Border Gateway Protocol (iBGP) between `r1` and `r3`. No fast reroute is configured yet. The Concepts section explains the P-node, Q-node and Point of Local Repair roles in the table. Here you see why older backup methods give `0%` loopback coverage, then deploy TI-LFA to reach `100%`.

| Node | Role | Loopback | Node-SID | Ring interfaces (metric) |
|------|------|----------|----------|--------------------------|
| `r1` | Edge · Point of Local Repair (PLR) | 10.255.0.1/32 | `1` (`16001`) | `eth1` → `r2` (10), `eth2` → `r6` (10) |
| `r2` | North transit | 10.255.0.2/32 | `2` (`16002`) | `eth1` → `r1` (10), `eth2` → `r3` (10) |
| `r3` | Edge (Site B) | 10.255.0.3/32 | `3` (`16003`) | `eth1` → `r2` (10), `eth2` → `r4` (10) |
| `r4` | South-east (Q-node) | 10.255.0.4/32 | `4` (`16004`) | `eth1` → `r3` (10), `eth2` → `r5` (**100**) |
| `r5` | South (P-node) | 10.255.0.5/32 | `5` (`16005`) | `eth1` → `r4` (**100**), `eth2` → `r6` (10) |
| `r6` | South-west | 10.255.0.6/32 | `6` (`16006`) | `eth1` → `r5` (10), `eth2` → `r1` (10) |

## Concepts for this lab

### Why IP Fast Reroute exists

**The fix.** **Internet Protocol (IP) Fast Reroute (IP-FRR)** removes that wait. The router directly attached to the failed link is the **Point of Local Repair (PLR)**, here `r1`. It computes a loop-free backup path *before* anything breaks. The instant the link goes down, it switches traffic onto that path by itself.

RFC 5714, the framework document for IP Fast Reroute, argues that a distributed network can't converge faster than some built-in minimum. A local repair doesn't have to wait for anyone, so the outage shrinks to the time needed to notice the failure and switch ([RFC 5714 §1](https://www.rfc-editor.org/rfc/rfc5714.html#section-1)). The price is paid in advance: extra SPF runs, a backup entry for every protected destination, and links on the detour that must be able to carry the traffic.

### Classic LFA (RFC 5286 §3.1)

The simplest backup is to send packets to another directly connected neighbor, `N`. But `N` must not send them straight back. RFC 5286 turns that into a test. `N` is a valid loop-free alternate for PLR `S` and destination `D` only if:

`Distance(N, D) < Distance(N, S) + Distance(S, D)`

If that is false, even if the two sides are equal, `N` has a shortest path to `D` that runs back through `S`. That can make a forwarding micro-loop.

Why must it be strictly less? This is the lesson's own reasoning from the inequality: in a tie, one of N's equally good paths leads back through the PLR, and the PLR can't see or influence which path N picks. So a maybe counts as a no.

Try it on our asymmetric ring for `r1 → r3`, when `r1–r2` fails. The only other neighbor is `r6`. `r6`'s shortest path to `r3` is `r6–r1–r2–r3` (cost `30`), far cheaper than `r6–r5–r4–r3` (cost `120`). So:

| Term | Cost |
|---|---|
| `Distance(r6, r3)` | `30` |
| `Distance(r6, r1) + Distance(r1, r3)` | `10 + 20 = 30` |
| `30 < 30`? | **false** |

`r6` would bounce packets right back to `r1`. Classic LFA gets **`0%` loopback coverage**.

That isn't a flaw in the method. LFA needs no help from any other router, and the price is that it can only use what the topology offers. Real backbones vary widely: in 11 provider networks studied for RFC 6571, plain LFA protected between 67% and 99% of prefixes ([RFC 6571 §4.3](https://www.rfc-editor.org/rfc/rfc6571.html#section-4.3)).

Step through the loop that classic LFA predicts on this ring if `r1` used `r6` anyway.

```show
title: Why r6 is not a loop-free alternate
text: Step through the LFA check for r6, then the micro-loop when r1–r2 fails.
simplifies: Only r1 knows about the failure in these steps; the IS-IS flood that would end the loop is not shown.
tables:
  "LFA check: N = r6, S = r1, D = r3":
    columns: [term, cost]
    rows:
      - ["Distance(r6, r3)", "30 (via r1, r2)"]
      - ["Distance(r6, r1) + Distance(r1, r3)", "10 + 20 = 30"]
      - ["30 < 30?", "false"]
simulate:
  - caption: Before anything fails, h1's traffic for h2 crosses the north path, r1–r2–r3, at cost 20.
    send: [{path: [h1, r1, r2, r3, h2], label: "16003 + IP", color: "#e8590c"}]
  - caption: The r1–r2 link fails. Suppose r1 handed the packet to r6 out eth2. r6 has not heard of the failure.
    links: {r1:eth1: down}
    ports: {r1:eth1: {text: down, tone: muted}}
    send: [{path: [r1, r6], label: "16003", color: "#e8590c"}]
  - caption: r6's shortest path to r3 runs through r1 (30, against 120 through r5 and r4), so r6 sends the packet straight back. It loops between r1 and r6.
    send: [{path: [r6, r1], label: "16003", color: "#e8590c", drop: "micro-loop"}]
```

### P-space, Q-space, and Remote LFA (RFC 7490)

When no direct neighbor is loop-free, the PLR looks further away. If it can carry the packet past the routers that would send it back, and set it down where everyone already forwards the right way, the repair works. It computes two sets of routers for the failed link `r1–r2`:

- **P-space and Extended P-space (`P'`):** the routers `r1` (or its backup neighbor `r6`) reaches on normal shortest paths that never cross `r1–r2`. On this ring `r1` reaches `r6` (cost `10`) and `r5` (cost `20`) that way, so `P' = {r6, r5}`. It cannot reach `r4` cleanly: the shortest path to `r4` goes north (`r1–r2–r3–r4`, cost `30`, against `120` south).
- **Q-space (`Q`):** the routers whose own normal shortest path to the destination, `r3`, does not cross `r1–r2`. The PLR finds them with a **reverse SPF** rooted at `r3`. Here `Q = {r2, r3, r4}`. `r4` goes directly to `r3` (cost `10`). `r5` does not: it prefers `r5–r6–r1–r2–r3` (cost `40`) over `r5–r4–r3` (cost `110`).

**Remote LFA (rLFA)** tunnels traffic to a router that is in both sets: a **P-space and Q-space intersection (PQ) node**, in `P' ∩ Q`. One tunnel label then carries packets out of the looping zone. Here `{r6, r5} ∩ {r2, r3, r4} = ∅`. The high-metric `r4–r5` link separates P-space from Q-space. No PQ node exists, so rLFA also gets **`0%` loopback coverage**.

RFC 7490 describes this very trap. On a ring with one costly link no tunnel endpoint exists, unless you use "some form of source routing" ([RFC 7490 §5.2](https://www.rfc-editor.org/rfc/rfc7490.html#section-5.2)). Remote LFA has a running cost too. In a Label Distribution Protocol (LDP) network, each PLR needs a targeted LDP session to its PQ node to learn the inner label ([RFC 7490 §4.2](https://www.rfc-editor.org/rfc/rfc7490.html#section-4.2)).

Step through the two sets on the lab's ring, the way `r1` computes them for its eth1.

```show
title: P-space and Q-space are separated by the metric-100 link
text: Step through Extended P-space from r1, Q-space toward r3, and their empty intersection.
simplifies: The sets are built in steps here; FRR computes them inside its SPF runs when TI-LFA or Remote LFA is enabled.
start:
  ports: {r1:eth1: {text: protected, tone: warn}}
tables:
  "Sets for link r1–r2, destination r3":
    columns: [set, members, why]
    rows: []
simulate:
  - caption: Without r1–r2, r1 still reaches r6 (10) and r5 (20) on its normal shortest paths. r4 is cheaper via r2 and r3 (30) than via r5 (120), so it is not in P-space.
    ports: {r6:eth2: {text: P-space, tone: info}, r5:eth2: {text: P-space, tone: info}}
    tables: {"Sets for link r1–r2, destination r3": {set: [["P'", "r6, r5", "reached without r1–r2"]]}}
  - caption: A reverse SPF from r3 finds the routers whose own path to r3 avoids r1–r2. r4 goes direct (10); r5 prefers r6, r1, r2 (40) over the metric-100 link (110).
    ports: {r4:eth1: {text: Q-space, tone: ok}, r2:eth2: {text: Q-space, tone: ok}}
    tables: {"Sets for link r1–r2, destination r3": {set: [["Q", "r2, r3, r4", "reach r3 without r1–r2"]]}}
  - caption: No router is in both sets, so Remote LFA has no PQ node to tunnel to. The r4–r5 link is the gap TI-LFA will bridge with an Adj-SID.
    ports: {r5:eth1: {text: the gap, tone: bad}}
    tables: {"Sets for link r1–r2, destination r3": {set: [["P' ∩ Q", "empty", "no PQ node"]]}}
```

### TI-LFA, step by step (RFC 9855 §4–§6)

TI-LFA bridges the gap with Segment Routing labels. The PLR writes the detour into the packet itself, so routers on the way need no new state, and the SIDs it uses are already in its own link-state database ([RFC 9855 §1](https://www.rfc-editor.org/rfc/rfc9855.html#section-1)). It achieves `100%` coverage in any topology that still has a path after the failure, in three steps:

1. **Compute the post-convergence path.** Remove `r1–r2` from the Link-State Database (LSDB) and run SPF. That finds the exact path IS-IS will use after convergence: `r1 → r6 → r5 → r4 → r3`.
2. **Find the P-node and Q-node on that path.** The P-node is the farthest node in Extended P-space (`r5`). The Q-node is the first node in Q-space (`r4`).
3. **Push a minimal repair list.** Stack `[16005, Adj-SID(r5→r4)]` ahead of the destination's Node-SID (`16003`):
   - `16005` steers packets to `r5`. `r6` pops it by Penultimate Hop Popping (PHP).
   - `Adj-SID(r5→r4)` forces `r5` across the metric-100 link into Q-space at `r4`, even before `r5` knows `r1–r2` failed.
   - `16003` delivers the packet from `r4` to `r3`.

```mermaid
flowchart LR
  R1["r1 (PLR)<br/>push [16005, Adj, 16003]"] --> R6["r6 (P-space)<br/>PHP 16005"]
  R6 --> R5["r5 (P-node)<br/>pop Adj(r5->r4)"]
  R5 -->|"metric 100 bridge"| R4["r4 (Q-node)<br/>PHP 16003"]
  R4 --> R3["r3 (Dest)<br/>IPv4 delivery"]
```

Traffic moves at once onto the post-convergence path. If the failure is the one the backup was computed for, that is also the path IS-IS settles on, so traffic keeps its route when the repair ends.

Avoiding a second move is only half the reason. A network planner usually sizes links by asking where the IGP would send traffic if this link failed. A repair on the same path lands on links that were sized for it, where another loop-free detour might not ([RFC 9855 Appendix A](https://www.rfc-editor.org/rfc/rfc9855.html#appendix-A)). The reverse is true as well: if nobody planned for this failure, TI-LFA doesn't add bandwidth.

Why three labels instead of naming every link? A list of Adj-SIDs alone would be the simplest safe encoding, but it can grow longer than the hardware can push. Node-SIDs shorten it wherever ordinary forwarding is already safe ([RFC 9855 §3](https://www.rfc-editor.org/rfc/rfc9855.html#section-3)). Here that is as far as r5, and again from r4.

In FRR, two commands show the result:

- `show isis fast-reroute summary` reports coverage in four priority buckets: `Critical`, `High`, `Medium` (where `/32` loopbacks land) and `Low` (where `/31` links land).
- `show isis route backup` lists each protected prefix with its post-convergence metric, backup interface and next hop, and the repair label stack from top to bottom.

See `srmpls-reading-fast-reroute` for the full derivation.

## Why LFA and Remote LFA fail — and how TI-LFA fixes it

Compare how the three IP-FRR mechanisms behave on this ring for `r1 → r3` (`10.255.0.3/32`) when `r1–r2` fails:

```text
Post-convergence path (r1–r2 removed):  r1 ──► r6 ──► r5 ══(metric 100)══► r4 ──► r3
                                         └──── P-space ───┘   Adj-SID     └─ Q-space ─┘
```

For `r3` (`10.255.0.3/32`), `r1` pushes three labels:

- **`16005`:** the Node-SID of P-node `r5`, popped at `r6` by PHP.
- **`Adj-SID(r5→r4)`:** forces `r5` across the metric-100 link into Q-space at `r4`.
- **`16003`:** the Node-SID of `r3`, which `r4` already forwards straight to `r3`.

**Where the three numbers come from.** Two kinds of label are at work, and they differ in who understands them. A Node-SID travels in IS-IS as an *index*, not as a label. Each router turns the index into a label the same way: the first label of its SRGB plus the index (RFC 8660 §2.4). `r5`'s configuration says `segment-routing prefix 10.255.0.5/32 index 5`. Every router here has SRGB `16000–23999`, so every router maps `r5` to `16005`. That shared mapping lets `r1` push a label meant for a router two hops away. The index must be smaller than the SRGB's size (`8000` here), or no label can be computed.

The Adj-SID is the opposite kind. `15001` is a local label that `r5` took from its own Segment Routing Local Block (SRLB). Only `r5` knows it means "out of the link to `r4`".

On the wire the repair is three 4-byte label stack entries in front of the IPv4 header, one fewer after every hop. The values are from the sample output in Task 1 (`16005/15001/16003`). Only the bottom entry has the Bottom of Stack bit (S) set; behind it is the IPv4 packet.

```figure
type: labels
title: A repaired packet for r3 after r1–r2 fails, hop by hop round the south of the ring
note: "Label stack entries from RFC 3032 §2.1; labels from the sample show isis route backup output."
payload: IPv4
hops:
  - at: "r1 → r6"
    payload: "dst 10.255.0.3"
    labels:
      - {label: 16005, about: "Node-SID of the P-node r5"}
      - {label: 15001, about: "r5's Adj-SID for its link to r4"}
      - {label: 16003, about: "Node-SID of the destination r3"}
  - {at: "r6 → r5", labels: [15001, 16003], payload: "dst 10.255.0.3"}
  - {at: "r5 → r4", labels: [16003], payload: "dst 10.255.0.3"}
  - {at: "r4 → r3", labels: [], payload: "dst 10.255.0.3"}
```

The repaired packet is 12 bytes longer than the IPv4 packet it carries. That is 8 bytes longer than on the normal path, where `r1` pushes only `16003`. Every link on the repair path must carry that. The Linux kernel checks the outgoing interface's Maximum Transmission Unit (MTU) against the packet plus the labels it pushes. It drops a packet that doesn't fit (`mpls_xmit()` in `net/mpls/mpls_iptunnel.c`). So an MTU gap shows up only while the repair is in use.

That makes it a nasty fault to find. Normal traffic is fine, small pings work even during the repair, and only large packets vanish, for as long as the repair lasts. Checking the MTU along the backup path belongs in the design, not in the outage.

<details class="deeper"><summary>Going deeper: one label stack entry, bit by bit</summary>

Each label sits in a 32-bit entry, and a router reads only the top one. Here is the top entry `r1` sends out `eth2`:

```figure
type: header
title: Top label stack entry on r1 → r6 during the repair
note: "Layout from RFC 3032 §2.1, TC name from RFC 5462; TC and TTL as the Linux kernel sets them in mpls_xmit(), net/mpls/mpls_iptunnel.c."
fields:
  - {name: Label, bits: 20, value: 16005, highlight: true, about: "SRGB base 16000 + r5's index 5"}
  - {name: Traffic Class, short: TC, bits: 3, value: 0, about: "called EXP until RFC 5462; Linux pushes 0"}
  - {name: Bottom of Stack, short: S, bits: 1, value: 0, about: "1 only in the bottom entry, 16003"}
  - {name: Time to Live, short: TTL, bits: 8, about: "copied from the IPv4 TTL when the stack is pushed"}
```

- **Label (20 bits).** Values `0` to `15` are reserved (RFC 3032 §2.1), so real labels start at `16`. Both the SRGB and the SRLB sit far above that.
- **Traffic Class (3 bits).** Used for quality of service marking. The kernel writes `0` in every entry it pushes.
- **S (1 bit).** Tells the router popping a label whether another label follows or the IPv4 header does. `r4` sees `S=1` on `16003`, so after popping it hands the packet to IPv4.
- **Time to Live (TTL, 8 bits).** Four rules cover it:
  - *At the push.* When a packet is first labeled, the entry's TTL is set to the IPv4 TTL (RFC 3032 §2.4.3). The kernel writes the same TTL into all three entries it pushes.
  - *At each hop.* Each router decrements the TTL of the top entry only; the TTL in entries below has no meaning until they reach the top (§2.4.2).
  - *At a pop with another label below.* Linux differs at this step. When a router pops an entry that has another below it, the kernel doesn't write its decremented TTL into the exposed entry. That entry keeps the value `r1` gave it ("what a repair stack does to the TTL" below has the capture).
  - *At the last pop.* When the last label is popped, the IPv4 TTL is replaced by the label's decremented TTL (§2.4.3); Linux does that while `net.mpls.ip_ttl_propagate` is `1`, its default (`mpls_egress()` in `net/mpls/af_mpls.c`).

</details>

Step through the repair stack hop by hop. Each router acts on the top label only, and none of them needs to know a failure happened.

```show
title: TI-LFA 3-label repair stack around r1–r2 failure
text: Step through r1 pushing [16005, Adj(r5→r4), 16003] to bridge P-space (r5) to Q-space (r4) along the exact post-convergence path.
live: {link: "r1:eth2", filter: "mpls", match: "Echo", label: "MPLS on r1–r6", color: "#2b8a3e"}
simulate:
  - caption: The r1–r2 link fails. IS-IS hasn't reconverged yet, but r1, the Point of Local Repair, already has the backup for r3 computed.
    links: {r1:eth1: down}
  - caption: r1 pushes its precomputed three-label stack ahead of the packet and sends it out eth2 to r6, the first hop of the post-convergence path.
    send:
      - {from: r1, to: r6, label: "PUSH [16005, Adj, 16003]", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, labels: "16005, 15001, 16003", destination: 10.255.0.3}, tag: [labels]}
  - caption: r6 sees r5's Node-SID 16005 on top. r6 is the hop before r5, so it pops it (PHP), leaving r5's Adj-SID on top.
    send:
      - {from: r6, to: r5, label: "PHP 16005 → [Adj, 16003]", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, labels: "15001, 16003", destination: 10.255.0.3}, new: [labels], tag: [labels]}
  - caption: r5 finds its own Adj-SID for the link to r4. It pops it and sends the packet across the metric-100 link, which its own shortest path would never use.
    send:
      - {from: r5, to: r4, label: "POP Adj → [16003]", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, labels: "16003", destination: 10.255.0.3}, new: [labels], tag: [labels]}
  - caption: r4 is in Q-space, so its normal shortest path to r3 is already safe. As the hop before r3 it pops 16003, and r3 receives plain IPv4.
    send:
      - {from: r4, to: r3, label: "PHP 16003 → IPv4", color: "#2b8a3e", pdu: {proto: IPv4, destination: 10.255.0.3}}
```

| Method | RFC | Backup mechanism | Loopback coverage | Post-convergence path? |
|--------|-----|------------------|-------------------|------------------------|
| Classic LFA | RFC 5286 | Single adjacent neighbor | `0 / 5` (`0.00%`) | Not guaranteed |
| Remote LFA | RFC 7490 | 1 tunnel label to PQ node (`P ∩ Q`) | `0 / 5` (`0.00%`) | Not guaranteed |
| **TI-LFA** | **RFC 9855** | **Node-SID (P) + Adj-SID(s) + Dest SID** | **`5 / 5` (`100.00%`)** | **Yes — always** |

Optionally, verify classic LFA's `0.00%` loopback coverage on `r1` first. Configure `isis fast-reroute lfa` on `eth1` and `eth2`, then run `show isis fast-reroute summary`. All 5 `Medium`-priority loopbacks stay `Unprotected`.

**Predict.** When you enable `isis fast-reroute ti-lfa` on `r1`'s `eth1` and `eth2`, what will the backup label stack for `10.255.0.4/32` (`r4`) look like compared to `10.255.0.3/32` (`r3`)? Why does `r4` need only two labels instead of three?

**Task 1.** Enable TI-LFA on `eth1` and `eth2` on both `r1` and `r3`. The `no isis fast-reroute lfa` lines remove classic LFA on `r1`, in case you tested it:

```on:r1
configure terminal
interface eth1
 no isis fast-reroute lfa
 isis fast-reroute ti-lfa
exit
interface eth2
 no isis fast-reroute lfa
 isis fast-reroute ti-lfa
exit
end
```

```vendors
ios-xr:
  cmd: |
    router isis core
     interface GigabitEthernet0/0/0/1
      address-family ipv4 unicast
       fast-reroute per-prefix
       fast-reroute per-prefix ti-lfa
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/24xx/configuration/guide/b-segment-routing-cg-ncs5500-24xx/configuring-topology-independent-loop-free-alternate.html
junos:
  cmd: |
    set protocols isis backup-spf-options use-post-convergence-lfa
    set protocols isis backup-spf-options use-source-packet-routing
    set protocols isis interface ge-0/0/1.0 level 2 post-convergence-lfa
  doc: https://apps.juniper.net/feature-explorer/feature/5767
sros:
  cmd: |
    configure router isis loopfree-alternates ti-lfa
  doc: https://documentation.nokia.com/sar-gen-2/26-7/7705-sar/books/segment-routing-pce-user/segment-rout-with-mpls-data-plane-sr-mpls.html
```

```on:r3
configure terminal
interface eth1
 isis fast-reroute ti-lfa
exit
interface eth2
 isis fast-reroute ti-lfa
exit
end
```

Wait 2–3 seconds for the SPF recalculation. Then inspect `r1`'s protection summary, its backup table, and `r5`'s Adj-SIDs:

```on:r1
show isis fast-reroute summary
show isis route backup
show isis database detail r5.00-00
```

```vendors
ios-xr:
  cmd: |
    show isis fast-reroute summary
    show isis fast-reroute 10.255.0.3/32 detail
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/24xx/configuration/guide/b-segment-routing-cg-ncs5500-24xx/configuring-topology-independent-loop-free-alternate.html
```

Protection coverage reaches **`100.00%` (`11/11` prefixes)**. `show isis route backup` shows the exact repair stacks. Here are the five loopback rows; the six link prefixes follow the same pattern:

```text
 Prefix         Metric  Interface  Nexthop   Label(s)
 ---------------------------------------------------------------
 10.255.0.2/32  150     eth2       10.0.6.0  16005/15001/16002
 10.255.0.3/32  140     eth2       10.0.6.0  16005/15001/16003
 10.255.0.4/32  130     eth2       10.0.6.0  16005/15001
 10.255.0.5/32  140     eth1       10.0.1.1  16004/15001
 10.255.0.6/32  150     eth1       10.0.1.1  16004/15001/16006
```

### What happened

The two `show` tables confirm every detail of the TI-LFA calculation:

- **`show isis fast-reroute summary`** groups protected prefixes into four priority buckets (`Critical`, `High`, `Medium`, `Low`) plus `Total`. By default FRR puts `/32` router loopbacks (`5` remote loopbacks) in **`Medium`** and transit `/31` links (`6` ring links) in **`Low`**. That gives `11/11` (`100.00%`) protected by `Topology Independent LFA`, and `0` `Unprotected`.
- **`show isis route backup`** lists each protected **`Prefix`** and its post-convergence **`Metric`**: `140` for `r3`, which is `10+10+100+10` plus `r3`'s loopback metric `10`. Then come the backup outgoing **`Interface`** and **`Nexthop`**, and the **`Label(s)`** repair stack, pushed from top to bottom.

For `10.255.0.4/32` (`r4`), the `r5 → r4` Adj-SID pops at `r5` and lands directly on `r4`. So only two labels (`16005/<adj>`) are needed. `10.255.0.3/32` (`r3`) needs a third label (`16003`) to get from `r4` to `r3`. On `eth2`, protecting `r1–r6` for `r5` mirrors the stack (`[16004, Adj(r4→r5)]`).

Step through three of the repair stacks in `show isis route backup`, one per destination and protected interface.

```show
title: Three repair stacks on r1
text: Step through the backups for r3 and r4 when eth1 fails, and for r5 when eth2 fails.
simplifies: The Adj-SID values are shown by name because FRR assigns them dynamically. Each backup is shown on its own; only one link fails at a time.
tables:
  "r1: show isis route backup (excerpt)":
    columns: [prefix, protects, labels pushed]
    rows: []
simulate:
  - caption: eth1 fails. Traffic for r3 leaves eth2 with three labels. r6 pops 16005, r5 pops its Adj-SID and crosses the metric-100 link, and r4 pops 16003 for r3.
    links: {r1:eth1: down}
    tables: {"r1: show isis route backup (excerpt)": {set: [["10.255.0.3/32", eth1, "16005 / Adj(r5→r4) / 16003"]]}}
    send: [{path: [r1, r6, r5, r4, r3], label: "16005·Adj·16003", color: "#e8590c"}]
  - caption: Traffic for r4 needs only two labels. Once r5 pops its Adj-SID the packet is already on r4.
    tables: {"r1: show isis route backup (excerpt)": {set: [["10.255.0.4/32", eth1, "16005 / Adj(r5→r4)"]]}}
    send: [{path: [r1, r6, r5, r4], label: "16005·Adj", color: "#e8590c"}]
  - caption: Now picture eth2 failing instead. Protecting r5 is the mirror image, north and round, with r4's Adj-SID across the same metric-100 link the other way.
    links: {r1:eth1: up, r1:eth2: down}
    tables: {"r1: show isis route backup (excerpt)": {set: [["10.255.0.5/32", eth2, "16004 / Adj(r4→r5)"]]}}
    send: [{path: [r1, r2, r3, r4, r5], label: "16004·Adj", color: "#e8590c"}]
```

The same three stacks as `r1` prints them:

```show
title: "Three repair stacks on r1, in show isis route backup"
text: Step through r1's backup table, one protected destination at a time.
simplifies: Five loopback rows of the eleven; the six link prefixes are left out.
scene: {type: terminal, host: "r1", prompt: "r1#", from: "srmpls-ti-lfa-ti-lfa-basics, FRR 10.4 show isis route backup on r1"}
simulate:
  - caption: "r1 prints one repair stack per protected prefix. For r3 (10.255.0.3/32) the backup leaves eth2 with three labels: 16005 (r5's own label, its Node-SID), r5's label for its link to r4 (an Adj-SID, 15001 in this run), then 16003, r3's own label."
    run:
      cmd: show isis route backup
      out: |
         Prefix         Metric  Interface  Nexthop   Label(s)
         ---------------------------------------------------------------
         10.255.0.2/32  150     eth2       10.0.6.0  16005/15001/16002
         10.255.0.3/32  140     eth2       10.0.6.0  16005/15001/16003
         10.255.0.4/32  130     eth2       10.0.6.0  16005/15001
         10.255.0.5/32  140     eth1       10.0.1.1  16004/15001
         10.255.0.6/32  150     eth1       10.0.1.1  16004/15001/16006
      hl: {"16005/15001/16003": warn}
  - caption: "r4 (10.255.0.4/32) needs only two labels: once r5 removes its link label (Adj-SID), the packet is already on r4."
    run: {hl: {"10.255.0.4/32  130     eth2       10.0.6.0  16005/15001": warn}}
  - caption: "r5 (10.255.0.5/32) is protected against eth2 failing, so its backup leaves eth1, north round the ring: 16004 to r4, then r4's label for its link to r5 (Adj-SID)."
    run: {hl: {"10.255.0.5/32  140     eth1       10.0.1.1  16004/15001": warn}}
```

> **Think about it:** Suppose `r1`'s hardware had a Maximum SID Depth (MSD) of 2 labels. Which prefixes on `r1` could still be protected by TI-LFA on this ring, and which would drop back to unprotected?

<details class="deeper"><summary>Going deeper: what isisd actually computes, and in which order</summary>

The plain idea: the PLR runs a handful of extra SPFs for its protected interfaces, and keeps the
results ready. Nothing is computed at the moment of failure.

For each interface with `isis fast-reroute ti-lfa`, FRR's `isisd` does roughly this (RFC 9855 §3–§5). The list
follows the logic; in the 10.4 source, steps 2 and 3 run before step 1
([isis_lfa.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lfa.c)):

1. **Post-convergence SPF.** Run SPF from `r1` with the protected link (or, for node protection,
   the neighbor) removed. This gives the backup next hop and the post-convergence path to every
   destination: for `r3`, `r1 → r6 → r5 → r4 → r3`.
2. **Extended P-space.** Run SPF from `r1` and from each neighbor other than the one across the
   protected link, and mark every router reached without using that link.
3. **Q-space.** Strictly, Q-space belongs to each destination and needs a reverse SPF rooted
   there. That is costly, so RFC 9855 §4.3 leaves the trade-off between scaling and accuracy
   to each implementation. FRR's `lfa_calc_pq_spaces()` runs one reverse SPF
   rooted at the neighbor across the protected link (`r2`) and marks every router whose path to
   it avoids the link.
4. **Repair list.** Walk the post-convergence path, take the deepest P node and the first Q node,
   and encode the gap between them with Adj-SIDs. Push that list on top of the destination's
   Node-SID, and hand the result to `zebra` as a backup next hop.

Steps 1–4 rerun after every topology change, because a new LSP can move P-space and Q-space.
FRR also sorts prefixes into priority classes (`Critical`, `High`, `Medium`, `Low`) so that on a
big network it can protect the important ones first; the `priority-limit` command stops
protection below a chosen class to save computation.

Rooting the reverse SPF at the neighbor is the same shortcut RFC 7490 takes, because one SPF per
destination was judged not scalable ([RFC 7490 §5.2.1.3](https://www.rfc-editor.org/rfc/rfc7490.html#section-5.2.1.3)). Everything
the PLR sends over that link passes through that neighbor, so the stand-in is safe. The lesson's own reading of the cost: it can
overlook a valid Q node, and then the stack is longer than it had to be.

</details>

<details class="deeper"><summary>Going deeper: FRR Remote LFA dependency and dynamic Adj-SID values</summary>

- **FRR Remote LFA dependency:** On FRR 10.4, configuring `isis fast-reroute remote-lfa tunnel mpls-ldp` without first enabling `isis fast-reroute lfa` is rejected by the YANG (Yet Another Next Generation) data model's validation (`Remote LFA depends on classic LFA being configured in the interface`). TI-LFA (`isis fast-reroute ti-lfa`) is standalone and replaces both.
- **Dynamic Adj-SID values:** FRR allocates dynamic Adj-SIDs from its SRLB (`15000–15999`) in adjacency bring-up order. So `r5`'s Adj-SID toward `r4` may be `15000` or `15001` across restarts. Always verify the exact value in `show isis database detail r5.00-00`.

</details>

<details class="deeper"><summary>Going deeper: what a repair stack does to the Time to Live (TTL) on Linux</summary>

The backup stays inside `zebra` until a failure, so you can't capture it in this lab's steady
state. To see it on the wire we installed `r1`'s repair stack for `r3` by hand, in the solved lab:

```text
ip route replace 192.168.2.10/32 encap mpls 16005/15000/16003 via 10.0.6.0 dev eth2
```

Then `h1` pinged `h2`, and `tcpdump -v -e` ran on each link of the south path. `15000` was
`r5`'s Adj-SID toward `r4` in our run.

```figure
type: stack
title: h1's echo request on r1's repair stack for r3, hop by hop (TTLs from a live capture)
note: "Linux 6.8 with net.mpls.ip_ttl_propagate = 1, the default"
layers:
  - {name: Ethernet, bytes: 14}
  - {name: "16005", bytes: 4, about: "r5's Node-SID; r6 pops it (PHP)"}
  - {name: "15000", bytes: 4, about: "r5's Adj-SID toward r4; r5 pops it"}
  - {name: "16003", bytes: 4, about: "r3's Node-SID, bottom of stack; r4 pops it (PHP)"}
  - {name: IPv4, bytes: 20}
hops:
  - {at: "h1 → r1", values: {IPv4: "TTL 64"}, drop: ["16005", "15000", "16003"]}
  - {at: "r1 → r6", values: {"16005": "TTL 63", "15000": "TTL 63", "16003": "TTL 63", IPv4: "TTL 63"}}
  - {at: "r6 → r5", values: {"15000": "TTL 63", "16003": "TTL 63", IPv4: "TTL 63"}, drop: ["16005"]}
  - {at: "r5 → r4", values: {"16003": "TTL 63", IPv4: "TTL 63"}, drop: ["16005", "15000"]}
  - {at: "r4 → r3", values: {IPv4: "TTL 62"}, drop: ["16005", "15000", "16003"]}
```

`r1` wrote the same TTL, 63, into all three labels. `r6` and `r5` each popped a label that had
another one below it, and the newly exposed label left them with the TTL it already had: 63, not
62 and then 61. Only `r4`, popping the bottom label, wrote anything: the label's 63 minus one into
the IPv4 header. Four routers handled the packet before `r3`, but its TTL went down only twice.

RFC 3032 §2.4.2 says otherwise: the outgoing TTL (the incoming one minus one) goes into the top
label "independent of whether any labels are pushed or popped", which would have given 62, 61 and
an IPv4 TTL of 60. The Linux kernel's `mpls_forward()` (`net/mpls/af_mpls.c`) checks and decrements
only the top label's TTL. When the route pops without pushing and the popped label wasn't the
bottom one, it writes no new label entry, so the exposed one is untouched. A forwarding loop still
dies, because every swap and the last pop count, but a repair path looks shorter than it is.

With `net.mpls.ip_ttl_propagate = 0` on every router, all three labels started at 255 and were
still 255 after both pops; `r4` then took one off the IPv4 TTL instead (63 → 62).

</details>

```quiz
question: "Why does r1's backup for 10.255.0.4/32 need one label fewer than its backup for 10.255.0.3/32?"
choices:
  - text: "When r5 pops Adj(r5→r4), the packet arrives on r4, which is the destination; for r3 it still needs 16003 to go on"
    correct: true
    why: "The repair list gets the packet into Q-space; the destination's own SID is only needed if the destination is further on."
  - text: "Because r4 is closer to r1 than r3"
    why: "Distance isn't the point: both use the same repair path. The difference is whether the Adj-SID already lands on the destination."
  - text: "Because 16004 is in r1's P-space"
    why: "r4 is not in P-space at all; that is why the Adj-SID from r5 is needed."
```

```quiz
question: "After IS-IS converges with r1–r2 still down, what does r1 push for traffic to r3?"
choices:
  - text: "Just 16003, out eth2, on the same path the repair used"
    correct: true
    why: "The repair already followed the post-convergence path. Once r6 and r5 know of the failure, r3's Node-SID alone takes that path."
  - text: "The same three-label stack, forever"
    why: "The stack is only needed while other routers still use pre-failure paths; after convergence it is replaced."
  - text: "16003 out eth1"
    why: "eth1 is the failed link; nothing can leave on it until it is repaired."
```

```quiz
question: "r1's hardware could push at most 2 labels (MSD 2). Which of these loopbacks would lose TI-LFA protection on eth1?"
choices:
  - text: "10.255.0.3/32, which needs 16005 / Adj / 16003"
    correct: true
    why: "Three labels exceed an MSD of 2, so that backup can't be installed. r2's loopback, 10.255.0.2/32, also needs three and is lost too. r4's two-label backup still fits."
  - text: "10.255.0.4/32, because it uses an Adj-SID"
    why: "Its stack is two labels, which fits an MSD of 2."
  - text: "None: MSD only limits service labels"
    why: "MSD limits every label the router imposes, repair labels included."
```

## Summary

- Fast reroute computes a backup before anything fails, so the outage shrinks to noticing the failure and switching.
- Classic LFA hands the packet to a direct neighbor. Here r6 fails the test, 30 against 30, because its path to r3 may run back through r1.
- Remote LFA needs a router in both P-space and Q-space. The metric-100 link keeps the two sets apart, so there is none.
- TI-LFA crosses that gap with an Adj-SID: r5's Node-SID, then r5's Adj-SID toward r4, then r3's Node-SID.
- The repair follows the post-convergence path, so traffic keeps its route once IS-IS converges after the expected failure.
- A longer label stack must fit both the hardware's push limit and the MTU of every link on the repair path.
- You enabled TI-LFA on r1 and r3, and r1's coverage went to 11 of 11 prefixes.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Point of Local Repair (PLR) | The router attached to the failed link, which switches traffic onto the backup by itself | Why IP Fast Reroute exists |
| Loop-Free Alternate (LFA) | A direct neighbor whose shortest path to the destination doesn't run back through the PLR | Classic LFA |
| P-space | The routers the PLR reaches on normal shortest paths that never cross the protected link | P-space, Q-space, and Remote LFA |
| Extended P-space | P-space plus what the PLR's backup neighbors reach without the protected link | P-space, Q-space, and Remote LFA |
| Q-space | The routers whose own shortest path to the destination avoids the protected link | P-space, Q-space, and Remote LFA |
| PQ node | A router in both sets, where a Remote LFA tunnel can end | P-space, Q-space, and Remote LFA |
| P-node and Q-node | On the post-convergence path, the farthest node in Extended P-space and the first node in Q-space | TI-LFA, step by step |
| Post-convergence path | The path IS-IS will use once it has converged without the failed link | TI-LFA, step by step |
| Repair list | The labels the PLR pushes to steer the packet along the detour | TI-LFA, step by step |
| Node-SID | A label every router here maps to the same destination router | Why LFA and Remote LFA fail — and how TI-LFA fixes it |
| Adjacency-SID (Adj-SID) | A local label that means one particular link of the router that allocated it | Why LFA and Remote LFA fail — and how TI-LFA fixes it |
| Maximum SID Depth (MSD) | The most labels a router's hardware can push | What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-ti-lfa-ti-lfa-basics
```

## Security lens

- An attacker who can inject forged IS-IS metrics or fake Adj-SIDs into the LSDB can make the PLR pre-compute broken or attacker-controlled TI-LFA repair stacks. They activate silently on the next link cut.
- Deeper repair stacks (`3+` labels) can exceed older line cards' MSD or MTU. That causes silent blackholing only during a failure, when operators least expect it.
- Notice it: `show isis fast-reroute summary` shows `Unprotected` prefixes or `show isis route backup` lists unexpected P-node or Adj-SID labels.
- Stop it: authenticate IS-IS LSPs with a Hash-based Message Authentication Code (HMAC) using SHA-256. Monitor `Unprotected` counters, and audit MSD limits (RFC 8491) across core platforms.

## Further consideration

1. **MSD vs TI-LFA coverage:** On this 6-router ring, TI-LFA needed a 3-label repair stack (`16005 / Adj(r5→r4) / 16003`). With node or Shared Risk Link Group (SRLG) protection the repair list can be longer, and Virtual Private Network (VPN) service labels sit below it. How do operators design IGP metrics and use Router MSD (RFC 8491) so TI-LFA never exceeds a line card's push limit?
2. **Post-convergence path vs backup link congestion:** TI-LFA steers traffic onto the post-convergence path immediately so traffic only moves once. What happens if `r4–r5` is a narrow, low-bandwidth link, given metric `100` precisely to keep bulk traffic off it? When would you pair TI-LFA with Segment Routing Traffic Engineering (SR-TE) instead?
3. **The return direction:** `r3` also runs TI-LFA. If `r2–r3` fails, which router is `r3`'s P-node toward `r1`, and which is its Q-node? Check your answer with `show isis route backup` on `r3`.

## Reference

- [RFC 9855 §2.1, §4–§6](https://www.rfc-editor.org/rfc/rfc9855.html#section-4): Topology Independent Fast Reroute Using Segment Routing — P-space, Q-space, post-convergence paths, and repair list construction; §4.3 leaves the cost of computing Q-space to each implementation (Going deeper)
- [RFC 8660 §2.4](https://www.rfc-editor.org/rfc/rfc8660.html#section-2.4): mapping a SID index to a label (SRGB base plus index, index below the SRGB size)
- [RFC 3032 §2.1, §2.4](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): the 4-byte label stack entry, reserved labels 0–15, the Bottom of Stack bit, and TTL handling at push, swap and the last pop
- [RFC 5462 §2](https://www.rfc-editor.org/rfc/rfc5462.html#section-2): the EXP field renamed Traffic Class
- [Linux net/mpls/mpls_iptunnel.c, `mpls_xmit()`](https://github.com/torvalds/linux/blob/master/net/mpls/mpls_iptunnel.c): TTL copied from the IP header into every pushed entry, TC 0, MTU check before pushing
- [Linux net/mpls/af_mpls.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/mpls/af_mpls.c): `mpls_forward()` decrements only the top label's TTL and writes nothing on a pop that exposes another label; `mpls_egress()` takes the IPv4 TTL from the popped label while `ip_ttl_propagate` is 1 (the default)
- [RFC 5286 §3.1](https://www.rfc-editor.org/rfc/rfc5286.html#section-3.1): Basic LFA inequality
- [RFC 7490 §2, §5.2.1](https://www.rfc-editor.org/rfc/rfc7490.html#section-5.2.1): Remote LFA — Extended P-space, Q-space, and PQ node calculation
- [RFC 9855 §1, §3, Appendix A](https://www.rfc-editor.org/rfc/rfc9855.html#appendix-A): SIDs already in the LSDB, no extra state, why Node-SIDs shorten the list, and the capacity-planning reason for the post-convergence path
- [RFC 5714 §1](https://www.rfc-editor.org/rfc/rfc5714.html#section-1): IP Fast Reroute Framework, January 2010 (Introduction): limits of convergence and local repair
- [RFC 6571 §4.3](https://www.rfc-editor.org/rfc/rfc6571.html#section-4.3): LFA coverage in 11 provider core networks
- [RFC 7490 §4.2, §5.2](https://www.rfc-editor.org/rfc/rfc7490.html#section-5.2): targeted LDP sessions, rings without a tunnel endpoint, and one Q-space standing in for all destinations
- [FRR isisd/isis_lfa.c (10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_lfa.c): order of the SPF runs in the function that computes TI-LFA for one interface
- [FRR IS-IS Fast Reroute documentation](https://docs.frrouting.org/en/latest/isisd.html#fast-reroute): `isis fast-reroute ti-lfa`, `show isis fast-reroute summary`, and `show isis route backup`
- [FRR isisd/isis_lfa.c](https://github.com/FRRouting/frr/blob/master/isisd/isis_lfa.c): `lfa_calc_pq_spaces()` (P-space from r1 and the unaffected neighbors, Q-space from a reverse SPF at the affected neighbor) and the `priority-limit` check (Going deeper)
