# Counter width: 32-bit wraps and agent restarts

## Introduction

**Recap.** `snmp-primer` told the story of the Simple Network Management Protocol (SNMP), and `snmp-scale-poll`, lab 1 of this series, turned two readings of an interface counter into a traffic rate. That rate is only as good as the two readings, and this lab is about the two ways they stop being comparable.

**The problem.** A counter is a number of fixed width that only goes up. When it reaches its largest value it starts again from zero ([Request for Comments (RFC) 2578 §7.1.6](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.1.6)), and the faster the link, the sooner that happens. A rate also needs the time between the readings, taken from the agent's own uptime, and that clock starts again near zero whenever the agent restarts. Either event, read naively, turns into a false spike or a false drop in a graph.

**Where the two counter widths came from.** The original interface table and its 64-bit extension share an author. RFC 1213, of March 1991, was edited by K. McCloghrie and M. Rose ([RFC 1213](https://www.rfc-editor.org/rfc/rfc1213.html)), and RFC 2863, the Interfaces Management Information Base (IF-MIB) of June 2000, is by K. McCloghrie and F. Kastenholz. The first table had only 32-bit counters; IF-MIB added 64-bit ones beside them, and Concepts explains why it kept both.

**Where this lab fits.** This is lab 2 of the five-lab series `snmp-scale`, in the SNMP module. It starts with `nms` polling both routers as `snmp-scale-poll` left them. The next lab, `snmp-scale-v3`, replaces the community those polls use with SNMPv3 users and views.

## Before you start

- `snmp-scale-poll` (lab 1 of this series): communities, walking a table, ifIndex, and how two readings of a counter and of the agent's uptime make a rate. This lab starts where it ended, with `nms` polling both routers and a rate in `/root/r1-eth1-bps.txt`.

## Scenario

The first graphs are up, and on one old Simple Network Management Protocol (SNMP) poller someone reports a traffic graph that "drops off a cliff" for one interval every hour, then carries on as if nothing happened. The poller is `poll-rate` on `nms`, a 20-line shell script that does exactly what you did by hand in lab 1. You'll find out why it drops, how often a counter of its width can do that at a given speed, and make it safe against the other thing that breaks rates: an agent that restarts between two polls.

The nodes and addresses are those of lab 1: `pc1` (192.168.1.10) sends a steady 8 Mbit/s through `r1` (192.168.2.1 towards `nms`) to `nms` (192.168.2.10); `r2` answers at 10.255.0.2. The test secret is the community `lab-ro`.

## Concepts for this lab

### Two widths of the same counter

The original interface table was standardized in 1991 (Management Information Base (MIB) II, Request for Comments (RFC) 1213). The Interfaces MIB, IF-MIB ([RFC 2863 §3.1.6](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.6)) says that as media get faster, the minimum time in which a 32-bit counter wraps decreases: just over 57 minutes at 10 Mbit/s, 5.7 minutes at 100 Mbit/s and 34 seconds at 1 Gbit/s.

The Interfaces MIB adopted 64-bit counters in new "high capacity" groups, and did not deprecate the old 32-bit counters. RFC 2863 doesn't say why it didn't widen the old column instead; two rules point that way. RFC 2578 §10 forbids changes that could cause interoperability problems between old and new implementations, and SNMPv1 can't carry a 64-bit counter at all.

So it kept the original 32-bit table and added an extension table with 64-bit counters:

| Object | Table | Type | Largest value |
|---|---|---|---|
| `ifInOctets` | `ifTable` (the original, RFC 1213) | `Counter32` | 2^32 − 1 = 4,294,967,295 |
| `ifHCInOctets` | `ifXTable` ("high capacity") | `Counter64` | 2^64 − 1, about 1.8 × 10^19 |

Both count the same bytes. When a `Counter32` reaches its largest value, the next byte takes it back to zero, and it "starts increasing again from zero" ([RFC 2578 §7.1.6](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.1.6)). The 64-bit counter just keeps going. On this lab's routers the agent reads one 64-bit number from the Linux kernel, so `ifInOctets` is simply the low 32 bits of `ifHCInOctets`.

### How long a 32-bit counter lasts

A counter of width $w$ bits wraps after $2^w$ bytes. At a rate of $r$ bits per second that takes

$$t = \frac{2^{w} \times 8}{r}\ \text{seconds}$$

Once a link's wrap time drops near or below your polling interval, 32-bit counters stop being reliable, so link speed decides which column you poll.

| Link speed, full | 32-bit byte counter wraps every | 64-bit byte counter wraps every |
|---|---|---|
| 10 Mbit/s | 57 minutes | about 470,000 years |
| 100 Mbit/s | 5.7 minutes | about 47,000 years |
| 1 Gbit/s | 34 seconds | about 4,700 years |
| 10 Gbit/s | 3.4 seconds | about 470 years |

[RFC 2863 §3.1.6](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.6) requires 64-bit byte counters on every interface faster than 20 Mbit/s, and 64-bit packet counters too from 650 Mbit/s. It says it chose those thresholds as compromises: 64-bit counters cost more to maintain, they were a new feature in SMIv2 (the language MIBs are written in) whose support it expected to be spotty, and common interfaces such as 10 Mbit/s Ethernet should not need them.

RFC 2863 also notes that 32-bit packet counters wrap in about 57 minutes at 650 Mbit/s with 64-byte packets. SNMPv1 can't carry a `Counter64` at all: an SNMPv1 request for one is answered as if the object didn't exist (RFC 3584 §4.2.2.1). So a poller that still speaks SNMPv1 is stuck with the 32-bit counters.

### What a poller sees when a counter wraps

Between two polls, the counter went from near the top to near zero. The naive difference is a large negative number — the cliff in the graph you will see in Part 2. A careful poller assumes one wrap and adds $2^{32}$, which is right only if the counter wrapped exactly once since the last poll. If the poll interval is longer than the wrap time, the counter may have wrapped twice or more, and no arithmetic can tell. That undercount is quieter than an obvious negative spike: the graph shows a plausible rate that is lower than what the link carried.

### When the clock goes backwards: agent restarts

A rate also needs time, and lab 1 took it from `sysUpTime`, the agent's uptime. When the agent restarts, `sysUpTime` starts again near zero. What happens to the counters depends on what restarted:

- **The whole router reboots:** the kernel's counters start again from zero too.
- **Only the agent restarts** (`snmpd` here): the kernel's counters carry on, but `sysUpTime` is back near zero.

Either way the poller's last reading and the new one aren't comparable. The rule is simple: if `sysUpTime` went down since the last poll, discard that interval and start again from the new reading.

[RFC 2863 §3.1.5](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.5) adds a second check: `ifCounterDiscontinuityTime`, the uptime at which one interface's counters last broke. Its stated reason is that, before it, an interface returning with discontinuous counters had to get a new ifIndex, and keeping the old counter values may not be possible, for example if they are kept on removable hardware. A poller must discard any difference where this value differs between two polls, in addition to checking sysUpTime for an agent restart.

## Part 1 — How long does r1's counter last?

### The idea

Look at both counters of eth1 side by side. Then work out from lab 1's rate when the 32-bit one will roll over.

```show
title: The same bytes, two widths
text: "Watch r1–nms with the SNMP preset while you run the get below: one request, one response, both counters in it."
live:
  link: r1:eth2
  filter: SNMP
tables:
  "r1 eth1: received bytes":
    columns: [object, type, today]
    rows:
      - [ifInOctets, Counter32, same number]
      - [ifHCInOctets, Counter64, same number]
simulate:
  - caption: "nms asks r1 for eth1's ifInOctets and ifHCInOctets in one request."
    send: [{from: nms, to: r1, label: get 2 counters, color: "#1c7ed6"}]
  - caption: "One response carries both: the same number, one typed Counter32 and one Counter64."
    send: [{from: r1, to: nms, label: "Counter32, Counter64", color: "#2b8a3e"}]
  - caption: "They stay equal until eth1 has received 4,294,967,296 bytes, 2 to the power 32. Then the 32-bit counter starts again from zero, and the 64-bit one keeps counting."
    tables: {"r1 eth1: received bytes": {set: [[ifInOctets, Counter32, back to 0], [ifHCInOctets, Counter64, keeps counting]]}}
```

```bash on:nms
i=$(awk -F'[. ]' '/ifName\./ && $NF=="eth1" {print $2}' /root/r1-ifxtable.txt)
snmpget -v2c -c lab-ro 192.168.2.1 IF-MIB::ifInOctets.$i IF-MIB::ifHCInOctets.$i
```

Both values are the same number today, one typed `Counter32` and one `Counter64`. They stay equal until eth1 has received 4,294,967,296 bytes.

**Task 1.** Work out how many seconds a 32-bit byte counter on `r1` eth1 lasts at the rate you measured in lab 1, and write it, a plain number, to `/root/wrap-seconds.txt`:

```bash on:nms
r=$(cat /root/r1-eth1-bps.txt)
echo $(( 4294967296 * 8 / r )) | tee /root/wrap-seconds.txt
```

### What happened

At about 8.3 Mbit/s the answer is about 4,150 seconds, a little under 70 minutes: the "once an hour" in the ticket. A rate that low is a lightly used office link. At a full gigabit the same counter lasts 34 seconds, less than any normal poll interval. A 32-bit byte counter is safe only when the poll interval is much shorter than the wrap time at the link's top speed, not its average.

```quiz
question: "A 1 Gbit/s link is polled every 5 minutes, using ifInOctets. What do its graphs show at full load?"
choices:
  - text: "Nonsense: the counter wraps about nine times between polls, and the poller can't know how many"
    correct: true
    why: "2^32 × 8 ÷ 10^9 is about 34 seconds; 300 seconds is several wraps."
  - text: "The right rate, because the poller adds 2^32 once"
    why: "Adding 2^32 is right only for exactly one wrap."
  - text: "Nothing: the agent refuses to send a counter that has wrapped"
    why: "The agent sends whatever value the counter has."
```

## Part 2 — The cliff in the graph

### The idea

Here is what `poll-rate`, polling `ifInOctets` every 30 seconds, printed while `pc1` sent 20 Mbit/s, the most this lab's traffic rules allow, for 25 minutes. At that rate a 32-bit counter lasts about 28 minutes, so one wrap fell inside the run.

```show
title: A 32-bit counter wraps, recorded
text: "Two counters read together every 30 seconds while pc1 sent 20 Mbit/s; the rates are what each one gives."
simplifies: "Four polls of the run, one every 30 seconds by sysUpTime: the first, one before the wrap, the one across it, and one after."
scene:
  type: table
  from: "snmp-scale-wrap, a 25-minute run at 20 Mbit/s from pc1, net-snmp 5.9.4"
tables:
  "r1 eth1, polled every 30 s":
    columns: [time, ifInOctets, ifHCInOctets, "rate from 32-bit", "rate from 64-bit"]
    rows:
      - ["21:32:54", "4,209,940,495", "4,209,940,495", "", ""]
simulate:
  - caption: "Before the wrap, both counters hold the same number, and the poller gets the same rate from either."
    tables: {"r1 eth1, polled every 30 s": {set: [["21:33:24", "4,287,609,279", "4,287,609,279", "20,697,877", "20,697,877"]]}}
  - caption: "In this interval the 32-bit counter passed 4,294,967,295 and started again from zero. The naive difference is −4,217,298,554 bytes, a rate of −1.1 Gbit/s: the cliff in the graph. The 64-bit counter just went on."
    tables: {"r1 eth1, polled every 30 s": {set: [["21:33:54", "70,310,725", "4,365,278,021", "−1,123,863,705", "20,697,866"]]}}
    mark: {"r1 eth1, polled every 30 s": {"21:33:54": {"rate from 32-bit": bad}}}
  - caption: "The next interval is right again. Adding 2^32 to the negative difference gives 20,697,866 bit/s, the 64-bit counter's rate to the bit, because the counter wrapped exactly once."
    tables: {"r1 eth1, polled every 30 s": {set: [["21:34:24", "147,983,193", "4,442,950,489", "20,698,859", "20,698,859"]]}}
```

**Task 2.** Make `poll-rate` read the 64-bit counter. It is a script on `nms`; open it with `cat /usr/local/bin/poll-rate`. Change the one line that names the counter, then run it for one interval:

```bash on:nms
sed -i 's/^OID=IF-MIB::ifInOctets /OID=IF-MIB::ifHCInOctets /' /usr/local/bin/poll-rate
poll-rate 192.168.2.1 eth1 10 1
```

- `OID=` names the counter the poller reads for every interval.
- `poll-rate AGENT IFNAME SECONDS COUNT`: here one interval of 10 seconds.

### What happened

The output is one line, about 8,280,000 bit/s, as before, because today both counters are equal. The difference shows only after 4,294,967,296 bytes. With `ifHCInOctets` the cliff can't happen in the life of the router. With SNMPv2c or v3 there's no reason to poll a 32-bit byte counter at all. Some old devices offer only `ifTable` and SNMPv1; for them, poll more often than the wrap time at full speed, and treat any interval longer than that as unknown.

```quiz
question: "A poller sees ifInOctets go from 4,290,000,000 to 2,000,000 in 30 s on a 100 Mbit/s link. What's the best estimate of the bytes received?"
choices:
  - text: "About 6,967,000: one wrap, so 2^32 − 4,290,000,000 + 2,000,000"
    correct: true
    why: "At 100 Mbit/s a wrap takes 5.7 minutes, so in 30 s the counter can have wrapped only once."
  - text: "−4,288,000,000"
    why: "That is the naive difference: the cliff."
  - text: "It can't be known"
    why: "It can here: two wraps would need more than 11 minutes at the link's top speed."
```

## Part 3 — An agent that restarts between polls

### The idea

Run `poll-rate` in the background, then restart `r1`'s agent while it runs.

```bash on:nms
poll-rate 192.168.2.1 eth1 10 4 &
```

```bash on:r1
snmpd-ctl restart
```

```show
title: snmpd restarts; the kernel's counter doesn't
text: "What the agent hands out just before and just after a restart of snmpd on r1."
simplifies: "Two polls; a real restart takes about a second, during which polls time out."
scene:
  type: table
  from: "snmp-scale-wrap, snmpd-ctl restart on r1, net-snmp 5.9.4"
tables:
  "r1's answers":
    columns: [poll, sysUpTime, ifHCInOctets eth1]
    rows:
      - [before, "0:0:26:34.59", "4,632,471,716"]
simulate:
  - caption: "Before the restart, the agent has been up for a while and the counter is high."
    mark: {"r1's answers": {before: info}}
  - caption: "After it, sysUpTime is back near zero, but the counter carried on: the kernel kept counting while snmpd was away."
    tables: {"r1's answers": {set: [[after, "0:0:00:10.10", "4,642,779,074"]]}}
    mark: {"r1's answers": {after: {sysUpTime: warn}}}
  - caption: "The poller divides a normal byte difference by a negative time difference, and prints a negative rate. The interval is meaningless."
    mark: {"r1's answers": {after: {sysUpTime: bad}}}
```

### What happened

One of the four lines shows a negative rate (or a huge one), though nothing happened to the traffic. The bytes were right, the time wasn't: `sysUpTime` went backwards. On a router that reboots, the counters start again from zero too, and the same interval would look like a cliff.

**Task 3.** Make `poll-rate` skip an interval when the agent's uptime went backwards. Add this line right after the line `read_counter; t2=$t c2=$c`:

```bash on:nms
sed -i '/^  read_counter; t2=\$t c2=\$c$/a\  [ "$t2" -lt "$t1" ] \&\& { echo "$(date +%T) $name agent restarted (sysUpTime went backwards): no rate"; t1=$t2 c1=$c2; continue; }' /usr/local/bin/poll-rate
grep -n 'went backwards' /usr/local/bin/poll-rate
```

- `[ "$t2" -lt "$t1" ]` is true when the new uptime is lower than the last one.
- `continue` skips the rate for this interval; the new reading becomes the starting point.

Run the background poller and the restart again: the restart now prints `agent restarted … no rate` instead of a wrong number.

### What happened

The poller now trusts a difference only when both readings come from the same run of the agent. Real collectors do the same thing in their own way: Prometheus's `rate()` treats any drop in a counter as a reset (`auto-observability-promql`), and SNMP collectors compare `sysUpTime` or `ifCounterDiscontinuityTime`. Losing one interval is the right answer: it shows a gap, not a lie.

```quiz
question: "sysUpTime went from 360000 to 1200 between two polls, and ifHCInOctets went up normally. What happened on the device?"
choices:
  - text: "The SNMP agent restarted, but the interface counters didn't reset"
    correct: true
    why: "The agent's clock started again; the counters it reads didn't."
  - text: "The counter wrapped"
    why: "A 64-bit byte counter won't wrap, and the counter went up."
  - text: "The router rebooted"
    why: "A reboot would have reset the counters too."
```

## Summary

- A 32-bit byte counter starts again from zero after 4,294,967,296 bytes: about 57 minutes at 10 Mbit/s, and 34 seconds at 1 Gbit/s.
- It's safe only when the poll interval is much shorter than the wrap time at the link's top speed; at the rate you measured on r1, one lasts about 4,150 seconds.
- A wrap between two polls makes the naive difference a large negative number, the cliff in the graph.
- Adding 2^32 repairs that only when the counter wrapped exactly once; after several wraps, no arithmetic can tell.
- The 64-bit counters in the extension table count the same bytes and won't wrap in the life of the router, but SNMPv1 can't carry them.
- When only the agent restarts, its uptime goes back to zero while the kernel's counters carry on; when the router reboots, both start again.
- You made the poller read the 64-bit counter and skip any interval in which the uptime went backwards: a gap is better than a wrong rate.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Counter32 | A counter whose largest value is 2^32 − 1 | Two widths of the same counter |
| Counter64 | A counter whose largest value is 2^64 − 1 | Two widths of the same counter |
| Wrap | A counter passing its largest value and starting again from zero | Two widths of the same counter |
| High-capacity counters | The 64-bit counters of the interface extension table | Two widths of the same counter |
| Wrap time | How long a counter lasts at a given rate | How long a 32-bit counter lasts |
| Naive difference | The new reading minus the old one, with no check for a wrap | What a poller sees when a counter wraps |
| sysUpTime | The agent's uptime, which goes back near zero when the agent restarts | When the clock goes backwards: agent restarts |
| ifCounterDiscontinuityTime | The uptime at which one interface's counters last broke | When the clock goes backwards: agent restarts |

## Verify

```console
labctl check snmp-scale-wrap
```

## Implementation notes

<details class="deeper"><summary>Going deeper: where the numbers come from</summary>

- On Linux, net-snmp reads each interface's counters from the kernel's 64-bit statistics (`ip -s link` shows the same numbers) and reports `ifInOctets` as their low 32 bits.
- On this agent `ifCounterDiscontinuityTime` reads 0 for every interface: the agent has seen no discontinuity since it started, which is what [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html) says the value means. On a router whose line cards can be replaced while it runs, this is the column that changes.
- A router that reboots reports a `coldStart` trap when it comes back (lab 4), which is another way for a collector to know its last readings are stale.
- Under [RFC 3584 §4.2.2.1](https://www.rfc-editor.org/rfc/rfc3584.html#section-4.2.2.1), an agent that answers both SNMPv1 and later versions must treat every 64-bit counter as excluded from the MIB view (the part of the tree a manager may see, the subject of lab 3): a Get returns noSuchName, and a GetNext walk silently skips over the entire column. If a legacy poller defaults to SNMPv1, it looks as if the router has no 64-bit counters at all, so the 32-bit counters are all it shows.

</details>

## Security lens

- Counters are evidence: a capacity plan, a bill or an incident report built on a wrapped or reset counter is wrong in a way that looks plausible. Store the raw readings with the uptime, not only the rates.
- A poller that reports negative or huge rates as real can trigger false alarms, or hide a real attack under noise. Gaps are safer than guesses.
- An attacker who can restart the agent (or the router) creates gaps in your data. Alert on `coldStart` traps and on uptime resets, not just on traffic.

## Further consideration

1. Your old devices offer only SNMPv1 and 32-bit counters on 1 Gbit/s links. What poll interval would you need, and what does that cost the devices?
2. A collector shows a gap after every agent restart. Would you rather fill it by interpolating, or leave it? Who reads the graph, and what do they need from it?

## Reference

- [RFC 2863 §3.1.6](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.6): which interfaces need 64-bit octet and packet counters, the wrap times, and why those thresholds were chosen (Concepts, Part 1)
- [RFC 2863 §3.1.5](https://www.rfc-editor.org/rfc/rfc2863.html#section-3.1.5): ifCounterDiscontinuityTime and why it was added (Concepts, Implementation notes)
- [RFC 2578 §7.1.6, §7.1.10 and §10](https://www.rfc-editor.org/rfc/rfc2578.html#section-7.1.6): Counter32 and Counter64 wrap to zero, and what a revision may not change (Introduction, Concepts)
- [RFC 1213](https://www.rfc-editor.org/rfc/rfc1213.html): MIB-II, the original 32-bit interface table (Concepts)
- [RFC 3584 §4.2.2.1](https://www.rfc-editor.org/rfc/rfc3584.html#section-4.2.2.1): no Counter64 in SNMPv1 (Concepts)
- [RFC 3418](https://www.rfc-editor.org/rfc/rfc3418.html): sysUpTime, the agent's uptime in hundredths of a second (Concepts, Part 3)
- [RFC 1213](https://www.rfc-editor.org/rfc/rfc1213.html) and [RFC 2863](https://www.rfc-editor.org/rfc/rfc2863.html): their editors and authors, March 1991 and June 2000 (Introduction)
