# ARP spoofing, ARP inspection and storm control

## Introduction

**The problem.** A host finds its gateway's Media Access Control (MAC) address with the Address
Resolution Protocol (ARP), and ARP keeps no state: Request for Comments (RFC) 826 tells a host to
update an entry it already holds from any ARP packet that names that address, even one it never
asked for. So a machine that sends a reply claiming the gateway's address, from its own allowed
MAC, can become the gateway for its neighbors, past port security and Dynamic Host Configuration
Protocol (DHCP) snooping. The switch's
defense is to check what is inside every ARP packet from a host port. A second hole is plain
volume: one host can flood the local area network (LAN) with broadcasts, and **storm control** caps that rate.

**Where it came from.** `switching-reading-l2-security` tells the story of these attacks and
defenses, back to ARP's own specification, RFC 826, from 1982. The switch's answer builds on the
last lab: on Cisco Catalyst switches, **Dynamic ARP Inspection (DAI)** checks each ARP packet from
an untrusted port against the DHCP snooping binding table
(Cisco's DAI guide).

**Where this lab fits.** This is the last of three Layer 2 security labs, after
`switching-l2-security-port-security` and `switching-l2-security-dhcp-snooping`. You make the switch
check every ARP message from the visitor's port, and cap how many broadcasts that port may send.
`switching-troubleshooting` then closes the module.

## Before you start

- `basics-ethernet-arp`: Address Resolution Protocol (ARP) requests and replies, and the cache a host keeps of
  the answers.
- `switching-l2-security-dhcp-snooping`: trusted and untrusted ports, and the binding table, the switch's list of
  which address was given to which machine on which port.
- The port security lab before it: the visitor's port accepts only one source address.

## Scenario

The visitor's port is locked to one Media Access Control (MAC) address, and it can't hand out
Dynamic Host Configuration Protocol (DHCP) leases any more. There's still a way to become `pc1`'s
gateway without touching DHCP: lie about who `192.168.1.1` is.

In this lab a one-click defense test
sends forged ARP from `rogue` and you see what it does to `pc1`'s cache. Then you make `sw1` check every
ARP message from the visitor's port, and cap how many broadcasts that port may send.

| Node | Role | Address | MAC address | sw1 port |
|---|---|---|---|---|
| `gw` | router | `192.168.1.1` | `02:00:00:00:00:01` | eth1 |
| `pc1` | office PC | `192.168.1.11` | `02:00:00:00:00:11` | eth2 |
| `rogue` | the visitor's desk, where the defense tests run | `192.168.1.66` | `02:00:00:00:00:66` | eth3 |

## Concepts for this lab

In `switching-l2-security-port-security` you locked `eth3` to `rogue`'s own MAC address. In
`switching-l2-security-dhcp-snooping` you blocked rogue DHCP offers. This lab closes the last two
Layer 2 holes: **ARP cache poisoning** and **broadcast storms**. For the full overview, see
`switching-reading-l2-security`.

**Why ARP is easy to spoof.** An ARP packet carries four address
fields inside its payload (Request for Comments (RFC) 826):

- **Sender Hardware Address**: the sender's MAC.
- **Sender Protocol Address (SPA)**: the sender's Internet Protocol (IP) address.
- **Target Hardware Address** and **Target Protocol Address**: the same pair for the receiver.

ARP keeps no state. RFC 826 tells hosts to merge the sender IP → sender MAC mapping from an
incoming ARP packet into an entry they already hold, even if they never sent a request, and to add
a new entry when the packet is addressed to them.

So an attacker can send
unsolicited (**gratuitous**) ARP replies from their *own*, allowed Ethernet source MAC
(`02:00:00:00:00:66`). The lie sits in the ARP sender IP field, which says `192.168.1.1`, the
gateway. That poisons `pc1`'s cache straight past port security.

```figure
type: header
title: ARP packet, forged reply from rogue claiming 192.168.1.1
note: "Layout from RFC 826."
fields:
  - {name: Hardware Type, short: HTYPE, bits: 16, value: 1, about: "Link-layer type (1 = Ethernet)"}
  - {name: Protocol Type, short: PTYPE, bits: 16, value: "0x0800", about: "Network-layer protocol (0x0800 = IPv4)"}
  - {name: Hardware Address Length, short: HLEN, bits: 8, value: 6, about: "Length of a MAC address in bytes (6)"}
  - {name: Protocol Address Length, short: PLEN, bits: 8, value: 4, about: "Length of an IPv4 address in bytes (4)"}
  - {name: Operation, short: OPER, bits: 16, value: 2, about: "1 = ARP request, 2 = ARP reply"}
  - {name: Sender Hardware Address, short: SHA, bits: 48, value: "02:00:00:00:00:66", highlight: true, about: "Sender's MAC address (checked by DAI against eth3's binding)"}
  - {name: Sender Protocol Address, short: SPA, bits: 32, value: "192.168.1.1", highlight: true, about: "IPv4 address claimed by the sender (checked by DAI)"}
  - {name: Target Hardware Address, short: THA, bits: 48, about: "Receiver's MAC address"}
  - {name: Target Protocol Address, short: TPA, bits: 32, about: "Receiver's IPv4 address"}
```

**Dynamic ARP Inspection (DAI).** DAI stops ARP spoofing by checking the *inside* of every ARP
packet that arrives on an **untrusted** port. On Cisco Catalyst switches the check compares the
packet's IP-to-MAC pair with the **DHCP snooping binding table**, and an ARP access list can cover
hosts with fixed IP addresses.

ARP that matches is forwarded; invalid ARP is dropped and logged.
Packets on **trusted** ports (like `eth1` → `gw` here) skip the checks, so the real
gateway's ARP replies pass freely. Cisco's guide says trusted ports are typically links between DAI-enabled switches.

On Linux, you build DAI on `eth3` from two `tc flower` rules, tried in order:

1. A lower-`pref` rule (`20`) that `pass`es `arp_sip 192.168.1.66` + `arp_sha 02:00:00:00:00:66`.
2. A higher-`pref` catch-all rule (`21`) that `drop`s every other ARP packet.

**Storm control (token-bucket policing).** Even with valid MAC, DHCP and ARP rules, a single host
can flood thousands of broadcast (`ff:ff:ff:ff:ff:ff`) frames per second. That bogs down every
device on the local area network (LAN).

**Storm control** puts a **token-bucket policer**, a rate limiter that spends one token per frame, on the
broadcasts entering each port. Tokens refill at the configured rate (`pkts_rate 5` = 5
packets/second), up to a small burst (`pkts_burst 5`). Normal ARP and DHCP bursts pass. Excess
broadcasts are dropped, and the `overlimits` and `dropped` counters go up.

**IPv6 note (RA-Guard, RFC 6105).** On IPv6 LANs, hosts learn their gateway from Internet Control
Message Protocol version 6 (ICMPv6) **Router Advertisements (RAs)** (type 134), not from DHCP or
ARP. **RA-Guard** (RFC 6105) does for rogue RAs what DHCP snooping does for rogue DHCP offers: the
switch identifies invalid RAs and blocks them, so a router advertisement from an access port that
has no router is dropped.

## ARP believes anyone

ARP has no proof in it. When a host receives an ARP reply that says "`192.168.1.1` is at
`02:00:00:00:00:66`", it updates its cache, even if it never asked. The ARP standard, RFC 826, says
to merge the sender's address into the table. So the attacker sends a few forged replies, and from
then on `pc1` sends its gateway traffic to the attacker's MAC address. That is **ARP spoofing**, or ARP
cache poisoning.

```show
title: Poisoning pc1's cache
text: Simulated. rogue's forged reply reaches pc1; pc1's next frame for the gateway goes to rogue.
simulate:
  - caption: "rogue, 192.168.1.66, sends pc1 an ARP reply nobody asked for: 192.168.1.1 is at 02:00:00:00:00:66, rogue's own MAC. ARP has no proof in it, so pc1 overwrites its entry for the gateway."
    send:
      - path: [rogue, sw1, pc1]
        label: "ARP: .1 is at …:66"
        color: "#c92a2a"
        pdu: {proto: ARP Reply, Source MAC: 02:00:00:00:00:66, Sender IP: 192.168.1.1, Sender MAC: 02:00:00:00:00:66, Target IP: 192.168.1.11}
        tag: [Sender IP, Sender MAC]
    ports: {pc1:eth1: {text: ".1 → …:66", tone: bad}}
  - caption: "pc1's next frame for the gateway carries destination MAC 02:00:00:00:00:66. sw1 delivers by MAC, so the frame goes to rogue instead of gw."
    send:
      - path: [pc1, sw1, rogue]
        label: "to the gateway"
        color: "#e8590c"
        pdu: {proto: ICMP Echo Request, Destination MAC: 02:00:00:00:00:66, Source IP: 192.168.1.11, Destination IP: 192.168.1.1}
        tag: [Destination MAC, Destination IP]
```

### What if rogue claims to be the gateway?

Check `pc1`'s entry for the gateway first:

```bash on:pc1
ping -c 1 -W 1 192.168.1.1
ip neigh show 192.168.1.1
```

Then run **Test your defense: forged ARP replies for the gateway** in **Tests**. It sends three
ARP replies into eth3, one a second, addressed to `pc1`, each claiming that `192.168.1.1` is at
`rogue`'s MAC.

**Predict.** Which MAC address does `pc1` hold for `192.168.1.1` now?

```bash on:pc1
ip neigh show 192.168.1.1
```

```text
192.168.1.1 dev eth1 lladdr 02:00:00:00:00:66 REACHABLE
```

`pc1` now sends everything for the gateway to `rogue`'s MAC, and believes it: the entry is
`REACHABLE`, because the replies were addressed to `pc1` itself. A ping to `192.168.1.1` still
comes back, so nothing looks wrong from `pc1`'s side.

The locked port let these through: they came from `rogue`'s own, allowed MAC address. Only the
*content* was a lie. Fix `pc1`'s cache before you go on:

```bash on:pc1
ip neigh flush dev eth1
ping -c 1 -W 1 192.168.1.1
```

<details class="deeper"><summary>Going deeper: exactly when Linux believes an ARP message</summary>

Linux follows RFC 826's merge rule with a few guards of its own, and they explain the output above.

- **Update, don't create.** By default (`arp_accept` 0) an ARP reply nobody asked for only
  *updates* an entry that already exists; it doesn't create a new one. That's why you pinged the
  gateway first: `pc1` had to have an entry for `192.168.1.1` before the lie could replace it.
- **Sent to me means `REACHABLE`.** Linux only treats an ARP reply sent to its own MAC as proof
  that the address is reachable. These replies were addressed to `pc1`'s MAC, so the poisoned
  entry is `REACHABLE`. A broadcast reply or a request does not assert reachability in the kernel's
  ARP code, so it does not make the entry `REACHABLE`: it leaves it `STALE`.
- **Lock time.** After an entry changes, Linux ignores a reply with a *different* MAC for the same
  IP for `locktime` (1 s by default), so two competing replies don't make it flap every
  millisecond. The real gateway's next ARP can put things back, and a gratuitous ARP is
  not held back by the lock time.

Static ARP entries (`ip neigh replace … nud permanent`) on critical hosts are immune to all of this,
at the cost of maintaining them by hand: the host-side equivalent of a static MAC table entry on a switch.

</details>

```quiz
question: "pc1 never sent an ARP request for 192.168.1.1. Why did it still accept rogue's reply?"
choices:
  - text: "ARP is stateless: a host merges the sender's address from any ARP message it receives, asked for or not"
    correct: true
    why: "RFC 826 tells hosts to update an existing entry from the sender fields of every ARP packet. There's no check that a request was ever sent."
  - text: "rogue's reply arrived on the gateway's port"
    why: "It arrived on eth3, rogue's port. pc1 can't even see which switch port a frame came in on."
  - text: "The reply was signed by rogue's MAC"
    why: "ARP has no signatures or proof of any kind. That missing proof is the whole problem."
```

## Dynamic ARP Inspection

A switch that knows which address belongs on which port can check the content. **Dynamic ARP
Inspection** compares each ARP message's *sender* fields with the binding table that DHCP
snooping built (`switching-l2-security-dhcp-snooping`), and drops ARP that doesn't match. On the
visitor's port only one binding exists: `192.168.1.66` is `02:00:00:00:00:66`.

```show
title: Dynamic ARP Inspection on sw1
text: Simulated. Linux bridges have no DAI; your two tc rules do the same job on eth3. Step through it.
start:
  ports:
    sw1:eth1: {text: trusted, tone: ok}
    sw1:eth2: {text: "DAI: check", tone: warn}
    sw1:eth3: {text: "DAI: check", tone: warn}
tables:
  "sw1: bindings (from DHCP snooping)":
    columns: [port, IP address, MAC address]
    rows:
      - [eth2, 192.168.1.11, "02:00:00:00:00:11"]
      - [eth3, 192.168.1.66, "02:00:00:00:00:66"]
  "sw1: ARP checks":
    columns: ["#", port, sender says, verdict]
    rows: []
simulate:
  - caption: "rogue sends a forged reply: \"sender 192.168.1.1 is at …:66\". It enters eth3, so sw1 checks the sender against eth3's binding, .66. It doesn't match: dropped."
    send:
      - {from: rogue, to: sw1, label: "ARP: .1 is at …:66", color: "#c92a2a", drop: "no binding for .1 on eth3"}
    tables:
      "sw1: ARP checks": {set: [[1, eth3, ".1 is at …:66", "✕ dropped"]]}
  - caption: pc1's cache still holds the real gateway. When pc1 asks "who has .1?", its sender pair, .11 and …:11, matches eth2's binding, so the request is flooded on.
    send:
      - {from: pc1, to: sw1, label: "ARP: who has .1?", color: "#1c7ed6"}
      - {from: sw1, to: gw, label: "ARP: who has .1?", color: "#1c7ed6", at: 0.7}
      - {from: sw1, to: rogue, label: "ARP: who has .1?", color: "#1c7ed6", at: 0.7}
    tables:
      "sw1: ARP checks": {set: [[2, eth2, ".11 is at …:11", "✓ matches, passed"]]}
  - caption: gw answers from eth1, the trusted uplink. Trusted ports aren't checked.
    send:
      - {path: [gw, sw1, pc1], label: "ARP: .1 is at …:01", color: "#2b8a3e"}
    tables:
      "sw1: ARP checks": {set: [[3, eth1, ".1 is at …:01", "trusted, not checked"]]}
  - caption: rogue's own ARP tells the truth, .66 at …:66. It matches eth3's binding and passes, so the visitor's laptop still works.
    send:
      - {from: rogue, to: sw1, label: "ARP from .66", color: "#1c7ed6"}
      - {from: sw1, to: gw, label: "ARP from .66", color: "#1c7ed6", at: 0.7}
      - {from: sw1, to: pc1, label: "ARP from .66", color: "#1c7ed6", at: 0.7}
    tables:
      "sw1: ARP checks": {set: [[4, eth3, ".66 is at …:66", "✓ matches, passed"]]}
```

The Linux bridge has no DAI, so you write the binding as two `tc` rules on eth3: pass ARP whose
sender is that pair, drop all other ARP. Rules run in order of `pref`.

**Task 1.** Add the two rules on `sw1`:

```bash on:sw1
tc filter add dev eth3 ingress pref 20 protocol arp flower arp_sip 192.168.1.66 arp_sha 02:00:00:00:00:66 action pass
tc filter add dev eth3 ingress pref 21 protocol arp flower action drop
tc filter show dev eth3 ingress
```

```vendors
ios-xe:
  cmd: |
    ip arp inspection vlan 1
    interface GigabitEthernet1/0/1
     ip arp inspection trust
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-3/configuration_guide/sec/b_173_sec_9300_cg/configuring_dynamic_arp_inspection.html
```

Run **Test your defense: forged ARP replies for the gateway** again, then check `pc1`'s entry and
ping the gateway from `rogue` (`ping -c 2 192.168.1.1`).

### What happened

`pc1` still holds `02:00:00:00:00:01` for the gateway: the forged replies said "sender
`192.168.1.1`" and were dropped at eth3. `rogue`'s own ARP, sender `192.168.1.66`, still passes,
so its ping works. A real switch fills that rule from the DHCP leases it saw, for every port at
once, and lets the trusted uplink through unchecked.

Step through both runs of the test, without and with your rules.

```show
title: Three forged replies, without and with ARP inspection
text: "One real run: the same three forged replies to pc1, first with no ARP rules on eth3, then with your Task 1 rules."
simplifies: "From a run of this lab (tcpdump on sw1 eth3, ip neigh on pc1, tc -s on sw1). tc counted the second test: 3 pkt, dropped 3."
scene:
  - {type: terminal, host: "root@pc1", prompt: "#", from: "switching-l2-security-arp-inspection: run for #1214, ip neigh on pc1"}
  - {type: table, from: "switching-l2-security-arp-inspection: run for #1214, tcpdump and tc -s on sw1 eth3"}
tables:
  "sw1 eth3: forged replies":
    columns: [time, from MAC, to MAC, says, ARP rules, result]
    rows: []
simulate:
  - caption: "Before the test, pc1 holds the gateway's real MAC, …:01, confirmed by a ping a moment ago."
    run:
      cmd: ip neigh show 192.168.1.1
      out: "192.168.1.1 dev eth1 lladdr 02:00:00:00:00:01 REACHABLE"
      hl: {"02:00:00:00:00:01": ok}
  - caption: "No ARP rules yet. Three replies from rogue's own MAC, one a second, addressed to pc1, each saying 192.168.1.1 is at …:66. The locked port lets them through: the source MAC is rogue's allowed one."
    tables: {"sw1 eth3: forged replies": {set: [["17:10:02.52", "…:66 (rogue)", "…:11 (pc1)", ".1 is-at …:66", none, passed], ["17:10:03.52", "…:66 (rogue)", "…:11 (pc1)", ".1 is-at …:66", none, passed], ["17:10:04.53", "…:66 (rogue)", "…:11 (pc1)", ".1 is-at …:66", none, passed]]}}
  - caption: "pc1 believed them. Its entry for the gateway now holds rogue's MAC, and says REACHABLE. Six seconds later it still does."
    run:
      cmd: ip neigh show 192.168.1.1
      out: "192.168.1.1 dev eth1 lladdr 02:00:00:00:00:66 REACHABLE"
      hl: {"02:00:00:00:00:66": bad}
  - caption: "With Task 1's rules on eth3 and pc1's cache fresh again, the same test runs. pc1 keeps the real MAC."
    run:
      cmd: ip neigh show 192.168.1.1
      out: "192.168.1.1 dev eth1 lladdr 02:00:00:00:00:01 REACHABLE"
      hl: {"02:00:00:00:00:01": ok}
  - caption: "The counter on the drop-any-other-ARP rule (pref 21) says why: 3 packets, 3 dropped. rogue's own ARP still passes, so its ping to the gateway works."
    tables: {"sw1 eth3: forged replies": {set: [["second test", "…:66 (rogue)", "…:11 (pc1)", ".1 is-at …:66", "pref 21", "3 of 3 dropped"]]}}
    mark: {"sw1 eth3: forged replies": {"second test": {result: ok}}}
```

Here are your tc rules on eth3 as a small list sw1 reads top to bottom for every frame.

```show
title: The rules on eth3, in pref order
text: sw1 tests each frame that comes in on eth3 against its tc rules, lowest pref first. The first rule that decides wins.
simplifies: The rules are the ones the lab adds (DHCP snooping's pref 10, then your two from Task 1), written in words instead of tc syntax.
scene: {type: table, from: "switching-l2-security: tc rules from the dhcp-snooping and arp-inspection solutions"}
tables:
  "sw1: eth3 ingress rules":
    columns: [pref, matches, action]
    rows:
      - ["10", "UDP from port 67 (a DHCP server)", drop]
      - ["20", "ARP from 192.168.1.66 at …:66", pass]
      - ["21", "any other ARP", drop]
simulate:
  - caption: "rogue's forged reply says \"192.168.1.1 is at …:66\". It isn't from a DHCP server, so pref 10 doesn't match. Its sender isn't .66, so pref 20 doesn't match either."
    mark: {"sw1: eth3 ingress rules": {"10": muted, "20": muted}}
  - caption: pref 21 matches any ARP, and drops it. pc1 never sees the lie.
    mark: {"sw1: eth3 ingress rules": {"21": bad}}
  - caption: "rogue's own ARP request says the truth: sender 192.168.1.66 at …:66. pref 20 matches and passes it, so the visitor's laptop can still find the gateway."
    mark: {"sw1: eth3 ingress rules": {"10": muted, "20": ok, "21": null}}
  - caption: An ordinary ping from rogue is neither ARP nor DHCP. No rule matches, so sw1 forwards it as usual.
    mark: {"sw1: eth3 ingress rules": {"10": muted, "20": muted, "21": muted}}
```

```quiz
question: "rogue's forged reply claims sender 192.168.1.1. Why does ARP inspection drop it on eth3?"
choices:
  - text: "eth3's only binding is 192.168.1.66 at …:66, and an ARP message whose sender doesn't match the port's binding is dropped"
    correct: true
    why: "ARP inspection checks the content, not the Ethernet source. The sender fields claim an address that was never given to that port."
  - text: "Because the Ethernet source MAC isn't allowed on eth3"
    why: "…:66 is allowed on eth3; that's why port security didn't help. The mismatch is inside the ARP message."
  - text: "Because all ARP replies are dropped on access ports"
    why: "Truthful ARP still passes, or hosts couldn't reach each other. Only ARP that doesn't match a binding is dropped."
```

```quiz
question: "Why is eth1, the port toward gw, trusted for ARP inspection?"
choices:
  - text: "gw has a fixed address with no DHCP binding, so its genuine replies would otherwise be dropped"
    correct: true
    why: "Bindings come from DHCP leases. Routers and uplinks are trusted (or given static entries) so their real ARP isn't blocked."
  - text: "Trusted ports make the check faster"
    why: "Trust isn't about speed. It's that there's nothing to check gw's ARP against."
  - text: "ARP never arrives on uplinks"
    why: "gw answers ARP requests all the time, through eth1. Those replies have to pass."
```

## Storm control

One more thing a single port can do is shout. Broadcasts go to every port, so a laptop that sends
thousands a second (a bug, a loop behind it, or an attack) loads every host on the LAN. **Storm
control** caps the broadcast rate a port may send in; the rest is dropped.

**Task 2.** Let eth3 send at most 5 broadcast frames a second:

```bash on:sw1
tc filter add dev eth3 ingress pref 30 protocol all flower dst_mac ff:ff:ff:ff:ff:ff action police pkts_rate 5 pkts_burst 5 conform-exceed drop/pipe action pass
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1/0/3
     storm-control broadcast level pps 5
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-3/configuration_guide/sec/b_173_sec_9300_cg/configuring_port_based_traffic_control.html
```

**Predict.** `rogue` sends 100 broadcasts in 5 seconds. How many get through?

Run **Test your defense: a burst of broadcasts** in **Tests**. It sends 100 broadcasts into eth3 in
5 seconds.

Run **sw1: what the port filters dropped**:

```text
	Sent 4600 bytes 100 pkt (dropped 69, overlimits 69 requeues 0)
```

### What happened

Read those `tc -s filter show` counters:

- `100 pkt`: the total number of broadcast frames the rule matched.
- `4600 bytes`: 100 × 46 bytes. On ingress, tc counts each frame from just after its 14-byte
  Ethernet header.
- `overlimits 69`: how many packets exceeded the token bucket of 5 packets per second (pps) plus a burst of 5.
- `dropped 69`: every overlimit packet was discarded, leaving ~31 frames passed.

The `action order 2` line under it counts the frames that passed. Your numbers can differ by a
frame or two from run to run (one run here dropped 71 and passed 29).

About 30 got through: 5 a second for 5 seconds, plus the burst of 5 allowed at the start. ARP
broadcasts are checked by the rules at pref 20 and 21 first, so ARP isn't counted here.

<details class="deeper"><summary>Going deeper: the token bucket, and how tc reads a rule list</summary>

**The bucket.** `police pkts_rate 5 pkts_burst 5` keeps a bucket that holds at most 5 tokens and
refills at 5 tokens a second. Each matching frame needs one token. With a token, it *conforms* and
goes on (`pipe`, then `action pass`); without one, it *exceeds* and is dropped.

`rogue` sent a frame
every 50 ms, 20 a second: the full bucket let the first 5 through at once, then only the 5 tokens
added each second, about 1 frame in 4. Over 5 seconds that's 5 + 25 = 30, plus one token that
refilled before the last frame: the 31 that passed.

**Packets or bits.** Storm control on a hardware switch is not necessarily this token bucket. Cisco Catalyst switches,
for example, count each 1-second interval and, once the level is crossed, block that traffic type
until it falls back below the level, rather than police it smoothly like this token bucket. Read your
platform's definition before copying a number from one platform to another.

**The rule list.** `tc` tries filters in order of `pref`, lowest first. A `pass` or `drop` ends the
search for that frame; a filter that doesn't match passes the frame to the next one. So on eth3 an
ARP frame meets pref 20 (pass if the sender is `rogue`'s real pair) and pref 21 (drop the rest) and
never reaches the storm-control rule at pref 30.

Number the storm-control rule 10 instead and the
order works against you: a forged ARP broadcast that finds a token is accepted by that rule's
`action pass` and never reaches the inspection rules. Rule order can turn one guard into a bypass
for another.

</details>

Step through the police action's token bucket for rogue's 100 broadcasts.

```show
title: 5 broadcasts a second, with a burst of 5
text: Simulated. The pref 30 rule polices broadcasts entering eth3.
tables:
  "sw1: eth3 broadcast bucket":
    columns: [time, tokens, passed so far, dropped so far]
    rows: [["0 s", "5 (full)", "0", "0"]]
simulate:
  - caption: rogue starts sending 20 broadcasts a second. The first five find tokens in the full bucket, so they pass at once.
    send:
      - {from: rogue, to: sw1, label: "broadcasts", color: "#1c7ed6"}
      - {from: sw1, to: pc1, label: broadcast, color: "#1c7ed6", at: 0.7}
      - {from: sw1, to: gw, label: broadcast, color: "#1c7ed6", at: 0.7}
    tables: {"sw1: eth3 broadcast bucket": {set: [["0.25 s", "0", "5", "0"]]}}
  - caption: Now the bucket refills at 5 tokens a second while 20 broadcasts a second arrive. Each second about 5 pass and 15 are dropped.
    send: [{from: rogue, to: sw1, label: "broadcast", color: "#c92a2a", drop: "over 5 pps"}]
    tables: {"sw1: eth3 broadcast bucket": {set: [["1 s", "0", "~10", "~10"]]}}
  - caption: After 5 seconds about 30 have passed, 5 for each second plus the first burst of 5, and about 70 were dropped. The tc counters said 69.
    tables: {"sw1: eth3 broadcast bucket": {set: [["5 s", "0", "~31", "69"]]}}
    ports: {sw1:eth3: {text: "policing", tone: warn}}
```

```quiz
question: "rogue sent 100 broadcasts in 5 seconds and about 31 got through. Where does 31 come from?"
choices:
  - text: "5 a second for 5 seconds is 25, plus the burst of 5 allowed at the start (and one or two from timing)"
    correct: true
    why: "The bucket starts full with 5 tokens and refills at 5 a second. Everything beyond that is dropped."
  - text: "The first 31 frames, then the port shut down"
    why: "This rule drops the excess and keeps the port up. Some switches can shut a port instead, but this one polices."
  - text: "rogue's network card could only send 31"
    why: "All 100 were matched by the rule; the counters show `100 pkt`. 69 were dropped as over the limit."
```

```quiz
question: "Why aren't rogue's ARP broadcasts counted by the storm-control rule?"
choices:
  - text: "The ARP rules at pref 20 and 21 come first and decide every ARP frame, so ARP never reaches the pref 30 rule"
    correct: true
    why: "tc tests rules in pref order, and pass or drop ends the search. Only non-ARP broadcasts get as far as the police action."
  - text: "ARP isn't a broadcast"
    why: "ARP requests are sent to ff:ff:ff:ff:ff:ff, so they are broadcasts. They just stop at an earlier rule."
  - text: "Storm control only counts IPv6"
    why: "The rule matches any protocol with a broadcast destination. The ordering of the rules is what keeps ARP out of it."
```

<details class="deeper"><summary>Going deeper: Router Advertisement guard for IPv6</summary>

IPv6 hosts learn their router from Router Advertisements (ICMPv6 type 134), so a laptop that sends
one becomes a gateway, just like a rogue DHCP server. **RA-Guard** (RFC 6105) drops Router
Advertisements on ports where no router should be. This lab runs IPv4 only; on a Linux switch the
rule would be `tc filter add dev eth3 ingress protocol ipv6 flower ip_proto icmpv6 type 134 action
drop`.

</details>

## Summary

- ARP has no proof in it. A host merges the sender's address from an ARP message into an entry it already holds, even if it never asked.
- A forged reply can come from an attacker's own, allowed MAC address, so port security lets it through. The lie is inside the ARP message.
- In the defense test, forged replies replaced the gateway's MAC address in the PC's cache, and nothing looked wrong from the PC.
- Dynamic ARP Inspection compares the sender fields of each ARP message on an untrusted port with the binding table, and drops what does not match.
- Trusted ports are not checked, because a gateway with a fixed address has no DHCP binding to compare with.
- You built the same check from two filter rules: pass the one true pair, then drop every other ARP message. Rules run in order, and the first that decides wins.
- Storm control caps the broadcasts a port may send in. With 5 a second and a burst of 5, about 30 of 100 test broadcasts got through.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| ARP spoofing | sending forged ARP so that others send their traffic to the attacker; also ARP cache poisoning | ARP believes anyone |
| Sender Protocol Address (SPA) | the sender's IP address inside an ARP packet, where the lie sits | Concepts for this lab |
| Dynamic ARP Inspection (DAI) | checking the inside of each ARP packet that arrives on an untrusted port | Concepts for this lab |
| DHCP snooping binding table | the table of address pairs per port that ARP is compared with | Concepts for this lab |
| Trusted port | a port whose ARP is not checked, such as the one toward the gateway | Concepts for this lab |
| Storm control | a cap on the broadcast rate a port may send in | Storm control |
| Token bucket | a store of tokens refilled at a fixed rate; a frame without a token is dropped | Storm control |
| RA-Guard | blocking IPv6 Router Advertisements on ports where no router should be | Concepts for this lab |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-l2-security-arp-inspection
```

## Security lens

- Each guard in this series stops one lie: a fake source MAC address, a fake DHCP server, a fake
  ARP sender. An attacker looks for the one you didn't turn on, so they belong together on every
  access port.
- Notice it: drop counters on the guards (`tc -s filter show`), and, on real switches, the
  violation logs each guard writes.
- Stop it at the next layer too: encrypted protocols (Transport Layer Security (TLS), Secure Shell (SSH)) make a man-in-the-middle position
  far less useful.

## Further consideration

1. DAI needs a binding for every host. What do you do about servers and printers with fixed
   addresses that never ask DHCP?
2. A storm-control limit that is too low breaks normal ARP and DHCP during a busy morning. How would
   you choose the number for a port, and what would you measure first?

## Reference

- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): ARP, November 1982, and the merge rule that makes spoofing work (packet reception; Introduction)
- [RFC 6105](https://www.rfc-editor.org/rfc/rfc6105.html): IPv6 Router Advertisement Guard (switch identifies and blocks invalid RAs)
- [RFC 4861 §4.2](https://www.rfc-editor.org/rfc/rfc4861.html#section-4.2): Router Advertisement is ICMPv6 type 134
- [Cisco Catalyst 9300 17.9: Dynamic ARP Inspection](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-9/configuration_guide/sec/b_179_sec_9300_cg/configuring_dynamic_arp_inspection.html): DAI on untrusted ports, DHCP snooping binding database, ARP ACLs, trusted ports, drop and log
- [tc-actions(8)](https://man7.org/linux/man-pages/man8/tc-actions.8.html): pass ends classification, drop, pipe
- [Linux kernel net/sched/cls_api.c](https://github.com/torvalds/linux/blob/master/net/sched/cls_api.c): filters in a chain are kept in ascending prio order, so the lowest pref is tried first
- [arp(7)](https://man7.org/linux/man-pages/man7/arp.7.html): locktime default 1 second
- [ip-neighbour(8)](https://man7.org/linux/man-pages/man8/ip-neighbour.8.html): a permanent entry is valid forever and removed only administratively
- [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html): `arp_sip`, `arp_sha`,
  `dst_mac`, and filter actions (also Going deeper: the token bucket)
- [tc-police(8)](https://man7.org/linux/man-pages/man8/tc-police.8.html): `pkts_rate`, `pkts_burst`,
  and the conform and exceed actions (also Going deeper: the token bucket)
- [Linux kernel `net/ipv4/arp.c`, `arp_process()`](https://github.com/torvalds/linux/blob/master/net/ipv4/arp.c): only a reply addressed to the host marks an entry REACHABLE, broadcast replies and requests leave it STALE; `locktime` 1 s; gratuitous ARP overrides it (Going deeper: when Linux believes ARP)
- [Linux ip-sysctl, `arp_accept`](https://docs.kernel.org/networking/ip-sysctl.html): gratuitous ARP updates existing entries but creates none by default (Going deeper: when Linux believes ARP)
- [Cisco Catalyst 9300: Port-Based Traffic Control](https://www.cisco.com/c/en/us/td/docs/Sanity_test/INC9625337/b_1710_sec_9300_cg1/m9_1710_sec_port_trfc_ctrl_cg.html): storm control's 1-second interval and blocking until the rate falls (Going deeper: the token bucket)
