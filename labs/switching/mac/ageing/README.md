# Forgetting: MAC aging

## Introduction

**The problem.** A switch learns where each machine is, but machines move and go quiet. A laptop
moves to another room, or a virtual machine moves to another physical server. If the switch never
forgot, it would keep sending their traffic to empty desks. So every learned entry carries a timer,
and the switch deletes it when the machine hasn't sent anything for a while: **aging**.

**Where it came from.** `switching-mac-learning` told the switch's story. The aging timer is part
of the bridge standard: its recommended default of 300 seconds was set by the Institute of
Electrical and Electronics Engineers (IEEE) standard 802.1D-1998, as the bridge management
information base records (Request for Comments (RFC) 4188). A new Linux bridge starts at 300 seconds
too.

**Where this lab fits.** This is the last of three labs on the Media Access Control (MAC) table, after
`switching-mac-learning` and `switching-mac-flooding`. You make one switch forget sooner and watch
what that changes. The next series, starting with `switching-vlans-access`, cuts one switch into
several local area networks (LANs).

## Before you start

- `switching-mac-learning` and `switching-mac-flooding`: a switch learns where a machine is from
  the source address of its frames, and floods frames for an address it doesn't know. A static entry, added by
  hand, never ages out.

## Scenario

Every machine has a Media Access Control (MAC) address and an Internet Protocol (IP) address. The
switches know pc1 and pc3, and sw2 has a static entry for the recorder. But machines move and
go quiet, and a table that never forgets would keep sending their traffic to empty desks. In this
lab you make sw1 forget sooner and watch what that changes.

| Node | Role | MAC address | IP address | Plugged into |
|---|---|---|---|---|
| `pc1`, `pc2` | PCs, room A | `…:11`, `…:12` | `192.168.1.11`, `.12` | sw1 eth1, eth2 |
| `pc3`, `pc4` | PC and recorder, room B | `…:13`, `…:14` | `192.168.1.13`, `.14` | sw2 eth1, eth2 |

## Concepts for this lab

In `switching-mac-learning` and `switching-mac-flooding` you watched switches build their
forwarding database (FDB) from source MAC addresses, and flood unknown destinations. This lab is
about how switches *forget* old entries, and why forgetting is a feature, not a flaw. For the full
background, see `switching-reading-ethernet-vlans`.

**Why dynamic entries must age out.** Two reasons:

- A switch's hardware MAC table has finite room.
- Hosts don't stay on the same port forever. A laptop moves from room A to room B, or a virtual
  machine moves to another physical server. If it sends a frame from its new port, the switch
  overwrites the old port at once (a **MAC move**). If it stays *silent* after moving, the stale
  entry keeps sending its traffic to the old, empty port until the entry expires.

**The 300-second default, one timer per switch.** The recommended default **aging time** is **300
seconds** (5 minutes). The Institute of Electrical and Electronics Engineers (IEEE) standard
802.1D-1998 set it, as the bridge management information base records (Request for Comments (RFC)
4188). A new Linux bridge starts at 300 seconds too: sw2 in this lab shows `30000`, because Linux
counts the aging time in hundredths of a second.

Every switch keeps its own FDB and its own aging time. Static entries (like `pc4` on `sw2`) never
age out at all.

**Reading Linux FDB timers (`used` and `updated`).** `bridge -s fdb show br br0` prints two counters
on every dynamic entry, in the form `used <A>/<B>`:

| Counter | What it measures | Resets when… | Drives aging? |
|---|---|---|---|
| `used` (first number) | Seconds since the bridge last looked up this MAC as a **destination** | Any frame is forwarded *to* this MAC | No |
| `updated` (second number) | Seconds since the bridge last saw a frame **from** this MAC | A frame arrives *from* this source MAC | **Yes**: the entry expires when `updated` reaches `ageing_time` |

Aging tracks `updated`, the source traffic. So a host that only *receives* still ages out, even
though its `used` stays near zero. The Linux source keeps the two apart:

- forwarding a frame to a known destination sets that entry's `used` (`net/bridge/br_input.c`);
- learning from a source sets `updated`;
- an entry counts as expired once `updated` plus the aging time has passed (`has_expired()` in
  `net/bridge/br_fdb.c`).

Each frame carries both addresses, and each address feeds a different timer:

```figure
type: header
title: The Ethernet header of pc1's echo request to pc3, as captured
note: "Layout from IEEE 802.3."
fields:
  - {name: Destination MAC, bits: 48, value: "02:00:00:00:00:13", about: "Looked up to forward the frame; a hit resets that entry's used timer"}
  - {name: Source MAC, bits: 48, value: "02:00:00:00:00:11", highlight: true, about: "Learned or refreshed on the ingress port; resets updated, the timer aging goes by"}
  - {name: EtherType, bits: 16, value: "0x0800", about: "IPv4 follows"}
```

In Linux, `ageing_time` is set in **centiseconds** (hundredths of a second): `30000` is 300 seconds
and `6000` is 60 seconds.

**Hosts keep a table too.** A host or router also remembers MAC addresses, in its Address
Resolution Protocol (ARP) cache. That cache has its own timers, separate from the switch's. The
fold after the quizzes shows what happens when the two disagree.

## Aging

A switch doesn't keep an entry forever. If it hasn't heard from a MAC address for a while (300
seconds is the recommended default), it deletes it. This is called **aging**.

Think about a laptop that moves. If it's unplugged in room A and plugged in in room B, its first
frame from room B updates the tables straight away. If it moves and stays *silent*, the old entry
keeps its traffic going to room A. Aging limits how long that lasts, and keeps the table small.

Here is that laptop move played out. The stage draws the laptop twice, once at each desk, and only
one of its two cables is plugged in at a time.

```show
title: A laptop moves rooms, silently and then not
text: The laptop starts in room A on sw1's eth2. Both switches have learned it.
simplifies: The same laptop is drawn at both desks. The 300-second aging time is not reached here; the card shows what happens before it.
stage:
  nodes:
    pc3: {at: [660, 40], kind: host}
    sw2: {at: [470, 135], kind: switch, label: room B}
    sw1: {at: [230, 135], kind: switch, label: room A}
    lapA: {at: [40, 135], kind: host, label: "laptop, desk A"}
    lapB: {at: [660, 230], kind: host, label: "laptop, desk B"}
  links:
    - {a: lapA, b: sw1, a_if: eth0, b_if: eth2}
    - {a: sw1, b: sw2, a_if: eth3, b_if: eth3}
    - {a: pc3, b: sw2, a_if: eth0, b_if: eth1}
    - {a: lapB, b: sw2, a_if: eth0, b_if: eth2}
start:
  links: {lapB:eth0: down}
tables:
  "sw1: where is the laptop?":
    columns: [MAC, port]
    rows: [[laptop, eth2]]
  "sw2: where is the laptop?":
    columns: [MAC, port]
    rows: [[laptop, eth3]]
simulate:
  - caption: The laptop is unplugged at desk A and plugged in at desk B, on sw2's eth2. sw1 sees its eth2 go down and flushes the entries learned there. sw2 notices nothing; its entry says eth3, and eth3 is still up.
    links: {lapA:eth0: down, lapB:eth0: up}
    tables: {"sw1: where is the laptop?": {del: [laptop]}}
  - caption: The laptop stays silent. pc3 sends it a frame, and sw2's stale entry still says eth3, so the frame goes to sw1. sw1 doesn't know the laptop and has no other port to flood it out of, so the frame is lost.
    send:
      - {path: [pc3, sw2, sw1], label: "dst laptop", color: "#c92a2a", drop: "laptop not here"}
  - caption: The laptop sends its first frame from desk B. sw2 sees its MAC arrive on eth2 and moves the entry at once, a MAC move. Traffic for the laptop now goes the right way.
    send: [{from: lapB, to: sw2, label: "src laptop", color: "#2b8a3e"}]
    tables: {"sw2: where is the laptop?": {set: [[laptop, eth2]]}}
  - caption: Had the laptop stayed silent, nothing would have corrected sw2's stale entry except aging. After 300 seconds without a frame from the laptop, sw2 would delete it and flood instead, which would reach desk B. Aging puts a limit on how long a silent move can hurt.
```

```mermaid
stateDiagram-v2
  [*] --> Known: frame from it arrives
  Known --> Known: another frame (timer restarts)
  Known --> Moved: frame arrives on a different port
  Moved --> Known
  Known --> [*]: silent for the aging time
```

In Linux the aging time belongs to the bridge, in hundredths of a second. As Concepts showed,
`bridge -s fdb` prints two timers per entry, `used` (to it) and `updated` (from it), and aging goes
by `updated`.

**Predict.** If sw1 forgets after 60 seconds, what's in sw1's table 90 seconds after a ping? Does
the *next* ping still work?

**Task 1.** Make sw1 forget idle machines after 60 seconds.

```bash on:sw1
ip link set br0 type bridge ageing_time 6000
cat /sys/class/net/br0/bridge/ageing_time
```

```vendors
ios-xe:
  cmd: mac address-table aging-time 60
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/cdp-lldp-mac-udld/cdp-lldp-mac-udld-configuration-guide/c-configure-mac.html
junos:
  cmd: set protocols l2-learning global-mac-table-aging-time 60
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/statement/global-mac-table-aging-time-edit-protocols-l2-learning.html
eos:
  cmd: mac address-table aging-time 60
  doc: https://www.arista.com/en/um-eos/eos-data-transfer
```

Run **pc1 pings pc3**, then watch sw1's **Switch** view (or run **sw1's MAC table, with timers**
every 20 seconds or so). Watch sw2's too.

### What happened

Here is one run, with sw1's table read every 5 seconds after a two-ping burst (your seconds will
differ a little):

| Seconds after the ping | sw1: pc1 and pc3 | sw2: pc1 and pc3 | pc1's ARP entry for pc3 |
|---|---|---|---|
| 0 | `used 0/0` | `used 0/0` | `REACHABLE` |
| 25 | `used 25/25` | `used 25/25` | `STALE` |
| 60 | `used 60/60 … stale` | `used 60/60` | `STALE` |
| 65 | gone | `used 65/65` | `STALE` |
| 96 | gone | `used 96/96` | `STALE` |

At 60 seconds the entries were still listed, but marked `stale`. That is how the kernel reports an
entry whose `updated` has passed the aging time (`fdb_to_nud()` in `br_fdb.c`). The entry stays
listed until the cleanup job runs and deletes it, which had happened by the next reading.

sw2 still
had both: each switch keeps its own table and its own timers, and sw2's is still 300 seconds. The static entry for pc4 never
ages; its timers just keep counting.

The next ping still works. pc1 still had pc3's MAC in its ARP cache, `STALE` but usable, so it sent
the ping straight away. A Linux host keeps an ARP entry `REACHABLE` for a random 15 to 45 seconds
without confirmation (arp(7), `base_reachable_time` 30 s). Then it goes `STALE`, and the host checks
it again the next time it sends.

sw1 didn't know pc3 any more, so it flooded the
frame, and pc2 really received a copy addressed to pc3's MAC (a tcpdump on pc2 caught it). The reply
taught sw1 again.

Forgetting never breaks connectivity; it costs a little flooding until the switch
learns again.

Step through the same run with sw1's 60-second timer and sw2's 300-second timer side by side.

```show
title: Two switches, two timers
text: "One real run after Task 1: sw1 forgets after 60 seconds (ageing_time 6000), sw2 after 300 (30000). The updated column is bridge -s fdb's second number."
simplifies: "From a run of this lab; each look is a separate command, so the seconds are what each switch printed, not exact steps."
tables:
  "sw1: MAC table":
    columns: [MAC, port, updated]
    rows: []
  "sw2: MAC table":
    columns: [MAC, port, updated]
    rows: [["02:…:14", eth2, static]]
simulate:
  - caption: "pc1 pings pc3. The echo request and the reply refresh both entries on both switches. A moment later sw1 says they were updated 2 seconds ago, sw2 4 seconds ago."
    send:
      - {path: [pc1, sw1, sw2, pc3], label: ICMP echo, color: "#e8590c"}
      - {path: [pc3, sw2, sw1, pc1], label: ICMP reply, color: "#c2255c", at: 2.2}
    tables:
      "sw1: MAC table": {set: [["02:…:11", eth1, "2 s"], ["02:…:13", eth3, "2 s"]]}
      "sw2: MAC table": {set: [["02:…:11", eth3, "4 s"], ["02:…:13", eth1, "4 s"]]}
  - caption: "Half a minute of silence. sw1's entries are 31 seconds old, sw2's 33. Both switches still know where pc1 and pc3 are."
    tables:
      "sw1: MAC table": {set: [["02:…:11", eth1, "31 s"], ["02:…:13", eth3, "31 s"]]}
      "sw2: MAC table": {set: [["02:…:11", eth3, "33 s"], ["02:…:13", eth1, "33 s"]]}
  - caption: "At the next look sw1's entries are gone: once past its 60 seconds they are listed as stale until the cleanup job deletes them, and that had already happened. sw2's are 67 seconds old, well inside its 300, and the static entry for pc4 never ages."
    tables:
      "sw1: MAC table": {del: ["02:…:11", "02:…:13"]}
      "sw2: MAC table": {set: [["02:…:11", eth3, "67 s"], ["02:…:13", eth1, "67 s"]]}
  - caption: "About 80 seconds in, pc1 pings again, using pc3's MAC from its STALE ARP entry. sw1 learns pc1 again but doesn't know pc3, so it floods the request: pc2's capture shows a frame addressed to pc3. sw2 still knows pc3 and sends it out of eth1 alone."
    send:
      - {path: [pc1, sw1, pc2], label: "ICMP echo (flooded)", color: "#e8590c", pdu: {proto: Ethernet / ICMP echo, Source MAC: "02:00:00:00:00:11", Destination MAC: "02:00:00:00:00:13", Source: 192.168.1.11, Destination: 192.168.1.13}, tag: [Destination MAC]}
      - {path: [pc1, sw1, sw2, pc3], label: "ICMP echo", color: "#e8590c"}
    tables: {"sw1: MAC table": {set: [["02:…:11", eth1, "0 s"]]}}
  - caption: "pc3's reply teaches sw1 where pc3 is again; a look straight after shows both entries 4 seconds old. The ping never failed (1 received, 0.455 ms); forgetting cost one flooded frame."
    send: [{path: [pc3, sw2, sw1, pc1], label: ICMP reply, color: "#c2255c"}]
    tables: {"sw1: MAC table": {set: [["02:…:11", eth1, "4 s"], ["02:…:13", eth3, "4 s"]]}}
```

```quiz
question: "You set sw1's aging time to 60 seconds. 90 seconds after a ping between pc1 and pc3, what does sw2's table hold?"
choices:
  - text: "pc1 and pc3 as dynamic entries, plus the static entry for pc4"
    correct: true
    why: "Each switch has its own aging timer. sw2's is still 300 seconds, so 90-second-old entries are kept, and static entries never age."
  - text: "Only the static entry for pc4, because sw1 told sw2 to forget"
    why: "Switches don't share their tables or timers. Changing sw1's aging time changes nothing on sw2."
  - text: "Nothing at all"
    why: "Static entries never age out, and sw2's dynamic entries have 210 seconds left at that point."
```

```quiz
question: "pc4 receives a steady stream of log lines, so its `used` timer on a switch stays near 0, but it never sends. If its entry were dynamic, would it age out?"
choices:
  - text: "Yes: aging follows `updated`, the time since a frame came from that MAC, and that keeps growing"
    correct: true
    why: "Only frames with pc4 as the source refresh the entry. Being a busy destination resets `used`, which aging ignores."
  - text: "No: the entry is in constant use, so it's kept"
    why: "That would be sensible, but it's not how learning works: the switch keeps what it has seen as a source, and refreshes the entry only on source traffic."
  - text: "Only if pc4's cable is unplugged"
    why: "A dynamic entry also ages out with the cable plugged in, after the aging time with no frame from pc4. Unplugging a port does flush its entries, but that's a separate thing."
```

```quiz
question: "The laptop moves to another desk and immediately sends a frame. How long does traffic for it keep going to the old port?"
choices:
  - text: "Almost no time: its first frame from the new port moves the entry at once"
    correct: true
    why: "A frame from a known MAC arriving on a different port overwrites the entry straight away, a MAC move. Aging only matters if the machine stays silent after moving."
  - text: "Until the old entry ages out, up to 300 seconds"
    why: "That's the silent case. As soon as the laptop sends, every switch its frame crosses updates its entry."
  - text: "Until an administrator clears the table"
    why: "Dynamic entries look after themselves: a MAC move fixes them on the next frame. Only static entries need a person."
```

<details class="deeper"><summary>Going deeper: the aging timer in detail</summary>

**The standard's numbers.** IEEE 802.1D-1998 gives the aging time a recommended default of 300 s.
The bridge management information base (MIB, RFC 4188) allows 10 s to 1,000,000 s. The timer is
per entry: each learned entry, keyed by MAC and Virtual LAN (VLAN), has its own "last heard" time.
The switch removes the entry once that is older than the aging time.

**How Linux runs it.** The bridge stores, per entry, the moment it was last `updated` (a frame
arrived from that MAC) and last `used` (a frame was forwarded to it). A background cleanup job wakes
when the oldest entry is due and deletes every dynamic entry whose `updated` is older than the
aging time. Static and local (`permanent`) entries are skipped. Two special cases are worth
knowing:

- **Topology change.** With spanning tree running, a topology change makes the bridge use the
  forward delay (15 s by default) as its aging time until the change is over, so entries that may
  now point the wrong way are forgotten quickly. You'll see this in the spanning tree series.
- **Aging time 0.** Linux then stops learning altogether, and the bridge floods every frame like
  an old hub. It's sometimes used on purpose for monitoring setups, and it's a nasty surprise when
  it's set by mistake.

**Hardware.** How exactly a switch times its entries depends on the platform, so an idle entry
can outlive the configured time by a little. Read your platform's documentation before relying on
the exact second.

**Virtual machines that move.** A hypervisor that live-migrates a virtual machine knows the machine
may stay silent on its new host. It can send a frame from the machine's MAC as soon as the move is
done. The Quick Emulator (QEMU), for example, has self-announce code (`announce-self`) that sends Reverse Address Resolution Protocol (RARP)
frames for the machine after a migration. That triggers an immediate MAC move on every switch, instead
of waiting out the old entry.

</details>

<details class="deeper"><summary>Going deeper: when ARP outlives the MAC table</summary>

A host or router keeps its own ARP cache with its own timer, which can be much longer than the
switch's 300 seconds. Cisco Internetwork Operating System (IOS) defaults to 14,400 seconds, 4 hours (the `arp timeout` command changes it).

Picture a server that stops sending for 5 minutes while a router keeps sending it unicast traffic.
The router has the server's MAC cached, so it never needs to ARP for it. So the server never speaks,
and the switch ages it out.

Every frame to the server is now unknown unicast and gets flooded, for
hours, until the server speaks again. Cisco's guide on unicast flooding recommends bringing the router's ARP timeout and the switches' aging time close to each other.

</details>

## Summary

- A switch deletes a learned entry when it has heard nothing from that address for the aging time, 300 seconds by default.
- Aging keeps the table small and limits how long a machine that moved silently keeps getting its traffic at the old port.
- A machine that sends a frame from its new port corrects the entry at once. This is a MAC move.
- Only frames from an address refresh its entry. A machine that only receives still ages out, however busy it is as a destination.
- Every switch has its own table and its own timer. You set one switch to 60 seconds, and it forgot both PCs while the other still knew them.
- After the entries were gone the next ping still worked. The switch flooded one frame, and the reply taught it again.
- Static entries never age out.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Aging time | how long a switch keeps an entry without a frame from that address | Concepts for this lab |
| Forwarding database (FDB) | the switch's table of MAC addresses and ports, built from source addresses | Concepts for this lab |
| MAC move | an entry that changes port because a frame from its address arrives on another port | Concepts for this lab |
| Used timer | seconds since the bridge last looked up the address as a destination; aging ignores it | Concepts for this lab |
| Updated timer | seconds since the last frame from the address; aging goes by this one | Concepts for this lab |
| Static entry | an entry that never ages out | Concepts for this lab |
| ARP cache | a host's own table of MAC addresses, with timers separate from the switch's | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-mac-ageing
```

## Security lens

- A table that updates on the next frame can be stolen: a machine that sends from pc3's address moves
  pc3's entry to its own port, and receives pc3's traffic until pc3 speaks again.
- Notice it: `bridge monitor fdb` on a switch prints every entry that appears or moves.
- Stop it: static entries for critical machines (on Linux add `sticky`, or learning can still move
  them), port security, and port authentication (IEEE
  802.1X), which the security track covers.

## Further consideration

1. A shorter aging time recovers from moves faster but floods more. When would you change it, and
   what would you measure first?
2. An address moving between ports can be a laptop, a virtual machine, a loop or an attacker. How
   would you tell them apart from the switch alone?

## Reference

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): Bridges and Bridged Networks (the filtering database)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): the bridge's `ageing_time`
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge monitor fdb`, and `sticky`, an entry that learning cannot move (Stop it)
- [Cisco: ARP timeout Q&A](https://www.cisco.com/c/en/us/support/docs/ip/address-resolution-protocol-arp/117398-qanda-arp-timeout-00.html): Cisco IOS ARP cache timeout is four hours (240 minutes) by default (Going deeper: when ARP outlives the MAC table)
- [Cisco: Unicast Flooding in Switched Campus Networks](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-6000-series-switches/23563-143.html): bring the router's ARP timeout and the switches' aging time close to each other (Going deeper: when ARP outlives the MAC table)
- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): `base_reachable_time`, 30 s, valid for a random half to one and a half times that (What happened)
- [Linux kernel net/bridge/br_fdb.c fdb_fill_info()](https://github.com/torvalds/linux/blob/v6.8/net/bridge/br_fdb.c): the `used` and `updated` counters shown by bridge -s fdb (Concepts)
- [ip-link(8), ageing_time](https://man7.org/linux/man-pages/man8/ip-link.8.html): bridge FDB entries are cleaned up after the ageing time
- [Linux kernel `net/bridge/br_input.c`](https://github.com/torvalds/linux/blob/v6.8/net/bridge/br_input.c): forwarding to a known destination sets `used` (Concepts)
- [RFC 4188, `dot1dTpAgingTime`](https://www.rfc-editor.org/rfc/rfc4188.html): 10–1,000,000 s, 802.1D-1998 recommends 300 s (Going deeper: the aging timer)
- [Linux kernel `net/bridge/br_fdb.c`](https://github.com/torvalds/linux/blob/v6.8/net/bridge/br_fdb.c): `has_expired()` and `fdb_to_nud()` (an expired entry shows as `stale` until the cleanup job deletes it), `hold_time()` (forward delay during a topology change), no learning at aging time 0, the cleanup job (Going deeper: the aging timer)
- [QEMU net/announce.c](https://github.com/qemu/qemu/blob/master/net/announce.c): QEMU's self-announce timer and RARP (EtherType 0x8035) frames (Going deeper: the aging timer)
