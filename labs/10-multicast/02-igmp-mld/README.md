# Group membership: IGMP and MLD

## Scenario

A small hotel shows television over its own network. `tv`, the head-end, sends three channels all
the time: channel 1 to `239.1.1.1`, channel 2 to `239.1.1.2`, and an IPv6 channel to `ff05::1:1`.
`r1` routes them towards the guest rooms' Local Area Network (LAN), where `sw1` connects two set-top
boxes and a second router, `r2`.

Nothing reaches the rooms. `h1` is tuned to channel 1 and the IPv6 channel. `h2`, an older box that
only speaks version 2 of the Internet Group Management Protocol (IGMP), is tuned to channel 2. Both
screens are blank. Your job: get the channels to the boxes, stop the switch
sending every channel to every room, and make channel changes quick.

| Node | Role | Addresses |
|---|---|---|
| `tv` | head-end, always sending (16 kbit/s per channel) | eth1 `192.168.1.10/24`, `2001:db8:1::10/64` |
| `r1` | the television router (FRR); its own rendezvous point | lo `10.255.0.1`, `2001:db8:ffff::1`; eth1 `192.168.1.1/24`, `2001:db8:1::1/64` → tv; eth2 `192.168.2.1/24`, `2001:db8:2::1/64` → sw1 |
| `r2` | a second router on the guests' LAN (FRR) | eth1 `192.168.2.2/24`, `2001:db8:2::2/64` |
| `sw1` | the LAN switch (Linux bridge) | eth1 → r1, eth2 → r2, eth3 → h1, eth4 → h2 |
| `h1` | set-top box: channel 1 and the IPv6 channel | `192.168.2.10/24`, `2001:db8:2::10/64` |
| `h2` | older set-top box, IGMP version 2 only: channel 2 | `192.168.2.11/24`, `2001:db8:2::11/64` |

## Concepts for this lab

If you want the full background on multicast addressing, Ethernet mapping, Internet Group Management
Protocol (IGMP), Multicast Listener Discovery (MLD), and switch snooping, read
`mcast-reading-group-membership`. Everything you need to run and understand this lab is taught here.

### Why multicast, and how group addresses work

With unicast, a video server sending a stream to 200 viewers transmits 200 separate copies. With
broadcast, it sends one copy, but every host on the segment must process it and routers never forward
broadcasts off the Local Area Network (LAN). Multicast lets the sender transmit **one** copy to a
**group address**, and routers replicate packets only where paths fork toward interested receivers.

In Internet Protocol version 4 (IPv4), multicast occupies `224.0.0.0/4` (`224.0.0.0`–`239.255.255.255`,
Request for Comments (RFC) 5771):

- **`224.0.0.0/24`** (Local Network Control Block): link-local only, never routed (`224.0.0.1` all
  hosts, `224.0.0.2` all routers, `224.0.0.22` all IGMPv3 routers).
- **`232.0.0.0/8`**: reserved for Source-Specific Multicast (SSM) (RFC 4607).
- **`239.0.0.0/8`**: administratively scoped private groups for one organisation (RFC 2365), used by
  the hotel's television channels here (`239.1.1.1` and `239.1.1.2`).

In Internet Protocol version 6 (IPv6), every multicast address begins with `ff`, followed by a 4-bit
**flags** field (`0 R P T`) and a 4-bit **scope** field (`2` = link-local, `5` = site-local,
`e` = global, RFC 4291 §2.7). Thus `ff02::1` is all link-local nodes, `ff02::16` is all MLDv2 routers
on the link, `ff05::2` is all routers in the site, and `ff05::1:1` is the hotel's site-local IPv6
channel.

### Mapping groups to Ethernet MAC addresses

There is no Address Resolution Protocol (ARP) for a multicast group. Instead, Ethernet Media Access
Control (MAC) addresses are computed directly from the group IP (RFC 1112 §6.4, RFC 2464 §7):

- **IPv4:** `01:00:5e` + the **low 23 bits** of the group address. For `239.1.1.1`, the low 23 bits
  are `01:01:01`, giving `01:00:5e:01:01:01`. Because 5 variable bits of the 28-bit IPv4 group space
  are dropped, **32 IPv4 groups share each MAC** (`224.1.1.1`, `239.1.1.1`, `239.129.1.1` all map to
  `01:00:5e:01:01:01`). A host's Network Interface Card (NIC) accepts all 32 and its Internet Protocol
  (IP) stack drops the ones it did not join.
- **IPv6:** `33:33` + the **low 32 bits** of the group address (`ff05::1:1` → `33:33:00:01:00:01`).

### IGMPv2, IGMPv3, timers and querier election

IGMP runs directly over IPv4 (**protocol 2**) with **Time to Live (TTL) 1** and the IPv4 **Router
Alert** option (RFC 2113) so routers inspect every message in the control plane.

```figure
type: header
title: "IGMPv3 Membership Query (RFC 3376 §4.1)"
fields:
  - {name: "Type", bits: 8, value: "0x11", about: "Membership Query (always 0x11)"}
  - {name: "Max Resp Code", short: "Max Resp", bits: 8, highlight: true, about: "Maximum time hosts have to reply (in 1/10 s units, or floating-point if >= 128)"}
  - {name: "Checksum", bits: 16, about: "16-bit one's complement checksum over the entire IGMP message"}
  - {name: "Group Address", bits: 32, highlight: true, about: "0.0.0.0 for a General Query, or the target group for a Group-Specific Query"}
  - {name: "Reserved", short: "Resv", bits: 4, value: 0, about: "Zeroed on transmission, ignored on receipt"}
  - {name: "Suppress Router-Side Processing", short: "S", bits: 1, about: "1 tells other routers not to lower their timers for this query"}
  - {name: "Querier's Robustness Variable", short: "QRV", bits: 3, about: "Tolerated packet loss count (2 in this lab) used to derive timers"}
  - {name: "Querier's Query Interval Code", short: "QQIC", bits: 8, about: "Encodes the Query Interval (30 s in this lab) for non-querier routers"}
  - {name: "Number of Sources", short: "Num Sources", bits: 16, about: "Count (N) of 32-bit source addresses that follow (0 for General Query)"}
  - {name: "Source Addresses", bytes: var, about: "N 32-bit IPv4 source addresses (empty for General or Group-Specific Queries)"}
```

- **IGMPv2 (RFC 2236):** Routers send **General Queries** (`0x11`) to `224.0.0.1`; hosts send **v2
  Membership Reports** (`0x16`) to the group address and **Leave Group** (`0x17`) messages to
  `224.0.0.2` (all routers).
- **IGMPv3 (RFC 3376):** Hosts pack multiple groups into one **v3 Membership Report** (`0x22`) sent to
  `224.0.0.22` (all IGMPv3 routers). Each group record carries a filter mode — `INCLUDE` (`INCL`, only
  listed sources) or `EXCLUDE` (`EXCL`, all sources except listed ones) — and a record type: `IS_IN` /
  `IS_EX` (answering a query), `TO_IN` / `TO_EX` (mode change), or `ALLOW` / `BLOCK`. An any-source
  join is `EXCLUDE {}` (`TO_EX {}` / `IS_EX {}`); leaving a group is `TO_IN {}` (include no sources).
- **Per-group compatibility (RFC 3376 §7.3.2):** If an IGMPv2 host reports a group on an IGMPv3 LAN,
  the router places *only that group* into version 2 compatibility mode until the Older Version Host
  Present timer expires.
- **Timers (RFC 3376 §8):** Built from **Query Interval (QI)** (default `125 s`; `30 s` in this lab),
  **Max Response Time (MRT)** (`10 s`), and **Querier's Robustness Variable (QRV)** (`2`):
  - **Group Membership Interval (GMI):** `(QRV × QI) + MRT` (`2 × 30 + 10 = 70 s` here).
  - **Other Querier Present Interval (OQPI):** `(QRV × QI) + (MRT / 2)` (`65 s` here).
  - **Last Member Query Time (LMQT):** **Last Member Query Interval (LMQI)** (`1 s`) × **Last Member
    Query Count (LMQC)** (`2`) = `2 s` of **leave latency** while the router sends Group-Specific
    Queries to confirm no other host is still watching.
- **Querier election (RFC 3376 §6.6.2):** Every router starts as Querier. When a router hears a query
  from a **lower IPv4 address**, it becomes Non-Querier (`other`) and runs `OQPI`; if the querier goes
  silent, it takes over. Querying is independent of multicast forwarding.

### IGMP snooping and MLDv2

Because no host ever sends a frame *from* a multicast MAC, a plain switch never learns group locations
and floods multicast out of every port. **IGMP/MLD snooping** (RFC 4541) has the switch eavesdrop on
control packets to build a **Multicast Database (MDB)**: ports sending Reports become **member ports**,
ports sending Queries or Protocol Independent Multicast (PIM) Hellos become **router ports**, and data
frames go only to those ports. Snooping requires an active querier; without periodic queries, hosts
stop reporting and MDB entries age out.

**MLDv2** (RFC 3810) is IGMPv3 for IPv6, carried inside Internet Control Message Protocol version 6
(ICMPv6): **Query** is type `130` (to `ff02::1` or the group), **Report** is type `143` (to
`ff02::16`), **Hop Limit is 1**, and every packet is sourced from the sender's **link-local (`fe80::`)
address** (which is also what querier election compares).

### Reading the `show` output in this lab

| Command | Column | Meaning |
|---|---|---|
| `show ip igmp interface` / `show ipv6 mld interface` | `State` | `up` when IGMP/MLD is active; `mtrc` in FRR when PIM is on but IGMP is off (socket open for multicast traceroute only) |
| | `Address` / `V` | Interface IPv4 (or IPv6 link-local) address and configured IGMP/MLD version |
| | `Querier` / `QuerierIp` | `local` if this router is the elected querier, `other` if it stood down, plus the active querier's IP |
| | `Query Timer` / `Uptime` | Countdown to the next General Query (`--:--:--` on a non-querier) and time since the interface came up |
| `show ip igmp groups` | `Mode` | `EXCL` (any source, IGMPv3), `INCL` (source-specific, IGMPv3), or `----` (IGMPv2 compatibility mode) |
| | `Timer` / `Srcs` / `V` | Remaining `GMI` countdown before expiry, number of source entries (`1` for `*`), and active compatibility version (`2` or `3`) |
| `bridge mdb show` | `port` / `grp` / `temp` | Switch port, snooped IPv4/IPv6 group, and `temp` (dynamically learned, ages out without fresh reports) |

## Before you start

- `mcast-primer` and `mcast-reading-group-membership`: multicast addressing, MAC mapping, IGMPv3,
  MLDv2, querier election, and snooping.
- `routing-ipv6-nd`: IPv6 link-local addresses and neighbor discovery, used by MLD.

`r1` already runs Protocol Independent Multicast (PIM) on every interface and is its own
rendezvous point, so it can forward the channels; the next lab, `mcast-pim-sm`, opens that up. Here
we stay on the last network: between the boxes and their router.

## Part 1 — Groups and MAC addresses

### The idea

A group address names a channel, not a machine. A box that wants channel 1 doesn't ask `tv` for it;
it tells its own network card and its own router "I'm listening to `239.1.1.1`". Everything in this
lab is about those two conversations.

The first one happens inside the box. Ethernet delivers frames by destination Media Access Control
(MAC) address, so the card must know which multicast frames to let in. The group maps to a MAC
address by a fixed rule, with no Address Resolution Protocol (ARP) involved (Request for Comments
(RFC) 1112 §6.4):

| Group | Rule | MAC |
|---|---|---|
| `239.1.1.1` | `01:00:5e` + low 23 bits of the group | `01:00:5e:01:01:01` |
| `ff05::1:1` | `33:33` + low 32 bits of the group (RFC 2464 §7) | `33:33:00:01:00:01` |

```mermaid
flowchart TD
  A["app joins 239.1.1.1"] --> B["kernel: accept MAC 01:00:5e:01:01:01"]
  A --> C["kernel: tell the router (IGMP)"]
  B --> D["card lets those frames in"]
  C --> E["router forwards the group onto the LAN"]
```

### See it on a box

```bash on:h1
ip maddr show dev eth1
```

```text
	link  01:00:5e:01:01:01
	link  33:33:00:01:00:01
	inet  239.1.1.1
	inet  224.0.0.1
	inet6 ff05::1:1
	inet6 ff02::1
```

The application joined two groups, and the kernel told the card to accept their two MACs.
`224.0.0.1` (every host) and `ff02::1` (every node) are always there. Now check whether any frames
for them actually arrive:

```bash on:h1
timeout 5 tcpdump -ni eth1 dst 239.1.1.1
```

**Predict:** the box is listening and its card is ready. Will any frames for channel 1 arrive?

Nothing. The box is listening, but the router hasn't heard it.

<details class="deeper"><summary>Going deeper: 32 groups per MAC</summary>

An IPv4 group has 28 bits that vary, and the MAC keeps only 23 of them, so 32 groups share each MAC:
`224.1.1.1`, `239.1.1.1` and `239.129.1.1` all map to `01:00:5e:01:01:01`. A card tuned to one
lets in all 32, and the host's Internet Protocol (IP) stack drops the ones it never joined. This is why operators avoid
picking groups that differ only in the high bits.

</details>

## Part 2 — Reports and queries: IGMP

### The idea

The second conversation is with the router. `r1` can't forward a channel onto the LAN until it knows
someone there wants it, and it has no way to ask the boxes one by one. IGMP solves this with a simple poll: the router asks everyone at once, and each box
answers for itself.

### How it works

1. **Query.** The querier sends a *general query* to `224.0.0.1`, every host, every query interval
   (125 s by default; this lab uses 30 s so you see it happen). It says "who wants anything?"
2. **Report.** Each box answers with a *membership report* listing its groups, after a random delay
   of up to the query's maximum response time (10 s), so a hundred boxes don't answer at once.
   IGMP version 3 reports go to `224.0.0.22`, the address every IGMP version 3 router listens on
   (RFC 3376 §4.2.14). A box that joins between queries sends a report straight away.
3. **Membership timer.** The router keeps each group for the *group membership interval*:
   robustness (2) × query interval + response time, 2 × 30 + 10 = 70 s here (RFC 3376 §8.4). Two
   missed reports in a row, and the group ages out.

```show
title: A query, and the reports it brings back
text: Live once you do Task 1 (r1–sw1 link, filter igmp), or press Simulate.
live:
  link: r1:eth2
  filter: igmp
  match: Query|Report|Leave
simulate:
  - {path: [r1, sw1, h1], label: "general query", color: "#1c7ed6", at: 0}
  - {path: [r1, sw1, h2], label: "general query", color: "#1c7ed6", at: 0}
  - {path: [h1, sw1, r1], label: "v3 report 239.1.1.1", color: "#2b8a3e", at: 2}
  - {path: [h2, sw1, r1], label: "v2 report 239.1.1.2", color: "#2b8a3e", at: 3.2}
  - {path: [tv, r1, sw1, h1], label: "channel 1", color: "#e8590c", at: 5}
```

**Predict:** `h2` only speaks IGMP version 2 and `r1` speaks version 3. Will `r1` learn `h2`'s
channel, and how will its table show the difference?

**Task 1.** Turn on IGMP on `r1`'s LAN interface, asking every 30 seconds:

```on:r1
configure terminal
interface eth2
 ip igmp
 ip igmp query-interval 30
exit
end
show ip igmp interface
show ip igmp groups
```

```vendors
junos:
  cmd: show igmp group
  doc: https://juniper.net/documentation/en_US/junos13.2/topics/reference/command-summary/show-igmp-group.html
```

Then run `timeout 5 tcpdump -ni eth1 dst 239.1.1.1` on `h1` again, or the **Watch channel 1 on h1**
test in **Tests**.

### What happened

```text
Interface         State          Address  V  Querier          QuerierIp  Query Timer    Uptime
eth2                 up      192.168.2.1  3    local        192.168.2.1     00:00:25  00:00:12

Interface        Group           Mode Timer    Srcs V Uptime
eth2             239.1.1.2       ---- 00:00:59    1 2 00:00:10
eth2             239.1.1.1       EXCL 00:01:05    1 3 00:00:04
```

On start-up `r1` sent **startup queries** (`Startup Query Interval = QI / 4`, 7.5 s here, repeated
twice per RFC 3376 §8.6–8.7) so it learned active receivers quickly instead of waiting a full 30
seconds. Both boxes answered within the 10-second `MRT` window, and `h1`'s channel now arrives at ten
packets a second.

Look across every column of both outputs. In `show ip igmp interface`, `eth2` moved from `mtrc`
(multicast traceroute socket only) to `up`, version `3`, with `Querier local` (`192.168.2.1`) and
`Query Timer` counting down toward the next 30-second General Query. In `show ip igmp groups`, `Timer`
counts down from `GMI` (`70 s`), `Srcs` is `1` (the wildcard `*`), and the `V` column answers the
Predict: `h1` reported in version 3 (`EXCL`, meaning exclude nothing = any source) while `h2` reported
in version 2 (`----`, no filter mode), so `r1` holds `239.1.1.2` in version 2 compatibility mode
(RFC 3376 §7.3.2) without downgrading `239.1.1.1`.

## Part 3 — Only where it's wanted: IGMP snooping

### The idea

`r1` now sends both channels onto the LAN. A switch learns unicast MAC addresses from the source of
each frame, but no frame is ever *sent from* a group address, so a plain switch never learns where a
group's receivers are. It floods multicast out of every port, like broadcast. Run **Is channel 1
flooded to h2?** in **Tests**: `h2` receives channel 1, which it never asked for. With a hundred
rooms and twenty high-definition channels, every room's cable would carry all twenty.

**Predict:** once `sw1` snoops, which of its ports should still get channel 1, and how does it find
the router's port, which never reports anything?

### How it works

**IGMP snooping** has the switch listen in on the IGMP that crosses it (RFC 4541):

- a port that sends a **report** for a group joins that group in the switch's *multicast database*;
- a port that sends **queries** (or PIM hellos) leads to a router, a **router port**, and gets every
  group, since the router may need them all;
- a group's frames go out of its member ports and the router ports only.

The switch doesn't take part in IGMP; it eavesdrops. That's why snooping needs a querier on the
LAN: without queries, boxes stop reporting, and the switch's entries age out.

```show
title: sw1 learns who wants channel 1
text: Simulated. The steps after Task 2.
start:
  ports:
    sw1:eth3: {text: "no groups", tone: muted}
    sw1:eth4: {text: "no groups", tone: muted}
tables:
  "sw1: multicast database":
    columns: [group, ports]
    rows: []
simulate:
  - caption: Snooping off. sw1 floods channel 1 out of every port, so h2 gets it too.
    send:
      - {path: [r1, sw1, h1], label: "channel 1", color: "#e8590c"}
      - {path: [r1, sw1, h2], label: "channel 1", color: "#e8590c"}
  - caption: Snooping on. r1's next query marks sw1 eth1 as the router port.
    send:
      - {path: [r1, sw1, h1], label: "general query", color: "#1c7ed6"}
    ports: {sw1:eth1: {text: "router port", tone: info}}
  - caption: Each box answers. sw1 notes which port asked for which group.
    send:
      - {path: [h1, sw1, r1], label: "report 239.1.1.1", color: "#2b8a3e"}
      - {path: [h2, sw1, r1], label: "report 239.1.1.2", color: "#2b8a3e"}
    ports: {sw1:eth3: {text: "239.1.1.1", tone: ok}, sw1:eth4: {text: "239.1.1.2", tone: ok}}
    tables: {"sw1: multicast database": {set: [["239.1.1.1", eth3], ["239.1.1.2", eth4]]}}
  - caption: Channel 1 now goes to h1 only.
    send:
      - {path: [r1, sw1, h1], label: "channel 1", color: "#e8590c"}
      - {path: [r1, sw1, h2], label: "channel 1", color: "#c92a2a", drop: "not a member"}
```

**Task 2.** Turn on IGMP snooping on `sw1`. Then wait for `r1`'s next query (up to 30 seconds) and
look at what the switch has learned:

```bash on:sw1
ip link set br0 type bridge mcast_snooping 1
sleep 40
bridge mdb show | grep -v ff02
bridge -d mdb show | grep router
```

Run **Is channel 1 flooded to h2?** again.

### What happened

```text
dev br0 port eth3 grp 239.1.1.1 temp
dev br0 port eth4 grp 239.1.1.2 temp
router ports on br0: eth1
```

The switch learned one group per box from their reports and `eth1` as the router port from `r1`'s
query. `h2`'s capture is now empty. `temp` means learned, not configured: the entry expires unless
the next report refreshes it, just like `r1`'s own group timer. The `ff02::…` entries are IPv6
neighbor discovery groups, which the bridge snoops from MLD in the same way.

## Part 4 — Two routers, one querier, and leaving

### The idea

`r2` also sits on this LAN. If both routers queried, every box would answer twice as often for
nothing. So IGMP routers elect one querier: **the lowest IP address wins**, and the others stay
quiet but keep listening (RFC 3376 §6.6.2). A non-querier still builds its group table from the
reports, so it's ready to take over.

The querier isn't necessarily the router that forwards. Only `r1` runs PIM here, so only `r1` can
bring a channel in; querying is a separate job.

**Predict:** you turn IGMP on at `r2` (`192.168.2.2`). Which router ends up querying, and what does
`r2` do in the first few seconds?

**Task 3.** Turn on IGMP on `r2`'s LAN interface, with the same query interval:

```on:r2
configure terminal
interface eth1
 ip igmp
 ip igmp query-interval 30
exit
end
show ip igmp interface
```

```vendors
junos:
  cmd: show igmp interface
  doc: https://juniper.net/documentation/en_US/junos13.1/topics/reference/command-summary/show-igmp-interface.html
```

### What happened

```text
Interface         State          Address  V  Querier          QuerierIp  Query Timer    Uptime
eth1                 up      192.168.2.2  3    other        192.168.2.1     --:--:--  00:00:15
```

`r2` started as querier, as every router does, then heard `r1`'s query from a lower address and
stood down. It now runs the *other querier present* timer: 2 × 30 + 10/2 = 65 s (RFC 3376 §8.5).
Every query from `r1` restarts it. If it ever runs out, `r2` takes over.

### What if r1 disappears?

Pull `r1`'s LAN cable, wait about 70 seconds, and look at `r2`:

```console
labctl link mcast-igmp-mld r1:eth2 down
```

```on:r2
show ip igmp interface
```

`r2` turns `local`: it is the querier now, and keeps the LAN's group table alive even though it can't
forward a single channel. Put the cable back (`labctl link mcast-igmp-mld r1:eth2 up`); the next
query from `r1` sends `r2` back to `other`.

### Leaving, and leave latency

When a box changes channel, it leaves the old group. The router can't stop the stream at once:
another box on the LAN may still watch it. So it asks about that one group, a *group-specific
query*, *last member query count* times (2), *last member query interval* apart (1 s), and stops
only if nobody answers (RFC 3376 §6.4.2, §8.8–8.10). That's two seconds of a channel nobody watches
on every change.

```mermaid
sequenceDiagram
  participant H2 as h2
  participant R1 as r1
  participant H1 as h1
  H2->>R1: leave 239.1.1.1
  R1->>H1: anyone still want 239.1.1.1?
  H1->>R1: report: yes
  Note over R1: keeps forwarding
```

Watch it. In **Capture**, capture on the r1–sw1 link with the filter `igmp`, then run the test
**h2 tunes to channel 1 for 5 s, then leaves**:

```text
192.168.2.11 > 239.1.1.1: igmp v2 report 239.1.1.1
192.168.2.11 > 224.0.0.2: igmp leave 239.1.1.1
192.168.2.1 > 239.1.1.1: igmp query v3 [max resp time 1.0s] [gaddr 239.1.1.1]
192.168.2.2 > 239.1.1.1: igmp query v3 [max resp time 1.0s] [gaddr 239.1.1.1]
192.168.2.10 > 224.0.0.22: igmp v3 report, 1 group record(s)
192.168.2.1 > 239.1.1.1: igmp query v3 [max resp time 1.0s] [gaddr 239.1.1.1]
```

`h2` speaks version 2, so it sends an explicit *leave* to `224.0.0.2`, all routers. `r1` asks twice,
a second apart, and `h1`, still watching channel 1, answers both times, so channel 1 stays. A
version 3 box doesn't send a separate leave message: its report says "change to include no sources"
for the group, which means the same.

**Predict:** if you shorten the interval to 0.3 seconds, how long does a channel change leave the
old channel on the LAN? What's the risk of shortening it further?

**Task 4.** Make `r1` give up on a group within one second of the last viewer leaving. The interval
is in tenths of a second:

```on:r1
configure terminal
interface eth2
 ip igmp last-member-query-interval 3
exit
end
show ip igmp interface eth2
```

### What happened

`show ip igmp interface eth2 json` (JavaScript Object Notation output) reports `"timerLastMemberQueryMsec":600`: two queries 0.3
seconds apart (the plain view rounds it to `0s`). A box now has 0.3 seconds to answer each one. Too
short, and a slow or busy box misses both, and the router cuts a channel someone is still watching.
Some routers offer *immediate leave* instead, which stops at the first leave with no question
asked; it's only safe when each port has one receiver.

## Part 5 — The same for IPv6: MLD

### The idea

IPv6 hosts tell their router what they want with MLD. MLD version 2
does exactly what IGMP version 3 does, with the same queries, reports, timers and source lists;
only the packaging differs (RFC 3810 §5):

| | IGMP version 3 | MLD version 2 |
|---|---|---|
| carried in | IP protocol 2 | ICMPv6, report type 143 |
| reports to | `224.0.0.22` | `ff02::16` |
| sent from | the host's IPv4 address | its link-local `fe80::` address |
| querier | lowest IPv4 address | lowest IPv6 address (RFC 3810 §7.6.2) |

The link-local source is the reason MLD works before a host has any global address, and the
reason the querier election compares `fe80::` addresses.

**Predict:** `r1` is the only MLD router on the LAN. Which address will it show as querier: its
global `2001:db8:2::1` or something else?

```show
title: MLD on the guests' LAN
text: Live once you do Task 5 (r1–sw1 link, ICMPv6 MLD), or press Simulate.
live:
  link: r1:eth2
  filter: ip6 dst ff02::16 or ip6 dst ff02::1
  match: Listener
simulate:
  - {path: [r1, sw1, h1], label: "MLD query (fe80::)", color: "#1c7ed6", at: 0}
  - {path: [h1, sw1, r1], label: "MLDv2 report ff05::1:1", color: "#2b8a3e", at: 1.6}
  - {path: [tv, r1, sw1, h1], label: "IPv6 channel", color: "#e8590c", at: 3.4}
```

**Task 5.** Turn on MLD on `r1`'s LAN interface, asking every 30 seconds:

```on:r1
configure terminal
interface eth2
 ipv6 mld
 ipv6 mld query-interval 30
exit
end
show ipv6 mld interface
show ipv6 mld groups
```

```vendors
junos:
  cmd: show mld group
  doc: https://juniper.net/documentation/en_US/junos13.1/topics/reference/command-summary/show-mld-group.html
```

```bash on:h1
timeout 5 tcpdump -ni eth1 dst ff05::1:1
```

### What happened

```text
 Interface  State  Address                    V  Querier  QuerierIp                  Query Timer
 eth2       up     fe80::a8c1:abff:fe48:db1e  2  local    fe80::a8c1:abff:fe48:db1e  00:00:21.116

 Interface  Group              Version  Uptime
 eth2       ff05::2            2        00:00:25.412
 eth2       ff05::1:1          2        00:00:23.643
```

`r1` queries from its link-local address, and `h1`'s MLD version 2 report brought the IPv6 channel
onto the LAN. `ff05::2` is "all routers in the site", joined by `r1` itself. On `sw1`,
`bridge mdb show` now has `ff05::1:1` on `eth3`: the same snooping, driven by MLD instead of IGMP.

## Implementation notes

- **Non-queriers send group-specific queries in FRR.** In the leave capture, `r2` (`192.168.2.2`)
  sends a group-specific query next to `r1`'s, although it is not the querier. RFC 3376 §6.4.2
  gives that job to the querier only. Hosts just answer twice; nothing breaks.
- **`mtrc` interfaces.** FRR's `show ip igmp interface` lists every PIM interface, with state
  `mtrc` where IGMP is off: `pimd` keeps a socket there for multicast traceroute only.
- **`Last Member Query Time` in seconds.** The plain view rounds the total leave time down to whole
  seconds (`0s` for 0.6 s); the JSON view has milliseconds.
- **The Linux bridge snoops by IP group,** not by MAC, so groups that share a MAC (Part 1) still go
  only to their own members. Many hardware switches snoop by MAC and can't tell those 32 groups
  apart.
- **Two bridge settings this lab leaves alone.** `mcast_querier 1` makes the bridge itself a
  querier for LANs with no router, and per-port `mcast_fast_leave` is immediate leave on the switch.

## Verify

```console
labctl check mcast-igmp-mld
```

## Further consideration

1. Snooping on `sw1` depends on `r1`'s queries. What happens to the guests' channels a few minutes
   after both routers fail, and what would you configure on the switch to avoid it?
2. A Wi-Fi access point bridges multicast to its radio, where every frame goes to every client at
   the slowest rate. How do access points deal with multicast, and why do many turn it into unicast?
3. A box keeps the IGMP version 2 compatibility mode for a group as long as one version 2 box
   watches it. What features does every other box on the LAN lose for that group?
4. Anyone on the LAN can send a report for any group. How could a guest use that to fill the LAN,
   and which limits (per port, per router interface) would stop it?

## Reference

- [RFC 1112 §6.4](https://www.rfc-editor.org/rfc/rfc1112#section-6.4): mapping IPv4 groups to Ethernet MAC addresses (Part 1)
- [RFC 2113](https://www.rfc-editor.org/rfc/rfc2113): IPv4 Router Alert option carried by IGMPv2/v3 messages (Concepts)
- [RFC 2365](https://www.rfc-editor.org/rfc/rfc2365) and [RFC 5771](https://www.rfc-editor.org/rfc/rfc5771): IPv4 multicast address space and administratively scoped `239.0.0.0/8` (Concepts)
- [RFC 2464 §7](https://www.rfc-editor.org/rfc/rfc2464#section-7): mapping IPv6 groups to `33:33` MAC addresses (Part 1)
- [RFC 4291 §2.7](https://www.rfc-editor.org/rfc/rfc4291#section-2.7): IPv6 multicast address flags and scopes (`ff02::`, `ff05::`) (Concepts, Part 5)
- [RFC 3376 §4.1–4.2, §6.4.2, §6.6.2, §7.3.2, §8](https://www.rfc-editor.org/rfc/rfc3376): IGMP version 3 queries, reports and records, group-specific queries on leave, querier election, compatibility with version 2 hosts, and the timers (Concepts, Parts 2 and 4)
- [RFC 2236 §3](https://www.rfc-editor.org/rfc/rfc2236#section-3): IGMP version 2 reports and leave (Part 4)
- [RFC 4541](https://www.rfc-editor.org/rfc/rfc4541): IGMP and MLD snooping switches, router ports (Part 3)
- [RFC 3810 §5, §7.6.2](https://www.rfc-editor.org/rfc/rfc3810): MLD version 2 messages and querier election (Part 5)
- [FRR: PIM, IGMP commands](https://docs.frrouting.org/en/latest/pim.html): `ip igmp`, query and last-member timers (Tasks 1, 3, 4)
- [FRR: PIMv6, MLD commands](https://docs.frrouting.org/en/latest/pimv6.html): `ipv6 mld` (Task 5)
- [ip-link(8): bridge options](https://man7.org/linux/man-pages/man8/ip-link.8.html): `mcast_snooping`, `mcast_querier` (Task 2)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge mdb show` (Task 2)
