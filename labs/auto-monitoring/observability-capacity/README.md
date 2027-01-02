# Capacity planning from interface counters

## Introduction

**What capacity planning is.** A link fills up slowly, over months, as more customers and services use it, and then quickly: once a link runs near its limit, queues grow, latency climbs and packets drop for everyone on it. Capacity planning is the work of seeing that coming from the counters you already collect, early enough to order a bigger circuit, which can take weeks. It asks three questions, and this lab answers each one with a query: how busy is the link (a rate), how busy is it in the way that matters (a percentile), and when will it be full (a trend).

**Where it came from.** Watching a link's counters to see how full it is predates Prometheus by
decades. The best-known ancestor of such graphs is the Multi Router Traffic Grapher. Tobias Oetiker wrote it as a quick hack in 1994, when the site he worked at had one 64 kbit/s line to the outside world and everybody wanted to know how it was doing; MRTG-1.0 came out in spring 1995 ([Multi Router Traffic Grapher documentation](https://oss.oetiker.ch/mrtg/doc/mrtg.en.html)).
The `auto-observability-primer` lesson tells how Prometheus itself came about; this lab points it at the
same question: how full is the link?

**Where this lab fits.** This lab follows the Observability with Prometheus and Grafana series and
`auto-observability-scale`. It reuses the rates and recording rules of `auto-observability-promql` and
the alerting of `auto-observability-alerts`, this time to plan one circuit's capacity. After it,
`auto-observability-troubleshooting` has three tickets to solve.

## Before you start

- `auto-observability-promql`: counters, `rate()` and range vectors, which this lab leans on, and recording rules, which it recaps.
- `auto-observability-alerts`: alerting rules, `for:` and Alertmanager, which Part 5 uses.
- Bits against bytes, and what an interface's speed is. Percentiles, headroom and straight-line prediction are explained here from the start.

## Scenario

The team's Prometheus on `monitor` scrapes the interface counters of three FRRouting (FRR) routers every 5 seconds, as the series `auto-observability` left it. Finance has a question the dashboards don't answer: the `r1–r3` circuit is bought from a carrier at a committed 20 Mbit/s and billed at the 95th percentile, so how full is it, how much is left, and when will it need an upgrade? In this lab you put a stepped load on that circuit with `iperf3`, measure it the way the carrier does, and finish with an alert that warns before the circuit is full rather than after.

| Node | Role | Loopback | Interfaces |
|---|---|---|---|
| `monitor` | Prometheus `:9090`, Alertmanager `:9093`, `pager` `:9099` (all on `127.0.0.1`); the load test's client | — | `eth1` `192.168.1.10/24` → `r1` |
| `r1` | FRR; `node_exporter` `:9100`; the `r1–r3` circuit leaves on `eth2`, held to 20 Mbit/s | `10.255.0.1/32` | `eth1` → `r2`; `eth2` → `r3`; `eth3` → `monitor` |
| `r2` | FRR; `node_exporter` `:9100` | `10.255.0.2/32` | `eth1` → `r1`; `eth2` → `r3` |
| `r3` | FRR; `node_exporter` `:9100`; `iperf3` server on its loopback | `10.255.0.3/32` | `eth1` → `r1`; `eth2` → `r2` |

The load runs from `monitor` to `r3`'s loopback, so it crosses `monitor–r1`, then `r1–r3`. The number this lab plans for is `r1`'s sending counter on `eth2`.

## Concepts for this lab

### From a counter to a rate

`node_exporter` on each router publishes `node_network_transmit_bytes_total`: every byte the interface has ever sent, since the router started. A counter only goes up (or back to 0 when the router restarts), so its value on its own says little. Two readings and the time between them make a rate:

$$\text{rate} = \frac{\text{bytes}_2 - \text{bytes}_1}{t_2 - t_1} \times 8 \ \text{bits per byte}$$

In the Prometheus Query Language (PromQL), `rate(x[30s])` does this over every sample in the last 30 seconds, and copes with a counter that resets. The range in brackets is the **window**, and it decides what you can see:

- A short window follows the traffic closely, but is noisy.
- A long window is smooth, but a burst shorter than the window is averaged away. A 10-second burst at 16 Mbit/s inside a 5-minute window shows up as about 0.5 Mbit/s.

The industry convention for planning and billing is the **5-minute rate**: the counter read every 5 minutes, one average per interval. The classic tool for those graphs, the Multi Router Traffic Grapher, has the same default: its reference says it expects to be called every 5 minutes unless told otherwise ([reference, Interval](https://oss.oetiker.ch/mrtg/doc/mrtg-reference.en.html)).

This lab works in minutes rather than months, so it scales everything down and says so each time: a **30-second** window stands in for the 5-minute one.

### Percentiles, and why carriers bill on the 95th

Take every 5-minute rate of a month, about 8,640 of them, and sort them. The **average** is their sum divided by their number. The **maximum** is the last one. The **95th percentile** (p95) is the value 95% of them are at or below: throw away the top 5%, and the highest that is left is the p95.

**Burstable billing** charges on that number. Why use the 95th percentile instead of a flat maximum or a monthly average? Wikipedia's summary is that the bytes themselves cost nothing, while the link and the equipment on either end cost money to build and support, and the 95th percentile reflects the capacity a link needs better than the mean or the maximum does. Billing on the maximum would let one brief peak set the whole month's bill; Wikipedia calls ignoring the top 5% a reasonable compromise.

Most Internet service providers (ISPs) sample every 5 minutes, discard the top 5% of the month's samples, and bill the next highest for the whole month ([Wikipedia: Burstable billing](https://en.wikipedia.org/wiki/Burstable_billing)). 5% of a 30-day month is 36 hours, so a customer may burst above the committed information rate (the rate the contract names, 20 Mbit/s in this lab) for up to 36 hours a month without incurring overage charges.

Each of the three summary statistics answers a different operational question, and quoting the wrong one misleads finance or hides congestion:

| Number | Answers | Weakness |
|---|---|---|
| average | how many bytes the month carried | hides the busy hours entirely |
| maximum | the single worst moment | one burst sets it; it says nothing about how often |
| 95th percentile | how busy the link is most of the time it is busy | blind to bursts shorter than 5% of the period |

That is why capacity planning uses the p95 too: a link whose p95 is near its capacity is full for many hours a month, not for one spike.

### Headroom, and which capacity

**Headroom** is the share of the link that is still free at the p95: $1 - \text{p95} / \text{capacity}$. A team picks a threshold, for example "order the upgrade when headroom falls below 30%", because ordering takes time and traffic keeps growing while it does.

The hard part is the denominator. An interface reports its **port speed**: the Simple Network Management Protocol (SNMP) object `ifHighSpeed`, in millions of bits per second (Request for Comments (RFC) 2863), or `node_network_speed_bytes` from Linux's `/sys/class/net/<dev>/speed`. Those values describe the interface's own link speed, such as a 1 Gbit/s or 10 Gbit/s port (the RFC calls ifHighSpeed an estimate of the interface's current bandwidth); neither has a field for a carrier's commercial contract.

A carrier often sells a **sub-rate** circuit: 20 Mbit/s on a 1 Gbit/s port, enforced in their network by a policer (which drops traffic above the rate) or a shaper (which holds it back first). Against the port speed, even a full circuit looks 98% empty. The capacity that matters is the contract's, and it lives in your inventory, not on the interface. In this lab it comes from the inventory as a metric of its own.

<details class="deeper"><summary>Going deeper: why there is an ifHighSpeed</summary>

RFC 2863, by Keith McCloghrie (Cisco Systems) and Frank Kastenholz (Argon Networks), June 2000, explains that the older ifSpeed object could not report the speed of a Synchronous Optical Network (SONET) OC-48 interface, at more than 2.4 Gbit/s. Network speeds were increasing, so the memo added ifHighSpeed, counted in millions of bits per second, accurate to plus or minus 500,000 bits per second ([RFC 2863 §3.1.7](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.7)).

</details>

### Trends with `predict_linear`

`predict_linear(v[w], t)` fits a straight line through the samples of `v` in the window `w` (simple linear regression by least squares: the line that lies closest to all the samples) and returns where that line will be `t` seconds from now. It requires at least two floating-point samples in the window, and the Prometheus documentation says to use it only with gauges ([Prometheus: functions](https://prometheus.io/docs/prometheus/latest/querying/functions/)). A recorded rate is a gauge, so it fits: "where will this link's rate be in 4 weeks, if it keeps growing as it did over the last 4 weeks?"

Linear regression has no physical model of network traffic. It does not even know that a bit rate cannot fall below zero, so a falling edge at the end of a window can predict a negative rate, as you will see in Part 5.

Its limits are the limits of a straight line:

- **It extrapolates whatever the window holds.** A burst near the end of the window steepens the line; a quiet weekend flattens it.
- **Traffic is seasonal.** Daily and weekly cycles, school holidays, a product launch. A window shorter than the cycle measures the cycle, not the growth.
- **Growth is rarely linear.** A service that doubles each quarter is underestimated by a line.
- **It knows nothing of plans.** A customer moving 5 Mbit/s onto the link next month isn't in any counter.

So a prediction is a prompt for a person to look, never a decision on its own. The usual alert is "full within N weeks", with a long window, on the p95 or a smoothed rate, and a `for:` long enough that one busy day can't fire it.

### Recording rules

A **recording rule** evaluates a PromQL expression on every rule evaluation and stores the result as a new series. Two reasons to use them here: a percentile over a month of samples is expensive to compute every time a dashboard opens, and `quantile_over_time` needs a stored series to work over, not a fresh calculation. The names follow the convention `level:metric:operations`: `instance_device:node_network_transmit_bits:rate30s` is per instance and device, the metric is bits sent, and the operation was a 30-second rate.

### The lab's scale, said plainly

| In production | In this lab | Why |
|---|---|---|
| 5-minute rate | 30-second rate (`rate30s`) | the lab runs for minutes |
| p95 over a 30-day month | p95 over 15 minutes | 180 rates instead of 8,640 |
| `predict_linear` over 4 weeks, 4 weeks ahead | over 2 minutes, 10 minutes ahead | the load grows for 3 minutes, and the window has to hold that growth and nothing older |
| "full within 4 weeks" | "full within 10 minutes" | same rule, smaller numbers |

The mechanics are exactly the ones you would deploy. Only the windows are smaller.

## Part 1 — From a byte counter to a rate

**Why.** The carrier bills, and you plan, on bits per second, but `node_exporter` hands you a running total of bytes. Everything in this lab is built on turning one into the other, once, in a recording rule, so every later query reads the same numbers.

**How.** First look at the raw material. Two readings of `r1`'s counter on `eth2`, 5 seconds apart, with almost nothing on the link but the routing protocols:

```bash on:monitor
prom 'node_network_transmit_bytes_total{router="r1",device="eth2"}'; sleep 5; prom 'node_network_transmit_bytes_total{router="r1",device="eth2"}'
```

```text
__name__=node_network_transmit_bytes_total device=eth2 instance=10.255.0.1:9100 job=routers router=r1  14785
__name__=node_network_transmit_bytes_total device=eth2 instance=10.255.0.1:9100 job=routers router=r1  15339
```

The counter grew by 554 bytes between two scrapes 5 seconds apart: (15,339 − 14,785) × 8 / 5 ≈ 886 bit/s. That is the routing protocols' hellos and keepalives. `node_exporter`'s replies to the scrapes leave `r1` on `eth3`, toward `monitor`, not on this link. The exact gap between the two scrapes is Prometheus's business; `rate()` uses each sample's real timestamp.

```show
title: Two counter readings make a rate
text: "The recording rule does this sum for every interface, every 5 seconds, over the last 30 seconds of samples."
simplifies: "Two of the six samples in a 30-second window; the rule's per-sample arithmetic and the counter-reset handling are left out."
scene:
  type: terminal
  host: "monitor"
  prompt: "$"
  from: "auto-observability-capacity, capture before Task 1 (Prometheus 2.52.0)"
simulate:
  - caption: "Prometheus holds r1's eth2 sending counter: every byte since the router started, 14,785 at this scrape."
    run:
      cmd: prom 'node_network_transmit_bytes_total{router="r1",device="eth2"}'
      out: "…device=eth2 instance=10.255.0.1:9100 job=routers router=r1  14785"
      hl: {"14785": info}
  - caption: "Five seconds later it says 15,339. A counter only grows, so the difference is what was sent in between."
    run:
      cmd: sleep 5; prom 'node_network_transmit_bytes_total{router="r1",device="eth2"}'
      out: "…device=eth2 instance=10.255.0.1:9100 job=routers router=r1  15339"
      hl: {"15339": info}
  - caption: "554 bytes in 5 seconds, times 8 bits, is about 890 bit/s: OSPF hellos and BGP keepalives on an idle link. rate() does this over every sample in its window."
    run:
      hl: {"15339": ok}
```

**Predict:** the link is idle except for Open Shortest Path First (OSPF) hellos and Border Gateway Protocol (BGP) keepalives. Will the 30-second rate of `r1 eth2` be closer to 1 kbit/s, 1 Mbit/s, or 10 Mbit/s?

**Task 1.** On `monitor`, add a recording rule that keeps every router interface's sending rate in bits per second, over 30 seconds, and reload Prometheus.

```bash on:monitor
cat > /etc/prometheus/rules/capacity.yml <<'YML'
groups:
  - name: capacity
    interval: 5s
    rules:
      - record: instance_device:node_network_transmit_bits:rate30s
        expr: rate(node_network_transmit_bytes_total{device=~"eth.*"}[30s]) * 8
YML
promtool check rules /etc/prometheus/rules/capacity.yml
pkill -HUP -x prometheus
sleep 12
prom 'instance_device:node_network_transmit_bits:rate30s'
```

What each piece does:

| Piece | Meaning |
|---|---|
| `groups:` / `name: capacity` | rules are evaluated in named groups; this lab keeps all of its rules in one |
| `interval: 5s` | evaluate the group every 5 seconds, once per scrape |
| `record:` | the name of the new series, `level:metric:operations` |
| `rate(…[30s])` | per-second increase over the last 30 seconds of samples |
| `{device=~"eth.*"}` | only the lab's links, not the loopback |
| `* 8` | bytes to bits |
| `promtool check rules` | checks the file's syntax and expressions before Prometheus sees it |
| `pkill -HUP -x prometheus` | SIGHUP (hang up): Prometheus re-reads its configuration and rules without restarting |

Trimmed to `r1`'s three interfaces:

```text
__name__=instance_device:node_network_transmit_bits:rate30s device=eth1 instance=10.255.0.1:9100 job=routers router=r1  987.2
__name__=instance_device:node_network_transmit_bits:rate30s device=eth2 instance=10.255.0.1:9100 job=routers router=r1  987.2
__name__=instance_device:node_network_transmit_bits:rate30s device=eth3 instance=10.255.0.1:9100 job=routers router=r1  16255.04
```

### What happened

The rule now writes one series per router interface, seven in all, every 5 seconds. `r1 eth2` sends about 1 kbit/s, which matches the two counter readings: a link carrying only routing protocols. `eth3`, toward `monitor`, sends about 16 kbit/s: that is `node_exporter` answering the scrapes of all three routers, whose replies cross `r1` on their way to `monitor`. Every later query in this lab reads this series instead of the raw counter.

```quiz
question: "The rule uses a 30-second window. A 5-second burst at 18 Mbit/s on an otherwise idle link: what does the rule show at its peak?"
choices:
  - text: "About 3 Mbit/s: the burst's bytes are spread over the 30 seconds"
    correct: true
    why: "rate() is the counter's increase divided by the window; 5 s × 18 Mbit/s over 30 s is 3 Mbit/s."
  - text: "18 Mbit/s, because the rule runs every 5 seconds"
    why: "How often the rule runs doesn't change its window: each result still averages 30 seconds."
  - text: "Nothing: a burst shorter than the window is dropped"
    why: "It isn't dropped, it is diluted. The bytes are all in the counter."
```

```quiz
question: "Why compute the rate once in a recording rule instead of writing rate() in every query?"
choices:
  - text: "Every later query (percentiles, headroom, predictions) reads the same stored series, and quantile_over_time needs a stored series to work over"
    correct: true
    why: "A range function such as quantile_over_time takes a range of stored samples; the rule provides them, and everyone reads identical numbers."
  - text: "rate() only works inside recording rules"
    why: "rate() works in any query; the rule is about storing the result."
  - text: "Recording rules make the counter more accurate"
    why: "They compute from the same samples; they don't add precision."
```

## Part 2 — A stepped load, measured

**Why.** You can't plan from an idle lab. Real links grow: more customers, more backups, a new service. Here you compress months of growth into four minutes, one step at a time, and watch the rule follow.

**How.** `iperf3` sends Transmission Control Protocol (TCP) data from `monitor` to the server on `r3`'s loopback at a target bit rate. The path is `monitor → r1 → r3`, so every byte leaves `r1` on `eth2`, the circuit's sending side.

| Option | Meaning |
|---|---|
| `-c 10.255.0.3` | client mode; connect to the server on `r3`'s loopback (port 5201) |
| `-b 3M` | target bit rate: iperf3 paces its sending to 3 Mbit/s |
| `-t 45` | run for 45 seconds |
| `-f m` | print rates in Mbit/s |
| `grep sender` | keep only the summary line of what was sent |

```show
title: The load on r1–r3
text: "Live: the load test's TCP on r1–r3 (port 5201). Run Short load: monitor to r3 at 4 Mbit/s for 10 s from Tests, or Task 2, and watch the data cross r1 eth2."
live:
  link: r1:eth2
  filter: tcp port 5201
  label: iperf3
  color: "#e8590c"
simulate:
  - path: [monitor, r1, r3]
    label: iperf3 data
    color: "#e8590c"
    every: 1
    count: 4
  - path: [r3, r1, monitor]
    label: ACK
    color: "#c2255c"
    at: 0.5
    every: 1
    count: 4
```

**Predict:** each step lasts 45 seconds and the rule averages 30. How many 5-second samples of the rule will show each step's full rate, and what will the samples between two steps look like?

**Task 2.** On `monitor`, run the stepped load: 3, 6, 9 and 12 Mbit/s for 45 seconds each, then a 10-second burst at 18 Mbit/s. It takes about 3 minutes 20 seconds.

```bash on:monitor
echo "$(date +%T) step 3M"; iperf3 -c 10.255.0.3 -b 3M -t 45 -f m | grep -E "sender|receiver"
echo "$(date +%T) step 6M"; iperf3 -c 10.255.0.3 -b 6M -t 45 -f m | grep -E "sender|receiver"
echo "$(date +%T) step 9M"; iperf3 -c 10.255.0.3 -b 9M -t 45 -f m | grep -E "sender|receiver"
echo "$(date +%T) step 12M"; iperf3 -c 10.255.0.3 -b 12M -t 45 -f m | grep -E "sender|receiver"
echo "$(date +%T) burst 18M"; iperf3 -c 10.255.0.3 -b 18M -t 10 -f m | grep -E "sender|receiver"
sleep 10; date +%T
prom 'instance_device:node_network_transmit_bits:rate30s{router="r1",device="eth2"}'
```

`grep -E "sender|receiver"` keeps iperf3's two summary lines: what `monitor` sent and what `r3` received. The number before them, `Retr`, is TCP retransmissions.

```text
00:54:35 step 3M
[  5]   0.00-45.00  sec  16.1 MBytes  3.01 Mbits/sec    1             sender
[  5]   0.00-45.00  sec  16.1 MBytes  3.01 Mbits/sec                  receiver
00:55:24 step 6M
[  5]   0.00-45.00  sec  32.2 MBytes  6.01 Mbits/sec    1             sender
[  5]   0.00-45.00  sec  32.2 MBytes  6.01 Mbits/sec                  receiver
00:56:13 step 9M
[  5]   0.00-45.00  sec  48.4 MBytes  9.02 Mbits/sec    1             sender
[  5]   0.00-45.02  sec  48.4 MBytes  9.01 Mbits/sec                  receiver
00:57:10 step 12M
[  5]   0.00-45.00  sec  64.4 MBytes  12.0 Mbits/sec    2             sender
[  5]   0.00-45.00  sec  64.4 MBytes  12.0 Mbits/sec                  receiver
00:58:07 burst 18M
[  5]   0.00-10.00  sec  21.5 MBytes  18.0 Mbits/sec   10             sender
[  5]   0.00-10.01  sec  21.5 MBytes  18.0 Mbits/sec                  receiver
00:58:39
__name__=instance_device:node_network_transmit_bits:rate30s device=eth2 instance=10.255.0.1:9100 job=routers router=r1  5336271.625674865
```

Then the rule's values over the run, one every 15 seconds, in Mbit/s, from Prometheus's range Application Programming Interface (API):

```bash on:monitor
e=$(date +%s); curl -s --get --data-urlencode 'query=instance_device:node_network_transmit_bits:rate30s{router="r1",device="eth2"}' \
  --data-urlencode "start=$((e-330))" --data-urlencode "end=$e" --data-urlencode step=15 \
  http://127.0.0.1:9090/api/v1/query_range | jq -r '.data.result[0].values[] | "\(.[0] | strftime("%H:%M:%S"))  \(.[1] | tonumber / 1e4 | round / 100)"'
```

`query_range` evaluates the query at every `step` (15 s) between `start` and `end` (Unix seconds); `jq` prints each time and the value divided by a million, rounded to two places.

```text
00:53:17  0
00:53:32  0
00:53:47  0
00:54:02  0
00:54:17  0
00:54:32  0
00:54:47  0.53
00:55:02  2.41
00:55:17  3.12
00:55:32  2.59
00:55:47  4.56
00:56:02  6.27
00:56:17  6.23
00:56:32  6.86
00:56:47  9.43
00:57:02  9.4
00:57:17  5.06
00:57:32  7.08
00:57:47  12.55
00:58:02  12.55
00:58:17  7.68
00:58:32  7.55
00:58:47  2.01
```

```show
title: The stepped load, as the rule saw it
text: "One row per sender, one column per step. Values are the rule's samples in the output above."
simplifies: "One sample per step, taken where the step had filled the 30-second window; the samples between steps are left out."
scene:
  type: lanes
  from: "auto-observability-capacity, Task 2 output in this README (iperf3 3.17.1, Prometheus 2.52.0)"
  lanes: [{ip: "iperf3 sends"}, {rule: "rule (rate30s)"}]
  slots: [{s3: "3M"}, {s6: "6M"}, {s9: "9M"}, {s12: "12M"}, {b18: "burst 18M"}]
  items:
    - {id: i3, lane: ip, at: s3, text: "3.01 Mbit/s", hidden: true}
    - {id: r3, lane: rule, at: s3, text: "3.12 (00:55:17)", hidden: true}
    - {id: i6, lane: ip, at: s6, text: "6.01 Mbit/s", hidden: true}
    - {id: r6, lane: rule, at: s6, text: "6.27 (00:56:02)", hidden: true}
    - {id: i9, lane: ip, at: s9, text: "9.02 Mbit/s", hidden: true}
    - {id: r9, lane: rule, at: s9, text: "9.43 (00:56:47)", hidden: true}
    - {id: i12, lane: ip, at: s12, text: "12.0 Mbit/s", hidden: true}
    - {id: r12, lane: rule, at: s12, text: "12.55 (00:57:47)", hidden: true}
    - {id: i18, lane: ip, at: b18, text: "18.0 Mbit/s, 10 s", hidden: true}
    - {id: r18, lane: rule, at: b18, text: "7.68 (00:58:17)", hidden: true}
simulate:
  - caption: "First step: iperf3 sends 3.01 Mbit/s for 45 seconds, and once the 30-second window is full of it the rule says 3.12."
    pins: {now: s3}
    add: [i3, r3]
  - caption: "6 Mbit/s: the rule follows, 6.27, half a minute behind the start of the step."
    pins: {now: s6}
    add: [i6, r6]
  - caption: "9 Mbit/s: 9.43. The rule is a little above iperf3's own number because it counts every byte on the wire, headers included."
    pins: {now: s9}
    add: [i9, r9]
  - caption: "12 Mbit/s: 12.55, the highest the rule reached in this run."
    pins: {now: s12}
    add: [i12, r12]
  - caption: "The burst: 18 Mbit/s for only 10 seconds. A 30-second window averages it with 20 quieter seconds, so the rule never shows 18; its highest sample near the burst is 7.68."
    pins: {now: b18}
    add: [i18, r18]
```

### What happened

iperf3 hit each target closely: 3.01, 6.01, 9.02 and 12.0 Mbit/s sent, the same received by `r3`, with one or two retransmissions per step (ten in the burst). The rule followed with a delay: at 00:54:47, 12 seconds into the first step, it said 0.53 Mbit/s, because most of its 30-second window was still idle. Each full step shows a little above iperf3's figure (3.12, 6.27, 9.43, 12.55): iperf3 counts the data it sends, the interface counter counts whole frames, with their TCP, Internet Protocol (IP) and Ethernet headers.

Between steps the rule dips (5.06 at 00:57:17, between 9 and 12 Mbit/s): each step is a new iperf3 run, and the gap while one ends and the next connects is averaged into every window that covers it.

The 18 Mbit/s burst is almost invisible. It lasted 10 seconds, a third of the window, so no sample of the 30-second rate came near 18; at 00:58:39, 20 seconds after it ended, the rule said 5.3 Mbit/s. A 5-minute rate, as billing uses, would flatten it even more: that is the price of a long window, and part of why short bursts are free under burstable billing.

```quiz
question: "Between two steps the rule dipped below both steps' rates. Why?"
choices:
  - text: "iperf3 stopped and started between steps, and the 30-second window averaged that short gap in"
    correct: true
    why: "Each step is a new iperf3 run; for a few seconds little is sent, and every window that covers those seconds is lower."
  - text: "Prometheus missed scrapes during the change"
    why: "Scrapes every 5 s carried on; the counter simply grew more slowly for a moment."
  - text: "The shaper on r1 dropped traffic between steps"
    why: "The steps average well under 20 Mbit/s, and the dip falls where one iperf3 run ends and the next connects: there was just less to send."
```

## Part 3 — Average, maximum and the 95th percentile

**Why.** Finance asks "how busy is the circuit?", and three honest answers disagree by a factor of several. Knowing which one to quote, and why the carrier quotes the 95th percentile, is the core of capacity reporting.

**How.** Three range functions over the same recorded series:

| Query | Returns |
|---|---|
| `avg_over_time(x[15m])` | the mean of every sample in the last 15 minutes |
| `max_over_time(x[15m])` | the highest sample |
| `quantile_over_time(0.95, x[15m])` | the value 95% of the samples are at or below |

With one sample every 5 seconds, 15 minutes is about 180 samples, and the top 5% is 9 of them: 45 seconds. The rule's 30-second window stands in for billing's 5-minute one, and 15 minutes for the month.

```show
title: Sorting the samples, the carrier's way
text: "The 95th percentile throws away the busiest 5% and reports the highest that is left."
simplifies: "Five of the run's quantiles; the 110 individual samples are left out."
scene:
  type: table
  from: "auto-observability-capacity, Task 3 output in this README (Prometheus 2.52.0)"
tables:
  "r1 eth2, last 15 min (Mbit/s)":
    columns: [statistic, value, meaning]
    rows:
      - [average, "3.08", "every sample, idle ones included"]
      - [median (0.5), "0.00", "half the samples were idle"]
      - [p90, "8.82", "busier than this 10% of the time"]
      - [p95, "10.05", "what the carrier would bill"]
      - [maximum, "12.97", "one sample, set by one moment"]
simulate:
  - caption: "The average is 3.08 Mbit/s. It mixes the idle minutes before the load with the load itself, so it describes neither."
    mark: {"r1 eth2, last 15 min (Mbit/s)": {average: warn}}
  - caption: "The median is about 1 kbit/s: more than half of the 110 samples were taken while the link was idle."
    mark: {"r1 eth2, last 15 min (Mbit/s)": {average: muted, median (0.5): info}}
  - caption: "The maximum, 12.97, is one sample. One more burst, or one fewer, and it changes; it says nothing about how often the link is that busy."
    mark: {"r1 eth2, last 15 min (Mbit/s)": {median (0.5): muted, maximum: warn}}
  - caption: "The 95th percentile drops the busiest 5% of samples and reports the highest left: 10.05 Mbit/s. This is the number a burstable bill uses."
    mark: {"r1 eth2, last 15 min (Mbit/s)": {maximum: muted, p95: ok}}
```

**Predict:** the run spent about 45 seconds at 12 Mbit/s and a few seconds at 18. Will the 95th percentile land nearer 18, 12 or 9 Mbit/s?

**Task 3.** On `monitor`, ask for all three, then keep the 95th percentile as a recording rule.

```bash on:monitor
prom 'max_over_time(instance_device:node_network_transmit_bits:rate30s{router="r1",device="eth2"}[15m])'
prom 'avg_over_time(instance_device:node_network_transmit_bits:rate30s{router="r1",device="eth2"}[15m])'
prom 'quantile_over_time(0.95, instance_device:node_network_transmit_bits:rate30s{router="r1",device="eth2"}[15m])'
prom 'count_over_time(instance_device:node_network_transmit_bits:rate30s{router="r1",device="eth2"}[15m])'
for q in 0.5 0.9 0.95 0.99 1; do
  echo "$q $(prom "quantile_over_time($q, instance_device:node_network_transmit_bits:rate30s{router=\"r1\",device=\"eth2\"}[15m])" | awk '{print $NF}')"
done
cat > /etc/prometheus/rules/capacity.yml <<'YML'
groups:
  - name: capacity
    interval: 5s
    rules:
      - record: instance_device:node_network_transmit_bits:rate30s
        expr: rate(node_network_transmit_bytes_total{device=~"eth.*"}[30s]) * 8
      - record: instance_device:node_network_transmit_bits:p95_15m_rate30s
        expr: quantile_over_time(0.95, instance_device:node_network_transmit_bits:rate30s[15m])
YML
promtool check rules /etc/prometheus/rules/capacity.yml
pkill -HUP -x prometheus
sleep 12
prom 'instance_device:node_network_transmit_bits:p95_15m_rate30s{router="r1",device="eth2"}'
```

`count_over_time` counts the samples in the window. The loop asks for five quantiles; `awk '{print $NF}'` keeps the last field of `prom`'s line, the value, and quantile 1 is the maximum. The new rule's name lists its operations newest first: a 15-minute 95th percentile (`p95_15m`) of the 30-second rate.

The four queries and the loop, run 10 seconds after the burst:

```text
device=eth2 instance=10.255.0.1:9100 job=routers router=r1  12974286.422715459
device=eth2 instance=10.255.0.1:9100 job=routers router=r1  3082760.060907279
device=eth2 instance=10.255.0.1:9100 job=routers router=r1  10179688.480556445
device=eth2 instance=10.255.0.1:9100 job=routers router=r1  110
0.5 1135.267053410682
0.9 8818091.84
0.95 10048856.595080638
0.99 12553086.211940704
1 12974286.422715459
```

And the recording rule, once loaded, for all of `r1`'s interfaces:

```text
__name__=instance_device:node_network_transmit_bits:p95_15m_rate30s device=eth1 instance=10.255.0.1:9100 job=routers router=r1  1135.04
__name__=instance_device:node_network_transmit_bits:p95_15m_rate30s device=eth2 instance=10.255.0.1:9100 job=routers router=r1  12546469.120000001
__name__=instance_device:node_network_transmit_bits:p95_15m_rate30s device=eth3 instance=10.255.0.1:9100 job=routers router=r1  247216.96
```

### What happened

Over the same 15 minutes the three answers are 3.08 Mbit/s (average), 12.97 (maximum) and 10.18 (95th percentile; the loop's 10.05 was asked a second later, when the window had moved by a sample). The window held only 110 samples, not 180: Prometheus had been recording the rule for about 9 minutes. The median, about 1 kbit/s, says that most of those minutes were idle.

The average is lowest because it spreads the load over the idle time; a circuit can look "30% used" on average while being saturated every evening. The maximum is set by a single sample near the end of the 12 Mbit/s step. The 95th percentile sits between: it ignores the busiest 5 or 6 samples and reports how high the link was for everything else, which here is inside the 9 to 12 Mbit/s steps.

The rule's value is 12.55 Mbit/s, not 10.18. In this capture the rule was read a few minutes later, after the ramp had run a second time, so its window held two ramps and twice as many busy samples; the more of the window the load fills, the higher its 95th percentile. Yours, read right after one ramp, will be near the ad hoc number. `eth3`, toward `monitor`, has a p95 of 0.25 Mbit/s: the iperf3 acknowledgments and the scrape replies.

```quiz
question: "A customer's circuit carries 2 Mbit/s all month, except a backup at 18 Mbit/s for one hour every night. With 5-minute samples and 95th-percentile billing, roughly what is billed?"
choices:
  - text: "18 Mbit/s: 30 hours of backups are about 4% of the month, but with the busiest 36 hours thrown away only 6 hours of them go, so the 95th sample is a backup sample"
    why: "Check the arithmetic: 30 nights × 1 hour is 30 hours, less than the 36 hours discarded, so every backup sample is thrown away."
  - text: "2 Mbit/s: the 30 hours of backups fit inside the 36 hours (5%) that are discarded"
    correct: true
    why: "30 one-hour backups are 30 hours, under the 5% (36 hours of a 30-day month) the carrier ignores, so the next highest sample is a 2 Mbit/s one."
  - text: "The average, about 2.6 Mbit/s"
    why: "Burstable billing doesn't bill the average; it bills the 95th percentile of the samples."
```

```quiz
question: "Why does capacity planning use the 95th percentile rather than the maximum?"
choices:
  - text: "The maximum is set by one burst and says nothing about how often the link is busy; the p95 says how high it is for all but the busiest 5% of the time"
    correct: true
    why: "Planning cares about sustained load: a link whose p95 nears its capacity is congested for many hours, not one moment."
  - text: "The maximum is unreliable because Prometheus drops the highest samples"
    why: "Prometheus keeps every sample; max_over_time returns the highest of them."
  - text: "The p95 is always closer to the average, so it is safer"
    why: "It can be far from the average, as it is in this run; it measures the busy periods, not the mean."
```

## Part 4 — Headroom against the real capacity

**Why.** "8 Mbit/s at the 95th percentile" means nothing until you know what it is a percentage of. Headroom is the number a manager acts on, and the most common mistake in computing it is dividing by the wrong capacity.

**How.** Look at what the interface itself says, and what the circuit is really allowed:

```bash on:monitor
prom 'node_network_speed_bytes{router="r1",device="eth2"} * 8'
```

```sh on:r1
cat /sys/class/net/eth2/speed
tc -s qdisc show dev eth2
```

```text
device=eth2 instance=10.255.0.1:9100 job=routers router=r1  10000000000
10000
qdisc tbf 8158: root refcnt 13 rate 20Mbit burst 20Kb lat 50ms 
 Sent 11175 bytes 83 pkt (dropped 0, overlimits 0 requeues 0) 
 backlog 0b 0p requeues 0
```

The interface says 10,000 Mbit/s: `node_network_speed_bytes` is Linux's `/sys/class/net/eth2/speed` (in Mbit/s) converted to bytes per second, and the lab multiplies it back to bits. A virtual Ethernet (veth) pair reports 10 Gbit/s whatever it carries. The truth is one line below: a token bucket filter (`tbf`) on `r1` lets `eth2` send at most `rate 20Mbit`, with a `burst` of 20 kilobytes (KB) it may send at once and packets queued at most `lat 50ms` before they are dropped. It stands in for the carrier's policer, and `dropped 0` says nothing has hit it so far. That output was taken before any load.

The contracted 20 Mbit/s is in the team's inventory, so you publish it beside the interface's counters, through `node_exporter`'s **textfile collector**: it reads every `*.prom` file in `/var/lib/node_exporter/textfile` on each scrape and serves its lines as metrics.

```show
title: Two capacities for one circuit
text: "The port reports 10 Gbit/s; the contract, and the shaper on r1, allow 20 Mbit/s. Headroom depends on which you divide by."
simplifies: "The 95th percentile from this lab's run; the shaper's token bucket is left out."
scene:
  type: table
  from: "auto-observability-capacity, Task 4 output in this README (Prometheus 2.52.0)"
tables:
  "r1 eth2: headroom at the p95":
    columns: [capacity from, capacity, p95 share, headroom]
    rows:
      - [port speed (veth), "10,000 Mbit/s", "0.13%", "99.87%"]
      - [contract (inventory), "20 Mbit/s", "62.7%", "37.3%"]
simulate:
  - caption: "Divided by the port speed the veth reports, the 12.55 Mbit/s p95 is 0.13% of capacity: 99.87% headroom, a link nobody would ever upgrade."
    mark: {"r1 eth2: headroom at the p95": {port speed (veth): warn}}
  - caption: "Divided by the 20 Mbit/s the carrier sells, the same p95 is 62.7% of the circuit: 37.3% headroom, and worth watching."
    mark: {"r1 eth2: headroom at the p95": {port speed (veth): muted, contract (inventory): ok}}
```

**Predict:** with the p95 from Task 3, how much headroom will the circuit have against 20 Mbit/s?

**Task 4.** On `r1`, publish the circuit's capacity in the textfile directory. Then on `monitor`, add a headroom rule that divides the 95th percentile by it.

```sh on:r1
cat > /var/lib/node_exporter/textfile/capacity.prom.tmp <<'PROM'
# HELP link_capacity_bits Contracted capacity of the circuit on this interface, in bits per second (from the inventory).
# TYPE link_capacity_bits gauge
link_capacity_bits{device="eth2",circuit="r1-r3"} 20000000
PROM
mv /var/lib/node_exporter/textfile/capacity.prom.tmp /var/lib/node_exporter/textfile/capacity.prom
```

The file is written under a temporary name and renamed, so a scrape never reads half a file. `# HELP` and `# TYPE` are the exposition format's description and type lines; `gauge` means the value can go up and down.

```bash on:monitor
cat > /etc/prometheus/rules/capacity.yml <<'YML'
groups:
  - name: capacity
    interval: 5s
    rules:
      - record: instance_device:node_network_transmit_bits:rate30s
        expr: rate(node_network_transmit_bytes_total{device=~"eth.*"}[30s]) * 8
      - record: instance_device:node_network_transmit_bits:p95_15m_rate30s
        expr: quantile_over_time(0.95, instance_device:node_network_transmit_bits:rate30s[15m])
      - record: instance_device:link_headroom:ratio
        expr: |
          1 - instance_device:node_network_transmit_bits:p95_15m_rate30s
            / on (router, device) link_capacity_bits
YML
promtool check rules /etc/prometheus/rules/capacity.yml
pkill -HUP -x prometheus
sleep 12
prom 'link_capacity_bits'
prom 'instance_device:link_headroom:ratio'
```

`/ on (router, device)` divides series whose `router` and `device` labels match, ignoring the others (`circuit`, `__name__`). Only `r1 eth2` has a capacity, so the rule returns one series: an interface without an inventory entry gets no headroom rather than a wrong one.

```text
__name__=link_capacity_bits circuit=r1-r3 device=eth2 instance=10.255.0.1:9100 job=routers router=r1  20000000
__name__=instance_device:link_headroom:ratio device=eth2 router=r1  0.37267654399999994
```

For comparison, the same p95 divided by the port's speed instead of the contract:

```bash on:monitor
prom '1 - instance_device:node_network_transmit_bits:p95_15m_rate30s{router="r1",device="eth2"} / on (router, device) (node_network_speed_bytes * 8)'
```

```text
device=eth2 router=r1  0.998745353088
```

### What happened

`link_capacity_bits` reached Prometheus on `r1`'s next scrape, with the `circuit` label from the file and `router`, `instance` and `job` added by the scrape. The headroom rule says 0.373: at its 95th percentile of 12.55 Mbit/s, the circuit has 37% of its 20 Mbit/s left. Against the port's 10 Gbit/s the same number would read 0.9987, a link that looks empty. Many real circuits are like this one: a 1 Gbit/s or 10 Gbit/s port, with the carrier holding the service to a fraction of it.

Right after the ramp, `tc -s qdisc show dev eth2` on `r1` said `dropped 10, overlimits 338380`. `overlimits` counts the times the shaper had to hold a packet back because the bucket had too few tokens for it, and `dropped` the packets it discarded because the queue behind the bucket was full (its size comes from `latency 50ms`).

The ramp averaged well under 20 Mbit/s, but the shaper works packet by packet: a burst larger than its 20 KB bucket has to wait, and some of it can be dropped. A p95 under the contract can still hide short moments at the limit, which is one more reason to keep headroom.

```quiz
question: "A 100 Mbit/s circuit is delivered on a 1 Gbit/s port, and its p95 is 85 Mbit/s. What headroom does a rule dividing by node_network_speed_bytes × 8 report?"
choices:
  - text: "About 91.5%: the port is mostly empty, so the rule says all is well while the circuit is 85% full"
    correct: true
    why: "1 − 85/1000 is 0.915. Against the 100 Mbit/s contract the headroom is 15%, which is why the capacity has to come from the inventory."
  - text: "15%, because Linux knows the circuit's rate"
    why: "The interface reports the port's speed; the carrier's limit is outside the router."
  - text: "Nothing: the rule can't divide by a port speed"
    why: "It can, and it gives a believable but wrong number, which is worse."
```

## Part 5 — When is it full? `predict_linear` and the alert

**Why.** Headroom says where you are; what you need is warning: ordering a bigger circuit takes weeks. The alert you want fires while there is still time, "at this rate of growth, the circuit is full within N weeks", not when users already complain.

**How.** `predict_linear(v[2m], 600)` fits a line through the last 2 minutes of `v` and returns its value 600 seconds (10 minutes) ahead. Compare it with the circuit's capacity, and you have "full within 10 minutes", the lab's stand-in for "full within 4 weeks":

```yaml
- record: instance_device:node_network_transmit_bits:predict10m_rate30s
  expr: predict_linear(instance_device:node_network_transmit_bits:rate30s[2m], 600)
- alert: LinkFullSoon
  expr: |
    instance_device:node_network_transmit_bits:predict10m_rate30s
      > on (router, device) link_capacity_bits
  for: 30s
```

In production the same rule reads, for example, `predict_linear(…:rate5m[4w], 4 * 7 * 86400)` over a smoothed or percentile series, with `for:` of hours. Only the numbers change.

**Why 2 minutes.** The line is fitted to everything in the window, and nothing else.

Task 5's ramp lasts 3 minutes, and Task 2's ramp ran only a few minutes before it. A 5-minute window would still hold the end of Task 2's ramp, its 18 Mbit/s burst and the drop to idle after it, when the new ramp begins, so the fitted line slopes down while the load climbs.

A 2-minute window has forgotten Task 2 about two and a half minutes into the new ramp (2 minutes of window, plus the 30 seconds each rate looks back), however soon after Task 2 you start. The output below shows both. The rule is the same in production; there the window is weeks, to hold the growth and leave out a single day.

```show
title: "LinkFullSoon, against the clock"
text: "One row per stage, one column per moment of the second ramp. Values from the Task 5 output below."
simplifies: "Four moments of the run; the evaluations every 5 s between them are left out."
scene:
  type: lanes
  from: "auto-observability-capacity, Task 5 output in this README (Prometheus 2.52.0)"
  lanes: [{rate: "rate30s now"}, {pred: "line +10 min"}, {alert: LinkFullSoon}, {pager: pager}]
  slots: [{t1: "03:48:44"}, {t2: "03:49:59"}, {t3: "03:50:34"}, {t4: "03:52:34"}]
  items:
    - {id: a1, lane: rate, at: t1, text: "0 Mbit/s", hidden: true}
    - {id: b1, lane: pred, at: t1, text: "-71.46", hidden: true}
    - {id: a2, lane: rate, at: t2, text: "4.77 Mbit/s", hidden: true}
    - {id: b2, lane: pred, at: t2, text: "20.14", hidden: true}
    - {id: c2, lane: alert, at: t2, text: "pending 03:49:58", hidden: true}
    - {id: c3, lane: alert, at: t3, text: "firing 03:50:28", hidden: true}
    - {id: d3, lane: pager, at: t3, text: "firing 03:50:34", hidden: true}
    - {id: a4, lane: rate, at: t4, text: "falling to 0", hidden: true}
    - {id: d4, lane: pager, at: t4, text: "resolved 03:52:34", hidden: true}
simulate:
  - caption: "The ramp is about to start. The last 2 minutes still hold the end of the earlier load falling to idle, so the line points down: -71.46 Mbit/s in 10 minutes."
    pins: {now: t1}
    add: [a1, b1]
  - caption: "A minute in, the window holds mostly the new ramp. The rate is 4.77 Mbit/s, under a quarter of the circuit, but the line crosses 20 and LinkFullSoon goes pending."
    pins: {now: t2}
    add: [a2, b2, c2]
  - caption: "30 seconds later the condition still holds, so the alert fires, and the pager has it at 03:50:34, during the 9 Mbit/s step."
    pins: {now: t3}
    add: [c3, d3]
  - caption: "The ramp ends, the line tips down, the alert clears and the pager gets resolved at 03:52:34."
    pins: {now: t4}
    add: [a4, d4]
```

**Predict:** the ramp climbs by 3 Mbit/s every 45 seconds, and Task 2's ramp ended a few minutes ago. Where does the line point the moment you start, while the window still holds Task 2's end? Once the window holds only the new ramp, will the line cross 20 Mbit/s before the ramp reaches 12?

**Task 5.** On `monitor`, add the prediction and the alert, then run the ramp again and watch.

```bash on:monitor
cat > /etc/prometheus/rules/capacity.yml <<'YML'
groups:
  - name: capacity
    interval: 5s
    rules:
      - record: instance_device:node_network_transmit_bits:rate30s
        expr: rate(node_network_transmit_bytes_total{device=~"eth.*"}[30s]) * 8
      - record: instance_device:node_network_transmit_bits:p95_15m_rate30s
        expr: quantile_over_time(0.95, instance_device:node_network_transmit_bits:rate30s[15m])
      - record: instance_device:link_headroom:ratio
        expr: |
          1 - instance_device:node_network_transmit_bits:p95_15m_rate30s
            / on (router, device) link_capacity_bits
      - record: instance_device:node_network_transmit_bits:predict10m_rate30s
        expr: predict_linear(instance_device:node_network_transmit_bits:rate30s[2m], 600)
      - alert: LinkFullSoon
        expr: |
          instance_device:node_network_transmit_bits:predict10m_rate30s
            > on (router, device) link_capacity_bits
        for: 30s
        labels: {severity: warning}
        annotations:
          summary: "{{ $labels.router }} {{ $labels.device }} is on course to fill its circuit within 10 minutes"
YML
promtool check rules /etc/prometheus/rules/capacity.yml
pkill -HUP -x prometheus
sleep 10
p() { prom 'instance_device:node_network_transmit_bits:predict10m_rate30s{router="r1",device="eth2"}' | awk '{print $NF}'; }
a() { curl -s http://127.0.0.1:9090/api/v1/alerts | jq -c '.data.alerts[] | {alertname: .labels.alertname, state, activeAt}'; }
echo "$(date +%T) step 3M $(p)"; a; iperf3 -c 10.255.0.3 -b 3M -t 45 -f m | grep sender
echo "$(date +%T) step 6M $(p)"; a; iperf3 -c 10.255.0.3 -b 6M -t 45 -f m | grep sender
echo "$(date +%T) step 9M $(p)"; a; iperf3 -c 10.255.0.3 -b 9M -t 45 -f m | grep sender
echo "$(date +%T) step 12M $(p)"; a; iperf3 -c 10.255.0.3 -b 12M -t 45 -f m | grep sender
date +%T; prom 'instance_device:node_network_transmit_bits:predict10m_rate30s{router="r1",device="eth2"}'; a
sleep 40
cat /var/log/pager.jsonl
```

`p` and `a` are two small shell functions, so each step's line stays short. Before each step the line prints the time, the prediction (`p`), and any active alert (`a`) with its `state` (`pending` while `for:` runs, then `firing`) and `activeAt`, when its condition first held. You can start it straight after Task 4.

In this capture Task 2's steps ran again just before Task 5, and the ramp started 71 seconds after their 18 Mbit/s burst ended at 03:47:37.

```text
03:48:48 step 3M -71461531.13620177
[  5]   0.00-45.00  sec  16.1 MBytes  3.01 Mbits/sec   15             sender
03:49:37 step 6M -30443695.40788529
[  5]   0.00-45.00  sec  32.2 MBytes  6.01 Mbits/sec    0             sender
03:50:28 step 9M 42103095.43948996
{"alertname":"LinkFullSoon","state":"pending","activeAt":"2026-12-26T03:49:58.987146107Z"}
[  5]   0.00-45.00  sec  48.4 MBytes  9.02 Mbits/sec    7             sender
03:51:20 step 12M 44324218.59852423
{"alertname":"LinkFullSoon","state":"firing","activeAt":"2026-12-26T03:49:58.987146107Z"}
[  5]   0.00-45.00  sec  64.4 MBytes  12.0 Mbits/sec   24             sender
03:52:09
__name__=instance_device:node_network_transmit_bits:predict10m_rate30s device=eth2 instance=10.255.0.1:9100 job=routers router=r1  45221396.42248165
{"alertname":"LinkFullSoon","state":"firing","activeAt":"2026-12-26T03:49:58.987146107Z"}
{"received": "03:50:34", "status": "firing", "alertname": "LinkFullSoon", "labels": {"alertname": "LinkFullSoon", "device": "eth2", "router": "r1", "severity": "warning"}, "summary": "r1 eth2 is on course to fill its circuit within 10 minutes"}
{"received": "03:52:34", "status": "resolved", "alertname": "LinkFullSoon", "labels": {"alertname": "LinkFullSoon", "device": "eth2", "router": "r1", "severity": "warning"}, "summary": "r1 eth2 is on course to fill its circuit within 10 minutes"}
```

The pager lines come from the `cat` at the end, 40 seconds after the last step: the alert had already fired and resolved.

The rate, the rule's prediction and, for comparison, the same prediction over a 5-minute window, in Mbit/s, with the `query_range` command from Part 2, run three times with the same `end`: once with the `rate30s` series, once with `predict10m_rate30s`, and once with the ad hoc query `predict_linear(instance_device:node_network_transmit_bits:rate30s{router="r1",device="eth2"}[5m], 600)`, which computes from the same stored rates what a 5-minute rule would have recorded:

| time | `rate30s` | `predict10m_rate30s` (2 min) | same over 5 min |
|---|---|---|---|
| 03:48:44 | 0 | −71.46 | 14.85 |
| 03:48:59 | 0.79 | −83.31 | 7.12 |
| 03:49:14 | 2.68 | −69.24 | 0.76 |
| 03:49:29 | 3.12 | −39.13 | −3.87 |
| 03:49:44 | 2.9 | −11.5 | −7.64 |
| 03:49:59 | 4.77 | 20.14 | −10.53 |
| 03:50:14 | 6.27 | 38.31 | −11.52 |
| 03:50:29 | 5.79 | 42.43 | −11.17 |
| 03:50:44 | 6.33 | 39.69 | −10.76 |
| 03:50:59 | 9.44 | 40.59 | −8.63 |
| 03:51:14 | 9.43 | 43.86 | −4.12 |
| 03:51:29 | 7.06 | 40.07 | −0.13 |
| 03:51:44 | 9.48 | 35.69 | 3.88 |
| 03:51:59 | 12.55 | 41.23 | 11.57 |
| 03:52:14 | 10.63 | 45.18 | 20.97 |
| 03:52:29 | 3.12 | 24.48 | 25.01 |
| 03:52:44 | 0 | −17.09 | 24.16 |
| 03:52:59 | 0 | −48.02 | 21.64 |

Two minutes later, with the link idle again:

```text
03:54:28
__name__=instance_device:node_network_transmit_bits:predict10m_rate30s device=eth2 instance=10.255.0.1:9100 job=routers router=r1  -10552279.721368082
{"received": "03:50:34", "status": "firing", "alertname": "LinkFullSoon", "labels": {"alertname": "LinkFullSoon", "device": "eth2", "router": "r1", "severity": "warning"}, "summary": "r1 eth2 is on course to fill its circuit within 10 minutes"}
{"received": "03:52:34", "status": "resolved", "alertname": "LinkFullSoon", "labels": {"alertname": "LinkFullSoon", "device": "eth2", "router": "r1", "severity": "warning"}, "summary": "r1 eth2 is on course to fill its circuit within 10 minutes"}
```

That last block is `date +%T`, the prediction and `cat /var/log/pager.jsonl` again.

### What happened

The alert fired before the link was anywhere near full, which is the point. At 03:49:59 the rate was 4.77 Mbit/s, under a quarter of the circuit, but it had risen about 3 Mbit/s every 45 seconds, and the line through the last 2 minutes, extended 10 minutes, crossed 20 Mbit/s (−11.5 at 03:49:44, 20.14 at 03:49:59). LinkFullSoon went `pending` at 03:49:58, stayed true for its `for: 30s`, fired at 03:50:28, and Alertmanager delivered it at 03:50:34, at the start of the 9 Mbit/s step.

The first minute shows what the window is. When the ramp began, the last 2 minutes held the end of the earlier load: its 12 Mbit/s step, its 18 Mbit/s burst and the fall to idle. The line through them pointed steeply down, −71.46 Mbit/s in 10 minutes, while the rate was already climbing. Only when the window held the new ramp alone did the line turn up.

The 5-minute column is the same thing, longer. Its window held the earlier load for the whole ramp, so the line through it pointed down (−11.52 at 03:50:14) while the rate doubled, and it reached 20 only at 03:52:14, after the last step had ended. A 5-minute rule would have warned late, after the load it warned about was over, or not at all.

When its window holds only idle time and the ramp, the same 5-minute line does cross 20 during the 9 Mbit/s step: 21.61 at 03:46:14, during the run of Task 2's steps just before Task 5 in this capture (not in the table). The rule itself is fine; the window has to hold the trend and nothing older.

The limits show in the same run. The prediction peaked at 45.18 at 03:52:14, after the load had peaked: a fitted line lags the data. When the ramp ended it fell just as fast, to −48.02 Mbit/s at 03:52:59 and −10.55 at 03:54:28, a rate that can't exist; the alert resolved at 03:52:34. A shorter window reacts sooner and swings harder; a longer one is calmer and slower, and remembers more of what came before.

`predict_linear` knows nothing about the traffic, only the slope of the samples in its window: a test ending, a backup starting or a holiday all look like a trend if the window is short enough. In production the window has to span the traffic's cycles (weeks, for a "full within 4 weeks" alert), the series should be one that already ignores bursts (a daily p95, for example), and `for:` should be hours, so one strange day can't fire it.

```quiz
question: "After the ramp stopped, the prediction fell below zero. What does that tell you about predict_linear?"
choices:
  - text: "It extends whatever slope the window holds; a falling edge predicts a falling, even negative, rate"
    correct: true
    why: "A line has no idea a rate can't be negative or that the drop was the end of a test; it only fits the samples."
  - text: "The counter reset"
    why: "The counter only grew; the recorded rate fell to idle and the fitted line pointed down."
  - text: "predict_linear needs a counter, not a rate"
    why: "The documentation says the opposite: use it with gauges, which a recorded rate is."
```

```quiz
question: "In production, why use a long window (weeks) and a long for: on a 'full within 4 weeks' alert?"
choices:
  - text: "So daily and weekly cycles, and one busy day, don't tilt the line enough to fire"
    correct: true
    why: "A window shorter than the traffic's cycles measures the cycle; a long for: makes one burst of growth wait to be confirmed."
  - text: "Because predict_linear can't take windows shorter than a week"
    why: "It takes any range; this lab uses 2 minutes."
  - text: "So the alert never fires"
    why: "It should fire, early, on real growth; the long windows make it fire on growth rather than noise."
```

## Implementation notes

- **The 20 Mbit/s circuit is a shaper on `r1`.** `r1` holds `eth2` to 20 Mbit/s with a token bucket filter (`tc qdisc … tbf rate 20mbit`), standing in for the carrier's policer. Linux still reports the virtual Ethernet (veth) pair's speed as 10,000 Mbit/s, which is exactly the trap Part 4 is about. The load in this lab averages well under 20 Mbit/s, so the shaper drops only a few packets (10 after the ramp in Part 4); it is there so the capacity in the inventory is true.
- **iperf3 paces, it doesn't flood.** `-b` sets a target rate and iperf3 spaces its sends to meet it. Each step is a new test, and the gap between two tests shows as a dip in the 30-second rate.
- **`predict_linear` on a rate.** The documentation says `predict_linear` should only be used with gauges. The recorded rate is a gauge (it goes up and down), so it qualifies; a raw counter does not, because its slope is the rate, not the growth of the rate.
- **Which percentile method.** The carrier's method drops the top 5% of samples and bills the next highest one, an actual sample. `quantile_over_time` is documented only as the φ-quantile of the samples, and a value between two samples is possible. Over thousands of samples the two agree closely; for a billing dispute, compute it the carrier's way from the raw samples.
- **Lab-scaled windows** throughout, as the Concepts table says: 30-second rates for 5-minute ones, 15 minutes for a month, 10 minutes ahead for 4 weeks.

## Summary

- A byte counter becomes a rate from two readings and the time between them. The window decides what you see: a burst shorter than the window is averaged away.
- The industry convention for planning and billing is the 5-minute rate. This lab scales every window down and says so each time.
- The average hides the busy hours, the maximum is set by a single burst, and the 95th percentile says how high the link was for all but the busiest 5% of the time.
- Under burstable billing the top 5% of a month's samples, about 36 hours, are discarded and the next highest is billed.
- Headroom is the free share of the link at the 95th percentile. Divide by the contract's capacity, which lives in the inventory, not by the port speed the interface reports.
- You published the contracted 20 Mbit/s as a metric and got 37% headroom. Against the port's speed the same circuit looked 99.87% empty.
- A straight-line prediction extends whatever slope its window holds, so the window has to hold the trend and nothing older. It can even predict a negative rate.
- Your alert fired while the link was at under a quarter of its capacity. A prediction is a prompt for a person to look, never a decision on its own.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Window | The range of time a rate looks back over | From a counter to a rate |
| 5-minute rate | One average per 5-minute interval, the convention for planning and billing | From a counter to a rate |
| 95th percentile (p95) | The value that 95% of the samples are at or below | Percentiles, and why carriers bill on the 95th |
| Burstable billing | Charging on the 95th percentile of the month's samples | Percentiles, and why carriers bill on the 95th |
| Committed information rate | The rate the contract names | Percentiles, and why carriers bill on the 95th |
| Headroom | The share of the link still free at the 95th percentile | Headroom, and which capacity |
| Port speed | The interface's own link speed, which says nothing about the contract | Headroom, and which capacity |
| Sub-rate circuit | A circuit sold at less than its port's speed, held there in the carrier's network | Headroom, and which capacity |
| Linear regression | Fitting a straight line through samples, here to extend it into the future | Trends with predict_linear |
| Token bucket filter | The Linux shaper that stands in for the carrier's limit on r1 | Part 4 |
| Textfile collector | The part of node_exporter that serves metrics from files, here the contracted capacity | Part 4 |

## Verify

```console
labctl check auto-observability-capacity
```

## Further consideration

1. The p95 here is of `r1`'s sending direction only. A carrier usually bills the higher of the two directions' p95s. Write the rule that does that for `r1–r3`, using `r3 eth1`'s sending rate for the other direction.
2. A link carries 60% of its capacity at the p95, and grows 3% of capacity a month. Your carrier needs 8 weeks to deliver an upgrade. At what headroom should the "order now" alert fire, and how would you write it with `predict_linear`?
3. Daily traffic peaks at 21:00 and is nearly idle at 04:00. What window would you give `predict_linear`, and what would a 6-hour window predict at 15:00?
4. Where should `link_capacity_bits` come from in a real network, so that it is right after the next circuit upgrade without anyone remembering to edit a file on the router?

## Reference

- [Prometheus: query functions](https://prometheus.io/docs/prometheus/latest/querying/functions/): `rate()`, `quantile_over_time` (φ-quantile of the samples in the range), `avg_over_time`, `max_over_time`, `predict_linear` (simple linear regression, requires at least two float samples, use only with gauges) (Concepts, Parts 1, 3, 5)
- [Prometheus: recording rules](https://prometheus.io/docs/prometheus/latest/configuration/recording_rules/) and [naming rules](https://prometheus.io/docs/practices/rules/): `level:metric:operations`, operations newest first (Concepts, Tasks 1, 3)
- [Prometheus: alerting rules](https://prometheus.io/docs/prometheus/latest/configuration/alerting_rules/): `for:`, labels and annotations (Task 5)
- [Prometheus: HTTP API](https://prometheus.io/docs/prometheus/latest/querying/api/): `query_range`, `start`, `end`, `step` (Task 2)
- [Prometheus: vector matching](https://prometheus.io/docs/prometheus/latest/querying/operators/#vector-matching): `on (router, device)` (Tasks 4, 5)
- [node_exporter](https://github.com/prometheus/node_exporter): the netdev and netclass collectors (interface counters and `/sys/class/net/` information; `node_network_speed_bytes` as captured in this lab) and the textfile collector, which reads every `*.prom` file in `--collector.textfile.directory` (Part 4)
- [Wikipedia: Burstable billing](https://en.wikipedia.org/wiki/Burstable_billing): five-minute samples, the top 5% discarded, about 36 hours of a 30-day month, the next highest billed, allowing short bursts without paying for a higher committed information rate; the 95th percentile reflects needed link capacity better than mean or maximum, and ignoring the top 5% is a reasonable compromise (Concepts, Part 3)
- [The Multi Router Traffic Grapher](https://oss.oetiker.ch/mrtg/doc/mrtg.en.html), Tobias Oetiker: a quick hack in 1994 for one 64 kbit/s line, MRTG-1.0 released in spring 1995 (Introduction).
- [Multi Router Traffic Grapher configuration reference](https://oss.oetiker.ch/mrtg/doc/mrtg-reference.en.html), Interval: "The default is 5 minutes" (Concepts).
- [Linux kernel ABI: sysfs-class-net](https://www.kernel.org/doc/Documentation/ABI/testing/sysfs-class-net): the speed attribute is the interface's latest or current link speed in Mbit/s (Concepts).
- K. McCloghrie and F. Kastenholz, [RFC 2863 §3.1.7](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.7), "The Interfaces Group MIB" (Management Information Base), June 2000: `ifHighSpeed` reports the interface's speed in units of 1,000,000 bits per second; ifSpeed's range could not report an OC-48 interface (Concepts, Going deeper: why there is an ifHighSpeed, Part 4)
- [tc-tbf(8)](https://man7.org/linux/man-pages/man8/tc-tbf.8.html): the token bucket filter, `rate`, `burst`, and `latency` or `limit` for the queue's size (Part 4, Implementation notes)
- [tc(8)](https://man7.org/linux/man-pages/man8/tc.8.html): units, `mbit` for megabits per second in a rate and `kb` for kilobytes in a size (Part 4, Implementation notes)
- [Linux `net/sched/sch_tbf.c`](https://raw.githubusercontent.com/torvalds/linux/master/net/sched/sch_tbf.c): `overlimits` counted when the head packet has too few tokens and waits, `dropped` when the queue behind the bucket is full (Part 4)
- [iperf3 documentation](https://software.es.net/iperf/invoking.html): `-c`, `-b`, `-t`, `-f` (Part 2)
- Captures from this lab (Prometheus 2.52.0, iperf3 3.17.1, Dec 2026): every output block (dispatch capture 20261225-134510; Part 5, dispatch capture 20261225-193448)

