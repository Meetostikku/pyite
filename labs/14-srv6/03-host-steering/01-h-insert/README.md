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

The Linux kernel implements SRv6 natively inside its standard routing tables via two lightweight route encapsulation types. An **`encap seg6`** route attaches an SRH (`mode inline` for `H.Insert`, or `mode encap` / `mode encap.red` for `H.Encaps`) to every packet matching that destination prefix, so applications like `ping`, `curl`, or a database client get steered automatically without knowing SRv6 exists. An **`encap seg6local`** route binds a local `/128` SID to a Request for Comments (RFC) 8986 endpoint behavior (`End`, `End.DT6`, `End.DX4`, and so on).

As a security default, Linux silently drops an arriving packet that carries an SRH and is addressed to the node itself unless `net.ipv6.conf.<iface>.seg6_enabled=1` is set on the ingress interface (pre-enabled on hosts and routers in this lab). The helper script `nf-srv6` is a thin wrapper around `ip -6 route` and `ip route` so you can add and inspect `seg6` and `seg6local` routes cleanly.

### `H.Insert` versus `H.Encaps`

There are two ways for a headend to steer a packet into an SRv6 path. RFC 8986 §5 standardises the `H.Encaps` family; `H.Insert` is not in RFC 8986, but a host that builds an SRH into its *own* packets is simply an SR source node under RFC 8754 §4.1:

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

Step through the difference the mirror policy on `h2` makes.

```show
title: One policy steers one direction
text: Step through an echo with a policy only on h1, then with the mirror policy on h2 as well.
simplifies: SRH details are left out here; What happened below shows them. The north path via r2 is the IGP's cheaper one (metric 10 against 20).
simulate:
  - caption: With a policy only on h1, the echo request is steered through r3's End SID, on the south path.
    send: [{path: [h1, r1, r3, r4, h2], label: "request via r3", color: "#e8590c"}]
  - caption: h2 has no policy, so its reply takes the IGP's cheapest path back, north through r2. A stateful firewall on the south path would see only half the flow.
    send: [{path: [h2, r4, r2, r1, h1], label: "reply via r2", color: "#c2255c"}]
  - caption: With the mirror policy on h2, the reply is steered through r3 as well, and both directions share one path.
    send: [{path: [h2, r4, r3, r1, h1], label: "reply via r3", color: "#c2255c"}]
```

In `nf-srv6 show`, an inline policy appears as `2001:db8:2::10 encap seg6 mode inline segs 2 [ fc00:0:3:: :: ] dev eth1`: two segments, where the `::` placeholder is the slot the kernel fills with the original destination. On the wire in `tcpdump`, that single waypoint produces a 2-entry SRH (`[0]2001:db8:2::10`, `[1]fc00:0:3::`) with `len=4` (40 bytes total: 8-byte fixed header plus two 16-byte SIDs), `type=4`, `last-entry=1`, and `segleft=1` entering `r3`. Immediately after `RT6 (...)` you see `ICMP6, echo request` directly (`Next Header = 58`) — confirming there is no second IPv6 header.

## Before you start

- `srv6-locators-sids-srh-forwarding`: SRv6 locators, `End` SIDs, and how `Segments Left` counts down inside an SRH.

## Inline insertion versus outer encapsulation

Steering **both** `h1 → h2` and `h2 → h1` through `r3`'s `End` SID (`fc00:0:3::`) pins both directions symmetrically onto the south path, avoiding the asymmetric return path you saw in the previous series.

Step through an echo request and its reply when both hosts insert an SRH.

```show
title: Symmetric H.Insert steering via r3 (south path)
text: Step through both the echo request and the reply carrying an inline SRH across r1–r3–r4. After Task 1, run Steady ping h1 → h2 in Tests and use Live to see both directions on r3–r4.
live: {link: "r3:eth2", filter: "ip6 proto 43", label: "H.Insert SRH", color: "#e8590c"}
simulate:
  - caption: "h1 inserts an SRH into its own packet, with no new outer header. The destination address becomes r3's End SID, fc00:0:3::, with Segments Left 1, and r1 forwards it out its egress interface facing r3 by r3's locator."
    send:
      - {from: h1, to: r1, label: "dst fc00:0:3:: SL=1", color: "#e8590c", pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "fc00:0:3::", Segments Left: 1}, tag: [Dst, Segments Left]}
      - {from: r1, to: r3, label: "dst fc00:0:3:: SL=1", color: "#e8590c", at: 0.7, pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "fc00:0:3::", Segments Left: 1}, tag: [Dst, Segments Left]}
  - caption: "r3 runs End. Segments Left drops to 0 and h2's address goes back into the destination address, so r4 routes it to h2 normally."
    send:
      - {from: r3, to: r4, label: "dst h2 SL=0", color: "#2b8a3e", pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "2001:db8:2::10", Segments Left: 0}, new: [Dst, Segments Left], tag: [Dst, Segments Left]}
      - {from: r4, to: h2, label: "dst h2 SL=0", color: "#2b8a3e", at: 0.7, pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "2001:db8:2::10", Segments Left: 0}, tag: [Dst, Segments Left]}
  - caption: "h2 has the mirror policy, so its reply also carries an SRH with r3's End SID as the destination address. Without it the reply would take the shorter north path."
    send:
      - {from: h2, to: r4, label: "Reply dst fc00:0:3:: SL=1", color: "#c2255c", pdu: {proto: IPv6 + SRH, Src: "2001:db8:2::10", Dst: "fc00:0:3::", Segments Left: 1}, tag: [Dst, Segments Left]}
      - {from: r4, to: r3, label: "Reply dst fc00:0:3:: SL=1", color: "#c2255c", at: 0.7, pdu: {proto: IPv6 + SRH, Src: "2001:db8:2::10", Dst: "fc00:0:3::", Segments Left: 1}, tag: [Dst, Segments Left]}
  - caption: "r3 runs End on the reply too, putting h1's address in the destination address. Both directions now cross r3."
    send:
      - {from: r3, to: r1, label: "Reply dst h1 SL=0", color: "#c2255c", pdu: {proto: IPv6 + SRH, Src: "2001:db8:2::10", Dst: "2001:db8:1::10", Segments Left: 0}, new: [Dst, Segments Left], tag: [Dst, Segments Left]}
      - {from: r1, to: h1, label: "Reply dst h1 SL=0", color: "#c2255c", at: 0.7, pdu: {proto: IPv6 + SRH, Src: "2001:db8:2::10", Dst: "2001:db8:1::10", Segments Left: 0}, tag: [Dst, Segments Left]}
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

Step through the capture you just took, with the SRH fields on each link.

```show
title: H.Insert from h1 through r3's End SID
text: Step through the echo request with its inserted SRH, then the mirrored reply.
simplifies: Hop Limit is not shown. No PSP flavor, so the SRH stays on the last hop.
simulate:
  - caption: h1 inserts a two-entry SRH into its own IPv6 packet. The active segment, r3's End SID, becomes the destination; h2's address waits at entry 0.
    send:
      - path: [h1, r1, r3]
        label: "dst fc00:0:3:: SL 1"
        color: "#e8590c"
        pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "fc00:0:3::", Next Header: 58 (ICMPv6), Segments Left: 1, Last Entry: 1, "List [1]": "fc00:0:3::", "List [0]": "2001:db8:2::10"}
        tag: [Dst, Segments Left]
  - caption: r3 runs End. Segments Left drops to 0 and h2's own address goes back into the destination, so r4 can route it normally.
    send:
      - path: [r3, r4, h2]
        label: "dst h2 SL 0"
        color: "#e8590c"
        pdu: {proto: IPv6 + SRH, Src: "2001:db8:1::10", Dst: "2001:db8:2::10", Next Header: 58 (ICMPv6), Segments Left: 0, Last Entry: 1}
        new: [Dst, Segments Left]
        tag: [Dst, Segments Left]
  - caption: h2's mirror policy inserts its own SRH into the reply, again through r3.
    send:
      - path: [h2, r4, r3, r1, h1]
        label: "reply via r3"
        color: "#c2255c"
        pdu: {proto: IPv6 + SRH, Src: "2001:db8:2::10", Dst: "fc00:0:3::", Segments Left: 1, "List [0]": "2001:db8:1::10"}
        tag: [Dst, Segments Left]
```

<details class="deeper"><summary>Going deeper: Linux seg6_enabled sysctl and transit H.Insert</summary>

- **Linux `seg6_enabled`:** The kernel documentation describes it as accepting or dropping packets that have an SRH *and* a local destination address. Forwarding by destination alone, as `r1` does, never looks at it. In the kernel's Routing Header code the `seg6_enabled` check comes before the `Segments Left` check, so a host with it at `0` drops even an SRH with `Segments Left = 0`, which RFC 8200 §4.4 says to ignore. That is why `h2` needs it on too: without it, `h1`'s inline packets reach `h2` and vanish. The effective value is the smaller of `all` and the interface's own setting.
- **`H.Insert` on hosts vs routers:** RFC 8754 §4.1 allows a source node to add an SRH to its own packets; RFC 8986 §5 defines only the `H.Encaps` family. Inserting an SRH into someone else's packet in flight would go against RFC 8200 §4, and it can break Path MTU Discovery (PMTUD) and IPsec Authentication Header integrity.

</details>

```quiz
question: "With one waypoint, why does the SRH hold two entries?"
choices:
  - text: "H.Insert keeps the original destination, h2, as entry 0 so the last waypoint can put it back in the destination address"
    correct: true
    why: "The original destination is moved into the list; r3's SID is entry 1 and goes into the destination first."
  - text: "Because every SRH needs a minimum of two segments"
    why: "An SRH can hold one segment; here the second is the original destination."
  - text: "Because r1 adds its own SID"
    why: "r1 is transit and adds nothing; h1 built the whole SRH."
```

```quiz
question: "Why is the SRH's Next Header 58 here, not 41?"
choices:
  - text: "H.Insert adds no second IPv6 header; the ICMPv6 payload follows the SRH directly"
    correct: true
    why: "41 means an encapsulated IPv6 packet, which only H.Encaps produces."
  - text: "Because 58 means Segment Routing"
    why: "58 is ICMPv6. The SRH itself is identified by Next Header 43 in the IPv6 header before it."
  - text: "Because the core is IPv4"
    why: "The core is IPv6-only; 4 would mean an inner IPv4 packet."
```

```quiz
question: "Why may h1 use H.Insert but r1 may not insert an SRH into h1's packets?"
choices:
  - text: "Only the originating source may add extension headers; a transit router changing the packet breaks PMTU discovery and IPsec"
    correct: true
    why: "RFC 8200 forbids transit insertion. A router that wants to steer must encapsulate instead."
  - text: "Because r1 has no SRv6 support"
    why: "r1 runs SRv6; the rule is about whose packet it is."
  - text: "Because H.Insert only works on Linux hosts"
    why: "It's an RFC rule about origin, not an implementation limit."
```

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
- [RFC 8986 §5](https://www.rfc-editor.org/rfc/rfc8986#section-5): SRv6 headend behaviors (the H.Encaps family)
- [Linux net/ipv6/exthdrs.c](https://github.com/torvalds/linux/blob/master/net/ipv6/exthdrs.c): `ipv6_srh_rcv`, where `seg6_enabled` is checked
- [Linux Kernel SRv6 Documentation](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6_enabled` sysctls and `encap seg6 mode inline`
