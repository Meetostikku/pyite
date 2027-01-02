# SD-WAN overlay troubleshooting

## Introduction

**What this lab is.** A Software-Defined Wide Area Network (SD-WAN) overlay stacks several layers on
top of each other: the providers' links, the tunnels over them, the routing inside the tunnels, and
a controller that writes all of it from one intent file. When a user says "it doesn't work", the
fault can sit in any of them. This lab gives you tickets from users, not a list of steps, and you
find and fix each fault yourself.

**Where it came from.** The reading `wan-reading-sd-wan` tells SD-WAN's story, and the first lab of
the series, `wan-overlay-mesh-hub-spoke`, the story of the network you troubleshoot here. One rule
every router follows is older than any of them, and its source is in a "Going deeper" fold in
Concepts.

**Where this lab fits.** This is the last lesson of the SD-WAN overlays module, after the
`wan-overlay-mesh` series ends with `wan-overlay-mesh-mtu`. It uses the whole series' network, with
its controller. The next module of the SD-WAN and Secure Access Service Edge (SASE) area, SD-WAN paths, turns to
measuring paths and choosing between them.

## Before you start

This lab is the network of the `wan-overlay-mesh` series after the last lab, run by
`sdwan-ctl`, with three faults hidden in it. It assumes:

- The whole series: tunnels per peer and transport, hubs and regions, the controller and its agents, the enrollment of a new edge, and the guest segment.
- Border Gateway Protocol (BGP) over the tunnels, with one Autonomous System (AS) per site.
- The guest segment as a virtual routing and forwarding (VRF)
  instance on each edge, apart from the staff Local Area Network (LAN).
- `wan-reading-overlay-control` helps with the controller's view.

## Scenario

The overlay from `wan-overlay-mesh` has been in service for a month. The controller `ctl` runs it: the staff
segment is hub and spoke (region A on `hq`, region B on `hub2`), the guest segment joins `br1` and `br2` through
`hq`. Three tickets came in this morning.

| Ticket | From | Says |
|---|---|---|
| 1 | staff at branch 3 | "We can reach head office fine, but nothing at branch 2: the file share at `10.2.0.10` times out." |
| 2 | the installer at branch 4 | "I plugged in the new box this morning and typed the code IT gave me, `tshoot-br4-5e17`. Nothing works." |
| 3 | security team | "During the guest event at branch 2, a guest laptop printed to the staff printer `10.2.0.10`. Guests must never reach staff." |

| Site | Edge | AS | LAN | Guest LAN |
|---|---|---|---|---|
| head office | `hq` (hub, region A) | 65100 | `10.0.0.0/24` (`srv` .10) | in the guest segment, as its hub |
| region B hub | `hub2` | 65200 | — | — |
| branch 1 | `br1` | 65101 | `10.1.0.0/24` (`pc1` .10) | `10.101.0.0/24` (`g1` .10) |
| branch 2 | `br2` | 65102 | `10.2.0.0/24` (`pc2` .10, also the printer) | `10.102.0.0/24` (`g2` .10) |
| branch 3 | `br3` (behind `nat3`) | 65103 | `10.3.0.0/24` (`pc3` .10) | — |
| branch 4 | `br4` (new) | 65104 | `10.4.0.0/24` (`pc4` .10) | — |

`mpls`, `inet` and `nat3` are the providers' and the branch's home router: they route, and are not where the
faults are. Fix each fault where it is, so that the overlay stays what the intent says.

## Concepts for this lab

### Four layers, in order

An overlay stacks virtual networks on top of physical ones, so a fault at a lower layer makes every layer
above it look broken at the same time: a dead underlay breaks tunnels, BGP sessions, and user traffic all
at once. Checking the four layers strictly from the bottom up stops you from chasing upper-layer symptoms
before proving the foundation works:

1. **The underlay.** Do the two edges' provider addresses reach each other? `ping` between them, over the
   provider the tunnel uses.
2. **The tunnels.** Has each tunnel had a recent handshake? `wg show` on both ends: `latest handshake`, and
   `transfer` counters that move.
3. **The routes.** Does each edge have a route for the other site's LAN, through a tunnel, and where did it come
   from? `ip route get <address>` says which route the kernel uses now; in FRRouting (FRR), `show ip route <address>` says
   which protocol put it there (`B` for BGP, `S` for static, `C` for connected) and its distance.
4. **The segments.** Is each route in the right table? `ip route show vrf guest` for the guest segment,
   `ip route` for staff, and in FRR `show ip route vrf guest`.

The controller generates every tunnel and every BGP neighbor; everything else on an edge was configured on
the edge itself. So for every route you read, ask where it came from, and whether the intent explains it:
`sdwan-ctl render <site>` shows what the controller sent, `show running-config` on the edge shows all of what
it runs.

### Requests and replies

Internet Protocol (IP) routers are designed to be stateless, forwarding each packet independently (Request for Comments (RFC) 1812
§2.4): a router forwarding a reply does not remember which tunnel the request arrived on, and instead
performs a fresh lookup in its own routing table.

<details class="deeper"><summary>Going deeper: the router's requirements document</summary>

The rule that each packet is forwarded on its own is written down in RFC 1812, *Requirements for IP
Version 4 Routers*. It was edited by F. Baker of Cisco Systems and published in June 1995. It updated
the earlier Router Requirements document so that it would serve as a procurement specification and a
guide to implementors ([RFC 1812](https://www.rfc-editor.org/rfc/rfc1812.html)).

</details>

A ping needs a working path both ways. A packet from `pc3` to `pc2` can arrive and its reply
can go somewhere else: from the sender's terminal, the user sees "times out", exactly as if the request had
been dropped on the way out. Trace from both ends, and ask every router on the way back which route it would
use for the reply's destination.

### What the controller thinks, and what the edge runs

In a controller-managed overlay, reading a router's configuration in isolation is rarely enough: you also
need to know whether the edge matches what the controller intended to deploy. A gap between intended state
and running state is worth chasing. Each side keeps its own account:

- The controller knows what each edge should run (`sdwan-ctl render <site>`), and what each edge last reported:
  its key, the version it applied (`sdwan-ctl status`).
- The agent on each edge logs what it did and what it couldn't (`sdwan-agent status`).
- The controller logs enrollments and their refusals (`sdwan-ctl log`).

A fault is often the difference between two of these.

| Question | Where | Command |
|---|---|---|
| Is every edge on the latest version? | `ctl` | `sdwan-ctl status` |
| What should this edge have? | `ctl` | `sdwan-ctl render br2` |
| What did the agent do, and what failed? | any edge | `sdwan-agent status` |
| Who enrolled, who was refused? | `ctl` | `sdwan-ctl log` |
| Are the tunnels up? | edges | `wg show` (handshakes, transfer) |
| Which route does the kernel use? | edges | `ip route get 10.2.0.10`, `ip route get 10.2.0.10 vrf guest` |
| Where did that route come from? | edges (FRR) | `show ip route 10.2.0.10`, `show ip route vrf guest` |
| What was typed on this edge? | edges (FRR) | `show running-config` |
| Which path does a packet take? | hosts | `traceroute -n <address>` |

## How to work a ticket

```mermaid
flowchart TD
  A["Does the user's packet<br/>leave its LAN?"] -->|no| A1["the edge's LAN side"]
  A -->|yes| B["Do the edges' provider<br/>addresses reach each other?"]
  B -->|no| B1["underlay"]
  B -->|yes| C["Recent handshakes on<br/>the tunnels?"]
  C -->|no| C1["tunnels: keys, endpoints,<br/>the agent's log"]
  C -->|yes| D["A route both ways,<br/>through a tunnel?"]
  D -->|no| D1["routes: where each came from,<br/>render vs running"]
  D -->|yes| E["Each route in its<br/>own segment?"]
  E -->|no| E1["segments: every table's<br/>routes, every VRF's ports"]
```

### What healthy output looks like

These are real outputs from a run of this lab with every ticket closed. On `br2`, the route to branch 3's LAN
is BGP's, through a tunnel, and the guest table holds only guest prefixes:

```text
br2# show ip route 10.3.0.0/24
Routing entry for 10.3.0.0/24
  Known via "bgp", distance 20, metric 0, best        ← learned over the overlay
  * 10.201.0.4, via wgm-hq, weight 1                   ← both tunnels to the hub
  * 10.202.0.4, via wgi-hq, weight 1

$ ip route show vrf guest
10.101.0.0/24 nhid 41 via 10.212.0.4 dev gui-hq proto bgp metric 20   ← the other branch's guests
10.102.0.0/24 dev eth4 proto kernel scope link src 10.102.0.1          ← its own guest LAN
10.212.0.4/31 dev gui-hq proto kernel scope link src 10.212.0.5        ← the guest tunnel; nothing else
```

On `ctl`, every edge calls every few seconds, runs the latest version, and has handshakes on the tunnels it
should have:

```text
$ sdwan-ctl status
published version: 1
site   key             runs  last call  tunnels with a handshake in the last 3 minutes
br1    csRn5PEScfZw       1    4 s ago  gui-hq wgi-hq wgm-hq
br2    I1Bpwsa+hrBu       1    4 s ago  gui-hq wgi-hq wgm-hq
br3    4rjA8gl3fyjD       1    4 s ago  wgi-hub2
br4    2pdrNOehZHCb       1    5 s ago  wgi-hub2 wgm-hub2
hq     cVFRMmc4T+Pn       1    4 s ago  gui-br1 gui-br2 wgi-br1 wgi-br2 wgi-hub2 wgm-br1 wgm-br2 wgm-hub2
hub2   qw8Gwx2lnCOF       1    4 s ago  wgi-br3 wgi-br4 wgi-hq wgm-br4 wgm-hq
```

(`br4`'s key is made on `br4` when it enrolls, so yours will differ.) And a staff packet from branch 3 to
branch 2 crosses both hubs:

```text
$ traceroute -n 10.2.0.10
 1  10.3.0.1  0.089 ms
 2  10.202.3.41  0.551 ms     ← hub2
 3  10.201.0.40  3.734 ms     ← hq
 4  10.201.0.5  4.320 ms      ← br2
 5  10.2.0.10  4.372 ms
```

Change one thing at a time, then test again from the user's side. Fix the cause where it is: a static route
around a broken path isn't a fix, and neither is a firewall rule in front of a leak.

## Part 1: Ticket 1, branch 3 to branch 2

Staff at branch 3 reach head office, so `br3`'s tunnels and its routes toward region A work. Follow a ping to
`pc2` in both directions.

```bash on:pc3
ping -c3 -W2 10.2.0.10
traceroute -n 10.2.0.10
```

```bash on:pc2
traceroute -n 10.3.0.10
```

```show
title: A ping needs a path both ways
text: Step through a healthy ping from pc3 to pc2, the request and then the reply.
simplifies: One tunnel per hop is shown; the edges have one per transport.
simulate:
  - caption: pc3's request crosses br3's tunnel to hub2, the hub-to-hub tunnel, and hq's tunnel to br2.
    send:
      - {path: [pc3, br3, nat3, inet, hub2, inet, hq, inet, br2, pc2], label: "→ 10.2.0.10", color: "#e8590c"}
  - caption: pc2 replies to 10.3.0.10. Every router on the way back looks up that address in its own table; none of them remembers the path the request came on.
    send:
      - {from: pc2, to: br2, label: "reply → 10.3.0.10", color: "#c2255c"}
  - caption: On a healthy overlay those lookups lead through the tunnels, and the reply crosses the same sites as the request.
    send:
      - {path: [br2, inet, hq, inet, hub2, inet, nat3, br3, pc3], label: "reply", color: "#c2255c"}
```

**Predict.** `traceroute` from `pc3` stops after some hops, or not at all. What would you expect if the request
reaches `pc2` but the reply is lost? How does `traceroute` from `pc2` to `10.3.0.10` tell the two cases apart?

**Task 1.** Make `pc3` reach `pc2`.

## Part 2: Ticket 2, the new branch

The installer did what the instructions said. Start with the agent's own account, then the controller's.

```bash on:br4
sdwan-agent status
cat /etc/sdwan/agent.json
```

```bash on:ctl
sdwan-ctl status
sdwan-ctl log
```

```show
title: What a new edge checks before it sends its token
text: Step through a healthy enrollment, and the two places where it can stop.
scene:
  type: ladder
  parties: [{br4: sdwan-agent on br4}, {ctl: sdwan-ctl on ctl}]
  from: "wan-overlay-mesh-ztp, sdwan-agent and sdwan-ctl, run on Dec 23"
simplifies: TLS handshakes are left out.
simulate:
  - caption: br4 fetches the CA certificate, hashes it, and compares with the fingerprint in its bootstrap file. If they differ it stops here, and the controller never hears of it.
    send: [{from: br4, to: ctl, label: "GET /v1/root"}, {from: ctl, to: br4, label: "CA certificate"}]
    mark: {br4: "compare fingerprints"}
  - caption: Only then does it send the token. The controller can refuse it (used, expired, for another site) and logs the refusal.
    send: [{from: br4, to: ctl, label: "POST /v1/enroll (br4, token)"}, {from: ctl, to: br4, label: "device secret, or 403 and a reason"}]
  - caption: Enrolled, the agent must also be running to fetch br4's configuration and report its key.
    send: [{from: br4, to: ctl, label: "report, GET /v1/config"}]
```

**Predict.** An enrollment can stop on the edge or on the controller. If it stopped on the edge, what would
`sdwan-ctl log` show? And if the controller refused it?

**Task 2.** Get `br4` into the overlay with the token IT issued, without weakening the checks it makes. If the
token has expired (it was valid for an hour), make a new one on `ctl` with `sdwan-ctl token br4`.

## Part 3: Ticket 3, guests and the printer

Reproduce it first, from a guest laptop, then read the guest table on every edge in the segment.

```bash on:g2
ping -c2 -W1 10.2.0.10
ping -c2 -W1 10.101.0.10
```

```bash on:br2
ip route show vrf guest
ip route
```

```show
title: Two segments, two tables
text: Step through what keeps a guest packet out of the staff segment on a healthy edge.
simplifies: Only br2 is shown; every edge in the segment does the same.
simulate:
  - caption: g2's packet arrives on eth4, which is in VRF guest, so br2 looks it up in the guest table only.
    send:
      - {from: g2, to: br2, label: "→ 10.2.0.10", color: "#e8590c"}
    ports: {br2:eth4: {text: "VRF guest", tone: info}}
  - caption: The guest table has the guest LANs and the guest tunnels, nothing else. With no route to 10.2.0.10 the packet is dropped on br2.
    send:
      - {from: g2, to: br2, label: "→ 10.2.0.10", color: "#e8590c", drop: "no route in VRF guest"}
  - caption: A packet to the other branch's guests is in the table, and goes through hq's guest tunnel.
    send:
      - {path: [g2, br2, inet, hq, inet, br1, g1], label: "→ 10.101.0.10", color: "#2b8a3e"}
```

**Predict.** For a guest to reach a staff host, which two routes would have to exist, and in which tables? A
leak needs both directions too.

**Task 3.** Make sure guests at branch 2 can't reach the staff printer, while they still reach the guests at
branch 1.

**Close the tickets:** for each one, write a sentence for the user and a sentence for IT. Say what was wrong,
on which device, and how you'd find such a change before a user does.

## Implementation notes

- Routes are configured in FRR, with vtysh. The agent on each edge reloads FRR with the controller's BGP
  every time a new version is published; anything else in FRR's running configuration stays as it is.
- The agents log to `/var/log/sdwan-agent.log` (`sdwan-agent status` shows the last lines); the controller
  logs to `/var/log/sdwan-ctl.log` (`sdwan-ctl log`).
- `sdwan-agent enroll <token>` enrolls; `sdwan-agent start` runs the agent in the background.
- A change to `/etc/sdwan/intent.yaml` on `ctl` takes effect only after `sdwan-ctl publish`. None of the
  tickets needs one.

## Summary

- An overlay stacks four layers: the underlay, the tunnels, the routes and the segments. A fault low down makes every layer above it look broken.
- Check from the bottom up, and prove each layer before you look at the next.
- A ping needs a working path both ways, and each router decides the reply's path by its own table. Trace from both ends.
- For every route you read, ask where it came from and whether the intent explains it.
- The controller's rendering, its status, its log, the agent's log and the edge's running configuration are separate accounts. Compare them.
- Fix the cause where it is, change one thing at a time, and test again from the user's side.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Underlay | The providers' network that the tunnels run over | Four layers, in order |
| Handshake | The sign that a tunnel's two ends have reached and accepted each other recently | Four layers, in order |
| Segment | A set of routes in a table of its own, here staff or guest | Four layers, in order |
| Stateless forwarding | A router looks up each packet by itself, with no memory of the request | Requests and replies |
| Intended state | What the controller renders for an edge | What the controller thinks, and what the edge runs |
| Running state | What the edge has in its configuration and tables now | What the controller thinks, and what the edge runs |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check wan-overlay-troubleshooting
```

## Security lens

- A change typed on an edge, outside the controller, is invisible to the controller. A daily diff of each
  edge's running configuration against what the controller renders finds such changes before a user does.
- Segments are kept apart by routing tables. Treat every route that crosses from one table into another as
  carefully as a firewall rule, and review them on every edge.
- The checks a new edge makes before it sends its token protect the enrollment. Whatever stops an enrollment,
  the fix keeps those checks on.

## Further consideration

1. How would you make `sdwan-agent` report a hand-typed change to the controller, rather than leave it in
   place silently?
2. An installer types what IT gave them on site. Which of the values a new edge needs could reach it some
   other way, so that nothing has to be typed?
3. Which single command, run on every edge each night, would show every change made outside the controller?

## Reference

- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): `ip route get`, `vrf` (Concepts)
- [Linux kernel: Virtual Routing and Forwarding (VRF)](https://docs.kernel.org/networking/vrf.html): tables per VRF, leaking routes between them (Part 3)
- [FRR static routes](https://docs.frrouting.org/en/latest/static.html): static routes, also between VRFs (Concepts)
- [FRR zebra](https://docs.frrouting.org/en/latest/zebra.html): administrative distance, which route wins (Concepts)
- [wg(8)](https://man7.org/linux/man-pages/man8/wg.8.html): `latest handshake`, `transfer` (Concepts)
- [RFC 1812](https://www.rfc-editor.org/rfc/rfc1812.html) §2.4: routers forward each IP packet independently, with no memory of the request; header and preface: F. Baker, Ed. (Cisco Systems), June 1995, an updated version of RFC 1716, "useful as a procurement specification and a guide to implementors" (Concepts, Going deeper: the router's requirements document)
- The lab's `sdwan-agent` and `sdwan-ctl`: the enrollment checks and the logs (Part 2)
