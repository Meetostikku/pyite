# The tenant IP-VRF

## Before you start

- `dc-evpn-irb-anycast-gateways-frr`: distributed anycast gateways on `br10` and `br20`.

## Scenario

`br10` (`192.168.10.1/24`) on `leaf1` and `br20` (`192.168.20.1/24`) on `leaf2` now carry the shared anycast gateway Media Access Control (MAC) address. Both hosts can already ping their gateways. But Linux put both gateway subnets into the **main** routing table, the same table that holds the fabric underlay. In this lab you create Tenant A's private Internet Protocol Virtual Routing and Forwarding (IP-VRF) table and move both gateways into it.

| Node | IP-VRF (Linux VRF device) | Kernel table | Attached Integrated Routing and Bridging (IRB) interface | Host |
|------|--------|--------|--------------|------|
| `leaf1` | `tenant-a` | `1001` | `br10` (`192.168.10.1/24`) | `h1` (`192.168.10.10/24`) |
| `leaf2` | `tenant-a` | `1001` | `br20` (`192.168.20.1/24`) | `h2` (`192.168.20.20/24`) |

## Concepts for this lab

In lab 1 you turned each leaf's bridge into a distributed anycast gateway. Here you give its Layer 3 (L3) face a tenant **IP-VRF**. For the full Ethernet Virtual Private Network (EVPN) routing architecture, read `dc-reading-evpn-irb-border`.

### Isolating tenant routing from the underlay

**The problem.** Every leaf's main routing table belongs to the fabric underlay. It holds the `10.0.x.x` links and the `10.255.0.x` loopbacks. Each loopback is the address of a VXLAN Tunnel Endpoint (VTEP): a leaf's end of a Virtual Extensible LAN (VXLAN) tunnel. Leaving customer gateways there causes two problems:

- Tenant servers could reach the fabric's own infrastructure addresses.
- Two tenants couldn't reuse overlapping Request for Comments (RFC) 1918 subnets on the same leaf.

**The fix.** An **IP-VRF** (RFC 9135 §3) gives one tenant its own routing table on the leaf. Precisely, it is the tenant's own Routing Information Base (RIB), Forwarding Information Base (FIB) and Address Resolution Protocol (ARP) neighbor table.

For example, Tenant A and Tenant B can both use `192.168.10.0/24`, with gateway `192.168.10.1`, on `leaf1` at the same time. Each gets its own MAC-VRF bridge, its own gateway and its own IP-VRF. Their routes and packets never cross, unless an operator deliberately leaks routes or sends traffic through a firewall.

```show
title: Two tenants, one subnet, no collision
text: Simulated. Imagine leaf1 also served Tenant B with the same 192.168.10.0/24 in a second VRF; this lab builds Tenant A only.
tables:
  "leaf1: tenant-a routes (table 1001)":
    columns: [prefix, interface]
    rows:
      - [192.168.10.0/24, br10]
  "leaf1: tenant-b routes":
    columns: [prefix, interface]
    rows:
      - [192.168.10.0/24, "tenant-b's bridge"]
  "leaf1: main routes":
    columns: [prefix, interface]
    rows:
      - [10.255.0.12/32, "eth1, eth2"]
simulate:
  - caption: h1's packet arrives on br10, a member of VRF tenant-a, so leaf1 looks it up in tenant-a's table only.
    send: [{from: h1, to: leaf1, label: "dst 192.168.10.x", color: "#e8590c"}]
    ports: {leaf1:eth3: {text: tenant-a, tone: info}}
  - caption: A Tenant B server with the very same addresses would arrive on tenant-b's bridge and be looked up in tenant-b's table. The identical prefixes never meet.
  - caption: Neither tenant table holds the fabric's routes. With the catch-all you add in Task 1, a lookup for a VTEP loopback such as 10.255.0.12 ends in the tenant's own table.
    send: [{from: h1, to: leaf1, label: "dst 10.255.0.12", color: "#c92a2a", drop: "unreachable in tenant-a"}]
```

### How Linux builds a VRF

Linux has had VRFs since kernel 4.3. A VRF is built from three ordinary pieces:

1. A **VRF device**, here `tenant-a`, created with `ip link add tenant-a type vrf table 1001`. It is an interface like any other, and it names the routing table its members use.
2. A **routing table**, here number `1001`. Linux has many numbered tables; the main table is `254`.
3. **Enslaved interfaces.** `ip link set br10 master tenant-a` moves `br10` into the VRF. Its connected and local routes move from the main table to table `1001`. Its address stays.

How does the kernel know to use table `1001`? With the first VRF, it adds a policy rule: `1000: from all lookup [l3mdev-table]`. The rule sends two kinds of packet to the VRF's table:

- every packet that arrived on a VRF member
- every packet that a socket bound to the VRF sends

FRR's zebra reads the VRF device from the kernel. So `show vrf` and `show ip route vrf tenant-a` work without any FRR configuration.

```show
title: Enslaving br10 moves its routes, not its address
text: Simulated. ip link set br10 master tenant-a on leaf1.
tables:
  "main table (254)":
    columns: [prefix, via]
    rows:
      - [10.255.0.12/32, "eth1, eth2"]
      - [192.168.10.0/24, br10]
  "table 1001 (tenant-a)":
    columns: [prefix, via]
    rows: []
simulate:
  - caption: Before the move, the tenant's subnet sits in the main table beside the underlay.
  - caption: br10 is enslaved to the VRF device tenant-a. Its connected and local routes move to table 1001; 192.168.10.1 stays on br10.
    tables:
      "main table (254)": {del: [192.168.10.0/24]}
      "table 1001 (tenant-a)": {set: [[192.168.10.0/24, br10]]}
    ports: {leaf1:eth3: {text: "br10 · tenant-a", tone: info}}
  - caption: h1 pings 192.168.10.1. The packet arrives on br10, a VRF member, so rule 1000 (l3mdev) sends the lookup to table 1001, which finds the local address and replies.
    send:
      - {from: h1, to: leaf1, label: "echo · dst .10.1", color: "#e8590c"}
      - {from: leaf1, to: h1, label: "echo reply", color: "#c2255c", at: 0.8}
```

### The missing catch-all: why a VRF table needs an `unreachable` default

**The trap.** If the lookup in table `1001` finds *nothing*, the kernel doesn't stop. It carries on with the next rule, `32766: from all lookup main`. On these leaves, the main table is the underlay's. It routes to every VTEP loopback (`10.255.0.x`) through the spines, and to the management subnet `172.20.20.0/24` on `eth0`.

So a tenant packet addressed to `10.255.0.12` would be forwarded into the underlay, toward `leaf2`'s loopback, outside the tenant. That is a leak from the tenant into the fabric's own world: the very thing a VRF is meant to prevent.

The main table here has no default route. PYITE deletes the default that Docker gives every node's management port `eth0`. So a miss for an unknown tenant prefix such as `192.168.20.20` still fails, but in the main table, as "net unreachable". On a switch whose main table has a default route, that same miss would follow the default out of the box.

**The fix** is a last-resort route in each VRF table. The kernel's VRF documentation and every Linux network operating system recommend it:

```text
ip route add unreachable default metric 4278198272 vrf tenant-a
```

- `unreachable` makes the kernel drop the packet and send back an Internet Control Message Protocol (ICMP) "unreachable".
- The huge metric (`0xff002000` in hex) makes sure that any real default route learned later wins, from Border Gateway Protocol (BGP) for example.

FRR shows it as a kernel route, `K>* 0.0.0.0/0 [255/8192] unreachable`. The two numbers are the metric's top byte (`0xff`, 255) and the rest (`0x2000`, 8192).

```show
title: The fall-through leak, and the catch-all that stops it
text: Simulated. A tenant server on br10 sends to 10.255.0.12, leaf2's VTEP loopback, while table 1001 knows only 192.168.10.0/24. (h1 itself only routes 192.168.0.0/16 to its gateway.)
tables:
  "Lookup for 10.255.0.12":
    columns: [rule, table, result]
    rows: []
simulate:
  - caption: The packet arrives on br10, a member of tenant-a, so rule 1000 (l3mdev) sends the lookup to table 1001. Nothing matches 10.255.0.12.
    send: [{from: h1, to: leaf1, label: "dst 10.255.0.12", color: "#e8590c"}]
    tables: {"Lookup for 10.255.0.12": {set: [["1000 l3mdev", "1001", "no match"]]}}
  - caption: Without a catch-all, the kernel carries on to rule 32766, the main table, which routes 10.255.0.12 through the spines. The tenant's packet enters the underlay.
    tables: {"Lookup for 10.255.0.12": {set: [["32766 main", "254", "via 10.0.2.1 eth2!"]]}}
    send: [{from: leaf1, to: spine2, label: "dst 10.255.0.12", color: "#c92a2a"}]
    ports: {leaf1:eth3: {text: leak!, tone: bad}}
  - caption: With unreachable default metric 4278198272 in table 1001, the lookup ends there. leaf1 drops the packet and sends ICMP unreachable back to the sender. The main table is never consulted.
    tables: {"Lookup for 10.255.0.12": {del: ["32766 main"], set: [["1000 l3mdev", "1001", "unreachable default"]]}}
    ports: {leaf1:eth3: {text: tenant-a, tone: ok}}
    send: [{from: leaf1, to: h1, label: "ICMP unreachable", color: "#c92a2a"}]
```

### Tracing a packet

**A ping to the gateway.** Here is what happens when `h1` (`192.168.10.10`) pings `192.168.10.1`:

1. `h1` ARPs for the gateway. `br10` answers with `00:00:5e:00:01:01`, from the VRF's neighbor table.
2. The Echo Request arrives on `br10`, a member of `tenant-a`. So the kernel looks it up in table `1001`.
3. Table `1001` holds the local route `192.168.10.1`, so `leaf1` replies.

**A ping to `h2`.** Now `h1` pings `h2` (`192.168.20.20`). Table `1001` holds only `192.168.10.0/24` and the catch-all. So the catch-all matches, and `leaf1` returns ICMP `Destination Host Unreachable`. The packet never touches the underlay or the main table.

### Reading the output in this lab

`ip -d link show br10` now contains `vrf_slave table 1001`: `br10` is a member of the VRF that uses table `1001`.

`show ip route vrf tenant-a` on `leaf1`:

| Code | Route | Meaning |
|---|---|---|
| `K>*` | `0.0.0.0/0 [255/8192] unreachable` | The kernel catch-all (FRR splits its metric into 255 and 8192) |
| `C>*` | `192.168.10.0/24 ... br10` | Connected subnet behind the gateway |
| `L>*` | `192.168.10.1/32 ... br10` | The leaf's own gateway address |

`>` means selected, `*` means installed in the kernel's table (the FIB).

<details class="deeper"><summary>Going deeper: how the VRF lookup really works, and how routes cross between VRFs</summary>

On Linux the separation is done by **policy routing**. Every lookup walks the rule list (`ip rule show`). The `l3mdev` rule at priority 1000 sends packets that arrived on a VRF member, or that come from a socket bound to the VRF, to that VRF's table. The kernel's `local` table normally sits at priority 0, before it.

Applications are VRF-unaware by default. A plain `ping 192.168.10.10` on `leaf1` uses the main table and fails. `ip vrf exec tenant-a ping 192.168.10.10`, or `ping -I tenant-a`, binds the socket to the VRF, so the lookup happens there. FRR's daemons are VRF-aware and keep one routing table per VRF in `zebra`.

**Crossing between VRFs on purpose.** Sometimes tenants must share something, a Domain Name System (DNS) server or a backup network. There are two clean ways. *Route leaking* imports selected routes from one VRF's table into another, usually with Route Targets: tenant B imports the RT that the shared-services VRF exports, and nothing else. Or the traffic leaves the fabric through the border leaf to a firewall, which routes between the tenants and applies policy. Leaking is faster; the firewall keeps an audit trail. Both are deliberate, which is the point of a VRF.

**What the IP-VRF still lacks after this lab.** It has local routes only. To route to `192.168.20.0/24` on `leaf2`, it needs three things, built in the next two labs:

- an L3 VXLAN Network Identifier (VNI) to carry routed packets between leaves
- a Router's MAC to address them to
- EVPN Type 5 routes to learn the remote prefixes

</details>

## Why tenant routing stays out of the underlay table

Moving `br10` into VRF `tenant-a` keeps the main table for the fabric alone:

```mermaid
flowchart LR
  H1["h1<br/>192.168.10.10"] --- M1["br10 = MAC-VRF vlan10<br/>L2 VNI 10010"]
  M1 --- IRB["br10 gateway<br/>192.168.10.1<br/>anycast MAC"]
  IRB --- VRF["VRF tenant-a<br/>table 1001"]
```

First see the problem. The gateway route sits in the main table on `leaf1`:

```bash on:leaf1
ip route | grep 192.168
```

```text
192.168.10.0/24 dev br10 proto kernel scope link src 192.168.10.1
```

**Predict.** After the task, the catch-all refuses `h1`'s ping to `h2` (`192.168.20.20`) with an ICMP error. Which source address will the error carry? How much of `h1`'s original packet will be inside it?

**Task 1.** On `leaf1`, create VRF `tenant-a` (table `1001`), move `br10` into it, and give the VRF table its `unreachable` default. Do the same on `leaf2` with `br20`.

```bash on:leaf1
ip link add tenant-a type vrf table 1001
ip link set tenant-a up
ip link set br10 master tenant-a
ip route replace unreachable default metric 4278198272 vrf tenant-a
```

```bash on:leaf2
ip link add tenant-a type vrf table 1001
ip link set tenant-a up
ip link set br20 master tenant-a
ip route replace unreachable default metric 4278198272 vrf tenant-a
```

Look at the VRF on `leaf1` from both sides, the kernel and FRR:

```bash on:leaf1
ip -d link show br10 | grep -o "vrf_slave table [0-9]*"
ip route show vrf tenant-a
ip route get 192.168.20.20 vrf tenant-a
```

```text
vrf_slave table 1001
unreachable default metric 4278198272
192.168.10.0/24 dev br10 proto kernel scope link src 192.168.10.1
RTNETLINK answers: Host is unreachable
```

```on:leaf1
show vrf
show ip route vrf tenant-a
```

```vendors
eos:
  cmd: show ip route vrf tenant-a
  doc: https://www.arista.com/en/um-eos/eos-ethernet-vpn-evpn
```

```text
vrf tenant-a id 10 table 1001

IPv4 unicast VRF tenant-a:
K>* 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:00:05
C>* 192.168.10.0/24 is directly connected, br10, weight 1, 00:00:43
L>* 192.168.10.1/32 is directly connected, br10, weight 1, 00:00:43
```

Test from `h1`: the gateway still answers, and `h2` is now refused cleanly:

```bash on:h1
ping -c 2 -W 1 192.168.10.1
ping -c 2 -W 1 192.168.20.20
```

```text
2 packets transmitted, 2 received, 0% packet loss
From 192.168.10.1 icmp_seq=1 Destination Host Unreachable
From 192.168.10.1 icmp_seq=2 Destination Host Unreachable
```

Step through what crossed the `h1`–`leaf1` link, then watch it live while you run the pings again.

```show
title: "h1 meets its gateway, then asks for a subnet tenant-a doesn't know"
text: Simulated, after Task 1. Values from a capture on h1's eth1; h1's MAC differs per run.
simulate:
  - caption: h1 broadcasts an ARP request for its gateway 192.168.10.1 on vlan10 (br10).
    send:
      - {from: h1, to: leaf1, label: ARP who-has .10.1, color: "#e8590c", pdu: {proto: ARP request, Destination MAC: "ff:ff:ff:ff:ff:ff", Sender IP: 192.168.10.10, Target IP: 192.168.10.1}, tag: [Target IP]}
  - caption: br10 answers from VRF tenant-a's neighbor table with the anycast gateway MAC.
    send:
      - {from: leaf1, to: h1, label: ARP reply · gw MAC, color: "#c2255c", pdu: {proto: ARP reply, Sender IP: 192.168.10.1, Sender MAC: "00:00:5e:00:01:01"}, new: [Sender MAC], tag: [Sender MAC]}
  - caption: The echo request arrives on br10, a VRF member, so rule 1000 sends the lookup to table 1001, which finds the local address 192.168.10.1 and replies.
    send:
      - {from: h1, to: leaf1, label: "echo · dst .10.1", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.10.10, Destination IP: 192.168.10.1, lookup: table 1001}, tag: [lookup]}
      - {from: leaf1, to: h1, label: "echo reply", color: "#c2255c", at: 0.8}
  - caption: "h1 pings h2. Table 1001's only match for 192.168.20.20 is the catch-all, so leaf1 answers Destination Unreachable, code 1 (host unreachable), from 192.168.10.1, with h1's whole request inside."
    send:
      - {from: h1, to: leaf1, label: "echo · dst .20.20", color: "#e8590c", pdu: {proto: ICMP Echo Request, Source IP: 192.168.10.10, Destination IP: 192.168.20.20, lookup: table 1001}, tag: [Destination IP]}
      - {from: leaf1, to: h1, label: "host unreachable", color: "#c92a2a", at: 0.8, pdu: {proto: ICMP Dest Unreachable, Source IP: 192.168.10.1, Destination IP: 192.168.10.10, Type/Code: 3/1 host unreachable, Inside: "echo .10.10 → .20.20"}, new: [Type/Code], tag: [Type/Code]}
```

```show
title: Watch h1's ARP and pings on the leaf1–h1 link
text: Live. Run the h1 ping commands above while the card is active.
live:
  link: leaf1:eth3
  filter: icmp or arp
```

The error, captured on `h1`:

```bash on:h1
(timeout 3 tcpdump -lnni eth1 -v icmp &) ; sleep 1
ping -c1 -W1 192.168.20.20 ; sleep 2
```

```text
IP (tos 0x0, ttl 64, id 31943, offset 0, flags [DF], proto ICMP (1), length 84)
    192.168.10.10 > 192.168.20.20: ICMP echo request, id 2297, seq 1, length 64
IP (tos 0xc0, ttl 64, id 4124, offset 0, flags [none], proto ICMP (1), length 112)
    192.168.10.1 > 192.168.10.10: ICMP host 192.168.20.20 unreachable, length 92
	IP (tos 0x0, ttl 64, id 31943, offset 0, flags [DF], proto ICMP (1), length 84)
    192.168.10.10 > 192.168.20.20: ICMP echo request, id 2297, seq 1, length 64
```

- **The source is `192.168.10.1`.** A router sends an ICMP error from an address of the interface it leaves by (RFC 1812 §4.3.2.4). Here that is `br10`.
- **The whole request is inside**, with the same `id 31943`. RFC 1812 §4.3.2.3 asks a router to return as much of the original as fits in 576 bytes. The 84-byte request fits (20 + 8 + 84 = 112).
- **The code is "host unreachable" (1).** RFC 1812 §5.2.7.1 reserves code 1 for a host on a directly connected network that doesn't answer ARP. Code 0 (net unreachable) means "no route", which is the better match here. Linux's `unreachable` route answers with code 1 anyway. SR Linux, in this lab's twin, answers code 0. Both tell `h1` the same thing: give up now.

**Try the leak (optional).** On `leaf1`, delete the catch-all and ask the tenant table about three addresses:

```bash on:leaf1
ip route del unreachable default metric 4278198272 vrf tenant-a
ip route get 192.168.20.20 vrf tenant-a
ip route get 10.255.0.12 vrf tenant-a
ip route get 172.20.20.1 vrf tenant-a
```

```text
RTNETLINK answers: Network unreachable
10.255.0.12 via 10.0.2.1 dev eth2 src 192.168.10.1 uid 0
    cache
172.20.20.1 dev eth0 src 192.168.10.1 uid 0
    cache
```

Read the three answers:

- `192.168.20.20` still fails, but now in the main table. `h1`'s ping turns into `Destination Net Unreachable` instead of `Destination Host Unreachable`, because a different rule answered.
- `10.255.0.12` is a leak. From inside `tenant-a`, `leaf1` would forward to a fabric loopback through the spines: `eth2` toward `10.0.2.1`. (The spine can differ; both are equal-cost.)
- `172.20.20.1` is a leak too, into the management subnet on `eth0`.

Put the catch-all back before you go on:

```bash on:leaf1
ip route replace unreachable default metric 4278198272 vrf tenant-a
```

### What happened

`ip link set br10 master tenant-a` moved the gateway's connected and local routes from the main table to table `1001`. Its address stayed. The gateway still works, because `h1`'s packets arrive on `br10`, a VRF member, so the kernel looks them up in the tenant table. The catch-all turns every miss into an ICMP unreachable at the tenant's own gateway, instead of a lookup in the main table. Still, `leaf1`'s tenant table knows nothing about `192.168.20.0/24` on `leaf2`. That takes an L3 VNI and EVPN, the next two labs.

```quiz
question: "br10 is in VRF tenant-a but table 1001 has no catch-all. A tenant server sends a packet to 10.255.0.12, leaf2's VTEP loopback. What does leaf1 do?"
choices:
  - text: "Routes it into the underlay through a spine, using the main table's route"
    correct: true
    why: "A miss in the VRF table falls through to the next rule, the main table, which knows every VTEP loopback."
  - text: "Sends ICMP unreachable back to the server"
    why: "That needs the `unreachable` default in table 1001; without it the kernel keeps looking in the main table."
  - text: "Drops it silently, because VRFs never share routes"
    why: "The VRF table doesn't share routes, but the policy rules after it still apply: the lookup continues in main."
```

```quiz
question: "Why does the catch-all use the huge metric 4278198272?"
choices:
  - text: "So any real default route learned later, from BGP say, is preferred over it"
    correct: true
    why: "A lower metric wins; the catch-all must only apply when nothing else matches."
  - text: "Because the kernel rejects unreachable routes with a small metric"
    why: "Any metric is accepted; the large one keeps it last in line."
  - text: "So FRR doesn't see the route"
    why: "FRR does see it, as a kernel route `K>* 0.0.0.0/0 ... unreachable`."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check dc-evpn-irb-tenant-ip-vrf-frr
```

## Security lens

- A tenant gateway left in the main table, or a VRF table without a catch-all, lets tenant packets reach the underlay and the management network (here, the `10.255.0.x` loopbacks through the spines and `172.20.20.0/24` on `eth0`).
- Notice it: `ip route | grep 192.168` shows a tenant subnet in the main table, or `ip route get <unknown address> vrf tenant-a` answers with a next hop instead of `unreachable`.
- Stop it: build every tenant gateway inside its VRF, give every VRF table an `unreachable default metric 4278198272`, and check both with automation.

## Further consideration

1. Two tenants, Tenant A and Tenant B, both want to use `192.168.10.0/24` on the same leaf. What three Linux objects keep their routing tables and packets completely separate?
2. The catch-all uses metric `4278198272`. What would go wrong in the border-leaf labs, where a default route arrives from BGP, if it used metric `0` instead?
3. Tenant A needs a shared Domain Name System (DNS) server in another VRF. Would you leak routes between the VRFs or send the traffic through a firewall, and what would decide it?

## Reference

- [RFC 9135 §3](https://www.rfc-editor.org/rfc/rfc9135#section-3): IP-VRF architecture for EVPN IRB
- [Linux kernel documentation: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html): VRF devices, the l3mdev rule at preference 1000, and the unreachable default ("Setup")
- [RFC 1812 §4.3.2.3–4.3.2.4](https://www.rfc-editor.org/rfc/rfc1812#section-4.3.2.3): what an ICMP error from a router carries, and its source address
- [FRR 10.4 user guide: zebra VRF support](https://docs.frrouting.org/en/latest/zebra.html): how FRR reads Linux VRFs
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918): Address Allocation for Private Internets
