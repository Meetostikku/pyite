# SD-WAN path selection troubleshooting

## Introduction

**What this lab is about.** Troubleshooting a path-selection loop. A Software-Defined Wide Area Network (SD-WAN) edge measures its tunnels, reports to a
controller, gets a choice back and steers each class of traffic, and a caller only ever hears the end result.
Here you get three tickets on the network the `paths-steer` series built, and work out from the evidence
where the loop stopped doing its job.

**The problem it solves.** Every stage of the loop hands its result to the next, so a fault anywhere ends
in the same complaint: calls that break up. Guessing wastes time; checking the evidence at each stage, in
order, finds the stage that went wrong.

**Where it came from.** The loop and the ways it goes wrong are in `paths-primer`; the measurement
protocol, the Simple Two-way Active Measurement Protocol (STAMP), and its history are in `paths-reading-measurement`.

**Where this lab fits.** This is the last lab of the SD-WAN paths module, after the `paths-steer` series
(`paths-steer-stamp` to `paths-steer-overlay-qos`). It assumes the series up to `paths-steer-hysteresis`.

## Before you start

- The `paths-steer` series, up to `paths-steer-hysteresis`: Simple Two-way Active Measurement Protocol (STAMP) probes on every edge, the controller's
  loop, classes, and return limits with a hold time.
- How an edge steers a class: a mark set by nftables, a rule, and a routing table per class, as in the controller lab of that series.
- Reading a class's packet counters on an edge, and sending a voice-like stream with iperf3.

## Scenario

Head office (`hq`) and branch 1 (`br1`) are joined by two tunnels, one over the private Wide Area Network
(WAN, `mpls`) and one over the Internet (`inet`). A small controller, `ctl`, chooses a tunnel for each
traffic class from the STAMP probes the edges send through
every tunnel. The intent was written from the one you built in the series: voice prefers the private WAN
and leaves it above 1% loss; bulk prefers the Internet.

This morning the private WAN's provider has a fault: about a minute after the lab starts, it loses 5% of
what it sends, both ways, and it will go on doing so (that part is the provider's to fix, not yours). The
controller should have moved voice to the Internet at both ends. Three tickets came in instead:

| Ticket | From | Says |
|---|---|---|
| 1 | Branch 1's office manager | "Our calls break up, and the help desk says the system never moved them off the bad line." |
| 2 | Head office reception | "Callers at branch 1 can't hear us well. We hear them fine." |
| 3 | The network team, after tickets 1 and 2 | "The controller's log says voice moved to the Internet at both ends. The calls still break up." |

## Concepts for this lab

### Separating a control loop into stages

**Why Software-Defined Wide Area Network (SD-WAN) faults look alike to callers.** In a closed-loop system—measure, report, decide, and steer—a break at any stage produces the exact same user complaint: calls stay choppy during a **brownout**, when a path still carries packets but loses or delays some. A bad probe measurement, a stale report from an edge, a wrong routing table entry, and a misclassified flow all end with voice packets riding a degraded link. Troubleshooting works by checking the evidence at each stage boundary in order rather than guessing.

### What the evidence is

| Question | Where to look |
|---|---|
| What does an edge measure through each tunnel, and which way are the losses? | `sdwan-agent paths` on the edge |
| When did each edge last report, and what did the controller choose for it? | `sdwan-ctl paths`, `sdwan-ctl status` and `sdwan-ctl log` on `ctl` |
| Is the agent running on an edge? | `sdwan-agent status` on the edge |
| Which tunnel would a class's packets take? | `ip route show table 201` (voice) and `202` (bulk) on the edge |
| Which tunnel did they take? | `nft list counters table ip sdwan` on the edge |
| What does each class match? | `nft list chain ip sdwan classify` on the edge, the intent on `ctl` |
| Is a reflector answering? | `ss -uln` on the far end; `nf-stamp send` to it by hand |

### Lost on the way there

`nf-stamp`'s reflector counts what it receives, so a sender can say which way its test packets were lost
(`paths-steer-one-way`). Every test packet lost "on the way there" means the reflector's count never
moved: the packet didn't arrive, or arrived and was never answered. From the sender alone, those two can't
be told apart.

<details class="deeper"><summary>Going deeper: where the stateful reflector came from</summary>

The stateful reflector mode that makes a per-direction loss count possible is part of STAMP, Request for Comments (RFC)
8762, published in March 2020 by Greg Mirsky, Guo Jun, Henrik Nydell and Richard Foote
([RFC 8762 §4](https://www.rfc-editor.org/rfc/rfc8762.html#section-4)).

</details>

## How to work a ticket

```mermaid
flowchart TD
  A["Does the controller's choice<br/>match what the probes say?"] -->|no| A1["the loop: reports, the agent,<br/>the controller's log"]
  A -->|yes| B["Do the probes measure<br/>the path, or something else?"]
  B -->|something else| B1["the probes: the reflector,<br/>what stands in front of it"]
  B -->|the path| C["Is the class's route in its<br/>table where the choice says?"]
  C -->|no| C1["the edge: its agent,<br/>its tables"]
  C -->|yes| D["Do the counters show the class's<br/>packets in that tunnel?"]
  D -->|no| D1["classification: what the class matches"]
```

### What healthy output looks like

These are real outputs from `paths-steer-controller-loop`, with the same two classes (before return limits and a hold were added).
On `ctl`, both edges report every two seconds, with numbers for each tunnel and each class mark:

```text
br1: report 1 s ago
  tunnel   dscp loss % delay ms jitter ms   (from this site toward the far end)
  wgi-hq     46      0     0.36      0.09
  wgi-hq      0      0     0.37      0.14
  wgm-hq     46      0     0.33       0.1
  wgm-hq      0      0     0.33      0.14
  class bulk: via inet, 0 moves in the last 60 s
  class voice: via mpls, 0 moves in the last 60 s
hq: report 2 s ago
  tunnel   dscp loss % delay ms jitter ms   (from this site toward the far end)
  wgi-br1    46      0     0.33      0.11
  wgi-br1     0      0     0.32      0.08
  wgm-br1    46      0     0.37       0.2
  wgm-br1     0      0     0.36      0.17
  class bulk: via inet, 0 moves in the last 60 s
  class voice: via mpls, 0 moves in the last 60 s
```

On `br1`, about a hundred probes per stream in the ten-second window. During a brownout toward `hq` (5% loss
on the private WAN), the losses show on the way there, the agent logs the controller's move, and voice's
counters have grown in both tunnels, before and after the move:

```text
measured 1 s ago; classes chosen by the controller
tunnel   dscp probes loss % there/back delay there   back jitter there   back
wgi-hq     46     99      0        0/0        0.21   0.27         0.03   0.19
wgi-hq      0     99      0        0/0        0.25   0.26         0.11   0.15
wgm-hq     46     99    5.1        5/0        0.21   0.25         0.03   0.13
wgm-hq      0     99    6.1        6/0        0.24    0.2         0.09   0.04
class bulk: via inet
class voice: via inet
05:46:39 class voice: now via wgi-hq (controller)
	counter voice_wgm_hq {
		packets 855 bytes 160428
	counter voice_wgi_hq {
		packets 547 bytes 102836
```

A voice-like stream to test with, from `pc1` (User Datagram Protocol (UDP) port 4100 is in the voice ports):<!-- leak-ok: 160 -->

```bash on:pc1
iperf3 -c 10.0.0.10 -p 4100 -u -b 64k -l 160 -t 20
```

Change one thing at a time, then test again from the user's side. Don't touch the provider's links, and
don't loosen the intent's limits or reorder its preferences to make a symptom go away: those are the
business's choices, and a fix should leave them as they are.

## Part 1: Ticket 1, branch 1's calls never moved

```show
title: A probe that can't come back
text: Step through one of br1's test packets on a healthy day, and the two places it could stop.
simplifies: One test packet through the private-WAN tunnel; the same goes for the Internet tunnel.
simulate:
  - caption: br1 sends a STAMP test packet through wgm-hq to hq's reflector, UDP port 862 on 10.201.0.2.
    send: [{path: [br1, mpls, hq], label: "test packet → :862", color: "#1c7ed6"}]
  - caption: hq's reflector counts it and answers. Lost before here, br1 records it as lost on the way there.
    ports: {hq:eth2: {text: "reflector :862", tone: info}}
  - caption: The answer returns. Lost from here on, br1 records it as lost on the way back.
    send: [{path: [hq, mpls, br1], label: "answer", color: "#1c7ed6"}]
```

**Predict.** If every test packet from `br1` is lost on the way there, on both tunnels, is it likely that
both providers dropped all of them?

```bash on:br1
sdwan-agent paths
```

```bash on:ctl
sdwan-ctl paths br1
sdwan-ctl log | tail
```

**Task 1.** Make `br1`'s probes measure its paths again, so that the controller can move `br1`'s voice.

## Part 2: Ticket 2, head office's side

```show
title: Each edge steers what it sends
text: Step through the two directions of a call and who chooses each.
simplifies: One packet each way; the private WAN's loss shown at its two interfaces.
start:
  ports: {mpls:eth1: {text: "loss 5%", tone: bad}, mpls:eth2: {text: "loss 5%", tone: bad}}
simulate:
  - caption: br1's voice to head office takes the tunnel br1's table 201 names, chosen for br1 from br1's probes.
    send: [{path: [pc1, br1, inet, hq, srv], label: "br1's choice", color: "#e8590c"}]
  - caption: Head office's voice to branch 1 takes the tunnel hq's table 201 names. Only hq's agent can change it, from the controller's choice for hq.
    send: [{path: [srv, hq, mpls, br1, pc1], label: "hq's choice", color: "#c2255c"}]
```

**Predict.** Reception hears branch 1 fine, and branch 1 hears reception badly. Which direction is lossy, and
whose choice is it?

```bash on:ctl
sdwan-ctl status
sdwan-ctl paths hq
```

```bash on:hq
ip route show table 201
```

**Task 2.** Make head office's voice to branch 1 follow the controller's choice again.

## Part 3: Ticket 3, the choice and the packets

```show
title: A decision is not a packet
text: Step through what has to hold, on br1, for a call's packet to follow voice's choice.
simplifies: One packet from pc1; hq does the same for the other direction.
simulate:
  - caption: The controller chose the Internet tunnel for br1's voice, and br1's table 201 says dev wgi-hq.
    ports: {br1:eth3: {text: "table 201", tone: info}}
  - caption: The packet only looks in table 201 if br1's classify rules gave it voice's mark, 0x10. A packet without it follows the main table.
    send: [{from: pc1, to: br1, label: "media packet", color: "#e8590c"}]
    ports: {br1:eth1: {text: "classify rules", tone: info}}
  - caption: A marked packet goes into wgi-hq, and the counter voice_wgi_hq grows. That counter is the proof.
    send: [{path: [br1, inet, hq, srv], label: "voice via wgi-hq", color: "#e8590c"}]
```

**Predict.** The tables at both ends point at the Internet tunnel. Where could a call's packets still go,
and how would you see it?

Run the voice-like stream from `pc1` (Concepts) and look at the counters on `br1` while it runs:

```bash on:br1
nft list counters table ip sdwan
nft list chain ip sdwan classify
```

**Task 3.** Make the calls' media follow voice's choice.

## Implementation notes

- The controller's intent is `/etc/sdwan/intent.yaml` on `ctl`; a change takes effect after `sdwan-ctl
  publish`. Each edge's agent rebuilds its nftables table `sdwan`, its rules and its tables from what it
  receives.
- `sdwan-agent start` runs an edge's agent in the background, `sdwan-agent status` says whether it runs.
  The agent starts the edge's reflector if none answers.
- Firewall rules outside the table `sdwan` are not the agent's, and it leaves them alone.
- The agents log to `/var/log/sdwan-agent.log`, the controller to `/var/log/sdwan-ctl.log` (`sdwan-ctl log`).

## Summary

- An SD-WAN loop has stages: measure, report, decide and steer. A break at any of them gives users the same complaint, so work from the evidence at each boundary, in order.
- An edge's own probe results show what it measures through each tunnel, and which way packets were lost.
- A packet lost "on the way there" either never arrived or arrived and was never answered. The sender alone can't tell those two apart.
- The controller's view shows when each edge last reported and what was chosen for it. Each edge steers only the direction it sends in.
- A class's routing table shows where its packets would go. The counters show where they went, and only the counters are proof.
- Change one thing at a time, leave the business's limits and preferences as they are, and confirm each fix from the user's side.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Closed loop | a system that measures, reports, decides and steers, over and over | Separating a control loop into stages |
| Brownout | a path that still carries packets but loses or delays some | Separating a control loop into stages |
| Stage boundary | the point between two stages where evidence can be checked | Separating a control loop into stages |
| Lost on the way there | a test packet the far reflector never counted | Lost on the way there |
| Class table | the routing table that holds the chosen tunnel for one class | What the evidence is |
| Class counter | the packets of one class that an edge sent into one tunnel | What the evidence is |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check paths-troubleshooting
```

## Security lens

- Measurement traffic is part of the control plane. A change review for any edge filter, policy or
  service should ask what it does to the probes, since a controller acts on whatever they report.
- A controller is only as current as its reports. How fresh each edge's last report is belongs on the same
  dashboard, and the same alarm list, as tunnel state.
- A controller's decision is not evidence of where traffic went. Counters per class and tunnel are, and a
  review after an incident should read them.

## Further consideration

1. How could `sdwan-agent` tell "the path loses everything" from "my test packets aren't answered" and say so,
   instead of reporting 100% loss?
2. What should the controller do with an edge whose reports have stopped: leave its choices, or tell the
   other end to avoid it?

## Reference

- [RFC 8762](https://www.rfc-editor.org/rfc/rfc8762.html): Mirsky, Jun, Nydell and Foote, STAMP, March 2020; UDP port 862, the stateful reflector (§4) (Concepts and its fold, Part 1)
- [nftables wiki: simple rule management](https://wiki.nftables.org/wiki-nftables/index.php/Simple_rule_management): listing and deleting rules and tables (Part 1)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): `fwmark` rules and the tables they name (Part 3)
- [iperf3](https://software.es.net/iperf/invoking.html): `-u`, `-b`, `-p` (Concepts)
- The lab's `sdwan-ctl`, `sdwan-agent` and `nf-stamp`: what each command shows, in code
- Lab run of `paths-steer-controller-loop` on Dec 24: the healthy outputs above
