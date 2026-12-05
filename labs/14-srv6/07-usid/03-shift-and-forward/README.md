# Shift-and-forward on the wire: zero SRH, 56 bytes saved

## Scenario

All five routers now run Format 32-bit Block / 16-bit uSID (F3216) NEXT Compressed SID (NEXT-C-SID) micro-Segment Identifiers (uSIDs), and `r5` has its `/64` `uDT6` decapsulation Segment Identifier (SID) (`fc00:0:5:fe06::/64`) ready. Traffic from `h1` to `h2` still follows the cheaper south path through `r4`. In this lab you steer `h1 → h2` across all three north hops (`r2 → r3 → r5`) inside a **single 128-bit Internet Protocol version 6 (IPv6) destination address with zero Segment Routing Header (SRH)** and watch the destination address shift left on the wire.

| Node | Role | Incoming outer destination | Action |
|------|------|----------------------------|--------|
| `h1` | Site A headend | `2001:db8:2::10` (inner) | `encap.red` → `fc00:0:2:3:5:fe06::` |
| `r2` | North hop 1 (`uN`) | `fc00:0:2:3:5:fe06::` | shift left 16 b → `fc00:0:3:5:fe06::` |
| `r3` | North hop 2 (`uN`) | `fc00:0:3:5:fe06::` | shift left 16 b → `fc00:0:5:fe06::` |
| `r5` | East edge (`uDT6`) | `fc00:0:5:fe06::` | strip outer IPv6 → deliver to `h2` |

## Concepts for this lab

The previous labs deployed F3216 `/48` `uN` shift-and-forward routes on `r1`–`r5` and a `/64` `uDT6` decapsulation route on `r5`. This lab pushes a single-carrier uSID policy from `h1` using reduced encapsulation and captures shift-and-forward live on the wire; for the full compression and multi-carrier walkthrough, see `srv6-reading-usid-compression`.

### Reduced encapsulation (`H.Encaps.Red`) and 56-byte savings

Standard `H.Encaps` (Linux `encap seg6 mode encap`) always inserts a Segment Routing Header (SRH) even when a policy has only one 128-bit Segment Identifier (SID), adding 24 unnecessary bytes. **`H.Encaps.Red`** (Request for Comments, RFC 8986 §5.2; Linux `mode encap.red`) places the first SID directly into the outer IPv6 Destination Address and omits it from the SRH — so whenever an entire compressed path fits inside **one** 128-bit uSID carrier (`fc00:0:2:3:5:fe06::`), `H.Encaps.Red` inserts **no SRH at all**. The packet leaves `h1` with a bare **40-byte outer IPv6 header** (`Next Header = 41`, IPv6-in-IPv6 per RFC 2473).

| Forwarding plane (3 hops + decap) | Outer header bytes | SRH present? |
|---|---|---|
| Classic Segment Routing over IPv6 (SRv6) (`H.Encaps`, 3 SIDs) | 96 bytes (`40 + 8 + 3 × 16`) | Yes (`ip6 proto 43`) |
| F3216 uSID (`H.Encaps.Red`, 1 carrier) | **40 bytes** | **No** (`ip6 proto 41`) |

That saves **56 bytes on every packet** — more than half the encapsulation overhead — while keeping the inner IPv6 and transport headers close enough to the start of the frame for hardware parsers and Equal-Cost Multi-Path (ECMP) hashing to inspect them.

### Hop-by-hop shift-and-forward and multi-carrier chaining

Follow one Echo Request across the backbone. `h1` wraps `2001:db8:1::10 → 2001:db8:2::10` in outer destination `fc00:0:2:3:5:fe06::`. `r1` is not in the carrier, so it simply matches `fc00:0:2::/48` and forwards to `r2`. `r2` matches its `/48` `uN` route, shifts bits 32–127 left by 16 bits to **`fc00:0:3:5:fe06::`**, and forwards to `r3`. `r3` repeats the 16-bit shift to **`fc00:0:5:fe06::`** and forwards to `r5`. Finally, `r5` matches `fc00:0:5:fe06::/64` (`uDT6`), strips the 40-byte outer header, and delivers the untouched inner packet to `h2`. Because `h2` has no steering policy, its Echo Reply returns unsteered along the cheaper south path (`r5–r4–r1`).

What if a Traffic Engineering (TE) path needs **more than 6** micro-SIDs? The headend places Carrier 1 in the outer IPv6 destination and puts Carrier 2 (and any further carriers) inside an SRH. When a router shifts out Carrier 1's final uSID and sees all zeros in bits 48–127 (**End-of-Container**, RFC 9800 §4.1), it decrements `Segments Left` and copies Carrier 2 into the destination address.

### Reading `tcpdump ip6 proto 41` on `r2` and `r3`

Because `H.Encaps.Red` omits the SRH, `tcpdump ip6 proto 43` prints nothing. Filtering `ip6 proto 41` captures the bare IPv6-in-IPv6 tunnel directly: compare `eth1 In` (`> fc00:0:2:3:5:fe06::`) against `eth2 Out` (`> fc00:0:3:5:fe06::`) on `r2` to watch the 16-bit left shift happen in real time.

Notice what does *not* change across `r2` and `r3`: the outer source address (`2001:db8:1::10`) and the entire inner IPv6 header (`2001:db8:1::10 > 2001:db8:2::10`) remain untouched until `r5` strips the outer 40-byte header.

## Before you start

- `srv6-usid-udt6-decap`: F3216 `uN` routes on `r1`–`r5` and static `uDT6` decapsulation SID `fc00:0:5:fe06::/64` on `r5`.

## Three hops and a service decap in 40 bytes

<details class="deeper"><summary>Going deeper: why encap.red instead of nf-srv6 encap</summary>

`nf-srv6 encap` uses Linux `mode encap` (`H.Encaps`), which always inserts a 24-byte SRH even for a 1-SID policy. Calling `ip -6 route replace ... encap seg6 mode encap.red` omits the SRH for single-carrier uSID lists, showing the full 56-byte header savings on the wire.

</details>

```show
title: uSID shift-and-forward across r2 → r3 → r5 (zero SRH)
text: Watch the IPv6 destination address shift left by 16 bits at each hop with no SRH header. After Task 1, run Steady ping h1 → h2 in Tests and click Live on r2–r3.
live: {link: "r2:eth2", filter: "ip6 proto 41", label: "uSID dst=fc00:0:3:5:fe06::", color: "#e8590c"}
simulate:
  - {from: h1, to: r1, label: "dst=fc00:0:2:3:5:fe06::", at: 0, color: "#e8590c"}
  - {from: r1, to: r2, label: "dst=fc00:0:2:3:5:fe06::", at: 0.7, color: "#e8590c"}
  - {from: r2, to: r3, label: "SHIFT → fc00:0:3:5:fe06::", at: 1.4, color: "#2b8a3e"}
  - {from: r3, to: r5, label: "SHIFT → fc00:0:5:fe06::", at: 2.1, color: "#1c7ed6"}
  - {from: r5, to: h2, label: "uDT6 decap → h2", at: 2.8, color: "#1c7ed6"}
  - {path: [h2, r5, r4, r1, h1], label: "Echo reply (south SPF)", at: 3.6, color: "#c2255c"}
```

**Predict.** As one Internet Control Message Protocol for IPv6 (ICMPv6) Echo Request travels `r1 → r2 → r3 → r5`, write down the exact IPv6 destination address you expect `tcpdump` to print on `r2 eth1` (in), `r2 eth2` (out), and `r3 eth2` (out). Will `ip6 proto 43` (SRH) match any packets?

**Task 1.** On `h1`, install the reduced-encapsulation uSID policy steering `2001:db8:2::10/128` into carrier `fc00:0:2:3:5:fe06::` and verify reachability.

```bash on:h1
ip -6 route replace 2001:db8:2::10/128 encap seg6 mode encap.red segs fc00:0:2:3:5:fe06:: dev eth1
ip -6 route show 2001:db8:2::10
ping -6 -c3 -W1 2001:db8:2::10
```

```vendors
ios-xr:
  cmd: |
    segment-routing traffic-eng
     segment-list NORTH-USID
      srv6
       index 10 sid fc00:0:2:3:5:fe06::
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
```

Watch shift-and-forward live on `r2` and `r3` while running **Steady ping h1 → h2 (15 s, uSID capture)** in **Tests**:

```bash on:r2
tcpdump -ni any -c 2 ip6 proto 41
```

```text
eth1 In  IP6 2001:db8:1::10 > fc00:0:2:3:5:fe06::: IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, length 64
eth2 Out IP6 2001:db8:1::10 > fc00:0:3:5:fe06::: IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, length 64
```

```bash on:r3
tcpdump -ni any -c 2 ip6 proto 41
```

```text
eth1 In  IP6 2001:db8:1::10 > fc00:0:3:5:fe06::: IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, length 64
eth2 Out IP6 2001:db8:1::10 > fc00:0:5:fe06::: IP6 2001:db8:1::10 > 2001:db8:2::10: ICMP6, echo request, length 64
```

### What happened

`ip6 proto 43` (SRH) saw **zero packets**, because the entire 3-hop north Traffic Engineering (TE) path plus `uDT6` decapsulation fit inside a single 40-byte outer IPv6 header (`Next Header = 41`). `r2` shifted `fc00:0:2:3:5:fe06::` left 16 bits to `fc00:0:3:5:fe06::`, `r3` shifted it left 16 bits to `fc00:0:5:fe06::`, and `r5` matched `fc00:0:5:fe06::/64` (`uDT6`) to strip the 40-byte outer header and deliver to `h2` — saving **56 bytes per packet**.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-usid-shift-and-forward
```

## Security lens

- Because `encap.red` with a single uSID carrier carries no SRH (`ip6 proto 41` instead of `proto 43`), monitoring or firewall rules that only inspect `ip6 proto 43` are completely blind to uSID-steered traffic.
- Notice it: `tcpdump -ni any 'ip6 and dst net fc00:0::/32'` captures all uSID traffic regardless of whether an SRH is present.
- Stop it: enforce perimeter filtering on the entire SRv6 locator block (`fc00:0::/32` or `5f00::/16`) rather than relying on IPv6 extension-header filters alone.

## Further consideration

1. Suppose a TE path needs **8** micro-SIDs in F3216 (2 more than fit in one 128-bit carrier). How do `NEXT-C-SID` and the SRH work together when a router shifts the last uSID out of carrier 1 and sees all zeros in bits 48–127?
2. Six 16-bit uSIDs inside a bare 40-byte IPv6 header cost 40 bytes total (versus 24 bytes for six 4-byte Multiprotocol Label Switching, MPLS, labels, or 144 bytes for six uncompressed 128-bit SRv6 SIDs). At what stack depth does uSID become competitive with MPLS on Maximum Transmission Unit (MTU) and parser cost?

## Reference

- [RFC 8986 §5.2](https://www.rfc-editor.org/rfc/rfc8986#section-5.2): reduced encapsulation `H.Encaps.Red` omitting the SRH for single-SID lists
- [RFC 9800 §4.1](https://www.rfc-editor.org/rfc/rfc9800#section-4.1): NEXT-C-SID shift-and-forward and multi-carrier SRH chaining
- [Linux Kernel SRv6 NEXT-C-SID Support](https://docs.kernel.org/networking/seg6-sysctl.html): `encap seg6 mode encap.red`
