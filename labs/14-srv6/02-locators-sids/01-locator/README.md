# The SRv6 locator: encoding instructions in IPv6

## Scenario

Four FRRouting (FRR) routers form an Internet Protocol version 6 (IPv6) diamond backbone between `h1` and `h2`. Intermediate System to Intermediate System (IS-IS) Level 2 is already up, and `h1` reaches `h2` over the cheaper north path (`r1–r2–r4`, metric 20 versus 40 south). No Segment Routing over IPv6 (SRv6) is configured yet; in this lab you carve out each router's SRv6 locator prefix in Zebra.

| Node | Role | Loopback | SRv6 locator |
|------|------|----------|--------------|
| `h1`, `h2` | Site A / Site B hosts | — | — |
| `r1` | West edge | `2001:db8:ffff::1/128` | `fc00:0:1::/48` |
| `r2` | North transit (m10) | `2001:db8:ffff::2/128` | `fc00:0:2::/48` |
| `r3` | South transit (m20) | `2001:db8:ffff::3/128` | `fc00:0:3::/48` |
| `r4` | East edge | `2001:db8:ffff::4/128` | `fc00:0:4::/48` |

## Concepts for this lab

For the full walkthrough of SRv6 addressing, IS-IS advertisements, and the Segment Routing Header (SRH), read `srv6-reading-sids-and-srh`. Everything you need for this series' first step is taught here.

### Why SRv6 drops the MPLS label plane

Segment Routing over Multiprotocol Label Switching (SR-MPLS) eliminated Label Distribution Protocol (LDP) sessions, yet every core router still had to run a separate Multiprotocol Label Switching (MPLS) Label Forwarding Information Base (LFIB) alongside Internet Protocol (IP) routing. Each MPLS label is only 20 bits wide, which limits what a single instruction can express and forces routers to push deeper label stacks for complex policies. Worse, Linux servers, container networks, and IPv6-only cloud backbones rarely run MPLS, leaving an operational seam at the edge of the data center.

SRv6 removes the MPLS data plane completely and folds segment routing into native IPv6 forwarding (Request for Comments, RFC 8402 §3; RFC 8986 §3). Instead of pushing 20-bit labels, the sender writes forwarding instructions directly into 128-bit IPv6 addresses called **Segment Identifiers (SIDs)**. Think of a SID like a street address plus a delivery instruction: the postal network reads only the street and building to reach the door, and only the building reads the instruction ("hand to unit 3" or "forward out the back gate"). Transit routers do not even need to know SRv6 exists; they forward SIDs using ordinary IPv6 Longest-Prefix Match (LPM).

### The 128-bit SID layout (`LOC:FUNCT:ARG`)

RFC 8986 §3.1 splits every 128-bit SID into three parts — **Locator (`LOC`)**, **Function (`FUNCT`)**, and optional **Argument (`ARG`)** — with the Locator further divided into a domain-wide **Block** and a per-router **Node** identifier:

```mermaid
block-beta
  columns 4
  A["Locator Block (32 b)<br/>fc00:0000"]:1
  B["Locator Node (16 b)<br/>0002"]:1
  C["Function (16 b)<br/>0001"]:1
  D["Argument / 0 (64 b)<br/>0000:0000:0000:0000"]:1
```

Take a concrete SID on `r2`, **`fc00:0:2:1::`**, written in full hexadecimal groups as `fc00:0000:0002:0001:0000:0000:0000:0000`. Each slice has a distinct job in the network.

The **Locator (`fc00:0:2::/48`, 48 bits)** is the routable IPv6 prefix owned by `r2`. Its top 32 bits (**Locator Block**, `fc00:0000`) are shared across the entire SRv6 domain so border routers can summarize or filter all SIDs with a single prefix rule. The next 16 bits (**Locator Node**, `0002`) uniquely identify `r2`. Because every core router installs a single `/48` route for `r2`, the core Forwarding Information Base (FIB) holds one entry for `r2` however many local SIDs `r2` creates (16 function bits leave room for 65,536).

The **Function (`0001`, 16 bits)** is a local opcode meaningful only on `r2`, never advertised as a separate prefix into the core. For example, `0000` (`fc00:0:2::`) can represent `r2`'s node endpoint (`End`), while `0001` (`fc00:0:2:1::`) represents a link cross-connect (`End.X`) or a Virtual Private Network (VPN) table lookup. The remaining 64 bits are trailing zeros here because `Argument-Bit-Len` is `0`; compressed micro-SIDs later repurpose those bits to pack multiple hops into one 128-bit address (`srv6-usid-f3216-locator`). The trade-off for this flexibility is header size: each uncompressed 128-bit SID takes 16 bytes instead of a 4-byte MPLS label.

### Zebra's role as the local SID manager

In FRR, multiple routing daemons — IS-IS (`isisd`), Border Gateway Protocol (`bgpd`), and static configuration — all need SIDs carved out of the same `/48` locator without colliding. **Zebra** (FRR's central routing manager) owns the locator pool and hands out non-overlapping **chunks** to each protocol daemon on request over the Zebra Application Programming Interface (ZAPI).

```mermaid
flowchart LR
  Z["Zebra<br/>Locator MAIN<br/>fc00:0:1::/48"] -->|leases End / End.X| I["isisd<br/>(IS-IS)"]
  Z -->|leases End.DT4 / DT6| B["bgpd<br/>(BGP)"]
  Z -->|programs local SIDs| K["Linux IPv6 FIB<br/>(seg6local)"]
```

When you define `locator MAIN` with `prefix fc00:0:1::/48 block-len 32 node-len 16 func-bits 16`, Zebra validates that `block-len + node-len` equals the locator prefix length (`32 + 16 = 48`) and that the total does not exceed 128 bits. It then creates a local pool marked `owner: system` — meaning no daemon has claimed a chunk yet. Defining a locator in Zebra does **not** advertise the `/48` into IS-IS and does **not** install routes to remote routers' locators.

Step through the locator pool on `r1` as Zebra manages it, from this lab into the next ones.

```show
title: Zebra leases chunks of the locator
text: Step through r1's locator MAIN being created and later claimed by daemons.
simplifies: The IS-IS and BGP steps happen in later labs; they're shown here so you can see where the pool goes.
tables:
  "r1: locator MAIN chunks":
    columns: [chunk, owner]
    rows: []
simulate:
  - caption: Task 1 defines MAIN as fc00:0:1::/48 with block 32, node 16, function 16. Zebra checks 32 + 16 = 48 and creates the pool, still owned by system.
    tables: {"r1: locator MAIN chunks": {set: [["fc00:0:1::/48", system]]}}
  - caption: In the next lab isisd asks Zebra for SIDs. Zebra hands it the chunk, and isisd allocates End and End.X functions from it.
    tables: {"r1: locator MAIN chunks": {set: [["fc00:0:1::/48", "isis (End, End.X)"]]}}
  - caption: Later bgpd also asks, for VPN service SIDs. Zebra keeps the allocations apart, so no two daemons ever hand out the same SID.
    tables: {"r1: locator MAIN chunks": {set: [["fc00:0:1::/48", "isis + bgp (no overlap)"]]}}
```

You also configure `encapsulation source-address` to each router's loopback (`2001:db8:ffff::<i>`). Whenever FRR acts as an SRv6 headend and wraps a packet in an outer IPv6 header, it stamps that loopback as the outer source address so Internet Control Message Protocol for IPv6 (ICMPv6) errors — such as Packet Too Big — return reliably to the encapsulating router even if one transit interface fails.

Step through why the outer source address matters, with a packet that turns out too big for a link.

```show
title: ICMPv6 errors return to the headend's loopback
text: Step through r1 encapsulating a packet with source 2001:db8:ffff::1 and an error coming back.
simplifies: The r2–r4 link is pictured with a small MTU to trigger the error; this lab doesn't encapsulate yet.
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
| `Function-Bit-Len` / `Argument-Bit-Len` | Bits reserved for local opcodes (`16`) and per-packet arguments (`0`; remaining 64 bits are zero padding) |
| `Chunks` | Sub-prefixes leased out of the locator; `owner: system` means unallocated pool space owned by Zebra |

<details class="deeper"><summary>Going deeper: what a local SID becomes in the Linux kernel</summary>

A locator is only a plan until a daemon asks for SIDs. When `isisd` or `bgpd` gets a SID from
Zebra's pool, Zebra installs it in the kernel as an IPv6 route with a *lightweight tunnel*
attached: the route's destination is the SID (a `/128`, or the whole function prefix), and its
`encap seg6local action ...` part says what to run when a packet's destination matches it, such
as `End`, `End.X` with a next hop, or `End.DT6` with a table. That is why `ip -6 route` on a
router shows its own SIDs next to ordinary routes: in Linux, "executing a behaviour" is just
longest-prefix match landing on a route whose action is not "forward".

Two kernel switches matter. `net.ipv6.conf.<interface>.seg6_enabled` (default 0) decides whether a
packet arriving on that interface may have its SRH processed when the node is the destination
(the kernel documentation: an SRH is present and the destination address is local). Headend
encapsulation is the mirror image: a route with `encap seg6 mode encap segs ...` wraps matching
packets, and the source address FRR configures with `encapsulation source-address` is the one the
kernel stamps in the outer header.

</details>

## Before you start

- `srmpls-segment-routing-php-flags`: SR-MPLS and how SIDs encode forwarding instructions.
- `isis-fundamentals-below-ip-three-way`: how IS-IS builds an IPv6 routing table.

Confirm the baseline north path from `h1` (or click **Traceroute h1 → h2 (ICMPv6)** in **Tests**):

```bash on:h1
traceroute -6 -n -I -m 6 -q1 -w1 2001:db8:2::10
```

## Encoding instructions in an IPv6 address

Before IS-IS or BGP can allocate `End`, `End.X`, or Virtual Private Network (VPN) service SIDs, Zebra needs two things on every router: the router's encapsulation source address and its `MAIN` locator prefix with explicit `32 / 16 / 16` bit lengths.

<details class="deeper"><summary>Going deeper: why SRv6 labs use fc00::/48 and explicit bit lengths</summary>

- **Address space:** RFC 4193 reserves `fc00::/7` for Unique Local IPv6 Unicast Addresses (ULAs), which are not routable on the public Internet. RFC 9602 later allocated `5f00::/16` specifically for SRv6 SIDs so operators can filter SRv6 traffic cleanly at domain borders (RFC 8754 §5.1). These labs use `fc00:0:<i>::/48` across all SRv6 series so every node's locator is immediately recognizable. Strictly, RFC 4193 §3.1 only defines `fd00::/8` (the L bit set, a locally assigned prefix with a random 40-bit Global ID); `fc00::/8` is left for a future definition. A short, readable prefix is fine in an isolated lab, but a production network should use `5f00::/16` or its own global space.
- **FRR default bit split:** On FRR 10.4, omitting `block-len`, `node-len`, and `func-bits` on a `/48` locator defaults to `24 / 24 / 16 / 0`. Setting `block-len 32 node-len 16 func-bits 16` explicitly aligns with `fc00:0:<i>::/48` and RFC 9800 32/16-bit micro-SIDs.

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

Zebra created `MAIN` with the exact `32 / 16 / 16 / 0` bit split (`LOC = 48 bits`, `FUNCT = 16 bits`), and `Chunks` shows the entire `/48` still owned by `system` because no daemon has requested SIDs yet. Meanwhile, `show ipv6 route fc00::/16` answered `% Network not in table`, and `show ipv6 route` lists no `fc00` routes at all: defining a locator only creates a local address pool inside Zebra. Until IS-IS binds to `MAIN` and floods the `/48` in the next lab, no other router knows `fc00:0:1::/48` exists.

**What a SID looks like on the wire.** Nothing in an IPv6 packet says "this is SRv6". Once the locators are advertised, a packet aimed at `r2`'s `End` SID is an ordinary IPv6 header whose Destination Address happens to be `fc00:0:2::` (RFC 8200 §3; RFC 8986 §3). Here is the outer header `r1` will build in the later labs, with the source address you configure in Task 1:

```figure
type: header
title: Outer IPv6 header r1 sends towards r2's End SID
note: "Layout from RFC 8200 §3; how a headend fills the fields from RFC 8986 §5.1."
fields:
  - {name: Version, bits: 4, value: 6}
  - {name: Traffic Class, bits: 8}
  - {name: Flow Label, bits: 20, about: "set by the headend; transit routers hash on it for ECMP"}
  - {name: Payload Length, bits: 16, about: "everything after this 40-byte header"}
  - {name: Next Header, bits: 8, about: "43 if a Segment Routing Header follows, else the inner packet's protocol"}
  - {name: Hop Limit, bits: 8}
  - {name: Source Address, bits: 128, value: "2001:db8:ffff::1", about: "encapsulation source-address on r1"}
  - {name: Destination Address, bits: 128, value: "fc00:0:2::", highlight: true, about: "block fc00:0000, node 0002, function 0000"}
```

Every router does one longest-prefix match on that Destination Address (RFC 8754 §4.3, quoted in RFC 8986 §3). On `r1` and `r3` the best match will be `r2`'s `/48` locator route, so they simply forward; they never look at the function bits. On `r2` the match is a more specific entry for its own SID, which tells it to run `End` instead of forwarding. That is the whole trick: the locator gets the packet to the right router, and only that router reads the rest of the address.

The outer header also carries the **Flow Label**. Inside an encapsulated packet, the inner ports are buried behind 40 or more bytes of outer headers, so RFC 8986 §7 requires every flow-based hash in an SRv6 domain, such as an Equal-Cost Multi-Path (ECMP) choice, to include the outer source address, destination address and flow label (RFC 6437). Those three are the only fields guaranteed to be hashed, so if a headend left the flow label at `0`, every flow between the same two routers could land on the same path.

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

```quiz
question: "After Task 1, why does `show ipv6 route fc00::/16` on r1 answer `% Network not in table`?"
choices:
  - text: "Defining a locator only creates a local pool in Zebra; nothing advertises it until IS-IS binds to it"
    correct: true
    why: "The locator becomes a route on other routers only when the IGP floods it, in the next lab."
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
    why: "Zebra leases non-overlapping chunks, so an End.X SID from IS-IS can't clash with a VPN SID from BGP."
  - text: "Because daemons can't read the configuration"
    why: "Daemons read their own configuration; the point is a single authority for the shared pool."
  - text: "Because Zebra advertises the locator in IS-IS"
    why: "isisd advertises it; Zebra manages allocation."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-locators-sids-locator
```

## Security lens

- Because SRv6 SIDs are routable IPv6 addresses, anyone who can send packets to your locator block (`fc00:0::/32`) can invoke internal router instructions.
- Notice it: `show ipv6 route fc00::/16` on border routers and packet captures on external links should never see `fc00:0::/32` (or `5f00::/16`) arriving from untrusted peers.
- Stop it: allocate all locators from one contiguous block (RFC 9602 `5f00::/16` in production) and drop any packet entering the domain whose destination falls inside that block (RFC 8754 §5.1).

## Further consideration

1. Why did the Internet Engineering Task Force (IETF) allocate a dedicated `5f00::/16` prefix (RFC 9602) for SRv6 SIDs instead of leaving operators to pick prefixes out of `fc00::/7` or global unicast space?
2. If you later summarize all four routers' `/48` locators into a single `fc00:0::/32` across an IS-IS area boundary, what breaks for per-node traffic engineering?

## Reference

- [RFC 8200 §3, §4](https://www.rfc-editor.org/rfc/rfc8200#section-3): the 40-byte IPv6 header and its fields; Next Header 43 for a Routing header
- [RFC 8986 §3, §5.1, §7](https://www.rfc-editor.org/rfc/rfc8986#section-3): a SID in the Destination Address is routed as an IPv6 address; longest-prefix match on the SID (from RFC 8754 §4.3); H.Encaps sets the outer source address and fields; outer source, destination and flow label MUST be in any flow-based hash
- [RFC 6437](https://www.rfc-editor.org/rfc/rfc6437): IPv6 Flow Label specification
- [RFC 8402 §3](https://www.rfc-editor.org/rfc/rfc8402#section-3): Segment Routing architecture, SR domain, and SID definitions
- [RFC 8986 §3](https://www.rfc-editor.org/rfc/rfc8986#section-3): SRv6 Network Programming — `LOC:FUNCT:ARG` structure
- [RFC 9602](https://www.rfc-editor.org/rfc/rfc9602): dedicated `5f00::/16` IPv6 prefix allocation for SRv6 SIDs
- [RFC 4193 §3.1](https://www.rfc-editor.org/rfc/rfc4193#section-3.1): Unique Local Address format and the L bit
- [Linux kernel: SRv6 sysctls](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6_enabled` and related settings
- [FRRouting 10.4 Zebra SRv6 Documentation](https://docs.frrouting.org/en/latest/zebra.html): `segment-routing srv6` and locator bit-length parameters
