- Linux kernel documentation, [*Virtual Routing and Forwarding (VRF)*](https://docs.kernel.org/networking/vrf.html): the multi-tenancy use case, a route table per VRF device, layer 3 only (Part 5)
# The Azure way: a hub VNet, an appliance and Route Server

## Introduction

**What the Azure way is.** The earlier labs of this series built a hub on Amazon Web Services (AWS), where
the transit gateway is a router you rent (`cloud-transit-primer` tells the hub's story). On Microsoft Azure
the hub in Microsoft's hub-spoke reference architecture is one you build: an ordinary virtual network (VNet) in the middle, a network virtual
appliance (NVA) in it, a virtual machine (VM) that forwards traffic, and every spoke VNet peered with the
hub. Azure peering is not transitive, so the spokes reach each other only if something in the hub carries
their traffic, and the routes in each spoke have to send it there.

**Why a hub at all, and what it costs.** Microsoft's hub-spoke reference gives the reasons: the number of
peerings per VNet is limited, so many spokes that all need each other may not have enough, and the hub is
the one place for shared services, egress control and the cross-premises gateway. It is also plain about the
price: spoke-to-spoke traffic through an NVA "adds a hop", where direct peering between the two spokes
doesn't (Azure Architecture Center, *Hub-spoke network topology in Azure*). What the hop buys is one
place that all spoke-to-spoke traffic passes, where the NVA can control it.

**Where this lab fits.** This is the third lab of the series `cloud-transit-hub`, after
`cloud-transit-hub-segmentation`, and the first on the Azure side. You send traffic to the NVA first with
typed routes, then with Border Gateway Protocol (BGP) through a stand-in for Azure Route Server. Next,
`cloud-transit-hub-nva-ecmp` puts a second NVA beside the first.

## Before you start

- `cloud-transit-primer`, Part 3: the hub VNet, the NVA and Route Server, in pictures.
- `platform-cloud-vpc-no-layer2` and `platform-cloud-vpc-route-tables`: a cloud network built from a Linux router, one port per VM, and route tables.
- `platform-cloud-connect-transit`: Virtual Routing and Forwarding (VRF) tables and route leaking between them.
- External BGP: neighbors in different autonomous systems, and the AS path a route carries.

## Scenario

Pellmoor Freight runs part of its estate on Microsoft Azure too, and the Azure team wants the same hub-and-spoke shape the transit gateway gave the Amazon Web Services (AWS) side. On Azure there is no hub router to rent: the hub is an ordinary virtual network (VNet) holding a network virtual appliance (NVA), a virtual machine (VM) that forwards traffic, and each spoke VNet peers with it. `vnet-spoke1` is peered already; `vnet-spoke2` is new. Your job: peer it, make the two spokes reach each other through the NVA, first with typed routes, then with Border Gateway Protocol (BGP) through Azure Route Server.

In Azure you would make each change below through Azure's application programming interface (API), from the portal or the command line. **This lab's Azure side is built by hand in FRR and Linux: no mock answers Azure's API here.** moto, the mock on `api`, answers for AWS only. The AWS hub of the earlier labs did this job with transit gateway route tables; Azure does it with user-defined routes (UDRs) and an appliance. The Azure nodes don't touch the AWS ones.

| Node | Stands for | Address | Autonomous system (AS) |
|---|---|---|---|
| `az-sdn` | Azure's software-defined network: one Virtual Routing and Forwarding (VRF) table per VNet, the subnets' default gateway `.1`, and the network interfaces' source and destination checks | `.1` in every subnet | 65515 inside |
| `az-nva` | the NVA, FRR on Linux, in `vnet-hub` (`10.30.0.0/16`), subnet `snet-nva` | `10.30.1.4` | 65020 |
| `az-rs` | Route Server (stand-in), in `vnet-hub`'s `RouteServerSubnet` | `10.30.2.4` | 65515 |
| `az-vm1` | a VM in `vnet-spoke1` (`10.31.0.0/16`) | `10.31.1.4` | |
| `az-vm2` | a VM in `vnet-spoke2` (`10.32.0.0/16`) | `10.32.1.4` | |

Every VM serves a one-line page on port 80 ("hello from az-vm2"). Azure reserves the first four addresses of every subnet, and `.1` is the default gateway, so the first VM in a subnet gets `.4`.

## Concepts for this lab

**Effective routes.** Azure gives every subnet a route table it builds itself: *system routes* for the VNet's own range (next hop type *Virtual network*), one per peered VNet's range (*Virtual network peering*), `0.0.0.0/0` to *Internet*, and `10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16` and `100.64.0.0/10` with next hop *None*, which drops.

You add *user-defined routes* in a route table you associate with the subnet, zero or one table per subnet. Azure combines them and picks by longest prefix; for the same prefix, a UDR beats a BGP route, which beats a system route (Microsoft Learn, *Virtual network traffic routing*). Microsoft's troubleshooting steps read the combined list as a network interface's *effective routes*.

**How this lab builds it.** `az-sdn` plays the network under the VMs, which this lab also calls *the fabric*. It has one VRF per VNet, and the VRF's table is the subnet's effective routes. You read it with `ip route show vrf <VNet>`, and the `proto` field says where a route came from:

| In `ip route show vrf …` | Azure's source and next hop type |
|---|---|
| a route with no `proto` (or `proto kernel` for the subnet itself) | Default (system route): Virtual network, Virtual network peering |
| `blackhole 10.0.0.0/8` | Default: next hop None. The lab writes only this one of Azure's four None routes: every address on the lab's Azure side is in `10.0.0.0/8` |
| `proto 196` | User (a UDR), next hop type Virtual appliance. 196 is FRR's route protocol number for its static routes; `ip` prints the number because this node has no name for it. It isn't an error. |
| `proto bgp` | a route Route Server programmed |
| `unreachable default` | where Azure has `0.0.0.0/0` Internet: the lab has no Internet |

A peering route reaches into another VRF's port: VRF route leaking, as in `platform-cloud-connect-transit`. Azure writes one peering route per VNet range; here each subnet is its own port, so the lab writes one per subnet.

**The source and destination check.** Azure drops what a network interface sends (an Internet Protocol, IP, packet) from an address that isn't its own, and what is sent to it for an address that isn't its own, unless **Enable IP forwarding** is on for that interface. `az-sdn` does this with nftables, the way `platform-cloud-vpc-no-layer2` does AWS's source/destination check: a set `nic_addrs` of each port's one address, and a set `ip_forwarding`, empty at the start.

**Why Route Server, and where the idea comes from.** Typed routes have to be edited by hand whenever a range
changes. Microsoft's overview lists the fix as Route Server's first benefit, no manual route table updates
when VNet addresses change or NVAs announce new routes, and says Route Server "acts as a BGP route reflector
within your virtual network" ([Microsoft Learn, *What is Azure Route Server?*](https://learn.microsoft.com/en-us/azure/route-server/overview)).

Route reflection is an Internet Engineering Task Force (IETF) standard, Request for Comments (RFC) 4456, which starts from the problem that a full mesh of internal BGP sessions,
n(n−1)/2 of them, "clearly does not scale" ([RFC 4456 §1](https://www.rfc-editor.org/rfc/rfc4456.html#section-1)). Route Server's
AS number, 65515, sits in the 16-bit range reserved for private use, 64512 to 65534
([RFC 6996 §5](https://www.rfc-editor.org/rfc/rfc6996.html#section-5)).

## Part 1 — Peering is not transitive

**Why.** Peering joins two VNets, and only those two. Microsoft's hub-spoke reference architecture calls peerings "nontransitive", and the Virtual Network frequently asked questions (FAQ) page says "Transitive peering is not supported". Peering both spokes with the hub gives each spoke the hub, not the other spoke.

```bash on:az-sdn
ip route show vrf vnet-spoke1
```

```text
unreachable default metric 4278198272
blackhole 10.0.0.0/8
10.30.1.0/24 dev eth3 scope link
10.30.2.0/24 dev eth4 scope link
10.31.1.0/24 dev eth1 proto kernel scope link src 10.31.1.1
```

`vnet-spoke1` knows itself and the hub (its peering). `10.32.1.4` falls to `10.0.0.0/8`, next hop None.

```show
title: "Two peerings, and still no way from spoke 1 to spoke 2"
text: "Step through peering vnet-spoke2 with the hub, and what it does and doesn't give."
simplifies: "The fabric is one node, as az-sdn is; the peerings are drawn as links from each VNet's VM to it. ARP and the replies are left out."
stage:
  nodes:
    vm1: {at: [60, 200], kind: host, label: "az-vm1 · spoke1"}
    sdn: {at: [450, 200], kind: cloud, label: "az-sdn · fabric"}
    nva: {at: [450, 40], kind: router, label: "az-nva · hub"}
    vm2: {at: [840, 200], kind: host, label: "az-vm2 · spoke2"}
  links: [vm1-sdn, sdn-vm2, sdn-nva]
tables:
  "vnet-spoke2's routes":
    columns: [prefix, "next hop type"]
    rows: [["10.32.0.0/16", "Virtual network"], ["10.0.0.0/8", "None"]]
simulate:
  - caption: "Before Task 1, vnet-spoke2 is peered with no one. az-vm2's ping to the NVA matches 10.0.0.0/8, next hop None, and the fabric drops it."
    send: [{from: vm2, to: sdn, label: "to 10.30.1.4", color: "#e8590c", drop: "None"}]
  - caption: "Task 1 peers vnet-spoke2 with vnet-hub. Both sides get a route for the other: spoke2 learns the hub, the hub learns spoke2."
    tables: {"vnet-spoke2's routes": {set: [["10.30.0.0/16", "Virtual network peering"]]}}
  - caption: "az-vm2 now reaches the NVA in the hub, and the NVA answers."
    send:
      - {path: [vm2, sdn, nva], label: ping, color: "#e8590c"}
      - {path: [nva, sdn, vm2], label: reply, color: "#c2255c", at: 1.4}
  - caption: "az-vm1 tries az-vm2. vnet-spoke1 is peered with the hub only: 10.32.1.4 still matches 10.0.0.0/8, None. Peering carries nobody's traffic onward."
    send: [{from: vm1, to: sdn, label: "to 10.32.1.4", color: "#e8590c", drop: "None"}]
```

**Predict.** After Task 1 both spokes are peered with the hub. Which of these answer: `az-vm2` to the NVA, `az-vm2` to `az-vm1`?

**Task 1.** Peer `vnet-spoke2` with `vnet-hub`. Each side of a peering gets the other's ranges, so the fabric needs routes in two tables: the hub's subnets in `vnet-spoke2`'s table (32), and spoke 2's subnet in `vnet-hub`'s (30). In Azure this is one peering, created from both sides.

```bash on:az-sdn
ip route replace 10.30.1.0/24 dev eth3 table 32
ip route replace 10.30.2.0/24 dev eth4 table 32
ip route replace 10.32.1.0/24 dev eth2 table 30
```

`dev eth3` in table 32 is the leak: the route lives in `vnet-spoke2`'s VRF but points at a port of `vnet-hub`'s. Now test from `az-vm2` (your times differ):

```bash on:az-vm2
ping -c 2 -W 1 10.30.1.4 | tail -2
ping -c 2 -W 1 10.31.1.4 | tail -2
```

```text
2 packets transmitted, 2 received, 0% packet loss, time 1003ms
rtt min/avg/max/mdev = 0.096/0.106/0.116/0.010 ms
2 packets transmitted, 0 received, 100% packet loss, time 1021ms
```

### What happened

The Predict: the NVA answers, `az-vm1` doesn't. `vnet-spoke2`'s table has the hub's subnets and nothing for `10.31.0.0/16`, and `vnet-spoke1`'s has nothing for `10.32.0.0/16`: both fall to `10.0.0.0/8`, next hop None. A `blackhole` route drops without an Internet Control Message Protocol (ICMP) error, so the ping just times out.

Microsoft's answer for many spokes is to route through the hub: "use user-defined routes (UDRs) to force spoke traffic to be sent to Azure Firewall or another NVA that acts as a router at the hub".

```quiz
question: "A third spoke, vnet-spoke3, is peered with vnet-spoke1 directly, and vnet-spoke1 with the hub. Can a VM in vnet-spoke3 reach the NVA in the hub over the peerings alone?"
choices:
  - text: "No: vnet-spoke3's table gets vnet-spoke1's range only, because peering isn't transitive"
    correct: true
    why: "Each peering adds the two VNets' ranges to each other's tables, nothing beyond them."
  - text: "Yes, because vnet-spoke1 forwards between its peerings"
    why: "A VNet has no router of its own that forwards between peerings; only an NVA forwards."
  - text: "Yes, once vnet-spoke1's peerings allow forwarded traffic"
    why: "That setting lets forwarded traffic in; it doesn't add routes to a third VNet."
```

## Part 2 — Through the appliance: UDRs and IP forwarding

**Why.** Something in the hub has to forward, and the spokes have to send to it. That is two separate jobs: a route on each spoke's subnet with next hop type **Virtual appliance** and the NVA's private address, and an NVA allowed to forward.

**How.** Microsoft Learn: "Any network interface attached to a virtual machine that forwards network traffic to an address other than its own must have the Azure **Enable IP forwarding** option enabled", which "disables the check of the source and destination". Separately, "You might need to enable IP forwarding within the virtual machine's operating system". Two switches, one in Azure, one in the VM. A Linux VM starts with forwarding off, and so does `az-nva`.

```show
title: "A UDR sends the packet to the NVA; two switches let it through"
text: "Step through Task 2 in the order you do it, and watch where the packet stops."
simplifies: "One direction is drawn until the end; az-vm2's reply takes the mirror route (vnet-spoke2's UDR). The fabric is one node, and the NVA's single interface is drawn as one link."
stage:
  nodes:
    vm1: {at: [60, 220], kind: host, label: "az-vm1 · spoke1"}
    sdn: {at: [450, 220], kind: cloud, label: "az-sdn · fabric"}
    nva: {at: [450, 40], kind: router, label: "az-nva 10.30.1.4"}
    vm2: {at: [840, 220], kind: host, label: "az-vm2 · spoke2"}
  links: [vm1-sdn, sdn-vm2, sdn-nva]
start:
  ports:
    sdn:nva: {text: "IP fwd off", tone: warn}
    nva:sdn: {text: "OS fwd off", tone: warn}
tables:
  "vnet-spoke1: 10.32.1.4":
    columns: [prefix, "next hop type", "next hop"]
    rows: [["10.0.0.0/8", "None", "-"]]
simulate:
  - caption: "The UDR in vnet-spoke1's table: 10.32.0.0/16, Virtual appliance, 10.30.1.4. It is longer than 10.0.0.0/8, so it wins."
    tables: {"vnet-spoke1: 10.32.1.4": {set: [["10.32.0.0/16", "Virtual appliance", "10.30.1.4"]]}}
  - caption: "az-vm1's packet now leaves for the NVA, still addressed to 10.32.1.4. The NVA's interface doesn't own that address: the destination check drops it."
    send: [{path: [vm1, sdn, nva], label: "dst 10.32.1.4", color: "#e8590c", drop: "destination check"}]
  - caption: "Enable IP forwarding on the NVA's interface. The fabric delivers the packet; the NVA's Linux has forwarding off and drops it."
    ports: {sdn:nva: {text: "IP fwd on", tone: ok}}
    send: [{path: [vm1, sdn, nva], label: "dst 10.32.1.4", color: "#e8590c", drop: "OS: no forwarding"}]
  - caption: "Forwarding on in the NVA's operating system. It routes the packet back to its gateway, .1; the fabric accepts its source 10.31.1.4 (the source check is off too) and delivers it to az-vm2."
    ports: {nva:sdn: {text: "OS fwd on", tone: ok}}
    send: [{path: [vm1, sdn, nva, sdn, vm2], label: "src 10.31.1.4", color: "#e8590c"}]
  - caption: "az-vm2's reply takes vnet-spoke2's UDR for 10.31.0.0/16 to the same NVA. Both directions pass the appliance."
    send: [{path: [vm2, sdn, nva, sdn, vm1], label: reply, color: "#c2255c"}]
```

**Predict.** You add the two UDRs first and test before touching anything else. Does the ping get through? If not, which counter in `nft list table inet azsdn` moves?

**Task 2.** On `az-sdn`, give each spoke's table a UDR to the other spoke, next hop the NVA. The UDRs are FRR static routes in the spoke's VRF, with the next hop looked up in `vnet-hub`:

```on:az-sdn
configure terminal
vrf vnet-spoke1
 ip route 10.32.0.0/16 10.30.1.4 nexthop-vrf vnet-hub
exit-vrf
vrf vnet-spoke2
 ip route 10.31.0.0/16 10.30.1.4 nexthop-vrf vnet-hub
exit-vrf
end
```

In Azure the same UDR is one command per route (Microsoft Learn shows the form, with a different prefix):

```text
az network route-table route create --resource-group <rg> --route-table-name rt-spoke1 \
    --name to-spoke2 --address-prefix 10.32.0.0/16 \
    --next-hop-type VirtualAppliance --next-hop-ip-address 10.30.1.4
```

Test, and read the checks' counters:

```bash on:az-vm1
ping -c 2 -W 1 10.32.1.4 | tail -2
```

```bash on:az-sdn
nft list table inet azsdn | grep counter
```

```text
		iifname @nics iifname != @ip_forwarding iifname . ip saddr != @nic_addrs counter packets 0 bytes 0 drop comment "source check"
		oifname @nics oifname != @ip_forwarding oifname . ip daddr != @nic_addrs counter packets 2 bytes 168 drop comment "destination check"
```

Now the two switches: **Enable IP forwarding** on the NVA's interface (its port on the fabric is `eth3`), then forwarding inside the NVA's Linux:

```bash on:az-sdn
nft add element inet azsdn ip_forwarding '{ "eth3" }'
```

```bash on:az-nva
sysctl -w net.ipv4.ip_forward=1
```

```bash on:az-vm1
curl -s http://10.32.1.4/
traceroute -n -q1 -w1 10.32.1.4
```

```text
hello from az-vm2
traceroute to 10.32.1.4 (10.32.1.4), 30 hops max, 60 byte packets
 1  10.31.1.1  0.091 ms
 2  10.30.1.4  0.054 ms
 3  10.30.1.1  0.046 ms
 4  10.32.1.4  0.062 ms
```

```show
title: "Through the NVA, live"
text: "Live, after Task 2: press Live, then run the test \"az-vm1 traces to az-vm2\". On the link between the fabric and the NVA you see the NVA's ICMP time exceeded message for the probe whose TTL ran out there: proof that the NVA is a hop on the path, with its own address 10.30.1.4."
live:
  link: az-sdn:eth3
  filter: ICMP
  label: ICMP
  color: "#1c7ed6"
  after: 2
```

### What happened

The Predict: no, and the destination check counted the drops, because the packet reached the fabric's port toward the NVA still addressed to `az-vm2`. Hop 2 is the NVA (your times differ); hops 1 and 3 are `az-sdn`, which is a router here and so shows up in a traceroute (this lab's simplification).

The NVA sends everything back out of its one interface to its gateway: Microsoft's advice is to put the appliance in a different subnet from the workloads that route through it, or a UDR can loop traffic that never leaves the subnet. On AWS the same pair exists: a route to the appliance, and the source/destination check, which each Amazon Elastic Compute Cloud (EC2) instance "performs … by default" and which a network address translation (NAT) instance must have stopped.

```quiz
question: "The UDRs are in place and IP forwarding is enabled on the NVA's Azure interface, but not in its Linux. Where is az-vm1's packet dropped?"
choices:
  - text: "On the NVA: the fabric delivers it, and the NVA's kernel won't forward a packet addressed to someone else"
    correct: true
    why: "The Azure setting lifts the fabric's check; forwarding inside the VM is the operating system's own switch."
  - text: "On the fabric, by the destination check"
    why: "That check is off for an interface with Enable IP forwarding."
  - text: "Nowhere: the Azure setting turns on forwarding in the VM too"
    why: "Microsoft Learn treats them separately: Enable IP forwarding is an Azure setting, and the VM may need its own."
```

## Part 3 — Route Server: BGP instead of typed routes

**Why.** A UDR per spoke range, in every spoke's table, grows with every spoke, and it stays put when an appliance fails. Azure Route Server lets the NVA say which ranges it handles over BGP, and programs them for you.

**How.** From Microsoft's Route Server FAQ: Route Server sits in a dedicated subnet, `RouteServerSubnet`, so the NVA "must support multi-hop external BGP"; Route Server's autonomous system number (ASN) is 65515 by default and the NVA's "must be different" (65515 and 65517–65520 are reserved by Azure).

It programs "the routes from the NVAs into the route table of the virtual machines" of its own VNet, and of a peered VNet that turned on **Use the remote virtual network's gateway or Route Server**. And: "The data traffic goes directly from the NVA to the destination virtual machine (VM) and directly from the VM to the NVA." Route Server never forwards.

In this lab `az-rs` is the stand-in, and its BGP session with `az-sdn` is how its routes reach the VNets' tables: they land in `vnet-hub`'s VRF, and a spoke's peering setting is `import vrf vnet-hub` in that spoke's BGP instance on `az-sdn`.

```show
title: "The NVA tells Route Server; Route Server tells the fabric; packets skip Route Server"
text: "Step through Tasks 3 and 4: the control plane goes one way, the data plane another."
simplifies: "Route Server's two instances are one node and one NVA stands for the pair Microsoft recommends. How Azure programs routes into its hosts is not published; here it is a BGP session to the fabric."
stage:
  nodes:
    vm1: {at: [60, 240], kind: host, label: "az-vm1 · spoke1"}
    sdn: {at: [450, 240], kind: cloud, label: "az-sdn · fabric"}
    nva: {at: [250, 40], kind: router, label: "az-nva · AS 65020"}
    rs: {at: [650, 40], kind: server, label: "az-rs · AS 65515"}
    vm2: {at: [840, 240], kind: host, label: "az-vm2 · spoke2"}
  links: [vm1-sdn, sdn-vm2, sdn-nva, sdn-rs]
tables:
  "vnet-spoke1: 10.32.0.0/16":
    columns: [source, "next hop", state]
    rows: [["UDR", "10.30.1.4", "active"]]
simulate:
  - caption: "Task 3: the NVA opens multihop eBGP with Route Server, two hops away through the fabric, and announces 10.31.0.0/16 and 10.32.0.0/16."
    send: [{path: [nva, sdn, rs], label: "UPDATE 2 prefixes", color: "#1c7ed6"}]
  - caption: "Route Server passes them to the fabric with the NVA as next hop. vnet-hub's table gets them at once; the spokes don't use them yet."
    send: [{from: rs, to: sdn, label: "program routes", color: "#2b8a3e"}]
  - caption: "Task 4: each spoke's peering uses the hub's Route Server. vnet-spoke1 now has the BGP route too, but the UDR for the same prefix still wins."
    tables: {"vnet-spoke1: 10.32.0.0/16": {set: [["BGP (Route Server)", "10.30.1.4", "not used"]]}}
  - caption: "The UDRs are deleted. The BGP route takes over, with the same next hop."
    tables: {"vnet-spoke1: 10.32.0.0/16": {set: [["BGP (Route Server)", "10.30.1.4", "active"]], del: ["UDR"]}}
  - caption: "az-vm1 sends to az-vm2: to the NVA and on to spoke 2. No packet goes to Route Server."
    send: [{path: [vm1, sdn, nva, sdn, vm2], label: "to 10.32.1.4", color: "#e8590c"}]
```

**Predict.** After Task 3, Route Server knows both spokes, but the UDRs are still there. In Task 4 you import the BGP routes into the spokes before deleting the UDRs. Between the two steps, which route does `vnet-spoke1` use for `10.32.0.0/16`?

**Task 3.** Peer the NVA with Route Server. On Route Server, the peering is what Azure stores for you: the NVA's address and ASN. On the NVA, the neighbor, two hops away, and the two ranges it announces (they are in its routing table already, as static routes to its gateway).

```on:az-rs
configure terminal
router bgp 65515
 neighbor 10.30.1.4 remote-as 65020
 neighbor 10.30.1.4 ebgp-multihop 2
 neighbor 10.30.1.4 timers connect 5
end
```

```on:az-nva
configure terminal
router bgp 65020
 bgp router-id 10.30.1.4
 no bgp ebgp-requires-policy
 neighbor 10.30.2.4 remote-as 65515
 neighbor 10.30.2.4 ebgp-multihop 2
 neighbor 10.30.2.4 timers connect 5
 address-family ipv4 unicast
  network 10.31.0.0/16
  network 10.32.0.0/16
 exit-address-family
end
```

```vendors
junos:
  cmd: |
    # the same idea from Juniper's multihop example: an external group two hops away, with its own peer address
    set protocols bgp group external-peers type external
    set protocols bgp group external-peers multihop ttl 2
    set protocols bgp group external-peers peer-as 18
    set protocols bgp group external-peers neighbor 192.168.6.7
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.3/topics/example/bgp-multihop.html
```

`ebgp-multihop 2`: external BGP sends with a time to live (TTL) of 1 by default, and the fabric between them decrements it. `timers connect 5` retries a refused connection after 5 seconds, this lab's value. Then:

```on:az-rs
show bgp ipv4 unicast
```

```text
BGP table version is 2, local router ID is 10.30.2.4, vrf id 0
Default local pref 100, local AS 65515
Status codes:  s suppressed, d damped, h history, u unsorted, * valid, > best, = multipath,
               i internal, r RIB-failure, S Stale, R Removed
Nexthop codes: @NNN nexthop's vrf id, < announce-nh-self
Origin codes:  i - IGP, e - EGP, ? - incomplete
RPKI validation codes: V valid, I invalid, N Not found

     Network          Next Hop            Metric LocPrf Weight Path
 *>  10.31.0.0/16     10.30.1.4                0             0 65020 i
 *>  10.32.0.0/16     10.30.1.4                0             0 65020 i

Displayed 2 routes and 2 total paths
```

```bash on:az-sdn
ip route show vrf vnet-hub proto bgp
ip route show vrf vnet-spoke1 10.32.0.0/16
```

```text
10.31.0.0/16 nhid 40 via 10.30.1.4 dev eth3 metric 20
10.32.0.0/16 nhid 40 via 10.30.1.4 dev eth3 metric 20
10.32.0.0/16 nhid 40 via 10.30.1.4 dev eth3 proto 196 metric 20
```

`vnet-hub`'s table now has both ranges via `10.30.1.4` (the first command asked for `proto bgp` routes only, so `ip` leaves the field out); `vnet-spoke1`'s still has only the UDR, `proto 196`. Your `nhid` differs. In the hub the routes change nothing: the peering routes for `10.31.1.0/24` and `10.32.1.0/24` are longer, and Microsoft notes that system routes for peerings are preferred "even if BGP routes are more specific".

**Task 4.** Make each spoke's peering use the hub's Route Server, then delete the UDRs:

```on:az-sdn
configure terminal
router bgp 65515 vrf vnet-spoke1
 address-family ipv4 unicast
  import vrf vnet-hub
 exit-address-family
exit
router bgp 65515 vrf vnet-spoke2
 address-family ipv4 unicast
  import vrf vnet-hub
 exit-address-family
exit
end
show ip route vrf vnet-spoke1 10.32.0.0/16
```

Both routes are listed; the static one (the UDR) is selected. Now delete the UDRs:

```on:az-sdn
configure terminal
vrf vnet-spoke1
 no ip route 10.32.0.0/16 10.30.1.4 nexthop-vrf vnet-hub
exit-vrf
vrf vnet-spoke2
 no ip route 10.31.0.0/16 10.30.1.4 nexthop-vrf vnet-hub
exit-vrf
end
```

```bash on:az-sdn
ip route show vrf vnet-spoke2 10.31.0.0/16
```

```bash on:az-vm2
curl -s http://10.31.1.4/
traceroute -n -q1 -w1 10.31.1.4
```

```show
title: "The NVA's UPDATE to Route Server, live"
text: "Live, after Task 3: press Live, then run the test \"The NVA sends its routes to Route Server again\". The NVA's BGP UPDATE for 10.31.0.0/16 and 10.32.0.0/16 leaves its one interface toward Route Server, two hops away."
live:
  link: az-nva:eth1
  filter: BGP
  match: UPDATE
  label: UPDATE
  color: "#2b8a3e"
  after: 3
```

### What happened

The Predict: the UDR, until you deleted it, because a UDR beats a BGP route for the same prefix; FRR gets the same answer from administrative distance (static 1, internal BGP 200). Then `vnet-spoke2`'s route to `10.31.0.0/16` says `proto bgp`, via `10.30.1.4`, and the traceroute shows the NVA and never `10.30.2.4`: Route Server sent routes, not packets.

The next hop is whatever the NVA announced from its own session address. If the NVA announced a route that already carried 65515 in its AS path, Route Server would reject it as a loop, which is why an NVA can't hand Route Server's own routes back to it.

```quiz
question: "In this lab, after Task 4, the NVA's BGP session with Route Server goes down. What happens to spoke-to-spoke traffic?"
choices:
  - text: "Route Server withdraws the routes, the spokes fall back to 10.0.0.0/8 None, and the traffic stops instead of going to a dead appliance"
    correct: true
    why: "The routes live only as long as the session that taught them; a second NVA announcing the same ranges would take over."
  - text: "Route Server forwards the traffic until the NVA is back"
    why: "Route Server is never in the data path."
  - text: "Nothing changes: programmed routes stay until someone deletes them"
    why: "That is how a UDR behaves, which is the problem Route Server solves."
```

### Measure it: the NVA's session goes down

The quiz above is a prediction; the Runs tab measures it. Open **Experiments → Runs** and press **Run**. `az-vm1` pings `az-vm2` twice a second. At 3 s the run shuts the NVA's BGP session with Route Server (`neighbor 10.30.2.4 shutdown` on `az-nva`), and at 20 s it opens it again. The tiles show how long after the shutdown the first ping was lost, how many were lost, and how long after the session was opened again the pings were answered. Pin the run.

Then set the lever **UDRs in the spokes' tables** to *Kept as well* (it types Task 2's two static routes back on `az-sdn`) and run again. Compare the two runs: with the UDRs kept, the session's state no longer matters, because a UDR beats the BGP route for the same prefix. That is not the same as resilient: a UDR keeps pointing at `10.30.1.4` whether the NVA is alive or not. Set the lever back to *Route Server only* when you are done.

<details class="deeper"><summary>Going deeper: when route reflection was written down</summary>

**Route reflection.** RFC 4456 is from April 2006; who wrote it, and the proposal it replaced, is told in a fold in
the Concepts of `cloud-design-zones-overlay-hosts`, in the Cloud design module.

</details>

<details class="deeper"><summary>Going deeper: Route Server's two instances, and how long a dead NVA takes to notice</summary>

A real Route Server isn't one BGP speaker. Microsoft's FAQ: "you must peer each NVA instance with both instances of Route Server", and advertise the same routes to both; during maintenance one of the two sessions may go down, and the other keeps the routes in place. This lab's `az-rs` is one instance, so its one session is a single point of failure that Azure's design doesn't have.

The run shuts the session politely: the NVA tells Route Server it is closing, and Route Server withdraws the routes at once. An NVA that freezes or loses power says nothing. Then Route Server waits for its hold timer, and the FAQ gives its timers: "keepalive timer is 60 seconds and the hold timer is 180 seconds". The Azure Architecture Center adds that NVAs "can negotiate lower timers during the BGP adjacency establishment", and warns that timers set too low cause BGP instability. So the time a frozen NVA keeps attracting traffic is the hold time the two ends agreed, not the moment it froze.

</details>

## The real cloud against what we built

This lab's Azure side is built by hand in FRR and Linux: no mock answers Azure's API here.

| | AWS (this series' hub) | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| joining two networks | Virtual Private Cloud (VPC) peering, or attachments to a transit gateway | VNet peering, nontransitive | VPC Network Peering, "does not provide transitive routing" | leaked routes between two VRFs on `az-sdn` |
| spoke to spoke through a hub | transit gateway route tables | UDRs to an NVA in the hub VNet | static routes with an instance or internal passthrough Network Load Balancer as next hop | `proto 196` (FRR's static routes) in each spoke's VRF |
| where routes apply | subnet route table, transit gateway route table | subnet (zero or one route table) | the whole network, or VMs with a network tag | a VRF per VNet, one subnet each |
| let an appliance forward | stop the source/destination check | Enable IP forwarding on the interface, and in the OS | IP forwarding (`can-ip-forward`) on the VM, plus the OS | set `ip_forwarding` on `az-sdn`, `ip_forward` on `az-nva` |
| routes from an appliance over BGP | Amazon VPC Route Server, which updates VPC and internet gateway route tables from BGP (not in this series) | Route Server, AS 65515, multihop eBGP | a router appliance spoke on a Network Connectivity Center (NCC) hub, BGP with Cloud Router | `az-rs` (FRR, AS 65515) and its session with `az-sdn` |
| same prefix, typed and learned | static route wins | UDR, then BGP, then system | | static (distance 1) over BGP (200) |

## Summary

- Virtual network peering is not transitive: two spokes peered with the same hub get the hub's range, not each other's.
- You made the spokes reach each other with two pieces: a user-defined route in each spoke to the appliance, and an appliance allowed to forward.
- Forwarding has two switches, Enable IP forwarding on the appliance's Azure network interface and forwarding in its own operating system, and both must be on.
- Azure picks the longest prefix, and for the same prefix a user-defined route beats a BGP route, which beats a system route.
- You replaced the typed routes with routes the appliance announced over BGP and Route Server programmed into the spokes.
- The traceroute showed the appliance and never Route Server, because Route Server exchanges routes and forwards no packets.
- BGP routes disappear when the appliance's session goes down, while a user-defined route keeps pointing at the appliance whether it is alive or not.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Network virtual appliance (NVA) | a virtual machine that forwards traffic | Scenario |
| System route | a route Azure adds to a subnet itself, such as the one for a peered network | Concepts for this lab |
| User-defined route (UDR) | a route you add in a route table associated with a subnet | Concepts for this lab |
| Effective routes | the combined list of system, BGP and user-defined routes for a network interface | Concepts for this lab |
| Source and destination check | drops packets sent from, or to, an address that is not the interface's own | Concepts for this lab |
| Enable IP forwarding | the Azure setting that turns that check off for one interface | Part 2 |
| Route Server | learns routes from appliances over BGP and programs them into virtual machines | Part 3 |
| Multihop external BGP | a BGP session between different autonomous systems whose ends are more than one hop apart | Part 3 |

## Verify

```console
labctl check cloud-transit-hub-hub-vnet-nva
```

## Security lens

- **An NVA with IP forwarding is a router for anyone who can reach it.** Filter on it what may cross between spokes; a peering alone allows everything between its two VNets. Look at what passed: `nft list table inet azsdn` here, VNet flow logs in Azure.
- **Whoever speaks BGP to Route Server steers the spokes.** A wrong or hostile announcement for a spoke's range sends that spoke's traffic to the announcer. Accept only the peers you configured, filter what each may announce (a prefix list on the NVA's outbound side), and review `show bgp ipv4 unicast` on Route Server's side for ranges nobody should announce.
- **Notice a silent fallback.** If the NVA's session drops, the spokes lose each other without an error on either VM. Alarm on the BGP session's state and on the route's presence in the spokes' effective routes.

## Further consideration

1. Pellmoor wants a virtual private network (VPN) gateway in `vnet-hub` that both spokes use (gateway transit: **Allow gateway transit** on the hub's peerings, **Use the remote virtual network's gateway** on the spokes'). The FAQ says Route Server doesn't pass routes between NVAs and gateways until **branch-to-branch** is on. What would the data center learn about the spokes with branch-to-branch off, and what would it learn about routes the NVA announces?
2. Microsoft asks for two NVAs, each peered with both Route Server instances, and advertising the same routes to both. With equal AS path lengths the VMs use equal-cost multipath (ECMP). What changes for a stateful firewall NVA when one VM's request goes through one NVA and the reply through the other? (The next lab, `cloud-transit-hub-nva-ecmp`, builds it and measures the fixes.)

## Reference

- [Microsoft Learn, *Virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview): default system routes (Virtual network, Internet, None for 10.0.0.0/8 and the other reserved ranges), peering routes, UDRs and one route table per subnet, next hop type Virtual appliance, Enable IP forwarding and the VM's own forwarding, the appliance in its own subnet, longest prefix then UDR, BGP, system, peering system routes preferred over BGP (Concepts, Parts 1–3, comparison)
- [Microsoft Learn, *Azure Route Server frequently asked questions*](https://learn.microsoft.com/en-us/azure/route-server/route-server-faq): RouteServerSubnet, multihop eBGP, ASN 65515 and the reserved ASNs, programming into peered VNets with Use the remote virtual network's gateway or Route Server, not in the data path, both instances, keepalive 60 s and hold 180 s, ECMP and AS path, 65515 in the AS path rejected, branch-to-branch (Part 3, Going deeper, Further consideration)
- [Azure Architecture Center, *Hub-spoke network topology in Azure*](https://learn.microsoft.com/en-us/azure/architecture/networking/architecture/hub-spoke): nontransitive peering, UDRs to an NVA that acts as a router at the hub, gateway transit settings; the limit on peerings, shared services, the extra hop through an NVA (Introduction, Part 1, Further consideration)
- [Microsoft Learn, *Azure Virtual Network FAQ*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-faq): the five reserved addresses per subnet, `.1` the default gateway; transitive peering not supported (Scenario, Part 1)
- [Microsoft Learn, *Virtual network peering*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-peering-overview): service chaining with UDRs to a VM in a peered network, gateway transit (Part 2, Further consideration)
- [AWS, *Amazon VPC User Guide*, NAT instances](https://docs.aws.amazon.com/vpc/latest/userguide/work-with-nat-instances.html): the source/destination check on by default, stopped for an instance that forwards (Part 2, comparison)
- [Google Cloud, *VPC Network Peering*](https://docs.cloud.google.com/vpc/docs/vpc-peering): no transitive routing (comparison)
- [Google Cloud, *Static routes*](https://docs.cloud.google.com/vpc/docs/static-routes) and [*Routes*](https://docs.cloud.google.com/vpc/docs/routes): next hop instance and internal passthrough Network Load Balancer, IP forwarding on the next hop instance, network-wide routes and network tags (comparison)
- [Google Cloud, *Router appliance overview*](https://docs.cloud.google.com/network-connectivity/docs/network-connectivity-center/concepts/ra-overview): router appliance spokes exchanging routes with Cloud Router over BGP (comparison)
- [Azure Architecture Center, *Deploy highly available NVAs*](https://learn.microsoft.com/en-us/azure/architecture/networking/guide/network-virtual-appliance-high-availability): Route Server's timers, lower timers negotiated by the NVA (Going deeper)
- [AWS, *Dynamic routing in your VPC using VPC Route Server*](https://docs.aws.amazon.com/vpc/latest/userguide/dynamic-routing-route-server.html): VPC Route Server updates VPC and internet gateway route tables (comparison)
- [FRR, *BGP*](https://docs.frrouting.org/en/latest/bgp.html): `ebgp-multihop`, `import vrf` (VRF route leaking); [FRR, *Static routing*](https://docs.frrouting.org/en/latest/static.html): `nexthop-vrf`
- [Microsoft Learn, *What is Azure Route Server?*](https://learn.microsoft.com/en-us/azure/route-server/overview): a BGP route reflector in the VNet, no manual route table updates (Concepts)
- RFC 4456, [*BGP Route Reflection: An Alternative to Full Mesh Internal BGP (IBGP)*](https://www.rfc-editor.org/rfc/rfc4456.html), T. Bates, E. Chen, R. Chandra, April 2006, §1: the n(n−1)/2 sessions problem (Concepts, Part 3)
