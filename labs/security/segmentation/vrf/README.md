# VRF segmentation: a routing table per zone

## Introduction

**Recap.** `security-segmentation-vlan-zones`, the first lab of this series, made each Virtual Local
Area Network (VLAN) a zone with a filter between them, and told how forged sources led to Best Current Practice (BCP) 38.
This lab separates the zones by routing instead.

**What a VRF is and the problem it solves.** A Virtual Routing and Forwarding (VRF) instance is a
routing table of its own, and an interface in one VRF only uses that table. A filter is one wrong
rule away from letting the cameras reach everything; a VRF with no route to the staff network can't
forward there at all, whatever the firewall says.

**Where it came from.** The idea came from service providers. Request for Comments (RFC) 4364, the
standard for provider-built Virtual Private Networks (VPNs) (February 2006, Eric C. Rosen of Cisco
and Yakov Rekhter of Juniper, replacing RFC 2547) has each provider-edge router keep a default
forwarding table plus separate "VPN Routing and Forwarding tables". In the typical case each link to
a customer is tied to exactly one VRF, and a packet arriving on it is looked up in that VRF
([RFC 4364 §3](https://www.rfc-editor.org/rfc/rfc4364.html#section-3)).

Linux gained its VRF device in kernel 4.3, released on November 1, 2015, with multi-tenancy as one
use case: each tenant has its own routing tables and needs at least its own default gateway
([Kernel Newbies: Linux 4.3](https://kernelnewbies.org/Linux_4.3)).

**Where this lab fits.** The second of three labs in the segmentation series. You put the camera
VLAN in a VRF, find the kernel detail that would undo it, and leak only the routes needed.
`security-segmentation-microsegmentation`, next, separates machines that share one VLAN.

## Before you start

- The lab before this one, on Virtual Local Area Networks (VLANs) as zones: r1's zones map, its drop
  policy and the zone pairs for staff, servers and cameras. This lab changes that map.
- How a router looks up a route: the longest matching prefix, connected and static routes, and the
  default route.

## Scenario

The cameras are filtered at `r1`, but they still share its routing table: one wrong rule, and they
reach everything. Some sites want a stronger wall, where the cameras have *no route* to the rest of
the office, and only a short, deliberate list of exceptions. In this lab you put VLAN 30 in a
Virtual Routing and Forwarding (VRF) instance of its own. You find the one kernel detail that would
quietly undo it. Then you leak the three routes the cameras and staff need: two into the VRF, one out.

| Node | VLAN | Address | r1 interface | r1 routing table after this lab |
|---|---|---|---|---|
| `pc1` | 10 staff | `192.168.10.10` | eth1.10 | main |
| `srv1` | 20 servers | `192.168.20.10`, the Domain Name System (DNS) server | eth1.20 | main |
| `srv2` | 20 servers | `192.168.20.11` | eth1.20 | main |
| `cam1` | 30 cameras | `192.168.30.10` | eth1.30 | **VRF `iot`, table 30** |

## Concepts for this lab

### Filtering versus routing separation

`security-segmentation-vlan-zones` separated the zones with a *filter*: every zone could route to
every other, and a rule said no. A **VRF** separates them by *routing*. Each VRF has its own
routing table, and an interface in one VRF only uses that table. If table 30 has no route to `192.168.10.0/24`, a packet from the
cameras can't be forwarded there, whatever the firewall says. It's the difference between a locked
door and no door.

Service providers use VRFs to keep customers apart on one router (`mpls-l3vpn`), and data centers
use them to keep tenants apart. The routing-fundamentals module showed VRF-lite for overlapping
addresses (`routing-vrf-lite`); here it is a security boundary.

The idea came from service providers: a provider's edge router keeps a default forwarding table plus
a separate one per customer, and looks a packet up in the table its link is tied to (Request for
Comments (RFC) 4364, [§3](https://www.rfc-editor.org/rfc/rfc4364.html#section-3)). The Introduction tells
how it reached Linux.

What the Linux design buys is described in the kernel's own documentation. A VRF affects only Layer
3 and above, so Layer 2 tools such as the Link Layer Discovery Protocol (LLDP) keep running once,
not once per VRF. Higher-priority policy rules can still override the VRF's rules for specific
traffic, and VRFs can sit inside network namespaces
([Linux kernel: VRF](https://docs.kernel.org/networking/vrf.html)).

The cost is that the separation lives in a rule list and a table: one wrong rule above the VRF's
rule, or a missing default route in the table, quietly lets traffic fall through to another table.
Part 1's "What if you forget the unreachable default?" shows the second.

### A Linux VRF

A Linux VRF is a network device (`ip link add iot type vrf table 30`) tied to a kernel routing
table. Interfaces you attach to it (`ip link set eth1.30 master iot`) take their connected routes
into table 30. A policy rule, `l3mdev-table`, sends lookups for packets from those interfaces to that
table.

```mermaid
flowchart TD
  P[packet ingress on eth1.30] --> L{"lookup in table 30 (VRF iot)"}
  L -- route found --> F[forward]
  L -- no route --> U{unreachable default in table 30?}
  U -- yes --> D[drop, ICMP unreachable to the sender]
  U -- no --> M[lookup continues in table main: the wall leaks]
```

The trap is the last box. The kernel tries its rule list in order (`ip rule`), and when a table has
no matching route, it moves on to the next rule, which is the main table. The kernel's VRF
documentation says to add an `unreachable default` with the highest metric to every VRF table, so a
lookup always ends there.

```show
title: Two routing tables in one router
text: "Which table r1 reads depends on the ingress interface. Run pc1 reaches the servers and cam1 tries the servers to watch the real tagged frames on the trunk."
live: {link: "r1:eth1", filter: "802.1Q"}
start:
  ports:
    sw1:eth5: {text: "VLAN 30 · VRF iot", tone: warn}
simulate:
  - caption: pc1's packet to srv1 arrives on eth1.10, in the main table. r1 finds 192.168.20.0/24 there and forwards it.
    send:
      - {path: [pc1, sw1, r1, sw1, srv1], label: "main table", color: "#2b8a3e"}
  - caption: cam1's packet to pc1 arrives on eth1.30, enslaved to VRF iot. r1 looks only in table 30, which has no route to 192.168.10.0/24, and the unreachable default answers.
    send:
      - {path: [cam1, sw1, r1], label: "table 30", color: "#c92a2a", drop: "no route in VRF iot"}
```

```show
title: VRF iot's own table, and two lookups in it
text: "Step through table 30 on r1, from this lab's runs: what Task 1 leaves in it, what a lookup finds with and without the unreachable default, and the two routes Task 2 leaks in."
simplifies: "Only table 30 is drawn; r1's main table, which holds every other VLAN, is left out. Task 2's rows are from FRR's show ip route vrf iot, trimmed to the prefix and next hop; the local /32 route is left out."
scene: {type: table, from: "security-segmentation-vrf, Tasks 1 and 2 on r1 (README sample output)"}
tables:
  "table 30 (VRF iot)":
    columns: [where to (prefix), goes to, kind]
    rows:
      - [default, "unreachable, metric 4278198272", "last resort (unreachable)"]
      - [192.168.30.0/24, dev eth1.30, cameras' own net (connected)]
  "ip route get … vrf iot":
    columns: [asked for, answer]
    rows: []
simulate:
  - caption: "After Task 1, table 30 holds only the cameras' own network and an unreachable default with the highest metric. Packets that arrive on eth1.30 are looked up here and nowhere else."
    mark: {"table 30 (VRF iot)": {default: info}}
  - caption: "A camera's packet to pc1, 192.168.10.10: table 30 has no route to it, so the lookup ends at the unreachable default. RTNETLINK answers: Host is unreachable."
    tables: {"ip route get … vrf iot": {set: [["192.168.10.10 (pc1)", "Host is unreachable"]]}}
    mark: {"ip route get … vrf iot": {"192.168.10.10 (pc1)": ok}}
  - caption: "Delete the default and ask again. The lookup finds nothing in table 30, falls through to the main table, and comes back with dev eth1.10: the camera could reach the staff VLAN."
    tables:
      "table 30 (VRF iot)": {del: [default]}
      "ip route get … vrf iot": {set: [["192.168.10.10 (pc1)", "dev eth1.10 src 192.168.30.1"]]}
    mark: {"ip route get … vrf iot": {"192.168.10.10 (pc1)": bad}}
  - caption: "With the default back, the lookup stays inside the VRF again. Without it, ip route show listed only the cameras' network and looked isolated; only ip route get showed the way out."
    tables:
      "table 30 (VRF iot)": {set: [[default, "unreachable, metric 4278198272", "last resort (unreachable)"]]}
      "ip route get … vrf iot": {set: [["192.168.10.10 (pc1)", "Host is unreachable"]]}
    mark: {"ip route get … vrf iot": {"192.168.10.10 (pc1)": ok}}
  - caption: "Task 2 leaks two routes in, each with nexthop-vrf default: srv1's /32 (via 192.168.20.10) for DNS, and the staff /24 so replies to pc1 get back. FRR shows them as S, with (vrf default)."
    tables: {"table 30 (VRF iot)": {set: [["192.168.10.0/24", "eth1.10 (vrf default)", "staff, leaked (static)"], ["192.168.20.10/32", "eth1.20 (vrf default)", "srv1 only, leaked (static)"]]}}
    mark: {"table 30 (VRF iot)": {"192.168.10.0/24": info, "192.168.20.10/32": info}}
  - caption: "srv2, 192.168.20.11, was never leaked, so a camera's ping to it still ends at the unreachable default: From 192.168.30.1 Destination Host Unreachable."
    mark: {"table 30 (VRF iot)": {default: ok}}
```

<details class="deeper"><summary>Going deeper: the rule list, and programs inside a VRF</summary>

`ip rule` shows the order in which the kernel tries tables. The VRF documentation says the kernel
adds an `l3mdev-table` rule, with preference 1000, when the first VRF device is created. It sends
lookups for packets whose interface is in a VRF to that VRF's table. Rules with a lower preference
number, such as policy-routing rules, are tried first and can override VRF routing.

A lookup that finds no route in a table moves on to the next rule, down to the main table. That's
the fall-through the unreachable default stops. The documentation's metric `4278198272` keeps that
default last, so a routing protocol can still install a real default. FRRouting (FRR) shows it as
distance 255, metric 8192, as in Task 2's output.

The VRF also scopes r1's own programs. An application works inside a VRF by binding its socket to the
VRF device (`SO_BINDTODEVICE`). Listening sockets in the default VRF don't accept connections that
arrive in a VRF unless `net.ipv4.tcp_l3mdev_accept` (or `udp_l3mdev_accept`) is turned on; both are
off by default. So a management service can be kept out of a zone simply by not binding it there.
</details>

### Route leaking

Real zones need a few exceptions: cameras need DNS from srv1, and staff need the camera's web
page. **Route leaking** puts a specific route from one table into another. In FRRouting (FRR), a
static route inside `vrf iot` with `nexthop-vrf default` says "for this prefix, use this next hop,
but in the default VRF". Both directions need a route. A request that gets there, with an answer
that can't come back, is still a broken connection.

## Part 1 — A table of their own

In this Part the camera VLAN moves into a routing table of its own. Step through what that does to a camera's DNS query:

```show
title: The cameras lose their routes
text: "See it before you build it in Task 1. After Task 1, run echo q | socat -T2 - UDP:192.168.20.10:53 on cam1 to watch the query and r1's answer on the trunk."
live: {link: "r1:eth1", filter: "vlan and (udp port 53 or icmp)"}
start:
  ports:
    r1:eth1: {text: "one table", tone: info}
simulate:
  - caption: cam1 asks srv1 for a name. r1 looks up 192.168.20.10 in the main table and routes it, and the firewall's cameras → servers pair accepts it.
    send:
      - {path: [cam1, sw1, r1, sw1, srv1], label: "DNS query", color: "#e8590c"}
  - caption: After Task 1, eth1.30 belongs to VRF iot. Table 30 holds only 192.168.30.0/24 and an unreachable default.
    ports: {r1:eth1: {text: "VRF iot = table 30", tone: warn}}
  - caption: The same query now finds no route. r1 drops it and tells cam1 the host is unreachable; the firewall never sees it.
    send:
      - {path: [cam1, sw1, r1], label: "DNS query", color: "#c92a2a", drop: "no route in table 30"}
```

**Predict.** Once eth1.30 is in VRF `iot`, will pc1 still open cam1's web page? Think about the
reply, not only the request.

**Task 1.** Create VRF `iot` on r1, attach eth1.30 to it, and end its table with an unreachable
default:

```bash on:r1
ip link add iot type vrf table 30
ip link set iot up
ip link set eth1.30 master iot
ip route add unreachable default metric 4278198272 vrf iot
ip -br link show master iot
ip route show vrf iot
```

```vendors
junos:
  cmd: show route instance
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos12.2/topics/reference/command-summary/show-route-instance.html
ios-xe:
  cmd: |
    vrf definition iot
     address-family ipv4
     exit-address-family
    interface GigabitEthernet1.30
     vrf forwarding iot
    show ip route vrf iot
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9400/software/release/17-18/configuration_guide/rtng/b_1718_rtng_9400_cg/configuring_vrf_lite.html
```

```text
eth1.30@eth1     UP             aa:c1:ab:01:bb:ff <BROADCAST,MULTICAST,UP,LOWER_UP>
unreachable default metric 4278198272
192.168.30.0/24 dev eth1.30 proto kernel scope link src 192.168.30.1
```

From cam1, `ping -c 1 -W 1 192.168.20.10`; from pc1, `curl -s -m 3 http://192.168.30.10/`.

cam1's ping gets an answer from r1, not from srv1:

```text
From 192.168.30.1 icmp_seq=1 Destination Host Unreachable
```

pc1's `curl` gets no page.

### What happened

Table 30 knows only the cameras' own network. So every packet from cam1 to another VLAN hits the
unreachable default, and r1 answers with an Internet Control Message Protocol (ICMP) "unreachable".

pc1's request doesn't even get there. The connected route for `192.168.30.0/24` moved into table 30
with the interface, so the main table has no route to the cameras. The answer to the Predict is no:
staff lost the camera too.

### What if you forget the unreachable default?

Delete it and ask the kernel where a camera's packet to pc1 would go:

```bash on:r1
ip route del unreachable default metric 4278198272 vrf iot
ip route get 192.168.10.10 vrf iot
ip route add unreachable default metric 4278198272 vrf iot
```

```text
192.168.10.10 dev eth1.10 src 192.168.30.1 uid 0
    cache
```

Without it, the lookup found nothing in table 30, fell through to the main table, and found eth1.10.
The VRF looked isolated in `ip route show vrf iot` and wasn't. With the default back,
`ip route get` answers `RTNETLINK answers: Host is unreachable`.

```quiz
question: "Why does a Linux VRF table need an unreachable default with the highest metric?"
choices:
  - text: "When the VRF table has no route, the lookup falls through to the next rule, the main table"
    correct: true
    why: "The kernel tries its policy rules in order; the unreachable default ends the lookup inside the VRF."
  - text: "Without a default route the VRF interface stays down"
    why: "eth1.30 stays up either way; a route never changes an interface's state."
  - text: "The firewall needs it to match the VRF's packets"
    why: "nftables matches on interfaces and addresses, not on routes; the default is about the routing lookup."
```

## Part 2 — Leaking only what's needed

### The problem

Cameras need DNS from srv1, and staff need the cameras' web pages. Leaking the whole main table
into the VRF would undo the point. Leak the smallest routes that make those two flows work, in both
directions, and let the firewall still decide the ports.

```show
title: Two leaks, both ways
text: "Each flow needs a route there and a route back. Run the three flows from the text to watch the real tagged frames on the trunk."
live: {link: "r1:eth1", filter: "802.1Q"}
start:
  ports:
    r1:eth1: {text: "VRF iot + 3 leaks", tone: ok}
simulate:
  - caption: cam1 to srv1, DNS. Table 30 now has 192.168.20.10/32 pointing into the default VRF. srv1's answer finds 192.168.30.0/24 in main, pointing into iot.
    send:
      - {path: [cam1, sw1, r1, sw1, srv1], label: "DNS query", color: "#e8590c"}
      - {path: [srv1, sw1, r1, sw1, cam1], label: "DNS answer", color: "#c2255c", at: 1.6}
  - caption: cam1 to srv2. Only srv1's /32 was leaked, so table 30 has no route; r1 answers unreachable.
    send:
      - {path: [cam1, sw1, r1], label: "ping srv2", color: "#c92a2a", drop: "no route"}
  - caption: pc1 opens cam1's page. Main has the leak into iot; table 30 has 192.168.10.0/24 back; the staff → cameras pair accepts TCP 80.
    send:
      - {path: [pc1, sw1, r1, sw1, cam1], label: "SYN :80", color: "#e8590c"}
```

**Predict.** After the leaks, the cameras' DNS packets enter the forward hook. The zones map has the
key `"eth1.30" . "eth1.20"`. Will it still match?

**Task 2.** Leak the routes with FRR static routes, in vtysh (FRR's shell) on r1:

```on:r1
configure terminal
vrf iot
 ip route 192.168.20.10/32 192.168.20.10 nexthop-vrf default
 ip route 192.168.10.0/24 eth1.10 nexthop-vrf default
exit-vrf
ip route 192.168.30.0/24 eth1.30 nexthop-vrf iot
end
show ip route vrf iot
```

```vendors
ios:
  cmd: |
    ip route vrf iot 192.168.20.10 255.255.255.255 GigabitEthernet1.20 192.168.20.10
    ip route vrf iot 192.168.10.0 255.255.255.0 GigabitEthernet1.10
    ip route 192.168.30.0 255.255.255.0 GigabitEthernet1.30
  doc: https://www.cisco.com/c/en/us/support/docs/multiprotocol-label-switching-mpls/multiprotocol-label-switching-vpns-mpls-vpns/47807-routeleaking.html
junos:
  cmd: |
    set routing-instances iot routing-options static route 192.168.20.10/32 next-table inet.0
    set routing-instances iot routing-options static route 192.168.10.0/24 next-table inet.0
    # the way back into iot is shared with a rib-group, as in this example
  doc: https://networkingdocs.hpe.com/documentation//en_US/junos12.3/topics/example/virtual-router-srx-use-case-edu-configuring.html
```

```text
K>* 0.0.0.0/0 [255/8192] unreachable (ICMP unreachable), weight 1, 00:00:05
S>* 192.168.10.0/24 [1/0] is directly connected, eth1.10 (vrf default), weight 1, 00:00:02
S>* 192.168.20.10/32 [1/0] via 192.168.20.10, eth1.20 (vrf default), weight 1, 00:00:02
C>* 192.168.30.0/24 is directly connected, eth1.30, weight 1, 00:00:06
L>* 192.168.30.1/32 is directly connected, eth1.30, weight 1, 00:00:06
```

If the two `S` routes aren't listed yet, run `show ip route vrf iot` again a second later. In this
lab's test run, the `show` in the same session as the configuration sometimes came before staticd
had installed them.

Now try cam1's DNS query (`echo q | socat -T2 - UDP:192.168.20.10:53`). It gets no answer, so the
answer to the Predict is no. For packets that arrive on an interface in a VRF, the forward hook sees
the **VRF device** as the ingress interface. So the key is `"iot" . "eth1.20"`. Fix the map in
r1's shell:

```bash on:r1
nft delete element inet seg zones '{ "eth1.30" . "eth1.20" }'
nft add element inet seg zones '{ "iot" . "eth1.20" : jump cameras_to_servers }'
nft list map inet seg zones
```

From cam1: `echo q | socat -T2 - UDP:192.168.20.10:53` and `ping -c 1 -W 1 192.168.20.11`; from pc1,
`curl -s -m 3 http://192.168.30.10/`. cam1's query to srv1 is answered, and its ping to srv2 still
gets r1's "unreachable":

```text
srv1 udp/53
From 192.168.30.1 icmp_seq=1 Destination Host Unreachable
```

### What happened

Three static routes made two flows possible: srv1's /32 and the staff /24 inside `iot`, and the
cameras' /24 in the default VRF. FRR marks each with `(vrf default)` or `nexthop-vrf`. srv2 was
never leaked, so it stays unreachable, even though the firewall would drop it anyway: two
independent walls.

The ingress-interface change is the trap worth remembering. A firewall written before the VRF
existed silently stops matching once interfaces move into it. Staff → cameras kept working because
its egress interface is still eth1.30, the interface inside the VRF.

```quiz
question: "After eth1.30 moved into VRF iot, which ingress interface name does r1's forward hook see for cam1's packets?"
choices:
  - text: "iot, the VRF device"
    correct: true
    why: "Packets received on a VRF's interfaces are handled as if they arrived on the VRF device, so zone keys must use iot."
  - text: "eth1.30, as before"
    why: "That's why the old map element stopped matching and the DNS query was dropped."
  - text: "eth1, the trunk"
    why: "The VLAN subinterface already replaced eth1 before the VRF existed; the VRF replaces eth1.30 in turn."
```

```quiz
question: "pc1 reaches cam1 only when both leaks exist. Why isn't the main table's leak enough?"
choices:
  - text: "cam1's reply is looked up in table 30, which also needs a route to 192.168.10.0/24"
    correct: true
    why: "Every flow needs a route in each direction; the reply starts inside the VRF."
  - text: "The firewall drops replies that cross a VRF"
    why: "Replies are established and accepted; the firewall doesn't know about VRF boundaries."
  - text: "FRR only installs leaks in pairs"
    why: "Each static route is installed on its own; you have to write both."
```

<details class="deeper"><summary>Going deeper: which interface each netfilter hook sees in a VRF</summary>

The kernel documentation says packets from an enslaved interface are "switched to the VRF device in
the IPv4 and IPv6 processing stacks", and that prerouting rules can still see the real ingress
interface. What this lab shows:

| Hook | Ingress interface seen for cam1's packet | Source |
|---|---|---|
| prerouting | `eth1.30` | kernel VRF documentation |
| forward | `iot` | Part 2 of this lab: the zones map needed `"iot" . "eth1.20"` |

So the anti-spoofing rule from `security-segmentation-vlan-zones`, at prerouting, can keep naming
`eth1.30`, while forward-chain rules must name `iot`. The kernel documentation says a capture on the
VRF device (`tcpdump -i iot`) sees "all packets into and out of the VRF as a whole"; compare it with
a capture on `eth1.30` if you want to see exactly which packets appear on which device.

Overlapping addresses add one more trap. If two VRFs both use `10.0.0.0/24`, flows in each can look
identical to conntrack. A conntrack **zone** keeps their entries apart: `ct zone set 30` in a
prerouting chain at `raw` priority, because the zone must be set before the conntrack lookup (nft(8)).
</details>

## Summary

- A filter says no to a packet that could be routed. A VRF takes the route away, so there is nothing
  to say no to.
- Each VRF has its own routing table, and an interface in a VRF uses only that table.
- On Linux, a lookup that finds nothing in the VRF's table falls through to the main table. An
  unreachable default with the highest metric ends the lookup inside the VRF.
- You deleted that default and saw the kernel find a way from the cameras to the staff VLAN, although
  the VRF's table still looked isolated.
- Route leaking puts single routes from one table into another. Every flow needs one in each
  direction, because the reply is looked up too.
- You leaked three routes: srv1's and the staff network into the VRF, and the cameras' network out of
  it. srv2 stayed unreachable.
- After an interface moves into a VRF, the forward hook sees the VRF device as the ingress interface,
  so firewall rules written before the move stop matching.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| VRF | a separate routing table with the interfaces that use it | Filtering versus routing separation |
| VRF device | the Linux network device that ties attached interfaces to one kernel routing table | A Linux VRF |
| Policy rule | an entry in the kernel's ordered list that says which routing table to try | A Linux VRF |
| Fall-through | a lookup that finds no route in one table and goes on to the next | A Linux VRF |
| Unreachable default | a last-resort route that ends the lookup with an error instead of a next hop | A Linux VRF |
| Route leaking | putting a specific route from one table into another | Route leaking |
| Main table | the default VRF's routing table, where the other VLANs stay | A Linux VRF |
| Conntrack zone | a label that keeps the entries of overlapping addresses apart | Which interface each netfilter hook sees in a VRF (fold) |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-segmentation-vrf
```

## Security lens

- A VRF without an unreachable default isolates nothing; audit with `ip route get <address> vrf iot`
  for an address that should be out of reach.
- Every leaked route is a hole in the wall. Keep the list short and reviewed, and keep the firewall
  in front of it, as here.
- An attacker on a camera can still attack other cameras in VLAN 30: a VRF, like a VLAN, says
  nothing about traffic inside the zone. That is `security-segmentation-microsegmentation`.

## Further consideration

1. With many zones, static leaks don't scale. How do route targets in a Border Gateway Protocol
   (BGP) and Multiprotocol Label Switching (MPLS) Layer 3 Virtual Private Network (L3VPN)
   (`mpls-l3vpn`) give you the same "import only these routes" control?
2. Is a VRF a security boundary you'd defend to an auditor, given that one router runs both tables?
   What would make it stronger?

## Reference

- [Linux kernel: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html): VRF devices, `l3mdev` rules, the unreachable default, and netfilter seeing the VRF device (Parts 1–2)
- [FRR: Static routing, VRF and nexthop-vrf](https://docs.frrouting.org/en/latest/static.html): `ip route … nexthop-vrf` (Part 2)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `ct zone set` before the conntrack lookup (fold)
- [ip-vrf(8)](https://man7.org/linux/man-pages/man8/ip-vrf.8.html): `ip route show vrf`, `ip route get … vrf` (Part 1)
- [RFC 4364 §3: BGP/MPLS IP Virtual Private Networks (VPNs)](https://www.rfc-editor.org/rfc/rfc4364.html#section-3), Rosen and Rekhter, February 2006: VRFs as separate forwarding tables in provider-edge routers, one per attachment circuit in the typical case (§3.1) (Concepts, Introduction)
- [Kernel Newbies: Linux 4.3](https://kernelnewbies.org/Linux_4.3), §1.9: the VRF device, released November 1, 2015, for multi-tenancy (Introduction)
- [Linux kernel: VRF](https://docs.kernel.org/networking/vrf.html), "The VRF Device": Layer 3 only, rules of higher priority, nesting in namespaces (Concepts)
