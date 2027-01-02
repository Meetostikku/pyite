# The controller's loop: measure, decide, steer

## Introduction

**What this lab is about.** The whole path-selection loop, run by a controller: each edge measures its
tunnels, reports the numbers, the controller decides which tunnel each class of traffic gets, and the edge
steers the class there. Until now the measurements were read by hand; here they move traffic.

**The problem it solves.** A Software-Defined Wide Area Network (SD-WAN) has many edges and one policy. Writing the classes and their limits once, on a controller, keeps every
site consistent and puts every decision in one log. An edge still has to keep working when the controller
doesn't answer.

**Where it came from.** `paths-primer` describes path selection as a loop of measure, smooth, decide and act,
and traces where its pieces came from; `wan-reading-overlay-control` describes what a controller adds and
what happens when it is gone. This lab's own background is in the numbers its classes use: the voice mark,
Expedited Forwarding (EF), and the 150 ms delay figure. Their history is in a fold in Concepts, where they are taught.

**Where this lab fits.** This is the third lab of the `paths-steer` series in the SD-WAN paths module, after
`paths-steer-stamp` and `paths-steer-one-way`, which built the measurements. The next lab,
`paths-steer-hysteresis`, teaches this loop to wait.

## Before you start

- `paths-steer-one-way`: Simple Two-way Active Measurement Protocol (STAMP) reflectors on both edges, and why each edge judges only the direction it sends in.
- `paths-primer`: the loop as measure, smooth, decide, act, and the ways it goes wrong.
- `wan-sd-wan-by-hand`: policy routing by class with `ip rule` and a table per class, which this lab automates.

## Scenario

The probes work. Now hand them to the controller. In this lab you tell `ctl` which traffic classes there
are and what each needs, and from then on the loop runs by itself: every edge measures its tunnels, reports
to `ctl` with each call, and steers each class into the tunnel `ctl` chose. Then you break the private Wide
Area Network (WAN) a little and time how long voice takes to move, and finally you take the controller away.

The reflectors you started in `paths-steer-one-way` still run on `hq` and `br1`.

## Concepts for this lab

### Classes in the intent

A class says which packets it holds, how they are marked, which transports it may use, best first, and the
limits it leaves a path at:

```yaml
probe: {every: 0.1, window: 10}   # ten STAMP test packets a second per tunnel and class mark; judge the last 10 s
classes:               # traffic classes, in order: each gets the first path in `prefer` that meets `leave`
  voice:
    match: {udp: 4000-4999}       # the softphones' media (RTP) and the voice-like iperf3 stream
    dscp: 46                      # marked EF at the edge; its probes carry EF too
    prefer: [mpls, inet]
    leave: {delay: 150, jitter: 40, loss: 1}    # one-way ms, ms, %
  bulk:
    match: {tcp: 5201}            # iperf3 transfers
    prefer: [inet, mpls]
    leave: {loss: 5}
```

`match` is both directions: `udp: 4000-4999` is User Datagram Protocol (UDP) traffic to or from those ports, so the replies are in the
class too. `dscp: 46` is the Differentiated Services Code Point (DSCP) for Expedited Forwarding (EF, Request for Comments (RFC) 3246), the mark for voice.

RFC 3246 §1–§2 describes EF as a building block for low delay, low jitter and low loss: packets usually meet short or empty queues when the EF service rate is kept at or above the arrival rate, which bounds delay and jitter.

The edge writes EF into every voice packet it receives from its Local Area Network (LAN), and the probes that measure for voice carry it too, so they are queued like voice wherever a queue can read the mark: on the edge, ahead of the tunnel. A provider's router reads only the tunnel's outer header, and WireGuard doesn't copy the mark into it (`paths-steer-overlay-qos` captures both headers and deals with that).

**Why 150 ms.** The 150 ms comes from Recommendation G.114 of the International Telecommunication Union (ITU-T), which gives planning figures for one-way delay. If delays stay under 150 ms mouth to ear, most applications, speech and non-speech, experience essentially transparent interactivity. It recommends not exceeding 400 ms one-way for general network planning, and notes highly interactive tasks can be affected by much lower delays.

Because G.114 counts mouth to ear, the codec, packetization, and the far phone's jitter buffer take their share of the 150 ms too, so the network's part is smaller and a path limit of 150 ms on its own is generous.

The loss and jitter figures are this lab's choices, small enough to be crossed with `netem`; a real policy sets them from what the applications tolerate (`paths-reading-policy`).

<details class="deeper"><summary>Going deeper: where EF and the 150 ms came from</summary>

**Expedited Forwarding.** EF was first defined in RFC 2598, in June 1999, by Van Jacobson and Kathleen Nichols
of Cisco Systems and Kedarnath Poduri of Bay Networks. They meant it as the building block for a service that
looks to the endpoints like a "virtual leased line", also called Premium service, and a prototype ran on the
Department of Energy's ESNet backbone ([RFC 2598](https://www.rfc-editor.org/rfc/rfc2598.html)).
RFC 3246 replaced it in March 2002; its main change was to add "mathematical formalism to give a more
rigorous definition" of the same behavior ([RFC 3246 §1.1](https://www.rfc-editor.org/rfc/rfc3246.html#section-1.1)).

**G.114.** The earliest edition ITU lists, from November 1988, was titled "Mean one-way propagation time";
the edition in force, from May 2003, is "One-way transmission time", and Amendment 1 that September added an
appendix of guidance on one-way delay for voice over the Internet Protocol ([ITU-T G.114 versions](https://www.itu.int/rec/T-REC-G.114)).

</details>

### What the numbers are

Every product computes "delay" and "jitter" its own way, and a jitter figure means little without its
formula. This lab's, in `summarize()` in `sdwan_policy.py`, over the probes of the last `window` seconds, for
each direction on its own:

| Number | This lab computes | Which is |
|---|---|---|
| delay | the mean of the answered probes' one-way delays (T2 − T1 forward, T4 − T3 back) | a plain average: one slow probe moves it a little, a steady queue moves it a lot |
| jitter | the mean of \|d(i) − d(i−1)\| over consecutive answered probes, where d is the one-way delay | the mean size of the inter-packet delay variation (IPDV) between neighbors (RFC 5481 §4.1) |
| loss | probes sent and not answered within `wait`, as a share of those sent | split there/back by the reflector's count (`paths-steer-one-way`) |

It is not RFC 3550's interarrival jitter, which a phone reports (a running estimate that moves 1/16 of the way
toward each new difference), nor packet delay variation (PDV, each delay minus the window's smallest, RFC 5481
§4.2), the form RFC 5481 §7.1.2 relates to the size a jitter buffer needs. The three give different numbers
for the same packets, so a limit is only comparable with the same formula behind it.

### The loop, one round

**Why a controller with local fallback.** Running the decision logic on a central controller lets one operator push consistent classes, limits, and preferences to every site and view every branch's path health in one log. The trade-off is that a controller outage must not freeze a branch on a dead link. In this lab, each edge runs the same policy file locally if the controller stops answering, preserving resilience without letting an outage invent new policy.

Every two seconds each edge's `sdwan-agent` does one round:

1. **Measure.** Since the intent has classes, the agent runs one STAMP sender per tunnel and per class mark
   (EF for voice, 0 for bulk), ten test packets a second, to the reflector at the tunnel's far end.
2. **Report.** It sends the last ten seconds as numbers to `ctl`: per tunnel and mark, the delay and jitter
   each way and the loss each way.
3. **Decide.** `ctl` runs each class's rules on the edge's **forward** numbers (`sdwan_policy.py`, the same
   file on `ctl` and the edges). A path that breaks `leave` is left for the first path in
   `prefer` that meets the limits, and the class goes back to a path earlier in the list once that one meets them
   again (and has for its hold time, if the class sets one). It logs every change.
4. **Steer.** The agent fetches its configuration, which now carries the choice, and points the class there.

| Command | Where | Shows |
|---|---|---|
| `sdwan-ctl paths [SITE]` | `ctl` | what each edge last reported, judged in its forward direction, and each class's path |
| `sdwan-ctl log` | `ctl` | every decision, with the limit that was broken |
| `sdwan-agent paths` | an edge | the edge's own numbers, both directions, and the path each class uses now |

### How an edge steers a class

**Why policy routing instead of changing main routes.** If the agent rewrote the main routing table whenever voice moved, every other class—and the edge's own management traffic—would move with it. Giving each class its own mark and its own routing table lets the main table keep its Border Gateway Protocol (BGP) routes untouched, while one route change in a class table moves that class alone. The agent builds an nftables table `sdwan` and two kinds of policy routing rules:

| Piece | Example on `br1` | Does |
|---|---|---|
| a classify rule, on packets from the LAN | `udp dport 4000-4999 ip dscp set ef meta mark set 0x10` | puts voice in class 1: mark `0x10`, DSCP EF |
| a rule per class | `fwmark 0x10 lookup 201` | marked packets look up table 201 |
| the class's table | `10.0.0.0/24 dev wgm-hq` in table 201 | the controller's choice: change this route and the whole class moves |
| a counter per class and tunnel | `voice_wgm_hq` | bytes of voice sent into `wgm-hq` |

This is `sla-steer` from `wan-sd-wan-by-hand` grown up: there, a script changed table 100's default route;
here, the controller's choice changes table 201's route, and nftables does the matching `ip rule` did by port.

## Part 1: give the controller classes

```show
title: One round of the loop
text: Step through one round between br1's agent and the controller.
simplifies: One round; the agent runs one every 2 seconds, and its probes run all the time in between.
scene:
  type: ladder
  parties: [{br1: sdwan-agent on br1}, {ctl: sdwan-ctl on ctl}]
  from: "paths-steer-controller-loop, sdwan-agent paths on br1 and sdwan-ctl log on ctl, run on Dec 24"
simulate:
  - caption: br1's probes have measured each tunnel for ten seconds, per mark. wgm-hq with EF lost none, 0.33 ms forward.
    mark: {br1: "measure"}
  - caption: The agent reports those numbers with its regular call.
    send: [{from: br1, to: ctl, label: "POST /v1/report + paths", pdu: {proto: HTTPS POST, wgm-hq EF: "loss 0%, 0.33 ms", wgi-hq EF: "loss 0%, 0.36 ms"}}]
  - caption: The controller applies voice's limits to br1's forward numbers. The private WAN meets them, so voice gets its first choice.
    mark: {ctl: "br1 voice: - -> mpls"}
  - caption: br1 fetches its configuration, now with the choice, and points table 201 at wgm-hq.
    send: [{from: br1, to: ctl, label: "GET /v1/config"}, {from: ctl, to: br1, label: "choice: voice mpls, bulk inet"}]
```

**Predict.** The intent has no classes yet. Does `br1` measure anything right now?

**Task 1.** On `ctl`, add the `probe:` line and the `classes:` block from Concepts to the end of
`/etc/sdwan/intent.yaml` (`vi`, or `cat >> /etc/sdwan/intent.yaml`), look at what `br1` would get, and publish:

```bash on:ctl
sdwan-ctl render br1 --json | python3 -c 'import json, sys; print(json.dumps(json.load(sys.stdin)["paths"], indent=1))'
sdwan-ctl publish
```

The `paths` part of `br1`'s configuration is the classes as you wrote them, plus what the agent needs to
act on them: the probe rates (`metered_every` is for a metered transport, which `paths-steer-three-transports` adds), the mark of each
transport (`mpls` 1, `inet` 2), and an empty `choice`, since nothing has been measured yet. Wait ten
seconds, then:

```bash on:ctl
sdwan-ctl paths
sdwan-ctl log
```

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
04:01:43 serving on https://ctl:8443
04:01:44 published version 1: topology hub-spoke, 2 sites, segments ['default']
04:18:29 published version 2: topology hub-spoke, 2 sites, segments ['default']
04:18:31 hq voice: - -> mpls (first choice)
04:18:31 hq bulk: - -> inet (first choice)
04:18:32 br1 voice: - -> mpls (first choice)
04:18:32 br1 bulk: - -> inet (first choice)
```

### What happened

No, nothing was measured before: an edge probes only once the intent has classes to measure for. Two to
three seconds after the publish (version 2), both edges had probe results, and the controller gave each
class its first choice. Every tunnel is measured twice, once with EF and once unmarked, because the classes have two
different marks. The numbers are about a third of a millisecond, with a tenth or two of jitter: containers on
one host, well inside every limit.

```quiz
question: "Why does each edge send two streams of test packets into every tunnel?"
choices:
  - text: "One per class mark, so each class's path is measured the way that class's packets are queued"
    correct: true
    why: "Voice is EF and bulk is unmarked. A queue that favors EF would give the two different numbers; each class is judged by its own."
  - text: "One per direction"
    why: "Each stream measures both directions already. The second stream differs by its DSCP mark."
  - text: "So that a lost test packet can be sent again"
    why: "STAMP never resends; a lost test packet is a measurement of loss."
```

## Part 2: follow voice into a tunnel

```show
title: A voice packet through br1
text: Step through how br1 sends one voice packet into the tunnel the controller chose.
simplifies: One packet from pc1; the reply comes back the same way through hq's own rules.
simulate:
  - caption: pc1 sends to srv's UDP port 4100. br1's classify rule matches the voice ports, sets DSCP EF and mark 0x10.
    send: [{from: pc1, to: br1, label: "UDP → 10.0.0.10:4100", color: "#e8590c"}]
    ports: {br1:eth1: {text: "mark 0x10 · EF", tone: info}}
  - caption: The rule fwmark 0x10 sends it to table 201, where the controller's choice is 10.0.0.0/24 dev wgm-hq.
    send: [{path: [br1, mpls, hq, srv], label: "voice via wgm-hq", color: "#e8590c"}]
    ports: {br1:eth2: {text: "voice_wgm_hq +1", tone: ok}}
```

**Task 2.** Look at how `br1` steers, then send a voice-like stream from `pc1` and count it:

```bash on:br1
nft list chain ip sdwan classify
ip rule
ip route show table 201
ip route show table 202
```

```text
		iifname != "eth1" return
		udp dport 4000-4999 ip dscp set ef meta mark set 0x00000010 accept
		udp sport 4000-4999 ip dscp set ef meta mark set 0x00000010 accept
		tcp dport 5201 meta mark set 0x00000020 accept
		tcp sport 5201 meta mark set 0x00000020 accept
201:	from all fwmark 0x10 lookup 201
202:	from all fwmark 0x20 lookup 202
10.0.0.0/24 dev wgm-hq scope link
10.0.0.0/24 dev wgi-hq scope link
```

```bash on:pc1
iperf3 -c 10.0.0.10 -p 4100 -u -b 64k -l 160 -t 3
```

`-u -b 64k -l 160` sends UDP datagrams of 160 bytes at 64 kbit/s, fifty a second: the audio of one G.711
call sent in 20 ms packets (G.711 is 8,000 one-byte samples a second, RFC 3551). It goes to `srv`'s iperf3
server on port 4100, inside the voice ports.

Give the length: without `-l`, iperf3 sizes UDP datagrams from the path's
Maximum Transmission Unit (MTU). Before the first test `pc1` knows only its own link's, 9500 bytes in this
lab: iperf3 sent one datagram of about 9,450 bytes (9.23 KBytes in its report), far more than fits in a tunnel, and the test died after it.
`iperf3` reports what `srv` received:

```text
[  5]   0.00-3.00   sec  23.4 KBytes  64.0 Kbits/sec  0.000 ms  0/150 (0%)  sender
[  5]   0.00-3.00   sec  23.4 KBytes  64.0 Kbits/sec  0.123 ms  0/150 (0%)  receiver
```

Then on `br1`:

```bash on:br1
nft list counters table ip sdwan
```

```text
	counter voice_wgm_hq {
		packets 151 bytes 28232
	counter voice_wgi_hq {
		packets 0 bytes 0
```

### What happened

The test's 150 datagrams (and one of iperf3's own) went into `wgm-hq`, the tunnel in table
201, and none into `wgi-hq`. Tables 201 and 202 are the controller's two choices written as routes: voice
over the private WAN, bulk over the Internet. Other traffic, `ping` included, has no mark and follows the
main table, where BGP's routes use both tunnels.

```quiz
question: "The controller changes its mind and voice should use the Internet. What does br1's agent change?"
choices:
  - text: "The route in table 201, to 10.0.0.0/24 dev wgi-hq"
    correct: true
    why: "The mark and the rule stay the same; only the class's table says which tunnel, and every voice packet after the change follows it."
  - text: "The classify rule's mark"
    why: "The mark names the class, not the path. That's what lets one route change move the whole class."
  - text: "BGP's routes in the main table"
    why: "Classified packets never reach the main table: fwmark 0x10 sends them to table 201 first."
```

## Part 3: a brownout on the private WAN

```show
title: br1's voice moves off a lossy private WAN
text: Step through the brownout as br1 and the controller saw it in a run of this lab.
simplifies: The rounds in between are left out; every number is from the run.
scene:
  type: terminal
  host: "root@ctl"
  prompt: "#"
  from: "paths-steer-controller-loop, sdwan-ctl on ctl, run on Dec 24"
simulate:
  - caption: At 05:46:33, 5% loss starts on mpls's link toward hq. Six seconds later the controller moves br1's voice.
    run:
      cmd: sdwan-ctl log | tail -1
      out: |
        05:46:39 br1 voice: mpls -> inet (mpls: loss 2 % > 1 %)
      hl: {"loss 2 % > 1 %": warn}
  - caption: br1's report shows wgm-hq losing test packets, 2% of the EF ones and 7.1% of the unmarked ones. Bulk's limit is 5%, but bulk is on the Internet already.
    run:
      cmd: sdwan-ctl paths br1
      out: |
        br1: report 0 s ago
          tunnel   dscp loss % delay ms jitter ms   (from this site toward the far end)
          wgi-hq     46      0     0.21      0.04
          wgi-hq      0      0     0.25      0.11
          wgm-hq     46      2     0.21      0.03
          wgm-hq      0    7.1     0.26      0.11
          class bulk: via inet, 0 moves in the last 60 s
          class voice: via inet, 1 moves in the last 60 s
      hl: {"wgm-hq     46      2": bad, "class voice: via inet": ok}
```

**Predict.** Voice's limit is 1% loss over a ten-second window of probes. You start 5% loss. About how long
until voice moves, and why not at once?

**Task 3.** Start a voice-like stream that runs for 25 seconds, then, while it runs, make the private WAN
lose 5% of what it sends toward `hq`:

```bash on:pc1
iperf3 -c 10.0.0.10 -p 4100 -u -b 64k -l 160 -t 25
```

```bash on:mpls
tc qdisc replace dev eth1 root netem loss 5%
```

Watch from `ctl` and from `br1`:

```bash on:ctl
sdwan-ctl log | tail -3
```

```bash on:br1
sdwan-agent paths
grep "class voice" /var/log/sdwan-agent.log
nft list counters table ip sdwan
```

```text
05:43:13 br1 voice: - -> mpls (first choice)
05:43:13 br1 bulk: - -> inet (first choice)
05:46:39 br1 voice: mpls -> inet (mpls: loss 2 % > 1 %)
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

(In this run the loss started at 05:46:33, by `mpls`'s clock, which the containers share.)

When the stream ends, `iperf3` on `pc1` reports the loss `srv` saw:

```text
[  5]   0.00-25.00  sec   193 KBytes  63.2 Kbits/sec  0.194 ms  16/1250 (1.3%)  receiver
```

### What happened

The loss started at 05:46:33 and voice moved at 05:46:39. Not at once, because the window has to collect
enough lost probes: at ten a second, two lost EF probes in the ten-second window are already over 1%, and
the next round (every two seconds) carried the decision. `sdwan-agent paths` shows the losses were all on
the way there (`5/0`), `br1`'s own direction, which is why `br1` moved.

Voice's counters have packets in both
tunnels: through `wgm-hq` until the move (and from Task 2's test), through `wgi-hq` after it. The stream lost
16 of its 1250 datagrams (1.3%). The unmarked probes through
`wgm-hq` lost 6.1% in the same window as the EF ones' 5.1%: probes are a sample, and two samples of the same
5% loss differ.

```quiz
question: "hq sends voice to br1 through mpls too. Did hq move its voice in this brownout, and why?"
choices:
  - text: "No: the loss is only on mpls's link toward hq, and hq judges the direction it sends in, toward br1"
    correct: true
    why: "hq's probes toward br1 lose nothing, so the controller leaves hq's voice on the private WAN. Each edge steers its own direction."
  - text: "Yes: the controller moves both ends of a class together"
    why: "It decides per edge, from that edge's own forward numbers; sdwan-ctl log shows a move for br1 only."
  - text: "Yes: the replies would otherwise be lost"
    why: "The replies travel hq→br1 through mpls's eth2, which loses nothing here."
```

## Part 4: the controller goes away

```show
title: br1 decides by itself
text: Step through the controller's outage as br1's agent logged it in a run of this lab.
simplifies: The agent's "controller unreachable" lines, one every 2 seconds, are left out.
scene:
  type: terminal
  host: "root@br1"
  prompt: "#"
  from: "paths-steer-controller-loop, sdwan-agent on br1, run on Dec 24"
simulate:
  - caption: The controller stops, and the brownout ends three seconds later. br1 keeps its tunnels, BGP and its last choice, the Internet since 05:11:09.
    run:
      cmd: "grep -v unreachable /var/log/sdwan-agent.log | tail -2"
      out: |
        05:11:09 class voice: now via wgi-hq (controller)
        05:12:16 class voice: inet -> mpls (mpls meets the limits again), decided here
      hl: {"decided here": ok}
  - caption: Ten seconds without an answer, and the agent ran the same rules on its own probes. The private WAN met voice's limits again, so voice's table points into it again.
    run:
      cmd: ip route show table 201
      out: |
        10.0.0.0/24 dev wgm-hq scope link
      hl: {"wgm-hq": ok}
```

**Predict.** With the controller gone, will `br1` keep voice on the Internet, where the controller last
put it?

**Task 4.** On `ctl`, stop the controller. Then, on `mpls`, end the brownout:

```bash on:ctl
pkill -f "sdwan-ctl serve"
```

```bash on:mpls
tc qdisc del dev eth1 root
```

Wait about 20 seconds and look on `br1` (the outputs in this Part are from another run of the lab, so the
times differ from Part 3's):

```bash on:br1
grep -v unreachable /var/log/sdwan-agent.log | tail -3
sdwan-agent paths
ip route show table 201
```

```text
05:11:07 class voice: now via wgm-hq (controller)
05:11:09 class voice: now via wgi-hq (controller)
05:12:16 class voice: inet -> mpls (mpls meets the limits again), decided here
measured 1 s ago; classes chosen by the controller
tunnel   dscp probes loss % there/back delay there   back jitter there   back
wgi-hq     46     99      0        0/0        0.47   0.28          0.2   0.06
wgi-hq      0     98      0        0/0        0.51   0.36         0.45    0.2
wgm-hq     46     98      0        0/0        0.56   0.32         0.59   0.17
wgm-hq      0     98      0        0/0        0.55   0.34         0.52   0.18
class bulk: via inet
class voice: via mpls
10.0.0.0/24 dev wgm-hq scope link
```

(In this run the controller was already back when `sdwan-agent paths` ran, so its first line says "chosen by the
controller"; while it is away, the line says the edge chose.)

Then start the controller again:

```bash on:ctl
setsid sdwan-ctl serve >/dev/null 2>&1 &
sdwan-ctl log | tail -2
```

```text
05:12:45 serving on https://ctl:8443
05:12:47 br1 voice: inet -> mpls (mpls meets the limits again)
```

### What happened

Without the controller, `br1` kept forwarding with what it had: tunnels, BGP, and voice on the Internet.
After ten seconds of unanswered calls (`headless_after` in the configuration) its agent began to decide by
itself, with the same `sdwan_policy.py` the controller uses, on its own probe results. The private WAN was
clean again, so it moved voice back.

When the controller returned, its memory still said `inet`; `br1`'s
next report made it agree, and it logged the move it had missed. Products differ here: some edges keep only
the last policy until the controller is back, some keep deciding locally (`wan-reading-overlay-control`).
This lab's edges do the second.

```quiz
question: "The controller is down for an hour and the Internet tunnel fails too. What can br1 still do?"
choices:
  - text: "Keep choosing between its tunnels by its own probes; it can't get new tunnels, keys or policy"
    correct: true
    why: "Decisions use the policy the edge already has. Anything new, a class, a site, a limit, needs the controller."
  - text: "Nothing: it waits for the controller"
    why: "After headless_after seconds the agent decides by itself."
  - text: "Ask hq to decide for it"
    why: "Edges don't decide for each other here; each one decides for the direction it sends in."
```

## Explore: voice's path during a brownout

The **Experiments** tab of the viewer (on the lab page, **⛶ Open the viewer**) has a run for this lab. Each
run streams 40 seconds of voice-class traffic from `pc1` to `srv` and reads `br1`'s voice counters once a
second, then draws which tunnel voice took each second.

1. Leave **Loss on mpls toward hq** at 0 and run: voice stays on the private WAN. **Pin** the run.
2. Set 5% and run again. The lanes show the second voice moved, and the tiles how much went each way.
3. Try 1% and 2%: which one stays under voice's limit, and how long does the move take near the limit?
4. **Reset** the levers when you're done; the next lab starts from a clean line.

## Summary

- A class in the intent says which packets it holds, how they are marked, which transports it may use in order, and the limits at which it leaves a path.
- Every two seconds an edge measures its tunnels, reports to the controller, gets a decision and steers. The controller judges each edge by its forward numbers only.
- Each tunnel is probed once per class mark, so a class is measured the way its own packets are queued.
- An edge steers a class with a mark, a rule and a routing table of the class's own. Changing one route in that table moves the whole class and nothing else.
- You started 5% loss on the private WAN, and voice moved six seconds later, once enough lost probes had entered the ten-second window.
- The counters per class and tunnel proved where voice's packets went, before and after the move.
- With the controller stopped, the edge kept its tunnels and its last choice. After ten seconds it decided by itself, with the same rules and the policy it already had.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Intent | the controller's file that says which classes there are and what each one needs | Classes in the intent |
| Expedited Forwarding (EF) | the per-packet treatment for low delay, jitter and loss; DSCP 46, voice's mark | Classes in the intent |
| Leave limits | the delay, jitter and loss above which a class leaves a path | Classes in the intent |
| Round | one pass of measure, report, decide and steer, every two seconds | The loop, one round |
| Policy routing | choosing a routing table by a packet's mark, not only by its destination | How an edge steers a class |
| Class table | the routing table that holds one class's route, the controller's choice | How an edge steers a class |
| Local fallback | an edge that decides by itself, with the last policy it got, while the controller is away | The loop, one round; Part 4 |

## Verify

```console
labctl check paths-steer-controller-loop
```

## Security lens

- The probes now steer traffic. Whoever can drop or delay test packets selectively, without touching the
  traffic, can push a class off a good path. The probes run inside the encrypted tunnels for this reason.
- The edges decide by themselves only with the policy the controller last gave them. An outage can't loosen
  a limit or add a class; that is what makes local decisions safe to allow.
- `sdwan-ctl log` is the record of every move with its reason. In service it goes to central logging, and a
  path change nobody can explain is worth a look.

## Further consideration

1. The loop took about six seconds to move voice. What would you change to make it faster, and what would
   that cost (look ahead to `paths-steer-hysteresis`)?
2. The controller decides for each edge alone. When would you want it to decide for a pair of edges
   together, both directions at once?

## Reference

- [RFC 8762](https://www.rfc-editor.org/rfc/rfc8762.html): STAMP, the probes of the loop (Concepts)
- [RFC 2598](https://www.rfc-editor.org/rfc/rfc2598.html): Jacobson, Nichols and Poduri, An Expedited Forwarding PHB, June 1999; §1 (virtual leased line, Premium service), Appendix A.1 and A.2 (the ESNet prototype) (Concepts, fold)
- [RFC 3246](https://www.rfc-editor.org/rfc/rfc3246.html): Davie and others, Expedited Forwarding, March 2002, DSCP 46, §1.1 (obsoletes RFC 2598, adds mathematical formalism), §1–§2 (short queues, bounded delay, jitter and loss) (Concepts)
- [ITU-T G.114 (05/2003)](https://www.itu.int/rec/T-REC-G.114): one-way transmission time, mouth to ear; §4 and the summary: below 150 ms essentially transparent interactivity for most applications, 400 ms not to be exceeded for general network planning (Concepts)
- [ITU-T G.114 versions](https://www.itu.int/rec/T-REC-G.114): ITU-T's list of editions, G.114 (11/88) "Mean one-way propagation time" to G.114 (05/03) and its Amendment 1 (09/03), guidance on one-way delay for voice over IP (Concepts, fold)
- [RFC 5481](https://www.rfc-editor.org/rfc/rfc5481.html): IPDV §4.1, PDV §4.2, jitter buffers §7.1.2 (Concepts)
- [RFC 3550](https://www.rfc-editor.org/rfc/rfc3550.html): interarrival jitter, §6.4.1 (Concepts)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): `fwmark` rules and tables (Concepts, Part 2)
- [nftables wiki: setting packet metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Setting_packet_metainformation): `meta mark set`, `ip dscp set` (Part 2)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): `loss` (Part 3)
- [iperf3](https://software.es.net/iperf/invoking.html): `-u`, `-b`, `-t`, `-l` (UDP's default size from the path MTU) and the receiver's loss line (Parts 2 and 3)
- The lab's `sdwan-ctl`, `sdwan-agent` and `sdwan_policy.py`: every rule this workbook describes, in code
- Lab runs on Dec 24: every output above
