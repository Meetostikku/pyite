# Programming a uDT6 decapsulation micro-SID on r5

## Introduction

**Where the series stands.** Segment Routing over IPv6 (SRv6) writes a packet's path as Internet
Protocol version 6 (IPv6) addresses called Segment Identifiers (SIDs); `srv6-primer` tells its full
story, and `srv6-reading-usid-compression` the story of micro-SIDs (uSIDs), many short instructions
packed into one address. In `srv6-usid-f3216-locator` every router got its micro-SID locator and
learned to shift its own instruction out of the address.

**The problem this lab solves.** Everything so far moves a wrapped packet from router to router. Somebody has to unwrap it. That somebody also has to know *where the inner packet belongs*. An edge router may serve many customers, and two of them may use the same addresses. The router can't work out the right table from the inner packet alone.

**Where it came from.** The answer is older than SRv6: networks built on Multiprotocol Label
Switching (MPLS) put a label for the customer's table at the bottom of the stack.
"Why the path needs a last instruction of its own" below shows how a decapsulation SID takes over
that job.

**Where this lab fits.** This is the second of three labs in the `srv6-usid` series. It programs the
decapsulation micro-SID, `uDT6`, on the exit router `r5`. `srv6-usid-shift-and-forward` then sends
traffic through the whole path and measures what it saves.

## Before you start

- `srv6-usid-f3216-locator`: Format 32-bit Block / 16-bit uSID (F3216) locators with the NEXT Compressed SID (NEXT-C-SID) flavor, and `/48` `uN` shift-and-forward routes on `r1`–`r5` (each router shifts its own uSID out of the address and forwards again).
- From the same lab: a carrier is one IPv6 address that holds the shared block and up to six uSIDs, and the active uSID is the one right after the block.

## Scenario

All five routers (`r1`–`r5`) now advertise F3216 micro-Segment Identifier (uSID) locators in Intermediate System to Intermediate System (IS-IS). Each has a `/48` `uN` shift-and-forward route programmed in Linux. A packet sent to `fc00:0:2:3:5:fe06::` reaches `r5` with its destination already shifted to `fc00:0:5:fe06::`. In this lab you program a more-specific `/64` **`uDT6`** decapsulation Segment Identifier (SID) on `r5`. With it, `r5` ends the tunnel and delivers the inner packet to `h2`.

| Node | Role | `/48` `uN` route | `/64` `uDT6` route |
|------|------|------------------|--------------------|
| `r2`, `r3` | North transit | `fc00:0:2::/48`, `fc00:0:3::/48` | — |
| `r5` | East edge (egress) | `fc00:0:5::/48` (`uN` shift) | `fc00:0:5:fe06::/64` (`uDT6` decap) |
| `h2` | Site B host | — | `2001:db8:2::10/64` behind `r5 eth3` |

## Concepts for this lab

The previous lab deployed the uSID locators and the `/48` `uN` routes. This lab adds the egress `/64` `uDT6` decapsulation function on `r5`. It shows how longest-prefix match picks between the two routes, and how Global and Local ID Blocks prevent collisions (the section on the choice of fe06 explains them). For the full compression walkthrough, see `srv6-reading-usid-compression`.

### Why the path needs a last instruction of its own

MPLS networks solve the problem in the Introduction, finding the right customer table, with a second label at the bottom of the stack, which stands for one customer's table. A decapsulation SID does the same job. Request for Comments (RFC) 8986 describes the kind you'll program here, which decapsulates and then looks in one IPv6 table, as the equivalent of that per-customer label. It says the SID may also point at the main table, where it's plain tunnel removal with no customer attached ([RFC 8986 §4.6](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.6)). That simpler form is what this lab uses.

The gain is that one 16-bit number in the destination address says both "stop here" and "look in this table". The cost is that the number must be agreed on in advance: h1 can only write a value that r5 has really configured. In this lab you do that agreement by hand. In a larger network a routing protocol can carry the SID from the egress router to the others.

### How `/64` `uDT6` beats `/48` `uN` by longest-prefix match

After `r2` and `r3` each shift the carrier left by 16 bits, the packet arrives at `r5` with Internet Protocol version 6 (IPv6) destination **`fc00:0:5:fe06::`**. After Task 1, two overlapping Segment Routing over IPv6 (SRv6) routes on `r5` match that address:

| Route | Prefix | What it does |
|---|---|---|
| `uN` | `fc00:0:5::/48` | shifts left 16 bits and forwards again |
| **`uDT6`** | **`fc00:0:5:fe06::/64`** | removes the outer IPv6 header, then looks up the inner IPv6 destination in table `254` of `r5`'s `default` Virtual Routing and Forwarding (VRF) instance |

Here is the destination address that reaches `r5`, cut at the F3216 boundaries. The `/48` route
covers the first two fields; the `/64` route covers the first three, so it is the longer match:

```figure
type: header
title: "Outer IPv6 destination fc00:0:5:fe06:: as it reaches r5"
note: "F3216 layout (32-bit block, 16-bit uSIDs) from RFC 9800 §4 and §5."
fields:
  - {name: Locator Block, bits: 32, value: "fc00:0000", about: "the uSID block, never shifted"}
  - {name: Active uSID, bits: 16, value: "0005", about: "r5's node uSID: matched by fc00:0:5::/48"}
  - {name: Next uSID, bits: 16, value: "fe06", highlight: true, about: "r5's local decapsulation function: with the active uSID, matched by fc00:0:5:fe06::/64"}
  - {name: Rest of the carrier, bits: 64, value: "0", about: "all zeros: no further uSIDs"}
```

The carrier got this way one hop at a time. `h1`, the headend, writes all the uSIDs into one
destination address (how, with `encap.red`, is the next step, `srv6-usid-shift-and-forward`).
`r1` simply forwards it by longest-prefix match on `fc00:0:2::/48`, and each uSID router on the
way consumes its own uSID by shifting the rest left 16 bits:

```figure
type: stack
title: h1's packet to h2, hop by hop along the north path
note: "Shift-and-forward from RFC 9800 §4.1.1; decapsulation from RFC 8986 §4.6. No SRH: one carrier fits in the destination address."
layers:
  - {name: Ethernet, bytes: 14}
  - {name: Outer IPv6, bytes: 40}
  - {name: Inner IPv6, bytes: 40, about: "h1's own packet, untouched until r5"}
hops:
  - {at: "h1 → r1", values: {Outer IPv6: "dst fc00:0:2:3:5:fe06::", Inner IPv6: "dst 2001:db8:2::10"}}
  - {at: "r1 → r2", values: {Outer IPv6: "dst fc00:0:2:3:5:fe06::", Inner IPv6: "dst 2001:db8:2::10"}}
  - {at: "r2 → r3", values: {Outer IPv6: "dst fc00:0:3:5:fe06::", Inner IPv6: "dst 2001:db8:2::10"}}
  - {at: "r3 → r5", values: {Outer IPv6: "dst fc00:0:5:fe06::", Inner IPv6: "dst 2001:db8:2::10"}}
  - {at: "r5 → h2", values: {Inner IPv6: "dst 2001:db8:2::10"}, drop: [Outer IPv6]}
```

By ordinary IPv6 Longest-Prefix Match (LPM), `/64` beats `/48` automatically. No special flag in the packet is needed. So instead of shifting `fe06` into the active slot, `r5` runs `End.DT6`, Endpoint with Decapsulation and Specific IPv6 Table Lookup (RFC 8986 §4.6):

1. If a Segment Routing Header (SRH) is present, `Segments Left` must be 0 (there is none here).
2. The header after the outer IPv6 header must be IPv6 (`Next Header` 41); anything else is dropped.
3. `r5` removes the 40-byte outer IPv6 header.
4. It looks up the inner destination `2001:db8:2::10` in table `254` (`main`, the table of the default VRF). It forwards the packet out `eth3` to `h2`, decrementing the inner Hop Limit as any router does.

**`uDT6` and `End.DT6` are the same job.** `uDT6` is FRRouting (FRR)'s name for `End.DT6` on a uSID locator. FRR advertises it with a different behavior code, 62 instead of 18 (`SRV6_ENDPOINT_BEHAVIOR_END_DT6_USID` in `lib/srv6.h`). The number isn't FRR's invention. It's in the public registry kept by the Internet Assigned Numbers Authority (IANA), but against the uSID Internet-Draft, not RFC 9800 ([IANA registry](https://www.iana.org/assignments/segment-routing/segment-routing.xhtml)).

Border Gateway Protocol (BGP) puts that code in the Prefix-SID attribute when it exports a VRF from a uSID locator (`bgpd/bgp_mplsvpn.c`). In the kernel it is a plain `seg6local action End.DT6`.

Why is no new "compressed" decapsulation needed? RFC 9800 §4 explains: a decapsulation SID is always the last one in the list, so it can simply be the last uSID in a carrier. By the time r5 sees it, there's nothing left to shift.

The other flavor, REPLACE Compressed SID (REPLACE-C-SID), does define its own versions of these behaviors, and the RFC notes that these versions differ from RFC 8986's by an Argument in the SID structure, which the router ignores ([RFC 9800 §4.2.7](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.2.7)).

**Why a `/64` and not a `/128`.** It's the same idea as the combined **Global + Local** entry that RFC 9800 §5.3 describes for NEXT-C-SID SIDs. One route matches a global uSID (`0005`, "go to `r5`") followed by a local one (`fe06`, "then decapsulate"), so `r5` needs a single lookup. Its length is block + node + function: 32 + 16 + 16 = 64.

RFC 9800 only says a router *may* install such an entry. It's a shortcut. The step-by-step way would be to shift first, then look up the function on its own. The RFC's reason is a single longest-prefix lookup. The lesson's own reasoning adds a safety benefit you'll see below: the function never has to be a destination in its own right.

Step through the carrier's last hop and the decapsulation on r5.

```show
title: r5 picks /64 uDT6 over /48 uN
text: "Step through fc00:0:5:fe06:: arriving on r5 eth1 and leaving as h2's plain packet on eth3."
tables:
  "r5 IPv6 FIB (matching routes)":
    columns: [prefix, action]
    rows:
      - ["fc00:0:5::/48", "End next-csid (shift)"]
      - ["fc00:0:5:fe06::/64", "End.DT6 table 254"]
simulate:
  - caption: r3 has already shifted the carrier, so the packet reaches r5 addressed to fc00:0:5:fe06::. Both of r5's routes match it.
    send:
      - path: [r3, r5]
        label: "fc00:0:5:fe06::"
        color: "#2b8a3e"
        pdu: {proto: IPv6 outer, Dst: "fc00:0:5:fe06::", Next Header: 41 (IPv6), Inner Dst: "2001:db8:2::10"}
        tag: [Dst]
  - caption: Longest-prefix match picks the /64. r5 checks Next Header 41, strips the 40-byte outer header and looks up 2001:db8:2::10 in table 254.
    ports: {r5:eth1: {text: "LPM /64 wins", tone: ok}}
  - caption: The inner packet egresses eth3 toward h2 with its original source and destination addresses.
    send:
      - path: [r5, h2]
        label: "2001:db8:2::10"
        color: "#1971c2"
        pdu: {proto: IPv6 inner, Src: "2001:db8:1::10", Dst: "2001:db8:2::10"}
        new: [Dst]
        tag: [Src, Dst]
```

The same choice as two rows of r5's kernel table:

```show
title: "Longest match on fc00:0:5:fe06:: in r5's FIB"
text: Step through the lookup for the carrier's destination against r5's own SRv6 routes.
simplifies: Two of r5's four fc00:0:5 routes; the two End.X routes are left out. Columns trimmed from ip -6 route.
scene:
  type: table
  from: "srv6-usid-udt6-decap, ip -6 route show on r5 after Task 1"
tables:
  "r5: ip -6 route (fc00:0:5)":
    columns: [prefix, seg6local action, device]
    rows:
      - ["fc00:0:5::/48", "End flavors next-csid", lo]
simulate:
  - caption: "Before Task 1, r5 has only its /48 node route (uN). fc00:0:5:fe06:: matches it, so r5 would shift the address and look up fc00:0:fe06::, which has no route."
    mark: {"r5: ip -6 route (fc00:0:5)": {"fc00:0:5::/48": warn}}
  - caption: "Task 1 adds the /64 decapsulate-and-look-up route (uDT6). 32 block + 16 node + 16 function bits: the length of the whole Global + Local entry."
    tables: {"r5: ip -6 route (fc00:0:5)": {set: [["fc00:0:5:fe06::/64", "End.DT6 table main", sr0]]}}
  - caption: "Both rows match the destination; the /64 is longer, so it wins. r5 decapsulates and looks up 2001:db8:2::10 in its main table."
    mark: {"r5: ip -6 route (fc00:0:5)": {"fc00:0:5:fe06::/64": ok, "fc00:0:5::/48": muted}}
```

### Reading `ip -6 route show` on `r5`

After Task 1, `ip -6 route show` on `r5` lists the overlapping prefixes side by side:

| Prefix | Action | `proto` |
|---|---|---|
| `fc00:0:5::/48` | `End flavors next-csid lblen 32 nflen 16` | `isis` |
| `fc00:0:5:fe06::/64` | `End.DT6 table main` (`main` is iproute2's name for table 254) | `196` |
| `fc00:0:5:e000::/64`, `fc00:0:5:e001::/64` | `End.X` with the `next-csid` flavor: the `uA` adjacency SIDs IS-IS allocated | `isis` |

The `proto` number records which program installed a route. FRR's Zebra marks routes from its static daemon with 196 (`RTPROT_ZSTATIC` in `zebra/rt_netlink.h`). `iproute2` prints a name only for numbers it knows, such as `isis` for 187.

Together, the two routes let `r5` act as a `uN` transit shifter for any other trailing uSID, while ending `fe06` locally into table `254`.

## Longest-prefix match: how /64 uDT6 beats /48 uN

**Predict.** What would happen if `r5` did **not** have the `/64` `uDT6` route installed and received a packet addressed to `fc00:0:5:fe06::`?

**Task 1.** On `r5`, configure the static `uDT6` micro-SID `fc00:0:5:fe06::/64` under `segment-routing srv6 static-sids` bound to `locator MAIN` and `vrf default`.

```on:r5
configure terminal
segment-routing
 srv6
  static-sids
   sid fc00:0:5:fe06::/64 locator MAIN behavior uDT6 vrf default
  exit
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    # IOS-XR allocates uDT6 dynamically per VRF from a uSID locator:
    router bgp 65000
     vrf default
      address-family ipv6 unicast
       segment-routing srv6 locator MAIN alloc mode per-vrf
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
```

Verify the `uDT6` SID in both FRR and the Linux kernel Forwarding Information Base (FIB) on `r5`:

```on:r5
show segment-routing srv6 sid
```

```bash on:r5
ip -6 route show | grep -E "fc00:0:5"
```

```text
fc00:0:5:e000::/64 nhid 31  encap seg6local action End.X nh6 fe80::... flavors next-csid lblen 32 nflen 16 dev eth2 proto isis metric 20 pref medium
fc00:0:5:e001::/64 nhid 32  encap seg6local action End.X nh6 fe80::... flavors next-csid lblen 32 nflen 16 dev eth1 proto isis metric 20 pref medium
fc00:0:5:fe06::/64 nhid 41  encap seg6local action End.DT6 table main dev sr0 proto 196 metric 20 pref medium
fc00:0:5::/48 nhid 30  encap seg6local action End flavors next-csid lblen 32 nflen 16 dev sr0 proto isis metric 20 pref medium
```

```mermaid
flowchart TD
  P["Packet arrives at r5<br/>dst = fc00:0:5:fe06::"] --> LPM{"Longest-prefix match<br/>in IPv6 FIB"}
  LPM -->|"/48 only (no uDT6)"| S["uN shift → fc00:0:fe06::<br/>No route → DROP"]
  LPM -->|"/64 beats /48"| D["uDT6 decap → lookup 2001:db8:2::10<br/>Forward out eth3 to h2"]
```

### What happened

Without the `/64` route, `r5` would have matched `fc00:0:5::/48` (`uN`). It would have shifted `fe06` into the node slot, giving the unroutable address `fc00:0:fe06::`. With no route for `fc00:0:fe06::/48`, it would have dropped the packet. Installing `fc00:0:5:fe06::/64` overrides the `/48` by LPM, and ends the uSID tunnel cleanly in `r5`'s `main` table (254).

This kind of mistake is easy to misjudge from the outside. The tunnel path is fine: a capture on r2 or r3 shows perfect shifting. The routing table on every other router is fine too, because they only know the block-plus-node prefix. Only r5 has the evidence, and what gives it away is an absence, the missing decapsulation line. When a carrier arrives at the egress router and nothing comes out, check that router's own SID list before you suspect the path.

Step through the answer to the Predict: the same packet on r5 with and without the `/64` route.

```show
title: Without the /64, r5 shifts and drops
text: "Step through fc00:0:5:fe06:: on r5 when only the /48 uN route exists."
tables:
  "r5 IPv6 FIB (matching routes)":
    columns: [prefix, action]
    rows:
      - ["fc00:0:5::/48", "End next-csid (shift)"]
simulate:
  - caption: Only the /48 matches, so r5 treats fe06 as the next node uSID and shifts it into the active slot.
    send: [{path: [r3, r5], label: "fc00:0:5:fe06::", color: "#e8590c", pdu: {proto: IPv6, Dst: "fc00:0:5:fe06::"}, tag: [Dst]}]
  - caption: "The new destination fc00:0:fe06:: matches no route, because fe06 is a Local ID, so the packet is dropped on r5."
    send: [{path: [r5, h2], label: "fc00:0:fe06::", color: "#e8590c", drop: "no route", pdu: {proto: IPv6, Dst: "fc00:0:fe06::"}, new: [Dst], tag: [Dst]}]
  - caption: After Task 1 the /64 uDT6 route is back and wins by longest-prefix match, so h2 gets the inner packet.
    tables: {"r5 IPv6 FIB (matching routes)": {set: [["fc00:0:5:fe06::/64", "End.DT6 table 254"]]}}
    send: [{path: [r5, h2], label: "2001:db8:2::10", color: "#1971c2"}]
```

### Why `fe06`: Global ID Block (GIB) versus Local ID Block (LIB)

Why must `fe06` never be a router's node ID in the same `fc00:0::/32` block? Suppose another router owned `fc00:0:fe06::/48` while `r5` used `fe06` as a local function. Then a missing `/64` route on `r5` would quietly send traffic to that remote router instead of dropping it. The same 16-bit value would then mean two different things inside one block.

Think of telephone numbers in an office. A direct number works from anywhere in the country, so it must be unique. An extension only means something once you've reached the right building, so every building can have its own extension 100. Node uSIDs are direct numbers and the decapsulation function is an extension.

RFC 9800 §5 lets a deployment split the 16-bit space in two:

- a **Global ID Block (GIB)**: values that mean the same node on every router;
- a **Local ID Block (LIB)**: values that mean something only on the router that owns them.

The reason to bother is scarcity. The global pool is shared by all routers under the block, and every number taken from it shortens the supply for everyone. The local pool can be used in full by each router. Services can be numerous on one router, so RFC 9800 recommends putting them in the local pool, along with links ([RFC 9800 §9.2](https://www.rfc-editor.org/rfc/rfc9800.html#section-9.2)).

The RFC leaves the boundaries to the implementation. FRR 10.4's `usid-f3216` format sets these defaults (`zebra/zebra_srv6.h`):

| Range | FRR name | Used for |
|---|---|---|
| `0x0001–0xDFFF` | GIB | domain-wide `uN` node IDs (`0001`–`0005` here) |
| `0xE000–0xFDFF` | LIB, dynamic part | SIDs daemons allocate on their own, such as BGP Virtual Private Network (VPN) `uDT4`/`uDT6` and IS-IS adjacency `uA` SIDs |
| `0xFE00–0xFEFF` | Explicit LIB | SIDs configured by value, such as `static-sids` |
| `0xFFF0–0xFFF7` | Wide LIB | functions wider than 16 bits |

Zebra refuses an explicitly configured uSID function that falls outside the explicit ranges (`zebra/zebra_srv6.c`). That is why this lab uses `fe06`. FRR's own `static-sids` examples use `fe01`–`fe04` the same way.

FRR's table is one plan, not the standard's. RFC 9800 names no hexadecimal ranges. The split between D and E is an illustration in the uSID draft ([§3.1.3](https://www.ietf.org/archive/id/draft-filsfils-spring-net-pgm-extension-srv6-usid-16.txt)), and a router from another vendor may be set up differently.

The guard also works in one direction only. Zebra checks that your static *function* is in the explicit range. In the [10.4.1 source](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_srv6_vty.c) we found no matching check that a router's *node* number stays out of the local range. That half is up to you.

Step through the collision the ranges prevent, using a made-up wrong node ID on r4.

```show
title: Why fe06 must never be a node ID
text: Step through what happens if r4 were wrongly given node uSID fe06 and r5's /64 route were missing.
tables:
  "FRR default uSID ranges":
    columns: [range, used for]
    rows:
      - ["0x0001–0xDFFF", "GIB: node uN (0001–0005)"]
      - ["0xE000–0xFDFF", "dynamic LIB: BGP, IS-IS functions"]
      - ["0xFE00–0xFEFF", "explicit LIB: static-sids (fe06)"]
simulate:
  - caption: Suppose an operator broke the rule and gave r4 the node locator fc00:0:fe06::/48. IS-IS floods it, so every router now has a route to it.
    ports: {r4:eth2: {text: "uN fe06 (wrong)", tone: bad}}
  - caption: "r5's /64 uDT6 route is missing, so r5 shifts fc00:0:5:fe06:: to fc00:0:fe06::, which now matches r4's /48."
    send:
      - {path: [r3, r5], label: "fc00:0:5:fe06::", color: "#e8590c", pdu: {proto: IPv6, Dst: "fc00:0:5:fe06::", Active uSID: "0005"}, tag: [Dst]}
      - {path: [r5, r4], label: "fc00:0:fe06::", color: "#e8590c", at: 1, pdu: {proto: IPv6, Dst: "fc00:0:fe06::", Active uSID: fe06}, new: [Dst, Active uSID], tag: [Dst]}
  - caption: Traffic meant for h2 is quietly sent to r4 instead of being dropped on r5. If no router takes a node ID from the local range, the same mistake shows up as a drop on r5. FRR doesn't check that for you.
    ports: {r4:eth2: {text: "wrong router", tone: bad}}
```

```quiz
question: "Both fc00:0:5::/48 and fc00:0:5:fe06::/64 match fc00:0:5:fe06:: on r5. What makes r5 decapsulate instead of shifting?"
choices:
  - text: "Ordinary longest-prefix match: the /64 is more specific"
    correct: true
    why: "No flag in the packet is needed; the FIB picks the longer prefix as it does for any route."
  - text: "A bit in the SRH that marks the last segment"
    why: "There is no SRH in this carrier; the decision is made by the route lookup alone."
  - text: "Static routes always beat IS-IS routes"
    why: "Route source doesn't decide between different prefix lengths; longest match comes first."
```

```quiz
question: "After End.DT6, which table does r5 use to forward the inner packet, and why does it matter?"
choices:
  - text: "Table 254 (main), the default VRF, so the inner destination 2001:db8:2::10 is found on eth3"
    correct: true
    why: "The SID was bound to vrf default; a tenant VRF would keep inner traffic out of the global table."
  - text: "The uSID table, which holds only fc00:0::/32 routes"
    why: "There is no separate uSID table here; the inner lookup uses table 254."
  - text: "No table: r5 always sends decapsulated packets out the interface they would leave by anyway"
    why: "Decapsulation is followed by a fresh lookup on the inner destination address."
```

```quiz
question: "Why does FRR's static `uDT6` SID use fe06 instead of a value like 0006?"
choices:
  - text: "0006 is in the Global ID Block for node IDs; fe06 is in the explicit Local ID Block for static local functions"
    correct: true
    why: "Keeping local functions out of the node range means a missing /64 drops traffic instead of sending it to a router that owns that ID."
  - text: "Hexadecimal values starting with f decapsulate faster"
    why: "The value has no speed effect; the ranges exist only to prevent collisions."
  - text: "0006 would be longer than 16 bits"
    why: "Both are 16-bit values."
```

## Summary

- Somebody has to unwrap the packet at the end of the path and know which table the inner packet belongs in. A decapsulation SID says both in one 16-bit number.
- Two routes on r5 match the arriving address. The /64 is longer than the /48, so r5 decapsulates instead of shifting, and the packet needs no special flag.
- You programmed that /64 by hand as a static uDT6 SID in the default VRF, so r5 looks the inner destination up in table 254 and delivers the packet to h2.
- uDT6 does the same job as End.DT6. It is FRR's name for it on a uSID locator, advertised with code 62 instead of 18.
- The /64 covers block, node and function, so r5 needs a single lookup for "go to r5, then decapsulate".
- Without the /64, r5 would shift fe06 into the node slot, find no route and drop the packet. Only r5 shows the evidence, so check its own SID list first.
- A deployment can split the uSID values into a global pool, shared by all routers, and a local pool that every router can use in full.
- FRR refuses a static function outside its explicit ranges, which is why this lab uses fe06. The ranges are FRR's defaults, not the standard's, and keeping node numbers out of the local range is up to you.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Decapsulation SID | An instruction that removes the outer header and names the table for the inner packet | Why the path needs a last instruction of its own |
| uDT6 | FRR's name for End.DT6 on a uSID locator: decapsulate, then look up in one IPv6 table | How /64 uDT6 beats /48 uN by longest-prefix match |
| uN | A router's /48 route that shifts left 16 bits and forwards again | How /64 uDT6 beats /48 uN by longest-prefix match |
| Table 254 | The main table, which belongs to the default VRF | How /64 uDT6 beats /48 uN by longest-prefix match |
| Global + Local entry | One route that matches a global uSID followed by a local one, so a single lookup is enough | How /64 uDT6 beats /48 uN by longest-prefix match |
| Protocol number | The number on a Linux route that records which program installed it, 196 for FRR's static routes | Reading ip -6 route show on r5 |
| Global ID Block (GIB) | uSID values that mean the same node on every router | Why fe06: Global ID Block (GIB) versus Local ID Block (LIB) |
| Local ID Block (LIB) | uSID values that mean something only on the router that owns them | Why fe06: Global ID Block (GIB) versus Local ID Block (LIB) |
| Explicit LIB | The part of FRR's local range for SIDs configured by value, 0xFE00–0xFEFF | Why fe06: Global ID Block (GIB) versus Local ID Block (LIB) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-usid-udt6-decap
```

## Security lens

- `fc00:0:5:fe06::/64` decapsulates any arriving outer IPv6 packet into `r5`'s `default` routing table. So any outside host that can reach `fc00:0:5:fe06::` can inject spoofed inner IPv6 traffic straight toward `h2`.
- Notice it: `show segment-routing srv6 sid` and `ip -6 route show | grep seg6local` list every active decapsulation prefix on `r5`.
- Stop it: block outside packets aimed at `fc00:0::/32` at all untrusted edge interfaces. When serving tenants, bind static `uDT6` functions to isolated VRFs rather than the global table.

## Further consideration

1. FRR's default split leaves `0x0001–0xDFFF` for node IDs and `0xE000–0xFDFF` for dynamically allocated local SIDs, such as BGP service SIDs and IS-IS `uA` SIDs. For a network with many more routers, or many VRFs per router, would you move that boundary, and what would you give up?
2. This lab binds `uDT6` to `vrf default`. What would change on `r5`, in the SID table and in `ip -6 route`, if each tenant needed its own decapsulation uSID?

## Reference

- [Request for Comments (RFC) 9800 §4, §4.1](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.1): NEXT-C-SID, and why decapsulation behaviors need no compressed flavor
- [RFC 9800 §5–§5.3](https://www.rfc-editor.org/rfc/rfc9800.html#section-5.3): GIB and LIB, global and local C-SIDs, combined Global + Local FIB entries
- [RFC 8986 §4.6](https://www.rfc-editor.org/rfc/rfc8986.html#section-4.6): `End.DT6`
- [RFC 9800 §4.1.1](https://www.rfc-editor.org/rfc/rfc9800.html#section-4.1.1): End with NEXT-CSID, shifting the destination address left by one C-SID (figures)
- [FRRouting 10.4 static documentation, SRv6 Static SIDs](https://docs.frrouting.org/en/latest/static.html): `static-sids`, `sid … behavior uDT6 vrf`, a VRF is required for `uDT4`/`uDT6`/`uDT46`
- [FRR 10.4 source, `zebra/zebra_srv6.h`, `zebra/zebra_srv6.c`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_srv6.h): `usid-f3216` LIB, explicit LIB and wide LIB defaults; explicit functions must fall in the explicit ranges
- [FRR 10.4 source, `lib/srv6.h`](https://github.com/FRRouting/frr/blob/stable/10.4/lib/srv6.h): behavior codes (`End.DT6` 18, `uDT6` 62, `uN` 43)
- [FRR 10.4 source, `bgpd/bgp_mplsvpn.c`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_mplsvpn.c): BGP advertises the uSID codes (`END_DT4_USID`, `END_DT6_USID`, `END_DT46_USID`) for VRFs exported from a uSID locator
- [FRR 10.4 source, `zebra/rt_netlink.h`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt_netlink.h): `RTPROT_ZSTATIC 196`, `RTPROT_ISIS 187`
- [RFC 9800 §4.2.7, §9.2](https://www.rfc-editor.org/rfc/rfc9800.html#section-9.2): REPLACE-C-SID versions of the decapsulation behaviors; why global and local values are used for different things
- [IANA Segment Routing registries, SRv6 Endpoint Behaviors](https://www.iana.org/assignments/segment-routing/segment-routing.xhtml): code 18 (RFC 8986) and code 62 (uSID draft)
- [draft-filsfils-spring-net-pgm-extension-srv6-usid-16](https://www.ietf.org/archive/id/draft-filsfils-spring-net-pgm-extension-srv6-usid-16.txt) §3.1.3, December 2023: the illustrated split between global and local values
- [FRR 10.4.1 source, zebra/zebra_srv6_vty.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_srv6_vty.c): what the locator prefix command checks
