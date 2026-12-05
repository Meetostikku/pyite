# Why 128-bit SIDs are costly, and how F3216 NEXT-C-SID packs them

## Scenario

Five FRRouting (FRR) routers connect `h1` (`2001:db8:1::10`) to `h2` (`2001:db8:2::10`) over an Internet Protocol version 6 (IPv6) Intermediate System to Intermediate System (IS-IS) backbone. The south path (`r1–r4–r5`, metric 10) is shortest, while the north path (`r1–r2–r3–r5`, metric 30) is a three-hop traffic-engineering path. No Segment Routing over IPv6 (SRv6) is configured yet; in this lab you deploy **micro-Segment Identifiers (uSIDs)** using the **Format 32-bit Block / 16-bit uSID (F3216) NEXT Compressed SID (NEXT-C-SID)** format on all five routers.

| Node | Role | Loopback | uSID locator (`F3216`) | Node uSID |
|------|------|----------|------------------------|-----------|
| `r1` | West edge | `2001:db8:ffff::1/128` | `fc00:0:1::/48` | `0001` |
| `r2` | North hop 1 | `2001:db8:ffff::2/128` | `fc00:0:2::/48` | `0002` |
| `r3` | North hop 2 | `2001:db8:ffff::3/128` | `fc00:0:3::/48` | `0003` |
| `r4` | South shortest (m5) | `2001:db8:ffff::4/128` | `fc00:0:4::/48` | `0004` |
| `r5` | East edge | `2001:db8:ffff::5/128` | `fc00:0:5::/48` | `0005` |

## Concepts for this lab

For the full walkthrough of SRv6 compression, Global versus Local ID Blocks, and multi-carrier chaining, read `srv6-reading-usid-compression`. Everything you need for this series' first step is taught here.

### Why 128-bit SIDs strain packet size and hardware parsers

In classic SRv6, every waypoint consumes a full 128-bit (16-byte) IPv6 address inside a Segment Routing Header (SRH). Steering across 3 hops (`r2`, `r3`, `r5`) with `H.Encaps` requires a 40-byte outer IPv6 header plus a 56-byte SRH (`8 + 3 × 16`) = **96 bytes of overhead**, and a 6-hop Traffic Engineering (TE) path burns 144 bytes. That overhead consumes significant link capacity on small voice or Transmission Control Protocol (TCP) acknowledgment packets and eats into Maximum Transmission Unit (MTU) headroom.

Header depth also stresses switching silicon. Many merchant Application-Specific Integrated Circuits (ASICs) parse a fixed window (often 128 to 256 bytes) from the start of a frame; a deep SRH pushes the inner IP and TCP/User Datagram Protocol (UDP) headers past that window, breaking Equal-Cost Multi-Path (ECMP) load-balancing hashes and access-list inspection. Worse, classic SIDs are full of redundancy: every 128-bit SID in a domain repeats the exact same 32-bit Locator Block (`fc00:0000`) and 64 bits of zero padding.

### F3216 uSID carriers and shift-and-forward (RFC 9800)

**Request for Comments (RFC) 9800** (**Compressed SRv6 Segment List Encoding**) eliminates that repetition. In the **F3216** format (32-bit Locator Block + 16-bit uSIDs), a single 128-bit IPv6 address — called a **uSID carrier** (or Compressed SID, C-SID, container) — holds the shared 32-bit Block (`fc00:0000`) once, followed by up to **six** 16-bit micro-instructions:

```mermaid
block-beta
  columns 7
  B["Block (32 b)<br/>fc00:0000"]:1
  U1["uSID 1 (16 b)<br/>0002 (r2)"]:1
  U2["uSID 2 (16 b)<br/>0003 (r3)"]:1
  U3["uSID 3 (16 b)<br/>0005 (r5)"]:1
  U4["uSID 4 (16 b)<br/>fe06 (uDT6)"]:1
  U5["uSID 5<br/>0000"]:1
  U6["uSID 6<br/>0000"]:1
```

Written in standard IPv6 hexadecimal notation, that entire four-instruction program is one IPv6 address: **`fc00:0:2:3:5:fe06::`**.

Each router advertises its `/48` locator (`fc00:0:2::/48` on `r2`) with the **NEXT-C-SID** flavor — called **`uN`** (micro-Node). When a packet addressed to `fc00:0:2:3:5:fe06::` arrives at `r2`, `r2` executes **shift-and-forward** (RFC 9800 §4.1). First, it keeps the 32-bit Locator Block (`fc00:0000`) intact. Second, it shifts the remaining 96 bits (`0002:0003:0005:fe06:0000:0000`) **left by 16 bits**, discarding `0002` and zero-filling the rightmost 16 bits so the destination becomes **`fc00:0:3:5:fe06::`**. Third, it looks up `fc00:0:3:5:fe06::` in its ordinary IPv6 Forwarding Information Base (FIB), matches `fc00:0:3::/48`, and forwards the packet toward `r3`.

Think of a uSID carrier like a stack of sticky notes peeled off one at a time from the same address field — no SRH is needed at all for up to 6 micro-SIDs. If a path needs more than 6 micro-SIDs, the headend places additional 128-bit carriers inside an SRH; when a router shifts out the last non-zero uSID and sees all zeros in bits 48–127 (**End-of-Container**), it decrements `Segments Left` and loads the next carrier.

### Why `/48` instead of `/128`, and reading `ip -6 route show`

In classic SRv6, `r2`'s local `End` route was a `/128` (`fc00:0:2::/128`) because bits 48–127 were always zero. With uSID, bits 48–127 carry the *remaining* micro-instructions (`0003:0005:fe06::`), so `r2` must program its `uN` route as a **`/48`** (`fc00:0:2::/48`) to match any carrier whose active slot is `0002`. Meanwhile, any transit router not in the carrier (like `r1`) still forwards `fc00:0:2:3:5:fe06::` by ordinary `/48` Longest-Prefix Match (LPM) without even supporting uSID.

In the control plane, configuring `format usid-f3216` and `behavior usid` in Zebra and binding `locator MAIN` under `router isis core` instructs IS-IS to flood `fc00:0:2::/48` in SRv6 Locator Type-Length-Value (TLV) 27 with the NEXT-C-SID `uN` endpoint behavior and `32/16/16/0` structure sub-TLV (RFC 9352, RFC 9800). Every other router learns both `/48` reachability to `r2` and that `r2` performs 16-bit left shifts on arriving carriers.

In Linux, `ip -6 route show fc00:0:2::/48` prints `encap seg6local action End flavors next-csid lblen 32 nflen 16 dev lo proto isis`. Here `flavors next-csid` enables RFC 9800 shift-and-forward, `lblen 32` pins the 32-bit Locator Block (`fc00:0000`) that stays fixed during every shift, and `nflen 16` sets the 16-bit Node/Function uSID width shifted out at each hop.

## Before you start

- `srv6-locators-sids-srh-forwarding`: classic 128-bit SRv6 locators, `End` SIDs, and the IPv6 SRH.
- `srv6-l3vpn-end-dt46`: SRv6 service SIDs (`End.DT46`).

## Packing six instructions into one IPv6 address

<details class="deeper"><summary>Going deeper: NEXT-C-SID vs REPLACE-C-SID</summary>

RFC 9800 standardizes two compression flavors: **NEXT-C-SID** (uSID, shift-and-forward inside the IPv6 destination address, deployed here) and **REPLACE Compressed SID (REPLACE-C-SID)**, which keeps a pointer inside the SRH and overwrites one slot in the destination address. NEXT-C-SID needs zero SRH for up to 6 hops in F3216 and runs natively in Linux 6.8 (`flavors next-csid lblen 32 nflen 16`) and FRR 10.4 (`format usid-f3216` + `behavior usid`).

</details>

**Predict.** In the classic SRv6 series, `r2`'s local `End` route in Linux was a `/128` (`fc00:0:2::/128`). Why must `r2`'s **`uN`** route in Linux be a **`/48`** (`fc00:0:2::/48`) instead of a `/128`?

**Task 1.** Configure F3216 uSID locators (`prefix fc00:0:<i>::/48 block-len 32 node-len 16 func-bits 16`, `format usid-f3216`, `behavior usid`) and enable IS-IS SRv6 (`locator MAIN`, `interface lo`) on all five routers (`r1`–`r5`).

```on:r1
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::1
  exit
  locators
   locator MAIN
    prefix fc00:0:1::/48 block-len 32 node-len 16 func-bits 16
    format usid-f3216
    behavior usid
   exit
  exit
 exit
exit
router isis core
 segment-routing srv6
  locator MAIN
  interface lo
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    segment-routing srv6
     encapsulation source-address 2001:db8:ffff::1
     locators
      locator MAIN
       micro-segment behavior unode psp-usd
       prefix fc00:0:1::/48
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
```

Apply the mirror image on `r2`, `r3`, `r4`, and `r5`, substituting each router's number (`2`, `3`, `4`, `5`) in `source-address` and `prefix`:

```on:r2
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::2
  exit
  locators
   locator MAIN
    prefix fc00:0:2::/48 block-len 32 node-len 16 func-bits 16
    format usid-f3216
    behavior usid
   exit
  exit
 exit
exit
router isis core
 segment-routing srv6
  locator MAIN
  interface lo
 exit
exit
end
```

```on:r3
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::3
  exit
  locators
   locator MAIN
    prefix fc00:0:3::/48 block-len 32 node-len 16 func-bits 16
    format usid-f3216
    behavior usid
   exit
  exit
 exit
exit
router isis core
 segment-routing srv6
  locator MAIN
  interface lo
 exit
exit
end
```

```on:r4
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::4
  exit
  locators
   locator MAIN
    prefix fc00:0:4::/48 block-len 32 node-len 16 func-bits 16
    format usid-f3216
    behavior usid
   exit
  exit
 exit
exit
router isis core
 segment-routing srv6
  locator MAIN
  interface lo
 exit
exit
end
```

```on:r5
configure terminal
segment-routing
 srv6
  encapsulation
   source-address 2001:db8:ffff::5
  exit
  locators
   locator MAIN
    prefix fc00:0:5::/48 block-len 32 node-len 16 func-bits 16
    format usid-f3216
    behavior usid
   exit
  exit
 exit
exit
router isis core
 segment-routing srv6
  locator MAIN
  interface lo
 exit
exit
end
```

Inspect `r2`'s locator detail and Linux kernel `seg6local` route:

```on:r2
show segment-routing srv6 locator MAIN detail
```

```bash on:r2
ip -6 route show fc00:0:2::/48
```

```text
fc00:0:2::/48 nhid 28 encap seg6local action End flavors next-csid lblen 32 nflen 16 dev lo proto isis metric 20 pref medium
```

### What happened

`r2`'s `uN` route is a **`/48`** (not a `/128`) because the bottom 80 bits of the incoming packet's IPv6 destination carry the **remaining** uSIDs (`0003:0005:fe06::`). A `/128` match would fail on `fc00:0:2:3:5:fe06::`, whereas `/48` matches *any* uSID carrier whose active 16-bit slot is `0002`, triggers `flavors next-csid lblen 32 nflen 16`, shifts the address left by 16 bits, and forwards on.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-usid-f3216-locator
```

## Security lens

- Because a `/48` `uN` route matches *any* trailing 80 bits and shifts them into the active node slot, an attacker who can send packets to `fc00:0:2::/48` can chain up to six internal hops in a single IPv6 address — with no SRH for simple `proto 43` filters to catch.
- Notice it: `ip -6 route show | grep next-csid` lists every active shift-and-forward prefix on a router, and `tcpdump -ni eth3 'dst net fc00:0::/32'` on edge routers catches external traffic entering the uSID block.
- Stop it: drop all packets destined to the uSID block (`fc00:0::/32` or `5f00::/16`) at every untrusted border interface (RFC 8754 §5.1); filtering only IPv6 Routing Header Type 4 is no longer enough once uSIDs are deployed.

## Further consideration

1. A 16-bit Node ID allows up to 65,535 routers in one `fc00:0::/32` block, and one 128-bit carrier packs 6 uSIDs. How many uSIDs fit per carrier if an operator chooses 32-bit Node IDs (`F3232`) or a 48-bit global block (`F4816`) instead?
2. Can a transit router running classic uncompressed 128-bit SRv6 forward a uSID carrier `fc00:0:2:3:5:fe06::` toward `r2` without upgrading? Why?

## Reference

- [RFC 9800 §3–§4](https://www.rfc-editor.org/rfc/rfc9800#section-4): Compressed SRv6 Segment List Encoding — C-SID containers, F3216, and NEXT-C-SID
- [FRRouting 10.4 Zebra SRv6 uSID Documentation](https://docs.frrouting.org/en/latest/zebra.html#srv6): `format usid-f3216` and `behavior usid`
- [Linux Kernel SRv6 NEXT-C-SID Support](https://docs.kernel.org/networking/seg6-sysctl.html): `seg6local action End flavors next-csid`
