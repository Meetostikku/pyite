# Constraints: keep an algorithm off a link with affinity

## Scenario

Every router now runs Flexible Algorithm (Flex-Algo) 128 and every loopback has an algorithm 128
prefix Segment Identifier (SID), but 128 uses the same rule as the default, so its paths are the
same. In this lab you give it a different rule: never use the slow long-haul link `r2–r3`. Then
algorithm 128 becomes a low-delay plane next to the default one.

| Link | Metric | Delay | Interfaces |
|---|---|---|---|
| r1–r2, r3–r5 | 10 | ~0 | north |
| r2–r3 | 10 | 15 ms each way | r2 `eth2`, r3 `eth1` (long haul) |
| r1–r4, r4–r6, r6–r5 | 20 | ~0 | south |

## Before you start

- `srmpls-reading-policies-and-flex-algo`: Application-Specific Link Attributes (ASLA), Extended Admin Groups, and the Flex-Algo pruning order.
- `srmpls-flex-algo-definitions`: Flex-Algo 128 defined on r1, taken part in by all, SIDs 16101–16106.

## Concepts for this lab

Every router now participates in Flex-Algo `128` with per-algorithm Prefix-SIDs `16101–16106`, but without constraints algorithm `128` computes the exact same tree as Algorithm `0` (`srmpls-reading-policies-and-flex-algo` covers Flex-Algo end to end). This lab adds link affinities and an exclusion constraint so algorithm `128` prunes the 15 ms long-haul link `r2–r3` out of its topology.

**Extended Administrative Groups (Request for Comments, RFC 7308).** Before a Flexible Algorithm Definition (FAD) can exclude a link, operators tag links with **administrative groups** (also called affinities or link colors): a bit mask where each bit position names a link property — here bit `0` = `HIGH-DELAY` (`0x00000001`; bit `1` would be `0x00000002`, and so on). Like putting colored tape on a cable, only the two routers at the ends of the link (`r2` on `eth2` and `r3` on `eth1`) configure the affinity and flood it inside their own Link-State Protocol Data Units (LSPs).

**Application-Specific Link Attributes (ASLA, RFC 8919; RFC 9350 §12).** Legacy Traffic Engineering (TE) flooded link attributes globally inside Intermediate System to Intermediate System (IS-IS) Extended IS Reachability Type-Length-Value (TLV) 22. Because Resource Reservation Protocol - Traffic Engineering (RSVP-TE), Loop-Free Alternate (LFA), and Flex-Algo may want different attributes on the same link, RFC 9350 §12 requires Flex-Algo attributes to travel inside an **ASLA** sub-TLV tagged with the **Standard Application Bit Mask** — here **`0x10` (bit 3 = Flex-Algo, RFC 8919 §4.1)**. In `show isis database detail`, read three header fields: **`L flag`** (`0` = application-specific attributes follow inline; `1` = fall back to legacy sub-TLVs), **`SA-Length`** (Standard Application bit-mask length in bytes), and **`UDA-Length`** (User-Defined Application mask length).

**Flex-Algo topology pruning order and worked example (RFC 9350 §13).** Before running Shortest Path First (SPF) for algorithm `128`, every participating router copies the IS-IS Link-State Database (LSDB) and prunes it in a strict four-step order: (1) drop routers not advertising participation in `128`, (2) drop links matching **`exclude-any`**, (3) keep only links matching **`include-any`** and **`include-all`**, and (4) run SPF on the surviving graph using the FAD's metric type. Once `r1` adds `affinity exclude-any HIGH-DELAY` to FAD `128`, `r2–r3` vanishes from algorithm `128`'s graph: from `r1`, label `16105` moves to the south plane (`r1 → r4 → r6 → r5`, metric `60`), and even on `r2`, `16105` routes *west* back to `r1` (`10.0.1.0`) while `16005` continues east across `r2–r3`.

**Unsupported FADs fail closed (RFC 9350 §5.3).** If a winning FAD requests a metric or calculation type a router cannot compute (for example, `metric-type delay` on Free Range Routing, FRR 10.4), that router must mark **`Local state: disabled (unsupported definition)`** and withdraw its algorithm `128` forwarding labels rather than silently computing with the wrong metric and forming routing loops.

## Part 1 — Marking links with an affinity

**The problem.** A Flexible Algorithm Definition (FAD) can say "avoid these links", but routers
need a way to name links first. Intermediate System to Intermediate System (IS-IS) borrows an old
Traffic Engineering (TE) idea: **administrative groups**, also called affinities or colours. Each
link carries a bit mask, and an operator gives each bit a meaning: bit 0 "long haul", bit 1
"leased from a third party", bit 2 "encrypted". It's like putting coloured tape on cables.

**How it's carried.** The router at each end of a link advertises the mask in its own
link-state packet, as part of that link's entry (Request for Comments (RFC) 7308 for the extended form). RFC 9350 §12
asks for these attributes inside an **Application-Specific Link Attributes** (ASLA) sub-TLV
(RFC 8919) with the Flex-Algo bit set, so a mask meant for Flex-Algo can't be confused with one
meant for older TE tools.

**Predict.** After Task 1, which routers' link-state packets will change? Will any label move?

```show
title: r2 and r3 announce the tape on their link
text: Simulated. After Task 1, use Live to catch r2's new link-state packet on r1–r2.
live: {link: "r1:eth1", filter: "isis", match: "LSP", label: "LSP", color: "#1c7ed6"}
simulate:
  - {path: [r2, r1, r4, r6], label: "r2–r3: admin group 0x1", color: "#1c7ed6", at: 0}
  - {path: [r3, r5], label: "r3–r2: admin group 0x1", color: "#1c7ed6", at: 0.3}
```

**Task 1.** On r2, name bit 0 `HIGH-DELAY` and set it on `eth2`, the link to r3:

```on:r2
configure terminal
affinity-map HIGH-DELAY bit-position 0
interface eth2
 link-params
  affinity HIGH-DELAY
 exit-link-params
exit
end
```

Do the same on r3, on `eth1` (its link to r2). Then read r2's link to r3 from r1:

```on:r1
show isis database detail r2.00-00
```

```text
  Extended Reachability: 0000.0000.0003.00 (Metric: 10)
    Ext Admin Group: 0x00000001
      Bit positions: 0
    Adjacency-SID: 15001, Weight: 0, Flags: F:0 B:0, V:1, L:1, S:0, P:0
    Application Specific Link Attributes:
      L flag: 0, SA-Length: 1, UDA-Length: 1
      Standard Applications: 0x10 Flex-Algo
      Ext Admin Group: 0x00000001
```

### What happened

Only r2 and r3 changed their link-state packets, because a link's attributes belong to the routers
at its ends. In `show isis database detail r2.00-00`, the bit mask (`0x00000001`, bit `0`) appears
twice: once in the legacy `Ext Admin Group` sub-TLV and once inside `Application Specific Link
Attributes`, where **`L flag: 0`** means attributes are carried inline, **`SA-Length: 1`** and
**`UDA-Length: 1`** give the 1-byte mask lengths, and **`Standard Applications: 0x10 Flex-Algo`**
scopes the attribute to Flex-Algo. No label moved: a mask on its own is just a label on a cable.
Nothing reads it until a definition asks for it. (FRR needs `mpls-te on` under `router isis` to
advertise link attributes at all; the starting configs already have it.)

## Part 2 — A rule that prunes links

**How a constraint works** (RFC 9350 §13). Before running Shortest Path First (SPF) for an
algorithm, each router copies the map and deletes links that break the rule, in a fixed order:
exclude groups, then include-any, then include-all. It also deletes routers that don't take part.
Then it runs ordinary SPF on what's left. So `exclude-any HIGH-DELAY` means: drop any link with
bit 0 set, then find the cheapest path by Interior Gateway Protocol (IGP) metric.

```mermaid
flowchart LR
  M[(full map)] --> P{"link has bit 0?"}
  P -- yes --> X[pruned for 128 only]
  P -- no --> K[kept]
  K --> S[SPF by IGP metric]
  S --> T[algorithm 128 tree]
```

Only the definition holds the rule, and only the elected definition counts. So you change r1
alone, and every router's algorithm 128 tree changes.

**Predict.** After Task 2, which interface will r1 use for 16105? Which way will **r2** send a
packet labelled 16105, given that r2's direct path to r5 crosses the long-haul link?

**Task 2.** On r1, name the same bit and add the exclude rule to the definition:

```on:r1
configure terminal
affinity-map HIGH-DELAY bit-position 0
router isis core
 flex-algo 128
  affinity exclude-any HIGH-DELAY
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    router isis core
     affinity-map ALGO-129 bit-position 6
     flex-algo 129
      affinity exclude-any ALGO-129
  doc: https://www.cisco.com/c/en/us/support/docs/ip/integrated-intermediate-system-to-intermediate-system-is-is/224805-understand-and-troubleshoot-flexible.html
```

Check that r6 runs the new rule, then compare the two algorithms on r1 and on r2:

```on:r6
show isis flex-algo 128
```

```on:r1
show mpls table
show isis topology algorithm 128
```

```vendors
ios-xr:
  cmd: show isis topology flex-algo 128
  doc: https://www.cisco.com/c/en/us/support/docs/ip/integrated-intermediate-system-to-intermediate-system-is-is/224805-understand-and-troubleshoot-flexible.html
```

```text
 16005          SR (IS-IS)  10.0.1.1  16005
 16105          SR (IS-IS)  10.0.2.1  16105

 r5             TE-IS        60      r4        eth2       r6(4)
 r3             TE-IS        70      r4        eth2       r5(4)
```

```on:r2
show mpls table
```

```text
 16005          SR (IS-IS)  10.0.3.1  16005
 16105          SR (IS-IS)  10.0.1.0  16105
```

### What happened

r1 changed its FAD, flooded it, and every router re-ran the election and the algorithm 128 SPF on
a map without `r2–r3`. In `show isis topology algorithm 128`, each row gives the destination
vertex (`r5`, `r3`), type (`TE-IS`), cumulative algorithm-128 metric (`60` to `r5`, `70` to `r3`),
next-hop router (`r4`), outgoing interface (`eth2`), and parent on the SPF tree (`r6(4)`, `r5(4)`).
On r2, `16005` still goes straight to `r3` (`10.0.3.1`), while `16105` goes *back* to `r1`
(`10.0.1.0`): for algorithm 128 the long-haul link doesn't exist. One network, one database, two
path sets, chosen by the label.

**What if a second definition outranks yours?** On r4, advertise a FAD for 128 with priority 250
and no constraint:

```on:r4
configure terminal
router isis core
 flex-algo 128
  advertise-definition
  priority 250
 exit
exit
end
show isis flex-algo 128
```

r4's definition wins (**Source: 0000.0000.0004**), and on r1 `show mpls table` sends 16105 north
again. Nothing on r1 changed. Undo it on r4 with `no advertise-definition` and `no priority 250`
under `flex-algo 128`.

**What if the rule asks for delay?** On r1, set `metric-type delay` under `flex-algo 128`, wait a
few seconds, and run `show isis flex-algo 128`: **Local state: disabled (unsupported
definition)**, and the 161xx labels are gone from `show mpls table`. FRR 10.4 advertises a delay
definition but can't compute one, and RFC 9350 §5.3 says a router that can't support the winning
definition must stop taking part. Put it back with `no metric-type delay`
(in FRR 10.4, `metric-type igp` leaves the delay definition in place).

## Implementation notes

<details class="deeper"><summary>Going deeper: FRR, delay and the RFC</summary>

- With `metric-type delay`, FRR stops installing algorithm 128 routes but still lists 128 in its
  SR-Algorithm sub-TLV. RFC 9350 §5.3 also asks it to stop announcing participation.
- FRR's `isis_flex_algo_supported()` accepts only the IGP metric, SPF, no flags and no Shared Risk Link Group (SRLG)
  exclusion. Affinities work, which is why this series uses one to avoid the slow link.
- Nokia SR Linux can run a delay definition on measured or configured link delay, so its
  algorithm would find the low-delay path without anyone tagging links.

</details>

## Verify

```console
labctl check srmpls-flex-algo-constraints
```

## Security lens

- Admin groups are trusted as advertised: a router that wrongly sets or clears a bit moves every
  algorithm 128 path, with no configuration change on the routers that suffer.
- Notice it: `show isis database detail <router>` shows a mask on a link you didn't tag, or
  `show isis topology algorithm 128` shows a path you didn't plan.
- Stop it: keep affinity config in reviewed templates, alert on FAD or admin-group changes, and
  authenticate IS-IS.

## Further consideration

1. Tagging links by hand works for one slow circuit. What goes wrong with this approach when delay
   changes, for example when a fibre cut moves a circuit onto a longer route?
2. If r4–r6 failed, algorithm 128 would have no path to r5. Should traffic that asked for low delay
   wait, take the slow path, or be dropped? (The next lab tries it.)

## Reference

- [RFC 9350 §6.1, §13](https://www.rfc-editor.org/rfc/rfc9350#section-13): exclude admin group and the pruning order before SPF (Part 2)
- [RFC 9350 §12](https://www.rfc-editor.org/rfc/rfc9350#section-12): which link attributes Flex-Algo uses, and ASLA (Part 1)
- [RFC 9350 §5.3](https://www.rfc-editor.org/rfc/rfc9350#section-5.3): election, and stopping when the winning FAD is unsupported (what ifs)
- [RFC 8919 §4](https://www.rfc-editor.org/rfc/rfc8919#section-4): the ASLA sub-TLV and its application bits (Part 1)
- [RFC 7308](https://www.rfc-editor.org/rfc/rfc7308): Extended Administrative Groups (Part 1)
- [FRR isisd documentation, Flex-Algo](https://docs.frrouting.org/en/latest/isisd.html): `affinity-map`, `affinity exclude-any`, `isis` link-params and the metric-type limit
- [Cisco: Understand and troubleshoot Flexible Algorithm](https://www.cisco.com/c/en/us/support/docs/ip/integrated-intermediate-system-to-intermediate-system-is-is/224805-understand-and-troubleshoot-flexible.html): IOS-XR commands in the vendor tabs
