# Hybrid cloud troubleshooting: four tickets after a busy week

## Introduction

**Where the module stands.** `cloud-hybrid-primer` told why a data center and a Virtual Private Cloud (VPC)
are joined at all, and how the Virtual Private Network (VPN) and the private circuit came to be. The series
`cloud-hybrid-dc` then built both on one network: a VPN with two tunnels, two Direct Connect circuits with one
Border Gateway Protocol (BGP) session each, and the preferences between them.

**The problem it solves.** A hybrid link has two ends, and only one of them is yours: in a real cloud the provider's router
is one you never log in to, as `cloud-hybrid-primer` put it. When something stops working, you have your own
router, the settings the provider publishes, and the method of checking one layer at a time. This lab
practices that method on tickets, the way a network team receives them.

**Where this lab fits.** This is the last lab of the module "VPN and private circuits". It runs on the
network the series `cloud-hybrid-dc` built (`vpn-two-tunnels`, `vpn-failover`, `direct-connect`,
`dx-vpn-backup`, `dx-traffic-engineering`), so finish those first.

## Before you start

- `cloud-hybrid-dc-vpn-two-tunnels` and `cloud-hybrid-dc-vpn-failover`: the VPN, its two tunnels and how they fail over.
- `cloud-hybrid-dc-direct-connect`: a virtual interface on the wire, its 802.1Q tag, its BGP session with Message Digest 5 (MD5) authentication, and Bidirectional Forwarding Detection (BFD).
- `cloud-hybrid-dc-dx-vpn-backup` and `cloud-hybrid-dc-dx-traffic-engineering`: the circuits first, the VPN as backup, location 1 as the primary.

## Scenario

Kestrel Water's billing application runs in a VPC, `vpc-app` (`10.20.0.0/16`), attached to a transit gateway. The meter-reading database stays in the data center, on the Local Area Network (LAN) `192.168.10.0/24`. Three links join them, as the series `cloud-hybrid-dc` built them: a site-to-site VPN with two tunnels from `onprem1`, and two Amazon Web Services (AWS) Direct Connect circuits from `onprem2`, location 1 the primary and location 2 the backup. The last ten days were busy: a circuit outage at both locations, work in the colocation facility, a change window on `onprem2`, changes to the cloud's code, and a new platform moving into the cloud. This morning four tickets are waiting. Work them in order: each one can hide the next.

| Node | Role | Addresses | Autonomous system (AS) |
|---|---|---|---|
| `ctl` | you: OpenTofu in `/root/cloud`, `cloud-show`, `vpn-config`, the virtual interface (VIF) files in `/root/cloud/dx` | `10.250.0.10` (provider control network) | |
| `api` | the cloud's Application Programming Interface (API): moto and cloudsync | `10.250.0.5` | |
| `hub` | transit gateway `tgw`, route table `tgw-rt` (a virtual routing and forwarding (VRF) table on `hub`) | VPN endpoints `203.0.113.11`, `203.0.113.13`; `10.255.101.1` to `dx1`, `10.255.102.1` to `dx2` | 64512 |
| `vrouter`, `app1` | the VPC's router and its virtual machine | `app1` `10.20.1.10`, serves "hello from app1" on port 80 | |
| `meter1` | the meter-data platform's first server, in `vpc-app`'s second range `10.21.0.0/16` | `10.21.1.10`, serves "hello from meter1" on port 80 | |
| `inet1`, `inet2` | two paths through the Internet | | |
| `dx1`, `dx2` | the cloud's routers at Direct Connect locations 1 and 2 | `169.254.101.1/30`, `169.254.102.1/30` on the circuit | 64512 inside, 64513 to you |
| `onprem1` | the VPN router, the customer gateway | `198.51.100.10`; tunnels `169.254.10.2`, `169.254.10.6`; LAN `192.168.10.1`; `192.168.255.0` to `onprem2` | 65010 |
| `onprem2` | the circuit router | `eth1` to `dx1`, `eth2` to `dx2`; `192.168.255.1` to `onprem1` | 65010 |
| `lan1` | the meter-reading database server | `192.168.10.10` | |

| Ticket | Reported by | Text |
|---|---|---|
| 1 | the network operations center | "Location 1's circuit has been down since the facility moved our cross-connect to a new patch panel last night. The facility says the new cross-connect tests clean and the light levels are good. Billing still works, over the VPN." |
| 2 | the network operations center | "Location 2's circuit never came back after Monday's change window on `onprem2`. The port is up on both ends." |
| 3 | the billing team | "Since the circuits came back, the reports we pull from the meter-reading database are as slow as during the outage. Our uploads to it are fast again. The network dashboards show the VPN tunnels busy with traffic toward the data center." |
| 4 | the meter-data team | "The meter-data platform went live in the cloud on Monday: `10.21.0.0/16`, first server `meter1` (`10.21.1.10`). Billing reaches it, but only over the VPN: the dashboards show the tunnels carrying our traffic from the data center while the circuits carry everything else. Nothing is down." |

Each ticket's check tells you when it is fixed. A fix should leave the rest as the series left it: VPN tunnels up as the backup, location 1 the primary, location 2 the backup.

## Concepts for this lab

### Work up the layers, one circuit at a time

A circuit that carries no routes can fail at any layer, and each layer depends on the one below. Check them in order, and stop at the first one that fails: everything above it is a consequence.

| Layer | The question | Where to look in this lab |
|---|---|---|
| port | Is the port up, with a carrier? | `ip -br link` on `onprem2`, and on the cloud's router (`dx1`, `dx2`) |
| 802.1Q | Does each end send and accept the same virtual LAN (VLAN) tag? | `ip -d link show <subinterface>` on both ends; the VIF file on `ctl` |
| addressing | Does the other end's address answer the Address Resolution Protocol (ARP), and a ping? | `ip neigh show dev <subinterface>`, `ping` |
| BFD | Do the two ends hear each other's BFD control packets? | `show bfd peers` |
| Transmission Control Protocol (TCP) and BGP | Does the session reach `Established`, and does it carry routes? | `show bgp summary`, `show bgp neighbors <address>` |
| routes | Which route does each router use, and where does it come from? | `show ip route`, `show bgp ipv4 unicast <prefix>` |

Two habits make this quick. Compare every value against the source of truth, here the VIF files on `ctl` (what AWS's console would show), not against memory or a colleague's notes. And read both ends: in this lab you may log in to `dx1` and `dx2` too, which a real provider never allows, but whose logs are what the provider's support desk would read to you.

### Reading a VLAN subinterface on Linux

On Linux, a VLAN subinterface is a device of its own, stacked on a port (ip-link(8)). `ip -d link show <device>` prints one block per device; three parts of it matter on a circuit:

| What `ip -d link` shows | What it tells you |
|---|---|
| `<device>@<port>` on the first line | the port the subinterface rides on |
| `state UP` and `LOWER_UP` | the device is up, and the port below it has a carrier |
| `vlan protocol 802.1Q id <tag>` | the 802.1Q tag on every frame it sends, and the only tag it accepts |

On a Direct Connect VIF the tag is "between 1 and 4094" and can't be changed once the VIF exists (AWS, *Direct Connect virtual interfaces*), so it is your side that must match what the VIF file says, field by field. Frames with any other tag are not for that VIF, and the provider's router drops them without a word.

### How a BGP session can stop

Why TCP at all? BGP has run on a reliable transport since its first version, and the current specification, Request for Comments (RFC) 4271, gives the reason: TCP "eliminates the need to implement explicit update fragmentation, retransmission, acknowledgement, and sequencing" ([RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3)). The trade-off is that a BGP session can only be as healthy as the TCP connection under it.

<details class="deeper"><summary>Going deeper: BGP's transport since 1989</summary>

RFC 1105, BGP's first specification (June 1989; its authors are in the Introduction of `cloud-hybrid-primer`), put BGP on "a reliable transport level protocol" ([RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html#section-1)). The current specification, RFC 4271, is from January 2006.

</details>

A BGP session runs over TCP port 179. Where it stops says a lot (RFC 4271 §8):

- `Active` or `Connect`, and the other end's address doesn't answer a ping: the path below BGP is broken. Go down a layer.
- `Active` or `Connect` while the path works: the TCP connection doesn't open. With TCP MD5 authentication (RFC 2385), a segment with a wrong or missing digest is dropped by the receiver's kernel, before BGP sees anything, so BGP logs nothing on either end; the kernel of the end that drops it may log it (`dmesg`).
- The connection opens, then a NOTIFICATION closes it: BGP itself refused something, such as the AS number in the BGP OPEN Message (OPEN), the first message each end sends. `show bgp neighbors <address>` shows the last error.
- `Established` with no routes received: policy on one end filters them.

BFD runs beside BGP, over the User Datagram Protocol (UDP) to the same neighbor, and needs only the path: so a BFD session that is up beside a BGP session that isn't says the path works.

### Where a transit gateway's routes come from

A transit gateway route table holds three kinds of route: *static* routes you create, *propagated* routes learned from attachments, and *system* routes for 1:1 network address translation (NAT) (AWS, *How AWS Transit Gateway works*). AWS evaluates them in this order:

1. The most specific route for the destination.
2. For the same prefix from different attachment types: static routes first, then system routes, prefix-list-referenced routes, VPC-propagated routes, Direct Connect gateway-propagated routes, Transit Gateway Connect-propagated routes, Site-to-Site VPN over private Direct Connect-propagated routes, then Site-to-Site VPN-propagated routes, and the rest after them.
3. For the same prefix from the same attachment type, BGP attributes: the shorter AS path, then the lower multi-exit discriminator (MED).

On `hub`, the lab's transit gateway, each kind is visible as its source in FRR's routing table (`show ip route vrf tgw-rt`). Routes the API holds (the VPC's propagated range, and static routes) are written into the VRF by the cloud's agents (cloudsync, and the lab's own script for what cloudsync doesn't cover), as kernel routes, `K`. Routes learned from the VPN and from the Direct Connect gateway are BGP routes, `B`.

FRR prefers a kernel route to a BGP route for the same prefix, the same way round as AWS's order; `tail /var/log/cloudsync.log` on `hub` shows which API object each kernel route comes from. On `ctl`, `cloud-show` lists what the API holds for the transit gateway.

## Part 1 — Ticket 1: location 1 stays dark

**Why.** A circuit is a chain of things owned by different people: your router, a patch panel and cross-connect in the facility, the provider's router. "The cross-connect tests clean" tells you about one link of the chain. Your job is to find the first layer that doesn't work, from both ends.

**Where to look.** Start on `onprem2`, and repeat each step on `dx1`:

```bash on:onprem2
ip -br link show
ip -d link show eth1.101
ip neigh show dev eth1.101
ping -c 2 169.254.101.1
```

```on:onprem2
show bfd peers brief
show bgp ipv4 unicast summary
```

```bash on:ctl
cat /root/cloud/dx/vif-dc-1.txt
```

- `ip -d link show`: `-d` (details) adds the device's type-specific settings, for a VLAN device its protocol and tag.
- `ip neigh show dev eth1.101`: the ARP entries on the subinterface. `FAILED` or `INCOMPLETE` means the ARP request got no answer.

```show
title: Up the layers of one circuit
text: Step through the checks on onprem2–dx1, from the port up. Each answer is yours to fill in.
simplifies: One circuit and one VIF are drawn; the answers are left as questions, as in the lab.
stage:
  nodes:
    onprem2: {at: [80, 120], kind: router, label: "AS 65010"}
    dx1: {at: [480, 120], kind: router, label: "location 1"}
  links:
    - {a: onprem2, b: dx1, a_if: eth1, b_if: eth1}
tables:
  "what you checked":
    columns: [layer, onprem2, dx1]
    rows:
      - [port, "?", "?"]
      - [802.1Q tag, "?", "?"]
      - [ARP and ping, "?", "?"]
      - [BFD, "?", "?"]
      - [BGP, "?", "?"]
simulate:
  - caption: "The port first: ip -br link on both routers. UP with LOWER_UP means a carrier, so the cross-connect delivers light and frames."
  - caption: "Then the tag each end puts on its frames: ip -d link on the subinterface, on both ends, against the VIF file on ctl."
  - caption: "Then ARP: onprem2 asks who has 169.254.101.1 on its subinterface. An answer fills the neighbor table; no answer leaves the entry FAILED."
    send: [{from: onprem2, to: dx1, label: "ARP who-has 169.254.101.1", color: "#1c7ed6"}]
  - caption: "Only when ping works do BFD and BGP mean anything: both need the path. The first layer that fails is where the fix is."
```

**Predict.** The facility is right that the cross-connect is fine, and the port is up on both ends. Which layers could still stop the circuit, and which one command on each router tells them apart?

**Task 1.** Bring location 1's circuit back: find the first layer that fails between `onprem2` and `dx1`, fix it on the data center's side to match `vif-dc-1.txt`, and confirm that BFD and the BGP session come up and routes arrive. BGP retries a failed connection only every 120 s by default; `clear ip bgp 169.254.101.1` on `onprem2` starts a new attempt now.

**What the check confirms.** On `onprem2`, the session with `169.254.101.1` is `Established` with at least one prefix received, and BFD with `169.254.101.1` is up.

### What happened

Once the first broken layer was fixed, every layer above it came up on its own: ARP answered, BFD went up within a second, and BGP opened at its next attempt. Location 1's routes came with local preference 200 on `onprem2` (route-map `FROM-CIRCUIT`), so `onprem1` now sends the cloud's traffic through `onprem2` instead of its own tunnels: `traceroute -n -T -p 80 10.20.1.10` on `lan1` (TCP SYN, synchronize, segments to the port `app1`'s security group allows; it drops plain UDP probes) shows `192.168.255.1` as a hop.

## Part 2 — Ticket 2: location 2's session never opens

**Why.** On this circuit "the port is up on both ends". That puts the fault higher up than ticket 1's checks start, but don't skip them: the quickest way to the fault is to confirm each layer below it.

**Where to look.**

```bash on:onprem2
ip -d link show eth2.102
ping -c 2 169.254.102.1
```

```on:onprem2
show bfd peers brief
show bgp ipv4 unicast summary
show bgp neighbors 169.254.102.1
show running-config bgpd
```

```bash on:dx2
dmesg | tail -n 20
```

```bash on:ctl
cat /root/cloud/dx/vif-dc-2.txt
```

- `show bgp neighbors <address>`: the session's state, its timers, and `Last reset` or the last NOTIFICATION, if one was ever sent or received.
- `show running-config bgpd`: the BGP configuration `onprem2` runs, every neighbor setting included.
- `dmesg | tail -n 20` on `dx2`: the last lines of the kernel's log. The containers share the lab machine's kernel, so it may hold lines from other nodes too; read the addresses.

```show
title: Where a BGP session can stop
text: Step through the stages of a session on onprem2–dx2 and what each one needs.
simplifies: The TCP handshake, OPEN and KEEPALIVE are one step each; which stage fails here is left to you.
stage:
  nodes:
    onprem2: {at: [80, 120], kind: router, label: "AS 65010"}
    dx2: {at: [480, 120], kind: router, label: "location 2"}
  links:
    - {a: onprem2, b: dx2, a_if: eth2.102, b_if: eth1.102}
tables:
  "the session to 169.254.102.1":
    columns: [stage, needs, "state if it fails"]
    rows:
      - [path, "tag, addresses, ping", "Active or Connect"]
      - [TCP to port 179, "the same MD5 key on both ends", "Active or Connect"]
      - [OPEN, "the AS each end expects", "Idle, with a NOTIFICATION"]
      - [UPDATE, "policy that lets routes through", "Established, 0 received"]
simulate:
  - caption: "BFD shares the path, not the session: if show bfd peers says up, the tag, the addresses and the cable work."
    send: [{from: onprem2, to: dx2, label: "BFD", color: "#1c7ed6"}, {from: dx2, to: onprem2, label: "BFD", color: "#1c7ed6", at: 0.4}]
  - caption: "Then TCP: onprem2 sends a SYN to port 179. With MD5, the segment carries a digest of itself and the key; the receiver's kernel checks it before anything else."
    send: [{from: onprem2, to: dx2, label: "SYN to 179", color: "#1c7ed6", pdu: {proto: TCP SYN, Dst port: "179", Option: MD5 signature (RFC 2385)}}]
  - caption: "Then OPEN, each end stating its AS and hold time, then UPDATEs. The state BGP stays in, and which end logs what, say which stage it is."
```

**Predict.** If BFD is up on location 2 and BGP isn't, which rows of the card's table can you cross out?

**Task 2.** Bring location 2's BGP session up: find what stops it, compare every setting of the session on `onprem2` with `vif-dc-2.txt`, and fix the data center's side.

**What the check confirms.** On `onprem2`, the session with `169.254.102.1` is `Established` with at least one prefix received.

### What happened

The stage the session stopped at told you which settings to compare, and the end that refused it told you more than the end that kept trying. With the session up, location 2's routes arrive with local preference 150 (route-map `FROM-CIRCUIT-2`): still above the VPN, below location 1, as `show bgp ipv4 unicast 10.20.0.0/16` on `onprem2` shows.

## Part 3 — Ticket 3: the cloud still answers by the VPN

**Why.** Both circuits are up, and `lan1`'s traffic to the cloud uses them. The billing team's reports come the other way, from `app1` to the database, and that direction is the transit gateway's choice, made in `tgw-rt`. A route table can hold several routes for the same prefix from different sources; the order in Concepts decides which one is used, and BGP attributes only matter between routes of the same kind.

**Where to look.**

```bash on:app1
traceroute -n -q1 -w1 192.168.10.10
```

```on:hub
show ip route vrf tgw-rt 192.168.10.0/24
show bgp vrf tgw-rt ipv4 unicast 192.168.10.0/24
```

```bash on:hub
tail -n 30 /var/log/cloudsync.log
```

```bash on:ctl
cloud-show tgw
cloud-show routes
cd /root/cloud && tofu state list && ls *.tf
```

- `show ip route vrf tgw-rt <prefix>`: each route FRR knows for the prefix in `tgw-rt`, with its source (`Known via "kernel"`, `Known via "bgp"`) and which one is selected (`>`) and installed (`*`).
- `tofu state list`: every resource OpenTofu manages for this cloud. Each one has a block in a `.tf` file in `/root/cloud`.

```show
title: One prefix, several sources
text: Step through how tgw-rt picks its route to the data center LAN.
simplifies: The order is cut to the sources this lab has; which route wins here is left to you.
stage:
  nodes:
    app1: {at: [60, 140], kind: host, label: "10.20.1.10"}
    hub: {at: [300, 140], kind: router, label: "tgw-rt"}
    dx1: {at: [560, 40], kind: router, label: "location 1"}
    onprem1: {at: [560, 240], kind: router, label: "VPN"}
  links: [app1-hub, hub-dx1, hub-onprem1]
tables:
  "tgw-rt: 192.168.10.0/24":
    columns: [source, kind, "used?"]
    rows:
      - [Direct Connect gateway (location 1), propagated, "?"]
      - [Direct Connect gateway (location 2), propagated, "?"]
      - [VPN tunnel 1, propagated, "?"]
simulate:
  - caption: "A packet from app1 to 192.168.10.10 reaches tgw-rt. First rule: the most specific prefix. Here every candidate is the same /24."
    send: [{from: app1, to: hub, label: "to 192.168.10.10", color: "#1c7ed6"}]
  - caption: "Second rule: the kind of route, in the order in Concepts. Among the propagated routes, the Direct Connect gateway's outrank the VPN's."
  - caption: "Only between routes of the same kind do BGP attributes decide: that is where location 1 beats location 2. Read on hub which source the route in use has, then find the API object behind it."
```

```show
title: The VPN's tunnel 1 on the wire, live
text: "Live: ESP on onprem1–inet1, tunnel 1's path through the Internet. The tunnel's BGP keepalives are always here; run app1 traces back to lan1 in Tests and compare how busy it gets with what the billing team reported."
live: {link: "onprem1:eth1", filter: ESP, label: "ESP", color: "#2b8a3e", after: 2}
```

**Predict.** `show bgp vrf tgw-rt ipv4 unicast 192.168.10.0/24` on `hub` lists paths through `dx1` and `dx2`. Is that enough to say the transit gateway sends by the circuits? What else could decide?

**Task 3.** Make the transit gateway send to the data center by the circuits again, location 1 first, without losing the VPN as the backup: find where the route it uses comes from, fix it in the OpenTofu code on `ctl`, and apply. Don't work around the code in the API: the next `tofu apply` would put it back.

**What the check confirms.** On `hub`, `tgw-rt` uses a route from the circuits for `192.168.10.0/24`, through `10.255.101.0` (`dx1`); on `ctl`, `tofu plan -detailed-exitcode` exits 0.

### What happened

Once the route in use is one the Direct Connect gateway propagates, the BGP attributes from `cloud-hybrid-dc-dx-traffic-engineering` pick location 1 over location 2. The VPN is still the backup: its propagated route stays in `tgw-rt`, below the Direct Connect gateway's, and takes over when both circuits fail (`cloud-hybrid-dc-dx-vpn-backup`). `traceroute` from `app1` now leaves through `10.255.101.0` and `169.254.101.2`.

## Part 4 — Ticket 4: one range of the cloud, the VPN's only

**Why.** The circuits are up and preferred, location 1 first, and the cloud's way back is fixed. Yet one range, the newest, leaves the data center by the VPN. A router picks among the routes it has: if a route to a prefix arrives over only one kind of link, it takes that link, however the others are ranked. So the question is which of the data center's BGP sessions bring a route to `10.21.0.0/16`, and for those that don't, what the other end sends and who decides it.

**Where to look.**

```bash on:lan1
traceroute -n -q1 -w1 -T -p 80 10.21.1.10
```

```on:onprem1
show bgp ipv4 unicast 10.21.0.0/16
```

```on:onprem2
show bgp ipv4 unicast 10.21.0.0/16
show bgp ipv4 unicast neighbors 169.254.101.1 routes
```

```on:hub
show ip route vrf tgw-rt 10.21.0.0/16
show bgp vrf tgw-rt ipv4 unicast neighbors 10.255.101.0 advertised-routes
```

```bash on:ctl
cat /root/cloud/dx/vif-dc-1.txt
cloud-show tgw
```

- `show bgp ipv4 unicast <prefix>`: every path the router has for the prefix, with the neighbor it came from and its AS path; `Not advertised to any peer` and the `Paths:` count say how many sessions brought it.
- `neighbors <address> routes`: what a neighbor sent that the router accepted; `advertised-routes` is the other direction, what this router sends it.

```show
title: One prefix, three ways in
text: Step through where the data center can learn a route to the new range.
simplifies: The two tunnels are one link and the two circuits another; which sessions bring the route is left to you.
stage:
  nodes:
    lan1: {at: [60, 140], kind: host, label: "192.168.10.10"}
    onprem1: {at: [260, 140], kind: router, label: "onprem1, VPN"}
    onprem2: {at: [460, 40], kind: router, label: "onprem2, circuits"}
    hub: {at: [760, 140], kind: router, label: "tgw-rt"}
    meter1: {at: [960, 140], kind: host, label: "10.21.1.10"}
  links: [lan1-onprem1, onprem1-onprem2, {onprem2-hub: circuits}, {onprem1-hub: tunnels}, hub-meter1]
tables:
  "routes to 10.21.0.0/16 the data center has":
    columns: [learned over, on, "there?"]
    rows:
      - [location 1's circuit, onprem2, "?"]
      - [location 2's circuit, onprem2, "?"]
      - [VPN tunnels, onprem1, "?"]
simulate:
  - caption: "The new range is in tgw-rt, propagated by the VPC's attachment like 10.20.0.0/16. Each attachment that sends routes to the data center decides for itself what it announces."
    send: [{path: [meter1, hub], label: "10.21.0.0/16 in tgw-rt", color: "#2b8a3e"}]
  - caption: "onprem1 and onprem2 pick among the paths they hold; onprem2's local preference for the circuits only matters if a circuit brought a path. Fill in the table from show bgp on both routers."
  - caption: "Where a session brings no route, ask the other end what it sends, and what in the cloud decides it."
```

**Predict.** `show bgp ipv4 unicast 10.21.0.0/16` on `onprem2` lists one path, from `192.168.255.0`. Is the problem on `onprem2`, or before it?

**Task 4.** Make the data center reach the meter-data range by the circuits, location 1 first, with the VPN as the backup: find why the circuits don't carry it, and fix it in the cloud's settings for the circuits, not on the data center's routers.

**What the check confirms.** On `onprem1`, the route to `10.21.0.0/16` goes through `onprem2` (`192.168.255.1`), and `meter1` answers a ping from the data center LAN's address.

### What happened

Once both locations announced `10.21.0.0/16`, `onprem2`'s route-maps `FROM-CIRCUIT` and `FROM-CIRCUIT-2` gave the paths local preference 200 and 150, as for every circuit route, and `onprem1` sent to the new range through `onprem2` with no change on either router. The tunnels kept their paths as the backup. `traceroute -T -p 80` from `lan1` to `meter1` now shows `192.168.255.1` and a `169.254.101.1` hop:

```text
traceroute to 10.21.1.10 (10.21.1.10), 30 hops max, 60 byte packets
 1  192.168.10.1  0.131 ms
 2  192.168.255.1  0.103 ms
 3  169.254.101.1  0.186 ms
 4  10.255.101.1  0.305 ms
 5  *
 6  10.21.1.10  0.203 ms
```

Hop 5 is the VPC router, which doesn't answer probes whose time to live ran out. The ticket's last line was the clue: nothing was down, so no alarm could have caught it; a check that compares, per prefix, the paths on `onprem2` with the ranges in `tgw-rt` would have.

## Where each of these settings lives

| | AWS | Azure | Google Cloud | This lab |
|---|---|---|---|---|
| the circuit's VLAN tag | on the virtual interface: 1–4094, can't be changed once the VIF exists | the VLAN ID you give when you configure a peering; no other peering on the circuit may use it, and the primary and secondary links use the same one | on the VLAN attachment, an 802.1Q VLAN on the Interconnect connection | `vif-dc-1.txt`, `vif-dc-2.txt` on `ctl`; the subinterfaces on `onprem2` |
| the BGP MD5 key | on the virtual interface: MD5 always on; you give the key or AWS makes one | optional, an MD5 hash on the peering, "a maximum of 25 alphanumeric characters", the same on both sides | an option on the Cloud Router's BGP session; both peers must use the same key | the VIF files; `neighbor <address> password` on `onprem2` |
| routes of different kinds, same prefix | transit gateway route table: static first, then the Direct Connect gateway's propagated routes, then the VPN's | the subnet's route table: a user-defined route first, then a BGP route, then a system route | the most specific destination, then the highest priority; at equal priority, static routes with an instance or Classic VPN tunnel next hop before dynamic routes | the API's static routes are kernel routes on `hub`, which FRR prefers to BGP routes |

## Summary

- A circuit that carries no routes can fail at any layer, and each layer depends on the one below, so check from the port up.
- Stop at the first layer that fails: everything above it is a consequence, not a second fault.
- Compare every value with the source of truth, not with memory or a colleague's notes.
- Read both ends of a link, not only your own.
- For any prefix, find out which route a router really uses and where it came from before you change anything.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Source of truth | the record every setting is compared against, here what the provider's console would show | Work up the layers, one circuit at a time |
| Address Resolution Protocol (ARP) | the request that asks which device on the link has an address | Work up the layers, one circuit at a time |
| Established | the state of a BGP session that is up | Work up the layers, one circuit at a time |
| OPEN | the first message each end of a BGP session sends | How a BGP session can stop |
| NOTIFICATION | the message that closes a BGP session when BGP refuses something | How a BGP session can stop |
| BFD | a check of the path that runs beside BGP, over UDP to the same neighbor | How a BGP session can stop |
| Transit gateway route table | the table that holds a transit gateway's static, propagated and system routes | Where a transit gateway's routes come from |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check cloud-hybrid-troubleshooting
```

## Security lens

- **Watch the session, not only the port.** A circuit can be up with no BGP, and a BGP session can be up with no routes. Alarm on the BGP state and the prefix count per neighbor (`show bgp ipv4 unicast summary` on `onprem2`) and on BFD going down, not only on interface state.
- **Authentication is a control, so its failures are signals.** A session that the other end refuses may be a mistake or someone else's segments; the refusing end's logs name the addresses and ports. Keep BGP keys in a secret store, not in notes or in router backups that many people can read.
- **One source of truth per setting.** The VIF files, the routers and the OpenTofu code each hold part of the hybrid link. Compare them on a schedule (a script that diffs the VIF values against `onprem2`'s running configuration, a nightly `tofu plan -detailed-exitcode`), so a drift shows up before a ticket does.
- **Review routing changes like access changes.** A route decides where traffic goes, past which inspection, over which link. Give every change in an incident an owner and an end date, and review a plan that touches a route table as carefully as one that touches a security group.

## Further consideration

1. Ticket 1's fault survived a cross-connect test because the facility tested only its own link of the chain. What would you ask a facility or a partner to test after a move, and what would you test yourself before closing the change?
2. Kestrel Water's only backup for two circuits is a VPN over the Internet. When both circuits fail, what does billing lose besides speed, and what would a second provider's circuit, or a second VPN, change?
3. Location 2 is the backup. How long could its BGP session stay down before anyone noticed, with the monitoring Kestrel Water has? What would make it noticed in minutes?

## Reference

- [AWS, *Direct Connect virtual interfaces*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/WorkingWithVirtualInterfaces.html): VLAN 1–4094, fixed once the VIF exists; MD5 on by default and unchangeable (Concepts, comparison)
- [AWS, *What is Direct Connect?*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/Welcome.html): 802.1Q across the connection, BGP and MD5 required, BFD per VIF active once configured on your router (Concepts)
- [AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): route types, route evaluation order, a static route over a propagated one for the same destination (Concepts, Part 3, comparison)
- [Microsoft Learn, *Configure peering for ExpressRoute circuit*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-howto-routing-portal-resource-manager): the peering's VLAN ID, the optional MD5 hash and its length (comparison)
- [Microsoft Learn, *ExpressRoute routing requirements*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-routing): authentication of BGP sessions not required, MD5 if necessary (comparison)
- [Microsoft Learn, *Azure virtual network traffic routing*](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-udr-overview): longest prefix first; for the same prefix, user-defined route, then BGP route, then system route (comparison)
- [Google Cloud, *Cloud Interconnect key terms*](https://docs.cloud.google.com/network-connectivity/docs/interconnect/concepts/terminology): VLAN attachment, Cloud Router, MD5 on the BGP session (comparison)
- [Google Cloud, *Routes*](https://docs.cloud.google.com/vpc/docs/routes): the routing order, most specific destination, priority, then static before dynamic routes (comparison)
- [RFC 4271 §8](https://www.rfc-editor.org/rfc/rfc4271.html#section-8): the BGP finite state machine, `Connect`, `Active`, `Established` (Concepts)
- [RFC 2385](https://www.rfc-editor.org/rfc/rfc2385.html): the TCP MD5 signature option, checked on every segment (Concepts, Part 2)
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): BFD (Concepts)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): VLAN devices, `type vlan id`, and `-d` details (Concepts, Part 1)
- [FRR, *BGP*](https://docs.frrouting.org/en/latest/bgp.html): `neighbor password`, `clear ip bgp`, `show bgp neighbors` (Parts 1–2)
- [OpenTofu documentation: tofu plan](https://opentofu.org/docs/cli/commands/plan/): `-detailed-exitcode` (Part 3)
- [RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html#section-1) and [RFC 4271 §3](https://www.rfc-editor.org/rfc/rfc4271.html#section-3): BGP on a reliable transport, and why (Concepts)
