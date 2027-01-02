# The controller: intent, keys, and edges on their own

## Introduction

**What a controller is for.** `wan-reading-overlay-scale` counted tunnels: a full mesh of fifty sites on two transports has 2,450 of them.
Each needs keys on both ends, a peer entry, a routing session, and changes whenever a site is added. No team
types that. Every Software-Defined Wide Area Network (SD-WAN) product has a **controller** that does, and
this lesson is about what it does, what it shouldn't do, and what happens when it's gone.

The `wan-overlay-mesh` labs build a small controller, `sdwan-ctl`, in about three hundred lines of Python, so
you can read every decision this lesson describes in code. Its helper on each edge is `sdwan-agent`. The
examples below come from runs of those labs on Dec 23.

**Where it came from.** The reading `wan-reading-sd-wan` tells SD-WAN's story, including Google's B4,
a WAN run by central software. The standards this lesson quotes are recent: the vendor-neutral
MEF 70.2 dates from October 2023 (its story is in `wan-reading-overlay-scale`), and Request for
Comments (RFC) 10090, on the Border Gateway Protocol (BGP) as an SD-WAN control plane, from November 2026. The zero-touch
standards are from 2019 and 2021; their story is in a "Going deeper" fold in "Zero-touch
provisioning".

**Where this lesson fits.** This is the fourth lesson of the SD-WAN overlays module, after
`wan-reading-overlay-scale`. Next, the `wan-overlay-mesh` series builds the controller
(`wan-overlay-mesh-controller`), enrolls a new edge with it (`wan-overlay-mesh-ztp`) and adds segments
(`wan-overlay-mesh-segments`); `wan-overlay-troubleshooting` closes the module.

## Before you start

- The reading on overlay topologies (From two sites to many): full mesh, hub and spoke, and regional hubs, and the two ways an edge learns routes.
- The reading on SD-WAN (Many links, one policy): edges, transports, probes, and how an edge moves a class of traffic.
- Border Gateway Protocol (BGP): sessions between routers, and one Autonomous System (AS) number per site in the labs.
- Public-key cryptography in outline: a private key that stays secret and a public key anyone may have, and a certificate signed by a certificate authority (CA).

## Three jobs

A controller has three jobs. A product may split them across several components with names of its own, and
MEF 70.2, the MEF Forum's vendor-neutral SD-WAN standard, counts "controllers, and orchestrators" as part of the provider's
network without fixing how they are split. The jobs are the same everywhere.

| Job | What it means | In `sdwan-ctl` |
|---|---|---|
| Orchestrate configuration | turn what the network should be (the intent) into each edge's configuration | `render`: intent → tunnels, addresses, ports, BGP for one edge |
| Distribute keys and routes | tell each edge whom to trust and where to send what | every edge's public key goes into its peers' configurations; BGP neighbors and LANs |
| Collect state | learn what each edge actually has: keys, versions, tunnel health, measurements | `/v1/report`: each agent's public key, applied version, handshakes |

```mermaid
flowchart TB
  intent["intent<br/>(sites, transports, topology)"] --> ctl
  subgraph ctl[controller]
    render[render per edge] --> api[HTTPS API]
    state[(keys, versions,<br/>health)]
  end
  api -- "config for br1" --> a1[agent on br1]
  api -- "config for br2" --> a2[agent on br2]
  a1 -- "report: key, version" --> state
  a2 -- "report: key, version" --> state
  a1 <-- "tunnels, BGP" --> a2
```

The last arrow matters most: the edges' traffic and their routing go between the edges. The controller is not
on the data path. It decides what the tunnels are; it doesn't carry them.

```show
title: The three jobs, on two edges
text: Step through one job at a time, then watch where the traffic goes.
simplifies: Two of the lab's five edges; the five-second calls are shown once each, and the HTTPS sessions are left out.
stage:
  nodes:
    ctl: {at: [500, 40], label: sdwan-ctl, kind: server}
    br1: {at: [150, 300], label: br1 agent}
    br2: {at: [850, 300], label: br2 agent}
  links:
    - {ctl-br1: HTTPS}
    - {ctl-br2: HTTPS}
    - {br1-br2: wgm + wgi}
tables:
  "sdwan-ctl status":
    columns: [site, key, runs]
    rows:
      - [br1, csRn5PEScfZw, "-"]
      - [br2, I1Bpwsa+hrBu, "-"]
simulate:
  - caption: "Job 1, orchestrate: the controller renders br1's configuration from the intent: four tunnels (two to hq, two to br2) and a BGP session over each."
    send:
      - {from: ctl, to: br1, label: "config: 4 tunnels"}
  - caption: "Job 2, distribute: br1's configuration carries br2's public key, and br2's carries br1's. Each edge now knows whom to trust."
    send:
      - {from: ctl, to: br1, label: "br2's public key"}
      - {from: ctl, to: br2, label: "br1's public key"}
  - caption: "Job 3, collect: each agent reports the key and version it runs. sdwan-ctl status now shows version 1 on both."
    send:
      - {from: br1, to: ctl, label: "report: version 1"}
      - {from: br2, to: ctl, label: "report: version 1"}
    tables: {"sdwan-ctl status": {set: [[br1, csRn5PEScfZw, "1"], [br2, I1Bpwsa+hrBu, "1"]]}}
  - caption: In the end, the traffic and the BGP sessions run between br1 and br2 over their own tunnels. The controller set them up and carries none of it.
    send:
      - {path: [br1, br2], label: "data + BGP", color: "#2b8a3e"}
```

```quiz
question: "Which of the controller's jobs can an edge not do for itself?"
choices:
  - text: "Telling other edges its public key, so they can build tunnels to it"
    correct: true
    why: "Distributing keys across sites is what the controller is for; one edge can't reach the others' configuration."
  - text: "Choosing between its own tunnels by their measured delay"
    why: "The edge does that itself, from its own probes, even without the controller."
  - text: "Keeping its tunnels up"
    why: "Tunnels run between the edges; the controller isn't on the data path."
```

## Intent, not configuration

Every overlay tunnel has two ends that must agree on addresses, ports, public keys, and BGP AS numbers.
When engineers configure edges one by one, configuration drift is a real risk: one mistyped port or stale
peer block leaves a tunnel silently half-built. Declarative intent addresses this by compiling one shared
model into matched configurations for every edge at once. You tell the controller what you want, not how.

`sdwan-ctl`'s intent for the labs is about twenty lines of YAML: each site's index, AS number, region, Local Area Network (LAN)
and underlay addresses, and one line, `topology: regional`. From that it computes every tunnel name, every
/31, every listen port and every BGP neighbor. Changing `regional` to `hub-spoke` and publishing changes
the configuration of every edge, and nobody types a tunnel.

The trade-off is that a mistake in one central file now has fleet-wide blast radius, and local edits on a
router become dangerous. Three consequences follow, and you will meet them in every product:

- **The intent is the source of truth.** A change typed on an edge by hand is outside it. The next time the
  controller's configuration is applied, it may be undone, or worse, it stays and nobody knows it's there.
  Comparing what an edge runs with what the controller renders is a habit worth having, and
  `wan-overlay-troubleshooting` practices it.
- **Render before publish.** A wrong line in the intent is a working configuration for every edge, with the
  wrong policy. `sdwan-ctl render <site>` shows what an edge will get without sending it, the way `terraform
  plan` shows a change before `apply`.
- **Versions.** Every publish gets a number. Each edge reports which number it runs, so "did everyone get the
  change?" has an answer: compare the list against the latest version.

```show
title: Render, then check who runs what
text: Read the two commands an operator runs around every change.
simplifies: The render output is cut after the first BGP neighbor; status is shown as printed.
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "wan-overlay-mesh-controller, sdwan-ctl on ctl, run on Dec 23"}
simulate:
  - caption: render shows what br1 would get from the intent as it is now, without sending anything. Four tunnels, each with its address, port, peer and the peer's endpoint.
    run:
      cmd: sdwan-ctl render br1
      out: |
        br1: 4 tunnels
          interface segment  address          port  peer  endpoint
          wgm-hq    default  10.201.0.3/31   51000  hq    172.16.0.2:51001
          wgi-hq    default  10.202.0.3/31   52000  hq    198.51.100.2:52001
          wgm-br2   default  10.201.1.4/31   51002  br2   172.16.2.2:51001
          wgi-br2   default  10.202.1.4/31   52002  br2   203.0.113.6:52001
        router bgp 65101
         bgp router-id 10.1.0.1
         no bgp ebgp-requires-policy
         neighbor 10.201.0.2 remote-as 65100
      hl: {"br1: 4 tunnels": ok}
  - caption: After publish, status lists the version every site runs. The runs column is the answer to "did everyone get it?"
    run:
      cmd: sdwan-ctl status
      out: |
        published version: 1
        site   key             runs  last call  tunnels with a handshake in the last 3 minutes
        br1    csRn5PEScfZw       1    3 s ago  wgi-br2 wgi-hq wgm-br2 wgm-hq
        br2    I1Bpwsa+hrBu       1    5 s ago  wgi-br1 wgi-hq wgm-br1 wgm-hq
        br3    4rjA8gl3fyjD       1    3 s ago  wgi-hub2
        hq     cVFRMmc4T+Pn       1    3 s ago  wgi-br1 wgi-br2 wgi-hub2 wgm-br1 wgm-br2 wgm-hub2
        hub2   qw8Gwx2lnCOF       1    5 s ago  wgi-br3 wgi-hq wgm-hq
      hl: {"published version: 1": info}
  - caption: In the end, every site runs version 1 and called within the last five seconds, so the change has reached all of them.
    run:
      hl: {"1    3 s ago": ok, "1    5 s ago": ok}
```

### Push or pull

Once the controller has rendered a configuration, it has to deliver it to edges that may sit behind home
routers with Network Address Translation (NAT) or lose broadband for an hour. There are two delivery models, each trading immediacy for
resilience:

- **Push**: the controller connects to the edge (over Secure Shell (SSH), the Network Configuration
  Protocol (NETCONF) or a protocol of its own) and sends it.
  - The controller knows at once whether it worked.
  - It needs to reach every edge, which an edge behind a NAT device doesn't allow unless the edge first opens a
    connection to it.
  - The controller must track retry queues for every offline branch.
- **Pull**: the edge's agent connects to the controller and asks, every few seconds or when told to.
  - It works behind NAT, because the edge opens the connection.
  - Offline branches catch up automatically when their link returns.
  - The trade-off is eventual consistency: a change takes up to one poll interval to reach
    everyone, and the controller learns that an edge applied it only when it reports.

A third way combines them: the edge keeps a connection to the controller open, and the controller pushes
over it. `sdwan-ctl`'s agents pull every five seconds over HTTPS, which is simple and works for `br3` behind
`nat3`. RFC 10090 describes the same direction for tunnel parameters: edges "can retrieve those parameters
directly from the SD-WAN controller".

```show
title: Why br3's agent pulls
text: Step through a push that can't arrive and a pull that does.
simplifies: The TLS handshake and the agent's report before the request are left out.
scene:
  type: ladder
  parties: [{br3: sdwan-agent on br3}, {nat3: nat3}, {ctl: sdwan-ctl on ctl}]
  from: "wan-overlay-mesh configs: nat3.sh, nat3.conf, br3.conf, ctl.sh"
simulate:
  - caption: A push would start at ctl. nat3 has one public address and no mapping for a call from outside, so the connection ends there.
    send: [{from: ctl, to: nat3, label: "connect to br3?", drop: "no mapping"}]
  - caption: br3's agent opens the connection itself. nat3 rewrites the source address to its own public one and remembers the mapping.
    send:
      - {from: br3, to: nat3, label: "GET /v1/config", pdu: {proto: HTTPS GET, Source address: 192.168.3.2, Destination: "198.51.100.10:8443"}}
      - {from: nat3, to: ctl, label: "GET /v1/config", pdu: {proto: HTTPS GET, Source address: 203.0.113.10, Destination: "198.51.100.10:8443"}, new: [Source address]}
  - caption: The answer is a reply to br3's own request, so nat3 lets it in and hands it to br3.
    send:
      - {from: ctl, to: nat3, label: "200: br3's configuration"}
      - {from: nat3, to: br3, label: "200: br3's configuration"}
  - caption: In the end br3 gets every change within one five-second round, and ctl never needed to reach it. ctl learns the change was applied from br3's next report.
    mark: {br3: "applied"}
```

```quiz
question: "Every edge reports the latest version, yet pc1's traffic to pc2 now crosses two hubs. Nobody typed on an edge. Where do you look first?"
choices:
  - text: "The intent: compare sdwan-ctl render for br1 with the intent before the change"
    correct: true
    why: "Every edge applied what it was given, so the configuration matches the intent. A correct apply of a wrong intent is an intent problem."
  - text: "br1's agent log, for a failed apply"
    why: "A failed apply would leave br1 on an older version, and status shows the latest everywhere."
  - text: "br2's running configuration, for a hand-typed route"
    why: "Nobody typed on an edge, and the change hit every site at once, which points at the one thing they share."
```

## Keys

Every tunnel needs both ends to trust each other's keys. With WireGuard, each edge has a key pair, and each peer
needs the other's public key. With Internet Protocol Security (IPsec), edges either authenticate each other with Internet Key Exchange
version 2 (IKEv2) for every pair, or, as RFC 10090 §4.3 describes, receive tunnel parameters from the
controller over a protected session, which "can simplify IPsec tunnel establishment and either reduce or
eliminate the need for separate per-peer" IKEv2 authentication.

WireGuard leaves that job to someone else on purpose. Jason A. Donenfeld's paper says it takes its key
distribution from OpenSSH: two peers swap static public keys by some other means, and afterward they can
talk. It calls key distribution "the wrong layer" for WireGuard to solve, so any scheme can sit on top
([Donenfeld, 2017, §1](https://www.wireguard.com/papers/wireguard.pdf)). In an SD-WAN, that scheme is
the controller.

The rule that matters: **private keys are made on the edge and never leave it**. `sdwan-agent` runs `wg genkey`
on the edge and sends only the public half.

Why refuse the convenience of generating every key centrally?
Because a controller that generates and stores every edge's private key would turn one stolen file into the
identity of every edge, and the thief could pose as any of them. With private keys kept on the edges, the
controller holds only public keys, so stealing its files gives no edge's identity. It still tells edges
whom to trust, which is why write access to the controller remains critical, as shown later.

```show
title: Where br4's keys live
text: Step through br4's key from the moment it is made.
simplifies: Only the key fields; the files hold more.
scene:
  type: table
  from: "wan-overlay-mesh-ztp, sdwan-ctl log and keys.json on ctl, run on Dec 23"
tables:
  "br4: /etc/wireguard":
    columns: [key, value]
    rows: []
  "ctl: keys.json":
    columns: [site, public key]
    rows:
      - [hub2, qw8Gwx2lnCOF…]
simulate:
  - caption: br4's agent runs wg genkey. The private key is written on br4, readable by root only, and never sent.
    tables: {"br4: /etc/wireguard": {set: [[private.key, "on br4 only"]]}}
    mark: {"br4: /etc/wireguard": {private.key: ok}}
  - caption: "wg pubkey derives the public half, and the agent sends it in its first report. The controller logs: br4, new public key YWqlqkbRKBzR…"
    tables:
      "br4: /etc/wireguard": {set: [[public key, YWqlqkbRKBzR…]]}
      "ctl: keys.json": {set: [[br4, YWqlqkbRKBzR…]]}
  - caption: hub2's next configuration carries br4's public key for its two new tunnels, and br4's carries hub2's.
    mark: {"ctl: keys.json": {br4: ok, hub2: ok}}
  - caption: In the end the controller holds public keys only. A copy of keys.json lets nobody decrypt a tunnel; it only says whom each edge trusts.
    mark: {"ctl: keys.json": {br4: info, hub2: info}}
```

### Rotating keys

Keys age: the longer one is used, the more traffic depends on it staying secret. There are two kinds to
rotate, and they behave very differently:

- **Session keys** encrypt the packets. WireGuard replaces them by itself: after 120 seconds a peer starts a new
  handshake, and after 180 seconds an old session key is refused (`REKEY_AFTER_TIME` and `REJECT_AFTER_TIME`
  in the Linux kernel's WireGuard code). Nobody has to do anything, and the controller isn't involved.
- **Static keys** are the long-term key pairs that say who an edge is. They change only when someone changes
  them: a new pair on the edge, the new public half to the controller, and the controller to every peer.

The second kind has a gap. Until a peer has the new public key, it refuses the edge's handshakes, because a
WireGuard responder accepts only the static keys it was given. Products close the gap with an overlap: Cisco's
SD-WAN design guide describes edges making a new data-plane key every 12 hours, each valid for 24 hours, "which
means two keys are present at any one time". `sdwan-ctl` takes a changed public key from an edge's next report,
logs it, and serves it to the peers; the labs don't rotate a key.

```show
title: br1 replaces its static key
text: Step through the gap between a new key and the peer that hasn't heard of it.
simplifies: A rotation without an overlap; the agents' five-second calls are shown as single requests.
stage:
  nodes:
    ctl: {at: [500, 40], label: sdwan-ctl, kind: server}
    br1: {at: [150, 300], label: br1}
    br2: {at: [850, 300], label: br2}
  links:
    - {ctl-br1: HTTPS}
    - {ctl-br2: HTTPS}
    - {br1-br2: wgi-br2}
simulate:
  - caption: Every two minutes br1 and br2 make new session keys with a handshake, authenticated with the static keys they already trust.
    send:
      - {from: br1, to: br2, label: handshake}
      - {from: br2, to: br1, label: response, color: "#2b8a3e"}
  - caption: br1 gets a new static key pair. Its agent sends the new public half in its next report.
    send:
      - {from: br1, to: ctl, label: "report: new public key"}
  - caption: br2 still has br1's old public key, so it refuses br1's next handshake. The tunnel carries nothing until br2 hears.
    send:
      - {from: br1, to: br2, label: "handshake (new key)", drop: "unknown key"}
  - caption: At br2's next call the controller gives it br1's new key, and the handshake works. In the end the tunnel was down for up to two rounds of calls, which an overlap of old and new keys avoids.
    send:
      - {from: ctl, to: br2, label: "br1's new public key"}
      - {from: br1, to: br2, label: handshake, color: "#2b8a3e"}
```

```quiz
question: "You want br1's static key replaced every month without the tunnels to br1 going down. Which design does it?"
choices:
  - text: "Peers accept both the old and the new key for a while, and the old one is retired after every peer has the new one"
    correct: true
    why: "The overlap covers the time between the new key being made and the last peer hearing of it, as products' two-keys-at-once schemes do."
  - text: "The controller generates the new key pairs and sends them to every edge at once"
    why: "Then the controller holds every private key, and whoever copies its database can pose as any edge."
  - text: "Nothing, because WireGuard already rotates its keys every two minutes"
    why: "That rotates session keys. The static key that proves who br1 is stays the same until someone replaces it."
```

## Where the path is chosen

`wan-reading-sd-wan` described an edge measuring its tunnels and moving voice when one went bad. Who decides?

| | Decided on each edge | Decided centrally |
|---|---|---|
| What it knows | its own tunnels' delay, jitter and loss, measured now | every edge's measurements, a little later |
| How fast it reacts | within one probe window, seconds | after reports reach the controller and a new policy comes back |
| What it can do | choose among its own tunnels for each class | change which tunnels exist, move traffic to another hub, avoid a provider for everyone |
| Without the controller | keeps choosing | stops changing |

MEF 70.2 places policy at the edge: the SD-WAN Virtual Connection End Point is "where Policies are applied to
Ingress and Egress Application Flows". In practice, the controller hands out the policy (voice prefers the
private WAN, needs delay under 100 ms) and each edge applies it, packet by packet, with its own measurements.
The controller's own view is for decisions no single edge can make: "this provider has been bad at twenty
sites since noon".

```show
title: The edge decides now, the controller decides wider
text: Step through who reacts when br1's private WAN gets slow.
simplifies: One branch and one hub; the probes, the report and the new policy are shown once each.
stage:
  nodes:
    ctl: {at: [500, 30], label: controller, kind: server}
    br1: {at: [120, 230], label: br1}
    mpls: {at: [500, 160], label: private WAN, kind: cloud}
    inet: {at: [500, 330], label: broadband, kind: cloud}
    hq: {at: [880, 230], label: hq}
  links:
    - ctl-br1
    - br1-mpls
    - br1-inet
    - mpls-hq
    - inet-hq
simulate:
  - caption: br1 probes both of its tunnels to hq and keeps voice on the private WAN, as the policy prefers.
    send:
      - {path: [br1, mpls, hq], label: probe}
      - {path: [br1, inet, hq], label: probe}
  - caption: The private WAN's delay rises past the policy's 100 ms. br1 sees it in its own probes and moves voice to broadband, without asking anyone.
    ports: {br1:mpls: {text: "delay high", tone: warn}}
    send:
      - {path: [br1, inet, hq], label: voice, color: "#2b8a3e"}
  - caption: br1 reports what it measured. The controller sees the same provider bad at other sites too.
    send:
      - {from: br1, to: ctl, label: "report: mpls delay"}
  - caption: In the end the edge fixed its own voice within one probe window; the controller, later, changes the policy for every site, for example to avoid that provider.
    send:
      - {from: ctl, to: br1, label: "new policy", color: "#1c7ed6"}
```

```quiz
question: "At noon a private WAN provider starts losing packets at twenty sites. What acts first, and what acts for all of them?"
choices:
  - text: "Each edge moves its own voice within its probe window; the controller then changes the policy for every site"
    correct: true
    why: "Edges react to their own measurements in seconds. Only the controller sees all twenty sites, so only it can make a decision for all of them."
  - text: "The controller moves every site's voice first, because it sees all sites"
    why: "Its view arrives after the reports, a round of calls later, and it would stop working when the controller is unreachable."
  - text: "Nothing moves until an operator edits the intent"
    why: "The policy already says what voice needs; edges apply it themselves from their own probes."
```

## Headless: when the controller is gone

A controller goes away for ordinary reasons: an upgrade, a broken cloud region, a branch whose broadband can
reach its peers but not the controller. An edge that has lost its controller is called **headless**. What a
headless edge still does depends on where things live.

```show
title: The controller goes away
text: Step through what keeps working on the edges, and what stops.
simplifies: Two edges and the controller; the agents' five-second calls are shown as single requests.
stage:
  nodes:
    ctl: {at: [500, 50], label: controller}
    br1: {at: [130, 300], label: br1 agent}
    br2: {at: [870, 300], label: br2 agent}
  links:
    - {ctl-br1: HTTPS}
    - {ctl-br2: HTTPS}
    - {br1-br2: tunnel + BGP}
simulate:
  - caption: Normal operation. Each agent asks for its configuration; the version hasn't changed, so it changes nothing.
    send:
      - {from: br1, to: ctl, label: "GET /v1/config"}
      - {from: br2, to: ctl, label: "GET /v1/config"}
  - caption: The controller goes away. br1's next call fails. Its agent logs that, and keeps the version it has.
    send:
      - {from: br1, to: ctl, label: "GET /v1/config", drop: "connection refused"}
  - caption: Traffic and routing don't notice. The tunnel and BGP go between the edges, and both are still configured.
    send:
      - {path: [br1, br2], label: "data + BGP keepalives", color: "#2b8a3e"}
  - caption: What stops is change. A new site can't join, a key can't be replaced, a policy edit reaches nobody, until the controller is back.
    send:
      - {from: br2, to: ctl, label: "report", drop: "nobody to tell"}
```

| | With BGP between edges (the labs) | With routes pushed by the controller |
|---|---|---|
| Existing tunnels | keep working | keep working |
| A tunnel fails | BGP withdraws its routes once it notices: when its hold timer runs out (up to 180 s with FRR's defaults), or sooner with BFD, explained below | the edge keeps its last routes, and may send traffic into a dead tunnel unless it detects that itself |
| A LAN prefix is added at a site | BGP announces it | nobody learns it until the controller is back |
| A new site joins | can't: nobody has its key | can't |
| A key is replaced, a policy changed | can't | can't |

That table is why RFC 10090 argues for BGP between edges: the routing protocol keeps working without a
controller, while the controller still decides who peers with whom. In `wan-overlay-mesh-controller` you stop
`sdwan-ctl` and watch an agent log `controller unreachable (...): keeping version 2` while traffic carries on.

Two design rules follow, whatever the product:

- **An edge must never remove configuration because it can't reach the controller.** "No answer" is not
  "nothing configured". `sdwan-agent` applies a configuration only when it gets one.
- **Anything with an expiry date must outlive an outage.** If tunnels use certificates that the controller
  renews, their lifetime has to be longer than the longest outage you plan for, or a controller outage
  becomes a network outage the day they expire.

### How fast a failed tunnel is noticed

"BGP withdraws the routes" hides a wait. A WireGuard interface has no link state: when the private WAN under
`wgm-br2` fails, the interface stays up, and nothing tells BGP. BGP notices only when it has heard nothing from
its neighbor for the **hold time**. Each side offers a hold time when the session opens and both use the
smaller one (RFC 4271 §4.2); neighbors send a KEEPALIVE every third of it. RFC 4271 §10 suggests 90 seconds;
FRRouting (FRR) 10.4 with `frr defaults traditional`, which the labs' edges use, offers 180 seconds with keepalives every
60.

The hold timer restarts with every message received, so a failure is noticed 120 to 180 seconds after it
happens, depending on when the last keepalive arrived.

**Bidirectional Forwarding Detection (BFD)** is a small protocol made for exactly this. RFC 5880 §1 states
its goal as low-overhead, short-duration detection of failures in the path between adjacent forwarding
engines, with one mechanism for any media. Two neighbors send each other short packets on a fast
interval, and a side that misses several in a row declares the path down and tells BGP at once.

The detection time is the peer's multiplier times the agreed interval (RFC 5880 §6.8.4). FRR's defaults are
300 ms and 3, so about 0.9 seconds. That is the detection alone. FRR 10.4.1 waits a further BFD hold time,
30 seconds by default, before it closes a BGP session whose neighbor has no hold time of its own set,
as the lab on building SD-WAN by hand shows. `wan-overlay-mesh-mtu` turns BFD on over the tunnels and measures the failover both
ways.

```show
title: br1's private WAN to br2 fails
text: Step through what br1 does while BGP waits, and what BFD changes.
simplifies: br1's two direct paths to br2's LAN only; the backup paths through hq and the other direction are left out.
stage:
  nodes:
    br1: {at: [120, 200], label: br1}
    mpls: {at: [500, 70], label: private WAN, kind: cloud}
    inet: {at: [500, 330], label: broadband, kind: cloud}
    br2: {at: [880, 200], label: br2}
  links:
    - {br1-mpls: wgm-br2}
    - {mpls-br2: wgm-br2}
    - {br1-inet: wgi-br2}
    - {inet-br2: wgi-br2}
tables:
  "br1: paths to 10.2.0.0/24":
    columns: [tunnel, next hop, state]
    rows:
      - [wgm-br2, 10.201.1.5, "best, multipath"]
      - [wgi-br2, 10.202.1.5, "best, multipath"]
simulate:
  - caption: The private WAN between br1 and br2 fails. wgm-br2 stays up, because WireGuard has no link state, and both paths stay in br1's table.
    links: {br1:mpls: down}
  - caption: Both paths are in use, so the flows br1 places on wgm-br2 go into the dead tunnel and are lost.
    send:
      - {path: [br1, mpls, br2], label: flow, drop: "path down"}
      - {path: [br1, inet, br2], label: flow, color: "#2b8a3e"}
  - caption: "Without BFD, br1 waits for the hold timer: FRR's traditional defaults are keepalives every 60 s and a hold time of 180 s."
    ports: {br1:mpls: {text: "hold 180 s", tone: warn}}
  - caption: Up to 180 s later the hold timer runs out. br1 closes the session over wgm-br2 and drops its path; every flow now uses wgi-br2.
    ports: {br1:mpls: {text: "session down", tone: bad}}
    tables: {"br1: paths to 10.2.0.0/24": {del: [wgm-br2], set: [[wgi-br2, 10.202.1.5, best]]}}
  - caption: In the end the loss lasted as long as the hold timer. With BFD on the tunnel, FRR's defaults (300 ms, multiplier 3) would have detected the failure in about 0.9 s.
    ports: {br1:mpls: {text: "BFD: 0.9 s", tone: ok}}
```

```quiz
question: "br1 last heard from br2 over wgm-br2 at 10:00:00. The private WAN fails at 10:00:40. With FRR's traditional timers and no BFD, when does br1 drop the path over wgm-br2?"
choices:
  - text: "About 10:03:00"
    correct: true
    why: "The hold timer restarted at the last message, 10:00:00, and runs out 180 s later. The failure time itself doesn't restart anything."
  - text: "About 10:03:40"
    why: "That counts 180 s from the failure, but br1 doesn't know when the path failed; its timer started at the last keepalive it heard."
  - text: "About 10:01:00, when the next keepalive is missed"
    why: "One missed keepalive doesn't close a session. Only the hold time running out does."
  - text: "About 10:00:41, within a second"
    why: "That is BFD's detection time with FRR's defaults, and these edges don't run BFD."
```

## Several controllers

The labs have one controller, so every outage of `ctl` leaves every edge headless. Products run several.
RFC 10090 §1 allows the logically central controller to be "a set of distributed controller/RR instances
operating as a coordinated system for scalability, resiliency, and geographic redundancy", and leaves how they
keep their state in step out of scope. Where the controller is a BGP route reflector (RR), RFC 4456 §7 lets
several RRs serve the same clients, with one cluster ID so they recognize each other's routes.

What an edge does with several controllers is simple: it keeps a session to more than one. Cisco's SD-WAN
design guide describes "permanent TLS or DTLS connections between each WAN Edge and two SD-WAN Controllers by
default". Every controller gives the same routes, keys and policy, so losing one changes nothing the edge
uses. Losing all of them makes it headless: the same guide says the edge then keeps its last routes, policies
and keys for a graceful restart timer of its overlay routing protocol, 12 hours by default. (TLS is Transport
Layer Security, and DTLS is the same for datagrams.)

<details class="deeper"><summary>Going deeper: what "several" has to mean</summary>

Two controllers help only against failures they don't share. Two in the same cloud region fail together when
that region does; two behind the same firewall fail together with it. Spread them over places that fail
separately, and give each edge a path to both on more than one transport. The other half of the design is
state: if one controller accepts a publish or an enrollment and the other hasn't heard of it, edges on the
second get an older version. That is the synchronization RFC 10090 leaves out of scope, and the question to
ask a provider. `sdwan-reading-design` covers the same thinking for two edges at one site.

</details>

```show
title: Two controllers, then none
text: Step through one controller failing, then both.
simplifies: Two edges and two controllers; the control sessions are drawn as one link each, and the synchronization between the controllers is left out.
stage:
  nodes:
    rr1: {at: [300, 40], label: controller 1, kind: server}
    rr2: {at: [700, 40], label: controller 2, kind: server}
    br1: {at: [120, 320], label: br1}
    br2: {at: [880, 320], label: br2}
  links:
    - br1-rr1
    - br1-rr2
    - br2-rr1
    - br2-rr2
    - {br1-br2: tunnels}
simulate:
  - caption: Each edge keeps a control session to both controllers, and both send it the same routes, keys and policy.
    send:
      - {from: rr1, to: br1, label: update}
      - {from: rr2, to: br1, label: update}
  - caption: Controller 1 fails. The edges still get every update from controller 2, and nothing they use changes.
    links: {br1:rr1: down, br2:rr1: down}
    send:
      - {from: rr2, to: br2, label: update}
  - caption: Controller 2 fails too. Now the edges are headless and keep their last routes and keys; in Cisco's design, for up to 12 hours by default.
    links: {br1:rr2: down, br2:rr2: down}
    send:
      - {path: [br1, br2], label: data, color: "#2b8a3e"}
  - caption: In the end, one lost controller was invisible, and losing both stopped change but not traffic. The design goal is never reaching the third step.
```

```quiz
question: "Your edges connect to two controllers, both in the same cloud region. Which outage still leaves every edge headless?"
choices:
  - text: "The cloud region fails"
    correct: true
    why: "Both controllers share it, so they fail together. Controllers help each other only against failures they don't share."
  - text: "One controller is restarted for an upgrade"
    why: "The other one keeps every session and sends the same routes and keys."
  - text: "One branch's private WAN fails"
    why: "That branch still reaches both controllers over broadband, if it has sessions on both transports."
```

## Zero-touch provisioning

RFC 8572 §1 gives the business reason: sending trained specialists to each site is cost prohibitive and
does not scale. A new edge arrives at a branch. Zero-touch provisioning (ZTP) means it configures itself
from the network: the person who plugs it in types nothing, or one short code.

RFC 10090 keeps ZTP out of its scope except for one point: the edge "obtains the
information needed to authenticate to the SD-WAN controller/RR and establish a secure channel". That one
point is the whole difficulty, and it has two directions.

| Direction | The risk | Usual answers |
|---|---|---|
| The edge trusts the controller | someone answers on the controller's address (a fake Wi-Fi, a hostile network at the branch) and hands the edge a configuration that sends its traffic elsewhere | a trust anchor built into the device or its bootstrap file: a CA certificate, or a fingerprint of one |
| The controller trusts the edge | someone else's box asks to be `br4` and joins the company network | a device certificate made at the factory, a serial number registered in advance, or a one-time token |

The Internet Engineering Task Force (IETF) has standards for both. RFC 8572, Secure Zero Touch Provisioning (SZTP), lets a
device fetch "bootstrapping data" from a bootstrap server and verify it cryptographically using a
pre-configured trust anchor (§5.1), or by validating signed data with an ownership voucher (RFC 8366)
signed by the device's manufacturer (§5.4).

It treats some sources, such as a DHCP server (§4.3), as
untrusted. It recommends a factory device identity certificate (IDevID, from IEEE 802.1AR) for the device's
side (§9.2). RFC 8995, Bootstrapping Remote Secure Key Infrastructure
(BRSKI), solves the same problem with a voucher signed by the manufacturer.

<details class="deeper"><summary>Going deeper: where the zero-touch standards came from</summary>

The zero-touch standards are recent. RFC 8572 came from the IETF's Network
Configuration working group in April 2019. Its authors were Watsen of Watsen Networks,
Farrer of Deutsche Telekom and Abrahamsson of T-Systems, and the first sentence of its introduction is the operator's
point: a network operator must "reduce costs where possible" ([RFC 8572](https://www.rfc-editor.org/rfc/rfc8572.html)).
BRSKI followed in May 2021, by Pritikin, Richardson, Eckert, Behringer and Watsen ([RFC 8995](https://www.rfc-editor.org/rfc/rfc8995.html)).

</details>

The labs use the simplest working version: `br4` is shipped with the controller's address and the SHA-256
fingerprint of the lab's CA certificate, and the installer is given a one-time token. `wan-overlay-mesh-ztp`
walks through it.

```show
title: Two directions of trust in one enrollment
text: Step through which check protects which side.
simplifies: TLS handshakes are left out; each check is shown where it happens.
stage:
  nodes:
    br4: {at: [130, 200], label: new edge (br4)}
    fake: {at: [500, 380], label: fake controller}
    ctl: {at: [870, 200], label: controller}
  links:
    - {br4-ctl: Internet}
    - {br4-fake: broadband}
simulate:
  - caption: br4 fetches the CA certificate from whoever answers, hashes it and compares with the fingerprint it was shipped with. From the real controller, it matches.
    send:
      - {from: ctl, to: br4, label: "CA certificate: fingerprint matches"}
  - caption: A fake controller's certificate has another fingerprint. br4 stops before sending anything secret.
    send:
      - {from: fake, to: br4, label: "CA certificate", drop: "fingerprint mismatch"}
  - caption: Now the controller checks br4. The token must be the one issued for br4, unexpired and unused.
    send:
      - {from: br4, to: ctl, label: "enroll: br4 + token"}
  - caption: Anyone holding the token within its hour could have done the same. That is why the token is the weak moment, and why it works only once.
    send:
      - {from: ctl, to: br4, label: "device secret (token now used)"}
```

### Why the bootstrap secret matters

Whatever the design, something given to the new edge (a token, a code, a registered serial number) decides
whether a box becomes part of the company network. It deserves the care of a password:

- it is valid for one device, once, and for a short time
- it travels apart from the box (by phone, not taped to it)
- its use is logged with the address it came from, so a theft shows: an enrollment from the wrong place, then
  the real device refused

A box stolen from the warehouse with a factory certificate in it is a different problem: the controller trusts
the certificate, not who holds the box. Two answers help: register which serial number belongs at which site, and
revoke a device as soon as it is reported missing.

```quiz
question: "A one-time ZTP token was stolen and used before the real edge came online. How do you find out?"
choices:
  - text: "The controller's log shows an enrollment from an unexpected address, then the real edge refused"
    correct: true
    why: "Every enrollment is logged with its source; a used token refuses the second try."
  - text: "You can't, because the token was valid"
    why: "The real edge's refused enrollment and the first one's address give it away."
  - text: "The stolen edge's tunnels fail"
    why: "They work: it got a device secret and a configuration. That's why the log matters."
```

## Device identity: what proves an edge is itself

After enrollment, an edge needs a lasting identity: something it shows on every call that the controller can
check. In the labs that is a **device secret**, 16 random bytes the controller hands out at enrollment. The
edge keeps it in `/etc/sdwan/device.json` and sends it with every call as `Authorization: Bearer
<site>:<secret>`; the controller keeps only its SHA-256 hash in `devices.json`, hashes what it receives and
compares. Revoking an edge means deleting its line: its next call gets `401 unknown device`. The edges in
service at the start of the labs have fixed test secrets in the lab's files.

There are no device certificates in the labs. The only certificates are the controller's: a lab CA valid for
ten years, and the controller's own server certificate, signed by it and valid for 30 days. Nothing renews it,
which is harmless in a lab that lives for an hour. In service, it is the expiry rule from the headless section:
once it expires, every agent would refuse the controller, as `tls()` checks it, and keep its last version.

Products use certificates for edges too. Cisco's design guide says that for most of its hardware routers identity
"is provided by the Secure Unique Device Identifier", a certificate made at the factory, and that
virtual routers start from a one-time password and then get "a permanent identity" from the manager. IEEE
802.1AR calls the factory certificate an IDevID. The difference from a secret in a file: a certificate's private
key can be kept in the device's own hardware, so copying files doesn't copy the device.

```show
title: How ctl knows br1 is br1
text: Step through one call's check, its weakness, and a revocation.
simplifies: The two files' br1 lines only; the HTTPS session around the call is left out.
scene:
  type: table
  from: "wan-overlay-mesh configs: edge-init.sh (br1's test secret), ctl.sh (devices.json, its SHA-256)"
tables:
  "br1: device.json":
    columns: [field, value]
    rows:
      - [secret, br1-device-secret-52af]
  "ctl: devices.json":
    columns: [site, SHA-256 of the secret]
    rows:
      - [br1, ae989823…]
simulate:
  - caption: br1's agent sends its site name and its secret with every call, as a Bearer header.
    mark: {"br1: device.json": {secret: info}}
  - caption: ctl hashes the secret it received. The result matches br1's line, so the call is br1's.
    mark: {"ctl: devices.json": {br1: ok}}
  - caption: The weakness. Anyone with a copy of device.json passes the same check. A key held in the device's hardware can't be copied that way.
    mark: {"br1: device.json": {secret: warn}}
  - caption: In the end, revoking br1 is deleting its line. Its next call gets 401 unknown device, and every other edge is untouched.
    tables: {"ctl: devices.json": {del: [br1]}}
```

```quiz
question: "Compared with the lab's device secret in a file, what does a factory certificate whose private key stays in hardware change?"
choices:
  - text: "A copy of the edge's files no longer lets someone else pass as the edge"
    correct: true
    why: "The check needs the private key, which can't be read out of the hardware, so a backup or a copied disk isn't enough."
  - text: "Stolen boxes no longer need to be revoked"
    why: "The stolen box still holds its own key and passes every check. Revocation is still how you stop it."
  - text: "The edge no longer needs to check the controller's certificate"
    why: "That protects the other direction: the edge's identity doesn't tell it whether it reached the real controller."
```

## The controller as a target

RFC 10090's security section sums up the trade: centralized control "limits the potential attack surface to
a smaller, more controlled set of components", but "misconfiguration of RR policies or controller logic can have
network-wide impact". Whoever controls the controller controls every edge's policy and keys. Three habits
follow:

- **Its access is the network's access.** Administrator accounts with multi-factor authentication, few of
  them, and a log of every change.
- **Its channel to the edges is protected.** RFC 10090: all communication between edges and the controller
  "must occur over a secure channel, such as TLS or IPsec". `sdwan-agent` pins the lab CA and refuses anything
  else.
- **It shouldn't hold what it doesn't need.** No private keys of edges; device secrets stored as hashes.

```show
title: What a copy of ctl gives, and what control of it gives
text: Step through ctl's files as an attacker would see them.
simplifies: Four of sdwan-ctl's files; the log and the published copy are left out.
scene:
  type: table
  from: "wan-overlay-mesh configs: ctl.sh (sdwan-ctl's files in /etc/sdwan and /var/lib/sdwan)"
tables:
  "ctl's files":
    columns: [file, holds, a copy gives]
    rows:
      - [keys.json, public keys, nothing to decrypt]
      - [devices.json, hashes of device secrets, no sign-in as an edge]
      - [tokens.json, hashes of tokens, no enrollment]
      - [intent.yaml, the whole design, a map of the network]
simulate:
  - caption: Someone copies ctl's files. Keys, secrets and tokens are all public halves or hashes, so none of them opens a tunnel or a session.
    mark: {"ctl's files": {keys.json: ok, devices.json: ok, tokens.json: ok}}
  - caption: The intent is readable too. It gives away the design, but changes nothing by itself.
    mark: {"ctl's files": {intent.yaml: warn}}
  - caption: In the end, the danger is write access, not reading. Whoever can edit intent.yaml and publish adds a peer to every edge at its next call.
    tables: {"ctl's files": {set: [[intent.yaml, the whole design, "with publish: every edge"]]}}
    mark: {"ctl's files": {intent.yaml: bad}}
```

```quiz
question: "Which of these leaks from ctl is the worst?"
choices:
  - text: "An administrator's login that can edit the intent and publish"
    correct: true
    why: "Publishing changes every edge's tunnels and peers within one round of calls; nothing on the edges stops a correct apply of a hostile intent."
  - text: "A copy of keys.json"
    why: "It holds only public keys, which every peer already has. Nothing in it decrypts a tunnel."
  - text: "A copy of tokens.json"
    why: "It holds only hashes, and a hash can't be sent as a token. Used tokens are worthless anyway."
```

## What goes wrong and how you'd see it

- **One edge on an old version.** Its agent can't reach the controller, or its last apply failed. Compare
  each edge's reported version with the latest; the agent's log says why.
- **A hand-typed change on an edge.** It works until the controller's next apply, or it stays and conflicts
  with the controller's routes. `show running-config` on the edge against `render` for it.
- **An edge that never joins.** Wrong fingerprint, a used or expired token, or no route to the controller. The
  agent's log and `sdwan-ctl log` together say which.
- **A correct apply of a wrong intent.** Every edge is on the latest version and traffic goes where it
  shouldn't: the intent is wrong. Review it like code.

```show
title: The controller's log, read as evidence
text: Step through a new edge's enrollment and a refused second try, line by line.
simplifies: The log trimmed to the lines about br4.
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "wan-overlay-mesh-ztp, sdwan-ctl log on ctl, run on Dec 23"}
simulate:
  - caption: The token was issued, and br4 enrolled from 203.0.113.14, its own broadband address. Compare the address with the site's.
    run:
      cmd: sdwan-ctl log
      out: |
        20:52:04 token issued for br4, valid for one enrollment within an hour
        20:52:04 enrolled br4 from 203.0.113.14
        20:52:05 br4: new public key YWqlqkbRKBzR…
      hl: {"enrolled br4 from 203.0.113.14": info}
  - caption: A second later, br4 reported a key the controller had never seen, made on br4.
    run:
      hl: {"br4: new public key YWqlqkbRKBzR…": ok}
  - caption: In the end a second enrollment with the same token was refused, with the time of the first use and the new attempt's address. Had that address been foreign, this line would be the alarm.
    run:
      cmd: sdwan-ctl log | tail -2
      out: |
        20:52:24 refused enrollment of 'br4' from 203.0.113.14: token already used at 20:52:04
      hl: {"token already used at 20:52:04": warn}
```

```quiz
question: "sdwan-ctl status says published version 3. br2 runs 2 and was last seen 4 minutes ago; every other site runs 3 and called seconds ago. What do you check first?"
choices:
  - text: "br2's agent log and br2's route to the controller: it has stopped calling in"
    correct: true
    why: "An edge that called seconds ago but runs an old version failed to apply; one that hasn't called for minutes can't reach the controller or isn't running its agent."
  - text: "The intent, because version 3 is wrong"
    why: "Every other site applied version 3, and nothing says its content is wrong. The odd one out is br2."
  - text: "Nothing: br2 will catch up at its next call"
    why: "Its next call should have come within five seconds. Four minutes of silence is a fault, not a delay."
```

## Security lens

- **The controller can be a single point of compromise.** Protect it as the most important device on the
  network; RFC 10090 §8 says a compromise of the route reflector "could impact the entire network".
- **ZTP's secret is the moment of greatest risk.** Make it short-lived, one-time, sent apart from the box, and
  watch the log for enrollments from unexpected addresses.
- **Headless must fail safe.** An edge that can't reach the controller keeps what it has: it neither opens
  new tunnels nor tears down working ones.
- **Watch expiry dates.** A certificate or key that only the controller can renew turns a long controller
  outage into a network outage. Alert well before anything expires.

## Summary

- A controller turns the intent into each edge's configuration, distributes keys and routes, and collects state. It is not on the data path.
- The intent is the source of truth. One wrong line reaches every edge, so render before you publish and compare versions afterward.
- Pulling works behind NAT because the edge opens the connection. The price is that a change takes up to one poll interval to arrive.
- Private keys are made on the edge and never leave it, so a copy of the controller's files gives nobody an edge's identity.
- WireGuard replaces its session keys by itself. Replacing a static key needs an overlap of the old and new keys to avoid a gap.
- Each edge chooses among its own tunnels in seconds from its own probes. The controller makes the decisions that need a view of every site.
- A headless edge keeps its tunnels, routes and policy, and only change stops. An edge must never remove configuration because the controller is silent.
- Zero-touch provisioning needs trust in both directions: the edge checks the controller, and the controller checks the edge.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Controller | The software that decides what the tunnels are, without carrying their traffic | Three jobs |
| Intent | What the network should be: sites, transports and topology | Intent, not configuration |
| Render | Compute an edge's configuration from the intent, without sending it | Intent, not configuration |
| Push and pull | The controller connects to the edge, or the edge's agent connects to the controller and asks | Intent, not configuration |
| Session key | A key that encrypts packets, which WireGuard replaces by itself | Keys |
| Static key | The long-term key pair that says who an edge is | Keys |
| Headless | The state of an edge that has lost its controller | Headless: when the controller is gone |
| Hold time | How long BGP waits without a message before it closes a session | Headless: when the controller is gone |
| BFD | A small protocol that detects a failed path from missed hellos and tells BGP | Headless: when the controller is gone |
| Zero-touch provisioning (ZTP) | A new edge configures itself from the network | Zero-touch provisioning |
| Trust anchor | What the edge was shipped with to verify the controller, such as a CA certificate's fingerprint | Zero-touch provisioning |
| Device secret | The labs' lasting proof of an edge's identity, sent with every call | Device identity: what proves an edge is itself |

## Check your understanding

1. The controller is down for an hour. Which of these still work: traffic between existing sites, a new site
   joining, a branch's private WAN failing and voice moving to broadband?

   <details class="deeper"><summary>Answer</summary>

   Traffic between existing sites works, because tunnels and BGP go between the edges. Moving voice works if
   the edges choose paths themselves from their own measurements, and BGP withdraws the routes over the
   failed tunnel once it notices: after the hold time (up to 180 s with FRR's traditional defaults), or sooner
   with BFD. A new site can't join: nobody can tell the others its key.

   </details>

2. Why does an SD-WAN agent pull its configuration rather than wait for the controller to connect?

   <details class="deeper"><summary>Answer</summary>

   An edge behind NAT, like `br3`, can't be reached from outside, but it can open a connection out. Pulling,
   or keeping an open connection for the controller to push over, works through NAT.

   </details>

3. Why should private keys be made on the edge?

   <details class="deeper"><summary>Answer</summary>

   Then the controller never holds an edge's identity. A copy of its database lets nobody pose as an edge,
   because that takes the edge's own private key.

   </details>

4. An attacker on a branch's broadband answers on the controller's address. What stops the new edge from taking
   its configuration?

   <details class="deeper"><summary>Answer</summary>

   The trust anchor the edge was shipped with: in the labs, the fingerprint of the CA certificate. The fake
   server's certificate doesn't match, so the edge sends nothing and applies nothing.

   </details>

5. You run two controllers. What has to be true of them for an edge to notice nothing when one fails?

   <details class="deeper"><summary>Answer</summary>

   The edge keeps a session to both, both give it the same routes, keys and policy (their state is in step),
   and they don't share a failure: not the same region, power or firewall.

   </details>

## Where you'll see this

- `wan-overlay-mesh-controller`: `sdwan-ctl` takes over the hand-built overlay, changes the topology in one line,
  and the edges stay up while it is stopped.
- `wan-overlay-mesh-ztp`: a new branch enrolls with a fingerprint and a one-time token; the token used twice is
  refused.
- `wan-overlay-mesh-mtu`: BFD over the tunnels, and the failover time measured with and without it.
- `wan-overlay-troubleshooting`: problems to find on a controller-built overlay, with the method above.
- `wan-reading-overlay-scale`: the topologies the controller computes.
- `sdwan-reading-design`: two edges at one site, the same redundancy thinking one level down.

## Reference

- MEF 70.2, [*SD-WAN Service Attributes and Service Framework*](https://www.mplify.net/resources/mef-70-2-sd-wan-service-attributes-and-service-framework/) (October 2023): Service Provider Network (edges, controllers and orchestrators), SD-WAN Virtual Connection End Point (where policies are applied)
- [RFC 10090](https://datatracker.ietf.org/doc/rfc10090/): *BGP Usage for SD-WAN Overlay Networks*, §1 (distributed controller/RR instances, their synchronization out of scope), §3.1.4 (ZTP), §4.3 (edges retrieving parameters from the controller, fewer per-peer IKEv2 exchanges), §5.1 (BGP as control plane), §8 (security considerations)
- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html): BGP-4, §4.2 (the smaller hold time is used), §4.4 (KEEPALIVE at a third of the hold time), §10 (suggested hold time 90 s)
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): Bidirectional Forwarding Detection, §1 (BFD's stated goal: low-overhead, short-duration path failure detection over any media) and §6.8.4 (detection time)
- [RFC 4456](https://www.rfc-editor.org/rfc/rfc4456.html): BGP Route Reflection, §7 (redundant RRs in one cluster)
- FRR 10.4: [`bgpd/bgp_vty.h`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgp_vty.h) and [`bgpd/bgpd.h`](https://github.com/FRRouting/frr/blob/stable/10.4/bgpd/bgpd.h) (keepalive 60 s and hold time 180 s in the traditional profile, 3 and 9 in datacenter); [BFD](https://docs.frrouting.org/en/latest/bfd.html) (detect-multiplier 3, intervals 300 ms); [the BGP code for BFD in FRR 10.4.1](https://github.com/FRRouting/frr/blob/frr-10.4.1/bgpd/bgp_bfd.c) (a neighbor with no hold time of its own waits the BFD hold time before BGP closes)
- Linux kernel, [`drivers/net/wireguard/messages.h`](https://github.com/torvalds/linux/blob/master/drivers/net/wireguard/messages.h): `REKEY_AFTER_TIME` 120 s, `REJECT_AFTER_TIME` 180 s (session key rotation)
- Cisco, [*Cisco Catalyst SD-WAN Design Guide*](https://www.cisco.com/c/en/us/td/docs/solutions/CVD/SDWAN/cisco-sdwan-design-guide.html): control connections to two controllers by default, graceful restart of the overlay routing protocol (12 hours), data-plane keys (new every 12 hours, 24-hour lifetime), WAN edge identity (Secure Unique Device Identifier, one-time password)
- [RFC 8572](https://www.rfc-editor.org/rfc/rfc8572.html): Secure Zero Touch Provisioning (SZTP), §1 (business reason), §4.3 (DHCP server untrusted), §4.4 bootstrap server, §5.1 trust anchors, §5.4 validating signed data, §9.2 IDevID certificates; [RFC 8366](https://www.rfc-editor.org/rfc/rfc8366.html): Voucher Artifact for Bootstrapping Protocols
- [RFC 8995](https://www.rfc-editor.org/rfc/rfc8995.html): Bootstrapping Remote Secure Key Infrastructure (BRSKI); header: M. Pritikin, M. Richardson, T. Eckert, M. Behringer, K. Watsen, May 2021 (Zero-touch provisioning; Going deeper: where the zero-touch standards came from)
- RFC 8572 header and §1: K. Watsen (Watsen Networks), I. Farrer (Deutsche Telekom AG), M. Abrahamsson (T-Systems), April 2019, NETCONF working group; "A fundamental business requirement for any network operator is to reduce costs where possible" (Going deeper: where the zero-touch standards came from)
- J. A. Donenfeld, [*WireGuard: Next Generation Kernel Network Tunnel*](https://www.wireguard.com/papers/wireguard.pdf), NDSS 2017, §1: key distribution inspired by OpenSSH, public keys exchanged "through some unspecified mechanism", key distribution "the wrong layer to address that particular problem" (Keys)
- [wg(8)](https://man7.org/linux/man-pages/man8/wg.8.html): `genkey`, `pubkey` (keys made on the edge)
- The lab's `sdwan-ctl` and `sdwan-agent`: render, publish, the five-second pull, "keeping version", enrollment checks, the device secret check (`site()`, 401 unknown device), the controller's 30-day certificate (`ctl.sh`)
- Lab runs on Dec 23 (`wan-overlay-mesh-controller`, `wan-overlay-mesh-ztp`): the render, status and log outputs above
