# Find the slow hop: network time against server time

## Introduction

**Where this picks up.** `trace-shop-instrument` turned tracing on in the shop and read one order as a trace; tracing's own story is in `trace-primer`. This lab uses those traces for the question that started it all: where did the time go?

**The problem.** From the customer's side a congested link and a slow program look the same: the order is slow. A trace can tell them apart because one call between two services is measured twice, once by the caller and once by the service that answers, each on its own machine with its own clock. The difference between the two is time spent between the services. Google's Dapper tracer met the clock side of this problem too; a fold in the Concepts tells how it handled it.

**Where this lab fits.** This is the second of four labs in the `trace-shop` series, in "Tracing with OpenTelemetry". It comes after `trace-shop-instrument` and before `trace-shop-sampling`, which starts keeping only some of these traces.

## Before you start

- `trace-shop-instrument`: the shop's spans in Jaeger, and `trace-table`, which prints them per order.
- `trace-primer`: span kinds, and why a client span and the server span it caused are two measurements of one call.
- `tcp-connections`: the three-way handshake. It explains why 40 ms of delay costs these orders more than 40 ms.

## Scenario

The shop's team gets a complaint: orders that took 15 ms yesterday take 100 ms today. Nothing in front or back was changed. Is it the code, or the network between them? In this lab you cause the problem yourself, twice: once on the network, once in back's code. Then you see how a trace tells the two apart, and how you go from "between front and back" to "this link".

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| cli1 | a customer: `orders N` | | eth1 192.168.1.10/24 → r1 |
| front | the shop's web front, port 8080 | | eth1 192.168.2.10/24 → r1 |
| r1 | FRR, static routes | 10.255.0.1 | eth1 192.168.1.1/24 → cli1, eth2 192.168.2.1/24 → front, eth3 192.168.9.1/24 → obs, eth4 10.0.12.0/31 → r2 |
| obs | the OpenTelemetry Collector and Jaeger; `trace-table` | | eth1 192.168.9.10/24 → r1 |
| r2 | FRR, static routes | 10.255.0.2 | eth1 10.0.12.1/31 → r1, eth2 192.168.3.1/24 → back |
| back | the stock service, port 8081 | | eth1 192.168.3.10/24 → r2 |

The lab starts where `trace-shop-instrument` ended: both services trace every order, and their spans reach Jaeger through the Collector.

## Concepts for this lab

**Two clocks on one call.** front's `GET /stock` span is a **client** span: it starts before front connects to back and ends when front has read the answer. back's `GET /stock` span is a **server** span: it starts when back's code gets the request and ends when the code has written the answer.

Everything outside back's code (the connection's handshake, the request and the answer crossing the network, the operating systems on both ends) is in the client span and not in the server span. So **client minus server is time between the two services**. `trace-table`'s **network** column is exactly that.

| If this grows | then the time is |
|---|---|
| client span and server span, by the same amount | in back's own code |
| client span only | between the services: the network, connecting, or queues before back's code runs |
| neither, but front's server span does | in front's own code |

Both spans are measured on different machines, each with its own clock, but each span's duration is measured on one clock, so the subtraction works without the clocks agreeing.

**The clocks still matter for where a span sits.** Durations survive clock differences; start times don't. One thing is always true of a call: the client sends the request before the server receives it, and the server sends the answer before the client receives it.

So if a server span ever appears to start before its client span, or to end after it, the clocks disagree; the durations, and this lab's subtraction, are still sound. Google's Dapper tracer relied on the same rule (see the fold below).

<details class="deeper"><summary>Going deeper: clock skew in Dapper</summary>

**Clock skew in Dapper.** Google's Dapper tracer had the same problem with clocks: a span of one call holds timestamps from the client and the server, two machines, so its authors had to be mindful of clock skew. Their tools used the order that is always true of a call, the one the Concepts give. That gives a lower and an upper bound for where the server's timestamps can lie ([Sigelman et al., 2010](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), §2.1).

</details>

**netem.** netem, Linux's network emulator, is a queueing discipline (qdisc), the queue the kernel puts an interface's outgoing packets through ([tc(8)](https://man7.org/linux/man-pages/man8/tc.8.html)). It can delay, lose, duplicate or reorder the packets an interface sends ([tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html)). It works on the **way out** only: `tc qdisc replace dev eth4 root netem delay 40ms` on r1 delays what r1 sends towards r2, not what comes back.

**Why a new connection pays twice.** front.py opens a new Transmission Control Protocol (TCP) connection for every call: Python's `urllib.request` sends `Connection: close` with each request ([urllib.request](https://docs.python.org/3/library/urllib.request.html)). Before the request is read, two packets go from front to back: the synchronize (SYN) segment of the handshake, then the request itself, after back's SYN-ACK comes back. With 40 ms added in that one direction, each call waits at least 2 × 40 = 80 ms more. The answer, going the other way, isn't delayed.

```mermaid
sequenceDiagram
  participant F as front
  participant R as r1 (netem 40 ms toward r2)
  participant B as back
  F->>R: SYN
  R->>B: SYN (+40 ms)
  B->>F: SYN-ACK
  F->>R: ACK, GET /stock
  R->>B: ACK, GET /stock (+40 ms)
  Note over B: back's server span: about 6 ms
  B->>F: 200 OK
```

## Part 1 — A baseline

Before changing anything, measure how things are. A comparison needs a "before".

**Task 1.** On `cli1`, send 30 orders; then, on `obs`, read their traces:

```bash on:cli1
orders 30
```

```bash on:obs
trace-table --last 30 --rows 3
```

```text
200 answers: 30
ms: min 8.2  median 13.0  p95 35.9  max 42.7
```

```text
trace          front      call      back   network  status
30fa8ead         7.9       7.7       5.7       2.0  ok
c9319f3c         8.3       8.2       6.2       2.0  ok
4553bd70        10.9      10.8       5.9       4.9  ok
median           9.0       8.8       5.8       2.3  of the last 30 traces, 0 with an error
```

| Option | Meaning |
|---|---|
| `--last 30` | the newest 30 traces: this run's. The median line is over these |
| `--rows 3` | print the newest 3 of them, one row each |

```show
title: "The baseline, in two views"
text: "Task 1's two commands: what cli1 measured, and what the trace measured inside the shop."
simplifies: "This lab's capture; your numbers differ a little."
scene: {type: terminal, host: "cli1 and obs", prompt: "$", from: "trace-shop capture, Dec 25 (dispatch 20261224-181641-build-obs-tracing)"}
simulate:
  - caption: "cli1 times each order from its own side: connecting to front, the request, the answer. Median 13.0 ms."
    run:
      cmd: orders 30
      out: |
        200 answers: 30
        ms: min 8.2  median 13.0  p95 35.9  max 42.7
      hl: {"median 13.0": info}
  - caption: "Inside, front's call to back took 8.8 ms by front's clock, of which back's own code took 5.8 ms: 2.3 ms between them. That's the number to watch."
    run:
      cmd: trace-table --last 30 --rows 1
      out: |
        trace          front      call      back   network  status
        4553bd70        10.9      10.8       5.9       4.9  ok
        median           9.0       8.8       5.8       2.3  of the last 30 traces, 0 with an error
      hl: {"2.3": warn}
```

In this lab's capture: a median order of 13 ms as cli1 timed it, 9 ms inside front, of which back's own work was 6 ms and about 2 ms was between the two. The medians don't add up exactly (8.8 − 5.8 is 3.0, not 2.3): each column's median is taken on its own. cli1's time is larger than front's because it includes cli1's own connection to front.

```quiz
question: "In the baseline, cli1 timed a median order at 13.0 ms while front's server span had a median of 9.0 ms. What is in the difference?"
choices:
  - text: "cli1's own connection to front and the request and answer crossing r1, which happen outside front's server span"
    correct: true
    why: "cli1 times the order from its side, the way front's client span times the call to back. front's server span starts only when front's code gets the request."
  - text: "back's time, which cli1 counts and front doesn't"
    why: "front's server span contains its call to back: back's 5.8 ms is already inside the 9.0."
  - text: "The time Jaeger took to store the trace"
    why: "Spans are sent later, in the background. Storing them adds nothing to the order's answer."
```

## Part 2 — Delay one link

**Task 2.** On `r1`, add 40 ms of delay to everything it sends on eth4, towards r2:

```bash on:r1
tc qdisc replace dev eth4 root netem delay 40ms
tc qdisc show dev eth4
```

```text
qdisc netem 8034: root refcnt 11 limit 1000 delay 40ms seed 3079199368330489875
```

| Part | Meaning |
|---|---|
| `qdisc replace dev eth4 root` | put this queueing discipline at the root of eth4's sending side, in place of whatever is there |
| `netem delay 40ms` | hold each packet 40 ms before it is sent |

**Task 3.** On `cli1`, the same 30 orders; on `obs`, the same table:

```bash on:cli1
orders 30
```

```bash on:obs
trace-table --last 30 --rows 3
```

```text
200 answers: 30
ms: min 89.3  median 103.8  p95 140.1  max 145.7
```

```text
trace          front      call      back   network  status
ab89733d        95.8      95.7       6.2      89.4  ok
0a55aef1        90.3      90.2       4.9      85.3  ok
712d6661       109.6     109.4       4.6     104.9  ok
median         100.2     100.1       5.9      90.8  of the last 30 traces, 0 with an error
```

Read it against Part 1. front's call to back went from a median of 8.8 ms to 100.1 ms. back's own time stayed where it was, 5.8 then 5.9 ms. All of the growth is in the network column: 2.3 to 90.8 ms, about 88 ms more: two crossings of the delayed link, 80 ms, as the handshake predicted, plus about 8 ms more, which this capture doesn't break down.

```show
title: "Two runs, column by column"
text: "Part 1's medians against Part 2's, from trace-table: where the extra time shows."
simplifies: "Medians of 30 orders each, from this lab's capture; yours differ a little."
scene: {type: table, from: "trace-shop capture, Dec 25 (dispatch 20261224-181641-build-obs-tracing)"}
tables:
  "median ms":
    columns: [span, baseline, "40 ms on eth4"]
    rows:
      - ["front (server)", "9.0", "100.2"]
      - ["call (client)", "8.8", "100.1"]
      - ["back (server)", "5.8", "5.9"]
      - ["network", "2.3", "90.8"]
simulate:
  - caption: "front's answer grew by about 91 ms, and so did its call to back: the call is nearly all of front's time."
    mark: {"median ms": {"front (server)": {"40 ms on eth4": warn}, "call (client)": {"40 ms on eth4": warn}}}
  - caption: "back's own span didn't move. Whatever slowed the orders, it isn't back's code."
    mark: {"median ms": {"back (server)": {"40 ms on eth4": ok}}}
  - caption: "So the time is between front and back: 2.3 → 90.8 ms. Two crossings toward back, the SYN and the request, at 40 ms each."
    mark: {"median ms": {"network": {"40 ms on eth4": bad}}}
```

```quiz
question: "With 40 ms of delay on r1's eth4 toward r2, front's call to back grew by about 90 ms, not 40. Why?"
choices:
  - text: "Each call opens a new TCP connection, so two packets cross toward back before back's code runs: the SYN, then the request"
    correct: true
    why: "netem delays only what r1 sends on eth4. The handshake's SYN and the request both go that way; the SYN-ACK and the answer come back undelayed."
  - text: "netem delays each packet twice, once on the way in and once on the way out"
    why: "netem on a root qdisc acts on the interface's sending side only; packets arriving on eth4 aren't touched."
  - text: "back's server span absorbs half of the delay"
    why: "back's span stayed at about 6 ms. The delay is entirely outside back's code."
```

## Part 3 — Which link?

The trace has narrowed it to "between front and back", but it can't see further: the routers make no spans. Now use the network's own tools, along the path. From front, the path to back is r1, then r2, then back.

**Task 4.** On `front`, ping each hop's near address in turn; then, on `r1`, look at the queueing discipline and take the delay off:

```bash on:front
ping -c 3 -q 192.168.2.1     # r1, front's gateway
ping -c 3 -q 10.0.12.1       # r2, across r1's eth4
ping -c 3 -q 192.168.3.10    # back
```

```text
PING 192.168.2.1 (192.168.2.1) 56(84) bytes of data.

--- 192.168.2.1 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2052ms
rtt min/avg/max/mdev = 0.045/0.070/0.100/0.022 ms
PING 10.0.12.1 (10.0.12.1) 56(84) bytes of data.

--- 10.0.12.1 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2002ms
rtt min/avg/max/mdev = 40.142/41.084/42.936/1.309 ms
PING 192.168.3.10 (192.168.3.10) 56(84) bytes of data.

--- 192.168.3.10 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2025ms
rtt min/avg/max/mdev = 46.107/47.123/47.715/0.721 ms
```

```bash on:r1
tc -s qdisc show dev eth4
tc qdisc del dev eth4 root
```

```text
qdisc netem 8034: root refcnt 11 limit 1000 delay 40ms seed 3079199368330489875
 Sent 20389 bytes 178 pkt (dropped 0, overlimits 0 requeues 0) 
 backlog 0b 0p requeues 0
```

The round trip to r1 is well under a millisecond; to r2 it jumps to 41 ms, and back, one hop further, adds only a few milliseconds more (47 ms in the capture), not another 40. The step is between r1 and r2: r1's eth4. `tc -s` shows the culprit and what it has handled since it was added: 178 packets, none dropped. On a real network the same step in a ping or `mtr` points at a congested or long link, and the interface counters on its two routers (queue drops, errors) say which.

```show
title: "Ping, hop by hop"
text: "Task 4's three pings: the round trip to each hop on the path from front to back."
simplifies: "Averages of 3 pings each, from this lab's capture."
scene: {type: table, from: "trace-shop capture, Dec 25 (dispatch 20261224-181641-build-obs-tracing)"}
tables:
  "front to":
    columns: [hop, address, "avg ms"]
    rows:
      - ["r1", "192.168.2.1", "0.070"]
      - ["r2", "10.0.12.1", "41.1"]
      - ["back", "192.168.3.10", "47.1"]
simulate:
  - caption: "r1 answers in less than a tenth of a millisecond: front's own link is fine."
    mark: {"front to": {"r1": ok}}
  - caption: "r2 takes 40 ms: the echo request left r1 on eth4, where netem held it. The step is between these two hops."
    mark: {"front to": {"r2": bad}}
  - caption: "back adds a few milliseconds, not another 40: r2's link to back is fine. The slow hop is r1's eth4."
    mark: {"front to": {"back": info}}
```

```quiz
question: "Suppose the 40 ms had been put on r2's eth2, toward back, instead of on r1's eth4. What would front's three pings have shown?"
choices:
  - text: "r1 and r2 without the 40 ms step; back with it"
    correct: true
    why: "netem holds what r2 sends on eth2. Only the echo requests to back leave that way; those to r1 and r2 never reach it."
  - text: "All three about 40 ms slower"
    why: "netem delays only packets the interface sends. The pings to r1 and r2 never use r2's eth2."
  - text: "No change: netem delays only TCP, not ping"
    why: "netem delays every packet the interface sends; the 41 ms round trip to r2 in Task 4 was a ping."
```

## Part 4 — Slow code instead

Now the opposite fault: the network is fine and back itself is slow. back's lookup takes `SHOP_WORK_MS` milliseconds, 5 so far.

**Task 5.** On `back`, make the lookup take 80 ms and restart; then send the same 30 orders from `cli1` and read the table on `obs`:

```bash on:back
sed -i 's/^SHOP_WORK_MS=.*/SHOP_WORK_MS=80/' /etc/shop.env
shop restart
```

```bash on:cli1
orders 30
```

```bash on:obs
trace-table --last 30 --rows 3
```

```text
200 answers: 30
ms: min 81.8  median 109.3  p95 140.0  max 173.0
```

```text
trace          front      call      back   network  status
e1558ccf       130.3     130.1     106.1      24.0  ok
fedeb4d8        94.6      94.5      83.2      11.3  ok
cde5a19f       111.0     110.9      94.6      16.3  ok
median          99.3      97.6      87.0      11.3  of the last 30 traces, 0 with an error
```

For the customer it's the same complaint: a median order of 109 ms against Part 2's 104. The trace tells another story: back's own span is now 87 ms, and the network column is down to 11.3 ms: some milliseconds above the baseline's 2.3, but nowhere near Part 2's 90.8. Same symptom, opposite cause, and the client-against-server comparison shows which.

```show
title: "Same symptom, two causes"
text: "Part 2 (network delay) against Part 4 (slow code): what the customer saw, and what the trace saw."
simplifies: "Medians of 30 orders each, from this lab's capture."
scene: {type: table, from: "trace-shop capture, Dec 25 (dispatch 20261224-181641-build-obs-tracing)"}
tables:
  "median ms":
    columns: [measure, "40 ms on eth4", "back 80 ms"]
    rows:
      - ["cli1's order", "103.8", "109.3"]
      - ["front's call", "100.1", "97.6"]
      - ["back's span", "5.9", "87.0"]
      - ["network", "90.8", "11.3"]
simulate:
  - caption: "From outside, the two runs look alike: 104 and 109 ms an order, and front's call to back about 100 ms in both."
    mark: {"median ms": {"cli1's order": warn, "front's call": warn}}
  - caption: "With the delay on the link, back's own span stayed at 6 ms: the time was between the services."
    mark: {"median ms": {"back's span": {"40 ms on eth4": ok}, "network": {"40 ms on eth4": bad}}}
  - caption: "With slow code, back's span carries the time and the network column is close to its baseline."
    mark: {"median ms": {"back's span": {"back 80 ms": bad}, "network": {"back 80 ms": ok}}}
```

**Task 6.** On `back`, put the lookup back to 5 ms:

```bash on:back
sed -i 's/^SHOP_WORK_MS=.*/SHOP_WORK_MS=5/' /etc/shop.env
shop restart
```

```show
title: The call to back, through the delayed link
text: "Add the delay again on r1 (Task 2) and send orders: each call's SYN and request leave r1 on eth4 40 ms late. Take it off again afterwards."
live:
  link: r1:eth4
  filter: tcp port 8081
  label: GET /stock
  color: "#e8590c"
```

```quiz
question: "Part 2 and Part 4 both gave a median order of about 105 ms. Which reading of the trace tells you Part 4's time was in back's code?"
choices:
  - text: "back's server span grew with front's call, 5.9 to 87.0 ms, while the network column stayed near its baseline"
    correct: true
    why: "Time in back's code is inside both the client and the server span, so the two grow together. Network time is only in the client span."
  - text: "front's call to back grew to about 100 ms"
    why: "It did in both runs: the call contains back's code and the network, so on its own it can't tell them apart."
  - text: "cli1's order time went up from 104 to 109 ms"
    why: "cli1 sees only the total. The few milliseconds between the runs say nothing about where the time went."
```

## Summary

- Client span minus server span is the time between two services. Each duration is measured on one clock, so the two machines' clocks don't have to agree.
- You measured a baseline first, then compared medians. A comparison needs a "before".
- With 40 ms of delay on one link, front's call to back grew by about 90 ms while back's own span stayed at about 6 ms: the time was on the path, not in the code.
- A new TCP connection crosses the delayed link twice before back's code runs, once for the SYN and once for the request, so each call paid the delay twice.
- The trace stopped at "between front and back". Ping to each hop in turn found the step between r1 and r2.
- With slow code instead, the customer saw almost the same order time, but back's own span carried it and the network column stayed low.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Client span | The call as the caller timed it, from before it connects until it has read the answer | Concepts for this lab |
| Server span | The same call as the service called timed it, from getting the request to writing the answer | Concepts for this lab |
| Network column | Client span minus server span: everything outside back's code | Concepts for this lab |
| Clock skew | Two machines' clocks disagreeing; it moves where a span sits, not how long it lasts | Concepts for this lab |
| netem | Linux's network emulator, which can delay, lose, duplicate or reorder the packets an interface sends | Concepts for this lab |
| Queueing discipline (qdisc) | The queue the kernel puts an interface's outgoing packets through; netem is one | Concepts for this lab |
| Baseline | A measurement taken before a change, to compare with | Part 1 — A baseline |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check trace-shop-slow-hop
```

## Security lens

- **What the comparison shows:** where time goes between services, without access to the network in between. A team that owns only the two services can still show the network team where to look.
- **What it can hide:** a service that isn't instrumented shows only as a longer client span in its caller. A trace can't tell a slow link from a slow proxy, load balancer or firewall on the path; all of them are "network" in this column.
- **What an attacker could do:** delay is also what a device in the middle of a connection adds when it inspects or tampers with traffic. A sudden step in the network column on one path, with nothing changed, is worth a look at what sits on that path now.

## Further consideration

1. front.py opens a new connection for every call. If it kept one connection open to back and reused it, how much would 40 ms of delay toward back add to each call, and why?
2. The delay here is in one direction. Where would you put netem to delay only back's answers, and which column would grow then?
3. back's lookup itself calls a database on another host. What would you add to back's code so that a slow database shows up as its own span, and not as back's own time?

## Reference

- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html): delay, on the sending side (Part 2).
- [tc(8)](https://man7.org/linux/man-pages/man8/tc.8.html): what a queueing discipline is (Concepts).
- [OpenTelemetry trace API](https://opentelemetry.io/docs/specs/otel/trace/api/): SpanKind, client and server spans (Concepts).
- Benjamin H. Sigelman et al., [Dapper, a Large-Scale Distributed Systems Tracing Infrastructure](https://static.googleusercontent.com/media/research.google.com/en//archive/papers/dapper-2010-1.pdf), Google Technical Report dapper-2010-1, April 2010: clock skew between client and server timestamps, §2.1 (Concepts).
- [RFC 9293](https://www.rfc-editor.org/rfc/rfc9293.html): TCP, the three-way handshake (Concepts).
- [urllib.request](https://docs.python.org/3/library/urllib.request.html): one connection per request, `Connection: close` (Concepts).
- [ping(8)](https://man7.org/linux/man-pages/man8/ping.8.html): `-c` and `-q` (Part 3).
