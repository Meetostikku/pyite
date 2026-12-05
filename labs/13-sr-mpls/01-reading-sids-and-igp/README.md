# SIDs, label blocks and IS-IS extensions

Segment Routing over Multiprotocol Label Switching (SR-MPLS) runs on the exact same MPLS forwarding plane that Label Distribution Protocol (LDP) used. The difference is who hands out the labels and what those labels mean. Instead of running a separate label-distribution protocol on every link, the Interior Gateway Protocol (IGP) — here Intermediate System to Intermediate System (IS-IS) — floods Segment Identifiers (SIDs) inside its own link-state database. This lesson covers the data-plane header, the label arithmetic, the IS-IS encodings, and the failure modes behind the first series of labs.

## The MPLS shim header and label stack

Before a router can execute a segment list, it needs a place to carry it. In SR-MPLS, each segment is a 20-bit MPLS label packed into a 4-byte **shim header** (carrying the label, Traffic Class, Bottom of Stack, and Time to Live (TTL) fields) inserted between the Ethernet header and the Internet Protocol (IP) header (Request for Comments, RFC 3032).

```figure
type: header
title: MPLS shim header, one label stack entry (RFC 3032 §2.1; TC renamed by RFC 5462)
fields:
  - {name: Label, bits: 20, highlight: true, about: "The segment: 0-15 reserved, Prefix-SIDs from the SRGB"}
  - {name: Traffic Class, short: TC, bits: 3, about: "Queueing priority, formerly the EXP bits"}
  - {name: Bottom of Stack, short: S, bits: 1, about: "1 on the last label before the IP packet"}
  - {name: Time to Live, short: TTL, bits: 8, about: "Decremented at each MPLS hop"}
```

Every field in those 32 bits has a specific job on every hop:

- **Label (20 bits):** The segment identifier, a number from `0` to `1,048,575`. Values `0` through `15` are reserved by the Internet Engineering Task Force (IETF) for special meanings such as Explicit-Null (`0` for IP version 4, `2` for IP version 6) and Implicit-Null (`3`).
- **Traffic Class (TC, 3 bits):** Formerly called Experimental (EXP) bits. Routers map Differentiated Services Code Point (DSCP) priorities into these 3 bits so core queues can treat voice or trading traffic ahead of bulk transfers without inspecting the inner IP header.
- **Bottom of Stack (S, 1 bit):** Set to `1` on the last (deepest) label before the IP payload, and `0` on every label above it. When a router pops a label with `S=0`, it knows another MPLS label follows; when it pops a label with `S=1`, it knows the next byte is the IP header.
- **Time to Live (TTL), 8 bits:** Decremented by 1 at each MPLS hop, just like IP TTL, to prevent packets from looping forever during a routing fault.

A **label stack** is simply two or more 4-byte shim headers placed back to back. The router only ever looks at the **top** (outermost) label. Adding a label adds 4 bytes to the frame size — so a two-label stack adds 8 bytes and reduces the available payload Maximum Transmission Unit (MTU) by 8 bytes.

## Global vs local segments: Segment Routing Global Block (SRGB) and Segment Routing Local Block (SRLB)

SR-MPLS divides all segments into two scopes (RFC 8402 §3–§4):

- **Global segments** mean the same thing on every router in the domain. A **Prefix-SID** (and its `/32` loopback special case, a **Node-SID**) says: "forward this packet along the Equal-Cost Multi-Path (ECMP)-aware shortest path to this prefix."
- **Local segments** have meaning only on the single router that advertised them. An **Adjacency-SID (Adj-SID)** says: "pop this label and transmit the packet out of this exact link to this specific neighbor, ignoring the shortest-path tree."

Because a global segment must be understood everywhere, routers advertise a **Segment Routing Global Block (SRGB)**: a contiguous range of MPLS labels reserved for global SIDs, such as `16000–23999` (base `16000`, size `8000`). A Prefix-SID is not advertised as a raw label; it is advertised as a zero-based **index**. Every router computes its own incoming and outgoing labels from that index (RFC 8660 §2.4):

- **Incoming label on router R** = `SRGB_base(R) + index`
- **Outgoing label toward next hop** = `SRGB_base(next hop) + index`

### Worked example: uniform vs non-uniform SRGB

Suppose router `r5` advertises loopback `10.255.0.5/32` with Prefix-SID index `5`.

When every router shares the same **uniform SRGB** (`16000–23999`), the arithmetic is identical everywhere: `r1` pushes `16000 + 5 = 16005`, `r2` expects `16005` and swaps `16005 → 16005` toward `r3`, and `r3` (directly attached to `r5`) pops it. The label never changes across the core.

Now suppose during a multi-vendor migration, `r2` uses SRGB `30000–37999` while `r1` and `r3` use `16000–23999`. Forwarding still works because each router uses its next hop's SRGB base:

| Router | Local SRGB | Incoming label for index 5 | Next hop | Next hop's SRGB | Outgoing label |
|---|---|---|---|---|---|
| `r1` (ingress) | `16000–23999` | — (IP lookup) | `r2` | `30000–37999` | Push `30005` |
| `r2` (transit) | `30000–37999` | `30005` | `r3` | `16000–23999` | Swap `30005 → 16005` |
| `r3` (penultimate) | `16000–23999` | `16005` | `r5` | originator | Pop (`implicit-null`) |

Operators still standardize on a uniform SRGB whenever possible: reading `16005` on every link in a packet capture makes troubleshooting dramatically easier, and Traffic Engineering (TE) segment lists remain portable.

Local segments live outside the SRGB. Routers reserve a **Segment Routing Local Block (SRLB)** (for example `15000–15999`) for manually configured or persistent local SIDs, and draw dynamic Adj-SIDs from a local label pool. Two neighbors `r1` and `r2` can both allocate label `15000` for their own Adj-SIDs with zero conflict, because `r1` only looks up `15000` when a packet arrives at `r1` with `15000` on top.

## The three data-plane operations

RFC 8402 defines three abstract segment operations, and RFC 8660 §2.7 maps them directly to standard MPLS Label Forwarding Information Base (LFIB) actions:

1. **Push:** The ingress Label Edge Router (LER) prepends one or more labels onto an IP packet (or onto an already-labeled packet). In a Border Gateway Protocol (BGP)-free core, the edge router resolves a BGP route's next hop (such as `10.255.0.5`) to the IGP Prefix-SID and pushes `16005` onto every customer IP packet.
2. **Continue:** A transit Label Switching Router (LSR) matches the top label in its LFIB and swaps it to the next hop's label for the same segment (`16005 → 16005` under a uniform SRGB). The active segment is not finished yet.
3. **Next:** The active segment is complete, so the router pops the top label and exposes whatever sits underneath — either the next SID in the stack (`S=0`) or the inner IP header (`S=1`). Every Adj-SID executes `Next` (pop and transmit out that exact interface); a Prefix-SID executes `Next` at the penultimate hop (or at the egress router if Penultimate Hop Popping (PHP) is disabled).

```mermaid
flowchart LR
  H1["h1: IPv4"] --> R1["r1: PUSH 16005"]
  R1 --> R2["r2: CONTINUE<br/>16005 → 16005"]
  R2 --> R3["r3: NEXT<br/>POP (PHP)"]
  R3 --> R5["r5: IPv4 lookup"]
  R5 --> H2["h2: IPv4"]
```

## How IS-IS carries SR-MPLS

IS-IS carries all SR-MPLS information as sub-Type-Length-Values (sub-TLVs) inside three existing Link State Protocol Data Unit (LSP) TLVs (RFC 8667). Because reachability and labels ride in the exact same LSP, there is no second protocol and no IGP–label synchronization race when a link flaps.

```figure
type: header
title: IS-IS Prefix-SID sub-TLV 3 (RFC 8667 §2.1)
fields:
  - {name: Type, bits: 8, value: 3, about: "3 means Prefix-SID"}
  - {name: Length, bits: 8, about: "Length of the rest in bytes"}
  - {name: Re-advertisement, short: R, bits: 1, about: "Set when the prefix was leaked or redistributed"}
  - {name: Node-SID, short: N, bits: 1, highlight: true, about: "Set when the SID identifies the router itself"}
  - {name: No-PHP, short: P, bits: 1, about: "Set to ask the penultimate hop not to pop the label"}
  - {name: Explicit-Null, short: E, bits: 1, about: "Set to ask for an explicit-null label instead of a pop"}
  - {name: Value, short: V, bits: 1, about: "Set when the SID is a value, not an index"}
  - {name: Local, short: L, bits: 1, about: "Set when the SID has local meaning only"}
  - {name: Reserved flags, short: Rsv, bits: 2, about: "Sent as zero"}
  - {name: Algorithm, bits: 8, value: 0, about: "0 means plain shortest path first"}
  - {name: SID/Index, bits: 32, highlight: true, about: "With V and L clear, an index added to the SRGB base (a 3-byte label otherwise)"}
```

| IS-IS TLV | Sub-TLV | RFC 8667 | Key fields and purpose |
|---|---|---|---|
| TLV 242 (Router Capability) | Sub-TLV 2 (SR-Capabilities) | §3.1 | Flags (`I`: MPLS IPv4, `V`: MPLS IPv6) followed by one or more SRGB descriptors, each encoded as a 3-byte **Range** and a nested SID/Label sub-TLV holding the **Base** |
| TLV 242 (Router Capability) | Sub-TLV 19 (SR-Algorithm) | §3.2 | List of 1-byte algorithm IDs the router supports (`0` = standard Shortest Path First, SPF; `128–255` = Flexible Algorithm) |
| TLV 242 (Router Capability) | Sub-TLV 22 (SR Local Block) | §3.3 | Local label block (`Range` + `Base`) reserved for persistent local SIDs |
| TLV 22 (Extended IS Reachability) | Sub-TLV 31 (Adj-SID) | §2.2.1 | 8-bit Flags (`F`, `B`, `V`, `L`, `S`, `P`), 8-bit Weight, and 20-bit local label (3 bytes when `V=1, L=1`) |
| TLV 135 (Extended IP Reachability) | Sub-TLV 3 (Prefix-SID) | §2.1 | 8-bit Flags (`R`, `N`, `P`, `E`, `V`, `L`), 8-bit Algorithm, and 4-byte index (`V=0, L=0`) or 3-byte label (`V=1, L=1`) |

### Reading the Adj-SID flags (RFC 8667 §2.2.1)

Every Adj-SID sub-TLV carries six defined flags:

- **`F` (Address-Family):** `0` for IPv4, `1` for IPv6.
- **`B` (Backup):** `1` if the adjacency is eligible for Fast Reroute protection (for example, Topology-Independent Loop-Free Alternate, TI-LFA); `0` if unprotected.
- **`V` (Value) and `L` (Local):** Normally both set (`V=1, L=1`), meaning the SID field carries an absolute 20-bit local MPLS label rather than an index into a global block.
- **`S` (Set):** `1` if the Adj-SID refers to a set of parallel adjacencies (load-balancing across a bundle); `0` for a single link.
- **`P` (Persistent):** `1` if the label is statically configured and survives router restarts; `0` if dynamically allocated on bring-up.

### Reading the Prefix-SID flags (RFC 8667 §2.1.1)

Every Prefix-SID sub-TLV carries six flags:

- **`R` (Re-advertisement):** Set to `1` when a router leaks or redistributes a prefix from another IS-IS level or protocol; `0` for a locally originated prefix.
- **`N` (Node-SID):** Set to `1` when the prefix is a router's own `/32` (or `/128`) loopback identifying that node. Anycast loopbacks shared by multiple routers **must** clear `N=0` so path computations do not assume the prefix belongs to a single physical router.
- **`V` (Value) and `L` (Local):** Normally both `0` (`V=0, L=0`), meaning the 4-byte field is a global index into the SRGB.
- **`P` (No-PHP) and `E` (Explicit-Null):** Control what the penultimate hop does on the final link to the prefix originator (RFC 8667 §2.1.1.3; RFC 8660 §2.10.2).

## Controlling the final hop: PHP, Explicit-Null and UHP

By default, the router one hop before the destination pops the Prefix-SID so the egress router performs a single IP lookup instead of a label pop followed by an IP lookup. That default is **Penultimate Hop Popping (PHP)**, represented in MPLS forwarding tables as `implicit-null` (reserved label `3`, which is never put on the wire).

Popping one hop early has a cost: removing the MPLS shim header erases its 3-bit Traffic Class field on the final link, breaking Differentiated Services (DiffServ) Pipe-model Quality of Service (QoS, RFC 3270) and hiding per-label traffic counters at the egress router. The prefix originator overrides PHP by setting `P` and `E` in its Prefix-SID sub-TLV:

| `P` (No-PHP) | `E` (Explicit-Null) | Behavior on penultimate hop | Label on final link | Egress router LFIB |
|---|---|---|---|---|
| `0` | `0` (or `1`, ignored) | **PHP:** pop the label (`implicit-null`) | None (bare IP) | None needed |
| `1` | `1` | **Explicit-Null:** swap Prefix-SID → label `0` (IPv4) or `2` (IPv6) | `0` or `2` (TC bits preserved) | None needed (router pops `0`/`2` automatically) |
| `1` | `0` | **Ultimate-Hop Popping (UHP):** swap Prefix-SID → Prefix-SID | Original Node-SID (e.g., `16001`) | Must install local pop entry (`16001 → lo`) |

Notice the rule when `P=0`: RFC 8667 §2.1.1.3 specifies that the `E` flag **must be ignored** whenever `P=0`. You only get Explicit-Null when both `P=1` and `E=1`. And notice the difference between Explicit-Null and UHP: Explicit-Null preserves the MPLS shim and TC bits without requiring per-prefix egress LFIB state, whereas UHP preserves the actual SID value on the wire — useful when one router advertises multiple SIDs (such as Algorithm 0 and a Flexible Algorithm) and wants per-algorithm egress counters.

## What goes wrong and how you see it

Two configuration mistakes break SR-MPLS label programming across an otherwise healthy IS-IS network:

1. **Out-of-range SRGB (RFC 8660 §2.4):** Suppose `r5` advertises Node-SID index `5`, and `r2` is misconfigured with SRGB `16000–16003` (range `4`, covering only indexes `0–3`). When `r1` computes the outgoing label toward `r2`, index `5` exceeds `r2`'s range. `r1` cannot program an outgoing MPLS label for `10.255.0.5/32` — it leaves the Prefix-SID operation as a no-op. Bare IP pings between router loopbacks still succeed because IS-IS IP routes are fine, but any BGP service prefix resolving through `10.255.0.5` loses MPLS encapsulation and drops in the BGP-free core.
2. **Incoming label collision (RFC 8660 §2.5):** Suppose two different routers (`r4` and `r6`) accidentally advertise the same Prefix-SID index `4` for two different `/32` loopbacks (`10.255.0.4/32` and `10.255.0.6/32`). If some routers installed `16004 → r4` and others installed `16004 → r6`, packets could loop indefinitely. Instead, every router runs the same deterministic tie-breaker (RFC 8660 §2.5.1): compare address family, prefix length, numerical prefix value, and algorithm so **every router picks the exact same winning prefix** and withholds MPLS programming for the losing prefix. In the forwarding table, the losing router's Node-SID vanishes domain-wide.

```mermaid
flowchart TD
  A["Two prefixes claim index 4"] --> B["Deterministic tie-breaker<br/>(RFC 8660 §2.5.1)"]
  B --> C["Winner: 10.255.0.4/32<br/>keeps label 16004"]
  B --> D["Loser: 10.255.0.6/32<br/>label withheld domain-wide"]
```

## Check your understanding

1. Router `r1` has SRGB `16000–23999`, router `r2` has SRGB `20000–27999`, and `r5` advertises Node-SID index `5`. Which label does `r1` push onto a packet sent to `r2` for `r5`, and which label does `r2` expect to receive?

   <details class="deeper"><summary>Answer</summary>

   `r1` pushes `20005` (`SRGB_base(r2) + 5`), and `r2` expects `20005` as its incoming label. Outgoing labels are always computed from the *next hop's* SRGB base.

   </details>

2. Why can `r1` and `r2` both advertise Adjacency-SID `15000` in the same IS-IS area without causing an incoming label collision?

   <details class="deeper"><summary>Answer</summary>

   An Adjacency-SID has strictly local significance (`L=1`). Only `r1` looks up `r1`'s `15000`, and only `r2` looks up `r2`'s `15000`. Neither router ever expects the other to understand its local label.

   </details>

3. A prefix originator advertises Prefix-SID flags `P=0, E=1`. What does its penultimate hop send on the final link?

   <details class="deeper"><summary>Answer</summary>

   Bare IP (PHP). Per RFC 8667 §2.1.1.3, the `E` flag is ignored whenever `P=0`. Both `P=1` and `E=1` must be set to request Explicit-Null (label `0` for IPv4 or `2` for IPv6).

   </details>

4. Why does an out-of-range SRGB on a core router break host-to-host BGP traffic while leaving loopback-to-loopback pings working?

   <details class="deeper"><summary>Answer</summary>

   Core routers hold IS-IS routes to all loopbacks, so bare IP packets between loopbacks route normally. Core routers do not hold BGP customer prefixes, so customer traffic depends on MPLS encapsulation; when the outgoing label cannot be computed, customer packets enter the core as bare IP and are dropped.

   </details>

## Where you'll see this

- `srmpls-segment-routing-srgb-adj-sids`: IS-IS TLV 242 SR-Capabilities, SRGB `16000–23999`, SRLB, and automatic local Adj-SIDs.
- `srmpls-segment-routing-prefix-node-sids`: Prefix-SID sub-TLV 3, global Node-SID forwarding (`PUSH`, `CONTINUE`, `NEXT`), and BGP-free core traversal.
- `srmpls-segment-routing-php-flags`: overriding PHP with `explicit-null` (`P=1, E=1`) and `no-php-flag` (`P=1, E=0`).
- `srmpls-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
