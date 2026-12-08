# SRv6 troubleshooting

## Before you start

Finish `srv6-locators-sids-srh-forwarding`, `srv6-host-steering-h-encaps-dx4`, and `srv6-l3vpn-end-dt46`; you should know how to inspect Intermediate System to Intermediate System (IS-IS) Segment Routing over IPv6 (SRv6) advertisements, Linux `seg6` / `seg6local` routes, and live packet captures.

## Scenario

An operations team recently deployed an Internet Protocol version 6 (IPv6)-only SRv6 core (`r1`–`r4`) with two Linux SRv6 gateway hosts (`h1`, `h2`) connecting dual-stack application servers `app1` and `app2`. The design intent is:

- Native IPv6 traffic between `h1` (`2001:db8:1::10`) and `h2` (`2001:db8:2::10`) is steered symmetrically over the south path (`r3`, `fc00:0:3::`).
- Internet Protocol version 4 (IPv4) traffic between `app1` (`192.168.1.10`) and `app2` (`192.168.2.10`) crosses the IPv6-only core via `h1` and `h2` using SRv6 encapsulation (forward via `r3`, return via `r2`), including full-size 1500-byte IPv4 packets with Don't Fragment (DF) set.

| Node | Role | Underlay / Loopback | SRv6 locator | App-side interface |
|------|------|---------------------|--------------|--------------------|
| `app1` | Site A server | — | — | `eth1` `192.168.1.10/24`, `2001:db8:10::10/64` |
| `h1` | Site A SRv6 host | `eth1` `2001:db8:1::10/64` | `fc00:0:10::/48` | `eth2` `192.168.1.1/24`, `2001:db8:10::1/64` |
| `r1` | West edge | `lo` `2001:db8:ffff::1/128` | `fc00:0:1::/48` | `eth1` → `r2`, `eth2` → `r3`, `eth3` → `h1` |
| `r2` | North transit | `lo` `2001:db8:ffff::2/128` | `fc00:0:2::/48` | `eth1` → `r1`, `eth2` → `r4` |
| `r3` | South transit | `lo` `2001:db8:ffff::3/128` | `fc00:0:3::/48` | `eth1` → `r1`, `eth2` → `r4` |
| `r4` | East edge | `lo` `2001:db8:ffff::4/128` | `fc00:0:4::/48` | `eth1` → `r2`, `eth2` → `r3`, `eth3` → `h2` |
| `h2` | Site B SRv6 host | `eth1` `2001:db8:2::10/64` | `fc00:0:20::/48` | `eth2` `192.168.2.1/24`, `2001:db8:20::1/64` |
| `app2` | Site B server | — | — | `eth1` `192.168.2.10/24`, `2001:db8:20::10/64` |

Three trouble tickets are open. Diagnose and fix each one without bypassing the intended SRv6 design (do not remove the south steering policies or add IPv4 routing to `r1`–`r4`).

## Concepts for this lab

For deeper background on the protocols used here, see `srv6-reading-sids-and-srh` and `srv6-reading-vpn-and-services`. This section reviews the complete SRv6 forwarding chain and the systematic methodology engineers use to isolate outages across control and data planes.

### Why SRv6 faults often leave every link and adjacency `Up`

Unlike a cut fiber or a dead Interior Gateway Protocol (IGP) adjacency, most SRv6 failures happen **inside** a node's control-to-data-plane translation or during packet processing while basic underlay reachability looks completely healthy. Every physical interface can show `UP`, every IS-IS Level 2 adjacency can stay `Up`, and every router loopback can remain pingable — yet steered or encapsulated customer traffic silently disappears.

End-to-end SRv6 forwarding depends on four independent layers succeeding at every hop along both the forward and return paths. Isolating a fault quickly means checking each layer in order rather than guessing at configuration lines.

**Layer 1 — Underlay IPv6 reachability.** IS-IS Level 2 adjacencies must be `Up`, point-to-point and Local Area Network (LAN) interfaces must carry valid IPv6 addressing and compatible link parameters, and edge routers must have routes to any host-owned locator prefixes (`fc00:0:10::/48`, `fc00:0:20::/48`). Because SRv6 rides natively over IPv6, any underlay black hole or asymmetric routing loop breaks SRv6 immediately.

**Layer 2 — SRv6 control plane (Request for Comments, RFC 9352).** On FRRouting (FRR) routers, Zebra owns each locator and hands Segment Identifiers (SIDs) from it to the routing daemons. IS-IS then advertises three things per router, each in its own record:

| What | Where in the router's IS-IS advertisement | RFC 9352 |
|---|---|---|
| "I can process SRv6" | SRv6 Capabilities sub-TLV (type 25) of the Router Capability TLV (242) | §2 |
| How many SIDs it can handle: Maximum SID Depths (MSDs) | node MSD sub-TLV of the same Router Capability TLV | §4 |
| Its locator and the SIDs inside it | SRv6 Locator Type-Length-Value (TLV) 27, plus IPv6 Reachability TLV 236 for routers without SRv6 | §5, §7 |

Every remote router installs the `/48` locator prefix into the FRR Routing Information Base (RIB) and the Linux kernel IPv6 Forwarding Information Base (FIB). It never installs the remote router's individual SIDs: RFC 9352 §5 says those are reached only through the covering locator route. So a router with no locator route for a SID's owner drops the packet, even if its IS-IS neighbor table looks clean.

**Layer 3 — Headend policies and local Segment Identifier (SID) data plane (RFC 8986).** On Linux gateway hosts, headend steering relies on `encap seg6` routes (`mode inline` for native IPv6 `H.Insert`, `mode encap` or `mode encap.red` for outer-encapsulated `H.Encaps`). When a Segment Routing Header (SRH) arrives addressed to one of the node's own interface addresses (not a `seg6local` SID route), Linux processes it only if the `seg6_enabled` sysctl allows it. The kernel takes the smaller of `net.ipv6.conf.all.seg6_enabled` and the receiving interface's value, so both must be 1; otherwise it drops the packet silently (`ipv6_srh_rcv()` in `net/ipv6/exthdrs.c`). At each waypoint or egress endpoint, the node must have a matching `encap seg6local` route programmed in the kernel FIB with the right RFC 8986 behavior (`End`, `End.X`, `End.DT4`, `End.DT6`, `End.DT46`, or `End.DX4`) and valid next-hop or Virtual Routing and Forwarding (VRF) table binding.

**Layer 4 — Packet and link mechanics (RFC 8754, RFC 8200, RFC 8201).** Transit routers ignore the SRH and route strictly by Longest-Prefix Match (LPM) on the active IPv6 destination address. Endpoint nodes inspect `Segments Left` (`SL`) and the inner `Next Header` protocol (`58` for Internet Control Message Protocol for IPv6, ICMPv6; `41` for IPv6-in-IPv6; `4` for IPv4-in-IPv6) — dropping packets when `SL` or `Next Header` contradicts the local SID's programmed behavior.

Encapsulation overhead also interacts with link Maximum Transmission Unit (MTU) limits. Outer IPv6 encapsulation (40 bytes) plus an SRH (`8 + 16 × N` bytes) increases frame size on the wire. Because IPv6 transit routers never fragment packets in flight (RFC 8200 §4.5), any link along the path that cannot carry the encapsulated frame drops it and returns an ICMPv6 Packet Too Big (Type 2) error, which interacts with IPv4 Don't Fragment (`DF`) packets and Path MTU Discovery (PMTUD, RFC 8201).

### Systematic bisection and reading diagnostic output

When a ping fails across a multi-hop SRv6 path, bisect the topology with live captures (`tcpdump -ni any`). Linux prints `In` and `Out` alongside each interface name, so watching a single node immediately proves whether a packet arrived, whether its outer destination address and `segleft` were rewritten as expected, and whether it exited toward the next hop. Once you pinpoint the node where packets enter and never leave, compare its control-plane state against its Linux kernel FIB and interface properties using the commands below:

| Command | Where | What healthy state shows |
|---|---|---|
| `show isis neighbor` | FRR router | Every core neighbor in state `Up` |
| `show isis segment-routing srv6 node` | FRR router | One row per router whose IS-IS Link State PDU (LSP) carries a Router Capability TLV (242), where the SRv6 capability and MSDs live: System ID, algorithm, and four MSDs (`SRH Max SL`, `SRH Max End Pop`, `SRH Max H.encaps`, `SRH Max End D`) |
| `show ipv6 route isis` | FRR router | `/48` locator routes for every remote core router (`fc00:0:<i>::/48`) |
| `show segment-routing srv6 sid` | FRR router | Local SIDs, their RFC 8986 `Behavior`, `Context`, and `Locator` |
| `ip -6 route show` | Router or host shell | Remote `/48` locators plus local `encap seg6local` and `encap seg6` entries |
| `nf-srv6 show` | Linux gateway host | Active `seg6` headend policies and `seg6local` endpoint actions |
| `tcpdump -ni any ip6 proto 43` | Router or host shell | `In` and `Out` SRH packets showing `DA`, `segleft`, `last-entry`, and inner header |

<details class="deeper"><summary>Going deeper: what the four SRv6 MSD columns mean</summary>

An MSD is a promise about how much SRv6 work a router can do on one packet, so a headend never builds a segment list the path can't process. RFC 9352 §4 defines four, and `show isis segment-routing srv6 node` prints one column for each:

| Column | RFC 9352 name (MSD type) | Meaning | If 0 or not advertised |
|---|---|---|---|
| `SRH Max SL` | Maximum Segments Left (41) | the largest `Segments Left` it accepts before running a SID's behavior | 0 |
| `SRH Max End Pop` | Maximum End Pop (42) | how many SIDs it can have in an SRH and still remove it (the Penultimate Segment Popping (PSP) or Ultimate Segment Popping (USP) flavors) | it cannot pop the SRH |
| `SRH Max H.encaps` | Maximum H.Encaps (44) | how many SIDs it can push as a headend | it can only use one-SID policies, with no SRH |
| `SRH Max End D` | Maximum End D (45) | how many SIDs an SRH may hold when it decapsulates (`End.DT4`, `End.DX4` …) | it cannot decapsulate a packet that has an SRH |

FRR 10.4 advertises 3, 3, 2 and 5 by default (`isisd/isis_srv6.h`).

</details>

<details class="deeper"><summary>Going deeper: reading an SRH in tcpdump</summary>

The SRH has an 8-byte fixed part followed by 16 bytes per segment (RFC 8754 §2): `Next Header` (what follows the SRH: 4 for IPv4, 41 for IPv6, 58 for ICMPv6), `Hdr Ext Len`, `Routing Type` (4), `Segments Left`, `Last Entry`, `Flags`, `Tag`, then `Segment List[0]` … `[n]`. The list is stored in reverse: `[0]` is the **last** segment of the path, and `Segments Left` is the index of the next one to visit.

`tcpdump` prints these as `type=4`, `segleft=`, `last-entry=`, `tag=` and one `[i]address` per entry (`print-rt6.c`). Three readings settle most questions:

- **At a transit router**, the destination address and `segleft` are the same on `In` and `Out`: transit nodes never touch the SRH (RFC 8754 §4.2).
- **At a segment endpoint running `End`**, `segleft` goes down by one on the way `Out`, and the new destination address equals `[segleft]`.
- **At the final SID**, `segleft` must be 0. A decapsulating behavior then removes the outer header, so on the egress interface you see the inner packet with no IPv6 wrapper at all.

</details>

## Part 1 — A methodical SRv6 troubleshooting workflow

### How to divide an SRv6 outage into layers

Test the four layers from the bottom up so you isolate the exact node and table before changing any configuration:

```mermaid
flowchart TD
  L1["1. Underlay IPv6 IGP<br/>Are IS-IS adjacencies and loopbacks up?"] --> L2["2. SRv6 Control Plane<br/>Are locators advertised in IS-IS and installed in FIB?"]
  L2 --> L3["3. Local SID Data Plane<br/>Does each node program the right seg6local action?"]
  L3 --> L4["4. Packet & Link Mechanics<br/>Do SRH fields, encapsulation, and link limits match?"]
```

Compare what enters a node (`ethX In` in `tcpdump`) against what leaves it (`ethY Out`). A packet that enters a router or host and never exits pinpoints the exact node where forwarding stopped — then check that node's routing table, `seg6local` entries, sysctls, and interface parameters.

**Predict:** Suppose every IS-IS adjacency across `r1`–`r4` is `Up`, yet steered SRv6 traffic disappears somewhere in the core. Which layer in the workflow above would you check first, and which command separates a control-plane advertisement failure from a data-plane forwarding failure?

## Part 2 — Ticket 1: host-to-host IPv6 black hole

### Symptom

Click **Ticket 1 test: ping h1 → h2 (IPv6)** in **Tests**, or run:

```bash on:h1
ping -6 -c3 -W1 2001:db8:2::10
```

All packets time out, even though `h1` can ping its gateway `2001:db8:1::1` and all IS-IS adjacencies across `r1`–`r4` are `Up`.

```show
title: Tracing Ticket 1 across the south path
text: Use Capture or tcpdump hop by hop along h1 → r1 → r3 → r4 → h2 to locate the exact node where packets stop.
simulate:
  - {from: h1, to: r1, label: "ICMPv6 via SRv6 policy", at: 0, color: "#e8590c"}
  - {path: [r1, r3, r4, h2], label: "Capture In / Out at each hop", at: 0.9, color: "#1c7ed6"}
```

**Predict:** Before checking the routers, list two distinct reasons a packet carrying an SRH targeting `fc00:0:3::` might never reach `h2` even when plain IS-IS adjacencies are `Up`.

**Task 1.** Investigate the core routers and host policies to find why `h1` cannot reach `h2` (`2001:db8:2::10`) over the south SRv6 path, and fix the underlying fault without removing the south steering policy on `h1` or `h2`.

When a capture shows where the packets stop, compare that node's SRv6 control-plane and routing tables with what the design says it should have. On an FRR router, for example `r1`, the first router on the path:

```on:r1
show isis segment-routing srv6 node
show ipv6 route isis
```

```vendors
ios-xr:
  cmd: |
    show isis segment-routing srv6
    show route ipv6 isis
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
junos:
  cmd: show isis database extensive
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-isis-database.html
```

Once fixed, confirm both ping and the south path (`2001:db8:0:4::1` at hop 3). IS-IS has to advertise the change and run Shortest Path First (SPF) again first: if the ping still fails right after your fix, give it up to a minute (15–45 s was seen in testing) before you look further.

```bash on:h1
ping -6 -c3 -W1 2001:db8:2::10
traceroute -6 -n -I -m 6 -q1 -w1 2001:db8:2::10
```

**What happened:** Record the root cause in your own words: where did the packets stop, what did that node's tables show compared with the design, why did IS-IS adjacencies stay `Up` anyway, and what changed in the control plane and kernel FIB after your fix?

## Part 3 — Ticket 2: IPv4 application traffic fails across the core

### Symptom

After resolving Ticket 1, click **Ticket 2 test: ping app1 → app2 (small IPv4)** in **Tests**, or run:

```bash on:app1
ping -c3 -W1 192.168.2.10
```

Small IPv4 pings between `app1` and `app2` fail with 100% packet loss, even though `app1` can ping `h1` (`192.168.1.1`) and `app2` can ping `h2` (`192.168.2.1`).

```show
title: Tracing Ticket 2 across the IPv4-over-SRv6 path
text: "Follow the packet hop by hop: h1 encapsulates IPv4 in SRv6, r3 transits on the outer IPv6 header, and h2 decapsulates toward app2."
simulate:
  - {from: app1, to: h1, label: "IPv4 echo request", at: 0, color: "#1c7ed6"}
  - {path: [h1, r1, r3, r4, h2], label: "Outer IPv6 + SRH: capture In / Out at each node", at: 0.7, color: "#e8590c"}
```

**Predict:** If you capture at each node on the path while `app1` pings `192.168.2.10`, how does the last place you see the packet, and what its headers look like there, tell you which node and which of its tables to inspect next?

**Task 2.** Trace the IPv4-over-SRv6 packet from `app1` through `h1`, `r3`, and `h2` to identify why `app1` cannot reach `app2` (`192.168.2.10`), and apply the fix.

Inspect the SRv6 policies and local SIDs on both gateway hosts:

```bash on:h1
nf-srv6 show
```

```bash on:h2
nf-srv6 show
```

Once fixed, verify from `app1`:

```bash on:app1
ping -c3 -W1 192.168.2.10
```

**What happened:** Record the root cause in your own words: which node dropped the packet, what that node's SRv6 state looked like compared with the design, how RFC 8986's endpoint behaviors explain the drop, and why an IPv6-only core router (`r3`) saw no error at all.

## Part 4 — Ticket 3: large application packets vanish

### Symptom

Small IPv4 pings now pass cleanly between `app1` and `app2`. However, when an application sends full-size 1500-byte IPv4 packets with the DF flag set (click **Ticket 3 test: ping app1 → app2 (1472-byte DF IPv4)** in **Tests**), traffic fails completely:

```bash on:app1
ping -M do -s 1472 -c3 -W1 192.168.2.10
```

Notice that smaller payloads (for example, `-s 1300`) succeed while `-s 1472` fails.

```mermaid
block-beta
  columns 4
  O["Outer IPv6<br/>header"]:1 S["SRH<br/>(2 SIDs)"]:1 I["Inner IPv4<br/>header"]:1 P["ICMP<br/>payload"]:1
```

**Predict:** Small pings pass and `-s 1472` fails. Binary-search the largest DF payload that still passes (`ping -M do -s <size>`). What does that size, together with the headers in the figure above, tell you about where and what to check next?

**Task 3.** Use size tests and packet captures along the `app1 → h1 → r1 → r3 → r4 → h2 → app2` path to find why full-size 1500-byte DF IPv4 packets drop, and resolve the fault so `ping -M do -s 1472 -c3 -W1 192.168.2.10` succeeds with 0% loss.

Once fixed, verify from `app1`:

```bash on:app1
ping -M do -s 1472 -c3 -W1 192.168.2.10
```

**What happened:** Record the root cause in your own words: the largest size that crossed, how it relates to the headers SRv6 adds to a full-size IPv4 packet, why small pings masked this fault completely, and which ways of fixing it you would consider in a production network.

## Implementation notes

- Always cross-check FRR's control-plane tables (`show isis segment-routing srv6 node`, `show segment-routing srv6 sid`) against the Linux kernel FIB (`ip -6 route show`), because Linux forwards strictly from the kernel table.
- In `tcpdump -ni any`, Linux prints `In` and `Out` alongside the interface name, letting you verify both ingress reception and egress rewrite in a single capture.
- `nf-srv6 show` summarizes both `encap seg6` headend policies (IPv4 and IPv6) and `encap seg6local` endpoint actions installed in the Linux kernel.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-troubleshooting
```

## Further consideration

1. **Silent black holes in SRv6:** Why did all three faults in this lab leave every IS-IS adjacency `Up` and every physical link `UP`, and what proactive telemetry or synthetic probes (such as Bidirectional Forwarding Detection, BFD, or Seamless BFD over SRv6 policies) catch these failures before customers open tickets?
2. **Validating SID state in automation:** How can Yet Another Next Generation (YANG) models, gRPC Network Management Interface (gNMI) state validation, or automated Border Gateway Protocol (BGP)/IS-IS SID-behavior audits prevent SRv6 configuration drift in production?
3. **MTU engineering for SRv6:** If a carrier backbone supports jumbo frames everywhere except one legacy 1500-byte peering link, what are the operational pros and cons of (a) lowering the customer Maximum Segment Size (MSS) with Transmission Control Protocol (TCP) MSS clamping, (b) relying on PMTUD (RFC 8201), or (c) adopting SRv6 micro-SIDs (`srv6-usid`) to shrink header overhead?
4. **Control plane vs data plane drift:** Suppose `show segment-routing srv6 sid` in FRR shows a local SID, but `ip -6 route show` in Linux does not. What failure modes cause Zebra-to-kernel drift, and why should an engineer always verify both control plane and kernel FIB during an outage?

## Reference

- [RFC 8200 §4.5](https://www.rfc-editor.org/rfc/rfc8200#section-4.5): IPv6 fragmentation rules
- [RFC 8201](https://www.rfc-editor.org/rfc/rfc8201): Path MTU Discovery for IPv6
- [RFC 8754 §4.3](https://www.rfc-editor.org/rfc/rfc8754#section-4.3): SRH processing and drop conditions
- [RFC 8986 §4](https://www.rfc-editor.org/rfc/rfc8986#section-4): SRv6 endpoint behaviors and inner-protocol matching
- [RFC 8754 §2, §4.2](https://www.rfc-editor.org/rfc/rfc8754#section-2): SRH fields; transit nodes don't process the SRH
- [RFC 4443 §3.2](https://www.rfc-editor.org/rfc/rfc4443#section-3.2): ICMPv6 Packet Too Big (Type 2)
- [RFC 9352 §2, §4, §5, §7](https://www.rfc-editor.org/rfc/rfc9352#section-7): IS-IS SRv6 Capabilities sub-TLV, SRv6 MSD types, locator reachability rules, Locator TLV
- [FRR 10.4 source, `isisd/isis_srv6.c` and `isisd/isis_srv6.h`](https://github.com/FRRouting/frr/blob/stable/10.4/isisd/isis_srv6.c): `show isis segment-routing srv6 node` columns and default MSD values
- [Linux `net/ipv6/exthdrs.c`](https://github.com/torvalds/linux/blob/v6.8/net/ipv6/exthdrs.c) and [seg6 sysctl documentation](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6_enabled` (all and per-interface)
- [tcpdump `print-rt6.c`](https://github.com/the-tcpdump-group/tcpdump/blob/master/print-rt6.c): how tcpdump prints Routing Header fields
- [FRRouting 10.4 SRv6 Documentation](https://docs.frrouting.org/en/latest/zebra.html#srv6): SRv6 locator and SID diagnostics
