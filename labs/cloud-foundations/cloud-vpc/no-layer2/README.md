# A subnet with no layer 2

## Introduction

**What it is.** From inside a virtual machine (VM), a subnet in a public cloud looks like an ordinary
Local Area Network (LAN): an address, a mask, a gateway at `.1`. Underneath there is no shared layer 2 at
all. The provider assigned every address, so the software on each host answers Address Resolution Protocol
(ARP) requests itself and routes every packet, even between two VMs in the same subnet. This lab builds
such a subnet by hand and shows what that changes.

**The problem it solves.** Stretching one physical layer 2 network across a cloud doesn't scale: there are
too few Virtual Local Area Network (VLAN) identifiers for the number of tenants, and switch tables are too
small. Request for Comments (RFC) 7348 names both problems, and Concepts gives its numbers.

**Where it came from.** The cloud primer, `platform-cloud-primer`, tells how cloud networks began, from the
flat network of 2006 to Amazon Virtual Private Cloud (VPC) in 2009. The overlay answer to layer 2's limits has a document of its own: RFC 7348, which documents Virtual eXtensible LAN (VXLAN), is an Independent Submission, published as an Informational RFC in August 2014 by M. Mahalingam of Storvisor, D. Dutt of Cumulus Networks and co-authors from Arista, Broadcom, Cisco, VMware, Intel and Red Hat ([RFC 7348](https://www.rfc-editor.org/rfc/rfc7348.html)). The trick this lab borrows to
build a subnet with no layer 2, proxy ARP, is much older; a fold in Part 1 tells where it came from.

**Where it's used today.** The three largest clouds all build their virtual networks this way. Amazon Web
Services (AWS) reserves `.1` in every subnet for the VPC router and says it does not support broadcast in a
VPC ([AWS, subnet sizing](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-sizing.html)).
Microsoft says Azure virtual networks are Layer 3 overlays that support neither multicast nor broadcast
([Microsoft Learn, Azure virtual network frequently asked questions](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-faq)),
and Google Cloud VPC networks don't support broadcast or multicast addresses either
([Google Cloud, VPC networks](https://docs.cloud.google.com/vpc/docs/vpc)).

**Where this lab fits.** This is the first hands-on lab of the `cloud-foundations` module and of its series
`platform-cloud-vpc`, after the readings `platform-cloud-primer` and `platform-reading-cloud`. It builds the
VPC router that every later lab of the series keeps: `platform-cloud-vpc-route-tables` comes next and gives
the subnets their own route tables.

## Before you start

- The reading on public cloud networking in this module: what a virtual network, a subnet and a security group are, and why a cloud has no layer 2.
- The Linux namespaces and stack lessons: interfaces, addresses, routes, the neighbor table, and a virtual cable between two namespaces.
- The switching lesson on Media Access Control (MAC) addresses: how a switch learns where a host is, and what it does with a broadcast.

## Scenario

You have read `platform-reading-cloud`: a cloud virtual network has no switches and no broadcast, and the "router" at `.1` is software. This series builds that network by hand, one construct per lab, so you can watch each one work. Nothing here is Amazon Web Services (AWS), Microsoft Azure or Google Cloud; every lab ends with a table of how the real service differs.

The Virtual Private Cloud (VPC) is the Internet Protocol (IP) address block `10.20.0.0/16`. `vrouter` plays the cloud's software-defined networking (SDN): the code in every hypervisor that the provider runs. Each virtual machine (VM) has its own cable to it, the way each VM's virtual network interface is a port on the hypervisor's virtual switch.

| Node | Role | Address | vrouter port |
|---|---|---|---|
| `web1` | VM, public subnet | `10.20.1.10/24` | `eth1` |
| `natgw` | Network Address Translation (NAT) gateway, public subnet | `10.20.1.20/24` | `eth2` |
| `lb` | load balancer, public subnet | `10.20.1.30/24` | `eth3` |
| `app1` | VM, private subnet | `10.20.2.10/24` | `eth4` |
| `app2` | VM, private subnet | `10.20.2.11/24` | `eth5` |
| `vrouter` | the VPC's implicit router | `.1` on every VM port | Media Access Control (MAC) address `02:00:00:00:fe:0N` on `ethN` |
| `igw`, `inet` | internet gateway, a server on the Internet | used from the next lab | `eth6` |

The public subnet is already built. The private subnet is yours.

## Concepts for this lab

**What layer 2 gives you on a normal LAN.** On a Local Area Network (LAN), hosts in one subnet share a broadcast domain. To send to `10.20.2.11`, `app1` broadcasts an Address Resolution Protocol (ARP) request, "who has 10.20.2.11?", every host hears it, and `app2` answers with its own MAC address. A switch learns where each MAC lives from source addresses (`switching-mac`). The frame then goes straight to `app2`; no router touches it, so the Time to Live (TTL) stays at 64.

**What a cloud does instead — and why.** Extending physical Layer 2 across a public cloud breaks down at hyperscale. Institute of Electrical and Electronics Engineers (IEEE) 802.1Q Virtual Local Area Network (VLAN) identifiers are only 12 bits wide, limiting a fabric to fewer than 4,094 VLANs, which Request for Comments (RFC) 7348, the document that describes Virtual eXtensible LAN (VXLAN), calls often inadequate for the large number of tenants a cloud provider might service (RFC 7348 Sections 3.1 and 3.2). Section 3.3 adds that limited switch table sizes lead to flooding of unknown-destination frames.

Because the provider assigned every address, it already knows which VM holds `10.20.2.11` and which host that VM runs on, so it has no reason to flood a question to everyone. The hypervisor answers ARP itself and forwards every packet by looking the destination up in its mapping table, the record of which host holds each address. Azure says it outright: virtual networks "are Layer 3 overlays" with no "Layer 2 semantics" (Azure virtual network frequently asked questions).

**What this buys us — and what it costs.** Replacing shared Layer 2 with a routed overlay gives every customer an isolated private address space; Azure, for example, documents that its virtual networks support neither broadcast nor multicast. The trade-off is that anything relying on broadcast, multicast, or gratuitous ARP (such as legacy clustering protocols) stops working and must be replaced with cloud Application Programming Interface (API) calls or a load balancer.

**How we build that with Linux.** We borrow an older trick — Proxy ARP, documented in RFC 1027 (1987) to let hosts reach across routed subnets without changing their configuration — and combine three pieces on `vrouter`, per VM port, so each piece does one job of the cloud hypervisor:

- **The gateway address on every port.** `10.20.2.1/32` on `eth4` *and* on `eth5`. Linux allows one address on several interfaces. AWS reserves `.1` in every subnet "for the VPC router" (Amazon VPC User Guide, subnet sizing).
- **A /32 host route per VM.** `10.20.2.11/32 dev eth5` says "this one address lives behind eth5". No `/24` connected route exists, so no port is "the subnet".
- **Proxy ARP.** With `net.ipv4.conf.eth4.proxy_arp=1`, when an ARP request arrives on `eth4` for an address the router reaches through a *different* port, the router answers with its own MAC address. `app1` thinks it has found `app2`; it has found the router.

```mermaid
flowchart LR
  A1["app1<br/>10.20.2.10/24"] --- E4["eth4<br/>10.20.2.1/32"]
  subgraph VR["vrouter"]
    E4
    E5["eth5<br/>10.20.2.1/32"]
  end
  E5 --- A2["app2<br/>10.20.2.11/24"]
```

**The source/destination check.** Clouds check the source and destination addresses of packets on an interface: AWS says to disable source/destination checking on a forwarding appliance, and in Azure enabling IP forwarding on the interface disables the check.

The cloud drops any packet whose source address isn't assigned to the interface it came from (and whose destination isn't assigned to it, when forwarding). The trade-off is that legitimate routing appliances — NAT boxes or firewalls that forward traffic for other hosts — silently break until you explicitly disable the check on their interface. `vrouter` models this check with a set in nftables, the Linux kernel's packet filter: a list of the allowed (port, address) pairs:

```bash on:vrouter
nft list set inet vpc eni_addrs
```

```text
table inet vpc {
	set eni_addrs {
		type ifname . ipv4_addr
		elements = { "eth1" . 10.20.1.10,
			     "eth4" . 10.20.2.10,
			     "eth5" . 10.20.2.11,
			     "eth2" . 10.20.1.20,
			     "eth3" . 10.20.1.30 }
	}
}
```

An address added inside a VM is therefore useless until the cloud assigns it to that VM's interface too. That is Part 2.

## Part 1 — Build the private subnet

Look at how the public subnet is built first. Each VM port carries `10.20.1.1/32`, and each VM is one `/32` route:

```bash on:vrouter
ip -br addr show dev eth1; ip -br addr show dev eth2
ip route
```

```text
eth1@if7107      UP             10.20.1.1/32
eth2@if7109      UP             10.20.1.1/32
blackhole 10.20.0.0/16
10.20.1.10 dev eth1 scope link
10.20.1.20 dev eth2 scope link
10.20.1.30 dev eth3 scope link
10.20.255.0/31 dev eth6 proto kernel scope link src 10.20.255.0
172.20.20.0/24 dev eth0 proto kernel scope link src 172.20.20.16
```

`blackhole 10.20.0.0/16` is the VPC's catch-all: an address inside the VPC that no VM holds is dropped, never sent anywhere else. The last line is PYITE's management network on `eth0`, not part of the VPC; its address differs per lab. So does the number after `@if`, the index of the other end of each cable, which changes every time the lab starts.

```show
title: app1 asks for app2, and the router answers
text: Simulated, step by step. The ARP request never reaches app2; there is no shared wire.
start:
  ports:
    vrouter:eth4: {text: "proxy ARP", tone: info}
    vrouter:eth5: {text: "proxy ARP", tone: info}
simulate:
  - caption: app1 wants to send to 10.20.2.11. It is in app1's own /24, so app1 broadcasts an ARP request.
    send:
      - {from: app1, to: vrouter, label: "ARP: who has .11?", color: "#1c7ed6"}
  - caption: The broadcast stops at vrouter's eth4. Nothing floods it out of eth5, because eth4 and eth5 are not bridged.
    send:
      - {from: vrouter, to: app2, label: "ARP: who has .11?", color: "#1c7ed6", drop: "no layer 2"}
  - caption: vrouter has a /32 route for 10.20.2.11 out of eth5, a different port, so it answers itself with eth4's MAC.
    send:
      - {from: vrouter, to: app1, label: "ARP: .11 is fe:04", color: "#2b8a3e"}
  - caption: app1 sends the ping to vrouter's MAC. vrouter routes it out of eth5 and lowers the TTL by one.
    send:
      - {path: [app1, vrouter, app2], label: "ICMP echo", color: "#e8590c"}
  - caption: app2 answers the same way, through its own gateway. Every packet between two VMs is routed.
    send:
      - {path: [app2, vrouter, app1], label: "ICMP reply", color: "#c2255c"}
```

**Predict.** After Task 1, `app1` pings `app2`. On a normal LAN the reply arrives with TTL 64 and `app1`'s neighbor table holds `app2`'s own MAC, `02:00:0a:14:02:0b`. What TTL and what MAC address do you expect here?

**Task 1.** On `vrouter`, build the private subnet `10.20.2.0/24` like the public one: `10.20.2.1/32` on `eth4` and `eth5`, a `/32` route to each VM, and proxy ARP on both ports.

```bash on:vrouter
for p in eth4:10.20.2.10 eth5:10.20.2.11; do
  dev=${p%%:*}; vm=${p#*:}
  ip addr replace 10.20.2.1/32 dev $dev
  ip route replace $vm/32 dev $dev
  sysctl -w net.ipv4.conf.$dev.proxy_arp=1
done
```

Then ping, and read `app1`'s neighbor table:

```bash on:app1
ping -c 2 10.20.2.11
ip neigh
```

```text
PING 10.20.2.11 (10.20.2.11) 56(84) bytes of data.
64 bytes from 10.20.2.11: icmp_seq=1 ttl=63 time=0.165 ms
64 bytes from 10.20.2.11: icmp_seq=2 ttl=63 time=0.685 ms

--- 10.20.2.11 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1040ms
rtt min/avg/max/mdev = 0.165/0.425/0.685/0.260 ms
10.20.2.1 dev eth1 lladdr 02:00:00:00:fe:04 STALE
10.20.2.50 dev eth1 FAILED
10.20.2.11 dev eth1 lladdr 02:00:00:00:fe:04 REACHABLE
```

```show
title: "Live: app1's pings, routed through vrouter"
text: "Live: ICMP on app1's link to vrouter, after Task 1. Start the card, then run app1 pings app2 (same subnet, routed). Each echo goes up to vrouter and each reply comes back from it: app2 is in app1's own subnet, yet no packet goes from one VM to the other directly."
live:
  link: app1:eth1
  filter: ICMP
  after: 1
```

### What happened

TTL 63, not 64 (the times differ on every run): the ping crossed a router, though both VMs sit in the same `/24`. The neighbor entry for `app2` carries `02:00:00:00:fe:04`, which is `vrouter`'s `eth4`; the entry for the gateway `10.20.2.1` carries the same MAC. (The `FAILED` entry for `10.20.2.50` in the lab's run comes from the lab's own check, which looks for the address of Part 2 before it exists; yours may not have it.) `app1` never learned `app2`'s real MAC and never needs to.

Every frame `app1` sends goes to one place, the router, which decides by IP address alone.

Real clouds hide the router better. Ping uses the Internet Control Message Protocol (ICMP). Google Cloud's documentation says its "virtual gateways do not respond to ICMP traffic or decrement IP TTL headers", so a real VM still sees TTL 64. The mechanism is the same: no shared wire, and an answer to ARP from the provider's software.

<details class="deeper"><summary>Going deeper: Linux's proxy ARP rules, its delay, and where proxy ARP came from</summary>

Linux answers an ARP request on a port with `proxy_arp=1` only if its route to the requested address leaves through a *different* port and is a normal unicast route. Ask for `10.20.2.99`, which no VM holds, and the lookup hits `blackhole 10.20.0.0/16`, so nobody answers (`arping -I eth1 10.20.2.99` on `app1` gets 0 responses). Linux also delays proxy replies by a random time up to `proxy_delay` (80 hundredths of a second by default) so that a real owner on a shared LAN can answer first. With no shared LAN that delay is pointless, so this lab sets `net.ipv4.neigh.ethN.proxy_delay=0`.

**Where proxy ARP comes from.** Proxy ARP is older than any cloud. RFC 1027, published in October 1987 by Smoot Carl-Mitchell and John S. Quarterman, documents work they did at the University of Texas at Austin. Its Ethernet linked more than ten buildings, too large to join with repeaters, and subnets were an attractive way to split it; but many vendors had not implemented subnets yet and changing the operating systems of all the hosts wasn't practical. So the gateways answered ARP for hosts on the other side, and the hosts never had to know that subnets existed ([RFC 1027](https://www.rfc-editor.org/rfc/rfc1027.html)).

</details>

```quiz
question: "app1 and app2 are both in 10.20.2.0/24. Why does app1's ping of app2 arrive with TTL 63?"
choices:
  - text: "vrouter answered app1's ARP request, so every packet is routed through it"
    correct: true
    why: "Proxy ARP gave app1 vrouter's MAC for app2's address, so the frame goes to the router, which forwards it out of eth5 and lowers the TTL like any router."
  - text: "app2's kernel starts its replies at TTL 63"
    why: "Linux starts at 64; the one missing hop is vrouter forwarding the packet between two of its ports."
  - text: "The switch between app1 and app2 lowers the TTL"
    why: "There is no switch, and switches never touch the TTL: each VM has its own cable to vrouter."
```

## Part 2 — Broadcast, gratuitous ARP and moving an address

On premises, a pair of servers often shares a floating address. The active one holds it; when it fails, the other takes the address and sends a **gratuitous ARP**, an unrequested ARP announcement saying "10.20.2.50 is now at my MAC", so every neighbor updates its cache. The Virtual Router Redundancy Protocol (VRRP, `routing-vrrp`) and `keepalived` work this way.

Try it here. Make `app2` the holder of `10.20.2.50`, the way a cluster would:

```bash on:app2
ip addr add 10.20.2.50/24 dev eth1
arping -U -c 2 -I eth1 -s 10.20.2.50 10.20.2.50
```

**Predict.** Will `app1` now reach `10.20.2.50`? Who received the two gratuitous ARP frames?

```bash on:app1
ping -c 2 -W 1 10.20.2.50
ping -b -c 2 -W 1 10.20.2.255
```

```text
PING 10.20.2.50 (10.20.2.50) 56(84) bytes of data.

--- 10.20.2.50 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1053ms
WARNING: pinging broadcast address
PING 10.20.2.255 (10.20.2.255) 56(84) bytes of data.

--- 10.20.2.255 ping statistics ---
2 packets transmitted, 0 received, 100% packet loss, time 1046ms
```

Both fail. The announcements reached `vrouter`'s `eth5` and stopped: a router doesn't forward broadcasts, and no other VM shares that cable. The broadcast ping meets the same wall.

AWS reserves the last address of every subnet because "we do not support broadcast in a VPC" (subnet sizing); Azure and Google Cloud say the same of broadcast and multicast.

In a cloud you move an address by asking the provider, through its Application Programming Interface (API). In AWS you assign a *secondary private IP address* to a network interface; Azure and Google Cloud have the same idea (an IP configuration, an alias IP range).

The provider then does two things: it routes the address to that interface, and it lets the interface send from it.

```show
title: Moving 10.20.2.50 the cloud way
text: Simulated, step by step. The gratuitous ARP changes nothing; the route does.
simulate:
  - caption: app2 announces 10.20.2.50 with a gratuitous ARP. It ends at vrouter's eth5, and vrouter has no route for .50.
    send:
      - {from: app2, to: vrouter, label: "GARP .50", color: "#1c7ed6", drop: "not a switch"}
  - caption: app1 asks for .50. vrouter's route lookup hits the blackhole, so it doesn't answer.
    send:
      - {from: app1, to: vrouter, label: "ARP: who has .50?", color: "#1c7ed6", drop: "blackhole route"}
  - caption: The API call. vrouter gets a /32 route for .50 out of eth5, and eth5 . 10.20.2.50 joins the source check's set.
    ports: {vrouter:eth5: {text: ".11 + .50", tone: ok}}
  - caption: Now vrouter answers app1's ARP, and the request reaches app2.
    send:
      - {path: [app1, vrouter, app2], label: "GET .50:8080", color: "#e8590c"}
  - caption: app2 replies from 10.20.2.50. The source check passes because the address is assigned to eth5.
    send:
      - {path: [app2, vrouter, app1], label: "200 from app2", color: "#c2255c"}
```

**Task 2.** Assign `10.20.2.50` to `app2`'s interface the cloud way. If you skipped the experiment, first add the address inside the VM on `app2` (`ip addr add 10.20.2.50/24 dev eth1`). Then make the "API call" on `vrouter`:

```bash on:vrouter
ip route replace 10.20.2.50/32 dev eth5
nft add element inet vpc eni_addrs '{ "eth5" . 10.20.2.50 }'
```

```bash on:app1
curl -s http://10.20.2.50:8080/
```

```text
server=app2 client=10.20.2.10:47406 xff=-
```

The client port, here `47406`, is an ephemeral port that `app1`'s kernel picks for each connection, so yours will differ.

### What happened

The route made `vrouter` answer ARP for `.50` on every other port and deliver it out of `eth5`; the set element let `app2`'s replies, sourced from `.50`, pass the source/destination check. Failover in a cloud is the same move in reverse: a script or the cluster software calls the API to reassign the address, or the pair sits behind a load balancer (the last lab in this series).

### What if the address isn't assigned to the interface?

Delete the set element (`nft delete element inet vpc eni_addrs '{ "eth5" . 10.20.2.50 }'`), run the `curl` again, and read the counter in `nft list chain inet vpc prerouting`: `app2`'s replies are dropped as spoofed. Add it back before you go on.

```quiz
question: "In a cloud, the active node of a cluster fails and the standby announces the floating address with gratuitous ARP. What happens?"
choices:
  - text: "Nothing changes: the provider's software decides where the address goes, so the move must be made through the API"
    correct: true
    why: "The announcement stops at the host's virtual switch port. Only reassigning the secondary address (or a load balancer) moves the traffic."
  - text: "Every VM in the subnet updates its ARP cache"
    why: "That's a shared LAN. Here no other VM shares the wire, so nobody else hears the broadcast."
  - text: "It works, but only within the same subnet"
    why: "Even in the same subnet the frames never reach another VM; in this lab app1 still failed to reach 10.20.2.50 until vrouter had the /32 route."
```

## The real cloud against what we built

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| Host software that replaces the LAN | the provider's host software (not described in the documents cited here) | the Virtual Filtering Platform, the virtual switch on every Azure host | Andromeda, Google Cloud's network virtualization stack | `vrouter`, with proxy ARP |
| Gateway | `.1`, reserved "for the VPC router" | `.1` | `.1`, "do not respond to ICMP" or lower the TTL | `.1/32` on every port, lowers TTL |
| Broadcast, multicast | not supported (multicast only via Transit Gateway) | "not supported" | "not supported" | stop at the router port |
| Floating address | secondary private IP via the API | IP configuration via the API | alias IP range via the API | `/32` route plus a set element |
| Anti-spoofing | source/destination check, on by default | IP forwarding, disabled by default | IP forwarding (`canIpForward`), off by default | nftables set `eni_addrs` |
| Reserved per subnet | 5 (network, `.1`, `.2` Domain Name System (DNS) resolver, `.3`, broadcast) | 5 | 4 | none |

<details class="deeper"><summary>Going deeper: which addresses each provider reserves in a subnet</summary>

Each provider takes a few addresses out of every subnet for its own software, so a `/24` never gives you 256 usable addresses. For the subnet `10.20.2.0/24`:

| Address | AWS | Azure | Google Cloud |
|---|---|---|---|
| `10.20.2.0` | network address | network address | network address |
| `10.20.2.1` | the VPC router | default gateway | default gateway |
| `10.20.2.2` | the Amazon DNS server is at the VPC's base plus two; AWS reserves base plus two in every subnet | Azure DNS mapping | usable |
| `10.20.2.3` | reserved for future use | Azure DNS mapping | usable |
| `10.20.2.254` | usable | usable | reserved for future use (second-to-last address) |
| `10.20.2.255` | broadcast, reserved because "we do not support broadcast in a VPC" | network broadcast | broadcast |
| Usable in a `/24` | 251 | 251 | 252 |

Subnet sizes differ too: AWS allows IPv4 subnets from `/28` to `/16`; Azure from `/29` to `/2` (IPv6 subnets exactly `/64`); Google Cloud from `/29` to `/4`, with a recommended maximum of `/8`. AWS also reserves the first four and the last address of an IPv6 subnet, and its VPC router answers on the link-local address `fe80:ec2::1` as well as `::1`. Azure lists the traffic it blocks inside a virtual network: multicast, broadcast, IP-in-IP and Generic Routing Encapsulation (GRE) packets.

</details>

## Summary

- On a LAN, hosts in one subnet find each other by broadcasting ARP requests; a cloud answers ARP in its own software, because it assigned every address and knows where each one lives.
- You built a subnet with no shared wire: the gateway address on every VM port, one host route per VM, and proxy ARP on the router.
- Your ping between two VMs of one subnet arrived with a TTL of 63 and the router's MAC address in the neighbor table, which proves the traffic was routed.
- A gratuitous ARP and a broadcast ping stopped at the router's port, so neither can move an address or reach a neighbor.
- To move an address in a cloud you ask the provider's API. The provider then routes the address to the new interface and lets that interface send from it.
- The source/destination check drops packets from an address not assigned to the interface, so an appliance that forwards for others needs it turned off.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Broadcast domain | the hosts that hear each other's broadcasts; on a LAN, one subnet shares one | Concepts for this lab |
| ARP request | a broadcast that asks which MAC address holds an IP address | Concepts for this lab |
| Host route | a route for one single address, here one per VM | Concepts for this lab |
| Proxy ARP | a router answers an ARP request with its own MAC address, for an address it reaches through another port | Concepts for this lab |
| Source/destination check | drops any packet whose source address isn't assigned to the interface it came from | Concepts for this lab |
| Gratuitous ARP | an unrequested ARP announcement that an address is now at the sender's MAC address | Part 2 |
| Floating address | an address shared by a pair of servers and held by the active one | Part 2 |
| Secondary private IP address | AWS's name for an extra address you assign to an interface through the API | Part 2 |

## Verify

```console
labctl check platform-cloud-vpc-no-layer2
```

Then go on with **Next lab ▶**.

## Security lens

- On a shared LAN any host can answer ARP for another (ARP spoofing, `switching-l2-security`). Here nobody can: the router answers, and the VMs never hear each other's ARP.
- What still matters is the source check: a VM that sends from an address not assigned to it is dropped. Watch the counter in `nft list chain inet vpc prerouting`.
- Turning the check off (for a NAT instance or a firewall VM) is a real permission. In AWS it's `ModifyNetworkInterfaceAttribute`; restrict who may call it.

## Further consideration

1. A cluster product moves its floating address with gratuitous ARP and you can't change it. What would you put in front of it so it still fails over in a cloud?
2. Your packet capture inside a VM shows the gateway's MAC as the destination of every frame, even to a neighbor in the same subnet. Why is that a feature for the provider, not just a quirk?

## Reference

- [RFC 7348, *Virtual eXtensible Local Area Network (VXLAN)*](https://www.rfc-editor.org/rfc/rfc7348.html), Sections 3.1 and 3.2 (12-bit VLAN ID, fewer than 4,094 VLANs, multi-tenant limit) and 3.3 (switch table sizes)
- [RFC 1027, *Using ARP to Implement Transparent Subnet Gateways*](https://www.rfc-editor.org/rfc/rfc1027.html) (Proxy ARP rationale and transparent gateway behavior)
- [AWS, *Amazon VPC User Guide*, "Subnet CIDR blocks"](https://docs.aws.amazon.com/vpc/latest/userguide/subnet-sizing.html): IPv4 and IPv6 reserved addresses, `.1` for the VPC router, base plus two for DNS, no broadcast, `/28`–`/16`, `fe80:ec2::1`
- AWS, *Amazon EC2 User Guide*: "Elastic network interfaces" (source/destination checks, enabled by default), "Secondary private IPv4 addresses"
- [AWS Transit Gateway, *Multicast in AWS Transit Gateway*](https://docs.aws.amazon.com/vpc/latest/tgw/how-multicast-works.html): multicast domains on a transit gateway
- [Microsoft Learn, *Azure Virtual Network FAQ*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-faq): "Layer 3 overlays", no multicast or broadcast, blocked traffic types, five reserved addresses, `/29`–`/2`
- [Microsoft Learn, *Create, change, or delete Azure network interfaces*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-network-network-interface), "Enable or disable IP forwarding": what the setting allows, Disabled is the default
- [Microsoft Research, *Azure Virtual Filtering Platform*](https://www.microsoft.com/en-us/research/project/azure-virtual-filtering-platform/) and [Firestone, 2017 paper on the Virtual Filtering Platform as a virtual switch for host software-defined networking](https://www.usenix.org/conference/nsdi17/technical-sessions/presentation/firestone): the virtual switch on every Azure host
- [Dalton et al., *Andromeda: Performance, Isolation, and Velocity at Scale in Cloud Network Virtualization*](https://www.usenix.org/conference/nsdi18/presentation/dalton) (2018): Google Cloud's network virtualization stack
- Google Cloud, *VPC networks* (no broadcast or multicast) and [*Subnets*](https://docs.cloud.google.com/vpc/docs/subnets) (four reserved addresses, `/29`–`/4`, recommended maximum `/8`; virtual gateways "do not respond to ICMP traffic or decrement IP TTL headers"); [*Using routes*, "Enable IP forwarding for instances"](https://docs.cloud.google.com/vpc/docs/using-routes) (IP forwarding disabled by default, `canIpForward`)
- [Linux kernel, `Documentation/networking/ip-sysctl.rst`](https://docs.kernel.org/networking/ip-sysctl.html): `proxy_arp`, `neigh/*/proxy_delay` (random delay in `[0, proxy_delay)`, default 80); `net/ipv4/arp.c` sets the default as `(8 * HZ) / 10`, 0.8 s
- arping(8) from iputils: `-U` for gratuitous ARP
- [RFC 7348](https://www.rfc-editor.org/rfc/rfc7348.html) front matter: M. Mahalingam (Storvisor), D. Dutt (Cumulus Networks), K. Duda (Arista), P. Agarwal (Broadcom), L. Kreeger (Cisco), T. Sridhar (VMware), M. Bursell (Intel), C. Wright (Red Hat); Independent Submission, Informational, August 2014
- [RFC 1027](https://www.rfc-editor.org/rfc/rfc1027.html) front matter: Smoot Carl-Mitchell and John S. Quarterman, Texas Internet Consulting, October 1987; the acknowledgment and Section 1 give the University of Texas at Austin background
