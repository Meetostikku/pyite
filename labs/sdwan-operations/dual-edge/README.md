# Two edges at one site: VRRP, overlay tracking and the way back

## Introduction

**The problem.** A site that is too important for one edge box gets two, and then has a question to answer:
a host has one default gateway address, so two edges need to share one. The Virtual Router Redundancy
Protocol (VRRP) is the usual answer. A software-defined wide area network (SD-WAN) adds a twist: an edge
can still answer on the local area network (LAN) while it has no working tunnel, and then it can't do the
job either.

**Where it came from.** The first VRRP specification was Request for Comments (RFC) 2338 (April 1998), written by engineers from Ascend Communications,
Microsoft, Nokia, Digital Equipment Corporation (DEC) and International Business Machines (IBM). It noted
that its protocol was similar to Cisco's Hot Standby Router Protocol and DEC's Internet Protocol (IP)
Standby Protocol ([RFC 2338](https://www.rfc-editor.org/rfc/rfc2338.html)). Cisco's protocol itself was
published the month before, as the Informational RFC 2281 ([RFC
2281](https://www.rfc-editor.org/rfc/rfc2281.html)). Version 3, the one FRRouting (FRR) uses by default,
covers IPv4 and IPv6.

Why not let each host find a working router by itself? Hosts can learn their first-hop router from a routing
protocol, a router discovery client or a static default route. Running a routing protocol on every host is
impractical, and a static default route is simple but a single point of failure. VRRP was designed to remove
that single point of failure without configuring routing or router discovery on every host ([RFC
2338](https://www.rfc-editor.org/rfc/rfc2338.html)).

**Where this lab fits.** This is the second lab of Designing and running an SD-WAN, the SD-WAN area's
last module. `routing-vrrp` taught VRRP on its own; here it meets the edges of `sdwan-network`, the
design choices of `sdwan-reading-design`'s "Two edges at one site", and an overlay it has to
watch. The module's last lab, `sdwan-troubleshooting`, follows.

## Before you start

- `routing-vrrp`: VRRP, its master and backup, priority,
  preemption, and `vrrp-track`, which lowers a router's priority when a link fails. This lab uses all of it.
- `sdwan-network`: SD-WAN edges joined to a hub by WireGuard tunnels, with Border Gateway Protocol (BGP)
  over each tunnel, and the edge's own stateful firewall.

## Scenario

Branch 5 is too important for one edge box. It has two: `e1` on the private WAN
`mpls`, `e2` on broadband Internet `inet`. Each one has a WireGuard tunnel to the head office hub `hq`
and an external BGP (eBGP) session over it, and both announce the branch's local area network (LAN),
`10.5.0.0/24`. The desk `pc` has one gateway address, `10.5.0.1`, which nobody answers yet.

| Node | Role | Addresses |
|---|---|---|
| `pc` | a desk at branch 5 | eth1 `10.5.0.10/24`, gateway `10.5.0.1` |
| `sw` | branch 5's LAN switch (a Linux bridge) | eth1 → pc, eth2 → e1, eth3 → e2 |
| `e1` | edge on the private line, Autonomous System (AS) 65105 | eth1 `10.5.0.2/24` (LAN), eth2 `172.16.5.2/30` → mpls, tunnel `wgm-hq` `10.201.0.11/31` |
| `e2` | edge on broadband, AS 65105 | eth1 `10.5.0.3/24` (LAN), eth2 `203.0.113.18/30` → inet, tunnel `wgi-hq` `10.202.0.11/31` |
| `hq` | the hub, AS 65100 | eth1 `10.0.0.1/24` (LAN), tunnels `wgm-e1` `10.201.0.10/31`, `wgi-e2` `10.202.0.10/31` |
| `srv` | head office server | eth1 `10.0.0.10/24`, a web page on port 80 |

`mpls` and `inet` are the providers. The design the network team wrote down:

1. `10.5.0.1` is VRRP group 5's address. `e1`, on the private line, is the master; `e2` takes over when `e1` can't do the job.
2. "Can't do the job" includes `e1` having no working tunnel, not only `e1` being off the LAN.
3. Traffic to the branch comes back through the edge that is master.

## Concepts for this lab

### Two edges, one gateway

A host has one default gateway address, so two edges need to share one. VRRP version 3 (Request for
Comments (RFC) 9568) does it: the edges form a group with a number, the Virtual Router ID (VRID), and a
virtual address. The master answers the Address Resolution Protocol (ARP) for that address with a Media Access Control (MAC) address
fixed by the VRID, `00:00:5e:00:01:05` for VRID 5 (RFC 9568 §7.3), and sends an advertisement every
second; the backup listens. The higher priority is master (1 to 254; 100 is the default), and a backup
with a higher priority than the master's takes over when preemption is on, which is the default in FRRouting (FRR)
(FRR's VRRP documentation).

One difference in words: RFC 9568 calls the forwarding router the Active Router, while FRR's output still
says Master ([RFC 9568 §1.1](https://www.rfc-editor.org/rfc/rfc9568.html#section-1.1)). This lab uses FRR's
word, master.

<details class="deeper"><summary>Going deeper: where the name Active Router comes from</summary>

VRRP version 3's current text, RFC 9568 (April 2024, A. Lindem and A. Dogra), updated the protocol's
terms to the inclusive-language guidelines of the Internet Engineering Task Force (IETF), which is where
Active Router comes from ([RFC 9568 §1.1](https://www.rfc-editor.org/rfc/rfc9568.html#section-1.1)).

</details>

Why a virtual MAC address, and not just a shared Internet Protocol (IP) address? Hosts then always resolve the gateway to the
same MAC, whichever edge is master, so nothing in their ARP caches has to change at a failover. RFC 9568
requires the master to answer ARP with the virtual MAC, never its physical one (§8.1.2).

The master also sends its advertisements from the virtual MAC, so that the LAN's switches learn which port
it is behind. Without that, switches would never learn it and would flood every packet sent to the gateway
([RFC 9568 §2.4](https://www.rfc-editor.org/rfc/rfc9568.html#section-2.4) and §7.2).

FRR's `vrrpd` sends and answers for the virtual MAC through a macvlan interface on top of the LAN port, one per
group, made before FRR starts (FRR's VRRP documentation). The lab made it already on both edges:
`vrrp4-5` on `eth1`, with `10.5.0.1` on it.

| Timer (RFC 9568 §6.1) | What it is | For `e2` at priority 100, advertisements every second |
|---|---|---|
| Skew_Time | `((256 − priority) × interval) / 256`: a lower priority waits longer | 0.61 s by the formula; FRR's `show vrrp` says 600 ms |
| Master_Down_Interval | `3 × interval + Skew_Time`: how long a backup waits without hearing the master | 3.61 s; `show vrrp` says 3600 ms |

### What VRRP can't see: the overlay

The overlay is the network of tunnels and the BGP routes over them. VRRP doesn't see it: it hears only
advertisements on the LAN. If `e1`'s private line fails, `e1` stays on the LAN, goes on advertising, and
stays master. The LAN's packets still go to `e1`, which has no tunnel left to send them into: the branch is
cut off while `e2` and its broadband are fine.

Many products tie a VRRP group to an object (an interface, a route, a reachability probe) and lower the
priority when it fails. FRR's `vrrpd` has no tracking: its VRRP commands set the addresses, priority,
preemption, advertisement interval and version, and shut a group down (FRR's VRRP documentation). So a
small script does it here, as `vrrp-track` did for a link in `routing-vrrp`.

`overlay-track NEIGHBOR VRID DECREMENT` (in `e1`'s shell) asks `bgpd` once a second whether the BGP session
to `NEIGHBOR`, the hub's end of the tunnel, is Established. When it isn't, it sets the group's priority to
the configured one minus `DECREMENT`; when it is again, back.

Why the BGP session and not the tunnel interface? A WireGuard interface stays up whether or not the far end
answers (`sdwan-network`, Part 5): the session over it is the first thing that notices the far end is gone.
So the tracking is only as fast as BGP: its hold time, 9 seconds here (`timers 3 9`), or Bidirectional
Forwarding Detection (BFD, RFC 5880) if it runs on the session.

### The way back, and the stateful firewall

VRRP picks the edge for the traffic leaving the branch. The traffic coming back is the hub's choice: BGP's
best path to `10.5.0.0/24`, among the two edges' announcements. If the hub picks the other edge, the
request leaves through one edge and the reply arrives through the other: asymmetric routing.

That matters because each edge's firewall is stateful. From the overlay into the LAN it lets in only
packets of connections it already tracks (`ct state established,related`, nftables' connection tracking).
A connection is tracked by the edge that saw its first packet. The edge that sees only the replies has no
such connection, so it drops them. A ping or a web page then fails although every route exists.

BGP chooses by local preference first, then the shortest AS path (RFC 4271 §9.1). Two ways to make the
hub's choice follow the master:

| Way | What it does | Holds after a failover? |
|---|---|---|
| The backup announces the LAN with a longer AS path (`set as-path prepend`) | the hub prefers the master's shorter path; the backup's is there when the master's is withdrawn | yes, as long as the master's announcement goes away when it can't forward: its tunnel down, or (FRR checks that the prefix is in the routing table before a `network` statement announces it) its LAN port down |
| The hub prefers the master by local preference | the same from the hub's side | the same, but set at every hub instead of once at the site |

A hub preference that points the other way (a higher local preference for the backup) beats any AS
path, so it has to go first.

## Part 1: One gateway for two edges

Look at the site first: the edges' tunnels and BGP, and the gateway nobody answers.

```bash on:pc
ping -c2 -W1 10.5.0.1
ip neigh show 10.5.0.1
```

```frr on:hq
show bgp summary
```

```frr on:e1
show vrrp
```

```show
title: A virtual gateway at branch 5
text: Step through how pc reaches its gateway once both edges run VRRP group 5.
simplifies: One advertisement per second is drawn as one; ARP replies are left out after the first.
simulate:
  - caption: e1 (priority 200) and e2 (priority 100) both run group 5 for 10.5.0.1. e1 has the higher priority, so it is master and advertises every second; e2 listens.
    send:
      - {path: [e1, sw, e2], label: "advert prio 200", color: "#1971c2"}
  - caption: pc asks who has 10.5.0.1. Only the master answers, with the group's virtual MAC 00:00:5e:00:01:05.
    send:
      - {path: [pc, sw, e1], label: "ARP 10.5.0.1?", color: "#868e96"}
      - {path: [e1, sw, pc], label: "00:00:5e:00:01:05", color: "#2b8a3e"}
  - caption: pc's packets for head office go to that MAC, so e1 forwards them into its tunnel over the private line.
    send:
      - {path: [pc, sw, e1, mpls, hq, srv], label: "→ 10.0.0.10", color: "#e8590c"}
```

**Predict.** Both edges will have the same virtual address and the same virtual MAC. If both were master
at once, what would `sw` see, and what would `pc`'s ARP cache say?

**Task 1.** Create VRRP group 5 with the address `10.5.0.1` on `eth1` of `e1` (priority 200) and `e2`
(the default priority, 100):

```frr on:e1
configure terminal
interface eth1
 vrrp 5 ip 10.5.0.1
 vrrp 5 priority 200
end
show vrrp 5
```

```frr on:e2
configure terminal
interface eth1
 vrrp 5 ip 10.5.0.1
end
show vrrp 5
```

From the run on Dec 25 (`show vrrp 5` trimmed to the lines that matter). Before the task, `pc`'s ARP
for `10.5.0.1` stayed `INCOMPLETE` and its pings got no answer. After it:

```text
e1# show vrrp 5
 Status (v4)                             Master
 Priority                                200
 Preempt Mode                            Yes
 Advertisement Interval                  1000 ms
 Skew Time (v4)                          210 ms
 Master Down Interval (v4)               3210 ms

e2# show vrrp 5
 Status (v4)                             Backup
 Priority                                100
 Advertisements Rx (v4)                  206
 Skew Time (v4)                          600 ms
 Master Down Interval (v4)               3600 ms

$ ping -c2 -W1 10.5.0.1; ip neigh show 10.5.0.1         (on pc)
2 packets transmitted, 2 received, 0% packet loss, time 1041ms
10.5.0.1 dev eth1 lladdr 00:00:5e:00:01:05 DELAY
```

`pc` has its gateway. It doesn't reach `srv` yet (Part 3 is about why).

## Part 2: Give the gateway up when the overlay is down

Pull `e1`'s private line on the provider's side and watch from `pc`. Then put it back.

```bash on:mpls
ip link set eth1 down
```

```bash on:pc
ping -c24 -i0.5 -W1 10.0.0.10 | tail -3
```

```frr on:e1
show vrrp 5
show bgp summary
```

```bash on:mpls
ip link set eth1 up
```

In the run on Dec 25, with VRRP running but nothing tracked (trimmed):

```text
$ ping -c24 -i0.5 -W1 10.0.0.10 | tail -3      (on pc, the line cut just before)
24 packets transmitted, 0 received, +3 errors, 100% packet loss, time 11706ms

e1# show vrrp 5
 Status (v4)                             Master
 Priority                                200

e1# show bgp summary
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.201.0.10     4      65100       143       148        0    0    0 00:00:42      Connect        0 hq via mpls

e1# show ip route 10.0.0.0/24
% Network not in table
```

`e1` is master with no route to head office: the `+3 errors` are its "network unreachable" answers.
`e2`, with a working tunnel, stays backup.

```show
title: e1 without its tunnel
text: Step through what happens when e1's private line fails and nothing tracks the overlay.
simplifies: BGP's keepalives and hold timer are shown as one step.
simulate:
  - caption: The private line fails on the provider's side. e1's LAN port is fine, so it goes on advertising group 5 at priority 200 and stays master.
    send:
      - {path: [e1, sw, e2], label: "advert prio 200", color: "#1971c2"}
    ports: {e1:eth2: {text: "line down", tone: bad}}
  - caption: After the hold time BGP drops the session to hq, and with it e1's only route to head office. pc's packets still go to e1, which drops them.
    send:
      - {path: [pc, sw, e1], label: "→ 10.0.0.10", color: "#c2255c", drop: "no route"}
  - caption: With overlay-track, the dead session takes e1's priority to 50. e2, at 100 and preempting, ignores the lower advertisements, and after its Master_Down_Interval it is master and sends a gratuitous ARP.
    send:
      - {path: [e2, sw, pc], label: "gratuitous ARP", color: "#2b8a3e"}
  - caption: pc's packets now reach e2 and its tunnel over broadband.
    send:
      - {path: [pc, sw, e2, inet, hq, srv], label: "→ 10.0.0.10", color: "#e8590c"}
```

**Predict.** `e1` will go to priority 50 when its session is down. Which of the two timers in Concepts
then decides how long `e2` waits, and why would a priority of 120 do nothing?

**Task 2.** On `e1`, track the BGP session to `hq`'s end of the tunnel, `10.201.0.10`, for group 5 with a
decrement of 150:

```bash on:e1
overlay-track 10.201.0.10 5 150
```

From the run on Dec 25:

```text
$ overlay-track                       (on e1)
tracking BGP to 10.201.0.10 for VRRP group 5 on eth1: priority 200 while established, 50 while not
log:
22:17:16.222 tracking BGP to 10.201.0.10 for vrrp 5 on eth1, decrement 150 (priority 200)
22:17:16.353 BGP to 10.201.0.10 Established: vrrp 5 priority 200
```

Part 4 fails the line again and times what this changes.

## Part 3: The way back

The gateway works, yet `pc` may not reach `srv`. Follow a ping and its reply.

```bash on:pc
ping -c3 -W1 10.0.0.10
curl -s -m3 http://10.0.0.10/
```

```frr on:hq
show ip bgp 10.5.0.0/24
show running-config
```

```bash on:e2
nft list table inet edge_fw
```

From the run on Dec 25, after Tasks 1 and 2 (trimmed):

```text
$ ping -c3 -W1 10.0.0.10              (on pc)
3 packets transmitted, 0 received, 100% packet loss, time 2039ms

hq# show ip bgp 10.5.0.0/24
Paths: (2 available, best #1, table default)
  65105
    10.202.0.11 from 10.202.0.11 (10.5.0.3)
      Origin IGP, metric 0, localpref 200, valid, external, best (Local Pref)
  65105
    10.201.0.11 from 10.201.0.11 (10.5.0.2)
      Origin IGP, metric 0, valid, external

$ nft list table inet edge_fw         (on e2)
		iifname "wg*" oifname "eth1" ct state established,related accept
		iifname "wg*" oifname "eth1" counter packets 63 bytes 5292 drop comment "from the overlay into the LAN: replies only"
```

Every route is there, and every reply was dropped: `hq` chose `e2` by local preference (`best (Local
Pref)`), and `e2`'s drop counter grew with the replies to requests `e1` had sent.

```show
title: A request out of e1, its reply into e2
text: Step through one ping while hq prefers e2's path to the branch.
simplifies: The tunnels' outer headers are left out.
simulate:
  - caption: pc's echo request goes to the master, e1. e1's connection tracking records the flow as it forwards it into wgm-hq.
    send:
      - {path: [pc, sw, e1, mpls, hq, srv], label: "echo request", color: "#e8590c"}
  - caption: srv answers. hq's best path to 10.5.0.0/24 is the one with the higher local preference, e2's, so the reply goes into wgi-e2.
    send:
      - {path: [srv, hq, inet, e2], label: "echo reply", color: "#e8590c"}
  - caption: e2 never saw the request, so the reply belongs to no connection it tracks. Its firewall lets only replies of tracked connections in from the overlay, and drops it.
    send:
      - {from: e2, to: sw, label: "echo reply", color: "#c2255c", drop: "edge_fw: not established"}
```

**Predict.** Removing `hq`'s preference for `e2` leaves two paths with the same AS path. With
`maximum-paths 4` on `hq`, what happens to the replies then?

**Task 3.** Make the replies come back through the master: remove `hq`'s preference for `e2`, and have
`e2` announce the LAN with its AS number prepended twice, so that `hq` prefers `e1` while `e1` has a
tunnel, and uses `e2` when `e1`'s announcement is gone. Leave the firewalls as they are.

```frr on:hq
configure terminal
router bgp 65100
 address-family ipv4 unicast
  no neighbor 10.202.0.11 route-map PREFER-BROADBAND in
end
```

```frr on:e2
configure terminal
route-map BACKUP-OUT permit 10
 description the backup edge: hq should send branch 5's traffic to the master
 set as-path prepend 65105 65105
exit
router bgp 65105
 address-family ipv4 unicast
  neighbor 10.202.0.10 route-map BACKUP-OUT out
end
```

From the run on Dec 25:

```text
hq# show ip bgp 10.5.0.0/24
Paths: (2 available, best #1, table default)
  65105
    10.201.0.11 from 10.201.0.11 (10.5.0.2)
      Origin IGP, metric 0, valid, external, best (AS Path)
  65105 65105 65105
    10.202.0.11 from 10.202.0.11 (10.5.0.3)
      Origin IGP, metric 0, valid, external

hq# show ip route 10.5.0.0/24
Routing entry for 10.5.0.0/24
  Known via "bgp", distance 20, metric 0, best
  * 10.201.0.11, via wgm-e1, weight 1

$ ping -c3 -W1 10.0.0.10; curl -s -m3 http://10.0.0.10/      (on pc)
3 packets transmitted, 3 received, 0% packet loss, time 2013ms
hello from srv
```

With the paths' AS lengths 1 and 3, `hq` installs only `e1`'s (`best (AS Path)`), so `maximum-paths 4`
has nothing to share.

## Part 4: Measure a failover

With all three tasks done, fail `e1`'s private line again while `pc` pings `srv` ten times a second, and
read the timeline from `ping`'s timestamps (`-D`, seconds since 1970) and `overlay-track`'s log. Start
the pings in the background, cut the line, and wait half a minute:

```bash on:pc
ping -D -i0.1 -c400 -W1 10.0.0.10 > /tmp/ping.txt 2>&1 &
```

```bash on:mpls
python3 -c 'import time; print("cut at %.3f" % time.time())'; ip link set eth1 down
```

Then list every gap of more than half a second between two lines of `ping`'s output:

```bash on:pc
tail -3 /tmp/ping.txt
python3 -c 'import re,sys; t=[float(x) for x in re.findall(r"^\[(\d+\.\d+)\].*icmp_seq", open(sys.argv[1]).read(), re.M)]; [print("gap %.2f s: last answer %.3f, next %.3f" % (b-a,a,b)) for a,b in zip(t,t[1:]) if b-a>0.5]' /tmp/ping.txt
```

```bash on:e1
cat /var/log/overlay-track.log
```

```bash on:mpls
ip link set eth1 up
```

From the run on Dec 25 (`pc`'s and `mpls`' clocks are the same host's; the log shows local time,
22:25:20.330 being the cut):

```text
cut at 1798237520.330

$ tail -3 /tmp/ping.txt
400 packets transmitted, 289 received, +2 errors, 27.75% packet loss, time 49721ms

gap 8.96 s: last answer 1798237520.306, next 1798237529.271
gap 4.50 s: last answer 1798237529.373, next 1798237533.877
gap 0.68 s: last answer 1798237533.877, next 1798237534.559

$ cat /var/log/overlay-track.log      (the last line)
22:25:30.352 BGP to 10.201.0.10 Idle: vrrp 5 priority 50
```

The two lines at 529.271 and 529.373 are the `+2 errors`, `e1`'s "unreachable" answers, not replies.
So `pc` heard nothing from `srv` from 520.306 to 533.877, 13.6 seconds:

| From the cut | What happened | Where it shows |
|---|---|---|
| 0 s | the line fails; `e1` stays master and sends `pc`'s pings into a dead tunnel | the last answer, 520.306 |
| 10.0 s | BGP's hold time (9 s) ran out, and `overlay-track`'s next poll saw it: priority 50 | `overlay-track`'s log, 22:25:30.352 |
| 13.5 s | `e2` waited its Master_Down_Interval (3.6 s) without an advertisement it accepts, became master and sent a gratuitous ARP | the next answer, 533.877 |

`hq` had dropped its own session to `e1` at about the same time, so the replies came back through `e2`.
The same run with BFD on `e1`'s and `hq`'s sessions (`neighbor … bfd`, typed on both):

```text
e1# show bfd peers brief
SessionId  LocalAddress                             PeerAddress                             Status
2097774150 10.201.0.11                              10.201.0.10                             up

cut at 1798237725.706
300 packets transmitted, 258 received, +2 errors, 14% packet loss, time 30911ms
gap 1.04 s: last answer 1798237725.695, next 1798237726.735
gap 3.33 s: last answer 1798237726.839, next 1798237730.169
22:28:47.335 BGP to 10.201.0.10 Idle: vrrp 5 priority 50
```

The outage was 4.5 seconds (725.695 to 730.169): BFD and the poll took 1.6 seconds instead of 10, and
VRRP's own 3.6 seconds were left. After the repair, in that run, BGP was up again 22 seconds after the
line and `e1` was master again; a 30-second ping across it lost nothing.

```show
title: Where the failover's seconds go
text: Step through the failover as the run measured it, from the cut to pc's first answer through e2.
simplifies: "Times from one run on Dec 25 with BFD off; the poll and the hold time vary by up to a second each."
simulate:
  - caption: "0 s: e1's private line fails. e1 is still master, so pc's pings go into a tunnel that no longer reaches hq."
    send:
      - {path: [pc, sw, e1], label: "→ 10.0.0.10", color: "#c2255c", drop: "dead tunnel"}
  - caption: "10.0 s: BGP's 9-second hold time has run out, and overlay-track's next poll sets e1's priority to 50."
    send:
      - {path: [e1, sw, e2], label: "advert prio 50", color: "#1971c2"}
    ports: {e1:eth1: {text: "priority 50", tone: warn}}
  - caption: "13.5 s: e2 has ignored the lower advertisements for its Master_Down_Interval, 3.6 s. It becomes master and sends a gratuitous ARP."
    send:
      - {path: [e2, sw, pc], label: "gratuitous ARP", color: "#2b8a3e"}
  - caption: pc's pings now leave through e2, and hq, which lost its session to e1 too, sends the replies back the same way.
    send:
      - {path: [pc, sw, e2, inet, hq, srv], label: "→ 10.0.0.10", color: "#2b8a3e"}
      - {path: [srv, hq, inet, e2, sw, pc], label: "reply", color: "#2b8a3e"}
```

**Explore (Runs tab).** The run fails one side of `e1` while `pc` sends 100 pings a second, and measures
the outage. Run it with **e1's private line goes silent** and BFD off, pin it, then run it with BFD on:
which part of the outage did BFD shorten, and which part is VRRP's own? Then pull **e1's LAN cable**:
why does that one need no tracking at all?

## Implementation notes

- FRR doesn't make the macvlan interface a group needs: it has to exist, in `bridge` mode, with the
  virtual address on it and not on the parent port (FRR's VRRP documentation). The lab's topology file
  makes `vrrp4-5` on both edges, as `routing-vrrp` does, and sets `arp_ignore=1` and `arp_announce=2` on
  `eth1`, so that `eth1` itself doesn't answer ARP for an address it doesn't hold.
- `overlay-track` polls once a second, so it adds up to a second to the detection. Its log
  (`/var/log/overlay-track.log`) has milliseconds.
- The edges' firewall is the table `inet edge_fw`, loaded by `/pyite-init.sh` at start.

## Summary

- You gave the branch one gateway address with VRRP: the master answers ARP for it with the group's virtual
  MAC, and the backup takes over when it no longer hears the master.
- VRRP sees only the LAN. Untracked, an edge with no working tunnel stayed master and the branch was cut
  off.
- You tied the priority to the BGP session over the tunnel, so that an edge that loses its overlay drops
  below the backup.
- VRRP picks the edge for traffic leaving the site. The hub's BGP best path picks the edge for traffic
  coming back.
- Each edge's stateful firewall drops replies to connections it never saw start, so both directions must use
  the same edge.
- A longer AS path announced by the backup made the hub follow the master, once the hub's own local
  preference for the backup was gone.
- The measured outage was two waits added up: noticing the dead session, then VRRP's Master_Down_Interval.
  BFD shortened only the first.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| VRRP group | Edges that share a virtual address, identified by a Virtual Router ID | Two edges, one gateway |
| Master | The edge that answers for the gateway address; RFC 9568 calls it the Active Router | Two edges, one gateway |
| Virtual MAC | The MAC address fixed by the group's number, the same whichever edge is master | Two edges, one gateway |
| Preemption | A backup with a higher priority than the master's takes over | Two edges, one gateway |
| Master_Down_Interval | How long a backup waits without hearing the master: three intervals plus the skew | Two edges, one gateway |
| Overlay tracking | Lowering an edge's VRRP priority while its BGP session over the tunnel is down | What VRRP can't see: the overlay |
| Asymmetric routing | A request leaves through one edge and its reply arrives through the other | The way back, and the stateful firewall |
| Stateful firewall | A firewall that lets in only packets of connections it already tracks | The way back, and the stateful firewall |
| AS path prepending | Announcing a route with extra copies of your AS number, so others prefer a shorter path | The way back, and the stateful firewall |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check sdwan-dual-edge
```

## Security lens

- Anyone on branch 5's LAN can send VRRP advertisements with priority 254 and become the gateway: VRRPv3
  has no authentication (RFC 9568 §9). Keep the LAN's switch ports for known devices, and watch for a new
  master you didn't expect (`show vrrp` on both edges). Earlier versions did carry authentication, and
  the RFC explains why it went: operational experience and analysis showed it didn't give enough
  security to overcome the vulnerability of misconfigured secrets. It also notes that cryptographic
  protection wouldn't stop a hostile node from acting as the master.
- The stateful firewall on each edge is what made the asymmetric path fail, and it is right to: making
  the firewall accept replies it never saw the start of ("loose" or stateless rules) would let in packets
  of connections no one inside opened. Fix the path, not the firewall.

## Further consideration

1. `e2` has no tracking. When is that a problem, given that `e1` has the higher priority anyway?
2. Instead of giving the gateway up, `e1` could keep it and send the traffic across the LAN to `e2`,
   with a BGP session between the two edges. What would the site gain, and what would the firewalls
   then see?
3. When `e1`'s line comes back, BGP comes up, `hq` prefers `e1`'s path again, `overlay-track` puts
   priority 200 back, and `e1` preempts after its own Master_Down_Interval. In the run on Dec 25 `pc`
   lost nothing through that. Which order of those events would make replies arrive at `e1` before it
   is master, and what would a short delay before restoring the priority (a hold-down) protect against?
4. After a failover, the connections that were open through `e1` are unknown to `e2`'s connection
   tracking. Which applications would notice, and how do products that pair two edges deal with it?

## Reference

- [RFC 9568](https://www.rfc-editor.org/rfc/rfc9568.html): VRRP version 3: §1.1 (inclusive terminology), §2.4 (why a virtual MAC), §7.2 (advertisements sent from the virtual MAC so learning bridges find the LAN segment), §8.1.2 (ARP replies carry the virtual MAC), §6.1 (Skew_Time, Master_Down_Interval), §6.4 (the backup and master states, preemption), §7.3 (the virtual MAC address), §9 (security) (Parts 1, 2, 4)
- [RFC 2338](https://www.rfc-editor.org/rfc/rfc2338.html): *Virtual Router Redundancy Protocol* (Knight et al.; Ascend, Microsoft, Nokia, DEC, IBM; April 1998), the first VRRP and its introduction (Concepts, Background)
- [RFC 2281](https://www.rfc-editor.org/rfc/rfc2281.html): *Cisco Hot Standby Router Protocol* (Li, Cole, Morton, Li; March 1998, Informational) (Introduction)
- [FRR VRRP](https://docs.frrouting.org/en/latest/vrrp.html): `vrrpd`, the macvlan interface per group, `vrrp ip`, `vrrp priority`, `vrrp preempt` (Parts 1, 2)
- [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html): `neighbor timers`, `neighbor bfd`, `route-map`, `set as-path prepend`, `set local-preference`, `bgp network import-check` (Parts 2, 3)
- [FRR BFD](https://docs.frrouting.org/en/latest/bfd.html): the default intervals (300 ms) and detect multiplier (3) (Part 4)
- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html) §9.1: BGP's decision process, local preference before AS path length (Part 3)
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): BFD (Part 4)
- [nftables wiki: Matching connection tracking stateful metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation): `ct state established,related` (Part 3)
- [wg(8)](https://man7.org/linux/man-pages/man8/wg.8.html): `show`, `latest handshake` (Part 2)
- The lab's `overlay-track` (in `/pyite-init.sh` on `e1` and `e2`) and `routing-vrrp`'s `vrrp-track` (Part 2)
