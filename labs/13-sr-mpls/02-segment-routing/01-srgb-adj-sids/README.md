# IS-IS SR-Capabilities, SRGB, and automatic Adjacency-SIDs

## Scenario

Five Free Range Routing (FRR) routers form a service-provider backbone linking Site A (`h1`) on `r1` to Site B (`h2`) on `r5`. Intermediate System to Intermediate System (IS-IS) Level 2 is up across all five routers, and `r1` and `r5` exchange the site Local Area Networks (LANs) over internal Border Gateway Protocol (iBGP) in Autonomous System (AS) 65000.

The core routers (`r2`, `r3`, `r4`) run no Border Gateway Protocol (BGP) and have no routes to either LAN, so `h1` cannot reach `h2` yet. In this lab you turn on Segment Routing over Multiprotocol Label Switching (SR-MPLS) inside IS-IS and watch every router advertise its global label block and local link labels.

| Node | Role | Loopback | Network Entity Title (NET) | Interfaces |
|------|------|----------|----------------------------|------------|
| `h1` | Site A host | — | — | `eth1` 192.168.1.10/24 → `r1` |
| `r1` | Provider Edge (PE) | 10.255.0.1/32 | `49.0001.0000.0000.0001.00` | `eth1` 10.0.1.0/31 → `r2` (metric 10), `eth2` 10.0.2.0/31 → `r4` (metric 20), `eth3` 192.168.1.1/24 → `h1` |
| `r2` | Core (P) | 10.255.0.2/32 | `49.0001.0000.0000.0002.00` | `eth1` 10.0.1.1/31 → `r1` (metric 10), `eth2` 10.0.3.0/31 → `r3` (metric 10) |
| `r3` | Core (P) | 10.255.0.3/32 | `49.0001.0000.0000.0003.00` | `eth1` 10.0.3.1/31 → `r2` (metric 10), `eth2` 10.0.4.0/31 → `r5` (metric 10) |
| `r4` | Core (P) | 10.255.0.4/32 | `49.0001.0000.0000.0004.00` | `eth1` 10.0.2.1/31 → `r1` (metric 20), `eth2` 10.0.5.0/31 → `r5` (metric 20) |
| `r5` | Provider Edge (PE) | 10.255.0.5/32 | `49.0001.0000.0000.0005.00` | `eth1` 10.0.4.1/31 → `r3` (metric 10), `eth2` 10.0.5.1/31 → `r4` (metric 20), `eth3` 192.168.2.1/24 → `h2` |
| `h2` | Site B host | — | — | `eth1` 192.168.2.10/24 → `r5` |

## Before you start

- `srmpls-reading-sids-and-igp`: MPLS shim header, Segment Routing Global Block (SRGB) and Segment Routing Local Block (SRLB) label arithmetic, IS-IS Type-Length-Value (TLV) encodings, and Adjacency Segment Identifier (Adj-SID) flags.
- `mpls-ldp`: Multiprotocol Label Switching (MPLS) push/swap/pop and Label Forwarding Information Base (LFIB) forwarding.
- `isis-fundamentals-wide-metrics-steering`: IS-IS Level 2 Link State Protocol Data Units (LSPs) and TLV encodings.

## Concepts for this lab

**Why Segment Routing replaces LDP.** Classic Multiprotocol Label Switching (MPLS) required Label Distribution Protocol (LDP) alongside your Interior Gateway Protocol (IGP). Every router maintained separate Transmission Control Protocol (TCP) and User Datagram Protocol (UDP) LDP sessions on every link, picked independent random labels per hop, and had to keep LDP synchronized with IS-IS. When a link bounced, IS-IS could converge faster than LDP and route packets onto a link that had no label yet, blackholing traffic. Segment Routing (Request for Comments, RFC 8402) removes LDP entirely by carrying Segment Identifiers (SIDs) inside IS-IS's own Link State Protocol Data Units (LSPs), so topology and labels converge in one atomic database update.

**How IS-IS floods Segment Routing state.** Turning on SR-MPLS does not start a new neighbor handshake or a new transport session. Instead, each router re-originates its existing Level 2 LSP (for example `r1.00-00`) with a higher sequence number, attaching new sub-Type-Length-Values (sub-TLVs) defined in RFC 8667. IS-IS floods those LSPs across the area into every router's Link-State Database (LSDB). Because every router holds the exact same LSDB, every router learns every peer's label blocks and link labels directly from IS-IS without exchanging per-FEC label mappings.

**The MPLS shim header.** Every SR-MPLS instruction is a 20-bit MPLS label inside a 4-byte shim header inserted between the Ethernet header and the Internet Protocol (IP) header: **Label** (20 bits, values `0–1048575`), **Traffic Class (TC)** (3 bits for Quality of Service, displayed as `Exp` in Wireshark), **Bottom of Stack (`S`)** (1 bit: `1` on the deepest label directly above IP, `0` when more labels sit underneath), and **Time to Live (TTL)** (8 bits, decremented by one at each MPLS hop). A router always acts only on the outermost label.

```figure
type: header
title: MPLS shim header, one label stack entry (RFC 3032 §2.1; TC renamed by RFC 5462)
fields:
  - {name: Label, bits: 20, highlight: true, about: "The segment: 0-15 reserved, Prefix-SIDs from the SRGB"}
  - {name: Traffic Class, short: TC, bits: 3, about: "Queueing priority, formerly the EXP bits"}
  - {name: Bottom of Stack, short: S, bits: 1, about: "1 on the last label before the IP packet"}
  - {name: Time to Live, short: TTL, bits: 8, about: "Decremented at each MPLS hop"}
```

**Global vs local label blocks: SRGB and SRLB.** SR-MPLS divides a router's label space into two scopes (RFC 8402 §4). The **Segment Routing Global Block (SRGB)** is a contiguous label range reserved for *global* Prefix-SIDs. On the wire, IS-IS advertises it as a 3-byte `Range` plus a starting `Base` label: a base of `16000` and range of `8000` spans `16000` through `16000 + 8000 - 1 = 23999`. Operators configure a uniform SRGB across all routers so any global index produces the same MPLS label on every hop, making captures and forwarding tables immediately readable. The **Segment Routing Local Block (SRLB)** (default `15000–15999` in FRR) is reserved for *local* SIDs that only the advertising router interprets.

**Adjacency-SIDs (Adj-SIDs) step by step.** An Adj-SID (RFC 8402 §3.4) identifies one unidirectional link to a specific IS-IS neighbor. As soon as you enable SR-MPLS on `r1`, IS-IS automatically allocates one dynamic Adj-SID per active adjacency (`15000` toward `r2` on `10.0.1.1`, `15001` toward `r4` on `10.0.2.1`) and advertises each inside TLV 22 Sub-TLV 31. When a packet arrives at `r1` with `15000` on top, `r1` looks up `15000` in its Label Forwarding Information Base (LFIB), **pops** the label (`implicit-null`, RFC 8660 §2.11), and forwards the packet directly out `eth1` to `r2`, ignoring Shortest Path First (SPF). Popping is mandatory because the "cross `r1–r2`" instruction is complete once the packet leaves `r1`, exposing either the next label in a stack or the inner IP header.

```mermaid
flowchart LR
  Pkt["Packet arrives at r1<br/>Top label: 15000"] --> LFIB["r1 LFIB lookup<br/>15000 -> 10.0.1.1<br/>action: POP (implicit-null)"]
  LFIB --> Out["Transmit out eth1 to r2<br/>(15000 removed)"]
```

Because Adj-SIDs have strictly local significance (`L=1`), `r1` and `r2` can both allocate label `15000` without conflict: on `r1` it points toward `r2`, while on `r2` it points toward `r1`.

**IS-IS sub-TLVs (RFC 8667) and what you will see in `show` output.** Enabling SR-MPLS adds four sub-TLVs to each router's LSP, which FRR summarizes in `show isis segment-routing node` (SRGB, SRLB, Algorithm, and Maximum SID Depth, MSD) and `show mpls table` (the LFIB):

| IS-IS TLV | Sub-TLV | RFC 8667 | Purpose and wire fields |
|-----------|---------|----------|-------------------------|
| TLV 242 (Router Capability) | Sub-TLV 2 (SR-Capabilities) | §3.1 | MPLS flags (`I`: IPv4, `V`: IPv6) and SRGB descriptors (on the wire: 3-byte `Range` followed by nested SID/Label `Base`) |
| TLV 242 (Router Capability) | Sub-TLV 19 (SR-Algorithm) | §3.2 | Supported SPF algorithms (`0` = standard IGP shortest path; `128–255` = Flexible Algorithm) |
| TLV 242 (Router Capability) | Sub-TLV 22 (SR Local Block) | §3.3 | SRLB (`Range` + `Base`) reserved for local SIDs |
| TLV 22 (Extended IS Reachability) | Sub-TLV 31 (Adj-SID) | §2.2.1 | Local link label with 6 flags: `F` (0=IPv4, 1=IPv6), `B` (Backup-eligible), `V` (1=absolute value), `L` (1=local), `S` (Set/bundle), `P` (1=persistent, 0=dynamic) |

In `show mpls table`, every Adj-SID appears with `Type: SR (IS-IS)`, the neighbor's interface IP as `Nexthop`, and `Outbound Label: implicit-null`. For a full walkthrough of non-uniform SRGB arithmetic and failure modes, see `srmpls-reading-sids-and-igp`.

## Carrying labels inside IS-IS

When you enable IS-IS Segment Routing on `r1` through `r5`, each router immediately re-originates its Level 2 LSP carrying TLV 242 (SR-Capabilities, SR-Algorithm, SRLB) and automatically allocates one dynamic Adj-SID (`F=0, B=0, V=1, L=1, S=0, P=0`) inside TLV 22 for every up IS-IS neighbor. Because `r1` and `r5` are Provider Edge routers with iBGP sessions over a BGP-free core, `r2`, `r3`, and `r4` still have no route to `192.168.1.0/24` or `192.168.2.0/24` — and without global Prefix-SIDs yet, `r1` still cannot encapsulate customer packets.

```show
title: IS-IS LSPs carrying TLV 242 SRGB and TLV 22 Adj-SIDs
text: Simulate shows each router re-originating its L2 LSP with SR-Capabilities and Adj-SIDs. Live mode animates real IS-IS CSNPs and LSPs on r1–r2.
live: {link: "r1:eth1", filter: "isis", match: "LSP|CSNP|PSNP", label: "IS-IS LSP/CSNP", color: "#2b8a3e"}
simulate:
  - {from: r1, to: r2, label: "L2 LSP (SRGB 16000+8000)", at: 0, color: "#2b8a3e"}
  - {from: r1, to: r4, label: "L2 LSP (SRGB 16000+8000)", at: 0.1, color: "#2b8a3e"}
  - {from: r2, to: r3, label: "L2 LSP (Adj-SID 15001)", at: 1.0, color: "#2b8a3e"}
  - {from: r3, to: r5, label: "L2 LSP (SRGB 16000+8000)", at: 1.9, color: "#2b8a3e"}
  - {from: r5, to: r4, label: "L2 LSP (Adj-SID 15000)", at: 2.8, color: "#2b8a3e"}
  - {from: r4, to: r1, label: "L2 LSP (SRGB 16000+8000)", at: 3.7, color: "#2b8a3e"}
```

Confirm the baseline from `h1` — `r1` has an iBGP route via `10.255.0.5`, yet bare Internet Protocol (IP) packets die in the core:

```bash on:h1
ping -c 2 -W 1 192.168.2.10
```

**Predict.** After you enable `segment-routing on` and `segment-routing global-block 16000 23999` on all five routers — without configuring any Prefix-SIDs yet — will `h1` be able to ping `h2`, and will `show mpls table` on `r1` and `r2` be empty or already populated?

**Task 1.** Enable IS-IS Segment Routing with the uniform SRGB `16000–23999` on `r1` through `r5`:

```on:r1
configure terminal
router isis core
 segment-routing on
 segment-routing global-block 16000 23999
exit
end
```

```vendors
ios-xr:
  cmd: |
    segment-routing
     global-block 16000 23999
    router isis core
     address-family ipv4 unicast
      metric-style wide
      segment-routing mpls
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
junos:
  cmd: |
    set protocols isis source-packet-routing srgb start-label 16000 index-range 8000
    set protocols isis level 2 wide-metrics-only
  doc: https://apps.juniper.net/cli-explorer/info/source-packet-routing-edit-protocols-isis
sros:
  cmd: |
    configure router segment-routing srgb start-label 16000 max-label 23999
    configure router isis 0 segment-routing prefix-sid-range global
  doc: https://documentation.nokia.com/acg/26-3-3/books/segment-routing-and-pce-classic/c086-acg-mpls-segment-routing-isis-control-plane.html
```

Apply the same `router isis core` block on `r2`, `r3`, `r4`, and `r5`:

```on:r2
configure terminal
router isis core
 segment-routing on
 segment-routing global-block 16000 23999
exit
end
```

```on:r3
configure terminal
router isis core
 segment-routing on
 segment-routing global-block 16000 23999
exit
end
```

```on:r4
configure terminal
router isis core
 segment-routing on
 segment-routing global-block 16000 23999
exit
end
```

```on:r5
configure terminal
router isis core
 segment-routing on
 segment-routing global-block 16000 23999
exit
end
```

Inspect the Segment Routing node table, `r1`'s LSP, and the MPLS LFIB on `r1` and `r2`:

```on:r1
show isis segment-routing node
show isis database detail r1.00-00
show mpls table
```

```vendors
ios-xr:
  cmd: |
    show isis database verbose r1.00-00
    show mpls forwarding
  doc: https://www.cisco.com/c/en/us/td/docs/iosxr/ncs5500/segment-routing/72x/b-segment-routing-cg-ncs5500-72x/configure-segment-routing-for-is-is-protocol.html
```

```on:r2
show mpls table
```

`show isis segment-routing node` on `r1` shows all five routers advertising SRGB `16000 - 23999`, SRLB `15000 - 15999`, algorithm `SPF`, and Maximum SID Depth (MSD):

```text
Area core:
 IS-IS L2 SR-Nodes:

 System ID       SRGB           SRLB           Algorithm  MSD
 --------------------------------------------------------------
 0000.0000.0001  16000 - 23999  15000 - 15999  SPF        0
 0000.0000.0002  16000 - 23999  15000 - 15999  SPF        0
 0000.0000.0003  16000 - 23999  15000 - 15999  SPF        0
 0000.0000.0004  16000 - 23999  15000 - 15999  SPF        0
 0000.0000.0005  16000 - 23999  15000 - 15999  SPF        0
```

Now compare `show mpls table` on `r1` and `r2`:

```text
--- r1 ---
 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 15000          SR (IS-IS)  10.0.1.1  implicit-null
 15001          SR (IS-IS)  10.0.2.1  implicit-null

--- r2 ---
 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 15000          SR (IS-IS)  10.0.1.0  implicit-null
 15001          SR (IS-IS)  10.0.3.1  implicit-null
```

### What happened

Reading `show isis segment-routing node` column by column confirms every router's SR-Capabilities:

- **`System ID`:** the router's 6-byte IS-IS identifier (`0000.0000.0001` = `r1` through `0000.0000.0005` = `r5`).
- **`SRGB`:** the advertised global label block (`16000 - 23999`, matching across all five routers).
- **`SRLB`:** the local label block (`15000 - 15999`, FRR's default).
- **`Algorithm`:** supported path-computation algorithms (`SPF` = Algorithm 0).
- **`MSD`:** advertised Maximum SID Depth (`0` means no explicit hardware stack-depth limit was configured).

In `show mpls table`, each row is one LFIB entry: **`Inbound Label`** is the top label expected on arrival, **`Type`** (`SR (IS-IS)`) identifies the owner daemon, **`Nexthop`** is the outgoing neighbor IP, and **`Outbound Label`** (`implicit-null`) means pop the label before transmitting. Notice that **both `r1` and `r2` use label `15000`**, yet on `r1` it pops toward `r2` (`10.0.1.1`) while on `r2` it pops toward `r1` (`10.0.1.0`) — proving Adj-SIDs have strictly local significance (`L=1`).

Meanwhile, `h1` still cannot ping `h2`. No router has advertised a global Prefix-SID yet, so `r1` still has no MPLS label to push for BGP next hop `10.255.0.5`.

> **Think about it:** Why does an Adjacency-SID LFIB entry always carry `implicit-null` (pop) as its outbound action instead of swapping to a downstream label?

<details class="deeper"><summary>Going deeper: FRR dynamic Adj-SID allocation vs RFC 8667 §3.3</summary>

RFC 8667 §3.3 defines the SRLB as a block for explicitly or statically allocated local SIDs (such as persistent Adj-SIDs with `P=1`), while dynamic Adj-SIDs (`P=0`) are normally drawn from a router's dynamic label pool outside both SRGB and SRLB. FRR 10.4 automatically reserves a default SRLB of `15000–15999` and allocates dynamic Adj-SIDs (`P=0`) starting at `15000` inside that SRLB.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-segment-routing-srgb-adj-sids
```

## Security lens

- Anyone who can inject an IS-IS adjacency or forge LSPs can advertise a bogus SRGB or malicious Adj-SID bindings, steering or blackholing MPLS traffic across the backbone.
- An attacker on an edge link who can send labeled MPLS packets directly to a router can invoke its local Adj-SIDs (`15000`, `15001`) to force traffic onto specific core links, bypassing normal IP routing policy.
- Notice it: `show isis segment-routing node` shows an unexpected System ID or mismatched SRGB range, and `show mpls table` lists unexpected `SR (IS-IS)` entries.
- Stop it: authenticate IS-IS adjacencies and LSPs (HMAC-SHA256 in the IS-IS security labs) and disable MPLS label acceptance on untrusted edge or host-facing interfaces (`eth3` on `r1` and `r5`).

## Further consideration

1. **Non-uniform SRGB in multi-vendor migrations:** RFC 8402 §4 permits different routers to have different SRGBs (for instance, `16000–23999` on one vendor vs `400000–465535` on another). Why does a non-uniform SRGB not break forwarding in theory, yet become an operational priority during multi-vendor deployments?
2. **Migrating a live LDP network to SR-MPLS (RFC 8661):** In a brownfield carrier core running LDP, you cannot cut over every router at once. How does the Segment Routing Mapping Server (SRMS) let SR-capable islands interoperate with legacy LDP-only routers?

## Reference

- [RFC 8402 §3–§4](https://www.rfc-editor.org/rfc/rfc8402#section-3): Segment Routing architecture — Adj-SID (§3.4) and SRGB/SRLB (§4)
- [RFC 8660 §2.11](https://www.rfc-editor.org/rfc/rfc8660#section-2.11): local Adj-SID forwarding (`POP`)
- [RFC 8667 §2.2, §3.1–§3.3](https://www.rfc-editor.org/rfc/rfc8667#section-2.2): IS-IS Adj-SID sub-TLV 31 (§2.2.1), SR-Capabilities sub-TLV 2 (§3.1), SR-Algorithm (§3.2), and SRLB (§3.3)
- [FRR IS-IS Segment Routing documentation](https://docs.frrouting.org/en/latest/isisd.html#segment-routing): `segment-routing on`, `global-block`, and `show isis segment-routing node`
