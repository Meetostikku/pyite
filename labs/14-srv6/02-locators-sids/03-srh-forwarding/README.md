# Inside the SRH: watching Segments Left count down

## Scenario

Every router now advertises its `/48` Segment Routing over IPv6 (SRv6) locator in Intermediate System to Intermediate System (IS-IS) and has its local `End` Segment Identifier (SID) programmed in Linux. Traffic between `h1` and `h2` still follows the cheaper north path through `r2`. In this lab you steer `h1 → h2` onto the south path through `r3` and `r4` and watch the Internet Protocol version 6 (IPv6) Segment Routing Header (SRH) change hop by hop.

| Node | Role | Key address / SID | Link to next hop |
|------|------|-------------------|------------------|
| `h1` | Site A host | `2001:db8:1::10/64` | `eth1` → `r1` |
| `r1` | West edge (transit) | `fc00:0:1::/48` | `eth2` → `r3` (m20) |
| `r3` | South transit (`End`) | `fc00:0:3::` | `eth2` `2001:db8:0:4::/127` → `r4` |
| `r4` | East edge (`End`) | `fc00:0:4::` | `eth2` `2001:db8:0:4::1/127` ← `r3`, `eth3` → `h2` |
| `h2` | Site B host | `2001:db8:2::10/64` | `eth1` → `r4` |

## Concepts for this lab

The earlier labs defined `32/16/16/0` locators in Zebra and flooded them in IS-IS so every router can reach remote `/48` locators and execute its own local `End` SID. This lab puts an explicit multi-hop SRH on the wire and traces how transit, endpoint, and destination nodes process it; for the full field-by-field guide, see `srv6-reading-sids-and-srh`.

### The Segment Routing Header (RFC 8754)

An IPv6 header holds only one 128-bit destination address. To carry an ordered list of waypoints, **Request for Comments (RFC) 8754 §2** defines the **SRH** as an IPv6 Routing Extension Header (`Next Header = 43` in the outer IPv6 header, `Routing Type = 4`). Think of it like a stack of boarding passes stapled inside the packet: the IPv6 destination address always holds the *current* leg, while the SRH carries the full itinerary in **reverse order** plus a 1-byte counter called **Segments Left (`SL`)** that points to the active entry.

Why reverse order? RFC 8200 §4.4 requires every IPv6 Routing Header to count `Segments Left` *down* toward `0`. Storing the final destination at `Segment List[0]` and the first hop at `Segment List[Last Entry]` lets a router index `Segment List[SL]` directly after decrementing `SL`, with no extra pointer arithmetic. The header's fixed 8-byte preamble carries `Hdr Ext Len` (the SRH length in 8-octet units excluding the first 8 bytes, so `N` SIDs give `2 × N` and `8 + 16 × N` total bytes), `Last Entry` (the constant index `N - 1` of the first segment), `Flags`, and an optional 16-bit `Tag` for packet-class grouping.

```figure
type: header
title: Segment Routing Header (RFC 8754 §2) as h1 sends it, three segments
fields:
  - {name: Next Header, bits: 8, value: 58, about: "58 means ICMPv6 follows"}
  - {name: Hdr Ext Len, short: HEL, bits: 8, value: 6, about: "SRH length in 8-byte units, not counting the first 8 bytes"}
  - {name: Routing Type, bits: 8, value: 4, about: "4 means Segment Routing Header"}
  - {name: Segments Left, short: SL, bits: 8, value: 2, highlight: true, about: "Index of the active segment; counts down 2, 1, 0"}
  - {name: Last Entry, bits: 8, value: 2, about: "Index of the first segment in the list"}
  - {name: Flags, bits: 8, value: 0, about: "Unused; sent as 0"}
  - {name: Tag, bits: 16, value: 0, about: "Optional label grouping packets that share a property"}
  - {name: "Segment List [0]", bits: 128, value: "2001:db8:2::10", about: "Final destination, h2"}
  - {name: "Segment List [1]", bits: 128, value: "fc00:0:4::", about: "r4 End segment"}
  - {name: "Segment List [2]", bits: 128, value: "fc00:0:3::", about: "r3 End segment, the first one used"}
```

Key fields you will read in `tcpdump` (`RT6 (...)`):

| `tcpdump` field | Meaning | Value on `r1–r3` here |
|---|---|---|
| `len=6` | `Hdr Ext Len`: SRH length in 8-octet units excluding the first 8 bytes (`2 × 3` SIDs = 6 → 56 bytes total) | `6` |
| `type=4` | `Routing Type`: `4` identifies SRv6 (Type 0 was deprecated by RFC 5095) | `4` |
| `segleft=2` | `Segments Left`: index of the active segment, counting down `2 → 1 → 0` | `2` entering `r3`, `1` leaving `r3` |
| `last-entry=2` | `Last Entry`: zero-based index of the *first* segment in the path (`3 - 1 = 2`) | `2` (never changes) |
| `[0]`, `[1]`, `[2]` | Reversed `Segment List[]`: `[0]` is `h2`, `[1]` is `r4`, `[2]` is `r3` | `[0]2001:db8:2::10`, `[1]fc00:0:4::`, `[2]fc00:0:3::` |

### Transit, endpoint, and final-host rules

When `h1` sends a packet with inline SRH `[fc00:0:3::, fc00:0:4::]` to `2001:db8:2::10`, it writes `Segment List[2] = fc00:0:3::`, `Segment List[1] = fc00:0:4::`, and `Segment List[0] = 2001:db8:2::10`, sets `SL = 2` and `Last Entry = 2`, and copies `fc00:0:3::` into the IPv6 destination address. Three distinct forwarding roles then handle the packet across the network.

**Transit routers ignore the SRH (RFC 8754 §4.3.1).** `r1` is not in the segment list. It checks its local SID table, sees `fc00:0:3::` is not local, matches `fc00:0:3::/48` in its IPv6 Forwarding Information Base (FIB), and forwards the packet south to `r3` without parsing the Routing Header at all.

**Endpoint routers advance the pointer (RFC 8986 §4.1).** On `r3`, the destination `fc00:0:3::` matches a local `End` SID (`seg6local action End`). Because `SL > 0`, `r3` decrements `SL` (`2 → 1`), copies `Segment List[1]` (`fc00:0:4::`) into the IPv6 destination address, looks up `fc00:0:4::/48`, and forwards to `r4`. `r4` executes the same `End` procedure (`SL` `1 → 0`, destination becomes `2001:db8:2::10`) and delivers to `h2`. If a plain `End` SID ever receives `SL = 0`, RFC 8986 §4.1 drops the packet and sends an Internet Control Message Protocol for IPv6 (ICMPv6) Parameter Problem unless a decapsulation flavor applies.

**Final hosts ignore `Segments Left = 0` (RFC 8200 §4.4).** Any standard IPv6 host skips a Routing Header whose `Segments Left` is `0` and hands the inner ICMPv6 Echo Request to its stack. Its reply has no SRH and follows normal shortest-path routing back, making SRv6 steering unidirectional unless both ends steer. In production, **Penultimate Segment Popping (PSP)** (RFC 8986 §4.16.1) lets the penultimate endpoint (`r4`, where `SL` drops `1 → 0`) strip the SRH before forwarding so internal SIDs never reach customer hosts.

## Before you start

- `srv6-locators-sids-isis-sids`: IS-IS SRv6 locators and local `End` SIDs (`fc00:0:3::`, `fc00:0:4::`) programmed on `r1`–`r4`.

## How the Segment Routing Header steers a packet

Trace a packet from `h1` (`2001:db8:1::10`) to `h2` (`2001:db8:2::10`) steered through `[fc00:0:3::, fc00:0:4::]` using the animation below before configuring `h1`:

```show
title: SRH forwarding across r3 (End) and r4 (End) with SL countdown
text: Simulate shows DA changing and Segments Left counting down 2 → 1 → 0 along the south path. After Task 1, run Steady ping in Tests and click Live to watch real SRH packets on r3–r4.
live: {link: "r3:eth2", filter: "ip6 proto 43", label: "SRH (SL=1)", color: "#e8590c"}
simulate:
  - {from: h1, to: r1, label: "DA=fc00:0:3:: SL=2", at: 0, color: "#e8590c"}
  - {from: r1, to: r3, label: "DA=fc00:0:3:: SL=2", at: 0.8, color: "#e8590c"}
  - {from: r3, to: r4, label: "DA=fc00:0:4:: SL=1", at: 1.6, color: "#2b8a3e"}
  - {from: r4, to: h2, label: "DA=h2 SL=0", at: 2.4, color: "#1c7ed6"}
  - {path: [h2, r4, r2, r1, h1], label: "Echo reply (north SPF)", at: 3.3, color: "#c2255c"}
```

**Predict.** After `h1` steers outbound packets through `[fc00:0:3::, fc00:0:4::]`, which path will the **Echo Reply** from `h2` back to `h1` take — north via `r2`, or south via `r3`? Why?

**Task 1.** On `h1`, install an inline SRv6 policy for `2001:db8:2::10/128` via `[fc00:0:3::, fc00:0:4::]` using `nf-srv6 inline` (the next series compares inline insertion with outer encapsulation in depth).

```bash on:h1
nf-srv6 inline 2001:db8:2::10/128 fc00:0:3::,fc00:0:4::
nf-srv6 show
ping -6 -c3 -W1 2001:db8:2::10
traceroute -6 -n -I -m 6 -q1 -w1 2001:db8:2::10
```

```vendors
ios-xr:
  cmd: |
    segment-routing traffic-eng
     segment-list SOUTH-PATH
      srv6
       index 10 sid fc00:0:3::
       index 20 sid fc00:0:4::
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
```

Look at the traceroute output:

```text
 1  *
 2  *
 3  2001:db8:0:4::1  0.046 ms
 4  2001:db8:2::10  0.015 ms
```

Hop 3 is now `2001:db8:0:4::1` (`r4`'s south interface facing `r3`) instead of `2001:db8:0:3::1`. Hops 1 and 2 show `*` because when Hop Limit expires at `r1` or `r3`, the packet's active destination address is still `fc00:0:3::`. `traceroute` matches incoming ICMPv6 Time Exceeded errors against the target `2001:db8:2::10`, so it ignores hops 1 and 2 until `r4` rewrites the destination back to `2001:db8:2::10`.

Capture live SRH packets on `r3` (or open **Capture** on `r1–r3` and `r3–r4` with the **SRv6** preset while running **Steady ping h1 → h2** in **Tests**):

```bash on:r3
tcpdump -ni any -c 4 ip6 proto 43
```

Watch the same packet enter `r3` on `eth1` and leave on `eth2`:

```text
eth1 In  IP6 2001:db8:1::10 > fc00:0:3::: RT6 (len=6, type=4, segleft=2, last-entry=2, tag=0, [0]2001:db8:2::10, [1]fc00:0:4::, [2]fc00:0:3::) ICMP6, echo request
eth2 Out IP6 2001:db8:1::10 > fc00:0:4::: RT6 (len=6, type=4, segleft=1, last-entry=2, tag=0, [0]2001:db8:2::10, [1]fc00:0:4::, [2]fc00:0:3::) ICMP6, echo request
```

### What happened

`r1` never touched the SRH — it forwarded `DA = fc00:0:3::` south to `r3` purely by longest-prefix match on `fc00:0:3::/48`. On `r3`, the kernel matched `fc00:0:3::` (`seg6local action End`), decremented `segleft` from `2` to `1`, copied `[1]fc00:0:4::` into the IPv6 destination address, and forwarded out `eth2`.

On `r4`, `fc00:0:4::` repeated the `End` step (`segleft` `1 → 0`, `DA = 2001:db8:2::10`) and delivered to `h2`. Because `h2` has no SRv6 policy, its Echo Replies return over the north shortest path (`h2 → r4 → r2 → r1 → h1`), creating an asymmetric path — normal in Segment Routing because each direction steers independently.

<details class="deeper"><summary>Going deeper: trying an End.X cross-connect across r2–r3, and nf-srv6 ping</summary>

- **Manual `End.X` test:** Because Linux 6.8 drops `End.X` with link-local `fe80::` next hops, you can watch a real `End.X` override shortest-path routing across the metric-50 `r2–r3` link by adding a global `nh6` on `r2` (`ip -6 route replace fc00:0:2:e3::/128 encap seg6local action End.X nh6 2001:db8:0:5::1 dev eth3`) and testing `nf-srv6 inline 2001:db8:2::10/128 fc00:0:2:e3::,fc00:0:3::` on `h1` (restore `fc00:0:3::,fc00:0:4::` afterward so checks pass).
- **`nf-srv6 ping` vs `nf-srv6 inline`:** `nf-srv6 ping` uses Scapy `sr1()`, which matches replies against `sent.dst` (`fc00:0:3::`) instead of `2001:db8:2::10`, so it prints `no reply` even when the reply arrives. Use `nf-srv6 inline` with real `ping -6`.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-locators-sids-srh-forwarding
```

## Security lens

- Any host that can reach `fc00:0:3::` can craft an SRH to steer packets across arbitrary internal routers and bypass firewalls or inspection points (source-routing abuse).
- Notice it: `tcpdump -ni eth3 ip6 proto 43` on an edge router reveals unexpected SRH packets arriving from untrusted hosts or external peers.
- Stop it: filter `fc00:0::/32` (or `5f00::/16`) and IPv6 Routing Header Type 4 at every untrusted domain border (RFC 8754 §5.1), and enable PSP so internal SRHs never leak out to customer hosts.

## Further consideration

1. On `r4–h2`, the packet still carries the 56-byte SRH even though `segleft=0`. How does the RFC 8986 §4.16.1 PSP flavor let `r4` (where `SL` drops `1 → 0`) strip the SRH before sending the packet to `h2`, and what happens if `h2`'s firewall drops IPv6 Routing Headers?
2. A 3-SID SRH adds 56 bytes (`8 + 3 × 16`) to every packet, and a 6-SID policy adds 104 bytes. Where do Maximum Transmission Unit (MTU) black holes appear first in an SRv6 backbone, and how do hardware parser limits (`SRH Max SL` in `show isis segment-routing srv6 node`) constrain SID list depth?

## Reference

- [RFC 8200 §4.4](https://www.rfc-editor.org/rfc/rfc8200#section-4.4): IPv6 Routing Header handling when `Segments Left = 0`
- [RFC 8754 §2, §4.3, §5.1](https://www.rfc-editor.org/rfc/rfc8754#section-2): IPv6 Segment Routing Header (SRH) format, Routing Type 4, Segments Left processing, and domain security
- [RFC 8986 §4.1, §4.16](https://www.rfc-editor.org/rfc/rfc8986#section-4.1): `End` endpoint behavior and PSP/USP/USD flavors
