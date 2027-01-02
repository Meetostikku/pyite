# A whole SD-WAN: six sites, two regions, three transports

## Introduction

**What this lab is.** This lab puts the network side of the software-defined wide area network (SD-WAN) and secure access service
edge (SASE) area together. The earlier labs built each piece on its own: tunnels, hubs and regions,
segments, a controller, application classes, local breakout. Here they all run at once, in one company,
built by one controller from one intent file.

**Where it came from.** The reading `wan-reading-sd-wan` tells where SD-WAN came from, and
`sdwan-reading-mef` where MEF 70.2 came from, the SD-WAN service standard of the MEF Forum (MEF), now
Mplify, whose words this module uses. The address translation behind
breakout is older than most of what runs on these edges: it was proposed in Request for Comments (RFC)
1631 in May 1994, a story `wan-reading-overlay-scale` and `apps-reading-breakout` tell. The story of
Bidirectional Forwarding Detection (BFD), which Part 5's Explore turns on, is in `wan-reading-sd-wan`.

**Where it's used today.** The network here is the common case, not a special one. MEF 70.2 calls the
hybrid WAN, a private line plus Internet access at each site, perhaps one of the most popular cases
(Appendix B.1). RFC 10090 lists four key characteristics of SD-WAN networks: several kinds of underlay,
private and public; direct Internet breakout from branches; steering by fields other than the destination
address; and forwarding by measured performance (§1). This network has the first three. Steering by
measured delay, loss and jitter is the `sdwan-paths` module's subject.

**Where this lab fits.** This is the first lab of Designing and running an SD-WAN, the SD-WAN area's last
module, after its three readings. This lab is **informational**: nothing is broken and there are no tasks. You tour a working network,
layer by layer, read what each part does, and pull one line while a call runs to watch the network react.
The next lab, `sdwan-dual-edge`, gives one site two edges. Its faults are in `sdwan-troubleshooting`, the module's last lab.

## Before you start

Do these first:

- The `wan-overlay-mesh` series: hubs, regions, segments, and the controller `sdwan-ctl`. The edges here run
  Border Gateway Protocol (BGP) over WireGuard tunnels, one Autonomous System (AS) per site, as in the
  series.
- `sdwan-reading-mef`: every part of this network named in the words of MEF 70.2.
- `sdwan-reading-design`: the design choices behind a network like this one.
- `sdwan-reading-buying`: what you'd want in a contract for it.

## Scenario

A company with six sites runs an SD-WAN. One controller, `ctl`, builds the whole network from one intent
file: every tunnel, every BGP session, the guest segment, the application classes, local breakout (Internet
traffic leaving straight from the branch) and the firewall on each edge. Nobody types configuration on an
edge, apart from its own underlay (addresses and routes toward each provider), set when it was installed.

| Site | Edge | Region | AS | Local area network (LAN) | Transports |
|---|---|---|---|---|---|
| head office | `hq` (hub) | A | 65100 | `10.0.0.0/24` (`srv` .10) | mpls, inet, lte |
| region B hub | `hub2` (hub) | B | 65200 | — | mpls, inet, lte |
| branch 1 | `br1` | A | 65101 | `10.1.0.0/24` (`pc1` .10), guests `10.101.0.0/24` (`g1`) | mpls, inet |
| branch 2 | `br2` | A | 65102 | `10.2.0.0/24` (`pc2` .10, also the printer), guests `10.102.0.0/24` (`g2`) | mpls, inet, lte |
| branch 3 | `br3` (behind `nat3`) | B | 65103 | `10.3.0.0/24` (`pc3` .10) | inet |
| branch 4 | `br4` | B | 65104 | `10.4.0.0/24` (`pc4` .10) | mpls, inet, lte |

Three transports, each a provider node: the private wide area network (WAN) `mpls`, broadband Internet
`inet`, and a mobile Long-Term Evolution (LTE) network `lte` that reaches both hubs and the two branches
with an LTE line. On the Internet, besides the controller, sits `saas`: a Software as a Service (SaaS) app
the company rents. `pc1`'s phone is on a call to head office all day.

## Concepts for this lab

### One intent, every layer

`/etc/sdwan/intent.yaml` on `ctl` is the whole design in about fifty lines. Each part becomes one layer on
the edges:

| Intent | What the edges build from it | Where to look on an edge |
|---|---|---|
| `transports`, `sites[].wan` | the underlay each tunnel runs over; LTE marked `backup` | `ip -br addr`, the configuration of FRR (the routing software on each edge) |
| `topology: regional`, `sites[].region`, `role: hub` | WireGuard tunnels: a mesh inside each region, the hubs joined, one tunnel per transport the two sites share | `wg show`, `sdwan-ctl status` |
| (the same) | external BGP (eBGP) over every tunnel, `timers 3 9`, routes over LTE at local preference 50 | `show bgp summary`, `show ip bgp <prefix>` |
| `segments.guest` | a Linux VRF (virtual routing and forwarding) table with its own tunnels and BGP | `ip route show vrf guest` |
| `policies` | a mark per class set by nftables (Linux's packet filter), a routing table per transport, an `ip rule` per mark | `nft list table inet sdwan_policy`, `ip rule` |
| `breakout` | source network address translation (NAT) for the SaaS addresses out of the broadband | `nft list table ip sdwan_nat` |
| (every edge) | a firewall on the underlay ports: only the tunnels, pings and replies come in | `nft list table inet sdwan_fw` |

`sdwan-ctl render <site>` prints what one edge gets, before it is published; the agent on each edge writes
what it loaded to `/run/sdwan/`.

### A backup transport

A transport marked `backup` gets tunnels and BGP sessions like any other, so it is ready, but every route
learned over it gets local preference 50 instead of the default 100 (FRR's `route-map ... set
local-preference`). BGP prefers the highest local preference first (Request for Comments (RFC) 4271 §9.1),
so an LTE route is used only when no route over the private line or broadband is left. MEF 70.2 calls this
the End Point Backup attribute of an underlay connectivity service (UCS) (`sdwan-reading-mef`).

Local preference fits the job because of where it lives. BGP's specification describes it as a speaker's
degree of preference for a route, shared with its internal peers and never sent to external ones ([RFC 4271
§5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5)). Each edge applies it to what it hears,
so every site holds LTE back on its own, without asking the far end to change what it announces.

### Why the timers are short

The controller sets every session's keepalive to 3 seconds and its hold time to 9. BGP's specification says
three things about these timers:

- it suggests a hold time of 90 seconds, without saying why it picked 90 ([RFC 4271
  §10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10))
- it says a reasonable maximum between keepalives is a third of the hold time (§4.4)
- it requires the hold time to be zero or at least 3 seconds (§4.2)

For an edge with a call on the line, 90 seconds before anything moves would be a long outage, so the lab's
controller spends more keepalives to detect a dead tunnel ten times sooner.

The tunnel is not built to raise a fast alarm. WireGuard was designed to stay quiet: it keeps no state for, and sends no
reply to, unauthenticated packets, and its passive keepalive is sent only when a peer has received data
and has nothing to send back, so an idle link is silent ([WireGuard whitepaper §5.1, §6.5](https://www.wireguard.com/papers/wireguard.pdf)).
In this lab the BGP session over the tunnel, with its 9-second hold time, is what notices a dead path.

Bidirectional Forwarding Detection (BFD), which Part 5's Explore turns on, goes one step further. Its
specification says that the hello mechanisms in routing protocols detect failures no better than a second,
too slow for some applications, and asks for a single detection mechanism for any medium and layer, to avoid
a proliferation of methods ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)).

### An application class, end to end

A class is a match and a preferred transport: voice is `udp dport 4000-4999` on `mpls`. On each edge, the
first packet of a flow that matches sets the flow's connection mark (`ct mark set 1`), and every packet of
the flow carries it (`meta mark set ct mark`). `ip rule` sends mark 1 to table 201, which the agent fills
every second with BGP's routes, keeping only the next hops over the private WAN. If table 201 has no route
for the destination (the private line is down), the lookup falls through to the main table, and the call
takes whatever BGP has left. Flows no class matches share both transports by Equal-Cost Multipath (ECMP).
This is a fixed preference, not a measured choice: choosing by delay, jitter and loss is `sdwan-paths`'
subject.

Why mark the connection and not just the packet? Because every packet of one flow should take the same path.
The multipath RFC lists what goes wrong when packets of one flow are spread over paths round-robin ([RFC
2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2)):

- Paths with different latencies deliver them out of order, which makes the Transmission Control Protocol
  (TCP) think packets were lost and retransmit them.
- Paths with different maximum transmission units (MTU) make path MTU discovery unreliable, since the path
  MTU can change packet by packet.
- Ping and traceroute give unreliable or wrong answers.

The connection mark pins a whole call to one class, and the ECMP hash pins an unclassified flow to one of
the equal paths, which is why Part 2's traceroute may show a different tunnel from this run's.

### Local breakout and the edge's firewall

Without breakout, a branch would send Internet-bound traffic to head office over the overlay. Here the
SaaS app's addresses leave each listed branch straight out of its broadband, with the edge's own public
address as the source (masquerade). That makes every branch an Internet edge, so each edge gets a firewall
on its underlay ports: from those ports only its tunnels' User Datagram Protocol (UDP) ports, pings and
replies to connections it already tracks come in; everything else is dropped. The LAN, the guest segment
and the tunnels are trusted ports.

Letting the tunnels' own ports through the firewall exposes little: a WireGuard endpoint sends nothing back
to packets that don't authenticate, which makes it invisible to network scanners ([WireGuard whitepaper
§5.1](https://www.wireguard.com/papers/wireguard.pdf)).

## Part 1: The company in one file

Read the intent and the controller's view of the network.

```bash on:ctl
cat /etc/sdwan/intent.yaml
sdwan-ctl status
sdwan-ctl render br2
```

A run of this lab on Dec 24, every edge calling in on version 1:

```text
$ sdwan-ctl status
published version: 1
site   key             runs  last call  tunnels with a handshake in the last 3 minutes
br1    csRn5PEScfZw       1    4 s ago  gui-hq wgi-br2 wgi-hq wgm-br2 wgm-hq
br2    I1Bpwsa+hrBu       1    4 s ago  gui-hq wgi-br1 wgi-hq wgl-hq wgm-br1 wgm-hq
br3    4rjA8gl3fyjD       1    3 s ago  wgi-br4 wgi-hub2
br4    TLN2uXCMBkFv       1    3 s ago  wgi-br3 wgi-hub2 wgl-hub2 wgm-hub2
hq     cVFRMmc4T+Pn       1    3 s ago  gui-br1 gui-br2 wgi-br1 wgi-br2 wgi-hub2 wgl-br2 wgl-hub2 wgm-br1 wgm-br2 wgm-hub2
hub2   qw8Gwx2lnCOF       1    3 s ago  wgi-br3 wgi-br4 wgi-hq wgl-br4 wgl-hq wgm-br4 wgm-hq
```

Tunnel names say the transport and the peer: `wgm-` the private WAN, `wgi-` the Internet, `wgl-` LTE,
`gui-` the guest segment over the Internet. Seventeen tunnels in all, each with an end at two sites.

```show
title: What the controller hands one edge
text: "Step through br2's part of the intent, as sdwan-ctl render br2 printed it."
scene: {type: terminal, host: "ctl", prompt: "$", from: "sdwan-network, sdwan-ctl render br2, run on Dec 24"}
simplifies: The BGP configuration that follows the summary is left out.
simulate:
  - caption: Six tunnels, one per peer and transport the two sites share. br2 is in region A, so it meshes with br1 and hq; LTE only to hq, the only other LTE site in region A.
    run:
      cmd: sdwan-ctl render br2
      out: |
        br2: 6 tunnels
          interface segment  address          port  peer  endpoint
          wgm-hq    default  10.201.0.5/31   51000  hq    172.16.0.2:51002
          wgi-hq    default  10.202.0.5/31   52000  hq    198.51.100.2:52002
          wgl-hq    default  10.203.0.5/31   53000  hq    192.0.2.2:53002
          wgm-br1   default  10.201.1.5/31   51001  br1   172.16.1.2:51002
          wgi-br1   default  10.202.1.5/31   52001  br1   203.0.113.2:52002
          gui-hq    guest    10.212.0.5/31   62000  hq    198.51.100.2:62002
      hl: {wgl-hq: info}
  - caption: Then the guest segment's VRF, the two classes, breakout and the firewall, all from the same intent file.
    run:
      cmd: sdwan-ctl render br2 | sed -n '9,13p'
      out: |
          segment guest: VRF table 101, LAN port eth4
          class voice (mark 1): udp dport 4000-4999 -> prefers mpls (table 201)
          class backup (mark 2): tcp dport 5201 -> prefers inet (table 202)
          breakout: 198.51.100.12/30 straight out of inet, with source NAT
          firewall: on the underlay ports, only this edge's tunnels, pings and replies come in
      hl: {"class voice": ok}
```

**Think.** `br3` has only `inet`, behind a home router. Why does it have a tunnel to `br4` but none to
`hq`? (Look at `topology:` and the two sites' regions.)

## Part 2: Two regions, two hubs

A packet between regions crosses its own region's hub, the hub-to-hub tunnel, and the other region's hub.

```bash on:pc1
traceroute -n 10.3.0.10
```

```bash on:pc3
traceroute -n 10.2.0.10
```

```frr on:hub2
show bgp summary
```

From the run on Dec 24 (times left out; they vary):

```text
$ traceroute -n 10.3.0.10            (on pc1)
 1  10.1.0.1        ← br1
 2  10.202.0.2      ← hq, over the Internet tunnel
 3  10.202.0.41     ← hub2
 4  10.202.3.40     ← br3
 5  10.3.0.10

hub2# show bgp summary
Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
10.201.0.40     4      65100        78        77        9    0    0 00:03:26            3        5 hq via mpls
10.201.4.40     4      65104        76        77        9    0    0 00:03:26            2        5 br4 via mpls
10.202.0.40     4      65100        78        77        9    0    0 00:03:26            3        5 hq via inet
10.202.3.40     4      65103        78        75        9    0    0 00:03:23            2        5 br3 via inet
10.202.4.40     4      65104        76        77        9    0    0 00:03:26            2        5 br4 via inet
10.203.0.40     4      65100        88        87        9    0    0 00:03:26            3        5 hq via lte
10.203.4.40     4      65104        85        83        9    0    0 00:03:26            2        5 br4 via lte
```

Which tunnel a hop shows depends on which of the equal BGP paths the flow's hash picked: yours may show
`10.201.` (the private WAN) where this run showed `10.202.`.

```show
title: Across both regions
text: Step through a packet from branch 3 to branch 2 and the hops traceroute showed for it.
simplifies: One tunnel per hop is drawn; between hubs and inside region A there is one per shared transport.
simulate:
  - caption: br3 has one transport, the Internet behind its home router, and in region B it reaches region A through hub2.
    send:
      - {path: [pc3, br3, nat3, inet, hub2], label: "→ 10.2.0.10", color: "#e8590c"}
  - caption: hub2 sends it over a hub-to-hub tunnel to hq, region A's hub.
    send:
      - {path: [hub2, mpls, hq], label: "→ 10.2.0.10", color: "#e8590c"}
  - caption: hq has tunnels to every site in region A, so the packet goes straight to br2. traceroute showed 10.3.0.1, 10.202.3.41, 10.201.0.40, 10.201.0.5, then pc2.
    send:
      - {path: [hq, mpls, br2, pc2], label: "→ 10.2.0.10", color: "#e8590c"}
```

**Think.** `hub2` has three sessions to `hq`, one per transport. What would a full mesh of all six sites
over every shared transport add, and what does the regional design save?

## Part 3: Three transports, and a backup

Ask `hq` how it reaches branch 2, which has all three transports.

```frr on:hq
show ip bgp 10.2.0.0/24
show ip route 10.2.0.0/24
```

From the run on Dec 24 (trimmed):

```text
hq# show ip bgp 10.2.0.0/24
Paths: (5 available, best #1, table default)
  65102
    10.201.0.5 from 10.201.0.5 (10.2.0.1)
      Origin IGP, metric 0, valid, external, multipath, best (Older Path)     ← over mpls
  65102
    10.202.0.5 from 10.202.0.5 (10.2.0.1)
      Origin IGP, metric 0, valid, external, multipath                         ← over inet
  65101 65102
    10.201.0.3 from 10.201.0.3 (10.1.0.1)
      Origin IGP, valid, external                                              ← through br1
  65101 65102
    10.202.0.3 from 10.202.0.3 (10.1.0.1)
      Origin IGP, valid, external
  65102
    10.203.0.5 from 10.203.0.5 (10.2.0.1)
      Origin IGP, metric 0, localpref 50, valid, external                      ← over LTE, kept back
```

```show
title: Why LTE waits
text: Step through how hq ranks its five paths to branch 2.
scene: {type: terminal, host: "hq", prompt: "hq#", from: "sdwan-network, FRR 10.4, run on Dec 24"}
simplifies: Only the attributes that decide are shown; the paths through br1 are left out.
simulate:
  - caption: The LTE path came in through the route-map BACKUP-IN, which set its local preference to 50. The others have the default, 100, and BGP compares local preference first.
    run:
      cmd: show ip bgp 10.2.0.0/24
      out: |
          65102
            10.201.0.5 from 10.201.0.5 (10.2.0.1)
              Origin IGP, metric 0, valid, external, multipath, best (Older Path)
          65102
            10.202.0.5 from 10.202.0.5 (10.2.0.1)
              Origin IGP, metric 0, valid, external, multipath
          65102
            10.203.0.5 from 10.203.0.5 (10.2.0.1)
              Origin IGP, metric 0, localpref 50, valid, external
      hl: {"localpref 50": warn}
  - caption: The two direct paths with local preference 100 tie on everything that matters, so with maximum-paths 4 both are installed and flows are shared between them. br1 shows the same for head office's LAN.
    run:
      cmd: "show ip route 10.0.0.0/24      ! the same question, asked on br1"
      out: |
        Routing entry for 10.0.0.0/24
          Known via "bgp", distance 20, metric 0, best
          * 10.201.0.2, via wgm-hq, weight 1
          * 10.202.0.2, via wgi-hq, weight 1
      hl: {wgm-hq: ok, wgi-hq: ok}
      from: "sdwan-network, show ip route on br1, run on Dec 24"
```

**Think.** If both `br2`'s private line and its broadband fail, which path is left at `hq`, and why does
the route through `br1` (AS path `65101 65102`) not win then?

## Part 4: A guest segment

Guests at both branches share a segment with its own tunnels through `hq`; they never see a staff address.

```bash on:g1
ping -c2 -W1 10.102.0.10
ping -c2 -W1 10.2.0.10
```

```bash on:br1
ip route show vrf guest
```

In the run on Dec 24 the first ping got both replies and the second lost both, as the segment intends.

```show
title: Guests stay in their own table
text: Step through a guest's two pings, as g1 sent them.
simplifies: The guest tunnels run over the Internet only; the private WAN carries no guest traffic.
simulate:
  - caption: g1's packet to the other branch's guests is looked up in VRF guest, which has a route through hq's guest tunnel.
    send:
      - {path: [g1, br1, inet, hq, inet, br2, g2], label: "→ 10.102.0.10", color: "#2b8a3e"}
  - caption: The guest table has no route to a staff address, so br1 drops g1's packet to pc2 at once.
    send:
      - {from: g1, to: br1, label: "→ 10.2.0.10", color: "#c2255c", drop: "no route in VRF guest"}
```

## Part 5: Voice on the private line, and pulling the line

`pc1`'s call is a stream of UDP packets from port 4000 to `srv`'s port 4000, 50 a second. Find it on `br1`
and see where its packets go.

```bash on:br1
conntrack -L -p udp --dport 4000
ip rule
ip route show table 201
nft list table inet sdwan_policy
```

```bash on:pc1
call-stats
```

From the run on Dec 24 (the counters trimmed to voice):

```text
$ conntrack -L -p udp --dport 4000
udp  17 119 src=10.1.0.10 dst=10.0.0.10 sport=4000 dport=4000 src=10.0.0.10 dst=10.1.0.10 sport=4000 dport=4000 [ASSURED] mark=1 use=1

$ ip rule
101:	from all fwmark 0x1 lookup 201
102:	from all fwmark 0x2 lookup 202

$ ip route show table 201
10.0.0.0/24 via 10.201.0.2 dev wgm-hq proto static
10.2.0.0/24 via 10.201.1.5 dev wgm-br2 proto static
10.3.0.0/24 via 10.201.0.2 dev wgm-hq proto static
10.4.0.0/24 via 10.201.0.2 dev wgm-hq proto static

$ nft list table inet sdwan_policy
	counter voice_mpls {
		comment "voice packets sent over mpls"
		packets 2439 bytes 487800
	}

	counter voice_inet {
		comment "voice packets sent over inet"
		packets 30 bytes 6000
	}
```

The 30 packets on broadband were sent in the first second, before the agent had loaded the classes.

Now pull the private line while the call runs. Either use the **Runs** tab (below), or by hand: on `mpls`,
`ip link set eth2 down`, watch the counters on `br1` for 20 seconds with
`nft list table inet sdwan_policy`, then `ip link set eth2 up`.

```bash on:mpls
ip link set eth2 down
```

```bash on:mpls
ip link set eth2 up
```

In the run on Dec 24, read every 2 seconds after the cut: `voice_mpls` went on growing for about 6
seconds, then stopped, and `voice_inet` took over. Those packets went into a tunnel that no longer reached
`hq`: BGP noticed only when its hold time (9 seconds, the controller's `timers 3 9`) ran out, withdrew the
private-line routes, and table 201 emptied within the next second. After the line came back, the call was
back on `mpls` within about 4 seconds.

```show
title: What happens to the call when the private line fails
text: Step through the call's path before, during and after the cut, as the counters showed it.
simplifies: Timings are from one run read every 2 seconds; yours will differ by a few seconds.
simulate:
  - caption: Before the cut, the call has mark 1, table 201 points at wgm-hq, and voice_mpls grows.
    send:
      - {path: [pc1, br1, mpls, hq, srv], label: "voice", color: "#2b8a3e"}
  - caption: The provider's line to br1 goes down. BGP's session over wgm-hq is still up until its hold time runs out, so br1 still sends the call into wgm-hq, and those packets are lost.
    send:
      - {path: [pc1, br1, mpls], label: "voice", color: "#c2255c", drop: "line down"}
  - caption: BGP's hold time ends, the private-line routes go, table 201 is empty, and the call takes BGP's broadband route. voice_inet grows.
    send:
      - {path: [pc1, br1, inet, hq, srv], label: "voice", color: "#e8590c"}
  - caption: The line comes back, the session comes up, table 201 is filled again, and the call returns to the private line.
    send:
      - {path: [pc1, br1, mpls, hq, srv], label: "voice", color: "#2b8a3e"}
```

**Explore (Runs tab).** A run pulls a branch's lines 5 seconds into a 40-second window, for as long as
the **Down for** lever says (0 to 25 seconds). The lanes show, second by second, which of `hq`'s tunnels
to that branch carried the most packets: the call's replies from `srv`. The tiles count them, and how many
packets each phone lost. Three levers:

- **What fails:** `br1`'s private line (it keeps broadband), or `br2`'s private line and broadband
  together (it keeps only the LTE backup).
- **Down for:** run `br1` with 15 seconds, pin it, then with 5: how many packets did each cut cost?
  Compare each cut with BGP's 9-second hold time.
- **BFD on the tunnels' BGP sessions:** Bidirectional Forwarding Detection (BFD, RFC 5880, from
  `wan-sd-wan-by-hand`) sends its own hellos on each session and tells BGP the moment three are missed.
  The lever turns it on in the intent (`bgp: bfd: true`), publishes it and waits until every edge runs
  it. Run `br1` for 15 seconds with BFD off, pin it, then with BFD on: what did BFD save?

What the lever does, typed by hand on `ctl` in the run on Dec 25, and what `br1` ran afterwards:

```text
$ sed -i 's/^  bfd: .*/  bfd: true/' /etc/sdwan/intent.yaml && sdwan-ctl publish && sdwan-ctl wait 60
22:13:05 published version 3 (topology regional, 6 sites, segments ['default', 'guest']) to every site
every site runs the version assigned to it

$ sdwan-ctl render br1 | grep -m3 'bfd\|timers'
 neighbor 10.201.0.2 timers 3 9
 neighbor 10.201.0.2 timers connect 5
 neighbor 10.201.0.2 bfd

br1# show bfd peers brief
Session count: 5
SessionId  LocalAddress                             PeerAddress                             Status
=========  ============                             ===========                             ======
2944985071 10.201.0.3                               10.201.0.2                              up
2058977213 10.212.0.3                               10.212.0.2                              up
2669441494 10.201.1.4                               10.201.1.5                              up
3197361022 10.202.1.4                               10.202.1.5                              up
2004839513 10.202.0.3                               10.202.0.2                              up
```

One session per BGP session, the guest segment's included.

**Think.** BFD on all 17 tunnels means each edge sends a few hellos a second per tunnel, all the time,
and a tunnel that loses three in a row is torn down. When would that be the wrong choice for a tunnel
over LTE?

## Part 6: Local breakout, and the edge's firewall

The SaaS app leaves the branch straight out of its broadband; nothing else on the Internet gets in.

```bash on:pc1
traceroute -n 198.51.100.14
curl -s http://198.51.100.14/
```

```bash on:pc2
curl -s http://198.51.100.14/
```

```bash on:br2
conntrack -L -d 198.51.100.14
nft list table ip sdwan_nat
nft list table inet sdwan_fw
```

```bash on:saas
curl -s -m3 http://203.0.113.6:8080/ || echo blocked
```

From the runs on Dec 24 (the outside check) and Dec 25 (the rest), times left out:

```text
$ traceroute -n 198.51.100.14         (on pc1: br1, the broadband provider, the app; no tunnel)
 1  10.1.0.1
 2  203.0.113.1
 3  198.51.100.14

$ curl -s -m3 http://198.51.100.14/   (on pc2)
hello from saas

$ conntrack -L -d 198.51.100.14       (on br2, right after)
tcp      6 90 TIME_WAIT src=10.2.0.10 dst=198.51.100.14 sport=43772 dport=80 src=198.51.100.14 dst=203.0.113.6 sport=80 dport=43772 [ASSURED] mark=0 use=1

$ curl -s -m3 http://203.0.113.6:8080/ || echo blocked     (on saas)
blocked
```

The reply half of the connection (`dst=203.0.113.6`) is the NAT at work: the SaaS app sees br2's public
address, never `10.2.0.10`.

```show
title: br2's firewall, from the inside and the outside
text: "Step through br2's underlay_in chain, as the agent loaded it, with what each rule lets in."
scene: {type: terminal, host: "br2", prompt: "$", from: "sdwan-network, nft list table inet sdwan_fw, run on Dec 24"}
simplifies: The forward chain, underlay_through, is the same without the tunnel and ping rules.
simulate:
  - caption: Trusted ports first, by name. eth3 (broadband), eth2 (private WAN) and eth5 (LTE) are not in the list, so packets from them go on to the next rules.
    run:
      cmd: nft list table inet sdwan_fw
      out: |
        chain underlay_in {
            type filter hook input priority filter; policy accept;
            iifname { "lo", "eth0", "eth1", "eth4", "guest", "wgi-hq", … "wgm-br1" } accept
            ct state established,related accept
            udp dport { 51000, 51001, 52000, 52001, 53000, 62000 } accept comment "the tunnels"
            icmp type echo-request accept
            counter packets 3 bytes 180 drop
        }
      hl: {"ct state established,related accept": ok}
  - caption: Replies to connections br2 tracks, the tunnels' UDP ports and pings come in. In this run the drop counter read 3 packets after the outside check had tried port 8080.
    run:
      cmd: "nft list chain inet sdwan_fw underlay_in | grep drop"
      out: |
            counter packets 3 bytes 180 drop
      hl: {"packets 3": warn}
```

**Think.** `br3` has no breakout, yet `pc3` reaches the SaaS app too. Through which device, and with whose
address? What does `br3`'s own firewall have to do with it?

## Part 7: When the controller is gone

The controller builds the network; it doesn't carry it. Stop its service and watch what the edges do.

```bash on:ctl
pkill -f 'sdwan-ctl serve'
```

```bash on:br4
sdwan-agent status
```

```bash on:pc4
ping -c3 -W1 10.1.0.10
```

```bash on:ctl
setsid sdwan-ctl serve </dev/null >/dev/null 2>&1 &
sdwan-ctl status
```

From the run on Dec 24: `br4`'s agent logged the failed call and kept what it had applied, and `pc4` went on
reaching `pc1`:

```text
$ sdwan-agent status
agent: running; applied version: 1
07:13:09 controller unreachable ([Errno 111] Connection refused): keeping version 1

$ ping -c3 -W1 10.1.0.10
3 packets transmitted, 3 received, 0% packet loss, time 2003ms
```

```show
title: A headless edge
text: Step through one round of br4's agent while ctl's service is stopped.
scene:
  type: ladder
  parties: [{ctl: sdwan-ctl on ctl}, {br4: sdwan-agent on br4}, {br1: br1}]
  from: "sdwan-network, sdwan-agent status on br4, run on Dec 24"
simplifies: The agent tries every 5 seconds; one round is shown.
simulate:
  - caption: br4's agent calls the controller as every 5 seconds, and nothing answers.
    send: [{from: br4, to: ctl, label: "POST /v1/report", drop: "connection refused"}]
  - caption: It logs the failure and keeps version 1 as applied. Tunnels, BGP, classes and firewall stay as they were.
    mark: {br4: "keeping version 1"}
  - caption: Traffic never passed through the controller, so it flows as before.
    send: [{from: br4, to: br1, label: "pc4 → pc1"}, {from: br1, to: br4, label: "reply"}]
```

**Think.** What can't the company do while the controller is down? List three changes from this lab
that would have to wait, and one thing that would break if the outage lasted 30 days (look at how long
the controller's certificate is valid for in `/pyite-init.sh` on `ctl`).

## Part 8: A change, one site first

So far every publish went to every edge at once. A change that is wrong then breaks every site at once.
Change management (the `ops-change` module) does it the other way: one site first, a canary, check it,
then the rest, with a way back at every step. The lab's controller can do that:

| Command (on `ctl`) | What it does |
|---|---|
| `sdwan-ctl publish br1` | makes the intent file a new version and assigns it to `br1` only; the other sites keep the version they have |
| `sdwan-ctl publish` | assigns the latest version to every site (a new one only if the intent file changed again) |
| `sdwan-ctl rollback [SITE…]` | sends each site, or the ones listed, back to the version it had before; the intent file stays as it is |
| `sdwan-ctl wait 60` | waits up to 60 seconds until every site runs the version assigned to it |

The change: video calls get a class of their own on the private line, the Real-time Transport Protocol's
default ports (UDP 5004 and 5005, RFC 3551 §8). Add it to the intent as the last class, and look at what
`br1` would get before anything is published:

```bash on:ctl
sed -i '/^  backup:/a\  video:  {match: udp dport 5004-5005, transport: mpls}' /etc/sdwan/intent.yaml
sdwan-ctl render br1 | grep class
```

Publish it to `br1` alone, wait for it, and check the controller's view:

```bash on:ctl
sdwan-ctl publish br1
sdwan-ctl wait 60
sdwan-ctl status
```

From the run on Dec 25:

```text
$ sdwan-ctl render br1 | grep class      (before the publish: the file as it is now)
  class voice (mark 1): udp dport 4000-4999 -> prefers mpls (table 201)
  class backup (mark 2): tcp dport 5201 -> prefers inet (table 202)
  class video (mark 3): udp dport 5004-5005 -> prefers mpls (table 201)

$ sdwan-ctl publish br1
22:03:32 published version 2 (topology regional, 6 sites, segments ['default', 'guest']) to br1; br2 br3 br4 hq hub2 keep the version they have

$ sdwan-ctl wait 60
every site runs the version assigned to it

$ sdwan-ctl status
published version: 2
site   key             runs  last call  tunnels with a handshake in the last 3 minutes
br1    csRn5PEScfZw       2    5 s ago  gui-hq wgi-br2 wgi-hq wgm-br2 wgm-hq
br2    I1Bpwsa+hrBu       1    0 s ago  gui-hq wgi-br1 wgi-hq wgl-hq wgm-br1 wgm-hq
…
hub2   qw8Gwx2lnCOF       1    1 s ago  wgi-br3 wgi-br4 wgi-hq wgl-br4 wgl-hq wgm-br4 wgm-hq
staged: version 1 to br2 br3 br4 hq hub2; version 2 to br1
```

Video went last on purpose: classes get their marks in order, so a class added at the end leaves every
other class's mark, and every running flow's, as it was.

Now check the canary itself: the new class is there, it got the next mark, and the call `pc1` has open is
still voice on the private line. `br2`, not yet changed, has no rule for mark 3:

```bash on:br1
nft list chain inet sdwan_policy classify
ip rule
conntrack -L -p udp --dport 4000
```

```bash on:br2
ip rule
```

```text
$ nft list chain inet sdwan_policy classify        (on br1)
		ct mark 0x00000000 udp dport 4000-4999 ct mark set 0x00000001 comment "class voice"
		ct mark 0x00000000 tcp dport 5201 ct mark set 0x00000002 comment "class backup"
		ct mark 0x00000000 udp dport 5004-5005 ct mark set 0x00000003 comment "class video"
		meta mark set ct mark

$ ip rule                                          (on br1)
101:	from all fwmark 0x1 lookup 201
102:	from all fwmark 0x2 lookup 202
103:	from all fwmark 0x3 lookup 201

$ conntrack -L -p udp --dport 4000                 (on br1)
udp      17 119 src=10.1.0.10 dst=10.0.0.10 sport=4000 dport=4000 src=10.0.0.10 dst=10.1.0.10 sport=4000 dport=4000 [ASSURED] mark=1 use=1

$ ip rule                                          (on br2, still on version 1)
101:	from all fwmark 0x1 lookup 201
102:	from all fwmark 0x2 lookup 202
```

The canary is good, so the rest follow, and then suppose the private line's provider says the next morning
that video doesn't fit in the line's committed rate: the change goes back everywhere at once.

```bash on:ctl
sdwan-ctl publish
sdwan-ctl wait 60
sdwan-ctl rollback
sdwan-ctl wait 60
sdwan-ctl status
```

```text
$ sdwan-ctl publish
22:06:48 published version 2 (unchanged intent) to every site

$ sdwan-ctl rollback
22:08:28 br1: rolled back from version 2 to version 1
22:08:28 br2: rolled back from version 2 to version 1
…
22:08:28 hub2: rolled back from version 2 to version 1
intent.yaml is unchanged: the next publish sends what it says now (sdwan-ctl render shows it)

$ sdwan-ctl status
published version: 2
site   key             runs  last call  tunnels with a handshake in the last 3 minutes
br1    csRn5PEScfZw       1    4 s ago  gui-hq wgi-br2 wgi-hq wgm-br2 wgm-hq
…
hub2   qw8Gwx2lnCOF       1    3 s ago  wgi-br3 wgi-br4 wgi-hq wgl-br4 wgl-hq wgm-br4 wgm-hq
```

Version 2 is still the latest version the controller has; every site runs version 1 again, and the
`staged:` line is gone because they all run the same one. On `br1`, `ip rule` lost the rule for mark 3.

A rollback changes which version each site runs, not the intent file: the next publish would send the
video class again. Take it out of the file too, so that the file says what the network runs:

```bash on:ctl
sed -i '/^  video:/d' /etc/sdwan/intent.yaml
sdwan-ctl render br1 | grep class
```

```show
title: A staged rollout and a rollback
text: Step through the change as the controller's log recorded it.
scene:
  type: ladder
  parties: [{ctl: sdwan-ctl on ctl}, {br1: sdwan-agent on br1}, {rest: the other five edges}]
  from: "sdwan-network, sdwan-ctl log, run on Dec 25"
simplifies: The agents' 5-second calls are drawn once per version.
simulate:
  - caption: Version 2 (the video class) is assigned to br1 only. br1 fetches it and loads the new class; the other edges fetch version 1, as before.
    send: [{from: ctl, to: br1, label: "version 2"}, {from: ctl, to: rest, label: "version 1"}]
    mark: {br1: "canary"}
  - caption: The canary checks out, so the same version 2 is assigned to every site.
    send: [{from: ctl, to: rest, label: "version 2"}]
  - caption: The rollback sends every site back to the version it had before, version 1. Nothing is typed on an edge.
    send: [{from: ctl, to: br1, label: "version 1"}, {from: ctl, to: rest, label: "version 1"}]
```

**Think.** `br1` is a good canary for a voice change: it has a call all day. Which site would you pick as
the canary for a change to LTE backup, and what would you check there before the rest?

## What this network leaves out

Two design choices keep this network small. Its security is the edge's own firewall plus breakout:
Internet-bound traffic other than the SaaS app isn't sent to a cloud security point of presence (PoP),
and no app is reached through zero trust network access (ZTNA). Those are the other half of a secure
access service edge, built and compared in the `sase-sse` module; which one a company needs is part of
`sdwan-reading-design`'s choices. And each class has a fixed preferred transport: path choice by
measured delay, jitter and loss is `sdwan-paths`' subject.

## Summary

- One intent file on the controller describes the whole network, and the controller turns it into tunnels,
  BGP, segments, application classes, breakout and a firewall on every edge.
- Traffic between regions crosses its own region's hub, a hub-to-hub tunnel and the other region's hub.
- A backup transport has tunnels and BGP sessions like any other. A local preference of 50 keeps its routes
  unused until nothing better is left.
- A flow's first packet sets its connection mark, the mark selects a routing table, and that table holds
  only routes over the class's transport.
- When the private line failed, the call stayed on the dead tunnel until BGP's 9-second hold time ran out,
  then moved to broadband.
- Guests are kept apart by a routing table of their own, which has no route to a staff address.
- Breakout makes a branch an Internet edge, so each edge's firewall lets in only its tunnels, pings and
  replies on the underlay ports.
- The edges kept forwarding with the controller stopped. A change went to one canary site first, then to the
  rest, and was rolled back.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Intent file | The one file on the controller that holds the whole design | One intent, every layer |
| Backup transport | A transport whose routes are used only when no other is left | A backup transport |
| Local preference | The BGP attribute compared first; the highest value wins, and it isn't sent to external peers | A backup transport |
| Hold time | How long a BGP session waits without a message before it is declared dead | Why the timers are short |
| Application class | A match and a preferred transport | An application class, end to end |
| Connection mark | A number set by a flow's first packet and carried by every packet of the flow | An application class, end to end |
| Local breakout | Traffic to the SaaS app leaving a branch straight out of its broadband | Local breakout and the edge's firewall |
| Guest segment | Hosts with their own routing table, tunnels and BGP | Part 4: A guest segment |
| Headless edge | An edge that keeps the version it applied while the controller can't be reached | Part 7: When the controller is gone |
| Canary | The one site that gets a change first and is checked before the rest | Part 8: A change, one site first |

## Verify

The checks are all baselines: they pass once the network has converged. From the **Checks** panel, or in a
terminal:

```console
labctl check sdwan-network
```

## Security lens

- Every edge with local breakout is an Internet edge. The controller gives each one the same default-deny
  firewall on its underlay ports, so no branch depends on someone remembering to configure it.
- The controller's certificate authority key and the edges' device secrets are what an attacker would want:
  with them, a fake controller or a fake edge. In this lab they are test values sitting on the
  controller's disk; in a real network, deciding where they are kept and who can read them is part of the
  design, as for any certificate authority's key.
- The guest segment is separated by routing tables, not by a firewall. A route leaked between VRFs
  (`wan-overlay-troubleshooting`, ticket 3) breaks that at once: review route imports like firewall rules.

## Further consideration

1. `br1` has no LTE line. What would you add to the intent to give it one, and which sites would get a new
   tunnel?
2. Voice prefers the private line, but nothing measures whether the private line is good. What would you
   want the controller to measure before it moves a call, and how often?
3. MEF 70.2 calls this whole network one SD-WAN Virtual Connection. Which of its zones, application flows
   and policies can you find in `intent.yaml`, and which are missing (`sdwan-reading-mef`)?

## Reference

- MEF 70.2, [*SD-WAN Service Attributes and Service Framework*](https://www.mplify.net/resources/mef-70-2-sd-wan-service-attributes-and-service-framework/) (October 2023): UCS End Point Backup and Breakout, application flows and policies (Concepts); Appendix B.1, the hybrid WAN as perhaps one of the most popular cases (Introduction)
- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html) §9.1: BGP's decision process, local preference first (Part 3); §5.1.5 (LOCAL_PREF only for internal peers), §4.2 (hold time zero or at least 3 seconds), §4.4 (keepalive at most a third of hold time) and §10 (suggested hold time 90) (Concepts)
- [RFC 2991](https://www.rfc-editor.org/rfc/rfc2991.html) §2: *Multipath Issues in Unicast and Multicast Next-Hop Selection* (Thaler and Hopps, November 2000), why packets of one flow should not be spread over several paths (Concepts)
- [RFC 10090](https://www.rfc-editor.org/rfc/rfc10090.html): *BGP Usage for Software-Defined WAN (SD-WAN) Overlay Networks* (November 2026), §1: key characteristics of SD-WAN networks (Introduction)
- [RFC 1631](https://www.rfc-editor.org/rfc/rfc1631.html): *The IP Network Address Translator (NAT)* (Egevang and Francis, May 1994), abstract and acknowledgments (Introduction)
- [WireGuard whitepaper](https://www.wireguard.com/papers/wireguard.pdf) (Donenfeld): §5.1 "Silence is a Virtue" (no reply to unauthenticated packets, invisible to scanners), §6.5 (passive keepalive) (Concepts)
- [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html): `neighbor timers`, `maximum-paths`, `route-map`, `set local-preference` (Parts 3, 5)
- [wg(8)](https://man7.org/linux/man-pages/man8/wg.8.html): `show`, `latest handshake` (Part 1)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): `fwmark`, `lookup`, and how a lookup goes on to the next rule when a table has no route (Part 5)
- [nftables wiki: setting packet connection tracking metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Setting_packet_connection_tracking_metainformation): `ct mark set`, `meta mark set ct mark` (Part 5)
- [nftables wiki: Counters](https://wiki.nftables.org/wiki-nftables/index.php/Counters): named counters (Part 5)
- [nftables wiki: Performing Network Address Translation (NAT)](https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_(NAT)): `masquerade` (Part 6)
- [conntrack(8)](https://man7.org/linux/man-pages/man8/conntrack.8.html): `-L`, both directions of a connection, the `mark=` field (Parts 5, 6)
- [Linux kernel: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html) (Part 4)
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): BFD (Katz and Ward, Juniper Networks; June 2010), §1 (why: hello detection no better than about a second, one mechanism for any medium) (Concepts; Part 5, Explore)
- [FRR BFD](https://docs.frrouting.org/en/latest/bfd.html): `neighbor bfd` in BGP, the default intervals (300 ms) and detect multiplier (3) (Part 5, Explore)
- The lab's `sdwan-ctl` and `sdwan-agent`: the intent, the classes, the per-transport tables, the files in `/run/sdwan/` (all Parts)
