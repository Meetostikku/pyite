# Programming a uDT6 decapsulation micro-SID on r5

## Scenario

All five routers (`r1`–`r5`) now advertise Format 32-bit Block / 16-bit uSID (F3216) micro-Segment Identifier (uSID) locators in Intermediate System to Intermediate System (IS-IS) and have `/48` `uN` shift-and-forward routes programmed in Linux. When a packet carrying `fc00:0:2:3:5:fe06::` reaches `r5`, its destination will have shifted to `fc00:0:5:fe06::`. In this lab you program a more-specific `/64` **`uDT6`** decapsulation Segment Identifier (SID) on `r5` so `r5` terminates the tunnel and delivers the inner packet to `h2`.

| Node | Role | `/48` `uN` route | `/64` `uDT6` route |
|------|------|------------------|--------------------|
| `r2`, `r3` | North transit | `fc00:0:2::/48`, `::3::/48` | — |
| `r5` | East edge (egress) | `fc00:0:5::/48` (`uN` shift) | `fc00:0:5:fe06::/64` (`uDT6` decap) |
| `h2` | Site B host | — | `2001:db8:2::10/64` behind `r5 eth3` |

## Concepts for this lab

The previous lab deployed F3216 NEXT Compressed SID (NEXT-C-SID) locators and `/48` `uN` shift-and-forward routes on `r1`–`r5`. This lab adds the egress `/64` `uDT6` decapsulation function on `r5` and explains how longest-prefix match and Global versus Local ID Blocks prevent collisions; for the full compression walkthrough, see `srv6-reading-usid-compression`.

### How `/64` `uDT6` beats `/48` `uN` by longest-prefix match

After `r2` and `r3` each shift the carrier left by 16 bits, the packet arrives at `r5` with Internet Protocol version 6 (IPv6) destination **`fc00:0:5:fe06::`**. Two overlapping Segment Routing over IPv6 (SRv6) routes on `r5` match that address: the `/48` `uN` route `fc00:0:5::/48` (which shifts left 16 bits and forwards again) and the `/64` **`uDT6`** route **`fc00:0:5:fe06::/64`** (which decapsulates the outer IPv6 header and looks up the inner IPv6 destination in `r5`'s `default` Virtual Routing and Forwarding, VRF, table `254`).

```mermaid
flowchart TD
  P["Packet arrives at r5<br/>dst = fc00:0:5:fe06::"] --> LPM{"Longest-prefix match<br/>in IPv6 FIB"}
  LPM -->|"/48 only (no uDT6)"| S["uN shift → fc00:0:fe06::<br/>No route → DROP"]
  LPM -->|"/64 beats /48"| D["uDT6 decap → lookup 2001:db8:2::10<br/>Forward out eth3 to h2"]
```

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

By ordinary IPv6 Longest-Prefix Match (LPM), `/64` beats `/48` automatically: no special flag in the packet is required. Instead of shifting `fe06` into Slot 1 (which would produce an unroutable `fc00:0:fe06::` address and drop the packet), `r5` executes `End.DT6` (Request for Comments, RFC 8986 §4.6):

1. If a Segment Routing Header (SRH) is present, `Segments Left` must be 0 (there is none here).
2. The header after the outer IPv6 header must be IPv6 (`Next Header` 41); anything else is dropped.
3. `r5` removes the 40-byte outer IPv6 header.
4. It looks up the inner destination `2001:db8:2::10` in table `254` (`main`, the table of the default VRF) and forwards out `eth3` to `h2`, decrementing the inner Hop Limit as any router does.

**`uDT6` and `End.DT6` are the same job.** `uDT6` is FRR's name for `End.DT6` on a uSID locator. FRR gives it its own behavior code, 62 instead of 18 (`SRV6_ENDPOINT_BEHAVIOR_END_DT6_USID` in `lib/srv6.h`), which Border Gateway Protocol (BGP) puts in the Prefix-SID attribute when it exports a VRF from a uSID locator (`bgpd/bgp_mplsvpn.c`). RFC 9800 §4 explains why no new "compressed" decapsulation is needed: a decapsulation SID is always the last one in the list, so it can simply be the last uSID in a carrier. In the kernel it is a plain `seg6local action End.DT6`.

**Why a `/64` and not a `/128`.** It is the same idea as the combined **Global + Local** entry RFC 9800 §5.3 describes for NEXT-C-SID SIDs: one route that matches a global uSID (`0005`, "go to `r5`") followed by a local one (`fe06`, "then decapsulate"), so `r5` needs a single lookup. Its length is block + node + function: 32 + 16 + 16 = 64.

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

### Global ID Block (GIB) versus Local ID Block (LIB)

Why must `fe06` never be assigned as a router's node ID in the same `fc00:0::/32` block? If another router owned `fc00:0:fe06::/48` while `r5` used `fe06` as a local function, a missing `/64` route on `r5` would silently misroute traffic to that remote router instead of dropping it, and packet decoders could not tell a node hop from a local service function.

RFC 9800 §5 lets a deployment split the 16-bit space into a **Global ID Block (GIB)**, values that mean the same node on every router, and a **Local ID Block (LIB)**, values that mean something only on the router that owns them. The RFC leaves the boundaries to the implementation. FRRouting (FRR) 10.4's `usid-f3216` format sets these defaults (`zebra/zebra_srv6.h`):

| Range | FRR name | Used for |
|---|---|---|
| `0x0001–0xDFFF` | GIB | domain-wide `uN` node IDs (`0001`–`0005` here) |
| `0xE000–0xFDFF` | LIB, dynamic part | SIDs daemons allocate on their own, such as Border Gateway Protocol (BGP) Virtual Private Network (VPN) `uDT4`/`uDT6` and IS-IS adjacency `uA` SIDs |
| `0xFE00–0xFEFF` | Explicit LIB | SIDs configured by value, such as `static-sids` |
| `0xFFF0–0xFFF7` | Wide LIB | functions wider than 16 bits |

Zebra refuses an explicitly configured uSID function that falls outside the explicit ranges (`zebra/zebra_srv6.c`), which is why this lab uses `fe06`. FRR's own `static-sids` examples use `fe01`–`fe04` the same way.

Step through the collision the ranges prevent, using a made-up wrong node ID on r4.

```show
title: Why fe06 must never be a node ID
text: Step through what happens if r4 were wrongly given node uSID fe06 and r5's /64 route were missing.
tables:
  "16-bit uSID ranges":
    columns: [range, used for]
    rows:
      - ["0x0001–0xDFFF", "GIB: node uN (0001–0005)"]
      - ["0xE000–0xFDFF", "dynamic LIB: BGP, IS-IS functions"]
      - ["0xFE00–0xFEFF", "explicit LIB: static-sids (fe06)"]
simulate:
  - caption: Suppose an operator broke the rule and gave r4 the node locator fc00:0:fe06::/48. IS-IS floods it, so every router now has a route to it.
    ports: {r4:eth2: {text: "uN fe06 (wrong)", tone: bad}}
  - caption: "r5's /64 uDT6 route is missing, so r5 shifts fc00:0:5:fe06:: to fc00:0:fe06::, which now matches r4's /48."
    send: [{path: [r3, r5, r4], label: "fc00:0:fe06::", color: "#e8590c", pdu: {proto: IPv6, Dst: "fc00:0:fe06::", Active uSID: fe06}, tag: [Dst]}]
  - caption: Traffic meant for h2 is quietly sent to r4 instead of being dropped. Keeping fe06 inside the explicit LIB means no router can own it, so the mistake shows up as a drop.
    send: [{path: [r4, r1], label: "misrouted", color: "#e8590c", drop: "wrong router"}]
```

### Reading `ip -6 route show` on `r5`

After Task 1, `ip -6 route show` on `r5` displays both overlapping prefixes side by side: `fc00:0:5::/48` with `action End flavors next-csid lblen 32 nflen 16` (`proto isis`), and `fc00:0:5:fe06::/64` with `action End.DT6 table main` (`proto 196`; `main` is iproute2's name for table 254). The `grep` also shows two `/64` `End.X` routes with the `next-csid` flavor: the `uA` adjacency SIDs IS-IS allocated (`fc00:0:5:e000::`, `fc00:0:5:e001::`). The `proto` number records which program installed a route: FRR's Zebra marks routes from its static daemon with 196 (`RTPROT_ZSTATIC` in `zebra/rt_netlink.h`), and `iproute2` prints a name only for numbers it knows, such as `isis` for 187. Together they let `r5` act as a `uN` transit shifter for any other trailing uSID while terminating `fe06` locally into table `254`.

## Before you start

- `srv6-usid-f3216-locator`: F3216 NEXT-C-SID locators and `/48` `uN` shift-and-forward routes on `r1`–`r5`.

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
fc00:0:5:fe06::/64 nhid 41  encap seg6local action End.DT6 table main dev lo proto 196 metric 20 pref medium
fc00:0:5::/48 nhid 30  encap seg6local action End flavors next-csid lblen 32 nflen 16 dev lo proto isis metric 20 pref medium
```

### What happened

Without the `/64` route, `r5` would have matched `fc00:0:5::/48` (`uN`), shifted `fe06` into the node slot (`fc00:0:fe06::`), found no route for `fc00:0:fe06::/48`, and dropped the packet. Installing `fc00:0:5:fe06::/64` overrides `/48` via LPM and terminates the uSID tunnel cleanly into `r5`'s `main` table (254).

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

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-usid-udt6-decap
```

## Security lens

- Because `fc00:0:5:fe06::/64` decapsulates any arriving outer IPv6 packet into `r5`'s `default` routing table, any external host that can reach `fc00:0:5:fe06::` can inject spoofed inner IPv6 traffic straight toward `h2`.
- Notice it: `show segment-routing srv6 sid` and `ip -6 route show | grep seg6local` list every active decapsulation prefix on `r5`.
- Stop it: block external packets targeting `fc00:0::/32` at all untrusted edge interfaces and reserve static `uDT6` functions for isolated VRFs rather than the global table when serving tenants.

## Further consideration

1. Why do uSID deployments split the 16-bit space into a GIB (`0x0001–0xDFFF`) for node `uN` SIDs and a LIB (`0xE000–0xFFFF`) for local functions like `uDT6`?
2. What would happen if an operator accidentally assigned node ID `fe06` to a router in the same `fc00:0::/32` block while `r5` used `fe06` as a local `uDT6` function?

## Reference

- [Request for Comments (RFC) 9800 §4, §4.1](https://www.rfc-editor.org/rfc/rfc9800#section-4.1): NEXT-C-SID, and why decapsulation behaviors need no compressed flavor
- [RFC 9800 §5–§5.3](https://www.rfc-editor.org/rfc/rfc9800#section-5.3): GIB and LIB, global and local C-SIDs, combined Global + Local FIB entries
- [RFC 8986 §4.6](https://www.rfc-editor.org/rfc/rfc8986#section-4.6): `End.DT6`
- [RFC 9800 §4.1.1](https://www.rfc-editor.org/rfc/rfc9800#section-4.1.1): End with NEXT-CSID, shifting the destination address left by one C-SID (figures)
- [FRRouting 10.4 static documentation, SRv6 Static SIDs](https://docs.frrouting.org/en/latest/static.html): `static-sids`, `sid … behavior uDT6 vrf`, a VRF is required for `uDT4`/`uDT6`/`uDT46`
- [FRR 10.4 source, `zebra/zebra_srv6.h`, `zebra/zebra_srv6.c`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_srv6.h): `usid-f3216` LIB, explicit LIB and wide LIB defaults; explicit functions must fall in the explicit ranges
- [FRR 10.4 source, `lib/srv6.h`](https://github.com/FRRouting/frr/blob/stable/10.4/lib/srv6.h): behavior codes (`End.DT6` 18, `uDT6` 62, `uN` 43)
- [FRR 10.4 source, `bgpd/bgp_mplsvpn.c`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_mplsvpn.c): BGP advertises the uSID codes (`END_DT4_USID`, `END_DT6_USID`, `END_DT46_USID`) for VRFs exported from a uSID locator
- [FRR 10.4 source, `zebra/rt_netlink.h`](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/rt_netlink.h): `RTPROT_ZSTATIC 196`, `RTPROT_ISIS 187`
