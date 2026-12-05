# H.Encaps and End.DX4: IPv4 across an IPv6-only core

## Scenario

`app1` and `app2` now reach each other over Internet Protocol version 6 (IPv6) through `H.Encaps` and `End.DT6`. Both servers also run legacy Internet Protocol version 4 (IPv4) workloads (`192.168.1.10/24` and `192.168.2.10/24`), while the core routers (`r1`–`r4`) have **no IPv4 at all**. In this lab you carry IPv4 across the IPv6-only Segment Routing over IPv6 (SRv6) core using `H.Encaps` and `End.DX4` Segment Identifiers (SIDs), steering forward traffic south via `r3` and return traffic north via `r2`.

| Node | Role | App-side IPv4 | SRv6 `End.DX4` SID |
|------|------|---------------|--------------------|
| `app1` | Site A server | `eth1` `192.168.1.10/24` | — |
| `h1` | Site A SRv6 host | `eth2` `192.168.1.1/24` | `fc00:0:10::d4` → `192.168.1.10` |
| `r2`, `r3` | North / south transit | none (IPv6-only) | `fc00:0:2::`, `fc00:0:3::` (`End`) |
| `h2` | Site B SRv6 host | `eth2` `192.168.2.1/24` | `fc00:0:20::d4` → `192.168.2.10` |
| `app2` | Site B server | `eth1` `192.168.2.10/24` | — |

## Concepts for this lab

The previous lab used `H.Encaps` (`Next Header = 41`) and `End.DT6` to tunnel unrouted IPv6 subnets across the core. This lab carries IPv4 (`Next Header = 4`) across the same IPv6-only core using `End.DX4`; for a full comparison of SRv6 decapsulation behaviors, see `srv6-reading-vpn-and-services`.

### Carrying IPv4 across an IPv6-only core

Running a single-stack IPv6 backbone removes dual-stack routing state and Multiprotocol Label Switching (MPLS) from every core router, while edge gateways still carry legacy IPv4 customer traffic. **`H.Encaps`** (Request for Comments, RFC 8986 §5.1) works identically for IPv4 payloads: when `app1`'s packet (`192.168.1.10 → 192.168.2.10`) arrives at `h1`, Linux matches the IPv4 route `192.168.2.0/24 encap seg6 mode encap`, decrements the inner IPv4 Time to Live (TTL) by 1, and wraps the untouched IPv4 packet inside a 40-byte outer IPv6 header plus a Segment Routing Header (SRH) with **`SRH Next Header = 4`** (IPv4-in-IPv6, RFC 2473).

```mermaid
block-beta
  columns 4
  A["Outer IPv6 (40 B)<br/>dst=fc00:0:3::"]:1
  B["SRH (40 B)<br/>NH=4, SL=1"]:1
  C["Inner IPv4 (20 B)<br/>192.168.1.10 → .2.10"]:1
  D["ICMP payload"]:1
```

Because `r1`–`r4` forward solely on the outer IPv6 locator prefixes (`fc00:0:3::/48` and `fc00:0:20::/48`), none of the core routers needs an IPv4 address or IPv4 routing table. Each direction also installs its own SID list independently, so forward IPv4 traffic can ride south via `r3` while return IPv4 traffic rides north via `r2`.

### `End.DX4` versus `End.DT4` (RFC 8986 §4.4 vs §4.7)

At the egress node, RFC 8986 defines two IPv4 decapsulation behaviors:

| Behavior | RFC 8986 | What it does after stripping outer IPv6 + SRH | When to use it |
|---|---|---|---|
| **`End.DT4`** | §4.7 | Look up the inner IPv4 destination in a specific Virtual Routing and Forwarding (VRF) IPv4 table | Multi-subnet Layer 3 Virtual Private Network (L3VPN) where one SID serves an entire VRF |
| **`End.DX4`** | §4.4 | Forward the inner IPv4 packet **straight to one fixed IPv4 next hop out one interface**, skipping any IPv4 Forwarding Information Base (FIB) lookup | Dedicated per-neighbor or per-appliance cross-connect (for example, a specific Customer Edge router or firewall) |

On `h2`, `nf-srv6 dx4 fc00:0:20::d4 192.168.2.10 eth2` installs `seg6local action End.DX4 nh4 192.168.2.10 dev eth2`. When a packet arrives for `fc00:0:20::d4`, `h2` checks `Segments Left == 0` and `Next Header == 4` (dropping inner IPv6 packets or non-zero `SL`), strips the 80-byte outer IPv6 + SRH headers, and transmits the inner IPv4 packet straight to `192.168.2.10` out `eth2` without consulting `h2`'s IPv4 routing table. That saves a second lookup and isolates a single appliance, at the cost of allocating one SID per next hop instead of one SID per VRF.

### Overhead and Maximum Transmission Unit (MTU) arithmetic

With a 2-SID SRH (`[r3, h2 End.DX4]`), `H.Encaps` adds **80 bytes** to every inner IPv4 packet: 40 bytes for the outer IPv6 header, 8 bytes for the SRH fixed header, and `2 × 16 = 32` bytes for two SIDs. A full-size 1500-byte IPv4 packet with the Don't Fragment (DF) bit set becomes **1580 bytes** on the underlay, which exceeds a standard 1500-byte Ethernet link. Production SRv6 backbones therefore run jumbo underlay MTUs (such as 9000 bytes) or rely on Path MTU Discovery (PMTUD) and Transmission Control Protocol (TCP) Maximum Segment Size (MSS) clamping. In `tcpdump` on `r3`, you will recognize IPv4-in-SRv6 immediately: `IP 192.168.1.10 > 192.168.2.10` sits directly after `RT6 (...)`.

## Before you start

- `srv6-host-steering-h-encaps-dt6`: `H.Encaps` outer encapsulation and `End.DT6` table lookup on `h1` and `h2`.

## Carrying IPv4 without an egress routing lookup

Because each direction installs its own `H.Encaps` SID list independently, you can steer forward IPv4 traffic south via `r3` (`fc00:0:3::`) and return IPv4 traffic north via `r2` (`fc00:0:2::`), proving that `r2` and `r3` carry IPv4 traffic without a single IPv4 route.

```show
title: IPv4-over-SRv6 with H.Encaps and End.DX4 across an IPv6-only core
text: Forward IPv4 rides south via r3 to h2's End.DX4 SID; return IPv4 rides north via r2 to h1's End.DX4 SID. After Task 1, run Steady ping app1 → app2 IPv4 in Tests and click Live.
live: {link: "r1:eth2", filter: "ip6 proto 43", label: "IPv4-in-SRv6", color: "#e8590c"}
simulate:
  - {from: app1, to: h1, label: "IPv4 192.168.1.10 → .2.10", at: 0, color: "#1c7ed6"}
  - {from: h1, to: r1, label: "Outer DA=fc00:0:3:: SL=1", at: 0.6, color: "#e8590c"}
  - {from: r1, to: r3, label: "Outer DA=fc00:0:3:: SL=1", at: 1.2, color: "#e8590c"}
  - {from: r3, to: r4, label: "Outer DA=fc00:0:20::d4 SL=0", at: 1.8, color: "#2b8a3e"}
  - {from: r4, to: h2, label: "Outer DA=fc00:0:20::d4 SL=0", at: 2.4, color: "#2b8a3e"}
  - {from: h2, to: app2, label: "End.DX4 → 192.168.2.10", at: 3.0, color: "#1c7ed6"}
  - {path: [app2, h2, r4, r2, r1, h1, app1], label: "Return via r2 (north)", at: 3.8, color: "#c2255c"}
```

**Predict.** In a packet capture on `r1–r3` while `app1` pings `192.168.2.10`, what will the outer IPv6 source and destination addresses be, what protocol sits inside `RT6`, and why will `r2` see only the **echo replies**?

**Task 1.** Configure `End.DX4` cross-connect SIDs (`fc00:0:10::d4 → 192.168.1.10` on `h1`, `fc00:0:20::d4 → 192.168.2.10` on `h2`) and IPv4 `H.Encaps` policies steering forward traffic via `r3` (`fc00:0:3::`) and return traffic via `r2` (`fc00:0:2::`).

```bash on:h1
nf-srv6 dx4 fc00:0:10::d4 192.168.1.10 eth2
nf-srv6 encap 192.168.2.0/24 fc00:0:3::,fc00:0:20::d4
nf-srv6 show
```

```vendors
ios-xr:
  cmd: |
    # Show locally allocated SRv6 service SIDs (such as End.DT4/End.DX4):
    show segment-routing srv6 sid
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
```

```bash on:h2
nf-srv6 dx4 fc00:0:20::d4 192.168.2.10 eth2
nf-srv6 encap 192.168.1.0/24 fc00:0:2::,fc00:0:10::d4
nf-srv6 show
```

Verify IPv4 connectivity from `app1` to `app2`, confirm `r2` still has zero IPv4 routes, and capture on `r3` while running **Steady ping app1 → app2 IPv4** in **Tests**:

```bash on:app1
ping -c3 -W1 192.168.2.10
```

```on:r2
show ip route
```

```bash on:r3
tcpdump -ni any -c 2 ip6 proto 43
```

```text
eth1 In  IP6 2001:db8:1::10 > fc00:0:3::: RT6 (len=4, type=4, segleft=1, last-entry=1, tag=0, [0]fc00:0:20::d4, [1]fc00:0:3::) IP 192.168.1.10 > 192.168.2.10: ICMP echo request
eth2 Out IP6 2001:db8:1::10 > fc00:0:20::d4: RT6 (len=4, type=4, segleft=0, last-entry=1, tag=0, [0]fc00:0:20::d4, [1]fc00:0:3::) IP 192.168.1.10 > 192.168.2.10: ICMP echo request
```

### What happened

`h1` matched `192.168.2.0/24` in its IPv4 FIB (`encap seg6 mode encap`), wrapped `192.168.1.10 → 192.168.2.10` inside an outer IPv6 header (`src = 2001:db8:1::10`, `dst = fc00:0:3::`) plus an SRH (`Next Header = 4`, IPv4), and sent it into the IPv6-only core.

`r3` decremented `segleft` `1 → 0` and rewrote the destination address to `fc00:0:20::d4`; `r4` delivered it to `h2`; and `h2`'s `End.DX4` stripped the outer 80 bytes (40-byte IPv6 + 40-byte SRH) and handed the raw IPv4 packet straight to `192.168.2.10` out `eth2`. Return replies followed the north path via `r2` (`fc00:0:2::`) to `h1`'s `End.DX4` SID `fc00:0:10::d4`, which is why `r2` saw only Echo Replies while `show ip route` remained empty.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-host-steering-h-encaps-dx4
```

## Security lens

- Because `End.DX4` bypasses the egress host's IPv4 routing table and hands packets straight to `app2`, any attacker able to reach `fc00:0:20::d4` can send spoofed IPv4 traffic directly to `app2`, bypassing IPv4 ingress controls on `h2`.
- Notice it: `ip -6 route show | grep seg6local` lists active decapsulation SIDs, and `tcpdump -ni eth2 ip` on `h2` shows decapsulated IPv4 packets delivered to `app2`.
- Stop it: block external access to the SRv6 locator block (`fc00:0::/32`) at the domain edge and apply egress firewall rules on `app2`'s interface (`eth2`) after decapsulation.

## Further consideration

1. Suppose a second server `app3` (`192.168.2.20`) plugs into `h2`'s `eth2` local area network (LAN). Can `h2`'s `End.DX4` SID (`fc00:0:20::d4`, `nh4 192.168.2.10`) deliver packets to `app3`? Which SRv6 endpoint behavior would you use instead, and when is `End.DX4` worth the extra per-neighbor SID state?
2. `H.Encaps` with 2 SIDs adds 80 bytes (40-byte outer IPv6 + 40-byte SRH) to every IPv4 packet from `app1`. What happens if `app1` sends a 1500-byte IPv4 packet with the DF bit set across a 1500-byte core link, and how does `h1` translate an Internet Control Message Protocol for IPv6 (ICMPv6) Packet Too Big back to `app1`?

## Reference

- [RFC 2473](https://www.rfc-editor.org/rfc/rfc2473): generic packet tunneling in IPv6 (`Next Header = 4` for IPv4-in-IPv6)
- [RFC 8986 §4.4, §4.7, §5.1](https://www.rfc-editor.org/rfc/rfc8986#section-4.4): `End.DX4`, `End.DT4`, and `H.Encaps` behaviors
- [Linux Kernel SRv6 Documentation](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6local action End.DX4`
