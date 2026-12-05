# Programming a uDT6 decapsulation micro-SID on r5

## Scenario

All five routers (`r1`–`r5`) now advertise Format 32-bit Block / 16-bit uSID (F3216) micro-Segment Identifier (uSID) locators in Intermediate System to Intermediate System (IS-IS) and have `/48` `uN` shift-and-forward routes programmed in Linux. When a packet carrying `fc00:0:2:3:5:fe06::` reaches `r5`, its destination will have shifted to `fc00:0:5:fe06::`. In this lab you program a more-specific `/64` **`uDT6`** decapsulation Segment Identifier (SID) on `r5` so `r5` terminates the tunnel and delivers the inner packet to `h2`.

| Node | Role | `/48` `uN` route | `/64` `uDT6` route |
|------|------|------------------|--------------------|
| `r2`, `r3` | North transit | `fc00:0:2::/48`, `::3::/48` | — |
| `r5` | East edge (egress) | `fc00:0:5::/48` (`uN` shift) | `fc00:0:5:fe06::/64` (`uDT6` decap) |
| `h2` | Site B host | — | `2001:db8:2::10/64` behind `r5 eth3` |

## Concepts for this lab

The previous lab deployed F3216 NEXT Compressed SID (NEXT-C-SID) locators and `/48` `uN` shift-and-forward routes on `r1`–`r5`. This lab adds the egress `/64` `uDT6` decapsulation function on `r5` and explains how longest-prefix match and Global versus Local ID Blocks prevent collisions; for the full compression walkthrough, see `srv6-reading-usid-compression`.

### How `/64` `uDT6` beats `/48` `uN` by longest-prefix match

After `r2` and `r3` each shift the carrier left by 16 bits, the packet arrives at `r5` with Internet Protocol version 6 (IPv6) destination **`fc00:0:5:fe06::`**. Two overlapping Segment Routing over IPv6 (SRv6) routes on `r5` match that address: the `/48` `uN` route `fc00:0:5::/48` (which shifts left 16 bits and forwards again) and the `/64` **`uDT6`** route **`fc00:0:5:fe06::/64`** (which decapsulates the outer IPv6 header and looks up the inner IPv6 destination in `r5`'s `default` Virtual Routing and Forwarding, VRF, table `254`).

```mermaid
flowchart TD
  P["Packet arrives at r5<br/>dst = fc00:0:5:fe06::"] --> LPM{"Longest-prefix match<br/>in IPv6 FIB"}
  LPM -->|"/48 only (no uDT6)"| S["uN shift → fc00:0:fe06::<br/>No route → DROP"]
  LPM -->|"/64 beats /48"| D["uDT6 decap → lookup 2001:db8:2::10<br/>Forward out eth3 to h2"]
```

By ordinary IPv6 Longest-Prefix Match (LPM), `/64` beats `/48` automatically — no special flag in the packet is required. Instead of shifting `fe06` into Slot 1 (which would produce an unroutable `fc00:0:fe06::` address and drop the packet), `r5` executes `End.DT6`: it verifies `Next Header == 41`, strips the 40-byte outer IPv6 header, looks up `2001:db8:2::10` in table `254` (`main`), and forwards out `eth3` to `h2`.

### Global ID Block (GIB) versus Local ID Block (LIB)

Why must `fe06` never be assigned as a router's node ID in the same `fc00:0::/32` block? If another router owned `fc00:0:fe06::/48` while `r5` used `fe06` as a local function, a missing `/64` route on `r5` would silently misroute traffic to that remote router instead of dropping it, and packet decoders could not tell a node hop from a local service function.

To prevent those collisions, FRRouting (FRR) 10.4's `usid-f3216` format partitions the 16-bit uSID space into three non-overlapping ranges: **`0x0001–0xDFFF`** is the **Global ID Block (GIB)** for domain-wide `uN` node IDs (`0001`–`0005` here), **`0xE000–0xFDFF`** is the **dynamic Local ID Block (LIB)** for Border Gateway Protocol (BGP) and IS-IS functions (such as Virtual Private Network, VPN, `uDT4`/`uDT6` and adjacency `uA` SIDs), and **`0xFE00–0xFFFF`** is the **explicit LIB** reserved for static local SIDs under `static-sids` — which is why this lab uses `fe06`.

### Reading `ip -6 route show` on `r5`

After Task 1, `ip -6 route show` on `r5` displays both overlapping prefixes side by side: `fc00:0:5::/48` with `action End flavors next-csid lblen 32 nflen 16` (`proto isis`), and `fc00:0:5:fe06::/64` with `action End.DT6 table 254` (`proto 196`, FRR's Linux netlink protocol ID for static routes). Together they let `r5` act as a `uN` transit shifter for any other trailing uSID while terminating `fe06` locally into table `254`.

## Before you start

- `srv6-usid-f3216-locator`: F3216 NEXT-C-SID locators and `/48` `uN` shift-and-forward routes on `r1`–`r5`.

## Longest-prefix match: how /64 uDT6 beats /48 uN

**Predict.** What would happen if `r5` did **not** have the `/64` `uDT6` route installed and received a packet addressed to `fc00:0:5:fe06::`?

**Task 1.** On `r5`, configure the static `uDT6` micro-SID `fc00:0:5:fe06::/64` under `segment-routing srv6 static-sids` bound to `locator MAIN` and `vrf default`.

```on:r5
configure terminal
segment-routing
 srv6
  static-sids
   sid fc00:0:5:fe06::/64 locator MAIN behavior uDT6 vrf default
  exit
 exit
exit
end
```

```vendors
ios-xr:
  cmd: |
    # IOS-XR allocates uDT6 dynamically per VRF from a uSID locator:
    router bgp 65000
     vrf default
      address-family ipv6 unicast
       segment-routing srv6 locator MAIN alloc mode per-vrf
  doc: https://www.cisco.com/c/en/us/td/docs/routers/iosxr/cisco8000/segment-routing/b-sr-v6-config-guide-cisco8000.html
```

Verify the `uDT6` SID in both FRR and the Linux kernel Forwarding Information Base (FIB) on `r5`:

```on:r5
show segment-routing srv6 sid
```

```bash on:r5
ip -6 route show | grep -E "fc00:0:5"
```

```text
fc00:0:5::/48 nhid 28 encap seg6local action End flavors next-csid lblen 32 nflen 16 dev lo proto isis metric 20 pref medium
fc00:0:5:fe06::/64 nhid 34 encap seg6local action End.DT6 table 254 dev lo proto 196 metric 20 pref medium
```

### What happened

Without the `/64` route, `r5` would have matched `fc00:0:5::/48` (`uN`), shifted `fe06` into the node slot (`fc00:0:fe06::`), found no route for `fc00:0:fe06::/48`, and dropped the packet. Installing `fc00:0:5:fe06::/64` overrides `/48` via LPM and terminates the uSID tunnel cleanly into `r5`'s `main` table (254).

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check srv6-usid-udt6-decap
```

## Security lens

- Because `fc00:0:5:fe06::/64` decapsulates any arriving outer IPv6 packet into `r5`'s `default` routing table, any external host that can reach `fc00:0:5:fe06::` can inject spoofed inner IPv6 traffic straight toward `h2`.
- Notice it: `show segment-routing srv6 sid` and `ip -6 route show | grep seg6local` list every active decapsulation prefix on `r5`.
- Stop it: block external packets targeting `fc00:0::/32` at all untrusted edge interfaces and reserve static `uDT6` functions for isolated VRFs rather than the global table when serving tenants.

## Further consideration

1. Why do uSID deployments split the 16-bit space into a GIB (`0x0001–0xDFFF`) for node `uN` SIDs and a LIB (`0xE000–0xFFFF`) for local functions like `uDT6`?
2. What would happen if an operator accidentally assigned node ID `fe06` to a router in the same `fc00:0::/32` block while `r5` used `fe06` as a local `uDT6` function?

## Reference

- [Request for Comments (RFC) 9800 §4.1](https://www.rfc-editor.org/rfc/rfc9800#section-4.1): NEXT-C-SID longest-prefix match and local function behaviors
- [FRRouting 10.4 Zebra SRv6 Static SIDs Documentation](https://docs.frrouting.org/en/latest/zebra.html#srv6): `static-sids` and `behavior uDT6`
