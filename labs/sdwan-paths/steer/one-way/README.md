# One way at a time: where ping blames the wrong side

## Introduction

**What this lab is about.** Measuring a path one direction at a time: the delay and the loss on the way
there, and separately on the way back. The Simple Two-way Active Measurement Protocol (STAMP) from the last lab gives both
directions from one exchange, where `ping` gives only their sum.

**The problem it solves.** A slow round trip says something is slow, not which way. On a real Wide Area Network (WAN) the two directions
can differ, and each end can only change the path its own packets take, so a decision made from the round
trip can move the wrong end's traffic.

**Where it came from.** The case for measuring each way, that the path back may differ from the path out and
that the two directions queue differently, goes back to the one-way delay metric of 1999, Request for Comments (RFC) 2679, which RFC 7679
replaced in 2016; `paths-reading-measurement` tells that story.

**Where this lab fits.** This is the second lab of the `paths-steer` series in the Software-Defined WAN (SD-WAN) paths module, after
`paths-steer-stamp`, which started the reflector. The next lab, `paths-steer-controller-loop`, hands each
edge's forward measurements to a controller.

## Before you start

- `paths-steer-stamp`: the Simple Two-way Active Measurement Protocol (STAMP) reflector on `hq`, the sender on `br1`, and the four timestamps.
- `paths-reading-measurement`: one-way delay and one-way loss (Request for Comments (RFC) 7679 and RFC 7680).
- The netem queueing discipline from the last lab: it delays or drops only what an interface sends.

## Scenario

Users at the branch say head office's file server feels slow, and the help desk's `ping` from `br1` agrees:
40 ms over the private Wide Area Network (WAN), where it used to be under one. Someone suggests moving the
branch's traffic to the Internet. Before anyone moves anything, find out which direction is slow, and who
can do something about it.

The last lab's 40 ms delay is still on `mpls`'s link toward `hq`. In this lab you move it to the other
direction, then swap it for packet loss.

## Concepts for this lab

### A round trip adds two directions up

**The problem.** `ping`'s time is the way there plus the way back. 40 ms there and 0.3 ms back gives the same round trip as 0.3 ms there and 40 ms back. RFC 7679 §1.1 explains why round-trip numbers mislead operators on real WANs: Internet routing is often asymmetric, and even on a symmetric link the forward and reverse queues carry different loads. From the round trip alone the two directions can't be told apart, and the difference matters to anyone who wants to act on it.

### An edge steers only what it sends

**Why each edge measures its own forward path.** `br1` decides which tunnel its own packets enter. It has no say over the tunnel `hq` puts its replies into: that is `hq`'s choice. So if the slow direction is `hq`→`br1`, a controller that reacts to round-trip delay gets the blame wrong—moving `br1`'s healthy outbound traffic onto a fallback link while `hq`'s slow replies stay untouched. Judging each edge's paths by that edge's **forward** direction, measured with STAMP, aligns the measurement with the control knob: `br1`'s own measurements say whether `br1` should move, and `hq`'s measurements toward `br1` say whether `hq` should.

### Lost on the way there, or on the way back

**The stateful reflector trade-off.** STAMP defines two reflector modes (RFC 8762 §4). A stateless reflector keeps zero per-session memory and copies the sender's sequence number back, which scales easily at a busy hub but cannot tell forward loss from return loss. `nf-stamp`'s reflector is **stateful**: it keeps a counter per sender and puts that count into each answer as its own sequence number, trading a small amount of reflector state for directional loss visibility.

When answers go missing, the sender compares the two counts at the next answer that arrives to pinpoint which direction dropped them:

| | Sender's number | Reflector's count | Means |
|---|---|---|---|
| answer arrives | 10 | 10 | nothing lost so far |
| next answer arrives | 13 | 11 | packets 11 and 12 are missing; the reflector counted none of them: both lost on the way there |
| next answer arrives | 16 | 14 | packets 14 and 15 are missing; the reflector counted both: both lost on the way back |

RFC 7680 defines one-way loss this way: a packet sent at one end that never arrives at the other within a
time limit. `nf-stamp` waits one second before counting a packet as lost.

## Part 1: the delay on the way back

```show
title: The same round trip, the other way round
text: Step through ping and STAMP with the delay on mpls's link toward br1.
simplifies: One packet each; the tunnels' encryption is not shown.
start:
  ports: {mpls:eth2: {text: "netem 40 ms", tone: warn}}
simulate:
  - caption: br1's echo request reaches hq through mpls's eth1, which no longer delays anything.
    send: [{path: [br1, mpls, hq], label: "echo request", color: "#e8590c"}]
  - caption: hq's reply waits 40 ms in mpls's eth2 queue. ping prints about 40.5 ms, as in the last lab.
    send: [{path: [hq, mpls, br1], label: "echo reply", color: "#e8590c"}]
  - caption: STAMP's test packet arrives at once (T2 − T1 about 0.3 ms); its answer takes the 40 ms (T4 − T3 about 40.3 ms).
    send: [{path: [br1, mpls, hq], label: "T1 → T2: 0.3 ms", color: "#1c7ed6"}, {path: [hq, mpls, br1], label: "T3 → T4: 40.3 ms", color: "#1c7ed6", at: 1}]
```

**Predict.** With the delay on the way back, will `ping` from `br1` look any different from the last lab?

**Task 1.** On `mpls`, take the delay off the link toward `hq` and put it on the link toward `br1`:

```bash on:mpls
tc qdisc del dev eth1 root
tc qdisc replace dev eth2 root netem delay 40ms
```

Then measure from `br1` with both tools:

```bash on:br1
ping -c3 10.201.0.2
nf-stamp send 10.201.0.2 -c 3
```

```text
64 bytes from 10.201.0.2: icmp_seq=1 ttl=64 time=40.5 ms
64 bytes from 10.201.0.2: icmp_seq=2 ttl=64 time=40.6 ms
64 bytes from 10.201.0.2: icmp_seq=3 ttl=64 time=40.4 ms
seq 0: forward 0.306 ms  return 40.319 ms  round trip 40.625 ms
seq 1: forward 0.286 ms  return 40.365 ms  round trip 40.651 ms
seq 2: forward 0.352 ms  return 40.314 ms  round trip 40.666 ms
--- 10.201.0.2: 3 sent, 3 answered, lost on the way there 0, on the way back 0
forward  min 0.286  avg 0.315  max 0.352 ms
return   min 40.314  avg 40.333  max 40.365 ms
```

### What happened

`ping` can't tell this lab from the last one: 40.5 ms both times. STAMP can, at a glance: the forward
delay is a third of a millisecond, and all of the 40 ms is on the way back. The help desk's idea, moving the
branch's traffic to the Internet, would move the direction that is fine and leave the slow one where it is.

```quiz
question: "br1's STAMP shows forward 0.3 ms and return 40.3 ms over the private WAN. What should br1 do with its own traffic?"
choices:
  - text: "Nothing: its own direction is fine, and the slow direction is hq's to move"
    correct: true
    why: "br1 chooses only the tunnel its own packets enter. hq chooses where its replies go, so hq has to act."
  - text: "Move it to the Internet tunnel, since the round trip is 40 ms"
    why: "That moves br1→hq traffic, which wasn't slow. hq's replies would still take the slow direction."
  - text: "Move it, and the replies will follow it"
    why: "Replies follow hq's routing, not the path the request came on. Each edge picks its own tunnel."
```

## Part 2: ask from the other end

```show
title: hq measures toward br1
text: Step through hq sending STAMP test packets to a reflector on br1.
simplifies: One test packet; the reflector runs on br1 this time.
scene:
  type: ladder
  parties: [{hq: sender on hq}, {br1: reflector on br1}]
  from: "paths-steer-one-way, nf-stamp send 10.201.0.3 -c 3 on hq, run on Dec 24"
simulate:
  - caption: hq sends a test packet to br1's end of the private-WAN tunnel, 10.201.0.3.
    send: [{from: hq, to: br1, label: "seq 0, T1", pdu: {proto: STAMP test packet, Dst address: "10.201.0.3", Dst port: "UDP 862"}}]
  - caption: It arrives 40.4 ms later. For hq this is the forward direction, and it is the slow one.
    mark: {br1: "T2 +40.4 ms"}
  - caption: The answer comes back through mpls's eth1, which has no delay, in 0.2 ms.
    send: [{from: br1, to: hq, label: "T1, T2, T3", pdu: {proto: STAMP reflected packet}}]
    mark: {hq: "T4 +0.2 ms"}
```

**Task 2.** Start a reflector on `br1`, then send test packets from `hq` to it:

```bash on:br1
nf-stamp reflect -d
```

```bash on:hq
nf-stamp send 10.201.0.3 -c 3
```

```text
seq 0: forward 40.373 ms  return 0.205 ms  round trip 40.578 ms
seq 1: forward 40.453 ms  return 0.317 ms  round trip 40.771 ms
seq 2: forward 40.443 ms  return 0.308 ms  round trip 40.751 ms
--- 10.201.0.3: 3 sent, 3 answered, lost on the way there 0, on the way back 0
forward  min 40.373  avg 40.423  max 40.453 ms
return   min 0.205  avg 0.277  max 0.317 ms
```

### What happened

From `hq` the same 40 ms is on the way **there**: `hq`→`br1` is `hq`'s forward direction. Each edge's own
forward delay is the number that says whether that edge should move its traffic. Every edge in this series
runs a reflector and a sender for exactly this reason, from the next lab on, and the controller judges each
edge by its forward direction. The return direction is back to a third of a millisecond.

```quiz
question: "Why does the controller in this series need a reflector on every edge, not only on hq?"
choices:
  - text: "Each edge has to measure its own forward direction, and that needs a reflector at the other end"
    correct: true
    why: "hq judges hq→br1 by sending to br1's reflector, br1 judges br1→hq by sending to hq's."
  - text: "So that a reflector failure doesn't stop all measurements"
    why: "Redundancy is a side effect. The reason is direction: each sender measures its own way there."
  - text: "Because STAMP only works from the hub"
    why: "STAMP has no idea of hubs: any sender can test any reflector it can reach."
```

## Part 3: lost on the way back

```show
title: The reflector's count tells the way
text: Step through two test packets, one lost after the reflector and one answered.
simplifies: Two test packets out of fifty; the run in this workbook lost twelve on the way back.
start:
  ports: {mpls:eth2: {text: "netem loss 20%", tone: bad}}
simulate:
  - caption: Test packet 11 reaches hq. The reflector counts it (its count becomes 11) and answers.
    send: [{path: [br1, mpls, hq], label: "seq 11", color: "#1c7ed6"}]
  - caption: The answer is dropped by mpls's eth2 on the way back.
    send: [{from: hq, to: mpls, label: "answer, count 11", color: "#1c7ed6"}, {from: mpls, to: br1, label: "answer, count 11", color: "#1c7ed6", drop: "netem loss", at: 0.7}]
  - caption: Packet 12's answer arrives with count 12. The reflector counted packet 11, so it was lost on the way back.
    send: [{path: [br1, mpls, hq], label: "seq 12", color: "#1c7ed6"}, {path: [hq, mpls, br1], label: "answer, count 12", color: "#1c7ed6", at: 1.4}]
```

**Predict.** `ping` will show some percentage of loss. Will it say in which direction?

**Task 3.** On `mpls`, replace the delay toward `br1` with 20% loss, then count from `br1` with both tools:

```bash on:mpls
tc qdisc replace dev eth2 root netem loss 20%
```

```bash on:br1
ping -q -c50 -i 0.05 10.201.0.2
nf-stamp send 10.201.0.2 -c 50 -i 0.05 | tail -4
```

`-q` prints only ping's summary and `-i 0.05` sends every 50 ms.

```text
50 packets transmitted, 37 received, 26% packet loss, time 2500ms
--- 10.201.0.2: 50 sent, 36 answered, lost on the way there 0, on the way back 12
forward  min 0.166  avg 0.283  max 0.386 ms
return   min 0.194  avg 0.293  max 0.371 ms
```

Run `nf-stamp send 10.201.0.3 -c 50 -i 0.05` on `hq` too, and see which way its losses are counted.

### What happened

`ping` lost 26% of its round trips and can't say more. STAMP got 36 answers to 50 test packets and placed
12 of the 14 losses on the way back, none on the way there. The last two were lost after the last answer
came, so no later answer carried the reflector's count, and `nf-stamp` can't say which way they went (it
lists them as "forward or return"; `tail -4` showed only the summary).

20% is a probability, so each run of
50 loses a different number; over many runs both tools lose about one in five, because both cross the same
lossy queue once per round trip.

From `hq`, the netem on eth2 is on its way there, so that is where its
losses are counted. As with
delay, the edge that sends into the bad direction is the one that knows, and the one that can move.

```quiz
question: "nf-stamp on br1 says: lost on the way there 0, on the way back 12. How does it know the way?"
choices:
  - text: "The reflector's own count in the next answer shows it had received those packets"
    correct: true
    why: "The stateful reflector counted packets it received. Missing answers it had counted were lost after it, on the way back."
  - text: "The answers carry an error code for each lost packet"
    why: "A lost packet sends nothing. The direction comes from comparing the two sequence numbers in the next answer."
  - text: "It times out faster on the way back"
    why: "One timeout of one second covers the whole round trip; it can't tell the direction by itself."
```

## Part 4: put the line back

```show
title: A clean private WAN again
text: Step through both edges measuring the private WAN once the netem qdiscs are gone.
simplifies: One test packet each way; the real runs send many.
simulate:
  - caption: With no netem on either of mpls's interfaces, br1's test packet and its answer each take well under a millisecond.
    send: [{path: [br1, mpls, hq], label: "test packet", color: "#2b8a3e"}, {path: [hq, mpls, br1], label: "answer", color: "#2b8a3e", at: 1}]
  - caption: hq measures toward br1 the same way. From the next lab on, both edges do this ten times a second.
    send: [{path: [hq, mpls, br1], label: "test packet", color: "#2b8a3e"}, {path: [br1, mpls, hq], label: "answer", color: "#2b8a3e", at: 1}]
```

**Task 4.** The next lab starts from a clean line. On `mpls`, delete every `netem` qdisc and check:

```bash on:mpls
tc qdisc del dev eth2 root
tc qdisc show
```

`tc qdisc show` lists `noqueue` (or the default) on each interface and no `netem`. Then `nf-stamp send
10.201.0.2 -c 5` on `br1` should show nothing lost.

### What happened

The private WAN is as it was at the start of the series. The reflectors you started on `hq` and `br1` keep
running; in the next lab the controller's agents use them.

```quiz
question: "Which device's tc command would you use to make only hq→br1 slow over the Internet tunnel?"
choices:
  - text: "inet, on its interface toward br1"
    correct: true
    why: "A qdisc delays what an interface sends. inet's link toward br1 carries hq→br1 over the Internet."
  - text: "inet, on its interface toward hq"
    why: "That interface sends toward hq: it would slow br1→hq."
  - text: "br1, on wgi-hq"
    why: "A qdisc on br1's tunnel interface delays what br1 sends into it: br1→hq."
```

## Explore: ping against STAMP

The **Experiments** tab of the viewer (on the lab page, **⛶ Open the viewer**) has a run for this lab. Each
run puts the delay you pick on one direction of the private WAN, then sends five pings and five STAMP test
packets from `br1` through `wgm-hq`, and sets ping's one number beside STAMP's two.

1. Pick **Toward hq** and 40 ms, and run. **Pin** the run.
2. Pick **Toward br1** and run again. Compare ping's round trip with the pinned run's, then STAMP's two bars.
3. Try 10 ms and 100 ms each way. Does the noise of a third of a millisecond still matter at 10 ms?
4. **Reset** the levers when you're done: both of `mpls`'s links are clean again, as Task 4 left them.

## Summary

- A round trip adds two directions up, so 40 ms toward head office and 40 ms toward the branch look the same to ping.
- An edge chooses only the tunnel its own packets enter. The forward delay, measured from that edge, is the number that says whether it should move its traffic.
- With the delay toward the branch, STAMP on the branch's edge showed about 0.3 ms forward and 40.3 ms back. Moving the branch's traffic would not have helped.
- Measured from head office, the same 40 ms was forward delay. That is why every edge runs both a sender and a reflector.
- A stateful reflector puts its own count into each answer. Missing answers that it had counted were lost on the way back, and packets it never counted were lost on the way there.
- With 20% loss toward the branch, STAMP placed 12 of 14 losses on the way back. The last two came after the last answer, so no count could place them.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Forward direction | the direction an edge sends in, and the only one it can steer | An edge steers only what it sends |
| Return direction | the way back, steered by the edge at the far end | An edge steers only what it sends |
| Stateless reflector | copies the sender's sequence number back and keeps no memory per session | Lost on the way there, or on the way back |
| Stateful reflector | counts the packets it receives from each sender and puts the count in each answer | Lost on the way there, or on the way back |
| One-way loss | a packet sent at one end that never arrives at the other within a time limit | Lost on the way there, or on the way back |
| Asymmetric path | a path whose two directions differ in route or in queues | A round trip adds two directions up |

## Verify

```console
labctl check paths-steer-one-way
```

## Security lens

- One-way figures depend on both clocks. Anyone who can shift an edge's clock (a rogue Network Time Protocol (NTP) answer) can
  shift its one-way delays and move traffic; authenticate time as carefully as the probes (NTP's own
  authentication is Network Time Security, RFC 8915). Cryptographic integrity stops timestamp tampering, but not
  an on-path attacker who delays NTP packets more in one direction than in the other; the error such an attacker
  can introduce is bounded by half the round-trip delay (RFC 8915 §8.6).
- A stateful reflector keeps a counter per sender. A flood of senders with new source ports grows that state;
  a reflector in service limits who may use it and how many sessions it keeps.
- A one-way problem is evidence for the provider's ticket: "40 ms added toward the branch, nothing toward head
  office" points at one queue, where a round trip points at everyone.

<details class="deeper"><summary>Going deeper: where Network Time Security came from</summary>

Network Time Security, RFC 8915, was published in September 2020 by Daniel Fox Franke of Akamai Technologies, Dieter
Sibold and Kristof Teichel of the Physikalisch-Technische Bundesanstalt, Marcus Dansarie, and Ragnar Sundblad of Netnod
([RFC 8915](https://www.rfc-editor.org/rfc/rfc8915.html)).

</details>

## Further consideration

1. Many Internet paths are asymmetric: the way back crosses different providers. How often would you expect
   a branch's problem to be in its return direction, and what does that mean for edge-only measurements?
2. What would you need to judge a path by one-way delay across the real Internet, and what could you still
   learn with only round trips?

## Reference

- [RFC 8762 §4](https://www.rfc-editor.org/rfc/rfc8762.html#section-4): the stateless and stateful reflector; a stateful reflector's own sequence numbers tell loss toward it from loss back (Concepts, Part 3)
- [RFC 2679](https://www.rfc-editor.org/rfc/rfc2679.html): Almes, Kalidindi and Zekauskas (Advanced Network & Services), A One-way Delay Metric for IPPM, September 1999, §2.1 (asymmetric paths, asymmetric queueing) (Introduction)
- [RFC 7679](https://www.rfc-editor.org/rfc/rfc7679.html): one-way delay, January 2016, obsoletes RFC 2679, §1.1 (why asymmetric paths and queues require directional measurement) (Concepts, Parts 1 and 2)
- [RFC 7680](https://www.rfc-editor.org/rfc/rfc7680.html): one-way loss, a packet that doesn't arrive within a waiting time (Concepts, Part 3)
- [RFC 8915](https://www.rfc-editor.org/rfc/rfc8915.html): Franke, Sibold, Teichel, Dansarie and Sundblad, Network Time Security for NTP, September 2020 (header and authors' addresses), §1 and §8.6 (integrity protection vs on-path delay attacks) (Security lens and its fold)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): `delay` and `loss` on egress (Parts 1, 3 and 4)
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-q`, `-i` (Part 3)
- Lab runs on Dec 24: every `ping` and `nf-stamp` output above
