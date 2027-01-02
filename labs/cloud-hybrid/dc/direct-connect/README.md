# A Direct Connect circuit: one VLAN and one BGP session per virtual interface

## Introduction

**Where the series stands.** `cloud-hybrid-primer` told why a data center is joined to its cloud by a
virtual private network (VPN) first and a private circuit later. The series `cloud-hybrid-dc` built the VPN in `vpn-two-tunnels` and
measured its failover in `vpn-failover`. This lab adds the circuits.

**The problem it solves.** A circuit keeps your traffic to Amazon Web Services (AWS) off the public Internet. Its cost, next to the VPN of the last two labs, is a cable someone has to order and install, in a building your router has to reach.

**Where it came from.** AWS announced Direct Connect in August 2011; the Introduction of `cloud-hybrid-primer` tells that launch. Part 2 and Part 3 tell where its two protections, the Message Digest 5 (MD5) signature and Bidirectional Forwarding Detection (BFD), come from.

**Where this lab fits.** This is the third lab of the series `cloud-hybrid-dc`, in the module "VPN and
private circuits", after `vpn-failover`. `cloud-hybrid-reading-circuits` described each setting you configure
here. The next lab, `dx-vpn-backup`, makes the circuits the first choice and the VPN their backup.

## Before you start

- `cloud-hybrid-reading-circuits`: a virtual interface on the wire, and the Border Gateway Protocol (BGP) settings the provider fixes.
- `cloud-hybrid-dc-vpn-two-tunnels`: the VPN this lab adds the circuits beside, and the transit gateway's route table.
- From the switching lessons: 802.1Q tags on a trunk, a link that carries several virtual LANs (VLANs).

## Scenario

Kestrel Water's VPN works, but it rides the Internet. The company has now ordered two private circuits, AWS Direct Connect at two locations, and the colocation facility has run a cross-connect from each one to the circuit router `onprem2`. The cloud's console shows a transit virtual interface (VIF) on each circuit, with the values your router needs. Your job: build `onprem2`'s side of both, a tagged subinterface and a BGP session on each, then add fast failure detection.

| Node | Role | Circuit side | Autonomous system (AS) |
|---|---|---|---|
| `dx1` | the cloud's router at Direct Connect location 1 | `eth1.101`, `169.254.101.1/30` | 64512 inside the cloud, shown to you as 64513 |
| `dx2` | the cloud's router at Direct Connect location 2 | `eth1.102`, `169.254.102.1/30` | the same |
| `onprem2` | the data center's circuit router | `eth1` to `dx1`, `eth2` to `dx2`; `eth3` `192.168.255.1` to `onprem1` | 65010 |
| `onprem1` | the VPN router from the last labs, the data center's Local Area Network (LAN) `192.168.10.0/24` | `192.168.255.0` to `onprem2` | 65010 |
| `hub` | the transit gateway, route table `tgw-rt` | `10.255.101.1` to `dx1`, `10.255.102.1` to `dx2` | 64512 |

## Concepts for this lab

**Three things you order.** A Direct Connect *connection* is a physical port: a fiber from your router to an AWS router at a Direct Connect location (AWS, *What is Direct Connect?*). On it you create *virtual interfaces*. A **transit** VIF reaches transit gateways through a *Direct Connect gateway*, the AWS object that joins circuits to gateways in one or more Regions (AWS, *Direct Connect gateways*). A **private** VIF reaches the virtual private gateway of one Virtual Private Cloud (VPC), a **public** VIF reaches AWS's public services. One port can carry several VIFs.

**One VLAN, one session.** Each VIF is its own 802.1Q virtual LAN (VLAN): every frame for it carries its tag, "between 1 and 4094", and the tag "can't" change once the VIF exists (AWS, *Direct Connect virtual interfaces*). AWS says the value must also comply with the Ethernet 802.1Q standard. On each VIF runs one external BGP (eBGP) session per address family, between two addresses assigned to its ends. Your router must support BGP with Message Digest 5 (MD5) authentication, and 802.1Q must work across the whole path (AWS, *What is Direct Connect?*).

**MD5 is not optional.** On a VIF, "AWS enables MD5 by default. You cannot modify this option." You give the key, or AWS makes one. MD5 authentication here is the Transmission Control Protocol (TCP) MD5 signature option (Request for Comments (RFC) 2385): each TCP segment of the BGP session, from the first Synchronize (SYN) segment on, carries a digest of the segment and the shared key. A segment with a wrong or missing digest is dropped by the receiver's kernel before BGP ever sees it.

**Why it works this way.** BGP's first specification, RFC 1105, put BGP on a reliable transport and said "any authentication scheme used by the transport protocol may be used" ([RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html#section-1)). RFC 2385 is that scheme, written to protect BGP against "spoofed TCP segments", TCP resets above all.

RFC 2385 also fixes the behavior you'll see in Part 2: a failing comparison "must result in the segment being dropped and must not produce any response back to the sender", and "there is no negotiation" for the option: using it is "purely a matter of site policy" ([RFC 2385](https://www.rfc-editor.org/rfc/rfc2385.html)). The price is a quiet failure: the segment is dropped below BGP, and the RFC says only that logging the failure is "probably advisable".

**Where the lab's cloud stops.** moto, the lab's cloud application programming interface (API), has no Direct Connect at all. So the provider's side is built by the lab: `dx1` and `dx2` are the AWS routers at the two locations, and a script on `hub` plays the Direct Connect gateway's association with the transit gateway. What AWS's console would show you for each VIF is a file on `ctl`, `/root/cloud/dx/vif-dc-1.txt` and `vif-dc-2.txt`.

The BGP timers (keepalive 30 s, hold 90 s) and Bidirectional Forwarding Detection (BFD) numbers (300 ms, multiplier 3) on the cloud's side are this lab's values: AWS doesn't publish its own on the pages this lab uses.

## Part 1 — One VLAN per virtual interface

**Why.** A circuit is a port, and a port can carry many VIFs, each to a different gateway, each with its own addressing. The tag keeps them apart, exactly like VLANs on a trunk between two switches (`switching-vlans-trunks`).

```on:ctl
cat /root/cloud/dx/vif-dc-1.txt
```

```text
# transit virtual interface vif-dc-1 at Direct Connect location 1, on the cross-connect to onprem2 (port eth1)
# (the cloud's side is built by the lab: there is no Direct Connect API in this lab's cloud)
VLAN                      101
your router's address     169.254.101.2/30
the cloud's address       169.254.101.1
your AS                   65010
the cloud's AS            64513   (the Direct Connect gateway's)
BGP MD5 key               dx-lab-key-101
BFD                       enabled on the cloud's side (300 ms, multiplier 3)
prefixes the cloud sends  10.20.0.0/16 (the gateway's allowed prefixes)
```

```show
title: A frame on the cross-connect
text: Step through what the tag does on onprem2–dx1.
simplifies: One VIF per port, as in this lab; a real port may carry several VIFs, each its own tag. Frames are drawn, not captured.
stage:
  nodes:
    onprem2: {at: [80, 120], kind: router, label: "AS 65010"}
    dx1: {at: [480, 120], kind: router, label: "location 1"}
  links:
    - {a: onprem2, b: dx1, a_if: eth1, b_if: eth1}
start:
  ports: {onprem2:eth1: {text: "untagged only", tone: warn}, dx1:eth1: {text: "VLAN 101", tone: info}}
simulate:
  - caption: "Before Task 1, onprem2's eth1 sends untagged frames. dx1 only listens on eth1.101, so it ignores them: nothing arrives."
    send: [{from: onprem2, to: dx1, label: "untagged ARP", color: "#c92a2a", drop: "no VLAN 101 tag"}]
  - caption: "onprem2 gets eth1.101: a subinterface that adds tag 101 to every frame it sends and takes in only frames tagged 101."
    ports: {onprem2:eth1: {text: "VLAN 101", tone: ok}}
  - caption: "Now onprem2's ARP for 169.254.101.1 leaves tagged. dx1's subinterface strips the tag and answers on the same VLAN."
    send:
      - {from: onprem2, to: dx1, label: "ARP, tag 101", color: "#1c7ed6", pdu: {proto: 802.1Q frame, VLAN ID: "101", EtherType: ARP, Target: 169.254.101.1}}
      - {from: dx1, to: onprem2, label: "ARP reply, tag 101", color: "#2b8a3e", at: 0.8}
```

**Predict.** `dx1` and `onprem2` share one cable. If `onprem2` puts `169.254.101.2/30` straight on `eth1`, without a subinterface, will `ping 169.254.101.1` work? Why?

**Task 1.** On `onprem2`, make one 802.1Q subinterface per VIF from the two files: VLAN 101 on `eth1`, VLAN 102 on `eth2`, each with your router's address from its file.

```bash on:onprem2
ip link add link eth1 name eth1.101 type vlan id 101
ip link add link eth2 name eth2.102 type vlan id 102
ip link set eth1.101 up
ip link set eth2.102 up
ip addr add 169.254.101.2/30 dev eth1.101
ip addr add 169.254.102.2/30 dev eth2.102
ip -d link show eth1.101
ping -c 2 169.254.101.1
ping -c 2 169.254.102.1
```

```vendors
ios-xe:
  cmd: |
    interface TenGigabitEthernet2/0/0.150
     encapsulation dot1Q 15 second-dot1q 150
     ip address 192.168.15.17 255.255.255.252
  doc: https://learn.microsoft.com/en-us/azure/expressroute/expressroute-bfd
```

```text
2: eth1.101@eth1: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP mode DEFAULT group default qlen 1000
    link/ether aa:c1:ab:48:7e:06 brd ff:ff:ff:ff:ff:ff promiscuity 0 allmulti 0 minmtu 0 maxmtu 65535
    vlan protocol 802.1Q id 101 <REORDER_HDR> addrgenmode eui64 numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 524280 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536
PING 169.254.101.1 (169.254.101.1) 56(84) bytes of data.
64 bytes from 169.254.101.1: icmp_seq=1 ttl=64 time=0.724 ms
64 bytes from 169.254.101.1: icmp_seq=2 ttl=64 time=0.206 ms

--- 169.254.101.1 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1001ms
rtt min/avg/max/mdev = 0.206/0.465/0.724/0.259 ms
PING 169.254.102.1 (169.254.102.1) 56(84) bytes of data.
64 bytes from 169.254.102.1: icmp_seq=1 ttl=64 time=0.303 ms
64 bytes from 169.254.102.1: icmp_seq=2 ttl=64 time=0.226 ms

--- 169.254.102.1 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1054ms
rtt min/avg/max/mdev = 0.226/0.264/0.303/0.038 ms
```

### What happened

`eth1.101@eth1` is a device of its own stacked on `eth1`: `vlan protocol 802.1Q id 101` is the tag it adds and accepts. The answer to the Predict: no. The address would be on the untagged port, and `dx1` hears only frames tagged 101, so the Address Resolution Protocol (ARP) request never gets an answer. Both ends must agree on the tag, and the tag comes from the cloud (or, on a hosted connection, from the partner), not from you. The Cisco tab above is the sample Microsoft gives for its own circuit: two tags, an outer one for the circuit and an inner one for the peering, the same idea one level deeper.

```quiz
question: "Kestrel adds a private VIF on location 1's port, to a VPC's virtual private gateway, beside the transit VIF. What does onprem2 need?"
choices:
  - text: "A second subinterface on eth1 with the new VIF's own tag, addresses and BGP session"
    correct: true
    why: "Each VIF is its own VLAN with its own BGP session; the port carries both, kept apart by the tag."
  - text: "A second port and cross-connect"
    why: "One connection can carry several VIFs; a second port is for redundancy, not for a second VIF."
  - text: "Nothing: the transit VIF's session carries the new gateway's routes too"
    why: "A transit VIF reaches transit gateways through the Direct Connect gateway; a private VIF is another VLAN and another session."
```

## Part 2 — BGP with MD5 on each virtual interface

**Why.** The VLAN is a wire; routes need BGP. And the session must be protected: the circuit crosses a colocation facility you don't control, and anyone who can inject segments into the TCP connection could reset it or add routes.

Who wrote BGP's first specification, RFC 1105, and the TCP MD5 option, RFC 2385, is told in `cloud-hybrid-primer`: in its Introduction and in a fold in Part 3.

**How.** Per VIF, from its file: the cloud's address, its AS 64513 (the Direct Connect gateway's, not the transit gateway's 64512), the MD5 key. The lab's cloud side uses keepalive 30 s and hold 90 s; BGP takes the lower of the hold times the two sides offer in the BGP OPEN Message (OPEN), the session's first message, so set the same. The pair is the one RFC 4271 suggests as defaults, a 90-second hold time and a keepalive of one third of it ([RFC 4271 §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10)).

Then think about what you send. `onprem2` learns `10.20.0.0/16` from `onprem1` (over the VPN) as well as from the circuits. Sent back to the cloud, it would come home with the cloud's own AS in its path: AWS treats a route whose path contains its Autonomous System Number (ASN) twice as a loop, and asks you to "filter routes that you learned from AWS out of the routes that you advertise to AWS" (AWS, *Direct Connect routing policies*). A prefix list that allows only `192.168.10.0/24` does it.

```show
title: One session per VIF, with MD5
text: Step through onprem2's session to dx1, a wrong key on dx2, and the routes that follow.
simplifies: The TCP handshake, OPEN and the first UPDATEs are one step; the wrong key is a what-if you can try.
stage:
  nodes:
    onprem1: {at: [60, 140], kind: router, label: "VPN router"}
    onprem2: {at: [280, 140], kind: router, label: "AS 65010"}
    dx1: {at: [520, 40], kind: router, label: "AS 64513"}
    dx2: {at: [520, 240], kind: router, label: "AS 64513"}
    hub: {at: [800, 140], kind: router, label: "tgw-rt"}
  links: [onprem1-onprem2, onprem2-dx1, onprem2-dx2, dx1-hub, dx2-hub]
tables:
  "hub, tgw-rt: 192.168.10.0/24":
    columns: [next hop, local pref, path]
    rows: [["169.254.10.2 (VPN)", "100", "65010"]]
simulate:
  - caption: "onprem2 opens TCP port 179 to 169.254.101.1 with MD5 key dx-lab-key-101. Every segment carries a digest; dx1's kernel checks it, then BGP sends OPEN with hold time 90."
    send: [{from: onprem2, to: dx1, label: "SYN + MD5 digest", color: "#1c7ed6", pdu: {proto: TCP SYN, Dst port: "179", Option: MD5 signature (RFC 2385)}}]
    ports: {onprem2:dx1: {text: Established, tone: ok}}
  - caption: "With a wrong key on the dx2 session, dx2's kernel drops the SYN and logs MD5 Hash failed. BGP stays in Connect, and no BGP message is ever exchanged."
    send: [{from: onprem2, to: dx2, label: "SYN, wrong digest", color: "#c92a2a", drop: "MD5 Hash failed"}]
    ports: {onprem2:dx2: {text: Connect, tone: bad}}
  - caption: "With the right key, dx2 comes up too. Each location announces 10.20.0.0/16 to onprem2; onprem2 sends each only 192.168.10.0/24."
    send:
      - {from: onprem2, to: dx2, label: "UPDATE 192.168.10.0/24", color: "#2b8a3e"}
      - {from: dx1, to: onprem2, label: "UPDATE 10.20.0.0/16", color: "#2b8a3e", at: 0.6}
    ports: {onprem2:dx2: {text: Established, tone: ok}}
  - caption: "dx1 and dx2 give the route local preference 200 and pass it to hub. 200 beats the VPN's 100, so the transit gateway moves its route to the data center onto both circuits."
    send: [{from: dx1, to: hub, label: "192.168.10.0/24, LP 200", color: "#2b8a3e"}, {from: dx2, to: hub, label: "192.168.10.0/24, LP 200", color: "#2b8a3e"}]
    tables: {"hub, tgw-rt: 192.168.10.0/24": {set: [["10.255.101.0 (dx1)", "200", "65010"], ["10.255.102.0 (dx2)", "200", "65010"]], del: ["169.254.10.2 (VPN)"]}}
```

**Predict.** Once both sessions are up, which way will `hub` send traffic to `192.168.10.0/24`, and which way will `lan1`'s traffic to `app1` leave the data center?

**Task 2.** On `onprem2`, add an eBGP neighbor on each VIF with its AS, MD5 key and the lab's timers, and send them only the data center's range.

```on:onprem2
configure terminal
ip prefix-list DC-PREFIXES seq 10 permit 192.168.10.0/24
route-map TO-CLOUD permit 10
 match ip address prefix-list DC-PREFIXES
exit
router bgp 65010
 neighbor 169.254.101.1 remote-as 64513
 neighbor 169.254.101.1 description transit VIF vif-dc-1, Direct Connect location 1
 neighbor 169.254.101.1 password dx-lab-key-101
 neighbor 169.254.101.1 timers 30 90
 neighbor 169.254.102.1 remote-as 64513
 neighbor 169.254.102.1 description transit VIF vif-dc-2, Direct Connect location 2
 neighbor 169.254.102.1 password dx-lab-key-102
 neighbor 169.254.102.1 timers 30 90
 address-family ipv4 unicast
  neighbor 169.254.101.1 route-map TO-CLOUD out
  neighbor 169.254.102.1 route-map TO-CLOUD out
 exit-address-family
end
show bgp ipv4 unicast summary
show bgp ipv4 unicast neighbors 169.254.101.1 advertised-routes
```

```text
BGP router identifier 192.168.255.1, local AS number 65010 VRF default vrf-id 0
BGP table version 6
RIB entries 3, using 384 bytes of memory
Peers 3, using 50 KiB of memory

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
169.254.101.1   4      64513        10        11        6    0    0 00:03:09            1        1 transit VIF
169.254.102.1   4      64513        10        11        6    0    0 00:03:09            1        1 transit VIF
192.168.255.0   4      65010        18        14        6    0    0 00:10:18            2        1 onprem1, the VPN

Total number of neighbors 3
BGP table version is 6, local router ID is 192.168.255.1, vrf id 0
Default local pref 100, local AS 65010
Status codes:  s suppressed, d damped, h history, u unsorted, * valid, > best, = multipath,
               i internal, r RIB-failure, S Stale, R Removed
Nexthop codes: @NNN nexthop's vrf id, < announce-nh-self
Origin codes:  i - IGP, e - EGP, ? - incomplete
RPKI validation codes: V valid, I invalid, N Not found

     Network          Next Hop            Metric LocPrf Weight Path
 *>i 192.168.10.0/24  0.0.0.0                       100      0 i

Total number of prefixes 1
```

Now the transit gateway's side, and both directions of `lan1`'s traffic:

```on:hub
show bgp vrf tgw-rt ipv4 unicast 192.168.10.0/24
```

```text
BGP routing table entry for 192.168.10.0/24, version 6
Paths: (4 available, best #1, vrf tgw-rt)
  Advertised to peers:
  169.254.10.2 169.254.10.6
  65010
    10.255.101.0 from 10.255.101.0 (10.255.101.0)
      Origin IGP, localpref 200, valid, internal, multipath, best (Router ID)
      Last update: Fri Dec 25 02:41:23 2026
  65010
    10.255.102.0 from 10.255.102.0 (10.255.102.0)
      Origin IGP, localpref 200, valid, internal, multipath
      Last update: Fri Dec 25 02:41:23 2026
  65010
    169.254.10.2 from 169.254.10.2 (192.168.255.0)
      Origin IGP, metric 0, valid, external
      Last update: Fri Dec 25 02:36:57 2026
  65010 65010 65010
    169.254.10.6 from 169.254.10.6 (192.168.255.0)
      Origin IGP, metric 0, valid, external
      Last update: Fri Dec 25 02:36:55 2026
```

```bash on:app1
traceroute -n -q1 -w1 192.168.10.10
```

```text
traceroute to 192.168.10.10 (192.168.10.10), 30 hops max, 60 byte packets
 1  10.20.1.1  2.439 ms
 2  10.255.1.1  1.338 ms
 3  10.255.102.0  1.042 ms
 4  169.254.102.2  0.815 ms
 5  169.254.10.2  3.031 ms
 6  192.168.10.10  1.870 ms
```

### What happened

The sessions came up with `Hold time is 90 seconds, keepalive interval is 30 seconds` (`show bgp neighbors 169.254.101.1`). To try the wrong key, set `neighbor 169.254.102.1 password not-the-key`: the session sits in `Connect`, and `dmesg` on `dx2` logs `TCP: MD5 Hash failed for 169.254.102.2.54300->169.254.102.1.179 [S]  L3 index 0`, a SYN dropped by the kernel (the source port differs on yours). Put the right key back before the checks.

The Predict, toward the data center: `hub` has four paths, and the two from the circuits carry local preference 200, set by the cloud's side. AWS documents the same choice in its own order: a transit gateway ranks "Direct Connect gateway-propagated routes" above "Site-to-Site VPN-propagated routes" for the same prefix (AWS, *How AWS Transit Gateway works*). The two circuits tie, so both are installed (`multipath`), as AWS spreads traffic over VIFs with the same attributes (Equal-Cost Multi-Path (ECMP)).

Toward the cloud, nothing changed: `onprem1` still prefers its own eBGP route over the VPN to the internal BGP (iBGP) route from `onprem2` (`best (Peer Type)`). The traceroute from `app1` shows it: in at `onprem2` (hop 4, here by location 2: with `multipath`, either circuit can carry it), then hop 5 is `onprem1` answering from `169.254.10.2`, its tunnel address, because its way back to `app1` is the VPN. The traffic is asymmetric, and `cloud-hybrid-dc-dx-vpn-backup` fixes it.

```quiz
question: "onprem2's session to dx2 stays in Connect. dx2's kernel logs 'MD5 Hash failed'. What does BGP on dx2 know about it?"
choices:
  - text: "Nothing: the kernel drops the SYN before a TCP connection exists, so BGP never sees an OPEN"
    correct: true
    why: "The digest is checked on every segment, the SYN included; with a wrong key the connection never opens."
  - text: "It receives an OPEN and answers with a NOTIFICATION about authentication"
    why: "BGP has no MD5 field; the check happens in TCP, before any BGP message."
  - text: "It brings the session up and drops the UPDATEs"
    why: "No segment with a wrong digest is accepted, so the session can't come up at all."
```

```quiz
question: "Why does onprem2 filter what it sends to the circuits to 192.168.10.0/24?"
choices:
  - text: "Otherwise it would send the cloud's own 10.20.0.0/16, learned over the VPN, back into the cloud"
    correct: true
    why: "AWS asks you to filter routes learned from AWS out of what you advertise to it; such a route comes back with AWS's AS in its path."
  - text: "AWS rejects any prefix that isn't a /24"
    why: "There is no such rule; AWS limits the number of routes per session, not their length."
  - text: "Without a filter BGP sends nothing on an eBGP session"
    why: "This lab's routers have `no bgp ebgp-requires-policy`, so they send their best routes without a policy."
```

## Part 3 — BFD on the circuits

**Why.** A circuit goes through other boxes: the facility's patch panel, the partner's switches. If something in the middle fails, `onprem2`'s port can stay up. Then only BGP's hold timer notices, after up to 90 s here, while traffic disappears into the dead path.

This is the problem BFD was written for. RFC 5880 notes that some media signal failures in hardware, "there are media that do not provide this kind of signaling (such as Ethernet)", and that routing protocols' Hello-based detection was "no better than a second" ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)). A Direct Connect connection is an Ethernet fiber. BFD's price is sensitivity: with this lab's values, three packets lost in a row, 900 ms of silence, are enough to take a circuit out of service.

Who wrote BFD is in a fold in Part 2 of `cloud-hybrid-reading-circuits`.

**How.** BFD (RFC 5880) sends small control packets on User Datagram Protocol (UDP) port 3784 at an agreed interval; missing *detect multiplier* packets in a row declares the path down, and BGP closes the session at once (`routing-bfd-frr` teaches it). AWS turns asynchronous BFD on for every VIF, but it "does not take effect until you configure it on your router" (AWS, *What is Direct Connect?*). The lab's cloud side runs 300 ms with a multiplier of 3: 900 ms to notice.

```show
title: The same silent failure, with and without BFD
text: Step through a failure between onprem2 and dx1 that leaves both ports up.
simplifies: The failure is drawn in the middle of the cross-connect; BFD packets in both directions are one step.
stage:
  nodes:
    onprem2: {at: [80, 120], kind: router}
    dx1: {at: [480, 120], kind: router}
  links:
    - {a: onprem2, b: dx1, a_if: eth1.101, b_if: eth1.101}
tables:
  "onprem2: dx1 is declared dead after":
    columns: [detector, time]
    rows: [["BGP hold timer", "up to 90 s"], ["BFD 300 ms x 3", "—"]]
simulate:
  - caption: "After Task 3, both ends send BFD control packets every 300 ms, each saying Up."
    send:
      - {from: onprem2, to: dx1, label: "BFD Up", color: "#1c7ed6", pdu: {proto: BFD Control, State: Up, Min TX/RX: 300/300 ms, Detect mult: "3"}}
      - {from: dx1, to: onprem2, label: "BFD Up", color: "#1c7ed6", at: 0.4}
    ports: {onprem2:eth1.101: {text: BFD up, tone: ok}}
  - caption: "Something in the middle fails. Both ports stay up, so no interface event tells BGP."
    links: {onprem2:eth1.101: down}
  - caption: "Three packets in a row are missing: after 900 ms BFD declares dx1 down, and BGP closes the session at once instead of waiting for its hold time."
    ports: {onprem2:eth1.101: {text: BFD down, tone: bad}}
    tables: {"onprem2: dx1 is declared dead after": {set: [["BFD 300 ms x 3", "0.9 s"]]}}
```

**Predict.** `dx1` already has BFD on its neighbor. Before Task 3, what does it do with that, and what does `onprem2` show?

**Task 3.** On `onprem2`, add BFD to both sessions with the cloud side's numbers, in a profile.

```on:onprem2
configure terminal
bfd
 profile dx
  detect-multiplier 3
  receive-interval 300
  transmit-interval 300
 exit
exit
router bgp 65010
 neighbor 169.254.101.1 bfd profile dx
 neighbor 169.254.102.1 bfd profile dx
end
show bfd peers brief
show bfd peer 169.254.101.1
```

```vendors
ios-xe:
  cmd: |
    interface TenGigabitEthernet2/0/0.150
     bfd interval 300 min_rx 300 multiplier 3
    router bgp 65020
     neighbor 192.168.15.18 remote-as 12076
     neighbor 192.168.15.18 fall-over bfd
  doc: https://learn.microsoft.com/en-us/azure/expressroute/expressroute-bfd
```

```text
Session count: 2
SessionId  LocalAddress                             PeerAddress                             Status
=========  ============                             ===========                             ======
2079021589 169.254.102.2                            169.254.102.1                           up
1044302823 169.254.101.2                            169.254.101.1                           up
BFD Peer:
	peer 169.254.101.1 local-address 169.254.101.2 vrf default interface eth1.101
		ID: 1044302823
		Remote ID: 1305158787
		Active mode
		Status: up
		Uptime: 12 second(s)
		Diagnostics: ok
		Remote diagnostics: ok
		Peer Type: dynamic
		RTT min/avg/max: 0/0/0 usec
		Local timers:
			Detect-multiplier: 3
			Receive interval: 300ms
			Transmission interval: 300ms
			Echo receive interval: 50ms
			Echo transmission interval: disabled
		Remote timers:
			Detect-multiplier: 3
			Receive interval: 300ms
			Transmission interval: 300ms
			Echo receive interval: 50ms
```

### What happened

The Predict: `dx1` was sending BFD packets that nobody answered, so its session stayed down, and BGP ran without it. FRR doesn't hold a BGP session down for a BFD session that never came up.

Once `onprem2` answers, both sides go `up` with the same timers, so detection is 3 × 300 ms on each side. To see them, open **Capture** on `onprem2–dx1` with the **BFD** preset: a control packet each way about every 300 ms.

The lab's BGP timers stay on the neighbor (`timers 30 90`), which matters with BFD in FRR 10.4: without a hold time of its own on the neighbor, FRR waits 30 s more before closing a session that BFD declared down. That is FRR 10.4.1's code (`bgpd/bgp_bfd.c`), measured in `bgp-convergence-bfd-frr`; FRR changed it after 10.4.1 (commit `ed8692b6`). The next lab fails the circuits and measures it.

```show
title: BFD on the circuit, live
text: "Live after Task 3: BFD control packets each way on onprem2–dx1, about every 300 ms. The capture is on the port, eth1; each packet rides in VLAN 101's tagged frames."
live: {link: "onprem2:eth1", filter: BFD, label: "BFD", color: "#1c7ed6", after: 3}
```

```quiz
question: "AWS turns BFD on for every VIF. Why did onprem2 still need Task 3?"
choices:
  - text: "BFD is a conversation: AWS's side only comes up when your router answers, so it does nothing until you configure it"
    correct: true
    why: "AWS says BFD on a VIF doesn't take effect until you configure it on your router."
  - text: "AWS's BFD only watches its own side of the circuit"
    why: "A BFD session is between two routers; neither side can run it alone."
  - text: "Without BFD on onprem2, BGP doesn't come up"
    why: "BGP came up in Task 2 without it; BFD only adds fast failure detection."
```

## The real cloud against what we built

| | AWS Direct Connect, transit VIF | Azure ExpressRoute, private peering | Google Cloud Dedicated Interconnect, VLAN attachment | This lab |
|---|---|---|---|---|
| the logical link | one VIF: one 802.1Q VLAN, one BGP session per address family | one peering: a redundant **pair** of BGP sessions, primary and secondary | one VLAN attachment: one 802.1Q VLAN on the connection, to one Region of one VPC network | one VIF per location |
| addresses | assigned to each end of the VIF | a `/29` split into two `/30`s, or two `/30`s: the first usable address of each `/30` yours, the second Microsoft's | (not covered here) | `169.254.10x.0/30`: `.1` the cloud's, `.2` yours |
| the provider's router and AS | the Direct Connect gateway's AS | the Microsoft Enterprise Edge (MSEE) routers, AS 12076 | a Cloud Router, which exchanges routes with your router over BGP | `dx1`, `dx2`, AS 64513 |
| MD5 | always on, can't be turned off | not required; you can configure it | an option; both peers must use the same key | always on |
| BFD | asynchronous, on for every VIF, active once you configure it | on by default for new peerings; MSEE intervals 300 ms, sometimes 750 ms | on VLAN attachments with dataplane version 2; intervals 1,000 ms at least, multiplier 5 at least | 300 ms × 3, the lab's values |
| BGP timers | not on the pages used here | MSEE keepalive 60 s, hold 180 s, typically | (not covered here) | 30 / 90, the lab's values |
| redundancy | a second connection at a second location | both sessions of the pair are needed for the availability SLA (service level agreement) | two attachments in different *edge availability domains* of a metro | two locations |

## Summary

- A Direct Connect connection is a port; each virtual interface on it is one VLAN with its own addresses and its own BGP session.
- The provider chooses the tag, addresses and AS on its side, so you built each subinterface and session from the values in the virtual interface's file.
- An address on the untagged port reaches nothing, because the provider's router hears only frames with the interface's tag.
- MD5 is always on for a Direct Connect session, and a segment with a wrong digest is dropped by the kernel, so BGP itself never reports a wrong key.
- You announced only the data center's own prefix, because a route learned from AWS and sent back to it is a loop.
- With both circuits up, the transit gateway moved its traffic onto them, while your own routers still sent by the VPN: each side makes its own choice.
- BFD notices a silent failure in 0.9 seconds here instead of up to 90, but only once both ends run it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Connection | a physical port: a fiber from your router to an AWS router at a Direct Connect location | Concepts for this lab |
| Virtual interface (VIF) | one 802.1Q VLAN on a connection, with one BGP session per address family | Concepts for this lab |
| Transit VIF | a virtual interface that reaches transit gateways through a Direct Connect gateway | Concepts for this lab |
| Private VIF | a virtual interface that reaches one VPC's virtual private gateway | Concepts for this lab |
| Direct Connect gateway | the AWS object that joins circuits to gateways in one or more Regions | Concepts for this lab |
| TCP MD5 signature | a digest of the segment and a shared key, carried in every TCP segment of the session | Concepts for this lab |
| Subinterface | a device stacked on a port that adds one tag to what it sends and accepts only that tag | Part 1 |
| Prefix list | a filter on prefixes; here it lets only the data center's range out to the cloud | Part 2 |
| BFD | small control packets at an agreed interval that let BGP close a session at once when they stop | Part 3 |
| Detect multiplier | how many BFD packets in a row must be missing before the path is declared down | Part 3 |

## Verify

```console
labctl check cloud-hybrid-dc-direct-connect
```

## Security lens

- **The key.** MD5 stops an off-path attacker from resetting or feeding the session, but the key in `/root/cloud/dx` is a lab value anyone on `ctl` can read; in production it belongs in a secret store. MD5 is old: RFC 5925's TCP Authentication Option replaces it, where both ends support it.
- **What you announce.** The prefix list is your side of route hygiene: without it a mistake on `onprem1` (a default route, the cloud's own range) goes straight into the cloud. AWS accepts 100 IPv4 routes per BGP session on a private or transit VIF by default (AWS, *Direct Connect quotas*); stay well under it.
- **Notice it.** The BGP summary and the BFD peers on `onprem2` (the `show` lines of Tasks 2 and 3): a session in `Connect` with MD5 failures in the provider's logs, or a sudden change in `PfxRcd`, is worth an alarm.

## Further consideration

1. Each location here is one router, one port and one VIF. What fails together if both cross-connects run through the same building, the same patch panel or the same partner, and what does AWS's advice of two locations protect against that two ports at one location don't?
2. `onprem1` still sends to the cloud over the VPN while the cloud answers over the circuits. Which device's choice is that, and what single setting on `onprem2` would change it without touching the VPN?

## Reference

- [AWS, *What is Direct Connect?*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/Welcome.html): connections and virtual interfaces, 802.1Q across the connection, BGP and MD5 required, asynchronous BFD enabled per VIF and active once configured on your router (Concepts, Part 3)
- [AWS, *Direct Connect virtual interfaces*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/WorkingWithVirtualInterfaces.html): private, public and transit VIFs; VLAN 1–4094, fixed once created; MD5 on by default and unchangeable; one BGP session per address family (Concepts, Part 1)
- [AWS, *Direct Connect gateways*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/direct-connect-gateways-intro.html): what a Direct Connect gateway associates (Concepts)
- [AWS, *Direct Connect routing policies and BGP communities*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/routing-and-bgp.html): ECMP across VIFs with the same attributes; AS_PATH loop prevention and filtering routes learned from AWS (Part 2)
- [AWS, *Direct Connect quotas*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/limits.html): routes per BGP session on a private or transit VIF (Security lens)
- [AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html): route evaluation order, Direct Connect gateway-propagated above Site-to-Site VPN-propagated (Part 2)
- [Microsoft Learn, *ExpressRoute routing requirements*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-routing): two BGP sessions per peering, the `/29` or two `/30`s, AS 12076, MD5 optional (comparison)
- [Microsoft Learn, *Configure BFD over ExpressRoute*](https://learn.microsoft.com/en-us/azure/expressroute/expressroute-bfd): BFD on by default for new peerings, MSEE 300 ms or 750 ms, keepalive 60 and hold 180 typically, the Cisco IOS XE sample (Part 1, Part 2, comparison)
- [Google Cloud, *Cloud Interconnect key terms*](https://docs.cloud.google.com/network-connectivity/docs/interconnect/concepts/terminology): VLAN attachment, Cloud Router, edge availability domains, MD5 (comparison)
- [Google Cloud, *BFD for Cloud Router*](https://docs.cloud.google.com/network-connectivity/docs/router/concepts/bfd): BFD on VLAN attachments with dataplane version 2, interval and multiplier ranges (comparison)
- [RFC 2385](https://www.rfc-editor.org/rfc/rfc2385.html): the TCP MD5 signature option (Concepts, Part 2); [RFC 5925](https://www.rfc-editor.org/rfc/rfc5925.html): TCP-AO (Security lens)
- [RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html#section-1): BGP on a reliable transport, and the transport's authentication (Concepts)
- [RFC 4271 §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10): suggested hold time 90 s, keepalive one third of it (Part 2)
- [RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1): Ethernet without failure signaling, Hellos no better than a second (Part 3)
- [RFC 5880 §6.8.4](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.8.4): BFD detection time (Part 3)
- [FRR 10.4.1 `bgpd/bgp_bfd.c`](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_bfd.c) and [commit ed8692b6](https://github.com/FRRouting/frr/commit/ed8692b6fd): the 30 s BFD hold timer on a neighbor without a configured hold time, and its later change (Part 3)
- [FRR, *BFD*](https://docs.frrouting.org/en/latest/bfd.html): profiles, `detect-multiplier`, `receive-interval`, `transmit-interval`, and a profile on a BGP neighbor (Part 3)
