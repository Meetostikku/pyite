# First-hop redundancy with VRRP

## Before you start

- `routing-static`: gateways, route tables and the Address Resolution Protocol (ARP).
- `routing-bfd`: why a protocol's own hellos detect failures slowly. Virtual Router Redundancy Protocol (VRRP) has hellos too.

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

If you want the full background on first-hop redundancy, route preference, and redistribution, read `routing-reading-gateway-and-route-choice`. Everything you need for this lab is taught here.

### Why a single default gateway fails silently

End hosts configure one default gateway Internet Protocol (IP) address—either statically or via Dynamic Host Configuration Protocol (DHCP)—and cache its Media Access Control (MAC) address through Address Resolution Protocol (ARP). A host only invalidates its gateway route if its *own* network interface goes down. Because the host plugs into a switch rather than directly into the router, a dead router leaves the host's link up, so the host keeps sending frames into a black hole until an operator intervenes.

### Virtual router identity and packet format (VRRPv3)

**Virtual Router Redundancy Protocol version 3 (VRRPv3)** (Request for Comments (RFC) 9568, obsoleting RFC 5798) solves this by letting multiple routers on a Local Area Network (LAN) share a single **virtual router** identity: a **Virtual Router ID (VRID, 1–255)**, a virtual IP address, and a deterministic **virtual MAC address** (RFC 9568 §7.3):

- IPv4 virtual MAC: `00:00:5e:00:01:{VRID}` (for VRID 1: `00:00:5e:00:01:01`).
- IPv6 virtual MAC: `00:00:5e:00:02:{VRID}`.

Because the virtual IP and virtual MAC never change during a failover, hosts never need to reconfigure their gateway or flush their ARP cache. One router—the **Active Router** (called **Master** in FRRouting (FRR) and most Command-Line Interfaces (CLIs))—answers ARP for the virtual IP, sends periodic **Advertisement** packets, and forwards traffic. All other routers are **Backup** routers that listen passively.

VRRPv3 advertisements travel inside IPv4 protocol **112** to multicast `224.0.0.18` (Ethernet `01:00:5e:00:00:12`) with **Time to Live (TTL) = 255**. RFC 9568 §7.1 requires receivers to discard any advertisement with `TTL ≠ 255`, preventing an off-link attacker from spoofing a higher-priority Master. Each packet carries Version (`3`), Type (`1`), VRID, Priority (`0–255`), Count IP, **Maximum Advertisement Interval** (a 12-bit field in **centiseconds**, default `100` cs = 1 second, allowing sub-second timers down to 10 ms unlike VRRPv2's 1-second minimum), and a pseudo-header checksum.

```figure
type: header
title: VRRPv3 Advertisement (RFC 9568 §5.1), IPv4
fields:
  - {name: Version, bits: 4, value: 3, about: "VRRP version"}
  - {name: Type, bits: 4, value: 1, about: "Message type: 1 is Advertisement"}
  - {name: Virtual Router ID, short: VRID, bits: 8, about: "Which virtual router (1-255) this advertisement is for"}
  - {name: Priority, bits: 8, about: "Higher wins the election (255 = owns the virtual IP, 0 = giving up)"}
  - {name: Count IPvX Addr, short: Count IP, bits: 8, about: "How many virtual addresses follow"}
  - {name: Rsvd, bits: 4, about: "Reserved, must be 0"}
  - {name: Max Advertise Interval, short: Max Adv Int, bits: 12, highlight: true, about: "How often the Master advertises, in centiseconds (1/100 s)"}
  - {name: Checksum, bits: 16, about: "Covers the whole VRRP message and a pseudo-header"}
  - {name: Virtual IPv4 Addresses, short: Virtual IPs, bits: var, about: "The shared gateway address or addresses, 4 bytes each"}
```

### State machine, election, and timer math

Every VRRP router runs a three-state machine (RFC 9568 §6.4):

```mermaid
stateDiagram-v2
  [*] --> Initialize
  Initialize --> Master: priority == 255 (address owner)
  Initialize --> Backup: priority < 255
  Backup --> Master: Master_Down_Interval expires or prio-0 advert
  Master --> Backup: higher priority advert received (or equal prio + higher IP)
  Backup --> Initialize: interface down / shutdown
  Master --> Initialize: interface down / shutdown (sends prio-0 advert)
```


Election and failover follow exact rules (RFC 9568 §6.1, §6.4.2–§6.4.3):

- **Priority (`0–255`, default `100`):** highest wins. `255` is reserved for the address owner (a router whose real interface IP equals the virtual IP). `0` is sent by a Master shutting down gracefully so a Backup takes over after only `Skew_Time` instead of waiting for three missed advertisements.
- **Timers and Skew_Time:** `Skew_Time = ((256 − Priority) × Master_Adver_Interval) / 256` and `Master_Down_Interval = (3 × Master_Adver_Interval) + Skew_Time`.
- **Preemption and tie-breaking:** with `preempt` enabled (the default), a higher-priority Backup ignores lower-priority advertisements and becomes Master once its `Master_Down_Interval` expires. An equal-priority Backup **never** preempts a working Master; if two equal-priority Masters hear each other (for example, after a switch partition heals), the router with the **higher primary IP address** stays Master.
- **Gratuitous ARP:** the instant a Backup transitions to Master, it broadcasts an unsolicited ARP reply sourced from the virtual MAC (`00:00:5e:00:01:{VRID}`) so every switch on the LAN immediately updates its MAC forwarding table to the new Master's port.

**Worked example.** Suppose two Backup routers share VRID 10 with a 100 cs (1 s) advertisement interval: Router X has priority `150` and Router Y has priority `100`. Router X's `Skew_Time` is `((256 − 150) × 100) / 256 = 41.4` cs (~410 ms), giving a `Master_Down_Interval` of `3.41 s`. Router Y's `Skew_Time` is `((256 − 100) × 100) / 256 = 60.9` cs (truncated to `600 ms` in FRR), giving `3.60 s`. If the Master dies, Router X's timer expires ~190 ms earlier, so X claims Master and sends an advertisement before Y's timer finishes, avoiding a duplicate-Master collision.

### Uplink blindness and anycast gateways

VRRP only monitors advertisements on the LAN interface. If the Master loses its upstream link to the core network, it keeps sending LAN advertisements at full priority, stays Master, and black-holes every host's outbound traffic. Operators close this gap in two ways: **interface or object tracking** (automatically lowering the Master's VRRP priority when the uplink fails so the Backup preempts it), or a **backup route** across the LAN pointing at the peer router (which works even without changing Master, though packets cross the LAN twice). In modern data center fabrics running Ethernet Virtual Private Network (EVPN), **anycast gateways** (RFC 9135) replace active/standby VRRP entirely: every leaf switch shares the same gateway IP and MAC simultaneously while EVPN isolates local ARP replies per leaf.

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
once, from its settings or from the Dynamic Host Configuration Protocol (DHCP), and then trusts it.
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

Start **Steady ping h1 → h2** in the **Tests** panel, then pull the cable from your own shell (or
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

You could give PCs a second route to `r2` with a worse metric. It doesn't work: a PC only drops a
route when its own link goes down, and `h1`'s link to the switch never did. The fix has to be on the
routers' side: the gateway **address** must survive, whichever router owns it.

## Part 2 — A virtual router

### The idea

VRRP lets several routers on a LAN act as one **virtual router**. They share an Internet Protocol (IP) address and a
Media Access Control (MAC) address that belong to no single box. One router, the **master**,
answers for them and forwards the traffic. (Request for Comments (RFC) 9568, the standard, calls it the *Active Router*; FRR and most
vendors still say master.) The others are **backups**: they listen, and one of them
takes over if the master goes quiet.

The PCs never notice. They keep sending to the same IP address and the same MAC address; only the
switch port behind that MAC changes.

### How it works

The routers in a group share a Virtual Router ID (VRID), here `1`. VRRP version 3 is defined in RFC 9568.

| Piece | Value here | What it's for |
|---|---|---|
| virtual IP address | `192.168.1.1` | the gateway the PCs are given |
| virtual MAC | `00:00:5e:00:01:01` | `00:00:5e:00:01:` plus the VRID (RFC 9568 §7.3); the master answers ARP with it |
| advertisement | every 1 s, to `224.0.0.18`, IP protocol 112 | the master saying "I'm still here, priority N" |
| Master_Down_Interval | 3 × interval + skew time | how long backups wait before taking over |

The **skew time** is `(256 − priority) / 256` of an interval, so a backup with a higher priority
gives up waiting first. When a backup takes over, it sends a **gratuitous ARP**: an ARP reply nobody
asked for, from the virtual MAC, so the switch learns the MAC's new port at once.

```show
title: The master advertises; a backup takes over when it stops
text: Adverts go to every router on the LAN. After three missed adverts (plus the skew time) r2 becomes master.
simulate:
  - {path: [r1, sw1, r2], label: "advert vrid 1 prio 100", color: "#1c7ed6", at: 0, every: 1.5, count: 3}
  - {from: r1, to: sw1, label: "link down", color: "#c92a2a", at: 5}
  - {path: [r2, sw1, h1], label: "gratuitous ARP .1", color: "#2b8a3e", at: 8}
  - {path: [r2, sw1, r1], label: "advert vrid 1 prio 100", color: "#1c7ed6", at: 8.5}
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
  doc: https://www.juniper.net/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-vrrp.html
```

```bash on:h1
ping -c3 -W1 192.168.2.10
ip neigh show 192.168.1.1
tcpdump -ni eth1 -e -c3 vrrp
```

### What happened

`show vrrp` on `r1` says `Status (v4) Master`; on `r2` it says `Backup`. Both show
`Master Down Interval (v4) 3600 ms`: three 1-second adverts plus a 600 ms skew for priority 100 (`((256 − 100) × 100 cs) / 256 = 60.9 cs`, truncated to `600 ms`).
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

Run **Steady ping h1 → h2** again, then:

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

> **Think about it:** a real backup only takes traffic once it's master. Why do you think the ping
> here lost so little? (See Implementation notes.)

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
forwarding, and `h1`'s traffic took the slow uplink. About three seconds after the commit, `r1` shows `200 … Master` and
hop 1 is `192.168.1.2`.

It wasn't instant. As a backup with preempt on, `r1` simply stopped listening to `r2`'s lower-priority
adverts, and waited out its own Master_Down_Interval: 3 s plus a skew of `(256 − 200)/256` s. Then it
advertised priority 200, and `r2` stepped down.

Preemption is a trade-off. On, the network always returns to the design, but a router that keeps
rebooting drags the gateway back and forth. Off, a recovered router waits quietly, but traffic stays
on the wrong path until someone notices. Many networks keep it on and add a delay before preempting.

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

There are two ways out:

| Fix | How | Cost |
|---|---|---|
| **Tracking** | the master watches its uplink, or a route, and lowers its own priority when it fails, so a backup preempts | vendor feature; it must be set up per group |
| **A way across the LAN** | the master keeps a backup route through the other router | one extra hop while the uplink is down |

Most vendors have tracking (Cisco's `vrrp 1 track`, Juniper's `track interface`). FRR's `vrrpd` has
none: its commands are only priority, preempt, interval, addresses, version and shutdown. So here
you'll build the second fix: a floating static route, as in `routing-route-selection`.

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

Tracking would have moved the gateway itself to `r2`, saving the extra hop. The floating route keeps
`r1` as master and borrows `r2`'s uplink. Both fix the same blind spot: **a gateway must check that
it can still reach the rest of the network, not only that its neighbors can hear it.**

## Part 5 — Another design: anycast gateways

### The idea

VRRP has one active router per group, and everyone else waits. Data center fabrics often do the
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

It works because the fabric's control plane, Ethernet Virtual Private Network (EVPN) in the data
center module, tells every switch where each host is, so no two switches ever see each other's
answers on one wire. There's nothing to elect and nothing to fail over: if a leaf dies, its servers
lose their link anyway. On this office LAN, `r1` and `r2` share one switch. Both answering for
one MAC would make `sw1` move that MAC between its ports with every frame, so VRRP picks one.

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
  forwarded them, even before it was master. Real routers drop frames for a virtual MAC they don't
  own, so on real gear you'd lose about 3.6 s of traffic.
- **SR Linux.** The SR Linux container image in this course has no VRRP in its models, so both
  gateways here are FRR. SR Linux uses anycast gateways on its routed bridge interfaces instead
  (`anycast-gw`), the Part 5 design.
- **The pause before preempting.** Some vendors wait a configurable time before a higher-priority
  router preempts, so its routing protocols can converge first. FRR preempts as soon as its timer
  runs out.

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
4. A switch fault splits the LAN in two, with `r1` and half the PCs on one side. Both routers become
   master. Is that harmful? What happens when the switch is repaired?

## Reference

- [RFC 9568 §6](https://www.rfc-editor.org/rfc/rfc9568#section-6): VRRPv3 protocol state machine: priority, preemption, Skew_Time, Master_Down_Interval, and the address tie-break (Parts 2–3)
- [RFC 9568 §7.3](https://www.rfc-editor.org/rfc/rfc9568#section-7.3): the virtual MAC address `00-00-5E-00-01-{VRID}` (Part 2)
- [RFC 9568 §9](https://www.rfc-editor.org/rfc/rfc9568#section-9): security considerations: no authentication in VRRPv3 (Security lens)
- [FRR: VRRP](https://docs.frrouting.org/en/latest/vrrp.html): `vrrpd` commands, the macvlan setup, protodown, and `show vrrp` (Parts 2–4, Implementation notes)
- [RFC 9135](https://www.rfc-editor.org/rfc/rfc9135): EVPN integrated routing and bridging, the anycast gateway design (Part 5)
