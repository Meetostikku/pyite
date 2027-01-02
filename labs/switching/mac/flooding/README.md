# Flooding, and a machine that never talks

## Introduction

**The problem.** A switch learns where a machine is only when that machine sends a frame. So what
should it do with a frame for a machine it hasn't heard from yet? It can't drop the frame, because
the machine may simply not have spoken recently. Its answer is to **flood**: send a copy out of every
port except the one the frame came in on. Flooding always gets the frame there, at the cost of
sending it everywhere else too.

**Where it came from.** `switching-mac-learning` told the switch's story: the transparent bridges of
the 1980s listened to every packet, forwarded it and learned where stations were
([Perlman, 1985](https://prl.khoury.northeastern.edu/img/p-sigcomm-1985.pdf)). Flooding is what a
learning switch does until it has learned. The price shows up with machines that never send:
Cisco's note on unicast flooding in campus networks names asymmetric routing as a classic
production cause, and a fold in this lab's Part tells that case.

**Where this lab fits.** This is the second of three labs on the Media Access Control (MAC) table, after
`switching-mac-learning` and before `switching-mac-ageing`. It keeps the same two switches and four
machines, and adds a log recorder that never talks.

## Before you start

- `switching-mac-learning`: how a switch learns from source addresses, and the table of addresses and ports
  it builds.

Keep both **Switch** views open.

## Scenario

Every machine has a Media Access Control (MAC) address and an Internet Protocol (IP) address on one
local area network (LAN). The switches have learned pc1 and pc3 from the last lab's ping. pc4 is a
log recorder: pc3 sends it log lines, and it never sends anything back. In this lab you find out
where those log lines go, and stop them leaking to the whole office.

| Node | Role | MAC address | IP address | Plugged into |
|---|---|---|---|---|
| `pc1`, `pc2` | PCs, room A | `…:11`, `…:12` | `192.168.1.11`, `.12` | sw1 eth1, eth2 |
| `pc3` | PC, room B | `02:00:00:00:00:13` | `192.168.1.13/24` | sw2 eth1 |
| `pc4` | log recorder, room B | `02:00:00:00:00:14` | `192.168.1.14/24` | sw2 eth2 |

## Concepts for this lab

In `switching-mac-learning` you saw a switch learn source MAC addresses into its forwarding
database (FDB). You also saw it send a frame for a known machine out of one port. This lab is about
the other case: the switch has *no* entry for the destination. It also shows how a static entry,
added by hand, overrides learning. For the full walkthrough, see `switching-reading-ethernet-vlans`.

**Three kinds of destination.** A switch treats a frame's destination in one of three ways
(the Linux bridge code in br_input.c makes the same split):

- **Broadcast (`ff:ff:ff:ff:ff:ff`):** always flooded out of every port except the one it came in on
  (the ingress port). The ports a broadcast reaches make up one **broadcast domain**. Here that is
  all four PCs, across both `sw1` and `sw2`.
- **Unknown unicast:** a normal one-machine destination MAC that is not in the FDB right now. The
  switch can't drop it, because the machine may simply not have spoken recently. So it floods the
  frame out of every other port, just like a broadcast.
- **Known unicast:** a destination MAC that is in the FDB. The switch sends the frame out of that
  one port (the egress port) only.

**How the switch tells them apart: one bit.** The switch doesn't need a list of special addresses.
It reads two bits of the destination's first byte (Request for Comments (RFC) 9542 §2.1.1):

| Bit | Name | `0` | `1` |
|---|---|---|---|
| lowest bit | **Group bit** | the address names one interface (unicast) | it names a group (multicast) |
| next bit up | **Local bit** | globally unique, from the maker's registered prefix | assigned locally |

The all-ones broadcast address is simply the group that means "everyone". This lab's PCs use
`02:00:00:00:00:1x`. Their first byte is `0x02`, binary `0000 0010`: Group bit 0 (unicast), Local
bit 1 (set by hand in the lab's startup scripts).

The Linux bridge that plays `sw1` and `sw2` makes the decision in `br_handle_frame_finish()`
(`net/bridge/br_input.c`). It runs these steps, in this order, for every frame that arrives:

```mermaid
flowchart TD
  A["Frame arrives on a port"] --> B["Learn: source MAC → this port<br/>(if learning is on)"]
  B --> C{"Group bit set?"}
  C -->|"yes, all ones"| D["Broadcast: flood"]
  C -->|"yes, other"| E["Multicast: flood,<br/>or snooped group ports"]
  C -->|"no"| F{"Destination MAC<br/>in the FDB?"}
  F -->|"yes"| G["Known unicast:<br/>one egress port"]
  F -->|"no"| H["Unknown unicast: flood"]
```

Learning comes first. So the frame that makes a switch flood also teaches it where its *sender* is.
Flooding never goes back out of the ingress port.

Each port has three separate on/off switches for flooding, all on by default (`br_if.c` sets them
when a port joins):

- `flood`: unknown unicast;
- `mcast_flood`: multicast;
- `bcast_flood`: broadcast.

`bridge -d link show dev eth1` on `sw2` prints them:

```text
    hairpin off guard off root_block off fastleave off learning on flood on mcast_flood on bcast_flood on ...
```

**Quiet hosts.** Some machines only receive and never send: a User Datagram Protocol (UDP) syslog
collector, a passive monitoring appliance, a one-way backup receiver. Keep the learning rule in
mind; this lab asks what a switch does with frames for such a machine.

**Static FDB entries.** An operator can install a **static** FDB entry by hand, pinning
`MAC -> port`. A static entry never ages out, so the destination is always known. The cost is manual
upkeep: if the device moves to another port, someone has to move the entry. (Whether learning can
move a static entry differs between switches; see the fold under Task 1.)

## When a switch doesn't know

When a switch doesn't know where a destination is, it can't drop the frame: the machine might be out
there. So it sends a copy out of **every port except the one the frame came in on**. That's called
flooding. It always gets the frame there, at the cost of sending it everywhere else too.

| The destination is… | Example | What the switch does |
|---|---|---|
| broadcast (`ff:ff:ff:ff:ff:ff`) | pc1's "who has .13?" Address Resolution Protocol (ARP) request | always floods |
| a MAC it hasn't learned (unknown unicast) | the first frame to a quiet machine | floods, until the machine sends something |
| a MAC it has learned | pc1's ping to pc3 after the ARP | sends it out of one port only |

All the machines a broadcast reaches make up one **broadcast domain**. Here that's all four, across
both switches. (Splitting one switch into several broadcast domains is what virtual LANs (VLANs) do:
the next series.)

pc3 sends pc4 its logs over syslog, on UDP port 514 (RFC 5426 §3.1). UDP needs no replies, and pc3 already knows
pc4's MAC, so pc4 sends nothing at all.

**Predict.** Which links carry pc3's log lines? Will pc1 see them?

```show
title: A frame for a machine nobody has heard from
text: Neither switch has ever seen a frame from pc4, so every log line is flooded to the whole LAN.
simulate:
  - caption: "pc3 sends a log line to pc4 over syslog, UDP port 514, addressed to pc4's MAC, 02:00:00:00:00:14. sw2 has never seen a frame with that source MAC, so it doesn't know pc4's port and floods the frame out of every other port."
    send:
      - path: [pc3, sw2, pc4]
        label: "syslog → …:14"
        color: "#e8590c"
        pdu: {proto: Syslog (UDP), Source MAC: 02:00:00:00:00:13, Destination MAC: 02:00:00:00:00:14, Source IP: 192.168.1.13, Destination IP: 192.168.1.14, Destination port: 514}
        tag: [Destination MAC, Destination port]
      - {path: [pc3, sw2, sw1], label: "syslog → …:14", color: "#e8590c"}
    ports: {sw2:eth3: {text: "…:14 unknown", tone: warn}}
  - caption: "sw1 doesn't know …:14 either, so it floods the frame out of eth1 and eth2. pc1 and pc2 each get a copy of the log line; their network cards see a destination MAC that isn't theirs and drop it."
    send:
      - {from: sw1, to: pc1, label: "syslog → …:14", color: "#e8590c"}
      - {from: sw1, to: pc2, label: "syslog → …:14", color: "#e8590c"}
    ports: {sw1:eth3: {text: "…:14 unknown", tone: warn}}
  - caption: "pc4 never sends anything, so neither switch ever learns where it is. Every log line is flooded to the whole LAN again, for as long as the logging runs."
    send:
      - {path: [pc3, sw2, pc4], label: "next line", color: "#e8590c"}
      - {path: [pc3, sw2, sw1, pc1], label: "next line", color: "#e8590c"}
      - {path: [pc3, sw2, sw1, pc2], label: "next line", color: "#e8590c"}
```

Open **Capture** on the pc1–sw1 link with the filter `udp port 514`, then run the test **pc3 sends
five log lines to the recorder**.

```text
1 0.000000000 192.168.1.13 → 192.168.1.14 Syslog 62 USER.INFO: pc3: log line 1
2 1.006545725 192.168.1.13 → 192.168.1.14 Syslog 62 USER.INFO: pc3: log line 2
```

Read that capture line field by field:

| Field | Meaning |
|---|---|
| `192.168.1.13 → 192.168.1.14` | the IP destination is `pc4`: not `pc1`, and not a broadcast |
| `Syslog` | UDP port 514 |
| `62` | the captured frame length, in bytes |
| `USER.INFO: pc3: log line 1` | the syslog message itself, in clear text |

The same frames with their Ethernet header, from `tcpdump -nnei eth1 udp port 514` on `pc1`:

```text
02:00:00:00:00:13 > 02:00:00:00:00:14, ethertype IPv4 (0x0800), length 62: 192.168.1.13.38987 > 192.168.1.14.514: SYSLOG user.info, length: 20
02:00:00:00:00:13 > 02:00:00:00:00:14, ethertype IPv4 (0x0800), length 62: 192.168.1.13.46250 > 192.168.1.14.514: SYSLOG user.info, length: 20
```

The destination MAC is pc4's, `02:00:00:00:00:14`, a unicast address (first byte `0x02`, Group bit
0). Nothing in the frame is addressed to pc1.

<details class="deeper"><summary>Going deeper: what is in those 62 bytes</summary>

| Part | Bytes |
|---|---|
| Ethernet header | 14 |
| IPv4 header | 20 |
| UDP header | 8 |
| the message `<14>pc3: log line 1` plus its newline | 20 |

The `<14>` is the syslog priority: facility 1 (user) times 8, plus severity 6 (info). That is why
the capture says `user.info` (RFC 5424 §6.2.1). The source port changes on every line because the
test opens a new UDP socket for each one.

</details>

At the same moment the two MAC tables (`bridge -s fdb show br br0 | grep -v permanent`) hold one
learned entry each, pc3's, and nothing for pc4:

```text
sw2: 02:00:00:00:00:13 dev eth1 used 3/1 master br0
sw1: 02:00:00:00:00:13 dev eth3 used 3/1 master br0
```

`used 3/1` means two things, in seconds:

- `3`: since the entry was last used to forward a frame;
- `1`: since a frame from that source last refreshed it.

A learned entry that goes unrefreshed for the bridge's aging time is deleted. On `sw2`,
`/sys/class/net/br0/bridge/ageing_time` reads `30000`. That is in hundredths of a second, so 300
seconds, the kernel's default (`BR_DEFAULT_AGEING_TIME` is `300 * HZ` in `br_private.h`). The next
lab is about this timer.

```show
title: Log lines on pc1's cable
text: Live. Run the test "pc3 sends five log lines to the recorder". Before Task 1 every line crosses here although none is addressed to pc1; after Task 1 nothing does.
live:
  link: pc1:eth1
  filter: udp port 514
  label: syslog → …:14
  color: "#e8590c"
```

pc1 receives logs addressed to pc4 (pick a packet to see its Ethernet header). This is the quiet
host problem. A switch learns only from *source* addresses, and pc4 never sends. So pc4's MAC never
enters the FDB, and every frame for it is flooded as unknown unicast across the whole broadcast
domain.

pc1's network card throws the frames away: in normal mode a card discards frames not addressed to
it. But they crossed pc1's cable. Any host running a packet capture (which puts the card in
promiscuous mode) can read them. Any receive-only host behaves this way.

**Task 1.** Tell sw2 where pc4 is, with a **static** entry: one you add by hand, which never ages
out.

```bash on:sw2
bridge fdb replace 02:00:00:00:00:14 dev eth2 master static
```

```vendors
ios-xe:
  cmd: mac address-table static 0200.0000.0014 vlan 1 interface GigabitEthernet1/0/2
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/c9000/lyr2-fwd/cdp-lldp-mac-udld/cdp-lldp-mac-udld-configuration-guide/c-configure-mac.html
eos:
  cmd: mac address-table static 0200.0000.0014 vlan 1 interface Ethernet2
  doc: https://www.arista.com/en/um-eos/eos-data-transfer
```

The command, word by word:

| Word | What it does |
|---|---|
| `replace` | adds the entry, or overwrites one that exists (so it is safe to run twice) |
| `dev eth2` | the port |
| `master` | puts the entry in the bridge's table rather than the network card's own |
| `static` | makes it permanent until deleted |

`bridge fdb show br br0` now lists it with the word `static` and no age. In this lab it lists it
twice:

```text
02:00:00:00:00:14 dev eth2 vlan 1 master br0 static
02:00:00:00:00:14 dev eth2 master br0 static
```

That isn't a mistake. Every Linux bridge port belongs to VLAN 1 by default (`default_pvid` is `1`),
even with VLAN filtering off. When you add an entry without naming a VLAN, the kernel adds it for
every VLAN on the port, plus one with no VLAN. The source says so in `br_fdb_add()` (`br_fdb.c`):
"To be nice, add/update entry for every vlan on this port".

<details class="deeper"><summary>Going deeper: static, sticky, and how Linux differs from the standard</summary>

A `static` entry never ages, but on the Linux bridge, if a frame from that source MAC arrives
on a different port, learning still moves the entry there (__fdb_update() in br_fdb.c skips the move only for
sticky entries). Linux has a separate sticky flag (bridge(8): "will not change its port due to learning"). So on Linux, `static` protects against
forgetting, and `sticky` protects against moving. Other platforms define static entries their own way, so check
your platform's documentation.

**Which wins: static or flooding off?** A static entry fixes one quiet host and keeps the rest of
the network unchanged. Turning `flood` off on a port stops *all* unknown unicast leaving it, which
also hides legitimate first frames to hosts behind that port until they speak. Ethernet VPN (EVPN), by contrast, learns MAC addresses between
switches in the control plane (RFC 7432 §1) instead of by flooding.

</details>

<details class="deeper"><summary>Going deeper: the classic production case, asymmetric routing</summary>

Cisco's guide names asymmetric routing, where the two directions of a conversation take different
routers, as a common cause of unknown-unicast flooding. Picture two Layer 3 switches, A and B, that both route into a server's VLAN.

- The server's default gateway is A, so the server's frames go only toward A.
- B's switching chip saw the server's MAC once, in an ARP reply. It ages it out after its MAC aging
  time (300 s is the default on Cisco Catalyst switches and on the Linux bridge).
- But B routes the *inbound* traffic into the VLAN. B's ARP entry for the server lasts much longer:
  4 hours by default on Cisco Internetwork Operating System (IOS).

So B keeps addressing frames to a MAC its own table no longer knows. It floods every inbound packet
to every port and trunk in the VLAN.

The fix Cisco's guide *Unicast Flooding in Switched Campus Networks* gives is to bring the
router's ARP timeout and the switches' MAC aging time close to each other, so the router re-ARPs,
and the server's reply refreshes the switch, before the MAC entry ages out.

</details>

Run the log test again with the capture still open, then **What the recorder received**.

### What happened

The capture stays empty, and the recorder still got all ten lines. sw2 now finds
`02:00:00:00:00:14` on eth2 and sends each frame out of that one port. sw1 never sees them. We
checked both sides at once while sending three lines: a capture on `pc1`'s `eth1` caught `0
packets`, one on `sw2`'s `eth2` caught all 3, and `pc4`'s `/var/log/recorder.log` ended with
`log line 1` to `log line 3`.

Step through the same log line before and after your static entry, and then the cost of that entry.

```show
title: One static entry stops the leak
text: Simulated. pc4 never sends, so only a hand-made entry can tell sw2 where it is.
tables:
  "sw2: MAC table":
    columns: [MAC address, port, type]
    rows:
      - ["02:…:13", eth1, dynamic]
simulate:
  - caption: Before the fix, a log line from pc3 has destination 02:…:14, which sw2 has never seen as a source. It's unknown unicast, so sw2 floods it out of eth2 and eth3, and sw1 floods it on to pc1 and pc2.
    send:
      - {path: [pc3, sw2, pc4], label: "syslog, dst …:14", color: "#e8590c"}
      - {path: [pc3, sw2, sw1, pc1], label: "syslog, dst …:14", color: "#c92a2a"}
      - {path: [pc3, sw2, sw1, pc2], label: "syslog, dst …:14", color: "#c92a2a"}
  - caption: Task 1 adds a static entry on sw2, 02:…:14 behind eth2. Unlike a learned entry, it never ages out.
    ports: {sw2:eth2: {text: "static …:14", tone: ok}}
    tables: {"sw2: MAC table": {set: [["02:…:14", eth2, static]]}}
  - caption: The next log line is a known unicast. sw2 sends it out of eth2 alone, and nothing crosses the uplink, so a capture on pc1's link stays empty.
    send: [{path: [pc3, sw2, pc4], label: "syslog, dst …:14", color: "#2b8a3e"}]
  - caption: "The cost: someone moves the recorder to sw2's eth1 port. The static entry still says eth2, so sw2 keeps sending every log line out of an empty port until someone edits the entry by hand."
    ports: {sw2:eth2: {text: "static · stale", tone: bad}}
```

```quiz
question: "Before Task 1, why did pc3's log lines reach pc1's cable even though they were addressed to pc4?"
choices:
  - text: "pc4 never sends, so neither switch knew its MAC, and both flooded every log line as unknown unicast"
    correct: true
    why: "Switches learn only from source addresses. A receive-only machine's MAC is never learned, so every frame for it goes out of every port in the broadcast domain."
  - text: "Syslog is sent as a broadcast"
    why: "The capture shows destination 192.168.1.14 and the Ethernet destination was pc4's own MAC. It was unicast; the switches flooded it only because they didn't know where pc4 was."
  - text: "pc1's network card asked for a copy"
    why: "A network card can't ask a switch for other hosts' traffic. pc1's card threw the frames away; they arrived only because the switches flooded them."
```

```quiz
question: "pc4 finally sends one frame of its own, and sw2 learns it dynamically. If pc4 then stays silent for 10 minutes, what happens to the log lines?"
choices:
  - text: "They are flooded again once sw2's entry ages out after 300 seconds"
    correct: true
    why: "A dynamic entry needs refreshing by frames the machine sends. After 300 seconds of silence it is deleted, pc4 is unknown again, and flooding resumes."
  - text: "They keep going out of eth2 only, because sw2 remembers it"
    why: "That is what a static entry gives you. A learned entry is forgotten after the aging time if the machine is silent."
  - text: "They are dropped until pc4 speaks again"
    why: "An unknown destination is flooded, not dropped. The recorder still gets its logs; everyone else gets them too."
```

```quiz
question: "Why does a switch flood a unicast frame for an unknown MAC instead of dropping it?"
choices:
  - text: "The machine may well exist and simply hasn't sent anything yet; flooding makes sure the frame still arrives"
    correct: true
    why: "An empty table entry doesn't mean the host is gone. Flooding trades some wasted bandwidth for delivering the frame, and if the machine replies, the reply teaches the switch the way."
  - text: "Unknown frames might be broadcasts in disguise"
    why: "The switch can tell a broadcast from a unicast by the destination address itself. Unknown unicast is flooded for a different reason: the switch doesn't know the port."
  - text: "The switch needs every host to reply so it can learn them"
    why: "Flooding isn't a request for replies. The frame is delivered only to the host that owns the MAC; the others discard it silently."
```

The fix has a cost: if someone moves pc4 to another port, sw2 keeps sending its logs to the old one.
The other fix is to make the quiet machine speak now and then, so the switches learn it.

## Summary

- A switch floods a frame when the destination is a broadcast or when it has no entry for a unicast address. Flooding sends a copy out of every port except the one it came in on.
- The machines a broadcast reaches form one broadcast domain. Here that is all four PCs, across both switches.
- One bit in the first byte of the destination tells the switch whether the address names one interface or a group.
- A machine that only receives is never learned, so every frame for it is flooded to the whole broadcast domain.
- Your capture showed log lines for the recorder on another PC's cable, where anyone who captures can read them.
- You added a static entry for the recorder. The switch then sent each line out of one port, and the capture stayed empty.
- A static entry has a cost: if the machine moves to another port, someone has to move the entry.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Flooding | sending a copy out of every port except the one the frame came in on | When a switch doesn't know |
| Broadcast domain | all the machines a broadcast reaches | When a switch doesn't know |
| Unknown unicast | a frame for one machine whose address is not in the table | Concepts for this lab |
| Known unicast | a frame for an address in the table, sent out of one port only | Concepts for this lab |
| Ingress and egress port | the port a frame came in on, and the port it goes out of | Concepts for this lab |
| Group bit | the lowest bit of the first byte: 0 names one interface, 1 names a group | Concepts for this lab |
| Quiet host | a machine that only receives and never sends, so it is never learned | Concepts for this lab |
| Static entry | an entry added by hand that never ages out | Concepts for this lab |
| Sticky entry | a Linux entry that learning cannot move to another port | When a switch doesn't know |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-mac-flooding
```

## Security lens

- Flooding hands traffic to every port. Anyone who can capture on one can read what others send to
  a quiet machine, as you just did.
- Notice it: capture on an access port with `not ether host <its own MAC> and not broadcast`; there
  should be almost nothing.
- Stop it: static entries for machines that only receive, or block unknown-unicast flooding to
  ports that don't need it (`bridge link set dev eth1 flood off` on Linux).

The second fix in that list turns flooding off on one port instead of telling the switch where the
quiet machine is.

```show
title: Unknown-unicast flooding switched off on pc1's port
text: Simulated, with no static entry on sw2 and flood off on sw1's eth1.
start:
  ports:
    sw1:eth1: {text: "flood off", tone: warn}
simulate:
  - caption: pc3 sends a log line for pc4, which is still unknown, so sw2 floods it out of eth2 and eth3.
    send:
      - {path: [pc3, sw2, pc4], label: "dst …:14", color: "#e8590c"}
      - {path: [pc3, sw2, sw1], label: "dst …:14", color: "#e8590c"}
  - caption: sw1 floods it out of eth2 (pc2) as before, but eth1 no longer receives unknown unicast floods, so nothing reaches pc1's cable.
    send:
      - {from: sw1, to: pc2, label: "dst …:14", color: "#c92a2a"}
      - {from: sw1, to: pc1, label: "dst …:14", color: "#e8590c", drop: "flood off"}
  - caption: Known unicast and broadcasts still reach pc1, so ARP keeps working. But a frame for a host behind eth1 that sw1 hasn't learned yet would be lost too, so this suits ports whose hosts always talk first.
    send: [{path: [pc3, sw2, sw1, pc1], label: "ARP broadcast", color: "#1c7ed6"}]
```

## Further consideration

1. Unknown unicast flooding is invisible until someone captures on the wrong port. How would you
   detect it across a large campus without capturing everywhere?
2. Static entries fix a silent host but go stale when it moves. When is that trade worth it, and how
   would you keep them correct for years?

## Reference

- Radia Perlman, ["An Algorithm for Distributed Computation of a Spanning Tree in an Extended LAN"](https://prl.khoury.northeastern.edu/img/p-sigcomm-1985.pdf), ACM SIGCOMM 1985: transparent bridges listen to every packet, forward it and learn station locations; stations need no change (Introduction)
- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): Bridges and Bridged Networks (the filtering database)
- [RFC 7432](https://www.rfc-editor.org/rfc/rfc7432.html): EVPN learns MAC addresses in the control plane (§1) (Going deeper: static and sticky)
- [Cisco Catalyst 9300 port security guide, default settings](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-3/configuration_guide/sec/b_173_sec_9300_cg/port_security.html): MAC address table aging time 300 seconds (Going deeper: asymmetric routing)
- [bridge(8), `sticky`](https://man7.org/linux/man-pages/man8/bridge.8.html) (Going deeper: static and sticky)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `bridge fdb add … static`,
  `bridge link set … flood`
- [Linux kernel `net/bridge/br_fdb.c`, `__fdb_update()`](https://github.com/torvalds/linux/blob/master/net/bridge/br_fdb.c): learning moves any non-sticky entry, static included (Going deeper: static and sticky)
- [Cisco: Unicast Flooding in Switched Campus Networks](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-6000-series-switches/23563-143.html): asymmetric routing and the ARP/MAC timer fix (Going deeper: asymmetric routing)
- [RFC 9542 §2.1.1](https://www.rfc-editor.org/rfc/rfc9542.html#section-2.1.1): the Group and Local bits of a MAC address; replaces RFC 7042 (Concepts)
- [Linux kernel `net/bridge/`](https://github.com/torvalds/linux/tree/master/net/bridge): `br_input.c` `br_handle_frame_finish()` (learn, classify, look up, flood), `br_forward.c` `br_flood_port()` (the three flood flags), `br_if.c` (flags on by default), `br_private.h` (`BR_DEFAULT_AGEING_TIME` 300 s), `br_fdb.c` `br_fdb_add()` (one entry per VLAN)
- [RFC 5426 §3.1](https://www.rfc-editor.org/rfc/rfc5426.html#section-3.1): syslog over UDP, port 514
- [RFC 5424 §6.2.1](https://www.rfc-editor.org/rfc/rfc5424.html#section-6.2.1): syslog priority = facility × 8 + severity
- Live output from this lab (kernel 6.8): `tcpdump -e` on pc1, `bridge -s fdb show`, `bridge -d link show`, `ageing_time`, before and after Task 1
- [Cisco: ARP timeout Q&A](https://www.cisco.com/c/en/us/support/docs/ip/address-resolution-protocol-arp/117398-qanda-arp-timeout-00.html): the 4-hour default ARP timeout (Going deeper: asymmetric routing)
