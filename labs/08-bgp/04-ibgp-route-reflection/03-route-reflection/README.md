# Route reflection, loop prevention, and out-of-band forwarding

## Scenario

`rr1` now holds valid, best Internal Border Gateway Protocol (iBGP) routes for both `ce1` (`172.16.1.1/32`) and `ce3` (`172.16.3.1/32`) with reachable Provider Edge (PE) loopback next hops, yet iBGP split horizon stops `rr1` from passing them to `pe2` or `pe3`. In this lab you turn `rr1` into a Route Reflector (RR) inside Autonomous System (AS) 65000, whose core runs Intermediate System to Intermediate System (IS-IS), inspect its loop-prevention attributes, and verify that customer traffic bypasses `rr1` completely.

| Node | Role / AS | Loopback | IS-IS link metrics |
|---|---|---|---|
| `rr1` | Route reflector, AS 65000 | `10.255.0.10/32` | `eth1–eth3` metric `100` → `pe1`, `pe2`, `pe3` |
| `pe1`, `pe2`, `pe3` | PEs, AS 65000 | `10.255.0.1/32`, `.2/32`, `.3/32` | `pe1–pe2` and `pe2–pe3` metric `10` |
| `ce1`, `ce3` | Customers, AS 65101 / 65103 | `172.16.1.1/32`, `.3.1/32` | External Border Gateway Protocol (eBGP) to `pe1`, `pe3` |

## Concepts for this lab

In the previous lab (`bgp-ibgp-route-reflection-next-hop-self`), `next-hop-self` made `ce1`'s and `ce3`'s prefixes valid on `rr1`, yet iBGP split horizon stopped `rr1` from forwarding them to `pe2` or `pe3`. **Route Reflection (Request for Comments (RFC) 4456)** eliminates the `n(n-1)/2` full-mesh requirement by letting a designated **Route Reflector (RR)** selectively relax split horizon for its **clients** — reducing `100` routers from `4,950` sessions to `99` (or `198` with two redundant RRs), with zero extra configuration on the clients themselves.

RFC 4456 §6 divides an RR's iBGP neighbors into **clients** and **non-clients** and enforces three propagation rules: routes from an eBGP peer go to everyone; routes from a **client** are reflected to all other clients, all non-clients, and all eBGP peers; and routes from a **non-client** are reflected only to clients and eBGP peers — never from one non-client to another (so RRs and non-clients still form a small full mesh at the top).

Because relaxing split horizon introduces a loop risk whenever multiple RRs peer with each other, RFC 4456 §8 adds two **optional, non-transitive** path attributes during reflection:

- **`ORIGINATOR_ID` (Attribute Type `9`):** Created by the **first** RR to reflect a route, set to the 32-bit Router ID of the router that injected the route into the AS (`10.255.0.1` for `pe1`). Subsequent RRs leave it untouched. If `pe1` ever receives an update carrying its own Router ID in `ORIGINATOR_ID`, it discards it.
- **`CLUSTER_LIST` (Attribute Type `10`):** Every RR prepends its 4-byte `CLUSTER_ID` (`10.255.0.10` on `rr1`, defaulting to the RR's Router ID) as the route passes through. If an RR sees its own `CLUSTER_ID` already in `CLUSTER_LIST`, it discards the update.

Trace `172.16.1.1/32` across AS `65000`: `pe1` sends it to `rr1` with `NEXT_HOP = 10.255.0.1`; `rr1` stamps `ORIGINATOR_ID = 10.255.0.1` and `CLUSTER_LIST = [10.255.0.10]`, preserves `NEXT_HOP = 10.255.0.1` (RFC 4456 §10), and reflects it to `pe2` and `pe3`. When `pe3` advertises `172.16.1.1/32` over eBGP to `ce3`, `pe3` strips both optional non-transitive attributes, prepends `65000` to `AS_PATH`, and rewrites `NEXT_HOP` to `172.31.3.0`.

Preserving `NEXT_HOP` separates the **control plane** from the **data plane**: `pe3` resolves `10.255.0.1` through IS-IS along `pe3–pe2–pe1` (cost `10 + 10 + 10 = 30`) rather than via `rr1` (cost `100 + 100 + 10 = 210`). Because AS `65000` forwards plain Internet Protocol (IP) packets without Multiprotocol Label Switching (MPLS) tunnels, transit router `pe2` must still be an RR client so its Forwarding Information Base (FIB) knows `172.16.1.1/32`. In `show bgp ipv4 unicast 172.16.1.1/32` on `pe3`, look for `10.255.0.1 (metric 30) from 10.255.0.10 (10.255.0.1)` and `Originator: 10.255.0.1, Cluster list: 10.255.0.10`. For the full reflection matrix and best-path tie-breakers, see `bgp-reading-ibgp-and-best-path`.

## Before you start

- `bgp-ibgp-route-reflection-next-hop-self`: `next-hop-self` and the iBGP split-horizon rule.

## Route reflection and out-of-band forwarding

**Route Reflection** (Request for Comments (RFC) 4456) replaces an `n(n-1)/2` full mesh with a hub-and-spoke control plane. One router (`rr1`) marks its neighbors (`pe1`, `pe2`, `pe3`) as **clients**. Think of a central office noticeboard: each PE posts its routes once, and the board relays them to every other client. Crucially, **clients need zero extra config**, and `rr1` **never changes `NEXT_HOP`** when reflecting (RFC 4456 §10), so traffic still flows directly between edge routers.

| Route learned from | Reflected / advertised to (RFC 4456 §6) |
|---|---|
| **eBGP peer** | All clients, all non-clients, all eBGP peers |
| **RR client** | All **other** clients, all non-clients, all eBGP peers |
| **Non-client iBGP peer** | All **clients** and all eBGP peers (**never** another non-client) |

Breaking split horizon creates a loop risk if reflectors peer with each other. RFC 4456 §8 stops intra-AS loops with two optional, non-transitive attributes added during reflection (and stripped at eBGP borders):

- **`ORIGINATOR_ID`:** The first RR stamps the 32-bit router-id of the router that injected the route into the AS (`10.255.0.1` for `pe1`). If `pe1` ever sees its own router-id here, it discards the update.
- **`CLUSTER_LIST`:** Every RR prepends its 4-byte `CLUSTER_ID` (`10.255.0.10` on `rr1`). If an RR sees its own `CLUSTER_ID` already present, it discards the update.

Keeping `rr1` out of the data path relies on preserved `NEXT_HOP` plus Interior Gateway Protocol (IGP) metric engineering: Intermediate System to Intermediate System (IS-IS) gives `pe1–pe2–pe3` metric `10` and `rr1` links metric `100`, so `pe1` reaches `10.255.0.3` at cost `30` via `pe2` rather than `210` via `rr1`. Notice `pe2` must still be an RR client because AS 65000 runs pure hop-by-hop Internet Protocol (IP) forwarding (no Multiprotocol Label Switching (MPLS) tunnels yet).

```mermaid
flowchart TD
  RR["rr1 (control plane only)<br/>IS-IS links metric 100"]
  PE1["pe1"] -.->|iBGP| RR
  PE2["pe2"] -.->|iBGP| RR
  PE3["pe3"] -.->|iBGP| RR
  CE1["ce1"] --> PE1
  PE1 -->|"data (metric 10)"| PE2
  PE2 -->|"data (metric 10)"| PE3
  PE3 --> CE3["ce3"]
```

```show
title: Route reflection across AS65000 (preserving NEXT_HOP)
text: After Task 1, rr1 reflects pe1's route to pe2 and pe3 with ORIGINATOR_ID 10.255.0.1, CLUSTER_LIST 10.255.0.10, and NEXT_HOP still 10.255.0.1.
simulate:
  - {from: pe1, to: rr1, label: "UPDATE 172.16.1.1/32 NH=.1", at: 0, color: "#1c7ed6"}
  - {from: rr1, to: pe2, label: "Reflect NH=.1 ORIG=.1 CL=.10", at: 1.0, color: "#2b8a3e"}
  - {from: rr1, to: pe3, label: "Reflect NH=.1 ORIG=.1 CL=.10", at: 1.1, color: "#2b8a3e"}
  - {from: pe3, to: ce3, label: "eBGP UPDATE (AS 65000 65101)", at: 2.2, color: "#2b8a3e"}
```

**Predict:** Once `rr1` reflects `172.16.1.1/32` to `pe3`, what exact values will `pe3` show for `Next Hop`, `Originator`, and `Cluster list`? Will `ce3` see `ORIGINATOR_ID` or `CLUSTER_LIST`, and will a traceroute from `ce1` to `ce3` touch `rr1`?

**Task 1.** On `rr1`, set `bgp cluster-id 10.255.0.10` and designate the `CLIENTS` peer-group as `route-reflector-client`:

```on:rr1
configure terminal
router bgp 65000
 bgp cluster-id 10.255.0.10
 address-family ipv4 unicast
  neighbor CLIENTS route-reflector-client
 exit-address-family
exit
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65000
     bgp cluster-id 10.255.0.10
     address-family ipv4 unicast
      neighbor CLIENTS route-reflector-client
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/configuration/xe-16-9/irg-xe-16-9-book/irg-neighbor-options.html
```

Inspect the reflected route on `pe3` and `ce3`:

```on:pe3
show bgp ipv4 unicast 172.16.1.1/32
show ip route 172.16.1.1/32
```

```on:ce3
show bgp ipv4 unicast 172.16.1.1/32
```

On `pe3`, `172.16.1.1/32` arrives with `Next Hop 10.255.0.1 (metric 30)`, `Originator: 10.255.0.1`, and `Cluster list: 10.255.0.10`, and is advertised to `ce3` (`172.31.3.1`):

```text
BGP routing table entry for 172.16.1.1/32, version 3
Paths: (1 available, best #1, table default)
  Advertised to peers:
  172.31.3.1
  65101
    10.255.0.1 (metric 30) from 10.255.0.10 (10.255.0.1)
      Origin IGP, metric 0, localpref 100, valid, internal, best (First path received)
      Originator: 10.255.0.1, Cluster list: 10.255.0.10
```

Read every clue in `pe3`'s entry: `Advertised to peers: 172.31.3.1` confirms `pe3` passed the route to `ce3`; `10.255.0.1 (metric 30)` proves `rr1` preserved `pe1`'s `NEXT_HOP` and `pe3` reaches it via `pe2` at IS-IS cost `30` (`10 + 10 + 10`) rather than `210` via `rr1`; `from 10.255.0.10 (10.255.0.1)` shows `rr1` sent the update on behalf of originator `pe1`; and `Originator` / `Cluster list` carry RFC 4456's loop-prevention tags.

Now run **Traceroute ce1 → ce3 (loopback)** and **Steady ping ce1 → ce3 (60 s)** in **Tests** and watch **Flows**: Internet Control Message Protocol (ICMP) packets cross `ce1 → pe1 → pe2 → pe3 → ce3` (`172.31.1.0` → `10.1.12.1` → `10.1.23.1` → `172.16.3.1`) and never touch `rr1`.

### What happened

Marking `CLIENTS` as `route-reflector-client` lifted split horizon on `rr1`, so `rr1` reflected customer routes to all other clients while preserving `NEXT_HOP` (`10.255.0.1` and `10.255.0.3`). `pe3` stripped `ORIGINATOR_ID` and `CLUSTER_LIST` at the eBGP border (`ce3` never sees them), and recursive IS-IS lookup steered customer packets over `pe1–pe2–pe3`, decoupling control plane from data plane.

<details class="deeper"><summary>Going deeper: RFC 4456 attribute codes, tie-breakers, and vendor syntax</summary>

RFC 4456 obsoletes RFC 2796 and RFC 1966. `ORIGINATOR_ID` (attribute type `9`) and `CLUSTER_LIST` (attribute type `10`) are optional, non-transitive attributes. RFC 4456 §9 also adds two steps near the end of Border Gateway Protocol (BGP) best-path selection (`bgp-best-path-decision-localpref`): `ORIGINATOR_ID` replaces BGP Router ID for reflected paths, and a shorter `CLUSTER_LIST` wins if still tied.

**Vendor syntax:** Free Range Routing (FRR) configures `bgp cluster-id <id>` and `neighbor <peer> route-reflector-client` under `address-family ipv4 unicast` (Internet Protocol version 4 (IPv4)). Nokia SR Linux uses `route-reflector { cluster-id <id>; client true; }` under the BGP group or neighbor.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ibgp-route-reflection-route-reflection
```

## Security lens

- A Route Reflector is a high-value central point: compromising `rr1` lets an attacker inject or blackhole routes across the entire AS from one box.
- Misconfiguring `CLUSTER_ID` or reflecting routes without loop checks can cause persistent control-plane update storms.
- Notice it: inspect `Originator` and `Cluster list` with `show bgp ipv4 unicast 172.16.1.1/32` on clients and monitor BGP update rates on `rr1`.
- Stop it: harden `rr1` management access, isolate it out-of-band with high IGP metrics (or no transit forwarding), and deploy redundant RRs with distinct `CLUSTER_ID`s.

## Further consideration

1. Production backbones deploy at least two RRs (`rr1`, `rr2`). Should they share the same `CLUSTER_ID` or use distinct `CLUSTER_ID`s (their own Router IDs)? Compare memory usage against blackholing risk during a single-link partition.
2. In this pure-IP lab, `pe2` had to learn the full BGP table just to transit packets. How do MPLS Label Distribution Protocol (LDP) (`mpls-ldp`), Segment Routing over MPLS (SR-MPLS) (`srmpls-segment-routing`), or Segment Routing over IPv6 (SRv6) (`srv6-locators-sids`) enable a **BGP-free core**?

## Reference

- [RFC 4456 §6, §8–§10](https://www.rfc-editor.org/rfc/rfc4456#section-6): BGP Route Reflection rules, `ORIGINATOR_ID`, `CLUSTER_LIST`, and `NEXT_HOP` preservation
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `route-reflector-client` and `bgp cluster-id`
- [Nokia SR Linux 25.10 BGP Documentation](https://documentation.nokia.com/srlinux/): SR Linux `route-reflector`
