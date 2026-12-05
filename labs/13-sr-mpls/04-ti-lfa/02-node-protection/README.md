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

**How node protection recomputes Q-space and rewrites the repair stack.** Under **`node-protection`**, the PLR (`r1`) excises the entire adjacent router `r2` **and every link attached to `r2`** (`r1–r2` and `r2–r3`) before computing both the post-convergence SPF tree and per-destination reverse-SPF Q-space `Q(D, node r2)`. Because `r2` is gone from the graph, the repair list must deliver traffic directly into a node whose path to `D` avoids `r2` completely. On this ring for `10.255.0.3/32` (`r3`), FRR replaces the bottom Node Segment Identifier (Node-SID) `16003` with `r4`'s local Adjacency Segment Identifier (Adj-SID) toward `r3`, building `[16005 (r5), Adj(r5→r4), Adj(r4→r3)]` so the repair path lands directly on `r3` without ever risking a transit hop through `r2`.

**Why `link-fallback` is essential.** Excising `r2` creates one unavoidable edge case: `r2`'s own loopback (`10.255.0.2/32`) does not exist in a topology without `r2`. Strict `node-protection` alone therefore leaves `10.255.0.2/32` **unprotected** even against a plain fiber cut on `r1–r2` while `r2` is still alive. Adding **`link-fallback`** instructs FRR to compute a node-protecting stack for every prefix beyond `r2` and automatically fall back to link protection (`[16005, Adj(r5→r4), 16002]`) for `r2`'s own prefixes, preserving `100.00%` coverage.

**Worked example on this ring.** Compare the backup paths for `r3` (`10.255.0.3/32`) and `r2` (`10.255.0.2/32`) when `r1` sends repaired traffic clockwise around `r1 → r5 → r4`:

- For **`10.255.0.3/32`**, `r1` pushes `[16005, Adj(r5→r4), Adj(r4→r3)]` (backup metric `140`). `r1` pops `16005` by Penultimate Hop Popping (PHP) toward adjacent `r5`, `r5` pops `Adj(r5→r4)` to cross `r5–r4`, and `r4` pops `Adj(r4→r3)` to deliver directly onto `r3` — guaranteeing `r2` is never traversed even if `r2` is dead.
- For **`10.255.0.2/32`**, `link-fallback` installs `[16005, Adj(r5→r4), 16002]` (backup metric `150`, one hop farther because packets must reach `r3` and then cross `r3–r2`).

**What it looks like in `show` output.** In `show isis route backup`, `10.255.0.3/32` changes from `16005/<adj>/16003` to `16005/<adj>/<adj>` while `10.255.0.2/32` keeps `16005/<adj>/16002`. In `show ip route 10.255.0.3/32`, the primary nexthop (`* 10.0.1.1, via eth1, label 16003`) displays **`backup 0`**, pointing to the pre-installed backup line **`b 10.0.6.0, via eth2, label 16005/15000/15001`**, and `show mpls table json` exposes the same stack under `backupNexthops` inside Zebra.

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
 10.255.0.2/32  150     eth2       10.0.6.0  16005/15000/16002
 10.255.0.3/32  140     eth2       10.0.6.0  16005/15000/15001
 10.255.0.4/32  130     eth2       10.0.6.0  16005/15000

Routing entry for 10.255.0.3/32
  Known via "isis", distance 115, metric 30, best
  * 10.0.1.1, via eth1, label 16003, weight 1, backup 0
      b 10.0.6.0, via eth2, label 16005/15000/15001, weight 1
```

*(Because FRR allocates dynamic Adj-SIDs from `15000–15999` in neighbor bring-up order, `15000` and `15001` may swap across restarts; verify exact values in `show isis database detail r4.00-00` and `r5.00-00`.)*

### What happened

Under `node-protection`, FRR excised node `r2` completely and computed per-destination Q-space `Q(r3, node r2)`. To guarantee the repair path lands directly on `r3` without ever touching `r2`, FRR built `[16005 (r5), Adj(r5→r4), Adj(r4→r3)]` (`16005/15000/15001`). Meanwhile `10.255.0.2/32` automatically fell back via `link-fallback` to `[16005, Adj(r5→r4), 16002]`, preserving `100.00%` total coverage.

In `show ip route 10.255.0.3/32`, the primary nexthop (`* 10.0.1.1, via eth1, label 16003`) carries **`backup 0`**, pointing to backup entry index `0` on the next line (**`b 10.0.6.0, via eth2, label 16005/15000/15001`**). In `show mpls table json`, Zebra stores the same stack under `backupNexthops`, ready for immediate activation on failure.

<details class="deeper"><summary>Going deeper: Zebra backup nexthops vs hardware ASICs</summary>

Hardware router Application-Specific Integrated Circuits (ASICs) install both primary and TI-LFA backup nexthop groups directly in silicon for sub-50 ms switchover. The Linux kernel Internet Protocol (IP) version 4 (IPv4) and MPLS Forwarding Information Base (FIB) does not natively store an inactive backup nexthop group; FRR `zebra` holds `backupNexthops` in userspace and reprograms the kernel route as soon as link-down or Bidirectional Forwarding Detection (BFD) triggers, while the control-plane calculation and label stacks are identical.

</details>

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

1. **Central Processing Unit (CPU) cost of node protection vs link protection:** Link protection computes one reverse SPF per protected link, whereas node protection computes a reverse SPF per neighbor *and* evaluates per-destination Q-space avoiding the failed node. How does that scale in a dense spine-leaf or carrier core with hundreds of routers, and why do operators use prefix prioritization (`Critical / High / Medium / Low`)?
2. **Dual-homed edge routers and node protection:** Suppose `h2` were dual-homed to `r3` and `r4`. How does TI-LFA node protection interact with Border Gateway Protocol (BGP) Prefix Independent Convergence (PIC) Edge when `r3` itself fails?

## Reference

- [RFC 9855 §4–§6](https://www.rfc-editor.org/rfc/rfc9855#section-4): TI-LFA node protection, per-destination Q-space, and repair lists
- [RFC 5286 §3.2](https://www.rfc-editor.org/rfc/rfc5286#section-3.2): node-protecting LFA criterion
- [FRR IS-IS Fast Reroute documentation](https://docs.frrouting.org/en/latest/isisd.html#fast-reroute): `isis fast-reroute ti-lfa node-protection link-fallback`
