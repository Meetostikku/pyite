# Constraints: keep an algorithm off a link with affinity

## Introduction

**The story so far.** `srmpls-reading-policies-and-flex-algo` tells the story of Flexible Algorithm
(Flex-Algo). In `srmpls-flex-algo-definitions` every router took part in algorithm 128, but with no
rule of its own it computes the same paths as the default algorithm.

**The problem this lab solves.** Some traffic must never cross a particular link, here a slow
long-haul one, even when other links fail. A high metric only says "rather not"; the algorithm
needs a way to leave the link out entirely, and the link needs a name it can be left out by.

**Where it came from.** The idea is older than segment routing. In September 1999, the requirements for traffic engineering over Multiprotocol Label Switching (MPLS) already described a *resource class* attribute that can be viewed as a color on a link, for policies that include or exclude links ([Request for Comments (RFC) 2702 §6.2](https://www.rfc-editor.org/rfc/rfc2702.html#section-6.2)).

Those colors were once a fixed 32 bits. One operator gave each metropolitan area its own bit, from Seattle to St. Louis, and 32 bits run out quickly that way ([RFC 7308 §1](https://www.rfc-editor.org/rfc/rfc7308.html#section-1)). RFC 9479, which defines the per-application container for link attributes today, was published in October 2023 ([RFC 9479](https://www.rfc-editor.org/rfc/rfc9479.html)). The Concepts section explains both.

**Where this lab fits.** This is the second of three labs in the Flexible Algorithm series, after
`srmpls-flex-algo-definitions`. You color the slow link and make algorithm 128 leave it out. The
next lab, `srmpls-flex-algo-low-latency`, steers one service onto the algorithm.

## Before you start

- `srmpls-reading-policies-and-flex-algo`: Application-Specific Link Attributes (ASLA), Extended Admin Groups, and the Flex-Algo pruning order.
- `srmpls-flex-algo-definitions`: Flexible Algorithm (Flex-Algo) 128 defined on r1, taken part in by all, Segment Identifiers (SIDs) 16101–16106.

## Scenario

Every router now runs Flex-Algo 128, and every loopback has an algorithm 128 prefix SID. But 128
uses the same rule as the default, so its paths are the same. In this lab you give it a different
rule: never use the slow long-haul link `r2–r3`. Then algorithm 128 becomes a low-delay plane next
to the default one.

| Link | Metric | Delay | Interfaces |
|---|---|---|---|
| r1–r2, r3–r5 | 10 | ~0 | north |
| r2–r3 | 10 | 15 ms each way | r2 `eth2`, r3 `eth1` (long haul) |
| r1–r4, r4–r6, r6–r5 | 20 | ~0 | south |

## Concepts for this lab

Every router now takes part in Flex-Algo `128`, with per-algorithm Prefix-SIDs `16101–16106`. But with no constraint, algorithm `128` computes exactly the same tree as Algorithm `0`. This lab gives it a constraint: leave out the 15 ms long-haul link `r2–r3`. That takes two steps, one per Part. (`srmpls-reading-policies-and-flex-algo` covers Flex-Algo end to end.)

**Why remove the link, and not just make it expensive?** A high metric says "rather not". If everything else fails, traffic still ends up on the slow link. A constraint says "never". The authors of Request for Comments (RFC) 9843 give this rule of thumb: strict constraints fit when there is an absolute need to avoid part of the network, even during failures, and a high metric fits a softer wish ([RFC 9843 §1](https://www.rfc-editor.org/rfc/rfc9843.html#section-1)). Think of a truck too tall for a tunnel: a longer travel time on the map doesn't help the driver, the tunnel has to come off the map.

**What "never" costs.** An algorithm can lose its last path to a destination that plain Intermediate System to Intermediate System (IS-IS) still reaches. RFC 9350 calls this partitioning, and recommends enough redundancy inside the area for every algorithm you use ([RFC 9350 §13.1](https://www.rfc-editor.org/rfc/rfc9350.html#section-13.1)). So before you exclude a link, ask which single failure would leave the algorithm with no path.

**Step 1: name the link (Extended Administrative Groups, RFC 7308; Part 1).** Before a Flexible Algorithm Definition (FAD) can exclude a link, operators tag links with **administrative groups**, also called affinities or link colors. An administrative group is a bit mask, and each bit position names a link property. Here bit `0` means `HIGH-DELAY` (`0x00000001`; bit `1` would be `0x00000002`, and so on). Only the two routers at the ends of the link configure it: `r2` on `eth2` and `r3` on `eth1`. Each floods it inside its own Link-State Protocol Data Units (LSPs).

**What a color means.** The original mask had a fixed 32 bits, which could run out, so RFC 7308 made it extendable ([RFC 7308 §1](https://www.rfc-editor.org/rfc/rfc7308.html#section-1)). The protocol carries only bit positions. What bit 0 stands for is an agreement between the people who configure the routers.

**Where the tag travels (Application-Specific Link Attributes, ASLA, RFC 8919; RFC 9350 §12; Part 1).** Older Traffic Engineering (TE) flooded link attributes for everyone at once, inside IS-IS Extended IS Reachability Type-Length-Value (TLV) 22. But different applications may want different attributes on the same link: Resource Reservation Protocol - Traffic Engineering (RSVP-TE), Loop-Free Alternate (LFA) and Flex-Algo.

So RFC 9350 §12 requires Flex-Algo attributes to travel inside an **ASLA** sub-TLV. The sub-TLV is tagged with a **Standard Application Bit Mask**. Here that mask is **`0x10`**: bit 3 counted from the most significant bit, the X bit that RFC 9350 §12 assigns to Flex-Algo. (RFC 8919 §4.1 defines bits 0–2 for RSVP-TE, SR Policy and LFA.)

Here is a failure that made this necessary. A Resource Reservation Protocol headend that saw traffic engineering attributes on a link took them as proof that the protocol ran there. Advertise the same attributes for another purpose, and it could try to set up a path across that link and fail. Nor could one link carry different values for two applications ([RFC 9479 §1](https://www.rfc-editor.org/rfc/rfc9479.html#section-1)). RFC 9479 has since replaced RFC 8919; RFC 9350 is older, so it still names RFC 8919. The cost of the fix is one more thing to get right: a color that isn't marked for Flex-Algo doesn't count for Flex-Algo.

In `show isis database detail` you will read three ASLA header fields:

- **`L flag`**: `0` means the attribute values are inside this sub-TLV. `1` means the listed applications must use the legacy sub-TLVs, and no values are carried here.
- **`SA-Length`**: the Standard Application bit mask's length in bytes.
- **`UDA-Length`**: the User-Defined Application mask's length.

**Step 2: a rule that prunes (RFC 9350 §13; Part 2).** Before running Shortest Path First (SPF) for algorithm `128`, every participating router copies the IS-IS Link-State Database (LSDB) and prunes the copy. First it drops routers that don't advertise participation in `128`. Then it checks every link against five rules. The RFC fixes their order but doesn't say why:

1. Drop links carrying any **exclude** color.
2. Drop links in an excluded Shared Risk Link Group (SRLG), a set of links that share something whose failure may affect them all, such as two fibers in one conduit ([RFC 4202 §2.3](https://www.rfc-editor.org/rfc/rfc4202.html#section-2.3)).
3. If there is an **`include-any`** rule, drop links with none of its colors.
4. If there is an **`include-all`** rule, drop links missing any of its colors.
5. If the FAD uses a metric other than the Interior Gateway Protocol (IGP) metric (delay or TE), drop links that don't advertise it. A missing metric is never treated as 0.

Finally it runs SPF on the surviving graph with that metric. Every participant starts from the same database and the same winning definition, so they all end up with the same smaller map. That agreement is what keeps packets from looping. In Part 2 you add one exclude rule and find out where the labels go.

**When a router can't follow the rule (RFC 9350 §5.3).** A winning FAD may ask for a metric or calculation type that a router cannot compute. That router must not compute with the wrong metric instead, which could form routing loops. It must stop taking part instead: withdraw its announcement for algorithm `128` and remove the labels it installed for it. FRRouting (FRR) 10.4 is an example: it can't compute `metric-type delay`, and then prints **`Local state: disabled (unsupported definition)`**. The router leaves rather than guesses, because one router with a different map is enough to send packets back where they came from. Part 2's second "what if" lets you see it.

## Part 1 — Marking links with an affinity

**The problem.** A FAD can say "avoid these links", but routers need a way to name links first.
IS-IS borrows an old TE idea: **administrative groups**, also called affinities or colors. Each
link carries a bit mask, and an operator gives each bit a meaning: bit 0 "long haul", bit 1
"leased from a third party", bit 2 "encrypted". It's like putting colored tape on cables.

**How it's carried.** The router at each end of a link advertises the mask in its own
link-state packet, as part of that link's entry (RFC 7308 for the extended form). RFC 9350 §12
asks for these attributes inside an ASLA sub-TLV (RFC 8919) with the Flex-Algo bit set. That way
a mask meant for Flex-Algo can't be confused with one meant for older TE tools.

**Predict.** After Task 1, which routers' link-state packets will change? Will any label move?

Once you have your answer, step through what Task 1 sends.

```show
title: r2 and r3 announce the tape on their link
text: Step through the two ends of r2–r3 advertising bit 0. After Task 1, use Live to catch r2's new link-state packet on r1–r2.
live: {link: "r1:eth1", filter: "isis", match: "LSP", label: "LSP", color: "#1c7ed6"}
simulate:
  - caption: r2 sets bit 0 (HIGH-DELAY) on eth2 and re-originates its LSP. Only its entry for the link to r3 changes, now carrying admin group mask 0x00000001. The LSP floods out through r1 to r4 and r6.
    send:
      - {path: [r2, r1, r4, r6], label: "r2–r3: admin group 0x1", color: "#1c7ed6", pdu: {proto: IS-IS L1 LSP, LSP ID: r2.00-00, IS Reach: r3 (eth2), Admin group: "0x00000001", ASLA: "Flex-Algo bit set"}, new: [Admin group], tag: [IS Reach, Admin group]}
  - caption: r3 does the same for its end, eth1, and floods it toward r5. Nobody else changes, and no label moves yet; only an algorithm that uses the bit will care.
    send:
      - {path: [r3, r5], label: "r3–r2: admin group 0x1", color: "#1c7ed6", pdu: {proto: IS-IS L1 LSP, LSP ID: r3.00-00, IS Reach: r2 (eth1), Admin group: "0x00000001", ASLA: "Flex-Algo bit set"}, new: [Admin group], tag: [IS Reach, Admin group]}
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

Do the same on r3, on `eth1` (its link to r2). Then read r2's link to r3 from r1. If the
`Ext Admin Group` lines are not there yet, wait and look again. FRR rebuilds a router's LSP at most
once per `lsp-gen-interval` (30 seconds by default), so the new attribute can take half a minute to
reach r1. When we measured it, r1 saw each router's admin group 1 to 33 seconds after that router's
configuration, in three runs. The lab's checks wait that long for you, so **Check** passes even if
you click it straight away.

```on:r1
show isis database detail r2.00-00
```

```text
  Extended Reachability: 0000.0000.0003.00 (Metric: 10)
    Ext Admin Group: 0x00000001
      Bit positions: 0
    Local Interface IP Address(es): 10.0.3.0
    Remote Interface IP Address(es): 10.0.3.1
    Maximum Bandwidth: 1.25e+06 (Bytes/sec)
    ...
    Adjacency-SID: 15000, Weight: 0, Flags: F:0 B:0, V:1, L:1, S:0, P:0
    Application Specific Link Attributes:
      L flag: 0, SA-Length: 1, UDA-Length: 1
      Standard Applications: 0x10 Flex-Algo
      User Defined Applications: 0x10
      Ext Admin Group: 0x00000001
        Bit positions: 0
```

### What happened

Only r2 and r3 changed their link-state packets, because a link's attributes belong to the routers
at its ends. In `show isis database detail r2.00-00`, the bit mask (`0x00000001`, bit `0`) appears
twice. Once is in the legacy `Ext Admin Group` sub-TLV. The other is inside `Application Specific
Link Attributes`, where:

- **`L flag: 0`** means the attributes are carried inline;
- **`SA-Length: 1`** and **`UDA-Length: 1`** give the 1-byte mask lengths;
- **`Standard Applications: 0x10 Flex-Algo`** scopes the attribute to Flex-Algo.

FRR 10.4 also fills the 1-byte user-defined mask with the same value (`User Defined Applications:
0x10`). RFC 8919 §4.1 keeps that mask for non-standard, user-defined applications, so no standard
gives it a meaning. The Adjacency-SID number (`15000` or `15001`) depends on the order r2 set up
its adjacencies.

No label moved: a mask on its own is just a label on a cable. Nothing reads it until a definition
asks for it. (FRR needs `mpls-te on` under `router isis` to
advertise link attributes at all; the starting configs already have it.)

<details class="deeper"><summary>Going deeper: the affinity on the wire, legacy and ASLA, byte by byte</summary>

The same bit can travel in three different containers, and a router reading the LSDB has to know
which one each application should trust. All three sit inside r2's entry for its link to r3, in
Extended IS Reachability TLV 22.

| Sub-TLV | Defined in | Size | What it holds |
|---|---|---|---|
| Administrative Group, type 3 | RFC 5305 §3.1 | 4 bytes | 32 colors, bit 0 = least significant bit |
| Extended Admin Group, type 14 | RFC 7308 §2.1 | any multiple of 4 bytes | the same 32 colors first, then bit 32 onward |
| Application-Specific Link Attributes (ASLA), type 16 | RFC 8919 §4.2 | variable | an application bit mask, then sub-sub-TLVs in the legacy formats |

RFC 7308 §2.2 numbers bits from the least significant bit, so bit 0 is `0x00000001`, which is what
`Bit positions: 0` shows. Its first 32 bits must match any legacy Administrative Group sent for the
same link (§2.3.1).

r2's ASLA sub-TLV for the link to r3, as the output above describes it, is 12 bytes:

```text
10 0A          type 16 (ASLA), length 10
01             L flag 0, SABM length 1 byte
01             reserved bit 0, UDABM length 1 byte
10             SABM: R=0 S=0 F=0 X=1  (bit 3 from the left = Flex-Algo)
10             UDABM: FRR 10.4 sets the same bit here (User Defined Applications: 0x10)
0E 04 00 00 00 01   sub-sub-TLV 14 (Ext Admin Group), length 4, bit 0 set
```

With the L flag set, the sub-TLV would carry only the masks and no values, and RFC 8919 §4.2 says
any values present must be ignored: the applications named must read the legacy sub-TLVs 3 and 14
instead. RFC 9350 §12 requires a Flex-Algo receiver to accept both the Administrative Group and the
Extended Admin Group encodings, inside ASLA or, with the L flag, legacy.

**Why a separate container at all?** Before RFC 8919, one Administrative Group value per link
served RSVP-TE, SR Policy and LFA together. An operator who colored a link to steer RSVP-TE tunnels
also changed every other application that read the same bits. ASLA lets the same link say "bit 0 for
Flex-Algo, bit 5 for RSVP-TE", and RFC 8919 §4.2 says that when two ASLA sub-TLVs give one
application two values for the same attribute, the first one in the lowest-numbered LSP wins.

</details>

Step through Task 1: two routers change one link's entry, and nothing else moves.

```show
title: Colored tape on the r2–r3 link
text: Step through r2 and r3 advertising bit 0 on their shared link.
simplifies: Flooding is drawn on two links. The mask appears in the ASLA sub-TLV with the Flex-Algo application bit.
tables:
  "r1's LSDB: link r2–r3":
    columns: [advertised by, admin group, ASLA application]
    rows:
      - [r2, none, "-"]
      - [r3, none, "-"]
simulate:
  - caption: r2 sets bit 0 on eth2 and re-originates its LSP; the link entry for r3 now carries mask 0x00000001.
    ports: {r2:eth2: {text: bit 0, tone: warn}}
    send: [{from: r2, to: r1, label: "LSP r2: link r3 bit 0", color: "#1c7ed6"}]
    tables: {"r1's LSDB: link r2–r3": {set: [[r2, "0x00000001", "0x10 Flex-Algo"]]}}
  - caption: r3 does the same for its end, eth1. A link's attributes belong to the routers at its ends, so no one else changes.
    ports: {r3:eth1: {text: bit 0, tone: warn}}
    send: [{from: r3, to: r5, label: "LSP r3: link r2 bit 0", color: "#1c7ed6"}]
    tables: {"r1's LSDB: link r2–r3": {set: [[r3, "0x00000001", "0x10 Flex-Algo"]]}}
  - caption: No label moves. Nothing reads the mask until a definition asks for it.
```

```quiz
question: "After Task 1, why did only r2's and r3's link-state packets change?"
choices:
  - text: "An affinity is a link attribute, and each end of a link advertises its own attributes"
    correct: true
    why: "r2 describes its link to r3 in r2's LSP; r3 describes its link to r2 in r3's. No other router's links changed."
  - text: "Because only r2 and r3 take part in algorithm 128"
    why: "All six routers take part; participation has nothing to do with who advertises a link mask."
  - text: "Because r1 floods the change only to r2 and r3"
    why: "r1 made no change in Task 1, and LSPs flood to every router anyway."
```

```quiz
question: "Why carry the mask inside an ASLA sub-TLV with the Flex-Algo application bit?"
choices:
  - text: "So a mask meant for Flex-Algo can't be confused with one meant for older TE tools like RSVP-TE"
    correct: true
    why: "ASLA scopes attributes per application; the same link can carry different masks for different uses."
  - text: "Because the old admin group field can't hold bit 0"
    why: "The legacy field can hold bit 0; the point is separating applications."
  - text: "To encrypt the mask"
    why: "ASLA doesn't encrypt anything; it labels which application an attribute is for."
```

## Part 2 — A rule that prunes links

**How a constraint works** (RFC 9350 §13). Before running SPF for an algorithm, each router copies the map and deletes links that break the rule, in a fixed order:
exclude groups, excluded SRLGs, include-any, include-all, then links that lack the definition's
metric. It also deletes routers that don't take part.
Then it runs ordinary SPF on what's left. So `exclude-any HIGH-DELAY` means: drop any link with
bit 0 set, then find the cheapest path by IGP metric.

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
packet labeled 16105, given that r2's direct path to r5 crosses the long-haul link?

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

r1 changed its FAD and flooded it. Every router re-ran the election, then the algorithm 128 SPF on
a map without `r2–r3`. Each row of `show isis topology algorithm 128` gives, in order:

- the destination vertex (`r5`, `r3`) and its type (`TE-IS`);
- the cumulative algorithm-128 metric (`60` to `r5`, `70` to `r3`);
- the next-hop router (`r4`) and outgoing interface (`eth2`);
- the parent on the SPF tree (`r6(4)`, `r5(4)`). The number in brackets is FRR's vertex type
  code, and 4 means an ordinary router, not a pseudonode.

On r2, `16005` still goes straight to `r3` (`10.0.3.1`). But `16105` goes *back* to `r1`
(`10.0.1.0`): for algorithm 128 the long-haul link doesn't exist. One network, one database, two
path sets, chosen by the label.

<details class="deeper"><summary>Going deeper: r1's definition on the wire, and three ways an affinity goes wrong</summary>

The rule itself is small. r1 floods it in its Router Capability TLV 242 as a Flexible Algorithm
Definition (FAD) sub-TLV, type 26 (RFC 9350 §5.1). With priority 200, the default IGP metric and
plain SPF, it is 12 bytes:

```text
1A 0A          sub-TLV 26 (FAD), length 10
80             Flex-Algorithm 128
00             Metric-Type 0: IGP metric (1 = min unidirectional delay, 2 = TE metric)
00             Calc-Type 0: SPF
C8             Priority 200
01 04 00 00 00 01   sub-sub-TLV 1 (Exclude Admin Group), length 4, bit 0
```

The other rule types are sub-sub-TLVs 2 (Include-Any), 3 (Include-All), 4 (Flags) and 5 (Exclude
SRLG), from RFC 9350 §6.2–§6.5. Each of types 1–4 may appear only once in a FAD, or the FAD is ignored (§6.1–§6.4); Exclude SRLG has its own rules (§6.5). The FAD carries bits,
never names: `HIGH-DELAY` exists only in each router's configuration.

**Mistake 1: different names for the same bit, or the same name for different bits.** The
`affinity-map` is local. If r2 maps `HIGH-DELAY` to bit 0 but r1 maps it to bit 1, r1's FAD
excludes bit 1, no link carries bit 1, and algorithm 128 quietly keeps using `r2–r3`. Compare
`Bit positions` in `show isis database detail r2.00-00` with the bit in the winning FAD from
`show isis flex-algo 128`, never the names.

**Mistake 2: tagging only one end.** Each end advertises its own half of a link, and SPF prunes
the direction whose advertisement carries the color. RFC 9350 §13 adds no per-algorithm two-way
check: it reuses the ordinary one. So if only r2 tags `eth2`, algorithm 128 never sends traffic
r2 → r3 but may still send it r3 → r2, and paths become asymmetric. Read both routers' LSPs.

**Mistake 3: an include rule with no tagged links.** `include-any` prunes every link that has
none of its colors. Add one to a FAD before anyone tags links and algorithm 128 loses every
path at once. A forgotten tag makes an exclude rule fail open (nothing is pruned, and traffic
uses the link you meant to avoid) and an include rule fail closed (everything is pruned).

</details>

Step through Task 2 and the two path sets it creates, including r2's surprising choice.

```show
title: exclude-any HIGH-DELAY prunes r2–r3 from algorithm 128
text: Step through r1's new definition flooding, the pruned tree, and a packet arriving at r2 with each label.
simplifies: Flooding and SPF are shown in one step. Only r5's labels are followed.
start:
  ports:
    r2:eth2: {text: bit 0, tone: warn}
    r3:eth1: {text: bit 0, tone: warn}
tables:
  "Next hop for r5":
    columns: [router, "16005 (algo 0)", "16105 (algo 128)"]
    rows:
      - [r1, "eth1 (r2)", "eth1 (r2)"]
      - [r2, "eth2 (r3)", "eth2 (r3)"]
simulate:
  - caption: r1 adds exclude-any HIGH-DELAY to its FAD and floods it. Every router re-runs the election and gets the same new rule.
    send:
      - {from: r1, to: r2, label: "LSP r1: FAD exclude bit 0", color: "#1c7ed6"}
      - {from: r1, to: r4, label: "LSP r1: FAD exclude bit 0", color: "#1c7ed6"}
  - caption: Each router copies its LSDB for algorithm 128 and deletes every link with bit 0. Then plain SPF runs on what is left.
    links: {r2:eth2: blocked}
    tables: {"Next hop for r5": {set: [[r1, "eth1 (r2)", "eth2 (r4)"], [r2, "eth2 (r3)", "eth1 (r1)"]]}}
  - caption: At r1, 16105 now leaves eth2 and goes south. 16005 still goes north.
    send:
      - {path: [r1, r4, r6, r5], label: "16105", color: "#2b8a3e"}
      - {path: [r1, r2, r3, r5], label: "16005", color: "#e8590c"}
  - caption: A packet arriving at r2 with 16105 goes back out eth1 to r1 and then south. For algorithm 128 the long haul doesn't exist, even though it's r2's direct link.
    send: [{path: [r2, r1, r4, r6, r5], label: "16105", color: "#2b8a3e"}]
```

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

Step through the higher-priority definition from r4 taking over.

```show
title: A priority-250 FAD from r4 rewrites every tree
text: Step through r4 advertising a FAD with no constraint and what happens to 16105 on r1.
simplifies: Flooding is shown in one step. r1's configuration doesn't change at all.
start:
  links: {r2:eth2: blocked}
tables:
  "Election for algorithm 128":
    columns: [source, priority, constraint, winner]
    rows:
      - [r1, "200", exclude HIGH-DELAY, "yes"]
simulate:
  - caption: r4 advertises a FAD for 128 with priority 250 and no constraint.
    send:
      - {from: r4, to: r1, label: "LSP r4: FAD 128 p250", color: "#c92a2a"}
      - {from: r4, to: r6, label: "LSP r4: FAD 128 p250", color: "#c92a2a"}
    tables: {"Election for algorithm 128": {set: [[r4, "250", none, "yes"], [r1, "200", exclude HIGH-DELAY, "no"]]}}
  - caption: 250 beats 200 on every router, so the constraint disappears area-wide. r2–r3 is back in the algorithm 128 graph and 16105 goes north again.
    links: {r2:eth2: up}
    send: [{path: [r1, r2, r3, r5], label: "16105", color: "#2b8a3e"}]
```

The same election as the routers print it:

```show
title: "Two FADs for algorithm 128, one winner"
text: Step through show isis flex-algo 128 on r1 before and after r4 advertises its definition.
simplifies: "Fields trimmed to what the election uses; from show isis flex-algo 128, show isis database detail and show mpls table 16105 on r1."
scene:
  type: table
  from: "srmpls-flex-algo-constraints, FRR 10.4.1 on r1 and r4 after Task 2, then r4 at priority 250"
tables:
  "definitions (FADs) r1 heard for 128":
    columns: [source, priority, exclude-any, elected]
    rows:
      - ["0000.0000.0001 (r1)", "200", "0x00000001 (bit 0)", "yes"]
  "r1: show mpls table 16105":
    columns: [label, via, interface]
    rows:
      - ["16105", "10.0.2.1", "eth2 (south)"]
simulate:
  - caption: "After Task 2, r1's definition (Flex-Algo Definition, FAD) is the only one. Every router runs it: 'leave out links with bit 0' (exclude-any) removes r2–r3, so r1 sends 16105 south, via 10.0.2.1 on eth2."
    mark: {"definitions (FADs) r1 heard for 128": {"0000.0000.0001 (r1)": ok}}
  - caption: "r4 adds advertise-definition with priority 250. Its LSP now carries a second definition for 128, which leaves nothing out."
    tables: {"definitions (FADs) r1 heard for 128": {set: [["0000.0000.0004 (r4)", "250", "not-set", "?"]]}}
  - caption: "The higher priority wins: 250 beats 200. r1 prints Source 0000.0000.0004, Priority 250, Exclude-any not-set. Nothing on r1 changed, yet its own definition lost."
    tables: {"definitions (FADs) r1 heard for 128": {set: [["0000.0000.0004 (r4)", "250", "not-set", "yes"], ["0000.0000.0001 (r1)", "200", "0x00000001 (bit 0)", "no"]]}}
    mark: {"definitions (FADs) r1 heard for 128": {"0000.0000.0004 (r4)": ok, "0000.0000.0001 (r1)": muted}}
  - caption: "With nothing left out, r2–r3 is back in the algorithm 128 graph, and r1's 16105 now goes north, via 10.0.1.1 on eth1."
    tables: {"r1: show mpls table 16105": {set: [["16105", "10.0.1.1", "eth1 (north)"]]}}
    mark: {"r1: show mpls table 16105": {"16105": {via: warn, interface: warn}}}
```

**What if the rule asks for delay?** On r1, set `metric-type delay` under `flex-algo 128`, wait up to
about a minute (FRR rebuilds a router's link-state packet at most every 30 seconds by default), and run `show isis flex-algo 128`: **Local state: disabled (unsupported
definition)**, and the 161xx labels are gone from `show mpls table`. FRR 10.4 advertises a delay
definition but can't compute one. RFC 9350 §5.3 says a router that can't support the winning
definition must stop taking part. Put it back with `no metric-type delay`.
(In FRR 10.4, `metric-type igp` leaves the delay definition in place.)

```quiz
question: "After Task 2, a packet with 16105 arrives at r2. Which way does r2 send it, and why?"
choices:
  - text: "Back out eth1 to r1, then south: r2–r3 was pruned from algorithm 128's map"
    correct: true
    why: "Every router deletes links with bit 0 before its algorithm 128 SPF, so for r2 the shortest algorithm 128 path to r5 runs via r1."
  - text: "Straight to r3, because that's r2's shortest path"
    why: "That's algorithm 0, the path for 16005. 16105 follows the pruned tree."
  - text: "r2 drops it, because its direct link is excluded"
    why: "The packet still has a valid algorithm 128 path, via r1 and the south plane."
```

```quiz
question: "You changed the FAD only on r1. Why did every router's algorithm 128 tree change?"
choices:
  - text: "r1's FAD is the elected definition, and every participant computes with the winner"
    correct: true
    why: "The definition floods in r1's LSP; each router re-runs the election, finds r1's new rule and recomputes."
  - text: "Because r1 pushed new labels to every router"
    why: "Nothing is pushed; each router reads the FAD from its own LSDB."
  - text: "Because the affinity on r2–r3 changed"
    why: "The affinity was set in Task 1 and changed nothing then; the rule in the FAD is what reads it."
```

```quiz
question: "On r1, `metric-type delay` makes FRR show Local state disabled and the 161xx labels vanish. Why?"
choices:
  - text: "FRR 10.4 can't compute a delay definition, and a router that can't support the winning FAD must stop taking part"
    correct: true
    why: "RFC 9350 §5.3 forbids computing with a different rule than the elected one, so the router withdraws from algorithm 128."
  - text: "Because no link has a delay value configured"
    why: "The lab's note is about FRR not supporting the metric type at all, not about missing values."
  - text: "Because delay definitions need priority 255"
    why: "Priority only decides which definition wins, not whether it can be computed."
```

## Implementation notes

<details class="deeper"><summary>Going deeper: FRR, delay and the RFC</summary>

- With `metric-type delay`, FRR stops installing algorithm 128 routes. RFC 9350 §5.3 also asks it to
  stop announcing participation. The FRR 10.4.1 source does that: it rebuilds the router's link-state
  packet without 128 in the SR-Algorithm sub-TLV (read in the source, not run here). The rebuilt packet
  can take a while to appear, as in Task 1, so an early look may still show 128.
- FRR's path computation reads a link's colors through the ASLA sub-TLV that has the Flex-Algo bit set.
  In the 10.4.1 source, a link with only the older sub-TLVs counts as having no color at all, so an
  exclude rule would not remove it.
- FRR's `isis_flex_algo_supported()` accepts only the IGP metric, SPF, no flags and no Shared Risk Link Group (SRLG)
  exclusion. Affinities work, which is why this series uses one to avoid the slow link.
- Nokia SR Linux can run a delay definition on measured or configured link delay, so its
  algorithm would find the low-delay path without anyone tagging links.

</details>

## Summary

- A constraint says never, where a high metric only says rather not. The cost is that an algorithm can lose its last path to a destination.
- An administrative group is a bit mask on a link. Only the bit travels; its name is local to each router.
- The two routers at the ends of a link advertise its mask, marked for Flex-Algo use.
- Each participant copies the map, prunes routers and links that break the rule, then runs SPF on what is left.
- Only the elected definition counts, so one change on r1 moved every router's algorithm 128 tree.
- A router that can't compute the winning definition must stop taking part, not guess.
- You tagged r2–r3 and excluded it. 16105 now goes south while 16005 still goes north.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Administrative group (affinity, color) | A bit mask on a link; the operator gives each bit a meaning | Part 1 |
| Affinity map | The local table that ties a color's name to a bit position | Part 1 |
| Extended Admin Group | The longer form of the mask, for more than 32 colors | Part 1 |
| Application-Specific Link Attributes (ASLA) | A container that says which application a link attribute is meant for | Concepts for this lab; Part 1 |
| Exclude rule | Prunes every link that carries any of the named colors | Part 2 |
| Include-any rule | Prunes every link that carries none of the named colors | Concepts for this lab |
| Include-all rule | Prunes every link that lacks any one of the named colors | Concepts for this lab |
| Shared Risk Link Group (SRLG) | A set of links that share something whose failure may affect them all | Concepts for this lab |
| Pruning | Deleting links and non-participants from an algorithm's copy of the map before SPF runs | Part 2 |
| Partitioning | An algorithm's rule leaving part of the area without a path, although plain IS-IS still has one | Concepts for this lab |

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
   changes, for example when a fiber cut moves a circuit onto a longer route?
2. If r4–r6 failed, algorithm 128 would have no path to r5. Should traffic that asked for low delay
   wait, take the slow path, or be dropped? (The next lab tries it.)

## Reference

- [RFC 9843 §1](https://www.rfc-editor.org/rfc/rfc9843.html#section-1): when to use a strict constraint and when a high metric (Concepts)
- [RFC 9350 §13.1](https://www.rfc-editor.org/rfc/rfc9350.html#section-13.1): an algorithm can partition an area, and the advice to plan redundancy (Concepts)
- [RFC 2702 §6.2](https://www.rfc-editor.org/rfc/rfc2702.html#section-6.2): Requirements for Traffic Engineering Over MPLS, September 1999; resource class attributes, or "colors" (Introduction)
- [RFC 4202 §2.3](https://www.rfc-editor.org/rfc/rfc4202.html#section-2.3): what a Shared Risk Link Group is (Concepts)
- [RFC 7308 §1](https://www.rfc-editor.org/rfc/rfc7308.html#section-1): why 32 administrative groups were too few (Concepts)
- [RFC 9479 §1](https://www.rfc-editor.org/rfc/rfc9479.html#section-1): IS-IS Application-Specific Link Attributes, October 2023, which obsoletes RFC 8919; the problem with shared link attributes (Concepts)
- FRR 10.4.1 source, read but not run for these points: [isisd/isis_lsp.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_lsp.c) (which algorithms a router announces), [isisd/isis_flex_algo.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/isisd/isis_flex_algo.c) (where it reads a link's colors, and which definitions it supports) (Implementation notes)
- [RFC 9350 §6.1, §13](https://www.rfc-editor.org/rfc/rfc9350.html#section-13): exclude admin group and the pruning order before SPF (Part 2)
- [RFC 9350 §12](https://www.rfc-editor.org/rfc/rfc9350.html#section-12): which link attributes Flex-Algo uses, and ASLA (Part 1)
- [RFC 9350 §5.3](https://www.rfc-editor.org/rfc/rfc9350.html#section-5.3): election, and stopping when the winning FAD is unsupported (what ifs)
- [RFC 8919 §4](https://www.rfc-editor.org/rfc/rfc8919.html#section-4): the ASLA sub-TLV and its application bits (Part 1)
- [RFC 7308 §2](https://www.rfc-editor.org/rfc/rfc7308.html#section-2): Extended Administrative Groups, sub-TLV 14 and bit numbering (Part 1)
- [RFC 5305 §3.1](https://www.rfc-editor.org/rfc/rfc5305.html#section-3.1): the legacy 32-bit Administrative Group sub-TLV (Part 1)
- [RFC 9350 §5.1, §6](https://www.rfc-editor.org/rfc/rfc9350.html#section-5.1): the FAD sub-TLV and its rule sub-sub-TLVs (Part 2)
- [FRR isisd documentation, Flex-Algo](https://docs.frrouting.org/en/latest/isisd.html): `affinity-map`, `affinity exclude-any`, `isis` link-params and the metric-type limit
- [Cisco: Understand and troubleshoot Flexible Algorithm](https://www.cisco.com/c/en/us/support/docs/ip/integrated-intermediate-system-to-intermediate-system-is-is/224805-understand-and-troubleshoot-flexible.html): IOS-XR commands in the vendor tabs
- [FRR isisd/isis_spf.c and isis_spf_private.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_spf.c): the parent column prints `name(vertex type)`, and type 4 is `VTYPE_NONPSEUDO_TE_IS` (Part 2)
- [RFC 8919 §4.1, §4.2](https://www.rfc-editor.org/rfc/rfc8919.html#section-4.2): bit-mask layout, the L flag, and conflicting values (Going deeper)
- [FRR isisd source, isis_constants.h and isis_lsp.c](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_constants.h): `DEFAULT_MIN_LSP_GEN_INTERVAL 30`, and `_lsp_regenerate_schedule()` waiting out that interval since the last generation
- Live output from this lab (FRR 10.4.1, Dec 11 2026): checks polled every 1-2 s after Task 1's configuration in three runs (r2's and r3's admin group on r1 after 1 to 33 s)
