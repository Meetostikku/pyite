# SD-WAN: many links, one policy

Most branches today have more than one way out: a private Wide Area Network (WAN) line from a carrier, a broadband
line, often a 4G or 5G router as well. The classic design used them badly. The private WAN carried
everything; the broadband sat idle as a backup, and took over only when the private line went
completely dead, usually after a routing protocol timed out. Meanwhile the private line could be
congested, losing 3% of packets, and every phone call on it suffered, because "slow and lossy" is
not "down".

**Software-Defined Wide Area Network (SD-WAN)** is the name for products that fix this. The ideas are not new or
secret, and the lab `wan-sd-wan-by-hand` builds each one from parts you have already used. This
lesson explains what the products do, in their words, so the lab and the product data sheets both
make sense.

## Words first: delay, jitter and loss

Three numbers describe how good a path is right now:

- **Delay** (latency): how long a packet takes from one end to the other. Usually measured as the
  round-trip time (RTT), what `ping` prints.
- **Jitter**: how much the delay varies from packet to packet. A voice call can live with a steady
  80 ms; it suffers when packets arrive 20 ms, then 120 ms, then 40 ms apart, because the phone's
  playout buffer runs dry or overflows.
- **Loss**: the share of packets that never arrive.

Different applications care about different numbers:

| Traffic | Bandwidth | Delay | Jitter | Loss | Good path |
|---|---|---|---|---|---|
| Voice and video calls | small | low matters | low matters | very low matters | whichever is cleanest now |
| Interactive apps (point of sale, remote desktop) | small | low matters | some | low | low-delay path |
| Backups, software updates | large | does not matter | does not matter | Transmission Control Protocol (TCP) resends lost packets | the cheap, big one |

A **service level** for a class of traffic is a set of limits, for example "voice: RTT under 150
ms, jitter under 30 ms, loss under 1%". (Vendors call it an SLA class, after the carrier's Service
Level Agreement.)

## The parts of an SD-WAN

```mermaid
flowchart TB
  ctl["controller / orchestrator<br/>policy, keys, configuration"]
  subgraph branch["branch site"]
    e1["edge1"]
  end
  subgraph hq["head office"]
    e2["edge2"]
  end
  ctl -. "policy and keys" .-> e1
  ctl -. "policy and keys" .-> e2
  e1 == "tunnel over private WAN" ==> e2
  e1 == "tunnel over broadband" ==> e2
  e1 -- "local breakout<br/>(straight to the Internet)" --> net(("Internet / SaaS"))
```

1. **Edges.** A router at each site, the SD-WAN *edge* (or appliance). It does the work for that
   site: tunnels, measurement, steering.
2. **Transports.** Each WAN link is a *transport*: "Multiprotocol Label Switching (MPLS)", "broadband", "Long-Term Evolution (LTE)". The edge treats them
   as interchangeable underlays.
3. **Overlay tunnels.** The edge builds an encrypted tunnel to each other site *over each transport*,
   usually IPsec. With two transports, two sites get two tunnels: one per path. A routing protocol
   or the controller tells each edge which Local Area Networks (LANs) are behind which tunnel.
4. **Probes.** At an interval the vendor and operator set, the edge sends small probe packets down every tunnel
   and measures delay, jitter and loss from the replies. Some products use BFD (Bidirectional
   Forwarding Detection, the same protocol routers use for fast failure detection) inside each
   tunnel for this; others use their own probes. Either way each tunnel always has fresh numbers.
5. **Application identification.** The edge works out what each flow is. Simple rules use
   addresses and ports (User Datagram Protocol, UDP, port 5004 is voice in the lab). Products add deep packet inspection:
   the server name in a TLS (Transport Layer Security) handshake, the first packets' pattern, or
   lists of the addresses big cloud services use.
6. **Application-aware routing.** The policy maps each application to a service level and a list of
   preferred transports. For every new flow, the edge picks a tunnel that currently meets the
   service level, preferring the first in the list. If the tunnel stops meeting it, flows move.
7. **Controller and orchestrator.** Central software that pushes policy, keys and configuration
   to every edge, so a policy change is made once rather than on 300 routers. New edges can be
   shipped to a site unconfigured, plugged in, and pull their configuration
   (**zero-touch provisioning**, ZTP).

Products add more on top: forward error correction or sending voice down two tunnels at once so a
lost packet has a copy, shaping per application, and **local breakout**, sending Internet-bound
traffic (Software as a Service, SaaS, such as office or video apps) straight out of the branch's
broadband rather than through head office.

## Blackout and brownout

A **blackout** is a link that is down. Classic routing handles that, slowly or quickly depending on
its timers: Border Gateway Protocol (BGP)'s default hold time is 180 seconds in FRR's traditional profile, BFD cuts it below a
second.

A **brownout** is a link that is up but bad: congested, lossy, with jitter. Routing protocols do
not see it at all; their hellos get through, so the route stays. This is the case SD-WAN was built
for: the probes see loss rise, the voice class's service level is broken, and the edge moves voice
to the other tunnel while the bulk transfer, which does not care, stays where it is.

```show
title: A brownout on the private WAN
text: Step through an edge moving voice when its preferred path gets slow.
simplifies: One branch and one head office, probes shown as single packets; real edges probe at a configured interval and average over a window.
stage:
  nodes:
    edge1: {at: [60, 150], label: branch edge}
    mpls: {at: [500, 40], label: private WAN}
    inet: {at: [500, 260], label: broadband}
    edge2: {at: [940, 150], label: head office edge}
  links:
    - {edge1-mpls: wgm}
    - {mpls-edge2: wgm}
    - {edge1-inet: wgi}
    - {inet-edge2: wgi}
tables:
  "edge1: voice path":
    columns: [tunnel, RTT, loss, meets SLA]
    rows:
      - [wgm, 22 ms, 0%, "yes, in use"]
      - [wgi, 41 ms, 0%, "yes"]
simulate:
  - caption: Voice uses wgm, the tunnel over the private WAN. Bulk uses wgi. Probes run down both tunnels all the time.
    send:
      - {path: [edge1, mpls, edge2], label: voice, color: "#e8590c"}
      - {path: [edge1, inet, edge2], label: bulk, color: "#868e96"}
  - caption: The private WAN gets congested. Probes on wgm come back slowly and some are lost. Routing still sees the link as up.
    send:
      - {path: [edge1, mpls, edge2], label: probe, color: "#1c7ed6", drop: "congested"}
    links: {mpls:edge1: blocked}
    tables: {"edge1: voice path": {set: [[wgm, 190 ms, 4%, "no"]]}}
  - caption: The voice service level (under 150 ms, under 1% loss) is broken on wgm and met on wgi, so edge1 moves voice. Bulk does not care and stays.
    send:
      - {path: [edge1, inet, edge2], label: voice, color: "#e8590c"}
    tables: {"edge1: voice path": {set: [[wgi, 41 ms, 0%, "yes, in use"]]}}
  - caption: When wgm's probes are clean again for the whole window, voice moves back. Waiting the whole window stops voice flapping between paths.
    links: {mpls:edge1: up}
    send:
      - {path: [edge1, mpls, edge2], label: voice, color: "#e8590c"}
    tables: {"edge1: voice path": {set: [[wgm, 22 ms, 0%, "yes, in use"], [wgi, 41 ms, 0%, "yes"]]}}
```

## Built by hand: the same parts in Linux and FRR

| SD-WAN part | What the lab `wan-sd-wan-by-hand` uses |
|---|---|
| Transports | Two links per site: `mpls` (standing in for a private WAN) and `inet` |
| Overlay tunnels | One WireGuard tunnel per transport: `wgm` and `wgi` |
| Route exchange | eBGP inside each tunnel, both paths installed (ECMP, equal-cost multipath) |
| Application identification | Linux policy routing: `ip rule` matching protocol and port |
| Application-aware routing | One routing table per class (table 100 for voice, 200 for bulk) |
| Probes and service levels | `sla-steer`, a short shell script: one ping per tunnel per second, a five-probe window |
| Fast blackout detection | BFD on the BGP sessions |
| Controller | None: you are the controller, typing the same policy on both edges |

What the lab does not build is the part that makes products worth buying at scale: the
controller, zero-touch provisioning, application recognition beyond ports, and the reporting.
Knowing the parts helps you read any vendor's design and troubleshoot it, because underneath they
all have the same pieces: an underlay that must work, tunnels that must come up, probes that must
get through, and a policy that picks.

## Security lens

- **Local breakout moves the edge of the network.** Sending Internet traffic straight out of
  every branch means every branch needs the protections the head office firewall used to give.
  Vendors sell this as SSE or SASE (Security Service Edge, Secure Access Service Edge): security
  delivered from the cloud near the branch.
- **The controller is a high-value target.** Whoever controls it controls every edge's policy and
  keys. Its access, its software updates and its administrator accounts deserve the same care as
  the core routers.
- **Broadband is the Internet.** Every edge has an address on the public Internet and listens for
  tunnels on it. The edge must be hardened like a firewall, because it is one.

## Check your understanding

1. The private WAN at a branch is losing 3% of packets, but BGP over it stays Established. Why
   does classic routing not move the traffic, and what does SD-WAN do differently?

   <details class="deeper"><summary>Answer</summary>

   BGP's keepalives still get through often enough, so the session and its routes stay up.
   Routing reacts to a dead link, not a bad one. An SD-WAN edge measures loss on every tunnel and
   moves the classes whose service level is broken, here voice, to a tunnel that meets it.

   </details>

2. Why would a product send each voice packet down two tunnels at once?

   <details class="deeper"><summary>Answer</summary>

   If either copy arrives, the call is fine, so loss on one path does not reach the listener. Voice
   needs little bandwidth, so doubling it is cheap; doing the same for a backup would not be.

   </details>

```quiz
question: "Which traffic should an SD-WAN policy move first when the private WAN starts losing 3% of packets?"
choices:
  - text: "Voice calls"
    correct: true
    why: "Voice cannot resend lost packets in time; 3% loss is clearly audible. It is small, so moving it costs little."
  - text: "Nightly backups"
    why: "Backups run over TCP, which resends lost packets; they get slower but stay correct."
  - text: "Nothing: the link is still up, so nothing needs to move"
    why: "That is the classic routing view. A brownout is exactly the case SD-WAN steering is for."
```

```quiz
question: "What does jitter measure?"
choices:
  - text: "How much the delay varies from one packet to the next"
    correct: true
    why: "Steady delay is easier for a voice call than delay that keeps changing."
  - text: "The share of packets that are lost"
    why: "That is loss, the third measurement."
  - text: "The round-trip time of a probe"
    why: "That is delay (latency); jitter is about how much it changes."
```

## Where you'll see this

- `wan-sd-wan-by-hand`: two transports, a tunnel over each, per-application policy routing, an SLA
  probe script moving voice during a brownout, and BFD for blackouts.
- `wan-ipsec-rekey-dpd`: why BGP over a tunnel needs its own fast failure detection.
- `wan-troubleshooting`: the module's troubleshooting capstone, where you find faults with these tools yourself.
