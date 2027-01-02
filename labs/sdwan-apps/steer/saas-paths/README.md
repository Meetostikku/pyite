# Choosing an exit per SaaS app

## Introduction

**Where the series is.** `apps-steer-breakout` sent the Software as a Service (SaaS) class out of `br1`'s own
broadband, and `apps-reading-breakout` described choosing an exit per class. One exit for the whole class is
still a fixed choice: when the broadband gets slow, every SaaS app suffers, whether it minds or not.

**What this lab does.** The branch measures each app over each exit, with the same handshake the app's own
connections start with, and picks an exit per app against that app's own limit. Moving an app costs its
running connections, so the rule averages several probes before it moves anything.

**Where it came from.** The caution about moving too often is old in routing: route flap damping for the Border
Gateway Protocol (BGP) addressed it in November 1998. A fold in the concepts section below tells that story.

**Where this lab fits.** It is the fifth of six labs in the `apps-steer` series of `sdwan-apps`, after
`apps-steer-breakout`. `apps-steer-flows` starts where it ends and reads which app went which way.

## Before you start

- `apps-steer-breakout`: the Software as a Service (SaaS) class leaves by `br1`'s broadband (table 200), with
  Network Address Translation (NAT) and a default-deny inbound policy.
- `wan-sd-wan-by-hand`, Part 2: `sla-steer`, which probes each path and moves a class when its path breaks
  the service level.
- `apps-reading-breakout`, the section on choosing per class.

## Scenario

Local breakout made the SaaS apps fast, until this afternoon. `br1`'s broadband provider is having a bad day:
everything it sends towards the branch arrives about 40 ms late. The payroll app doesn't mind; a page that
loads a little slower is fine. The video app minds a great deal: calls stutter.

Head office's broadband is fine, and `br1` has a second way to the Internet: through the tunnel over the
private Wide Area Network (WAN), `wgm`, and out of `hq`. The network team wants **each SaaS app to use the
exit that suits it, measured, not guessed**:

| App | Limit | Exits, preferred first |
|---|---|---|
| `video.example` | 20 ms | direct (breakout), then head office |
| `payroll.example` | 200 ms | direct, then head office |

`br1` has a helper for it, `saas-pick`. Commercial Software-Defined Wide Area Network (SD-WAN) products do this with a controller that collects
measurements from every branch and pushes the decision; `sdwan-paths` builds that loop for classes. Here the
branch measures and decides for itself, as `sla-steer` did, so that every step is on one box you can read:
`cat /usr/local/bin/saas-pick` shows the whole helper.

## Concepts for this lab

### Probing over a chosen exit

To compare exits, `br1` must send a probe out of each one on purpose. It does it with marks, the same tool
as the classes: a socket can mark every packet it sends (`socket(7)` describes `SO_MARK` as setting "the mark
for each packet sent through this socket"), and an `ip rule` sends each probe mark to its own table:

| Exit | Probe mark | Table | Its default route |
|---|---|---|---|
| `direct` | `0x31` | 201 | via `203.0.113.1` dev `eth3` (the broadband) |
| `hq` | `0x32` | 202 | dev `wgm` (the tunnel over the private WAN; `hq` sends it on) |

The probe is the app's own first step: a Transmission Control Protocol (TCP) handshake to the app's
address on port 443, timed from the Synchronize (SYN) to the connection being open. It measures one round trip on the very
path the app's traffic would take, through the same NAT. A ping would measure a path too, but providers
sometimes treat Internet Control Message Protocol (ICMP) differently from the traffic that matters.

The handshake is a good yardstick because TCP can't skip it. Its "principal reason", the TCP specification,
Request for Comments (RFC) 9293, says, "is to prevent old duplicate connection initiations from causing confusion"
([RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5)), so every new connection pays one round
trip before any data moves. Timing that round trip on each exit measures the first wait a user's new
connection would see.

### The rule, and where the decision goes

Every 2 seconds, for each app, `saas-pick` looks the name up through `br1`'s own resolver (so the name list
in `apps-steer-dns-sets` sees it too), probes each exit and keeps the last 5 results. An exit is good if its
average is within the app's limit and at most 1 of the 5 probes was lost. The app uses the first good exit in
its list; if none is good, the first in its list.

The decision becomes a route in table 200, the SaaS class's table: one `/32` route per address of the app. A
`/32` is more specific than table 200's default, so it wins for that address (longest prefix match), and the
other apps keep the default. "direct" is no route of its own: the address falls back to the default, the
breakout.

```text
table 200
default via 203.0.113.1 dev eth3        ← the class: breakout
192.0.2.10 dev wgm scope link           ← video.example's own pick: head office
```

### What moving costs

A route change moves every packet to that address at once, the packets of running connections too. A
connection that was broken out has `br1`'s address `203.0.113.2` as its source; moved to head office, its
packets leave with `hq`'s `198.51.100.2`, and the app knows no such connection. `apps-primer` showed this as
the last step of "Classify once, then follow the mark".

So a change of exit helps new connections, and the
running ones start again. That is also why the rule needs 5 probes, not one: moving costs something, so it
shouldn't happen because of one slow packet.

An exit picker that moves an app on every slow probe would make the app flip between exits, with its connections
restarting each time. Routing protocols met the same problem on a larger scale (see the fold below).

<details class="deeper"><summary>Going deeper: flap damping, the same caution in routing</summary>

The caution about moving too often is old in routing. Route flap damping for BGP, specified in
November 1998, starts from the observation
that "to maintain scalability of a routed internet, it is necessary to reduce the amount of change in routing
state", and that heavy update load can in the worst case cause "a stable oscillation"
([RFC 2439 §1](https://www.rfc-editor.org/rfc/rfc2439.html)). An exit picker without an average risks the same thing on
a small scale.

</details>

## Part 1: measure both exits

```show
title: One probe per exit
text: Step through saas-pick probing video.example over each exit.
simulate:
  - caption: saas-pick looks up video.example through br1's resolver and gets 192.0.2.10.
    ports: {br1:eth1: {text: "video.example = 192.0.2.10", tone: info}}
  - caption: A TCP handshake to 192.0.2.10 port 443 with mark 0x31. Table 201 sends it out of the broadband.
    send:
      - {path: [br1, inet, video], label: "SYN · 0x31", color: "#2b8a3e"}
      - {path: [video, inet, br1], label: "SYN-ACK", color: "#2b8a3e", at: 1}
  - caption: The same with mark 0x32. Table 202 sends it into wgm; hq takes it out to the Internet.
    send:
      - {path: [br1, mpls, hq, inet, video], label: "SYN · 0x32", color: "#1c7ed6"}
      - {path: [video, inet, hq, mpls, br1], label: "SYN-ACK", color: "#1c7ed6", at: 1}
  - caption: Both are within 20 ms. The first in video's list, direct, is good, so video.example keeps the breakout.
    ports: {br1:eth3: {text: "video → direct", tone: ok}}
```

**Task 1.** On `br1`, make the probe tables and rules, write the apps' list, and start `saas-pick`:

```bash on:br1
ip route replace default via 203.0.113.1 dev eth3 table 201
ip route replace default dev wgm table 202
ip rule add fwmark 0x31 table 201 priority 301
ip rule add fwmark 0x32 table 202 priority 302
cat > /etc/saas-pick.conf <<'EOF'
# exit <name> <probe mark> <route in table 200, or - for the table's default (breakout)>
exit direct 0x31 -
exit hq     0x32 dev wgm
# app <name> <port> <max ms> <exits, preferred first>
app video.example   443 20  direct hq
app payroll.example 443 200 direct hq
EOF
saas-pick start
```

| Line | Meaning |
|---|---|
| `exit direct 0x31 -` | the exit `direct` is probed with mark 0x31; an app using it gets no route of its own in table 200 |
| `exit hq 0x32 dev wgm` | the exit `hq` is probed with mark 0x32; an app using it gets `<address>/32 dev wgm` in table 200 |
| `app video.example 443 20 direct hq` | probe `video.example` on port 443; good means 20 ms or less; prefer `direct`, else `hq` |

```bash on:br1
saas-pick status
```

```text
running
07:14:15
video.example 192.0.2.10 (limit 20 ms): direct 0.2 ms, hq 1.5 ms -> direct
payroll.example 192.0.2.18 (limit 200 ms): direct 0.2 ms, hq 1.1 ms -> direct
changes:
07:14:01 started
07:14:01 video.example: (none) -> direct (direct 0.4 ms, hq 2.3 ms; limit 20 ms)
07:14:01 payroll.example: (none) -> direct (direct 0.4 ms, hq 4.3 ms; limit 200 ms)
```

### What happened

Both apps are reached faster directly, as expected: the way through head office crosses the private WAN
and `hq` first. Both picks are `direct`, so table 200 still has only its default. The lab's network has no
distance in it, so these figures are fractions of a millisecond; in service they would be tens.

```quiz
question: "Why does the hq probe for video.example leave with hq's address and not br1's?"
choices:
  - text: "It goes into wgm with br1's tunnel address, and hq's NAT rewrites it as it leaves for the Internet"
    correct: true
    why: "Table 202 sends it into the tunnel; hq masquerades everything from 10.0.0.0/8 leaving its broadband, the tunnel addresses included. The probe tests exactly what the app's traffic would meet."
  - text: "br1's masquerade rule rewrites it"
    why: "br1's rule matches only packets leaving eth3. The probe leaves by wgm."
  - text: "The probe sets its source address to hq's"
    why: "A probe can't send from an address that isn't its own; the rewrite happens at hq."
```

## Part 2: a slow broadband, two different answers

```show
title: The same delay, two decisions
text: Step through the broadband getting slow and saas-pick deciding per app.
simulate:
  - caption: The broadband provider delays everything it sends towards br1 by 40 ms. The direct probe's SYN-ACK arrives late.
    ports: {inet:eth2: {text: "+40 ms", tone: warn}}
    send:
      - {path: [video, inet, br1], label: "SYN-ACK · late", color: "#e8590c"}
  - caption: video.example's direct average goes over 20 ms; hq is still good. saas-pick adds 192.0.2.10/32 dev wgm to table 200.
    ports: {br1:eth2: {text: "video → hq", tone: ok}}
    send:
      - {path: [pc1, br1, mpls, hq, inet, video], label: "video · via hq", color: "#1c7ed6"}
  - caption: payroll.example's direct average is about 40 ms, well within its 200. It stays direct.
    send:
      - {path: [pc1, br1, inet, payroll], label: "payroll · direct", color: "#2b8a3e"}
```

**Predict.** The delay is on the provider's side of `br1`'s broadband. Does the tunnel over the Internet,
`wgi`, avoid it?

**Task 2.** Make the broadband slow: on `inet`, the provider's router, add 40 ms to everything it sends
towards `br1`:

```bash on:inet
tc qdisc replace dev eth2 root netem delay 40ms
```

Wait 10 seconds, then on `br1`:

```bash on:br1
saas-pick status
ip route show table 200
```

```text
running
07:14:28
video.example 192.0.2.10 (limit 20 ms): direct 41.3 ms, hq 5.4 ms -> hq
payroll.example 192.0.2.18 (limit 200 ms): direct 40.6 ms, hq 1.6 ms -> direct
changes:
07:14:01 started
07:14:01 video.example: (none) -> direct (direct 0.4 ms, hq 2.3 ms; limit 20 ms)
07:14:01 payroll.example: (none) -> direct (direct 0.4 ms, hq 4.3 ms; limit 200 ms)
07:14:22 video.example: direct -> hq (direct 25.2 ms, hq 5.6 ms; limit 20 ms)
default via 203.0.113.1 dev eth3
192.0.2.10 dev wgm scope link
```

And from the laptop:

```bash on:pc1
curl -sk -w " %{time_total}s\n" https://video.example/; curl -sk -w " %{time_total}s\n" https://payroll.example/
```

```text
video.example: hello, seen from 198.51.100.2
 0.052254s
payroll.example: hello, seen from 203.0.113.2
 0.173818s
```

### What happened

The same slow link, two decisions. The video app moved to head office as soon as its 5-probe average went
over 20 ms (25.2 ms in the log, while the window still held some fast probes), and now loads in about 50 ms; the payroll app stayed direct
and loads in about 170 ms, still within what it asked for. Neither app knows: the video app just sees
requests from head office's address again.

The answer to the Predict: no. `wgi` crosses the same provider, so its packets are delayed too. The `hq`
exit is good because it uses `wgm`, over the other provider. An exit is only as independent as the
underlay under it.

```quiz
question: "The broadband recovers. What does saas-pick do with video.example, and when?"
choices:
  - text: "It moves it back to direct once the last 5 direct probes average 20 ms or less: within about 10 seconds"
    correct: true
    why: "direct is first in video's list, so it is chosen whenever it is good; the window of 5 probes, 2 seconds apart, has to forget the slow ones first."
  - text: "Nothing: once an app is on hq it stays there"
    why: "Each round picks the first good exit in the list. There is no stickiness in this helper, which is one reason the sdwan-paths module adds hysteresis: separate thresholds for leaving and returning, and a time to hold before the return."
  - text: "It moves it back at the first fast probe"
    why: "The average over 5 probes keeps one fast probe from moving it, the same way it kept one slow probe from moving it away."
```

## Part 3 — Explore: how slow before each app moves

Task 2 tried one delay. Each app has its own limit, so there is a range of delays where the two apps
disagree, and a delay where they agree again. Find both on the **Viewer**'s **Runs** tab. The lever is:

| Lever | What it sets | The command it runs |
|---|---|---|
| **Broadband delay towards br1** | delay on `inet`'s `eth2`, everything the provider sends towards `br1`, 0 to 250 ms | `tc qdisc replace dev eth2 root netem delay 40ms` on `inet` |

**▶ Run** opens `https://video.example/` and `https://payroll.example/` from `pc1` every 2 seconds for 24
seconds, times each with `curl`, and reads `saas-pick`'s status on `br1` each time. `saas-pick` averages its
last 5 probes, 2 seconds apart, so it needs about 10 seconds to follow a new delay: the page tiles count only
the second half of the run. **Reset** puts back the finished design, 40 ms.

```show
title: One lever, two limits
text: Step through what the delay lever does to each app's decision.
simulate:
  - caption: Below 20 ms of delay, both apps are within their limits and leave directly.
    send:
      - {path: [pc1, br1, inet, video], label: "video · direct", color: "#2b8a3e"}
      - {path: [pc1, br1, inet, payroll], label: "payroll · direct", color: "#2b8a3e", at: 1}
  - caption: Between 20 and 200 ms, video's limit is broken and payroll's isn't. Video goes through head office.
    ports: {inet:eth2: {text: "+ delay", tone: warn}}
    send:
      - {path: [pc1, br1, mpls, hq, inet, video], label: "video · via hq", color: "#1c7ed6"}
  - caption: Over 200 ms, payroll's limit is broken too, and both apps use head office.
    send:
      - {path: [pc1, br1, mpls, hq, inet, payroll], label: "payroll · via hq", color: "#1c7ed6"}
```

**Predict, then run:** at 0 ms, 40 ms and 220 ms, which exit does each app use, and how long does each page
take? Pin the 0 ms run and compare. Then try 10 ms: is a page that takes a little longer always on the slower
exit?

A probe is one round trip (the TCP handshake); a page is several (the handshake, the Transport Layer Security (TLS) handshake, the
request). So the page time grows by a few times the delay while the app stays direct, and drops back to head
office's time once `saas-pick` moves it.

## Summary

- To compare exits, the edge sends a probe out of each one on purpose: a mark on the probe's socket and an ip rule per exit choose the way.
- The probe is a TCP handshake to the app itself, so it measures one round trip on the path the app's traffic would take, through the same NAT.
- Each app has its own limit and its own list of exits. It uses the first exit in the list that is good.
- The decision is a route for one address in the class's table. It is more specific than the table's default, so it moves that app and no other.
- With the same slow broadband, the video app moved to head office and the payroll app stayed direct, because their limits differ.
- Moving an app breaks its running connections, because their public source address changes. That is why the decision uses the average of 5 probes and not a single one.
- An exit is only as independent as the provider under it: the tunnel over the Internet crosses the same slow broadband.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Exit | A way for the app's traffic to reach the Internet, here direct or through head office | Scenario |
| Probe | A TCP handshake to the app's address, timed over one chosen exit | Probing over a chosen exit |
| Probe mark | The mark on a probe's packets that sends it to one exit's table | Probing over a chosen exit |
| Limit | The longest average handshake time an app accepts from an exit | The rule, and where the decision goes |
| Good exit | An exit whose average is within the app's limit, with at most 1 of the last 5 probes lost | The rule, and where the decision goes |
| Longest prefix match | The most specific route to an address wins, so a route for one address beats the default | The rule, and where the decision goes |
| Underlay | The provider network that a tunnel or an exit really crosses | Part 2: a slow broadband, two different answers |

## Verify

```console
labctl check apps-steer-saas-paths
```

## Security lens

- The `hq` exit is also the way through head office's web filter. Moving an app there is safe; moving an app
  the other way (from inspected to direct) because of a measurement is a policy decision, and the list in
  `/etc/saas-pick.conf` is where it is made. Review it like a firewall rule.
- `saas-pick` trusts what it measures. Anyone who can delay or drop its probes on one path can push an app
  onto the other. That is a nuisance, not a breach, because both exits are company paths; never let a
  measured decision choose between an inspected and an uninspected path for traffic that must be inspected.
- The probes open real TCP connections to the SaaS provider, two every 2 seconds per app. Providers notice
  that kind of thing; keep the probe rate low and the probe to a handshake.

## Further consideration

1. Both apps are judged by one number, the TCP handshake time. What would you measure for the video app
   instead, and what would it cost?
2. A SaaS name resolves to many addresses, one per region. `saas-pick` probes the first. What could go wrong,
   and what would you change?

## Reference

- [socket(7)](https://man7.org/linux/man-pages/man7/socket.7.html): `SO_MARK` (Concepts)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): `fwmark` and rule priorities (Task 1)
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): routes in a table, longest prefix first (Concepts)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): `delay` on a router's egress (Task 2)
- [RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5): the TCP three-way handshake the probe times, and its principal reason, old duplicate connection initiations (Concepts)
- [RFC 2439 §1](https://www.rfc-editor.org/rfc/rfc2439.html): BGP Route Flap Damping (Villamizar, Chandra and Govindan, November 1998), reducing routing change, oscillation under load (Concepts, What moving costs)
- Lab runs on Dec 24: the `saas-pick status`, table 200 and `curl` outputs above
