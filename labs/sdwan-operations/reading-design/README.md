# Designing an SD-WAN: migration, sizing, two edges, regions, clouds

## Introduction

**The problem.** The labs so far built a Software-Defined Wide Area Network (SD-WAN) on an empty field: new edges, new
tunnels, nothing to move. A real company starts with a network that works and that people depend on,
usually a carrier's Multiprotocol Label Switching (MPLS) Virtual Private Network (VPN). This lesson is
about the decisions that come before the first edge ships and the work that follows the last one: how to
move in steps and cut each site over with a way back, how big each line must be and how to check it with
measurements, what a site with two edges looks like, what changes with several regions and with sites in a
cloud, how an SD-WAN's choice per flow compares with the Border Gateway Protocol (BGP) traffic engineering
you may already run at the Internet edge, and what to watch once it all runs.

Numbers in this lesson are from a standard, from a recorded run of one of the labs (named where it is used),
or from a worked example whose assumptions are stated.

**Where it came from.** The reading `sdwan-reading-mef` tells where the MEF standard behind this module's
words came from, and `wan-reading-sd-wan` where SD-WAN itself did. The network a design starts from is
older: the carrier VPN, first described as BGP/MPLS VPNs in Request for Comments (RFC) 2547 (March 1999) and standardized as
RFC 4364 in February 2006, whose story `wan-reading-overlay-scale` tells, as it does for RFC 10090, the
Internet Engineering Task Force (IETF) account of BGP in SD-WAN overlays this lesson leans on. The stories
of WireGuard and of Bidirectional Forwarding Detection (BFD) are in `wan-reading-sd-wan`.

**Where it's used today.** MEF 70.2 calls the hybrid WAN, a carrier VPN plus Internet access at each site,
perhaps one of the most popular cases (Appendix B.1); the first part starts there.

**Where this lesson fits.** This is the second lesson of Designing and running an SD-WAN, the SD-WAN
area's last module, after `sdwan-reading-mef`. The next reading, `sdwan-reading-buying`, turns the
choices here into questions for an offer. The lab `sdwan-network` then builds one design end to end,
`sdwan-dual-edge` builds the site with two edges, and `sdwan-troubleshooting` has you find faults in it.

## Before you start

- `sdwan-reading-mef`: MEF 70.2's words, which this lesson uses throughout. Underlay Connectivity Service
  (UCS) is a transport, User Network Interface (UNI) is where the provider's part starts, and a policy says
  how an application flow may be forwarded.
- The earlier labs on SD-WAN overlays: tunnels between edges, hubs and regions, BGP over the tunnels, and a
  controller that builds them from one intent file.
- From the routing labs: two routers sharing one gateway address, and tagging routes where two routing
  domains meet. The sections that lean on these name the lab to go back to.

## Where most designs start: a hybrid WAN

MEF 70.2's first use case is the **hybrid WAN**: an Internet Protocol (IP) VPN over MPLS plus Internet access at each site,
three underlay services in all in its two-site example, since each Internet access counts as its own. The
standard calls it perhaps one of the most popular cases, because so many companies already have both
(Appendix B.1).

Request for Comments (RFC) 10090 (*BGP Usage for Software-Defined WAN (SD-WAN) Overlay Networks*, November
2026) describes the same network from the routing side as a **differential encrypted** SD-WAN: traffic over
the private VPN is sent without Internet Protocol Security (IPsec), traffic over the Internet is encrypted.
It gives the reason as current practice: encryption costs processing, and the private network is trusted
(§3.3). Its policies are the three you would expect:

- some flows only over the private VPN
- some over either underlay, encrypted on the Internet
- some straight out to the Internet, such as those to a Software as a Service (SaaS) app

The RFC is Informational: a description of how BGP can be used, not a protocol every product must follow.

"Trusted" deserves a closer look, because it is the whole basis of the differential design. The carrier VPN
most companies run is a BGP/MPLS IP VPN, standardized as RFC 4364. Its authors promised isolation, not
secrecy. Without misconfiguration, systems in one VPN can't reach systems in another, the same level of
security as a Frame Relay backbone. But the architecture does not encrypt data or detect tampering, and
cryptography has to be added if that is needed ([RFC 4364
§1.6](https://www.rfc-editor.org/rfc/rfc4364.html#section-1.6)).

Sending sensitive traffic such as payroll in the clear over it is a decision to trust the carrier's
operations, not a property of MPLS. (That framing is this lesson's own illustration; RFC 4364 states only
the isolation level and the lack of encryption.)

```show
title: Three policies on a hybrid WAN
text: Step through one branch's flows under RFC 10090's three kinds of policy, then pull the private line.
simplifies: "RFC 10090's differential design; the flow names are examples. PYITE's labs encrypt every tunnel, the private WAN's too (WireGuard on all of them)."
stage:
  nodes:
    pc1: {at: [100, 250], kind: host, label: pc1 (branch LAN)}
    br1: {at: [360, 250], label: br1 (edge)}
    mpls: {at: [640, 110], label: private VPN}
    inet: {at: [640, 390], label: Internet}
    hq: {at: [880, 110], label: hq (data center)}
    saas: {at: [880, 390], kind: server, label: SaaS app}
  links:
    - {pc1-br1: LAN}
    - {br1-mpls: underlay}
    - {br1-inet: underlay}
    - {mpls-hq: underlay}
    - {inet-hq: underlay}
    - {inet-saas: Internet}
simulate:
  - caption: "Private only: a payroll flow may use only the private VPN. It crosses it without IPsec, because the design trusts the carrier's network."
    send:
      - {path: [pc1, br1, mpls, hq], label: "payroll, plain", color: "#1971c2"}
  - caption: "Either: a staff video call may use both. On the Internet it goes inside an encrypted tunnel to hq."
    send:
      - {path: [pc1, br1, inet, hq], label: "video, encrypted", color: "#2b8a3e"}
  - caption: "Straight out: the SaaS app leaves the branch over its broadband line, with no tunnel and no detour through hq."
    send:
      - {path: [pc1, br1, inet, saas], label: "SaaS, direct", color: "#e8590c"}
  - caption: "The private line fails. Payroll has no path its policy allows and stops; the call and the SaaS app go on over the Internet. That is the policy working, not failing."
    send:
      - {from: br1, to: mpls, label: "payroll", drop: "line down"}
      - {path: [pc1, br1, inet, hq], label: "video, encrypted", color: "#2b8a3e"}
```

That is where a migration lands first, whatever comes later. The MPLS VPN doesn't disappear on day one. It
becomes one underlay among several.

```quiz
question: "On a differential encrypted hybrid WAN, a branch's private line fails. Which flows keep working?"
choices:
  - text: "The flows allowed on either underlay and the ones that go straight out; private-only flows stop"
    correct: true
    why: "Each flow keeps to its policy. Private-only flows have no allowed path left; the others have the Internet."
  - text: "All of them, because the edge moves every flow to the Internet when a line fails"
    why: "The edge only moves a flow to a path its policy allows. Moving a private-only flow would break the rule someone wrote for it."
  - text: "None of them until the private line is back, because the Internet tunnels are only a backup"
    why: "In this design the Internet carries traffic all the time: the either-way flows and the direct ones already use it."
```

## A migration in steps

A good migration has two properties: every step can be undone, and at every step you know where each site's
traffic goes. One plan that has both, in five steps:

```mermaid
flowchart LR
  s0["0. Inventory<br/>sites, LANs, apps,<br/>today's traffic"] --> s1["1. Hubs first<br/>edges at head office<br/>and data centers"]
  s1 --> s2["2. Branches one by one<br/>edge in front of the LAN,<br/>MPLS kept as an underlay"]
  s2 --> s3["3. Add broadband<br/>critical flows still<br/>private-only"]
  s3 --> s4["4. Open policies<br/>class by class, after<br/>measuring"]
  s4 --> s5["5. Decide MPLS<br/>per site: keep,<br/>shrink, drop"]
```

**0. Inventory.** For each site: its local area network (LAN) prefixes, its lines, and what really crosses the WAN in its busiest
hour, from flow records (a summary of each conversation; Day 2 below returns to them) or interface counters,
not from memory. For each application: which sites use it,
and what it needs (`wan-reading-sd-wan` named delay, jitter and loss). This is the input to every later
step, and to the sizing below.

**1. Hubs first.** Put edges at head office and the data centers. They join the overlay and stay on the
carrier VPN, so they are the meeting point of the old network and the new one. Nothing at the branches
has changed yet.

**2. Branches one by one.** Each migrated branch gets an edge between its LAN and its lines. The carrier
VPN becomes that edge's private underlay: the edge's tunnels run over it. Unmigrated branches are still
plain carrier-VPN sites; a migrated branch reaches them through a hub, which has both.

**3. Add broadband.** Each migrated site gets a second underlay. At first, policies keep the critical flows
`Private-only` (MEF's `PUBLIC-PRIVATE` criterion) and let only best-effort traffic use the Internet. This
step proves tunnels, probes and failover on real lines without betting the calls on them.

**4. Open the policies, class by class.** With measurements of both underlays in hand, move one class at a
time to `Either`, voice last. Each change is one policy line, and undoing it is one line.

**5. Decide MPLS per site.** Some sites keep it, some shrink it, some drop it for a second Internet line:
MEF's **dual Internet WAN** case (Appendix B.2). That decision comes last because only then do you have
months of measurements to base it on.

### The tricky moment: two worlds at once

During step 2, a migrated branch and an unmigrated one both still sit on the carrier VPN. Traffic between
them can take two routes: through the overlay to a hub and out onto the carrier VPN, or directly over the
carrier VPN, if the migrated branch still announces its LAN to the carrier. Both work; mixing them by
accident doesn't.

```show
title: A migrated branch and an unmigrated one, during step 2
text: Step through how traffic between br1 (migrated) and br2 (not yet) can flow, and where the loop risk is.
simplifies: Only the private WAN is drawn. "carrier VPN" stands for the MPLS VPN as a whole; br2's router is its customer edge.
stage:
  nodes:
    br1: {at: [130, 120], label: br1 (SD-WAN edge)}
    hq: {at: [500, 380], label: "hq (hub, both worlds)"}
    mpls: {at: [500, 120], label: carrier VPN}
    br2: {at: [870, 120], label: br2 (not migrated)}
  links:
    - {br1-mpls: underlay}
    - {mpls-br2: VPN}
    - {hq-mpls: VPN + tunnel}
    - {br1-hq: tunnel}
simulate:
  - caption: "Choice one: br1 announces only its tunnel address to the carrier. Its LAN is reachable through the overlay alone, so traffic to br2 goes through the tunnel to hq, and hq sends it onto the carrier VPN."
    send:
      - {path: [br1, hq, mpls, br2], label: "br1 LAN → br2", color: "#1971c2"}
  - caption: "Choice two: br1 also announces its LAN to the carrier, so br2 reaches br1 directly. Shorter, but br1's LAN is now known two ways."
    send:
      - {path: [br2, mpls, br1], label: "br2 → br1 LAN", color: "#2b8a3e"}
  - caption: "The risk: if hq learns br1's LAN from the overlay and also hands overlay routes to the carrier, while the carrier hands them back, routes go in a circle. Tag routes where they cross between the two worlds and refuse your own tags back."
    send:
      - {path: [hq, mpls, hq], label: "route loop", color: "#e8590c", drop: "tag check"}
  - caption: "Either choice works if it is chosen on purpose, written down per site, and checked with traceroute after each branch moves."
    send:
      - {path: [br1, hq, mpls, br2], label: "checked path", color: "#2b8a3e"}
```

The mechanism for the card's third step, the loop risk, is the one `routing-redistribution` built: a tag set where routes cross
from one routing domain into another, and a route map that refuses routes carrying your own tag. In MEF
terms, the unmigrated sites are part of the subscriber's network behind head office's UNI; the hub learns
them over that UNI's routing protocol (BGP or Open Shortest Path First (OSPF), MEF 70.2 §11.6).

```quiz
question: "During a migration, why should a hub that sits on both the carrier VPN and the overlay tag routes that cross between them?"
choices:
  - text: "So routes it passed into one side can be refused when they come back from the other, preventing a loop"
    correct: true
    why: "A tag set at the crossing point and a filter on that tag stop routes circling between the two routing domains, as routing-redistribution showed."
  - text: "So the carrier can bill overlay traffic separately"
    why: "Tags are a routing policy tool; billing is set per underlay service."
  - text: "So unmigrated branches can encrypt their traffic"
    why: "Unmigrated branches have no SD-WAN edge; tagging routes doesn't add encryption."
```

### Cutting over one site: a runbook

Step 2 is the same piece of work repeated at every branch, so write it once as a **runbook**: written steps
that anyone on the team can follow the same way (`rb-primer`). Each site's move is then a **change** in
the sense of `chg-reading-window`: planned, checked before, checked after, with a way back agreed before
anyone touches a cable. The table is one such runbook, with `br1` of the labs as the example site.

| Phase | What you do | Go on only if |
|---|---|---|
| Pre-check, days before | Stage the edge on its broadband line so it joins the overlay (`wan-overlay-mesh-ztp`) while the LAN still uses the old router | The controller lists the edge with recent tunnel handshakes, and the hub has its BGP sessions |
| Baseline, window start | Record what "normal" is: a traceroute from the LAN to the hub and to an unmigrated branch, the carrier's routes for the LAN, a test call | The snapshot is saved where the whole team can read it |
| Cutover | Move the LAN's gateway to the edge and the carrier line to the edge's private port; withdraw or keep the LAN's announcement to the carrier, as the site's written choice says | Hosts on the LAN reach the hub through the edge |
| Verify | Repeat the baseline's traceroutes and call; check that the hub learns the LAN once, over the overlay, and that no route with your own tag comes back | Every path is the one the plan says, and the call passes its test |
| Rollback | If the trigger fires: the old router back as gateway, the LAN announced to the carrier again, the site taken out of the controller's intent file | The network matches the baseline snapshot again |

The **rollback trigger** is written into the change before the window, as `chg-reading-window` teaches:
a metric, a threshold and a duration, such as "the test call fails, or any application on the site's list
doesn't answer, for longer than the agreed time". The baseline is taken at the start of the window, not the
day before, because it is what "back to normal" means later, and because a fault that was already there
should stop the change before it starts (`chg-window-precheck`), not be blamed on it afterwards.

```show
title: One site's cutover, phase by phase
text: Step through br1's runbook and what each phase must show before the next one starts.
simplifies: "The runbook from the text, shortened to fit; the site names are those of sdwan-network. No values from a run here."
scene: {type: table, from: "this lesson's cutover runbook; names from sdwan-network"}
tables:
  "br1 cutover":
    columns: [phase, what you do, go on only if]
    rows:
      - [pre-check, "edge on overlay, no LAN", hq sees its tunnels]
      - [baseline, "traceroutes, routes, call", snapshot saved]
      - [cutover, LAN gateway moves to br1, pc1 reaches hq via br1]
      - [verify, the baseline checks again, paths match the plan]
      - [rollback, old router back, matches the baseline]
simulate:
  - caption: "Days before, br1 joins the overlay on its broadband line while pc1 still uses the old router. Nothing users feel has changed."
    mark: {"br1 cutover": {pre-check: ok}}
  - caption: "At the start of the window, the baseline records how the site reaches hq and an unmigrated branch today. If something is already broken, the change stops here."
    mark: {"br1 cutover": {baseline: info}}
  - caption: "The cutover itself is short: br1 becomes the LAN's gateway and takes over the carrier line."
    mark: {"br1 cutover": {cutover: warn}}
  - caption: "Verify repeats the baseline. A path the plan didn't choose, such as a direct carrier route the site meant to withdraw, is a finding, not a detail."
    mark: {"br1 cutover": {verify: warn}}
  - caption: "If the trigger fires, the rollback puts the old router back and ends when the network matches the baseline. If it doesn't, br1 is migrated and the next site's runbook is the same table."
    mark: {"br1 cutover": {rollback: ok}}
```

```quiz
question: "Why does the runbook take its baseline at the start of the window rather than the day before?"
choices:
  - text: "It is what the rollback must return to, and it catches a fault that is already there before the change can be blamed for it"
    correct: true
    why: "A snapshot from just before the work describes the network the change starts from. A fault found then stops the change; one found later looks like the change's doing."
  - text: "Because the controller deletes yesterday's state when the window opens"
    why: "Nothing deletes it; a day-old snapshot is simply a different network from the one you are about to change."
  - text: "Because traceroute only works during a change window"
    why: "Traceroute works at any time. The timing matters for what the snapshot means, not for whether the tool runs."
```

## Sizing a transport

How fast must each line be? The honest answer starts from your own measurements, not from a rule of thumb.
The method, then a worked example:

1. **Measure the busiest hour** per site and direction, from step 0.
2. **Add what tunnels add.** Every packet gets an outer header. For WireGuard over IPv4 that is 60 bytes:
   outer IPv4 20, User Datagram Protocol (UDP) 8, WireGuard data header 16, authentication tag 16 (the
   WireGuard protocol page; `wan-reading-sd-wan` drew it). WireGuard also pads the inner packet to a multiple
   of 16 bytes before it encrypts it (the WireGuard whitepaper, §5.4.6).
3. **Decide what must survive the loss of one line.** If the private line fails, which flows must still
   fit on broadband? Those flows set the minimum for each line on its own, not the sum of both.
4. **Check what the line really delivers**, then shape the edge to that rate so the queue builds where you
   control it (`qos-policing-shaping`).

### Worked example (assumptions stated, not a measurement)

G.711 is a voice codec that sends 64 kbit/s of audio, and the Real-time Transport Protocol (RTP) carries it
inside UDP. Assume a branch whose busiest hour shows **12 simultaneous G.711 calls** and **20 Mbit/s of other traffic**
toward the branch, mostly full-size packets. Assume both underlays are IPv4 and the tunnels are WireGuard.

| Item | Arithmetic | Result |
|---|---|---|
| One G.711 call, at layer 3 | 64 kbit/s codec, 20 ms packets: 160 bytes of voice + 40 bytes of IPv4, UDP, RTP = 200 bytes × 50 per second | 80 kbit/s per direction |
| The same call inside WireGuard | (208 + 60) bytes × 50 × 8 bits: 200 padded to 208, plus 60 | about 107 kbit/s per direction |
| 12 calls | 12 × 107.2 kbit/s | about 1.29 Mbit/s per direction |
| Other traffic, full-size packets | a 1500-byte outer packet carries 1440 bytes inside: 20 Mbit/s × 1500 / 1440 | about 20.8 Mbit/s |
| Both, on one line after the other fails | 1.29 + 20.8 | about 22 Mbit/s toward the branch |

The codec figures are from `voip-reading-voice-over-ip-basics`; the overhead is the WireGuard data
message layout. Two things the table doesn't tell you. First, this is an average over the busy hour; bursts
are larger, and that is what the queue in step 4 absorbs. Second, overhead hurts small packets most: 68
bytes (8 of padding, 60 of headers) on a 200-byte voice packet is 34 %, on a 1440-byte data packet (already a
multiple of 16) about 4 %. A site with many calls
needs more headroom than its byte counters suggest.

Why would a tunnel spend bytes on padding at all? WireGuard's whitepaper gives the reason: the inner packet
is zero-padded before encryption to complicate traffic analysis, so packet sizes say less about what is
inside, with the limit that padding should never push the packet past the path's maximum transmission unit
([WireGuard whitepaper §5.4.6](https://www.wireguard.com/papers/wireguard.pdf)). The trade is a few bytes
per packet for a little less leaked to anyone watching the underlay.

The header itself is lean. It stores no length field, because the authentication tag already proves the
message and the inner IP packet carries its own length.

```show
title: The worked example, line by line
text: Step through the sizing table from one call to the line that must carry everything.
simplifies: "The worked example's stated assumptions, not a measurement: 12 G.711 calls and 20 Mbit/s of full-size packets toward the branch, WireGuard over IPv4."
scene: {type: table, from: "this lesson's worked example; WireGuard protocol page and whitepaper §5.4.6"}
tables:
  sizing:
    columns: [item, bytes per packet, rate]
    rows:
      - [one call, 200, 80 kbit/s]
      - [one call in WireGuard, 268 (208 + 60), 107.2 kbit/s]
      - [12 calls in WireGuard, 268, 1.29 Mbit/s]
      - [other traffic, 1500 outer, 20.8 Mbit/s]
      - [one line alone, mixed, about 22 Mbit/s]
simulate:
  - caption: "One call at layer 3: 160 bytes of voice and 40 of headers, 50 times a second, is 80 kbit/s each way."
    mark: {sizing: {one call: info}}
  - caption: "Inside WireGuard the 200 bytes are padded to 208 and get 60 bytes of outer headers: 268 bytes, about 107 kbit/s. A third more than the call itself."
    mark: {sizing: {one call: null, one call in WireGuard: warn}}
  - caption: "Twelve of them at once in the busy hour: about 1.29 Mbit/s each way."
    mark: {sizing: {one call in WireGuard: null, 12 calls in WireGuard: info}}
  - caption: "Full-size packets lose much less: 1440 bytes inside a 1500-byte packet, so 20 Mbit/s inside needs about 20.8 Mbit/s on the line."
    mark: {sizing: {12 calls in WireGuard: null, other traffic: info}}
  - caption: "If the other line fails, this one must carry both: about 22 Mbit/s toward the branch, an average before any burst. That is the smallest each line may be on its own."
    mark: {sizing: {other traffic: null, one line alone: ok}}
```

MEF 70.2 gives the result a place in the contract: a **rate limiter** ⟨commit, limit⟩ per flow or shared by
several flows (§7.15), and **business importance** labels that tell the provider what to drop first when
there isn't enough (§9.11). A commit for voice is the 1.29 Mbit/s above, written down.

```quiz
question: "A site has 30 G.711 calls and 50 Mbit/s of full-size traffic in its busy hour, WireGuard over IPv4, and a 50 Mbit/s broadband line as the backup. Does everything fit on broadband if the private line fails?"
choices:
  - text: "No: about 3.2 Mbit/s of calls plus about 52.1 Mbit/s of data is about 55 Mbit/s, more than the line"
    correct: true
    why: "30 × 107.2 kbit/s is about 3.2 Mbit/s; 50 × 1500 / 1440 is about 52.1 Mbit/s. The design must make the line bigger, or decide which class waits when only broadband is left."
  - text: "Yes: 30 × 80 kbit/s is 2.4 Mbit/s, and 2.4 + 50 is just over 50, close enough"
    why: "That forgets the tunnel. Inside WireGuard each call needs about 107 kbit/s, and the data needs about 4 % more as well."
  - text: "Yes, because each line only has to carry half of the busy hour"
    why: "Half is right only while both lines work. The flows that must survive a failure set each line's size on its own."
```

### Capacity planning from measurements

The worked example starts from assumptions. Once edges run, replace each assumption with a measurement and
repeat the arithmetic. Three habits make the numbers trustworthy.

**Read rates from two readings.** Interface and rule counters only ever grow. A rate is the difference
between two readings divided by the time between them, so collect them at a fixed interval and keep them
long enough to find each site's busy hour, per direction, month after month. A rising busy hour is the
early warning: upgrade before the "one line alone" figure reaches the smaller line's shaped rate.

**Count per class, not only per interface.** An interface counter says how full a line is, not what is
filling it. The edge's own policy counters split it by class, as `br1`'s voice counters do in
`sdwan-network`, and flow records, exported from the edge (`flow-primer`, `flow-edge-export`), split it
by application and site. Counting a tunnel's interface against the underlay port it runs over measures
the overhead directly instead of assuming it.

**Measure a failure on purpose.** The figure that matters most is what one line carries when the other is
gone. In a change window, take one line out the way `sdwan-network` Part 5 does with the private line, and
read the survivor's counters and probes while it carries everything. If delay and jitter on that line climb
before any loss shows, a queue is building: the line is at its limit.

```show
title: Reading br1's voice counters
text: Step through the policy counters of br1 in sdwan-network, and what they say about the planning numbers.
simplifies: "Trimmed to the two voice counters; the rest of the table is left out."
scene: {type: terminal, host: "br1", prompt: "$", from: "sdwan-network, nft list table inet sdwan_policy, run on Dec 24"}
simulate:
  - caption: "br1 counts voice packets by the transport they leave on. These are totals since the counters were loaded, not rates."
    run:
      cmd: nft list table inet sdwan_policy
      out: |
        counter voice_mpls {
            comment "voice packets sent over mpls"
            packets 2439 bytes 487800
        }

        counter voice_inet {
            comment "voice packets sent over inet"
            packets 30 bytes 6000
        }
      hl: {"packets 2439 bytes 487800": info}
  - caption: "487800 bytes in 2439 packets is 200 bytes a packet: exactly the layer-3 size the worked example assumed for one G.711 call."
    run:
      hl: {"bytes 487800": ok}
  - caption: "The 30 packets on broadband are also 200 bytes each. The lab's README explains them: the first second of the call, before the agent loaded the classes."
    run:
      hl: {"packets 30 bytes 6000": warn}
  - caption: "So the planning number is now measured, not assumed: at 50 packets a second this call is 80 kbit/s before the tunnel. Read the counters again a minute later and the difference gives the rate."
    run:
      hl: {"packets 2439": ok}
```

```quiz
question: "br1's voice_mpls counter reads 2439 packets and 487800 bytes. What can you conclude from this one reading?"
choices:
  - text: "Each voice packet is 200 bytes at layer 3, as the sizing assumed; for a rate you need a second reading"
    correct: true
    why: "Bytes divided by packets gives the packet size. The counter is a total since it was loaded, so a rate is the difference between two readings over the time between them."
  - text: "Voice uses 487.8 kbit/s on the private line"
    why: "The counter is a total of bytes, not bytes per second. Without the time between two readings there is no rate."
  - text: "The tunnel adds nothing, since the packets are the same size as the call"
    why: "The counter sees the packet before it enters the tunnel. The 60 bytes of headers and the padding are added after; the underlay port's counter would show them."
```

## Two edges at one site

A site whose only edge fails is cut off, however many lines it has. Important sites get two edges. That
raises three questions: how the LAN finds the working one, how each edge reaches the lines, and what happens
to connections that were open.

### The LAN side: VRRP and tracking

Hosts on the LAN have one default gateway address. With two edges, that address is shared with the Virtual
Router Redundancy Protocol (VRRP, RFC 9568): one edge answers for it, the other takes over if the first
goes quiet. `routing-vrrp` built exactly this, and it showed the trap: a router whose **uplink** is down
still says hello on the LAN, so VRRP keeps it as the active one. The fix there was tracking, lowering the
router's priority when its uplink fails. For an edge, "uplink" means its tunnels: track whether it has a
working path to the hubs, not only whether a cable is plugged in.

The problem VRRP solves is a general one. Hosts usually reach the rest of the network through one statically
configured default gateway, which is simple and a single point of failure. Running a routing protocol on
every host is rarely practical, and IPv6 Neighbor Discovery with its default settings can take a host more
than 10 seconds to notice that its router is gone. A VRRP backup takes over in about three seconds with
default parameters ([RFC 9568 §1.3](https://www.rfc-editor.org/rfc/rfc9568.html#section-1.3) and
[§1.4](https://www.rfc-editor.org/rfc/rfc9568.html#section-1.4)). This module's lab on two edges tells where
the protocol came from.

```show
title: Two edges, one gateway address
text: Step through a site with two edges sharing a gateway with VRRP, and what tracking changes.
simplifies: One host, one transport per edge; VRRP advertisements are shown as single messages.
stage:
  nodes:
    pc: {at: [110, 250], label: pc1}
    e1: {at: [450, 110], label: edge A (active)}
    e2: {at: [450, 390], label: edge B (backup)}
    mpls: {at: [860, 110], label: private WAN}
    inet: {at: [860, 390], label: broadband}
  links:
    - {pc-e1: LAN}
    - {pc-e2: LAN}
    - {e1-mpls: underlay}
    - {e2-inet: underlay}
    - {e1-e2: cross-link}
simulate:
  - caption: "Edge A holds the gateway address and sends VRRP advertisements. pc1's traffic goes to A and into its tunnels over the private WAN."
    send:
      - {path: [pc, e1, mpls], label: "pc1 → hq", color: "#2b8a3e"}
  - caption: "A's private line fails. Without tracking, A is still alive on the LAN, keeps the address, and has nowhere to send. With tracking, A lowers its priority and B takes the address."
    send:
      - {from: e1, to: mpls, label: "tunnels", drop: "line down"}
  - caption: "B is now the gateway. pc1 notices nothing except a short pause; its traffic leaves over broadband."
    send:
      - {path: [pc, e2, inet], label: "pc1 → hq", color: "#2b8a3e"}
  - caption: "The cross-link lets A use B's broadband and B use A's private line, so losing one edge doesn't also lose a transport."
    send:
      - {path: [e1, e2, inet], label: "A via B", color: "#1971c2"}
```

<details class="deeper"><summary>Going deeper: how long the backup waits before it takes over</summary>

RFC 9568 §6.1 defines the timers. The active router sends an advertisement every
`Advertisement_Interval`, 100 centiseconds (1 second) by default. A backup declares the active router
down after `Active_Down_Interval = 3 × Active_Adver_Interval + Skew_Time`, where
`Skew_Time = ((256 − Priority) × Active_Adver_Interval) / 256`. The skew makes the backup with the
highest priority speak first when there are several.

For a backup with the default priority 100 and a 1-second interval, the skew is 156/256 of a second, about
0.61 s, so the backup waits about 3.61 s after the last advertisement it heard. That is the pause when an
edge **dies**.

When an edge only **loses its tunnels**, it goes on advertising, and tracking lowers its priority below the
backup's. With preemption on (`Preempt_Mode`, true by default), the backup discards advertisements with a
lower priority than its own, so its timer is no longer reset and it takes over when the same down interval
runs out ([RFC 9568 §6.4.2](https://www.rfc-editor.org/rfc/rfc9568.html#section-6.4.2)). The wait is about
the same in both cases.

The overlay's own failure detection comes on top: the edge must first notice its tunnels are gone, which in
`sdwan-network` took BGP's 9-second hold time.

</details>

A site router on the LAN side can replace VRRP with a routing protocol to both edges. MEF 70.2 allows
static routes, BGP or OSPF at a UNI and lets distances choose between UNIs (§11.6); that suits sites that
already have a router behind the edges.

### The WAN side and the state

If each edge owns one line, losing an edge loses a line too. A link between the two edges, as in the card,
lets either one use both lines. Products name this differently; the idea is the same.

Then the state. An edge that does network address translation (NAT) or stateful filtering keeps a table of
open connections. When the other edge takes over, it has none of them, and existing connections break unless
the two edges copy their state, which on Linux `conntrackd` from conntrack-tools does.

The same problem shows up without a failure if replies come back through the other edge:
`firewall-inspection-asymmetry` showed what a stateful firewall does with half a conversation. Two edges
with VRRP on the LAN keep the path symmetric only if both directions agree on which edge is active.
`firewall-site-pair` built a pair of firewalls with VRRP and state synchronization.

Copied state has a limit. A connection that left through edge A's broadband line was translated to A's
public address, and the server's replies go to that address. If edge A dies and that line ends on A, the
replies have nowhere to land, whatever B knows.

```quiz
question: "Edge A dies. pc1's open session to a SaaS app had been translated to A's broadband address. The edges copy their connection state. What happens to the session?"
choices:
  - text: "It breaks: the server keeps replying to A's public address, and that line ended at A"
    correct: true
    why: "Copied state lets B accept replies it receives, but these replies are addressed to a line B doesn't have. pc1 must open a new session, which B translates to its own address."
  - text: "It survives, because B has a copy of the connection's state"
    why: "State only helps for packets that reach B. Replies to A's address go to A's provider, which delivers them to A's port."
  - text: "It survives, because VRRP moves A's public address to B"
    why: "VRRP shares the LAN gateway address. The public address belongs to A's broadband line, on the other side of the edge."
```

## Many regions

`wan-reading-overlay-scale` counted tunnels for regional hubs, and `wan-overlay-mesh-regional-hubs` built
two regions. A design adds four decisions:

- **Hubs in pairs.** One hub per region makes the hub a single point of failure for that region's traffic
  to the others. Tie each branch to two.
- **Summaries at region borders.** A hub can announce its region as one prefix to the other regions, if the
  address plan allows it. That needs an address plan with a block per region, decided before the first site
  moves.
- **Controllers in more than one place.** RFC 10090 describes the control plane as logically centralized
  but possibly built from several instances of the controller and of the route reflector (a BGP router that
  passes routes on between the others) for scale, resilience and
  geographic redundancy (§1). How those instances keep in step is outside the RFC: it is a product question.
- **A topology per flow.** MEF's Virtual Topology is per application flow (`sdwan-reading-mef`). Point-of-sale
  traffic may be allowed only to the data centers (rooted-multipoint), while staff chat is meshed.

`sdwan-network` shows why the address plan comes first. Its region A is `10.0.0.0/24`, `10.1.0.0/24` and
`10.2.0.0/24`; region B is `10.3.0.0/24` and `10.4.0.0/24`. Numbering sites in the order they were added
leaves no single prefix per region, as the card works out: each site's /24 sits in a different
second octet, so a summary has to be a /15 or shorter to hold two of them.

```show
title: Summarizing sdwan-network's two regions
text: Step through a packet across both regions, then what each hub could announce for its region.
simplifies: "Addresses and hops from sdwan-network; the lab's hubs announce every site's prefix, and the summaries here are worked out from its address plan."
stage:
  nodes:
    br1: {at: [110, 110], label: br1 10.1.0.0/24}
    br2: {at: [110, 390], label: br2 10.2.0.0/24}
    hq: {at: [390, 250], label: hq (A) 10.0.0.0/24}
    hub2: {at: [650, 250], label: hub2 (B)}
    br3: {at: [880, 110], label: br3 10.3.0.0/24}
    br4: {at: [880, 390], label: br4 10.4.0.0/24}
  links:
    - {br1-hq: tunnels}
    - {br2-hq: tunnels}
    - {hq-hub2: hub to hub}
    - {hub2-br3: tunnel}
    - {hub2-br4: tunnels}
simulate:
  - caption: "pc1 at br1 to pc3 at br3: br1, hq, hub2, br3, the hops traceroute showed in sdwan-network Part 2. Every packet between regions crosses both hubs."
    send:
      - {path: [br1, hq, hub2, br3], label: "→ 10.3.0.10", color: "#1971c2"}
  - caption: "If hq summarized region A: 10.0.0.0/15 covers 10.0 and 10.1, but 10.2 needs its own line, and 10.0.0.0/14 would also take in br3's 10.3."
    send:
      - {path: [hq, hub2], label: "10.0.0.0/15 + 10.2.0.0/24", color: "#e8590c"}
  - caption: "Region B is 10.3 and 10.4. No /15 holds both: 10.2.0.0/15 holds 10.3 but takes in br2's 10.2, and 10.4.0.0/15 holds 10.4 but not 10.3. hub2 still sends two prefixes."
    send:
      - {path: [hub2, hq], label: "10.3.0.0/24 + 10.4.0.0/24", color: "#e8590c"}
  - caption: "With a block per region planned first, for example 10.0.0.0/12 for A and 10.16.0.0/12 for B, each hub sends one prefix, and a new site fits its region's block without changing anything at the other hub."
    send:
      - {path: [hq, hub2], label: "10.0.0.0/12", color: "#2b8a3e"}
      - {path: [hub2, hq], label: "10.16.0.0/12", color: "#2b8a3e"}
```

```quiz
question: "A new branch joins sdwan-network's region B and gets 10.5.0.0/24. Can hub2 now announce region B as one prefix?"
choices:
  - text: "No: 10.3, 10.4 and 10.5 fit only in 10.0.0.0/13 or shorter, which also holds all of region A"
    correct: true
    why: "10.4.0.0/15 covers 10.4 and 10.5, but 10.3 sits in the /15 with 10.2. The smallest block with all three is 10.0.0.0/13. Only a plan with a block per region fixes this."
  - text: "Yes: 10.3.0.0/14 covers 10.3, 10.4 and 10.5"
    why: "A /14 starts at a multiple of 4 in the second octet: 10.0.0.0/14 or 10.4.0.0/14. There is no 10.3.0.0/14."
  - text: "Yes: 10.4.0.0/15 covers the region, since 10.3 is only one site"
    why: "A summary that leaves out br3's 10.3 means hq learns br3 only if hub2 also sends it on its own, which is two prefixes again."
```

## Clouds as sites

Applications that used to sit in the data center now sit in a cloud provider's network. The National
Institute of Standards and Technology's NIST SP 800-215 (November 2022) describes two ways in: the cloud
provider's own VPN service, or the company's SD-WAN integrated with the cloud provider's private network,
with the cloud network as the underlay of an overlay the company designs. The second depends on the cloud
provider offering integrations for the SD-WAN product in use (§6.2).

MEF 70.2 treats a cloud site like any other: its figure of an SD-WAN service includes a connection to a
private or virtual private cloud, and the edge and UNI there behave as at any other location (§7.6). In
practice that edge is a virtual machine in the cloud, with its UNI facing the cloud's own subnets.

The Cloud networking area builds both sides. `cloud-hybrid-dc-vpn-two-tunnels` is the first way: the cloud
provider's VPN, two IPsec tunnels with a BGP session over each, ending on a data center router.
`cloud-transit-hub-hub-vnet-nva` is the shape of the second: a network virtual appliance (NVA), a virtual
machine that forwards traffic, in a hub virtual network, with routes that send the spokes' traffic through
it. An SD-WAN edge in a virtual private cloud (VPC) is such an appliance, and the cloud's route tables must
point at it.

```show
title: Two ways into a cloud
text: Step through a branch reaching an app in a cloud network, first through the provider's VPN, then through an edge in the cloud.
simplifies: "One branch, one VPC; the provider's VPN is drawn as one gateway, though it has two tunnels as in cloud-hybrid-dc-vpn-two-tunnels."
stage:
  nodes:
    br1: {at: [100, 250], label: br1 (edge)}
    hq: {at: [390, 110], label: hq (data center)}
    inet: {at: [390, 390], label: Internet}
    vgw: {at: [690, 110], label: cloud VPN gateway}
    vedge: {at: [690, 390], label: edge VM in the VPC}
    app: {at: [880, 250], kind: server, label: app subnet}
  links:
    - {br1-hq: tunnel}
    - {br1-inet: underlay}
    - {hq-vgw: IPsec + BGP}
    - {inet-vedge: underlay}
    - {vgw-app: VPC}
    - {vedge-app: VPC}
simulate:
  - caption: "Way one: the provider's VPN service ends at hq. A branch's traffic for the app crosses the overlay to hq, then the provider's tunnels."
    send:
      - {path: [br1, hq, vgw, app], label: "→ app", color: "#1971c2"}
  - caption: "Way two: an edge runs as a virtual machine in the VPC and joins the overlay. br1 tunnels to it directly, and the same per-flow policy applies on that hop as on any other."
    send:
      - {path: [br1, inet, vedge, app], label: "→ app", color: "#2b8a3e"}
  - caption: "The reply needs a route back. Unless the VPC's route table sends 10.1.0.0/24 to the edge VM, the app's replies go to the cloud's own gateway and miss the tunnel."
    send:
      - {from: app, to: vedge, label: "reply to 10.1.0.10", drop: "no route to the edge VM"}
  - caption: "With that route in place (typed, or learned over BGP as in cloud-transit-hub-hub-vnet-nva) the cloud is one more site on the overlay."
    send:
      - {path: [app, vedge, inet, br1], label: "reply", color: "#2b8a3e"}
```

Two cautions. The first is lock-in at the meeting point: Mplify 119 (June 2025) notes that many service
providers run several SD-WAN vendors' products, each using its own mechanisms between edges and manager, and
defines a "universal" edge for shared locations such as a cloud or a point of presence, usable only where
no vendor-proprietary feature is needed. The second is routing: cloud networks have their own route tables
and limits, which `platform-reading-cloud` describes. The Cloud networking area covers on-ramps in depth:
private circuits in `cloud-hybrid-reading-circuits`, hubs and route order in `cloud-transit-primer` and
`cloud-transit-reading-route-order`. This lesson only places them in the design.

```quiz
question: "You put an SD-WAN edge VM in a VPC. Branches reach it over their tunnels, but the app in the VPC never answers them. What is the first thing to check?"
choices:
  - text: "The VPC's route table for the app's subnet: it must send the branches' prefixes to the edge VM"
    correct: true
    why: "The cloud routes by its own tables. Without a route that names the edge VM as next hop, replies go to the cloud's default gateway and never enter a tunnel."
  - text: "The branches' policy, since a VPC is a private underlay and needs Private-only"
    why: "Policy decides which underlay a flow uses; here the requests arrive and only the replies go astray, which is routing inside the cloud."
  - text: "Nothing in the cloud: the edge VM answers for the whole VPC by itself"
    why: "The edge forwards only what reaches it. Inside a VPC, what reaches it is decided by the route tables, as the NVA lab showed."
```

## BGP traffic engineering against choice per flow

The `internet-edge` module solved "two links, use the right one" with BGP: local preference to choose the
way out, AS-path prepending and provider communities to influence the way in (`inet-multihoming-te`). An
SD-WAN solves a similar problem differently. Side by side:

| | BGP traffic engineering (`inet-multihoming-te`) | SD-WAN edge choice per flow |
|---|---|---|
| Unit of decision | a destination prefix | an application flow (zone, specification, direction) |
| Based on | policy you set; BGP doesn't see delay or loss | policy plus measured delay, delay variation and loss |
| Outbound | local preference, fully yours | the edge's choice, fully yours |
| Inbound | only influenced: prepending, communities, more specifics; the other networks decide | between your own sites: the far edge decides its own sending, so both directions are yours |
| Inbound from the Internet | as above | follows the address: a flow translated to one provider's address returns through that provider |
| Reaction time | BGP convergence, unless Bidirectional Forwarding Detection (BFD) speeds up failure detection | the probe window (`wan-sd-wan-by-hand`) |
| Who must cooperate | your upstreams, through BGP sessions and communities | nobody: tunnels run over any transport |
| Where it works | anywhere on the Internet, for your own address space | only between your own edges, or to a provider's point of presence |

Two rows of the table follow straight from BGP's specification.

**Inbound is only "influenced"** because local preference, the attribute that decides the way out, stays
inside one autonomous system. A BGP speaker must not send it to external peers, so nothing you set there
reaches the networks that choose how to send traffic to you ([RFC 4271
§5.1.5](https://www.rfc-editor.org/rfc/rfc4271.html#section-5.1.5)).

**Reaction time is slow by default** because a BGP session is declared dead when no message arrives within
the hold time (RFC 4271 §6.5). The suggested default is 90 seconds, with keepalives at a third of that, and
the hold time may be set as low as 3 seconds ([RFC 4271
§10](https://www.rfc-editor.org/rfc/rfc4271.html#section-10), §4.2). BFD exists because hello mechanisms in
routing protocols detect failures no faster than about a second, which its specification calls far too long
for some applications ([RFC 5880 §1](https://www.rfc-editor.org/rfc/rfc5880.html#section-1)).

The two don't compete. A data center with its own address space and two transit providers still needs BGP
to be reachable from the whole Internet; its SD-WAN hub then runs tunnels over those same links. A branch on
two broadband lines with provider-assigned addresses can't do BGP traffic engineering at all, and gets per
flow choice from its edge. RFC 10090 points out the consequence of per-direction choice: traffic from A to B
and from B to A may cross different underlays, since each edge applies its policy on its own (§3.3).

```show
title: Who chooses the way back
text: Step through br2's traffic to a SaaS app and to hq, and who decides each direction.
simplifies: "Addresses from sdwan-network Part 6 (br2's broadband address 203.0.113.6, the SaaS app 198.51.100.14); the different underlays between br2 and hq are an example of what each edge's own policy may do."
stage:
  nodes:
    pc2: {at: [100, 250], kind: host, label: pc2 10.2.0.10}
    br2: {at: [360, 250], label: br2 (edge)}
    mpls: {at: [640, 110], label: private WAN}
    inet: {at: [640, 390], label: Internet}
    hq: {at: [880, 110], label: hq}
    saas: {at: [880, 390], kind: server, label: SaaS 198.51.100.14}
  links:
    - {pc2-br2: LAN}
    - {br2-mpls: underlay}
    - {br2-inet: "203.0.113.6"}
    - {mpls-hq: underlay}
    - {inet-hq: underlay}
    - {inet-saas: Internet}
simulate:
  - caption: "pc2 opens the SaaS app. br2 sends it out over broadband and translates pc2's 10.2.0.10 to its own broadband address, 203.0.113.6."
    send:
      - {path: [pc2, br2, inet, saas], label: "from 203.0.113.6", color: "#1971c2"}
  - caption: "The app replies to 203.0.113.6, so the reply can only come back through that provider. Choosing the exit chose the way in too."
    send:
      - {path: [saas, inet, br2, pc2], label: "to 203.0.113.6", color: "#1971c2"}
  - caption: "Between your own sites it is different: br2 picks the underlay for what it sends to hq, here the private WAN…"
    send:
      - {path: [pc2, br2, mpls, hq], label: "br2 → hq", color: "#2b8a3e"}
  - caption: "…and hq picks its own for the reply, here broadband. Both directions are yours, and they may differ, as RFC 10090 §3.3 notes. Nobody outside had to agree."
    send:
      - {path: [hq, inet, br2, pc2], label: "hq → br2", color: "#e8590c"}
```

```quiz
question: "Which statement about BGP traffic engineering and SD-WAN path choice is right?"
choices:
  - text: "Between two of your own edges, each edge chooses its own sending direction, so both directions are under your control"
    correct: true
    why: "Each edge applies its own policy to what it sends; RFC 10090 notes the two directions may take different underlays."
  - text: "SD-WAN path choice makes BGP unnecessary at a data center with its own address space"
    why: "The data center still needs BGP to be reachable from the rest of the Internet; tunnels only reach your own edges."
  - text: "BGP chooses paths by measured delay and loss"
    why: "BGP's decision process uses attributes such as local preference and AS path length, not measurements."
```

## Day 2: watching the overlay

The day the last site moves is the first day of running it, often called **day 2**. An SD-WAN measures
its own paths all the time to choose between them, so most of what you need to watch is already being
measured; the design question is what to collect, where, and what should wake someone up. Three layers:

- **Is the overlay up?** Each edge's check-in with the controller, its tunnels' last handshakes and its
  BGP sessions. `sdwan-ctl status` in `sdwan-network` shows the first two for every site on one screen.
- **Are the paths good enough?** The probes the edges send on every tunnel, per class, give loss, delay
  and jitter (`paths-reading-measurement` explains how to measure them honestly). Put them on a
  dashboard against the limits in the policy and, for a provider's lines, against the figures in the
  service level agreement (SLA), the contract's promised performance (`sdwan-reading-buying`). Count path
  **moves** too: a class that moves many times a minute is flapping (`paths-steer-hysteresis`).
- **What is the traffic?** Flow records, a summary of each conversation (addresses, ports, bytes), from
  the edges (`flow-primer`). Export them on the LAN side of the edge, before encryption: a router on the
  underlay sees only one UDP flow per tunnel between two edge addresses, because WireGuard encrypts
  everything inside.

Alert on what users feel, not on every probe that misses. A **service level objective** (SLO) such as
"voice loss under 1 % in 99.9 % of minutes" turns the probes into an error budget, and burn-rate alerts
page only when the budget goes fast (`slo-primer`, `slo-reading-burn-rate`). A single move is not a page;
a voice class with no path that meets its limits is.

Why a budget rather than a target of zero? Google's site reliability engineers argue that 100 % is
probably never the right reliability target: it is impossible to achieve, and typically more reliability than
users want or notice. Their error budget gives the people who ship changes and the
people who answer for reliability one shared incentive and one measured number for how much unreliability a quarter may
hold, which they say helps defuse disputes over how much risk to take ([Google, *Site Reliability Engineering*,
"Embracing Risk"](https://sre.google/sre-book/embracing-risk/)). For an SD-WAN that number belongs next to the
contract's availability figure, measured on your own probes.

```show
title: Reading the overlay's health
text: Step through the controller's view of the sites, then one edge's probe report during a fault.
simplifies: "Two runs: sdwan-ctl status from sdwan-network (two of six sites), sdwan-ctl paths from paths-steer-duplication while both br1's private WAN and broadband lost 5 %."
scene: {type: terminal, host: "ctl", prompt: "$", from: "sdwan-network (Dec 24) and paths-steer-duplication, sdwan-ctl"}
simulate:
  - caption: "Layer one: every site called in seconds ago and has fresh tunnel handshakes. An edge whose last call grows into minutes has lost its way to the controller, even if it still forwards."
    run:
      from: "sdwan-network, sdwan-ctl status, run on Dec 24"
      cmd: sdwan-ctl status
      out: |
        published version: 1
        site   key             runs  last call  tunnels with a handshake in the last 3 minutes
        br1    csRn5PEScfZw       1    4 s ago  gui-hq wgi-br2 wgi-hq wgm-br2 wgm-hq
        br3    4rjA8gl3fyjD       1    3 s ago  wgi-br4 wgi-hub2
      hl: {"4 s ago": ok, "3 s ago": ok}
  - caption: "Layer two, during a fault: br1's probes per tunnel and class, measured from br1 toward hq. Voice (DSCP 46) loses 8.2 % on broadband and 6.2 % on the private WAN."
    run:
      from: "paths-steer-duplication, sdwan-ctl paths br1, run in the lab"
      cmd: sdwan-ctl paths br1
      out: |
        br1: report 1 s ago
          tunnel   dscp loss % delay ms jitter ms   (from this site toward the far end)
          wgi-hq     46    8.2     0.85      1.08
          wgi-hq      0    4.1     0.79      0.87
          wgl-hq     46      0     0.37      0.08
          wgl-hq      0      0     0.31      0.05
          wgm-hq     46    6.2     1.01      1.32
          wgm-hq      0    9.2     0.54      0.45
          class bulk: via inet, 4 moves in the last 60 s
          class voice: via mpls, 8 moves in the last 60 s
      hl: {"wgi-hq     46    8.2": bad, "wgm-hq     46    6.2": bad}
  - caption: "LTE is clean, but in this lab voice's policy doesn't list it, so voice can only choose between two lossy paths."
    run:
      hl: {"wgl-hq     46      0": ok}
  - caption: "Eight moves in a minute: flapping. On a dashboard this is the line to alert on, together with the loss, because it says no allowed path meets voice's limits; one move alone would not be."
    run:
      hl: {"8 moves in the last 60 s": warn}
```

<details class="deeper"><summary>Going deeper: why two layers of counters disagree</summary>

The probes measure one direction: `sdwan-ctl paths` reports from the site toward the far end, so a fault
on the way back shows in the far edge's report, not this one (`paths-steer-one-way`). Interface counters on
the underlay count outer packets, headers and padding included; the tunnel interface and the policy
counters count the packets inside. A dashboard that puts the two side by side shows the overhead directly,
and a sudden change in the ratio says the traffic mix changed: more small packets, such as more calls.

Flow records have their own timing: an exporter sends a record when a flow ends or when its active timeout
expires, so a long call shows up in pieces, one record per timeout (`flow-edge-timeouts`). Sampling, one
packet in N, cuts the exporter's load and still estimates large flows well (`flow-edge-sampling`).

</details>

```quiz
question: "A dashboard shows br1's voice class with 8 moves in the last 60 s, every move logged as 'no path meets the limits'. What does it tell you?"
choices:
  - text: "Every path voice may use is outside its limits, so the problem is on the lines, not in the controller's choice"
    correct: true
    why: "The controller picks the least bad path at each round; when all allowed paths break the limits it keeps switching between them. The fix is on the underlays, or in which paths voice may use."
  - text: "The controller is broken and should be restarted"
    why: "The controller is doing what its policy says. Restarting it changes nothing about the loss on the lines."
  - text: "One path is fine, and the moves are only noise"
    why: "Then voice would sit on that path with no moves at all: a path that meets the limits stops the flapping."
```

## Security lens

- **Every edge has Internet-facing ports.** RFC 10090 §8 names it as a primary operational difference from an
  MPLS VPN and says anti-DDoS (distributed denial of service) mechanisms must be enabled on those ports, and that the control
  plane must avoid learning routes from them (the RFC writes "must" in lowercase, without the formal
  requirement words of Best Current Practice (BCP) 14).
- **Unencrypted private underlays are a trust decision.** The differential design trusts the carrier
  network (RFC 10090 §3.3). If a regulation or your own risk view doesn't, set `ENCRYPTION Required-Always`
  and size for its cost.
- **Migration widens the attack surface for a while.** During step 2, both the old routing and the new
  overlay are live, and a route leak between them can send traffic somewhere unintended. Tag and filter at
  the meeting points, and keep the coexistence period short.
- **Two edges double the devices to patch and protect,** and state synchronization between them is another
  channel to secure.
- **Monitoring is a defense.** An edge that stops calling in, a tunnel that loses its handshakes or a site
  whose flow records suddenly show new destinations is worth a look even when users don't complain yet.

## Summary

- Most migrations land first on a hybrid WAN: the carrier VPN stays as one underlay and Internet access is
  added beside it.
- A migration goes in steps that can each be undone: inventory, hubs, branches one by one, broadband,
  policies class by class, and only then the decision about MPLS.
- Each site's cutover follows one runbook, with a baseline taken at the start of the window and a rollback
  trigger written before it.
- Size each line for the flows that must survive the loss of the other one, with tunnel overhead included,
  then replace the assumptions with counter readings and a planned failure.
- Two edges share the LAN's gateway address with VRRP. Each must track its tunnels, because VRRP itself sees
  only the LAN.
  Copied connection state can't save a session translated to the dead edge's public address.
- Several regions need hubs in pairs and an address plan with a block per region, made before the first site
  moves. An edge in a cloud also needs the cloud's route tables to point at it.
- BGP traffic engineering works per prefix and only influences the way in. SD-WAN edges choose per flow, in
  both directions, but only between your own edges or to a provider's point of presence.
- On day 2, watch whether the overlay is up, whether the paths are good enough and what the traffic is, and
  page on what users feel.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hybrid WAN | An IP VPN over MPLS plus Internet access at each site | Where most designs start: a hybrid WAN |
| Differential encryption | Traffic is encrypted over the Internet and sent without IPsec over the private VPN | Where most designs start: a hybrid WAN |
| Runbook | Written steps that anyone on the team can follow the same way | Cutting over one site: a runbook |
| Baseline | A record of what "normal" is, taken at the start of the change window | Cutting over one site: a runbook |
| Rollback trigger | A metric, a threshold and a duration, agreed before the window, that send the change back | Cutting over one site: a runbook |
| Tunnel overhead | The outer headers and padding a tunnel adds to every packet | Sizing a transport |
| VRRP | The protocol with which two edges share one gateway address on the LAN | The LAN side: VRRP and tracking |
| Tracking | Lowering an edge's VRRP priority when its uplink, here its tunnels, fails | The LAN side: VRRP and tracking |
| State synchronization | Two edges copying their tables of open connections to each other | The WAN side and the state |
| Route summary | One prefix a hub announces for its whole region | Many regions |
| Service level objective | A target such as a loss limit met in a share of minutes, which gives an error budget | Day 2: watching the overlay |

## Check your understanding

1. In step 3, the broadband lines are new and critical flows stay `Private-only`. A private line fails at a
   migrated branch. What happens to its calls, and why might that be acceptable at this step?

   <details class="deeper"><summary>Answer</summary>

   No path meets the policy, so calls drop, as they would have before the migration. The step is meant to
   prove the overlay on broadband without betting critical traffic on it; the policy opens in step 4.

   </details>

2. Using the worked example's arithmetic, how much does one G.711 call need inside WireGuard over IPv4, and
   why is the overhead share so much larger than for file transfers?

   <details class="deeper"><summary>Answer</summary>

   (208 + 60) bytes × 50 packets per second × 8 bits = about 107 kbit/s per direction (the 200-byte packet is
   padded to 208). The 60 bytes are the same on every packet, and voice packets are small, so 68 on 200 is
   34 %; on a 1440-byte packet it is about 4 %.

   </details>

3. Edge A's private line fails but A stays the VRRP active router. What is missing, and what is the fix?

   <details class="deeper"><summary>Answer</summary>

   Tracking. VRRP sees A alive on the LAN and doesn't know its line is down. Track A's paths to the hubs
   and lower its priority when they fail, so B takes the gateway address.

   </details>

4. A branch has two broadband lines with provider-assigned addresses. Why can't it use BGP traffic
   engineering like `inet-multihoming-te`, and what does it use instead?

   <details class="deeper"><summary>Answer</summary>

   It has no address space of its own to announce and no BGP sessions with the providers. Its edge chooses
   per flow, and for Internet traffic the reply follows the provider whose address the flow was translated to.

   </details>

5. After a site's cutover, a traceroute from its LAN to an unmigrated branch goes straight over the
   carrier VPN, but the site's written choice was to reach unmigrated branches through the hub. What do
   you do?

   <details class="deeper"><summary>Answer</summary>

   It is a verify failure: the LAN is still announced to the carrier, so the site is known two ways. Either
   withdraw the announcement as the runbook says and verify again, or, if the rollback trigger covers it,
   roll back. Don't accept a path the plan didn't choose.

   </details>

## Where you'll see this

- `sdwan-network`: the whole design running, with regions, three transports, per-class counters and a line pulled on purpose.
- `sdwan-dual-edge`: two edges at one site, sharing the LAN's gateway with VRRP.
- `routing-vrrp`: two gateways sharing one address, and tracking the uplink.
- `firewall-site-pair`: a pair of edges with VRRP and state synchronization.
- `routing-redistribution`: tags and route maps where two routing domains meet.
- `wan-overlay-mesh-ztp`: an edge joining the overlay by itself, before its cutover.
- `chg-reading-window`, `chg-window-precheck`, `chg-window-rollback`: a change window with a baseline, a trigger and a way back.
- `rb-primer`: runbooks, the written steps a cutover follows at every site.
- `inet-multihoming-te`: the BGP side of the comparison.
- `qos-policing-shaping`: shaping an edge to the rate a line really delivers.
- `firewall-inspection-asymmetry`: what a stateful device does when replies take the other edge.
- `wan-overlay-mesh-regional-hubs`: two regions joined at their hubs.
- `platform-reading-cloud`: how cloud networks route, before an edge is placed in one.
- `cloud-hybrid-dc-vpn-two-tunnels`: the cloud provider's VPN, two tunnels with BGP.
- `cloud-transit-hub-hub-vnet-nva`: an appliance in a hub network, and the routes that send traffic through it.
- `paths-reading-measurement`, `paths-steer-hysteresis`, `paths-steer-duplication`: the probes behind a dashboard, and what flapping looks like.
- `flow-primer`, `flow-edge-export`: flow records from an edge.
- `slo-primer`, `slo-reading-burn-rate`: alerting on what users feel.
- `sdwan-reading-buying`: the questions to put to a provider about all of this.

## Reference

- MEF 70.2, [*SD-WAN Service Attributes and Service Framework*](https://www.mplify.net/resources/mef-70-2-sd-wan-service-attributes-and-service-framework/) (October 2023): Appendix B.1 hybrid WAN, B.2 dual Internet WAN; §7.6 and its Figure 3 (a private or virtual private cloud as a subscriber site), §7.15 rate limiters, §9.11 business importance, §9.12.2.2 PUBLIC-PRIVATE, §11.6 UNI routing protocols and distances
- [RFC 10090](https://datatracker.ietf.org/doc/rfc10090/): *BGP Usage for Software-Defined WAN (SD-WAN) Overlay Networks*, §1 (distributed controller and route reflector instances), §3.3 (differential encrypted SD-WAN, directions over different underlays), §8 (Internet-facing ports)
- [RFC 10090 on the IETF Datatracker](https://datatracker.ietf.org/doc/rfc10090/): authors and affiliations, the BGP Enabled Services working group, the source draft (draft-ietf-bess-bgp-sdwan-usage, version 37), Informational status
- [RFC 4364](https://www.rfc-editor.org/rfc/rfc4364.html): *BGP/MPLS IP Virtual Private Networks (VPNs)* (Rosen, Rekhter; February 2006; obsoletes RFC 2547), §1.6 (isolation equivalent to a layer 2 backbone, no encryption or tamper detection by themselves) and §13.1 (data plane security virtually identical to Frame Relay or ATM backbones, under stated conditions)
- [RFC 2547](https://www.rfc-editor.org/rfc/rfc2547.html): *BGP/MPLS VPNs* (Rosen and Rekhter, Cisco Systems; March 1999), the first description
- [RFC 5880](https://www.rfc-editor.org/rfc/rfc5880.html): *Bidirectional Forwarding Detection (BFD)* (Katz and Ward, Juniper Networks; June 2010), §1 (routing protocol hellos detect failures no faster than about a second)
- Google, [*Site Reliability Engineering*, "Embracing Risk"](https://sre.google/sre-book/embracing-risk/) (Marc Alvidrez): why 100 % is the wrong target, error budgets
- NIST SP 800-215, [*Guide to a Secure Enterprise Network Landscape*](https://csrc.nist.gov/pubs/sp/800/215/final) (November 2022): §6.2, Specific Requirements for SD-WANs for Cloud Access
- Mplify 119, [*Universal SD-WAN Edge Implementation Agreement*](https://www.mplify.net/resources/mplify-119-universal-sd-wan-edge-implementation-agreement/) (June 2025): §6 Introduction (several vendors at shared locations)
- [RFC 9568](https://www.rfc-editor.org/rfc/rfc9568.html): Virtual Router Redundancy Protocol version 3, §1.3 (static default gateway, no routing protocol on hosts) and §1.4 (Neighbor Discovery takes a host more than 10 seconds, VRRP takeover in around three seconds), §6.1 (Advertisement_Interval, Skew_Time, Active_Down_Interval, Preempt_Mode), §6.4.2 (a backup with preemption on discards lower-priority advertisements)
- [WireGuard protocol](https://www.wireguard.com/protocol/): transport data message (16-byte header, 16-byte tag)
- [WireGuard whitepaper](https://www.wireguard.com/papers/wireguard.pdf) (Donenfeld, NDSS 2017): §5.4.6, padding of the inner packet to a multiple of 16 bytes, to complicate traffic analysis, and no length field in the header; Abstract (aims: replace IPsec for most uses and TLS-based tunnels such as OpenVPN; under 4,000 lines of code)
- ITU-T [G.711](https://www.itu.int/rec/T-REC-G.711): 64 kbit/s pulse code modulation; the 80 kbit/s layer 3 figure is from `voip-reading-voice-over-ip-basics`
- [conntrack-tools](https://conntrack-tools.netfilter.org/): `conntrackd`, connection state synchronization between firewalls
- [RFC 4271](https://www.rfc-editor.org/rfc/rfc4271.html): BGP-4, the decision process (§9.1); §5.1.5 (LOCAL_PREF not sent to external peers), §4.2 (hold time zero or at least 3 seconds), §6.5 (hold timer expiry closes the session), §10 (suggested hold time 90 seconds, keepalive a third of it)
- Recorded runs: `sdwan-network` (Dec 24: `sdwan-ctl status`, br1's `sdwan_policy` counters, traceroutes, br2's NAT) and `paths-steer-duplication` (`sdwan-ctl paths br1`), as printed in those labs' READMEs
- Sizing: the worked example's figures are arithmetic on the stated assumptions and the sources above, not a measurement or a vendor figure
