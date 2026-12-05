# H.Encaps and End.DT6: carrying unrouted IPv6 subnets

## Scenario

`h1` and `h2` now steer native underlay Internet Protocol version 6 (IPv6) traffic symmetrically across `r3`. Behind them sit two application servers, `app1` (`2001:db8:10::10/64`) and `app2` (`2001:db8:20::10/64`), whose subnets are **not routed** in the core (`r1`–`r4`). In this lab you tunnel `app1 ↔ app2` across the Segment Routing over IPv6 (SRv6) core using `H.Encaps` and `End.DT6` Segment Identifiers (SIDs).

| Node | Role | App-side IPv6 subnet | SRv6 locator / SID |
|------|------|----------------------|--------------------|
| `app1` | Site A server | `eth1` `2001:db8:10::10/64` | — |
| `h1` | Site A SRv6 host | `eth2` `2001:db8:10::1/64` | `fc00:0:10::d6` (`End.DT6`) |
| `r3` | South transit | — | `fc00:0:3::` (`End`) |
| `h2` | Site B SRv6 host | `eth2` `2001:db8:20::1/64` | `fc00:0:20::d6` (`End.DT6`) |
| `app2` | Site B server | `eth1` `2001:db8:20::10/64` | — |

## Concepts for this lab

The previous lab used `H.Insert` to splice a Segment Routing Header (SRH) directly into native IPv6 packets whose destinations were already routed in the core. This lab introduces outer encapsulation (`H.Encaps`) and egress decapsulation (`End.DT6`) for unrouted overlay subnets; for the full service-decapsulation walkthrough, see `srv6-reading-vpn-and-services`.

### Why `H.Insert` fails for unrouted subnets

None of `r1`–`r4` has a route to `2001:db8:10::/64` or `2001:db8:20::/64`. Even if `h1` inserted an inline SRH targeting `r3` (`fc00:0:3::`), as soon as `r3` executed `End` and rewrote the IPv6 destination address back to `2001:db8:20::10`, `r3` would find no matching prefix in its core Forwarding Information Base (FIB) and drop the packet with an Internet Control Message Protocol for IPv6 (ICMPv6) Destination Unreachable error.

**`H.Encaps`** (Request for Comments, RFC 8986 §5.1) solves this by keeping the core completely unaware of tenant subnets — the IPv6 equivalent of a Border Gateway Protocol (BGP)-free core. When `app1`'s packet (`2001:db8:10::10 → 2001:db8:20::10`) arrives at `h1`, Linux matches `2001:db8:20::/64 encap seg6 mode encap`, decrements the inner Hop Limit by 1, and wraps the entire inner IPv6 packet inside a fresh 40-byte outer IPv6 header (`Next Header = 43`) plus a 40-byte SRH (`Next Header = 41`, IPv6-in-IPv6 per RFC 2473). The final segment in the SRH is `h2`'s core-routable decapsulation SID **`fc00:0:20::d6`**, inside `fc00:0:20::/48`, which Intermediate System to Intermediate System (IS-IS) already carries.

```mermaid
flowchart LR
  A["app1<br/>Inner IPv6"] --> H1["h1 (H.Encaps)<br/>+ Outer IPv6 + SRH<br/>NH=41, SL=1"]
  H1 --> R3["r3 (End)<br/>SL 1 → 0<br/>DA=fc00:0:20::d6"]
  R3 --> H2["h2 (End.DT6)<br/>Strip 80 B<br/>Lookup table 254"]
  H2 --> B["app2<br/>Inner IPv6"]
```

### How `End.DT6` decapsulates (RFC 8986 §4.8)

When the encapsulated packet reaches `h2`, `h2` matches `fc00:0:20::d6` against a local **`End.DT6`** (**Endpoint with Decapsulation and Specific IPv6 Table Lookup**) SID (`encap seg6local action End.DT6 table 254`). First, `h2` verifies `Segments Left == 0` (decapsulation must be the final segment in the list) and `Next Header == 41` (the inner payload must be IPv6); if either check fails, `h2` drops the packet and sends an ICMPv6 Parameter Problem.

Second, `h2` strips the 40-byte outer IPv6 header and the 40-byte SRH completely (80 bytes removed). Third, `h2` looks up the exposed inner destination (`2001:db8:20::10`) in Linux routing table `254` (`main`), matches the connected subnet `2001:db8:20::/64 dev eth2`, decrements the inner Hop Limit by 1, and delivers the untouched inner packet to `app2`.

### Inner versus outer Hop Limit and reading `tcpdump`

Because `H.Encaps` creates an outer tunnel (the "pipe" model in RFC 2473), core routers (`r1`, `r3`, `r4`) decrement only the **outer** IPv6 Hop Limit. Only `h1` (before encapsulating) and `h2` (after decapsulating) decrement the **inner** Hop Limit — so `app1` sees `ttl=62` on replies (`64 - 2`), even though the packet crossed six physical hops.

In `tcpdump`, compare `H.Encaps` against `H.Insert`: immediately after `RT6 (len=4, type=4, segleft=..., [0]fc00:0:20::d6, [1]fc00:0:3::)` you now see a **second** `IP6 2001:db8:10::10 > 2001:db8:20::10` header before `ICMP6, echo request`, proving the inner packet rides inside an IPv6-in-IPv6 tunnel.

## Before you start

- `srv6-host-steering-h-insert`: symmetric `H.Insert` policies on `h1` and `h2`, and why inline SRH insertion requires a core-routable destination.

## Tunneling unrouted IPv6 with `H.Encaps` and `End.DT6`

Try pinging `app2` (`2001:db8:20::10`) from `app1` (`2001:db8:10::10`) before Task 1: it fails immediately because the core knows nothing about the application subnets.

<details class="deeper"><summary>Going deeper: H.Encaps vs H.Encaps.Red, and Linux table 254</summary>

- **Reduced Encapsulation (`H.Encaps.Red`, RFC 8986 §5.2):** Standard `H.Encaps` (`encap seg6 mode encap`) always inserts an SRH, even for a 1-SID policy. `H.Encaps.Red` omits the first SID from the SRH (placing it only in the outer IPv6 destination), so a 1-SID tunnel carries **no SRH at all**, saving 24 bytes per packet. You will use `H.Encaps.Red` in the Layer 3 Virtual Private Network (L3VPN) and micro-SID series.
- **Linux `End.DT6 table 254`:** `nf-srv6 end <sid> dt6` installs `action End.DT6 table 254` (Linux `main` table). Local loopback addresses live in table `255` (`local`), so `table 254` forwards cleanly to downstream subnets (`app1`, `app2`).
- **Outer source address:** Linux picks the outgoing interface address (`2001:db8:1::10` on `h1 eth1`) unless overridden with `ip sr tunsrc set <addr>`.

</details>

```show
title: H.Encaps + End.DT6 tunnels unrouted IPv6 (app1 → app2) via r3
text: Simulate shows h1 wrapping app1's packet in an outer IPv6+SRH targeting [r3, h2 End.DT6]. After Task 1, run Steady ping app1 → app2 IPv6 in Tests and click Live.
live: {link: "r3:eth2", filter: "ip6 proto 43", label: "IPv6-in-IPv6 SRH", color: "#e8590c"}
simulate:
  - {from: app1, to: h1, label: "Inner: app1 → app2", at: 0, color: "#1c7ed6"}
  - {from: h1, to: r1, label: "Outer DA=fc00:0:3:: SL=1", at: 0.6, color: "#e8590c"}
  - {from: r1, to: r3, label: "Outer DA=fc00:0:3:: SL=1", at: 1.2, color: "#e8590c"}
  - {from: r3, to: r4, label: "Outer DA=fc00:0:20::d6 SL=0", at: 1.8, color: "#2b8a3e"}
  - {from: r4, to: h2, label: "Outer DA=fc00:0:20::d6 SL=0", at: 2.4, color: "#2b8a3e"}
  - {from: h2, to: app2, label: "Decap (End.DT6) → app2", at: 3.0, color: "#1c7ed6"}
```

**Predict.** When `app1` pings `app2` through `H.Encaps` + `End.DT6`, what `Next Header` protocol value will appear inside the SRH on `r1–r3` (compare with `58` for `H.Insert`), and how many hops will `app1` see deducted from `app2`'s inner IPv6 Hop Limit?

**Task 1.** On `h1` and `h2`, allocate `End.DT6` decapsulation SIDs (`fc00:0:10::d6` on `h1`, `fc00:0:20::d6` on `h2`) and install `H.Encaps` policies steering `2001:db8:20::/64` and `2001:db8:10::/64` through `r3` (`fc00:0:3::`).

```bash on:h1
nf-srv6 end fc00:0:10::d6 dt6
nf-srv6 encap 2001:db8:20::/64 fc00:0:3::,fc00:0:20::d6
nf-srv6 show
```

```vendors
ios-xr:
  cmd: |
    # On a PE router, End.DT6 is allocated per VRF from a locator:
    router bgp 65000
     vrf TENANT-A
      address-family ipv6 unicast
       segment-routing srv6 locator MAIN alloc mode per-vrf
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
```

```bash on:h2
nf-srv6 end fc00:0:20::d6 dt6
nf-srv6 encap 2001:db8:10::/64 fc00:0:3::,fc00:0:10::d6
nf-srv6 show
```

Test IPv6 connectivity from `app1` to `app2`, then capture the encapsulated packet on `r3` (while running **Steady ping app1 → app2 IPv6** in **Tests**):

```bash on:app1
ping -6 -c3 -W1 2001:db8:20::10
```

```bash on:r3
tcpdump -ni any -c 2 ip6 proto 43
```

```text
eth1 In  IP6 2001:db8:1::10 > fc00:0:3::: RT6 (len=4, type=4, segleft=1, last-entry=1, tag=0, [0]fc00:0:20::d6, [1]fc00:0:3::) IP6 2001:db8:10::10 > 2001:db8:20::10: ICMP6, echo request
eth2 Out IP6 2001:db8:1::10 > fc00:0:20::d6: RT6 (len=4, type=4, segleft=0, last-entry=1, tag=0, [0]fc00:0:20::d6, [1]fc00:0:3::) IP6 2001:db8:10::10 > 2001:db8:20::10: ICMP6, echo request
```

### What happened

Right after `RT6 (...)` sits a **second** `IP6` header (`Next Header = 41`, IPv6-in-IPv6 per RFC 2473) carrying the untouched `2001:db8:10::10 > 2001:db8:20::10` packet. None of `r1`–`r4` ever needed a route to `2001:db8:20::/64` — they forwarded purely on `fc00:0:3::/48` and `fc00:0:20::/48`. Notice the ping reply's `ttl=62` on `app1`: the inner Hop Limit was decremented only by `h1` and `h2` (two hops), while the core routers decremented the *outer* Hop Limit instead.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-host-steering-h-encaps-dt6
```

## Security lens

- Anyone who can send packets to `h2`'s `End.DT6` SID (`fc00:0:20::d6`) can inject arbitrary inner IPv6 packets directly into `h2`'s routing table, bypassing core filters that only inspect outer headers.
- Notice it: `tcpdump -ni eth1 ip6 and dst host fc00:0:20::d6` on `h2` shows every outer source address hitting the decapsulation SID.
- Stop it: filter `fc00:0::/32` at the domain perimeter (RFC 8754 §5.1) and bind tenant `End.DT6` SIDs to isolated Virtual Routing and Forwarding (VRF) tables rather than the host's `main` table.

## Further consideration

1. In this lab, `r1` and `r4` route `fc00:0:10::/48` and `fc00:0:20::/48` to `h1` and `h2` statically. At data-center scale with hundreds of hypervisors, how would you advertise host locators dynamically (such as Border Gateway Protocol, BGP, on the host) without flooding individual `/128` SIDs?
2. Because `H.Encaps` hides the inner IPv6 header inside an outer tunnel, `app1` sees only two hops (`ttl=62`) across a six-hop path. What diagnostic trade-off does this create for `traceroute` when a core link drops packets?

## Reference

- [RFC 2473](https://www.rfc-editor.org/rfc/rfc2473): generic packet tunneling in IPv6 (`Next Header = 41` for IPv6-in-IPv6)
- [RFC 8986 §4.8, §5.1–§5.2](https://www.rfc-editor.org/rfc/rfc8986#section-4.8): `End.DT6`, `H.Encaps`, and `H.Encaps.Red` behaviors
- [Linux Kernel SRv6 Documentation](https://docs.kernel.org/networking/seg6-sysctl.html): `encap seg6 mode encap` and `seg6local action End.DT6`
