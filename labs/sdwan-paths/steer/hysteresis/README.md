# Hysteresis: a path that flaps, and a controller that waits

## Introduction

**What hysteresis is.** Two limits instead of one: a path is left when it crosses one limit, and taken back
only when it meets a stricter one, often for a set time as well. It is how a control loop stops reacting to
every small swing in its measurements.

**The problem it solves.** A loop with one limit moves traffic every time a measurement crosses it, in both
directions. On a path that hovers around the limit, or loses packets in short bursts, that means moving
voice again and again, and every move is a chance for a call to glitch.

**Where it came from.** Routing met this problem first: Border Gateway Protocol (BGP) route flap damping (Request for Comments (RFC) 2439, November 1998),
and its later retuning so that only very frequently flapping prefixes are damped (RFC 7196, May 2014). The
story of both is told in `paths-primer`.

**Where this lab fits.** This is the fourth lab of the `paths-steer` series in the Software-Defined Wide Area Network (SD-WAN) paths module, after
`paths-steer-controller-loop`, whose classes it keeps. The next lab, `paths-steer-sticky-flows`, keeps running
transfers where they are when a class moves.

## Before you start

- `paths-steer-controller-loop`: classes, the loop's round, and voice moving off a lossy private Wide Area Network (WAN).
- `paths-primer`: flapping, the way a nervous loop goes wrong, and hysteresis and hold times, which calm it.

## Scenario

The private WAN's provider has a fault that comes and goes: a few seconds of loss, then a few seconds of
nothing, all morning. Every burst crosses voice's limit and every quiet spell lets it back, so the controller
moves voice every few seconds. Each move is a chance for a call to glitch: the delay changes under the
far phone's jitter buffer at once, and packets still on the old path arrive out of order. Teach the
controller to wait.

Everything from the earlier labs is in place: the classes from `paths-steer-controller-loop`, the probes,
and a clean private WAN.

## Concepts for this lab

### Flapping

**The problem.** Real WAN faults rarely snap cleanly between 0% loss and a dead link. More often a degraded circuit hovers right around a threshold or drops packets in short bursts. A rule like "leave above 1% loss, come back when it's under" has only one threshold, so ordinary sampling variation makes the rule fire in both directions, again and again: that is **flapping**.

Each move costs something even when both paths are fine: packets in flight on the old path arrive after the new path's, the far end's jitter buffer sees a jump in delay, and sticky things like a firewall's flow state may have to start over.

### Two thresholds and a time

**Why leave fast, return slow.** As an analogy (not from a source), a room thermostat uses a deadband so the heater does not chatter every second; the cure separates leaving from returning. Leaving must stay immediate so calls escape a failing link right away; returning can wait until the primary path proves it is truly stable.

Routing protocols learned the same lesson in Border Gateway Protocol (BGP) route flap damping (Request for Comments (RFC) 2439). They also learned the cost of over-damping: damping severely penalized well-connected sites, because their topological richness amplifies the number of updates (RFC 7196). In a Software-Defined WAN (SD-WAN), too long a hold time traps traffic on a slower or metered fallback after recovery.

The cure has two parts, both in `paths-reading-policy`:

| Part | In the intent | Means |
|---|---|---|
| **hysteresis**: a stricter limit to come back than to leave | `return: {loss: 0}` | a path is left above 1% loss, but taken back only at 0% |
| **hold time** (hold-down): the stricter limit must hold for a time | `hold: 30` | and only after it has met that for 30 s in a row |

```yaml
  voice:
    match: {udp: 4000-4999}
    dscp: 46
    prefer: [mpls, inet]
    leave: {delay: 150, jitter: 40, loss: 1}    # one-way ms, ms, %
    return: {loss: 0}             # come back only to a path that loses nothing...
    hold: 30                      # ...for 30 s in a row
```

Leaving stays as quick as before: a path that breaks `leave` is left at the next round. Only coming back
waits. The rule in `sdwan_policy.py` is a few lines: for every better path than the current one, remember
since when it has met `return`; forget it the moment it doesn't; move back once that is `hold` seconds ago.

`return` names only what it makes stricter. Here it names loss, so delay and jitter come from `leave`: to win
voice back, the private WAN must lose nothing **and** stay within 150 ms delay and 40 ms jitter. A return rule
that judged loss alone would take voice back to a path with no loss and 200 ms of delay, only to leave it again
at the next round, since 200 ms breaks `leave`: a flap of its own. `decide()` lays `return`'s limits over
`leave`'s for that reason.

### `flaky`

The providers in this lab have a helper, `flaky IFACE LOSS SECONDS`, that turns `netem` loss on and off in
turns: `LOSS`% for `SECONDS`, then nothing for `SECONDS`, until `flaky stop`. It is a loop around `tc qdisc
replace` and `tc qdisc del`, which you used in `paths-steer-one-way`.

## Part 1: watch it flap

```show
title: Voice flaps with the bursts
text: Step through the controller's log while 3% loss comes and goes every 15 seconds.
simplifies: Four of the run's moves, without the lines from the last lab; times and limits are from the run.
scene:
  type: terminal
  host: "root@ctl"
  prompt: "#"
  from: "paths-steer-hysteresis, sdwan-ctl log on ctl, run on Dec 25"
simulate:
  - caption: A burst pushes br1's window past 1% loss, and voice leaves. 14 seconds later the window holds under 1% again, and voice goes back.
    run:
      cmd: sdwan-ctl log | grep "br1 voice"
      out: |
        09:57:07 br1 voice: mpls -> inet (mpls: loss 2 % > 1 %)
        09:57:21 br1 voice: inet -> mpls (mpls meets the limits again)
      hl: {"mpls -> inet": warn, "inet -> mpls": warn}
  - caption: The next burst does the same, 22 seconds on. Voice leaves and comes back ten seconds later.
    run:
      cmd: sdwan-ctl log | grep "br1 voice"
      out: |
        09:57:43 br1 voice: mpls -> inet (mpls: loss 3.1 % > 1 %)
        09:57:53 br1 voice: inet -> mpls (mpls meets the limits again)
      hl: {"mpls -> inet": warn, "inet -> mpls": warn}
  - caption: A minute on, the controller counts the moves.
    run:
      cmd: sdwan-ctl paths br1 | tail -1
      out: |
          class voice: via mpls, 4 moves in the last 60 s
      hl: {"4 moves": bad}
```

**Predict.** Loss comes for 15 s and goes for 15 s. With voice's single 1% limit, how many moves a minute
do you expect?

**Task 1.** On `mpls`, start the bursts toward `hq`:

```bash on:mpls
flaky eth1 3 15
```

```text
flaky: 3% loss on eth1 for 15 s, then none for 15 s, until 'flaky stop'
```

Leave it running. After a minute or so, on `ctl`:

```bash on:ctl
sdwan-ctl log | grep "br1 voice"
sdwan-ctl paths br1 | tail -2
```

```text
09:57:07 br1 voice: mpls -> inet (mpls: loss 2 % > 1 %)
09:57:21 br1 voice: inet -> mpls (mpls meets the limits again)
09:57:43 br1 voice: mpls -> inet (mpls: loss 3.1 % > 1 %)
09:57:53 br1 voice: inet -> mpls (mpls meets the limits again)
09:58:10 br1 voice: mpls -> inet (mpls: loss 3.1 % > 1 %)
09:58:20 br1 voice: inet -> mpls (mpls meets the limits again)
  class bulk: via inet, 0 moves in the last 60 s
  class voice: via mpls, 4 moves in the last 60 s
```

(Your log also has the moves from the last lab, and earlier ones of this lab, above these.)

### What happened

More than two moves a minute: six between 09:57:07 and 09:58:20, four of them in the last 60 s.

At 3% loss the ten-second window of a
hundred probes holds about three lost ones during a burst. So a burst is caught after a few lost probes, and
as soon as the window holds under 1% again, which can happen inside a burst when the losses happen to be spread out, voice goes back. `bulk` never moved: its
limit is 5%. The single threshold is the problem, not the measurements: they were right every time.

```quiz
question: "Why can voice move back to the private WAN in the middle of a loss burst?"
choices:
  - text: "Loss is random: for some seconds the ten-second window holds under 1% lost probes, which meets the single limit"
    correct: true
    why: "At 3% loss a window of a hundred probes holds anywhere from none to several. With one threshold, any dip under it moves voice back."
  - text: "The probes stop during a burst"
    why: "The probes run all the time; lost ones are counted as lost."
  - text: "flaky's bursts are shorter than the controller's round"
    why: "Bursts last 15 s and a round takes 2 s. The moves come from the window crossing 1% both ways."
```

## Part 2: a stricter way back, and a wait

```show
title: Leave quickly, come back slowly
text: Step through how voice's two rules treat the same bursts.
simplifies: The loss between bursts is drawn as a clean path; the rules are those in sdwan_policy.py.
start:
  ports: {mpls:eth1: {text: "flaky 3% / 15 s", tone: warn}}
simulate:
  - caption: A burst crosses voice's leave limit of 1%. br1's voice moves to the Internet tunnel at the next round, as before.
    send: [{path: [br1, inet, hq], label: "voice via wgi-hq", color: "#e8590c"}]
    ports: {mpls:eth1: {text: "3% loss", tone: bad}}
  - caption: The burst ends. The private WAN must now lose nothing (return) for 30 s in a row (hold) before voice comes back.
    send: [{path: [br1, inet, hq], label: "voice via wgi-hq", color: "#e8590c"}]
    ports: {mpls:eth1: {text: "clean: 15 s", tone: ok}}
  - caption: The next burst comes after 15 s, before the 30 s are up. The clock starts over, and voice stays on the Internet.
    send: [{path: [br1, inet, hq], label: "voice via wgi-hq", color: "#e8590c"}]
    ports: {mpls:eth1: {text: "3% loss", tone: bad}}
```

**Predict.** With `return: {loss: 0}` and `hold: 30`, and bursts every 30 s that last 15 s, when will voice
come back?

**Task 2.** On `ctl`, add the two lines from Concepts under `voice` in `/etc/sdwan/intent.yaml` (keep
`flaky` running on `mpls`) and publish:

```bash on:ctl
sdwan-ctl publish
```

```text
09:58:34 published version 3: topology hub-spoke, 2 sites, segments ['default']
```

Wait a minute and a half and look again:

```bash on:ctl
sdwan-ctl log | tail -2
sdwan-ctl paths br1 | tail -2
```

```text
09:58:34 published version 3: topology hub-spoke, 2 sites, segments ['default']
09:58:42 br1 voice: mpls -> inet (mpls: loss 2.1 % > 1 %)
  class bulk: via inet, 0 moves in the last 60 s
  class voice: via inet, 0 moves in the last 60 s
```

### What happened

Never, while the bursts go on: the private WAN is never clean for 30 s, because a burst comes every 30 s and
the ten-second window remembers each one for ten seconds after it ends. Voice stays on the Internet, which
meets all its limits, and the calls see no moves at all. That is the trade: voice is not on its first choice
for as long as the fault lasts, in return for no moves.

In this run voice was on the private WAN when the intent was published. The next burst moved it off eight
seconds later, under the same 1% leave limit, and that was its last move while the bursts went on: the log
ends there, and `sdwan-ctl paths` counts no moves in the last 60 s.

```quiz
question: "Why is voice's return limit stricter (0%) than its leave limit (1%)?"
choices:
  - text: "So a path whose loss sits around 1% can't make the rule fire both ways; only a clearly good path wins voice back"
    correct: true
    why: "Two thresholds leave a gap between them where nothing moves. That gap is hysteresis."
  - text: "So voice leaves sooner"
    why: "Leaving uses the leave limit, unchanged at 1%. Only coming back got stricter."
  - text: "Because the return direction of the path is measured separately"
    why: "return here means returning to a path, not the return direction. Both rules judge br1's forward direction."
```

## Part 3: the fault clears

```show
title: Voice comes home after 30 clean seconds
text: Step through the end of the fault in the controller's log.
simplifies: Only the lines about br1's voice; times are from the run.
scene:
  type: terminal
  host: "root@ctl"
  prompt: "#"
  from: "paths-steer-hysteresis, sdwan-ctl log on ctl, run on Dec 25"
simulate:
  - caption: flaky stops at 10:03:24. The window still remembers the last burst for up to ten seconds.
    run:
      cmd: "flaky stop"
      out: |
        flaky stopped
  - caption: 36 seconds later the private WAN has lost nothing for 30 s, and voice comes back. One move, instead of one every few seconds.
    run:
      cmd: sdwan-ctl log | tail -1
      out: |
        10:04:00 br1 voice: inet -> mpls (mpls meets the limits again for 30 s)
      hl: {"for 30 s": ok}
```

**Task 3.** On `mpls`, end the fault:

```bash on:mpls
flaky stop
```

Watch the log on `ctl` for the next minute:

```bash on:ctl
sdwan-ctl log | tail -1
sdwan-ctl paths br1 | tail -1
```

```text
10:04:00 br1 voice: inet -> mpls (mpls meets the limits again for 30 s)
  class voice: via mpls, 1 moves in the last 60 s
```

### What happened

The fault ended at 10:03:24 and voice came back at 10:04:00, 36 seconds later: up to 10 s for the window to
forget the last lost probe, then the 30 s hold, then the next round. A longer hold makes a flapping path wait
longer, and makes every recovery slower too. Which costs more depends on how often a path flaps and how much
a move hurts, which is why the hold is a setting and not a constant.

```quiz
question: "You set hold: 300. The private WAN recovers from a ten-minute outage. What happens?"
choices:
  - text: "Voice stays on the Internet for five more minutes after the private WAN is clean"
    correct: true
    why: "The hold applies to every return, not only to flapping paths. A long hold buys calm with slow recoveries."
  - text: "Voice moves back at once, since the outage was longer than the hold"
    why: "The hold counts clean time after the fault, not the length of the fault."
  - text: "Voice can't leave the private WAN for five minutes"
    why: "Leaving is never held: a path that breaks the leave limits is left at the next round."
```

## Explore: the hold against the bursts

The **Experiments** tab of the viewer (on the lab page, **⛶ Open the viewer**) has a run for this lab. Each
run publishes voice's hold time from the lever, starts `flaky` on `mpls` with the loss you pick, streams 80
seconds of voice-class traffic from `pc1`, and reads both `ctl`'s view of `br1` and `br1`'s voice counters.

1. Set the loss to 3% and the hold to 0, and run. Count the moves in the tiles and the lanes. **Pin** the run.
2. Run again with the hold at 30. `flaky`'s quiet spells last 10 s: will voice ever come back during the run?
3. Try 10 and 20. Which hold is the shortest that stops the flapping, and why that one, given a 10 s window
   and 10 s quiet spells?
4. **Reset** the levers when you're done: the hold goes back to 30 and `flaky` stops.

## Summary

- Flapping is a class moving away and back again and again. With one limit for both directions, ordinary variation in the measurements is enough to cause it.
- Each move costs a call something even when both paths are fine: the delay jumps, and packets from the old path arrive out of order.
- Leaving stays immediate. Coming back needs a stricter return limit, met for the whole hold time without a break.
- A return limit adds strictness to the leave limits and never replaces them, so a clean but slow path can't win voice back.
- With bursts of 3% loss and a single 1% limit, voice moved six times in 73 seconds, although every measurement was right.
- With a return limit of 0% loss and a hold of 30 s, voice left once and stayed on the Internet while the bursts went on.
- When the fault ended, voice came back 36 seconds later: the window had to forget the last loss, then the hold had to pass. A longer hold buys calm with slower recovery.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Flapping | a class moving back and forth because one threshold is crossed both ways | Flapping |
| Hysteresis | a stricter limit to come back than to leave, with a gap between them where nothing moves | Two thresholds and a time |
| Leave limit | the limit that moves a class off a path as soon as it is broken | Two thresholds and a time |
| Return limit | the stricter limit a better path must meet to win the class back | Two thresholds and a time |
| Hold time | how long the return limit must be met in a row before the class moves back | Two thresholds and a time |
| Over-damping | waiting so long that traffic is stuck on the fallback after recovery | Two thresholds and a time |

## Verify

```console
labctl check paths-steer-hysteresis
```

## Security lens

- An attacker who can cause short loss bursts on a path can make a single-threshold controller move traffic
  over and over, a cheap way to hurt calls without ever taking a link down. Hysteresis and a hold time limit
  what such bursts can do.
- `sdwan-ctl log` is the evidence: a class that moves several times a minute is worth an alarm in itself,
  whatever the cause.

## Further consideration

1. Flapping can also come from the controller's own moves: traffic moved onto a path loads it, the path
   gets worse, traffic moves away. How would you tell that apart from a flaky provider in the log?
2. Some products wait before leaving too (a path must break its limits for several rounds). What does that
   buy, and what does it cost voice?

## Reference

- [RFC 2439](https://www.rfc-editor.org/rfc/rfc2439.html) and [RFC 7196](https://www.rfc-editor.org/rfc/rfc7196.html): Border Gateway Protocol (BGP) route flap damping (Villamizar, Chandra and Govindan, November 1998; §1, instability contained at the border router; cutoff/reuse thresholds) and the over-damping lesson (May 2014; §1, well-connected sites penalized; §6, recommended parameters) (Introduction, Concepts)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): `loss`, which `flaky` turns on and off (Concepts)
- The lab's `sdwan_policy.py`: `decide()`, the leave and return rules and the hold (Concepts)
- A lab run on Dec 25 (dispatch-logs/20261225-015158): every log line above
