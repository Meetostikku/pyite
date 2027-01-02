# Candidate-path selection by preference and BSID stability

## Introduction

**The story so far.** `srmpls-reading-policies-and-flex-algo` tells the story of segment routing
traffic engineering. In `srmpls-traffic-engineering-sr-policies` you built one Segment Routing (SR)
Policy with one explicit path and a Binding Segment Identifier (BSID).

**The problem this lab solves.** A policy with one path has nowhere to go when that path breaks.
Adding a second path should not mean touching whatever sends traffic into the policy.

**Where it came from.** The SR Policy Architecture, Request for Comments (RFC) 9256, answers with
candidate paths: one policy holds several, ranked by preference, and the best valid one carries the
traffic (RFC 9256 §2.9). The Concepts section explains why that keeps path failover apart from
traffic steering.

**Where this lab fits.** This is the second of three labs in the SR traffic engineering series,
after `srmpls-traffic-engineering-sr-policies`. You add a preferred path and watch the BSID stay the
same when the active path changes. The next lab, `srmpls-traffic-engineering-color-steering`, steers
Border Gateway Protocol (BGP) routes into the policy.

## Before you start

- `srmpls-reading-policies-and-flex-algo`: candidate-path preference tie-breaking, Protocol-Origin values, and Binding Segment Identifier (BSID) stability.
- `srmpls-traffic-engineering-sr-policies`: Segment Routing Traffic Engineering (SR-TE) policy `<color 100, endpoint 10.255.0.5>`, `VIA-NORTH`, and BSID `24001`.

## Scenario

Headend `r1` now has an active SR-TE policy, `<color 100, endpoint 10.255.0.5>`, with BSID `24001`. It uses one candidate path, `BACKUP` (`preference 100`, `VIA-NORTH`). Gold traffic (`192.168.3.0/24`) should take the south plane (`r1–r4–r6–r5`) instead, with `VIA-NORTH` kept as a fallback. In this lab you add a higher-preference `PRIMARY` candidate path. You then watch BSID `24001` switch paths without its label changing.

| Candidate path | Preference | Segment list | Path | Role |
|----------------|------------|--------------|------|------|
| `BACKUP` | `100` | `VIA-NORTH` (`16002, 16005`) | `r1 → r2 → r3 → r5` | Standby fallback |
| `PRIMARY` | `200` | `VIA-SOUTH` (`16004, 16006, 16005`) | `r1 → r4 → r6 → r5` | Active (`200 > 100`) |

## Concepts for this lab

In the previous lab you built policy `<color 100, endpoint 10.255.0.5>` with BSID `24001` and one candidate path (`BACKUP`, `preference 100`, `VIA-NORTH`). Here you add a second candidate path with a higher preference. Traffic moves to the south plane, and `VIA-NORTH` stays as the fallback. (`srmpls-reading-policies-and-flex-algo` covers the full policy architecture.)

**Why a policy holds more than one candidate path.** The plain idea: what sends traffic into the policy and which path the policy uses are two separate jobs. Keeping the primary and backup paths inside one SR Policy keeps **path failover** apart from **traffic steering**.

Steering rules, such as Border Gateway Protocol (BGP) color matching, bind only to `<color 100, endpoint 10.255.0.5>`. They never bind to a specific segment list. So if the active candidate path becomes invalid, the headend can promote the next-best valid one without touching BGP or customer routes.

That is this lesson's own summary of two parts of Request for Comments (RFC) 9256. Section 2.9 says that when the best path becomes invalid, the next-highest preference is selected. Section 8 steers traffic onto the policy.

It works like a delivery company's plan for one customer. The contract says where the parcels go. The driver's sheet lists the usual road and a second one for when a bridge is closed. Closing the bridge changes nothing in the contract.

What does the second path cost? Little on the wire, because only the active path carries traffic. The cost is upkeep: a backup that no traffic uses can be wrong without anyone noticing. Its later labels may point at a router that has been renumbered, and the headend doesn't check them. So test it on purpose, for example by raising its preference in a maintenance window.

Step through a failure of the `PRIMARY` path you'll build, and watch steering stay untouched.

```show
title: Failover inside the policy, steering unchanged
text: Step through Primary (south) failing and Backup (north) taking over, then the return.
simplifies: Drawn as RFC 9256 §2.9 describes it, to explain why both paths sit in one policy. FRR 10.4.1 in this lab behaves differently; see the note under the card.
tables:
  "r1: policy (100, 10.255.0.5), BSID 24001":
    columns: [candidate path, preference, status]
    rows:
      - [Primary VIA-SOUTH, "200", "valid · active"]
      - [Backup VIA-NORTH, "100", valid]
simulate:
  - caption: Gold traffic rides Primary on the south plane.
    send: [{path: [h1, r1, r4, r6, r5], label: "16006 · 16005", color: "#2b8a3e"}]
  - caption: r4 fails. Primary's first segment, 16004, no longer resolves on r1, so Primary becomes invalid.
    links: {r1:eth2: down, r4:eth2: down}
    ports: {r1:eth2: {text: down, tone: muted}}
    tables: {"r1: policy (100, 10.255.0.5), BSID 24001": {set: [[Primary VIA-SOUTH, "200", invalid], [Backup VIA-NORTH, "100", "valid · active"]]}}
  - caption: Backup is the best valid path, so r1 rewrites the entry behind 24001. Nothing about steering changed; traffic simply continues north.
    send: [{path: [h1, r1, r2, r3, r5], label: "16005", color: "#2b8a3e"}]
  - caption: When r4 recovers, Primary is valid again and its higher preference takes 24001 back.
    links: {r1:eth2: up, r4:eth2: up}
    ports: {r1:eth2: null}
    tables: {"r1: policy (100, 10.255.0.5), BSID 24001": {set: [[Primary VIA-SOUTH, "200", "valid · active"], [Backup VIA-NORTH, "100", valid]]}}
```

This lab's FRRouting (FRR) 10.4.1 differs from the card in two ways, tried with `labctl link`:

- **Cutting only the `r1`–`r4` link leaves `PRIMARY` valid.** `16004` still resolves the long way round, through the north plane. So `r1` installs `24001` as `16004/16006/16005` out `eth1`.
- **Cutting `r4` off completely does make `PRIMARY` invalid, but `pathd` doesn't promote `BACKUP`.** `show sr-te policy` shows `Inactive`, the `*` stays on `PRIMARY`, and `24001` leaves the Multiprotocol Label Switching (MPLS) table until `r4` returns.

The second result follows from how FRR divides the work, according to its source (we read the code for the reason; the run shows the result). The policy daemon takes the candidate path with the highest preference and passes on its labels unchecked. A separate daemon looks up the first label. When that lookup fails, it removes the policy's label and reports "down", but `pathd` doesn't answer by trying the next preference ([pathd.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pathd/pathd.c), [zebra_srte.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_srte.c)). By that logic, removing the failed path by hand should let the lower one take over; we haven't run that.

**Candidate-path selection and tie-breaking (RFC 9256 §2.2, §2.7, §2.9).** Every candidate path carries a 32-bit **preference** (default `100`) and one or more segment lists. Selection takes two steps.

First the headend keeps only the **valid** candidate paths. For label lists like these, that means the first segment resolves in its local MPLS Label Forwarding Information Base (LFIB, RFC 9256 §5.1). Then it installs **only the valid path with the highest preference** (`200 > 100`).

If two valid candidate paths tie on preference, RFC 9256 §2.9 breaks the tie in a fixed order:

1. **Highest Protocol-Origin** (RFC 9256 §2.3 recommended defaults: `30` Local Configuration, `20` BGP SR Policy, `10` Path Computation Element Communication Protocol, PCEP). So at equal preference, a local operator override beats a controller.
2. **The currently installed path**, if the headend is configured to prefer it (the RFC gives no reason for this rule; the lesson's reading is that it stops needless switching between equals).
3. **Lowest Originator** (Autonomous System number and router address of the source).
4. **Highest Discriminator** (a 32-bit number distinguishing multiple candidate paths from the same originator).

**Why so many rules?** Because candidate paths can come from several places at once: your own configuration, BGP, and a controller. RFC 9256 gives the reasons. Preference comes first so that the operator can rank paths across all of those sources. Protocol-Origin gives a sensible default order between them. Originator makes the choice predictable when two redundant controllers offer the same path. And the final rule makes sure the result doesn't depend on which path arrived first ([RFC 9256 §2.9](https://www.rfc-editor.org/rfc/rfc9256.html#section-2.9)).

You can avoid the whole list. The RFC recommends giving each candidate path of a policy its own preference (§2.7), as you do here. Leaving a gap between the numbers lets you slip in a third path later.

**BSID switchover (RFC 9256 §6.2, §6.2.2).** A policy's BSID is the BSID of its active candidate path. Here `binding-sid 24001` is set on the policy, so **every candidate path shares `24001`**. So promoting `PRIMARY` (`preference 200`) rewrites only one thing: the MPLS Next Hop Label Forwarding Entry (NHLFE) behind `24001`. It changes from `10.0.1.1 / 16005` (`eth1`) to `10.0.2.1 / 16006/16005` (`eth2`). Any steering rule or hierarchical policy that points at `24001` keeps forwarding, with nothing re-signaled.

Two limits are worth knowing.

First, the stable label is a result of how you configure it. RFC 9256 lets candidate paths of one policy bring their own BSIDs, and then the policy's BSID may change with the active path. For that reason it says a BSID shouldn't be used to identify a policy ([RFC 9256 §6.2](https://www.rfc-editor.org/rfc/rfc9256.html#section-6.2)).

Second, changing only one entry is no promise about time. FRR 10.4.1 removes the old entry and then installs the new one ([zebra_srte.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_srte.c)). The RFC gives no figure for an ordinary switch. It only allows a headend to install a backup path in advance and combine it with fast failure detection, for a switch in under 50 milliseconds ([RFC 9256 §9.3](https://www.rfc-editor.org/rfc/rfc9256.html#section-9.3)).

Step through the one LFIB entry that changes when `PRIMARY` wins.

```show
title: Only the entry behind 24001 changes
text: Step through Task 1 adding PRIMARY, and what r1's LFIB does.
simplifies: "Only r1's entry for 24001 is shown. Labels and preferences from show sr-te policy detail and show mpls table on r1, before (previous lab) and after Task 1."
scene:
  type: table
  from: "srmpls-traffic-engineering sr-policies and candidate-paths, show sr-te policy detail on r1"
  refs:
    "r1 label table (LFIB)": {"active path": "r1 candidate paths"}
    "r1 candidate paths": {"segment list": "r1 segment lists"}
tables:
  "r1 label table (LFIB)":
    columns: [inbound, type, nexthop, outbound, active path]
    rows:
      - ["24001", SR-TE, "10.0.1.1", "16005", BACKUP]
  "r1 candidate paths":
    columns: [name, preference, segment list]
    rows:
      - [BACKUP, "100", VIA-NORTH]
  "r1 segment lists":
    columns: [name, labels]
    rows:
      - [VIA-NORTH, "16002, 16005"]
simulate:
  - caption: "Before Task 1, the policy's own label 24001 (its Binding SID, BSID) points at BACKUP, whose label list VIA-NORTH starts with r2's 16002. r2 is a direct neighbor, so r1 pushes only 16005 out 10.0.1.1."
    mark: {"r1 label table (LFIB)": {"24001": info}}
  - caption: "Task 1 adds segment list VIA-SOUTH (16004, 16006, 16005) and candidate path PRIMARY at preference 200. Its first segment, 16004, resolves via eth2, so it is valid."
    tables:
      "r1 segment lists": {set: [[VIA-SOUTH, "16004, 16006, 16005"]]}
      "r1 candidate paths": {set: [[PRIMARY, "200", VIA-SOUTH]]}
    mark: {"r1 candidate paths": {PRIMARY: ok}}
  - caption: "200 beats 100, so r1 rewrites the one entry behind 24001: next hop 10.0.2.1 (r4), outbound 16006/16005. The label 24001 itself never changes, so anything that points at it keeps working."
    tables: {"r1 label table (LFIB)": {set: [["24001", SR-TE, "10.0.2.1", "16006/16005", PRIMARY]]}}
    mark: {"r1 label table (LFIB)": {"24001": {nexthop: ok, outbound: ok}}, "r1 candidate paths": {BACKUP: muted}}
```

## Highest valid preference wins

Here is how **`VIA-SOUTH` (`[16004, 16006, 16005]`)** will cross the higher-metric south plane, hop by hop:

1. **`r1` (headend):** resolves `16004` (`r4`, directly connected on `eth2`, with Penultimate Hop Popping, PHP). It strips `16004` and pushes the 2-label stack `[16006 (S=0), 16005 (S=1)]` out `eth2` toward `r4` (`10.0.2.1`).
2. **`r4` (south transit):** pops the top label, `16006` (PHP toward adjacent `r6`). That exposes `16005`, which it sends on `r4–r6`.
3. **`r6` (south transit):** pops `16005` (PHP toward adjacent `r5`) and delivers bare IPv4 to `r5`.

```show
title: Candidate path PRIMARY (pref 200) takes over BSID 24001 on the south plane
text: Step through the three hops above with the labels on each link.
simulate:
  - caption: PRIMARY (preference 200) is valid and beats BACKUP (100), so BSID 24001 now points south. r1 drops 16004, since r4 is its direct neighbor, and pushes two labels out eth2.
    send:
      - {from: r1, to: r4, label: "PUSH [16006, 16005] (S=0, S=1)", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, outer label: "16006, S=0", inner label: "16005, S=1"}, tag: [outer label, inner label]}
  - caption: r4 reads only the top label, r6's Node-SID 16006. r4 is the hop before r6, so it pops it; S was 0, so another label follows and 16005 goes on to r6.
    send:
      - {from: r4, to: r6, label: "POP 16006 → [16005] (S=1)", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, label: "16005, S=1"}, tag: [label]}
  - caption: r6 is the hop before r5, so it pops 16005 and r5 receives plain IPv4. The packet took the cost-60 south plane even though the IGP prefers north.
    send:
      - {from: r6, to: r5, label: "POP 16005 → IPv4", color: "#2b8a3e", pdu: {proto: IPv4, label: none}}
```

**Predict.** You saw why `r1` drops `16004`: the same first-segment shortcut as in the last lab. But `r4`'s current Interior Gateway Protocol (IGP) shortest path to `r5` already goes via `r6`. So why is `16006` worth including in `VIA-SOUTH` at all? What could happen to Gold traffic without it?

**Task 1.** On `r1`, create `segment-list VIA-SOUTH` (`16004`, `16006`, `16005`) and attach it to policy `color 100 endpoint 10.255.0.5` as candidate path `preference 200 name PRIMARY`:

```on:r1
configure terminal
segment-routing
 traffic-eng
  segment-list VIA-SOUTH
   index 10 mpls label 16004
   index 20 mpls label 16006
   index 30 mpls label 16005
  exit
  policy color 100 endpoint 10.255.0.5
   candidate-path preference 200 name PRIMARY explicit segment-list VIA-SOUTH
  exit
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    segment-routing
     traffic-eng
      segment-list VIA-SOUTH
       index 10 mpls label 16004
       index 20 mpls label 16006
       index 30 mpls label 16005
      policy GOLD-TO-R5
       color 100 end-point ipv4 10.255.0.5
       candidate-paths
        preference 200
         explicit segment-list VIA-SOUTH
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
```

Check that `PRIMARY` (`200`) now carries the `*` active marker. BSID `24001` should have switched to `10.0.2.1` (`eth2`) with label stack `16006/16005`:

```on:r1
show sr-te policy detail
show mpls table
```

```vendors
ios-xr:
  cmd: |
    show segment-routing traffic-eng policy detail
    show mpls forwarding
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
```

```text
Endpoint: 10.255.0.5  Color: 100  Name:   BSID: 24001  Status: Active
    Preference: 100  Name: BACKUP  Type: explicit  Segment-List: VIA-NORTH  Protocol-Origin: Local
  * Preference: 200  Name: PRIMARY  Type: explicit  Segment-List: VIA-SOUTH  Protocol-Origin: Local

 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 24001          SR-TE       10.0.2.1  16006/16005
```

### What happened

Read the two outputs in turn:

- **`show sr-te policy detail`:** the `*` moved to `Preference: 200  Name: PRIMARY  Segment-List: VIA-SOUTH` (`200 > 100`, RFC 9256 §2.9). `BACKUP` (`Preference: 100`) is still listed, without the `*`. It is valid but not installed. The MPLS table holds only the active path. RFC 9256 would have `BACKUP` take over if `PRIMARY` became invalid; FRR 10.4.1 doesn't, as the note under the first card explains.
- **`show mpls table`:** BSID `24001` keeps `Type: SR-TE` but switched in place, from `10.0.1.1 / 16005` to **`10.0.2.1 / 16006/16005`**. `Outbound Label` lists the outer label first and the inner label second.

**Why two labels, and why `16006`.** The headend left off the adjacent first hop, `16004`, with first-segment PHP reduction. It pushes two 4-byte MPLS headers (RFC 3032 §2.1). The outer label, **`16006`**, has **`S=0`**: another label sits underneath. The inner label, **`16005`**, has **`S=1`**: Internet Protocol version 4 (IPv4) follows immediately. Including `16006` (`r6`) pins the packet onto `r4–r6`. It stays there even if IGP link metrics change later so that `r4 → r1 → r2 → r3 → r5` becomes shorter than `r4 → r6 → r5`.

The extra label costs 4 bytes on one link and one slot of the headend's label budget. It buys independence from later metric changes. It isn't absolute, though: a Node-SID means "to that router by the shortest path", not "over this cable". Only an Adjacency SID names one link, and the price of that precision is that traffic has nowhere to go when that link fails.

Notice that `192.168.3.0/24` still goes north (`eth1`). No BGP routes are steered into the policy yet; that is the next lab.

Step through the two-label stack along the south plane, with the Bottom of Stack bit at every hop.

```show
title: 16006 (S=0) over 16005 (S=1) on the south plane
text: Step through each south router's operation on the stack.
simplifies: Time to Live (TTL) values are not shown. 16004 was removed at r1 by first-segment PHP reduction.
tables:
  "Stack on the wire":
    columns: [link, labels (top first)]
    rows: []
simulate:
  - caption: r1 pushes two labels out eth2. 16006 has S=0 because another label lies under it; 16005 has S=1 because IPv4 follows.
    send: [{path: [h1, r1, r4], label: "16006 · 16005", color: "#2b8a3e"}]
    tables: {"Stack on the wire": {set: [["r1–r4", "16006 (S=0), 16005 (S=1)"]]}}
  - caption: r4 is the hop before r6, so it pops 16006. S was 0, so r4 knows a label follows, and 16005 goes on to r6.
    send: [{path: [r4, r6], label: "16005", color: "#2b8a3e"}]
    tables: {"Stack on the wire": {set: [["r4–r6", "16005 (S=1)"]]}}
  - caption: r6 is the hop before r5, so it pops 16005, and bare IPv4 reaches r5.
    send: [{path: [r6, r5], label: "IP", color: "#2b8a3e"}]
    tables: {"Stack on the wire": {set: [["r6–r5", "none (IPv4)"]]}}
```

#### The stack on the wire

The kernel on `r1` holds the same entry as `show mpls table`. `proto 198` is the protocol number FRR's `zebra` gives SR-TE routes (`RTPROT_SRTE` in `zebra/rt_netlink.h`):

```bash on:r1
ip -f mpls route show 24001
```

```text
24001 as to 16006/16005 via inet 10.0.2.1 dev eth2 proto 198
```

No traffic uses `24001` yet, because nothing is steered into the policy. To watch the stack anyway, you can make `r2` send labeled packets to `r1`: a temporary route on `r2` that pushes `24001` towards `r1`. It replaces `r2`'s route to `r5`'s loopback until you delete it. Keep the card active while you ping:

```show
title: The two-label stack leaving r1
text: Live. Keep this card active and ping 10.255.0.5 from r2 with the temporary route in place. Each echo request crosses r1–r4 with 16006 over 16005.
live: {link: "r1:eth2", filter: "mpls", label: "VIA-SOUTH", color: "#2b8a3e"}
```

```bash on:r2
ip route replace 10.255.0.5/32 encap mpls 24001 via inet 10.0.1.0 dev eth1
ping -c2 -I 10.255.0.2 10.255.0.5
ip route del 10.255.0.5/32
```

We captured one echo request on each south link. (The replies return by the normal IGP path, without labels.) `ttl` is each label's Time to Live (TTL):

| Link | What `tcpdump -e -v` showed |
|---|---|
| `r1`–`r4` | EtherType `0x8847`; `label 16006, tc 0, ttl 63`, then `label 16005, tc 0, [S], ttl 63`; IPv4 TTL 64 |
| `r4`–`r6` | EtherType `0x8847`; `label 16005, tc 0, [S], ttl 63`; IPv4 TTL 64 |
| `r6`–`r5` | EtherType `0x0800`, no label; IPv4 TTL 62 |

`r1` received `24001` with TTL 64, swapped it for two labels and gave both TTL 63. `r4` popped `16006` and left `16005` exactly as `r1` wrote it, TTL included. `r6` popped the last label and wrote 62 into the IPv4 header. So the packet crossed three label-switching hops (`r1`, `r4`, `r6`), but the TTL went down only twice. The `[S]` mark is the Bottom-of-Stack bit, set only on `16005`:

```figure
type: header
title: The 8-byte label stack captured on r1–r4
fields:
  - {name: Label, bits: 20, value: 16006, highlight: true, about: "r6's Node-SID; r4 pops it"}
  - {name: TC, bits: 3, value: 0, about: "Traffic Class"}
  - {name: S, bits: 1, value: 0, highlight: true, about: "Another label follows"}
  - {name: TTL, bits: 8, value: 63, about: "One less than 24001's 64"}
  - {name: Label, bits: 20, value: 16005, about: "r5's Node-SID; r6 pops it"}
  - {name: TC, bits: 3, value: 0, about: "Traffic Class"}
  - {name: S, bits: 1, value: 1, highlight: true, about: "Bottom of stack: IPv4 follows"}
  - {name: TTL, bits: 8, value: 63, about: "Unchanged until r6 pops it"}
```

<details class="deeper"><summary>Going deeper: failback, flapping, and what happens when every path is invalid</summary>

**Selection reruns on every change.** RFC 9256 §2.9 says the headend must rerun selection whenever
a path is learned or deleted, or a path's validity changes. So the moment `PRIMARY` becomes
invalid, `BACKUP` takes over; and the moment `PRIMARY` is valid again, it wins back. (In this lab's FRR 10.4.1 the
failback works, but the takeover doesn't: the policy goes `Inactive` instead, as the note under the
first card says.) That immediate
**failback** is usually what you want, but a link that flaps every few seconds then drags Gold
traffic north and south with it.

The "currently installed path" rule doesn't help here: it is looked at only when valid paths have the
*same* preference, and 200 still beats 100. RFC 9256 defines no timer that delays the return. If you
don't want an automatic failback, you have to arrange it another way, for example by giving
the recovered path a lower preference until you trust the link again.

**When nothing is valid.** A policy is valid while at least one candidate path is (§2.10). If both
`PRIMARY` and `BACKUP` became invalid, the policy goes down and the BSID entry is removed. Traffic
steered by BGP color then falls back to the plain IGP path, as the color-steering lab shows. If the
service must never take the default path, RFC 9256 §8.2 defines **drop-upon-invalid**: the policy
keeps its BSID installed with a drop action, so traffic is discarded rather than leaked onto a path
that breaks its contract.

**What headend validity can't see.** Here validity means "`r1` can resolve the first SID". `PRIMARY`
would stay valid if `r4–r6` failed, because `16004` still resolves. The packets would still arrive,
since `r4` would follow its new shortest path to `r6` the long way round, but no longer over the
south plane the policy promised; with an Adj-SID in the list they would be dropped instead. End-to-end
probing, for example with Seamless Bidirectional Forwarding Detection (S-BFD, RFC 7880), is one way
to notice that test packets sent down a segment list no longer come back.

</details>

> **Think about it:** Suppose `r4` were not directly connected to `r6` and had an alternate equal-cost link to `r2`. How could you pin traffic onto one exact fiber between `r4` and `r6` inside `VIA-SOUTH`?

```quiz
question: "Both candidate paths are valid. Which one carries traffic, and what happens to the other?"
choices:
  - text: "Primary (200) carries it; Backup (100) stays valid but not installed, ready if Primary becomes invalid"
    correct: true
    why: "The highest valid preference wins. Backup keeps being validated, so in RFC 9256 failover is just a rewrite behind 24001. (This lab's FRR 10.4.1 goes Inactive instead: see the note under the first card.)"
  - text: "Both, sharing traffic by preference"
    why: "Only one candidate path is active at a time; weights apply between segment lists inside one path."
  - text: "Backup, because it was configured first"
    why: "Order of configuration doesn't matter; preference does."
```

```quiz
question: "r4's IGP path to r5 already runs via r6. Why include 16006 in VIA-SOUTH at all?"
choices:
  - text: "It pins the path through r6, so a metric change that moved r4's shortest path to r5 wouldn't move this traffic"
    correct: true
    why: "Without 16006, the path after r4 follows whatever IS-IS currently prefers. The extra segment makes the policy explicit."
  - text: "Because a segment list needs at least two labels on the wire"
    why: "VIA-NORTH ran with one label on the wire; there's no minimum."
  - text: "Because r4 can't forward 16005"
    why: "r4 forwards 16005 like any Node-SID; the point is to pin the route, not to make it reachable."
```

```quiz
question: "When r1 prefers Primary, what must change for BGP routes or other policies that point at BSID 24001?"
choices:
  - text: "Nothing: the BSID stays 24001; only the entry behind it changes"
    correct: true
    why: "Both candidate paths share BSID 24001 here, so it is a stable handle that hides which one is active."
  - text: "They must be re-signaled with a new BSID"
    why: "Here 24001 is set on the policy, so every candidate path shares it. In general RFC 9256 §6.2 lets the BSID change with the active path."
  - text: "They must be reconfigured with VIA-SOUTH's labels"
    why: "Steering binds to the policy (color and endpoint), never to a segment list."
```

## Summary

- A policy can hold several candidate paths. That keeps the choice of path apart from the rules that steer traffic into the policy.
- By RFC 9256, the headend keeps the valid paths and installs the one with the highest preference. Four further rules break a tie.
- Giving each candidate path its own preference avoids the tie-break list altogether.
- FRR 10.4.1 behaves differently on failure: when the preferred path became invalid in our run, the policy went inactive and the lower path did not take over.
- The Binding SID stays the same here because it is set on the policy. RFC 9256 lets it change when candidate paths bring their own.
- A Node-SID in the list pins the path through a router, by the shortest path to it. Only an Adjacency SID names one link.
- You added a path with preference 200, and the entry behind 24001 changed from one label going north to two labels going south.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Candidate path | One of the paths a policy may use, with a preference and one or more segment lists | Concepts for this lab |
| Preference | A 32-bit number; the highest valid one wins, and the default is 100 | Concepts for this lab |
| Protocol-Origin | Where a candidate path came from: local configuration, BGP or PCEP; the first tie-breaker | Concepts for this lab |
| Discriminator | A number that tells apart several candidate paths from the same originator | Concepts for this lab |
| Binding SID (BSID) | The policy's own label; it takes the value set for the active candidate path | Concepts for this lab |
| Next Hop Label Forwarding Entry (NHLFE) | The entry behind a label that says where to send the packet and with which labels | Concepts for this lab |
| Bottom of Stack (S) | The bit that is 1 only on the last label before the IP header | What happened |
| Failback | The return to the higher-preference path as soon as it is valid again | Going deeper: failback, flapping, and what happens when every path is invalid |
| Drop-upon-invalid | A policy setting that discards traffic when the policy is invalid | Going deeper: failback, flapping, and what happens when every path is invalid |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-traffic-engineering-candidate-paths
```

## Security lens

- Any source allowed to inject a candidate path with a higher preference can silently preempt the local `preference 200` and hijack BSID `24001`. Examples are BGP SR Policy or a Path Computation Element (PCE).
- A broken explicit segment list that still resolves its first hop (`16004`) passes headend validation, even if a downstream label (`16006`) is blackholed. Traffic drops silently until Segment Routing Operations, Administration, and Maintenance (OAM) detects it.
- Notice it: `show sr-te policy detail` shows an unexpected active candidate path (`*`) or `Protocol-Origin`, and `show mpls table` shows `24001` pointing out the wrong interface.
- Stop it: restrict BGP SR Policy and PCE peers with authentication and prefix/policy filters, and monitor candidate-path liveness with Seamless Bidirectional Forwarding Detection (S-BFD).

## Further consideration

1. **Headend-only validation vs end-to-end liveness:** FRR `pathd` shows `VIA-SOUTH` as active as soon as `r1` can resolve the first label (`16004`). What happens if link `r4–r6` fails while `r1–r4` stays up? How could S-BFD (RFC 7880) over the SR Policy detect the end-to-end failure, so `r1` falls back to `BACKUP` (`preference 100`)?
2. **Weighted Equal-Cost Multi-Path (W-ECMP) inside one candidate path:** RFC 9256 §2.11 allows one candidate path to hold multiple segment lists with weights (for example, 70% south, 30% north). When is W-ECMP inside a single candidate path better than separate candidate paths with different preferences?

## Reference

- [RFC 9256 §2.2, §2.7, §2.9, §6.2, §8.2](https://www.rfc-editor.org/rfc/rfc9256.html#section-2.2): SR Policy candidate paths, preference selection and re-selection, Binding SID stability, and drop-upon-invalid
- [RFC 9256 §2.9](https://www.rfc-editor.org/rfc/rfc9256.html#section-2.9), [§6.2](https://www.rfc-editor.org/rfc/rfc9256.html#section-6.2), [§9.3](https://www.rfc-editor.org/rfc/rfc9256.html#section-9.3): the motive for each selection rule, when a BSID may change, and precomputed backup candidate paths
- FRR 10.4.1 source, read but not run for the reason given here: [pathd/pathd.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/pathd/pathd.c) (picking the best candidate path) and [zebra/zebra_srte.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_srte.c) (first-label lookup, status, and replacing the entry behind a BSID)
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): the 4-byte label stack entry and the Bottom-of-Stack bit
- [RFC 7880](https://www.rfc-editor.org/rfc/rfc7880.html): Seamless Bidirectional Forwarding Detection (S-BFD)
- [FRR `pathd` SR-TE documentation](https://docs.frrouting.org/en/latest/pathd.html): `candidate-path preference ... explicit segment-list` and `show sr-te policy detail`
- Live output from this lab (Dec 2026): `r1`'s kernel entry for `24001`, and an echo request labeled `24001` from `r2` captured on `r1`–`r4`, `r4`–`r6` and `r6`–`r5`
- [FRR source, zebra/rt_netlink.h](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt_netlink.h): `RTPROT_SRTE` 198
