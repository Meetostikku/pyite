# The SD-WAN idea, built by hand

## Introduction

**What SD-WAN is, in short.** A Software-Defined Wide Area Network (SD-WAN) uses every WAN link a
site has, not just one with the others kept as backups, and moves each kind of traffic to the path
that currently suits it, not only when a path dies. The reading `wan-reading-sd-wan` tells its full
story: the problem with the classic design, Google's B4, and where SD-WAN is used today. This lab
builds the idea from parts you already know, with no product in sight.

**Where the tunnel came from.** The tunnels here are WireGuard. Jason A. Donenfeld designed it as a
tunnel inside the Linux kernel that aims to replace Internet Protocol Security (IPsec) for most
uses, and his paper says it can be built in less than 4,000 lines of code, small enough to audit
([Donenfeld, 2017](https://www.wireguard.com/papers/wireguard.pdf)). When it reached the mainline
kernel, and how it compares with IPsec, is in `wan-reading-sd-wan`.

**Where it's used today.** Products build the same parts you build here. Cisco's configuration guide
for Catalyst SD-WAN, for example, runs a Bidirectional Forwarding Detection (BFD) session in every
data-plane tunnel and uses its hello packets to measure each tunnel's loss, latency and jitter for
application-aware routing; this lab uses BFD for blackouts and a small script for the measuring.

**Where this lab fits.** This is the first hands-on lab of the SD-WAN overlays module, right after
the reading `wan-reading-sd-wan`. It has two sites and two transports. The next lessons,
`wan-reading-overlay-scale` and `wan-reading-overlay-control`, take the same parts to many sites,
and the `wan-overlay-mesh` series builds them, starting with `wan-overlay-mesh-hub-spoke`.

## Before you start

- `wan-wireguard-point-to-point`, in the module `wan-vpn`: WireGuard tunnels and AllowedIPs.
- `wan-reading-sd-wan`: delay, jitter and loss, the parts of a Software-Defined Wide Area Network (SD-WAN), and what a brownout is.
- Border Gateway Protocol (BGP) between two routers: a session, the routes it brings, and the hold time.
- `routing-bfd` helps for Part 3, though this lab explains what it needs.

## Scenario

A branch office has two WAN links:

- a private line from a carrier (`mpls`). It stands in for a carrier's Multiprotocol Label
  Switching Virtual Private Network (VPN) service.
- ordinary broadband (`inet`, the Internet).

Head office has the same two. Until now the broadband sat idle as a backup. The branch staff
complain that phone calls crackle in the afternoons, when the private line is busy. The finance
team asks why the company pays for broadband that carries nothing.

You will turn the two edge routers into a small SD-WAN. Both
links will be in use, each kind of traffic will take the path that suits it, and traffic will move
when a path gets bad, not only when it dies. There is no product here, just Linux and FRRouting
(FRR):

| Node | Role | Addresses |
|---|---|---|
| `pc1` | branch PC, makes "calls" and "backups" | `10.1.0.10/24` |
| `edge1` | branch SD-WAN edge | Local Area Network (LAN) `10.1.0.1`, private WAN `172.16.1.2`, broadband `203.0.113.2` |
| `mpls` | the carrier's private WAN | `172.16.1.1`, `172.16.2.1` |
| `inet` | the Internet | `203.0.113.1`, `198.51.100.1` |
| `edge2` | head office SD-WAN edge | LAN `10.9.0.1`, private WAN `172.16.2.2`, broadband `198.51.100.2` |
| `srv` | head office server: a voice-like echo on User Datagram Protocol (UDP) port 5004, a bulk-transfer server (iperf3) on Transmission Control Protocol (TCP) port 5201 | `10.9.0.10/24` |

Already built for you, from the WireGuard labs:

- a WireGuard tunnel over each transport: `wgm` over the private WAN (`10.200.1.0/30`) and `wgi`
  over the Internet (`10.200.2.0/30`);
- external BGP (eBGP) between the edges, inside both tunnels. The branch is
  Autonomous System (AS) 65101 and head office is AS 65102.

## Concepts for this lab

The reading `wan-reading-sd-wan` explains what SD-WAN products do. This lab builds four of their
parts.

### Two underlays, one overlay

Wrapping LAN traffic in an overlay tunnel lets the edges treat each transport, such as a private
line or broadband, as a path of their own. Each transport becomes an **underlay**: a network the tunnels run on. Over each one, the edges run their
own tunnel, so each path between the sites is a separate interface on each edge. BGP runs inside
both tunnels and learns the other site's LAN twice. With `maximum-paths 2`, FRR installs both
routes: Equal-Cost Multi-Path (ECMP).

Why does the kernel hash flows onto one tunnel instead of alternating packets across both? Request
for Comments (RFC) 2991 gives the reason: separate paths can deliver packets out of order, and
reordering makes TCP believe a loss has taken place, so it enters its fast-retransmit mode, which
consumes extra bandwidth. Its answer is that packets of the same flow should always use the
same path ([RFC 2991 §2, §3](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)). RFC 2992 describes
hash-based next-hop selection, which does that.

Flow-based hashing
keeps every packet of a flow on the same tunnel, so the order is kept. The trade-off is visible in Part 1:
with Linux's default hash policy (source and destination address only), every flow between the same
two hosts lands on one tunnel, and the hash knows nothing about which application is inside.

<details class="deeper"><summary>Going deeper: what the multipath hash looks at</summary>

The sysctl `net.ipv4.fib_multipath_hash_policy` chooses the fields. The kernel documentation lists
0 (Layer 3: source and destination address, the default), 1 (Layer 4: addresses, protocol and
ports), 2 (Layer 3, or the inner Layer 3 header if there is one) and 3 (a custom set of fields from
`fib_multipath_hash_fields`). This lab's configuration doesn't change it, so it stays at 0. You
can check on `edge1` with `sysctl net.ipv4.fib_multipath_hash_policy`.

That has a consequence you will see in Part 1. Every packet from `pc1` to `srv`, whether voice,
bulk or web, has the same two addresses. So with policy 0 they all hash onto the *same* tunnel.
ECMP only spreads load across many host pairs. With policy 1, different connections between the
same two hosts could take different tunnels. Either way the hash knows nothing about applications.
That is why the policy rules below are needed.

**Where the two RFCs came from.** RFC 2991 and RFC 2992 both appeared in
November 2000: Thaler of Microsoft and Hopps of NextHop Technologies wrote RFC 2991, and Hopps
wrote RFC 2992 ([RFC 2991](https://www.rfc-editor.org/rfc/rfc2991.html)).

</details>

```mermaid
flowchart LR
  pc1["pc1"] --- e1["edge1"]
  e1 -- "eth2" --- m(("mpls"))
  m -- "eth2" --- e2["edge2"]
  e1 -- "eth3" --- i(("inet"))
  i -- "eth3" --- e2
  e2 --- srv["srv"]
  e1 == "wgm 10.200.1.0/30 · eBGP" ==> e2
  e1 == "wgi 10.200.2.0/30 · eBGP" ==> e2
```

```show
title: One LAN, two tunnels, two BGP sessions
text: Step through how edge1 learns the head office LAN twice.
simulate:
  - caption: Each tunnel runs over its own transport. wgm's packets cross mpls, wgi's cross inet, and each has its own BGP session inside.
    send:
      - {path: [edge1, mpls, edge2], label: "wgm: BGP", color: "#1c7ed6"}
      - {path: [edge1, inet, edge2], label: "wgi: BGP", color: "#1c7ed6", at: 0.3}
  - caption: edge2 advertises 10.9.0.0/24 in both sessions. edge1 receives it twice, with next hops 10.200.1.2 (wgm) and 10.200.2.2 (wgi).
    send:
      - {path: [edge2, mpls, edge1], label: "UPDATE 10.9.0.0/24", color: "#2b8a3e", pdu: {proto: "BGP UPDATE", NLRI: "10.9.0.0/24", Next hop: "10.200.1.2", AS path: "65102"}}
      - {path: [edge2, inet, edge1], label: "UPDATE 10.9.0.0/24", color: "#2b8a3e", at: 0.3, pdu: {proto: "BGP UPDATE", NLRI: "10.9.0.0/24", Next hop: "10.200.2.2", AS path: "65102"}}
    ports: {edge1:eth2: {text: "via wgm", tone: ok}, edge1:eth3: {text: "via wgi", tone: ok}}
  - caption: With maximum-paths 2 both routes are installed and the kernel hashes each packet onto one of them. Linux's default hash uses only the source and destination addresses, so every packet between pc1 and srv takes the same tunnel (drawn here on wgm; the hash decides which). Another host pair could hash onto wgi. Nothing yet says which application goes where.
    send:
      - {path: [pc1, edge1, mpls, edge2, srv], label: "pc1-srv traffic", color: "#e8590c"}
      - {path: [pc1, edge1, mpls, edge2, srv], label: "pc1-srv traffic", color: "#e8590c", at: 0.4}
```

### Policy routing: choosing a table by application

Normal routing looks only at the destination address. That creates an obvious problem when a branch
PC sends both a phone call and a nightly backup to the same head office server: destination-based
routing cannot send one over the private WAN and the other over broadband. Linux **policy routing**
solves this by adding a rule-matching step before the route lookup. The kernel walks a list of
**rules** (`ip rule`), in priority order, and each rule that matches names a routing **table** to
consult.

Rules can match:

- the ingress interface (`iif`), the one the packet came in on;
- the destination (`to`);
- the protocol (`ipproto`);
- the ports (`sport`, `dport`).

Table `main` is the one `ip route` shows. Tables `100` and `200` are empty until you fill them.

Separating each traffic class into its own table buys you independent path control: changing table
100 moves voice immediately without touching BGP or bulk transfers. The trade-off is that policy
routing is purely local and one-way. Both edges must mirror the rules (destination port outbound on
branch, source port on replies from head office), or calls become asymmetric and suffer when only
one direction degrades.

So "voice to the private WAN" needs two pieces. A rule matches UDP destination port 5004 and sends
the lookup to table 100. Table 100 has one route only: a default route into `wgm`. Everything the
rules don't match falls through to `main`, where BGP's two routes share it.

```show
title: A rule picks the table, the table picks the tunnel
text: Three packets from pc1 arriving at edge1 after Task 1, looked up the way ip route get reports them.
simplifies: The local and default rules and the rules' "to 10.9.0.0/24" are left out; main shows only the route to head office.
scene:
  type: table
  refs: {"edge1: rules (ip rule show)": {lookup: "edge1: routing tables"}}
  from: "wan-sd-wan-by-hand, ip rule show and ip route get on edge1 (Part 1)"
tables:
  "edge1: rules (ip rule show)":
    columns: [priority, match, lookup]
    rows:
      - ["100", "iif eth1 udp dport 5004", "100"]
      - ["200", "iif eth1 tcp dport 5201", "200"]
      - ["32766", from all, main]
  "edge1: routing tables":
    columns: [table, route, ip route get says]
    rows:
      - ["100", default dev wgm, ""]
      - ["200", default dev wgi, ""]
      - [main, "10.9.0.0/24 via wgm, wgi (BGP)", ""]
simulate:
  - caption: A voice packet, UDP destination port 5004. Rule 100 matches, so edge1 looks in table 100, whose default route is dev wgm.
    mark: {"edge1: rules (ip rule show)": {"100": ok}, "edge1: routing tables": {"100": ok}}
    tables: {"edge1: routing tables": {set: [["100", default dev wgm, dev wgm table 100]]}}
  - caption: A bulk transfer, TCP destination port 5201. Rule 200 matches, and table 200 says dev wgi.
    mark: {"edge1: rules (ip rule show)": {"100": null, "200": ok}, "edge1: routing tables": {"100": null, "200": ok}}
    tables: {"edge1: routing tables": {set: [["200", default dev wgi, dev wgi table 200]]}}
  - caption: Web traffic, TCP port 443. No rule of yours matches, so the lookup reaches rule 32766, the built-in rule for table main, and table main, where BGP's two equal routes are hashed; this flow got wgm.
    mark: {"edge1: rules (ip rule show)": {"200": null, "32766": info}, "edge1: routing tables": {"200": null, main: info}}
    tables: {"edge1: routing tables": {set: [[main, "10.9.0.0/24 via wgm, wgi (BGP)", via 10.200.1.2 dev wgm]]}}
```

### Probes and a service level

A static policy table is blind: if the private WAN gets congested, table 100 still sends every
voice packet into it. A **service level** is a promise about a path, for example "at most 100 ms
round trip, at most 5% loss". To enforce it, the edge sends small **probes** down every tunnel all
the time. Probing inside the tunnel rather than on the raw underlay means the probes travel the same
encrypted path as real traffic, so they measure what the traffic gets.

`edge1` and `edge2` have a short shell script for this, `/usr/local/bin/sla-steer` (read it:
`cat /usr/local/bin/sla-steer`). The script keeps a sliding window of the last five probes per path, so
one late reply does not decide on its own. Once a second, it:

1. pings the far end of each tunnel, and keeps the last five results per path;
2. for each traffic class in `/etc/sla-steer.conf`, points the class's table at a tunnel:
   - the preferred tunnel, if it meets the class's limits;
   - else the fallback tunnel, if that one does;
   - else the preferred tunnel anyway;
3. writes what it decided to `/run/sla-steer/status`.

### Blackouts and BFD

A **brownout** (a slow, lossy path) is invisible to BGP, because its keepalives still get through.
A **blackout** (a dead path) is visible, but slowly, for two reasons. First, the tunnel interface
is a software interface with no physical link to lose, so a dead underlay does not by itself take it
down. Second, BGP's hold time in FRR's traditional profile is 180 seconds
(`bgpd/bgpd.h`, `bgpd/bgp_vty.h`).

RFC 4271 §4.4 suggests spacing KEEPALIVE messages at no more than
one third of the hold time (every 60 seconds here) and forbids sending them more often than once per
second; the RFC doesn't say why it picked one third. The result is that a dead underlay can go
unnoticed for up to three minutes.

<details class="deeper"><summary>Going deeper: BGP's timers are as old as BGP</summary>

The hold time and keepalive go back to BGP's first specification, RFC 1105 (June 1989), by Kirk
Lougheed and Yakov Rekhter; the story of its design, on two napkins, is in `wan-reading-sd-wan`.
RFC 1105 already had a hold time and an empty KEEPALIVE message. It ran BGP over a reliable
transport, which it says removes the need for BGP's own fragmentation, retransmission,
acknowledgement and sequencing ([RFC 1105 §1](https://www.rfc-editor.org/rfc/rfc1105.html)).

</details>

Bidirectional Forwarding Detection (BFD) fixes the blackout case. It aims for low-overhead,
short-duration detection of path failures, one mechanism that works over any media
([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)). It sends tiny hellos and notifies
BGP when several are missed.

FRR's defaults are a 300 ms
transmit and receive interval and a detect multiplier of 3. The detection time is the multiplier the far end advertises
times the agreed interval (RFC 5880 §6.8.4): here 3 × 300 ms = 900 ms. The lab `routing-bfd` covers
the protocol.

<details class="deeper"><summary>Going deeper: why FRR adds a BFD strict hold-time</summary>

The Internet Engineering Task Force (IETF) draft behind BFD strict mode aims to avoid routing churn: a BGP session should not come
up over a link whose BFD session is not up. FRR's documentation says strict mode keeps BGP from
establishing until BFD is up and, with a hold-time, delays the reset after BFD goes down, which
avoids flapping. The draft proposes 30 seconds as the default hold time, and in this lab FRR 10.4
waited 30 seconds. In Part 3, lowering that hold-time to 1 second brings total
failover to about 1.9 seconds: 0.9 s for BFD to declare the tunnel dead plus 1 s for FRR's hold
before BGP withdraws the route.

</details>

## Part 1: steer by application

Look at the starting point first. Both BGP sessions are up, and the head office LAN has two equal
routes:

```on:edge1
show bgp summary
show ip route 10.9.0.0/24
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

```text
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.200.1.2      4      65102         5         7        2    0    0 00:00:26            1        2 edge2 via mpls
10.200.2.2      4      65102         6         7        2    0    0 00:00:26            1        2 edge2 via inet

Routing entry for 10.9.0.0/24
  Known via "bgp", distance 20, metric 0, best
  Last update 00:00:25 ago
  * 10.200.1.2, via wgm, weight 1
  * 10.200.2.2, via wgi, weight 1
```

`ip route get` asks the kernel which way one particular packet would go, including its ports, as
if it had arrived on `eth1` from `pc1`:

```bash on:edge1
ip route get 10.9.0.10 from 10.1.0.10 iif eth1 ipproto udp dport 5004
ip route get 10.9.0.10 from 10.1.0.10 iif eth1 ipproto tcp dport 5201
```

```text
10.9.0.10 from 10.1.0.10 via 10.200.1.2 dev wgm
    cache iif eth1
10.9.0.10 from 10.1.0.10 via 10.200.1.2 dev wgm
    cache iif eth1
```

Both landed on `wgm` in this sample. With the default address-only hash they must agree, because
they have the same source and destination. Which tunnel that pair lands on is chance, not design.
The kernel seeds the hash with a random value once per boot (`flow_hash_from_keys()`). So on
another boot of the lab virtual machine, both could land on `wgi`. Another pair of hosts could too:
in one test run, `10.1.0.12` and `10.1.0.16` hashed onto `wgi`. Nobody chose.

**Predict.** After Task 1, a packet to TCP port 443 is matched by neither rule. Will it take the
same tunnel as the voice and bulk packets did before Task 1? Was that tunnel chosen by anyone?

**Task 1.** On `edge1`, send voice (UDP destination port 5004) into `wgm` with table 100 and bulk
(TCP destination port 5201) into `wgi` with table 200. Each rule matches only packets that come in
from the LAN (`iif eth1`) for head office (`to 10.9.0.0/24`):

```bash on:edge1
ip route replace default dev wgm table 100
ip route replace default dev wgi table 200
ip rule add priority 100 iif eth1 to 10.9.0.0/24 ipproto udp dport 5004 lookup 100
ip rule add priority 200 iif eth1 to 10.9.0.0/24 ipproto tcp dport 5201 lookup 200
```

The replies have to follow the same paths, or a call's two directions would see different delays.
On `edge2` the replies come *from* those ports, so the rules match the source port:

```bash on:edge2
ip route replace default dev wgm table 100
ip route replace default dev wgi table 200
ip rule add priority 100 iif eth1 to 10.1.0.0/24 ipproto udp sport 5004 lookup 100
ip rule add priority 200 iif eth1 to 10.1.0.0/24 ipproto tcp sport 5201 lookup 200
```

Now ask the kernel again, and add a packet no rule matches:

```bash on:edge1
ip rule show
ip route get 10.9.0.10 from 10.1.0.10 iif eth1 ipproto udp dport 5004
ip route get 10.9.0.10 from 10.1.0.10 iif eth1 ipproto tcp dport 5201
ip route get 10.9.0.10 from 10.1.0.10 iif eth1 ipproto tcp dport 443
```

```text
0:	from all lookup local
100:	from all to 10.9.0.0/24 iif eth1 ipproto udp dport 5004 lookup 100
200:	from all to 10.9.0.0/24 iif eth1 ipproto tcp dport 5201 lookup 200
32766:	from all lookup main
32767:	from all lookup default
10.9.0.10 from 10.1.0.10 dev wgm table 100
    cache iif eth1
10.9.0.10 from 10.1.0.10 dev wgi table 200
    cache iif eth1
10.9.0.10 from 10.1.0.10 via 10.200.1.2 dev wgm
    cache iif eth1
```

Then send real traffic while `edge1` captures on both tunnels: one "voice" packet that `srv`
echoes back, and a small bulk transfer (1 Mbit/s for 2 seconds):

```bash on:edge1
timeout 6 tcpdump -lni wgm udp port 5004 &
timeout 6 tcpdump -lni wgi tcp port 5201 -c 3 &
```

```bash on:pc1
echo voice-sample | timeout 2 socat - UDP:10.9.0.10:5004,sourceport=40000
iperf3 -c 10.9.0.10 -p 5201 -b 1M -t 2
```

```text
05:16:09.815821 IP 10.1.0.10.40000 > 10.9.0.10.5004: UDP, length 13
05:16:09.818070 IP 10.9.0.10.5004 > 10.1.0.10.40000: UDP, length 13
05:16:10.319472 IP 10.1.0.10.50810 > 10.9.0.10.5201: Flags [S], seq 4246034381, ...
05:16:10.319701 IP 10.9.0.10.5201 > 10.1.0.10.50810: Flags [S.], seq 1279358082, ack 4246034382, ...
05:16:10.319726 IP 10.1.0.10.50810 > 10.9.0.10.5201: Flags [.], ack 1, ...
```

Step through those captured packets, each direction with its own edge's rule:

```show
title: Both directions of each flow, steered by port
text: Step through the voice packet, its echo, and the start of the bulk transfer from the capture above.
tables:
  "rules that matched":
    columns: [packet, router, rule, table]
    rows: []
simulate:
  - caption: pc1 sends one voice packet to srv's UDP port 5004. On edge1, rule 100 (iif eth1, to 10.9.0.0/24, UDP destination port 5004) matches, and table 100's only route is dev wgm.
    send:
      - {path: [pc1, edge1, mpls, edge2, srv], label: "UDP :5004", color: "#e8590c", pdu: {proto: "UDP", Src address: "10.1.0.10", Src port: "40000", Dst address: "10.9.0.10", Dst port: "5004", Length: "13"}, tag: [Dst port]}
    ports: {edge1:eth2: {text: "t100 → wgm", tone: ok}}
    tables: {"rules that matched": {set: [["voice out", edge1, "100: dport 5004", "100 → wgm"]]}}
  - caption: srv echoes it back. The ports are swapped now, so edge2's rule 100 matches UDP source port 5004, and its table 100 sends the reply into wgm too. Both directions of the call see the same path.
    send:
      - {path: [srv, edge2, mpls, edge1, pc1], label: "UDP from :5004", color: "#c2255c", pdu: {proto: "UDP", Src address: "10.9.0.10", Src port: "5004", Dst address: "10.1.0.10", Dst port: "40000", Length: "13"}, tag: [Src port]}
    ports: {edge2:eth2: {text: "t100 → wgm", tone: ok}}
    tables: {"rules that matched": {set: [["voice back", edge2, "100: sport 5004", "100 → wgm"]]}}
  - caption: iperf3 on pc1 opens TCP to port 5201. edge1's rule 200 matches TCP destination port 5201, and table 200 says dev wgi, so the SYN crosses the Internet side.
    send:
      - {path: [pc1, edge1, inet, edge2, srv], label: "SYN :5201", color: "#e8590c", pdu: {proto: "TCP", Src address: "10.1.0.10", Src port: "50810", Dst address: "10.9.0.10", Dst port: "5201", Flags: "SYN", Seq: "4246034381"}, tag: [Flags, Dst port]}
    ports: {edge1:eth3: {text: "t200 → wgi", tone: ok}}
    tables: {"rules that matched": {set: [["bulk out", edge1, "200: dport 5201", "200 → wgi"]]}}
  - caption: srv answers SYN-ACK from port 5201. edge2's rule 200 matches TCP source port 5201 and sends it into wgi, so every packet of the transfer, both ways, stays on the broadband path.
    send:
      - {path: [srv, edge2, inet, edge1, pc1], label: "SYN-ACK from :5201", color: "#c2255c", pdu: {proto: "TCP", Src address: "10.9.0.10", Src port: "5201", Dst address: "10.1.0.10", Dst port: "50810", Flags: "SYN, ACK", Seq: "1279358082", Ack: "4246034382"}, new: [Flags, Ack], tag: [Flags, Src port]}
    ports: {edge2:eth3: {text: "t200 → wgi", tone: ok}}
    tables: {"rules that matched": {set: [["bulk back", edge2, "200: sport 5201", "200 → wgi"]]}}
```

### What happened

`ip rule show` lists the rules in the order the kernel tries them: `local` (the router's own
addresses) at 0, your two at 100 and 200, then `main`. The `table 100` and `table 200` in the
`ip route get` answers show which rule matched.

Port 443 matched neither rule and fell through to `main`. There the ECMP hash put it on the same
tunnel as the other two before Task 1 (`wgm` in the sample). That answers the Predict: same tunnel,
and nobody chose it; the hash did. On the wire, the voice packet and its echo both crossed `wgm`.
Every packet of the bulk transfer, in both directions, crossed `wgi`.

This is application identification at its simplest: by protocol and port. It is also fixed. The
tables point at a tunnel whatever happens to that tunnel. Part 2 changes that.

```quiz
question: "On edge2, why does the voice rule match source port 5004 instead of destination port 5004?"
choices:
  - text: "edge2's rule is for srv's replies, which are sent from port 5004 to pc1's port"
    correct: true
    why: "A reply swaps the ports. Matching sport on the replies keeps both directions of the call on wgm."
  - text: "Linux policy rules can only match source ports on the receiving router"
    why: "ip rule can match either; edge1's rules match dport. The choice follows the direction of the traffic."
  - text: "Port 5004 is a source port by definition for voice"
    why: "Nothing about the port number is directional; it depends on which side opened the flow."
```

```quiz
question: "A packet from pc1 to srv on TCP port 22 arrives at edge1 after Task 1. Where is it looked up?"
choices:
  - text: "In table main, using BGP's two equal routes"
    correct: true
    why: "Neither rule matches TCP port 22, so the lookup falls through to main and the ECMP hash picks a tunnel."
  - text: "In table 200, because it is TCP"
    why: "Rule 200 also needs destination port 5201; every condition in a rule must match."
  - text: "Nowhere: packets that match no rule are dropped"
    why: "The rules at 32766 and 32767 match everything, so unmatched packets use main as before."
```

## Part 2: a brownout on the private WAN

In this Part the private WAN stays up but gets slow, which routing never notices. Step through
the probe script moving voice off it:

```show
title: sla-steer moves voice during a brownout
text: Step through the probe script reacting to 150 ms of extra delay on the private WAN.
simulate:
  - caption: Once a second sla-steer pings the far end of each tunnel. Both answer in under a millisecond, so voice stays on its preferred path, wgm.
    send:
      - {path: [edge1, mpls, edge2], label: probe, color: "#1c7ed6", pdu: {proto: "ICMP echo request", Dst address: "10.200.1.2", Interval: "about 1 s"}}
      - {path: [edge1, inet, edge2], label: probe, color: "#1c7ed6", at: 0.3, pdu: {proto: "ICMP echo request", Dst address: "10.200.2.2", Interval: "about 1 s"}}
    ports: {edge1:eth2: {text: "0.3 ms", tone: ok}, edge1:eth3: {text: "0.7 ms", tone: ok}}
  - caption: The private WAN gets slow, 150 ms more on the way to head office. Its probes come back late, and the five-probe average climbs.
    send:
      - {path: [edge1, mpls, edge2], label: "probe (slow)", color: "#1c7ed6", speed: 1800}
    links: {edge1:eth2: blocked}
    ports: {edge1:eth2: {text: "152 ms", tone: bad}}
  - caption: The average passes voice's 100 ms limit. wgi meets it, so sla-steer points table 100 at wgi. Routing never noticed; BGP over wgm is still up.
    send:
      - {path: [pc1, edge1, inet, edge2, srv], label: "voice", color: "#e8590c"}
    ports: {edge1:eth1: {text: "t100 → wgi", tone: warn}}
  - caption: Bulk is not in sla-steer's list, so table 200 still points at wgi as Task 1 set it.
    send:
      - {path: [pc1, edge1, inet, edge2, srv], label: "bulk", color: "#868e96"}
```

```show
title: sla-steer's own status file during the brownout
text: The status file edge1's sla-steer rewrites about once a second, read before and during the 150 ms delay.
simplifies: The path wgi lines of the two middle reads are left out; they stayed under 1 ms.
scene: {type: terminal, host: "root@edge1", prompt: "#", from: "wan-sd-wan-by-hand, /run/sla-steer/status on edge1 (Part 2)"}
simulate:
  - caption: Before the brownout both tunnels answer in under a millisecond. Voice uses its preferred path, wgm.
    run:
      cmd: cat /run/sla-steer/status
      out: |
        05:16:24
        path wgm: rtt 0.3 ms, loss 0%
        path wgi: rtt 0.7 ms, loss 0%
        class voice (table 100, SLA 100 ms / 5%): via wgm
      hl: {"via wgm": ok}
  - caption: mpls now delays everything towards head office by 150 ms. One slow probe in the five-probe window lifts wgm's average to about 31 ms.
    run:
      cmd: cat /run/sla-steer/status
      out: |
        05:16:26
        path wgm: rtt 30.9 ms, loss 0%
        class voice (table 100, SLA 100 ms / 5%): via wgm
      hl: {"rtt 30.9 ms": warn}
  - caption: Two seconds later the average is 92.1 ms, still inside voice's 100 ms limit, so nothing moves.
    run:
      cmd: cat /run/sla-steer/status
      out: |
        05:16:28
        path wgm: rtt 92.1 ms, loss 0%
        class voice (table 100, SLA 100 ms / 5%): via wgm
      hl: {"rtt 92.1 ms": warn}
  - caption: Past 100 ms. wgi still meets the class, so sla-steer moves voice there.
    run:
      cmd: cat /run/sla-steer/status
      out: |
        05:16:31
        path wgm: rtt 152.6 ms, loss 0%
        path wgi: rtt 0.3 ms, loss 0%
        class voice (table 100, SLA 100 ms / 5%): via wgi
      hl: {"rtt 152.6 ms": bad, "via wgi": ok}
  - caption: The move is one route in table 100. BGP over wgm never noticed.
    run:
      cmd: ip route show table 100
      out: default dev wgi scope link
      hl: {"dev wgi": ok}
```

**Predict.** `sla-steer` averages the last five probes, one about every second. If the private WAN
suddenly gets 150 ms slower, roughly how long until voice moves, and why not at once?

**Task 2.** On both edges, tell `sla-steer` about two things, then start it:

- the two paths: each tunnel, and the address to probe at its far end;
- the voice class: table 100, prefer `wgm`, fall back to `wgi`, at most 100 ms and 5% loss.

On `edge1`:

```bash on:edge1
cat > /etc/sla-steer.conf <<'CONF'
path wgm 10.200.1.2
path wgi 10.200.2.2
class voice 100 wgm wgi 100 5
CONF
setsid /usr/local/bin/sla-steer </dev/null >/dev/null 2>&1 &
sleep 6; cat /run/sla-steer/status
```

```text
05:16:24
path wgm: rtt 0.3 ms, loss 0%
path wgi: rtt 0.7 ms, loss 0%
class voice (table 100, SLA 100 ms / 5%): via wgm
```

On `edge2` the same, with the far ends seen from head office:

```bash on:edge2
cat > /etc/sla-steer.conf <<'CONF'
path wgm 10.200.1.1
path wgi 10.200.2.1
class voice 100 wgm wgi 100 5
CONF
setsid /usr/local/bin/sla-steer </dev/null >/dev/null 2>&1 &
```

Now give the private WAN a bad afternoon. The command below uses `tc` (traffic control) with the
`netem` (network emulator) queueing discipline. It delays every packet that `mpls` sends towards
head office by 150 ms. Leave it in place until you have run Verify:

```bash on:mpls
tc qdisc replace dev eth2 root netem delay 150ms
```

Watch `edge1` decide; the status file is rewritten about once a second:

```bash on:edge1
cat /run/sla-steer/status
```

```text
05:16:26
path wgm: rtt 30.9 ms, loss 0%
class voice (table 100, SLA 100 ms / 5%): via wgm
05:16:28
path wgm: rtt 92.1 ms, loss 0%
class voice (table 100, SLA 100 ms / 5%): via wgm
05:16:31
path wgm: rtt 152.6 ms, loss 0%
path wgi: rtt 0.3 ms, loss 0%
class voice (table 100, SLA 100 ms / 5%): via wgi
```

(The `path wgi` lines of the first two are left out; they stayed under 1 ms.) Prove it with a
voice packet and a ping, which no rule matches:

```bash on:edge1
ip route show table 100
timeout 5 tcpdump -lni wgi udp port 5004 &
```

```bash on:pc1
echo voice-sample | timeout 2 socat - UDP:10.9.0.10:5004,sourceport=40000
ping -c3 -W1 10.9.0.10
```

```text
default dev wgi scope link
05:16:36.670324 IP 10.1.0.10.40000 > 10.9.0.10.5004: UDP, length 13
05:16:36.673927 IP 10.9.0.10.5004 > 10.1.0.10.40000: UDP, length 13
rtt min/avg/max/mdev = 150.320/151.050/152.458/0.995 ms
```

### What happened

Each new probe added about 30 ms to the five-probe average. In two test runs it read about 32,
64, 96 and then 128 ms. Voice moved at 128 ms, the first average past its 100 ms limit. That was 3
to 4 seconds after the delay started. (The sample above caught three of those updates.) That is
the Predict's answer.

A window of five probes means one slow probe cannot move the traffic. It also means a real problem
takes a few seconds to act on. Any probe-based design makes the same trade-off with its own window.

Voice and its echo now cross `wgi`, with the echo under 4 ms. The ping matches no rule, so it
still took whichever tunnel the hash picks for this pair: `wgm` in the sample, at 150 ms. (On a
boot where the hash picks `wgi`, it stays fast, by luck.) Traffic without a class gets no
protection. BGP never noticed anything.

Later, try loss instead of delay (`netem loss 40%`). You will see a flaw in this script: one lost
probe in five is 20% loss, so voice flips back and forth as probes happen to get through. One cure
is *hysteresis*: a path must be good for longer before traffic moves back than it had to be bad
before traffic moved away.

```quiz
question: "Why does sla-steer average five probes instead of acting on each one?"
choices:
  - text: "So one late or lost probe doesn't move every call to another path and back"
    correct: true
    why: "Moving traffic has a cost (a call can glitch). The window trades a few seconds of reaction time for stability."
  - text: "Because ping can only send five packets"
    why: "The script sends one ping per path each round; five is just the size of the window it keeps."
  - text: "Because BGP needs five seconds to converge"
    why: "BGP isn't involved at all; sla-steer only changes the route in table 100."
```

```quiz
question: "During the brownout, pc1's plain ping to srv still took 150 ms. Why?"
choices:
  - text: "Ping (Internet Control Message Protocol, ICMP) matches neither rule, so it uses table main, where the ECMP hash put it on wgm (in this sample run)"
    correct: true
    why: "Only classified traffic is steered. Everything else follows BGP's routes, which don't measure delay."
  - text: "sla-steer only moves traffic every five minutes"
    why: "It decides about once a second; voice moved within seconds."
  - text: "netem delays ICMP more than UDP"
    why: "netem delay applies to every packet on that interface, whatever its protocol."
```

## Part 3: a blackout, and BFD

In this Part the head office's Internet link fails outright. Step through how long `edge1` keeps
using the dead tunnel, without BFD and then with it:

```show
title: A dead tunnel, with and without BFD
text: Step through the Internet link failing at head office.
simulate:
  - caption: The cable between inet and edge2 fails. WireGuard interfaces never go down, so nothing on edge1 changes state by itself.
    links: {inet:eth2: down}
    ports: {edge1:eth3: {text: "wgi: up?", tone: warn}}
  - caption: Without BFD, BGP waits for its hold time, 180 s, before it gives up on the session over wgi. Until then half the unclassified flows hash into a dead tunnel.
    send:
      - {path: [pc1, edge1, inet], label: "flow", color: "#e8590c", drop: "dead path"}
  - caption: With BFD, edge1 expects a hello on wgi every 300 ms. Three missed means down, under a second later.
    send:
      - {path: [edge1, inet], label: "BFD", color: "#1c7ed6", drop: "no answer", pdu: {proto: "BFD Control", Dst port: "UDP 3784", Desired Tx: "300 ms", Required Rx: "300 ms", Detect mult: "3"}}
    ports: {edge1:eth3: {text: "BFD down", tone: bad}}
  - caption: BFD tells BGP, BGP resets the session and removes the route via wgi. Unclassified traffic now uses wgm only.
    send:
      - {path: [pc1, edge1, mpls, edge2, srv], label: "flow", color: "#e8590c"}
    ports: {edge1:eth3: {text: "route gone", tone: muted}}
```

First see the problem. Pull the head office's broadband cable, without BFD:

```console
labctl link wan-sd-wan-by-hand inet:eth2 down
```

```on:edge1
show bgp summary
show ip route 10.9.0.0/24
```

```vendors
ios-xe:
  cmd: show bgp ipv4 unicast summary
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-s1.html
junos:
  cmd: show bgp summary
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/troubleshooting-bgp-sessions.html
```

A minute later, BGP still had its session over `wgi` and both routes. That is what the 180 s
hold timer promises:

```text
Routing entry for 10.9.0.0/24
  Known via "bgp", distance 20, metric 0, best
  Last update 00:02:55 ago
  * 10.200.1.2, via wgm, weight 1
  * 10.200.2.2, via wgi, weight 1
```

Put the cable back before you go on:

```console
labctl link wan-sd-wan-by-hand inet:eth2 up
```

**Predict.** The card above shows BFD noticing the dead tunnel in under a second. Is BFD's
detection time the whole delay before `edge1` removes the route via `wgi`? And once that route is
gone, what happens to the bulk transfer, whose table 200 points at `wgi` by hand?

**Task 3.** Turn on BFD for both BGP neighbors on both edges. In this lab, FRR 10.4 waited 30
seconds after BFD reported a session down before it reset BGP. (`show bgp neighbors` shows it as
`BFD Hold Time (interval 30)`.) So also set that hold time to 1 second with
`bfd strict hold-time 1`. Strict mode also keeps a BGP session from coming up while BFD is down.
On `edge1`:

```on:edge1
configure terminal
router bgp 65101
 neighbor 10.200.1.2 bfd
 neighbor 10.200.1.2 bfd strict hold-time 1
 neighbor 10.200.2.2 bfd
 neighbor 10.200.2.2 bfd strict hold-time 1
end
```

```vendors
ios-xe:
  cmd: |
    router bgp 65101
     neighbor 10.200.1.2 fall-over bfd
     neighbor 10.200.2.2 fall-over bfd
    # FRR's strict hold-time option is left out here
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-sup-for-bfd.html
junos:
  cmd: |
    # at [edit protocols bgp group <group> neighbor 10.200.1.2], and again for 10.200.2.2
    bfd-liveness-detection {
        minimum-interval 300;
        multiplier 3;
    }
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/bfd-liveness-detection-edit-protocols-bgp.html
```

On `edge2`:

```on:edge2
configure terminal
router bgp 65102
 neighbor 10.200.1.1 bfd
 neighbor 10.200.1.1 bfd strict hold-time 1
 neighbor 10.200.2.1 bfd
 neighbor 10.200.2.1 bfd strict hold-time 1
end
```

```on:edge1
show bfd peers brief
```

```vendors
ios-xe:
  cmd: show bfd neighbors
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-routing/b-ip-routing/m_irg-sup-for-bfd.html
junos:
  cmd: show bfd session
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/ref/command/show-bfd-session.html
sros:
  cmd: show router bfd session
  doc: https://documentation.nokia.com/sr/25-7/7750-sr/pdf/Peering_Quick_Reference_Guide_25.7.R1.pdf
```

```text
Session count: 2
SessionId  LocalAddress                             PeerAddress                             Status
=========  ============                             ===========                             ======
2518280259 10.200.1.1                               10.200.1.2                              up
3498849148 10.200.2.1                               10.200.2.2                              up
```

In this FRR version, `show running-config` lists only the `neighbor ... bfd` lines. Check the hold
time with `show bgp neighbors 10.200.2.2`. Now pull the cable again, and look straight away:

```console
labctl link wan-sd-wan-by-hand inet:eth2 down
```

```on:edge1
show bfd peer 10.200.2.2
show ip route 10.9.0.0/24
```

```text
BFD Peer:
	peer 10.200.2.2 local-address 10.200.2.1 vrf default interface wgi
		Status: down
		Downtime: 1 second(s)
		Diagnostics: control detection time expired
Routing entry for 10.9.0.0/24
  Known via "bgp", distance 20, metric 0, best
  Last update 00:00:00 ago
  * 10.200.1.2, via wgm, weight 1
```

In the test run BGP left Established 1.9 seconds after the cable was pulled: 0.9 s for BFD (three
missed 300 ms hellos) plus the 1 s hold. Now try a bulk transfer:

```bash on:pc1
iperf3 -c 10.9.0.10 -p 5201 -b 1M -t 2
```

```text
iperf3: error - unable to connect to server - server may have stopped running or use a different port, firewall issue, etc.: Operation timed out
```

BGP moved, but bulk didn't. Table 200 holds a route you typed, and it still points at the dead
`wgi`. Give bulk a class in `sla-steer` too, on both edges. Use loose limits (bulk only needs a
path that works) and prefer the Internet:

```bash on:edge1
echo "class bulk 200 wgi wgm 1000 50" >> /etc/sla-steer.conf
sleep 8; cat /run/sla-steer/status
```

```bash on:edge2
echo "class bulk 200 wgi wgm 1000 50" >> /etc/sla-steer.conf
```

```bash on:pc1
iperf3 -c 10.9.0.10 -p 5201 -b 1M -t 2
```

```text
05:22:23
path wgm: rtt 155.6 ms, loss 0%
path wgi: rtt 0.0 ms, loss 100%
class voice (table 100, SLA 100 ms / 5%): via wgm
class bulk (table 200, SLA 1000 ms / 50%): via wgm
[  5]   0.00-2.00   sec   256 KBytes  1.05 Mbits/sec    0             sender
[  5]   0.00-2.15   sec   256 KBytes   975 Kbits/sec                  receiver
iperf Done.
```

Put the cable back. Within a few probes both classes are back on `wgi`:

```console
labctl link wan-sd-wan-by-hand inet:eth2 up
```

```text
05:22:37
path wgm: rtt 153.2 ms, loss 0%
path wgi: rtt 0.2 ms, loss 0%
class voice (table 100, SLA 100 ms / 5%): via wgi
class bulk (table 200, SLA 1000 ms / 50%): via wgi
```

### What happened

Without BFD, a dead tunnel stays in the routing table for up to the 180-second hold time. With BFD
and a 1-second hold, the route went in under 2 seconds. That answers the first half of the
Predict: BFD's 0.9 s detection plus the BFD hold time that FRR adds before it resets BGP.

The second half is the lesson of the lab. A policy route you type by hand has no idea whether its
tunnel works. Only a class that `sla-steer` measures moves when a path dies. With `wgi` dead and
`wgm` still 150 ms slow, voice had no path inside its limits. The script then keeps the preferred
path, `wgm`, as the least bad choice.

```quiz
question: "Why doesn't wgi go down by itself when the Internet link at head office fails?"
choices:
  - text: "A WireGuard interface has no link state to lose; it stays up whether or not the far end answers"
    correct: true
    why: "WireGuard has no keepalive-driven state on the interface. Something has to test the path, here BFD and the probes."
  - text: "The failure is at head office, and edge1 only watches its own cables"
    why: "Even a failure on edge1's own broadband would leave wgi up; only eth3 would go down."
  - text: "BGP keeps the interface up while the session is Established"
    why: "BGP doesn't control interfaces; it removes routes when the session ends."
```

```quiz
question: "BFD removed the BGP route via wgi in under 2 seconds. Why did the bulk transfer still fail until bulk got its own class?"
choices:
  - text: "Rule 200 sends bulk to table 200, whose static default route still pointed at wgi"
    correct: true
    why: "Policy rules run before table main. BGP's change to main never applies to traffic sent to another table."
  - text: "iperf3 caches the old path for each server"
    why: "Applications don't choose paths; the router's lookup does, on every packet."
  - text: "BFD only protects UDP traffic"
    why: "BFD protects the BGP session, whatever traffic later uses the routes it learns."
```

## Explore: a brownout, timed

The **Experiments** tab of the viewer (on the lab page, **⛶ Open the viewer**) has a run for this lab. Each
run takes the delay on `mpls` away, lets voice settle back on `wgm`, starts a brownout 12 seconds in with the
levers' delay and loss, and reads `edge1`'s status file once a second. At the end it puts back Task 2's
150 ms, so Verify still finds it.

1. Leave **Delay** at 150 ms and **Loss** at 0 and run: how many seconds until voice moved? **Pin** the run.
2. Try 120 ms and then 300 ms. Does a worse brownout move voice sooner, and why only a little?
3. Set **Delay** to 0 and **Loss** to 40%, as Further consideration 1 suggests, and count the tunnel changes.
4. **Reset** the levers when you're done.

## Summary

- Each of two transports carried a WireGuard tunnel with BGP inside it, so each edge had two equal routes to the other site.
- ECMP put a pair of hosts on one tunnel by a hash of their addresses. The hash knows nothing about applications or about delay.
- Policy routing steered by application: a rule matched the protocol and port, and named a table with one route into one tunnel.
- Each edge steers only what it sends, so the edge at head office needed rules on the source ports for the replies.
- During the brownout BGP noticed nothing. The probe script moved voice once the five-probe average passed 100 ms, about 3 to 4 seconds after the delay began.
- Traffic with no class got no protection: the plain ping stayed wherever the hash put it.
- Without BFD, the route over the dead tunnel can stay for the 180-second hold time. With BFD and a 1-second hold, it went 1.9 seconds after the cable was pulled.
- A policy route typed by hand doesn't know that its tunnel is dead. Bulk recovered only when it got a measured class of its own.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Underlay | A network the tunnels run on, here the private line and the broadband | Two underlays, one overlay |
| ECMP | Equal-Cost Multi-Path: several equal routes installed, with a hash choosing one per flow | Two underlays, one overlay |
| Policy routing | Choosing a routing table by a list of rules before the route lookup | Policy routing: choosing a table by application |
| Service level | A promise about a path, such as at most 100 ms round trip and 5% loss | Probes and a service level |
| Probe | A small packet sent down a tunnel to measure it | Probes and a service level |
| Window | The last five probe results per path, averaged before the script decides | Probes and a service level |
| Brownout | A slow or lossy path that BGP doesn't notice | Blackouts and BFD |
| Blackout | A dead path, which BGP notices only when its hold time runs out | Blackouts and BFD |
| BFD | Hellos on a short interval that tell BGP when several are missed | Blackouts and BFD |
| Hysteresis | A path must be good for longer before traffic returns than it was bad before traffic left | Part 2: a brownout on the private WAN |

## Verify

From the **Checks** panel, or in a terminal (with the delay on `mpls` still in place):

```console
labctl check wan-sd-wan-by-hand
```

Then take the delay away and watch voice come back to `wgm`:

```bash on:mpls
tc qdisc del dev eth2 root
```

## Security lens

- **Steering is only as good as its classification.** Anyone on the branch LAN can send traffic to
  UDP port 5004 and get the "voice" path. A real deployment needs more careful classification. It
  should also mark and police traffic, so that a bulk transfer disguised as voice can't take the
  best path.
- **Probes can be gamed.** A device in the path that answers probes quickly but delays real
  traffic would fool `sla-steer`. Probes inside the encrypted tunnel, as here, can't be told apart
  from data by anyone outside it.
- **BFD can be used against you.** A spoofed BFD Down tears down BGP in a second. Single-hop BFD
  accepts only packets with a Time To Live (TTL) of 255. Inside an authenticated tunnel, nobody
  outside can inject them.
- **Two links, two attack surfaces.** The broadband interface faces the Internet; the edge must
  accept only WireGuard on it, which here is all it has.

## Further consideration

1. Change `netem delay 150ms` to `netem loss 40%` and watch voice flap. Change the script so a path
   must meet the Service Level Agreement (SLA) for the whole window before a class moves back to
   it. What does that cost?
2. Jitter (the variation in delay) matters to voice as much as delay. How would you measure it from
   the five values in a window? Try `netem delay 50ms 40ms`.
3. ECMP hashes flows, not packets. Why would hashing each packet separately be a bad idea for TCP?
4. Suppose `edge1` sent a copy of every voice packet down both tunnels at once. What would you need
   on `edge2` to throw the duplicates away?

## Reference

- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): Bidirectional Forwarding Detection (BFD); [§1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1) (BFD's stated goal: low-overhead, short-duration path failure detection over any media) and [§6.8.4](https://www.rfc-editor.org/rfc/rfc5880.html#section-6.8.4) (BFD detection time) (Concepts)
- [RFC 4271 §4.2, §4.4](https://www.rfc-editor.org/rfc/rfc4271.html#section-4.2): BGP Hold Time, and the KEEPALIVE interval (one third of the hold time as a suggested maximum, at most one per second; no reason given) (Concepts)
- [draft-ietf-idr-bgp-bfd-strict-mode](https://datatracker.ietf.org/doc/draft-ietf-idr-bgp-bfd-strict-mode/): BGP BFD strict-mode, purpose and the 30-second default BFD hold time (Concepts)
- [RFC 2991](https://www.rfc-editor.org/rfc/rfc2991.html), §2 and §3: why reordering hurts TCP (fast retransmit) and why packets of a flow should use one path; [RFC 2992](https://www.rfc-editor.org/rfc/rfc2992.html): hash-threshold next-hop selection (Concepts)
- [RFC 5881 §5](https://www.rfc-editor.org/rfc/rfc5881.html#section-5): BFD for single-hop IPv4 and IPv6, TTL 255 (Security lens)
- [RFC 1105](https://www.rfc-editor.org/rfc/rfc1105.html): the first BGP, K. Lougheed and Y. Rekhter, June 1989; §1 (a reliable transport, so no BGP fragmentation, retransmission, acknowledgement or sequencing), §3.1 (Hold Timer), §3.6 (KEEPALIVE is a header without data) (Going deeper: BGP's timers are as old as BGP)
- [RFC 2991](https://www.rfc-editor.org/rfc/rfc2991.html) header: D. Thaler (Microsoft) and C. Hopps (NextHop Technologies), November 2000; RFC 2992 by C. Hopps, November 2000 (Going deeper: what the multipath hash looks at)
- J. A. Donenfeld, [*WireGuard: Next Generation Kernel Network Tunnel*](https://www.wireguard.com/papers/wireguard.pdf), Network and Distributed System Security Symposium (NDSS) 2017: abstract (aims to replace IPsec for most uses; less than 4,000 lines of code) (Introduction)
- Cisco, [Catalyst SD-WAN Policies Configuration Guide, release 17: Application-Aware Routing](https://www.cisco.com/c/en/us/td/docs/routers/sdwan/configuration/policies/ios-xe-17/policies-book-xe/application-aware-routing.html): a BFD session on every data-plane tunnel, its hello packets used to measure loss, latency and jitter (Introduction)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): policy routing rules,
  `ipproto`, `sport`, `dport`
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): delay, loss and jitter
- [FRR: BFD](https://docs.frrouting.org/en/latest/bfd.html): `bfdd` and BGP integration; `receive-interval` and `transmit-interval` default 300 ms, `detect-multiplier` default 3, `bfd strict hold-time`
- [WireGuard](https://www.wireguard.com/): cryptokey routing and AllowedIPs
- [Linux net/core/flow_dissector.c (v6.8)](https://github.com/torvalds/linux/blob/v6.8/net/core/flow_dissector.c): `flow_hash_from_keys()` seeds the hash with `hashrnd`, set once by `net_get_random_once()`; [net/ipv4/route.c](https://github.com/torvalds/linux/blob/v6.8/net/ipv4/route.c) `fib_multipath_hash()` policy 0 uses it (Part 1)
- [Linux kernel ip-sysctl documentation, `fib_multipath_hash_policy`](https://docs.kernel.org/networking/ip-sysctl.html): multipath hash policies 0–3, default Layer 3 (Going deeper)
- [FRR source, bgpd/bgpd.h (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h): `BGP_DEFAULT_HOLDTIME` 180 s; [bgpd/bgp_vty.h](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.h) uses it for every profile but `datacenter` (9 s) (Concepts)
