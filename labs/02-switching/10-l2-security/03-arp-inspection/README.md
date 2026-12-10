# ARP spoofing, ARP inspection and storm control

## Scenario

The visitor's port is locked to one Media Access Control (MAC) address, and it can't hand out Dynamic
Host Configuration Protocol (DHCP) leases any more. There's still a way to become `pc1`'s gateway without touching DHCP: lie about who
`192.168.1.1` is. In this lab you poison `pc1`'s Address Resolution Protocol (ARP) cache from
`rogue`, then make `sw1` check every ARP message from the visitor's port, and cap how many
broadcasts that port may send.

| Node | Role | Address | MAC address | sw1 port |
|---|---|---|---|---|
| `gw` | router | `192.168.1.1` | `02:00:00:00:00:01` | eth1 |
| `pc1` | office PC | `192.168.1.11` | `02:00:00:00:00:11` | eth2 |
| `rogue` | you, the attacker | `192.168.1.66` | `02:00:00:00:00:66` | eth3 |

## Concepts for this lab

In `switching-l2-security-port-security` and `switching-l2-security-dhcp-snooping`, you locked
`eth3` to `rogue`'s own Media Access Control (MAC) address and blocked rogue Dynamic Host
Configuration Protocol (DHCP) offers (see `switching-reading-l2-security` for the full overview).
This lab closes the last two Layer 2 holes: **ARP cache poisoning** and **broadcast storms**.

**Why ARP is trivially spoofed (RFC 826).** An Address Resolution Protocol (ARP) packet carries
four address fields inside its payload: **Sender Hardware Address** (sender MAC), **Sender Protocol
Address (SPA)** (sender Internet Protocol (IP) address), Target Hardware Address and Target
Protocol Address. Because ARP is stateless, Request for Comments (RFC) 826 instructs hosts to merge
an incoming ARP reply's sender IP → sender MAC mapping into their ARP cache even if they never sent
a request. An attacker can therefore send unsolicited (**gratuitous**) ARP replies using their
*own* legitimate Ethernet source MAC (`02:00:00:00:00:66`) while putting the gateway's IP
(`192.168.1.1`) in the ARP sender IP field — poisoning `pc1`'s cache straight past port security.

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

**Dynamic ARP Inspection (DAI).** **DAI** stops ARP spoofing by inspecting the *inside* of every
ARP packet arriving on an **untrusted** port. The switch checks the packet's `(Sender IP, Sender
MAC)` against the **DHCP snooping binding table** (plus any static ARP bindings for hosts with
fixed IP addresses). Matching ARP frames are forwarded; mismatched ARP frames are dropped and
logged. **Trusted** uplinks (facing routers and other switches, like `eth1` → `gw`) skip inspection
so the real gateway's ARP replies pass freely. On Linux, you implement DAI on `eth3` with two
ordered `tc flower` rules: a lower-`pref` (`20`) rule that `pass`es `arp_sip 192.168.1.66` +
`arp_sha 02:00:00:00:00:66`, followed by a higher-`pref` (`21`) catch-all rule that `drop`s every
other ARP packet.

**Storm control (token-bucket policing).** Even with valid MAC, DHCP and ARP rules, a single host
can flood thousands of broadcast (`ff:ff:ff:ff:ff:ff`) frames per second and bog down every device
on the local area network (LAN). **Storm control** applies a per-port **token-bucket policer** to
ingress broadcasts: tokens refill at the configured rate (`pkts_rate 5` = 5 packets/second) up to a
small burst (`pkts_burst 5`). Normal ARP/DHCP bursts pass; excess broadcasts are dropped (`overlimits`
and `dropped` counters increment).

**IPv6 note (RA-Guard, RFC 6105).** On IPv6 LANs, hosts learn their gateway from Internet Control
Message Protocol version 6 (ICMPv6) **Router Advertisements (RAs)** (type 134) rather than DHCP or
ARP. **RA-Guard** plays the same role as DHCP snooping + DAI by dropping type-134 RAs on untrusted
access ports.

## Before you start

- `basics-ethernet-arp`: ARP requests and replies.
- `switching-l2-security-dhcp-snooping`: the binding table.

## ARP believes anyone

ARP has no proof in it. When a host receives an ARP reply that says "`192.168.1.1` is at
`02:00:00:00:00:66`", it updates its cache, even if it never asked (the ARP standard, Request for Comments
(RFC) 826, says to merge the sender's address into the table). So the attacker sends a few forged replies, and from then on
`pc1` sends its gateway traffic to the attacker's MAC address. That is **ARP spoofing**, or ARP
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

Then send three forged replies from `rogue`, one a second, to everyone:

```bash on:rogue
python3 -c "
from scapy.all import Ether, ARP, sendp
sendp(Ether(src='02:00:00:00:00:66', dst='ff:ff:ff:ff:ff:ff')/ARP(op=2, hwsrc='02:00:00:00:00:66', psrc='192.168.1.1', hwdst='ff:ff:ff:ff:ff:ff', pdst='192.168.1.1'), iface='eth1', count=3, inter=1, verbose=0)
print('sent 3 fake ARP replies')"
```

**Predict.** Which MAC address does `pc1` hold for `192.168.1.1` now?

```bash on:pc1
ip neigh show 192.168.1.1
```

```text
192.168.1.1 dev eth1 lladdr 02:00:00:00:00:66 STALE
```

If it still shows `02:00:00:00:00:01`, you probably sent the forged replies within about five
seconds of the ping. `gw` then checks its own entry for `pc1` with a unicast ARP request, which
carries the real sender pair and puts the gateway's MAC back in `pc1`'s cache. Send the three
replies again and look once more.

The locked port let these through: they came from `rogue`'s own, allowed MAC address. Only the
*content* was a lie. Fix `pc1`'s cache before you go on:

```bash on:pc1
ip neigh flush dev eth1
ping -c 1 -W 1 192.168.1.1
```

<details class="deeper"><summary>Going deeper: exactly when Linux believes an ARP message</summary>

Linux follows RFC 826's merge rule with a few guards of its own, and they explain the output above.

- **Update, don't create.** By default (`arp_accept` 0) a gratuitous ARP only *updates* an
  entry that already exists; it doesn't create a new one. These forged replies are gratuitous: the
  sender and target IP are both `192.168.1.1`. That's why you pinged the gateway first:
  `pc1` had to have an entry for `192.168.1.1` before the lie could replace it.
- **Broadcast means `STALE`.** Linux only treats an ARP reply sent to its own MAC as proof that the
  address is reachable. These replies went to the broadcast address, so the poisoned entry is marked
  `STALE`, not `REACHABLE`. The next time `pc1` uses it, it sends a unicast check to
  `02:00:00:00:00:66`. If `rogue` answers that too, the lie is confirmed.
- **Lock time.** After an entry changes, Linux ignores an ordinary reply with a *different* MAC for
  the same IP for `locktime` (1 s by default), so two competing replies don't make it flap every
  millisecond. A gratuitous ARP is exempt and overrides at once. Either way the real gateway's next
  ARP can put things back, which is why spoofing tools keep sending a forged reply every second or
  two.

Static ARP entries (`ip neigh replace … nud permanent`) on critical hosts are immune to all of this,
at the cost of maintaining them by hand: the host-side equivalent of a static MAC table entry on a switch.

</details>

Step through those three forged replies and what they did to pc1's cache.

```show
title: Three forged replies poison pc1's cache
text: Simulated. rogue's real MAC is …:66, which the locked port allows.
tables:
  "pc1: ARP cache":
    columns: [IP address, MAC, state]
    rows: [[192.168.1.1, "02:…:01 (gw)", reachable]]
simulate:
  - caption: rogue broadcasts an ARP reply whose sender fields say 192.168.1.1 is at 02:00:00:00:00:66. The Ethernet source is rogue's own allowed MAC, so the locked port forwards it like any other frame.
    send: [{from: rogue, to: sw1, label: "ARP: .1 is at …:66", color: "#c92a2a"}, {from: sw1, to: pc1, label: "ARP: .1 is at …:66", color: "#c92a2a", at: 0.7}, {from: sw1, to: gw, label: "ARP: .1 is at …:66", color: "#c92a2a", at: 0.7}]
  - caption: pc1 never asked, but RFC 826 says to merge the sender's address into the table. pc1 overwrites the gateway's entry with rogue's MAC.
    tables: {"pc1: ARP cache": {set: [[192.168.1.1, "02:…:66 (rogue)", stale]]}}
  - caption: rogue repeats the lie every second so the real gateway's next reply doesn't fix the entry for long.
    send: [{path: [rogue, sw1, pc1], label: "ARP: .1 is at …:66", color: "#c92a2a"}]
  - caption: pc1's next packet for anywhere off the LAN is framed to …:66. sw1 delivers it to rogue, exactly as its MAC table says it should.
    send: [{path: [pc1, sw1, rogue], label: "dst MAC …:66", color: "#c92a2a"}]
```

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
Inspection (DAI)** compares each ARP message's *sender* fields with the binding table that DHCP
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

Send the three forged replies from `rogue` again, then check `pc1`'s entry and ping the gateway
from `rogue` (`ping -c 2 192.168.1.1`).

### What happened

`pc1` still holds `02:00:00:00:00:01` for the gateway: the forged replies said "sender
`192.168.1.1`" and were dropped at eth3. `rogue`'s own ARP, sender `192.168.1.66`, still passes,
so its ping works. A real switch fills that rule from the DHCP leases it saw, for every port at
once, and lets the trusted uplink through unchecked.

Here are your tc rules on eth3 as a small list sw1 reads top to bottom for every frame.

```show
title: The rules on eth3, in pref order
text: Simulated. Each frame entering eth3 is tested against the rules in order; the first that decides wins.
tables:
  "sw1: eth3 ingress rules":
    columns: [pref, matches, action]
    rows:
      - ["10", "UDP source port 67", drop]
      - ["20", "ARP, sender .66 at …:66", pass]
      - ["21", "any other ARP", drop]
simulate:
  - caption: rogue's forged reply says sender 192.168.1.1. It isn't a DHCP server message, so pref 10 doesn't match. It isn't sender .66 at …:66, so pref 20 doesn't match. pref 21 matches any ARP, and drops it.
    send: [{from: rogue, to: sw1, label: "ARP: .1 is at …:66", color: "#c92a2a", drop: "pref 21: drop"}]
  - caption: rogue's own ARP request says sender 192.168.1.66 at …:66. pref 20 matches and passes it, so the visitor's laptop can still find the gateway.
    send: [{path: [rogue, sw1, gw], label: "ARP from .66", color: "#2b8a3e"}]
  - caption: An ordinary ping from rogue isn't ARP and isn't DHCP, so no rule matches and it's forwarded as usual.
    send: [{path: [rogue, sw1, gw], label: "ICMP echo", color: "#e8590c"}]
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
thousands a second (a bug, a loop behind it, or an attack) loads every host on the local area network (LAN). **Storm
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

```bash on:rogue
python3 -c "
from scapy.all import Ether, sendp, Raw
sendp(Ether(src='02:00:00:00:00:66', dst='ff:ff:ff:ff:ff:ff', type=0x88b5)/Raw(b'x'*46), iface='eth1', count=100, inter=0.05, verbose=0)
print('sent 100 broadcasts in 5 seconds')"
```

Run **sw1: what the port filters dropped**:

```text
	Sent 4600 bytes 100 pkt (dropped 69, overlimits 69 requeues 0)
```

### What happened

Read those `tc -s filter show` counters: `100 pkt` is the total number of broadcast frames matched
by the rule (`4600 bytes` = 100 × 46 bytes: on ingress, tc counts each frame from just after its
14-byte Ethernet header); `overlimits 69` is how many packets exceeded
the 5 pps + 5 burst token bucket; and `dropped 69` confirms every overlimit packet was discarded,
leaving ~31 frames passed. The `action order 2` line under it counts the frames that passed. Your
numbers can differ by a frame or two from run to run (one run here dropped 71 and passed 29).

About 30 got through: 5 a second for 5 seconds, plus the burst of 5 allowed at the start. ARP
broadcasts are checked by the rules at pref 20 and 21 first, so ARP isn't counted here.

<details class="deeper"><summary>Going deeper: the token bucket, and how tc reads a rule list</summary>

**The bucket.** `police pkts_rate 5 pkts_burst 5` keeps a bucket that holds at most 5 tokens and
refills at 5 tokens a second. Each matching frame needs one token. With a token, it *conforms* and
goes on (`pipe`, then `action pass`); without one, it *exceeds* and is dropped. `rogue` sent a frame
every 50 ms, 20 a second: the full bucket let the first 5 through at once, then only the 5 tokens
added each second, about 1 frame in 4. Over 5 seconds that's 5 + 25 = 30, plus one token that
refilled before the last frame: the 31 that passed.

**Packets or bits.** Hardware storm control is set differently from vendor to vendor (as a share of
link speed, or in bits or packets per second, each measured its own way). Cisco Catalyst switches,
for example, count each 1-second interval and, once the level is crossed, block that traffic type
until it falls back below the level, rather than police it smoothly like this token bucket. Read your
platform's definition before copying a number between vendors.

**The rule list.** `tc` tries filters in order of `pref`, lowest first. A `pass` or `drop` ends the
search for that frame; a filter that doesn't match passes the frame to the next one. So on eth3 an
ARP frame meets pref 20 (pass if the sender is `rogue`'s real pair) and pref 21 (drop the rest) and
never reaches the storm-control rule at pref 30. Number the storm-control rule 10 instead and the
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

- [RFC 826](https://www.rfc-editor.org/rfc/rfc826): ARP, and the merge rule that makes spoofing work
- [RFC 6105](https://www.rfc-editor.org/rfc/rfc6105): IPv6 Router Advertisement Guard
- [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html): `arp_sip`, `arp_sha`,
  `dst_mac`
- [tc-police(8)](https://man7.org/linux/man-pages/man8/tc-police.8.html): `pkts_rate`, `pkts_burst`
- [Linux kernel `net/ipv4/arp.c`, `arp_process()`](https://github.com/torvalds/linux/blob/master/net/ipv4/arp.c): only a unicast reply marks an entry REACHABLE; `locktime` 1 s; gratuitous ARP overrides it (Going deeper: when Linux believes ARP)
- [Linux ip-sysctl, `arp_accept`](https://docs.kernel.org/networking/ip-sysctl.html): gratuitous ARP updates existing entries but creates none by default (Going deeper: when Linux believes ARP)
- [tc-police(8)](https://man7.org/linux/man-pages/man8/tc-police.8.html) and [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html): `pkts_rate`/`pkts_burst` and filter actions (Going deeper: the token bucket)
- [Cisco Catalyst 9300: Port-Based Traffic Control](https://www.cisco.com/c/en/us/td/docs/Sanity_test/INC9625337/b_1710_sec_9300_cg1/m9_1710_sec_port_trfc_ctrl_cg.html): storm control's 1-second interval and blocking until the rate falls (Going deeper: the token bucket)
