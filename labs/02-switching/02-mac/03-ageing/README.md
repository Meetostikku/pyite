# Forgetting: MAC ageing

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

In `switching-mac-learning` and `switching-mac-flooding`, you watched switches build their
forwarding database (FDB) from source Media Access Control (MAC) addresses and flood unknown
destinations (see `switching-reading-ethernet-vlans` for the full background). This lab explains
how switches *forget* old entries — and why forgetting is essential rather than a flaw.

**Why dynamic entries must age out.** A switch's hardware MAC table has finite capacity, and hosts
do not stay plugged into the same port forever. If a laptop unplugs from room A and plugs into room
B — or if a virtual machine migrates to another physical server — any frame it transmits from its
new port triggers an immediate **MAC move** (overwriting the old port). If it stays *silent* after
moving, however, stale entries would keep forwarding its traffic to the old, empty port until the
entry expires.

**The 300-second default and independent per-switch timers.** The recommended default **ageing
time** is **300 seconds** (5 minutes): the Institute of Electrical and Electronics Engineers (IEEE)
802.1D-1998 standard set it, as the bridge management information base (Request for Comments (RFC) 4188) records, and a new
Linux bridge starts at 300 seconds too (sw2 in this lab shows `30000`). Every switch maintains its own independent FDB and its own ageing timer: shortening
`sw1`'s ageing time to 60 seconds has zero effect on `sw2`, which still remembers idle hosts for
300 seconds. Static entries (like `pc4` on `sw2`) never age out at all.

**Reading Linux FDB timers (`used` vs `updated`).** When you run `bridge -s fdb show br br0`, Linux
prints two counters on every dynamic entry in the form `used <A>/<B>`:

| Counter | What it measures | Resets when… | Drives ageing? |
|---|---|---|---|
| `used` (first number) | Seconds since the bridge last looked up this MAC as a **destination** | Any frame is forwarded *to* this MAC | No |
| `updated` (second number) | Seconds since the bridge last saw a frame **from** this MAC | A frame arrives *from* this source MAC | **Yes** — entry expires when `updated` reaches `ageing_time` |

Because ageing tracks `updated` (source traffic), a host that only *receives* traffic still ages
out even though `used` stays near zero. In the Linux source the split is plain: forwarding a frame
to a known destination sets that entry's `used` (`net/bridge/br_input.c`), learning from a source
sets `updated`, and an entry counts as expired once `updated` plus the ageing time has passed
(`has_expired()` in `net/bridge/br_fdb.c`). Each frame carries both addresses, and each address
feeds a different timer:

```figure
type: header
title: The Ethernet header of pc1's echo request to pc3, as captured
note: "Layout from IEEE 802.3."
fields:
  - {name: Destination MAC, bits: 48, value: "02:00:00:00:00:13", about: "Looked up to forward the frame; a hit resets that entry's used timer"}
  - {name: Source MAC, bits: 48, value: "02:00:00:00:00:11", highlight: true, about: "Learned or refreshed on the ingress port; resets updated, the timer ageing goes by"}
  - {name: EtherType, bits: 16, value: "0x0800", about: "IPv4 follows"}
```
 In Linux, `ageing_time` is configured in **centiseconds**
(hundredths of a second), so `30000` = 300 seconds and `6000` = 60 seconds.

**The ARP-vs-MAC ageing trap.** A host or router's Address Resolution Protocol (ARP) cache often
outlives a switch's 300-second MAC table (Cisco's router software defaults to 14,400 seconds, 4 hours). If a server stops
transmitting for 5 minutes while a router keeps sending it unicast traffic, the switch ages out the
server's MAC while the router never re-ARPs — turning steady unicast traffic into continuous
unknown-unicast flooding until the server speaks again. A Linux host is less patient: its ARP entry
stays `REACHABLE` for a random 15 to 45 seconds without confirmation (arp(7), `base_reachable_time`
30 s), then goes `STALE`, and the host checks it again the next time it sends.

## Before you start

- `switching-mac-learning` and `switching-mac-flooding`: learning and flooding.

## Ageing

A switch doesn't keep an entry forever. If it hasn't heard from a MAC address for a while (300
seconds is the recommended default), it deletes it. This is called **ageing**.

Think about a laptop that moves. If it's unplugged in room A and plugged in in room B, its first
frame from room B updates the tables straight away. If it moves and stays *silent*, the old entry
keeps its traffic going to room A. Ageing limits how long that lasts, and keeps the table small.

Here is that laptop move played out. The stage draws the laptop twice, once at each desk, and only
one of its two cables is plugged in at a time.

```show
title: A laptop moves rooms, silently and then not
text: The laptop starts in room A on sw1's eth2. Both switches have learned it.
simplifies: The same laptop is drawn at both desks. The 300-second ageing time is not reached here; the card shows what happens before it.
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
  - caption: Had the laptop stayed silent, nothing would have corrected sw2's stale entry except ageing. After 300 seconds without a frame from the laptop, sw2 would delete it and flood instead, which would reach desk B. Ageing puts a limit on how long a silent move can hurt.
```

```mermaid
stateDiagram-v2
  [*] --> Known: frame from it arrives
  Known --> Known: another frame (timer restarts)
  Known --> Moved: frame arrives on a different port
  Moved --> Known
  Known --> [*]: silent for the ageing time
```

In Linux the ageing time belongs to the bridge, in hundredths of a second: `30000` is 300 seconds.
`bridge -s fdb` shows two timers per entry: `used` (seconds since a frame was last sent *to* it) and
`updated` (seconds since a frame last came *from* it). Ageing goes by `updated`.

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

At 60 seconds the entries were still listed but marked `stale`: the kernel reports an entry whose
`updated` has passed the ageing time that way (`fdb_to_nud()` in `br_fdb.c`) until its cleanup job
runs and deletes it, which had happened by the next reading. sw2 still had both: each switch keeps
its own table and its own timers, and sw2's is still 300 seconds. The static entry for pc4 never
ages; its timers just keep counting.

The next ping still works. pc1 still had pc3's MAC in its Address Resolution Protocol (ARP) cache,
`STALE` but usable, so it sent the ping straight away. sw1 didn't know pc3 any more, so it flooded the
frame, and pc2 really received a copy addressed to pc3's MAC (a tcpdump on pc2 caught it). The reply
taught sw1 again. Forgetting never breaks connectivity; it costs a little flooding until the switch
learns again.

Step through the same run with sw1's 60-second timer and sw2's 300-second timer side by side.

```show
title: Two switches, two timers
text: One measured run. sw1 now ages entries after 60 seconds; sw2 still after 300.
tables:
  "sw1: MAC table":
    columns: [MAC, port, updated]
    rows: []
  "sw2: MAC table":
    columns: [MAC, port, updated]
    rows: [["02:…:14", eth2, static]]
simulate:
  - caption: pc1 pings pc3. The echo request and reply refresh both entries on both switches, and their updated timers start from 0.
    send:
      - {path: [pc1, sw1, sw2, pc3], label: ICMP echo, color: "#e8590c"}
      - {path: [pc3, sw2, sw1, pc1], label: ICMP reply, color: "#c2255c", at: 2.2}
    tables:
      "sw1: MAC table": {set: [["02:…:11", eth1, "0 s"], ["02:…:13", eth3, "0 s"]]}
      "sw2: MAC table": {set: [["02:…:11", eth3, "0 s"], ["02:…:13", eth1, "0 s"]]}
  - caption: Sixty seconds of silence. updated reaches sw1's ageing time, and bridge marks both entries stale. sw2's are only 60 seconds old against its 300-second limit.
    tables:
      "sw1: MAC table": {set: [["02:…:11", eth1, "60 s, stale"], ["02:…:13", eth3, "60 s, stale"]]}
      "sw2: MAC table": {set: [["02:…:11", eth3, "60 s"], ["02:…:13", eth1, "60 s"]]}
  - caption: By 65 seconds sw1's cleanup job has deleted both entries. sw2 keeps its own, and the static entry for pc4 never ages.
    tables:
      "sw1: MAC table": {del: ["02:…:11", "02:…:13"]}
      "sw2: MAC table": {set: [["02:…:11", eth3, "65 s"], ["02:…:13", eth1, "65 s"]]}
  - caption: About 100 seconds in, pc1 pings again, using pc3's MAC from its stale ARP entry. sw1 learns pc1 again from the source, but doesn't know pc3, so it floods the request out of eth2 and eth3. pc2 receives a frame addressed to someone else. sw2 still knows pc3 and sends it out of eth1 alone.
    send:
      - {path: [pc1, sw1, pc2], label: "ICMP echo (flooded)", color: "#e8590c", pdu: {proto: Ethernet / ICMP echo, Source MAC: "02:00:00:00:00:11", Destination MAC: "02:00:00:00:00:13", Source: 192.168.1.11, Destination: 192.168.1.13}, tag: [Destination MAC]}
      - {path: [pc1, sw1, sw2, pc3], label: "ICMP echo", color: "#e8590c"}
    tables: {"sw1: MAC table": {set: [["02:…:11", eth1, "0 s"]]}}
  - caption: pc3's reply teaches sw1 where pc3 is again. The ping never failed; forgetting cost one flooded frame.
    send: [{path: [pc3, sw2, sw1, pc1], label: ICMP reply, color: "#c2255c"}]
    tables: {"sw1: MAC table": {set: [["02:…:13", eth3, "0 s"]]}}
```

```quiz
question: "You set sw1's ageing time to 60 seconds. 90 seconds after a ping between pc1 and pc3, what does sw2's table hold?"
choices:
  - text: "pc1 and pc3 as dynamic entries, plus the static entry for pc4"
    correct: true
    why: "Each switch has its own ageing timer. sw2's is still 300 seconds, so 90-second-old entries are kept, and static entries never age."
  - text: "Only the static entry for pc4, because sw1 told sw2 to forget"
    why: "Switches don't share their tables or timers. Changing sw1's ageing time changes nothing on sw2."
  - text: "Nothing at all"
    why: "Static entries never age out, and sw2's dynamic entries have 210 seconds left at that point."
```

```quiz
question: "pc4 receives a steady stream of log lines, so its `used` timer on a switch stays near 0, but it never sends. If its entry were dynamic, would it age out?"
choices:
  - text: "Yes: ageing follows `updated`, the time since a frame came from that MAC, and that keeps growing"
    correct: true
    why: "Only frames with pc4 as the source refresh the entry. Being a busy destination resets `used`, which ageing ignores."
  - text: "No: the entry is in constant use, so it's kept"
    why: "That would be sensible, but it's not how learning works: the switch keeps what it has seen as a source, and refreshes the entry only on source traffic."
  - text: "Only if pc4's cable is unplugged"
    why: "A dynamic entry also ages out with the cable plugged in, after the ageing time with no frame from pc4. Unplugging a port does flush its entries, but that's a separate thing."
```

```quiz
question: "The laptop moves to another desk and immediately sends a frame. How long does traffic for it keep going to the old port?"
choices:
  - text: "Almost no time: its first frame from the new port moves the entry at once"
    correct: true
    why: "A frame from a known MAC arriving on a different port overwrites the entry straight away, a MAC move. Ageing only matters if the machine stays silent after moving."
  - text: "Until the old entry ages out, up to 300 seconds"
    why: "That's the silent case. As soon as the laptop sends, every switch its frame crosses updates its entry."
  - text: "Until an administrator clears the table"
    why: "Dynamic entries look after themselves: a MAC move fixes them on the next frame. Only static entries need a person."
```

<details class="deeper"><summary>Going deeper: the ageing timer in detail</summary>

**The standard's numbers.** IEEE 802.1D-1998 gives the ageing time a recommended default of 300 s,
and the bridge management information base (MIB, RFC 4188) allows 10 s to 1,000,000 s. The timer is per entry: each learned (MAC, Virtual LAN (VLAN)) entry has its
own "last heard" time, and the switch removes it once that is older than the ageing time.

**How Linux runs it.** The bridge stores, per entry, the moment it was last `updated` (a frame
arrived from that MAC) and last `used` (a frame was forwarded to it). A background cleanup job wakes
when the oldest entry is due and deletes every dynamic entry whose `updated` is older than the
ageing time. Static and local (`permanent`) entries are skipped. Two special cases are worth
knowing:

- **Topology change.** With spanning tree running, a topology change makes the bridge use the
  forward delay (15 s by default) as its ageing time until the change is over, so entries that may
  now point the wrong way are forgotten quickly. You'll see this in the spanning tree series.
- **Ageing time 0.** Linux then stops learning altogether, and the bridge floods every frame like
  an old hub. It's sometimes used on purpose for monitoring setups, and it's a nasty surprise when
  it's set by mistake.

**Hardware.** How exactly a switch times its entries depends on the platform, so an idle entry
can outlive the configured time by a little. Read your platform's documentation before relying on
the exact second.

**Virtual machines that move.** A hypervisor that live-migrates a virtual machine knows the machine
may stay silent on its new host. So it sends a frame from the machine's MAC as soon as the move is
done (the Quick Emulator (QEMU), for example, sends Reverse Address Resolution Protocol (RARP)
announcements when the machine resumes), which triggers an immediate MAC move on every switch
instead of waiting out the old entry.

</details>

<details class="deeper"><summary>Going deeper: when ARP outlives the MAC table</summary>

Hosts and routers keep their own ARP cache, often much longer than 300 seconds (some routers default
to four hours). A router that keeps sending to a server that rarely replies never needs to ARP for
it, so the server never speaks, and the switch ages it out. Every frame to the server is now unknown
unicast and gets flooded, for hours. The fix is an ARP timeout shorter than the MAC ageing time.

</details>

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

1. A shorter ageing time recovers from moves faster but floods more. When would you change it, and
   what would you measure first?
2. An address moving between ports can be a laptop, a virtual machine, a loop or an attacker. How
   would you tell them apart from the switch alone?

## Reference

- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): §8.8 ageing of dynamic entries
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): the bridge's `ageing_time`
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): the `used`/`updated` timers,
  `bridge monitor fdb`
- [Cisco IP addressing command reference, `arp timeout`](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipaddr/command/ipaddr-cr-book/ipaddr-a1.html): default 14,400 seconds (4 hours) (Concepts)
- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): `base_reachable_time`, 30 s, valid for a random half to one and a half times that (Concepts)
- [Linux kernel `net/bridge/br_input.c`](https://github.com/torvalds/linux/blob/v6.8/net/bridge/br_input.c): forwarding to a known destination sets `used` (Concepts)
- [RFC 4188, `dot1dTpAgingTime`](https://www.rfc-editor.org/rfc/rfc4188): 10–1,000,000 s, 802.1D-1998 recommends 300 s (Going deeper: the ageing timer)
- [Linux kernel `net/bridge/br_fdb.c`](https://github.com/torvalds/linux/blob/v6.8/net/bridge/br_fdb.c): `has_expired()` and `fdb_to_nud()` (an expired entry shows as `stale` until the cleanup job deletes it), `hold_time()` (forward delay during a topology change), no learning at ageing time 0, the cleanup job (Going deeper: the ageing timer)
- [QEMU `announce-self` and migration RARP (Red Hat bug 2024300)](https://bugzilla.redhat.com/show_bug.cgi?id=2024300): QEMU sends RARP packets when a migrated machine resumes (Going deeper: the ageing timer)
- [bridge(8), `sticky`](https://man7.org/linux/man-pages/man8/bridge.8.html): an entry that learning cannot move (Stop it)
