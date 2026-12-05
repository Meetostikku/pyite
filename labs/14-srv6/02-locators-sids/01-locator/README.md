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

The **Locator (`fc00:0:2::/48`, 48 bits)** is the routable IPv6 prefix owned by `r2`. Its top 32 bits (**Locator Block**, `fc00:0000`) are shared across the entire SRv6 domain so border routers can summarize or filter all SIDs with a single prefix rule. The next 16 bits (**Locator Node**, `0002`) uniquely identify `r2`. Because every core router installs a single `/48` route for `r2`, the core Forwarding Information Base (FIB) stays small even if `r2` hosts thousands of local SIDs.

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

You also configure `encapsulation source-address` to each router's loopback (`2001:db8:ffff::<i>`). Whenever FRR acts as an SRv6 headend and wraps a packet in an outer IPv6 header, it stamps that loopback as the outer source address so Internet Control Message Protocol for IPv6 (ICMPv6) errors — such as Packet Too Big — return reliably to the encapsulating router even if one transit interface fails.

### Reading `show segment-routing srv6 locator MAIN detail`

| Field | Meaning |
|---|---|
| `Name` / `Prefix` | Locator label (`MAIN`) and routable `/48` prefix owned by this router |
| `Block-Bit-Len` / `Node-Bit-Len` | Explicit split of the 48-bit Locator (`32` + `16` = `48`) |
| `Function-Bit-Len` / `Argument-Bit-Len` | Bits reserved for local opcodes (`16`) and per-packet arguments (`0`; remaining 64 bits are zero padding) |
| `Chunks` | Sub-prefixes leased out of the locator; `owner: system` means unallocated pool space owned by Zebra |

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

- **Address space:** RFC 4193 reserves `fc00::/7` for Unique Local IPv6 Unicast Addresses (ULAs), which are not routable on the public Internet. RFC 9602 later allocated `5f00::/16` specifically for SRv6 SIDs so operators can filter SRv6 traffic cleanly at domain borders (RFC 8754 §5.1). These labs use `fc00:0:<i>::/48` across all SRv6 series so every node's locator is immediately recognizable.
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
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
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
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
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
```

### What happened

Zebra created `MAIN` with the exact `32 / 16 / 16 / 0` bit split (`LOC = 48 bits`, `FUNCT = 16 bits`), and `Chunks` shows the entire `/48` still owned by `system` because no daemon has requested SIDs yet. Meanwhile, `show ipv6 route fc00::/16` returned nothing: defining a locator only creates a local address pool inside Zebra. Until IS-IS binds to `MAIN` and floods the `/48` in the next lab, no other router knows `fc00:0:1::/48` exists.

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

- [RFC 8402 §3](https://www.rfc-editor.org/rfc/rfc8402#section-3): Segment Routing architecture, SR domain, and SID definitions
- [RFC 8986 §3](https://www.rfc-editor.org/rfc/rfc8986#section-3): SRv6 Network Programming — `LOC:FUNCT:ARG` structure
- [RFC 9602](https://www.rfc-editor.org/rfc/rfc9602): dedicated `5f00::/16` IPv6 prefix allocation for SRv6 SIDs
- [FRRouting 10.4 Zebra SRv6 Documentation](https://docs.frrouting.org/en/latest/zebra.html): `segment-routing srv6` and locator bit-length parameters
