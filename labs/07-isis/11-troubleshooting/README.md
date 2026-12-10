# IS-IS troubleshooting

## Before you start

Finish `isis-operations-convergence-hmac-md5-auth`; you should be comfortable diagnosing Intermediate System to Intermediate System (IS-IS) adjacencies, Link State Protocol Data Units (LSPs), multi-area levels, and operational controls on Nokia Service Router Linux (SR Linux) and FRRouting (FRR).

## Scenario

An overnight maintenance window left a six-router multi-area IS-IS network badly broken. Users on `h1` (`192.168.1.10/24`) cannot reach the server on `h2` (`192.168.2.10/24`) or the branch loopback on `r6` (`10.255.0.6/32`).

All Internet Protocol (IP) addresses and physical links are up, so directly connected neighbors can ping each other across every point-to-point `/31`. Six independent IS-IS faults remain hidden across the routers. Your job is to investigate each ticket from live state, counters, and packet captures, find the root cause yourself, and repair the network without changing the intended topology or link metrics.

| Node | Platform | Role | Loopback | Intended Area | Interfaces |
|------|----------|------|----------|---------------|------------|
| `h1` | Host | Access client | — | — | `eth1` `192.168.1.10/24` (gw `192.168.1.1`) |
| `r1` | SR Linux | Level 1 (L1) access | `10.255.0.1/32` (`system0`) | `49.0001` | `e1-1` `10.0.1.0/31` → `r2`, `e1-2` `192.168.1.1/24` → `h1` |
| `r2` | SR Linux | L1/L2 border | `10.255.0.2/32` (`system0`) | `49.0001` | `e1-1` `10.0.1.1/31` → `r1` (L1), `e1-2` `10.0.2.0/31` → `r3` (L2, m10), `e1-3` `10.0.3.0/31` → `r4` (L2, m40) |
| `r3` | FRR | North L2 primary | `10.255.0.3/32` (`lo`) | `49.0002` | `eth1` `10.0.2.1/31` → `r2` (m10), `eth2` `10.0.4.0/31` → `r5` (m10) |
| `r4` | FRR | South L2 backup | `10.255.0.4/32` (`lo`) | `49.0002` | `eth1` `10.0.3.1/31` → `r2` (m40), `eth2` `10.0.5.0/31` → `r5` (m10), `eth3` `10.0.6.0/31` → `r6` (m10) |
| `r5` | FRR | East L2 edge | `10.255.0.5/32` (`lo`) | `49.0002` | `eth1` `10.0.4.1/31` → `r3` (m10), `eth2` `10.0.5.1/31` → `r4` (m10), `eth3` `192.168.2.1/24` → `h2` |
| `r6` | FRR | Branch L2 router | `10.255.0.6/32` (`lo`) | `49.0002` | `eth1` `10.0.6.1/31` → `r4` (m10) |
| `h2` | Host | Server | — | — | `eth1` `192.168.2.10/24` (gw `192.168.2.1`) |

Connect with `labctl connect isis-troubleshooting r1`, or click any node in the topology.

## Concepts for this lab

Troubleshooting Intermediate System to Intermediate System (IS-IS) is fastest when you walk the protocol's four operational stages in order — from the Ethernet wire up to the Forwarding Information Base (FIB) — rather than scanning configuration files on six routers. Reading configs first encourages confirmation bias and misses silent hardware or wire-level drops. Walking bottom-up isolates any fault in two or three targeted commands because each stage depends strictly on the one before it; see the five module reading lessons (`isis-reading-framing-adjacencies-lsps`, `isis-reading-broadcast-dis`, `isis-reading-levels-hierarchy`, `isis-reading-ipv6-multi-topology`, and `isis-reading-operations-security`) for full background.

**Stage 1 — Layer 2 framing and ingress.** IS-IS runs directly inside Institute of Electrical and Electronics Engineers (IEEE) 802.3 Ethernet frames with a 3-byte Logical Link Control (LLC) header (`DSAP 0xfe`, `SSAP 0xfe`, `Control 0x03`) and Network Layer Protocol Identifier (NLPID) `0x83`. Frames target Layer 2 multicast Media Access Control (MAC) addresses (`09:00:2b:00:00:05` for point-to-point, `01:80:c2:00:00:14`/`15` for L1/L2 broadcast) rather than IP addresses. Because IS-IS frames differ from IPv4 Internet Control Message Protocol (ICMP) pings in both encapsulation and frame size (including Type-Length-Value, TLV 8 padding), frames can be dropped at the physical port hardware before the IS-IS daemon ever counts them — even while small `/31` pings succeed. Always compare physical port ingress error counters alongside IS-IS protocol PDU counters on **both** ends of a link.

**Stage 2 — Adjacency formation.** Once frames reach the IS-IS daemon, two neighbors reach `Up` only when their Hello parameters agree: circuit type (`point-to-point` vs `broadcast`), at least one compatible level (L1 with L1, or L2 with L2), a shared Area Address on Level 1 links (Level 2 ignores Area Addresses), and any configured authentication (TLV 10). Hello and hold timers do *not* need to match because each peer counts down from the Holding Time stamped in its neighbor's Hello.

On point-to-point links, Request for Comments (RFC) 5303 TLV 240 steps through `Down (2) → Initializing (1) → Up (0)` by echoing the neighbor's 6-byte System ID; seeing `Init` on one router and zero neighbors on the other is the classic fingerprint of one-way Hello reception. On broadcast Local Area Networks (LANs), TLV 6 echoes neighbor MAC addresses (Subnetwork Point of Attachment, SNPA) and routers elect a pre-emptive Designated Intermediate System (DIS).

**Stage 3 — Link-State Database (LSDB) synchronization and stability.** Once adjacencies are `Up`, routers synchronize LSPs (`<System-ID>.<Pseudonode>-<Fragment>`, where `.00` is a router LSP and non-zero values are pseudonodes) using Complete Sequence Numbers Protocol Data Units (CSNPs) and Partial Sequence Numbers PDUs (PSNPs). Every router in the domain requires a unique 6-byte System ID so its LSPs do not collide with another router's. Every LSP header carries four diagnostic signals: a 32-bit `SeqNumber` (higher wins; should stay steady on a quiet network), a 16-bit `Holdtime` counting down toward `0`, a 16-bit Fletcher `Chksum`, and header flags (`ATT/P/OL`: Attached, Partition Repair, Overload). A purged LSP has a remaining lifetime of `0` and is held for the 60-second `ZeroAgeLifetime` before it is deleted. Comparing `show isis database` or `show network-instance default protocols isis database` across routers immediately confirms whether the map is complete and calm.

<details class="deeper"><summary>Going deeper: what a calm LSP header looks like over time</summary>

A healthy database still moves slowly, so learn the normal rhythm before you call anything a fault.

- **Sequence number.** The owner adds one each time it rebuilds its LSP: on any change, and on every refresh (`lsp-refresh-interval`, 900 s by default in FRR). On a quiet network a router's number therefore rises about once every 15 minutes. The International Organization for Standardization (ISO) standard ISO/IEC 10589 §7.3.16 says the copy with the higher number wins everywhere in the area.
- **Remaining lifetime.** Each new copy starts at MaxAge (1200 s by default) and counts down on every router that holds it. The refresh resets it well before zero.
- **Checksum.** A Fletcher checksum over the LSP from the LSP ID onward, leaving out the lifetime (§7.3.11). It changes only when the content or sequence number changes.
- **Purge.** A copy that reaches lifetime 0, or that its owner withdraws, is flooded as a header with lifetime 0 and kept for ZeroAgeLifetime (60 s) so every router hears about it before it is deleted.
- **Flags.** `ATT` is set by a Level 1/Level 2 router whose Level 2 SPF reaches another area; `OL` (overload) tells other routers not to use this router for transit (RFC 3787 §4); `P` says the router supports the optional partition repair function (ISO/IEC 10589 §7.2.10).

</details>
**Stage 4 — Shortest Path First (SPF) and forwarding.** Every router runs Dijkstra's SPF independently over outbound TLV 22 neighbor metrics and hangs TLV 135 prefixes as leaves off each router vertex. At L1/L2 boundaries, L1→L2 prefix propagation is automatic, while L1 routers reach remote areas through the Attached (ATT) bit default route (`0.0.0.0/0`) or RFC 5302 leaked prefixes carrying the Up/Down bit. Finally, SPF winners compete in the Routing Information Base (RIB) by Administrative Distance (AD) / route preference (`115` on FRR, `15`/`18` on SR Linux) before entering the FIB — so a route present in the LSDB can still lose to a lower-distance route or be excluded by an LSP header flag.

## Part 1 — A disciplined IS-IS diagnostic workflow

### How to isolate any IS-IS fault without guessing

Randomly reading full configs wastes time when a network has multiple broken links. Instead, treat IS-IS as a four-stage pipeline: frames arrive at the interface, Hellos build an adjacency, flooding builds an identical Link State Database (LSDB), and Shortest Path First (SPF) populates the routing table.

When something is broken, find the **earliest stage** that disagrees with what you expect. Fixing a later stage never helps if an earlier stage is failing.

```mermaid
flowchart TD
  S["Symptom on a link or route"] --> L1{"Are frames reaching<br/>the IS-IS process?"}
  L1 -->|No| F1["Check port error counters<br/>and raw link capture"]
  L1 -->|Yes| L2{"Is the adjacency<br/>Up at the right level?"}
  L2 -->|No| F2["Compare Hello fields,<br/>drop counters, and config"]
  L2 -->|Yes| L3{"Is the LSDB complete<br/>and stable?"}
  L3 -->|No| F3["Inspect LSP IDs, flags,<br/>sequence numbers, TLVs"]
  L3 -->|Yes| L4["Inspect SPF route choice<br/>and forwarding table"]
```

**Predict:** Before running any commands, decide which single command on `r4` will tell you whether the `r4–r5` link is already healthy at Stage 2 (adjacency) and Stage 3 (LSDB), and how many neighbors you expect to see on `r4` at startup.

Start with one concrete example of what a healthy adjacency looks like on a working link (the `r4–r5` adjacency is already `Up` at startup so you can compare against it). On `r4`, check its current adjacencies and database:

```on:r4
show isis neighbor
show isis database
```

Notice `r4` already has an `Up` Level 2 adjacency to `r5` (`eth2`). In `show isis neighbor`, verify `System Id`, `Interface`, `L` (level `1`, `2`, or `12`), `State` (`Up` vs `Init`), `Holdtime` (counting down from the peer's advertised Holding Time), and `SNPA` (FRR 10.4 prints the placeholder `2020.2020.2020` on these point-to-point links, not a real MAC address). In `show isis database`, learn the columns: `LSP ID` (`*` marks the local router), `SeqNumber` (stable, not racing upward), `Chksum` (non-zero for active LSPs), `Holdtime` (counting down), and `ATT/P/OL` (flags byte). The database is not yet a clean baseline: with most backbone links down, `r4` holds only a few LSPs, and they may not all look calm. Note what you see and come back to it in Part 3. Every broken link and route in this lab deviates from a healthy state in a specific, observable way.

<details class="deeper"><summary>Going deeper: side-by-side diagnostic commands on SR Linux and FRR</summary>

| What to inspect | SR Linux | FRR |
|---|---|---|
| Instance summary & NET (Network Entity Title) | `show network-instance default protocols isis summary` | `show isis summary` |
| Neighbor / adjacency state | `show network-instance default protocols isis adjacency` | `show isis neighbor detail` |
| Interface settings & stats | `show network-instance default protocols isis interface <if> detail` | `show isis interface <if>` |
| Port ingress error counters | `info from state interface ethernet-1/X statistics` | `show interface <if>` |
| LSDB headers & flags | `show network-instance default protocols isis database` | `show isis database` |
| Full LSP TLVs (Type-Length-Values) | `info from state network-instance default protocols isis instance core level 2 link-state-database` | `show isis database detail` |
| Learned IS-IS routes | `show network-instance default route-table ipv4-unicast summary` | `show ip route isis` |

Remember that **Flows → History** records control-plane packets on every link from startup, and **Capture** lets you inspect live Protocol Data Units (PDUs) on any wire.

</details>

## Part 2 — Adjacency tickets (Tasks 1–4)

Four links have working Layer 3 connectivity (connected `/31` pings succeed) yet fail to establish the required IS-IS adjacency. Work through each ticket systematically: check neighbor state on **both** ends, inspect PDU and interface drop counters, and open **Capture** if the tables alone don't explain what is being rejected.

```show
title: Healthy IS-IS control plane across the backbone
text: "Simulate shows the target topology once all six tickets are resolved: L1 on r1–r2, L2 across r2–r6, and h1 ↔ h2 taking the primary north path r2–r3–r5."
simulate:
  - {from: r1, to: r2, label: "L1 IIH (Area 49.0001)", at: 0, color: "#1c7ed6"}
  - {from: r2, to: r3, label: "L2 IIH (primary)", at: 0.8, color: "#2b8a3e"}
  - {from: r3, to: r5, label: "L2 IIH (primary)", at: 1.5, color: "#2b8a3e"}
  - {from: r2, to: r4, label: "L2 IIH (backup)", at: 2.0, color: "#1c7ed6"}
  - {from: r4, to: r6, label: "L2 IIH (branch)", at: 2.4, color: "#1c7ed6"}
  - {path: [h1, r1, r2, r3, r5, h2], label: "h1 → h2 via north path", at: 3.4, color: "#e8590c"}
```

**Predict:** Before inspecting the four down links, list at least four distinct reasons an IS-IS adjacency can fail even when `/31` IP pings work on the link, and predict which counter or table would reveal each one.

**Task 1.** **Ticket 1 — West access link (`r1–r2`):** `h1` cannot reach anything beyond its gateway `r1`, and `r1` shows zero neighbors on `ethernet-1/1.0`. Investigate `r1` and `r2`, find why the Level 1 adjacency will not form, and repair it so `r1` and `r2` reach `up` at Level 1.

Start your investigation on both sides:

```on:r1
show network-instance default protocols isis summary
show network-instance default protocols isis adjacency
```

```on:r2
show network-instance default protocols isis summary
show network-instance default protocols isis adjacency
```

**Task 2.** **Ticket 2 — North-west backbone link (`r2–r3`):** `r2` (`e1-2`) and `r3` (`eth1`) should form a Level 2 backbone adjacency with metric `10`, but no neighbor appears on either side. Investigate `r2` and `r3` and bring the Level 2 adjacency to `up`.

```on:r2
show network-instance default protocols isis interface ethernet-1/2.0 detail
```

```on:r3
show isis summary
show running-config
```

**Task 3.** **Ticket 3 — North-east backbone link (`r3–r5`):** Even once `r3` joins the Level 2 backbone, the link between `r3` (`eth2`) and `r5` (`eth1`) stays down and PDU drop counters climb. Investigate `r3` and `r5`, identify what is rejecting the control frames, and restore the Level 2 adjacency.

```on:r5
show isis summary
show isis neighbor
show running-config
```

**Task 4.** **Ticket 4 — South-west backbone link (`r2–r4`):** On `r2–r4` (`r2 e1-3` ↔ `r4 eth1`), the two routers disagree sharply about neighbor state. Inspect `r4`'s neighbor table and interface settings alongside `r2`'s physical interface counters and a packet capture on `r2–r4`, then fix the fault so `r2` and `r4` reach `up` at Level 2.

```on:r2
show network-instance default protocols isis adjacency
info from state interface ethernet-1/3 statistics
```

```on:r4
show isis neighbor
show isis interface eth1
```

### What happened

After Tasks 1–4, every point-to-point link in the topology should show an `Up` adjacency at its intended level (`L1` on `r1–r2`, `L2` on every link between `r2` and `r6`). Notice how each of those four failures left a distinct fingerprint — one in the Network Entity Title (NET) summary, one in the router capability configuration, one in `isisd` PDU drop counters, and one at the physical port ingress layer before frames ever reached the IS-IS daemon.

## Part 3 — Path selection and database stability tickets (Tasks 5–6)

Having all adjacencies `Up` is only half the story. Two deeper problems still affect forwarding and database health across the Level 2 backbone.

```mermaid
flowchart LR
  r2["r2 (L1/L2)"] -->|"m10 (primary)"| r3["r3 (North L2)"]
  r3 -->|"m10"| r5["r5 (East L2)"]
  r2 -->|"m40 (backup)"| r4["r4 (South L2)"]
  r4 -->|"m10"| r5
  r4 -->|"m10"| r6["r6 (Branch L2)"]
```

**Predict:** With all adjacencies up, calculate the expected north vs south Level 2 cost from `r2` to `192.168.2.0/24` behind `r5`, and predict how many non-pseudonode Level 2 LSPs `r2` should hold once the backbone database is clean.

**Task 5.** **Ticket 5 — Unexpected path to `h2`:** The north backbone (`r2–r3–r5`, total link cost `10 + 10 = 20`) is designed to carry primary traffic, while the south path (`r2–r4–r5`, cost `40 + 10 = 50`) is backup only. Yet `r2` is not routing `192.168.2.0/24` via `r3` (`10.0.2.1`). Inspect the Level 2 LSDB headers on `r2` and the configuration on `r3`, find why SPF is avoiding `r3` for transit, and restore primary north-path forwarding.

```on:r2
show network-instance default protocols isis database
show network-instance default route-table ipv4-unicast prefix 192.168.2.0/24
```

On SR Linux 25.10 the `Attributes` column of that database table can stay blank even when an LSP carries a flag. To read the header flags themselves, list the full Level 2 LSPs and look at each one's `flags`:

```on:r2
info from state network-instance default protocols isis instance core level 2 link-state-database
```

**Task 6.** **Ticket 6 — Unstable backbone database and unreachable branch (`r6`):** Check the Level 2 LSDB on `r2` and try pinging `h2` (`192.168.2.10`) and `r6` (`10.255.0.6`) from `h1`. Even with `r4–r6` physically up, `r2` does not hold five clean, stable Level 2 LSPs for `r2`–`r6` and one LSP's sequence number keeps climbing rapidly. Diagnose the conflict between the affected routers, fix it, and confirm end-to-end reachability from `h1` to both `h2` and `r6`.

```on:r2
show network-instance default protocols isis database
```

```on:r6
show isis summary
show isis database
```

```bash on:h1
ping -c 2 -W 1 192.168.2.10
ping -c 2 -W 1 10.255.0.6
traceroute -n -q1 -w1 192.168.2.10
traceroute -n -q1 -w1 10.255.0.6
```

Run **Traceroute h1 → h2**, **Traceroute h2 → h1**, and **Traceroute h1 → r6 loopback** from the **Tests** panel. Forward and return traffic between `h1` and `h2` should both cross `r1–r2–r3–r5` symmetrically, and `h1 → r6` should reach `10.255.0.6` with zero packet loss.

### What happened

Every stage of the four-step diagnostic pipeline is now clean: frames enter every interface without ingress errors, all six adjacencies are `Up` at their intended levels, the Level 2 LSDB holds five distinct, stable non-pseudonode LSPs (`0000.0000.0002.00-00` through `0000.0000.0006.00-00`) with no unexpected flags or sequence-number churn, and SPF routes `h1 ↔ h2` symmetrically over the primary north path while reaching `r6` via `r4`.

## Implementation notes

- **SR Linux on `r1` and `r2` (L1 / L1-L2 boundary):** `r1` runs SR Linux so its `default` routing table has no container management `0.0.0.0/0` shadowing the Level 1 default route. `r2` also runs SR Linux because SR Linux 25.10 implements Request for Comments (RFC) 1195 §3.2 automatic L1→L2 prefix propagation natively, whereas FRR 10.4 `isisd` sets the L1 Attached bit on `level-1-2` routers without propagating L1 prefixes into Level 2 LSPs.
- **Reading counters across vendors:** When an adjacency fails on a mixed SR Linux ↔ FRR link, always compare *both* the protocol PDU counters (`show isis summary` on FRR, `show network-instance default protocols isis summary` on SR Linux) and the physical interface counters (`info from state interface ethernet-1/X statistics`). A drop below the routing daemon leaves protocol drop counters at zero.
- **Per-task solutions:** If you get stuck on one ticket and want to see how it behaves once repaired, `labctl solve isis-troubleshooting --task N` applies the fix for Ticket `N` alone without solving the rest of the lab.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check isis-troubleshooting
```

## Further consideration

1. **Triage order during a multi-fault outage:** When six things break at once in a real network, fixing them in the wrong order can hide root causes or trigger transient blackholes. Which of the four diagnostic layers (physical/ingress, adjacency, LSDB, forwarding) should you stabilize first, and why?
2. **Detecting silent LSDB conflicts before customers notice:** Which telemetry metrics (such as LSP regeneration rate, sequence-number delta per minute, or unexpected LSP header flags) would you alert on in a production backbone to catch database instability within seconds?
3. **Why ping succeeding on a `/31` does not clear Layer 2:** You saw at least one link where IPv4 ping across the `/31` worked fine while IS-IS failed to form an adjacency. Why can small Internet Control Message Protocol (ICMP) echo packets cross a link cleanly while IS-IS control frames fail at Layer 2?
4. **Preventing maintenance leftovers:** Human mistakes during maintenance windows cause a large share of Interior Gateway Protocol (IGP) incidents. What automated pre-check and post-check workflow (comparing live operational state against intended topology, flags, and primary paths) would catch every failure class in this lab before closing a change ticket?

## Reference

- [RFC 1142](https://www.rfc-editor.org/rfc/rfc1142) (ISO/IEC 10589): IS-IS framing, LSP headers, broadcast LANs, and ATT bit
- [RFC 1195](https://www.rfc-editor.org/rfc/rfc1195): Integrated IS-IS for IP, NET format, L1/L2 hierarchy, and area matching
- [RFC 3787 §4–§5](https://www.rfc-editor.org/rfc/rfc3787#section-4): IS-IS operational recommendations: the overload bit and moving from narrow to wide metrics
- [RFC 5302](https://www.rfc-editor.org/rfc/rfc5302): Domain-wide prefix distribution (L2→L1 route leaking and Up/Down bit)
- [RFC 5303](https://www.rfc-editor.org/rfc/rfc5303): Point-to-point three-way handshake (TLV 240)
- [RFC 5304](https://www.rfc-editor.org/rfc/rfc5304): IS-IS cryptographic authentication (HMAC-MD5, TLV 10)
- [RFC 5305](https://www.rfc-editor.org/rfc/rfc5305): Wide metrics — Extended IS Reachability (TLV 22) and Extended IP Reachability (TLV 135)
- [RFC 5309](https://www.rfc-editor.org/rfc/rfc5309): Point-to-point operation over LAN
- [Nokia SR Linux 25.10 IS-IS Configuration Guide](https://documentation.nokia.com/srlinux/): SR Linux IS-IS operational state, interface statistics, and LSDB commands
- [FRRouting 10.4 IS-IS Documentation](https://docs.frrouting.org/en/latest/isisd.html): FRR `show isis summary`, `show isis neighbor`, `show isis interface`, and `show isis database`
- [ISO/IEC 10589:2002](https://standards.iso.org/ittf/PubliclyAvailableStandards/c030932_ISO_IEC_10589_2002(E).zip): §7.3.11 LSP checksum, §7.3.16 sequence numbers, lifetime and purges
- [FRR isisd source, isis_constants.h](https://github.com/FRRouting/frr/blob/master/isisd/isis_constants.h): FRR defaults: MaxAge 1200 s, ZeroAgeLifetime 60 s, LSP refresh 900 s
- [RFC 1142 §7.2.9.2 and §7.2.10](https://www.rfc-editor.org/rfc/rfc1142#section-7.2.9.2): setting the Attached flag; the optional partition repair function (P bit)
- [Nokia SR Linux 25.7 Routing Protocols Guide: IS-IS](https://documentation.nokia.com/srlinux/25-7/books/routing-protocols/is-is.html): route preferences L1 internal 15, L2 internal 18; LSP lifetime 1200 s and refresh 600 s defaults
- [SR Linux 25.10.1 YANG, srl_nokia-isis.yang](https://github.com/nokia/srlinux-yang-models/blob/v25.10.1/srlinux-yang-models/srl_nokia/models/network-instance/srl_nokia-isis.yang): defaults: Hello interval 9 s (3 s while DIS), multiplier 3, route preference L1/L2 internal 15/18 and external 160/165, LSP refresh = half the 1200 s lifetime (600 s), Hello padding disabled
