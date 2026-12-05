# AS_PATH length, prepending, and ORIGIN

## Scenario

`edge1` and `edge2`, the two Free Range Routing (FRR) border routers of Autonomous System (AS) 65001, now steer `198.51.100.0/24` via `isp1` using `LOCAL_PREF`. Meanwhile `198.51.101.0/24` still arrives with equal length from both `isp1` (AS 65100) and `isp2` (AS 65200), so `edge1` picks `isp1` by Router ID. In this lab you make `isp1` prepend its own AS number outbound and watch `edge1` shift to `isp2`.

| Node | Platform | Role / AS | Key link |
|---|---|---|---|
| `edge1` | FRR | Primary border, AS 65001 | `eth1` `10.0.1.0/31` → `isp1`, `eth2` `10.0.2.0/31` → `isp2` |
| `isp1` | FRR | Transit A, AS 65100 | `eth1` `10.0.1.1/31` → `edge1` (outbound route-map `TO-EDGE1`) |
| `isp2` | FRR | Transit B, AS 65200 | `eth1` `10.0.2.1/31` → `edge1` |

## Concepts for this lab

In the previous lab (`bgp-best-path-decision-localpref-frr`), `LOCAL_PREF` steered **outbound** traffic leaving AS `65001`. Because border routers strip `LOCAL_PREF` before sending External Border Gateway Protocol (eBGP) updates, you cannot use it to steer **inbound** traffic arriving from remote networks. To influence how outside ASes reach your prefixes, operators turn to Steps 3 and 4 of the Border Gateway Protocol (BGP) decision waterfall (Request for Comments (RFC) 4271 §9.1.2.2(a–b)):

- **`AS_PATH` length (Step 3, Attribute Type `2`, well-known mandatory):** `AS_PATH` is built from segments — most commonly an ordered `AS_SEQUENCE` (segment type `2`), where every AS entry counts as `1` hop, or an unordered `AS_SET` (segment type `1`) created by route aggregation, which counts as `1` hop total regardless of how many ASes it holds. Shorter total length wins.
- **AS-path prepending:** On outbound eBGP updates leaving a backup link, a router repeats its **own** AS number extra times so the path appears artificially longer to downstream networks. Always prepend only your own AS: injecting a third party's AS causes that AS to discard your prefix as a loop and breaks Autonomous System Provider Authorization (ASPA) validation.
- **`ORIGIN` (Step 4, Attribute Type `1`, well-known mandatory):** Records how a prefix entered BGP. **`i` (Interior Gateway Protocol (IGP))** from an explicit `network` statement beats **`e` (legacy Exterior Gateway Protocol (EGP), RFC 904)**, which beats **`?` (Incomplete)** from redistribution.

Trace a concrete example on `198.51.101.0/24`: initially `isp1` advertises `[65100, 65300]` (length `2`) and `isp2` advertises `[65200, 65300]` (length `2`). Both tie at Step 3, so `edge1` falls through to Router ID and picks `isp1`. When `isp1` prepends `65100 65100` outbound, `edge1` receives `[65100, 65100, 65100, 65300]` (length `4`) from `isp1` versus `[65200, 65300]` (length `2`) from `isp2` and immediately shifts to `isp2` at Step 3.

Remember two operational limits of prepending. First, because `LOCAL_PREF` runs *before* `AS_PATH`, prepending is only a polite hint — any remote AS that sets a higher `LOCAL_PREF` on the prepended link ignores the extra hops completely. Second, excessive prepending (say, 10 copies) makes your legitimate route so long that a hijacker advertising a short forged path wins globally.

In FRR's `show bgp ipv4 unicast <prefix>`, each path starts with its `AS_PATH` on a line of its own (`65100 65100 65100 65300` for `isp1`'s prepended path), and the next lines show `Origin IGP` or `Origin incomplete`. The winner's `best (<reason>)` names the step that decided its **last** pairwise comparison, which isn't always the step where a given loser fell out (the previous lab explains why), so read the attributes as well as the label. For the full decision waterfall, see `bgp-reading-ibgp-and-best-path`.

## Before you start

- `bgp-best-path-decision-localpref-frr`: Border Gateway Protocol (BGP) decision waterfall and `LOCAL_PREF`.

## Influencing inbound traffic with `AS_PATH` prepending

`LOCAL_PREF` controls **outbound** traffic leaving your AS because routers strip it at External Border Gateway Protocol (eBGP) borders. To nudge **inbound** traffic coming from outside networks away from a backup link, you make that path look farther away by **prepending** — repeating your own AS number extra times on outbound eBGP updates. Remote networks see a longer `AS_PATH` and prefer the shorter alternative at **Step 3** (Request for Comments (RFC) 4271 §9.1.2.2(a)).

For example, `isp1` normally advertises `198.51.101.0/24` with path `[65100, 65300]` (length 2). If `isp1` prepends `65100 65100`, `edge1` receives `[65100, 65100, 65100, 65300]` (length 4) and switches to `isp2`'s `[65200, 65300]` (length 2).

Prepending is only a polite hint, never a guarantee: because `LOCAL_PREF` runs *before* `AS_PATH`, any remote AS that raises `LOCAL_PREF` on the prepended path will ignore the extra hops. Always repeat only your **own** AS number — injecting someone else's AS can trigger false loop detection or Resource Public Key Infrastructure (RPKI) rejections.

```show
title: AS_PATH prepending on isp1 shifts edge1's best path for 198.51.101.0/24 to isp2
text: After Task 1 prepends 65100 twice on isp1, edge1 sees length 4 from isp1 vs length 2 from isp2 and switches to isp2.
live: {link: "edge1:eth1", filter: "tcp port 179", match: UPDATE, label: "UPDATE (prepended AS_PATH)", color: "#2b8a3e"}
simulate:
  - {from: isp1, to: edge1, label: "UPDATE [65100 65100 65100 65300]", at: 0, color: "#1c7ed6"}
  - {from: edge1, to: isp2, label: "Best path shifts to isp2 (len 2)", at: 1.2, color: "#2b8a3e"}
```

Before you change anything, look at `198.51.101.0/24` on `edge1`:

```on:edge1
show bgp ipv4 unicast 198.51.101.0/24
```

```text
  65100 65300
    10.0.1.1 from 10.0.1.1 (10.255.0.3)
      Origin IGP, valid, external, best (Router ID)
  65200 65300
    10.0.2.1 from 10.0.2.1 (10.255.0.4)
      Origin IGP, valid, external
  65200 65300
    10.255.0.2 (metric 20) from 10.255.0.2 (10.255.0.2)
      Origin IGP, localpref 100, valid, internal
```

Both eBGP paths are two ASes long with `ORIGIN` IGP and no `MED`, so they tie all the way down to Router ID, and `isp1` (`10.255.0.3`) beats `isp2` (`10.255.0.4`).

**Predict:** Once `isp1` prepends `65100 65100` outbound toward `edge1`, which path will `edge1` pick for `198.51.101.0/24`, and at which step of the waterfall does `isp1`'s path lose?

**Task 1.** On `isp1` (FRR), match `198.51.101.0/24` in `TO-EDGE1` (sequence `15`) and prepend `65100 65100` so `edge1` receives `[65100, 65100, 65100, 65300]`:

```on:isp1
configure terminal
ip prefix-list PFX-PREPEND seq 10 permit 198.51.101.0/24
route-map TO-EDGE1 permit 15
 match ip address prefix-list PFX-PREPEND
 set as-path prepend 65100 65100
exit
end
```

```vendors
ios-xe:
  cmd: |
    ip prefix-list PFX-PREPEND seq 10 permit 198.51.101.0/24
    route-map TO-EDGE1 permit 15
     match ip address prefix-list PFX-PREPEND
     set as-path prepend 65100 65100
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-9/irg-xe-16-9-book/irg-neighbor-options.html
```

Inspect `198.51.101.0/24` (and compare with `198.51.103.0/24`, where `ORIGIN` broke the tie) on `edge1`, along with the routing-table entry:

```on:edge1
show bgp ipv4 unicast 198.51.101.0/24
show bgp ipv4 unicast 198.51.103.0/24
show ip route 198.51.101.0/24
```

On `198.51.101.0/24`, `isp1`'s path now carries the four-AS path and has dropped to the bottom of the list, and `isp2` (`10.0.2.1`) is best:

```text
  65200 65300
    10.0.2.1 from 10.0.2.1 (10.255.0.4)
      Origin IGP, valid, external, best (Peer Type)
  65200 65300
    10.255.0.2 (metric 20) from 10.255.0.2 (10.255.0.2)
      Origin IGP, localpref 100, valid, internal
  65100 65100 65100 65300
    10.0.1.1 from 10.0.1.1 (10.255.0.3)
      Origin IGP, valid, external
```

```text
Routing entry for 198.51.101.0/24
  Known via "bgp", distance 20, metric 0, best
  * 10.0.2.1, via eth2, weight 1
```

Why `best (Peer Type)` and not "AS path"? FRR compared `isp2` with `isp1` first, and `isp2` won on `AS_PATH` length (`2 < 4`). Then it compared the winner with `edge2`'s iBGP copy, which has the same `AS_PATH`, and `isp2` won that duel at Step 6 (`eBGP > iBGP`). The label reports that last duel. The `AS_PATH` lines are the evidence that Step 3 decided `isp1`'s fate. The routing table confirms the move: traffic for `198.51.101.0/24` now leaves on `eth2` toward `isp2`.

`198.51.103.0/24` shows the same pattern one step lower. All three paths are two ASes long, but `isp1`'s says `Origin incomplete` (its `TO-EDGE1` route-map sets `origin incomplete`) while `isp2`'s says `Origin IGP`, so Step 4 knocked `isp1` out:

```text
  65200 65300
    10.0.2.1 from 10.0.2.1 (10.255.0.4)
      Origin IGP, valid, external, best (Peer Type)
  65200 65300
    10.255.0.2 (metric 20) from 10.255.0.2 (10.255.0.2)
      Origin IGP, localpref 100, valid, internal
  65100 65300
    10.0.1.1 from 10.0.1.1 (10.255.0.3)
      Origin incomplete, valid, external
```

### What happened

`isp1` sent an incremental eBGP `UPDATE` carrying the 4-hop `AS_PATH` (`65100` once normally, twice prepended, plus `65300`). `edge1` re-ran best-path selection, saw length `2 < 4` at Step 3, demoted `isp1`, promoted `isp2`, and replaced its Internal Border Gateway Protocol (iBGP) advertisement to `edge2`.

Meanwhile on `198.51.103.0/24`, both paths had length `2`, so Step 4 (`ORIGIN`) picked `isp2`'s Interior Gateway Protocol (`i`) over `isp1`'s Incomplete (`?`), with legacy Exterior Gateway Protocol (`e`) sitting in between.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-best-path-as-path-prepending-frr
```

## Security lens

- Excessive `AS_PATH` prepending makes a legitimate route so long that an attacker announcing a forged 1-hop or 2-hop path (a path-shortening hijack) wins across the Internet.
- Prepending a third party's AS number causes that network to drop your legitimate prefix as a loop and breaks Autonomous System Provider Authorization (ASPA) validation.
- Notice it: inspect received `AS_PATH` lengths with `show bgp ipv4 unicast 198.51.101.0/24`, or list every route whose path repeats `65100` with `show bgp ipv4 unicast regexp _65100_65100_` (`_` matches the space or edge between AS numbers).
- Stop it: cap outbound prepends to 2–3 copies of your own AS and enforce maximum `AS_PATH` length filters inbound (covered in `bgp-policy-communities-ingress-filters`).

## Further consideration

1. Why do modern routing-hygiene guides recommend prepending no more than 2–3 times rather than 10 times? What breaks if an operator prepends 15 copies of their AS?
2. Why can `AS_PATH` prepending fail to shift inbound traffic even when your backup path is 4 hops longer than your primary path?

## Reference

- [RFC 4271 §9.1.2.2(a–b)](https://www.rfc-editor.org/rfc/rfc4271#section-9.1.2.2): `AS_PATH` length and `ORIGIN` tie-breakers
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `set as-path prepend`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html#bgp-best-path-selection): best-path selection and the reason it prints
