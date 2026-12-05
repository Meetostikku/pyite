# End-to-end IPv4 forwarding across the IPv6-only core

## Scenario

`r1` (Autonomous System (AS) 65001) and `r2` (AS 65002), both Free Range Routing (FRR), now exchange Internet Protocol version 4 (IPv4) prefixes with Internet Protocol version 6 (IPv6) next hops using Request for Comments (RFC) 8950, so `r2` knows `192.168.1.0/24` via `2001:db8:0:1::`. However, `r2–r3` still runs IPv6 unicast only, so `h1` cannot reach `h2` (`192.168.2.10`) over IPv4 yet. In this lab you enable RFC 8950 on `r2–r3` and verify unencapsulated IPv4 forwarding across the IPv6-only core.

| Node | Platform | Role / AS | Transit link (`r2–r3`) | IPv4 loopback / Local Area Network (LAN) |
|---|---|---|---|---|
| `r2` | FRR | Transit, AS 65002 | `eth2` `2001:db8:0:2::/127` → `r3` | `lo` `10.255.0.2/32` |
| `r3` | FRR | Edge, AS 65003 | `eth1` `2001:db8:0:2::1/127` → `r2` | `lo` `10.255.0.3/32`, `eth2` `192.168.2.1/24` → `h2` |
| `h1`, `h2` | Host | Dual-stack hosts | — | `192.168.1.10/24` → `r1`, `192.168.2.10/24` → `r3` |

## Concepts for this lab

In the previous lab (`bgp-ipv6-mpbgp-extended-nexthop-frr`), `r1` and `r2` negotiated RFC 8950 Capability `5` (`EXT_NH_ENCODING`) to exchange IPv4 prefixes with IPv6 next hops over their IPv6 Border Gateway Protocol (BGP) session. Extending RFC 8950 across `r2–r3` completes an **IPv4-over-IPv6-only core** with zero IPv4 transit subnets and zero tunnel headers (see `bgp-reading-mpbgp-and-convergence`).

Trace an IPv4 packet from `h1` (`192.168.1.10`) to `h2` (`192.168.2.10`) hop by hop across the IPv6-only core:

1. **`h1 → r1`:** `h1` sends an ordinary IPv4 packet to its default gateway `192.168.1.1`.
2. **`r1 → r2`:** `r1` looks up `192.168.2.0/24` in its IPv4 Forwarding Information Base (FIB), finds an IPv6 next hop on `eth1` (`r2`'s link-local address, learned with RFC 2545), resolves `r2`'s Media Access Control (MAC) address via IPv6 Neighbor Discovery (ND), and transmits a plain Ethernet (`0x0800`) + IPv4 frame.
3. **`r2 → r3`:** Linux/FRR accepts the incoming IPv4 packet on IPv6-only `eth1` automatically once `net.ipv4.ip_forward=1` is enabled; the interface needs no IPv4 address of its own. `r2`'s IPv4 FIB points `192.168.2.0/24` directly at `r3`'s RFC 2545 link-local next hop (`via inet6 fe80::... dev eth2`), resolves `r3`'s MAC via IPv6 ND, and forwards plain Ethernet + IPv4 to `r3`.
4. **`r3 → h2`:** `r3` delivers the packet to `h2` over `192.168.2.0/24`.

One subtle operational requirement shows up as soon as you run `traceroute` or encounter a smaller Maximum Transmission Unit (MTU): **Internet Control Message Protocol (ICMP) error sourcing**. Because `r2:eth1` and `r3:eth1` have no IPv4 addresses, when `r2` or `r3` must generate an ICMP Time Exceeded (for `traceroute`) or Fragmentation Needed (for Path MTU Discovery (PMTUD)), the router borrows its `/32` **IPv4 loopback** (`10.255.0.2`, `10.255.0.3`) as the ICMP source address. Without an IPv4 loopback, those ICMP errors cannot be sourced properly, breaking both traceroute visibility and PMTUD across the IPv6-only transit core.

Notice the clean architectural benefit: operators remove every transit IPv4 `/31` from core interfaces and manage a single IPv6 underlay while keeping native, unencapsulated IPv4 forwarding for edge customers — avoiding both the header overhead of IP-in-IP tunnels and the state of Network Address Translation (NAT). Note also that this works only because every core router still supports an IPv4 forwarding table alongside IPv6 ND; carrying IPv6 over an IPv4-only core requires Multiprotocol Label Switching (MPLS) labels or tunneling instead.

In `show` output, verify both halves: `show ip route 192.168.2.0/24` on `r2` prints `* fe80::..., via eth2` (matching `via inet6` in the Linux FIB), `r1`'s `route-table ipv4-unicast` resolves `192.168.2.0/24` over `2001:db8:0:1::/127`, and `h1`'s IPv4 `traceroute` prints `192.168.1.1 → 10.255.0.2 → 10.255.0.3 → 192.168.2.10`.

## Before you start

- `bgp-ipv6-mpbgp-extended-nexthop-frr`: RFC 2545 IPv6 next hops and RFC 8950 Extended Next Hop on `r1–r2`.

## Native IPv4 across an IPv6-only core

Enabling RFC 8950 on `r2–r3` and originating `192.168.2.0/24` on `r3` completes the end-to-end IPv4 path with zero IPv4 transit subnets and zero tunnels. Watch both `r2`'s Linux Forwarding Information Base (FIB) (`via inet6 fe80::...`) and `h1`'s IPv4 `traceroute` carefully — seeing how a router with no IPv4 interface address answers traceroute makes the data plane concrete.

```show
title: Native IPv4 packets crossing an IPv6-only transit core (r1–r2–r3)
text: After Task 1, IPv4 packets from h1 to h2 traverse r1, r2, and r3 using IPv6 next hops resolved via IPv6 Neighbor Discovery.
simulate:
  - {path: [h1, r1, r2, r3, h2], label: "IPv4 echo (via IPv6 NHs)", color: "#e8590c", every: 3}
  - {path: [h2, r3, r2, r1, h1], label: "IPv4 reply", color: "#c2255c", every: 3, at: 1.5}
```

**Predict:** When `h1` runs `traceroute -n -q1 -w1 192.168.2.10`, `r2:eth1` and `r3:eth1` have **no IPv4 addresses**. What IPv4 source addresses will `r2` and `r3` use when replying with Internet Control Message Protocol (ICMP) Time Exceeded?

**Task 1.** Enable `capability extended-nexthop` and `ipv4 unicast` on `r2–r3`, and originate `192.168.2.0/24` on `r3`:

```on:r2
configure terminal
router bgp 65002
 neighbor 2001:db8:0:2::1 capability extended-nexthop
 address-family ipv4 unicast
  neighbor 2001:db8:0:2::1 activate
  neighbor 2001:db8:0:2::1 route-map ALL in
  neighbor 2001:db8:0:2::1 route-map ALL out
 exit-address-family
exit
end
```

```on:r3
configure terminal
router bgp 65003
 neighbor 2001:db8:0:2:: capability extended-nexthop
 address-family ipv4 unicast
  network 192.168.2.0/24
  neighbor 2001:db8:0:2:: activate
  neighbor 2001:db8:0:2:: route-map ALL in
  neighbor 2001:db8:0:2:: route-map ALL out
 exit-address-family
exit
end
```

Inspect the IPv4 routes with IPv6 next hops on `r2` and `r1`, then run **IPv4 traceroute h1 → h2 (RFC 8950)** from **Tests** (or ping and traceroute from `h1`):

```on:r2
show bgp ipv4 unicast
show ip route 192.168.2.0/24
```

```vendors
junos:
  cmd: show route 192.168.2.0/24 detail
  doc: https://www.juniper.net/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```on:r1
show ip route 192.168.2.0/24
```

```sh on:r1
ip route show 192.168.2.0/24
```

```bash on:h1
ping -c3 -W1 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
```

`r1`'s IPv4 route points at an IPv6 address, and the kernel shows how Linux stores it, with `via inet6`:

```text
Routing entry for 192.168.2.0/24
  Known via "bgp", distance 20, metric 0, best
  * fe80::a8c1:abff:fe77:7fb3, via eth1, weight 1

192.168.2.0/24 nhid 23 via inet6 fe80::a8c1:abff:fe77:7fb3 dev eth1 proto bgp metric 20
```

`r2`'s route looks the same one hop on (`* fe80::..., via eth2`, toward `r3`). Your link-local addresses will differ, since they come from random MAC addresses. Now `h1`'s IPv4 traceroute:

```text
traceroute to 192.168.2.10 (192.168.2.10), 30 hops max, 60 byte packets
 1  192.168.1.1  2.021 ms
 2  10.255.0.2  0.415 ms
 3  10.255.0.3  0.438 ms
 4  192.168.2.10  0.544 ms
```

### What happened

`r3` advertised `192.168.2.0/24` to `r2` with its RFC 2545 IPv6 link-local next hop (`fe80::...`), and FRR programmed a Linux `via inet6` route (`192.168.2.0/24 via inet6 fe80::... dev eth2`). `r2` re-advertised `192.168.2.0/24` to `r1` with `2001:db8:0:1::1` plus its own link-local address, and `r1` installed it the same way over `eth1`.

When `h1` ran `traceroute`, `r2` and `r3` had no IPv4 addresses on their transit links, so Linux sourced ICMP Time Exceeded replies from their IPv4 loopbacks (`10.255.0.2` and `10.255.0.3`). On the wire, every data packet is plain Ethernet (`0x0800`) + IPv4 — zero tunnel overhead.

<details class="deeper"><summary>Going deeper: IPv4 ingress on IPv6-only interfaces</summary>

Linux/FRR forwards IPv4 packets arriving on IPv6-only interfaces automatically once `net.ipv4.ip_forward=1` is enabled: forwarding is a per-router setting, and the kernel doesn't require an IPv4 address on the incoming interface. Not every router agrees. Nokia SR Linux 25.10, for example, drops incoming IPv4 on a subinterface with no IPv4 configuration, so an RFC 8950 core there needs `ipv4 unnumbered` (borrowing the loopback's address) on every transit interface. If an RFC 8950 core shows routes but drops traffic, check that first.

</details>

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check bgp-ipv6-mpbgp-ipv4-over-ipv6-core-frr
```

## Security lens

- When core routers have no IPv4 transit addresses, operators sometimes omit IPv4 Access Control Lists (ACLs) on IPv6-only core links — forgetting that unencapsulated IPv4 packets still traverse those links!
- Notice it: inspect IPv4 routes resolving over IPv6 next hops with `ip route show 192.168.2.0/24` on `r2` and `show ip route 192.168.2.0/24` on `r1`.
- Stop it: apply IPv4 ingress filters and reverse-path checks on RFC 8950 links just as you would on dual-stack links, and keep a dedicated IPv4 loopback for ICMP error sourcing.

## Further consideration

1. What would happen to `h1`'s IPv4 `traceroute` — and to Maximum Transmission Unit (MTU) feedback via Path MTU Discovery (PMTUD) — if `r2` did **not** even have an IPv4 loopback `10.255.0.2/32`?
2. RFC 8950 carries IPv4 over an IPv6-only core without encapsulation. Why does the reverse — carrying **IPv6** over an **IPv4-only** core — require Multiprotocol Label Switching (MPLS) labels (IPv6 Provider Edge (6PE), RFC 4798) or tunneling instead?

## Reference

- [RFC 8950](https://www.rfc-editor.org/rfc/rfc8950): Advertising IPv4 Network Layer Reachability Information (NLRI) with an IPv6 Next Hop
- [RFC 2545 §3](https://www.rfc-editor.org/rfc/rfc2545#section-3): Global + Link-Local IPv6 next-hop encoding
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `capability extended-nexthop`
- [FRRouting 10.4 BGP Documentation](https://docs.frrouting.org/en/latest/bgp.html): `capability extended-nexthop` and IPv6 next hops
