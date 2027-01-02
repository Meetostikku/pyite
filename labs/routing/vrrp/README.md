# First-hop redundancy with VRRP

## Introduction

**What VRRP is.** The Virtual Router Redundancy Protocol (VRRP) lets two or more routers on one network share a single gateway address, so the hosts keep the same gateway when one router dies.

**The problem it solves: a single default gateway fails silently.** A host is given one default gateway Internet Protocol (IP) address, either typed in or handed out by the Dynamic Host Configuration Protocol (DHCP). It learns the gateway's Media Access Control (MAC) address with the Address Resolution Protocol (ARP) and caches it. The host only invalidates its gateway route if its *own* network interface goes down.

But the host plugs into a switch, not straight into the router. So when the router dies, the host's link stays up. The host keeps sending frames into a black hole until an operator steps in.

**Where it came from.** The reading `routing-reading-gateway-and-route-choice` tells VRRP's story. In short: the first standard was Request for Comments (RFC) 2338, published in April 1998 by nine authors from Ascend Communications, Microsoft, Nokia, Digital Equipment Corp. and International Business Machines (IBM) Corporation. Its election process "provides dynamic fail over in the forwarding responsibility should the Master become unavailable" ([RFC 2338](https://www.rfc-editor.org/rfc/rfc2338.html)). Version 3, in RFC 5798 (March 2010), covers both IPv4 and IPv6, and RFC 9568, by A. Lindem and A. Dogra in April 2024, is its current text.

**Where this lab fits.** This is the first of the module's three labs on gateways and route choice, after the reading above. The next two, `routing-route-selection` and `routing-redistribution`, turn from the gateway to the routing table: which source wins when several offer the same route, and what happens when routes are copied between protocols.

## Before you start

This lab assumes two earlier labs:

- `routing-static`: what a default gateway does, how a router uses its route table, and how ARP finds a neighbor's hardware address.
- `routing-bfd`: why a protocol's own hellos detect failures slowly. VRRP has hellos too.

You should also know that a switch learns which port each hardware address is on from the frames that arrive.

## Scenario

A small office has one Local Area Network (LAN) on the switch `sw1`, with the PC `h1` on it. Two
routers sit on that LAN: `r1`, with the fast uplink to the core router `r3`, and `r2`, with a slower
backup uplink. Behind `r3` is the server `h2`.

Today every PC uses `r1`'s own address, `192.168.1.2`, as its gateway, so `r2` does nothing for
them. Your job: make the gateway survive the loss of either router with VRRP, make sure the right router leads, and close the gap VRRP can't see by
itself.

| Node | Role | Addresses |
|---|---|---|
| `h1` | office PC | eth1 `192.168.1.10/24`, gateway `192.168.1.2` today |
| `sw1` | office switch (a Linux bridge) | eth1 → h1, eth2 → r1, eth3 → r2 |
| `r1` | gateway A, FRRouting (FRR) | eth1 `192.168.1.2/24` (LAN), eth2 `10.0.1.0/31` → r3 (cost 10), lo `10.255.0.1/32` |
| `r2` | gateway B, FRR | eth1 `192.168.1.3/24` (LAN), eth2 `10.0.2.0/31` → r3 (cost 100), lo `10.255.0.2/32` |
| `r3` | core router, FRR | eth1 `10.0.1.1/31`, eth2 `10.0.2.1/31`, eth3 `192.168.2.1/24`, lo `10.255.0.3/32` |
| `h2` | server | eth1 `192.168.2.10/24`, gateway `.1` |

The virtual gateway you'll build is `192.168.1.1`. The three routers run Open Shortest Path First
(OSPF) between them. Here it's only a source of routes, which you'll meet properly in the OSPF
module: each router tells the others which networks it can reach, and stops saying so when it can't.

## Concepts for this lab

For the full background on first-hop redundancy, route preference and redistribution, read `routing-reading-gateway-and-route-choice`. Everything this lab needs is taught here.

### One virtual router, shared by several real ones

**Virtual Router Redundancy Protocol version 3 (VRRPv3)** (RFC 9568, which obsoletes RFC 5798) solves this. Several routers on a LAN share one **virtual router** identity, made of three pieces:

| Piece | What it is |
|---|---|
| **Virtual Router ID (VRID)** | a number from 1 to 255 that names the group |
| virtual IP address | the gateway address the hosts are given |
| **virtual MAC address** | fixed by the VRID (RFC 9568 §7.3): `00:00:5e:00:01:{VRID}` for IPv4 (`00:00:5e:00:01:01` for VRID 1), `00:00:5e:00:02:{VRID}` for IPv6 |

The virtual IP and virtual MAC never change during a failover, so hosts never need to reconfigure their gateway or flush their ARP cache.

One router, the **Active Router**, answers ARP for the virtual IP, sends periodic **Advertisement** packets and forwards the traffic. FRR's command-line interface (CLI) and the earlier RFCs call it the **Master**, and so does this lab. All the other routers are **Backup** routers that listen passively.

### What an advertisement carries

Advertisements are IPv4 protocol **112**, sent to the multicast address `224.0.0.18` (Ethernet `01:00:5e:00:00:12`) with **Time to Live (TTL) 255**. RFC 9568 §7.1 makes receivers discard any advertisement whose TTL isn't 255. That stops an attacker off the LAN from spoofing a higher-priority Master.

Each advertisement carries:

- Version `3` and Type `1`;
- the VRID;
- the Priority, `0–255`;
- Count IP, the number of virtual addresses;
- the **Maximum Advertisement Interval**, a 12-bit field in **centiseconds**. The default is `100` cs, 1 second. It allows sub-second timers down to 10 ms, unlike VRRPv2's 1-second minimum;
- a checksum over the VRRP message (RFC 9568 §5.2.8 adds a pseudo-header only for IPv6).

```figure
type: header
title: VRRPv3 Advertisement, IPv4
note: "Layout from RFC 9568 §5.1."
fields:
  - {name: Version, bits: 4, value: 3, about: "VRRP version"}
  - {name: Type, bits: 4, value: 1, about: "Message type: 1 is Advertisement"}
  - {name: Virtual Router ID, short: VRID, bits: 8, about: "Which virtual router (1-255) this advertisement is for"}
  - {name: Priority, bits: 8, about: "Higher wins the election (255 = owns the virtual IP, 0 = giving up)"}
  - {name: Count IPvX Addr, short: Count IP, bits: 8, about: "How many virtual addresses follow"}
  - {name: Rsvd, bits: 4, about: "Reserved, must be 0"}
  - {name: Max Advertise Interval, short: Max Adv Int, bits: 12, highlight: true, about: "How often the Master advertises, in centiseconds (1/100 s)"}
  - {name: Checksum, bits: 16, about: "Covers the VRRP message only; the standard adds a pseudo-header just for IPv6"}
  - {name: Virtual IPv4 Addresses, short: Virtual IPs, bits: var, about: "The shared gateway address or addresses, 4 bytes each"}
```

### State machine, election, and timer math

Every VRRP router runs a three-state machine (RFC 9568 §6.4):

```mermaid
stateDiagram-v2
  [*] --> Initialize
  Initialize --> Master: priority == 255 (address owner)
  Initialize --> Backup: priority < 255
  Backup --> Master: Master_Down_Interval expires, or Skew_Time after a prio-0 advert
  Master --> Backup: higher priority advert received (equal priority: tie-break, Part 2)
  Backup --> Initialize: interface down / shutdown
  Master --> Initialize: interface down / shutdown (sends prio-0 advert)
```

Election and failover follow exact rules (RFC 9568 §6.1, §6.4.2–§6.4.3):

- **Priority** (`0–255`, default `100`). The highest wins. `255` is reserved for the address owner, a router whose real interface IP equals the virtual IP. `0` is sent by a Master shutting down gracefully, so a Backup takes over after only `Skew_Time` instead of waiting for three missed advertisements.
- **Timers.** `Skew_Time = ((256 − Priority) × Master_Adver_Interval) / 256`, and `Master_Down_Interval = (3 × Master_Adver_Interval) + Skew_Time`. RFC 9568 §6.1 renames the last two Active_Adver_Interval and Active_Down_Interval; FRR's output still says Master.
- **Preemption** (`preempt`, on by default). A higher-priority Backup ignores lower-priority advertisements and becomes Master once its `Master_Down_Interval` expires. An equal-priority Backup **never** preempts a working Master. Two equal-priority Masters can still meet, for example after a switch partition heals; RFC 9568 §6.4.3 breaks that tie, and Part 2 lets you predict how.
- **Gratuitous ARP.** The instant a Backup becomes Master, it broadcasts a gratuitous ARP for the virtual IP, sourced from the virtual MAC. (RFC 9568 §6.4.2 calls it a broadcast gratuitous ARP message; FRR's documentation says it sends gratuitous ARP requests.) Every switch on the LAN then updates its MAC forwarding table to the new Master's port at once.

**Worked example.** Two Backup routers share VRID 10, with a 100 cs (1 s) advertisement interval. Router X has priority `150` and Router Y has priority `100`:

| | Router X, priority 150 | Router Y, priority 100 |
|---|---|---|
| `Skew_Time` | `((256 − 150) × 100) / 256 = 41.4` cs, about 410 ms | `((256 − 100) × 100) / 256 = 60.9` cs, truncated to `600 ms` in FRR |
| `Master_Down_Interval` | `3.41 s` | `3.60 s` |

If the Master dies, X's timer expires about 190 ms earlier. X claims Master and sends an advertisement before Y's timer finishes, which avoids a duplicate-Master collision.

### Uplink blindness and anycast gateways

VRRP only monitors advertisements on the LAN interface. Suppose the Master loses its upstream link to the core network. It keeps sending LAN advertisements at full priority, stays Master, and black-holes every host's outbound traffic. Operators close this gap in two ways:

- **Interface or object tracking:** the Master's VRRP priority drops automatically when the uplink fails, so the Backup preempts it.
- **A backup route** across the LAN, pointing at the peer router. It works even without changing Master, though packets cross the LAN twice.

In modern data center fabrics running Ethernet Virtual Private Network (EVPN), **anycast gateways** (RFC 9135) can replace active/standby VRRP entirely. Every leaf switch holds the same gateway IP and MAC at the same time, so each leaf answers ARP for the gateway itself. Part 5 shows why that works there and not on this LAN.

<details class="deeper"><summary>Going deeper: one advertisement, byte by byte</summary>

The capture line in Part 2 says `length 46` for the frame and `length 12` for VRRP. Here is where every byte goes, with this lab's values:

| Layer | Field | Value | Size |
|---|---|---|---|
| Ethernet | Destination MAC | `01:00:5e:00:00:12` (the multicast MAC for `224.0.0.18`) | 6 bytes |
| | Source MAC | `00:00:5e:00:01:01`, the **virtual** MAC, not `r1`'s own | 6 bytes |
| | EtherType | `0x0800` | 2 bytes |
| IPv4 | Source address | `192.168.1.2`, the sender's **real** address | 20-byte header |
| | Destination address | `224.0.0.18` | |
| | Protocol, TTL | `112`, `255` | |
| VRRP | Version, Type | `3`, `1` (Advertisement) | 1 byte |
| | VRID | `1` | 1 byte |
| | Priority | `100` | 1 byte |
| | Count IPvX Addr | `1` | 1 byte |
| | Reserved, Max Adver Int | `0`, `100` centiseconds (12 bits) | 2 bytes |
| | Checksum | over the VRRP message (RFC 9568 §5.2.8 adds a pseudo-header only for IPv6; FRR also includes one for IPv4 by default, `checksum-with-ipv4-pseudoheader`) | 2 bytes |
| | IPvX Address | `192.168.1.1` | 4 bytes |

The two source fields answer different questions. The virtual source MAC keeps the switch's table pointing at the master's port for the virtual MAC, refreshed every second. The real source IP tells the backups *which* router is master, and is what the equal-priority tie-break compares. Because the TTL must be exactly 255 on arrival (RFC 9568 §7.1), an advertisement can't come from beyond the LAN, though anyone *on* the LAN can send one (Security lens).

</details>

### Reading the `show` output in this lab

| Command / field | Meaning |
|---|---|
| `Status (v4) Master / Backup` (`show vrrp`) | Current VRRP state machine role for IPv4 |
| `Master Down Interval (v4) 3600 ms` (`show vrrp`) | `3 × Master_Adver_Interval + Skew_Time` before this Backup takes over |
| `vrid 1, prio 100, intvl 100cs` (`tcpdump`) | VRID, configured priority, and advertisement interval in centiseconds (100 cs = 1 s) |
| `00:00:5e:00:01:01` (`ip neigh`) | Deterministic VRRPv3 IPv4 virtual MAC for VRID 1 |

## Part 1 — One gateway is one point of failure

### The idea

A PC sends everything that isn't on its own LAN to one address: its gateway. It learns that address
once, from its settings or from DHCP, and then trusts it.
It doesn't check whether the gateway is still alive, and it has no list of spares to try.

So a second router on the LAN doesn't help by itself. It's like an office with two receptionists,
where every visitor has been given one receptionist's name: if she's out, nobody thinks to ask the
other one.

### See it happen

```bash on:h1
ip route
ping -c3 -W1 192.168.2.10
```

**Predict:** you unplug `r1` from the switch. `r2` is up and has its own path to `h2`. Does `h1`
still reach `h2`?

Start **Steady ping h1 → h2 (30 s)** in the **Tests** panel, then pull the cable from your own shell (or
right-click the `sw1`–`r1` link and choose **Take link down**):

```console
labctl link routing-vrrp r1:eth1 down
```

Watch the ping for ten seconds, then put the cable back:

```console
labctl link routing-vrrp r1:eth1 up
```

### What happened

Every ping failed until the cable came back. `h1`'s routes say `via 192.168.1.2`, and nothing else
on the LAN answers for that address. `r2` was healthy the whole time, but no packet was ever sent
to it.

```mermaid
flowchart TD
  H["h1: gateway 192.168.1.2"] --> R1["r1 (cable pulled)"]
  H -.->|never asked| R2["r2: healthy, idle"]
```

```show
title: h1 keeps sending to a gateway that isn't there
text: Before VRRP. h1's gateway is r1's own address, 192.168.1.2.
tables:
  "h1: neighbor cache":
    columns: [ip, mac]
    rows: [["192.168.1.2", "r1 eth1"]]
simulate:
  - caption: h1 frames every packet for 192.168.2.10 with r1's MAC as the destination MAC. sw1 sends them out eth2 toward r1.
    send: [{path: [h1, sw1, r1, r3, h2], label: "dst MAC r1", color: "#e8590c"}]
  - caption: The sw1–r1 cable is pulled. h1's own link is still up, so it keeps using the same route and the same MAC. sw1 has nowhere to send the frames.
    links: {r1:eth1: down}
    send: [{path: [h1, sw1], label: "dst MAC r1", color: "#c92a2a", drop: "r1 unreachable"}]
  - caption: r2 sits on sw1's eth3 with a working path to h2, but no frame is ever addressed to it.
    ports: {r2:eth1: {text: "idle", tone: muted}}
```

```quiz
question: "Why does a second route on h1 toward r2, with a worse metric, not fix the outage?"
choices:
  - text: "h1 only drops a route when its own link goes down, and h1's link to sw1 stays up"
    correct: true
    why: "Hosts have no way to tell a dead gateway behind a switch. The fix has to keep the gateway address alive."
  - text: "Linux doesn't allow two default routes"
    why: "It allows them with different metrics; the better one just never gets withdrawn."
  - text: "r2 has no route to h2"
    why: "r2 does have its own path to h2 via r3. The problem is that h1 never sends to it."
```

You could give PCs a second route to `r2` with a worse metric. It doesn't work: a PC only drops a
route when its own link goes down, and `h1`'s link to the switch never did. The fix has to be on the
routers' side: the gateway **address** must survive, whichever router owns it.

## Part 2 — A virtual router

### The idea

VRRP lets several routers on a LAN act as one **virtual router**. They share an IP address and a
MAC address that belong to no single box. One router, the **master**, answers for them and forwards
the traffic. (RFC 9568, the standard, calls it the *Active Router*; FRR and the earlier RFCs say
master.) The others are **backups**: they listen, and one of them
takes over if the master goes quiet.

The PCs never notice. They keep sending to the same IP address and the same MAC address; only the
switch port behind that MAC changes.

### How it works

The routers in a group share a VRID, here `1`.

| Piece | Value here | What it's for |
|---|---|---|
| virtual IP address | `192.168.1.1` | the gateway the PCs are given |
| virtual MAC | `00:00:5e:00:01:01` | `00:00:5e:00:01:` plus the VRID (RFC 9568 §7.3); the master answers ARP with it |
| advertisement | every 1 s, to `224.0.0.18`, IP protocol 112 | the master saying "I'm still here, priority N" |
| Master_Down_Interval | 3 × interval + skew time | how long backups wait before taking over |

The **skew time** is `(256 − priority) / 256` of an interval, so a backup with a higher priority
gives up waiting first. When a backup takes over, it sends a **gratuitous ARP**: an ARP message about
the virtual IP that nobody asked for. It is broadcast from the virtual MAC, so the switch learns the
MAC's new port at once.

```show
title: The master advertises; a backup takes over when it stops
text: Adverts go to every router on the LAN. After three missed adverts (plus the skew time) r2 becomes master.
simulate:
  - caption: "r1 is master for VRID 1. Every second it multicasts an advertisement to 224.0.0.18 on the LAN; r2, the backup, hears it and stays quiet."
    send:
      - path: [r1, sw1, r2]
        label: "advert vrid 1 prio 100"
        color: "#1c7ed6"
        pdu: {proto: VRRP Advertisement, Source IP: 192.168.1.2, Destination IP: 224.0.0.18, VRID: 1, Priority: 100, Virtual IP: 192.168.1.1}
        tag: [VRID, Priority]
      - {path: [r1, sw1, r2], label: "advert vrid 1 prio 100", color: "#1c7ed6", at: 1.4}
  - caption: "r1's cable is pulled and the adverts stop. r2 doesn't jump at once: it waits three missed intervals plus its skew time, (256 − 100) / 256 of an interval."
    links: {r1:eth1: down}
    ports: {r2:eth1: {text: "waiting ~3.6 s", tone: warn}}
  - caption: "r2 becomes master. It sends a gratuitous ARP saying 192.168.1.1 is at the virtual MAC 00:00:5e:00:01:01, so sw1 learns that MAC on r2's port, and starts advertising itself."
    send:
      - path: [r2, sw1, h1]
        label: "gratuitous ARP .1"
        color: "#2b8a3e"
        pdu: {proto: ARP (gratuitous), Sender IP: 192.168.1.1, Sender MAC: "00:00:5e:00:01:01", Destination MAC: ff:ff:ff:ff:ff:ff}
        tag: [Sender IP, Sender MAC]
      - from: r2
        to: sw1
        label: "advert vrid 1 prio 100"
        color: "#1c7ed6"
        at: 0.6
        pdu: {proto: VRRP Advertisement, Source IP: 192.168.1.3, Destination IP: 224.0.0.18, VRID: 1, Priority: 100, Virtual IP: 192.168.1.1}
        tag: [Source IP]
    ports: {r2:eth1: {text: master, tone: ok}}
```

```show
title: One advertisement, field by field
text: r1 is master of VRID 1 after Task 1.
simulate:
  - caption: r1 sends from the virtual MAC and its own IP address, destination 224.0.0.18 (MAC 01:00:5e:00:00:12), IP protocol 112, TTL 255. sw1 floods it.
    send:
      - {path: [r1, sw1, r2], label: "advert", color: "#1c7ed6", pdu: {proto: VRRPv3 Advertisement, Src MAC: "00:00:5e:00:01:01", Dst MAC: "01:00:5e:00:00:12", Source IP: "192.168.1.2", Destination IP: "224.0.0.18", IP protocol: "112", TTL: "255", VRID: "1", Priority: "100", Max Adv Int: 100 cs, Virtual IPs: "192.168.1.1"}, tag: [VRID, Priority]}
      - {path: [r1, sw1, h1], label: "advert", color: "#1c7ed6"}
  - caption: r2 hears it and restarts its Master_Down_Timer at 3,600 ms. h1 ignores it; it only cares that ARP for 192.168.1.1 returns 00:00:5e:00:01:01.
    ports: {r2:eth1: {text: "Backup, timer 3.6 s", tone: info}, r1:eth1: {text: Master, tone: ok}}
```

FRR runs VRRP in its `vrrpd` daemon. On Linux, the virtual MAC lives on its own small interface,
`vrrp4-1`, stacked on `eth1`. The lab created it on both routers at boot (see `exec` in
`lab.yaml`), and `vrrpd` holds it down until that router is master.

**Task 1.** Create VRRP group 1 with the address `192.168.1.1` on `r1`, then on `r2`, and point
`h1` at the new gateway:

```on:r1
configure terminal
interface eth1
 vrrp 1 ip 192.168.1.1
exit
end
```

```on:r2
configure terminal
interface eth1
 vrrp 1 ip 192.168.1.1
exit
end
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet0/0/0
     vrrp 1 ip 192.168.1.1
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp_fhrp/configuration/xe-16-10/fhp-xe-16-10-book/fhp-vrrp.html
```

```bash on:h1
ip route replace 10.0.0.0/8 via 192.168.1.1
ip route replace 192.168.0.0/16 via 192.168.1.1
```

Give it five seconds, then look on both routers and on `h1`:

```on:r1
show vrrp
```

```vendors
ios-xe:
  cmd: show vrrp brief
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp_fhrp/configuration/xe-16-10/fhp-xe-16-10-book/fhp-vrrp.html
junos:
  cmd: show vrrp
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-vrrp.html
```

```bash on:h1
ping -c3 -W1 192.168.2.10
ip neigh show 192.168.1.1
tcpdump -ni eth1 -e -c3 vrrp
```

### What happened

`show vrrp` on `r1` says `Status (v4) Master`; on `r2` it says `Backup`. Both show
`Master Down Interval (v4) 3600 ms`: three 1-second adverts plus a 600 ms skew for priority 100.
The skew is `((256 − 100) × 100 cs) / 256 = 60.9 cs`, truncated to `600 ms`.
`h1`'s neighbor entry for `192.168.1.1` is `00:00:5e:00:01:01`, the virtual MAC, not either
router's own.

The capture shows the master's adverts, one a second:

```text
00:00:5e:00:01:01 > 01:00:5e:00:00:12, ethertype IPv4 (0x0800), length 46: 192.168.1.2 > 224.0.0.18: VRRPv3, Advertisement, vrid 1, prio 100, intvl 100cs, length 12
```

They come from the virtual MAC and from `r1`'s own IP address, so the backup knows who the master
is. `intvl 100cs` is the interval in centiseconds: VRRPv3 can go below a second.

`r1` became master because you configured it first. A backup with the **same** priority never takes
over from a working master (RFC 9568 §6.4.2), so whoever starts first keeps the job.

### Pull the master's cable

**Predict:** you pull `r1`'s cable again. Who answers for `192.168.1.1`, and when `r1` comes back,
does it take the job back?

Run **Steady ping h1 → h2 (30 s)** again, then:

```console
labctl link routing-vrrp r1:eth1 down
```

```on:r2
show vrrp summary
```

```console
labctl link routing-vrrp r1:eth1 up
```

```on:r1
show vrrp summary
```

`r2` becomes master and the ping keeps going. Open **Flows → History** and filter for VRRP: the
last advert from `192.168.1.2` and the first from `192.168.1.3` are about 3.6 s apart, the
Master_Down_Interval.

When the cable is back, `r1` stays `Backup`. For a moment both routers were master: `r1` had heard
nobody while its cable was out. When two masters with the same priority hear each other, the one
with the higher primary IP address keeps the job (RFC 9568 §6.4.3), and `.3` beats `.2`.

```show
title: Two masters for a moment, then the address tie-break
text: r1's cable comes back after r2 took over. Both have priority 100.
start:
  ports: {r1:eth1: {text: "Master (alone)", tone: warn}, r2:eth1: {text: Master, tone: ok}}
simulate:
  - caption: While its cable was out, r1 heard nobody and made itself master too. Now each hears the other's advert at equal priority.
    send:
      - {path: [r1, sw1, r2], label: "prio 100, src .2", color: "#1c7ed6"}
      - {path: [r2, sw1, r1], label: "prio 100, src .3", color: "#1c7ed6", at: 0.3}
  - caption: Equal priority, so the higher primary IP address wins. 192.168.1.3 beats 192.168.1.2, and r1 steps back to Backup.
    ports: {r1:eth1: {text: Backup, tone: info}, r2:eth1: {text: Master, tone: ok}}
    send: [{path: [h1, sw1, r2, r3, h2], label: "dst MAC 00:00:5e:00:01:01", color: "#e8590c"}]
```

> **Think about it:** a real backup only takes traffic once it's master. Why do you think the ping
> here lost so little? (See Implementation notes.)

```quiz
question: "h1's neighbor entry for 192.168.1.1 shows 00:00:5e:00:01:01. Why is that the MAC, rather than r1's own?"
choices:
  - text: "The master answers ARP with the virtual MAC, so h1's cache stays right whichever router is master"
    correct: true
    why: "On failover only the switch has to learn a new port for the MAC; h1 changes nothing."
  - text: "Because h1 learned it from DHCP"
    why: "h1's route was set by hand; the MAC comes from ARP."
  - text: "It's the MAC the manufacturer assigned to r1's interface"
    why: "00:00:5e:00:01:xx is the VRRP range; the last byte is the VRID."
```

```quiz
question: "r1 was configured first and became master, both at priority 100. When r1's cable is pulled and returned, who is master afterwards?"
choices:
  - text: "r2, because two equal-priority masters keep the one with the higher IP address, 192.168.1.3"
    correct: true
    why: "r1 made itself master while isolated, then lost the tie-break when it heard r2."
  - text: "r1, because it was master first"
    why: "Who started first only matters until the tie-break between two masters."
  - text: "Both stay master"
    why: "They hear each other again, so one steps back."
```

```quiz
question: "How long does r2 wait after r1's last advert before taking over, with priority 100 and a 1 s interval?"
choices:
  - text: "About 3.6 s: three intervals plus a 600 ms skew"
    correct: true
    why: "Skew is (256 − priority)/256 of an interval, so higher-priority backups give up waiting sooner."
  - text: "Exactly 1 s, one missed advert"
    why: "VRRP waits for three missed adverts plus skew, to ride out a single lost packet."
  - text: "40 s, like OSPF's dead interval"
    why: "VRRP's timers are its own and much faster."
```

<details class="deeper"><summary>Going deeper: the failover, step by step, and what happens when the cable returns</summary>

**Master fails** (RFC 9568 §6.4.2):

1. `r2`, as backup, restarts its Master_Down_Timer (3.6 s for priority 100) every time it hears an acceptable advertisement.
2. `r1` goes silent. Nothing happens for up to 3.6 s: there's no other failure signal.
3. The timer expires. `r2` sends an advertisement at once, broadcasts a gratuitous ARP for `192.168.1.1` from `00:00:5e:00:01:01`, and starts forwarding frames sent to the virtual MAC.
4. `sw1` sees the virtual MAC arrive on `r2`'s port and moves its table entry there. `h1`'s ARP entry still says `00:00:5e:00:01:01`, so it never notices.

The outage is the Master_Down_Interval plus the time the new master takes to send its gratuitous ARP and the switches take to relearn the virtual MAC, which is usually small next to it. A master that shuts its group down cleanly sends one advertisement with priority 0 first (RFC 9568 §6.4.3), and the backup then waits only its skew time, 0.6 s here.

**Cable returns** (RFC 9568 §6.4.3): while cut off, `r1` heard nothing and made itself master too. Now each master receives the other's advertisements. A master that hears a *higher* priority, or an *equal* priority from a higher primary IP address, steps down to backup; otherwise it ignores the advertisement and sends its own.

With equal priorities, `r1` (`.2`) hears `r2` (`.3`) and steps down; `r2` hears `r1`, discards the advertisement and immediately sends one of its own. The brief dual-master moment is harmless on a healed LAN, because the switch only ever has one port for the virtual MAC at a time.

</details>

## Part 3 — Choosing the master: priority and preemption

### The idea

The design says `r1` should lead: its uplink is the fast one. Right now `r2` leads, by accident of
timing. VRRP lets you say which router you want with a **priority** from 1 to 254 (default 100).
The highest priority wins. Two values are special: 255 means "I own this address" (it's one of my
real addresses), and 0 means "I'm resigning, take over now".

**Preemption** decides what a higher-priority backup does when a lower-priority master is working.
With preempt on (the default), it ignores the master's adverts, its timer runs out, and it takes
over. With preempt off, it waits for the master to fail.

```mermaid
flowchart TD
  A["backup hears an advert"] --> B{"advert priority vs mine"}
  B -->|"higher or equal"| C["stay backup, restart the timer"]
  B -->|"lower, preempt on"| D["ignore it; timer runs out; become master"]
  B -->|"lower, preempt off"| C
```

**Predict:** you set `r1`'s priority to 200. Does it take over at once, after a few seconds, or
only when `r2` fails?

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

**Task 2.** Raise `r1`'s priority to 200:

```on:r1
configure terminal
interface eth1
 vrrp 1 priority 200
exit
end
show vrrp summary
```

A few seconds later:

```on:r1
show vrrp summary
```

```bash on:h1
traceroute -n -q1 -w1 192.168.2.10
```

### What happened

If you pulled the cable in Part 2, hop 1 of the first traceroute was `192.168.1.3`: `r2` was
forwarding, and `h1`'s traffic took the slow uplink. Hop 2 still read `10.0.1.1`, the `r3` end of the
fast link, even though the probe reached `r3` over the slow one. That's because `r3` sends its Time
Exceeded from the interface the reply leaves by, and its route back to `h1` goes through `r1`.

About three seconds after the commit, `r1` shows `200 … Master` and hop 1 is `192.168.1.2`.

It wasn't instant. As a backup with preempt on, `r1` simply stopped listening to `r2`'s lower-priority
adverts, and waited out its own Master_Down_Interval: 3 s plus a skew of `(256 − 200)/256` s. Then it
advertised priority 200, and `r2` stepped down.

```show
title: r1 preempts with priority 200
text: Task 2. r2 is master at 100; r1 is backup and now has priority 200, preempt on.
simulate:
  - caption: r1 hears r2's priority-100 adverts but, with preempt on, ignores adverts with a lower priority than its own. Its Master_Down_Timer keeps running.
    send: [{path: [r2, sw1, r1], label: "prio 100", color: "#1c7ed6", pdu: {proto: VRRPv3 Advertisement, Source IP: "192.168.1.3", VRID: "1", Priority: "100"}, tag: [Priority]}]
    ports: {r1:eth1: {text: "Backup, ignoring", tone: warn}}
  - caption: About 3.2 s later (3 s plus a skew of 56/256 s), r1's timer runs out. It becomes master and advertises 200, and r2 steps down.
    send: [{path: [r1, sw1, r2], label: "prio 200", color: "#2b8a3e", pdu: {proto: VRRPv3 Advertisement, Source IP: "192.168.1.2", VRID: "1", Priority: "200"}, new: [Priority], tag: [Priority]}]
    ports: {r1:eth1: {text: Master, tone: ok}, r2:eth1: {text: Backup, tone: info}}
  - caption: h1's traffic now leaves sw1 by eth2, toward r1 and its fast uplink. traceroute hop 1 is 192.168.1.2.
    send: [{path: [h1, sw1, r1, r3, h2], label: "dst MAC 00:00:5e:00:01:01", color: "#e8590c"}]
```

```show
title: Who is master, before and after Task 2
text: "Step through a run of Part 2's cable pull and Task 2, from show vrrp summary on both routers and a capture on h1."
simplifies: "Each column is a moment of the run, not an equal stretch of time; the one-a-second adverts are folded into one cell."
scene:
  type: lanes
  lanes: [{r1: "r1 192.168.1.2"}, {r2: "r2 192.168.1.3"}]
  slots: [{pulled: "Part 2: back up"}, {commit: Task 2 committed}, {take: r1 takes over}, {after: after}]
  from: "routing-vrrp Part 2 and Task 2, show vrrp summary (FRR 10.4), tcpdump and traceroute on h1"
simulate:
  - caption: "After the cable is put back in Part 2, r2 is master and r1 is backup, both at priority 100. At equal priority the higher address wins, so r1 doesn't take over. h1's traceroute: hop 1 is 192.168.1.3."
    pins: {now: pulled}
    mark: {r1.pulled: {text: "backup, prio 100", tone: muted}, r2.pulled: {text: "master, prio 100", tone: ok}}
  - caption: "Task 2 sets r1's priority to 200. r2 keeps advertising prio 100 once a second. As a backup with preempt on, r1 ignores adverts with a lower priority than its own and lets its timer run out."
    pins: {now: commit}
    mark: {r1.commit: {text: "prio 200, waiting", tone: warn}, r2.commit: {text: "adverts prio 100", tone: info}}
  - caption: "0.611 s after r2's last advert, r1 advertises prio 200 from the virtual MAC, and 0.25 ms later sends a gratuitous ARP for 192.168.1.1. r2 hears the higher priority and steps down."
    pins: {now: take}
    mark: {r1.take: {text: "master + gratuitous ARP", tone: ok}, r2.take: {text: steps down, tone: muted}}
  - caption: "show vrrp summary: r1 Master at 200, r2 Backup at 100. h1's traceroute: hop 1 is now 192.168.1.2, toward r1's fast uplink."
    pins: {now: after}
    mark: {r1.after: {text: "master, prio 200", tone: ok}, r2.after: {text: "backup, prio 100", tone: muted}}
```

Preemption is a trade-off. On, the network always returns to the design, but a router that keeps
rebooting drags the gateway back and forth. Off, a recovered router stays a backup while the current
master works ([RFC 9568 §6.1](https://www.rfc-editor.org/rfc/rfc9568.html#section-6.1)), but traffic stays
on the wrong path until someone notices. Some vendors let you add a delay before preempting.

```quiz
question: "You raise r1's priority to 200 with preempt on. When does r1 take over?"
choices:
  - text: "After its own Master_Down_Interval, about 3.2 s, because it stops listening to r2's lower-priority adverts"
    correct: true
    why: "Preemption isn't instant: r1 waits out its timer, then advertises 200 and r2 steps down."
  - text: "At once, the moment the priority is committed"
    why: "r1 is still a backup and must let its timer expire first."
  - text: "Only when r2 fails"
    why: "That's preempt off."
```

```quiz
question: "Why might an operator turn preemption off, or add a delay before preempting?"
choices:
  - text: "So a router that keeps rebooting doesn't drag the gateway back and forth each time it comes up"
    correct: true
    why: "The cost is that traffic stays on the less-preferred router until someone intervenes."
  - text: "Because preemption causes two masters"
    why: "Preemption causes a clean handover, not a split brain."
  - text: "Because preemption requires authentication"
    why: "VRRPv3 has no authentication; preemption is just a state machine rule."
```

<details class="deeper"><summary>Going deeper: priority 255, preemption delay, and how tracking must be sized</summary>

**The address owner.** If a router's real interface address *is* the virtual IP, it has priority 255 automatically. It skips the backup state entirely at start-up (Initialize → Master), always preempts, and always answers packets addressed to the virtual IP. It's the simplest design for two routers, at the cost that the owner always takes the job back the instant it returns, even if its routing hasn't converged yet.

**Preemption delay.** That last point is the problem preemption delay solves. A router that boots and immediately preempts may become master before its routing protocols have learned the network, and black-hole traffic for the seconds until they do. Vendors that offer a delay make the recovered router wait, as a backup, for a configured time before preempting. FRR doesn't, so a recovered `r1` preempts as soon as its Master_Down_Interval runs out.

**Sizing a priority decrement.** Tracking (Part 4) works by lowering the master's priority, and the arithmetic must be right. With `r1` at 200 and `r2` at 100, a decrement of 50 leaves `r1` at 150, still above `r2`, and nothing moves; the decrement must take `r1` *below* 100. And tracking only moves the master if the backup has preemption on: a backup with preempt off never takes over from a working, lower-priority master.

</details>

## Part 4 — VRRP only watches the LAN

### The idea

VRRP asks one question: "can the backups hear the master's adverts on this LAN?" It knows nothing
about the master's uplink. If `r1` loses its link to `r3`, it still advertises happily, stays
master, and drops every packet the PCs send it.

```mermaid
flowchart TD
  H["h1"] --> R1["r1: master, prio 200"]
  R1 -.->|"adverts: fine"| R2["r2: backup"]
  R1 -->|"uplink down"| X["r3 unreachable"]
```

### See it happen

**Predict:** you pull `r1`'s uplink. What does `show vrrp summary` say on each router, and does `h1`
still reach `h2`?

```console
labctl link routing-vrrp r1:eth2 down
```

```on:r1
show vrrp summary
show ip route 192.168.2.0/24
```

```bash on:h1
ping -c3 -W1 192.168.2.10
```

### What happened

`r1` is still master at priority 200, and `h1` loses every ping. `r1` has no route to
`192.168.2.0/24` any more (`% Network not in table`): OSPF learned it over the link that just went.
`r1` doesn't run OSPF towards the PCs' LAN, so it can't learn the route from `r2` that way.

```show
title: r1's uplink fails, and VRRP doesn't notice
text: r1 is master at priority 200. The r1–r3 link (r1 eth2) goes down.
simulate:
  - caption: r1's LAN port is fine, so it keeps advertising priority 200 and r2 stays backup.
    links: {r1:eth2: down}
    send: [{path: [r1, sw1, r2], label: "prio 200", color: "#1c7ed6"}]
  - caption: OSPF learned 192.168.2.0/24 over the dead link, so r1 has no route. Every packet h1 sends to the virtual MAC dies at r1.
    send: [{path: [h1, sw1, r1], label: "dst 192.168.2.10", color: "#c92a2a", drop: "r1: no route"}]
```

There are two ways out:

| Fix | How | Cost |
|---|---|---|
| **Tracking** | the master watches its uplink, or a route, and lowers its own priority when it fails, so a backup preempts | vendor feature; it must be set up per group |
| **A way across the LAN** | the master keeps a backup route through the other router | one extra hop while the uplink is down |

Cisco (`vrrp 1 track`) and Juniper (`track interface`) have tracking. FRR's `vrrpd` has
none: its commands are only priority, preempt, interval, addresses, version and shutdown. So you'll
build the second fix first, a floating static route as in `routing-route-selection` (a backup
route with a worse distance, which waits until the main route is gone), and then add
tracking with a small helper this lab installs on both routers (Task 4).

**Task 3.** Leave the uplink down. On `r1`, add a route to the server LAN through `r2`, with distance
250 so OSPF (110) wins whenever it has a route:

```on:r1
configure terminal
ip route 192.168.2.0/24 192.168.1.3 250
end
show ip route 192.168.2.0/24
```

```bash on:h1
ping -c3 -W1 192.168.2.10
traceroute -n -q1 -w1 192.168.2.10
```

Then put the uplink back and look again:

```console
labctl link routing-vrrp r1:eth2 up
```

```on:r1
show ip route 192.168.2.0/24
```

### What happened

With the uplink down, the static is `best` and `h1` reaches `h2` again. The traceroute shows the
extra hop: `192.168.1.2` (`r1`), `192.168.1.3` (`r2`), `10.0.2.1` (`r3`), `h2`. The ping may print
`Redirect Host(New nexthop: 192.168.1.3)`: `r1` noticed it was sending a packet back out of the
interface it came in on, and used Internet Control Message Protocol (ICMP) to tell `h1` about the
shorter way. `h1` ignores the hint; its gateway is still `192.168.1.1`.

With the uplink back, OSPF's route (distance 110) is selected again and the static waits, unused.
The return traffic needed nothing: when `r1`'s uplink failed, OSPF told `r3` that the office LAN
was now only reachable through `r2`.

```show
title: The floating route borrows r2's uplink
text: Task 3. r1 has 192.168.2.0/24 via 192.168.1.3 at distance 250; its uplink is still down.
tables:
  "r1: 192.168.2.0/24":
    columns: [source, distance, best]
    rows: [[OSPF, "110", "gone (uplink down)"], [static via 192.168.1.3, "250", "yes"]]
simulate:
  - caption: h1's packet arrives at r1, which forwards it back out eth1, the interface it came in on, toward r2.
    send: [{path: [h1, sw1, r1, sw1, r2, r3, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: Seeing a packet leave by its ingress interface, r1 sends h1 an ICMP Redirect suggesting 192.168.1.3. h1 ignores it; its gateway stays 192.168.1.1.
    send: [{path: [r1, sw1, h1], label: Redirect, color: "#1c7ed6", pdu: {proto: ICMP Redirect, Type/Code: 5 / 1, Source IP: "192.168.1.2", Gateway: "192.168.1.3"}, tag: [Gateway]}]
  - caption: The uplink returns. OSPF's route (110) wins again and the static waits unused.
    links: {r1:eth2: up}
    tables: {"r1: 192.168.2.0/24": {set: [[OSPF, "110", "yes"], [static via 192.168.1.3, "250", "no"]]}}
```

Tracking would have moved the gateway itself to `r2`, saving the extra hop. The floating route keeps
`r1` as master and borrows `r2`'s uplink. Both fix the same blind spot: **a gateway must check that
it can still reach the rest of the network, not only that its neighbors can hear it.**

```quiz
question: "r1's uplink is down but r1 stays VRRP master. Why?"
choices:
  - text: "VRRP only checks whether backups hear the master's adverts on the LAN, and they still do"
    correct: true
    why: "The uplink is invisible to VRRP. Tracking or a backup route is needed."
  - text: "Because r1 has priority 200, and priority beats link state"
    why: "Priority only matters among routers that are advertising; nothing here tells r1 to lower it."
  - text: "Because OSPF keeps r1 as master"
    why: "OSPF and VRRP don't talk to each other in FRR."
```

```quiz
question: "Why does Task 3's static route use distance 250?"
choices:
  - text: "So OSPF's route (110) is preferred whenever it exists, and the static only takes over when OSPF's route is gone"
    correct: true
    why: "That's a floating static route: lower preference keeps it out of the forwarding table (the Forwarding Information Base, FIB) until needed."
  - text: "Because static routes must have a distance above 200"
    why: "Static routes default to 1. A high value is what makes it float."
  - text: "So r2 prefers it"
    why: "The route is on r1 and only affects r1's choice."
```

### Track the uplink

The floating route keeps `r1` as the gateway and sends every packet across the LAN twice while the
uplink is down. Tracking moves the gateway instead. Vendors build it into VRRP: Cisco tracks an
object and lowers the group's priority by a **decrement**, Juniper lowers it by a **priority cost**
per tracked interface.

FRR has no such command, so this lab gives `r1` and `r2` a helper, `vrrp-track`, that does the same
job from the router's Linux shell. It watches an interface. While the interface is down, it sets the
group's priority to the configured one minus the decrement, through `vtysh`, so you see the change in
`show vrrp` and `show running-config`. It's a short script (`cat /usr/local/bin/vrrp-track`); real
routers do this inside the VRRP process.

The decrement must be sized (Part 3, "Going deeper"): `r1` runs at 200 and `r2` at 100, so it has
to take `r1` below 100.

**Predict:** `r1` tracks `eth2` with a decrement of 150 and you pull the uplink. `r1`'s adverts
drop to priority 50 at once. Does `r2` take over at once too, or does it wait? And with Task 3's
static still in place, how much of `h1`'s ping is lost?

**Task 4.** On `r1`, track the uplink `eth2` for VRRP group 1 with a decrement of 150:

```bash on:r1
vrrp-track eth2 1 150
```

Start **Steady ping h1 → h2 (30 s)** and **Watch VRRP adverts on the LAN (10 s)**, then pull the uplink:

```console
labctl link routing-vrrp r1:eth2 down
```

```on:r1
show vrrp summary
```

```bash on:r1
vrrp-track
```

Wait ten seconds, then put the uplink back and watch who is master:

```console
labctl link routing-vrrp r1:eth2 up
```

```on:r2
show vrrp summary
```

### What happened

`vrrp-track` set `r1`'s priority to 50 as soon as `eth2` lost carrier, and `r1`'s next advert said
`prio 50`. `r2` didn't move yet. One of our runs, on `h1`'s capture (MAC addresses left out; the
uplink was pulled at 23:35:36.04, between the first two lines):

```text
23:35:35.444135  192.168.1.2 > 224.0.0.18: VRRPv3, Advertisement, vrid 1, prio 200
23:35:36.444191  192.168.1.2 > 224.0.0.18: VRRPv3, Advertisement, vrid 1, prio 50
23:35:37.444251  192.168.1.2 > 224.0.0.18: VRRPv3, Advertisement, vrid 1, prio 50
23:35:38.444326  192.168.1.2 > 224.0.0.18: VRRPv3, Advertisement, vrid 1, prio 50
23:35:39.046287  192.168.1.3 > 224.0.0.18: VRRPv3, Advertisement, vrid 1, prio 100
```

`r2` became master 3.60 s after `r1`'s last priority-200 advert: exactly its master down interval.
A backup with preemption on **discards** an advert whose priority is lower than its own (RFC 9568
§6.4.2). So the `prio 50` adverts don't reset its timer, and nothing makes it act sooner: it takes
over when the timer runs out. When `r1` hears `r2`'s higher priority it steps down to backup
(§6.4.3), and `show vrrp summary` on `r1` shows `Backup` at priority 50.

How much traffic that wait costs depends on Task 3. These are our runs, with the ping at 100 a
second; values vary from run to run:

| `r1`'s uplink pulled, with | Who forwards in the first seconds | Probes lost |
|---|---|---|
| the floating route only (Task 3) | `r1`, across the LAN to `r2` | 2 |
| tracking only | `r1`, which has no route: the packets die | 236 (gap 2.66 s) |
| both (Tasks 3 and 4) | `r1` across the LAN, then `r2` directly | 2 |

Tracking alone loses traffic until `r2` takes over: up to one master down interval, less when the
failure comes just before one of `r1`'s adverts was due. With both, the floating route carries the
packets while `r2` waits, and after the takeover `h1`'s packets go straight to `r2`, without the
extra hop.

When the uplink came back, `vrrp-track` put `r1` back at 200. `r2`'s priority-100 adverts were now
lower than `r1`'s. So `r1`, a backup with preemption on, discarded them and became master when its
own master down timer ran out (RFC 9568 §6.4.2).

In one of our runs that was 2.85 s after the
uplink returned, with no probe lost. In all three runs we timed, it came exactly 3.80 s after the
last `r2` advert `r1` had accepted. That is `r1`'s master down interval at priority 50:
3 × 1 s + (256 − 50)/256 s. Preemption is on by default (`Preempt Mode Yes` in `show vrrp`).

Without Task 3's floating route, the return costs traffic too: in one tracking-only run, `r1` took
the gateway back 3.13 s after the uplink returned, and 168 probes (1.9 s) were lost before replies
came back.

```show
title: Tracking moves the gateway to r2
text: Task 4. r1 tracks eth2 with a decrement of 150 and keeps Task 3's floating route. Its uplink fails.
start:
  ports: {r1:eth1: {text: "Master 200", tone: ok}, r2:eth1: {text: "Backup 100", tone: info}}
simulate:
  - caption: eth2 loses carrier and vrrp-track sets r1's priority to 200 − 150 = 50. r1 is still master and keeps advertising, now at 50.
    links: {r1:eth2: down}
    ports: {r1:eth1: {text: "Master 50", tone: warn}}
    send: [{path: [r1, sw1, r2], label: "prio 50", color: "#1c7ed6"}]
  - caption: r2 has preemption on, and 50 is below its own 100, so it discards each advert (RFC 9568 §6.4.2). Meanwhile the floating route carries h1's packets across the LAN to r2.
    send: [{path: [h1, sw1, r1, sw1, r2, r3, h2], label: "dst 192.168.2.10", color: "#e8590c"}]
  - caption: 3.6 s after r1's last priority-200 advert, r2's master down timer runs out. r2 becomes master and advertises at 100; r1 hears a higher priority and steps down.
    ports: {r1:eth1: {text: "Backup 50", tone: info}, r2:eth1: {text: "Master 100", tone: ok}}
    send: [{path: [r2, sw1, r1], label: "prio 100", color: "#1c7ed6"}]
  - caption: h1's packets now go straight to r2, without the extra hop.
    send: [{path: [h1, sw1, r2, r3, h2], label: "dst MAC 00:00:5e:00:01:01", color: "#e8590c"}]
```

```quiz
question: "r1 tracks its uplink with a decrement of 150 and the uplink fails. Why does r2 wait about 3.6 s before taking over, even though r1's adverts already say priority 50?"
choices:
  - text: "A backup with preempt on discards adverts with a lower priority than its own, so it takes over only when its master down timer runs out"
    correct: true
    why: "RFC 9568 §6.4.2: a lower-priority advert neither resets the timer nor triggers a takeover. A priority-0 advert would have cut the wait to the skew time."
  - text: "r2 needs three adverts at priority 50 before it believes them"
    why: "r2 doesn't count them; it discards each one and waits for its timer."
  - text: "OSPF has to converge first"
    why: "VRRP doesn't wait for OSPF; the 3.6 s is r2's master down interval."
```

```quiz
question: "With tracking on, why keep Task 3's floating route as well?"
choices:
  - text: "It carries the traffic during the seconds before the backup takes over; tracking alone lost about 2.7 s of pings in our run"
    correct: true
    why: "With both, the measured loss was 2 probes: the floating route covers the wait, tracking removes the extra hop afterwards."
  - text: "Tracking doesn't work without a static route"
    why: "It works; r2 took over in the tracking-only run too. It just took a master down interval."
  - text: "So r2 can reach h2"
    why: "r2 has its own uplink and OSPF route to the server LAN."
```

Neither fix helps if `r1`'s **LAN** port fails while its link light stays on: there's nothing wrong
with the uplink to track. The Explore part measures that case.

## Part 5 — Another design: anycast gateways

### The idea

VRRP has one active router per group, and everyone else waits. Data center fabrics can do the
opposite: every switch the servers plug into owns the **same** gateway IP and MAC address, and all
of them answer at once. That's an **anycast gateway**.

**Predict:** why can't you do that on this office LAN, with `r1` and `r2` both answering for
`192.168.1.1` with the same MAC?

```mermaid
flowchart TD
  subgraph v ["VRRP: one master"]
    A1["r1 master, answers .1"] --- L1["LAN"]
    A2["r2 backup, silent"] --- L1
  end
  subgraph a ["anycast gateway: all answer"]
    B1["leaf1 answers .1"] --- S1["server A"]
    B2["leaf2 answers .1"] --- S2["server B"]
  end
```

It works because the fabric's control plane, EVPN in the data
center module, tells every switch where each host is, so no two switches ever see each other's
answers on one wire. There's nothing to elect and nothing to fail over: if a leaf dies, a server connected only to it
loses its link anyway. On this office LAN, `r1` and `r2` share one switch. Both answering for
one MAC would make `sw1` move that MAC between its ports with every frame, so VRRP picks one.

```show
title: Why two answering routers break a shared LAN
text: Imagine r1 and r2 both answering for 192.168.1.1 with 00:00:5e:00:01:01 at once.
simplifies: A thought experiment; this lab never configures it.
tables:
  "sw1: MAC table":
    columns: [mac, port]
    rows: [["00:00:5e:00:01:01", "eth2 (r1)"]]
simulate:
  - caption: r1 sends a frame with source MAC 00:00:5e:00:01:01. sw1 learns that MAC on eth2.
    send: [{from: r1, to: sw1, label: "src 00:00:5e:00:01:01", color: "#e8590c"}]
  - caption: A moment later r2 sends with the same source MAC, and sw1 moves the MAC to eth3. h1's next frames go to r2, then r1, then r2.
    send: [{from: r2, to: sw1, label: "src 00:00:5e:00:01:01", color: "#c92a2a"}]
    tables: {"sw1: MAC table": {set: [["00:00:5e:00:01:01", "eth3 (r2), flapping"]]}}
  - caption: In an EVPN fabric each leaf owns the gateway MAC, but every server is on a different leaf's port, so no single switch ever sees two owners. That's what makes anycast gateways safe there.
```

```quiz
question: "Why can a data-center fabric give every leaf the same gateway IP and MAC, when this office LAN can't?"
choices:
  - text: "The EVPN control plane keeps each leaf's answers on its own servers' ports, so no switch sees the MAC on two ports"
    correct: true
    why: "On this LAN, r1 and r2 share sw1, which would see the virtual MAC flapping between eth2 and eth3."
  - text: "Data-center switches don't learn MAC addresses"
    why: "They do learn them; EVPN just distributes the information so no conflict arises."
  - text: "Because VRRP is not allowed in data centers"
    why: "It's allowed; anycast gateways are simply a better fit for fabrics."
```

<details class="deeper"><summary>Going deeper: how an anycast gateway avoids the MAC problem</summary>

On a shared switch, two routers using one MAC confuse the switch because it learns MAC addresses from source addresses: each frame from a different port moves the entry.

In an EVPN fabric, each leaf switch's servers sit on their own access ports, and the leaves don't need to learn each other's MACs from flooded frames. Instead, each leaf tells the others, in Border Gateway Protocol (BGP) EVPN routes, which host MAC and IP addresses sit behind it. The shared gateway IP and MAC are configured identically on every leaf's integrated routing and bridging (IRB) interface (RFC 9135 §4.1, the recommended option), so each leaf treats the gateway MAC as its own local address rather than one learned behind another leaf.

A host that moves from one leaf to another keeps its gateway's IP and MAC unchanged, because the new leaf answers for both. There's no election, no advertisements, and no failover time: the gateway is always the switch the host is plugged into. The cost is that every leaf must hold the gateway configuration and the routes for every subnet it serves.

</details>

## Explore: measure the failover

You pulled `r1`'s cable once and watched `r2` take over. The viewer can repeat that as a measured
run while `h1` pings `h2` 100 times a second, with the failure and the advertisement interval as
levers. On the lab page, click **⛶ Open the viewer**; it opens on its **Experiments** tab. Pick a
**Failure** and an **Advertisement interval**, then click **▶ Run**. A run takes about 40 seconds.
Each one shows the downtime, when the new master sent its first advertisement (**Taken over in**),
and the events behind it, each with where it was measured.

These are our runs. Values vary from run to run.

| Failure | Advertisement interval | r2's master down interval | Taken over in | Probes lost |
|---|---|---|---|---|
| Pull `r1`'s LAN cable | 1 s | 3.6 s | 2.71 s, 2.99 s | 1, 2 |
| Pull `r1`'s LAN cable | 100 ms | 0.36 s | 0.29 s | 1 |
| Pull `r1`'s uplink (Task 4's tracking on) | 1 s | 3.6 s | 3.53 s, 2.65 s | 1, 2 |
| `r1`'s LAN port goes silent | 1 s | 3.6 s | 3.30 s, 2.82 s, 2.71 s (tracking on) | all, until the fault was removed |
| `r1`'s LAN port goes silent | 300 ms | 1.08 s | 0.82 s | all, until the fault was removed |
| `r1`'s LAN port goes silent | 100 ms | 0.36 s | 0.36 s | all, until the fault was removed |
| `r1` hangs | 1 s | 3.6 s | 3.09 s | all, until the fault was removed |

What the runs show:

- **The takeover follows the master down interval.** `r2` takes over when it has heard nothing
  for its master down interval: three advertisement intervals plus its skew time. The verdict lists
  the values `r2` reported before the run (`show vrrp`: 3,600 ms with 1 s advertisements, skew
  600 ms). The measured time is a little shorter because the clock starts at the fault, and `r1`'s
  last advertisement went out up to one interval before it. Faster advertisements make the takeover
  faster, in the same proportion.
- **A pulled uplink, with tracking, loses almost nothing.** The floating route (Task 3) took over
  15 ms after the fault in one of our runs (the route changes in the event list), and `r2` became master when its master
  down interval ran out, as in Task 4. The verdict's **Taken over in** is `r2`'s first
  advertisement.
- **A silent port loses everything, even after the takeover, and tracking doesn't change that.**
  `r2` became master within its master down interval every time, but the probe never came back.

  Even when the pings reach `r2`, the replies can't come back: `r3` reaches `192.168.1.0/24`
  through `r1`, because the `r2`–`r3` link costs 100 (`show ip ospf route` on `r3`). `r1`'s LAN
  interface is still up, so OSPF still advertises the LAN through it, and the replies are lost
  there. `r1`'s uplink is fine, so Task 4's tracking never fires: `r1` sees nothing wrong at all.
  VRRP only moves the first hop; the way back is the routing protocol's job. This is Part 4's
  lesson from the other direction.
- **After an uplink run, the next run waits for the network to settle.** Restoring the uplink
  brings `r1` back as master only when its own master down timer runs out, and `r3` moves the way
  back to `r1` only after the `r1`–`r3` adjacency is `Full` and the shortest path first (SPF) calculation has run. A run started inside
  that window measures the last run's recovery, not its own failure: in one of our runs a silent port
  started while `r3` still reached the office LAN through `r2`, and the probe came back at the
  takeover (2.89 s).

  So a run now waits, and says "waiting for the network to settle" with the
  reason, until every VRRP group has the master its priorities choose and every adjacency and route
  is back as it was before the last run's failure. In three runs straight after an uplink run, the
  failure went in 9 to 16 s after the run began.
- **A pulled cable loses almost nothing.** `r1`'s interface goes down, so OSPF moves the way back to
  `r2` within about 20 ms (the route changes in the event list). The way out kept working before
  `r2` took over, for the reason in the Implementation notes: `sw1` flooded the frames for the virtual
  MAC, and Linux on `r2` forwarded them.
- **"r1 hangs" loses everything, like a silent port.** The run freezes `r1` (`docker pause`, and
  its ports stop sending, so the frozen router forwards nothing either). `r2` takes over when its master
  down interval runs out, but `r3` still sends the replies to `r1`: `r1`'s interfaces are up, so
  `r3` keeps its OSPF adjacency with `r1` until the 40 s dead interval runs out, longer than the
  30 s run.

## Security lens

- **Anyone on the LAN can claim the gateway.** VRRPv3 has no authentication (RFC 9568 §9). A PC that
  sends adverts for VRID 1 with priority 254 becomes master: it can read or drop everyone's traffic.
- **How you'd notice:** a master you didn't expect in `show vrrp summary`, or adverts from an
  unknown source in `tcpdump -ni eth1 -e vrrp` on any host on the LAN.
- **How you'd stop it:** filter IP protocol 112 on the switch's user ports so only the routers'
  ports carry adverts (access control lists, `services-acls`), and check the master's address in
  monitoring.

## Implementation notes

- **How FRR builds the virtual router.** `vrrpd` needs a macvlan interface per group, carrying the
  virtual MAC and address. It sets "protodown" on it while the router is a backup, so the interface
  can't answer ARP. The lab also sets `arp_ignore=1` on `eth1`, or Linux would answer ARP for
  `192.168.1.1` on `eth1` with the router's own MAC, even on the backup.
- **Why so little loss in Part 2.** When the cable went, `sw1` forgot which port had the virtual
  MAC and flooded `h1`'s frames to every port. Linux on `r2` accepted them on its macvlan and
  forwarded them, even before it was master. RFC 9568 §6.4.2 requires a Backup to discard frames sent to the
  virtual MAC, so a router that follows it would lose about 3.6 s of traffic here.
- **SR Linux.** The SR Linux container image in this course has no VRRP in its models, so both
  gateways here are FRR. SR Linux uses anycast gateways on its routed bridge interfaces instead
  (`anycast-gw`), the Part 5 design.
- **`vrrp-track` is this lab's, not FRR's.** FRR 10.4's `vrrpd` has no tracking command (`vrrp 1 ?`
  lists only advertisement-interval, checksum, ip, ipv6, preempt, priority, shutdown and version).
  The helper watches the interface with `ip monitor link` and changes `vrrp 1 priority` through
  `vtysh`; its log is `/var/log/vrrp-track.log`. Because it rewrites the configured priority,
  `show running-config` shows `vrrp 1 priority 50` while the uplink is down.
- **The pause before preempting.** Some vendors wait a configurable time before a higher-priority
  router preempts, so its routing protocols can converge first. FRR preempts as soon as its timer
  runs out.

## Summary

- A host has one default gateway. When that router dies behind a switch, the host's own link stays up, so it keeps sending to a gateway that isn't there.
- VRRP gives several routers one virtual IP address and one virtual MAC address. Neither changes in a failover, so the hosts change nothing; only the switch learns a new port for the MAC.
- The master advertises, once a second by default. A backup takes over after three missed intervals plus its skew time, which is 3.6 s at priority 100.
- The highest priority leads. An equal-priority backup never takes over from a working master, and when two equal masters meet, the higher primary IP address wins.
- Preemption brings the preferred router back, but not at once. You raised one router's priority and watched it wait out its own timer before it took over.
- VRRP watches only the LAN. You pulled the master's uplink, and it stayed master while it dropped every packet from the PC.
- You closed that gap in two ways: a floating static route through the other router, which carries the traffic at once, and uplink tracking, which moves the gateway and saves the extra hop.
- An anycast gateway lets every leaf switch answer for the same address at once. It works in an EVPN fabric, but not on a LAN where both routers share one switch.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Virtual router | one gateway identity shared by several real routers on a LAN | One virtual router, shared by several real ones |
| Virtual Router ID (VRID) | the number from 1 to 255 that names the group | One virtual router, shared by several real ones |
| Virtual MAC address | the group's MAC address, fixed by the VRID, that the master answers ARP with | One virtual router, shared by several real ones |
| Master and Backup | the router that answers and forwards for the virtual address, and the routers that listen and wait | One virtual router, shared by several real ones |
| Advertisement | the multicast packet the master sends at a regular interval, with its VRID and priority | What an advertisement carries |
| Priority | the number that decides the election; the highest wins | State machine, election, and timer math |
| Skew time | the part of the wait that is shorter for a higher priority | State machine, election, and timer math |
| Master down interval | how long a backup waits without adverts: three intervals plus the skew time | State machine, election, and timer math |
| Preemption | a higher-priority backup taking over from a lower-priority master that still works | State machine, election, and timer math |
| Gratuitous ARP | an ARP message nobody asked for, which makes the switches move the virtual MAC to the new master's port | State machine, election, and timer math |
| Tracking | lowering the master's priority automatically when its uplink fails | Uplink blindness and anycast gateways |
| Anycast gateway | the same gateway IP and MAC address held by every leaf switch at the same time | Uplink blindness and anycast gateways |

## Verify

```console
labctl check routing-vrrp
```

## Further consideration

1. Detection here takes about 3.6 s. What would you change to make it faster: a shorter advert
   interval, or Bidirectional Forwarding Detection (BFD) between the routers? What does each cost
   on a LAN with 20 VRRP groups?
2. Two VRRP groups on one LAN, each with a different master, can share the load: half the PCs use
   one gateway and half the other. How would you hand out the two gateway addresses, and what
   happens to the balance after a failure?
3. Instead of a floating static, you could run OSPF on the LAN between `r1` and `r2`. What would it
   fix, and why do many networks avoid running a routing protocol on a LAN full of user PCs?
4. The silent LAN port defeats both of Part 4's fixes, because the way back runs through `r1`.
   What could `r1` watch to notice it (hint: can it still reach `192.168.1.3`?), and what would it
   have to change so that `r3` sends the replies to `r2`?
5. A switch fault splits the LAN in two, with `r1` and half the PCs on one side. Both routers become
   master. Is that harmful? What happens when the switch is repaired?

## Reference

- [RFC 9568 §6](https://www.rfc-editor.org/rfc/rfc9568.html#section-6): VRRPv3 protocol state machine: priority, preemption, Skew_Time, Master_Down_Interval, and the address tie-break (Parts 2–3)
- [RFC 9568 §7.3](https://www.rfc-editor.org/rfc/rfc9568.html#section-7.3): the virtual MAC address `00-00-5E-00-01-{VRID}` (Part 2)
- [RFC 9568 §9](https://www.rfc-editor.org/rfc/rfc9568.html#section-9): security considerations: no authentication in VRRPv3 (Security lens)
- [FRR: VRRP](https://docs.frrouting.org/en/latest/vrrp.html): `vrrpd` commands (no tracking, no preemption delay), the macvlan setup, protodown, `show vrrp`, `checksum-with-ipv4-pseudoheader` and gratuitous ARP requests (Concepts, Parts 2–4, Implementation notes, Part 2 and Part 3 folds)
- [RFC 9568 §6.4.2–§6.4.3](https://www.rfc-editor.org/rfc/rfc9568.html#section-6.4.2): a backup with preemption on discards lower-priority adverts and takes over only when its down timer expires; a priority-0 advert cuts the wait to the skew time; an active router hearing a higher priority steps down (Task 4)
- [Cisco IOS XE 16.10: Configuring VRRP](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipapp_fhrp/configuration/xe-16-10/fhp-xe-16-10-book/fhp-vrrp.html): `vrrp 1 track 2 decrement 15`, tracking an object and lowering the group's priority by a decrement (Task 4)
- [Juniper Junos: Configuring VRRP](https://networkingdocs.hpe.com/documentation/us/en/software/junos/high-availability/topics/topic-map/vrrp-configuring.html): tracking a logical interface, with a `priority-cost` (Task 4)
- [RFC 9135](https://www.rfc-editor.org/rfc/rfc9135.html): EVPN integrated routing and bridging, the anycast gateway design (Part 5)
- [RFC 9568 §5.2.8, §6.1, §6.4.1–§6.4.3, §7.1](https://www.rfc-editor.org/rfc/rfc9568.html#section-6.4.3): checksum, owner priority 255 and preemption, Backup and Active behavior including priority-0 shutdown and the tie-break, receive checks (Concepts and its byte fold; Part 2 and Part 3 folds)
- [RFC 9135 §4.1](https://www.rfc-editor.org/rfc/rfc9135.html#section-4.1): EVPN anycast gateway IP and MAC on every PE (Part 5 fold)
- [Linux kernel: ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `icmp_errors_use_inbound_ifaddr` (default 0: ICMP errors use the address of the egress interface), why traceroute hop 2 shows `10.0.1.1` (Part 3)
- S. Knight, D. Weaver, D. Whipple, R. Hinden, D. Mitzel, P. Hunt, P. Higginson, M. Shand and A. Lindem, [RFC 2338](https://www.rfc-editor.org/rfc/rfc2338.html), April 1998: the first VRRP, its authors' companies and its abstract (Introduction)
- R. Hinden (editor), [RFC 3768](https://www.rfc-editor.org/rfc/rfc3768.html), April 2004; S. Nadas (editor), [RFC 5798](https://www.rfc-editor.org/rfc/rfc5798.html), March 2010, abstract; A. Lindem and A. Dogra, [RFC 9568](https://www.rfc-editor.org/rfc/rfc9568.html), April 2024: the VRRP revisions (Introduction)
