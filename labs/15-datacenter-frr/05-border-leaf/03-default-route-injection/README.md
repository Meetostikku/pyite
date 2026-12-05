# Default route injection into the EVPN fabric

## Scenario

`h1` can now reach partner subnet `203.0.113.0/24`, but `wan1` also hosts a simulated Internet service at `198.51.100.1/32` that it does not advertise as a specific prefix, so `h1`'s packets die at `leaf1`'s unreachable default. Rather than flooding hundreds of thousands of external prefixes into every compute leaf, you originate a single default route (`0.0.0.0/0`) from `wan1` and let `border1` carry it into Ethernet Virtual Private Network (EVPN) Route Type 5.

| Node | Role | Change in this lab |
|------|------|--------------------|
| `wan1` (Autonomous System (AS) `65200`) | External Wide Area Network (WAN) router | Originate `0.0.0.0/0` toward `10.0.100.0` |
| `border1` | Border leaf | Permit `0.0.0.0/0` in prefix list `wan-prefixes` |
| `leaf1` | Compute leaf | Installs `0.0.0.0/0` in Virtual Routing and Forwarding (VRF) instance `tenant-a` from EVPN; no change needed |

## Concepts for this lab

In lab 2 `border1` re-originated `203.0.113.0/24` from `wan1` into EVPN Route Type 5 (`dc-reading-evpn-irb-border` covers the full border leaf architecture). Here you replace full external tables with **dynamic default-route injection**.

### Protecting compute-leaf forwarding tables with `0.0.0.0/0`

An Internet edge router can hold close to a million Internet Protocol version 4 (IPv4) prefixes, whereas top-of-rack compute leaves are built for port density and a modest Forwarding Information Base (FIB). Flooding every external prefix into every compute leaf wastes that memory and makes every rack switch reprogram its table whenever an Internet route flaps, even though every external packet leaves through the same border leaf anyway.

A default route solves both scale and churn. On `wan1`, `neighbor 10.0.100.0 default-originate` advertises **`0.0.0.0/0`** over External Border Gateway Protocol (eBGP), even though `wan1`'s own Routing Information Base (RIB) has no default route. `border1` still applies Request for Comments (RFC) 8212 default-deny through its `import-wan` route-map, and the `wan-prefixes` list matches only `203.0.113.0/24`, so the implicit deny at the end of the route-map drops `0.0.0.0/0` until you add it to the list.

Once `import-wan` accepts `0.0.0.0/0` into the `tenant-a` instance, `advertise ipv4 unicast` re-originates it as one more **EVPN Route Type 5** (RFC 9136 §4.4): `[5]:[0]:[0]:[0.0.0.0]`, the prefix length `0` in the middle, over Layer 3 VXLAN Network Identifier (L3 VNI) `50000` with next hop `10.255.0.12`. `leaf1` installs one route that covers every unknown external destination, including `198.51.100.1`.

Learning the default from `wan1` is far safer than writing a static default on `border1` and redistributing it into EVPN. If the `border1`–`wan1` link or session fails, the learned route disappears and `border1` withdraws its Type 5 default at once, so compute leaves fail over to a second border leaf (`border2`) in a redundant design instead of sending traffic into an isolated border.

### A default route on top of the unreachable default

`leaf1`'s `tenant-a` table already has a default: the kernel `unreachable` route you added in the Integrated Routing and Bridging (IRB) series so that misses never leak into the main table. The new BGP default does not replace it; both stay, and the better one wins:

| Route | FRR's view | Kernel table `1001` |
|---|---|---|
| BGP default from `border1` | `B>* 0.0.0.0/0 [200/0]`: administrative distance `200` (iBGP), selected | `default nhid 43 via 10.255.0.12 dev br50000 proto bgp metric 20` |
| Unreachable last resort | `K * 0.0.0.0/0 [255/8192]`: distance `255`, no longer selected (no `>`) | `unreachable default metric 4278198272` |

The kernel picks the lower metric (`20` beats `4278198272`). If `border1` withdraws the BGP default, the unreachable route takes over again and tenant traffic still never escapes the VRF. On `border1` the same thing happens with an eBGP default (`B>* 0.0.0.0/0 [20/0] via 10.0.100.1, eth3`).

Inside `leaf1`'s `tenant-a` table, `0.0.0.0/0` coexists with specific routes by longest prefix match: traffic to `192.168.10.0/24` or `203.0.113.0/24` matches its `/24`, while any unknown destination such as `198.51.100.1` falls through to `0.0.0.0/0` and is tunnelled over L3 VNI `50000` to `border1`. In a fabric with two border leaves, both advertise `0.0.0.0/0` with their own route distinguishers, and compute leaves load-share outbound traffic across them with Equal-Cost Multi-Path (ECMP).

### Reading the output in this lab

`show ip route vrf tenant-a 0.0.0.0/0` on `leaf1` lists both defaults. Look for:

| Field | Expected | Meaning |
|---|---|---|
| `Known via "bgp", distance 200, ... best` | the first entry | Learned from `border1`'s Type 5 route, and selected |
| `* 10.255.0.12, via br50000 onlink` | next hop of the BGP entry | `border1`'s VXLAN Tunnel Endpoint (VTEP), reached through the L3 VNI |
| `Known via "kernel", distance 255` with no `best` | the second entry | The unreachable last resort, still present but not selected |

## Before you start

- `dc-border-leaf-external-ebgp-type-5-frr`: external eBGP peering between `border1` and `wan1`.

`leaf1`'s only default is the unreachable one:

```on:leaf1
show ip route vrf tenant-a 0.0.0.0/0
```

```text
Routing entry for 0.0.0.0/0
  Known via "kernel", distance 255, metric 8192, vrf tenant-a, best
  Last update 00:01:46 ago
  * unreachable (ICMP unreachable), weight 1
```

So `ping -c2 -W1 198.51.100.1` on `h1` fails with 100% packet loss.

## Why compute leaves prefer a default route

One dynamic `0.0.0.0/0` route gives every compute leaf full external reachability at the cost of a single forwarding entry:

```mermaid
flowchart LR
  W1["wan1<br/>default-originate"] -->|"eBGP 0.0.0.0/0"| B1["border1<br/>import-wan accepts 0.0.0.0/0"]
  B1 -->|"EVPN Type 5: 0.0.0.0/0<br/>(L3 VNI 50000)"| L1["leaf1<br/>VRF tenant-a"]
```

**Predict.** If you configure `neighbor 10.0.100.0 default-originate` on `wan1` *without* adding `0.0.0.0/0` to `border1`'s `wan-prefixes` list, will `border1` install `0.0.0.0/0`? And once it does, what happens to `leaf1`'s unreachable default?

**Task 1.** On `wan1`, originate a default route (`0.0.0.0/0`) toward `border1` (`10.0.100.0`). On `border1`, add `0.0.0.0/0` to prefix list `wan-prefixes` (sequence `20`) so `import-wan` accepts it.

```on:wan1
configure terminal
router bgp 65200
 address-family ipv4 unicast
  neighbor 10.0.100.0 default-originate
 exit-address-family
end
```

```vendors
eos:
  cmd: |
    router bgp 65200
     neighbor 10.0.100.0 default-originate
  doc: https://www.arista.com/en/um-eos/eos-border-gateway-protocol-bgp
```

```on:border1
configure terminal
ip prefix-list wan-prefixes seq 20 permit 0.0.0.0/0
end
```

You do not need to reset the session. FRR notices that a prefix list used by `import-wan` changed and, after its route-map delay timer (`5` seconds by default), asks `wan1` to resend its routes with a BGP route refresh and runs them through `import-wan` again. Allow a few seconds before you look.

`border1` now has the eBGP default in its `tenant-a` table, in front of its own unreachable default:

```on:border1
show ip route vrf tenant-a
```

```text
IPv4 unicast VRF tenant-a:
B>* 0.0.0.0/0 [20/0] via 10.0.100.1, eth3, weight 1, 00:00:14
K * 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:01:32
C>* 10.0.100.0/31 is directly connected, eth3, weight 1, 00:01:32
L>* 10.0.100.0/32 is directly connected, eth3, weight 1, 00:01:32
B>* 192.168.10.0/24 [200/0] via 10.255.0.11, br50000 onlink, weight 1, 00:01:31
                            via 10.255.0.11, br50000 onlink, weight 1, 00:01:31
B>* 192.168.10.10/32 [200/0] via 10.255.0.11, br50000 onlink, weight 1, 00:01:06
                             via 10.255.0.11, br50000 onlink, weight 1, 00:01:06
B>* 203.0.113.0/24 [20/0] via 10.0.100.1, eth3, weight 1, 00:00:49
```

`leaf1` receives it as a Type 5 route, once from each spine:

```on:leaf1
show bgp l2vpn evpn route type prefix
```

```text
Route Distinguisher: 10.255.0.12:3
 *>  [5]:[0]:[0]:[0.0.0.0]
                    10.255.0.12              0    100      0 65200 i
                    RT:65500:50000 ET:8 Rmac:42:f1:b9:0b:38:65
 *=  [5]:[0]:[0]:[0.0.0.0]
                    10.255.0.12              0    100      0 65200 i
                    RT:65500:50000 ET:8 Rmac:42:f1:b9:0b:38:65
 *>  [5]:[0]:[24]:[203.0.113.0]
                    10.255.0.12              0    100      0 65200 i
                    RT:65500:50000 ET:8 Rmac:42:f1:b9:0b:38:65
 *=  [5]:[0]:[24]:[203.0.113.0]
                    10.255.0.12              0    100      0 65200 i
                    RT:65500:50000 ET:8 Rmac:42:f1:b9:0b:38:65
```

(`leaf1`'s own `192.168.10.0/24` is left out.) Its tenant table, in FRR and in the kernel:

```on:leaf1
show ip route vrf tenant-a
```

```vendors
eos:
  cmd: show ip route vrf tenant-a 0.0.0.0/0
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```text
IPv4 unicast VRF tenant-a:
B>* 0.0.0.0/0 [200/0] via 10.255.0.12, br50000 onlink, weight 1, 00:00:15
                      via 10.255.0.12, br50000 onlink, weight 1, 00:00:15
K * 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:02:01
C>* 192.168.10.0/24 is directly connected, br10, weight 1, 00:02:01
L>* 192.168.10.1/32 is directly connected, br10, weight 1, 00:02:01
B>* 203.0.113.0/24 [200/0] via 10.255.0.12, br50000 onlink, weight 1, 00:00:50
                           via 10.255.0.12, br50000 onlink, weight 1, 00:00:50
```

```bash on:leaf1
ip route show vrf tenant-a
```

```text
default nhid 43 via 10.255.0.12 dev br50000 proto bgp metric 20 onlink
unreachable default metric 4278198272
192.168.10.0/24 dev br10 proto kernel scope link src 192.168.10.1
203.0.113.0/24 nhid 43 via 10.255.0.12 dev br50000 proto bgp metric 20 onlink
```

Test it from `h1`:

```bash on:h1
ping -c 4 -W 1 198.51.100.1
traceroute -n -q1 -w1 198.51.100.1
```

```text
traceroute to 198.51.100.1 (198.51.100.1), 30 hops max, 60 byte packets
 1  192.168.10.1  0.044 ms
 2  10.0.100.0  0.063 ms
 3  198.51.100.1  0.029 ms
```

Three hops this time: `198.51.100.1` is an address on `wan1` itself.

### What happened

`wan1` advertised `0.0.0.0/0`, but `border1`'s `import-wan` route-map dropped it until `wan-prefixes` permitted it. Once accepted into `tenant-a`, `advertise ipv4 unicast` re-originated it as a Type 5 route over L3 VNI `50000`, and `leaf1` installed it with distance `200`, in front of the unreachable default (`255`), which stays as the safety net. `h1` now reaches `198.51.100.1` at the cost of one more route on `leaf1`.

<details class="deeper"><summary>Going deeper: conditional defaults and defaults that start in EVPN</summary>

`neighbor 10.0.100.0 default-originate` sends `0.0.0.0/0` unconditionally, even when `wan1` has no default of its own. `default-originate route-map NAME` sends it only while the route-map matches a route in `wan1`'s table, for example the default learned from its own upstream provider, so a `wan1` that has lost its upstream stops attracting traffic. On the fabric side, FRR can also originate a Type 5 default by itself with `default-originate ipv4` under the VRF instance's `address-family l2vpn evpn`; that is static by nature, with the blackhole risk the Security lens describes, so learning it from the WAN, as here, is usually better.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-border-leaf-default-route-injection-frr
```

## Security lens

- If a border leaf originates `0.0.0.0/0` into EVPN without tying it to the live Border Gateway Protocol (BGP) session with `wan1`, a WAN link failure turns `border1` into a silent blackhole for every outbound flow in `tenant-a`.
- Notice it: `show bgp vrf tenant-a summary` on `border1` shows `10.0.100.1` down while `show ip route vrf tenant-a 0.0.0.0/0` on `leaf1` still points to `10.255.0.12`.
- Stop it: learn `0.0.0.0/0` dynamically from `wan1` (as in this lab), or make origination conditional on a live upstream route, so `border1` withdraws the default as soon as `wan1` goes away.

## Further consideration

1. Suppose you add a *second* border leaf (`border2`), both advertising `0.0.0.0/0` into EVPN Route Type 5. How does `leaf1` load-balance outbound traffic across them (hint: `maximum-paths` in the VRF instance), and what happens if `border1`'s link to `wan1` fails?
2. Why is learning `0.0.0.0/0` dynamically from `wan1` safer than configuring a static default route on `border1` and redistributing it into EVPN?

## Reference

- [RFC 9136 §4.4](https://www.rfc-editor.org/rfc/rfc9136#section-4.4): EVPN Route Type 5 and IP-VRF-to-IP-VRF forwarding
- [RFC 8212 §4](https://www.rfc-editor.org/rfc/rfc8212#section-4): Default eBGP route propagation behavior without policies
- [FRR 10.4 user guide: BGP](https://docs.frrouting.org/en/latest/bgp.html): `neighbor default-originate` and prefix lists
- [FRR 10.4 user guide: EVPN](https://docs.frrouting.org/en/latest/evpn.html): Type 5 routes and `default-originate ipv4`
