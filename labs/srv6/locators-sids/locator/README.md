# The SRv6 locator: encoding instructions in IPv6

## Introduction

**What SRv6 is.** Segment Routing over IPv6 (SRv6) writes a packet's path, and what each router on
it should do, as Internet Protocol version 6 (IPv6) addresses.

**The problem.** Multiprotocol Label Switching (MPLS) forwards packets by short labels instead of addresses. Segment Routing over MPLS (SR-MPLS) already removed the Label Distribution Protocol (LDP) sessions that handed those labels out. Yet every core router still keeps a separate label table, the Label Forwarding Information Base (LFIB), next to its Internet Protocol (IP) routing table.

Each MPLS label is only 20 bits wide. That limits what one instruction can say, so complex policies need deeper stacks of labels. And labels only help where MPLS is switched on. A server or an IPv6 network that doesn't run it can't take part.

**The fix.** SRv6 drops the label table and does segment routing with plain IPv6 forwarding (Request for Comments (RFC) 8402 §3; RFC 8986 §3). Instead of pushing 20-bit labels, the sender writes each instruction into a 128-bit IPv6 address. Such an address is called a **Segment Identifier (SID)**.

Think of a SID as a street address plus a delivery note. The postal network reads only the street and building to reach the door. Only the building reads the note ("hand to unit 3" or "out the back gate"). In the same way, transit routers don't even need to know SRv6 exists. They forward a SID by ordinary IPv6 Longest-Prefix Match (LPM), like any other address.

**What you pay for it.** One forwarding table is simpler to run than two, but the instructions are bigger, and they're now ordinary reachable addresses. A SID can be reached by anyone with a route to it, unless you filter. That's why the choice of prefix in this lab is a security decision as well as an addressing one.

**Where it came from.** `srv6-primer` tells the full story. In short: a 2016 requirements document,
RFC 7855, asked for segment routing in two versions from the start, one on MPLS and one on IPv6 with
a new kind of header ([RFC 7855 §2](https://www.rfc-editor.org/rfc/rfc7855.html#section-2)). The
IPv6 version got its header in RFC 8754 (March 2020) and its instruction set, including the SID
layout this lab configures, in RFC 8986 (February 2021).

**Where it's used today.** RFC 8986 reports one mobile service provider's commercial deployment,
across more than 1,000 commercial routers and 1,800 white-box routers
([§3.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.2)). A deployment list kept as an
Internet-Draft until April 2022 adds SoftBank's nationwide network, built for its 5G rollout, and
Iliad's nationwide mobile network in Italy
([draft-matsushima-spring-srv6-deployment-status-15](https://www.ietf.org/archive/id/draft-matsushima-spring-srv6-deployment-status-15.txt)).

**Where this lab fits.** This is the module's first hands-on lab, and the first of three in the
`srv6-locators-sids` series. Here you only carve out each router's locator.
`srv6-locators-sids-isis-sids` then advertises SIDs from it in Intermediate System to Intermediate
System (IS-IS), and `srv6-locators-sids-srh-forwarding` steers packets through them with the Segment
Routing Header (SRH).

## Before you start

- `srmpls-segment-routing-php-flags`: segment routing with labels, and how a segment names a forwarding instruction.
- `isis-fundamentals-below-ip-three-way`: how the link-state routing protocol used here builds an IPv6 routing table.
- IPv6 addressing in general: how to read a shortened address, what a prefix length such as /48 means, and how a router picks the longest matching prefix.

Confirm the baseline north path from `h1` (or click **Traceroute h1 → h2 (ICMPv6)** in **Tests**):

```bash on:h1
traceroute -6 -n -I -m 6 -q1 -w1 2001:db8:2::10
```

## Scenario

Four FRRouting (FRR) routers form an Internet Protocol version 6 (IPv6) diamond backbone between `h1` and `h2`. Intermediate System to Intermediate System (IS-IS) Level 2 is already up, and `h1` reaches `h2` over the cheaper north path (`r1–r2–r4`, metric 20 versus 40 south). No Segment Routing over IPv6 (SRv6) is configured yet; in this lab you carve out each router's SRv6 locator, the prefix its instructions will be numbered from. You do it in Zebra, FRR's central routing manager.

| Node | Role | Loopback | SRv6 locator |
|------|------|----------|--------------|
| `h1`, `h2` | Site A / Site B hosts | — | — |
| `r1` | West edge | `2001:db8:ffff::1/128` | `fc00:0:1::/48` |
| `r2` | North transit (m10) | `2001:db8:ffff::2/128` | `fc00:0:2::/48` |
| `r3` | South transit (m20) | `2001:db8:ffff::3/128` | `fc00:0:3::/48` |
| `r4` | East edge | `2001:db8:ffff::4/128` | `fc00:0:4::/48` |

## Concepts for this lab

Everything you need for this first step is taught here. For the full walkthrough of SRv6 addressing, IS-IS advertisements and the Segment Routing Header (SRH), read `srv6-reading-sids-and-srh`.

### The 128-bit SID layout (`LOC:FUNCT:ARG`)

RFC 8986 §3.1 splits every SID into three parts: the **Locator (`LOC`)**, the **Function (`FUNCT`)** and an optional **Argument (`ARG`)**. The Locator splits again, into a **Block** shared by the whole domain and a **Node** part for one router:

```mermaid
block-beta
  columns 4
  A["Locator Block (32 b)<br/>fc00:0000"]:1
  B["Locator Node (16 b)<br/>0002"]:1
  C["Function (16 b)<br/>0001"]:1
  D["Argument / 0 (64 b)<br/>0000:0000:0000:0000"]:1
```

Take a real SID on `r2`, **`fc00:0:2:1::`**. Written out in full it is `fc00:0000:0002:0001:0000:0000:0000:0000`. Each slice has its own job.

**The Locator** (`fc00:0:2::/48`, 48 bits) is the routable IPv6 prefix that `r2` owns. Its top 32 bits, the **Locator Block** (`fc00:0000`), are the same across the whole SRv6 domain. That lets a border router summarize or filter every SID with one prefix rule. The next 16 bits, the **Locator Node** (`0002`), identify `r2`.

Every core router installs one `/48` route for `r2`. So the core Forwarding Information Base (FIB) holds one entry for `r2`, however many local SIDs `r2` creates (16 function bits leave room for 65,536). The standard leaves the split to you: it only says the parts must fit in 128 bits ([RFC 8986 §3.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.1)).

**The Function** (`0001`, 16 bits) is a local instruction number that means something only on `r2`. It is never advertised into the core as a prefix of its own. For example, `0000` (`fc00:0:2::`) can be `r2`'s node endpoint (`End`). `0001` (`fc00:0:2:1::`) can be a link cross-connect (`End.X`) or a Virtual Private Network (VPN) table lookup. The next lab teaches the first two.

Nothing in the number says which of these it is. The RFC calls the function opaque ([§3.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.1)), so the router has to announce the behavior next to the SID ([§3.2](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.2)). That announcement is the next lab's job. Here you only prepare the space the numbers come from.

**The rest.** The last 64 bits are zeros here, because `Argument-Bit-Len` is `0`. Compressed micro-SIDs later reuse those bits to pack several hops into one address (`srv6-usid-f3216-locator`). The price of all this room is header size: each uncompressed SID takes 16 bytes, where an MPLS label takes 4.

### Zebra's role as the local SID manager

Several FRR programs need SIDs from the same `/48` locator: the IS-IS daemon `isisd`, the Border Gateway Protocol (BGP) daemon `bgpd`, and static configuration. Two of them must never hand out the same SID. So one program owns the pool. **Zebra**, FRR's central routing manager, hands out SIDs from it when a daemon asks. Older FRR releases leased each daemon a **chunk** of the locator; FRR 10.4 allocates single SIDs, and the chunk list keeps saying `owner: system`. They talk over the Zebra Application Programming Interface (ZAPI).

The problem is the same as with parking permits: if two offices print them without talking to each other, two cars end up with the same space. With SIDs the result would be worse than an argument. One address can lead to only one instruction, so one service's packets would run the other's. A single owner prevents that, at the cost of making Zebra a step every SID has to pass through.

```mermaid
flowchart LR
  Z["Zebra<br/>Locator MAIN<br/>fc00:0:1::/48"] -->|allocates End / End.X| I["isisd<br/>(IS-IS)"]
  Z -->|allocates End.DT4 / DT6| B["bgpd<br/>(BGP)"]
  Z -->|programs local SIDs| K["Linux IPv6 FIB<br/>(seg6local)"]
```

Say you define `locator MAIN` with `prefix fc00:0:1::/48 block-len 32 node-len 16 func-bits 16`. Zebra checks that `block-len + node-len` equals the prefix length (`32 + 16 = 48`), and that the total fits in 128 bits. It also refuses more than 20 function bits. The FRR 10.4 source explains why: the BGP daemon mishandles longer ones when it packs SIDs into its VPN routes, so the limit is a temporary guard ([zebra_srv6_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_srv6_vty.c)).

It then creates a local pool marked `owner: system`. What the other routers learn from it is the **Predict** before Task 1.

Step through the locator pool on `r1` as Zebra manages it, from this lab into the next ones.

```show
title: Zebra keeps the locator; daemons ask it for SIDs
text: "Throwaway runs of the next labs, isis-sids and mpbgp-locator, on FRR 10.4: what Zebra's chunk list said once IS-IS, and then BGP, used the locator."
scene:
  - {type: terminal, host: "r2 (vtysh)", prompt: "r2#", from: "throwaway run of srv6-locators-sids-isis-sids, r2 after Task 1"}
  - type: table
    from: "throwaway runs of srv6-locators-sids-isis-sids (r2) and srv6-l3vpn-mpbgp-locator (pe2)"
simplifies: "The IS-IS and BGP steps happen in later labs; they're shown here so you can see where the pool goes. Different routers: r2 in one run, pe2 in the other."
tables:
  "who takes SIDs from MAIN":
    columns: [daemon, chunk owner shown, SIDs it holds]
    rows:
      - [zebra, "system", "the whole /48"]
simulate:
  - caption: "After this lab's Task 1 Zebra holds the locator alone. Its chunk list has one entry, the whole /48, owner system."
    mark: {"who takes SIDs from MAIN": {zebra: info}}
  - caption: "In isis-sids, IS-IS uses the locator: r2 advertises its End SID fc00:0:2:: and an End.X SID per link. Yet the chunk list is unchanged: owner system. FRR 10.4 gives daemons single SIDs from the pool, not chunks."
    run:
      cmd: show segment-routing srv6 locator MAIN detail
      out: |
        Name: MAIN
        Prefix: fc00:0:2::/48
        Block-Bit-Len: 32
        Node-Bit-Len: 16
        Function-Bit-Len: 16
        Argument-Bit-Len: 0
        Chunks:
        - prefix: fc00:0:2::/48, owner: system
      hl: {"owner: system": warn}
    tables: {"who takes SIDs from MAIN": {set: [[isisd, "(none)", "End fc00:0:2::, End.X ×3"]]}}
  - caption: "In mpbgp-locator, bgpd binds to MAIN on pe2. The chunk list still says owner system, and show bgp segment-routing srv6 prints an empty locator_chunks list. Zebra hands out each SID on request, so two daemons never get the same one."
    tables: {"who takes SIDs from MAIN": {set: [[bgpd, "(none)", "none until a VRF exports"]]}}
```

You also set `encapsulation source-address` to each router's loopback (`2001:db8:ffff::<i>`). A **headend** is the router that wraps a packet in an outer IPv6 header to send it into SRv6. When FRR is the headend, it stamps that loopback as the outer source address. Errors from the Internet Control Message Protocol for IPv6 (ICMPv6), such as Packet Too Big, then come back to the right router. A loopback stays reachable even if one of the router's interfaces fails.

What if you leave the source address out? RFC 8986 needs one but doesn't say how to pick it, beyond giving a loopback as the example ([§5.1](https://www.rfc-editor.org/rfc/rfc8986.html#section-5.1)). In the Linux source we read (6.8, not tested), the kernel then selects one of the router's addresses itself, based on the outgoing interface ([seg6_iptunnel.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_iptunnel.c)). Traffic can work, but the address in your captures may be a link address, and it may change with the path.

That also hurts filtering: RFC 8754's second line of defense accepts packets for a router's SIDs only from the domain's own address range, so sources have to be predictable ([§5.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.1)).

Step through why the outer source address matters, with a packet that turns out too big for a link.

```show
title: ICMPv6 errors return to the headend's loopback
text: Step through r1 encapsulating a packet with source 2001:db8:ffff::1 and an error coming back.
simplifies: The r2–r4 link is pictured with a small maximum transmission unit (MTU) to trigger the error; this lab doesn't encapsulate yet.
tables:
  "Outer IPv6 header from r1":
    columns: [field, value]
    rows:
      - [source address, "2001:db8:ffff::1"]
      - [destination, "an SRv6 SID on r4"]
simulate:
  - caption: r1 wraps h1's packet in an outer IPv6 header. Its source is r1's loopback, set by encapsulation source-address.
    send: [{path: [h1, r1, r2], label: "outer src 2001:db8:ffff::1", color: "#2b8a3e"}]
  - caption: The packet is too big for r2's link facing r4, so r2 drops it and sends ICMPv6 Packet Too Big to the outer source address.
    ports: {r2:eth2: {text: small MTU, tone: warn}}
    send: [{path: [r2, r4], label: "too big", color: "#2b8a3e", drop: "Packet Too Big"}]
  - caption: Because the source is r1's stable loopback, the error is routable and reaches r1, which can adjust. With an unroutable source it would be lost.
    send: [{path: [r2, r1], label: "ICMPv6 Packet Too Big", color: "#c92a2a"}]
```

### Reading `show segment-routing srv6 locator MAIN detail`

| Field | Meaning |
|---|---|
| `Name` / `Prefix` | Locator label (`MAIN`) and routable `/48` prefix owned by this router |
| `Block-Bit-Len` / `Node-Bit-Len` | Explicit split of the 48-bit Locator (`32` + `16` = `48`) |
| `Function-Bit-Len` / `Argument-Bit-Len` | Bits for local instruction numbers (`16`) and per-packet arguments (`0`; the remaining 64 bits are zero padding) |
| `Chunks` | Sub-prefixes leased out of the locator; `owner: system` means unallocated pool space owned by Zebra |

<details class="deeper"><summary>Going deeper: what a local SID becomes in the Linux kernel</summary>

A locator is only a plan until a daemon asks for SIDs. When `isisd` or `bgpd` gets a SID from
Zebra's pool, Zebra installs it in the kernel as an IPv6 route with a *lightweight tunnel*
attached: the route's destination is the SID (a `/128`, or the whole function prefix), and its
`encap seg6local action ...` part says what to run when a packet's destination matches it, such
as `End`, `End.X` with a next hop, or `End.DT6` with a table. That is why `ip -6 route` on a
router shows its own SIDs next to ordinary routes: in Linux, "executing a behavior" is just
longest-prefix match landing on a route whose action is not "forward".

Two kernel switches matter. `net.ipv6.conf.<interface>.seg6_enabled` (default 0) decides whether a
packet arriving on that interface may have its SRH processed when the node is the destination
(the kernel documentation: an SRH is present and the destination address is local). That means an
ordinary address of the node. In the
[6.8 source](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_local.c), a packet that matches a SID route never reaches
this check, so the switch neither enables nor protects the SIDs themselves. Headend
encapsulation is the mirror image: a route with `encap seg6 mode encap segs ...` wraps matching
packets, and the source address FRR configures with `encapsulation source-address` is the one the
kernel stamps in the outer header.

</details>

## Encoding instructions in an IPv6 address

Before IS-IS or BGP can hand out `End`, `End.X` or VPN service SIDs, Zebra needs two things on every router. One is the encapsulation source address. The other is the `MAIN` locator prefix, with explicit `32 / 16 / 16` bit lengths.

<details class="deeper"><summary>Going deeper: why SRv6 labs use fc00::/48 and explicit bit lengths</summary>

- **Address space:**
  - RFC 4193 reserves `fc00::/7` for Unique Local IPv6 Unicast Addresses (ULAs), which are not routable on the public Internet.
  - RFC 9602 (October 2024) later set aside `5f00::/16` just for SRv6 SIDs. Its stated goal is security: a range that openly means "SID" is easier to filter at domain borders, so a forgotten case is more likely to end in a drop than in a leak.
  - These labs use `fc00:0:<i>::/48` in every SRv6 series, so each node's locator is easy to recognize.
  - Strictly, RFC 4193 §3.1 only defines `fd00::/8`: the L bit set, a locally assigned prefix with a random 40-bit Global ID. `fc00::/8` is left for a future definition.
  - A short, readable prefix is fine in an isolated lab. RFC 9602 makes `5f00::/16` available for SIDs, and RFC 8986 §3.2 also shows operators using their own global prefixes.
- **FRR default bit split:** On FRR 10.4, a `/48` locator without `block-len`, `node-len` and `func-bits` gets `24 / 24 / 16 / 0`. Setting `block-len 32 node-len 16 func-bits 16` lines up with `fc00:0:<i>::/48` and with the 32/16-bit micro-SIDs of RFC 9800.

</details>

**Predict.** After you configure `locator MAIN` on all four routers in Zebra — before touching IS-IS — will `r1` have routes to `fc00:0:2::/48`, `fc00:0:3::/48`, or `fc00:0:4::/48`? Why or why not?

**Task 1.** Configure the SRv6 encapsulation source address (`2001:db8:ffff::<i>`) and locator `MAIN` (`prefix fc00:0:<i>::/48 block-len 32 node-len 16 func-bits 16`) on `r1`, `r2`, `r3`, and `r4`.

```on:r1
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::1
  exit
  locators
   locator MAIN
    prefix fc00:0:1::/48 block-len 32 node-len 16 func-bits 16
   exit
  exit
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    segment-routing srv6
     encapsulation source-address 2001:db8:ffff::1
     locators
      locator MAIN
       prefix fc00:0:1::/48
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
junos:
  cmd: |
    # Junos documents a /64 locator; it has no global encapsulation source-address statement
    set routing-options source-packet-routing srv6 locator MAIN fc00:0:1::/64
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/is-is/topics/example/isis-configuring-srv6-network-programming.html
sros:
  cmd: |
    # MD-CLI; an SR OS locator is a /64 or a /96
    configure router "Base" segment-routing segment-routing-v6 locator "MAIN" prefix ip-prefix fc00:0:1::/64
    configure router "Base" segment-routing segment-routing-v6 locator "MAIN" admin-state enable
  doc: https://documentation.nokia.com/sr/24-3/7x50-shared/segment-routing-pce-user/segment-rout-with-ipv6-data-plane-srv6.html
```

Apply the same block on `r2`, `r3`, and `r4`, substituting each router's number (`2`, `3`, `4`) in `source-address` and `prefix`:

```on:r2
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::2
  exit
  locators
   locator MAIN
    prefix fc00:0:2::/48 block-len 32 node-len 16 func-bits 16
   exit
  exit
 exit
exit
end
```

```on:r3
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::3
  exit
  locators
   locator MAIN
    prefix fc00:0:3::/48 block-len 32 node-len 16 func-bits 16
   exit
  exit
 exit
exit
end
```

```on:r4
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::4
  exit
  locators
   locator MAIN
    prefix fc00:0:4::/48 block-len 32 node-len 16 func-bits 16
   exit
  exit
 exit
exit
end
```

Check Zebra's locator table and `r1`'s IPv6 routing table:

```on:r1
show segment-routing srv6 locator MAIN detail
show ipv6 route fc00::/16
```

```vendors
ios-xr:
  cmd: show segment-routing srv6 locator MAIN detail
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/cisco8000/segment-routing-v6/srv6-config-guide-cisco8000.html
sros:
  cmd: show router segment-routing-v6 local-sid
  doc: https://documentation.nokia.com/acg/23-7-2/books/md-cli-part-i/m1235-srv6-for-vprn-md-cli.html
eos:
  cmd: show srv6 locator MAIN
  doc: https://www.arista.com/en/um-eos/eos-segment-routing-over-ipv6-srv6
```

```text
Name: MAIN
Prefix: fc00:0:1::/48
Block-Bit-Len: 32
Node-Bit-Len: 16
Function-Bit-Len: 16
Argument-Bit-Len: 0
Chunks:
- prefix: fc00:0:1::/48, owner: system
% Network not in table
```

### What happened

Zebra created `MAIN` with the exact `32 / 16 / 16 / 0` split (`LOC = 48 bits`, `FUNCT = 16 bits`). `Chunks` shows the whole `/48` owned by `system`. No daemon has asked for SIDs yet, but this line won't change when one does: FRR 10.4 hands out single SIDs, not chunks.

`show ipv6 route fc00::/16` answered `% Network not in table`, and `show ipv6 route` lists no `fc00` routes at all. Defining a locator does **not** advertise the `/48` into IS-IS, and it does **not** install routes to the other routers' locators. It only creates a local address pool inside Zebra.

The split is deliberate in the standards too. RFC 8986 leaves advertising the prefix to the routing protocol ([§3.3](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.3)), and a SID whose prefix nobody advertises is called "non-routed". Until IS-IS binds to `MAIN` and floods the `/48` in the next lab, no other router knows `fc00:0:1::/48` exists.

**What a SID looks like on the wire.** Nothing in an IPv6 packet says "this is SRv6". Once the locators are advertised, a packet for `r2`'s `End` SID is an ordinary IPv6 header. Its Destination Address just happens to be `fc00:0:2::` (RFC 8200 §3; RFC 8986 §3). Here is the outer header `r1` will build in later labs, with the source address you set in Task 1:

```figure
type: header
title: Outer IPv6 header r1 sends towards r2's End SID
note: "Layout from RFC 8200 §3; how a headend fills the fields from RFC 8986 §5.1."
fields:
  - {name: Version, bits: 4, value: 6}
  - {name: Traffic Class, bits: 8}
  - {name: Flow Label, bits: 20, about: "set by the headend; transit routers hash on it for Equal-Cost Multi-Path (ECMP)"}
  - {name: Payload Length, bits: 16, about: "everything after this 40-byte header"}
  - {name: Next Header, bits: 8, about: "43 if a Segment Routing Header follows, else the inner packet's protocol"}
  - {name: Hop Limit, bits: 8}
  - {name: Source Address, bits: 128, value: "2001:db8:ffff::1", about: "encapsulation source-address on r1"}
  - {name: Destination Address, bits: 128, value: "fc00:0:2::", highlight: true, about: "block fc00:0000, node 0002, function 0000"}
```

Every router does one longest-prefix match on that Destination Address (RFC 8754 §4.3, quoted in RFC 8986 §3). On `r1` and `r3` the best match will be `r2`'s `/48` locator route, so they simply forward. They never look at the function bits. On `r2` the match is a more specific entry for its own SID, which tells it to run `End` instead of forwarding. That is the whole trick. The locator gets the packet to the right router, and only that router reads the rest of the address.

The outer header also carries the **Flow Label** (RFC 6437). Routers spread traffic over equal paths by hashing fields of each packet. In an encapsulated packet the inner ports are buried behind 40 or more bytes of outer headers.

So RFC 8986 §7 requires every flow-based hash in an SRv6 domain, such as an Equal-Cost Multi-Path (ECMP) choice, to include three outer fields: source address, destination address and flow label. Those three are the only fields sure to be hashed. If a headend left the flow label at `0`, every flow between the same two routers could land on the same path.

This isn't only theory on Linux. The kernel's default is to copy the flow label from an inner IPv6 packet, but to write 0 when the inner packet is IPv4 ([seg6-sysctl](https://docs.kernel.org/networking/seg6-sysctl.html), the seg6_flowlabel setting). Setting it to 1 makes the kernel compute a label instead. The sign of trouble is one core link that's full while its equal-cost twin is nearly idle.

Step through what Task 1 changed, and what it didn't.

```show
title: A locator in Zebra is not yet a route
text: Step through r1 trying to reach r2's locator after Task 1.
simplifies: "The packet is sent by hand for illustration; a ping to fc00:0:2:: would fail the same way."
tables:
  "r1: show ipv6 route fc00::/16":
    columns: [prefix, source]
    rows: []
simulate:
  - caption: Each router now has a local pool, fc00:0:i::/48. Nothing was advertised, so r1's IPv6 table has no fc00 routes at all.
    ports: {r2:eth1: {text: "MAIN (local)", tone: info}, r1:eth1: {text: "MAIN (local)", tone: info}}
  - caption: "A packet for fc00:0:2:: leaves h1. r1 has no route for it, so it is dropped at the first router."
    send: [{path: [h1, r1], label: "dst fc00:0:2::", color: "#e8590c", drop: "no route to fc00:0:2::/48"}]
  - caption: In the next lab IS-IS floods the locators and every router installs a /48 for each.
```

The two commands side by side, as `r1` answered them after Task 1:

```show
title: "r1 after Task 1: a pool in Zebra, no route anywhere"
text: Step through the two commands on r1, and what each one tells you.
simplifies: "One run (this README); output as printed."
scene:
  - {type: terminal, host: "r1 (vtysh)", prompt: "#", from: "srv6-locators-sids-locator, show commands on r1 after Task 1 (this README)"}
  - type: table
    from: "srv6-locators-sids-locator, show commands on r1 after Task 1 (this README)"
tables:
  "r1 after Task 1":
    columns: [where, what is there]
    rows: []
simulate:
  - caption: "Zebra has the locator MAIN: fc00:0:1::/48 split 32 / 16 / 16 / 0 (block, node, function, argument). The whole /48 is owned by system. On FRR 10.4 it stays that way even after a daemon takes SIDs."
    run:
      cmd: show segment-routing srv6 locator MAIN detail
      out: |
        Name: MAIN
        Prefix: fc00:0:1::/48
        Block-Bit-Len: 32
        Node-Bit-Len: 16
        Function-Bit-Len: 16
        Argument-Bit-Len: 0
        Chunks:
        - prefix: fc00:0:1::/48, owner: system
      hl: {"owner: system": info}
    tables: {"r1 after Task 1": {set: [["Zebra's locator pool", "fc00:0:1::/48, owner system"]]}}
    mark: {"r1 after Task 1": {"Zebra's locator pool": ok}}
  - caption: "The IPv6 routing table has nothing in fc00::/16: not r1's own /48, not the other routers'. A locator is only a local pool until IS-IS advertises it."
    run:
      cmd: show ipv6 route fc00::/16
      out: "% Network not in table"
      hl: {"% Network not in table": warn}
    tables: {"r1 after Task 1": {set: [["IPv6 routes in fc00::/16", "none"]]}}
    mark: {"r1 after Task 1": {"IPv6 routes in fc00::/16": warn}}
```

```quiz
question: "After Task 1, why does `show ipv6 route fc00::/16` on r1 answer `% Network not in table`?"
choices:
  - text: "Defining a locator only creates a local pool in Zebra; nothing advertises it until IS-IS binds to it"
    correct: true
    why: "The locator becomes a route on other routers only when IS-IS floods it, in the next lab."
  - text: "Because the bit lengths are wrong"
    why: "Zebra accepted 32 + 16 = 48 and created MAIN; the issue is that nothing advertises it."
  - text: "Because SRv6 routes never appear in the IPv6 table"
    why: "Remote locators appear as ordinary /48 IPv6 routes once IS-IS floods them."
```

```quiz
question: "In fc00:0:2:1:: with a 32/16/16 split, what is 0002?"
choices:
  - text: "The Locator Node, identifying r2 inside the shared block fc00:0000"
    correct: true
    why: "Block (32 bits) plus Node (16 bits) form r2's /48 locator; the following 16 bits are the function."
  - text: "The function, telling r2 what to do"
    why: "The function is the next 16 bits, 0001."
  - text: "An argument for the function"
    why: "With 16 function bits and 0 argument bits, 0002 sits in the locator."
```

```quiz
question: "Why does Zebra, not each daemon, own the locator pool?"
choices:
  - text: "isisd, bgpd and static config all allocate SIDs from the same /48, and one owner prevents collisions"
    correct: true
    why: "Zebra hands out every SID itself, so an End.X SID from IS-IS can't clash with a VPN SID from BGP."
  - text: "Because daemons can't read the configuration"
    why: "Daemons read their own configuration; the point is a single authority for the shared pool."
  - text: "Because Zebra advertises the locator in IS-IS"
    why: "isisd advertises it; Zebra manages allocation."
```

## Summary

- SRv6 does segment routing with plain IPv6 forwarding. Each instruction is written into a 128-bit
  IPv6 address, the SID, so routers need no separate label table.
- A SID has a locator, a function and an optional argument. The locator gets the packet to the right
  router, and only that router reads the rest of the address.
- With the 32/16/16 split used here, all of r2's SIDs sit inside one /48. The core holds one route
  for r2, however many SIDs it creates.
- Nothing in the function number says what it does, so the router has to announce the behavior next
  to the SID.
- Zebra owns the pool and hands out each SID on request, so two daemons never get the same one.
- You defined the locator `MAIN` on all four routers, and r1 still had no fc00 route. A locator is only
  a local pool until IS-IS advertises it.
- The encapsulation source address becomes the outer source address when FRR is the headend. Set to
  the loopback, it brings ICMPv6 errors back to the right router.
- Anyone with a route to a SID can reach it unless you filter, so choosing the prefix is a security
  decision as well as an addressing one.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Segment Identifier (SID) | A 128-bit IPv6 address with an instruction written into it | Introduction |
| Locator | The routable prefix that one router owns, here a /48 | The 128-bit SID layout (`LOC:FUNCT:ARG`) |
| Locator Block | The top 32 bits, the same across the whole SRv6 domain | The 128-bit SID layout (`LOC:FUNCT:ARG`) |
| Locator Node | The next 16 bits, which identify one router | The 128-bit SID layout (`LOC:FUNCT:ARG`) |
| Function | A local instruction number that means something only on the router that owns the SID | The 128-bit SID layout (`LOC:FUNCT:ARG`) |
| Argument | The optional last part of a SID; its length is 0 in this lab | The 128-bit SID layout (`LOC:FUNCT:ARG`) |
| Zebra | FRR's central routing manager, which owns the SID pool | Zebra's role as the local SID manager |
| Chunk | A part of the locator that older FRR releases leased to a daemon | Zebra's role as the local SID manager |
| Headend | The router that wraps a packet in an outer IPv6 header to send it into SRv6 | Zebra's role as the local SID manager |
| Non-routed SID | A SID whose prefix nobody advertises | What happened |
| Flow Label | An outer header field that routers hash, with the two addresses, to spread flows over equal paths | What happened |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-locators-sids-locator
```

## Security lens

- SRv6 SIDs are routable IPv6 addresses. So anyone who can send packets to your locator block (`fc00:0::/32`) can run internal router instructions.
- Notice it: `show ipv6 route fc00::/16` on border routers should list only your own locators. Packet captures on external links should never see `fc00:0::/32` (or `5f00::/16`) destinations arriving from untrusted peers.
- Stop it: allocate all locators from one contiguous block (RFC 9602 `5f00::/16` in production) and drop any packet entering the domain whose destination falls inside that block (RFC 8754 §5.1).

## Further consideration

1. Why did the Internet Engineering Task Force (IETF) allocate a dedicated `5f00::/16` prefix (RFC 9602) for SRv6 SIDs instead of leaving operators to pick prefixes out of `fc00::/7` or global unicast space?
2. If you later summarize all four routers' `/48` locators into a single `fc00:0::/32` across an IS-IS area boundary, what breaks for per-node traffic engineering?

## Reference

- [RFC 8200 §3, §4](https://www.rfc-editor.org/rfc/rfc8200.html#section-3): the 40-byte IPv6 header and its fields; Next Header 43 for a Routing header
- [RFC 8986 §3, §3.1, §5.1, §7](https://www.rfc-editor.org/rfc/rfc8986.html#section-3): SRv6 Network Programming — the `LOC:FUNCT:ARG` structure; a SID in the Destination Address is routed as an IPv6 address; longest-prefix match on the SID (from RFC 8754 §4.3); H.Encaps sets the outer source address and fields; outer source, destination and flow label MUST be in any flow-based hash
- [RFC 6437](https://www.rfc-editor.org/rfc/rfc6437.html): IPv6 Flow Label specification
- [RFC 8402 §3](https://www.rfc-editor.org/rfc/rfc8402.html#section-3): Segment Routing architecture, SR domain, and SID definitions
- [RFC 9602](https://www.rfc-editor.org/rfc/rfc9602.html): dedicated `5f00::/16` IPv6 prefix allocation for SRv6 SIDs
- [RFC 4193 §3.1](https://www.rfc-editor.org/rfc/rfc4193.html#section-3.1): Unique Local Address format and the L bit
- [Linux kernel: SRv6 sysctls](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6_enabled` and related settings
- [RFC 8986 §3.2, §3.3](https://www.rfc-editor.org/rfc/rfc8986.html#section-3.2): the function is opaque and advertised with its behavior; routed and non-routed SIDs
- [RFC 8754 §5.1](https://www.rfc-editor.org/rfc/rfc8754.html#section-5.1): the two levels of filtering around an SR domain
- [FRR 10.4, zebra/zebra_srv6_vty.c](https://github.com/FRRouting/frr/blob/stable/10.4/zebra/zebra_srv6_vty.c): the locator length checks, and the comment on the 20-bit function limit
- [Linux v6.8, net/ipv6/seg6_iptunnel.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_iptunnel.c), [exthdrs.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/exthdrs.c) and [seg6_local.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/seg6_local.c): how the outer source address is picked, and where the interface switch is read (read, not run)
- [FRRouting 10.4 Zebra SRv6 Documentation](https://docs.frrouting.org/en/latest/zebra.html): `segment-routing srv6` and locator bit-length parameters
- [RFC 7855 §2](https://www.rfc-editor.org/rfc/rfc7855.html#section-2): May 2016, segment routing requirements: an MPLS version and an IPv6 version (Introduction)
- [RFC 8754](https://www.rfc-editor.org/rfc/rfc8754.html): the Segment Routing Header, March 2020 (Introduction)
- [draft-matsushima-spring-srv6-deployment-status-15](https://www.ietf.org/archive/id/draft-matsushima-spring-srv6-deployment-status-15.txt): April 2022 (expired): SoftBank's nationwide SRv6 network for 5G (§2.1), Iliad Italy's nationwide mobile network (§2.3) (Introduction)
