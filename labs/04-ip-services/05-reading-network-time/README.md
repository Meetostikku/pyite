# Agreeing on the time: NTP and PTP

Logs from two routers are only comparable if their clocks agree. Certificates fail if a clock is
far enough off. Mobile radio cells interfere if neighbours disagree by more than a microsecond and
a half, and trading systems must stamp every order to within a hundred microseconds. This lesson
explains how computers agree on the time across an Internet Protocol (IP) network, with the Network Time Protocol (NTP)
and the Precision Time Protocol (PTP). It has no commands; `services-device-management` and
`services-ptp` run both.

## Why clocks disagree

Every computer counts time with an **oscillator**, usually a quartz crystal, and no two run at
exactly the same rate. A typical crystal is off by up to around 20 parts per million (ppm), and the
error changes with temperature. 20 ppm doesn't sound like much: it's 1.7 seconds a day.

Two clocks differ in two ways:

- **Offset**: how far apart they are right now.
- **Frequency error**: how fast that gap grows.

Correcting the offset once isn't enough, because the frequency error opens it again. A
synchronised clock is **steered**: its offset is measured again and again, and both its time and
its rate are nudged until both errors stay near zero.

Time itself has more than one scale. **UTC** (Coordinated Universal Time) is civil time and has
occasional leap seconds; **TAI** (International Atomic Time) never jumps and is 37 seconds ahead of
UTC since 2017. NTP counts seconds from 1900 in UTC. PTP counts from 1970 in TAI, so the two
protocols also have to agree on which scale they mean.

## Measuring a clock you can't see

A client can't look at the server's clock. It can only send a message and get one back, and every
message takes time to cross the network. Both protocols solve this the same way: four timestamps,
two on each clock.

```mermaid
sequenceDiagram
  participant A as client (or slave)
  participant B as server (or master)
  Note over A: t1: request leaves (client's clock)
  A->>B: request
  Note over B: t2: request arrives (server's clock)
  Note over B: t3: reply leaves (server's clock)
  B->>A: reply carrying t2, t3
  Note over A: t4: reply arrives (client's clock)
```

From the four times:

- **Round-trip delay** = (t4 − t1) − (t3 − t2): the time away, minus the time the server held it.
- **Offset** = ((t2 − t1) + (t3 − t4)) ÷ 2: how far the server's clock is ahead of the client's.

A worked example, in seconds: t1 = 10.000, t2 = 10.105, t3 = 10.106, t4 = 10.011. The delay is
0.011 − 0.001 = 0.010 s. The offset is (0.105 + 0.095) ÷ 2 = 0.100 s: the server is 100 ms ahead,
so the client is 100 ms slow.

(PTP writes the same sum from the slave's side, with the master sending first:
offset = ((t2 − t1) − (t4 − t3)) ÷ 2, the slave minus the master. It's the same idea, signed the
other way round.)

### The one assumption

The offset formula assumes the trip took **as long each way**. If the request took 2 ms and the
reply 6 ms, the client can't tell that from a server whose clock is 2 ms off: the measured delay is
still 8 ms, and half the 4 ms difference, the **asymmetry**, becomes offset error. No protocol can
measure asymmetry from the endpoints alone. It comes from:

- queues that are fuller in one direction than the other, such as a busy upload;
- routes that differ by direction;
- links with different speeds each way;
- timestamps taken at different depths in each machine's software.

The whole craft of precise timing is removing those sources, one by one.

## NTP

### A hierarchy of servers

NTP (Request for Comments, RFC, 5905) runs over the User Datagram Protocol (UDP), port 123. Servers form layers called
**strata**:

| Stratum | Meaning |
|---|---|
| 0 | a reference clock itself: a satellite receiver or an atomic clock (never on the network) |
| 1 | a server with a stratum 0 clock attached |
| 2 | a server that follows stratum 1 servers |
| … | each step adds one, up to 15 |
| 16 | not synchronised |

A lower stratum isn't necessarily more accurate, only closer to a reference; a nearby stratum 3
server can beat a distant stratum 1.

### How a client decides

An NTP client doesn't trust one answer. It:

1. **Polls** each configured server at an interval that starts at 64 seconds and can stretch to
   1,024 as the clock settles (the poll exponent, 6 to 10).
2. **Filters** each server's recent samples, preferring those with the smallest round-trip delay,
   since a short trip leaves less room for asymmetry.
3. **Selects**: compares servers and throws out any whose time can't be right given the others (a
   "falseticker"). With three or more servers, one bad clock is outvoted.
4. **Combines** the survivors and **disciplines** the local clock.

At start-up, `iburst` sends the first few polls about two seconds apart, so a client is
synchronised in seconds instead of minutes.

Correcting the clock is gentle. A small offset is **slewed**: the clock runs slightly fast or slow
until it catches up, so time never goes backwards under running programs. A large one, usually
only at boot, is **stepped** in one jump.

### How good it is

Over the Internet, NTP is typically good to a few milliseconds; on a quiet Local Area Network
(LAN), to tens or hundreds of microseconds. Its limit is where the timestamps are taken: in a
program, after the packet has waited in the operating system. NTP also trusts whatever answers on
port 123, so **Network Time Security (NTS)**, RFC 8915, adds authentication for clients that need
it.

## PTP

### Moving the timestamps down

PTP (Institute of Electrical and Electronics Engineers standard IEEE 1588) keeps the four-timestamp idea and attacks the timestamps. Ideally, the network
card stamps each packet as its first bit crosses the wire, **hardware timestamping**, so software
queues don't count at all. With hardware timestamps and PTP-aware switches, clocks agree to tens
of nanoseconds.

PTP also turns the exchange round. The **master** sends to its **slaves** (in IEEE 1588g-2022's
alternative terms, time transmitter and time receivers), so one master serves a whole LAN with one
stream of multicast messages to 224.0.1.129.

| Message | Direction | Purpose |
|---|---|---|
| Sync | master to slaves | "here is my time" (t1 at the master, t2 at the slave) |
| Follow_Up | master to slaves | the precise t1, for **two-step** clocks that can't write it into the Sync as it leaves |
| Delay_Req | slave to master | the return trip (t3 at the slave) |
| Delay_Resp | master to slave | "your Delay_Req arrived at t4" |
| Announce | master to all | the grandmaster's credentials, every 2 s by default |

Messages that are timestamped (Sync, Delay_Req, the peer-delay requests) go to UDP port 319;
the rest go to port 320.

### Choosing the grandmaster: BMCA

The clock at the top is the **grandmaster**. Every PTP clock runs the **Best Master Clock
Algorithm** (BMCA) on the Announce messages it hears, comparing them field by field; the first
difference decides, and lower wins:

1. **priority1**, set by the operator;
2. **clockClass**, how good the source is (6: locked to a satellite reference; 248: the default);
3. **clockAccuracy** (for example 0x21: within 100 ns; 0xFE: unknown);
4. **offsetScaledLogVariance**, how stable it is;
5. **priority2**, a second operator tie-break;
6. **clockIdentity**, unique per clock, as a last tie-break.

Because everyone runs the same comparison on the same data, they agree without an election. If the
grandmaster's Announces stop for three intervals (six seconds by default), the others rerun the
BMCA and follow the next best.

### Clocks in the path

On a long path, every switch and router adds queueing that differs by direction. PTP's answer is to
make the devices in the path take part:

| Clock | What it does |
|---|---|
| **ordinary clock** | one PTP port: a grandmaster, or a slave at the edge |
| **boundary clock** | a slave on one port and a master on the others: each hop is a fresh, short exchange, so errors don't add up across the network |
| **transparent clock** | forwards PTP messages but measures how long each spent inside it, the **residence time**, and adds it to the message's correctionField, which the slave subtracts |

The delay itself can be measured two ways. **End-to-end** (E2E): each slave measures the whole path
to its master with Delay_Req. **Peer-to-peer**, or peer delay: each port measures only its own link to its
neighbour, with Pdelay_Req and Pdelay_Resp sent to 224.0.0.107, which is never forwarded. Peer delay
reacts faster when paths change, but every device on the link must speak PTP.

### Profiles

1588 is a toolbox, and industries pick a **profile** that fixes the options: message rates,
multicast or unicast, which delay mechanism. Telecom networks use the International
Telecommunication Union (ITU-T) profiles: G.8265.1 for frequency over unicast across ordinary
routers, and G.8275.1 for phase and time with every node a boundary clock. Power grids, broadcast
studios and data centres have their own.

## Choosing

| | NTP | PTP |
|---|---|---|
| Typical accuracy | milliseconds (Internet), tens of µs (LAN) | sub-µs, tens of ns with hardware support |
| Timestamps | in software | ideally in the network card |
| Who sends first | the client asks | the master sends to all |
| Network needs | any IP network | best with PTP-aware switches and routers |
| Used for | servers, routers, logs, certificates | mobile radio, trading, power grids, broadcast |

Most networks run both: NTP for every device's clock, PTP where a microsecond matters.

## What goes wrong

- **Asymmetry.** The error no endpoint can see: half of any one-way difference becomes offset.
- **A wrong grandmaster.** A misconfigured clock with a better priority1 wins the BMCA, and every
  slave follows it.
- **No master in reach.** PTP multicast has a Time To Live of 1 and stops at the first router;
  slaves behind it hear nothing unless they ask by unicast.
- **A bad server.** An NTP client with only two servers can't tell which one is wrong. Three or more
  let it outvote one.
- **Software timestamps.** Noise of tens of microseconds, which looks like a clock error but isn't.

## Check your understanding

1. t1 = 50.000, t2 = 50.020, t3 = 50.021, t4 = 50.011 (seconds, NTP-style). What are the delay
   and offset?

   <details class="deeper"><summary>Answer</summary>

   Delay = (50.011 − 50.000) − (50.021 − 50.020) = 0.010 s. Offset = ((0.020) + (50.021 − 50.011)) ÷ 2
   = (0.020 + 0.010) ÷ 2 = 0.015 s: the server is 15 ms ahead.

   </details>

2. A slave's path to its master takes 1 ms one way and 5 ms back. How big is the offset error, and
   which way?

   <details class="deeper"><summary>Answer</summary>

   Half the asymmetry, 2 ms. The slave measures a mean delay of 3 ms, so it believes the Sync took
   3 ms when it took 1 ms. It computes an offset of (1 − 5) ÷ 2 = −2 ms, "I'm 2 ms behind", and
   moves its clock forward: it ends up 2 ms **ahead** of the master.

   </details>

3. Two clocks on a LAN both send Announces with priority1 128 and clockClass 248. One has
   clockAccuracy 0x21, the other 0xFE. Which becomes grandmaster?

   <details class="deeper"><summary>Answer</summary>

   The one with 0x21: priority1 and clockClass tie, and the first difference, clockAccuracy, is lower
   for it.

   </details>

4. Why does peer-to-peer delay need every device on the link to speak PTP, while end-to-end
   doesn't?

   <details class="deeper"><summary>Answer</summary>

   Peer-delay messages go to 224.0.0.107 and are never forwarded: each must be answered by the device
   at the other end of the link. A plain switch would neither answer nor pass them on. End-to-end
   messages travel the whole path, so plain devices in between just forward them, along with their
   queueing.

   </details>

## Where you'll see this

- `services-device-management`: NTP on a router, strata, and `iburst`.
- `services-ptp`: the four messages, the BMCA, unicast through a router, and a boundary clock.

## Reference

- [RFC 5905](https://www.rfc-editor.org/rfc/rfc5905): NTP version 4: strata, timestamps, the offset and delay (§8), poll intervals, clock filter and selection
- [RFC 8915](https://www.rfc-editor.org/rfc/rfc8915): Network Time Security
- [chrony documentation](https://chrony-project.org/doc/4.5/chrony.conf.html): `iburst`, `makestep`, slewing and stepping
- [IEEE 1588-2008](https://standards.ieee.org/ieee/1588/4355/): PTP version 2: messages, the BMCA (§9.3), delay mechanisms (§11), boundary and transparent clocks (§10)
- [linuxptp ptp4l documentation](https://linuxptp.nwtime.org/documentation/ptp4l/): default intervals, timeouts and multicast addresses
- [IANA multicast addresses](https://www.iana.org/assignments/multicast-addresses/multicast-addresses.xhtml): 224.0.1.129 and 224.0.0.107
- [ITU-T G.8271](https://www.itu.int/rec/T-REC-G.8271), [G.8265.1](https://www.itu.int/rec/T-REC-G.8265.1), [G.8275.1](https://www.itu.int/rec/T-REC-G.8275.1): telecom timing requirements and PTP profiles
- [IERS Bulletin C](https://datacenter.iers.org/data/latestVersion/bulletinC.txt): leap seconds and the current TAI − UTC offset
