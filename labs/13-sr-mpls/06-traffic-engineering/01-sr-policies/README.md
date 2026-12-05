# SR Policies, segment lists, and Binding SIDs

## Scenario

Six Free Range Routing (FRR) routers form a dual-plane Segment Routing over Multiprotocol Label Switching (SR-MPLS) core between headend `r1` (serving `h1`) and tailend `r5`, which hosts Bulk (`h2`, `192.168.2.0/24`) and Gold (`h3`, `192.168.3.0/24`) behind the same Border Gateway Protocol (BGP) next hop `10.255.0.5`. Intermediate System to Intermediate System (IS-IS) Level 2, SR-MPLS (Segment Routing Global Block, SRGB `16000–23999`, Node Segment Identifiers `1–6`), and internal BGP (iBGP) are already up.

Right now all traffic follows the cheaper north plane (`r1–r2–r3–r5`, cost `30`) while the south plane (`r1–r4–r6–r5`, cost `60`) sits idle. In this lab you instantiate your first Segment Routing Traffic Engineering (SR-TE) Policy on `r1` with a Binding Segment Identifier (BSID) and zero per-tunnel state on core routers.

| Node | Role | Loopback | Node-SID | Plane (metric/link) |
|------|------|----------|----------|---------------------|
| `r1` | Headend (Provider Edge) | 10.255.0.1/32 | `1` (`16001`) | `eth1` → `r2` (10), `eth2` → `r4` (20) |
| `r2`, `r3` | North transit | `.2`, `.3` | `16002`, `16003` | North plane (total cost 30) |
| `r4`, `r6` | South transit | `.4`, `.6` | `16004`, `16006` | South plane (total cost 60) |
| `r5` | Tailend (Provider Edge) | 10.255.0.5/32 | `5` (`16005`) | Serves Bulk (`h2`) and Gold (`h3`) |

## Before you start

- `srmpls-reading-policies-and-flex-algo`: SR Policy architecture, candidate paths, Binding SIDs, and first-segment Penultimate Hop Popping (PHP) reduction.
- `srmpls-ti-lfa-bfd-failover`: SR-MPLS Node-SID stacks and Multiprotocol Label Switching (MPLS) Label Forwarding Information Base (LFIB) tables.
- `bgp-policy-communities-communities-localpref`: BGP route-maps and extended communities.

## Concepts for this lab

**Why SR-TE replaces RSVP-TE.** Plain Interior Gateway Protocol (IGP) routing always forwards along the lowest-metric path — here the north plane (`r1–r2–r3–r5`, total cost `30`), leaving the south plane (`r1–r4–r6–r5`, cost `60`) unused. In traditional MPLS Traffic Engineering with Resource Reservation Protocol Traffic Engineering (RSVP-TE, Request for Comments, RFC 3209), steering traffic off the IGP shortest path required signaling soft-state `Path` and `Resv` messages hop by hop across every transit router. In a full mesh of `100` Provider Edge (PE) routers, midpoint routers had to maintain and periodically refresh nearly `10,000` Label Switched Paths (`O(N²)` state).

**Segment Routing Policy Architecture (RFC 9256)** removes midpoint tunnel state completely. Core routers (`r2`, `r3`, `r4`, `r6`) run only plain IS-IS SR-MPLS and know nothing about individual traffic-engineered tunnels. Instead, **headend `r1`** encodes the entire engineered path as an ordered MPLS label stack (**segment list**) pushed onto each packet at ingress; every transit router simply executes its normal SR-MPLS swap or pop operation on the top label.

**The SR Policy hierarchy (RFC 9256 §2.1–§2.5).** Every SR Policy is **unidirectional** and uniquely identified at its headend by the 3-tuple **`<Headend, Color, Endpoint>`**:

- **Headend:** the router instantiating the policy and pushing the stack (`r1`, `10.255.0.1`).
- **Color:** a 32-bit integer encoding transport intent (`100` = Gold).
- **Endpoint:** the tailend Internet Protocol (IP) address (`r5`, `10.255.0.5`).

Inside a policy live one or more **candidate paths**, each uniquely identified by `<Protocol-Origin, Originator, Discriminator>` and assigned a 32-bit **preference** (default `100`). Each candidate path points to one or more **segment lists** — ordered lists of Segment Identifiers (SIDs) numbered by `index` (`index 10` is the top label, `index 20` sits beneath it). Before activating a candidate path, the headend runs a **validity check (RFC 9256 §5.1)**: a segment list is valid only if its **first segment** resolves in the headend's local MPLS Label Forwarding Information Base (LFIB). Among all valid candidate paths, the highest preference becomes active.

```mermaid
flowchart TD
  P["SR Policy: &lt;r1, color 100, 10.255.0.5&gt;"] --> CP["Candidate Path: BACKUP (pref 100)"]
  CP --> SL["Segment List VIA-NORTH: [16002, 16005]"]
  SL --> LFIB["LFIB BSID 24001 → 10.0.1.1, label 16005"]
```

**Binding SID (BSID) and label-space separation (RFC 9256 §3; RFC 8402 §5).** Every active SR Policy allocates a local **BSID** — an MPLS label that represents the entire policy in the headend's LFIB. The BSID must come from outside both the SRGB (`16000–23999`, reserved for global Node-SIDs) and the Segment Routing Local Block (SRLB, `15000–15999`, reserved for local Adj-SIDs); here you assign **`24001`**. Any traffic steered into `<color 100, endpoint 10.255.0.5>` (or arriving on the wire with top label `24001`) is forwarded using the active candidate path's segment list, and `24001` stays constant even when the active candidate path changes later.

**First-segment PHP reduction step by step (RFC 8660 §2.10).** When FRR `pathd` validates `VIA-NORTH` (`[16002, 16005]`), it looks up the first segment (`16002`, `r2`'s Node-SID) in Zebra's LFIB. Because `r2` is directly connected to `r1` on `eth1`, `16002` resolves to nexthop `10.0.1.1` with Penultimate Hop Popping (PHP, `implicit-null`, label `3`). Pushing `16002` only to pop it before transmitting on `eth1` would waste 4 bytes of MPLS header, so `pathd` strips `16002` locally (**first-segment PHP reduction**) and installs `24001 → 10.0.1.1 outLabel 16005`. If the first segment were a non-adjacent router such as `r3` (`16003`), `r1` would keep `16003` on top of the stack.

**What it looks like in `show` output.** In Free Range Routing (FRR), `pathd` owns SR-TE policy state and pushes resolved Binding SIDs to `zebra`, which programs the Linux kernel Multiprotocol Label Switching (MPLS) forwarding table. In `show sr-te policy`, read **`Endpoint`** (`10.255.0.5`), **`Color`** (`100`), **`BSID`** (`24001`), and **`Status`** (`Active` once the first segment resolves). In `show sr-te policy detail`, `*` marks the winning candidate path alongside **`Preference`**, **`Type: explicit`**, and **`Protocol-Origin: Local`**. In `show mpls table`, BSID **`24001`** appears with **`Type: SR-TE`**, **`Nexthop: 10.0.1.1`**, and **`Outbound Label: 16005`**. See `srmpls-reading-policies-and-flex-algo` for the full architecture.

## Stateless core traffic engineering

In this lab you instantiate policy `<color 100, endpoint 10.255.0.5>` on `r1` with BSID `24001` and a first candidate path `BACKUP` (`preference 100`) using explicit segment list `VIA-NORTH` (`16002, 16005`).

```show
title: Stateless core forwarding with an explicit SR-TE segment list
text: Only headend r1 holds SR-TE state. Core routers simply execute normal PHP and swap operations on Node-SIDs already in their IS-IS LFIB.
simulate:
  - {from: r1, to: r2, label: "BSID 24001 → [16005] (pref 100)", at: 0, color: "#1c7ed6"}
  - {from: r2, to: r3, label: "SWAP 16005→16005", at: 0.8, color: "#1c7ed6"}
  - {from: r3, to: r5, label: "PHP POP → IPv4", at: 1.6, color: "#1c7ed6"}
```

**Predict.** You are about to define `segment-list VIA-NORTH` with two labels (`16002` for `r2`, then `16005` for `r5`). Because `r2` is directly connected to `r1` (so `16002` has Penultimate Hop Popping, PHP `implicit-null` on `r1`), how many labels will `r1` actually program in `show mpls table` for BSID `24001`?

**Task 1.** On `r1`, configure FRR `pathd` (`segment-routing` → `traffic-eng`) with explicit segment list `VIA-NORTH` (`16002`, `16005`), policy `color 100 endpoint 10.255.0.5`, `binding-sid 24001`, and backup candidate path `preference 100`:

```on:r1
configure terminal
segment-routing
 traffic-eng
  segment-list VIA-NORTH
   index 10 mpls label 16002
   index 20 mpls label 16005
  exit
  policy color 100 endpoint 10.255.0.5
   binding-sid 24001
   candidate-path preference 100 name BACKUP explicit segment-list VIA-NORTH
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
      segment-list VIA-NORTH
       index 10 mpls label 16002
       index 20 mpls label 16005
      policy GOLD-TO-R5
       color 100 end-point ipv4 10.255.0.5
       binding-sid mpls 24001
       candidate-paths
        preference 100
         explicit segment-list VIA-NORTH
  doc: https://www.cisco.com/c/en/us/support/docs/routers/asr-9000-series-aggregation-services-routers/223048-understand-segment-routing-traffic.html
junos:
  cmd: |
    set protocols source-packet-routing segment-list VIA-NORTH hop1 label 16002
    set protocols source-packet-routing segment-list VIA-NORTH hop2 label 16005
    set protocols source-packet-routing source-routing-path GOLD-TO-R5 to 10.255.0.5
    set protocols source-packet-routing source-routing-path GOLD-TO-R5 color 100
    set protocols source-packet-routing source-routing-path GOLD-TO-R5 binding-sid 24001
    set protocols source-packet-routing source-routing-path GOLD-TO-R5 primary VIA-NORTH
  doc: https://apps.juniper.net/feature-explorer/feature/4152
sros:
  cmd: |
    configure router segment-routing sr-policies static-policy "GOLD-TO-R5"
     color 100
     endpoint 10.255.0.5
     preference 100
     segment-list 1
  doc: https://documentation.nokia.com/sr/22-10/books/Segment%20Routing%20and%20PCE%20User%20Guide/segment-rout-with-mpls-data-plane-sr-mpls.html
```

Inspect the policy and BSID entry in `r1`'s LFIB:

```on:r1
show sr-te policy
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

Policy `<color 100, endpoint 10.255.0.5>` is `Active`, and `24001` appears in `show mpls table` as type `SR-TE` via `10.0.1.1` (`r2`) with outbound label `16005`:

```text
 Endpoint    Color  Name  BSID   Status
 ----------------------------------------
 10.255.0.5  100          24001  Active

 Inbound Label  Type        Nexthop   Outbound Label
 -----------------------------------------------------
 24001          SR-TE       10.0.1.1  16005
```

### What happened

Reading `show sr-te policy` and `show mpls table` confirms how `pathd` and `zebra` cooperate:

- **`show sr-te policy`:** displays the policy key (**`Endpoint: 10.255.0.5`**, **`Color: 100`**), its allocated **`BSID`** (`24001`), and **`Status: Active`** (meaning at least one candidate path resolved its first segment). In `show sr-te policy detail`, the `*` marks the active candidate path, **`Type: explicit`** shows a static segment list, and **`Protocol-Origin: Local`** confirms local Command-Line Interface (CLI) configuration.
- **`show mpls table`:** lists `24001` with **`Type: SR-TE`**, **`Nexthop: 10.0.1.1`** (`r2`), and **`Outbound Label: 16005`**.

FRR `pathd` validated the first segment (`16002`) against Zebra's LFIB (`16002 → 10.0.1.1 implicit-null`). Because `r1` is already the penultimate hop for `16002`, **first-segment PHP reduction** stripped `16002` at the headend and installed BSID `24001 → 10.0.1.1 outLabel 16005` into the kernel MPLS table — saving 4 bytes of header overhead while preserving the exact path.

> **Think about it:** What would happen to policy `<color 100, endpoint 10.255.0.5>` if the first label in `VIA-NORTH` were `16099` (a label that does not exist in `r1`'s MPLS table)?

<details class="deeper"><summary>Going deeper: FRR 10.4 pathd policy name caveat</summary>

While interactive `vtysh` accepts an optional `name <WORD>` line directly under `policy color ... endpoint ...`, loading a policy `name` via `vtysh -f` (used by `frr.conf` startup and `labctl solve`) crashes `pathd` in FRR 10.4.1. Candidate-path names (`name BACKUP` / `name PRIMARY`) work cleanly in both interactive and batch modes.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srmpls-traffic-engineering-sr-policies
```

## Security lens

- A BSID (`24001`) is a live MPLS label in `r1`'s LFIB: if an untrusted edge link accepts labeled MPLS frames, an attacker can send packets with label `24001` directly into a premium Gold SR-TE tunnel.
- If a compromised Path Computation Element (PCE) or operator pushes a bogus segment list, traffic steered into `<color 100, endpoint 10.255.0.5>` can be silently diverted through an eavesdropping midpoint without changing any Internet Protocol (IP) route.
- Notice it: `show sr-te policy detail` shows an unexpected `Protocol-Origin` or segment list, and `show mpls table` lists unexpected `SR-TE` BSID entries.
- Stop it: drop labeled MPLS frames on all customer-facing interfaces, authenticate Path Computation Element Communication Protocol (PCEP) sessions with Transport Layer Security (TLS), and audit `show sr-te policy` against intended configuration.

## Further consideration

1. **SR-TE vs RSVP-TE scaling and admission control:** Removing `O(N²)` midpoint state from core routers is SR-TE's biggest win over RSVP-TE — yet RSVP-TE gave every transit router per-hop bandwidth reservation state. Without midpoint reservation state, how does a large SR-TE carrier prevent ten independent headends from saturating the same link? (Consider a stateful PCE using PCEP, RFC 8664.)
2. **Hierarchical BSIDs and Maximum SID Depth (MSD):** In a 10-hop Wide Area Network (WAN) requiring strict hop-by-hop link pinning, an explicit label stack can exceed hardware MSD (often 6–10 labels). How do Binding SIDs (RFC 9256 §3) let you stitch two shorter SR Policies hierarchically to stay under MSD?

## Reference

- [RFC 9256 §2–§3](https://www.rfc-editor.org/rfc/rfc9256#section-2): Segment Routing Policy Architecture — `<headend, color, endpoint>` (§2.1) and Binding SID (§3)
- [RFC 3209](https://www.rfc-editor.org/rfc/rfc3209): RSVP-TE extensions for MPLS tunnels
- [RFC 8660 §2.7, §2.10](https://www.rfc-editor.org/rfc/rfc8660#section-2.7): SR-MPLS label stack operations and PHP
- [FRR `pathd` SR-TE documentation](https://docs.frrouting.org/en/latest/pathd.html): `segment-routing traffic-eng`, `segment-list`, `policy color endpoint`, `binding-sid`, and `show sr-te policy`
