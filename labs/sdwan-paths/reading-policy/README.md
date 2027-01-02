# Deciding: windows, hysteresis and sticky flows

## Introduction

**What this lesson is about.** `paths-reading-measurement` ended with honest numbers: delay per direction, delay variation, loss, each from
a probe marked like its class. For a Software-Defined Wide Area Network (SD-WAN) edge, this lesson is about the rest of the loop from `paths-primer`: **smooth**
those numbers, **decide** which path each class gets, and **act** without hurting the traffic you are
trying to help. It is a lesson about choices. Every setting below trades speed against calm, or protection
against cost, and the `paths-steer` labs let you measure each trade.

All numbers in this lesson that aren't attributed to a source or to a lab run are examples chosen to show
the arithmetic, not recommendations.

**Where it came from.** Deciding calmly is an old problem in routing: the Border Gateway Protocol's (BGP's) route
flap damping (Request for Comments (RFC) 2439, 1998) and its later retuning (RFC 7196, 2014) are told in `paths-primer`, and this
lesson applies the same idea to paths. The two ways to hide loss instead of steering around it have
standards of their own from the Real-time Transport Protocol (RTP) world: duplicating RTP streams (RFC 7198, 2014) and parity
forward error correction for RTP (RFC 2733, 1999). Their authors and the problems they set out to solve are in the fold
of the section on duplication.

**Where it's used today.** SD-WAN products offer both: Cisco's Catalyst SD-WAN has packet duplication, and
Palo Alto Networks' SD-WAN has duplication and forward error correction profiles, quoted in the section on
them.

**Where this lesson fits.** This is the third and last reading of the SD-WAN paths module, after
`paths-primer` and `paths-reading-measurement`. The `paths-steer` labs that follow build each choice, from
`paths-steer-controller-loop` to `paths-steer-duplication`.

## Before you start

- The first lesson of this module: the loop of measure, smooth, decide and act, flapping, and why edges steer whole flows.
- The measurement lesson before this one: delay per direction, delay variation, loss per direction, and why a hundred probes can miss 1% loss.
- Policy routing on Linux, from the lab that builds an SD-WAN by hand: rules that send some packets to a routing table of their own.
- What a jitter buffer does for a voice call, and that voice travels in Real-time Transport Protocol (RTP) packets with sequence numbers.

## Windows: how much history counts

**The problem.** Acting on a single probe is a recipe for chaos: one dropped packet or one microburst on a healthy link would yank every phone call onto another tunnel. Waiting for an hour of history is just as useless when a brownout is ruining calls right now. A **window** is how an edge trades noise rejection against reaction speed by deciding how much recent history counts. There are two kinds.

- **A count window** keeps the last N results. It is simple, and its reaction time depends on how often
  you probe.
- **A time window** keeps the results of the last T seconds. The lab's controller uses one: `probe:
  {every: 0.1, window: 10}` in its intent means ten probes a second, judged over the last 10 s, so about a
  hundred results per window.

Two numbers follow from the window, whichever kind it is, and they show why you cannot make a single window both ultra-fast and ultra-fine:

| Property | What sets it | Example: one probe a second |
|---|---|---|
| Loss resolution | one lost probe is 1/N of the window | 10 probes: steps of 10%; 100 probes: steps of 1% |
| Reaction time | how many bad results must enter before the statistic crosses the limit | a few seconds with 10; up to 100 s for a small change with 100 |

These pull against each other. A loss limit of 1% is meaningless in a window of ten: one lost probe is
already 10%. A window of a hundred notices a sudden problem slowly. A design can use two windows: a short
one for delay, which every probe measures, and a long one for loss, which needs many probes to resolve.

A large enough window is necessary, not sufficient. At 1% loss, the chance that a hundred probes all get
through is 0.99¹⁰⁰, about 37%: more than a third of such windows show no loss at all. Loss that small is
seen reliably only over many windows.

### Which statistic?

The window's results still have to become one number.

- **The average** (the mean) moves with every value, so one huge spike can push a good path over the
  limit. It also says nothing about how often the path is bad.
- **The median** ignores spikes until half the window is bad. It is calm and slow.
- **A percentile**, such as the 95th, says "95 of a hundred probes were at least this good". It notices a
  path that is often bad without reacting to one strange probe.

The Internet Protocol (IP) Performance Metrics (IPPM) definitions handle lost probes neatly. Request for Comments (RFC) 7679 §5.1 defines delay percentiles with lost packets "treated as infinitely large". The RFC states the rule without giving a reason. The effect is that a link that drops most packets cannot look fast on the few that arrive, because rising loss pushes the percentile up.

RFC 7679's example stream is 100 ms, 110 ms, a lost packet, 90 ms and 500 ms; the 50th percentile is 110 ms, since 90 and 100 are smaller and 500 and the lost one are larger. So a delay percentile also gets worse as loss rises, and one statistic covers both. `paths-reading-measurement` showed why RFC 5481 prefers an upper percentile of Packet Delay Variation (PDV) for service levels.

```show
title: Five probes, two statistics
text: Step through RFC 7679's example stream arriving at the far edge, then the two numbers a policy could judge it by.
simplifies: The five delays are RFC 7679 §5.1's example; a real window holds about a hundred.
stage:
  nodes:
    br1: {at: [150, 200], label: branch edge}
    hq: {at: [850, 200], label: head office edge}
  links:
    - {br1-hq: tunnel}
tables:
  "the window":
    columns: [probe, one-way delay]
    rows: []
  "the statistics":
    columns: [statistic, value]
    rows: []
simulate:
  - caption: Probes 1 and 2 arrive after 100 ms and 110 ms.
    send:
      - {path: [br1, hq], label: "probe 1", color: "#1c7ed6"}
      - {path: [br1, hq], label: "probe 2", color: "#1c7ed6", at: 0.4}
    tables: {"the window": {set: [["1", "100 ms"], ["2", "110 ms"]]}}
  - caption: Probe 3 never arrives. It has no delay at all, and RFC 7679 counts it as infinitely large.
    send:
      - {path: [br1, hq], label: "probe 3", color: "#c92a2a", drop: "lost"}
    tables: {"the window": {set: [["3", "lost (∞)"]]}}
  - caption: Probe 4 takes 90 ms; probe 5 hits a queue and takes 500 ms.
    send:
      - {path: [br1, hq], label: "probe 4", color: "#1c7ed6"}
      - {path: [br1, hq], label: "probe 5", color: "#e8590c", at: 0.4}
    tables: {"the window": {set: [["4", "90 ms"], ["5", "500 ms"]]}}
  - caption: "The mean of the four answers is (100 + 110 + 90 + 500) / 4 = 200 ms. It skips the lost probe and is pulled up by the one spike."
    tables: {"the statistics": {set: [["mean of answers", "200 ms"]]}}
  - caption: "The median sorts all five, 90, 100, 110, 500, ∞, and takes the middle: 110 ms. The policy sees typical delay, and the lost probe still counts as bad."
    tables: {"the statistics": {set: [["median (RFC 7679)", "110 ms"]]}}
```

### Percentiles against averages in a policy

The difference matters most for voice, because a call suffers from its worst packets, not its typical
one. A jitter buffer at the receiver holds packets for a short, fixed time; a packet later than that is
as good as lost. Take a path where 90 of a hundred probes take 20 ms and ten take 200 ms, and a limit of
150 ms:

| Statistic | Value | Against 150 ms |
|---|---|---|
| mean | (90 × 20 + 10 × 200) / 100 = 38 ms | passes |
| 95th percentile | 200 ms (the 95th value in order is one of the slow ten) | fails |

The mean says the path is fine. One packet in ten arrives too late to play, and the percentile says so. A
mean is still useful where only the total matters, such as how long a bulk transfer takes. Write the
statistic into the limit, not only the number: "delay 150 ms" means nothing until you say of what.

<details class="deeper"><summary>Going deeper: what the lab's controller computes</summary>

The lab's `sdwan_policy.py` (in `labs/sdwan-paths/steer/configs/`) is short enough to read, and it uses
the simplest choices, so you can see their effects:

- **The window** is the last `window` seconds (10) of each probe stream. There is one stream per tunnel
  and class mark (a Differentiated Services Code Point, DSCP: 46 for voice, 0 for the rest).
- **Loss** is lost probes over probes in the window, in percent. A probe whose answer hasn't come yet
  counts as lost, way unknown, and a stream with no probes at all counts as 100% loss.
- **Delay** is the plain mean of the window's one-way delays.
- **Jitter** is the mean of the absolute differences between consecutive delays: how much the delay
  changed from one probe to the next. That is neither RFC 3550's smoothed estimate (which moves 1/16 of
  the way toward each new difference) nor RFC 5481's PDV. A jitter figure means something only with its
  formula, so compare the lab's numbers only with each other.
- **Direction:** an edge judges only the direction it sends in (T2 − T1, and the losses on the way
  there), because that is the only direction it can steer. The far edge judges the other.
- The controller decides nothing for a class until every stream has at least five probes.

Because delay is a mean, one 500 ms probe among a hundred 1 ms ones adds about 5 ms, and a path that is
bad one probe in twenty can pass a delay limit. The labs' faults are loss, which the window counts
exactly, so the mean doesn't hide them there.

</details>

```quiz
question: "A metered link is probed once a second, judged over a 10 s window, and voice's loss limit is 1%. What does one lost probe do?"
choices:
  - text: "It makes the link look 10% lossy, which breaks the 1% limit: the window is too coarse for the limit"
    correct: true
    why: "Ten probes resolve loss in steps of 10%. Either probe more, judge over a longer window, or accept that one loss reads as 10%."
  - text: "Nothing until a second probe is lost"
    why: "The limit is compared with the window's percentage: 1 of 10 is 10%, already over 1%."
  - text: "It counts as 1% loss, exactly on the limit"
    why: "That would need a hundred probes in the window. Here there are ten."
```

```quiz
question: "A path's delay probes: 95 at 10 ms, 5 at 300 ms. Voice's limit is 150 ms. Which statistic lets voice stay, and is that right?"
choices:
  - text: "The mean, 24.5 ms, passes; a 99th percentile, 300 ms, fails. For voice the percentile is closer to what the call hears, since one packet in twenty arrives too late"
    correct: true
    why: "(95 × 10 + 5 × 300) / 100 = 24.5 ms. The mean hides a tail that a jitter buffer can't."
  - text: "The median, 300 ms, fails"
    why: "The median is the middle value, 10 ms here: most probes are fast."
  - text: "All statistics agree, since the limit is the same"
    why: "The limit is the same; the number compared with it is not."
```

## Thresholds and hysteresis

**The problem.** Real WAN links rarely jump cleanly from 0% loss to 100% dead. More often a degraded circuit hovers right around the limit—say, 1.8% to 2.2% loss—or suffers short bursts every few seconds. With a single limit for both leaving and returning, ordinary sampling noise pushes the window above the line, then below it, then above it again: bad, good, bad, good. Every switch disturbs active flows and forces endpoints to adapt to a new delay.

**What it buys us, and why two thresholds work.** The cure is called **hysteresis**: one limit to leave a path, and a stricter one to come back. As an everyday analogy (the lesson's, not a standard's), a heating thermostat is built with a gap between its switch-on and switch-off temperatures so the burner does not chatter, and hysteresis builds a quiet deadband between leaving and returning. It uses two thresholds plus a timer, each with a distinct job:

- **Leave threshold**: move the class away when the preferred path is worse than this.
- **Return threshold**: a stricter value the path must be better than before the class comes back.
- **Hold time**: how long the path must stay better than the return threshold.

An example policy for voice: leave the private Wide Area
Network (WAN) when loss in the window exceeds 2%, and come back only when loss has stayed under 0.5% for 60
seconds. A path that hovers around 1.5% loss never triggers a move. A path that fails and recovers brings
voice back once, after a minute, not every few seconds.

```mermaid
stateDiagram-v2
  direction LR
  preferred: on the preferred path
  fallback: on the fallback path
  waiting: on the fallback, preferred looks good
  preferred --> fallback: worse than the leave threshold
  fallback --> waiting: better than the return threshold
  waiting --> fallback: worse again before the hold time ends
  waiting --> preferred: hold time passed
```

```show
title: The same lossy path without and with hysteresis
text: Step through voice on a private WAN whose loss wanders around the limit, first with one threshold, then with two and a hold time.
simplifies: Loss values per window are the example's; the decision is shown once per step, not once per probe.
stage:
  nodes:
    br1: {at: [120, 210], label: branch edge}
    mpls: {at: [500, 70], label: private WAN}
    inet: {at: [500, 350], label: broadband}
    hq: {at: [880, 210], label: head office}
  links:
    - {br1-mpls: tunnel}
    - {mpls-hq: tunnel}
    - {br1-inet: tunnel}
    - {inet-hq: tunnel}
simulate:
  - caption: "One threshold, 2%. The private WAN's window shows 3% loss, so voice moves to broadband."
    send:
      - {path: [br1, inet, hq], label: voice, color: "#e8590c"}
    ports: {br1:mpls: {text: loss 3%, tone: bad}}
  - caption: "The next window shows 1.5%, under the threshold, so voice moves straight back."
    send:
      - {path: [br1, mpls, hq], label: voice, color: "#e8590c"}
    ports: {br1:mpls: {text: loss 1.5%, tone: warn}}
  - caption: "Then 2.5%, and voice leaves again. Two moves in two windows: this is flapping, and each move can cost the call a burst of late packets."
    send:
      - {path: [br1, inet, hq], label: voice, color: "#c92a2a"}
    ports: {br1:mpls: {text: loss 2.5%, tone: bad}}
  - caption: "Now with hysteresis: leave above 2%, return only below 0.5% held for 60 s. The 1.5% window no longer brings voice back."
    send:
      - {path: [br1, inet, hq], label: "voice stays", color: "#2b8a3e"}
    ports: {br1:mpls: {text: loss 1.5%, tone: warn}}
  - caption: "The private WAN recovers to 0.2% and stays there. After 60 s voice returns, once, and stays."
    send:
      - {path: [br1, mpls, hq], label: "voice returns", color: "#2b8a3e"}
    ports: {br1:mpls: {text: 0.2% for 60 s, tone: ok}}
```

What hysteresis costs is time on the fallback. Voice stays on broadband for at least the hold time after the
private WAN has recovered. That is fine when broadband is good, and a reason to keep the hold time short
when the fallback is a metered link. As `paths-primer` noted from the Border Gateway Protocol (BGP) route flap damping story (RFC 2439,
RFC 7196), damping that is too strong becomes a fault of its own.

In `paths-steer-hysteresis` you measure both sides of the trade. Voice's intent is `leave: {delay: 150,
jitter: 40, loss: 1}`, `return: {loss: 0}` and `hold: 30`, and the private WAN loses 3% in 15-second
bursts. With one threshold the controller logged six moves in 73 seconds.

With the return limit and the
hold, voice left once at the next burst and then made no move while the bursts went on; when they stopped at 10:03:24 voice came back once, at
10:04:00: up to 10 s for the window to forget the last lost probe, the 30 s hold, then the next round.

Products give the same knob other names: a dampening period, a hold-down, or a long default window, as in
the Cisco example quoted in `paths-primer`.

<details class="deeper"><summary>Going deeper: the lab's rules, line by line</summary>

`decide()` in `sdwan_policy.py` runs once per class per round:

1. **Return limits are the leave limits made stricter.** The class's `return` values are written over its
   `leave` values, so `return: {loss: 0}` with the leave limits above means: delay at most 150 ms, jitter at
   most 40 ms, and no lost probe. A return limit only ever adds strictness; a path that would be left at
   once can never win the class back. (Replacing the leave limits instead would let a clean but slow path
   win voice back on loss alone and be left again at the next round: a flap through the gap.)
2. For every path ahead of the current one in `prefer`, it remembers since when that path has met the
   return limits, and forgets the moment it doesn't.
3. If the current path breaks a leave limit, the class takes the first other path in the list that meets
   the leave limits, at once. Leaving is never held.
4. If the current path is fine, the class moves back to a better path only when that path has met the
   return limits for `hold` seconds.
5. "Meets" means at most the limit: `loss: 1` passes at exactly 1%.

</details>

```quiz
question: "Why does a policy with separate leave and return thresholds stop flapping?"
choices:
  - text: "A path hovering between the two thresholds neither triggers a move away nor qualifies for a move back"
    correct: true
    why: "The class stays where it is until the path is clearly bad, or clearly good for the whole hold time."
  - text: "It measures the path more often"
    why: "Thresholds don't change the probe rate; they change what the edge does with the results."
  - text: "It averages the two thresholds into one"
    why: "That would be a single threshold again, and the path would flap around it."
```

```quiz
question: "Window 10 s, return loss 0, hold 30 s, one round every 2 s. A loss fault ends at 12:00:00. When should you expect voice back on the private WAN?"
choices:
  - text: "Between about 12:00:30 and 12:00:42: up to 10 s until the last lost probe leaves the window, then 30 s clean, then the next round"
    correct: true
    why: "The hold counts from the first clean window, not from the fault's end. The lab's run came back 36 s after the fault ended."
  - text: "At 12:00:10, when the window is clean"
    why: "A clean window starts the hold; the hold must pass before the move."
  - text: "At 12:00:00, since the fault is over"
    why: "The controller only knows what the probes say, and the window still holds the lost ones."
```

## Preference lists, and when nothing passes

**Why ordered lists instead of "always pick the fastest".** It is tempting to tell an edge to simply send every class over whichever path has the lowest delay right now. That is the lab's design reasoning, not a standard's: two healthy links at 18 ms and 20 ms could swap first place all afternoon, and cheap bulk traffic could end up on an expensive private line.

Instead, each class gets an ordered list of paths and a service level, for example voice: private WAN, then broadband, then the mobile link. The edge walks the list and takes the first path that meets the class's limits. It does not pick the path with the best numbers: a path lower in the list with half the delay stays unused while the first one passes. Two classes can walk the same paths in different orders: backups might prefer broadband, because it is cheaper and has room.

When no path passes, the policy must still say something. `wan-reading-sd-wan` listed one product's answers:
use any tunnel, drop the traffic, use named backups, or take the least bad path. Two design rules hold
whatever the product offers:

- **"Least bad" needs a margin.** If two failing paths swap places every window, the class flaps between
  them. Compare with a margin, or keep the current path unless the other is clearly better.
- **Security limits beat performance limits.** A class that must stay encrypted or inspected is never
  allowed onto a path that skips that, however good the path's numbers are.

The lab's controller takes the least lossy path, with no margin, and `paths-steer-duplication` shows what
that does when both wired paths lose about 5%.

```show
title: Least bad, without a margin
text: Step through the controller's log while both of br1's wired paths lose 5% and neither meets voice's 1% limit.
simplifies: Five lines of the log and the voice and bulk lines of the report; the LTE tunnel is not in voice's list in this run.
scene:
  type: terminal
  host: "root@ctl"
  prompt: "#"
  from: "paths-steer-duplication, sdwan-ctl on ctl, run on Dec 24"
simulate:
  - caption: Every move ends in "no path meets the limits". The controller takes whichever path's window lost less, and the two take turns.
    run:
      cmd: sdwan-ctl log | tail -5
      out: |
        15:49:09 br1 voice: mpls -> inet (mpls: loss 4.3 % > 1 %; no path meets the limits)
        15:49:16 br1 voice: inet -> mpls (inet: loss 5.3 % > 1 %; no path meets the limits)
        15:49:18 br1 voice: mpls -> inet (mpls: loss 8.2 % > 1 %; no path meets the limits)
        15:49:20 br1 bulk: mpls -> inet (mpls: loss 6.2 % > 5 %; no path meets the limits)
        15:49:22 br1 voice: inet -> mpls (inet: loss 7.3 % > 1 %; no path meets the limits)
      hl: {"no path meets the limits": bad}
  - caption: The report counts the result. Voice moved eight times in a minute between two equally bad paths, which gains nothing and costs a burst of reordering each time.
    run:
      cmd: sdwan-ctl paths br1 | tail -2
      out: |
          class bulk: via inet, 4 moves in the last 60 s
          class voice: via mpls, 8 moves in the last 60 s
      hl: {"8 moves": bad}
```

In that lab the flapping does no harm, because every voice packet is also copied down the other path.
Without duplication, a margin would have kept voice still: move only if the other path is, say, two
points less lossy.

```quiz
question: "Both paths lose about 5% and the controller moves voice eight times a minute between them. Which change stops the moves without hiding a real recovery?"
choices:
  - text: "When nothing meets the limits, keep the current path unless another is less lossy by more than a margin, for example two points"
    correct: true
    why: "Samples of two equal paths take turns being lower. A margin ignores those swaps and still moves to a path that is clearly better."
  - text: "Raise voice's leave limit to 10%"
    why: "Then voice stays on a path losing 9%, which a call hears. The limit is right; the tie-break is the problem."
  - text: "Probe less often, so the numbers change less"
    why: "Fewer probes make the numbers coarser and noisier, which makes the swaps more likely, not less."
```

## Metered transports: the last resort

A branch often has a third way out: a mobile router on Long-Term Evolution (LTE). It installs anywhere, its
delay varies more than a wired line's, and it can be billed by volume. A policy might use it only when
the wired paths can't carry a class, and only for the classes that matter (voice, point of sale), never
for backups. Two tools do that: put the metered link last in each list that may use it, and leave it out
of every other list.

The lab's controller treats a transport marked `metered` like this:

| What | Normal transport | Metered |
|---|---|---|
| probes | ten a second per class mark | one a second (`metered_every`) |
| when it is chosen | when nothing ahead of it in the class's list meets the limits, and it does | the same: last in the list, it is taken whenever nothing ahead of it meets the limits |
| when nothing meets the limits | the least lossy path | taken only if every other path in the list is dead |
| who may use it | every class that lists it | the same: a class that doesn't list it never uses it |

So the metered link is not kept for total failure. If the private WAN is dead and broadband loses 3%,
voice goes to LTE as long as LTE meets voice's limits. `paths-steer-three-transports` builds this, cuts the
private line, then degrades broadband, to show the order.

```show
title: Voice on LTE, and off it again
text: Step through br1's probes and the controller's log with the private WAN dead and broadband losing 10%.
simplifies: Trimmed to br1's voice lines; voice's list is [mpls, inet, lte] and bulk's is [inet, mpls].
scene:
  type: terminal
  host: "root@ctl"
  prompt: "#"
  from: "paths-steer-three-transports, sdwan-ctl on ctl, run on Dec 24"
simulate:
  - caption: Broadband's voice probes lose 5.2%. Nothing ahead of LTE meets voice's 1%, and LTE does, so voice goes there.
    run:
      cmd: sdwan-ctl log | tail -2
      out: |
        09:53:25 br1 voice: inet -> lte (inet: loss 5.2 % > 1 %)
      hl: {"inet -> lte": warn}
  - caption: 17 seconds later one of the ten LTE probes in the window is lost. That reads as 10%, and now no path meets the limits.
    run:
      cmd: ""
      out: |
        09:53:42 br1 voice: lte -> inet (lte: loss 10 % > 1 %; no path meets the limits)
      hl: {"no path meets the limits": bad}
  - caption: The last resort takes the least lossy path that isn't metered while one is alive. Broadband at 8.4% wins, so voice ends on a lossy line while LTE was nearly clean.
    run:
      cmd: sdwan-ctl paths br1
      out: |
          tunnel   dscp loss % delay ms jitter ms   (from this site toward the far end)
          wgi-hq     46    8.4     1.36      1.17
          wgl-hq     46     10     0.86       0.8
          wgm-hq     46    100        -         -
          class voice: via inet, 2 moves in the last 60 s
      hl: {"8.4": warn, "wgl-hq     46     10": bad}
```

The run shows the price of cheap probing: ten probes per window make one lost probe look like 10% loss.
When voice depends on LTE, a longer window for it, or a faster probe rate while it carries traffic, would
tell "one unlucky probe" from "lossy".

<details class="deeper"><summary>Going deeper: the last resort, and routes over the metered link</summary>

`last_resort()` in `sdwan_policy.py` is three lines. It keeps the paths in the class's list that are
alive (loss under 100%), drops the metered ones if any unmetered path is alive, and returns the least
lossy of the rest, ties broken by list order. That is why the run above left LTE at 10% for broadband
at 8.4%: broadband was alive and unmetered.

Classes are not the only traffic. Packets in no class follow the routes BGP learns over the tunnels, so
the controller also gives every route learned over a metered tunnel a BGP local preference of 50
(route-map `METERED`), below the default of 100. BGP prefers the highest local preference, so those
routes are used only when no other route to the destination is left.

</details>

Probing a metered link costs data too, and the arithmetic is worth doing once. A Simple Two-way Active Measurement Protocol
(STAMP) base packet is 44 octets (RFC 8762). With its User Datagram Protocol (UDP) header (8 octets) and
Internet Protocol version 4 (IPv4) header (20 octets) it is a 72-octet packet.

Inside a WireGuard tunnel, the inner packet is padded to a multiple of 16 (80 octets), WireGuard adds its
16-octet header and 16-octet tag, and the outer IPv4 and UDP headers add 28: 140 octets on the wire, and the
reply is the same size. At one probe a second:

| | Per direction | Both directions |
|---|---|---|
| Per day | 140 × 86,400 ≈ 12.1 MB | ≈ 24.2 MB |
| Per 30 days | ≈ 363 MB | ≈ 726 MB |

That is for one probe stream. The lab probes each tunnel once per class mark (voice's 46 and 0 for the
rest), so its LTE link carries two streams: about 1.45 GB of probes in 30 days. The trade-off is plain:
probe less often (and know less about the link the moment you need it), or pay for the data. A design can
probe a metered link slowly while it is idle and faster once traffic is on it.

```quiz
question: "Voice's list is [mpls, inet, lte] with LTE metered. The private WAN is dead, broadband loses 3%, LTE is clean. Voice's loss limit is 1%. Where does voice go in the lab?"
choices:
  - text: "LTE: nothing ahead of it meets the limits and LTE does, so it is the first path in the list that passes"
    correct: true
    why: "Metered changes the probe rate and the no-path-passes rule, not the walk down the list."
  - text: "Broadband, because LTE is used only when every other path is dead"
    why: "That rule applies only when no path meets the limits. Here LTE does."
  - text: "Nowhere: the class waits for the private WAN"
    why: "The controller always picks a path; a dead one is never kept."
```

```quiz
question: "A branch's LTE plan includes 1 GB a month. The edge probes it once a second for three class marks, 140 octets each way. Does probing alone fit?"
choices:
  - text: "No: about 726 MB per stream in 30 days, so three streams use about 2.2 GB before any traffic"
    correct: true
    why: "140 × 2 × 86,400 × 30 ≈ 726 MB per stream. Probe fewer marks or less often on that link, or buy a bigger plan."
  - text: "Yes, probes are a few kilobytes a day"
    why: "One probe and its answer are 280 octets; 86,400 a day add up to about 24 MB per stream."
  - text: "Yes, if the tunnel compresses them"
    why: "WireGuard doesn't compress; encrypted data doesn't compress anyway."
```

## Steering flows, not packets

**The problem.** `paths-primer` showed why an edge steers whole flows: packets of one flow sprayed across paths with different delays arrive out of order, and the Transmission Control Protocol (TCP) treats that as loss—while fluctuating Path Maximum Transmission Units (MTUs) and scattered diagnostic probes compound the trouble (RFC 2991 §2).

Per-flow steering solves steady-state spraying, yet a class's decision still changes when a brownout hits, and when it does, every packet of the class follows the new route at once. That includes flows already running: a download halfway through, a remote desktop session, a call.

Moving a running flow is sometimes right and sometimes harmful.

- **Right:** the old path is dead or terrible. A call on a path losing 10% is better moved, and a flow on a
  dead tunnel has to move or end.
- **Harmful:** the old path is only slightly worse than the new limit. A bulk download that moves sees a jump
  in delay, a burst of reordering at the switch, and gains little.

**What it buys us, and the trade-off.** **Flow stickiness** keeps existing flows on the path where they started and sends only new flows to the new choice, eliminating mid-flow reordering and asymmetric firewall drops during routine policy shifts. The trade-off is that a stuck flow will stay on its original path even if that path worsens further, so the edge still needs an override to flush marks when a tunnel dies completely.

Linux builds stickiness from three cooperating parts, each doing one job:

- **conntrack**, the kernel's connection tracking, keeps an entry for each connection, and an entry can carry
  a **connection mark** (nftables calls it `ct mark`).
- Each packet can carry a **packet mark** (`meta mark` in nftables, `fwmark` in `ip rule`), which exists only
  inside the box while the packet is handled.
- `ip rule` can match the packet mark and send the packet to a routing table: one table per path.

```mermaid
flowchart TB
  p[packet arrives from the LAN] --> q{connection already<br/>has a mark?}
  q -- yes --> r[copy the connection mark<br/>to the packet]
  q -- no --> c[classify, pick the path<br/>the policy chooses now]
  c --> s[set the packet mark,<br/>save it in the connection]
  r --> t["ip rule: this mark → this path's table"]
  s --> t
  t --> o[out of that path's tunnel]
```

The nftables manual's own example of saving the mark is `ct mark set meta mark`, "save packet nfmark in
conntrack". The reverse, copying the connection's mark onto each later packet, makes those packets follow
the first one. The policy then changes only which mark new connections get. To move the old flows as well
(when their path dies), the edge clears or rewrites their connection marks. `paths-steer-sticky-flows`
builds both kinds of spreading and shows a running transfer staying put while the class moves.

```show
title: A path change with sticky flows
text: Step through a download that started on the private WAN, then a policy change that sends new flows to broadband.
simplifies: One branch edge and the head office; the mark values and the conntrack entry are shown as labels, not as kernel output.
stage:
  nodes:
    host: {at: [70, 210], kind: host, label: branch PC}
    br1: {at: [290, 210], label: branch edge}
    mpls: {at: [600, 70], label: private WAN}
    inet: {at: [600, 350], label: broadband}
    hq: {at: [920, 210], label: head office}
  links:
    - {host-br1: LAN}
    - {br1-mpls: tunnel}
    - {mpls-hq: tunnel}
    - {br1-inet: tunnel}
    - {inet-hq: tunnel}
simulate:
  - caption: A download starts. Its first packet has no connection mark, so the edge picks the current choice, the private WAN, and saves mark 1 in the connection.
    send:
      - {path: [host, br1, mpls, hq], label: "download, mark 1", color: "#e8590c"}
    ports: {br1:host: {text: ct mark 1, tone: ok}}
  - caption: The policy now prefers broadband for this class. The download's later packets copy mark 1 from their connection and keep the private WAN.
    send:
      - {path: [host, br1, mpls, hq], label: "same download", color: "#e8590c"}
  - caption: A new connection has no mark yet, so it gets the new choice, mark 2, and goes over broadband.
    send:
      - {path: [host, br1, inet, hq], label: "new flow, mark 2", color: "#2b8a3e"}
  - caption: Old flows finish where they started and new ones use the new path. No packet of the running download was reordered by the change.
    send:
      - {path: [host, br1, mpls, hq], label: "download ends", color: "#e8590c"}
      - {path: [host, br1, inet, hq], label: "new flows", color: "#2b8a3e"}
```

The reply direction needs the same care. The far edge decides for the packets it sends, so a sticky flow
in one direction can still change path in the other unless both edges keep marks, or the far edge sends
replies back the way requests came. `wan-reading-sd-wan` showed the asymmetry this causes.

```quiz
question: "With connection marks, what happens to a running download when the policy switches its class to another path?"
choices:
  - text: "It stays on its original path; only new connections take the new one"
    correct: true
    why: "Later packets copy the mark saved in their connection, and `ip rule` sends that mark to the old path's table."
  - text: "It moves at once, like every other packet of the class"
    why: "That is what happens without stickiness, when the class's table is simply pointed at the new tunnel."
  - text: "It is reset and must start again"
    why: "Nothing resets the connection; the mark only chooses a routing table."
```

## Duplication and forward error correction

Steering moves traffic away from loss after it is measured. Two techniques, duplication and forward error correction (FEC), try to hide loss as it happens.
Palo Alto Networks' SD-WAN, quoted below, offers both for real-time traffic.

### Duplication

**The problem and why this design.** Even a fast steering loop reacts only *after* a window of probes proves a path is bad—which can mean several seconds of choppy speech before voice moves. If both wired links are losing occasional packets at the same time, steering between them cannot escape the loss at all. Duplication sidesteps reaction time by sending every packet of a class down two tunnels at once and letting the far end keep the first copy.

RFC 7198 describes duplication for the Real-time Transport Protocol (RTP): the receiver identifies copies by their headers, for example "SSRC and sequence number" (SSRC is the synchronization source, the stream's identifier), and suppresses the duplicates. Its case for it is loss that isn't caused by congestion, such as a link failure or a flapping interface: then "the probability that two copies of the same packet are lost ... is quite small". Its cost is stated just as clearly: "a comparatively high overhead in terms of bandwidth, since everything is sent twice".

RFC 7198 §7 is blunt about the boundary: RTP duplication **MUST NOT** be used when congestion is the primary cause of packet loss, because duplicating a stream onto an already full link only makes congestion worse. It belongs on managed networks with spare capacity, protecting critical streams against temporary link or element failures rather than overloaded pipes.

Product guides, taking two vendors as examples, say much the same. Cisco's Catalyst SD-WAN packet duplication sends copies "over another active
IPsec tunnel" (IPsec is Internet Protocol Security), needs at least two overlay tunnels between the edge routers, is "intended for use with critical
applications or critical traffic", and Cisco's guide says "Enabling this feature for all traffic types is
not recommended" because of the extra CPU load. In Cisco's own lab test (edge software release 17.15.3a,
duplicating all traffic), the router's central processing unit (CPU) use "went up by about 10%".

Palo Alto Networks describes
duplication as "a complete duplication of an application session from one tunnel to a second tunnel" that
"requires more resources than FEC".

```show
title: Duplicated voice survives loss on one path
text: Step through voice sent down both tunnels while the private WAN drops a packet.
simplifies: Both copies are drawn arriving together; in reality the slower path's copy arrives later and is the one discarded.
stage:
  nodes:
    br1: {at: [120, 210], label: branch edge}
    mpls: {at: [500, 70], label: private WAN}
    inet: {at: [500, 350], label: broadband}
    hq: {at: [880, 210], label: head office edge}
  links:
    - {br1-mpls: tunnel 1}
    - {mpls-hq: tunnel 1}
    - {br1-inet: tunnel 2}
    - {inet-hq: tunnel 2}
simulate:
  - caption: Voice packet 41 leaves on both tunnels.
    send:
      - {path: [br1, mpls, hq], label: "packet 41", color: "#e8590c"}
      - {path: [br1, inet, hq], label: "packet 41 copy", color: "#e8590c"}
  - caption: Packet 42 is lost on the private WAN. Its copy on broadband arrives.
    send:
      - {path: [br1, mpls, hq], label: "packet 42", color: "#e8590c", drop: "lost"}
      - {path: [br1, inet, hq], label: "packet 42 copy", color: "#2b8a3e"}
  - caption: The far end keeps the first copy of each sequence number and discards the second. The call hears no gap, and voice used twice its bandwidth all along.
    ports: {hq:inet: {text: duplicates dropped, tone: ok}}
```

The arithmetic behind "quite small": if two paths lose packets independently, 5% each, a packet is lost
only when both copies are, 5% × 5% = 0.25%. In `paths-steer-duplication` a call over two paths losing 5%
each lost nothing with duplication on: the phone counted `pkt loss=0` and dropped 1556 copies (46.8% of what
it received). Without duplication the same call lost 81 packets, 4.0%.

### Forward error correction

**Why XOR parity instead of 100% duplication or heavier codes.** Sending every packet twice costs 100% extra bandwidth and requires a second tunnel. Forward error correction (FEC) sends extra parity data on the same path instead of whole copies.

RFC 5109 defines a generic FEC format for RTP built on exclusive-or (XOR) parity, and RFC 6363 is the framework for such schemes. RFC 5109 says retransmission is generally not a valid option for real-time applications, so FEC is the better recovery method, and that with parity FEC the payload data are unaltered, so media still flows between hosts that did not implement it (§1). It does not say why XOR was chosen over heavier codes. RFC 7198 notes that duplication is low in processing overhead.

XOR compares two values bit by bit and gives 1 where they differ. Its useful property: XOR any two of A, B and A XOR B, and you get the third. So one parity packet built from a group of packets can rebuild any one packet of the group that goes missing.

```show
title: One parity packet rebuilds a lost one
text: Step through two voice packets and their parity packet crossing one tunnel, with one packet lost.
simplifies: One byte stands for each packet's contents; RFC 5109 computes the parity over whole payloads and some header fields the same way.
stage:
  nodes:
    br1: {at: [150, 200], label: branch edge}
    hq: {at: [850, 200], label: head office edge}
  links:
    - {br1-hq: tunnel}
tables:
  "at the receiver":
    columns: [packet, contents]
    rows: []
simulate:
  - caption: "The sender computes the parity of packets A (0x5A) and B (0x3C): 0x5A XOR 0x3C = 0x66, and sends all three."
    send:
      - {path: [br1, hq], label: "A 0x5A", color: "#1c7ed6"}
    tables: {"at the receiver": {set: [["A", "0x5A"]]}}
  - caption: Packet B is lost on the way.
    send:
      - {path: [br1, hq], label: "B 0x3C", color: "#1c7ed6", drop: "lost"}
  - caption: The parity packet arrives.
    send:
      - {path: [br1, hq], label: "parity 0x66", color: "#7048e8"}
    tables: {"at the receiver": {set: [["parity", "0x66"]]}}
  - caption: "The receiver computes A XOR parity: 0x5A XOR 0x66 = 0x3C. Packet B is rebuilt, for half again the bandwidth instead of twice."
    tables: {"at the receiver": {set: [["B (rebuilt)", "0x3C"]]}}
```

A product turns FEC on per application. Palo Alto Networks' Error Correction Profile is a public example
of the knobs:

- a **packet loss threshold** ("When packet loss exceeds this percentage, FEC or packet duplication is
  activated"), default 2% in PAN-OS, the firewalls' operating system
- a **correction ratio** from "10% (20:2)" to "50% (20:10)", default 10%: more parity repairs more loss and
  costs more bandwidth
- a **recovery duration**, the longest time the receiving firewall spends rebuilding lost packets, default
  1,000 ms

<details class="deeper"><summary>Going deeper: what parity can and can't repair</summary>

One XOR parity packet repairs one loss in its group, no more: lose two packets of the same group and
neither can be rebuilt. More parity per group repairs more, which is what a higher correction ratio buys.
Loss can come in bursts, several packets in a row, and a burst that falls inside one group defeats
it.

Rebuilding also waits: the receiver can't rebuild a packet before the parity arrives,
which is why a recovery time is a setting, and why that time must fit inside the voice jitter buffer to
help a call. Duplication has neither limit: each copy stands alone, so it survives a burst on one path as
long as the other path is clean, at the price of twice the bandwidth.

**Where the two standards came from.** RFC 7198 was published in April 2014 by Ali Begen of Cisco and Colin Perkins of the University of
Glasgow. Its abstract names the problem they had in mind: recovering from an unplanned network outage can be hard
because of "the potentially large number of missing packets", and duplicating packets into separate redundant streams is
one answer "that does not incur unbounded delay" ([RFC 7198](https://www.rfc-editor.org/rfc/rfc7198.html)).

RFC 2733, from December 1999 by Jonathan Rosenberg of dynamicsoft and Henning Schulzrinne of Columbia
University, defined a generic FEC payload format for RTP ([RFC 2733](https://www.rfc-editor.org/rfc/rfc2733.html)). RFC
5109, edited by Adam Li in December 2007, extended it and obsoleted RFC 2733 and RFC 3009, but its payload is not
backward compatible with them ([RFC 5109 §1](https://www.rfc-editor.org/rfc/rfc5109.html#section-1)).

</details>

### When they help and when they hurt

Both work best on loss that comes and goes on one path while another is clean. On a path that loses packets
because it is **full**, both add load to the link that is already overloaded, which is the opposite of what it
needs. Steering away is the answer there. Both also cost all the time they are on, which is why the
products above switch them on by a loss threshold and per application. `paths-steer-duplication` builds
duplication with nftables' `dup` statement and measures the call above.

```quiz
question: "Voice runs over two paths, each losing 2% at random, independently. With duplication on, about what share of voice packets is lost?"
choices:
  - text: "About 0.04%: a packet is lost only if both copies are, 2% × 2%"
    correct: true
    why: "Independent losses multiply. That is why duplication works so well against random loss, and why it fails when both paths share the cause."
  - text: "About 4%, since both paths lose 2%"
    why: "That would add the losses. A packet is lost only when both of its copies are."
  - text: "None at all"
    why: "Both copies can be lost; it is rare, not impossible."
```

```quiz
question: "A branch's second path is metered LTE. Voice sees occasional single lost packets on the private WAN. Which protection costs least on the metered link?"
choices:
  - text: "FEC on the private WAN: parity adds 10% to 50% on the same path, and nothing crosses LTE"
    correct: true
    why: "Duplication would send every voice packet over the metered link. Single scattered losses are what parity repairs well."
  - text: "Duplication onto LTE"
    why: "It works, and it doubles voice's bytes on the link you pay for by the gigabyte."
  - text: "Neither: steer voice to LTE"
    why: "Moving all of voice to the metered link costs more than either, for loss that parity can hide."
```

## Security lens

- **Fallback must not weaken protection.** Write which paths each class may use as an allow-list, and make
  "no path passes" end in a safe answer for classes that need encryption or inspection.
- **Duplication doubles exposure as well as bandwidth.** Every copy crosses a second provider. Both tunnels
  must be encrypted to the same standard, and a sensitive class duplicated onto a weaker path is a policy
  error.
- **Decision logs are evidence.** Log each move with its reason (which statistic, which threshold) and keep
  the conntrack view of a disputed flow: it is how you prove what the edge did and why.

## Summary

- A window trades noise against reaction time. One lost probe is 1/N of the window, so a 1% loss limit needs at least a hundred probes, while a longer window notices a problem later.
- The statistic is part of the limit. An average can hide a slow tail that a call hears, and a high percentile shows it.
- Separate leave and return thresholds with a hold time stop flapping. The cost is more time on the fallback after the first path has recovered.
- A class walks an ordered list of paths and takes the first one that meets its limits, not the one with the best numbers. When no path passes, "least bad" needs a margin, or the class flaps between two bad paths.
- A metered link goes last in the lists of the classes that may use it. Probing it costs data, and probing it less makes its numbers coarser.
- Connection marks keep running flows on the path where they started and send only new flows to the new choice. When a path dies, the edge has to clear or rewrite the marks that point at it.
- Duplication hides independent random loss at twice the bandwidth. Parity repairs one lost packet per group for less. Both make a full link worse.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Count window, time window | the last N results, or the results of the last T seconds | Windows |
| Percentile | the value that a given share of the probes was at least as good as | Which statistic? |
| Leave threshold | the limit that moves a class away from its path when it is broken | Thresholds and hysteresis |
| Return threshold | the stricter limit a path must meet before the class comes back | Thresholds and hysteresis |
| Hold time | how long a path must keep meeting the return threshold before the class comes back | Thresholds and hysteresis |
| Preference list | a class's paths in order; the first that meets the limits is used | Preference lists |
| Metered transport | a link billed by volume, probed slowly and placed last | Metered transports |
| Flow stickiness | existing flows keep their path, and only new flows take the new choice | Steering flows, not packets |
| Connection mark, packet mark | a mark kept in the kernel's entry for a connection, and one that lives only while a packet is handled | Steering flows, not packets |
| Duplication | sending every packet of a class down two tunnels and keeping the first copy | Duplication |
| Forward error correction (FEC) | sending extra parity data, from which the receiver rebuilds a lost packet | Forward error correction |

## Check your understanding

1. A policy uses a window of ten probes and a loss limit of 1%. What is wrong with it, and how would you fix
   it?

   <details class="deeper"><summary>Answer</summary>

   Ten probes resolve loss only in steps of 10%, so any single loss breaks a 1% limit. Use a longer window
   for loss (a hundred or more probes) and keep a short one for delay, or raise the loss limit to something
   the window can resolve.

   </details>

2. Voice leaves the private WAN above 2% loss and returns below 0.5% after a 60-second hold. Loss sits at
   1.5% for an hour. Where is voice?

   <details class="deeper"><summary>Answer</summary>

   Wherever it was when the loss settled at 1.5%. If it was on the private WAN, it stays (1.5% is under the
   leave threshold). If it was on broadband, it stays there (1.5% isn't under the return threshold). Either
   way it doesn't flap.

   </details>

3. With sticky flows, the private WAN tunnel goes completely dead. What must the edge do with the flows
   whose connection mark points at it?

   <details class="deeper"><summary>Answer</summary>

   Move them: clear or rewrite their connection marks so their packets follow the current choice.
   Stickiness is for keeping flows on a working path, not on a dead one.

   </details>

4. A branch's broadband loses 3% of packets every afternoon because it is full. Would duplicating voice
   onto it help?

   <details class="deeper"><summary>Answer</summary>

   Not much, and it adds load to a full link. Duplication helps against loss that isn't caused by
   congestion. Here the answer is to keep voice off the full path, or to shape and queue so voice is served
   first.

   </details>

## Where you'll see this

- `paths-steer-controller-loop`: the controller applies a class's limits from intent and pushes the choice.
- `paths-steer-hysteresis`: flaps per minute without hysteresis, then with a return threshold and a hold time.
- `paths-steer-sticky-flows`: a path change in the middle of a transfer, per packet and per flow.
- `paths-steer-three-transports`: an LTE link with a cost flag, at the end of voice's list.
- `paths-steer-duplication`: voice down two tunnels at once, and "least bad" between two lossy paths.
- `paths-troubleshooting`: three call-quality tickets on this module's network, worked from the controller's log, the edges' measurements and the packet counters.
- `firewall-inspection-asymmetry`: what a path change in one direction does to a stateful firewall.

## Reference

- [RFC 7679 §5.1](https://www.rfc-editor.org/rfc/rfc7679.html#section-5.1): One-way delay percentile, lost packets treated as infinitely large, the worked example
- [RFC 5481 §7.1](https://www.rfc-editor.org/rfc/rfc5481.html#section-7.1): PDV percentiles for service levels
- [RFC 3550 §6.4.1](https://www.rfc-editor.org/rfc/rfc3550.html#section-6.4.1): RTP's interarrival jitter estimate, smoothed by 1/16 (compared with the lab's formula)
- [RFC 8762 §4.2](https://www.rfc-editor.org/rfc/rfc8762.html#section-4.2): STAMP base packet, 44 octets (probe cost arithmetic)
- [WireGuard protocol](https://www.wireguard.com/protocol/): transport data message (16-octet header, padding to 16, 16-octet tag)
- [RFC 2439](https://www.rfc-editor.org/rfc/rfc2439.html) and [RFC 7196](https://www.rfc-editor.org/rfc/rfc7196.html): route flap damping and its over-damping lesson
- [RFC 2991 §2](https://www.rfc-editor.org/rfc/rfc2991.html#section-2): reordering from per-packet multipath
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): `ct mark`, `meta mark`, "save packet nfmark in conntrack", the `dup` statement
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): the `fwmark` selector
- [FRR PBR](https://docs.frrouting.org/en/latest/pbr.html): policy-based routing with `pbrd`
- [RFC 7198](https://www.rfc-editor.org/rfc/rfc7198.html): Begen and Perkins, Duplicating RTP Streams, April 2014; abstract (unplanned outages, many missing packets, no unbounded delay), §1 (non-congestive loss, bandwidth cost), §3 (duplicate suppression by SSRC and sequence number), §7 (congestion control: MUST NOT use when congestion causes loss)
- [RFC 5109](https://www.rfc-editor.org/rfc/rfc5109.html): Li (editor), RTP payload format for generic FEC, December 2007, obsoletes RFC 2733 and RFC 3009; §1 (extends them, payload not backward compatible with them, retransmission not valid for real-time, parity FEC leaves payload unaltered); [RFC 6363](https://www.rfc-editor.org/rfc/rfc6363.html): FEC framework
- [RFC 2733](https://www.rfc-editor.org/rfc/rfc2733.html): Rosenberg (dynamicsoft) and Schulzrinne (Columbia University), An RTP Payload Format for Generic Forward Error Correction, December 1999
- Cisco, [Configure Packet Duplication Using Policy Groups in SD-WAN](https://www.cisco.com/c/en/us/support/docs/routers/sd-wan/224679-configure-packet-duplication-using.html): at least two overlay tunnels, critical traffic only, about 10% more CPU in Cisco's lab test (edge release 17.15.3a)
- Palo Alto Networks, [Create an Error Correction Profile](https://docs.paloaltonetworks.com/sd-wan/3-0/sd-wan-admin/configure-sd-wan/configure-sd-wan-link-management-profiles/create-an-error-correction-profile): loss threshold (default 2), correction ratios 20:2 to 20:10 (default 20:2), recovery duration (default 1,000 ms), duplication from one tunnel to a second
- The lab's `sdwan_policy.py` (`labs/sdwan-paths/steer/configs/edge-init.sh`): `summarize()`, `judged()`, `decide()`, `last_resort()`; the controller's `METERED` route-map (`configs/ctl.sh`)
- Lab runs of `paths-steer-hysteresis` (Dec 25), `paths-steer-three-transports` and `paths-steer-duplication` (Dec 24): every log line and count quoted above
