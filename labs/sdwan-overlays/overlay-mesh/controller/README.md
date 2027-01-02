# A controller builds the overlay from intent

## Introduction

**Where the series stands.** The `wan-overlay-mesh` series builds a Software-Defined Wide Area
Network (SD-WAN) overlay on six sites; its first lab, `wan-overlay-mesh-hub-spoke`, tells the
series' story. In the first three labs you typed every tunnel and routing session by hand, at both
ends.

**The problem a controller solves.** Two copies of every link, typed by people, drift apart: a
mistyped port or a forgotten peer leaves a tunnel half-built, and the typing grows with every site.
A controller keeps one description of what the network should be and writes each device's
configuration from it. The MEF Forum's vendor-neutral SD-WAN standard, MEF 70.2, counts the
controller and the orchestrator as parts of the SD-WAN service itself.

**Where it came from.** The reading `wan-reading-overlay-control` tells the controller's story and
its jobs, and `wan-reading-sd-wan` tells how central software came to run a WAN at scale, with
Google's B4. The tunnels here leave the controller room to work: WireGuard deliberately leaves key
distribution to some other mechanism, as Concepts explains.

**Where this lab fits.** This is the fourth lab of the series, after `wan-overlay-mesh-regional-hubs`.
A small controller, `sdwan-ctl`, takes over the network you built and then reshapes it from one
line. The next lab, `wan-overlay-mesh-ztp`, uses it to enroll a new branch that nobody configures.

## Before you start

- The first three labs of this series: the tunnels and Border Gateway Protocol (BGP) sessions you typed by hand, with their numbering rules. The controller follows the same rules.
- The reading on the controller (Intent, keys, and edges on their own): the controller's jobs, pushing against pulling, and what an edge does without it.
- Certificates in outline: a server proves who it is with a certificate signed by an authority the client already trusts.

## Scenario

Three labs of hand-typed tunnels later, the network has two regions, nine tunnels and nine BGP
sessions, each typed twice, once at each end. Every Software-Defined Wide Area Network
(SD-WAN) product replaces that typing with a controller. The lab's controller is `sdwan-ctl` on `ctl`, a
Python program of about 300 lines, small enough to read in one sitting (`less /usr/local/bin/sdwan-ctl`). In
this lab it takes over the network you built, without changing a packet, and then rebuilds it in another
shape from one changed line.

`ctl` sits on the Internet at `198.51.100.10`, as most products' controllers are hosted. Each edge has
`sdwan-agent` installed, not yet running, and a device secret that `ctl` knows.

## Concepts for this lab

### Intent, rendering, distribution

When engineers type tunnels on each router by hand, every link is configured at both ends and the two
copies can drift apart: a mistyped port, a mismatched key, or a forgotten peer leaves a tunnel half-built. A controller replaces
per-device typing with one shared model and works in three steps:

- It keeps the **intent**: what the network should be, in terms a person decides (these sites, these
  transports, this topology).
- It **renders** the intent into each device's configuration: which tunnels, which addresses, which BGP
  sessions.
- It **distributes** that configuration, with the keys the devices need from each other.

It also collects what each edge reports, which its status command shows. What you gain is
fleet-wide consistency; what you trade away is the safety of isolated mistakes, because a wrong line in
the intent now reaches every edge at once.

The intent here is `/etc/sdwan/intent.yaml` on `ctl`:

```yaml
topology: regional     # hub-spoke | full-mesh | regional (a mesh inside each region, hubs joining regions)
sites:
  hq:
    {index: 0, as: 65100, role: hub, region: a, router_id: 10.0.0.1, lan: 10.0.0.0/24,
     wan: {mpls: 172.16.0.2, inet: 198.51.100.2}}
  br3:
    {index: 3, as: 65103, region: b, router_id: 10.3.0.1, lan: 10.3.0.0/24,
     wan: {inet: nat}}
```

Every rule you used by hand is now code: `wanted_pairs()` picks the pairs of sites for a topology;
`tunnel()` computes the names, addresses and ports from the two indexes; `render()` skips a transport one
side lacks, skips a pair where both ends are behind Network Address Translation (NAT, written `nat` in the intent), and gives the NATed
end a keepalive. Same rules, same results: that is what lets the controller take over without a change.

### Keys stay where they are made

WireGuard keys are made on each edge. An edge sends the controller only its **public** key; the
controller hands every edge the public keys of its peers. A private key never crosses the network, so a
compromised controller can change who talks to whom, but can't decrypt a tunnel it didn't set up.

WireGuard expects someone else to do this job. Jason A. Donenfeld's paper says it takes its key
distribution from OpenSSH: peers exchange their public keys through some mechanism WireGuard doesn't
specify, and it treats key distribution as "the wrong layer" for the tunnel to solve, so any scheme can
sit on top ([Donenfeld, 2017, §1](https://www.wireguard.com/papers/wireguard.pdf)). Here that scheme is
the lab's controller.

### Edges pull, over HTTPS

The agent on each edge calls the controller every 5 seconds over HTTP Secure (HTTPS): it reports its public key, the
version it runs and its tunnels' last handshakes, then fetches its configuration. If the configuration
changed, it applies it; if not, it does nothing. Pulling means the controller never has to reach an edge,
which matters for `br3`: nothing can open a connection to it through `nat3`, but it can call out. The agent
checks the controller's certificate against the lab's own certificate authority (CA), and the controller
checks the edge's device secret.

```mermaid
sequenceDiagram
  participant A as sdwan-agent on br1
  participant C as sdwan-ctl on ctl
  A->>C: POST /v1/report (public key, version, handshakes)
  C-->>A: ok
  A->>C: GET /v1/config
  C-->>A: tunnels, segments, BGP for br1
  Note over A: apply only what changed
```

### How the agent applies a configuration

An agent that tore down every tunnel and restarted BGP on every publish would interrupt traffic on every
edge whenever one branch was added. Instead, the agent applies only differences, and leaves unchanged things alone:

- **Tunnels.** `wg syncconf` changes only the settings that differ, so a tunnel that stays up isn't touched.
  Tunnels no longer wanted are deleted.
- **Routing.** The agent takes the edge's running configuration from FRRouting (FRR), removes every
  `router bgp` block, adds the controller's BGP and hands the result to `frr-reload.py`, which computes the
  differences and applies only those.

So the controller owns BGP and the tunnels, and the edge keeps its own
interfaces and underlay routes, and only the differences are applied.

## Part 1: read the intent, render, publish

```show
title: What sdwan-ctl renders for br1
text: Step through the configuration the controller computes for one edge.
simplifies: The BGP part is shortened to its first neighbor.
scene: {type: terminal, host: "root@ctl", prompt: "#", from: "wan-overlay-mesh-controller, sdwan-ctl on ctl, run on Dec 23"}
simulate:
  - caption: sdwan-ctl render br1 reads the intent and prints what br1 would get, without publishing anything.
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
      hl: {"wgm-br2   default  10.201.1.4/31": info}
  - caption: Four tunnels, the same as you built. br3 is in region B now, so br1 gets no tunnel to it.
    run:
      hl: {"br1: 4 tunnels": ok}
  - caption: Each BGP neighbor is the far end of one tunnel, with the peer's AS from the intent.
    run:
      hl: {"neighbor 10.201.0.2 remote-as 65100": ok}
```

**Predict.** The intent says `regional`. Will `br1`'s rendered tunnels match what it has now (`wg show
interfaces` on `br1`)?

Render two edges and compare them with what they run:

```bash on:ctl
sdwan-ctl render br1
sdwan-ctl render br3
```

**Task 1.** Publish the intent, so that edges asking for their configuration get it:

```bash on:ctl
sdwan-ctl publish
sdwan-ctl status
```

### What happened

`render` gives `br1` exactly its four tunnels and four sessions, and `br3` one tunnel, to `hub2`, with no
endpoint on `hub2`'s side and a 25-second keepalive on its own: the controller follows the same rules you
did. `publish` copies the intent to `/var/lib/sdwan/published.yaml` and gives it a version number. `status`
lists all five sites with the public key the controller has for each, `-` in the **runs** column and
**never** under last call: nothing runs it yet. Publishing is a separate step from editing on purpose: you
can render and read before anything changes in the network.

```quiz
question: "You edit intent.yaml but don't run sdwan-ctl publish. What do the edges get when they call in?"
choices:
  - text: "The last published version, unchanged"
    correct: true
    why: "Edges are served the published copy. Edits wait in intent.yaml until you publish them, so you can check with render first."
  - text: "The edited intent, at their next call"
    why: "sdwan-ctl serves /var/lib/sdwan/published.yaml, which only publish writes."
  - text: "An error, because the files differ"
    why: "Nothing compares them; a difference just means a change waiting to be published."
```

## Part 2: start the agents

```show
title: br1's agent calls in for the first time
text: Step through one round of the agent on br1.
scene:
  type: ladder
  parties: [{agent: sdwan-agent on br1}, {ctl: sdwan-ctl on ctl}]
  from: "wan-overlay-mesh-controller, sdwan-agent and sdwan-ctl, run on Dec 23"
simplifies: The TLS handshake before each request is left out.
simulate:
  - caption: The agent reports its public key and that it runs no version yet.
    send: [{from: agent, to: ctl, label: "POST /v1/report", pdu: {proto: HTTPS POST, Version: "none", Public key: "csRn5PEScfZw…"}}]
  - caption: It fetches its configuration, signed in with br1's device secret.
    send: [{from: agent, to: ctl, label: "GET /v1/config"}, {from: ctl, to: agent, label: "200: version 1, 4 tunnels"}]
  - caption: The four tunnels and the BGP sessions are the ones br1 already has, so wg syncconf and frr-reload change nothing that carries traffic.
    mark: {agent: "applied version 1"}
```

**Task 2.** Start the agent on every edge in service: `hq`, `hub2`, `br1`, `br2` and `br3`.

```bash on:br1
sdwan-agent start
```

Do the same on the four others. Keep a traceroute from `pc1` to `pc3` running in another terminal while
you do it. Then watch the controller:

```bash on:ctl
sdwan-ctl status
```

```text
published version: 1
site   key             runs  last call  tunnels with a handshake in the last 3 minutes
br1    csRn5PEScfZw       1    3 s ago  wgi-br2 wgi-hq wgm-br2 wgm-hq
br2    I1Bpwsa+hrBu       1    5 s ago  wgi-br1 wgi-hq wgm-br1 wgm-hq
br3    4rjA8gl3fyjD       1    3 s ago  wgi-hub2
hq     cVFRMmc4T+Pn       1    3 s ago  wgi-br1 wgi-br2 wgi-hub2 wgm-br1 wgm-br2 wgm-hub2
hub2   qw8Gwx2lnCOF       1    5 s ago  wgi-br3 wgi-hq wgm-hq
```

### What happened

Every edge runs version 1 and called in within the last few seconds, and the handshakes column shows the
tunnels are all alive. The traceroute didn't change. The controller now owns BGP and the tunnels on every
edge, and nothing a learner would notice happened: a takeover is safe exactly when the rendered
configuration equals what runs. If it hadn't, the agents would have changed the network to match, which is
what Part 3 does on purpose.

```quiz
question: "br3 is behind nat3, and ctl can't open a connection to it. How does br3 still get its configuration?"
choices:
  - text: "br3's agent opens the connection to ctl, and the answer comes back through nat3's mapping"
    correct: true
    why: "An outbound HTTPS request works through NAT like any other, which is why the agents pull."
  - text: "ctl sends it through hub2's tunnel"
    why: "ctl isn't part of the overlay and doesn't push anything; every edge calls ctl."
  - text: "nat3 forwards a port to br3 for the controller"
    why: "No port is forwarded in this lab. Pulling makes that unnecessary."
```

## Part 3: one line changes the whole overlay

```show
title: br1 applies the hub-and-spoke version
text: br1's agent log after the change, from a run of this lab.
simplifies: The agent's log trimmed to the lines of this change.
scene: {type: terminal, host: "root@br1", prompt: "#", from: "wan-overlay-mesh-controller, sdwan-agent status on br1, run on Dec 23"}
simulate:
  - caption: Five seconds after the publish, br1's agent fetches version 2, which has two tunnels for it instead of four.
    run:
      cmd: sdwan-agent status
      out: |
        agent: running; applied version: 2
        20:50:41 applying version 1: 4 tunnels
        20:50:56 applying version 2: 2 tunnels
        20:50:56 removed tunnel wgi-br2
        20:50:57 removed tunnel wgm-br2
      hl: {"applying version 2: 2 tunnels": info}
  - caption: It deletes the two tunnels to br2. Their BGP sessions drop, and br1 uses the routes through hq again.
    run:
      hl: {"removed tunnel wgi-br2": warn, "removed tunnel wgm-br2": warn}
```

**Predict.** Changing `regional` to `hub-spoke` removes which tunnels? Name them before you look.

**Task 3.** On `ctl`, change the topology line to `hub-spoke`, render `br1`, and publish:

```bash on:ctl
sed -i 's/^topology: regional /topology: hub-spoke/' /etc/sdwan/intent.yaml
grep ^topology /etc/sdwan/intent.yaml
sdwan-ctl render br1
sdwan-ctl publish
```

Wait ten seconds, then look on `br1` and run the **Traceroute pc1 → pc2** test:

```bash on:br1
sdwan-agent status
wg show interfaces
```

### What happened

The branches lost their direct tunnels: `br1` and `br2` keep two each, to `hq`. The hubs and `br3` kept
theirs: hub and spoke still has the branches on their regional hub and the hubs joined, so `hq`, `hub2` and
`br3` received a configuration identical to the one they run, and their agents changed nothing (in
`status` they run version 2 all the same).

The traceroute shows `hq` in the middle again. What took a whole
lab by hand took one line, and the controller can't forget one end of a tunnel or mistype a port.

Stop the controller for a minute and see what the edges do:

```bash on:ctl
pkill -f "sdwan-ctl serve"
```

`pc1` still reaches `pc2` and `pc3`. `sdwan-agent status` on `br1` logs `controller unreachable
([Errno 111] Connection refused): keeping version 2` every 5 seconds: the edge keeps what it last applied.
Start it again with `setsid sdwan-ctl serve >/dev/null 2>&1 &`.

```quiz
question: "The controller was down for an hour. What could the network not do during that hour?"
choices:
  - text: "Change: no new site, no topology change, no new key could reach the edges"
    correct: true
    why: "The edges keep forwarding with what they have; only changes need the controller."
  - text: "Forward traffic between branches"
    why: "Tunnels and BGP run on the edges by themselves, so traffic kept flowing, as the pings showed."
  - text: "Fail over to the other transport"
    why: "Failover is BGP between edges, over the tunnels they already have; it needs no controller."
```

## Summary

- You handed a network typed by hand to a controller without changing a packet, because the rendered configuration equaled what already ran.
- The intent says what the network should be. Rendering turns it into tunnels, addresses and BGP sessions for one edge.
- Publishing is a separate step from editing, so you can render and read a change before any edge gets it.
- Each edge's agent calls the controller every 5 seconds, reports, and fetches its configuration. That works behind NAT, because the edge opens the connection.
- The agent applies only the differences, so tunnels that stay wanted aren't touched.
- One changed line turned the regional design into hub and spoke, and the branches deleted their direct tunnels by themselves.
- With the controller stopped, traffic carried on and each edge kept its last version. Only change stopped.
- An edge's private key never leaves it, so the controller holds public keys only.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Intent | The file that says what the network should be: sites, transports and topology | Intent, rendering, distribution |
| Render | Turn the intent into one device's configuration | Intent, rendering, distribution |
| Publish | Make the edited intent the numbered version that edges are served | Part 1: read the intent, render, publish |
| Agent | The program on each edge that reports to the controller and applies its configuration | Edges pull, over HTTPS |
| Pull | The edge opens the connection and asks for its configuration | Edges pull, over HTTPS |
| Device secret | What an edge shows on each call so the controller knows which edge it is | Edges pull, over HTTPS |
| Difference-based apply | Changing only what differs from what runs now | How the agent applies a configuration |
| Takeover | The controller starting to own the tunnels and BGP of a network that already runs | Part 2: start the agents |

## Verify

```console
labctl check wan-overlay-mesh-controller
```

## Security lens

- The controller decides who talks to whom. Whoever controls `ctl`, or can edit `intent.yaml`, can add a peer
  to every edge. Protect it like a domain controller, and keep the intent in Git with review
  (`auto-gitops`), so every change has an author.
- `sdwan-ctl log` records what was published, enrolled and refused. Send it to central logging; a publish
  nobody remembers making is an incident.
- The agents trust only the lab's CA (`/etc/sdwan/root.pem`). An agent that skipped that check would take
  configuration from anyone who could answer on `ctl`'s address.
- Device secrets here are test values in the lab's files. In service they are made at enrollment, as the next
  lab shows, and can be revoked one edge at a time.

## Further consideration

1. The agent applies a new version within 5 seconds, on every edge at once. How would you roll out a risky
   change to a few edges first, and what would the controller need for that?
2. The controller owns BGP; the edge owns its interfaces. Where would you draw that line for a change like
   a new broadband provider at one branch?

## Reference

- MEF 70.2, [SD-WAN Service Attributes and Service Framework](https://mef.net/resources/mef-70-2-sd-wan-service-attributes-and-service-framework): the SD-WAN controller and orchestrator as parts of the service (Introduction)
- J. A. Donenfeld, [*WireGuard: Next Generation Kernel Network Tunnel*](https://www.wireguard.com/papers/wireguard.pdf), NDSS 2017, §1: key distribution inspired by OpenSSH, public keys exchanged "through some unspecified mechanism", "the wrong layer to address that particular problem" (Concepts)
- [wg(8)](https://man7.org/linux/man-pages/man8/wg.8.html): `wg syncconf` reads back the existing configuration and changes only what differs, avoiding disruption of current peer sessions (Concepts)
- [FRR: frr-reload.py](https://docs.frrouting.org/en/latest/frr-reload.html): calculating the delta between the running configuration and the intended one, then applying it (Concepts)
- [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html): HTTP methods and status codes the agent and controller use (Part 2)
- The lab's `sdwan-ctl` and `sdwan-agent` (in `/usr/local/bin` on `ctl` and on the edges): every rule this workbook describes, in code
- Lab runs on Dec 23: the `render`, `status` and agent log outputs above
