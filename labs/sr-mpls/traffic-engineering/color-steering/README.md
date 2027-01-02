# Steering BGP routes with Color Extended Communities

## Introduction

**The story so far.** `srmpls-reading-policies-and-flex-algo` tells the story of segment routing
traffic engineering. The two labs before this one built a Segment Routing (SR) Policy toward `r5`
with a preferred and a backup path.

**The problem this lab solves.** A policy on its own carries no customer traffic. Two Border
Gateway Protocol (BGP) routes with the same next hop follow the same path, unless something tells
the ingress router that one of them is different, and a list of such routes on every ingress router
would need updating for each new customer.

**Where it came from.** The answer is a tag on the route itself, the Color Extended Community. It
was first defined in Request for Comments (RFC) 5512 (April 2009), and its current definition is in
RFC 9012 (April 2021). The SR Policy Architecture, RFC 9256, uses it to steer routes onto policies
automatically. `srmpls-reading-policies-and-flex-algo` tells who wrote the first definition.

**Where this lab fits.** This is the last of three labs in the SR traffic engineering series, after
`srmpls-traffic-engineering-candidate-paths`. The egress router colors one service's routes, and the
ingress router steers only those into the policy. The Flexible Algorithm labs come next, starting
with `srmpls-flex-algo-definitions`.

## Before you start

- `srmpls-reading-policies-and-flex-algo`: the Border Gateway Protocol (BGP) Color Extended Community format, Color-Only (CO) bits, and Automated Steering.
- `srmpls-traffic-engineering-candidate-paths`: the active `PRIMARY` candidate path (`VIA-SOUTH`) on `<color 100, endpoint 10.255.0.5>`.

## Scenario

The headend, `r1`, is the router that pushes the labels. It now has an active Segment Routing Traffic Engineering (SR-TE) policy, `<color 100, endpoint 10.255.0.5>`. It uses `VIA-SOUTH` (`[16006, 16005]` via `r4`). But no customer traffic enters it yet. Both Bulk (`h2`, `192.168.2.0/24`) and Gold (`h3`, `192.168.3.0/24`) still travel north. In this lab you tag Gold with a BGP Color Extended Community on `r5`. Then you steer it into policy `color 100` on `r1`, so the two services cross separate core planes.

| Service | Prefix | Host | BGP Color on `r5` | Forwarding on `r1` |
|---------|--------|------|-------------------|--------------------|
| Bulk | `192.168.2.0/24` | `h2` (`192.168.2.10`) | *(none)* | North (`eth1` → `r2`), label `[16005]` |
| Gold | `192.168.3.0/24` | `h3` (`192.168.3.10`) | `Color:00:100` | South (`eth2` → `r4`), stack `[16006, 16005]` |

## Concepts for this lab

Building a policy does not, on its own, move any customer traffic into it. (`srmpls-reading-policies-and-flex-algo` explains Automated Steering in full.) Bulk (`192.168.2.0/24`) and Gold (`192.168.3.0/24`) share the exact same BGP next hop, `10.255.0.5`. So a plain recursive lookup sends both prefixes down the north plane (`eth1`, `[16005]`). Something has to tell `r1` that Gold is different.

**Why BGP Color Extended Communities exist (Request for Comments (RFC) 9012 §4.3).** The plain idea: the route itself carries a tag that says which kind of path it wants. Without such a tag, splitting Bulk and Gold would mean static routes or per-prefix tunnel bindings on every ingress router. That work has to be repeated every time a new customer prefix is added on `r5`.

It's like sorting mail. You could give every post office a list of all the people who paid for express delivery. Or the sender could put an express sticker on the envelope. The sticker needs one decision, made by the person who knows.

Instead of a list on every headend, the egress Provider Edge (PE), `r5`, stamps an 8-byte **Color Extended Community** onto Gold's BGP UPDATE. It has three parts:

- a 2-byte Type/Sub-Type, **`0x030b`** (Transitive Opaque Extended Community);
- 2 bytes of Flags: the top 2 bits are the **CO bits** (RFC 9830 §3), and the other 14 bits are reserved (`0`);
- a 4-byte **Color** value (`100`).

```figure
type: header
title: Color Extended Community, color 100
note: "Layout from RFC 9012 §4.3. CO bits from RFC 9830 §3; what they do is in RFC 9256 §8.8.1."
fields:
  - {name: Type, bits: 8, value: "0x03", about: "Transitive opaque extended community"}
  - {name: Sub-Type, bits: 8, value: "0x0b", about: "0x0b means Color"}
  - {name: Color-Only bits, short: CO, bits: 2, value: "00", highlight: true, about: "What to do when no SR Policy matches: 00 falls back to the IGP path"}
  - {name: Reserved flags, short: Reserved, bits: 14, about: "Sent as zero"}
  - {name: Color Value, short: Color, bits: 32, value: 100, highlight: true, about: "The intent the route asks for; matches the SR Policy's color"}
```

**Who decides what the color means?** You do. No standard says that 100 is Gold or that a color stands for low delay. RFC 9012 calls the value locally configured ([RFC 9012 §4.3](https://www.rfc-editor.org/rfc/rfc9012.html#section-4.3)). That freedom is the cost as well: both ends must use the same list, and a wrong number raises no alarm. RFC 9256 warns that a wrong color can send packets along undesired paths ([RFC 9256 §10](https://www.rfc-editor.org/rfc/rfc9256.html#section-10)).

**How the CO bits control fallback (RFC 9256 §8.8.1).** What should happen to Gold when its policy is gone? Sometimes any path will do. Sometimes another path with the same intent is better. The egress router can say which it prefers, in the same community. FRRouting (FRR) writes this community as `Color:00:100`. The 2-bit CO prefix (`00` here) tells headend `r1` what to do if `<color 100, endpoint 10.255.0.5>` is down:

- **`CO=00` (default):** resolve over `<10.255.0.5, 100>` if active; otherwise fall back to the normal Interior Gateway Protocol (IGP) shortest path (`r1–r2–r3–r5`).
- **`CO=01`:** try `<10.255.0.5, 100>`, then a null-endpoint policy with color `100` (`0.0.0.0` first, then `::`), before falling back to IGP. A null-endpoint policy says "color 100, towards nowhere in particular", for example out of a default gateway.
- **`CO=10`:** same as `01`, then *any* policy with color `100` whatever its endpoint, before falling back to IGP.
- **`CO=11`:** reserved; a receiver treats it as `00` (RFC 9830 §3).

RFC 9256 recommends the first mode, next hop plus color, for most cases. And all of the modes end at the IGP path: the bits choose what to try before it, not whether to refuse it.

To refuse it, use **drop-upon-invalid**, a setting on the policy itself. The headend then discards the traffic when the policy is invalid. That avoids a silent Service Level Agreement (SLA) violation, at the price of an outage. RFC 9256 says it has been deployed where an operator wants a pseudowire (a point-to-point circuit) carried only on a path that meets certain constraints, and dropped otherwise ([RFC 9256 §8.2](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.2)). The FRR 10.4 guide lists no command for it.

Step through CO=00 fallback for Gold when the color-100 policy goes down.

```show
title: CO=00 falls back to the IGP path
text: Step through Gold traffic when the policy (10.255.0.5, 100) disappears and returns.
simplifies: The policy is shown going down as a whole (both candidate paths invalid); this lab doesn't do that.
tables:
  "r1: 192.168.3.0/24 (Color:00:100)":
    columns: ["policy (10.255.0.5, 100)", resolves over]
    rows:
      - [Active, "SR-TE, 16006/16005 via eth2"]
simulate:
  - caption: Gold rides the policy on the south plane.
    send: [{path: [h1, r1, r4, r6, r5, h3], label: "Gold 16006·16005", color: "#2b8a3e"}]
  - caption: Both candidate paths become invalid, so the policy is down. With CO=00, r1 resolves Gold over the plain IGP path to 10.255.0.5.
    tables: {"r1: 192.168.3.0/24 (Color:00:100)": {set: [[Down, "IS-IS, 16005 via eth1"]]}}
    send: [{path: [h1, r1, r2, r3, r5, h3], label: "Gold 16005", color: "#e8590c"}]
  - caption: When the policy is Active again, Gold moves back onto it. BGP itself never changed; only the resolution did.
    tables: {"r1: 192.168.3.0/24 (Color:00:100)": {set: [[Active, "SR-TE, 16006/16005 via eth2"]]}}
```

**Color-based Automated Steering, step by step (RFC 9256 §8.4).** `r1` receives both prefixes over internal BGP (iBGP) with next hop `10.255.0.5`. From there, recursive resolution splits by color:

- Uncolored `192.168.2.0/24` resolves over Intermediate System to Intermediate System (IS-IS) Segment Routing over Multiprotocol Label Switching (SR-MPLS): `eth1`, single label `16005`.
  Nobody had to configure anything for this one; it is what happens when a route asks for nothing.
- Colored `192.168.3.0/24` matches `Color:00:100`. Zebra, the FRR daemon that installs routes and labels, binds `(10.255.0.5, 100)` to the active SR-TE policy on `r1` and installs the two-label stack `16006/16005` out `eth2`.

The core never sees the color. It exists only in BGP, between the two edge routers; the packets carry labels.

An SR Policy is identified by its headend, color and endpoint (RFC 9256 §2.1), so it steers traffic **one way**: from its headend toward its endpoint. So return packets from `h3` still follow the north IGP shortest path, unless `r5` defines a reverse policy toward `r1`.

Step through Tasks 1 and 2 as BGP and the headend see them.

```show
title: One color community splits two prefixes
text: Step through r5 coloring Gold, r1 binding it to color 100, and the two forwarding entries that result.
simplifies: The iBGP UPDATE is drawn along the north plane, the IGP path between the loopbacks.
tables:
  "r1: routes via 10.255.0.5":
    columns: [prefix, extended community, sr-te color, forwarding]
    rows: []
simulate:
  - caption: r5's outbound route-map COLOR-OUT adds Color:00:100 to 192.168.3.0/24 only. Both prefixes are sent with next hop 10.255.0.5.
    send: [{path: [r5, r3, r2, r1], label: "UPDATE Gold +Color 00:100", color: "#1c7ed6"}]
    tables: {"r1: routes via 10.255.0.5": {set: [["192.168.3.0/24", "Color:00:100", "-", "?"], ["192.168.2.0/24", "-", "-", "?"]]}}
  - caption: On r1, route-map STEER-SRTE matches the color and sets sr-te color 100. FRR needs this explicit step before it hands the color to zebra.
    tables: {"r1: routes via 10.255.0.5": {set: [["192.168.3.0/24", "Color:00:100", "100", "?"]]}}
  - caption: zebra finds policy (10.255.0.5, 100) Active, so Gold installs via eth2 with 16006/16005. Bulk, uncolored, resolves over IS-IS via eth1 with 16005.
    tables: {"r1: routes via 10.255.0.5": {set: [["192.168.3.0/24", "Color:00:100", "100", "eth2, 16006/16005"], ["192.168.2.0/24", "-", "-", "eth1, 16005"]]}}
    send:
      - {path: [h1, r1, r4, r6, r5, h3], label: Gold, color: "#2b8a3e"}
      - {path: [h1, r1, r2, r3, r5, h2], label: Bulk, color: "#e8590c"}
```

The same lookup chain as two tables on `r1`:

```show
title: "r1's lookup chain: prefix, color, path"
text: Step through how r1 resolves each of the two prefixes from r5 after Tasks 1 and 2.
simplifies: "The policy row uses the candidate path from the previous lab (PRIMARY, VIA-SOUTH); labels are from one run (this README)."
scene:
  type: table
  from: "srmpls-traffic-engineering-color-steering, show bgp and show ip route on r1 (this README)"
  refs: {"r1 BGP routes from r5": {resolves over: "what r1 can send over"}}
tables:
  "r1 BGP routes from r5":
    columns: [prefix, next hop, color, resolves over]
    rows:
      - ["192.168.3.0/24", "10.255.0.5", "-", "IS-IS path"]
      - ["192.168.2.0/24", "10.255.0.5", "-", "IS-IS path"]
  "what r1 can send over":
    columns: [path, labels pushed, out]
    rows:
      - ["IS-IS path", "16005", "eth1 (north)"]
      - ["color-100 policy", "16006/16005", "eth2 (south)"]
simulate:
  - caption: "Both prefixes have the same BGP next hop, r5's loopback. Without a color, both follow the IS-IS shortest path north with r5's label 16005."
    mark: {"r1 BGP routes from r5": {"192.168.3.0/24": info, "192.168.2.0/24": info}}
  - caption: "Task 1: r5 tags only Gold, 192.168.3.0/24, with the color community Color:00:100 on the way out."
    tables: {"r1 BGP routes from r5": {set: [["192.168.3.0/24", "10.255.0.5", "Color:00:100", "IS-IS path"]]}}
    mark: {"r1 BGP routes from r5": {"192.168.3.0/24": {color: info}}}
  - caption: "Task 2: r1 matches that color and sets sr-te color 100. The pair (next hop 10.255.0.5, color 100) names an active SR-TE policy, the color-100 policy to r5, so Gold resolves over it: 16006/16005 out eth2."
    tables: {"r1 BGP routes from r5": {set: [["192.168.3.0/24", "10.255.0.5", "Color:00:100", "color-100 policy"]]}}
    mark: {"r1 BGP routes from r5": {"192.168.3.0/24": {resolves over: ok}}, "what r1 can send over": {"color-100 policy": ok}}
  - caption: "Bulk, 192.168.2.0/24, has no color, so it keeps the IS-IS path: 16005 out eth1. One community splits two prefixes with the same next hop."
    mark: {"r1 BGP routes from r5": {"192.168.2.0/24": ok}, "what r1 can send over": {"IS-IS path": ok}}
```

## Color-based automated steering

You configure both halves of Automated Steering. On `r5`, you attach `Color:00:100` to Gold (`192.168.3.0/24`) on the way out. On `r1`, you match `00:100` on the way in and bind it to `sr-te color 100`.

Step through one Bulk packet and one Gold packet leaving r1 after both tasks.

```show
title: "Disjoint forwarding: Bulk (north, 16005) vs Gold (south, 16006/16005)"
text: Step through Bulk and Gold taking different planes to the same next hop. After Tasks 1 and 2, run Steady dual-path ping in Tests and use Live to watch Gold's two-label packets crossing r1–r4.
live: {link: "r1:eth2", filter: "mpls", match: "Echo", label: "Gold [16006/16005]", color: "#2b8a3e"}
simulate:
  - caption: Bulk (192.168.2.0/24) carries no color, so r1 resolves it over the plain IGP path to 10.255.0.5. It leaves eth1 with r5's Node-SID 16005 and crosses the north plane.
    send:
      - {path: [h1, r1, r2, r3, r5, h2], label: "Bulk: [16005] (north)", color: "#e8590c", pdu: {proto: MPLS + IPv4, labels at r1: "16005", destination: 192.168.2.10, BGP color: none}, tag: [labels at r1, BGP color]}
  - caption: Gold (192.168.3.0/24) arrived with Color:00:100, and r1's route-map bound it to sr-te color 100. The policy (10.255.0.5, 100) is up, so Gold leaves eth2 with 16006 over 16005 and crosses the south plane, with the same BGP next hop.
    send:
      - {path: [h1, r1, r4, r6, r5, h3], label: "Gold: [16006, 16005] (south)", color: "#2b8a3e", pdu: {proto: MPLS + IPv4, labels at r1: "16006, 16005", destination: 192.168.3.10, BGP color: "100"}, tag: [labels at r1, BGP color]}
```

**Predict.** Once both tasks are done, you'll compare frame lengths in **Capture** (preset **MPLS**) on `r1–r2` and on `r1–r4`. Both carry a standard 64-byte Internet Control Message Protocol (ICMP) echo request from `h1`. Will Gold frames on `r1–r4` be the same length as Bulk frames on `r1–r2`? If not, by how many bytes will they differ, and why?

**Task 1.** On `r5`, build an outbound BGP route-map toward `r1` (`10.255.0.1`). It matches `192.168.3.0/24` and attaches Color Extended Community `00:100`. `192.168.2.0/24` stays uncolored:

```on:r5
configure terminal
ip prefix-list GOLD seq 10 permit 192.168.3.0/24
route-map COLOR-OUT permit 10
 match ip address prefix-list GOLD
 set extcommunity color 00:100
exit
route-map COLOR-OUT permit 20
exit
router bgp 65000
 address-family ipv4 unicast
  neighbor 10.255.0.1 route-map COLOR-OUT out
 exit-address-family
exit
end
```

```vendors
ios-xr:
  cmd: |
    extcommunity-set opaque GOLD-COLOR
      100
    end-set
    route-policy COLOR-OUT
      if destination in (192.168.3.0/24) then
        set extcommunity color GOLD-COLOR
      endif
      pass
    end-policy
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
```

**Task 2.** On `r1`, build an inbound route-map for routes from `r5` (`10.255.0.5`). It matches Color Extended Community `00:100` and applies `set sr-te color 100`, which binds those routes to the color-100 SR-TE policy:

```on:r1
configure terminal
bgp extcommunity-list standard GOLD-COLOR permit color 00:100
route-map STEER-SRTE permit 10
 match extcommunity GOLD-COLOR
 set sr-te color 100
exit
route-map STEER-SRTE permit 20
exit
router bgp 65000
 address-family ipv4 unicast
  neighbor 10.255.0.5 route-map STEER-SRTE in
 exit-address-family
exit
end
```

Look at the BGP attribute on `r1`, then at both routes in its Routing Information Base (RIB) and Forwarding Information Base (FIB):

```on:r1
show bgp ipv4 unicast 192.168.3.0/24
show ip route 192.168.3.0/24
show ip route 192.168.2.0/24
```

```vendors
ios-xr:
  cmd: |
    show bgp ipv4 unicast 192.168.3.0/24
    show cef 192.168.3.0/24 detail
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
```

Both routes still show BGP next hop `10.255.0.5`. Yet they resolve onto different interfaces and MPLS label stacks:

```text
Routing entry for 192.168.3.0/24
  Known via "bgp", distance 200, metric 0, best
    10.255.0.5 (recursive), weight 1
  *   10.0.2.1, via eth2, label 16006/16005, weight 1

Routing entry for 192.168.2.0/24
  Known via "bgp", distance 200, metric 0, best
    10.255.0.5 (recursive), weight 1
  *   10.0.1.1, via eth1, label 16005, weight 1
```

Now run **Steady dual-path ping (h1 → h2 & h3, 30 s)** from **Tests**. Open **Flows** to watch Bulk go north and Gold go south at the same time. Then open **Capture** (preset **MPLS**) on `r1–r4`:

```text
Frame 1: 106 bytes on wire (848 bits)
MultiProtocol Label Switching Header, Label: 16006, Exp: 0, S: 0, TTL: 63
MultiProtocol Label Switching Header, Label: 16005, Exp: 0, S: 1, TTL: 63
Internet Protocol Version 4, Src: 192.168.1.10, Dst: 192.168.3.10
```

### What happened

Start with BGP. In `show bgp ipv4 unicast 192.168.3.0/24`, **`Extended Community: Color:00:100`** confirms that `r5` tagged Gold. In `show ip route`, both prefixes still resolve through **`10.255.0.5 (recursive)`**. Yet `192.168.3.0/24` installs `* 10.0.2.1, via eth2, label 16006/16005`, while `192.168.2.0/24` keeps `* 10.0.1.1, via eth1, label 16005`.

Now the frame sizes. Each MPLS shim header is **4 bytes** (RFC 3032 §2.1). A standard 64-byte ping is `98` bytes bare: `14` of Ethernet, `20` of Internet Protocol version 4 (IPv4) and `64` of ICMP. With one label it measures **`102` bytes** on `r1–r2`. With two labels it measures **`106` bytes** on `r1–r4`: `16006` with `S: 0` (another label follows), then `16005` with `S: 1` (Bottom of Stack, IPv4 next). Neither `r4` nor `r6` needed any traffic-engineering config.

Now think about the next Gold customer. On the egress router you would add one line to the prefix list. On the headend, and on any other one with the same route-map and a color-100 policy, you would add nothing. That is the return on this lab's extra configuration. For two prefixes and one headend, a static route would have been less work.

Notice also that an SR Policy steers **one way**: it is identified by its headend, color and endpoint (RFC 9256 §2.1). The replies from `h3` still travel north (`r5–r3–r2–r1`, label `16001`), because `r5` has no SR-TE policy of its own back toward `r1`.

Step through the frame sizes you captured and the path the replies take.

```show
title: 102 bytes north, 106 bytes south, replies north
text: Step through one Bulk and one Gold echo request, then Gold's reply.
simplifies: Frame sizes are for a standard 64-byte ping. r5 has no SR policy of its own.
tables:
  "Frames on r1's links":
    columns: [traffic, link, labels, frame size]
    rows: []
simulate:
  - caption: Bulk's echo request leaves eth1 with one label, 16005. 98 bytes bare plus 4 is 102.
    send: [{path: [h1, r1, r2], label: "16005", color: "#e8590c"}]
    tables: {"Frames on r1's links": {set: [[Bulk, "r1–r2", "16005", "102 bytes"]]}}
  - caption: Gold's echo request leaves eth2 with two labels, 16006 then 16005. 98 plus 8 is 106.
    send: [{path: [h1, r1, r4], label: "16006 · 16005", color: "#2b8a3e"}]
    tables: {"Frames on r1's links": {set: [[Gold, "r1–r4", "16006, 16005", "106 bytes"]]}}
  - caption: h3's reply follows r5's own routing, the IGP path north with r1's Node-SID. A policy is identified by its headend, color and endpoint, so it steers one way.
    send: [{path: [h3, r5, r3, r2, r1, h1], label: "reply 16001", color: "#c2255c"}]
```

<details class="deeper"><summary>Going deeper: the color on the wire, byte by byte, and multiple colors</summary>

In Gold's BGP UPDATE, the Color Extended Community is one 8-byte entry in the Extended Communities
path attribute (type code 16): `03 0b 00 00 00 00 00 64`.

| Bytes | Field | Value |
|---|---|---|
| `03` | Type | Transitive, opaque (`0x03`): it crosses Autonomous System (AS) boundaries unless someone strips it |
| `0b` | Sub-Type | Color |
| `00 00` | Flags | top two bits are C and O, here `00`; the other 14 bits are unassigned |
| `00 00 00 64` | Color | 100 |

A route may carry several colors. RFC 9256 §8.4.1 says the headend uses the valid policy with the
**highest** matching color; the next highest is used if that policy isn't valid. That gives a route a built-in second choice,
such as "low delay, or else the north plane".

Color and next hop together are the key. Gold and Bulk both name next hop `10.255.0.5`, so the
color is the only thing that separates them. If `r5` changed Gold's next hop to another loopback,
`r1` would look for a policy to *that* endpoint instead.

</details>

<details class="deeper"><summary>Going deeper: where the color came from, and which RFC defines what</summary>

**The first job was different.** The Color Extended Community was defined in April 2009 by P. Mohapatra
and E. Rosen of Cisco, before segment routing. It let a BGP speaker say which *tunnel encapsulation* it expects
for the customer prefixes it advertises
([RFC 5512 §4.3.1](https://www.rfc-editor.org/rfc/rfc5512.html#section-4.3.1)). SR policies later used
the same tag to pick a path.

**Three RFCs share it today:**

- **RFC 9012** (April 2021) defines the 8-byte format and replaces RFC 5512. It defines no flags, so a
  sender sets them to zero.
- **RFC 9256** (July 2022) says what a headend does with a color.
- **RFC 9830** (September 2025) updates RFC 9012 and gives the first two flag bits their meaning. It
  also defines how BGP can deliver the *policies* themselves to a headend
  ([RFC 9830 §1, §3](https://www.rfc-editor.org/rfc/rfc9830.html#section-1)).

Keep the last two uses of BGP apart. In this lab BGP carries the *request* (a colored route), and you
typed the policy on the headend yourself. With RFC 9830, a controller could send the policy over BGP as well.

</details>

<details class="deeper"><summary>Going deeper: FRR 10.4 BGP color steering and CO-bit syntax</summary>

- **Explicit `set sr-te color` on the headend:** RFC 9256 §8.4 lists three conditions for automated steering: a route with next hop N and color C, a valid policy `(C, N)`, and "a BGP policy that matches on the Color Extended community C and allows its usage as SLA steering information".
  - **In FRR.** FRR 10.4 makes that third condition an explicit step. `bgpd` stores `Color:00:100` as soon as it arrives. But it sets `srteColor` on the next hop it sends to Zebra only when an inbound route-map runs `set sr-te color <N>` (here after a `match extcommunity <list>`). This is read in the 10.4.1 source, not run.
  - **What follows.** On FRR an unexpected color does nothing until a route-map uses it. Don't assume that every router in your network is this strict; the Security lens says to strip colors at the edge.
- **What the source does with the CO bits:** We read the FRR 10.4.1 code for this and didn't run it. The steering lookup uses only the 32-bit color and the next hop, and needs an exact match. If there is none, it goes on to the normal route ([zebra_nhg.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_nhg.c), [bgp_ecommunity.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_ecommunity.c)). So expect every CO value to act like the default here, whatever the community says. The bits still matter to other headends that receive the route.
- **Strict 2-digit Color-Only (CO) syntax:** FRR 10.4 enforces the 2-bit CO field (RFC 9830 §3) as two binary digits (`00:100`, `01:100`, `10:100`, `11:100`). Typing `set extcommunity color 0:100` fails the YANG (Yet Another Next Generation) data model's validation.

</details>

```quiz
question: "Gold and Bulk share BGP next hop 10.255.0.5. What makes r1 forward them on different planes?"
choices:
  - text: "Gold carries Color:00:100, which r1 maps to sr-te color 100, so it resolves over policy (10.255.0.5, 100)"
    correct: true
    why: "Automated steering keys on next hop plus color. Bulk has no color, so it resolves over IS-IS."
  - text: "Different BGP local preference on the two routes"
    why: "Local preference picks between routes for the same prefix; here each prefix has one route and the difference is in resolution."
  - text: "r4 and r6 recognize Gold packets and route them south"
    why: "r4 and r6 have no SR-TE config; r1 pushes the south labels."
```

```quiz
question: "Why are Gold frames on r1–r4 4 bytes longer than Bulk frames on r1–r2?"
choices:
  - text: "Gold carries two 4-byte MPLS labels (16006, 16005); Bulk carries one (16005)"
    correct: true
    why: "Each label stack entry is 4 bytes; 98 + 8 = 106 against 98 + 4 = 102."
  - text: "The Color community is carried in each packet"
    why: "Color lives only in BGP; packets never carry it."
  - text: "Gold uses a larger ping size"
    why: "Both use the standard 64-byte ping; the only difference is the label count."
```

```quiz
question: "Gold's replies from h3 travel north. What would make them take the south plane too?"
choices:
  - text: "A policy on r5 toward 10.255.0.1 and a color on h1's prefix as r1 advertises it"
    correct: true
    why: "A policy is identified by its headend, color and endpoint, so it steers one way. The reverse direction needs its own headend (r5), its own policy and its own steering."
  - text: "Nothing more: replies follow the request's path"
    why: "IP routing is per-direction; r5 routes replies by its own tables."
  - text: "A higher preference on r1's PRIMARY path"
    why: "Preference only affects r1's choice for r1's outbound traffic."
```

## Summary

- A policy moves no traffic on its own. A route has to ask for it, and the color community is that request.
- The egress router tags a BGP route with a color, and the headend matches color and next hop to a policy. The core never sees the color.
- You decide what a color means. Both ends must use the same list, because a wrong number raises no alarm.
- The two CO bits say what the headend tries when the exact policy is down. Every value ends at the ordinary IGP path.
- To refuse the IGP path you need drop-upon-invalid, which is a setting on the policy. The FRR 10.4 guide lists no command for it.
- FRR uses a color only after an inbound route-map on the headend sets it for traffic engineering.
- A policy steers one way, so replies follow the IGP path unless the other end has its own policy.
- You colored Gold on r5 and matched it on r1. Bulk then crossed the north plane with one label, and Gold the south plane with two.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Color Extended Community | An 8-byte BGP tag that says which kind of path a route asks for | Concepts for this lab |
| Color-Only (CO) bits | Two flag bits that say what to try when no policy matches next hop and color | Concepts for this lab |
| Null endpoint | The address 0.0.0.0 or ::, used by a policy that has a color but no particular destination | Concepts for this lab |
| Automated steering | The headend sends a colored route over the policy that matches its next hop and color | Concepts for this lab |
| Drop-upon-invalid | A policy setting that discards traffic instead of letting it use another path | Concepts for this lab |
| Transitive | The community crosses Autonomous System boundaries unless someone strips it | Going deeper: the color on the wire, byte by byte, and multiple colors |
| Headend | The router that holds the policy and pushes the labels | Scenario |
| Service Level Agreement (SLA) | The promise about a service that a silent fallback could break | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-traffic-engineering-color-steering
```

## Security lens

- Color Extended Communities (`0x030b`) are transitive opaque BGP communities. If an external BGP (eBGP) peer may send any Color community it likes, an outsider can tag bulk prefixes with `Color:00:100` and hijack capacity on your premium Gold SR-TE tunnels.
- The other way round: stripping or rewriting Color communities on a route reflector silently drops Gold traffic back onto the uncolored shortest path, breaking its SLAs.
- Notice it: `show bgp ipv4 unicast <prefix>` shows an unexpected `Color:` extended community, or `show ip route <prefix>` shows `eth1` (single label) instead of `eth2` (stacked labels).
- Stop it: strip all Color Extended Communities at every untrusted eBGP ingress boundary with an inbound route-map, and only attach colors inside your own Autonomous System (AS).

## Further consideration

1. **Fallback vs strict SLA (CO-bits `00` / `01` / `10`):** When policy `<color 100, endpoint r5>` goes down, default `CO=00` falls back to the IGP shortest path (`r1–r2–r3–r5`). For traffic with a strict regulatory or latency contract, what do `CO=01` / `CO=10` (RFC 9256 §8.8.1) and a null-endpoint (`0.0.0.0`) policy add, and why do you still need drop-upon-invalid (§8.2) to prevent silent SLA violations?
2. **Static SR-TE policies vs Flexible Algorithm (Flex-Algo):** Explicit segment lists work well for a handful of high-value flows. But per-pair `<headend, endpoint>` policies across 500 PEs come to `250,000` policies. When should you solve intent-based path separation with Flex-Algo (RFC 9350) instead of explicit SR-TE policies?

## Reference

- [RFC 9256 §8.4, §8.4.1, §8.8.1](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.4): Color-based automated steering, the highest color wins when a route carries several (§8.4.1), and Color-Only (CO) types
- [RFC 9256 §8.2](https://www.rfc-editor.org/rfc/rfc9256.html#section-8.2), [§10](https://www.rfc-editor.org/rfc/rfc9256.html#section-10): drop-upon-invalid, and what a wrong color can do
- [RFC 5512 §4.3.1](https://www.rfc-editor.org/rfc/rfc5512.html#section-4.3.1): the first definition of the Color Extended Community, April 2009; obsoleted by RFC 9012
- [RFC 9012 §4.3](https://www.rfc-editor.org/rfc/rfc9012.html#section-4.3): BGP Tunnel Encapsulation Attribute — Color Extended Community (`0x030b`)
- [RFC 9830 §3](https://www.rfc-editor.org/rfc/rfc9830.html#section-3): the C and O bits in the Color Extended Community flags, Color-Only types 0–3
- [RFC 9830 §1](https://www.rfc-editor.org/rfc/rfc9830.html#section-1): Advertising Segment Routing Policies in BGP, September 2025
- FRR 10.4.1 source, read but not run for the CO bits: [zebra/zebra_nhg.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/zebra/zebra_nhg.c), [bgpd/bgp_ecommunity.c](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_ecommunity.c); [FRR 10.4.1 pathd guide](https://github.com/FRRouting/frr/blob/frr-10.4.1/doc/user/pathd.rst): the policy commands that exist
- [RFC 3032 §2.1](https://www.rfc-editor.org/rfc/rfc3032.html#section-2.1): the 4-byte MPLS label stack entry and the S bit
- [RFC 9350](https://www.rfc-editor.org/rfc/rfc9350.html): IGP Flexible Algorithm
- [FRR BGP Route-Map documentation](https://docs.frrouting.org/en/latest/bgp.html): `set extcommunity color`, `bgp extcommunity-list`, and `set sr-te color`
