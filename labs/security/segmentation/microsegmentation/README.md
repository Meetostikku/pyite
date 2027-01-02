# Microsegmentation: host firewalls and isolated ports

## Introduction

**Recap.** The segmentation series began in `security-segmentation-vlan-zones` with a policy between
Virtual Local Area Networks (VLANs), and `security-segmentation-vrf` gave the cameras a routing
table of their own. Both only act on traffic that crosses the router.

**The problem.** Two servers on the same VLAN talk through the switch, and no router or firewall
ever sees it. Most real breaches spread sideways like that, from one weak machine to the valuable
ones next to it; Concepts shows how the 2013 Target breach did. **Microsegmentation** moves the
policy down to each machine and port.

**Where it came from.** One of its tools is the private VLAN, which keeps ports on one VLAN from
talking to each other. Request for Comments (RFC) 5517, Cisco's description of private VLANs, was
written by Sanjib HomChaudhuri and Marco Foschiano and published in February 2010
([RFC 5517](https://www.rfc-editor.org/rfc/rfc5517.html)).

**Where this lab fits.** The last of three labs in the segmentation series. You give a server its
own host firewall, then isolate the server ports on the switch. The access control series, from
`security-access-control-dot1x`, decides who gets onto a port in the first place.

## Before you start

- The first lab in this series, on Virtual Local Area Networks (VLANs) as zones: the policy between
  VLANs on r1, which this lab's traffic never meets.
- "Zones and default deny", in the firewall series: an input chain with a drop policy that protects
  the machine it runs on.
- How a host finds a neighbor in its own subnet with the Address Resolution Protocol (ARP), and when it
  uses the gateway instead.

## Scenario

The zones are walled off from each other. But `srv1` and `srv2` share VLAN 20, and their traffic
never crosses `r1`: it goes straight through `sw1`. If an attacker gets onto `srv2` through an
unpatched application, `srv1` is one hop away, with no firewall in between. In this lab you move the
policy onto the server itself, then stop the switch from carrying traffic between the two servers at
all.

| Node | VLAN | sw1 port | Address | Services |
|---|---|---|---|---|
| `pc1` | 10 staff | eth2 | `192.168.10.10` | client |
| `srv1` | 20 servers | eth3 | `192.168.20.10` | Secure Shell (SSH) on Transmission Control Protocol (TCP) 22; web on TCP 80 and 443; Domain Name System (DNS) on User Datagram Protocol (UDP) 53 |
| `srv2` | 20 servers | eth4 | `192.168.20.11` | the same; you play it compromised |
| `cam1` | 30 cameras, in Virtual Routing and Forwarding (VRF) instance `iot` on r1 | eth5 | `192.168.30.10` | DNS client of srv1 |
| `r1` | trunk | eth1 | `192.168.20.1` and the other gateways | router, inter-VLAN firewall |

## Concepts for this lab

### North-south and east-west

Traffic that enters or leaves a zone, crossing a router or firewall, is **north-south**. Traffic
between two machines in the same zone is **east-west**. A perimeter firewall, or `r1`'s inter-VLAN
policy, only ever sees north-south. Inside VLAN 20, `srv2` reaches `srv1` with one ARP
lookup and a frame through `sw1`.

```mermaid
flowchart LR
  subgraph v20 [VLAN 20]
    srv1 <-->|"east-west: sw1 only"| srv2
  end
  pc1 -->|"north-south: through r1's policy"| srv1
```

That matters because most real breaches spread sideways. This is **lateral movement**: the
attacker gets a foothold on one weak machine, then uses it to reach the valuable ones next to it.
The 2013 Target breach began with credentials of a heating contractor and spread across the network
to the payment systems. A United States Senate staff review blamed, among other things, the missing
segmentation between them.

### Microsegmentation

**Microsegmentation** puts a policy as close to each workload as it can go, ideally on each machine,
so the "zone" becomes a single server. Two places can enforce it:

| Where | How | Strength | Weakness |
|---|---|---|---|
| on the host | a host firewall (nftables, Windows Firewall) | sees every packet to the host, knows its own services | an attacker with root on the host can turn it off |
| on the switch | port isolation (a private VLAN on vendor switches) | the host can't change it | coarse: isolated or not, no ports or addresses |

Both together are what most designs end up with.

### Port isolation on a Linux bridge

A bridge port with `isolated on` can only send to, and receive from, ports that are **not**
isolated. Mark every server port isolated, and leave the trunk to the router normal. Each server
still reaches its gateway, but never another server directly, not even with ARP. On Cisco and
Juniper switches the same idea is a **private VLAN**: isolated ports and a promiscuous uplink.

Why not simply give every server its own VLAN? Cisco's description of private VLANs, Request for
Comments (RFC) 5517, answers that with a number. The 802.1Q VLAN ID is 12 bits wide, which allows at
most 4094 VLANs, so one VLAN per user caps a network at 4094 users.

The motivating case was a hosting provider's server farm on one big VLAN, where any server that
learns a neighbor's Media Access Control (MAC) address can reach it directly, without passing the
Layer 3 firewall. A compromised server becomes a launch pad against the rest of the farm
([RFC 5517 §1 and §1.1](https://www.rfc-editor.org/rfc/rfc5517.html#section-1)).

Isolation keeps one subnet and one VLAN, and still makes every server's only neighbor the gateway.
The cost is that servers which do need to talk must now go through the router and its policy.

<details class="deeper"><summary>Going deeper: private VLANs on hardware switches</summary>

A private VLAN splits one VLAN into a **primary** VLAN and **secondary** VLANs, all sharing one
Internet Protocol (IP) subnet. RFC 5517 describes it. Ports get one of three
roles:

| Port type | May talk to |
|---|---|
| promiscuous (the router's port) | every port in the private VLAN |
| isolated | promiscuous ports only |
| community | promiscuous ports and other ports in the same community |

Each domain has exactly one primary VLAN, one isolated secondary VLAN and any number of community
VLANs (RFC 5517 §2.1). Community ports are the middle ground the Linux `isolated` flag lacks: a pair
of database servers in one community can replicate to each other, but not reach the web servers in
another. Because the behavior is tied to the VLAN IDs, switches connected by ordinary trunks apply it
consistently (§3). Linux's per-port flag works inside one bridge only.

Isolation stops frames, not routing. RFC 5517 §5 points out that two isolated hosts in the same
subnet can still reach each other through the router, which needs "proxy-ARP-like" behavior on its
interface to make that work. That's what `proxy_arp_pvlan` provides on Linux, and why the router's
own filter then decides what may pass.
</details>

## Part 1 — The server decides

Two servers in one VLAN talk through the switch, so `r1`'s firewall never sees them. Step through an attack between them, and the defense on the server itself:

```show
title: Lateral movement inside VLAN 20
text: "srv2's SYN never reaches r1, so only srv1 itself can say no. Run srv2 tries srv1 to watch the real SYN arrive at srv1, before and after Task 1."
live: {link: "srv1:eth1", filter: "tcp port 22", color: "#c92a2a"}
start:
  ports:
    sw1:eth3: {text: "srv1: no host fw", tone: warn}
simulate:
  - caption: srv2, compromised, opens SSH on srv1. Same VLAN, so the frame crosses sw1 from eth4 to eth3. r1 never sees it.
    send:
      - {path: [srv2, sw1, srv1], label: "SYN :22", color: "#c92a2a"}
  - caption: srv1 answers. The attacker can now try passwords, or an exploit, on srv1.
    send:
      - {path: [srv1, sw1, srv2], label: "SYN-ACK", color: "#c2255c"}
  - caption: After Task 1, srv1's own input chain accepts SSH only from 192.168.10.0/24. srv2's SYN is dropped on srv1.
    ports: {sw1:eth3: {text: "srv1: host fw", tone: ok}}
    send:
      - {path: [srv2, sw1, srv1], label: "SYN :22", color: "#c92a2a", drop: "srv1 input: policy drop"}
```

**Predict.** Run **srv2 tries srv1** in **Tests**. Then on r1, `conntrack -L | grep -c 192.168.20.11`.
How many of srv2's connections did r1 track?

The test reaches srv1's SSH port, and srv1 answers ping:

```text
srv1 tcp/22
2 packets transmitted, 2 received, 0% packet loss, time 1027ms
rtt min/avg/max/mdev = 0.050/0.054/0.059/0.004 ms
```

None: `grep -c` gives `0`. The attempt went through `sw1` only.

**Task 1.** Give srv1 a host firewall: default deny on input, and each service only from the
clients that need it (staff for SSH and web, the camera for DNS):

```bash on:srv1
nft -f - <<'NFT'
table inet host
delete table inet host
table inet host {
  chain input {
    type filter hook input priority filter; policy drop;
    iif "lo" accept
    ct state invalid drop
    ct state established,related accept
    ip saddr 192.168.10.0/24 tcp dport { 22, 80, 443 } accept
    ip saddr 192.168.30.10 udp dport 53 accept
    icmp type echo-request accept
  }
}
NFT
```

Run **srv2 tries srv1** and **pc1 reaches the servers**. **srv2 tries srv1** now gets no SSH
answer, but its pings still get replies:

```text
srv1 tcp/22: no answer
2 packets transmitted, 2 received, 0% packet loss, time 1022ms
rtt min/avg/max/mdev = 0.066/0.188/0.310/0.122 ms
```

### What happened

srv2's synchronize (SYN) packet reached srv1 exactly as before, and srv1's own input chain dropped
it: the source `192.168.20.11` matches no accept rule. pc1 still gets SSH and web pages, because its
source is in `192.168.10.0/24`.

Ping still answers everyone, because the rule set allows echo requests. That's why the ping lines
show replies: the host firewall is per service, not all-or-nothing. The rule set reads like the
server's job description, which is the point: the owner of a service knows best who may use it.

```quiz
question: "Why didn't r1's inter-VLAN firewall stop srv2's SSH attempt on srv1?"
choices:
  - text: "Both are in VLAN 20, so the traffic is switched by sw1 and never routed through r1"
    correct: true
    why: "East-west traffic inside a VLAN doesn't cross the router, so the router's policy never sees it."
  - text: "r1's staff → servers chain accepts TCP 22"
    why: "That chain is for ingress on eth1.10; srv2's packets never reached r1 at all."
  - text: "conntrack on r1 marked it established"
    why: "r1 tracked nothing for srv2: conntrack -L showed no entry."
```

## Part 2 — The switch keeps the servers apart

### The problem

A host firewall is only as trustworthy as the host. An attacker with root on srv1 can flush its
rules; an attacker on srv2 can still scan srv1's ports that *are* open to it, or poison its ARP
cache. If servers in a zone never need to talk to each other, the switch can make that a fact the
servers can't change.

```show
title: Isolated ports
text: "Isolated ports reach the trunk, never each other. Run srv2 tries srv1 to watch the real ARP on the trunk to r1."
live: {link: "r1:eth1", filter: "ARP"}
start:
  ports:
    sw1:eth3: {text: "isolated", tone: warn}
    sw1:eth4: {text: "isolated", tone: warn}
    sw1:eth1: {text: "trunk", tone: ok}
simulate:
  - caption: srv2 broadcasts an ARP request for srv1. sw1 floods it to the trunk only; eth3 is isolated, like eth4.
    send:
      - {path: [srv2, sw1, r1], label: "ARP who-has .10", color: "#1c7ed6"}
      - {from: sw1, to: srv1, label: "ARP who-has .10", color: "#1c7ed6", at: 0.7, drop: "isolated → isolated"}
  - caption: srv2 asks for its gateway. The trunk isn't isolated, so r1 answers and srv2 can still leave the VLAN.
    send:
      - {path: [srv2, sw1, r1], label: "ping gateway", color: "#e8590c"}
      - {path: [r1, sw1, srv2], label: "reply", color: "#c2255c", at: 1.4}
```

**Predict.** With eth3 and eth4 isolated, srv2 pings srv1 (`192.168.20.10`), an address in its own
subnet. Afterwards, what will srv2's neighbor table say about srv1? And will pc1 and cam1 still
reach srv1?

**Task 2.** Isolate both server ports on sw1:

```bash on:sw1
bridge link set dev eth3 isolated on
bridge link set dev eth4 isolated on
bridge -d link show dev eth3
```

```vendors
ios-xe:
  cmd: |
    interface gigabitethernet 1/0/3
     switchport protected
    interface gigabitethernet 1/0/4
     switchport protected
    show interfaces gigabitethernet 1/0/3 switchport
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-13/configuration_guide/sec/b_1713_sec_9300_cg/configuring_port_based_traffic_control.html
```

```text
1245: eth3@if1246: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
    hairpin off guard off root_block off fastleave off learning on flood on mcast_flood on bcast_flood on mcast_router 1 mcast_to_unicast off neigh_suppress off neigh_vlan_suppress off vlan_tunnel off isolated on locked off mab off mcast_n_groups 0 mcast_max_groups 0
```

On srv2:

```bash on:srv2
ip neigh flush all
ping -c 1 -W 1 192.168.20.10
ping -c 1 -W 1 192.168.20.1
ip neigh
```

```text
192.168.20.10 dev eth1 INCOMPLETE
192.168.20.1 dev eth1 lladdr aa:c1:ab:01:bb:ff REACHABLE
```

### What happened

srv1 is in srv2's own subnet, so srv2 doesn't use the gateway: it ARPs for srv1 directly. Hosts
only send off-subnet traffic to the router. sw1 drops that broadcast at eth3 (isolated to isolated).
So the ARP entry stays `INCOMPLETE`, and the ping never leaves.

The gateway is on the trunk, which isn't isolated, so `192.168.20.1` answers. pc1 and cam1 are
unaffected, since their traffic arrives at srv1 from the trunk.

```quiz
question: "srv2 pings srv1 after Task 2. Where does it fail?"
choices:
  - text: "At sw1: srv2's ARP request for srv1 isn't forwarded from one isolated port to another"
    correct: true
    why: "Without an ARP answer, srv2 never learns srv1's Media Access Control (MAC) address, so the ping isn't sent."
  - text: "At r1: the inter-VLAN firewall drops it"
    why: "srv1 is in srv2's own subnet, so srv2 never sends this traffic to r1."
  - text: "At srv1: its host firewall drops pings from srv2"
    why: "srv1's rules accept every echo request; the ping never gets that far."
```

<details class="deeper"><summary>Going deeper: microsegmentation at scale</summary>

Writing an nftables file per server works for two servers, not hundreds. Larger designs describe
policy by **label** rather than by address, and let software turn labels into rules as machines come
and go. Kubernetes is a public example: a NetworkPolicy's `podSelector` picks the pods it applies to
by label (`role: db`), and the cluster's network plugin enforces it. Creating a NetworkPolicy without
a plugin that implements it has no effect, a reminder to check that a policy is enforced, not only
written. You write and test NetworkPolicy on a real cluster in `platform-kubernetes-network-policy`.
Policy in depth (Cilium's and Calico's own rules, tiers, cluster-wide policy) is in `netpol-primer`.

Whatever the tool, the operational cost is the same as in Part 1: every new application flow needs a
policy change, so the owner of each service has to own its rules.
</details>

## Summary

- Traffic between zones crosses the router's policy. Traffic between two machines in one zone goes
  straight through the switch, so that policy never sees it.
- An attacker with a foothold on one weak machine uses that gap to move sideways to the valuable ones
  next to it.
- Microsegmentation puts a policy as close to each workload as it can go, on the host, on the switch,
  or both.
- A host firewall knows its own services and clients, but an attacker with root on the host can turn
  it off.
- You gave srv1 a default-deny input chain and saw srv2 lose SSH while staff kept it.
- Port isolation is coarse, isolated or not, but the hosts can't change it. Isolated ports reach the
  trunk and never each other.
- With both server ports isolated, srv2's ARP request for srv1 died at the switch, while the gateway
  still answered.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| North-south traffic | enters or leaves a zone, crossing a router or firewall | North-south and east-west |
| East-west traffic | stays between two machines in the same zone | North-south and east-west |
| Lateral movement | using a foothold on one machine to reach the ones next to it | North-south and east-west |
| Microsegmentation | a policy as close to each workload as it can go | Microsegmentation |
| Host firewall | a firewall on the server itself that names who may reach each service | Microsegmentation |
| Port isolation | a switch setting that stops two isolated ports from exchanging frames | Port isolation on a Linux bridge |
| Private VLAN | the same idea on vendor switches: isolated ports and a promiscuous uplink | Port isolation on a Linux bridge |
| Promiscuous, isolated, community | port roles: talks to all; to promiscuous only; to promiscuous and its own community | Private VLANs on hardware switches (fold) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-segmentation-microsegmentation
```

## Security lens

- Host firewalls fail open when an attacker gets root; the isolated port doesn't. Use both, and
  watch for a host's rule set changing (`nft list ruleset` against the file in version control).
- Isolation breaks things that legitimately talk sideways (database replication, clusters). Find them
  before you flip the switch, with flow logs or conntrack on the hosts.
- Detect lateral movement as connection attempts between machines that never talk.
  `security-detection-rules` writes a rule for a close cousin: a scan of the server network from a
  compromised laptop.

## Further consideration

1. Two isolated servers *do* need to talk on one port. You can turn on proxy ARP on r1 so they reach
   each other through it (`net.ipv4.conf.eth1/20.proxy_arp_pvlan`). What does that buy you compared
   with simply not isolating them?
2. In a cloud, security groups are host firewalls the host can't change. Which weakness from the table
   in Concepts does that remove, and which one remains?

## Reference

- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `isolated on` (Part 2)
- [Linux kernel: IP sysctl, proxy_arp_pvlan](https://docs.kernel.org/networking/ip-sysctl.html): private VLAN proxy ARP (Further consideration)
- [RFC 5517](https://www.rfc-editor.org/rfc/rfc5517.html), HomChaudhuri and Foschiano, February 2010: Cisco's private VLANs, isolated and promiscuous ports (Concepts); §1, the 4094-VLAN limit, and §1.1, the shared server-farm VLAN (Concepts); the authors and date (Introduction)
- [United States Senate Commerce Committee: staff report on the 2013 Target breach ("A Kill Chain Analysis")](https://www.commerce.senate.gov/2014/3/rockefeller-staff-report-details-target-s-missed-opportunities-to-stop-massive-data-breach): lateral movement and missing segmentation (Concepts)
- [Kubernetes: Network Policies](https://kubernetes.io/docs/concepts/services-networking/network-policies/): label-based policy (fold)
- [nftables wiki: Simple ruleset for a server](https://wiki.nftables.org/wiki-nftables/index.php/Simple_ruleset_for_a_server): a host firewall (Part 1)
