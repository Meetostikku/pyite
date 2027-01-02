# Group membership: IGMP and MLD

## Introduction

**What this lab is about.** Multicast needs somebody to keep track of who is listening. On each
local network that job falls to two protocols: the Internet Group Management Protocol (IGMP) for
IPv4, and Multicast Listener Discovery (MLD) for IPv6. Hosts use them to tell their router which
groups they want, and switches listen in on them.

**The problem.** A video server has 200 viewers. With unicast it transmits 200 separate copies of
every packet. With broadcast it sends one copy, but every host on the segment must process it, and
routers never forward broadcasts off the Local Area Network (LAN).

**The answer.** With multicast the sender transmits **one** copy to a **group address**. Routers
copy the packets only where the paths fork towards interested receivers.

**What it costs.** Somebody now has to know who wants what, and keep knowing it as viewers come and
go. Unicast gets that for free: the sender keeps a list. With multicast the sender knows nobody, so
the job falls to the last router and the last switch. That bookkeeping is this lab.

**The story so far.** The module's first lesson, `mcast-primer`, tells multicast's own story, from
the host group of 1985 to the MBone of 1992. The reading `mcast-reading-group-membership` tells how
hosts came to announce their own groups, and who wrote these protocols.

**Three versions, and their IPv6 twins.** The first version of IGMP came with the host group
standard, Request for Comments (RFC) 1112, in August 1989. Version 2 (RFC 2236, November 1997) added the leave message, and
version 3 (RFC 3376, October 2002) added source lists. MLD version 1 (RFC 2710) followed in October
1999 and version 2 (RFC 3810) in June 2004; IGMP version 3 and MLD version 2 were revised in March
2025 (RFC 9776, RFC 9777). This lab's two boxes show why old versions matter: one still speaks only
version 2.

**Where it's used today.** Every IPv6 host uses MLD, whether or not it watches any video: joining
the solicited-node group for each of its addresses, which its neighbors use to find it, is done with
MLD (RFC 4861 §7.2.1). In data centers, a Virtual Extensible Local Area Network (VXLAN) tunnel
endpoint can send IGMP reports to join the multicast group that carries its virtual network's
broadcast traffic (RFC 7348 §4.2).

**Where this lab fits.** This is the module's first hands-on lab, after the two lessons above. It
stays on the last hop, between the boxes and their router. Next, `mcast-reading-pim-and-rpf` and the
lab `mcast-pim-sm` carry the groups across a network of routers.

## Before you start

- `mcast-primer` and `mcast-reading-group-membership`: multicast addressing, Media Access Control
  (MAC) address mapping, version 3 of the Internet Group Management Protocol (IGMPv3), version 2 of
  Multicast Listener Discovery (MLDv2), querier election, and snooping.
- `routing-ipv6-nd`: IPv6 link-local addresses and neighbor discovery, used by MLD.
- Working at two prompts: the FRRouting (FRR) shell on the routers, with its configuration mode, and a
  Linux shell on the boxes and the switch, where you read packet captures from tcpdump.

`r1` already runs Protocol Independent Multicast (PIM), the protocol that carries groups between
routers, on every interface. It is also its own rendezvous point, the router where a group's receivers
and sources meet. So it can forward the channels; the next lab, `mcast-pim-sm`, opens that up. Here we
stay on the last hop: the network between the boxes and their router.

## Scenario

A small hotel shows television over its own network. `tv`, the head-end (the machine that feeds the
channels into the network), sends three channels all
the time: channel 1 to `239.1.1.1`, channel 2 to `239.1.1.2`, and an IPv6 channel to `ff05::1:1`.
`r1` routes them towards the guest rooms' Local Area Network (LAN), where `sw1` connects two set-top
boxes and a second router, `r2`.

Nothing reaches the rooms. `h1` is tuned to channel 1 and the IPv6 channel. `h2` is an older box
that only speaks IGMP version 2, and it is tuned to channel 2. Both screens are blank. Your job: get
the channels to the boxes, stop the switch sending every channel to every room, and make channel
changes quick.

| Node | Role | Addresses |
|---|---|---|
| `tv` | head-end, always sending (16 kbit/s per channel) | eth1 `192.168.1.10/24`, `2001:db8:1::10/64` |
| `r1` | the television router (FRR); its own rendezvous point | lo `10.255.0.1`, `2001:db8:ffff::1`; eth1 `192.168.1.1/24`, `2001:db8:1::1/64` → tv; eth2 `192.168.2.1/24`, `2001:db8:2::1/64` → sw1 |
| `r2` | a second router on the guests' LAN (FRR) | eth1 `192.168.2.2/24`, `2001:db8:2::2/64` |
| `sw1` | the LAN switch (Linux bridge) | eth1 → r1, eth2 → r2, eth3 → h1, eth4 → h2 |
| `h1` | set-top box: channel 1 and the IPv6 channel | `192.168.2.10/24`, `2001:db8:2::10/64` |
| `h2` | older set-top box, IGMP version 2 only: channel 2 | `192.168.2.11/24`, `2001:db8:2::11/64` |

## Concepts for this lab

This section is the whole picture in one place; the Parts then take each piece slowly, on the
running lab. The reading lesson `mcast-reading-group-membership` has more background on multicast
addressing, Ethernet mapping, IGMP, MLD and switch snooping, but you don't need it to follow this
lab.

### Why multicast, and how group addresses work

**IPv4 groups.** In Internet Protocol (IP) version 4, multicast is `224.0.0.0/4`: `224.0.0.0` to
`239.255.255.255` (Request for Comments (RFC) 5771). Three blocks of it matter here:

| Block | What it is | Examples |
|---|---|---|
| `224.0.0.0/24` | the Local Network Control Block: link-local only, never routed | `224.0.0.1` all hosts, `224.0.0.2` all routers, `224.0.0.22` all IGMPv3 routers |
| `232.0.0.0/8` | reserved for Source-Specific Multicast (SSM) (RFC 4607) | — |
| `239.0.0.0/8` | administratively scoped: private groups for one organization (RFC 2365) | the hotel's channels, `239.1.1.1` and `239.1.1.2` |

**IPv6 groups.** Every IPv6 multicast address begins with `ff`. Two 4-bit fields follow: the
**flags** (`0 R P T`) and the **scope** (RFC 4291 §2.7). The scope says how far the group reaches:
`2` is link-local, `5` site-local, `e` global. So:

| Address | Meaning |
|---|---|
| `ff02::1` | all nodes on the link |
| `ff02::16` | all MLDv2 routers on the link |
| `ff05::2` | all routers in the site |
| `ff05::1:1` | the hotel's site-local IPv6 channel |

### From a group to an Ethernet address

A multicast group has no Address Resolution Protocol (ARP). Instead, the Ethernet MAC address is
computed straight from the group address (RFC 1112 §6.4, RFC 2464 §7):

- **IPv4:** `01:00:5e` plus the **low 23 bits** of the group. For `239.1.1.1` the low 23 bits are
  `01:01:01`, giving `01:00:5e:01:01:01`.
- **IPv6:** `33:33` plus the **low 32 bits** of the group (`ff05::1:1` → `33:33:00:01:00:01`).

The IPv4 rule drops 5 of the 28 bits that vary between groups, so **32 IPv4 groups share each
MAC**. `224.1.1.1`, `239.1.1.1` and `239.129.1.1` all map to `01:00:5e:01:01:01`. A host's Network
Interface Card (NIC) accepts all 32, and its IP stack drops the ones it did not join. Part 1 looks
at this on a box.

A computed address needs no lookup, and it lets the card discard most unwanted groups before the
processor sees them. The software check behind it was always part of the design: RFC 1112 noted that
many Ethernet cards of 1989 could filter only a small number of addresses ([RFC 1112 §7.4](https://www.rfc-editor.org/rfc/rfc1112.html#section-7.4)).

### IGMP: the router polls, the boxes answer

**The idea.** A router can't see which boxes on its LAN want which channel. So it asks the whole
LAN at once, and each box answers for itself. IGMP is that poll, and the router that asks is the
**querier**. Part 2 walks through one round.

**Why a poll?** A box that crashes, or whose cable is pulled, never says it has left. Asking again
and again, and forgetting whoever stays silent, handles that case with no special rule. The router
keeps one entry per group, not one per box: a single viewer is reason enough to send the channel,
and more viewers cost nothing extra ([RFC 1112 Appendix I](https://www.rfc-editor.org/rfc/rfc1112.html#page-12)).

**Three versions, three problems solved.** Version 1 (1989) had only the question and the answer, so
an unwanted channel ran on until several queries went unanswered. Version 2 (1997) added a leave
message and a standard querier election ([RFC 2236 §13](https://www.rfc-editor.org/rfc/rfc2236.html#section-13)). Version 3 (2002) lets a box name the sources
it wants ([RFC 3376 §1](https://www.rfc-editor.org/rfc/rfc3376.html#section-1)). The reading lesson tells that story in full.

**On the wire.** IGMP runs directly over IPv4 as **protocol 2**. Every message has a **Time to
Live (TTL) of 1** and carries the IPv4 **Router Alert** option (RFC 2113), so routers inspect every
message in the control plane, the router's own protocol processing.

```figure
type: header
title: "IGMPv3 Membership Query"
note: "Layout from RFC 3376 §4.1."
fields:
  - {name: "Type", bits: 8, value: "0x11", about: "Membership Query (always 0x11)"}
  - {name: "Max Resp Code", short: "Max Resp", bits: 8, highlight: true, about: "Maximum time hosts have to reply (in 1/10 s units, or floating-point if >= 128)"}
  - {name: "Checksum", bits: 16, about: "16-bit one's complement checksum over the entire IGMP message"}
  - {name: "Group Address", bits: 32, highlight: true, about: "0.0.0.0 for a General Query, or the target group for a Group-Specific Query"}
  - {name: "Reserved", short: "Resv", bits: 4, value: 0, about: "Zeroed on transmission, ignored on receipt"}
  - {name: "Suppress Router-Side Processing", short: "S", bits: 1, about: "1 tells other routers not to lower their timers for this query"}
  - {name: "Querier's Robustness Variable", short: "QRV", bits: 3, about: "2 in this lab: IGMP survives QRV − 1 lost packets, and the timers are built from it"}
  - {name: "Querier's Query Interval Code", short: "QQIC", bits: 8, about: "Encodes the Query Interval (30 s in this lab) for non-querier routers"}
  - {name: "Number of Sources", short: "Num Sources", bits: 16, about: "Count (N) of 32-bit source addresses that follow (0 for General Query)"}
  - {name: "Source Addresses", bytes: var, about: "N 32-bit IPv4 source addresses (empty for General or Group-Specific Queries)"}
```

**The messages.** This lab has boxes of both versions, IGMPv2 (RFC 2236) and IGMPv3 (RFC 3376):

| Message | Type | Sent to | Used by |
|---|---|---|---|
| General Query: "who wants anything?" | `0x11` | `224.0.0.1`, all hosts | routers |
| version 2 Membership Report | `0x16` | the group address itself | IGMPv2 hosts |
| Leave Group | `0x17` | `224.0.0.2`, all routers | IGMPv2 hosts |
| version 3 Membership Report | `0x22` | `224.0.0.22`, all IGMPv3 routers | IGMPv3 hosts |

**Version 3 records.** One version 3 report can list several groups, one *group record* each.
Every record has a filter mode:

- `INCLUDE` (`INCL`): only the listed sources;
- `EXCLUDE` (`EXCL`): every source except the listed ones.

So an any-source join is `EXCLUDE {}`, "exclude nobody", and leaving is `TO_IN {}`, "include
nobody". The record type says why the record was sent:

| Record types | Sent when |
|---|---|
| `IS_IN` / `IS_EX` | answering a query |
| `TO_IN` / `TO_EX` | changing filter mode (an any-source join is `TO_EX {}` or `IS_EX {}`) |
| `ALLOW` / `BLOCK` | adding or removing sources |

**Timers.** Every timer here is a compromise between noticing quickly that a box has gone and not
cutting off a box whose report was lost. Three settings drive most of them (RFC 3376 §8):

| Setting | Meaning | This lab |
|---|---|---|
| Query Interval (QI) | time between General Queries | `30 s` (default `125 s`) |
| Max Response Time (MRT) | how long a box may wait before it answers a query | `10 s` |
| Querier's Robustness Variable (QRV) | how many lost packets to plan for: IGMP survives QRV − 1 of them | `2` |

From those three, the router works out:

| Timer | Formula | Here | Seen in |
|---|---|---|---|
| Group Membership Interval (GMI): how long a group lives with no report | `(QRV × QI) + MRT` | `2 × 30 + 10 = 70 s` | Part 2 |
| Other Querier Present Interval (OQPI): how long a stood-down router waits before it takes over | `(QRV × QI) + (MRT / 2)` | `65 s` | Part 4 |
| Last Member Query Time (LMQT): the **leave latency** | Last Member Query Interval (LMQI) `1 s` × Last Member Query Count (LMQC) `2` | `2 s` | Part 4 |

During the LMQT the router sends Group-Specific Queries, to make sure no other host is still
watching before it stops a group.

A newer revision, RFC 9776 (March 2025), counts the MRT twice in the GMI, which would give 80 s here
([RFC 9776 §8.4](https://www.rfc-editor.org/rfc/rfc9776.html#section-8.4)). FRR in this lab uses the older formula, as its 70 s timers show.

**Querier election.** Only one router per LAN sends the queries: the one with the **lowest IPv4
address** (RFC 3376 §6.6.2). A router that hears a query from a lower address becomes a
non-querier (`other`) and runs the OQPI. If the querier goes silent until the OQPI runs out, the
non-querier takes over. Querying is a separate job from forwarding multicast. The rule needs no extra
message, since the query itself carries the address to compare, but it trusts the LAN: any
machine that queries from a lower address becomes the querier ([RFC 3376 §9.1](https://www.rfc-editor.org/rfc/rfc3376.html#section-9.1)).

### Snooping switches, and MLD for IPv6

**Snooping.** No host ever sends a frame *from* a multicast MAC, so a plain switch never learns
where a group's receivers are. It floods multicast out of every port. An **IGMP/MLD snooping**
switch listens in on the membership messages instead (RFC 4541). It builds a **Multicast Database
(MDB)** of which ports want which group, and sends each group only where it is wanted. Part 3 shows
how it learns those ports. Snooping needs an active querier: without periodic queries, hosts stop
reporting and the MDB entries age out.

The gain is bandwidth: links where nobody watches stay free. The cost is that a Layer 2 device now
depends on reading a Layer 3 conversation correctly. Vendors built snooping before anyone had
written down how it should behave, and RFC 4541 (May 2006) collected the advice afterwards
([RFC 4541 §1](https://www.rfc-editor.org/rfc/rfc4541.html#section-1)).

**MLD.** MLDv2 (RFC 3810) is IGMPv3 for IPv6. It is carried inside Internet Control Message Protocol
version 6 (ICMPv6):

- a **Query** is type `130`, sent to `ff02::1` or to the group;
- a **Report** is type `143`, sent to `ff02::16`;
- the **Hop Limit is 1**;
- every packet comes from the sender's **link-local (`fe80::`) address** (Part 5 has the one
  exception), which is also what querier election compares.

### Reading the `show` output in this lab

| Command | Column | Meaning |
|---|---|---|
| `show ip igmp interface` / `show ipv6 mld interface` | `State` | `up` when IGMP/MLD is active; `mtrc` in FRR when PIM is on but IGMP is off (socket open for multicast traceroute only) |
| | `Address` / `V` | Interface IPv4 (or IPv6 link-local) address and configured IGMP/MLD version |
| | `Querier` / `QuerierIp` | `local` if this router is the elected querier, `other` if it stood down, plus the active querier's IP |
| | `Query Timer` / `Uptime` | Countdown to the next General Query (`--:--:--` on a non-querier) and time since the interface came up |
| `show ip igmp groups` | `Mode` | `EXCL` (any source) or `INCL` (chosen sources) for an IGMPv3 group; Part 2 shows what a version 2 group looks like |
| | `Timer` / `Srcs` / `V` | Remaining `GMI` countdown before expiry, number of source entries (`1` for `*`), and the IGMP version the router runs for that group (`2` or `3`) |
| `bridge mdb show` | `port` / `grp` / `temp` | Switch port, snooped IPv4/IPv6 group, and `temp` (dynamically learned, ages out without fresh reports) |

## Part 1 — Groups and MAC addresses

### The idea

A group address names a channel, not a machine. A box that wants channel 1 doesn't ask `tv` for it;
it tells its own network card and its own router "I'm listening to `239.1.1.1`". Everything in this
lab is about those two conversations.

The first one happens inside the box. Ethernet delivers frames by destination MAC address, so the
card must know which multicast frames to let in. The group maps to a MAC address by a fixed rule,
with no ARP involved (RFC 1112 §6.4):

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

```show
title: Joining is two conversations, and only one has happened
text: Step through h1's application joining channel 1 before r1 runs IGMP.
tables:
  "h1: card accepts":
    columns: [MAC, why]
    rows:
      - ["01:00:5e:00:00:01", "224.0.0.1, every host"]
simulate:
  - caption: The application on h1 joins 239.1.1.1. The kernel computes 01:00:5e plus the low 23 bits and tells the card to let that MAC in.
    tables: {"h1: card accepts": {set: [["01:00:5e:01:01:01", "239.1.1.1, channel 1"]]}}
  - caption: It does the same for the IPv6 channel, ff05::1:1, using 33:33 plus the low 32 bits.
    tables: {"h1: card accepts": {set: [["33:33:00:01:00:01", "ff05::1:1, IPv6 channel"]]}}
  - caption: tv keeps sending channel 1, but r1 has no IGMP on eth2 and so knows of no member there. The stream stops at r1 and h1's card waits for frames that never come.
    send:
      - {path: [tv, r1], label: "channel 1", color: "#e8590c", pdu: {proto: IPv4 UDP, Source: 192.168.1.10, Destination: 239.1.1.1, Dst MAC: "01:00:5e:01:01:01"}}
      - {path: [r1, sw1], label: "channel 1", color: "#c92a2a", at: 1.2, drop: no member known on eth2}
```

```quiz
question: "h1's `ip maddr` lists `01:00:5e:01:01:01` and `239.1.1.1`, yet tcpdump on h1 sees nothing. Why?"
choices:
  - text: "Joining set up h1's own card; r1 hasn't heard about it, because IGMP is off on its LAN interface"
    correct: true
    why: "The card filter is the first conversation. The router only forwards a group onto a LAN once IGMP tells it someone there wants it."
  - text: "The MAC is wrong; 239.1.1.1 maps to 01:00:5e:ef:01:01"
    why: "Only the low 23 bits are copied, giving 01:00:5e:01:01:01, as h1 shows."
  - text: "h1 needs to send an ARP request for 239.1.1.1 first"
    why: "Groups have no ARP; the MAC is computed from the address."
```

```quiz
question: "Which IPv4 group shares a MAC address with channel 1, `239.1.1.1`?"
choices:
  - text: "`239.129.1.1`"
    correct: true
    why: "It differs only in the high bit of the second octet, one of the 5 bits the mapping drops, so both give 01:00:5e:01:01:01."
  - text: "`239.1.1.2`"
    why: "That's channel 2; its low 23 bits end in 02, so it maps to 01:00:5e:01:01:02."
  - text: "`ff05::1:1`"
    why: "IPv6 groups map under 33:33, a different MAC prefix altogether."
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
`224.0.0.1` (every host) and `ff02::1` (every node) are always there. The output above is trimmed
to those lines: yours also lists the interface header, the IPv6 solicited-node groups
(`ff02::1:ff…`, `33:33:ff:…`, see Part 5), `ff01::1`, and a few `01:80:c2:…` entries marked
`static`. Now check whether any frames for the two channels actually arrive:

```bash on:h1
timeout 5 tcpdump -ni eth1 dst 239.1.1.1
```

**Predict:** the box is listening and its card is ready. Will any frames for channel 1 arrive?

Nothing. The box is listening, but the router hasn't heard it.

<details class="deeper"><summary>Going deeper: 32 groups per MAC</summary>

An IPv4 group has 28 bits that vary, and the MAC keeps only 23 of them, so 32 groups share each MAC:
`224.1.1.1`, `239.1.1.1` and `239.129.1.1` all map to `01:00:5e:01:01:01`. A card tuned to one
lets in all 32, and the host's IP stack drops the ones it never joined. This is why operators
avoid picking groups that differ only in the high bits.

</details>

## Part 2 — Reports and queries: IGMP

### The idea

The second conversation is with the router. `r1` can't forward a channel onto the LAN until it knows
someone there wants it, and it has no way to ask the boxes one by one. IGMP solves this with a
simple poll: the router asks everyone at once, and each box answers for itself.

### How it works

1. **Query.** The querier sends a *general query* to `224.0.0.1`, every host, every query interval
   (125 s by default; this lab uses 30 s so you see it happen). It says "who wants anything?"
2. **Report.** Each box answers with a *membership report* listing its groups, after a random delay
   of up to the query's maximum response time (10 s), so a hundred boxes don't answer at once.
   IGMP version 3 reports go to `224.0.0.22`, the address every IGMP version 3 router listens on
   (RFC 3376 §4.2.14). A box that joins between queries sends a report straight away.
3. **Membership timer.** The router keeps each group for the *group membership interval*:
   robustness (2) × query interval + response time, 2 × 30 + 10 = 70 s here. Two missed reports in a
   row, and the group ages out (RFC 3376 §8.4).

Why does version 3 use one address for all reports, when version 2 sent each report to its own
group? In version 2 the other members were meant to overhear a report and skip their own. Version 3
dropped that, partly because many snooping switches hide one box's reports from the others anyway,
and a single address is easier for a switch to watch (RFC 3376 [Appendix A.2](https://www.rfc-editor.org/rfc/rfc3376.html#appendix-A.2) and [Appendix B](https://www.rfc-editor.org/rfc/rfc3376.html#appendix-B)).

**Predict:** `h2` only speaks IGMP version 2 and `r1` speaks version 3. Will `r1` learn `h2`'s
channel, and how will its table show the difference?

```show
title: A query, and the reports it brings back
text: Step through one round of the poll, or start the card and do Task 1 (r1–sw1 link, filter igmp) to see the real messages.
live:
  link: r1:eth2
  filter: igmp
  match: Query|Report|Leave
simulate:
  - caption: r1, the querier, sends a general query to 224.0.0.1, every host on the LAN. sw1 floods it to both boxes. It asks "who wants anything?" and gives them up to 10 seconds to answer.
    send:
      - {path: [r1, sw1, h1], label: "general query", color: "#1c7ed6", pdu: {proto: IGMPv3 Membership Query, Source IP: 192.168.2.1, Destination IP: 224.0.0.1, Group: 0.0.0.0, Max resp time: 10 s}, tag: [Destination IP, Max resp time]}
      - {path: [r1, sw1, h2], label: "general query", color: "#1c7ed6"}
  - caption: After a random delay, h1 answers with a version 3 report to 224.0.0.22, the address every IGMPv3 router listens on. Its record says "239.1.1.1, from any source".
    send:
      - {path: [h1, sw1, r1], label: "v3 report 239.1.1.1", color: "#2b8a3e", pdu: {proto: IGMPv3 Membership Report, Source IP: 192.168.2.10, Destination IP: 224.0.0.22, Record: "EXCLUDE {} 239.1.1.1"}, tag: [Record]}
  - caption: h2 is an older box. It understands the query, but answers in version 2, sent to the group itself, 239.1.1.2. r1 accepts it and remembers that this group has a version 2 member.
    send:
      - {path: [h2, sw1, r1], label: "v2 report 239.1.1.2", color: "#2b8a3e", pdu: {proto: IGMPv2 Membership Report, Source IP: 192.168.2.11, Destination IP: 239.1.1.2, Group: 239.1.1.2}, tag: [Group]}
  - caption: Now r1 knows someone on eth2 wants channel 1, so it forwards tv's stream for 239.1.1.1 onto the LAN. It keeps the group for 70 seconds unless the next report refreshes it.
    send:
      - {path: [tv, r1, sw1, h1], label: "channel 1", color: "#e8590c", pdu: {proto: UDP multicast, Source IP: 192.168.1.10, Destination IP: 239.1.1.1}, tag: [Destination IP]}
```

```show
title: The first poll, as tcpdump timed it
text: Step through the messages a capture on r1 eth2 saw right after Task 1.
simplifies: r1's own reports for 224.0.0.2 and 224.0.0.22 are left out; times count from r1's first query.
scene:
  type: ladder
  parties: [{h1: h1 (version 3)}, {r1: r1 asks (querier)}, {h2: h2 (version 2)}]
  from: "mcast-igmp-mld Task 1, tcpdump -tt -v igmp on r1 eth2, FRR 10.4.1"
simulate:
  - caption: "Three seconds after Task 1, r1 asks every host on the LAN which groups it wants: its first general query, to 224.0.0.1."
    send:
      - {from: r1, to: h1, label: "who wants what? (general query)", time: "0 s", pdu: {proto: IGMPv3 Query, Source: 192.168.2.1, Destination: 224.0.0.1, Group: 0.0.0.0}}
      - {from: r1, to: h2, label: "who wants what? (general query)", time: "0 s"}
  - caption: "Each box waits a random part of the 10 s response time. h1 answers after 3 s: it wants 239.1.1.1 from any source. That is a version 3 report to 224.0.0.22 that excludes no sources (is_ex)."
    send:
      - {from: h1, to: r1, label: "239.1.1.1, any source (v3 is_ex)", time: "+3.045 s", pdu: {proto: IGMPv3 Report, Source: 192.168.2.10, Destination: 224.0.0.22, Record: "is_ex, 0 sources", Group: 239.1.1.1}}
  - caption: "h2 answers after 6.4 s. Version 2 has no sources to name: the report just says \"I want 239.1.1.2\", sent to the group itself."
    send:
      - {from: h2, to: r1, label: "I want 239.1.1.2 (v2 report)", time: "+6.438 s", pdu: {proto: IGMPv2 Report, Source: 192.168.2.11, Destination: 239.1.1.2, Group: 239.1.1.2}}
  - caption: A new querier asks more often at first. Its second ask (startup query) comes 7 s after the first, and both boxes answer again.
    send:
      - {from: r1, to: h2, label: "second ask (startup query)", time: "+7.002 s"}
      - {from: h2, to: r1, label: "I want 239.1.1.2 (v2 report)", time: "+12.581 s", at: 0.4}
      - {from: h1, to: r1, label: "239.1.1.1, any source (v3)", time: "+15.141 s", at: 0.8}
  - caption: From then on r1 asks every 30 s (the query interval). h1's answer comes 0.24 s after this one.
    send:
      - {from: r1, to: h1, label: "who wants what? (general query)", time: "+37.003 s"}
      - {from: h1, to: r1, label: "239.1.1.1, any source (v3)", time: "+37.246 s", at: 0.4}
```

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
ios-xe:
  cmd: |
    ip multicast-routing
    interface GigabitEthernet0/0/2
     ip pim sparse-mode
     # PIM on an interface also turns on IGMP, version 2 by default
     ip igmp version 3
     ip igmp query-interval 30
    show ip igmp groups
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_igmp.html
junos:
  cmd: |
    set protocols igmp interface ge-0/0/2.0 version 3
    # query-interval sits under [edit protocols igmp]: it applies to every IGMP interface
    set protocols igmp query-interval 30
    show igmp group
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/query-interval-edit-protocols-igmp.html
sros:
  cmd: |
    /configure router "Base" igmp interface "to-lan" query-interval 30
    show router igmp group
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/books/md-cli-command-reference/router-router_0.html#d49485
```

Then run `timeout 5 tcpdump -ni eth1 dst 239.1.1.1` on `h1` again, or the **Watch channel 1 on h1
(5 s)** test in **Tests**.

### What happened

```text
Interface         State          Address  V  Querier          QuerierIp  Query Timer    Uptime
eth2                 up      192.168.2.1  3    local        192.168.2.1     00:00:25  00:00:12

Interface        Group           Mode Timer    Srcs V Uptime
eth2             239.1.1.2       ---- 00:00:59    1 2 00:00:10
eth2             239.1.1.1       EXCL 00:01:05    1 3 00:00:04
```

**Why so fast.** On start-up `r1` didn't wait a full 30 seconds. It sent two **startup queries**,
a quarter of the query interval apart (RFC 3376 §8.6–8.7). That is 7.5 s here, and FRR rounds it
down to whole seconds: its startup queries go 7 s apart (`timerStartupQueryInterval` 7 in
`show ip igmp interface eth2 json`).

Both boxes answered within the 10-second maximum response time, and `h1`'s channel now arrives at ten
packets a second.

**The interface.** In `show ip igmp interface`, `eth2` moved from `mtrc` (multicast traceroute
socket only) to `up`, version `3`. `Querier local` (`192.168.2.1`) means `r1` is the querier, and
`Query Timer` counts down to the next 30-second General Query.

**The groups.** In `show ip igmp groups`, `Timer` counts down from the GMI, 70 s. `Srcs` is `1`, the
wildcard `*`. The `Mode` and `V` columns answer the Predict:

| Group | Box | Reported in | `Mode` | `V` |
|---|---|---|---|---|
| `239.1.1.1` | `h1` | version 3 | `EXCL`: exclude nothing, so any source | `3` |
| `239.1.1.2` | `h2` | version 2 | `----`: version 2 has no filter mode | `2` |

So `r1` did learn `h2`'s channel. It runs `239.1.1.2`, and only that group, in version 2
compatibility mode, without downgrading `239.1.1.1` (RFC 3376 §7.3.2). The group stays in that mode
until the Older Version Host Present timer expires.

<details class="deeper"><summary>Going deeper: the host's side of IGMP on Linux</summary>

An application joins a group through its socket (`IP_ADD_MEMBERSHIP` for any source,
`IP_ADD_SOURCE_MEMBERSHIP` for one source), and the kernel does the rest: it programs the card's
MAC filter and sends the report. A socket that closes leaves its groups, so a crashed viewer stops
receiving without any cleanup.

The kernel speaks IGMP version 3 by default and falls back on its own when it hears an older query.
The per-interface setting `net.ipv4.conf.<interface>.force_igmp_version` pins one version, which is
one way to build an "old" box like `h2`. A join is reported at once and, in case that report is lost,
sent (robustness) times in all: version 3 repeats within 1 s, version 2 repeats within 10 s (the
`igmpv3_unsolicited_report_interval` and `igmpv2_unsolicited_report_interval` settings, in
milliseconds). `net.ipv4.igmp_max_memberships` (default 20) caps how many groups one socket may join.
`/proc/net/igmp` lists every group per interface with its reporter version.

</details>

```show
title: r1's group table, one IGMPv3 box and one IGMPv2 box
text: Step through what r1 learns once IGMP is on eth2.
simplifies: The two startup queries 7 s apart are drawn as one query.
tables:
  "r1: show ip igmp groups":
    columns: [group, mode, timer, V]
    rows: []
simulate:
  - caption: r1 becomes querier on eth2 and sends a General Query to 224.0.0.1, asking every box which groups it wants.
    send:
      - {path: [r1, sw1, h1], label: general query, color: "#1c7ed6", pdu: {proto: IGMPv3 Query, Source: 192.168.2.1, Destination: 224.0.0.1, Group: 0.0.0.0, Max Resp: 10 s, QRV: "2", QQIC: 30 s, TTL: "1"}}
      - {path: [r1, sw1, h2], label: general query, color: "#1c7ed6"}
  - caption: h1 answers in version 3, sent to 224.0.0.22, with an EXCLUDE record and no sources, meaning any source. r1 starts the group's timer at GMI, 70 s.
    send:
      - {path: [h1, sw1, r1], label: "v3 report 239.1.1.1", color: "#2b8a3e", pdu: {proto: IGMPv3 Report, Source: 192.168.2.10, Destination: 224.0.0.22, Record: IS_EX (2), Group: 239.1.1.1, Sources: none}}
    tables: {"r1: show ip igmp groups": {set: [[239.1.1.1, EXCL, 70 s, "3"]]}}
  - caption: h2 only knows version 2. Its report goes to the group address itself and carries no filter mode, so r1 keeps 239.1.1.2 in version 2 mode, and only that group.
    send:
      - {path: [h2, sw1, r1], label: "v2 report 239.1.1.2", color: "#2b8a3e", pdu: {proto: IGMPv2 Report, Type: "0x16", Source: 192.168.2.11, Destination: 239.1.1.2, Group: 239.1.1.2}}
    tables: {"r1: show ip igmp groups": {set: [[239.1.1.2, "----", 70 s, "2"]]}}
  - caption: r1 now forwards channel 1 and channel 2 onto eth2. Each report the next query brings resets its group's timer to 70 s.
    send:
      - {path: [tv, r1, sw1, h1], label: "channel 1", color: "#e8590c"}
      - {path: [tv, r1, sw1, h2], label: "channel 2", color: "#e8590c", at: 0.3}
  - caption: If a box goes silent for two queries in a row, its group's timer reaches zero and r1 stops forwarding it.
    tables: {"r1: show ip igmp groups": {set: [[239.1.1.2, "----", "0 s · removed", "2"]]}}
    ports: {r1:eth2: {text: channel 2 stopped, tone: warn}}
```

```show
title: show ip igmp groups, 12 s and 40 s after Task 1
text: Step through r1's tables as the reports come in and refresh.
simplifies: The Watermark lines are left out.
scene:
  - {type: terminal, host: r1, prompt: "r1#", from: "mcast-igmp-mld Task 1, vtysh on r1, FRR 10.4.1"}
  - type: table
tables:
  "what the columns say":
    columns: [group, box, filter mode, version]
    rows: []
simulate:
  - caption: Twelve seconds after Task 1 both groups are there. 239.1.1.1 is EXCL, exclude mode with nothing excluded, so any source, in version 3. 239.1.1.2 shows ---- and version 2, because h2's version 2 report has no filter mode.
    run:
      cmd: show ip igmp groups
      out: |
        Total IGMP groups: 2
        Interface        Group           Mode Timer    Srcs V Uptime
        eth2             239.1.1.1       EXCL 00:01:09    1 3 00:00:12
        eth2             239.1.1.2       ---- 00:01:06    1 2 00:00:09
      hl: {EXCL: ok, "----": warn}
    tables: {"what the columns say": {set: [[239.1.1.1, h1, EXCL (any source), "3"], [239.1.1.2, h2, "---- (none in v2)", "2"]]}}
  - caption: Thirty seconds on, the timers are back near 70 s. Each report resets its group to the time a group lives without one (the group membership interval).
    run:
      cmd: show ip igmp groups
      out: |
        eth2             239.1.1.1       EXCL 00:01:04    1 3 00:00:40
        eth2             239.1.1.2       ---- 00:01:09    1 2 00:00:37
      hl: {"00:01:04": info, "00:01:09": info}
  - caption: "Srcs 1 is one source entry, * for any source (the wildcard), and Fwd Y means yes: r1 forwards both groups onto eth2."
    run:
      cmd: show ip igmp sources
      out: |
        Interface        Group           Source          Timer Fwd Uptime
        eth2             239.1.1.1       *               01:02   Y 00:00:42
        eth2             239.1.1.2       *               01:07   Y 00:00:39
      hl: {"*               01:02   Y": ok, "*               01:07   Y": ok}
    mark: {"what the columns say": {239.1.1.1: ok, 239.1.1.2: ok}}
```

```quiz
question: "Why does `show ip igmp groups` show `----` and `V 2` for `239.1.1.2` but `EXCL` and `V 3` for `239.1.1.1`?"
choices:
  - text: "h2 reported 239.1.1.2 in IGMPv2, which has no filter mode, so r1 runs that one group in version 2 compatibility mode"
    correct: true
    why: "RFC 3376 tracks the oldest host version per group, so 239.1.1.1 keeps full IGMPv3 behavior."
  - text: "r1 dropped eth2 back to IGMPv2 when h2 answered"
    why: "The interface still shows version 3; only the group is downgraded."
  - text: "239.1.1.2 was configured statically"
    why: "Both groups were learned from reports; a static group would not count down a timer."
```

```quiz
question: "With a 30 s query interval, how long can a box stay silent before r1 drops its group?"
choices:
  - text: "About 70 s: the group membership interval, robustness 2 × 30 s + 10 s response time"
    correct: true
    why: "One lost report is tolerated; two queries in a row with no answer let the timer run out."
  - text: "30 s, one query interval"
    why: "The robustness variable of 2 means one missed report is forgiven."
  - text: "10 s, the maximum response time"
    why: "That is how long a box may wait before answering a single query, not how long the group lives."
```

## Part 3 — Only where it's wanted: IGMP snooping

### The idea

`r1` now sends both channels onto the LAN. A switch learns unicast MAC addresses from the source of
each frame, but no frame is ever *sent from* a group address, so a plain switch never learns where a
group's receivers are. It floods multicast out of every port, like broadcast. Run **Is channel 1
flooded to h2? (5 s)** in **Tests**: `h2` receives channel 1, which it never asked for. With a hundred
rooms and twenty high-definition channels, every room's cable would carry all twenty.

**Predict:** once `sw1` snoops, which of its ports should still get channel 1, and how does it find
the router's port, which never reports anything?

### How it works

**IGMP snooping** has the switch listen in on the IGMP that crosses it (RFC 4541):

- a port that sends a **report** for a group joins that group in the switch's *multicast database*;
- a port that sends **queries** (or PIM hellos, the messages PIM routers find each other with) leads to a
  router, a **router port**, and gets every
  group, since the router may need them all;
- a group's frames go out of its member ports and the router ports only.

The switch doesn't take part in IGMP; it eavesdrops. That's why snooping needs a querier on the
LAN: without queries, boxes stop reporting, and the switch's entries age out.

A snooping switch also has to be careful with what it overhears. It should pass reports on to router
ports only. If a version 2 box heard a neighbor's report for the same channel, it would stay quiet,
and the switch would never learn that this port wants the channel too ([RFC 4541 §2.1.1](https://www.rfc-editor.org/rfc/rfc4541.html#section-2.1.1)).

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

```show
title: Task 2 on sw1, and the database it builds
text: Step through Task 2's commands and what the bridge prints.
simplifies: "The ff02:: entries, IPv6 neighbor discovery groups, are filtered out as in the command."
scene:
  - {type: terminal, host: sw1, prompt: "#", from: "mcast-igmp-mld Task 2, bridge on sw1 (output above)"}
  - type: table
tables:
  "sw1 multicast database":
    columns: [entry, port, kind]
    rows: []
simulate:
  - caption: "Snooping goes on: the switch now listens in on IGMP. It learns nothing until r1's next query and the reports it brings, up to 30 s later."
    run: {cmd: ip link set br0 type bridge mcast_snooping 1}
  - caption: h1's report for channel 1 came in on eth3, so 239.1.1.1 now leaves sw1 by eth3 only.
    run:
      cmd: bridge mdb show | grep -v ff02
      out: dev br0 port eth3 grp 239.1.1.1 temp
      hl: {port eth3 grp 239.1.1.1: ok}
    tables: {"sw1 multicast database": {set: [[239.1.1.1, eth3, learned (temp)]]}}
  - caption: h2's report on eth4 adds channel 2. temp means learned, not configured, so the entry expires unless the next report refreshes it.
    run:
      out: dev br0 port eth4 grp 239.1.1.2 temp
      hl: {port eth4 grp 239.1.1.2: ok, temp: info}
    tables: {"sw1 multicast database": {set: [[239.1.1.2, eth4, learned (temp)]]}}
  - caption: "r1 never reports, but its queries arrive on eth1, so the bridge marks eth1 a router port: the way to a router. It gets every group."
    run:
      cmd: bridge -d mdb show | grep router
      out: "router ports on br0: eth1"
      hl: {eth1: info}
    tables: {"sw1 multicast database": {set: [[router port, eth1, from queries]]}}
```

**Task 2.** Turn on IGMP snooping on `sw1`. Then wait for `r1`'s next query (up to 30 seconds) and
look at what the switch has learned:

```bash on:sw1
ip link set br0 type bridge mcast_snooping 1
sleep 40
bridge mdb show | grep -v ff02
bridge -d mdb show | grep router
```

Run **Is channel 1 flooded to h2? (5 s)** again.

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

<details class="deeper"><summary>Going deeper: the Linux bridge keeps its own timers</summary>

The bridge doesn't read `r1`'s timers; it ages its database with its own settings (`ip-link(8)`,
values in hundredths of a second). The defaults are the RFC defaults for a 125 s query interval:
`mcast_membership_interval` 26000 (260 s) for a group entry, `mcast_querier_interval` 25500 (255 s)
for "a querier exists", and `mcast_last_member_count` 2 with `mcast_last_member_interval` 100 (1 s).
So with this lab's 30 s queries, a box that vanishes without leaving stays in `sw1`'s table for up
to 260 s, while `r1` drops its group after 70 s.

Router ports are learned from queries and, on recent kernels, from PIM hellos and Multicast Router
Discovery messages. Each port's `multicast_router` setting overrides that: 0 never a router port, 1
learned (the default), 2 always a router port. Fixing the port towards a router that rarely queries
keeps its traffic flowing however the timers line up.

</details>

```show
title: What snooping does when nobody queries
text: Step through sw1's multicast database after r1 and r2 both stop querying.
simplifies: Bridge aging is folded into one step; the real timer is a few minutes.
tables:
  "sw1: multicast database":
    columns: [group, ports]
    rows:
      - [239.1.1.1, eth3]
      - [239.1.1.2, eth4]
start:
  ports: {sw1:eth1: {text: router port, tone: info}}
simulate:
  - caption: Snooping works. Channel 1 leaves sw1 on egress interface eth3 only.
    send:
      - {path: [r1, sw1, h1], label: "channel 1", color: "#e8590c"}
  - caption: No more queries arrive on the LAN, so neither box has a reason to report again.
    ports: {sw1:eth1: {text: no queries, tone: warn}}
  - caption: With no fresh reports the temp entries age out. sw1 no longer knows h1 wants channel 1, and the screen goes blank minutes after it worked.
    tables: {"sw1: multicast database": {del: [239.1.1.1, 239.1.1.2]}}
    send:
      - {path: [r1, sw1, h1], label: "channel 1", color: "#c92a2a", drop: no member port}
```

```quiz
question: "After Task 2, how did sw1 learn that eth1 is a router port, when r1 never sends a report?"
choices:
  - text: "r1's general queries arrive on ingress interface eth1, and a port that carries queries leads to a router"
    correct: true
    why: "Snooping marks query (or PIM hello) ports as router ports and sends them every group."
  - text: "It learned r1's MAC address from a frame on eth1"
    why: "Unicast MAC learning says where r1 is, not that it is a multicast router."
  - text: "Router ports have to be configured by hand"
    why: "They can be, but here the bridge learned eth1 from the queries."
```

```quiz
question: "Why does snooping on sw1 depend on a querier, even though sw1 never sends IGMP?"
choices:
  - text: "Its entries are temp; only reports refresh them, and boxes only report regularly when queried"
    correct: true
    why: "Without queries the MDB ages out and the switch can no longer send a group to its members."
  - text: "The querier sends sw1 its forwarding table"
    why: "Queries carry no port information; sw1 builds its table from the reports it overhears."
  - text: "sw1 forwards multicast only to the querier"
    why: "It forwards to the router ports and to the member ports learned from reports."
```

## Part 4 — Two routers, one querier, and leaving

### The idea

`r2` also sits on this LAN. If both routers queried, every box would answer twice as often for
nothing. So IGMP routers elect one querier: **the lowest IP address wins**, and the others stay
quiet but keep listening (RFC 3376 §6.6.2). A non-querier still builds its group table from the
reports, so it's ready to take over.

Version 1 of IGMP had no such rule. It left the choice to the multicast routing protocol, and since
different protocols chose differently, a LAN could end up with more than one querier. Version 2
moved the election into IGMP ([RFC 2236 §13](https://www.rfc-editor.org/rfc/rfc2236.html#section-13)).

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
ios-xe:
  cmd: show ip igmp interface
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-15/configuration_guide/ip_mcast_rtng/b_1715_ip_mcast_rtng_9300_cg/configuring_basic_ip___multicast_routing.html
junos:
  cmd: show igmp interface
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-igmp-interface.html
sros:
  cmd: show router igmp interface
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/cli-books/clear-monitor-show-tools-commands/cmst-i-commands.html#ai9j784k68
```

### What happened

```text
Interface         State          Address  V  Querier          QuerierIp  Query Timer    Uptime
eth1                 up      192.168.2.2  3    other        192.168.2.1     --:--:--  00:00:15
```

`r2` started as querier, as every router does, then heard `r1`'s query from a lower address and
stood down. That takes until `r1`'s next query, up to 30 seconds: run `show ip igmp interface` again
if `r2` still says `local`. It now runs the *other querier present* timer: 2 × 30 + 10/2 = 65 s
(RFC 3376 §8.5). Every query from `r1` restarts it. If it ever runs out, `r2` takes over.

```show
title: r1 and r2 elect a querier
text: Step through Task 3 and the cable pull that follows.
simplifies: The 65 s other querier present interval is folded into one step.
start:
  ports: {r1:eth2: {text: Querier, tone: ok}}
simulate:
  - caption: IGMP comes up on r2. Like every router it starts as querier and sends a General Query.
    send:
      - {path: [r2, sw1, h1], label: "query from .2", color: "#1c7ed6", pdu: {proto: IGMPv3 Query, Source: 192.168.2.2, Destination: 224.0.0.1, Group: 0.0.0.0}}
    ports: {r2:eth1: {text: Querier, tone: info}}
  - caption: r1's next query arrives on r2's eth1 with a lower source address, 192.168.2.1. r2 stands down to other and starts its 65 s timer.
    send:
      - {path: [r1, sw1, r2], label: "query from .1", color: "#1c7ed6", pdu: {proto: IGMPv3 Query, Source: 192.168.2.1, Destination: 224.0.0.1, QQIC: 30 s}}
    ports: {r2:eth1: {text: other · 65 s, tone: muted}}
  - caption: r2 still hears every report, so its own group table stays current while it waits.
    send:
      - {path: [h1, sw1, r2], label: "v3 report", color: "#2b8a3e"}
  - caption: r1's LAN cable is pulled. No query arrives for 65 s, r2's timer runs out and it becomes querier, though only r1 runs PIM and can bring a channel in.
    links: {r1:eth2: down}
    ports: {r2:eth1: {text: local · Querier, tone: ok}}
    send:
      - {path: [r2, sw1, h1], label: "query from .2", color: "#1c7ed6"}
```

```show
title: The election, as the capture timed it
text: Step through Task 3 as tcpdump on sw1's port to r2 saw it, with r2's own view.
simplifies: Reports are left out; times count from Task 3's config reaching r2.
scene:
  - type: ladder
    parties: [{r1: r1 192.168.2.1}, {r2: r2 192.168.2.2}]
    from: "mcast-igmp-mld Task 3, tcpdump on sw1 eth2 and vtysh on r2, FRR 10.4.1"
  - {type: terminal, host: r2, prompt: "r2#", from: "mcast-igmp-mld Task 3, vtysh on r2, FRR 10.4.1"}
simulate:
  - caption: r2 starts as the one who asks (querier), as every router does, and sends a startup query.
    send:
      - {from: r2, to: r1, label: "query from .2", time: "+3.1 s", pdu: {proto: IGMPv3 Query, Source: 192.168.2.2, Destination: 224.0.0.1}}
    run:
      cmd: show ip igmp interface
      out: |
        Interface         State          Address  V  Querier          QuerierIp  Query Timer    Uptime
        eth1                 up      192.168.2.2  3    local        192.168.2.2     00:00:02  00:00:05
      hl: {local: info}
  - caption: Its second startup query goes 7 s later. r1's regular query arrives 70 ms after it from a lower address, and r2 stands down.
    send:
      - {from: r2, to: r1, label: "query from .2", time: "+10.13 s"}
      - {from: r1, to: r2, label: "query from .1", time: "+10.20 s", at: 0.4, pdu: {proto: IGMPv3 Query, Source: 192.168.2.1, Destination: 224.0.0.1}}
  - caption: "r2 now says other: another router asks, r1 (QuerierIp). It sends no more queries but keeps its own group table from the reports."
    run:
      cmd: show ip igmp interface
      out: "eth1                 up      192.168.2.2  3    other        192.168.2.1     --:--:--  00:00:39"
      hl: {other        192.168.2.1: ok}
  - caption: Each of r1's queries, every 30 s, restarts r2's timer for how long it trusts r1 to keep asking (other querier present interval), 65 s here.
    send:
      - {from: r1, to: r2, label: "query from .1", time: "+40.20 s"}
```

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

<details class="deeper"><summary>Going deeper: querier, designated router and forwarder are three roles</summary>

On a LAN with several multicast routers, three separate choices decide who does what:

| Role | Chosen by | Rule | Job |
|---|---|---|---|
| IGMP or MLD querier | IGMP or MLD | lowest address | sends queries so hosts keep reporting |
| PIM designated router (DR) | PIM hellos | highest DR priority, then highest address | sends PIM joins upstream for the hosts' groups |
| forwarder for a group | PIM assert | best route back to the source or RP | the only router that copies the group onto the LAN |

All three routers keep group tables from the reports, so each can take over its role. They are often
different routers: with default priorities, the lowest address queries and the highest address is
the DR. Here only `r1` runs PIM, so it is DR and forwarder for every group, and `r2` can only query.
If two routers ever both forward a group onto the same LAN, each sees the other's copy arrive on its
outgoing interface, and a PIM assert exchange (RFC 7761 §4.6) picks one.

</details>

### Leaving, and leave latency

When a box changes channel, it leaves the old group. The router can't stop the stream at once:
another box on the LAN may still watch it. So it asks about that one group with a *group-specific
query*. It asks *last member query count* times (2), *last member query interval* apart (1 s), and
stops only if nobody answers. That's two seconds of a channel nobody watches on every change
(RFC 3376 §6.4.2, §8.8–8.10).

It asks twice because the count follows the robustness setting: one lost packet shouldn't cut a
viewer off. The two seconds buy certainty. A leave sent by mistake, or forged, costs a few packets but
never a channel someone is watching ([RFC 2236 §10](https://www.rfc-editor.org/rfc/rfc2236.html#section-10)).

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
23.533 192.168.2.11 > 224.0.0.2: igmp leave 239.1.1.1
23.533 192.168.2.1 > 239.1.1.1: igmp query v3 [max resp time 1.0s] [gaddr 239.1.1.1, 1 source(s)]
23.533 192.168.2.2 > 239.1.1.1: igmp query v3 [max resp time 1.0s] [gaddr 239.1.1.1, 1 source(s)]
23.533 192.168.2.1 > 239.1.1.1: igmp query v3 [max resp time 1.0s] [gaddr 239.1.1.1]
23.533 192.168.2.2 > 239.1.1.1: igmp query v3 [max resp time 1.0s] [gaddr 239.1.1.1]
23.743 192.168.2.10 > 224.0.0.22: igmp v3 report, 1 group record(s)
24.533 192.168.2.1 > 239.1.1.1: igmp query v3 [max resp time 1.0s] [gaddr 239.1.1.1]
24.533 192.168.2.2 > 239.1.1.1: igmp query v3 [max resp time 1.0s] [gaddr 239.1.1.1]
24.767 192.168.2.10 > 224.0.0.22: igmp v3 report, 1 group record(s)
25.534 192.168.2.2 > 239.1.1.1: igmp query v3 [max resp time 1.0s] [gaddr 239.1.1.1]
25.534 192.168.2.1 > 239.1.1.1: igmp query v3 [max resp time 1.0s] [gaddr 239.1.1.1]
25.593 192.168.2.10 > 224.0.0.22: igmp v3 report, 1 group record(s)
```

(Seconds trimmed to the minute; `h2`'s join reports come before the leave.) Read it line by line:

1. `h2` speaks version 2, so it sends an explicit *leave* to `224.0.0.2`, all routers.
2. `r1` asks about that one group straight away, then again a second and two seconds later. In our
   runs FRR sent three group-specific queries (`[gaddr 239.1.1.1]`). With the first it also sent
   one group-and-source-specific query (`1 source(s)`).
3. `h1` is still watching channel 1, so it answers each time, and channel 1 stays.

When nobody answers, FRR stops after two rounds. We joined and left a group that only `h2` watched:
`r1` queried at 0 and 1 s, and the group left `show ip igmp groups` about 2 s after the leave.

A version 3 box doesn't send a separate leave message. Its report says "change to include no
sources" for the group, which means the same.

```show
title: h2 leaves channel 1 while h1 still watches
text: Step through the capture above.
simplifies: FRR's extra group-specific query from r2 is left out (see Implementation notes).
tables:
  "r1: 239.1.1.1":
    columns: [field, value]
    rows:
      - [timer, 70 s]
simulate:
  - caption: h2 speaks version 2, so it sends an explicit Leave to 224.0.0.2, all routers.
    send:
      - {path: [h2, sw1, r1], label: "leave 239.1.1.1", color: "#c92a2a", pdu: {proto: IGMPv2 Leave, Type: "0x17", Source: 192.168.2.11, Destination: 224.0.0.2, Group: 239.1.1.1}}
  - caption: r1 can't tell whether anyone else still watches. It lowers the timer to 2 s and sends a group-specific query to 239.1.1.1 with a 1 s response time.
    send:
      - {path: [r1, sw1, h1], label: "anyone for 239.1.1.1", color: "#1c7ed6", pdu: {proto: IGMPv3 Query, Source: 192.168.2.1, Destination: 239.1.1.1, Group: 239.1.1.1, Max Resp: 1 s}}
    tables: {"r1: 239.1.1.1": {set: [[timer, LMQT 2 s]]}}
  - caption: h1 still watches channel 1 and reports. The timer goes back to 70 s and the channel never stops.
    send:
      - {path: [h1, sw1, r1], label: "v3 report", color: "#2b8a3e", pdu: {proto: IGMPv3 Report, Source: 192.168.2.10, Destination: 224.0.0.22, Record: IS_EX (2), Group: 239.1.1.1}}
    tables: {"r1: 239.1.1.1": {set: [[timer, 70 s]]}}
  - caption: Had nobody answered, r1 would query once more a second later and stop forwarding after 2 s in all, the leave latency.
    ports: {r1:eth2: {text: "2 × 1 s", tone: info}}
```

```show
title: The leave, as the capture timed it
text: Step through the capture above, h2 leaving channel 1 while h1 still watches.
simplifies: r2's copy of each query is left out (see Implementation notes); times are seconds after the minute, as above.
scene:
  type: ladder
  parties: [{h2: h2 192.168.2.11}, {r1: r1 192.168.2.1}, {h1: h1 192.168.2.10}]
  from: "mcast-igmp-mld Part 4, tcpdump on the r1–sw1 link (output above)"
simulate:
  - caption: "h2 speaks version 2, so it says it is leaving: an explicit leave to 224.0.0.2, all routers."
    send:
      - {from: h2, to: r1, label: "I'm leaving 239.1.1.1 (leave)", time: "23.533", pdu: {proto: IGMPv2 Leave, Source: 192.168.2.11, Destination: 224.0.0.2, Group: 239.1.1.1}}
  - caption: "In the same millisecond r1 asks if anyone else still wants that one group (group-specific queries): first with one source named, then for the whole group, each allowing 1.0 s for an answer."
    send:
      - {from: r1, to: h1, label: "still want 239.1.1.1? (1 source)", time: "23.533", pdu: {proto: IGMPv3 Query, Source: 192.168.2.1, Destination: 239.1.1.1, Max resp time: 1.0 s, Sources: "1"}}
      - {from: r1, to: h1, label: "anyone still want 239.1.1.1?", time: "23.533", at: 0.4, pdu: {proto: IGMPv3 Query, Source: 192.168.2.1, Destination: 239.1.1.1, Max resp time: 1.0 s}}
  - caption: 0.21 s later, h1, which still watches channel 1, answers with a version 3 report.
    send:
      - {from: h1, to: r1, label: "yes, still watching (v3 report)", time: "23.743", pdu: {proto: IGMPv3 Report, Source: 192.168.2.10, Destination: 224.0.0.22, Records: "1"}}
  - caption: r1 asks twice more, a second apart, and h1 answers each time. Channel 1 stays on the LAN.
    send:
      - {from: r1, to: h1, label: "anyone still want 239.1.1.1?", time: "24.533"}
      - {from: h1, to: r1, label: "yes (v3 report)", time: "24.767", at: 0.4}
      - {from: r1, to: h1, label: "anyone still want 239.1.1.1?", time: "25.534", at: 0.8}
      - {from: h1, to: r1, label: "yes (v3 report)", time: "25.593", at: 1.2}
    mark: {r1: {text: keeps forwarding, tone: ok}}
```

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

```vendors
junos:
  cmd: |
    # seconds: 0.1 to 0.9, then whole seconds from 1; set for all IGMP interfaces
    set protocols igmp query-last-member-interval 0.3
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/query-last-member-interval-edit-protocols-igmp.html
```

### What happened

`show ip igmp interface eth2 json` (JavaScript Object Notation output) reports
`"timerLastMemberQueryMsec":600`: two queries 0.3 seconds apart. The plain view rounds it to `0s`.
A box now has 0.3 seconds to answer each one. Make it too short, and a slow or busy box misses
both, and the router cuts a channel someone is still watching.
Some routers offer *immediate leave* instead, which stops at the first leave with no question
asked; it's only safe when each port has one receiver.

```show
title: Shortening the last member query interval
text: Step through the last viewer leaving a group, before and after Task 4.
simplifies: The group is 239.1.1.9, which only h2 joined for 5 s; times count from h2's leave.
scene:
  type: lanes
  lanes: [{def: default 1 s}, {tun: after Task 4}]
  slots: [{leave: leave}, {q0: at once}, {q300: "+300 ms"}, {q1000: "+1000 ms"}, {timer: group timer}]
  from: "mcast-igmp-mld Tasks 1 and 4, tcpdump and vtysh on r1, FRR 10.4.1"
simulate:
  - caption: With the default settings, h2 sends a version 2 leave for 239.1.1.9, the group only it had joined.
    pins: {now: leave}
    mark: {def.leave: {text: "leave 239.1.1.9", tone: warn}}
  - caption: Within 2 ms r1 asks about the group twice, once with a source named and once without, each allowing 1.0 s for an answer. The group's timer drops from 66 s to the 2 s leave time (RFC 3376 §6.4.2); the lab's output showed 0:01 a moment later.
    pins: {now: q0}
    mark: {def.q0: {text: "2 queries, 1.0 s", tone: info}, def.timer: {text: "1:06 to 0:01", tone: warn}}
  - caption: Nobody answers, so one second later r1 asks again, the second round. Then it stops forwarding the group.
    pins: {now: q1000}
    mark: {def.q1000: {text: "2 queries, 1.0 s", tone: info}}
  - caption: After Task 4, r1 waits 600 ms in all after a leave (timerLastMemberQueryMsec 600). The same leave draws one group query allowing 0.3 s, and the timer goes straight to 0.
    pins: {now: q0}
    mark: {tun.leave: {text: "leave 239.1.1.9", tone: warn}, tun.q0: {text: "1 query, 0.3 s", tone: info}, tun.timer: {text: "1:05 to 0:00", tone: ok}}
  - caption: The second round comes 300 ms later, and the channel stops. A box that needs more than 0.3 s to answer would now lose a channel it still watches.
    pins: {now: q300}
    mark: {tun.q300: {text: "1 query, 0.3 s", tone: info}}
```

```quiz
question: "r1 is `192.168.2.1` and r2 is `192.168.2.2`. Which router queries the LAN, and which forwards the channels?"
choices:
  - text: "r1 does both: it has the lower address, and it is the only router running PIM"
    correct: true
    why: "Querier election and forwarding are separate jobs. Here they happen to land on the same router."
  - text: "r2 queries, because the last router to start wins"
    why: "Election compares addresses: the lowest IPv4 address wins."
  - text: "Whichever router queries also forwards"
    why: "When r1's cable is pulled, r2 queries but can't forward a single channel."
```

```quiz
question: "h2 leaves channel 1 while h1 still watches it. What does r1 do?"
choices:
  - text: "It sends a group-specific query for 239.1.1.1; h1 answers, so the channel keeps flowing"
    correct: true
    why: "The router can't see which box is which, so it asks whether anyone else still wants the group before it stops."
  - text: "It stops channel 1 at once"
    why: "That is immediate leave, safe only when each port has one receiver."
  - text: "It waits for the 70 s group timer to expire"
    why: "A leave triggers the faster last-member queries, 2 s by default."
```

```quiz
question: "Why not set the last member query interval as low as possible?"
choices:
  - text: "A box that can't answer within the interval misses both queries, and the router cuts a channel it is watching"
    correct: true
    why: "Faster channel changes trade against tolerance for slow or busy boxes."
  - text: "The router can't send queries that fast"
    why: "Sending is cheap; the limit is how quickly the boxes answer."
  - text: "It also shortens the general query interval"
    why: "The two are separate timers; Task 4 changes only the last-member one."
```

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

There is one exception. While a box is still checking that its own link-local address is free, it
has to join a group for that very check, so it may report from the all-zeros address. Routers ignore
such a report, and the box sends it again once the address is ready ([RFC 3810 §5.2.13](https://www.rfc-editor.org/rfc/rfc3810.html#section-5.2.13)).

**Predict:** `h1` asked for one IPv6 channel. Will `r1`'s MLD group list hold only `ff05::1:1`, or
more? Who else on the LAN joins IPv6 groups without anyone asking?

```show
title: MLD on the guests' LAN
text: Step through MLD on the guests' LAN, or start the card and do Task 5 (r1–sw1 link, ICMPv6 MLD) to see the real messages.
live:
  link: r1:eth2
  filter: ip6 dst ff02::16 or ip6 dst ff02::1
  match: Listener
simulate:
  - caption: "r1 sends a general query to ff02::1, every node on the link. It sends it from its link-local fe80:: address, not its global 2001:db8:2::1, which is why the querier shows a link-local address."
    send:
      - {path: [r1, sw1, h1], label: "MLD query (fe80::)", color: "#1c7ed6", pdu: {proto: MLDv2 Query (ICMPv6 130), Source IP: "fe80:: (r1 eth2)", Destination IP: "ff02::1", Group: "::"}, tag: [Source IP]}
  - caption: "h1 answers with an MLD version 2 report, ICMPv6 type 143, sent to ff02::16, every MLDv2 router. Its record asks for the IPv6 channel ff05::1:1."
    send:
      - {path: [h1, sw1, r1], label: "MLDv2 report ff05::1:1", color: "#2b8a3e", pdu: {proto: MLDv2 Report (ICMPv6 143), Source IP: "fe80:: (h1 eth1)", Destination IP: "ff02::16", Record: "EXCLUDE {} ff05::1:1"}, tag: [Record]}
  - caption: "r1 now forwards tv's IPv6 stream for ff05::1:1 onto the LAN, the same way IGMP brought channel 1."
    send:
      - {path: [tv, r1, sw1, h1], label: "IPv6 channel", color: "#e8590c", pdu: {proto: UDP multicast, Source IP: "2001:db8:1::10", Destination IP: "ff05::1:1"}, tag: [Destination IP]}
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
ios-xe:
  cmd: |
    # turns on PIM and MLD on every IPv6 interface
    ipv6 multicast-routing
    interface GigabitEthernet0/0/2
     ipv6 mld query-interval 30
    show ipv6 mld groups
  doc: https://www.cisco.com/c/en/us/td/docs/routers/ios/config/17-x/ip-multicast/b-ip-multicast/m_ipv6-mcast-mld-xe.html
junos:
  cmd: |
    set protocols mld interface ge-0/0/2.0
    set protocols mld query-interval 30
    show mld group
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/query-interval-edit-protocols-mld.html
sros:
  cmd: |
    /configure router "Base" mld interface "to-lan" query-interval 30
    show router mld group
  doc: https://documentation.nokia.com/sr/26-3/7750-sr/books/md-cli-command-reference/router-router_0.html#d50478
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
onto the LAN.

Your group list is longer than the one above. It also has a row for each link-scope `ff02::` group
that the hosts and routers on the LAN joined (solicited-node addresses and others, see the fold
below). The two to read are `ff05::2` and `ff05::1:1`. `ff05::2` is "all routers in the site",
joined by `r1` itself.

On `sw1`, `bridge mdb show` now has `ff05::1:1` on `eth3`: the same snooping, driven by MLD instead
of IGMP.

<details class="deeper"><summary>Going deeper: MLD version 1, and the groups every IPv6 host joins</summary>

MLD version 1 (RFC 2710) is the IPv6 copy of IGMP version 2. It has a query (ICMPv6 type 130), a
report sent to the group (131) and a **Done** message to `ff02::2` (132), with no source lists. MLD
version 2 keeps type 130 for its longer query and adds the type 143 report. One MLD version 1 host
puts its group into "any source" mode, just as `h2` did for IGMP.

Every IPv6 host joins at least two groups without any application asking: `ff02::1` and one
**solicited-node** group per unicast address, `ff02::1:ff` followed by the low 24 bits of that
address. Neighbor discovery sends its address lookups there, so the `ff02::1:ff…` entries in
`bridge mdb show` are what keep IPv6 working through a snooping switch. On Linux,
`net.ipv6.conf.<interface>.force_mld_version` pins MLD version 1 or 2, like `force_igmp_version`
for IPv4.

</details>

```show
title: r1 becomes MLD querier from its link-local address
text: Step through Task 5 on the guests' LAN.
simplifies: r2 has no MLD here, so there is no election to lose.
simulate:
  - caption: MLD comes up on r1's eth2. Its query is ICMPv6 type 130, sent from its link-local address to ff02::1 with Hop Limit 1.
    send:
      - {path: [r1, sw1, h1], label: "MLD query", color: "#1c7ed6", pdu: {proto: MLDv2 Query, Type: "130", Source: "fe80::a8c1:abff:fe48:db1e", Destination: "ff02::1", Hop Limit: "1", Max Resp: 10 s}}
    ports: {r1:eth2: {text: local · Querier, tone: ok}}
  - caption: h1 answers with an MLDv2 report, ICMPv6 type 143, sent to ff02::16, all MLDv2 routers, also from its link-local address.
    send:
      - {path: [h1, sw1, r1], label: "report ff05::1:1", color: "#2b8a3e", pdu: {proto: MLDv2 Report, Type: "143", Destination: "ff02::16", Record: IS_EX (2), Group: "ff05::1:1", Hop Limit: "1"}}
  - caption: sw1 snoops the MLD report the same way it snoops IGMP and adds ff05::1:1 on eth3. The IPv6 channel goes to h1 only.
    send:
      - {path: [tv, r1, sw1, h1], label: "IPv6 channel", color: "#e8590c", pdu: {proto: IPv6 UDP, Source: "2001:db8:1::10", Destination: "ff05::1:1", Dst MAC: "33:33:00:01:00:01"}}
    ports: {sw1:eth3: {text: "ff05::1:1", tone: ok}}
```

```quiz
question: "Which address does r1 show as the MLD querier, and why?"
choices:
  - text: "Its link-local fe80:: address, because a router sends its MLD queries from its link-local address"
    correct: true
    why: "MLD must work before a host has a global address, so election compares link-local addresses."
  - text: "Its global address, 2001:db8:2::1"
    why: "Global addresses play no part in MLD; queries come from fe80::."
  - text: "ff02::16"
    why: "That is the destination of MLDv2 reports, all MLDv2 routers, not a router's own address."
```

```quiz
question: "How does MLDv2 differ from IGMPv3?"
choices:
  - text: "Only in packaging: it rides in ICMPv6 (query 130, report 143) and reports go to ff02::16"
    correct: true
    why: "Queries, reports, source lists and timers work the same way."
  - text: "MLDv2 has no source filtering"
    why: "MLDv2 has the same INCLUDE and EXCLUDE records as IGMPv3."
  - text: "MLDv2 needs a separate snooping switch"
    why: "sw1, a Linux bridge, snoops both and puts ff05::1:1 in the same database."
```

## Implementation notes

- **Non-queriers send group-specific queries in FRR.** In the leave capture, `r2` (`192.168.2.2`)
  sends a group-specific query next to `r1`'s, although it is not the querier. RFC 3376 §6.6.2
  says a router that hears a lower address ceases to send queries, so the job is the querier's alone.
  Hosts just answer twice; nothing breaks.
- **`mtrc` interfaces.** FRR's `show ip igmp interface` lists every PIM interface, with state
  `mtrc` where IGMP is off: `pimd` keeps a socket there for multicast traceroute only.
- **`Last Member Query Time` in seconds.** The plain view rounds the total leave time down to whole
  seconds (`0s` for 0.6 s); the JSON view has milliseconds.
- **The Linux bridge snoops by IP group,** not by MAC, so groups that share a MAC (Part 1) still go
  only to their own members. Many hardware switches snoop by MAC and can't tell those 32 groups
  apart.
- **Two bridge settings this lab leaves alone.** `mcast_querier 1` makes the bridge itself a
  querier for LANs with no router, and per-port `mcast_fast_leave` is immediate leave on the switch.

## Summary

- Joining a group is two conversations: the box tells its own card which MAC address to accept, and tells the router which group it wants. Until you turned IGMP on, only the first had happened and the screens stayed blank.
- The querier asks the whole LAN, and each box answers after a random delay. You saw both channels appear in the router's group table, and channel 1 arrive at its box.
- One version 2 box puts only its own group into version 2 mode; the other group stayed in version 3.
- With a 30 s query interval, a silent group lasts 70 s and a stood-down router waits 65 s before it takes over.
- A plain switch floods multicast. With snooping on, the switch learned each box's port from its reports and the router port from the queries, and the older box stopped receiving channel 1. Without a querier, boxes stop reporting and the switch's entries age out.
- The lowest address wins the querier election, and querying is a separate job from forwarding. The second router stood down, and took over the asking only when the first one's cable was out.
- After a leave, the router asks twice before it stops, 2 s by default. You cut that to 0.6 s, and the price is less time for a slow box to answer.
- MLD version 2 does for IPv6 what IGMP version 3 does for IPv4, carried in ICMPv6 and sent from link-local addresses.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Group address | An address that names a channel, not a machine | Part 1 — Groups and MAC addresses |
| General query | The querier's question to every host: who wants anything? | Part 2 — Reports and queries: IGMP |
| Membership report | A box's answer, listing the groups it wants | Part 2 — Reports and queries: IGMP |
| Group Membership Interval (GMI) | How long a group lives with no report, 70 s here | IGMP: the router polls, the boxes answer |
| Version 2 compatibility mode | Running one group, and only that group, in version 2 because a version 2 box reported it | Part 2 — Reports and queries: IGMP |
| IGMP snooping | A switch listening in on IGMP to learn which ports want which group | Part 3 — Only where it's wanted: IGMP snooping |
| Multicast Database (MDB) | The switch's table of which ports want which group | Snooping switches, and MLD for IPv6 |
| Router port | A switch port that leads to a router and gets every group | Part 3 — Only where it's wanted: IGMP snooping |
| Querier | The one router that asks, chosen by lowest address | Part 4 — Two routers, one querier, and leaving |
| Other querier present timer | How long a stood-down router waits without a query before it takes over, 65 s here | Part 4 — Two routers, one querier, and leaving |
| Leave latency | The time the router spends asking after a leave before it stops the group | Leaving, and leave latency |
| MLD | The IPv6 counterpart of IGMP, carried in ICMPv6 | Part 5 — The same for IPv6: MLD |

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

- [RFC 1112 §6.4](https://www.rfc-editor.org/rfc/rfc1112.html#section-6.4): mapping IPv4 groups to Ethernet MAC addresses (Concepts, Part 1)
- [RFC 2113](https://www.rfc-editor.org/rfc/rfc2113.html): IPv4 Router Alert option carried by IGMPv2/v3 messages (Concepts)
- [RFC 2365](https://www.rfc-editor.org/rfc/rfc2365.html) and [RFC 5771](https://www.rfc-editor.org/rfc/rfc5771.html): IPv4 multicast address space and administratively scoped `239.0.0.0/8` (Concepts)
- [RFC 2464 §7](https://www.rfc-editor.org/rfc/rfc2464.html#section-7): mapping IPv6 groups to `33:33` MAC addresses (Concepts, Part 1)
- [RFC 4291 §2.7, §2.7.1, §2.8](https://www.rfc-editor.org/rfc/rfc4291.html#section-2.7): IPv6 multicast address flags and scopes (`ff02::`, `ff05::`), solicited-node groups, and the groups every node must join (Concepts, Part 5)
- [RFC 3376 §4.1–4.2, §6.4.2, §6.6.2, §7.3.2, §8](https://www.rfc-editor.org/rfc/rfc3376.html): IGMP version 3 queries, reports and records, group-specific queries on leave, querier election, compatibility with version 2 hosts, and the timers (Concepts, Parts 2 and 4)
- [RFC 2236 §3](https://www.rfc-editor.org/rfc/rfc2236.html#section-3): IGMP version 2 reports and leave (Part 4)
- [RFC 1112 §7.4 and Appendix I](https://www.rfc-editor.org/rfc/rfc1112.html#section-7.4): small Ethernet address filters; the router needs to know only that a group has a member (Concepts)
- [RFC 2236 §10, §13](https://www.rfc-editor.org/rfc/rfc2236.html#section-10): a forged leave can't stop a wanted stream; changes from version 1, with the standard querier election (Concepts, Part 4)
- [RFC 3376 §1, §9.1, Appendices A.2 and B](https://www.rfc-editor.org/rfc/rfc3376.html#appendix-A.2): source filtering, a forged query from a lower address, why report suppression was dropped, and why reports go to one address (Concepts, Part 2)
- [RFC 9776 §8.4](https://www.rfc-editor.org/rfc/rfc9776.html#section-8.4): the 2025 revision of IGMP version 3 and its longer group membership interval (Concepts)
- [RFC 1112](https://www.rfc-editor.org/rfc/rfc1112.html) (August 1989), [RFC 2236](https://www.rfc-editor.org/rfc/rfc2236.html) (November 1997), [RFC 3376](https://www.rfc-editor.org/rfc/rfc3376.html) (October 2002), [RFC 2710](https://www.rfc-editor.org/rfc/rfc2710.html) (October 1999), [RFC 3810](https://www.rfc-editor.org/rfc/rfc3810.html) (June 2004), [RFC 9776](https://www.rfc-editor.org/rfc/rfc9776.html) and [RFC 9777](https://www.rfc-editor.org/rfc/rfc9777.html) (March 2025): the versions of IGMP and MLD and their dates (Introduction)
- [RFC 4861 §7.2.1](https://www.rfc-editor.org/rfc/rfc4861.html#section-7.2.1): IPv6 nodes join solicited-node groups using MLD (Introduction)
- [RFC 7348 §4.2](https://www.rfc-editor.org/rfc/rfc7348.html#section-4.2): VXLAN tunnel endpoints send IGMP reports to join the groups of their overlays (Introduction)
- [RFC 4541](https://www.rfc-editor.org/rfc/rfc4541.html): IGMP and MLD snooping switches, router ports (Concepts, Part 3)
- [RFC 3810 §5, §7.6.2](https://www.rfc-editor.org/rfc/rfc3810.html): MLD version 2 messages and querier election (Concepts, Part 5)
- [RFC 3810 §5.2.13](https://www.rfc-editor.org/rfc/rfc3810.html#section-5.2.13): MLD reports from the unspecified address (Part 5)
- [RFC 7761 §4.3.2, §4.6](https://www.rfc-editor.org/rfc/rfc7761.html#section-4.3.2): DR election and the assert mechanism (Part 4 fold)
- [FRR: PIM, IGMP commands](https://docs.frrouting.org/en/latest/pim.html): `ip igmp`, query and last-member timers (Tasks 1, 3, 4)
- [FRR: PIMv6, MLD commands](https://docs.frrouting.org/en/latest/pimv6.html): `ipv6 mld` (Task 5)
- [ip-link(8): bridge options](https://man7.org/linux/man-pages/man8/ip-link.8.html): `mcast_snooping`, `mcast_querier` (Task 2), and the bridge timers `mcast_membership_interval`, `mcast_querier_interval`, `mcast_last_member_count`, `mcast_last_member_interval` (hundredths of a second, Part 3 fold)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge mdb show` (Task 2) and per-port `mcast_router` 0, 1 or 2 (Part 3 fold)
- [Linux `br_multicast.c` v6.8](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/net/bridge/br_multicast.c?h=v6.8): default bridge timers; router ports learned from queries, PIM hellos and Multicast Router Discovery (Part 3 fold)
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `force_igmp_version`, `force_mld_version`, `igmpv2_unsolicited_report_interval` (10 s), `igmpv3_unsolicited_report_interval` (1 s), `igmp_max_memberships` (20) (Part 2 and Part 5 folds)
- [ip(7)](https://man7.org/linux/man-pages/man7/ip.7.html): `IP_ADD_MEMBERSHIP` and `IP_ADD_SOURCE_MEMBERSHIP` (Part 2 fold)
