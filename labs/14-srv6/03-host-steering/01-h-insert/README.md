# H.Insert: inline SRH steering for native IPv6

## Scenario

Four FRRouting (FRR) routers (`r1`–`r4`) already run an Internet Protocol version 6 (IPv6)-only Segment Routing over IPv6 (SRv6) core with Intermediate System to Intermediate System (IS-IS) locators and `End` Segment Identifiers (SIDs). Two Linux gateway hosts, `h1` and `h2`, connect to `r1` and `r4`; native traffic between them currently takes the cheaper north path through `r2`. In this lab you pin both directions of `h1 ↔ h2` traffic onto the south path (`r3`) using inline Segment Routing Header (SRH) insertion.

| Node | Role | Underlay address | SRv6 locator / SID |
|------|------|------------------|--------------------|
| `h1` | Site A SRv6 host | `eth1` `2001:db8:1::10/64` | `fc00:0:10::/48` |
| `r1`, `r4` | Edge routers | `lo` `2001:db8:ffff::1`, `::4` | `fc00:0:1::/48`, `fc00:0:4::/48` |
| `r2` | North transit (m10) | `lo` `2001:db8:ffff::2/128` | `fc00:0:2::` (`End`) |
| `r3` | South transit (m20) | `lo` `2001:db8:ffff::3/128` | `fc00:0:3::` (`End`) |
| `h2` | Site B SRv6 host | `eth1` `2001:db8:2::10/64` | `fc00:0:20::/48` |

## Concepts for this lab

For the full background on SRv6 SIDs, SRH fields, and headend behaviors, read `srv6-reading-sids-and-srh`. Everything you need for this series' first step is taught here.

### Why SRv6 can start directly on a Linux host

In traditional Multiprotocol Label Switching (MPLS) networks, traffic engineering stopped at the Provider Edge router because servers, hypervisors, and container hosts rarely ran label distribution protocols or an MPLS forwarding table. Because SRv6 uses plain IPv6 packets, any Linux host can act as an SRv6 **headend** (inserting or encapsulating an SRH) or **endpoint** (executing a local SID) with zero overlay daemons.

The Linux kernel implements SRv6 natively inside its standard routing tables via two lightweight route encapsulation types. An **`encap seg6`** route attaches an SRH (`mode inline` for `H.Insert`, or `mode encap` / `mode encap.red` for `H.Encaps`) to every packet matching that destination prefix, so applications like `ping`, `curl`, or a database client get steered automatically without knowing SRv6 exists. An **`encap seg6local`** route binds a local `/128` SID to an RFC 8986 endpoint behavior (`End`, `End.DT6`, `End.DX4`, and so on).

As a security default, Linux silently drops all arriving SRH packets unless `net.ipv6.conf.<iface>.seg6_enabled=1` is set on the ingress interface (pre-enabled on hosts and routers in this lab). The helper script `nf-srv6` is a thin wrapper around `ip -6 route` and `ip route` so you can add and inspect `seg6` and `seg6local` routes cleanly.

### `H.Insert` versus `H.Encaps`

Request for Comments (RFC) 8986 §5 and RFC 8754 §4.1 define two headend families for steering packets into an SRv6 path:

```mermaid
block-beta
  columns 4
  H1["H.Insert (inline):"]:1 A1["IPv6 (dst=fc00:0:3::)"]:1 B1["SRH (NH=58)"]:1 C1["ICMPv6 payload"]:1
  H2["H.Encaps (encap):"]:1 A2["Outer IPv6 (dst=fc00:0:3::)"]:1 B2["SRH (NH=41 or 4)"]:1 C2["Original IPv6 / IPv4 pkt"]:1
```

**`H.Insert` (`nf-srv6 inline`)** splices the SRH directly into the original IPv6 packet between the IPv6 header and the upper-layer payload — Internet Control Message Protocol for IPv6 (ICMPv6), Transmission Control Protocol (TCP), or User Datagram Protocol (UDP). Step by step, when `h1` sends an ICMPv6 Echo Request to `2001:db8:2::10` with waypoint `fc00:0:3::`, Linux places the original destination `2001:db8:2::10` into `Segment List[0]`, writes `fc00:0:3::` into `Segment List[1]`, sets `Segments Left = 1` and `Last Entry = 1`, moves `Next Header = 58` (ICMPv6) into the SRH, and rewrites the IPv6 header to `Next Header = 43` and `Destination Address = fc00:0:3::`. This saves 40 bytes per packet compared to encapsulation and needs **no decapsulation SID** on `h2`, because RFC 8200 §4.4 requires every IPv6 host to ignore a Routing Header whose `Segments Left` is `0`.

**`H.Encaps` (`nf-srv6 encap`)** instead leaves the original packet untouched and seals it inside a brand-new 40-byte outer IPv6 header plus SRH, like putting a letter inside a courier pouch. You will build `H.Encaps` tunnels in the next two labs.

`H.Insert` has two strict limits. First, it works **only for IPv6** whose final destination is already routable across the core, because the last waypoint rewrites the destination back to `Segment List[0]`. Second, RFC 8200 §4 forbids *transit* routers from inserting extension headers into packets they did not originate, because growing a packet mid-flight exceeds Maximum Transmission Unit (MTU) limits, breaks Path MTU Discovery (PMTUD), and invalidates IPsec Authentication Header integrity. Because `h1` and `h2` originate their own packets, source-node `H.Insert` is legal per RFC 8754 §4.1.

### Symmetric steering and reading `nf-srv6 show` / `tcpdump`

Segment Routing is unidirectional: steering `h1 → h2` through `r3` leaves `h2 → h1` replies on the cheaper north path through `r2`. Installing the mirror `H.Insert` policy on `h2` pins both directions symmetrically through `r3`, which stateful firewalls and latency-sensitive flows require.

In `nf-srv6 show`, an inline policy appears as `2001:db8:2::10 encap seg6 mode inline segs [ fc00:0:3:: ]`. On the wire in `tcpdump`, that single waypoint produces a 2-entry SRH (`[0]2001:db8:2::10`, `[1]fc00:0:3::`) with `len=4` (40 bytes total: 8-byte fixed header plus two 16-byte SIDs), `type=4`, `last-entry=1`, and `segleft=1` entering `r3`. Immediately after `RT6 (...)` you see `ICMP6, echo request` directly (`Next Header = 58`) — confirming there is no second IPv6 header.

## Before you start

- `srv6-locators-sids-srh-forwarding`: SRv6 locators, `End` SIDs, and how `Segments Left` counts down inside an SRH.

## Inline insertion versus outer encapsulation

Steering **both** `h1 → h2` and `h2 → h1` through `r3`'s `End` SID (`fc00:0:3::`) pins both directions symmetrically onto the south path, avoiding the asymmetric return path you saw in the previous series.

```show
title: Symmetric H.Insert steering via r3 (south path)
text: Simulate shows both echo requests and replies carrying an inline SRH across r1–r3–r4. After Task 1, run Steady ping h1 → h2 in Tests and click Live to see both directions on r3–r4.
live: {link: "r3:eth2", filter: "ip6 proto 43", label: "H.Insert SRH", color: "#e8590c"}
simulate:
  - {from: h1, to: r1, label: "DA=fc00:0:3:: SL=1", at: 0, color: "#e8590c"}
  - {from: r1, to: r3, label: "DA=fc00:0:3:: SL=1", at: 0.7, color: "#e8590c"}
  - {from: r3, to: r4, label: "DA=h2 SL=0", at: 1.4, color: "#2b8a3e"}
  - {from: r4, to: h2, label: "DA=h2 SL=0", at: 2.1, color: "#2b8a3e"}
  - {from: h2, to: r4, label: "Reply DA=fc00:0:3:: SL=1", at: 3.0, color: "#c2255c"}
  - {from: r4, to: r3, label: "Reply DA=fc00:0:3:: SL=1", at: 3.7, color: "#c2255c"}
  - {from: r3, to: r1, label: "Reply DA=h1 SL=0", at: 4.4, color: "#c2255c"}
  - {from: r1, to: h1, label: "Reply DA=h1 SL=0", at: 5.1, color: "#c2255c"}
```

**Predict.** With a single transit SID (`fc00:0:3::`), what values will `Last Entry`, `Segments Left`, and `Next Header` inside the SRH hold on the `r1–r3` link?

**Task 1.** Configure symmetric `H.Insert` (`nf-srv6 inline`) policies on `h1` and `h2` so traffic between `2001:db8:1::10` and `2001:db8:2::10` crosses `r3` (`fc00:0:3::`) in both directions.

```bash on:h1
nf-srv6 inline 2001:db8:2::10/128 fc00:0:3::
nf-srv6 show
```

```vendors
ios-xr:
  cmd: |
    # Routers use H.Encaps (not transit H.Insert, per RFC 8200 §4) via an SRv6 policy:
    segment-routing traffic-eng
     segment-list VIA-R3
      srv6
       index 10 sid fc00:0:3::
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
```

```bash on:h2
nf-srv6 inline 2001:db8:1::10/128 fc00:0:3::
nf-srv6 show
```

Verify the south path from `h1` (or click **Traceroute h1 → h2 (underlay IPv6)** in **Tests**):

```bash on:h1
ping -6 -c3 -W1 2001:db8:2::10
traceroute -6 -n -I -m 6 -q1 -w1 2001:db8:2::10
```

Watch both directions cross `r3` in `tcpdump` while running **Steady ping h1 → h2 (H.Insert, 15 s)**:

```bash on:r3
tcpdump -ni any -c 4 ip6 proto 43
```

```text
eth1 In  IP6 2001:db8:1::10 > fc00:0:3::: RT6 (len=4, type=4, segleft=1, last-entry=1, tag=0, [0]2001:db8:2::10, [1]fc00:0:3::) ICMP6, echo request
eth2 Out IP6 2001:db8:1::10 > 2001:db8:2::10: RT6 (len=4, type=4, segleft=0, last-entry=1, tag=0, [0]2001:db8:2::10, [1]fc00:0:3::) ICMP6, echo request
eth2 In  IP6 2001:db8:2::10 > fc00:0:3::: RT6 (len=4, type=4, segleft=1, last-entry=1, tag=0, [0]2001:db8:1::10, [1]fc00:0:3::) ICMP6, echo reply
eth1 Out IP6 2001:db8:2::10 > 2001:db8:1::10: RT6 (len=4, type=4, segleft=0, last-entry=1, tag=0, [0]2001:db8:1::10, [1]fc00:0:3::) ICMP6, echo reply
```

### What happened

With one waypoint (`fc00:0:3::`), the SRH holds two entries (`[0]` final host, `[1]` `fc00:0:3::`), so `Last Entry = 1`, `Segments Left = 1` entering `r3`, and `SRH Next Header = 58` (ICMPv6 directly — no second IPv6 header). Both the Echo Request (entering `r3 eth1`) and the Echo Reply (entering `r3 eth2`) decremented `segleft` from `1` to `0` on `r3`, proving symmetric south-path steering.

<details class="deeper"><summary>Going deeper: Linux seg6_enabled sysctl and transit H.Insert</summary>

- **Linux `seg6_enabled`:** Every ingress interface that receives SRH packets must have `net.ipv6.conf.<iface>.seg6_enabled=1` (pre-enabled on hosts and routers here). Leaving it `0` silently drops all SRH packets as a Linux security default.
- **`H.Insert` on hosts vs routers:** RFC 8754 §4.1 allows `H.Insert` at the originating source node; RFC 8986 omits transit `H.Insert` in favor of `H.Encaps` because modifying a packet in flight breaks Path MTU Discovery (PMTUD) and IPsec Authentication Header integrity.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-host-steering-h-insert
```

## Security lens

- Allowing arbitrary hosts to inject SRHs lets a compromised workload steer traffic around inline firewalls or through congested core links.
- Notice it: `tcpdump -ni eth3 ip6 proto 43` on `r1` shows every host-originated SRH entering the backbone.
- Stop it: require Hash-based Message Authentication Code (HMAC) Type-Length-Value (TLV) signing on host-inserted SRHs (RFC 8754 §2.1.2) or restrict `seg6_enabled=1` to trusted hypervisor uplinks and drop SRHs from untrusted tenants.

## Further consideration

1. When thousands of hypervisors push SRHs directly into a fabric, what operational risks arise compared to router-driven steering, and how does the SRH HMAC TLV (RFC 8754 §2.1.2) help?
2. Why does RFC 8200 §4 forbid a transit router from inserting an SRH into an IPv6 packet it did not originate?

## Reference

- [RFC 8200 §4](https://www.rfc-editor.org/rfc/rfc8200#section-4): IPv6 extension header rules and intermediate insertion prohibition
- [RFC 8754 §2.1.2, §4.1](https://www.rfc-editor.org/rfc/rfc8754#section-4.1): SRH HMAC TLV and source-node `H.Insert`
- [RFC 8986 §5](https://www.rfc-editor.org/rfc/rfc8986#section-5): SRv6 headend behaviors
- [Linux Kernel SRv6 Documentation](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6_enabled` sysctls and `encap seg6 mode inline`
