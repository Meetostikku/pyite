# Symmetric IRB, L3 VNI, and the Router's MAC

## Before you start

- `dc-evpn-irb-tenant-ip-vrf`: the isolated Internet Protocol Virtual Routing and Forwarding (IP-VRF) instance `tenant-a`, with local gateways up.

## Scenario

`h1` and `h2` can now ping their local gateways inside `ip-vrf tenant-a`. Yet `leaf1` doesn't host `vlan20`, and `leaf2` doesn't host `vlan10`. The two leaves must route between the subnets across Virtual Extensible LAN (VXLAN), without stretching every Virtual LAN (VLAN) to every leaf. For that they need a shared Layer 3 (L3) transit tunnel. In this lab you bind a routed Layer 3 VXLAN Network Identifier (L3 VNI), `50000`, to `ip-vrf tenant-a`. You also see why symmetric Integrated Routing and Bridging (IRB) relies on each leaf's own Media Access Control (MAC) address.

| Node | Local L2 VNI | Shared L3 VNI | IP-VRF |
|------|--------------|---------------|--------|
| `leaf1` | `10010` (`vxlan1.10`) | `50000` (`vxlan1.500`, `routed`) | `tenant-a` |
| `leaf2` | `10020` (`vxlan1.20`) | `50000` (`vxlan1.500`, `routed`) | `tenant-a` |

## Concepts for this lab

Here you build the **routed L3 VNI**, the transit tunnel that connects `tenant-a` across leaves. For the full symmetric IRB architecture, read `dc-reading-evpn-irb-border`.

### Asymmetric vs symmetric IRB

**The question.** `h1` in `vlan10` on `leaf1` sends to `h2` in `vlan20` on `leaf2`. Which leaf routes the packet? Request for Comments (RFC) 9135 §4 defines two answers.

**Asymmetric IRB ("route-bridge").** The ingress leaf, `leaf1`, does the only Layer 3 lookup:

1. `leaf1` routes `h1`'s packet from `vlan10` into `vlan20`, locally.
2. It rewrites the inner destination MAC to `h2`'s MAC.
3. It bridges the frame across Layer 2 (L2) VNI `10020` to `leaf2`, which simply bridges it out to `h2`.

The catch is scale. Every leaf must configure *every* tenant VLAN. It must also hold every host MAC and Address Resolution Protocol (ARP) entry in the fabric, even with no hosts in that VLAN.

**Symmetric IRB ("route-route").** One shared **L3 VNI (`50000`)** per tenant IP-VRF removes that waste:

1. `leaf1` routes `h1`'s packet inside `ip-vrf tenant-a`, into L3 VNI `50000` toward `leaf2`.
2. `leaf2` decapsulates VNI `50000` and routes the packet a second time, inside its own `ip-vrf tenant-a`, out to `h2` on `vlan20`.

`leaf1` never needs `vlan20` or `h2`'s MAC, and `leaf2` never needs `vlan10` or `h1`'s MAC. Across a large fabric, that cuts Media Access Control Virtual Routing and Forwarding (MAC-VRF) and ARP state dramatically.

```show
title: Asymmetric and symmetric IRB on the same packet
text: Simulated. h1 (192.168.10.10, vlan10 on leaf1) sends to h2 (192.168.20.20, vlan20 on leaf2).
tables:
  "State leaf1 needs":
    columns: [item, asymmetric, symmetric]
    rows:
      - [vlan10 + h1 MAC, "yes", "yes"]
      - [vlan20 + h2 MAC, "yes", "no"]
      - [L3 VNI 50000, "no", "yes"]
simulate:
  - caption: Asymmetric. leaf1 routes into vlan20 and bridges across L2 VNI 10020 with h2's MAC inside; leaf2 just bridges. leaf1 had to carry vlan20 and h2's MAC.
    send: [{path: [h1, leaf1, spine1, leaf2, h2], label: "VNI 10020 · dst MAC h2", color: "#c92a2a"}]
  - caption: Symmetric. leaf1 routes in tenant-a into L3 VNI 50000; leaf2 routes again in its own tenant-a and bridges to h2. Neither leaf needs the other's VLAN.
    send: [{path: [h1, leaf1, spine2, leaf2, h2], label: "VNI 50000 · routed twice", color: "#2b8a3e"}]
```

### Why VXLAN L3 VNI needs the Router's MAC (RMAC)

**The problem.** VXLAN always carries an inner Ethernet frame (RFC 7348 §5), even for routed Layer 3 traffic. So the routed packet needs an inner destination MAC. `leaf1` routes a packet from `h1` (`192.168.10.10`) to `h2` (`192.168.20.20`) into **L3 VNI `50000`**. But it doesn't know `h2`'s MAC, because `vlan20` doesn't exist on `leaf1`. And it can't use the shared anycast MAC, because every leaf owns that one.

**The fix.** Each leaf has a unique **Router's MAC (RMAC)**: on SR Linux, its system MAC. It advertises the RMAC in Border Gateway Protocol (BGP), in the **Ethernet Virtual Private Network (EVPN) Router's MAC Extended Community** (RFC 9135 §8.1).

**On the wire**, `leaf1` wraps the packet like this:

| Layer | Value |
|---|---|
| Outer IP | `10.255.0.11 → 10.255.0.12` |
| Outer User Datagram Protocol (UDP) | destination port `4789` |
| VXLAN | `VNI 50000` |
| Inner Ethernet | source `leaf1`'s RMAC, destination `leaf2`'s RMAC |

`leaf2` decapsulates VNI `50000` and sees its own RMAC as the inner destination. That tells it to do a Layer 3 IP lookup inside `ip-vrf tenant-a`. It rewrites the Ethernet header with `h2`'s MAC and delivers the packet locally.

**The VNI decides, bridge or route.** Every VXLAN packet carries a single 24-bit VNI. The egress leaf uses it to choose where the decapsulated frame goes: to a `bridged` `mac-vrf` (`10010`/`10020`) or to a `routed` `ip-vrf` (`50000`). Keeping L3 VNIs in their own number range (such as `50000+`) guarantees that an L3 VNI never collides with a tenant's L2 VNI.

```show
title: The VNI tells leaf2 whether to bridge or route
text: Simulated, as it will work after the next lab adds Type 5 routes.
tables:
  "leaf2: VXLAN interfaces":
    columns: [VNI, type, bound to]
    rows:
      - ["10020", bridged, mac-vrf vlan20]
      - ["50000", routed, ip-vrf tenant-a]
simulate:
  - caption: leaf1 routes h1's packet and sends it in VNI 50000, inner source MAC leaf1's RMAC, inner destination MAC leaf2's RMAC, outer 10.255.0.11 to 10.255.0.12.
    send: [{path: [h1, leaf1, spine1, leaf2], label: "VNI 50000 · dst RMAC leaf2", color: "#1c7ed6"}]
  - caption: leaf2 reads VNI 50000, finds vxlan1.500, type routed, and hands the packet to an IP lookup in tenant-a. A VNI 10020 packet would instead go to a MAC lookup in vlan20.
    ports: {leaf2:e1-1: {text: "VNI 50000 → route", tone: info}}
  - caption: leaf2 rewrites the Ethernet header with h2's MAC, found in its own vlan20, and delivers.
    send: [{from: leaf2, to: h2, label: "dst MAC h2", color: "#e8590c"}]
```

```figure
type: header
title: Inner Ethernet header in a symmetric IRB packet, leaf1 to leaf2
note: "Layout from IEEE 802.3."
fields:
  - {name: Destination MAC, bytes: 6, value: "leaf2 RMAC", highlight: true, about: "Router's MAC (RMAC) of the egress leaf: tells it to route, not bridge"}
  - {name: Source MAC, bytes: 6, value: "leaf1 RMAC", about: "Router's MAC (RMAC) of the ingress leaf"}
  - {name: EtherType, bytes: 2, value: "0x0800", about: "Which protocol follows: 0x0800 is IPv4"}
```

### Reading the `show` output in this lab

In `show tunnel-interface vxlan1 vxlan-interface brief` on `leaf1`, compare the two rows:

| Interface | `Type` | `Ingress VNI` | Bound to |
|---|---|---|---|
| `vxlan1.10` | `bridged` | `10010` | `mac-vrf vlan10` (performs a Layer 2 MAC lookup on decapsulation) |
| `vxlan1.500` | `routed` | `50000` | `ip-vrf tenant-a` (performs a Layer 3 IP lookup on decapsulation) |

<details class="deeper"><summary>Going deeper: what must match across leaves, and how a routed route is resolved</summary>

**The L3 VNI is a fabric-wide contract.** Every leaf serving `tenant-a` must use the same L3 VNI. If `leaf2` used `50001` while `leaf1` sent `50000`, the packet would arrive at `leaf2` with a VNI bound to nothing and be dropped at decapsulation, with no error anywhere in BGP. The IP-VRF's Route Target must match too, or the routes are never imported.

**Which routes carry the RMAC.** Each leaf attaches its Router's MAC community to every route it advertises for the IP-VRF: Type 5 prefixes, and the MAC+IP Type 2 routes of its hosts (which then also carry Label2 = `50000` and the IP-VRF's Route Target, RFC 9135 §5.1). A remote leaf reads the RMAC from whichever route it uses.

Inside the leaf, a route learned this way resolves in three steps: the prefix points at the remote VXLAN Tunnel Endpoint (VTEP) `10.255.0.12` through the routed VXLAN interface; the VTEP maps to `leaf2`'s RMAC, used as the inner destination MAC; and the outer header goes to `10.255.0.12` through the underlay. Route, next-hop MAC, tunnel: the same three lookups any router does, built from BGP instead of ARP.

**Why the egress lookup is cheap.** The egress leaf holds `h2` in its own ARP table because `h2` is local. It needs nothing from the ingress side except the packet. That is why symmetric IRB scales: each leaf resolves only its own hosts' MACs.

</details>

## Asymmetric vs symmetric IRB and the Router's MAC

With symmetric IRB, one routed L3 VNI (`50000`) carries all inter-subnet traffic for `tenant-a` between leaves:

```mermaid
flowchart LR
  H1["h1<br/>.10.10"] --> L1["leaf1<br/>route in tenant-a"]
  L1 -->|"VXLAN L3 VNI 50000<br/>inner dst = leaf2 RMAC"| L2["leaf2<br/>route in tenant-a"]
  L2 --> H2["h2<br/>.20.20"]
```

**Predict.** After Task 1, both leaves have a routed interface for VNI `50000`. How many remote VTEPs (`vxlan-destinations`) will `leaf1` list? What will `h1`'s ping to `h2` get back?

**Task 1.** On both `leaf1` and `leaf2`, create the routed VXLAN interface `vxlan1.500` (`type routed`, ingress VNI `50000`) and attach it to `ip-vrf tenant-a`.

```on:leaf1
enter candidate
set / tunnel-interface vxlan1 vxlan-interface 500 type routed
set / tunnel-interface vxlan1 vxlan-interface 500 ingress vni 50000
set / network-instance tenant-a vxlan-interface vxlan1.500
commit now
```

```vendors
eos:
  cmd: |
    interface Vxlan1
     vxlan vrf tenant-a vni 50000
  doc: https://www.arista.com/en/um-eos/eos-virtual-extensible-lans-vxlans
```

```on:leaf2
enter candidate
set / tunnel-interface vxlan1 vxlan-interface 500 type routed
set / tunnel-interface vxlan1 vxlan-interface 500 ingress vni 50000
set / network-instance tenant-a vxlan-interface vxlan1.500
commit now
```

Confirm both `bridged` (L2 VNI) and `routed` (L3 VNI `50000`) tunnel interfaces appear side by side on `leaf1`:

```on:leaf1
show tunnel-interface vxlan1 vxlan-interface brief
```

```text
+------------------+-----------------+---------+-------------+------------------+
| Tunnel Interface | VxLAN Interface |  Type   | Ingress VNI | Egress source-ip |
+==================+=================+=========+=============+==================+
| vxlan1           | vxlan1.10       | bridged | 10010       | 10.255.0.11/32   |
| vxlan1           | vxlan1.500      | routed  | 50000       | 10.255.0.11/32   |
+------------------+-----------------+---------+-------------+------------------+
  1 tunnel-interfaces, 2 vxlan interfaces
  0 vxlan-destinations, 0 unicast, 0 es, 0 multicast, 0 ip
```

Both interfaces share one tunnel, `vxlan1`, and one outer source address, `leaf1`'s system loopback `10.255.0.11`. A leaf is one VXLAN Tunnel Endpoint (VTEP), however many VNIs it serves. The VNI, not the tunnel, decides what happens after decapsulation.

Note `0 vxlan-destinations`: `leaf1` knows no remote VTEP for either VNI yet. `leaf2` has no `vlan10`, so nothing shares L2 VNI `10010`. And nothing advertises into L3 VNI `50000` until the next lab.

The routed interface also knows which inner source MAC it will put on routed packets. Ask the state tree:

```on:leaf1
info from state /tunnel-interface vxlan1 vxlan-interface 500
info from state /platform chassis hw-mac-address
```

```text
    type routed
    oper-state up
    ingress {
        vni 50000
    }
    egress {
        source-ip use-system-ipv4-address
        inner-ethernet-header {
            used-source-mac 1A:81:02:FF:00:00
        }
    }
    hw-mac-address 1A:81:02:FF:00:00
```

`used-source-mac` is `leaf1`'s Router's MAC, and it is the chassis MAC (`hw-mac-address`). On `leaf2`, the chassis MAC in the same run was `1A:22:03:FF:00:00`. These values come from one deploy; yours may differ.

The EVPN sessions say the same from the BGP side. On `leaf1`:

```on:leaf1
show network-instance default protocols bgp neighbor
```

```text
| default              | 10.255.0.1                     | evpn-overlay         | S      | 65500      | established      | 0d:0h:0m:56s     | evpn           | [0/0/3]                        |
| default              | 10.255.0.2                     | evpn-overlay         | S      | 65500      | established      | 0d:0h:0m:56s     | evpn           | [0/0/3]                        |
```

(The two EVPN rows only. Uptimes and counts are from one run.)

**What `leaf1` sends.** `[Rx/Active/Tx]` reads `[0/0/3]` here. `leaf1` sends its routes for `vlan10` (Route Target `65500:10010`) and keeps nothing from the route reflectors. The Tx count depends on what `leaf1` has learned. In another run it was `[0/0/4]`, and `show network-instance default protocols bgp neighbor 10.255.0.1 advertised-routes evpn` listed four routes:

- a Type 2 for the anycast gateway (`00:00:5E:00:01:01`, `192.168.10.1`)
- a Type 2 for the IRB's own MAC
- a Type 2 for `h1`'s MAC
- the Type 3

`h1`'s route is there only while `leaf1` has `h1`'s MAC learned. That entry ages out 300 s after `h1` last sent a frame.

**Why `leaf1` keeps nothing.** The reflectors do send. `spine1` shows the same count in both directions (`[3/0/3]` or `[4/0/4]`), so `leaf2`'s routes, with Route Target `65500:10020`, reach `leaf1`. But no network instance on `leaf1` imports `65500:10020`. SR Linux drops such routes on arrival, unless `keep-all-routes` is set under `afi-safi evpn`. It is `false` here (`info detail network-instance default protocols bgp afi-safi evpn`). So `received-routes 0` is not a broken session.

In the next lab, `tenant-a` joins EVPN with Route Target `65500:50000` on both leaves. The count then becomes `[1/1/5]`: `leaf2`'s Type 5 route is imported.

```show
title: "The L3 VNI is built, but nothing travels on it yet"
text: Simulated, Task 1 on both leaves, then h1 pings h2 (tried in the lab after the task).
start:
  ports:
    leaf1:e1-3: {text: vlan10 · tenant-a, tone: info}
    leaf2:e1-3: {text: vlan20 · tenant-a, tone: info}
tables:
  "leaf1: tenant-a routes":
    columns: [prefix, type, via]
    rows:
      - [192.168.10.0/24, local, irb0.10]
      - [192.168.10.1/32, host, "-"]
simulate:
  - caption: leaf1 commits vxlan1.500, type routed, ingress VNI 50000, and binds it to tenant-a. A VNI 50000 packet arriving at leaf1 would now go straight to an IP lookup in tenant-a.
    ports: {leaf1:e1-1: {text: "VNI 50000 → route", tone: ok}}
  - caption: leaf2 does the same, with the same VNI. The number is a fabric-wide agreement; it is never negotiated.
    ports: {leaf2:e1-1: {text: "VNI 50000 → route", tone: ok}}
  - caption: h1 pings h2. tenant-a on leaf1 still has no route for 192.168.20.0/24, because no leaf advertises tenant prefixes yet (EVPN Type 5, next lab), so leaf1 answers net unreachable, as before.
    send:
      - {from: h1, to: leaf1, label: "echo · dst .20.20", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.10.10, Destination IP: 192.168.20.20}, tag: [Destination IP]}
      - {from: leaf1, to: h1, label: "net unreachable", color: "#c92a2a", at: 0.8, pdu: {proto: ICMP Dest Unreachable, Source IP: 192.168.10.1, Type/Code: 3/0 net unreachable}, tag: [Type/Code]}
```

The same moment read from `leaf1` and `h1` in a run of this lab, about 25 s after Task 1:

```show
title: L3 VNI built, no destinations yet, read on leaf1
text: show tunnel-interface on leaf1 and a ping from h1, after Task 1 on both leaves.
simplifies: The detail output is cut to type, VNI, source MAC and the destination counters.
scene: [{type: terminal, id: leaf1, host: "A:leaf1", prompt: "#", from: "dc-evpn-irb-symmetric-irb-l3vni after Task 1, leaf1"}, {type: terminal, id: h1, host: "root@h1", prompt: "#", from: "dc-evpn-irb-symmetric-irb-l3vni after Task 1, h1"}]
simulate:
  - caption: "Both tunnel interfaces now sit side by side: vxlan1.10 bridged with VNI 10010, vxlan1.500 routed with VNI 50000. Same source, leaf1's VTEP 10.255.0.11. But the summary counts 0 vxlan-destinations."
    run:
      leaf1:
        cmd: show tunnel-interface vxlan1 vxlan-interface brief
        out: |
          | Tunnel Interface | VxLAN Interface |  Type   | Ingress VNI | Egress source-ip |
          | vxlan1           | vxlan1.10       | bridged | 10010       | 10.255.0.11/32   |
          | vxlan1           | vxlan1.500      | routed  | 50000       | 10.255.0.11/32   |
          Summary
            1 tunnel-interfaces, 2 vxlan interfaces
            0 vxlan-destinations, 0 unicast, 0 es, 0 multicast, 0 ip
        hl: {"routed  | 50000": ok, "0 vxlan-destinations": warn}
  - caption: "The routed interface has what the bridged one lacks: an inner source MAC, leaf1's Router's MAC (RMAC), for the inner Ethernet header of routed packets. Its ip-destinations are 0: no remote VTEP has advertised a tenant-a prefix yet."
    run:
      leaf1:
        cmd: show tunnel-interface vxlan1 vxlan-interface 500 detail
        out: |
          Vxlan interface vxlan1.500
            Type         :  routed
            Ingress
              vni        : 50000
            Egress
              source-ip  : 10.255.0.11/32
              inner-ethernet-header:
                source-mac : 1A:B5:02:FF:00:00
              Number of ip-destinations         : 0
        hl: {"source-mac : 1A:B5:02:FF:00:00": info, "Number of ip-destinations         : 0": warn}
  - caption: "So h1's ping to h2 still dies at its gateway: leaf1's tenant-a has no route for 192.168.20.0/24, and it answers Destination Net Unreachable."
    run:
      h1:
        cmd: ping -c1 -W1 192.168.20.20
        out: |
          PING 192.168.20.20 (192.168.20.20) 56(84) bytes of data.
          From 192.168.10.1 icmp_seq=1 Destination Net Unreachable
          --- 192.168.20.20 ping statistics ---
          1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
        hl: {"Destination Net Unreachable": bad}
```

```bash on:h1
ping -c1 -W1 192.168.20.20
```

```text
From 192.168.10.1 icmp_seq=1 Destination Net Unreachable
```

**What if: a bridged interface in an IP-VRF.** Try to bind a `bridged` VXLAN interface to `tenant-a`. SR Linux refuses the commit, and `discard now` throws the attempt away. Before you run it, guess which rule the commit will hit first:

```on:leaf1
enter candidate
set / tunnel-interface vxlan1 vxlan-interface 501 type bridged
set / tunnel-interface vxlan1 vxlan-interface 501 ingress vni 50001
set / network-instance tenant-a vxlan-interface vxlan1.501
commit now
discard now
```

```text
At line 5: Error in /network-instance[name=tenant-a]:
    Too many elements of vxlan-interface, 2 present but requires at most 1
Error: Commit failed
```

That is the first rule the commit hit: an `ip-vrf` takes at most one VXLAN interface, and `tenant-a` already holds `vxlan1.500` from Task 1. To reach the type rule, we also removed `vxlan1.500` from `tenant-a` in the same candidate. (`delete / network-instance tenant-a vxlan-interface vxlan1.500` went before the three `set` lines.) Then the commit failed on the type:

```text
At line 6: Error in /tunnel-interface[name=vxlan1]/vxlan-interface[index=501]:
    Type mismatch with .network-instance{.name=="tenant-a"}
Error: Commit failed
```

Both checks run at commit time, before anything reaches the forwarding plane. A `bridged` interface needs a MAC table to deliver into, and an `ip-vrf` has none.

### What happened

Each leaf now has a routed VXLAN interface (`vxlan1.500`, L3 VNI `50000`) wired directly into `ip-vrf tenant-a`. Unlike `vxlan1.10`, a `routed` VXLAN interface has no bridge table or MAC-VRF. Every packet arriving with VNI `50000` goes straight to IP routing inside `tenant-a`. Nothing travels on it yet: no leaf advertises tenant prefixes until the next lab.

<details class="deeper"><summary>Going deeper: how SR Linux derives the Router's MAC</summary>

SR Linux derives the Router's MAC automatically from the chassis (system) MAC. It attaches it to EVPN routes in the Router's MAC Extended Community (RFC 9135 §8.1). You will see both leaves' RMACs in the inner Ethernet header in the next lab's VXLAN packet capture.

</details>

```quiz
question: "Why must vxlan1.500 be `type routed` to join ip-vrf tenant-a?"
choices:
  - text: "A routed VXLAN interface hands decapsulated packets to an IP lookup; a bridged one feeds a MAC table, which an ip-vrf doesn't have"
    correct: true
    why: "The tunnel's type must match what it connects to: bridged for a mac-vrf, routed for an ip-vrf."
  - text: "Because L3 VNIs must be above 50000"
    why: "The 50000+ range is only a numbering habit to avoid collisions; the type is what SR Linux checks."
  - text: "Because routed interfaces don't need a VNI"
    why: "vxlan1.500 has ingress VNI 50000; every VXLAN packet carries a VNI."
```

```quiz
question: "leaf1 routes h1's packet into L3 VNI 50000. What inner destination MAC does it use?"
choices:
  - text: "leaf2's Router's MAC"
    correct: true
    why: "leaf1 doesn't know h2's MAC (no vlan20 on leaf1), so it addresses the frame to the router at the far end, learned from the RMAC extended community."
  - text: "h2's MAC"
    why: "That is asymmetric IRB; in symmetric IRB leaf1 never learns h2's MAC."
  - text: "The anycast gateway MAC 00:00:5e:00:01:01"
    why: "Every leaf owns that MAC, so it can't single out leaf2."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-irb-symmetric-irb-l3vni
```

## Security lens

- If two tenants are accidentally assigned the same L3 VNI (`50000`), packets encapsulated for one tenant can be decapsulated and routed inside another tenant's IP-VRF (cross-tenant leakage).
- Notice it: `show tunnel-interface vxlan1 vxlan-interface brief` shows duplicate or mismatched `ingress vni` mappings across VRFs.
- Stop it: allocate L3 VNIs from a dedicated range (such as `50000+`) managed by automation, and never reuse an L2 VNI number as an L3 VNI.

## Further consideration

1. With 500 tenants and 2,000 VLANs across 100 leaves, how much MAC-VRF and ARP table state does symmetric IRB save compared to asymmetric IRB, and what extra work does it add at the egress leaf?
2. Why can't `leaf1` just put `h2`'s MAC address in the inner Ethernet header when encapsulating into L3 VNI `50000`?
3. A leaf's Router's MAC changes after a hardware swap. What must happen in BGP before the other leaves can route to it again?

## Reference

- Live output from this lab (SR Linux 25.10): EVPN `[Rx/Active/Tx]` on `leaf1` and `spine1`, the Route Targets of each leaf's routes, `keep-all-routes false` (Gitea #214)
- [RFC 9135 §4](https://www.rfc-editor.org/rfc/rfc9135#section-4): symmetric and asymmetric IRB
- [RFC 9135 §5](https://www.rfc-editor.org/rfc/rfc9135#section-5) and [§5.1](https://www.rfc-editor.org/rfc/rfc9135#section-5.1): symmetric IRB procedures; the advertising leaf's Type 2 routes with Label2 and the IP-VRF's Route Target
- [RFC 9135 §8.1](https://www.rfc-editor.org/rfc/rfc9135#section-8.1): the EVPN Router's MAC Extended Community
- [RFC 7348 §5](https://www.rfc-editor.org/rfc/rfc7348#section-5): VXLAN inner Ethernet frame encapsulation
- [Nokia SR Linux 25.10 EVPN IRB Configuration Guide](https://documentation.nokia.com/srlinux/): Routed `vxlan-interface` configuration
