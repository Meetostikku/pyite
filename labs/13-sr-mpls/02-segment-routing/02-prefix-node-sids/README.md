# Prefix-SIDs, Node-SIDs, and global label switching

## Scenario

All five routers now run Intermediate System to Intermediate System (IS-IS) Segment Routing over Multiprotocol Label Switching (SR-MPLS) with a uniform Segment Routing Global Block (SRGB) of `16000–23999` and local Adjacency Segment Identifiers (Adj-SIDs). Site A (`h1`) still cannot reach Site B (`h2`) because no router has advertised a global label for its loopback yet. In this lab you assign each router a global Node-SID index so traffic crosses the Border Gateway Protocol (BGP)-free core along the north shortest path (`r1–r2–r3–r5`, metric 30 vs south `r1–r4–r5`, metric 40).

| Node | Role | Loopback | Node-SID | Resulting label |
|------|------|----------|----------|-----------------|
| `r1` | Provider Edge (PE) | 10.255.0.1/32 | index `1` | `16001` |
| `r2` | Core (P) | 10.255.0.2/32 | index `2` | `16002` |
| `r3` | Core (P) | 10.255.0.3/32 | index `3` | `16003` |
| `r4` | Core (P) | 10.255.0.4/32 | index `4` | `16004` |
| `r5` | Provider Edge (PE) | 10.255.0.5/32 | index `5` | `16005` |

## Before you start

- `srmpls-reading-sids-and-igp`: Prefix-SID flags, uniform vs non-uniform SRGB arithmetic, and MPLS shim header fields.
- `srmpls-segment-routing-srgb-adj-sids`: IS-IS SR-Capabilities, SRGB `16000–23999`, and automatic Adj-SIDs.

## Concepts for this lab

In the previous lab you turned on IS-IS Segment Routing, giving every router a uniform SRGB (`16000–23999`) and local Adj-SIDs (`15000`, `15001`). Local Adj-SIDs only cross a single link; to carry customer traffic end to end across a BGP-free core, routers need **global Prefix-SIDs** (see `srmpls-reading-sids-and-igp` for the full reference).

**Prefix-SIDs and Node-SIDs (Request for Comments, RFC 8402 §3.1–§3.2).** A Prefix-SID attaches a globally unique index to an Internet Protocol (IP) prefix and tells every router in the domain to forward packets along the Equal-Cost Multi-Path (ECMP)-aware shortest path toward that prefix. When attached to a router's unique `/32` loopback with the `N` (Node) flag set, it becomes a **Node-SID** identifying that router. In IS-IS, it travels inside **Prefix-SID sub-TLV 3** under Extended IP Reachability Type-Length-Value (TLV) 135 (RFC 8667 §2.1), carrying flags `R` (Re-advertised), `N` (Node), `P` (No-Penultimate Hop Popping, PHP), `E` (Explicit-Null), `V` (0 = index), `L` (0 = global), an 8-bit `Algorithm` (`0` = standard Interior Gateway Protocol, IGP, Shortest Path First, SPF), and the 32-bit index.

**Label arithmetic and why the next hop's SRGB matters (RFC 8660 §2.4).** A router never advertises an absolute global label in Prefix-SID sub-TLV 3; it advertises an *index*. Every router computes its own incoming and outgoing labels from that index and each neighbor's SRGB:

```text
Incoming label on router R   = SRGB_base(R)  + index
Outgoing label toward NH     = SRGB_base(NH) + index   (or implicit-null if NH is the prefix originator)
```

With our uniform SRGB (`16000–23999`), `r5`'s index `5` becomes label **`16005`** on every hop. Even if a router had a different SRGB (say `r2` used `30000–37999`), forwarding would still work: `r1` computes its outgoing label from `r2`'s SRGB (`30000 + 5 = 30005`), and `r2` swaps `30005 → 16005` toward `r3`. Every router must check that the index fits within its next hop's SRGB range; if it falls outside, the router cannot push a valid label for that next hop.

**BGP-free core and recursive resolution.** Core routers `r2`, `r3`, and `r4` run no BGP and hold no routes to `192.168.1.0/24` or `192.168.2.0/24`. On ingress `r1`, internal BGP (iBGP) learns `192.168.2.0/24` with next hop `10.255.0.5`. Free Range Routing (FRR) `zebra` resolves `10.255.0.5` recursively through IS-IS, inherits its Node-SID (`16005`), and programs `encap mpls 16005` into the Linux kernel Forwarding Information Base (FIB). In `show ip route 192.168.2.0/24`, you see this as `10.255.0.5 (recursive)` resolving to `* 10.0.1.1, via eth1, label 16005`.

```mermaid
flowchart LR
  H1["h1 -> 192.168.2.10<br/>IPv4 TTL 64"] --> R1["r1 (PUSH)<br/>BGP -> 10.255.0.5<br/>push 16005, TTL 63"]
  R1 --> R2["r2 (CONTINUE)<br/>swap 16005->16005<br/>TTL 62"]
  R2 --> R3["r3 (NEXT / PHP)<br/>pop 16005<br/>TTL 61"]
  R3 --> R5["r5 (Egress)<br/>IP lookup -> h2<br/>TTL 60"]
```

Once `r1` pushes `16005`, transit router `r2` switches purely on the outer label (`CONTINUE`: swap `16005 → 16005`), and penultimate router `r3` strips it (`NEXT`: `implicit-null` pop) before handing bare IPv4 to `r5`. Each MPLS hop decrements the 8-bit MPLS Time to Live (TTL) (`63` on `r1–r2`, `62` on `r2–r3`, `61` on `r3–r5`).

```figure
type: header
title: "IS-IS Prefix-SID sub-TLV 3 (RFC 8667 §2.1), r5's Node-SID, index 5 (label 16005)"
fields:
  - {name: Type, bits: 8, value: 3, about: "3 means Prefix-SID"}
  - {name: Length, bits: 8, about: "Length of the rest in bytes"}
  - {name: Re-advertisement, short: R, bits: 1, about: "Set when the prefix was leaked or redistributed"}
  - {name: Node-SID, short: N, bits: 1, value: 1, highlight: true, about: "Set when the SID identifies the router itself"}
  - {name: No-PHP, short: P, bits: 1, about: "Set to ask the penultimate hop not to pop the label"}
  - {name: Explicit-Null, short: E, bits: 1, about: "Set to ask for an explicit-null label instead of a pop"}
  - {name: Value, short: V, bits: 1, about: "Set when the SID is a value, not an index"}
  - {name: Local, short: L, bits: 1, about: "Set when the SID has local meaning only"}
  - {name: Reserved flags, short: Rsv, bits: 2, about: "Sent as zero"}
  - {name: Algorithm, bits: 8, value: 0, about: "0 means plain shortest path first"}
  - {name: SID/Index, bits: 32, value: 5, highlight: true, about: "With V and L clear, an index added to the SRGB base (a 3-byte label otherwise)"}
```

## Global labels from one index

RFC 8660 §2.7 maps the three Segment Routing operations directly onto standard Multiprotocol Label Switching (MPLS) forwarding:

- **Push (ingress `r1`):** `r1`'s iBGP route `192.168.2.0/24` resolves via `10.255.0.5` and pushes `16005` onto every IP version 4 (IPv4) packet from `h1`.
- **Continue (transit `r2`):** `r2` swaps `16005 → 16005` toward `r3` (`10.0.3.1`). Because `r2` and `r3` share the same SRGB, the label value never changes across the core.
- **Next (penultimate hop `r3`):** Directly connected to originator `r5` with default Penultimate Hop Popping (PHP) flags (`P=0, E=0`), `r3` pops (`implicit-null`) and hands bare IPv4 to `r5`.

```show
title: Global Node-SID 16005 forwarding across the BGP-free core
text: Simulate traces PUSH on r1, CONTINUE (swap 16005→16005) on r2, and NEXT (PHP pop) on r3. After Task 1, start Steady ping h1 → h2 in Tests and run Live mode on r2–r3.
live: {link: "r2:eth2", filter: "mpls", match: "Echo", label: "MPLS 16005/16001", color: "#e8590c"}
simulate:
  - {from: h1, to: r1, label: "IPv4 192.168.2.10", at: 0, color: "#e8590c"}
  - {from: r1, to: r2, label: "PUSH 16005 | IPv4", at: 0.7, color: "#e8590c"}
  - {from: r2, to: r3, label: "SWAP 16005→16005", at: 1.4, color: "#e8590c"}
  - {from: r3, to: r5, label: "POP (PHP) | IPv4", at: 2.1, color: "#e8590c"}
  - {from: r5, to: h2, label: "IPv4 192.168.2.10", at: 2.8, color: "#e8590c"}
  - {path: [h2, r5, r3, r2, r1, h1], label: "Reply (label 16001)", at: 3.8, color: "#c2255c"}
```

**Predict.** Once every router advertises Node-SID index `i` for `10.255.0.<i>/32`, what label will you see in **Capture** (preset **MPLS**) on `r1–r2`, `r2–r3`, and `r3–r5` for an Internet Control Message Protocol (ICMP) echo request from `h1` to `h2`?

**Task 1.** Assign Node-SID indexes `1` through `5` to each router's loopback prefix on `r1` through `r5`:

```on:r1
configure terminal
router isis core
 segment-routing prefix 10.255.0.1/32 index 1
exit
end
```

```vendors
ios-xr:
  cmd: |
    router isis core
     interface Loopback0
      address-family ipv4 unicast
       prefix-sid index 1
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
junos:
  cmd: |
    set protocols isis source-packet-routing node-segment ipv4-index 1
  doc: https://apps.juniper.net/cli-explorer/info/source-packet-routing-edit-protocols-isis
sros:
  cmd: |
    configure router isis 0 interface "system" ipv4-node-sid index 1
  doc: https://documentation.nokia.com/acg/26-3-3/books/segment-routing-and-pce-classic/c086-acg-mpls-segment-routing-isis-control-plane.html
```

Configure the remaining four routers with indexes `2` through `5`:

```on:r2
configure terminal
router isis core
 segment-routing prefix 10.255.0.2/32 index 2
exit
end
```

```on:r3
configure terminal
router isis core
 segment-routing prefix 10.255.0.3/32 index 3
exit
end
```

```on:r4
configure terminal
router isis core
 segment-routing prefix 10.255.0.4/32 index 4
exit
end
```

```on:r5
configure terminal
router isis core
 segment-routing prefix 10.255.0.5/32 index 5
exit
end
```

Inspect `r1`'s BGP route and the Label Forwarding Information Bases (LFIBs) on `r2` and `r3`:

```on:r1
show ip route 192.168.2.0/24
show mpls table
```

```vendors
ios-xr:
  cmd: |
    show isis segment-routing label table
    show mpls forwarding
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
```

```on:r2
show mpls table
```

```on:r3
show mpls table
```

Compare `16005` on `r2` (transit) and `r3` (penultimate hop):

```text
--- r2 ---
 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 15000          SR (IS-IS)  10.0.1.0  implicit-null
 15001          SR (IS-IS)  10.0.3.1  implicit-null
 16001          SR (IS-IS)  10.0.1.0  implicit-null
 16003          SR (IS-IS)  10.0.3.1  implicit-null
 16004          SR (IS-IS)  10.0.1.0  16004
 16005          SR (IS-IS)  10.0.3.1  16005

--- r3 ---
 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 16001          SR (IS-IS)  10.0.3.0  16001
 16005          SR (IS-IS)  10.0.4.1  implicit-null
```

Now run **Ping h1 → h2 across SR-MPLS core** (or paste below on `h1`), then run **Steady ping h1 → h2 (30 s)** from **Tests** while opening **Capture** (preset **MPLS**) on `r1–r2`, `r2–r3`, and `r3–r5`:

```bash on:h1
ping -c 3 -W 1 192.168.2.10
```

You will see `MPLS Label: 16005` on both `r1–r2` (Time to Live, TTL 63) and `r2–r3` (TTL 62) for the echo request, and **no MPLS header** on `r3–r5` because `r3` popped it. In the return direction (`h2 → h1`), `r5` pushes `16001`, `r3` swaps `16001 → 16001`, and `r2` pops `16001`.

### What happened

Advertising Prefix-SID sub-TLV 3 (`Flags: NODE PHP`) in TLV 135 let every router compute the full LFIB directly from the IS-IS Link-State Database (LSDB) — without a single Label Distribution Protocol (LDP) message. Look at `r2`'s `show mpls table`: labels `16001` (`r1`) and `16003` (`r3`) have **`Outbound Label: implicit-null`** because `r2` is directly connected to `r1` and `r3` (penultimate hop), while `16004` (`r4`) and `16005` (`r5`) swap to themselves (`16004`, `16005`) because they are two hops away.

On `r1`, `show ip route 192.168.2.0/24` shows `10.255.0.5 (recursive)` resolving to `* 10.0.1.1, via eth1, label 16005`: `zebra` inherited the IS-IS Node-SID and programmed `encap mpls 16005` into the Linux FIB. Because `r2` and `r3` switch purely on `16005`, they carry Site A ↔ Site B traffic without holding either Local Area Network (LAN) route. Notice also the TTL trace: `h1` sends TTL `64`, `r1` decrements to `63` and pushes `16005`, `r2` decrements to `62`, `r3` pops and decrements to `61`, `r5` decrements to `60`, and `h2` receives TTL `60` (and replies arrive back at `h1` with `ttl=60`).

| Property | LDP (`mpls-ldp`) | SR-MPLS (this lab) |
|----------|---------------------|--------------------|
| Label distribution | Separate LDP sessions on every link | Carried inside IS-IS Link State Protocol Data Units (LSPs) |
| IGP–label sync race | Possible after link up | Eliminated — reachability and SID share one LSP |
| Label value across hops | Independent random local label per hop | Uniform global label (`SRGB_base + index`) |
| Core LFIB size | One entry per Forwarding Equivalence Class (FEC) | `N - 1` Node-SIDs + local Adj-SIDs (6 on `r2`) |
| Path steering | Shortest path only | Any path via Node-SID + Adj-SID stacks |

> **Think about it:** Run **Traceroute h1 → h2** from **Tests**. Why do hops 2 and 3 (`r2` and `r3`) print `*` while hop 4 (`r5`, `10.0.4.1`) replies?

<details class="deeper"><summary>Going deeper: Linux traceroute behavior and FRR BGP resolution</summary>

- **BGP-free core traceroute on Linux (`mpls_router`):** RFC 3032 §2.3.2 recommends that a Label Switching Router (LSR) without an IP return route to the traceroute source forward the generated ICMP Time Exceeded message *forward* along the Label-Switched Path (LSP) to the egress Label Edge Router (LER), which routes it back. The Linux kernel `mpls_router` module attempts a local IPv4 lookup instead; because `r2` and `r3` have no route to `192.168.1.10`, hops 2 and 3 appear as `*`.
- **Automatic BGP recursive SR-MPLS resolution in FRR:** Unlike some Network Operating Systems (NOS) that require an explicit route-policy or `bgp label-unicast` knob to resolve IPv4 unicast BGP next hops onto SR-MPLS tunnels, FRR `zebra` automatically inherits the IS-IS Prefix-SID label (`encap mpls 16005`) whenever an iBGP next hop matches an SR-MPLS-labeled IGP route.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-segment-routing-prefix-node-sids
```

## Security lens

- A compromised or misconfigured router can advertise the same Node-SID index as `r5` (a Prefix-SID collision), hijacking or blackholing traffic bound for `10.255.0.5/32`.
- Because core routers forward solely on the outer MPLS label without inspecting the inner IP header, an attacker who can inject labeled packets at the edge can reach internal loopbacks or bypass IP access lists.
- Notice it: `show isis database detail` shows two LSPs claiming the same Prefix-SID index, or `show mpls table` points `16005` at an unexpected next hop.
- Stop it: enforce IS-IS authentication and filter MPLS frames on all customer-facing interfaces so only trusted provider links accept labeled packets.

## Further consideration

1. **Prefix-SID collision and out-of-range SRGB (RFC 8660 §2.4–§2.5):** What happens if two routers accidentally advertise the same Node-SID index `5`, or if one core router has a smaller SRGB (`16000–16003`) that cannot fit index `5`? How does RFC 8660 prevent forwarding loops during a SID conflict?
2. **Anycast-SIDs (`n-flag-clear`) vs Node-SIDs:** Suppose two redundant border routers both advertise loopback `10.255.0.100/32` with Prefix-SID index `100`. Why MUST both routers clear the `N`-flag (`n-flag-clear` in FRR), and what breaks in Topology-Independent Loop-Free Alternate (TI-LFA) or Segment Routing Traffic Engineering (SR-TE) path computation if the `N`-flag is left set on an anycast prefix?

## Reference

- [RFC 8402 §3.1–§3.2](https://www.rfc-editor.org/rfc/rfc8402#section-3.1): IGP-Prefix Segment (§3.1) and Node-SID (§3.2)
- [RFC 8660 §2.4, §2.7](https://www.rfc-editor.org/rfc/rfc8660#section-2.4): SR-MPLS label calculation and PUSH/CONTINUE/NEXT operations
- [RFC 8667 §2.1](https://www.rfc-editor.org/rfc/rfc8667#section-2.1): IS-IS Prefix-SID sub-TLV 3 in TLV 135
- [RFC 3032 §2.3.2](https://www.rfc-editor.org/rfc/rfc3032#section-2.3.2): MPLS ICMP Time Exceeded forwarding
- [FRR IS-IS Segment Routing documentation](https://docs.frrouting.org/en/latest/isisd.html#segment-routing): `segment-routing prefix ... index`
