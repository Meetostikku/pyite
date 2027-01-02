# The circuit first, the VPN as its backup

## Introduction

**Where the series stands.** `cloud-hybrid-primer` told how the virtual private network (VPN) and the
private circuit came to be, the VPN first at Amazon Web Services (AWS) and the circuit two years later, and
named the design most networks end with: a circuit for normal days, a VPN for the day it fails. The series
`cloud-hybrid-dc` has built both; this lab makes them work as primary and backup.

**The problem it solves.** A packet from `lan1` to `app1` and its reply are routed by different routers. `onprem1` chooses how the data center sends to `10.20.0.0/16`; the transit gateway chooses how the cloud sends to `192.168.10.0/24`. Each choice is made with the routes that router has, by its own rules. If they choose differently, traffic goes out one way and back the other: *asymmetric* routing. It works until a stateful firewall sees only half of each conversation, or until someone tries to troubleshoot it.

**Where this lab fits.** This is the fourth lab of the series `cloud-hybrid-dc`, in the module "VPN and
private circuits", after `direct-connect`. `cloud-hybrid-reading-circuits` Part 4 explained which route wins.
The next lab, `dx-traffic-engineering`, chooses between the two circuits.

## Before you start

- `cloud-hybrid-dc-direct-connect`: the circuits and their Border Gateway Protocol (BGP) sessions, which this lab starts from.
- `cloud-hybrid-reading-circuits`, Part 4: circuit or VPN, which route wins; and Part 2: Bidirectional Forwarding Detection (BFD), the fast failure detection the circuits run.

## Scenario

Kestrel Water's data center now has two ways to the cloud: the VPN over the Internet, and two AWS Direct Connect circuits. The last lab ended with the cloud answering over the circuits while `lan1`'s traffic still left by the VPN. Kestrel wants the circuits for everything, in both directions, and the VPN only when both circuits are gone. Your job: make the data center choose the circuits too, then fail them and watch the traffic move to the VPN and back.

| Node | Role | Addresses | Autonomous system (AS) |
|---|---|---|---|
| `onprem1` | the VPN router: tunnel 1 (`169.254.10.2`) primary, tunnel 2 standing by; the Local Area Network (LAN) `192.168.10.0/24` on `eth3` | `192.168.255.0` to `onprem2` | 65010 |
| `onprem2` | the circuit router: virtual LAN (VLAN) 101 to `dx1`, VLAN 102 to `dx2` | `169.254.101.2`, `169.254.102.2`; `192.168.255.1` to `onprem1` | 65010 |
| `dx1`, `dx2` | Direct Connect locations 1 and 2, built by the lab | `169.254.101.1`, `169.254.102.1` | 64513 to you |
| `hub` | the transit gateway, route table `tgw-rt` | VPN tunnels `169.254.10.1`, `.5`; Direct Connect gateway links `10.255.101.1`, `10.255.102.1` | 64512 |
| `lan1`, `app1` | a server in the data center, the virtual machine in the Virtual Private Cloud (VPC) | `192.168.10.10`, `10.20.1.10` | |

## Concepts for this lab

**The cloud's choice is documented.** For the same prefix from different attachment types, a transit gateway evaluates "the most specific route for the destination address" first, then ranks attachment types: "Direct Connect gateway-propagated routes" come before "Site-to-Site VPN-propagated routes" (AWS, *How AWS Transit Gateway works*). Only between routes of the *same* type do BGP attributes decide: shorter AS path, then lower Multi-Exit Discriminator (MED), then external BGP (eBGP) over internal BGP (iBGP).

A virtual private gateway does the same: it prefers BGP routes from Direct Connect over BGP routes from a VPN, longest prefix first (AWS, *Route tables and Site-to-Site VPN route priority*). In this lab the cloud side has no attachment types to rank, so `dx1` and `dx2` give the circuits' routes local preference 200, above the VPN's 100: the lab's way of getting the same result.

**Longest prefix comes first.** That first rule cuts both ways. If `onprem1` announced `192.168.10.0/25` over the VPN while the circuits carried only the `/24`, the transit gateway would send half the LAN's traffic over the VPN, attachment ranking or not. A backup must announce the same prefixes as the primary, never more specific ones.

The rule comes from Internet routing, not from AWS. Classless Inter-Domain Routing (CIDR), written up in its current form as Request for Comments (RFC) 4632, replaced address classes with prefixes of any length so that routes could be aggregated, and states as its first rule of route advertisement that "Forwarding in the Internet is done on a longest-match basis" ([RFC 4632 §5.1](https://www.rfc-editor.org/rfc/rfc4632.html#section-5.1)).

Its security considerations name the cost: traffic "can be hijacked by advertising a prefix for a given destination that is more specific than the aggregate" ([RFC 4632 §12](https://www.rfc-editor.org/rfc/rfc4632.html#section-12)). An accidental /25 over the VPN is the same mechanism, without the malice. Who wrote CIDR, and when, is told in the Introduction of `cloud-design-zones-address-plan`, in the Cloud design module.

**The data center's choice is yours.** `onprem1` hears `10.20.0.0/16` twice: over eBGP from the VPN, and over iBGP from `onprem2`. With equal local preference (100) and equal AS path length (one AS each), FRR reaches the rule *eBGP over iBGP* and keeps the VPN. Local preference is the rule FRR checks first after weight, and it is carried to every router in the AS over iBGP, so the router that hears the circuits can set it once for everyone.

**Why local preference behaves this way.** RFC 4271 is the reason: local preference "SHALL be included in all UPDATE messages" a router sends to its internal peers, and "the higher degree of preference MUST be preferred", while it is never sent to external peers ([RFC 4271 §5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5)). One router sets it, every router in the AS agrees, and no neighbor outside sees it.

Microsoft advises the same for ExpressRoute with a site-to-site VPN as its backup: Azure prefers ExpressRoute by default, and the customer edge routers raise the local preference of the routes received over the circuit above the default 100 (Microsoft Learn, *Site-to-site VPN as a backup for ExpressRoute*).

## Part 1 — The data center prefers the circuits too

**Why.** The cloud already sends by the circuits; the data center doesn't. Make them agree.

```on:onprem1
show bgp ipv4 unicast 10.20.0.0/16
```

```text
BGP routing table entry for 10.20.0.0/16, version 5
Paths: (3 available, best #1, table default)
  Advertised to peers:
  169.254.10.1 169.254.10.5 192.168.255.1
  64512
    169.254.10.1 from 169.254.10.1 (169.254.10.1)
      Origin incomplete, metric 0, valid, external, best (Peer Type)
      Last update: Fri Dec 25 02:36:57 2026
  64513
    192.168.255.1 from 192.168.255.1 (192.168.255.1)
      Origin incomplete, localpref 100, valid, internal
      Last update: Fri Dec 25 02:41:23 2026
  64512
    169.254.10.5 from 169.254.10.5 (169.254.10.1)
      Origin incomplete, metric 0, localpref 50, valid, external
      Last update: Fri Dec 25 02:36:55 2026
```

```show
title: Local preference set once, used by both data center routers
text: Step through onprem2 raising the circuits' routes, and onprem1 changing its mind.
simplifies: One prefix, 10.20.0.0/16; tunnel 2's path (local preference 50) is left out of the table, and the two circuits are drawn as one.
stage:
  nodes:
    lan1: {at: [40, 140], kind: host}
    onprem1: {at: [230, 140], kind: router, label: "VPN router"}
    onprem2: {at: [440, 40], kind: router, label: "circuit router"}
    hub: {at: [700, 140], kind: router, label: "transit gateway"}
    app1: {at: [900, 140], kind: host}
  links: [lan1-onprem1, onprem1-onprem2, {onprem2-hub: circuits}, {onprem1-hub: VPN}, hub-app1]
tables:
  "onprem1: 10.20.0.0/16":
    columns: [path, local pref, rule that decides]
    rows: [["VPN tunnel 1 (eBGP)", "100", "best: Peer Type"], ["onprem2 (iBGP)", "100", "-"]]
simulate:
  - caption: "Before Task 1, lan1's request leaves by the VPN, and app1's reply comes back by the circuits."
    send:
      - {path: [lan1, onprem1, hub, app1], label: request, color: "#e8590c"}
      - {path: [app1, hub, onprem2, onprem1, lan1], label: reply, color: "#c2255c", at: 1.2}
  - caption: "onprem2 sets local preference 200 on what the circuits send, and passes 10.20.0.0/16 to onprem1 over iBGP with that value."
    send: [{from: onprem2, to: onprem1, label: "10.20.0.0/16, LP 200", color: "#2b8a3e"}]
    tables: {"onprem1: 10.20.0.0/16": {set: [["onprem2 (iBGP)", "200", "best: Local Pref"], ["VPN tunnel 1 (eBGP)", "100", "-"]]}}
  - caption: "onprem1 now sends to the cloud through onprem2. Request and reply both use the circuits; the VPN carries nothing, but its sessions stay up."
    send:
      - {path: [lan1, onprem1, onprem2, hub, app1], label: request, color: "#e8590c"}
      - {path: [app1, hub, onprem2, onprem1, lan1], label: reply, color: "#c2255c", at: 1.2}
```

**Predict.** Task 1 changes only `onprem2`. Why does `onprem1`'s choice change, and would AS path prepending toward `onprem1` have done the same?

**Task 1.** On `onprem2`, give every route from both circuit locations local preference 200, with an inbound route-map.

```on:onprem2
configure terminal
route-map FROM-CIRCUIT permit 10
 set local-preference 200
exit
router bgp 65010
 address-family ipv4 unicast
  neighbor 169.254.101.1 route-map FROM-CIRCUIT in
  neighbor 169.254.102.1 route-map FROM-CIRCUIT in
 exit-address-family
end
```

```vendors
junos:
  cmd: |
    protocols {
      bgp {
        group ibgp {
            type internal;
            local-preference 150;
  doc: https://learn.microsoft.com/en-us/azure/expressroute/use-s2s-vpn-as-backup-for-expressroute-privatepeering
```

Then look on `onprem1` again, and run **lan1 traces to app1** in **Tests**:

```on:onprem1
show bgp ipv4 unicast 10.20.0.0/16
```

```text
BGP routing table entry for 10.20.0.0/16, version 6
Paths: (3 available, best #1, table default)
  Advertised to peers:
  169.254.10.1 169.254.10.5
  64513
    192.168.255.1 from 192.168.255.1 (192.168.255.1)
      Origin incomplete, localpref 200, valid, internal, best (Local Pref)
      Last update: Fri Dec 25 02:46:33 2026
  64512
    169.254.10.1 from 169.254.10.1 (169.254.10.1)
      Origin incomplete, metric 0, valid, external
      Last update: Fri Dec 25 02:36:56 2026
  64512
    169.254.10.5 from 169.254.10.5 (169.254.10.1)
      Origin incomplete, metric 0, localpref 50, valid, external
      Last update: Fri Dec 25 02:36:54 2026
traceroute to 10.20.1.10 (10.20.1.10), 30 hops max, 60 byte packets
 1  192.168.10.1  0.133 ms
 2  192.168.255.1  0.062 ms
 3  169.254.102.1  0.071 ms
 4  10.255.102.1  0.118 ms
 5  *
 6  10.20.1.10  0.156 ms
```

In the lab's run, this way out went by location 2 (`169.254.102.1`, then the gateway's `10.255.102.1`): `onprem2` has both circuits' routes, at local preference 200 each, and another run of the same capture went by location 1 (`169.254.101.1`, `10.255.101.1`): with the two tied, either can be yours. Hop 5, the lab's VPC router (`vrouter`), doesn't answer probes whose time to live (TTL) ran out, so it is a star; hop 6 is `app1` itself.

**Why `-T -p 80`.** A plain `traceroute` sends User Datagram Protocol (UDP) probes to ports 33434 and up (traceroute(8)). `app1`'s security group allows only the Internet Control Message Protocol (ICMP) and Transmission Control Protocol (TCP) port 80 from the data center, and a security group drops everything it doesn't allow, without an answer, so from hop 5 on a plain traceroute ends in a column of stars.

`-T` sends TCP SYN (synchronize) segments instead, and `-p 80` aims them at the port the security group allows: the probes reach `app1`, and `app1` answers the last one. That is the habit on any cloud network: trace with the protocol and port the application uses, and a security group lets the trace through as it lets the application through.

- `-T`: probes are TCP SYN segments (it needs root, which the lab's shells are).
- `-p 80`: the destination port of the probes.
- `-q1 -w1`: one probe per hop, and wait at most 1 s for its answer.

```show
title: The traceroute's SYNs, live
text: "Live: run lan1 traces to app1 in Tests. Each probe is a TCP SYN to port 80 on lan1–onprem1, the same kind of packet a web request starts with, so app1's security group lets it through."
live: {link: "lan1:eth1", filter: "tcp dst port 80 and tcp[tcpflags] & tcp-syn != 0", label: "SYN to 80", color: "#1c7ed6"}
```

### What happened

`best (Local Pref)`: the decision ended at the first rule that differed. The Predict: local preference travels with the route over iBGP, so `onprem2`'s value is what `onprem1` sees; it never leaves the AS, so the cloud never sees it.

AS path prepending would not have done it: a prepend can only make a path look worse, the circuit's path needed to look better, and AS path length is compared after local preference anyway. Prepending is a message to *another* AS.

The VPN is still ready: its sessions stay `Established` and its routes stay in the table, only not chosen. In the Juniper tab, the customer edge router in Microsoft's example sets local preference 150 on its iBGP group, the same idea placed on the session toward its firewall.

```quiz
question: "Kestrel's VPN router announced 192.168.10.0/25 and 192.168.10.128/25 over the VPN, and onprem2 only 192.168.10.0/24 over the circuits. Which way does the transit gateway send to lan1 (192.168.10.10)?"
choices:
  - text: "By the VPN, because the most specific route is evaluated before attachment types"
    correct: true
    why: "The transit gateway looks for the longest matching prefix first; only routes with the same CIDR are ranked by attachment type."
  - text: "By the circuits, because Direct Connect always beats a VPN"
    why: "Only for the same prefix. A longer prefix wins before attachment types are compared."
  - text: "Over both, by ECMP"
    why: "ECMP is never across attachment types, and here the prefixes differ anyway."
```

## Part 2 — Fail the circuits, and come back

**Why.** A backup nobody tests is a hope. Microsoft's guidance for exactly this design warns that a passive connection "would often fail alongside the primary connection" because nobody maintains it. Test it now, while you can watch.

**How.** The outage test makes `onprem2` drop everything on both VLAN subinterfaces for 30 seconds while the ports stay up, a failure somewhere in the facility. Then:

| Time | What happens | Who notices |
|---|---|---|
| about 0.9 s | three Bidirectional Forwarding Detection (BFD) packets missed on each circuit | BFD on `onprem2`, `dx1` and `dx2` |
| at once | BGP closes both circuit sessions; `onprem2` withdraws `10.20.0.0/16` from `onprem1`, and `dx1`, `dx2` withdraw `192.168.10.0/24` from `hub` | BGP |
| at once | `onprem1` falls back to VPN tunnel 1; `hub` to its VPN paths | best-path selection |
| after 30 s | the circuits answer again; BFD comes up, then BGP, and local preference 200 pulls traffic back | BFD, BGP |

```show
title: Both circuits go dark, and come back
text: Step through the outage test, as the lab ran it.
simplifies: The two circuits are drawn as one link; BFD and BGP packets are left out, only their verdicts are shown.
stage:
  nodes:
    lan1: {at: [40, 140], kind: host}
    onprem1: {at: [230, 140], kind: router}
    onprem2: {at: [440, 40], kind: router}
    hub: {at: [700, 140], kind: router}
    app1: {at: [900, 140], kind: host}
  links: [lan1-onprem1, onprem1-onprem2, {onprem2-hub: circuits}, {onprem1-hub: VPN}, hub-app1]
tables:
  "hub, tgw-rt: 192.168.10.0/24":
    columns: [next hop, by]
    rows: [["10.255.101.0, 10.255.102.0", circuits]]
simulate:
  - caption: "Steady state: both directions use the circuits."
    send: [{path: [lan1, onprem1, onprem2, hub, app1], label: ping, color: "#e8590c"}]
  - caption: "Both circuits go dark; the ports stay up. After about 900 ms BFD declares both locations down, and BGP closes the sessions and withdraws their routes."
    links: {onprem2:hub: down}
    ports: {onprem2:hub: {text: BFD down, tone: bad}}
  - caption: "hub's best route to the data center is now VPN tunnel 1, and onprem1's to the cloud too. In the lab's run, lan1 lost 5 pings sent 0.2 s apart: about one second."
    tables: {"hub, tgw-rt: 192.168.10.0/24": {set: [["169.254.10.2", "VPN tunnel 1"]], del: ["10.255.101.0, 10.255.102.0"]}}
    send: [{path: [lan1, onprem1, hub, app1], label: ping, color: "#e8590c"}]
  - caption: "After 30 s the circuits answer again. BFD and BGP come back within seconds, and local preference 200 moves both directions back to the circuits."
    links: {onprem2:hub: up}
    ports: {onprem2:hub: {text: BFD up, tone: ok}}
    tables: {"hub, tgw-rt: 192.168.10.0/24": {set: [["10.255.101.0, 10.255.102.0", circuits]], del: ["169.254.10.2"]}}
    send: [{path: [lan1, onprem1, onprem2, hub, app1], label: ping, color: "#e8590c"}]
```

```show
title: The backup carries the pings, live
text: "Live: run Both circuits go dark for 30 seconds in Tests while lan1 pings. On onprem1–inet1 the tunnel's ESP packets carry the BGP keepalives all the time; during the outage lan1's pings ride in them too, five a second."
live: {link: "onprem1:eth1", filter: ESP, label: "ESP", color: "#2b8a3e"}
```

**Predict.** While both circuits are dark, which next hop will `hub` use for `192.168.10.0/24`? (`cloud-hybrid-dc-vpn-failover` decided which tunnel is primary.)

**Task 2.** In **Tests**, start **lan1 pings app1 five times a second for 45 seconds**, then **Both circuits go dark for 30 seconds**. While the circuits are dark, look on `hub`:

```on:hub
show bgp vrf tgw-rt ipv4 unicast 192.168.10.0/24
```

```text
BGP routing table entry for 192.168.10.0/24, version 9
Paths: (2 available, best #1, vrf tgw-rt)
  Advertised to peers:
  10.255.101.0 10.255.102.0 169.254.10.2 169.254.10.6
  65010
    169.254.10.2 from 169.254.10.2 (192.168.255.0)
      Origin IGP, metric 0, valid, external, best (AS Path)
      Last update: Fri Dec 25 02:36:56 2026
  65010 65010 65010
    169.254.10.6 from 169.254.10.6 (192.168.255.0)
      Origin IGP, metric 0, valid, external
      Last update: Fri Dec 25 02:36:54 2026
```

```bash on:hub
ip route show vrf tgw-rt 192.168.10.0/24
```

```text
192.168.10.0/24 nhid 92 via 169.254.10.2 dev vpn0t1 proto bgp metric 20
```

Then, on `ctl`, write the next hop's address into `/root/answers/backup-next-hop`:

```bash on:ctl
mkdir -p /root/answers
echo <the next hop> > /root/answers/backup-next-hop
```

When the ping test ends, its last lines give the loss:

```text
--- 10.20.1.10 ping statistics ---
225 packets transmitted, 220 received, 2.22222% packet loss, time 46577ms
rtt min/avg/max/mdev = 0.164/0.547/16.677/1.448 ms
```

In the lab's run, the outage test went dark at 02:49:56 and gave the circuits back at 02:50:26, and the only gap in the ping's sequence numbers was 5 echo requests in a row, 1 s at five a second. Your times and counts differ a little from run to run.

### What happened

The Predict: `169.254.10.2`, `onprem1`'s end of tunnel 1. The circuits' paths were withdrawn, so the VPN paths, there all along, became best; of those, tunnel 2's AS path is longer (the previous lab prepended it), so tunnel 1 won.

The loss, 5 pings or about 1 s, was about the BFD detection time, 900 ms, plus the moment to install the new routes. Without BFD the same failure would have lasted until BGP's 90-second hold time ran out on each side. Coming back cost nothing visible: the VPN kept carrying traffic until the circuits' routes were back and better. Microsoft measured its own test of this design the same way, with a traceroute before and after, and "a few seconds (less than 10)" for the switch.

```quiz
question: "During the outage, BFD on onprem2 declares both circuits down after 900 ms. What would happen with BFD on and no `timers 30 90` on the neighbors, in FRR 10.4?"
choices:
  - text: "BGP would wait about 30 s more after BFD went down before closing the session, so the outage would last that long"
    correct: true
    why: "In FRR 10.4.1, a neighbor without a hold time of its own starts a 30-second BFD hold timer instead of closing at once."
  - text: "Nothing: BFD always closes the session at once"
    why: "That is the intent, and newer FRR does it, but the version in this lab needs the neighbor's own timers for it."
  - text: "BGP would never notice"
    why: "It would, at the latest when the hold time negotiated with the cloud side, 90 s, runs out."
```

## Part 3 — Measure it: BFD on and off

**Why.** Part 2 showed one outage with BFD on. The design question is what BFD buys you, and the only honest answer is a measurement: the same failure, timed from both ends, with and without it.

```show
title: The same dark circuits, two detectors
text: Step through what each end waits for, with BFD and without it.
simplifies: The two circuits are drawn as one link; keepalives and BFD packets are left out, only their timers are shown.
stage:
  nodes:
    onprem1: {at: [60, 140], kind: router, label: "VPN router"}
    onprem2: {at: [330, 40], kind: router}
    hub: {at: [700, 140], kind: router, label: "transit gateway"}
  links: [onprem1-onprem2, {onprem2-hub: circuits}, {onprem1-hub: VPN}]
tables:
  "who notices the dark circuits":
    columns: [detector, timer, noticed after]
    rows: [["BFD", "300 ms × 3", "about 0.9 s"], ["BGP hold time", "90 s", "up to 90 s"]]
simulate:
  - caption: "The circuits go dark; ports and VLANs stay up, so nothing at the link layer tells anyone."
    links: {onprem2:hub: down}
  - caption: "With BFD on, three missed control packets close both circuits' BGP sessions on both ends: both directions move to the VPN in about a second."
    ports: {onprem2:hub: {text: "BFD down", tone: bad}}
  - caption: "With BFD off, each end waits until no keepalive has arrived for the hold time, 90 s. A keepalive comes every 30 s, so that is 60 to 90 s after the failure, and each end's count started at its own last keepalive."
    ports: {onprem2:hub: {text: "hold timer", tone: warn}}
```

**Try it.** Open **Experiments → Runs** and press **Run**. Each run makes both circuits go dark 3 s in, reads both ends' routes once a second while `lan1` pings `app1`, and gives the circuits back at 100 s; it takes about two minutes. Pin the result. Then set the lever **BFD on onprem2's circuit sessions** to **Off** and run again. **Reset** puts BFD back on.

- **onprem1 on the VPN after** and **The cloud on the VPN after**: when each end's route moved to a tunnel, counted from the moment the circuits went dark.
- **Pings answered again after** and **Pings lost**: what `lan1` saw.
- **Circuits in use again after the light**: how long the way back took once the circuits answered again.

**Predict.** With BFD off on `onprem2` only, `dx1` and `dx2` still run BFD. Does the cloud's end move faster than `onprem2` does?

**What happened.** With BFD on, both ends moved within about a second and only a ping or two was lost. With it off, `onprem2` and the cloud both wait for BGP: the run's tiles show when each end's hold time ran out, which the timers (keepalive 30 s, hold 90 s) put between 60 and 90 s after the failure, and every ping in between is lost.

The Predict: no. BFD needs both ends. With the lever off, `show bfd peers brief` on `onprem2` lists `Session count: 0`: `onprem2` stops sending BFD packets at all, so the cloud's BFD session for each circuit is already down before the failure and has nothing left to report, and AWS's side, too, can only wait for its hold time. That is the case for leaving BFD on, on every circuit. On the way back, BFD made no difference: the sessions open again at BGP's next connection attempt, and the run nudges a session that waits for its retry timer after 15 s.

```quiz
question: "A colleague proposes BGP timers of 1 s keepalive and 3 s hold time on the circuits instead of BFD. Why is BFD still the better choice?"
choices:
  - text: "BFD runs in a separate, light process at a few hundred milliseconds, while BGP keepalives that fast load the routing process and can close sessions when it is busy"
    correct: true
    why: "BFD was made for fast detection (RFC 5880); BGP's hold time is meant for seconds to minutes."
  - text: "AWS refuses hold times below 90 s on Direct Connect"
    why: "The lab's 90 s is its own choice; the point is what each mechanism is built for."
  - text: "BFD also detects a wrong MD5 key"
    why: "BFD knows nothing about BGP's keys; it only tells whether the path forwards packets."
```

<details class="deeper"><summary>Going deeper: planned maintenance, and why your local preference ignores AWS's prepend</summary>

Before planned work on one of its devices, Direct Connect signals it on the routes it sends over the affected virtual interface (VIF): it prepends its AS three more times, and adds the communities `7224:2200` and `65535:0`, the well-known GRACEFUL_SHUTDOWN of Request for Comments (RFC) 8326 (AWS, *Direct Connect routing policies and BGP communities*). It does so "while the BGP session is still established", so a network that acts on the signals moves its traffic before the session goes down: "make-before-break".

`onprem2` would not act on any of it. `FROM-CIRCUIT` sets local preference 200 on every route from the circuits, and local preference is compared before AS path length, so the longer path from the location under maintenance is still best until its session closes: a break-before-make, timed by BFD as in Part 2. To act on the signals, put a rule ahead of the one that sets 200:

```text
route-map FROM-CIRCUIT permit 5
 match community MAINTENANCE
 set local-preference 50
```

with `bgp community-list standard MAINTENANCE permit 7224:2200` (or `65535:0`). Routes from the location under maintenance then fall below the other location's and the VPN's, and traffic moves while the session is still up. *Graceful restart*, the capability both ends advertise in `show bgp neighbors` ("Graceful Restart Capability: advertised and received"), solves a different problem: it keeps routes in place while the *other* end's BGP process restarts with its forwarding still working (RFC 4724). It does nothing for a circuit that stops forwarding, which is what BFD is for.

</details>

## The real cloud against what we built

| | AWS transit gateway | AWS virtual private gateway | Azure ExpressRoute with a site-to-site VPN | Google Cloud Interconnect with high availability (HA) VPN | This lab |
|---|---|---|---|---|---|
| cloud's choice, same prefix | most specific first; then Direct Connect gateway-propagated before VPN-propagated | Direct Connect BGP routes before VPN BGP routes, longest prefix first | "Azure will prefer routing over ExpressRoute" | on-premises routers compare the MED Cloud Router sends: a *base advertised priority* per BGP session, default 100; larger values on the VPN's sessions to deprioritize them | local preference 200 on `dx1`, `dx2` |
| to make the cloud prefer the VPN | a more specific prefix over the VPN | the same | "advertise more specific routes" through the VPN | (on the cloud side: priorities) | a longer prefix over the VPN |
| data center's choice | yours: local preference on the circuit's routes | yours | yours: the example raises it to 150 | yours, and the lower MED as Cloud Router sends it | `FROM-CIRCUIT`, 200 |
| MED on routes you send without one | 0 on Direct Connect, 100 on VPN | | | (the cloud *sends* a MED: 100 by default) | |

## Summary

- A request and its reply are routed by different routers: yours choose the way to the cloud, and the transit gateway chooses the way back.
- For the same prefix, a transit gateway ranks a Direct Connect gateway's routes above a VPN's; a more specific prefix wins before that ranking is looked at.
- A backup link must announce the same prefixes as the primary, never more specific ones.
- You set local preference 200 once, on the router that hears the circuits, and internal BGP carried it to the VPN router, so both directions now use the circuits.
- When both circuits went dark, BFD closed their sessions in about a second and the VPN's routes, there all along, became the best ones.
- With BFD off, each end waits for its hold time, 60 to 90 seconds after the failure with this lab's timers, and every ping in between is lost.
- BFD needs both ends: when one router stops running it, the other end has nothing to report either.
- Trace with the protocol and port the application uses, because a security group silently drops everything else.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Asymmetric routing | traffic that goes out one way and comes back another | Concepts for this lab |
| Attachment type | what a transit gateway's route came from, such as a Direct Connect gateway or a VPN; it ranks equal prefixes | Concepts for this lab |
| Longest match | the most specific route that covers a destination is used first | Concepts for this lab |
| Local preference | a rank that one router gives a route and internal BGP carries to every router in the AS | Concepts for this lab |
| Hold time | how long BGP waits without a keepalive before it closes a session | Part 3 |
| Bidirectional Forwarding Detection (BFD) | control packets whose loss closes the BGP session, after 0.9 seconds here | Part 2 |
| Security group | a set of allow rules; it drops everything else without an answer | Part 1 |
| Graceful shutdown | a well-known community that announces maintenance while the session is still up | Part 3 |
| Make-before-break | moving traffic to the new path before the old one goes down | Part 3 |

## Verify

```console
labctl check cloud-hybrid-dc-dx-vpn-backup
```

## Security lens

- **A backup is a second door.** The VPN terminates on a public address all the time, not only during an outage. Keep its keys, its Internet Key Exchange (IKE) filters and its prefix lists as strict as on day one.
- **Someone can steer you.** Whoever can announce a more specific prefix into either path wins the transit gateway's first rule. Filter what `onprem1` and `onprem2` accept from the LAN side and what they announce, with the same prefix list on both.
- **Notice a failover.** A route to `192.168.10.0/24` on `hub` with next hop `169.254.10.2`, or `onprem1`'s route through `tunnel1`, means the circuits are down; alarm on the route, not only on the sessions. Test the failover on a schedule, in a maintenance window.

## Further consideration

1. Kestrel's firewall sits on `onprem1`'s LAN port and keeps state. During the outage both directions moved together. What would it see if only the cloud side had moved to the VPN, and how would you notice that in the lab?
2. The Going deeper's rule moves the data center's own traffic off a location under maintenance. What decides the cloud's direction during the same work, and does Kestrel need to change anything for it?

## Reference

- [AWS, *How AWS Transit Gateway works*](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html), Route evaluation order: most specific route first, attachment types ranked, BGP attributes within a type, default MEDs 0 and 100 (Concepts, comparison)
- [AWS, *Route tables and Site-to-Site VPN route priority*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-route-priority.html): a virtual private gateway prefers Direct Connect BGP routes over VPN BGP routes, longest prefix first (Concepts, comparison)
- [AWS, *Direct Connect routing policies and BGP communities*](https://docs.aws.amazon.com/directconnect/latest/UserGuide/routing-and-bgp.html): maintenance signaling, `7224:2200` and `65535:0`, sent while the session is established, make-before-break (Part 3, Further consideration)
- [Microsoft Learn, *Site-to-site VPN as a backup for ExpressRoute private peering*](https://learn.microsoft.com/en-us/azure/expressroute/use-s2s-vpn-as-backup-for-expressroute-privatepeering): Azure prefers ExpressRoute, more specific routes over the VPN to override, local preference 150 on the customer side, the passive path failing with the primary, failover in under 10 s (Concepts, Part 1, Part 2, comparison)
- [Google Cloud, *Advertised routes*](https://docs.cloud.google.com/network-connectivity/docs/router/concepts/advertised-routes): base advertised priority as MED, default 100, larger values to deprioritize HA VPN tunnels (comparison)
- [RFC 4632 §5.1 and §12](https://www.rfc-editor.org/rfc/rfc4632.html#section-5.1): longest-match forwarding, and hijacking by a more specific prefix (Concepts)
- [RFC 4271 §5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5): local preference sent to every internal peer, never to external ones (Concepts)
- [RFC 4271 §9.1](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1): the decision process; LOCAL_PREF inside the AS (Concepts, Part 1)
- [RFC 5880 §6.8.4](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.8.4): BFD detection time (Parts 2–3)
- [FRR 10.4.1 `bgpd/bgp_bfd.c`](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_bfd.c) and [commit ed8692b6](https://github.com/FRRouting/frr/commit/ed8692b6fd): the 30 s BFD hold timer on a neighbor without a configured hold time, changed after 10.4.1; measured in `bgp-convergence-bfd-frr` (Part 2 quiz)
- [RFC 8326](https://www.rfc-editor.org/rfc/rfc8326.html): GRACEFUL_SHUTDOWN, `65535:0` (Part 3); [RFC 4724](https://www.rfc-editor.org/rfc/rfc4724.html): graceful restart (Part 3)
- [traceroute(8)](https://man7.org/linux/man-pages/man8/traceroute.8.html): UDP probes from port 33434 by default, `-T` TCP SYN probes, `-p` the port (Part 1)
- [AWS, *Security group rules*](https://docs.aws.amazon.com/vpc/latest/userguide/security-group-rules.html): allow rules only; what isn't allowed is dropped (Part 1)
- [FRR, *BGP*, Route Selection](https://docs.frrouting.org/en/latest/bgp.html#route-selection): weight, local preference, … eBGP over iBGP (Concepts)
