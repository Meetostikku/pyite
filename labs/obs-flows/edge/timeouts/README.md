# Active and idle timeouts: when a flow becomes a record

## Before you start

- `flow-edge-export`: softflowd on `edge`'s eth3, nfcapd on `collector`, and reading records with nfdump. This step starts where it ended.
- `flow-reading-ipfix`: the active and inactive timeouts, and the time fields an IP Flow Information Export (IPFIX) record carries.

## Scenario

The flow records now arrive, and they add up. Before anyone builds reports on them, the team wants to know how fresh they are. A dashboard of "who is using the link to `isp1` right now" is only as current as the newest record, and a record exists only once the exporter has decided a flow is done, or done for now. Your job: turn the two timeouts that decide it, and measure what each does.

| Node | Role in this step |
|---|---|
| edge | softflowd on eth3, restarted with shorter timeouts |
| cli1 | sends one long Transmission Control Protocol (TCP) transfer and one short burst of User Datagram Protocol (UDP) packets to `srv1` |
| collector | nfcapd stores the records; nfdump reads their times |

## Concepts for this lab

**Two ways a record ends.** A flow in the exporter's cache is turned into a record when it times out or ends. IPFIX can say which in a record's `flowEndReason` field ([IANA's registry](https://www.iana.org/assignments/ipfix/ipfix.xhtml)). softflowd's reasons, and its settings for each:

| Reason | When | softflowd's setting |
|---|---|---|
| **active timeout** | the flow has been in the cache this long, however busy it still is | `maxlife`, default 604,800 seconds (a week) |
| **idle timeout** (inactive timeout) | no packet for this long | `tcp` 3,600, `udp` 300, `icmp` 300, `general` 3,600 seconds by default |
| end of flow | a TCP connection closed: both ends' FIN (finish) flags seen, or a reset | `tcp.fin`, default 300 seconds after the FINs; `tcp.rst` after a reset |

The defaults are from `softflowd -h` for softflowd 1.1.0 and its [manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8). softflowd checks its cache every `expint` seconds (default 60), so a flow expires up to `expint` seconds after its timeout has passed.

**Why an active timeout at all.** Without one, a connection that lasts a day sends one record, at the end of the day: until then, the collector knows nothing about it. With a 60-second active timeout, the same connection sends a record every minute, each with the bytes and packets of that minute. The collector gets news while the flow is still going, and has to add the records together to see the whole connection. A long flow cut into records also spreads its bytes over time, so a graph of traffic per minute comes out right instead of showing a day's transfer in its last minute.

**Three times in every answer.** nfdump can print three times for a record:

| Field | nfdump | Meaning |
|---|---|---|
| first seen | `%ts` | the first packet of this record |
| last seen | `%te` | the last packet of this record |
| received | `%tr` | when nfcapd received the record |

The gap from `%te` to `%tr` is how stale the record was when it arrived: the timeout, plus the wait for softflowd's next check, plus the trip. nfcapd's file rotation adds up to 10 more seconds before nfdump can read it.

## Part 1 — A long transfer, cut into records

The lever is the active timeout. At 60 seconds, as in the last step, nothing cuts a transfer shorter than a minute while it runs, and its record waits: measured here, a 30-second transfer's first record came about a minute after it began. Shorten it to 15 and a 50-second transfer comes in four pieces, as they happen.

**Task 1.** On `edge`, restart softflowd on eth3 with a 15-second active timeout and a 30-second idle timeout for UDP:

```bash on:edge
kill $(cat /run/softflowd-eth3.pid); sleep 1
softflowd -i eth3 -n 192.168.50.10:4739 -v 10 -t maxlife=15 -t tcp.fin=1 -t udp=30 -t expint=5 \
  -p /run/softflowd-eth3.pid -c /run/softflowd-eth3.ctl
```

Restarting the exporter empties its cache: whatever it held is lost, and the flows still going start again as new entries. softflowd sends its templates again at start, so the collector reads the new records at once.

Then, on `cli1`, a transfer of 50 seconds at 5 Mbit/s:

```bash on:cli1
iperf3 -c 203.0.113.10 -b 5M -t 50
```

About half a minute after it ends, on `collector`:

```bash on:collector
nfdump -R /var/lib/flows -N -q -O tstart -o 'fmt:%ts %te %tr %sap -> %dap %pkt %byt' 'src ip 192.168.11.10 and dst port 5201 and proto tcp' | tail -6
```

```text
2026-12-24 05:38:36.161 2026-12-24 05:38:36.163 2026-12-24 05:38:52.313  192.168.11.10:36950 ->  203.0.113.10:5201     7      559
2026-12-24 05:38:36.162 2026-12-24 05:38:52.311 2026-12-24 05:38:52.313  192.168.11.10:36958 ->  203.0.113.10:5201  1083 10158353
2026-12-24 05:38:52.311 2026-12-24 05:39:08.041 2026-12-24 05:39:08.044  192.168.11.10:36958 ->  203.0.113.10:5201  1052  9904000
2026-12-24 05:39:08.042 2026-12-24 05:39:24.188 2026-12-24 05:39:24.190  192.168.11.10:36958 ->  203.0.113.10:5201  1080 10167600
2026-12-24 05:39:24.188 2026-12-24 05:39:26.076 2026-12-24 05:39:41.183  192.168.11.10:36958 ->  203.0.113.10:5201   135  1270500
2026-12-24 05:39:26.163 2026-12-24 05:39:26.164 2026-12-24 05:39:46.186  192.168.11.10:36950 ->  203.0.113.10:5201     3      486
```

(`-O tstart` sorts by first seen; the columns are spaced a little closer here than nfdump prints them.)

Read it row by row:

- **Rows two to four** are the transfer, source port 36958, one record about every 16 seconds: the 15-second active timeout, rounded up to softflowd's 5-second check. Each record's last-seen time is the next one's first-seen: nothing is lost between them. And each arrived within milliseconds of being cut (`%te` and `%tr` agree): an active timeout sends at once.
- **Row five** is the end of the transfer, 1.9 seconds after the last cut. It arrived 15 seconds after its last packet: a flow that has ended waits for softflowd to notice and expire it.
- **The first and last rows** are iperf3's control connection, source port 36950. It sent 7 packets at the start and then nothing for 50 seconds, but it was still open, so the active timeout cut it at 16 seconds like the transfer. Its last 3 packets, when iperf3 closed it, are a record of their own.

Add them back together by the connections' keys:

```bash on:collector
nfdump -R /var/lib/flows -N -q -A srcip,srcport,dstip,dstport -o 'fmt:%sap -> %dap %fl %pkt %byt' 'src ip 192.168.11.10 and dst port 5201'
```

```text
   192.168.11.10:36958 ->     203.0.113.10:5201      4     3350 31500453
   192.168.11.10:36950 ->     203.0.113.10:5201      2       10     1045
```

The transfer is one line again: 4 records (`%fl`), 31,500,453 bytes. iperf3 reported 29.9 MBytes, about 31.35 million bytes of data; the rest is headers. Any report on a long flow has to add its records up like this, by the flow key.

```show
title: "The transfer's records, cut by the active timeout"
text: "Step through Task 1's 50-second transfer as softflowd saw it with maxlife=15, record by record."
simplifies: "Times from this lab's trial run, to the second; bytes rounded to a tenth of a megabyte."
scene:
  type: lanes
  lanes: [edge, collector]
  slots: [{r1: "0 to 16 s"}, {r2: "16 to 32 s"}, {r3: "32 to 48 s"}, {r4: "48 to 50 s"}]
  from: "flow-edge-timeouts trial: softflowd 1.1.0 maxlife=15, nfcapd 1.7.3 (Dec 24)"
simulate:
  - caption: "16 seconds in, the flow has been in the cache longer than maxlife: softflowd sends a record of those 16 seconds and starts a new entry for the same key."
    pins: {now: r1}
    mark: {edge.r1: {text: "cut: 10.2 MB", tone: info}, collector.r1: {text: "received at once", tone: ok}}
  - caption: "The same again, 16 seconds later: the new entry has reached maxlife."
    pins: {now: r2}
    mark: {edge.r2: {text: "cut: 9.9 MB", tone: info}, collector.r2: {text: "received at once", tone: ok}}
  - caption: "And a third time."
    pins: {now: r3}
    mark: {edge.r3: {text: "cut: 10.2 MB", tone: info}, collector.r3: {text: "received at once", tone: ok}}
  - caption: "The transfer ends 2 seconds into the fourth entry. Its last record arrives 15 seconds after its last packet."
    pins: {now: r4}
    mark: {edge.r4: {text: "ended: 1.3 MB", tone: warn}, collector.r4: {text: "15 s after the end", tone: warn}}
```

```quiz
question: "The site sets maxlife back to the default, a week. A backup runs from 01:00 to 05:00 every night. What does a graph of the link's traffic per hour, built from the flow records, show?"
choices:
  - text: "All four hours of the backup in the 05:00 hour, as one record that ends then"
    correct: true
    why: "With a week's active timeout, the backup's connection is one record, sent when it closes. A graph that puts each record's bytes at its time shows them all in one hour, unless it spreads each record over its first-seen to last-seen times."
  - text: "Four hours, about the same each, as the backup really ran"
    why: "That needs a record per hour or less: an active timeout shorter than the graph's buckets."
  - text: "Nothing: a flow that long is never exported"
    why: "It's exported when the connection closes, or after a week."
```

```quiz
question: "iperf3's control connection, source port 36950, sent 7 packets at the start and then nothing for 50 seconds. Why did it still get a record about 16 seconds in?"
choices:
  - text: "It was still open, so the 15-second active timeout cut it, as it cut the transfer"
    correct: true
    why: "The connection hadn't closed, and its entry had been in the cache longer than `maxlife`. Its last 3 packets, at the close, came as a record of their own."
  - text: "The TCP idle timeout ended it"
    why: "Task 1 doesn't change the TCP idle timeout, so it stays at softflowd's default of 3,600 seconds, far longer than this whole step."
  - text: "iperf3 closed it at 16 seconds and opened a new one"
    why: "Both of its records carry the same source port, 36950: one connection, cut in two. It closed only when the transfer ended."
```

## Part 2 — A short burst and the idle timeout

A busy flow is cut by the active timeout. A quiet one ends with the idle timeout, and that is what decides how late its record is. UDP has no FIN, so the exporter can only wait.

**Task 2.** On `cli1`, send one short UDP flow: 50 packets of 200 bytes to port 7000 on `srv1`, at 100 a second, so it's over in half a second. `flowgen` is a small tool on `cli1` that sends exactly the packets you ask for, and says how many:

```bash on:cli1
date -u +%T; flowgen 203.0.113.10 50 200 7000 100; date -u +%T
```

```text
05:31:38
sent 50 packets of 200 bytes of payload to 203.0.113.10:7000/udp, 11400 bytes at the IP layer
05:31:39
```

Nothing listens on port 7000 on `srv1`, so `srv1` answers each packet with an Internet Control Message Protocol (ICMP) "port unreachable". That's fine here: the flow is still 50 packets out. About a minute later, on `collector`:

```bash on:collector
nfdump -R /var/lib/flows -N -q -o 'fmt:%ts %te %tr %pr %sap -> %dap %pkt %byt' 'dst port 7000'
```

```text
2026-12-24 05:31:38.965 2026-12-24 05:31:39.457 2026-12-24 05:32:18.128 17  192.168.11.10:32884 ->  203.0.113.10:7000  50  11400
```

All 50 packets and 11,400 bytes, exactly what `flowgen` sent: 50 × (200 + 28), the 28 being the Internet Protocol (IP) and UDP headers. (`17` is the protocol number, UDP.) The flow was over at 05:31:39.457; its record arrived at 05:32:18.128, **38.7 seconds later**: the 30-second idle timeout for UDP, plus up to 5 seconds for softflowd's next check, plus the time before that. A flow that finishes in half a second is invisible to the collector for most of a minute. With softflowd's default `udp=300` and `expint=60`, it would be up to six minutes.

`softflowctl` keeps count of why flows ended. On `edge`:

```bash on:edge
softflowctl -c /run/softflowd-eth3.ctl statistics | sed -n '/reasons/,$p'
```

```text
Expired flow reasons:
       tcp =         2   tcp.rst =         0   tcp.fin =         2
       udp =         1      icmp =         1   general =         0
   maxlife =         7
over 2 GiB =         0
  maxflows =         0
   flushed =         0
```

`maxlife` counts flows cut by the active timeout: the transfer's cuts, and those of the Border Gateway Protocol (BGP) session to `isp1`, which never ends. `udp = 1` is your burst, ended by the UDP idle timeout. `icmp = 1` is `srv1`'s port-unreachable answers, a flow of their own going the other way. The `tcp` counters are TCP flows that ended, such as iperf3's connections. (These counts are from the trial run behind this workbook; yours add up your own flows.) `over 2 GiB` is softflowd cutting a flow whose byte count would no longer fit its counters; `maxflows` and `flushed` are flows pushed out because the cache was full or emptied by command.

```show
title: "A short flow, waiting for the idle timeout"
text: "Step through Task 2: the burst on cli1, the wait on edge, and when the collector hears about it."
simplifies: "Times from this lab's trial run, to the tenth of a second."
scene:
  type: lanes
  lanes: [cli1, edge, collector]
  slots: [{burst: "0 to 0.5 s"}, {wait: "0.5 to 30.5 s"}, {check: "up to 35 s"}, {seen: "38.7 s"}]
  from: "flow-edge-timeouts trial: softflowd 1.1.0 udp=30 expint=5, nfcapd 1.7.3 (Dec 24)"
simulate:
  - caption: "cli1 sends 50 packets in half a second. softflowd counts each into one cache entry."
    pins: {now: burst}
    mark: {cli1.burst: {text: "50 packets", tone: info}, edge.burst: {text: "counted", tone: info}}
  - caption: "Then nothing. The entry sits in the cache: until 30 seconds pass with no packet, softflowd can't know the flow is over."
    pins: {now: wait}
    mark: {edge.wait: {text: "in the cache", tone: warn}, collector.wait: {text: "knows nothing", tone: warn}}
  - caption: "softflowd looks for expired flows every 5 seconds. At the first look after the 30 seconds, it sends the record."
    pins: {now: check}
    mark: {edge.check: {text: "expired: udp", tone: ok}}
  - caption: "nfcapd received it 38.7 seconds after the last packet. nfdump sees it when that file closes, up to 10 seconds more."
    pins: {now: seen}
    mark: {collector.seen: {text: "50 packets, late", tone: ok}}
```

```quiz
question: "A host sends one Domain Name System (DNS) query and gets one answer, over UDP, in 2 milliseconds. With softflowd's defaults (udp=300, expint=60), when does the collector first hear of it?"
choices:
  - text: "Between about 5 and 6 minutes later: 300 seconds of idle timeout, then up to 60 seconds for the next check"
    correct: true
    why: "UDP has no end marker, so only the idle timeout ends the flow, and softflowd only looks for expired flows every expint seconds."
  - text: "About 2 milliseconds later, when the answer arrives"
    why: "An answer is another packet, in the other direction: a flow of its own. Neither flow ends until it has been idle for the timeout."
  - text: "After the active timeout, a week later"
    why: "The active timeout cuts flows that are still busy. A flow that has gone quiet ends at its idle timeout, long before."
```

```quiz
question: "You only sent UDP to port 7000, yet `softflowctl statistics` counts `icmp = 1`. Where does that flow come from?"
choices:
  - text: "srv1's port-unreachable answers: a flow of their own, going the other way"
    correct: true
    why: "Nothing listens on port 7000, so srv1 answers each packet with ICMP. Those answers have a different protocol and direction, so they are a different flow."
  - text: "softflowd counted the UDP burst a second time"
    why: "The burst is `udp = 1`, ended by the UDP idle timeout. A flow is counted once, under the reason it ended."
  - text: "The BGP session's keepalives"
    why: "BGP runs over TCP. Its session never ends, so its pieces are counted under `maxlife`."
```

## Part 3 — Choosing the timeouts

The two timeouts trade freshness for volume. Each record costs the exporter a little work, the collector a little disk, and the network a few dozen bytes in an IPFIX message. Shorter timeouts give newer data and more records.

| Setting | Short (here) | Default |
|---|---|---|
| active timeout | 15 s: a busy flow reports about four times a minute | a week: a long flow is one record, at its end |
| UDP idle timeout | 30 s: a quiet flow's record within about 40 s | 300 s: up to about 6 minutes |
| cache check (`expint`) | 5 s | 60 s |

Match the active timeout to what the collector reports: a dashboard that shows traffic per minute needs long flows cut at a minute or less, or a long transfer lands in one minute. Two things in this step don't change with the settings. A long flow always needs adding back together, and nothing about a flow reaches the collector before its first timeout.

```show
title: "The two timeouts, side by side"
text: "Which timeout ends each kind of flow in this step, and how late its record was."
simplifies: "The three flows of this step's trial run; any long or quiet flow behaves the same."
scene: {type: table, from: "flow-edge-timeouts trial, softflowd 1.1.0 maxlife=15 udp=30 expint=5 (Dec 24)"}
tables:
  "flows in this step":
    columns: [flow, ended by, late by]
    rows:
      - ["iperf3 transfer, 50 s", "maxlife, 3 times", "0 s each cut"]
      - ["its last 2 s", "connection ended", "15 s"]
      - ["UDP burst, 0.5 s", "udp idle timeout", "38.7 s"]
simulate:
  - caption: "A busy flow is cut by the active timeout, and each piece is sent the moment it's cut."
    mark: {"flows in this step": {"iperf3 transfer, 50 s": {"ended by": ok}}}
  - caption: "A TCP flow that has ended waits for softflowd to expire it at a later check."
    mark: {"flows in this step": {"its last 2 s": {"late by": info}}}
  - caption: "A quiet flow waits for the idle timeout: the shorter the flow, the larger its delay compared to its length."
    mark: {"flows in this step": {"UDP burst, 0.5 s": {"late by": warn}}}
```

```quiz
question: "The UDP burst's record reached nfcapd 38.7 seconds after its last packet. Where did those seconds go?"
choices:
  - text: "Mostly in softflowd's cache: the 30-second UDP idle timeout, then up to 5 seconds until the next check, then the trip"
    correct: true
    why: "A quiet flow stays in the cache until it has been idle for its timeout, and softflowd only looks every `expint` seconds. nfcapd's file rotation comes after that, and can add up to 10 seconds more before nfdump reads it."
  - text: "Mostly in nfcapd's 10-second file rotation"
    why: "`%tr` is when nfcapd received the record. The 38.7 seconds were spent before it arrived; the rotation only adds time after."
  - text: "In the active timeout, which cut the burst twice"
    why: "The burst lasted half a second, and `softflowctl` counted it under `udp`, the idle timeout. Its single record has all 50 packets."
```

```quiz
question: "Fresh data is good, so why not set `maxlife=1` on every exporter?"
choices:
  - text: "Every record costs the exporter work, the collector disk, and the network bytes, and a long flow becomes many records to add back together"
    correct: true
    why: "Shorter timeouts trade volume for freshness: the 50-second transfer that gave 4 records here would give many more."
  - text: "Records cut that often lose the bytes between cuts"
    why: "Nothing is lost between cuts: in Task 1, each record's last-seen time is the next one's first-seen, and the four add up to the whole transfer."
  - text: "A long flow would no longer need adding up"
    why: "The other way round: the more often a flow is cut, the more records a report must add together by the flow key."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check flow-edge-timeouts
```

## Security lens

- **What timeouts hide:** a short connection to a suspicious address is invisible to the collector until its idle timeout has passed. A detection built on flow records is never faster than the exporter's timeouts.
- **What an attacker could do:** a long, slow connection that sends a little now and then never goes idle, so with a long active timeout it shows up only when it closes. A short active timeout makes such a connection report regularly.
- **How you'd use this:** set the active timeout no longer than the time you'd want to wait to learn about a connection that's still open, and keep an eye on `maxflows` and `flushed` in `softflowctl statistics`: a cache that fills up pushes flows out early, and an attacker who opens many small flows can make it fill.

## Further consideration

1. The transfer's three cuts arrived about 16 seconds apart with `maxlife=15`. Where does the extra second come from, and what would `expint=60` do to the spacing?
2. A collector's dashboard adds up bytes per minute by each record's first-seen time. With a 15-second active timeout, which minute does a record that runs from 12:00:50 to 12:01:10 count in, and what would make the graph more accurate?
3. The UDP burst's record and the ICMP answers' record are separate flows. How would you find, from flow records alone, that `srv1` refused the packets?

## Reference

- [RFC 7011](https://www.rfc-editor.org/rfc/rfc7011): IPFIX, active and idle timeouts and `flowEndReason` (Parts 1 and 2).
- [IANA, IPFIX Information Elements](https://www.iana.org/assignments/ipfix/ipfix.xhtml): `flowStartMilliseconds`, `flowEndMilliseconds` and `flowEndReason` (Concepts).
- [softflowd 1.1.0 manual](https://github.com/irino/softflowd/blob/softflowd-v1.1.0/softflowd.8): `-t maxlife`, the idle timeouts, `expint` and `softflowctl statistics` (Parts 1 and 2).
- [nfdump](https://github.com/phaag/nfdump): `-A` aggregation, `-O` sort order and the `%ts`, `%te`, `%tr` fields (Parts 1 and 2).
