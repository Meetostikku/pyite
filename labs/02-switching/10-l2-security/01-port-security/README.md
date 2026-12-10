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
- **Violation modes on hardware switches:** on Cisco Catalyst switches, when a frame from one
  address too many arrives, the port can **protect** (drop it, with no notice), **restrict** (drop it,
  count the violation, log a syslog message and send a Simple Network Management Protocol (SNMP)
  trap) or **shutdown** (put the port into the error-disabled state at once). Shutdown is Cisco's
  default, with a default maximum of one address per port. Other vendors name these differently.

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
  - caption: "rogue sends frames with made-up source MACs, a new one in every frame. sw1 learns each of them on its ingress port, eth3."
    send:
      - {from: rogue, to: sw1, label: "src 02:5a:… (fake)", color: "#c92a2a", pdu: {proto: Ethernet, Source MAC: "02:5a:… (new fake each frame)", Destination MAC: any}, tag: [Source MAC]}
      - {from: rogue, to: sw1, label: "src 02:5b:… (fake)", color: "#c92a2a", at: 0.4}
      - {from: rogue, to: sw1, label: "src 02:5c:… (fake)", color: "#c92a2a", at: 0.8}
    ports: {sw1:eth3: {text: "learning fakes", tone: warn}}
  - caption: "The table has a fixed size, and the fakes fill it. pc1's entry ages out, and there's no room left to learn it again."
    send:
      - {from: rogue, to: sw1, label: "more fakes", color: "#c92a2a"}
      - {from: rogue, to: sw1, label: "more fakes", color: "#c92a2a", at: 0.4}
    ports: {sw1:eth3: {text: "table full", tone: bad}, sw1:eth2: {text: "pc1 forgotten", tone: bad}}
  - caption: "gw sends a frame to pc1's MAC, 02:00:00:00:00:11. sw1 has no entry for it, so it floods the frame like a hub: pc1 gets it, and so does rogue, which can now read pc1's traffic."
    send:
      - from: gw
        to: sw1
        label: "to pc1's MAC"
        color: "#e8590c"
        pdu: {proto: Ethernet, Source MAC: 02:00:00:00:00:01, Destination MAC: 02:00:00:00:00:11}
        tag: [Destination MAC]
      - {from: sw1, to: pc1, label: "flooded", color: "#e8590c", at: 0.7}
      - {from: sw1, to: rogue, label: "flooded (leak)", color: "#c92a2a", at: 0.7}
```

### What if the table fills up?

First, make `sw1` forget `pc1`, as if it had been quiet for five minutes (the ageing time), and
clear what it learned on your port:

```bash on:sw1
bridge fdb del 02:00:00:00:00:11 dev eth2 master
ip link set eth3 down; ip link set eth3 up
```

If `bridge fdb del` answers `RTNETLINK answers: No such file or directory`, `sw1` hadn't learned
`pc1` yet, which is just as good.

Now, on `rogue`, send 100 frames from 100 made-up addresses, 20 a second:

```bash on:rogue
python3 -c "
import random
from scapy.all import Ether, sendp, Raw
mac = lambda: '02:%02x:%02x:%02x:%02x:%02x' % tuple(random.randrange(256) for _ in range(5))
sendp([Ether(src=mac(), dst='ff:ff:ff:ff:ff:ff', type=0x88b5)/Raw(b'x'*46) for _ in range(100)], iface='eth1', inter=0.05, verbose=0)
print('sent 100 frames from 100 made-up addresses')"
```

Each of those frames looks like this. Only the source address changes from frame to frame:

```figure
type: header
title: One of rogue's flood frames, with a made-up source address
note: "Ethernet header layout from IEEE 802.3; first-octet bits and the local experimental EtherType from RFC 9542 §2.1.1 and §3."
fields:
  - {name: Destination MAC, bytes: 6, value: "ff:ff:ff:ff:ff:ff", about: "broadcast: every port gets a copy, but that isn't the point"}
  - {name: Source MAC, bytes: 6, value: "02:xx:xx:xx:xx:xx", highlight: true, about: "five random bytes after a fixed 02: a new address sw1 must learn"}
  - {name: EtherType, bits: 16, value: "0x88b5", about: "reserved for local experiments: no host will try to interpret the payload"}
  - {name: Payload, bytes: 46, value: "46 × 'x'", about: "filler; the frame exists only for its source address"}
```

The script fixes the first byte at `02`, binary `0000 0010`. In a MAC address's first byte the
lowest bit is the **M** (multicast or group) bit and the next is the **X** (universal/local) bit
(Request for Comments, RFC, 9542 §2.1.1): M = 0 makes every fake an ordinary unicast address, and X = 1 marks it as
locally assigned, so it can't belong to any manufacturer's block. That leaves 40 random bits, so
two fakes practically never repeat, and each one costs `sw1` a new table entry. At 20 frames a
second, the 64-entry table is full after a little over three seconds.

**Predict.** `gw` now pings `pc1`. Will `rogue` see those pings?

Start a capture on `rogue`, then run **gw pings pc1** in **Tests**:

```bash on:rogue
timeout 15 tcpdump -lni eth1 -c 3 icmp
```

```text
IP 192.168.1.1 > 192.168.1.11: ICMP echo request, id 239, seq 1, length 64
IP 192.168.1.11 > 192.168.1.1: ICMP echo reply, id 239, seq 1, length 64
IP 192.168.1.1 > 192.168.1.11: ICMP echo request, id 239, seq 2, length 64
```

Run **sw1: MAC table**: 64 entries learned, all or almost all of them yours, and `pc1` is not among
them. `pc1`'s replies arrive, but there's no room to learn its address, so every frame to it is
flooded and you read the office's traffic. If `sw1` hadn't learned `gw` before the flood either (as
in this run, where all 64 entries were fakes), `gw`'s address can't be learned now, so you see the
echo replies too. The pings still work, so nobody notices.

Step through what you just did, with sw1's table filling up beside the topology.

```show
title: 100 fake sources fill sw1's table
text: Simulated. sw1's table holds 64 entries; pc1 has been forgotten and rogue's port was bounced.
tables:
  "sw1: MAC table (max 64)":
    columns: [MAC address, port]
    rows:
      - ["02:00:00:00:00:01 (gw)", eth1]
simulate:
  - caption: rogue sends frames from made-up source MACs, 20 a second. sw1 believes each one and learns it on eth3.
    send:
      - {from: rogue, to: sw1, label: "src 02:5a:… (fake)", color: "#c92a2a"}
      - {from: rogue, to: sw1, label: "src 02:c3:… (fake)", color: "#c92a2a", at: 0.5}
    tables: {"sw1: MAC table (max 64)": {set: [["63 fake MACs", eth3]]}}
  - caption: With gw's entry and 63 fakes, the table is full. Every further fake is simply not learned, and so is anything new, including pc1. (If sw1 hadn't learned gw before the flood, all 64 entries are fakes and gw can't be learned either.)
    ports: {sw1:eth3: {text: "63 MACs", tone: bad}}
  - caption: gw pings pc1. pc1's MAC isn't in the table, so the echo request is unknown unicast and sw1 floods it out of eth2 and eth3. Your capture on rogue shows every one.
    send:
      - {from: gw, to: sw1, label: "dst pc1's MAC", color: "#e8590c"}
      - {from: sw1, to: pc1, label: flooded, color: "#e8590c", at: 0.7}
      - {from: sw1, to: rogue, label: "flooded (leak)", color: "#c92a2a", at: 0.7}
  - caption: pc1 replies, but there's no room to learn its source address, so the next request is flooded again. The pings work, which is exactly why nobody notices.
    send: [{path: [pc1, sw1, gw], label: "echo reply", color: "#c2255c"}]
```

```quiz
question: "After the flood, gw pings pc1 and the pings succeed. Why does rogue still see every echo request?"
choices:
  - text: "pc1's MAC can't be learned while the table is full, so every frame for pc1 is flooded, including out of rogue's port"
    correct: true
    why: "Flooding still delivers the frame to pc1, so nothing breaks. It also delivers a copy to every other port, which is the leak."
  - text: "rogue's fake MACs include pc1's address"
    why: "The fakes are random. rogue doesn't need pc1's address; it only needs the table full so pc1 can't be learned."
  - text: "sw1 sends copies to the port with the most MAC addresses"
    why: "There's no such rule. The copies go to every port because the destination is unknown."
```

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
capture on `rogue` again: at most the first echo request arrives. `pc1` was forgotten, so that
first request is still unknown unicast and flooded, but there is room in the table again, so
`pc1`'s reply teaches `sw1` its address. Run it once more and nothing arrives: frames to `pc1` go
only to eth2.

<details class="deeper"><summary>Going deeper: how the Linux bridge enforces this, and where 802.1X fits</summary>

**`fdb_max_learned`.** The bridge counts only *learned* entries (`fdb_n_learned`); static and local
entries don't use up the limit. When the count reaches the maximum, the bridge simply stops adding
new entries. It doesn't evict old ones, which is why `pc1`, once forgotten, couldn't come back. A
limit of 0 means "no limit", the default. (The option arrived in Linux 6.7.)

**`locked` and `learning`.** On a locked port, a frame is forwarded only if its source MAC already
has an entry pointing at that port; anything else is dropped before learning or forwarding. With
`learning off`, the only such entries are the ones you add, so the port admits exactly the static
addresses you pinned. If you also turn on the port's `mab` flag (MAC Authentication Bypass, which
needs learning on), the bridge instead adds unknown sources as `locked` entries that forward
nothing: a user-space program can read them and decide.

**That user-space program is 802.1X.** In IEEE 802.1X the port starts closed. The host (the
**supplicant**) sends its credentials in EAP over LAN (EAPOL) frames (EAP is the Extensible
Authentication Protocol), EtherType `0x888E`, which are the only frames a closed port accepts. The switch (the
**authenticator**) relays them to an authentication server, usually over Remote Authentication
Dial-In User Service (RADIUS), and opens the port for that MAC only if the server says yes. The
server can also send back the Virtual LAN (VLAN) the port should be in. Devices that can't do 802.1X (printers,
old phones) are often admitted by **MAC Authentication Bypass (MAB)**: the switch sends the MAC
itself to the server as the identity, which is exactly what a locked port with `mab` on supports.

**On hardware switches.** Port security is configured as a maximum number of MAC addresses per
port (for example 2: a phone and a PC). Platforms add their own options on top, such as keeping the
first addresses learned as permanent ones; check your platform's configuration guide.

</details>

A locked port also stops a quieter trick: copying another desk's MAC address instead of inventing
new ones.

```show
title: rogue tries to borrow pc1's MAC on a locked port
text: Simulated. eth3 is locked with learning off and one static entry, rogue's own …:66.
start:
  ports:
    sw1:eth3: {text: "locked · 1 MAC", tone: ok}
tables:
  "sw1: MAC table":
    columns: [MAC address, port, type]
    rows:
      - ["02:00:00:00:00:11 (pc1)", eth2, learned]
      - ["02:00:00:00:00:66 (rogue)", eth3, static]
simulate:
  - caption: rogue sends a frame with source MAC 02:00:00:00:00:11, pc1's address. On an unlocked port sw1 would move pc1's entry to eth3 and start sending pc1's traffic to rogue.
    send: [{from: rogue, to: sw1, label: "src …:11 (copied)", color: "#c92a2a", drop: "locked: no entry on eth3"}]
  - caption: eth3 is locked, and the only entry allowed on it is …:66. A frame from …:11 has no entry on eth3, so it's dropped, and pc1's entry stays on eth2.
  - caption: "The limit: anyone who unplugs this desk's laptop and plugs in a device set to …:66 gets in. A lock pins an address to a port; it can't prove who is sending. That proof is what 802.1X adds."
```

```quiz
question: "On a Linux bridge, what does a locked port with learning off actually check on each frame?"
choices:
  - text: "That the frame's source MAC already has an entry on that port; frames from any other source are dropped"
    correct: true
    why: "With learning off, entries only come from you, so the static entry for …:66 is the whole allow list."
  - text: "That the frame's destination MAC is in the table"
    why: "Destination lookups happen as usual. The lock is about where a frame comes from."
  - text: "That the sender has logged in"
    why: "That's 802.1X, a separate feature. A lock trusts any frame whose source address is listed on the port."
```

```quiz
question: "Why did Task 1 bounce eth3 after locking it?"
choices:
  - text: "To flush the fake MACs already learned on eth3, so the table had room again"
    correct: true
    why: "Locking stops new fakes, but entries learned earlier would stay until they aged out. Taking the port down clears what was learned on it."
  - text: "Because the lock only takes effect after a link change"
    why: "The lock applies immediately to new frames. The bounce is about the entries already in the table."
  - text: "To make pc1 relearn its address"
    why: "pc1 is on eth2, which wasn't touched. Only eth3's entries were cleared."
```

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
- [Linux kernel `net/bridge/br_fdb.c`, `fdb_create()`](https://github.com/torvalds/linux/blob/master/net/bridge/br_fdb.c): only learned entries count against `fdb_max_learned`; at the limit nothing new is added (Going deeper: Linux bridge enforcement)
- [Linux kernel v6.7 `net/bridge/br_private.h`](https://github.com/torvalds/linux/blob/v6.7/net/bridge/br_private.h): `fdb_max_learned` first appears in 6.7 (Going deeper: Linux bridge enforcement)
- [Linux kernel `net/bridge/br_input.c`](https://github.com/torvalds/linux/blob/master/net/bridge/br_input.c): locked ports, and `locked` entries created only with MAB on (Going deeper: Linux bridge enforcement)
- [bridge(8), `locked`](https://man7.org/linux/man-pages/man8/bridge.8.html): a locked port passes only hosts with an FDB entry, for 802.1X-style setups (Going deeper: Linux bridge enforcement)
- [Linux `include/uapi/linux/if_ether.h`](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_ether.h): EtherType `0x888E` for 802.1X (EAPOL) (Going deeper: 802.1X)
- [Cisco Catalyst 9300 IOS XE 17.3 Security Configuration Guide: Port Security](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-3/configuration_guide/sec/b_173_sec_9300_cg/port_security.html), "Security Violations" and the defaults table: protect, restrict and shutdown, shutdown the default, one address by default (Concepts)
- [RFC 9542 §2.1.1 and §3](https://www.rfc-editor.org/rfc/rfc9542#section-2.1.1): the M and X bits of a MAC address's first octet; EtherTypes 0x88B5 and 0x88B6 for local experiments (the flood frame)
- [RFC 3580 §3.31](https://www.rfc-editor.org/rfc/rfc3580): RADIUS VLAN assignment for 802.1X (Going deeper: 802.1X)
