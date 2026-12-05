# MAC flooding and port security

## Scenario

A small office: the router `gw`, an office PC `pc1`, and a desk for visitors, all on one access
switch, `sw1`. Today you sit at the visitor's desk, `rogue`, and play the attacker. Your first
target is the switch itself: can you make it send you traffic meant for `pc1`? Then you swap sides
and stop it.

| Node | Role | Address | MAC address | sw1 port |
|---|---|---|---|---|
| `gw` | router and Dynamic Host Configuration Protocol (DHCP) server | `192.168.1.1` | `02:00:00:00:00:01` | eth1 |
| `pc1` | office PC | `192.168.1.11` | `02:00:00:00:00:11` | eth2 |
| `rogue` | the visitor's desk: you, the attacker | `192.168.1.66` | `02:00:00:00:00:66` | eth3 |

`sw1` is a Linux bridge whose Media Access Control (MAC) table holds only 64 addresses, like a
cheap switch. (Real switches hold thousands; the attack is the same, only bigger.)

## Concepts for this lab

Before launching the attack, understand why an unguarded switch fails open into a hub and how port
security stops it. For all four Layer 2 attacks and their defences side by side, see
`switching-reading-l2-security`.

**Why a switch's MAC table is finite.** A hardware switch stores its forwarding database (FDB) in
high-speed Content Addressable Memory (CAM) with a fixed maximum number of entries (here,
`fdb_max_learned 64` on `sw1`'s Linux bridge). Every time a frame enters a port, the switch learns
its source MAC unconditionally.

**How MAC flooding turns a switch into a hub.** An attacker on an access port (`rogue`) transmits
hundreds of frames with randomly generated source MAC addresses. Each frame consumes a slot in the
FDB until `fdb_n_learned` hits `fdb_max_learned`. Once full, the switch cannot learn legitimate
hosts (such as `pc1` after its entry ages out). Every frame addressed to `pc1` is therefore treated
as **unknown unicast** and **flooded out of every port** — including `rogue`'s port. Because
`pc1` still receives its pings, nothing looks broken while the attacker quietly sniffs traffic.

**How port security defends the port.** **Port security** bounds which source MAC addresses an
access port may use:

- **Maximum MAC count:** caps a desk port at 1 MAC (or 2–3 when an Internet Protocol (IP) phone
  sits in front of a PC).
- **Static pinning & locked ports:** on a Linux bridge, `bridge fdb replace <MAC> dev eth3 master
  static` pins the legitimate host, `learning off` stops dynamic learning, and `locked on` drops
  any ingress frame whose source MAC does not match an existing entry on that port.
- **Violation modes on hardware switches:** when an unknown MAC arrives, switches either **protect**
  (silently drop), **restrict** (drop + increment counter + log), or **shutdown** (err-disable the
  port until an admin intervenes).

**Reading `bridge -d link show dev eth3`.** Look for two flags on the port line: `learning off`
(the switch will no longer add dynamic entries from frames arriving on `eth3`) and `locked on`
(frames from any unpinned source MAC are dropped at ingress before reaching the bridge).

**What port security cannot stop.** Port security checks only the Ethernet source MAC. An attacker
who spoofs the desk's real MAC (`02:00:00:00:00:66`) or attacks higher-layer protocols (DHCP,
Address Resolution Protocol (ARP))
from their own MAC still passes — which is why the next two labs layer DHCP snooping and Dynamic
ARP Inspection on top, and why enterprise campuses add Institute of Electrical and Electronics
Engineers (IEEE) 802.1X authentication.

## Before you start

- `switching-mac-flooding`: a switch floods frames for addresses it hasn't learned.

## A full table is a hub

A switch learns where each MAC address lives from the source of every frame (`switching-mac`). The
table has a fixed size. When it is full, the switch can't learn anything new, so frames *to* a new
or forgotten address are flooded out of every port, including yours. The attacker only has to keep
the table full of made-up addresses.

```show
title: MAC flooding
text: Simulated. rogue fills the table with fake sources; then gw's frames to pc1 are flooded to rogue too.
simulate:
  - {from: rogue, to: sw1, label: "from 02:5a:… (fake)", color: "#c92a2a", at: 0, every: 0.4, count: 5}
  - {from: gw, to: sw1, label: "to pc1's MAC", color: "#e8590c", at: 2.4}
  - {from: sw1, to: pc1, label: "flooded", color: "#e8590c", at: 3.1}
  - {from: sw1, to: rogue, label: "flooded (leak)", color: "#c92a2a", at: 3.1}
```

### What if the table fills up?

First, make `sw1` forget `pc1`, as if it had been quiet for five minutes (the ageing time), and
clear what it learned on your port:

```bash on:sw1
bridge fdb del 02:00:00:00:00:11 dev eth2 master
ip link set eth3 down; ip link set eth3 up
```

Now, on `rogue`, send 100 frames from 100 made-up addresses, 20 a second:

```bash on:rogue
python3 -c "
import random
from scapy.all import Ether, sendp, Raw
mac = lambda: '02:%02x:%02x:%02x:%02x:%02x' % tuple(random.randrange(256) for _ in range(5))
sendp([Ether(src=mac(), dst='ff:ff:ff:ff:ff:ff', type=0x88b5)/Raw(b'x'*46) for _ in range(100)], iface='eth1', inter=0.05, verbose=0)
print('sent 100 frames from 100 made-up addresses')"
```

**Predict.** `gw` now pings `pc1`. Will `rogue` see those pings?

Start a capture on `rogue`, then run **gw pings pc1** in **Tests**:

```bash on:rogue
timeout 15 tcpdump -lni eth1 -c 3 icmp
```

```text
IP 192.168.1.1 > 192.168.1.11: ICMP echo request, id 433, seq 1, length 64
IP 192.168.1.1 > 192.168.1.11: ICMP echo request, id 433, seq 2, length 64
IP 192.168.1.1 > 192.168.1.11: ICMP echo request, id 433, seq 3, length 64
```

Run **sw1: MAC table**: 64 entries learned, almost all of them yours, and `pc1` is not among them.
`pc1`'s replies arrive, but there's no room to learn its address, so every frame to it is flooded
and you read the office's traffic. The pings still work, so nobody notices.

## Port security: one address per desk

The fix is to decide in advance which addresses may use a port. Cisco calls it *port security*. On
a Linux bridge, a **locked** port forwards only frames whose source MAC has an entry on that port,
and with learning off, only entries you add by hand count. One static entry for the desk's own
laptop and nothing else gets in.

```show
title: A locked port
text: Simulated, so you can watch it before you build it. You make it real in Task 1.
start:
  ports:
    sw1:eth3: {text: "learning", tone: info}
tables:
  "sw1: MAC table":
    columns: [MAC address, port, type]
    rows:
      - ["02:00:00:00:00:01", eth1, learned]
      - ["02:00:00:00:00:11", eth2, learned]
      - ["02:00:00:00:00:66", eth3, learned]
simulate:
  - caption: The admin pins the laptop's own address to eth3 as a static entry, turns learning off and locks the port.
    ports: {sw1:eth3: {text: "locked · 1 MAC", tone: warn}}
    tables:
      "sw1: MAC table": {set: [["02:00:00:00:00:66", eth3, static]]}
  - caption: rogue sends frames from made-up addresses. None of them has an entry on eth3, so sw1 drops each one before it can learn it. The table doesn't grow.
    send:
      - {from: rogue, to: sw1, label: "from 02:5a:… (fake)", color: "#c92a2a", drop: "locked: unknown MAC"}
      - {from: rogue, to: sw1, label: "from 02:c3:… (fake)", color: "#c92a2a", at: 0.9, drop: "locked: unknown MAC"}
      - {from: rogue, to: sw1, label: "from 02:7e:… (fake)", color: "#c92a2a", at: 1.8, drop: "locked: unknown MAC"}
  - caption: A frame from the laptop's real address, …:66, matches the static entry, so it's forwarded as usual.
    send:
      - {path: [rogue, sw1, gw], label: "from …:66", color: "#e8590c"}
  - caption: pc1 is still in the table, so gw's frames to pc1 go out of eth2 only. Nothing leaks to rogue.
    send:
      - {path: [gw, sw1, pc1], label: "to pc1's MAC", color: "#e8590c"}
```

**Task 1.** Pin `rogue`'s real address to eth3 as a static entry, lock the port, turn off
learning on it, and bounce it to forget the fake addresses:

```bash on:sw1
bridge fdb replace 02:00:00:00:00:66 dev eth3 master static
bridge link set dev eth3 locked on learning off
ip link set eth3 down; ip link set eth3 up
bridge -d link show dev eth3
```

```vendors
ios-xe:
  cmd: |
    interface GigabitEthernet1/0/3
     switchport mode access
     switchport port-security
     switchport port-security maximum 1
     switchport port-security mac-address 0200.0000.0066
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-3/configuration_guide/sec/b_173_sec_9300_cg/port_security.html
```

Run the flood on `rogue` again, then **sw1: MAC table**.

### What happened

The table didn't grow: frames from made-up addresses arrive on a locked port with no matching
entry, so `sw1` drops them before learning anything. `rogue`'s own address is static, so its real
traffic still works (`ping 192.168.1.1` from `rogue` answers). Run **gw pings pc1** with the
capture on `rogue` again: nothing arrives, because `pc1` is learned and its frames go only to eth2.

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-l2-security-port-security
```

## Security lens

- A locked port stops *new* addresses. An attacker who copies the static address (`02:00:00:00:00:66`)
  from the label on the desk's laptop still gets in.
- Notice it: on real switches, a port-security violation counter or a log line; here,
  `ip -d link show br0` shows `fdb_n_learned` close to `fdb_max_learned`.
- Stop it: 802.1X, where the switch asks for credentials before it unlocks the port, is the
  stronger answer; the Linux bridge's `locked` flag exists for exactly that.

## Further consideration

1. Port security with a maximum of one address breaks a desk with an Internet Protocol (IP) phone and a PC behind it.
   How would you set it for that desk?
2. When a port-security violation happens, should the switch drop the extra frames, or shut the port?
   What does each choice cost the help desk?

## Reference

- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `locked`, `learning`,
  `bridge fdb replace … static`
- [Linux kernel: Ethernet bridging](https://docs.kernel.org/networking/bridge.html): the bridge's
  forwarding database (`fdb_max_learned` caps how many addresses it learns)
- [IEEE 802.1Q-2022](https://standards.ieee.org/ieee/802.1Q/10323/): learning and the filtering
  database
