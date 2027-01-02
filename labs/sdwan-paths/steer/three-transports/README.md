# Three transports: LTE as the last resort

## Introduction

**What a last-resort transport is.** A link the edge uses only when every better path fails a class's
limits, and only for the classes allowed on it. This lab's is a mobile Long-Term Evolution (LTE) router on a plan paid by the gigabyte:
worth having for calls when the wired lines are bad, and too costly for everything else.

**The problem it solves.** A third transport is one more path for the loop to measure and choose. If it is
treated like the others, probes and traffic spend money on it all day. It needs fewer probes, a place at the
end of the preference list, and a list of who may use it.

**Where it came from.** Preference lists and metered links as the last resort are taught in
`paths-reading-policy`, and the loop itself in `paths-primer`. This lab's own background is the tunnel
that carries the new link, WireGuard, in a fold in the section on `br1`'s way out over LTE.

**Where this lab fits.** This is the sixth lab of the `paths-steer` series in the Software-Defined Wide Area Network (SD-WAN) paths module, after
`paths-steer-sticky-flows`. The next lab, `paths-steer-duplication`, deals with two wired lines that are
both bad at once without reaching for LTE.

## Before you start

- `paths-steer-sticky-flows`: classes, sticky flows and the controller's moves.
- `paths-reading-policy`: preference lists, and metered transports as the last resort.
- The hysteresis lab: return limits and the 30-second hold time, which still apply to voice here.

## Scenario

Branch 1 has a mobile Long-Term Evolution (LTE) router as well, on a plan paid by the gigabyte. The branch
manager wants it used for calls when both wired lines are bad, and for nothing else. Add it as a third
transport, then take the wired lines away one at a time.

`br1`'s fourth interface reaches the mobile provider `lte`, whose network reaches the Internet through
`inet`. Head office has no mobile link: `br1`'s LTE tunnel ends on `hq`'s Internet address.

## Concepts for this lab

### A metered transport

**The problem and the trade-off.** A cellular backup link looks like just another tunnel to a routing table, yet it behaves differently in two ways: every byte, including active probes, can be billed by volume (in this lab's scenario), and its delay may vary more than a wired circuit's. Probing it ten times a second like a wired line spends ten times as much data on probes as once a second.

Slowing probes down to once a second saves 90% of that overhead, at a clear cost: over a ten-second window, ten probes resolve loss in 10% steps, so one unlucky dropped probe reads as 10% loss.

`lte: {metered: true}` under `transports` changes three things in the lab's controller:

| What | Normal transport | Metered |
|---|---|---|
| probes | ten a second per class mark | one a second (`metered_every`), so they cost little |
| when it is chosen | whenever it is first in `prefer` and meets the limits | only when no path ahead of it in `prefer` meets them, like any other path |
| when nothing meets the limits | the least lossy path is taken | taken only if every other path is dead |
| who may use it | every class that lists it | only classes that list it in `prefer`: here voice, not bulk |

Bulk's list stays `[inet, mpls]`, so no bulk byte ever crosses LTE.

### br1's way out over LTE

**Why FwMark and policy routing instead of a static route.** Both the branch's broadband tunnel and its LTE tunnel end at the exact same destination address: head office's Internet address. A normal static route to that address in the main table can only point out one physical interface, so it cannot separate the two tunnels.

WireGuard solves this by stamping every outer encrypted packet of a tunnel with its `FwMark`: 256 plus the transport's number, so 259 for LTE. A policy routing rule on `br1` sends packets with that mark to table 13, whose default route points at the mobile provider through `eth4`. Without it, the LTE tunnel's packets would leave through the main table's route out of the broadband interface: the tunnel would exist, and run over the wrong line.

<details class="deeper"><summary>Going deeper: where WireGuard came from</summary>

Jason A. Donenfeld presented WireGuard at the Network and Distributed System
Security Symposium in 2017, as a layer-3 secure tunnel built as a Linux kernel virtual interface. The
paper's aim was to replace Internet Protocol Security (IPsec) for most uses, and user-space or Transport Layer
Security (TLS) based virtual private networks such as OpenVPN ([Donenfeld, 2017](https://www.ndss-symposium.org/ndss2017/ndss-2017-programme/wireguard-next-generation-kernel-network-tunnel/)).

</details>

## Part 1: a third transport

```show
title: br1's tunnel over LTE
text: Step through how a packet of br1's LTE tunnel leaves the branch.
simplifies: One packet; the tunnel's encryption is not shown.
simulate:
  - caption: WireGuard on wgl-hq encrypts the packet and marks the outer packet 0x103 (259). br1's rule fwmark 0x103 sends it to table 13.
    ports: {br1:eth4: {text: "table 13", tone: info}}
  - caption: Table 13's default route leads to the mobile provider, which hands the packet to the Internet, toward hq's Internet address.
    send: [{path: [br1, lte, inet, hq], label: "wgl-hq → 198.51.100.2", color: "#7048e8"}]
  - caption: br1 probes the new tunnel once a second per class mark, and the far end's answers come back the same way.
    send: [{path: [hq, inet, lte, br1], label: "STAMP answer", color: "#7048e8"}]
```

**Task 1.** On `inet`, end the last lab's loss (`tc qdisc del dev eth1 root`). On `ctl`, add LTE to
`/etc/sdwan/intent.yaml` in three places, and to voice's list, then publish:

```yaml
transports:
  mpls: {}             # the private line
  inet: {}             # broadband Internet
  lte: {metered: true} # a mobile link, paid by the gigabyte: probed once a second, a last resort
sites:
  hq:
    {index: 0, as: 65100, role: hub, router_id: 10.0.0.1, lan: 10.0.0.0/24,
     wan: {mpls: 172.16.0.2, inet: 198.51.100.2, lte: 198.51.100.2}}   # LTE reaches hq over the Internet
  br1:
    {index: 1, as: 65101, router_id: 10.1.0.1, lan: 10.1.0.0/24,
     wan: {mpls: 172.16.1.2, inet: 203.0.113.2, lte: 192.0.2.2}}
```

```yaml
    prefer: [mpls, inet, lte]     # under voice; bulk keeps [inet, mpls]
```

```bash on:ctl
sdwan-ctl publish
```

Then look at the new tunnel on `br1`:

```bash on:br1
wg show wgl-hq
ip rule | head -2; ip route show table 13
sdwan-agent paths
```

```text
interface: wgl-hq
  listening port: 53000
  fwmark: 0x103

peer: cVFRMmc4T+PnTKvN/9kyqrwVUdConwQoByYhtcKK6Bc=
  endpoint: 198.51.100.2:53001
  allowed ips: 0.0.0.0/0
  latest handshake: 1 minute, 54 seconds ago
  transfer: 108.34 KiB received, 109.36 KiB sent
0:	from all lookup local
13:	from all fwmark 0x103 lookup 13
default via 192.0.2.1 dev eth4 
measured 2 s ago; classes chosen by the controller
tunnel   dscp probes loss % there/back delay there   back jitter there   back
wgi-hq     46     97      0        0/0        1.14   1.22         1.31   1.31
wgi-hq      0     97      0        0/0        1.13   0.63         1.09   0.67
wgl-hq     46     10      0        0/0       32.53  31.01         7.27   8.16
wgl-hq      0     10      0        0/0       31.05  32.03          5.8   6.28
wgm-hq     46     97      0        0/0        0.84   1.27          0.8   1.45
wgm-hq      0     96      0        0/0        0.96   1.01            1   1.04
class bulk: via inet
class voice: via mpls
```

(`wg show` also prints the keys; they are left out here.) Table 13's one route is the default through
`192.0.2.1`, the mobile provider.

### What happened

The controller gave `br1` a third tunnel, `wgl-hq`, to `hq`'s Internet address on its own port (53001), and
`br1` probes it with 10 test packets per window where the wired tunnels get about 100. That keeps the cost
down, and it makes the numbers coarse: one lost probe out of ten is 10% loss.

The mobile link is also slower
and less even than the wired ones: `lte` delays each packet by 30 ms, give or take up to 10 ms, each way
(`tc qdisc show` on `lte`, this lab's choice), so its delay is about 31 to 33 ms each way and its jitter 6 to
8 ms, where the wired tunnels show about 1 ms of each. Both are well inside voice's 150 ms and 40 ms. Nothing uses the tunnel yet:
voice's first choice, the private Wide Area Network (WAN), meets its limits.

```quiz
question: "Why does br1 send only ten probes per window into wgl-hq?"
choices:
  - text: "LTE is metered: every probe costs, so it is probed once a second instead of ten times"
    correct: true
    why: "metered_every: 1 in the configuration. The price is coarser numbers: each lost probe is 10% of the window."
  - text: "LTE can't carry more than one packet a second"
    why: "It can carry far more; the controller chose the low rate to save data."
  - text: "Because no class uses it yet"
    why: "Probes run on every tunnel all the time, whether a class uses it or not."
```

## Part 2: the private WAN goes dark

```show
title: Voice falls back to the Internet
text: Step through the private WAN's line to br1 being cut.
simplifies: Only br1's voice is drawn; hq moves its own voice the same way.
start:
  ports: {mpls:eth2: {text: "down", tone: bad}}
simulate:
  - caption: br1's probes on wgm-hq stop coming back. The controller moves voice to the next path in its list that meets the limits, the Internet.
    send: [{path: [br1, inet, hq], label: "voice via wgi-hq", color: "#e8590c"}]
  - caption: LTE meets the limits too, but it is third in voice's list and stays unused.
    ports: {br1:eth4: {text: "idle", tone: info}}
```

**Predict.** Voice's list is `[mpls, inet, lte]`, and both the Internet and LTE are clean. Where does voice go?

**Task 2.** On `mpls`, cut the line to `br1`:

```bash on:mpls
ip link set eth2 down
```

```bash on:ctl
sdwan-ctl log | tail -2
```

```bash on:br1
sdwan-agent paths
ip route show table 201
```

```text
02:47:05 hq voice: mpls -> inet (mpls: loss 9.2 % > 1 %)
02:47:06 br1 voice: mpls -> inet (mpls: loss 18.6 % > 1 %)
measured 0 s ago; classes chosen by the controller
tunnel   dscp probes loss % there/back delay there   back jitter there   back
wgi-hq     46     95      0        0/0        1.35   1.18         1.77   1.27
wgi-hq      0     95      0        0/0           1   1.51         1.12   1.67
wgl-hq     46     10      0        0/0       31.93  32.84         6.78   9.98
wgl-hq      0     10      0        0/0       32.61  33.99          8.6   6.64
wgm-hq     46     88    100        0/0           -      -            -      -
wgm-hq      0     88    100        0/0           -      -            -      -
class bulk: via inet
class voice: via inet
10.0.0.0/24 dev wgi-hq scope link 
```

### What happened

Two to three seconds after the cut, both edges moved voice to the Internet, the first path in the list
that meets the limits. A few seconds later every probe in `br1`'s window over `wgm-hq` was lost: 100%, with
no delay to show. (The `0/0` means the probes weren't counted as lost one way or the other: with no answers
at all, there is no reflector count to compare.)

```quiz
question: "Both the Internet and LTE meet voice's limits. Why did voice take the Internet?"
choices:
  - text: "It comes first in voice's prefer list"
    correct: true
    why: "The controller takes the first path in the list that meets the limits. LTE is last on purpose."
  - text: "LTE is metered, and metered paths are never used"
    why: "They are used, by classes that list them, when nothing ahead of them meets the limits."
  - text: "The Internet had the lower delay"
    why: "It did, about 1 ms against LTE's 32, but the controller doesn't pick the best numbers, only the first path that meets the limits."
```

## Part 3: the branch's broadband goes bad too

```show
title: Voice goes to LTE, bulk doesn't
text: Step through br1's broadband line losing 10% of what br1 sends.
simplifies: The numbers are from one run; br1's other tunnels are left out.
start:
  ports: {mpls:eth2: {text: "down", tone: bad}, br1:eth3: {text: "loss 10%", tone: bad}}
simulate:
  - caption: Voice's probes over wgi-hq lose 3.2%. The only path left that meets voice's limits is LTE, about 30 ms each way, so voice moves there.
    send: [{path: [br1, lte, inet, hq], label: "voice via wgl-hq", color: "#e8590c"}]
  - caption: Bulk doesn't list LTE. Its only alive path is the lossy Internet, so it stays there and loses packets, and LTE carries no bulk byte.
    send: [{path: [br1, inet, hq], label: "bulk via wgi-hq", color: "#1c7ed6"}]
```

**Predict.** Bulk's list is `[inet, mpls]`, without LTE. With the private WAN down and the Internet losing
10%, where does bulk go?

**Task 3.** On `br1`, make its own broadband line lose 10% of what it sends:

```bash on:br1
tc qdisc replace dev eth3 root netem loss 10%
```

Wait 20 seconds, then:

```bash on:ctl
sdwan-ctl log | tail -3
sdwan-ctl paths br1
```

```text
02:47:05 hq voice: mpls -> inet (mpls: loss 9.2 % > 1 %)
02:47:06 br1 voice: mpls -> inet (mpls: loss 18.6 % > 1 %)
02:51:58 br1 voice: inet -> lte (inet: loss 3.2 % > 1 %)
br1: report 3 s ago
  tunnel   dscp loss % delay ms jitter ms   (from this site toward the far end)
  wgi-hq     46    2.2     1.44      1.71
  wgi-hq      0    5.3     1.09      1.14
  wgl-hq     46      0    30.31      8.66
  wgl-hq      0      0    32.17      6.64
  wgm-hq     46    100        -         -
  wgm-hq      0    100        -         -
  class bulk: via inet, 0 moves in the last 60 s
  class voice: via lte, 0 moves in the last 60 s
```

### What happened

Once the Internet's loss in `br1`'s window crossed voice's 1% (3.2% at that round), the controller moved voice
to LTE, the last path in its list and the only one meeting its limits: no loss, about 30 ms of delay and 7 to
9 ms of jitter, inside voice's 150 ms and 40 ms. Bulk never moved: LTE isn't in its list, and the private WAN
is dead, so it stayed on the lossy Internet, at 5.3% for its own mark.

LTE's numbers are coarse, though: ten probes per window, so a single lost one reads as 10%, over voice's 1%.
Had one been lost, no path would have met voice's limits, and the controller's last resort takes the least
lossy path that isn't metered: voice would have gone back to the Internet at 2 to 5%. A longer window or more
probes on LTE while voice depends on it would tell a cheap path's one unlucky probe from a lossy line.

```quiz
question: "One of LTE's ten probes in the window is lost while the Internet shows 3% loss. What does the controller do with voice?"
choices:
  - text: "Move it to the Internet: LTE now reads 10%, nothing meets the limits, and the last resort takes the least lossy unmetered path"
    correct: true
    why: "Ten probes per window give 10% steps. With no path meeting the limits, last_resort() prefers what isn't metered while it is alive."
  - text: "Keep it on LTE, since LTE still has the lowest loss over a minute"
    why: "The controller judges only the last 10 s window, and LTE's one lost probe makes it 10% there."
  - text: "Wait for the hold time before moving"
    why: "The hold applies to coming back to a better path, not to leaving one."
```

## Part 4: the lines come back

```show
title: Back to the private WAN
text: Step through both wired lines recovering.
simplifies: The hold time of 30 s is drawn as one step.
simulate:
  - caption: br1's broadband is clean again and the private WAN's line is back up. Probes on wgm-hq come back.
    send: [{path: [br1, mpls, hq], label: "STAMP", color: "#2b8a3e"}]
  - caption: After 30 seconds without a lost probe, voice returns to its first choice. LTE goes quiet again.
    send: [{path: [br1, mpls, hq], label: "voice via wgm-hq", color: "#e8590c"}]
```

**Task 4.** On `br1`, take the loss off its broadband, and on `mpls`, bring the line back:

```bash on:br1
tc qdisc del dev eth3 root
```

```bash on:mpls
ip link set eth2 up
```

Wait a minute, then on `ctl`:

```bash on:ctl
sdwan-ctl log | tail -8
sdwan-ctl paths br1
```

```text
02:41:50 published version 10: topology hub-spoke, 2 sites, segments ['default']
02:42:12 br1 bulk: mpls -> inet (inet meets the limits again)
02:47:05 hq voice: mpls -> inet (mpls: loss 9.2 % > 1 %)
02:47:06 br1 voice: mpls -> inet (mpls: loss 18.6 % > 1 %)
02:51:58 br1 voice: inet -> lte (inet: loss 3.2 % > 1 %)
02:56:24 published version 11: topology hub-spoke, 2 sites, segments ['default']
02:58:19 br1 voice: lte -> mpls (mpls meets the limits again for 30 s)
02:58:19 hq voice: inet -> mpls (mpls meets the limits again for 30 s)
br1: report 1 s ago
  tunnel   dscp loss % delay ms jitter ms   (from this site toward the far end)
  wgi-hq     46      0     1.38      1.46
  wgi-hq      0      0     0.82      0.79
  wgl-hq     46      0    31.23      8.15
  wgl-hq      0      0     30.1      6.52
  wgm-hq     46      0     1.25      1.19
  wgm-hq      0      0     0.98      0.91
  class bulk: via inet, 0 moves in the last 60 s
  class voice: via mpls, 0 moves in the last 60 s
```

(The capture's run published the intent once more, at 02:56:24, before this part; it changed nothing.)

### What happened

The first lines are the earlier parts: bulk settling on the Internet after the last lab, the cut line, then
voice going to LTE once the Internet lost too much. Once the private WAN's line was up again, neither edge
moved voice back at once: each waited until the private WAN had met voice's return limit for 30 s, "mpls
meets the limits again for 30 s", and both moved at 02:58:19. In the last lines every tunnel is clean, voice
is back on `mpls`, LTE carries only its probes again, and bulk, which never had LTE in its list, is on the
Internet.

The return follows the same rules as in `paths-steer-hysteresis`: the private WAN must lose nothing for
30 seconds before voice goes back, so a line that comes back and drops again doesn't drag calls with it.

Your log may differ for `br1`. The hold time only applies while the path voice is on still meets its limits.
In another run, LTE's jitter went over voice's limit 21 seconds after the private WAN came back, and `br1`
didn't wait: `br1 voice: lte -> mpls (lte: jitter 42.52 ms > 40 ms)`. A path that breaks a limit is left at
once, for the first path in the list that meets them, and the private WAN already did.

LTE is probed once a
second, so its window holds about ten probes: a single probe held up by about 190 ms would put two steps that size
among nine and lift the average past 40 ms on its own. `hq`, on the clean Internet, still
waited its 30 seconds in that run: `hq voice: inet -> mpls (mpls meets the limits again for 30 s)`.

```quiz
question: "The branch manager asks for backups to use LTE when both wired lines are down. What would you change?"
choices:
  - text: "Add lte to the end of bulk's prefer list"
    correct: true
    why: "A class uses only the transports in its list. Last in the list, LTE is used only when nothing ahead meets the limits."
  - text: "Remove metered: true from LTE"
    why: "Bulk still wouldn't use it without lte in its list, and every probe would cost ten times as much."
  - text: "Nothing: metered transports are used by every class when the others fail"
    why: "Only by classes that list them. Bulk stayed off LTE in Part 3."
```

## Explore: how often to probe a metered link

The **Experiments** tab of the viewer (on the lab page, **⛶ Open the viewer**) has a run for this lab. Each
run publishes the LTE probe interval you pick, cuts or restores the private WAN, sets the loss on `br1`'s
broadband, then watches `ctl`'s choice for `br1`'s voice every second for 45 seconds, and counts the test
packets `br1` has in its 10 s window for each tunnel.

1. Cut the private WAN, set 10% loss on the broadband and LTE at 1 s, and run. How long until voice is on
   LTE? **Pin** the run.
2. Run again with LTE at 0.2 s. Faster? And what do five times the probes cost on a link paid by the
   gigabyte?
3. Run with LTE at 3 s. Count the LTE probes in the window, then read the verdict, and `decide()` in
   `sdwan-ctl` on `ctl` (`grep -n "probes" /usr/local/bin/sdwan-ctl`): why did nothing move?
4. **Reset** the levers when you're done: the private WAN is back, the broadband clean, LTE at 1 s.

## Summary

- A metered transport is probed once a second instead of ten times, which saves data and makes its numbers coarse: one lost probe reads as 10% loss.
- A class uses only the transports in its own list, in order. LTE stood last in voice's list and was missing from bulk's, so no bulk byte crossed it.
- The controller takes the first path that meets the limits. With the private WAN cut, voice went to the Internet although LTE was clean too.
- When the Internet lost packets as well, voice moved to LTE and bulk stayed on the lossy Internet.
- When no path meets the limits, the last resort is the least lossy path that isn't metered, as long as one is alive.
- Two tunnels to the same address need a mark on the outer packets and a policy routing rule that sends the marked ones to a routing table of their own, or both leave by the same line.
- When the lines recovered, voice waited until the private WAN had been clean for 30 s. A path that breaks a limit is left at once, without that wait.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Metered transport | a link paid by volume, probed slowly and kept off other classes' lists | A metered transport |
| Preference list | the transports a class may use, best first | A metered transport |
| Last resort | the controller's choice when no path meets the limits | A metered transport |
| Resolution of a window | the smallest loss step a window can show: 10% with ten probes | A metered transport |
| FwMark | the mark WireGuard puts on a tunnel's outer packets, so that a rule can pick their routing table | br1's way out over LTE |
| Policy routing rule | a rule that sends packets with a given mark to a given table | br1's way out over LTE |

## Verify

```console
labctl check paths-steer-three-transports
```

## Security lens

- A backup link that is rarely used is rarely watched. Its tunnel needs the same keys, filters and logging as
  the others; a stale configuration on it is found on the worst day.
- A metered link can be abused to cost money: anything that can make the wired paths look bad (dropping
  probes) can push traffic onto it. Keep the list of classes allowed on it short.

## Further consideration

1. With one probe a second, a single loss is 10%. How would you probe a metered link so that its numbers are
   useful without paying for many probes?
2. Mobile networks often put a branch behind carrier-grade network address translation (NAT). What would that change for `wgl-hq`?

## Reference

- Donenfeld, [WireGuard: Next Generation Kernel Network Tunnel](https://www.ndss-symposium.org/ndss2017/ndss-2017-programme/wireguard-next-generation-kernel-network-tunnel/), Network and Distributed System Security Symposium 2017: abstract (layer-3 tunnel as a Linux kernel virtual interface, replacing IPsec and TLS-based VPNs such as OpenVPN) (Concepts, fold)
- [wg(8)](https://man7.org/linux/man-pages/man8/wg.8.html): `fwmark`, `latest handshake` (Concepts, Part 1)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): `fwmark` rules and tables (Concepts)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): `loss` (Part 3)
- The lab's `sdwan_policy.py`: `decide()` and `last_resort()` (Concepts, Part 3)
- Lab run on Dec 25: every output above
