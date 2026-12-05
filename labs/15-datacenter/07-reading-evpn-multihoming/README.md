# EVPN multihoming, DF election and fast recovery

Every server plugged into a single top-of-rack leaf loses connectivity the moment that leaf reboots or fails. Dual-homing a server across two leaves eliminates that single point of failure, yet classic **Multi-Chassis Link Aggregation Group (MC-LAG)** (a Link Aggregation Group (LAG) spanning two switches) forced operators to run dedicated physical peer cables between every leaf pair, use proprietary synchronization protocols, match identical switch models, and stop at two leaves. **Ethernet Virtual Private Network (EVPN) multihoming** (Request for Comments (RFC) 7432 §8) replaces all of that with open Border Gateway Protocol (BGP) signaling over the existing spines—no peer link required.

## Presenting two leaves as one switch to the server

From the server's point of view, nothing changes: it runs standard Institute of Electrical and Electronics Engineers (IEEE) 802.3ad **Link Aggregation Control Protocol (LACP)** across its two network interfaces (`eth1` to `leaf1`, `eth2` to `leaf2`).

An LACP host only places two cables into the same active aggregator if both remote switch ports advertise the **exact same Partner System ID** (System Priority + 6-byte System MAC, such as `00:00:00:00:01:01`) and matching **Admin Key**. By configuring identical LACP `system-id-mac` and `admin-key` values on `lag1` on both `leaf1` and `leaf2`, the server sees one logical switch and hashes outbound flows across both uplinks simultaneously.

```mermaid
flowchart TD
  L1["leaf1 · 10.255.0.11<br/>lag1 · ESI ...01"]
  L2["leaf2 · 10.255.0.12<br/>lag1 · ESI ...01"]
  H1["h1 · bond0 (802.3ad)<br/>192.168.10.10"]
  L1 ---|"eth1 (active)"| H1
  L2 ---|"eth2 (active)"| H1
```

Without EVPN coordination, however, `leaf1` and `leaf2` would have no idea they share `h1`: both would forward every broadcast down to `h1` (duplicating frames), and `h1`'s Media Access Control (MAC) address would flap continuously between `leaf1` and `leaf2`.

## Ethernet Segments and the 10-byte ESI

In EVPN, the set of links connecting a multihomed server (or access switch) to two or more leaves is an **Ethernet Segment (ES)**, identified by a globally unique 10-byte **Ethernet Segment Identifier (ESI)** (RFC 7432 §5).

```figure
type: header
title: Ethernet Segment Identifier, Type 0 (RFC 7432 §5)
fields:
  - {name: ESI Type, bits: 8, value: "0x00", about: "How the value was made: 0 means an operator-configured value"}
  - {name: Operator-assigned Value, bytes: 9, highlight: true, about: "Any 9 bytes the operator picks; the same on every leaf attached to the server"}
```

The first byte specifies the ESI type:

- **Type 0 (`00:...`):** Manually assigned 9-byte operator value, such as `00:11:11:11:11:11:11:11:11:01`.
- **Type 1 (`01:...`):** Automatically derived from the 6-byte LACP Partner System MAC plus 2-byte Partner Port Key (RFC 7432 §5).
- **All zeros (`00:00:00:00:00:00:00:00:00:00`):** Reserved to mean a **single-homed** host.

An Ethernet Segment runs in one of two redundancy modes:

- **All-Active:** Both `leaf1` and `leaf2` forward unicast traffic for `h1` simultaneously, doubling access bandwidth.
- **Single-Active:** Only one leaf forwards unicast and Broadcast, Unknown Unicast, and Multicast (BUM) traffic; the second leaf stays standby until failure.

## Route Type 4 and Route Type 1: the coordination machinery

The moment `leaf1` and `leaf2` bind `lag1` to the same ESI in All-Active mode, BGP EVPN originates two route types (RFC 7432 §8.1–§8.4) that replace the old MC-LAG peer link completely:

### Route Type 4 — Ethernet Segment (ES) Route

Each leaf attached to `es-h1` advertises a **Route Type 4** containing its Route Distinguisher (RD), the 10-byte ESI, and its Originating Router Internet Protocol (IP) address (`10.255.0.11` or `10.255.0.12`).

Crucially, Route Type 4 is tagged with a special **ES-Import Route Target (RT)** automatically derived from bytes 1–6 of the ESI (RFC 7432 §7.6). Because only leaves configured with that exact ESI import that ES-Import RT, **`leaf1` and `leaf2` auto-discover each other**, while remote leaf `leaf3` ignores Route Type 4 completely. This scoped discovery is what drives Designated Forwarder election.

### Route Type 1 — Ethernet Auto-Discovery (A-D) Route

Each multihomed leaf also originates **Route Type 1** in two distinct flavors, both imported by remote leaves like `leaf3`:

| Flavor | Ethernet Tag ID | Route Targets carried | Purpose |
|---|---|---|---|
| **A-D per-ES** | `0xFFFFFFFF` (`MAX-ET`) | All EVIs on the segment | Carries the **ESI Label Extended Community** (signaling All-Active vs Single-Active) and enables **Mass Withdraw** |
| **A-D per-EVI** | `0` (per Virtual LAN (VLAN) / Ethernet VPN Instance (EVI)) | Single EVI RT (`target:65500:10010`) | Carries the L2 VXLAN Network Identifier (VNI) (`10010`) and tells remote leaves which VXLAN Tunnel Endpoints (VTEPs) can reach this ESI in this EVI, enabling **Aliasing** |

```figure
type: header
title: EVPN Route Type 1, Ethernet Auto-discovery (RFC 7432 §7.1)
fields:
  - {name: Route Type, bits: 8, value: 1, about: "Which kind of EVPN route this is"}
  - {name: Length, bits: 8, value: 25, about: "Size in bytes of the route-specific fields that follow"}
  - {name: Route Distinguisher, short: RD, bytes: 8, about: "Makes routes from different tenants unique"}
  - {name: Ethernet Segment Identifier, short: ESI, bytes: 10, highlight: true, about: "Names the server link (Ethernet Segment) the route is about; all zeros for a single-homed server"}
  - {name: Ethernet Tag ID, bytes: 4, about: "A VLAN tag, or all ones (the maximum value) for a per-segment route (RFC 7432 §8.2)"}
  - {name: MPLS Label, bytes: 3, about: "Label used for aliasing; zero for a per-segment route (RFC 7432 §8.2)"}
```

```mermaid
sequenceDiagram
  participant L1 as leaf1 (es-h1)
  participant L2 as leaf2 (es-h1)
  participant S1 as spine1 (RR)
  participant L3 as leaf3 (remote)
  L1->>S1: Type 4 ES (ES-Import RT)
  S1->>L2: Reflect Type 4 ES (leaf1)
  L2->>S1: Type 4 ES (ES-Import RT)
  S1->>L1: Reflect Type 4 ES (leaf2)
  Note over L1,L2: Auto-discovered -> run DF election
  L1->>S1: Type 1 A-D (per-ES + per-EVI)
  L2->>S1: Type 1 A-D (per-ES + per-EVI)
  S1->>L3: Reflect both Type 1 A-D routes
  Note over L3: Ready for Aliasing and Mass Withdraw
```

Meanwhile, whenever `leaf1` learns `h1`'s MAC address locally, it advertises `h1` in **Route Type 2** with the **non-zero ESI `00:11:11:11:11:11:11:11:11:01`** instead of all zeros. That non-zero ESI links `h1`'s MAC entry to the Ethernet Segment across the entire fabric.

## Designated Forwarder (DF) election

When remote server `h2` on `leaf3` sends an Address Resolution Protocol (ARP) broadcast, `leaf3` uses ingress replication (Route Type 3) to send one Virtual Extensible LAN (VXLAN) copy to `leaf1` and one copy to `leaf2`. If both leaves forwarded that broadcast down `lag1`, `h1` would receive every broadcast and multicast frame twice.

**Designated Forwarder (DF) election** (RFC 7432 §8.5) prevents duplicates: for each Ethernet Segment and Ethernet VPN Instance (EVI), the leaves that discovered each other via Route Type 4 elect **exactly one DF** to forward BUM traffic down `lag1`. Every **non-DF** leaf drops BUM traffic headed down `lag1`, while continuing to forward *unicast* traffic at full line rate.

Three DF election algorithms are standardized:

- **Modulo (default, RFC 7432 §8.5 & RFC 8365 §8.1.5):** All candidate leaves sort their VTEP IP addresses in ascending order (`0` to `N-1`). For VXLAN, the winner is index `VNI mod N`. It requires zero configuration, but adding or rebooting a leaf changes `N` and reshuffles which leaf is DF across nearly every VLAN.
- **Highest Random Weight — HRW (RFC 8584 §3):** Each candidate computes a deterministic hash over `(VNI, ESI, VTEP-IP)` and the highest weight wins. BUM traffic spreads evenly across leaves, and when one leaf fails, only the VLANs it owned move—nothing else reshuffles.
- **Preference-based (RFC 9785, updating RFC 8584):** Operators assign an explicit 16-bit numeric preference to each leaf in the **DF Election Extended Community** carried on Route Type 4. Highest preference (or lowest, if configured) wins deterministically, making maintenance drains predictable.

If two peering leaves accidentally configure *different* DF election algorithms, RFC 8584 requires both to fall back to default Modulo election so they never disagree and elect two DFs at once.

## Split horizon: VXLAN Local Bias

One more loop hazard remains: what if `h1` itself sends an ARP broadcast up `eth1` to `leaf1`? `leaf1` replicates that broadcast across VXLAN to both `leaf3` (for `h2`) and `leaf2` (because `leaf2` is in the Route Type 3 flood list). If `leaf2` happened to be the DF for `es-h1`, `leaf2` would forward `h1`'s own broadcast right back down `eth2` to `h1`!

In Multiprotocol Label Switching (MPLS) EVPN, leaves add a special ESI MPLS label to stop this (RFC 7432 §8.3). VXLAN has no MPLS label stack, so **RFC 8365 §8.3.1** defines **Local Bias**: when a BUM VXLAN packet arrives at `leaf2`, `leaf2` checks the **outer source IP** (`10.255.0.11`). Because `leaf2` knows from Route Type 4 that `10.255.0.11` shares `es-h1`, `leaf2` suppresses forwarding that packet back out `lag1` while still delivering it to any other single-homed local ports.

## Aliasing and Mass Withdraw

Two final mechanisms make All-Active multihoming fast both in steady state and during failures:

### Aliasing (RFC 7432 §8.4)

Suppose `h1` hashes its initial ARP request up `eth1` to `leaf1` only. `leaf1` learns `h1`'s MAC and advertises Route Type 2 (`ESI = ...01`, next hop `10.255.0.11`), while `leaf2` has never seen a frame from `h1`. Without aliasing, `leaf3` would send 100% of `h2 → h1` traffic to `leaf1` alone.

With **Aliasing**, `leaf3` inspects `h1`'s Route Type 2, sees its non-zero ESI `00:11:...01`, looks up all leaves advertising **Route Type 1 (A-D per-EVI)** for that ESI (`10.255.0.11` and `10.255.0.12`), and installs an Equal-Cost Multi-Path (ECMP) forwarding group across **both** leaves—even though `leaf2` never advertised `h1`'s MAC.

### Mass Withdraw (RFC 7432 §8.2)

Imagine `lag1` on `leaf1` connects not one server, but a blade chassis or virtual switch holding 2,000 MAC addresses. If `leaf1–h1` fails, withdrawing 2,000 individual Route Type 2 MAC updates takes seconds.

With **Mass Withdraw**, `leaf1` withdraws its **single Route Type 1 (A-D per-ES)** for `es-h1`. The instant `leaf3` receives that single BGP withdrawal, `leaf3` removes `10.255.0.11` from the `es-h1` ECMP group and shifts all 2,000 MACs onto `leaf2` in one atomic operation—long before the individual Route Type 2 withdrawals even finish arriving.

## What goes wrong and how you'd see it

| Symptom | Likely cause | What to check |
|---|---|---|
| Server `bond0` puts only 1 of 2 links into the active aggregator | Mismatched LACP `system-id-mac` or `admin-key` between `leaf1` and `leaf2` | Host `/proc/net/bonding/bond0` Partner MAC / Aggregator ID and leaf LAG config |
| Both `leaf1` and `leaf2` elect themselves DF (missing peer in candidate list) | Mismatched 10-byte ESI between `leaf1` and `leaf2`, or Route Type 4 not reflected | `ethernet-segments detail` candidate list and spine Route Type 4 table |
| Remote leaf `leaf3` sends all traffic for `h1` to one leaf only | Aliasing ECMP disabled on `leaf3` (`ecmp 1` default), or missing Route Type 1 per-EVI | `leaf3` MAC table destination (`vtep:` vs `esi:`) and `bgp-evpn ecmp` setting |
| Server loses half its outbound traffic when `leaf1` loses all spine uplinks | `lag1` stayed up on isolated `leaf1` without uplink tracking | Leaf operational group / uplink tracking and BGP neighbor state |

## Check your understanding

1. Server `h1` connects `eth1` to `leaf1` and `eth2` to `leaf2` with 802.3ad LACP, but `bond0` leaves `eth2` in standby with a different Aggregator ID. What LACP parameter is most likely mismatched between `leaf1` and `leaf2`?

   <details class="deeper"><summary>Answer</summary>

   The LACP Partner System ID (`system-id-mac` or `system-priority`) or `admin-key`. Both leaves must advertise identical values so `h1` treats them as one logical switch.

   </details>

2. Why does remote leaf `leaf3` import Route Type 1 (A-D) for `es-h1` while ignoring Route Type 4 (ES) for `es-h1`?

   <details class="deeper"><summary>Answer</summary>

   Route Type 4 carries an ES-Import Route Target derived from the ESI, which only leaves attached to `es-h1` (`leaf1` and `leaf2`) import for DF election. Route Type 1 carries the tenant EVI Route Target (`target:65500:10010`), so every leaf in `tenant-a`—including `leaf3`—imports it for Aliasing and Mass Withdraw.

   </details>

3. `leaf1` (preference `200`) is elected DF and `leaf2` (preference `100`) is non-DF for `es-h1` in All-Active mode. Does `leaf2` drop *unicast* packets destined for `h1`?

   <details class="deeper"><summary>Answer</summary>

   No. DF election governs **BUM** (Broadcast, Unknown Unicast, and Multicast) traffic sent down the Ethernet Segment. In All-Active mode, both DF and non-DF leaves forward unicast traffic at full speed.

   </details>

4. How does VXLAN EVPN prevent `leaf2` from looping a broadcast originated by `h1` on `leaf1` back down to `h1`, without using MPLS labels?

   <details class="deeper"><summary>Answer</summary>

   **Local Bias** (RFC 8365 §8.3.1): `leaf2` checks the outer VXLAN source IP (`10.255.0.11`), recognizes it as a peer sharing `es-h1` from Route Type 4, and suppresses forwarding that BUM frame back out `lag1`.

   </details>

## Where you'll see this

- `dc-evpn-multihoming-mc-lag-no-peer-link`: configuring LACP `lag1` with a shared `system-id-mac` across `leaf1` and `leaf2`.
- `dc-evpn-multihoming-esi-type-4-type-1`: binding `es-h1` to a 10-byte ESI and inspecting Route Type 4 and Route Type 1.
- `dc-evpn-multihoming-df-election`: configuring RFC 9785 preference-based DF election (`200` vs `100`) and inspecting DF candidates.
- `dc-evpn-multihoming-aliasing-mass-withdraw`: enabling `ecmp 2` aliasing on `leaf3` and running a Mass Withdraw failover drill.
- `dc-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
