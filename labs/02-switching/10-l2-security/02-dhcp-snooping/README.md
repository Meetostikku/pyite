# Rogue DHCP and DHCP snooping

## Scenario

The visitor's port is locked to one address now, but the laptop on it still talks. A PC gets its
address and its **gateway** from Dynamic Host Configuration Protocol (DHCP). What if the visitor's
laptop answers first? In this lab you run a fake DHCP server on `rogue`, make yourself `pc1`'s
gateway, and then make `sw1` accept DHCP answers only from the port where the real server is.

| Node | Role | Address | sw1 port |
|---|---|---|---|
| `gw` | router and the real DHCP server (pool `.100`–`.150`, answers after 2 s) | `192.168.1.1` | eth1, trusted |
| `pc1` | office PC | `192.168.1.11` (you'll make it ask DHCP) | eth2 |
| `rogue` | you, the attacker | `192.168.1.66` | eth3 |

## Concepts for this lab

In `switching-l2-security-port-security`, you locked `eth3` to `rogue`'s own Media Access Control
(MAC) address so it can no longer flood the switch's forwarding database (see
`switching-reading-l2-security` for the full set of Layer 2 attacks and defences). This lab shows
how `rogue` can still hijack `pc1`'s traffic using its *own* legitimate MAC — by racing the real
Dynamic Host Configuration Protocol (DHCP) server — and how **DHCP snooping** stops it.

**The Discover, Offer, Request, Acknowledge (DORA) race (Request for Comments (RFC) 2131 §3.1).** A host joining a local area network (LAN) runs four messages —
`DISCOVER`, `OFFER`, `REQUEST`, acknowledgement (`ACK`):

- **Clients** transmit from User Datagram Protocol (UDP) port **68** to port **67**.
- **Servers** on the same LAN transmit from UDP port **67** to port **68** (replies to a relay
  agent go to port 67 instead).

Because DHCP has no built-in server authentication, a client broadcasts `DISCOVER` to the entire
LAN and has no way to tell a real `OFFER` from a fake one. RFC 2131 §3.1 lets it wait for several
offers and choose, but a client may just as well take the **first** that arrives, as this lab's
`udhcpc` does. An attacker on an access port (or an employee
who accidentally plugs a home router in backwards) can answer faster than the corporate DHCP server
and hand out **router option 3** pointing to the attacker's own Internet Protocol (IP) address —
becoming the victim's default gateway and intercepting all off-LAN traffic.

**DHCP snooping: trusted vs untrusted ports.** A switch enforcing **DHCP snooping** divides its
ports into two classes:

- **Trusted ports** (uplinks leading to authorised DHCP servers, here `eth1` → `gw`): DHCP server
  messages (UDP source port **67**) are permitted.
- **Untrusted ports** (all user access ports, here `eth2` and `eth3`): any incoming DHCP server
  message (UDP source port **67**) is **dropped at ingress**. Client messages (`DISCOVER`,
  `REQUEST` from UDP source port 68) pass normally.

**The DHCP snooping binding table (RFC 7513).** Beyond dropping rogue offers, a hardware switch
inspects every valid `ACK` arriving on a trusted port and records `(MAC, IP, lease, VLAN, port)` in
its **DHCP snooping binding table**. That table tells the switch which IP address legally belongs
to each access port — the exact data Dynamic Address Resolution Protocol (ARP) Inspection uses in
the next lab. Because Linux bridges lack native DHCP snooping, you enforce the drop rule here with
a `tc` (`flower`) ingress filter matching `ip_proto udp src_port 67`.

## Before you start

- `basics-dhcp`: `DISCOVER`, `OFFER`, `REQUEST`, `ACK`.
- `switching-l2-security-port-security`: the locked visitor port.

## The first offer wins

A client that wants an address broadcasts a `DISCOVER` to everyone on the local area network (LAN).
Every DHCP server that hears it may `OFFER`, and the client takes the first offer it gets. Nothing in
the protocol says which server is the right one. The offer carries the client's address and, more
importantly, its **router** option: where all its off-LAN traffic will go.

```mermaid
sequenceDiagram
  participant pc1
  participant sw1
  participant rogue
  participant gw
  pc1->>sw1: DISCOVER (broadcast)
  sw1->>rogue: DISCOVER
  sw1->>gw: DISCOVER
  rogue-->>pc1: OFFER, router .66
  gw-->>pc1: OFFER, router .1 (2 s later)
  pc1->>sw1: REQUEST rogue's offer
```

Here `gw` answers after 2 seconds, like a busy server elsewhere in the building, so you win the race
every time. On a real network you'd win it often enough.

### What if a visitor runs a DHCP server?

On `rogue`, start a small DHCP server that hands out `.200`–`.210` with itself as the router:

```bash on:rogue
cat > /tmp/rogue.conf <<'CONF'
port=0
interface=eth1
dhcp-authoritative
no-ping
dhcp-range=192.168.1.200,192.168.1.210,255.255.255.0,10m
dhcp-option=option:router,192.168.1.66
dhcp-leasefile=/tmp/rogue.leases
CONF
dnsmasq --conf-file=/tmp/rogue.conf --pid-file=/tmp/rogue.pid
```

**Predict.** `pc1` asks for an address. Which server does it take, and where will its traffic for
other networks go?

```bash on:pc1
udhcpc -i eth1 -n -q -t 3 -T 3
ip route show default
```

```text
udhcpc: broadcasting select for 192.168.1.210, server 192.168.1.66
udhcpc: lease of 192.168.1.210 obtained from 192.168.1.66, lease time 600
default via 192.168.1.66 dev eth1 metric 3522
```

Read those three lines: `server 192.168.1.66` shows `pc1` selected `rogue`'s offer (`192.168.1.210`
from `.200`–`.210`, lease time `600` seconds = 10 minutes), and `default via 192.168.1.66` confirms
`rogue` installed itself as `pc1`'s default gateway.

Everything that made `pc1` obey sits in the options area at the end of `rogue`'s `OFFER`. DHCP
options follow a 4-byte "magic cookie" and are each a code byte, a length byte and a value (RFC 2131
§3, RFC 2132). The ones that matter here, with the values this lab's `rogue` sent (a server may put
them in any order):

```figure
type: header
title: Options in rogue's OFFER that pc1 acted on
note: "Layout from RFC 2131 §3 (magic cookie) and RFC 2132 §3.5, §9.2, §9.6, §9.7. Order varies by server, and other options are left out."
fields:
  - {name: Magic Cookie, bits: 32, value: "0x63825363", about: "99.130.83.99: options follow"}
  - {name: "Option 53, Message Type", short: "53 Type", bits: 24, value: "2 (OFFER)", about: "code 53, length 1, value"}
  - {name: "Option 54, Server Identifier", short: "54 Server ID", bits: 48, value: 192.168.1.66, highlight: true, about: "which server made this offer"}
  - {name: "Option 51, Lease Time", short: "51 Lease", bits: 48, value: "600 s"}
  - {name: "Option 3, Router", short: "3 Router", bits: 48, value: 192.168.1.66, highlight: true, about: "the default gateway pc1 installs"}
  - {name: Option 255, short: End, bits: 8, value: 255}
```

Nothing in those bytes proves who sent them: option 54 is whatever address the sender typed into
it. RFC 2131 §3.1 lets a client wait for several offers and choose; `udhcpc` here took the first
one. Its next message, the `REQUEST`, is broadcast and carries option 54 set to `192.168.1.66`. That
is the `broadcasting select ... server 192.168.1.66` line above, and it is also how `gw` learns it
lost: a server not named in the `REQUEST` takes it as notice that the client declined its offer
(RFC 2131 §3.1, step 4).

`pc1` now sends everything that leaves the office to you. Forward it on to `gw` and nobody notices,
while you read or change it on the way. The locked port didn't help: your laptop used its own,
allowed address.

Step through the race you just won, and what pc1's traffic does afterwards.

```show
title: rogue wins the DHCP race
text: Simulated. gw answers after 2 seconds; rogue's dnsmasq answers at once.
tables:
  "pc1: lease and default route":
    columns: [item, value]
    rows: [[address, none], [default via, none]]
simulate:
  - caption: pc1 broadcasts a DISCOVER, UDP source port 68. With no snooping, sw1 floods it out of eth1 and eth3, so both servers hear it.
    send:
      - {from: pc1, to: sw1, label: DISCOVER, color: "#1c7ed6"}
      - {from: sw1, to: gw, label: DISCOVER, color: "#1c7ed6", at: 0.7}
      - {from: sw1, to: rogue, label: DISCOVER, color: "#1c7ed6", at: 0.7}
  - caption: rogue's OFFER, 192.168.1.210 with router 192.168.1.66, arrives first. Nothing stops a server message on eth3, and DHCP has no way to tell a real server from a fake one.
    send: [{path: [rogue, sw1, pc1], label: "OFFER .210, router .66", color: "#c92a2a"}]
  - caption: pc1 takes the first offer and asks for it with a REQUEST; rogue confirms. gw's OFFER arrives two seconds later and is ignored.
    send:
      - {path: [pc1, sw1, rogue], label: "REQUEST .210", color: "#1c7ed6"}
      - {path: [rogue, sw1, pc1], label: "ACK .210", color: "#c92a2a", at: 1.4}
      - {path: [gw, sw1, pc1], label: "OFFER (too late)", color: "#2b8a3e", at: 2.2}
    tables: {"pc1: lease and default route": {set: [[address, 192.168.1.210], [default via, "192.168.1.66 (rogue)"]]}}
  - caption: pc1 now sends everything bound for other networks to rogue's MAC. If rogue forwards it on to gw, pc1 keeps working and never notices that every packet passed through the visitor's desk.
    send: [{path: [pc1, sw1, rogue, sw1, gw], label: "off-LAN traffic", color: "#c92a2a"}]
```

```quiz
question: "pc1 took rogue's offer even though gw is the real server. What decided it?"
choices:
  - text: "rogue's offer arrived first, and a DHCP client takes the first valid offer it hears"
    correct: true
    why: "DHCP has no authentication, so the client has no way to prefer the real server. Speed alone wins the race."
  - text: "rogue's offer had a better lease time"
    why: "The client doesn't compare offers; it takes the first. rogue's 10-minute lease played no part."
  - text: "pc1 always prefers servers on the same switch"
    why: "Both servers were reachable through sw1. The client can't tell where a server is, only that its offer came first."
```

```quiz
question: "Port security had locked rogue's port to rogue's own MAC. Why didn't that stop the rogue server?"
choices:
  - text: "rogue's DHCP messages came from its own allowed MAC; port security checks the sender's address, not what the frame says"
    correct: true
    why: "The lie is in the DHCP contents (router .66), not in the Ethernet source. Each layer 2 defence stops one kind of lie."
  - text: "Port security doesn't apply to broadcasts"
    why: "Port security checks the source of every frame, broadcast or not. rogue's source was simply legitimate."
  - text: "The lock was removed when rogue started dnsmasq"
    why: "The lock is switch configuration; nothing rogue runs can change it. It just doesn't look at DHCP."
```

## DHCP snooping: only the server port may answer

Clients send DHCP from User Datagram Protocol (UDP) port 68, servers from port 67. A switch that
knows where the real server is can drop server messages (source port 67) arriving on every other
port. Real switches call that **DHCP snooping**, with *trusted* ports (towards servers) and
*untrusted* ones (everything else). The Linux bridge has no DHCP snooping, so you build the same
rule with a `tc` filter on the untrusted ports.

**Task 1.** On `sw1`, drop DHCP server messages arriving on eth2 and eth3; eth1, towards `gw`, stays
trusted:

```bash on:sw1
for i in eth2 eth3; do
  tc qdisc add dev $i clsact
  tc filter add dev $i ingress pref 10 protocol ip flower ip_proto udp src_port 67 action drop
done
tc filter show dev eth3 ingress
```

```vendors
ios-xe:
  cmd: |
    ip dhcp snooping
    ip dhcp snooping vlan 1
    interface GigabitEthernet1/0/1
     ip dhcp snooping trust
  doc: https://www.cisco.com/c/en/us/support/docs/ip/dynamic-host-configuration-protocol-dhcp-dhcpv6/217055-operate-and-troubleshoot-dhcp-snooping.html
```

Ask again on `pc1` (`udhcpc -i eth1 -n -q -t 3 -T 3`), then run **sw1: what the port filters
dropped**.

### What happened

`pc1` waited two seconds and took `gw`'s offer: a lease from `.100`–`.150` and `default via
192.168.1.1`. The filter on eth3 shows `dropped` going up for each offer `rogue` sent. The fake
server is still running; it just can't be heard.

Real DHCP snooping does one more thing: it reads every `ACK` from the trusted port and writes down
*which address was given to which Media Access Control (MAC) address on which
port*. That **binding table** is what
Dynamic Address Resolution Protocol (ARP) Inspection uses in the next lab.

```show
title: DHCP snooping on sw1
text: Simulated. Linux bridges don't snoop DHCP; your tc filter does the dropping part. Step through it.
start:
  ports:
    sw1:eth1: {text: trusted, tone: ok}
    sw1:eth2: {text: untrusted, tone: warn}
    sw1:eth3: {text: untrusted, tone: warn}
tables:
  "sw1: DHCP snooping bindings":
    columns: [MAC address, IP address, port, from]
    rows: []
simulate:
  - caption: pc1 broadcasts a DISCOVER. Client messages are allowed on every port, so sw1 floods it to gw and rogue.
    send:
      - {from: pc1, to: sw1, label: DISCOVER, color: "#1c7ed6"}
      - {from: sw1, to: gw, label: DISCOVER, color: "#1c7ed6", at: 0.7}
      - {from: sw1, to: rogue, label: DISCOVER, color: "#1c7ed6", at: 0.7}
  - caption: Both servers answer. rogue's OFFER is a server message on an untrusted port, so sw1 drops it. gw's OFFER comes in on the trusted port and goes through.
    send:
      - {from: rogue, to: sw1, label: "OFFER, router .66", color: "#c92a2a", drop: "untrusted port"}
      - {path: [gw, sw1, pc1], label: "OFFER .110", color: "#2b8a3e", at: 0.3}
  - caption: rogue's OFFER never arrived, so pc1 broadcasts a REQUEST for the only one it heard, from gw.
    send:
      - {from: pc1, to: sw1, label: "REQUEST .110", color: "#1c7ed6"}
      - {from: sw1, to: gw, label: "REQUEST .110", color: "#1c7ed6", at: 0.7}
      - {from: sw1, to: rogue, label: "REQUEST .110", color: "#1c7ed6", at: 0.7}
  - caption: gw confirms with an ACK. sw1 reads the ACK as it forwards it and writes down a binding, the address given to this MAC address on this port.
    send:
      - {path: [gw, sw1, pc1], label: "ACK .110", color: "#2b8a3e"}
    tables:
      "sw1: DHCP snooping bindings": {set: [["02:00:00:00:00:11", 192.168.1.110, eth2, DHCP ACK]]}
  - caption: A desk with a fixed address never asks DHCP, so the admin types its binding in by hand. The visitor's laptop gets .66 on eth3.
    tables:
      "sw1: DHCP snooping bindings": {set: [["02:00:00:00:00:66", 192.168.1.66, eth3, static]]}
  - caption: rogue tries again with a forged ACK. It's a server message on an untrusted port too, so it's dropped and the table doesn't change. ARP inspection reads this table next.
    send:
      - {from: rogue, to: sw1, label: "ACK, router .66", color: "#c92a2a", drop: "untrusted port"}
```

<details class="deeper"><summary>Going deeper: what this tc filter catches, and what real DHCP snooping adds</summary>

**Where the filter runs.** `clsact` adds an ingress hook on the port itself, so the `flower` rule
sees each frame as it arrives on eth3, *before* the bridge learns or forwards it. A frame that
matches `ip_proto udp src_port 67` is dropped there, and its counter goes up.

**What it misses.** The rule is a fair copy of snooping's first job, but only of that job:

- It matches IPv4 only. DHCPv6 servers send from UDP port 547 to clients on port 546; a rogue
  DHCPv6 server or a rogue Router Advertisement passes untouched. (RFC 7610, DHCPv6-Shield, is the
  IPv6 version of this rule.)
- It matches untagged IP. On a trunk port, a server message inside an 802.1Q tag would need a rule
  that looks past the tag.
- It keeps no state. It doesn't build a binding table, so it can't feed ARP inspection, and it
  can't notice that a client's `chaddr` (the MAC inside the DHCP message) differs from the frame's
  source MAC.

**What a snooping switch also does.** On Cisco switches, for example, it can rate-limit DHCP per
port (against starvation), inserts or checks option 82 (which port a request came from), and drops
a client's `RELEASE` or `DECLINE` if it arrives on a port other than the one in the binding, so an
attacker can't release someone else's lease.

**Ports in DHCP.** Clients use UDP port 68 and servers port 67 on a LAN. A **relay agent**, which
forwards DHCP between subnets, sends to the server's port 67, and the server replies to the relay's
port 67 (RFC 1542 §5.4). That's why a snooping
switch trusts the uplink towards the relay or server and doesn't just filter on port numbers alone.

**Which offer does a client take?** RFC 2131 §3.1 lets a client wait and compare several offers;
`udhcpc`, the client here, takes the first one that arrives. That's the
race `rogue` won.

</details>

Put `pc1` back on its fixed address and stop the fake server:

```bash on:pc1
ip addr flush dev eth1
ip addr add 192.168.1.11/24 dev eth1
ip route replace default via 192.168.1.1
```

```bash on:rogue
kill $(cat /tmp/rogue.pid)
```

```quiz
question: "Your tc filter drops UDP source port 67 arriving on eth2 and eth3. Why does that stop rogue's offers but not pc1's requests?"
choices:
  - text: "Servers send from port 67 and clients from port 68, so only server messages match the filter"
    correct: true
    why: "DISCOVER and REQUEST come from source port 68 and pass. OFFER and ACK come from port 67, so on an untrusted port they're dropped."
  - text: "The filter checks the router option inside the offer"
    why: "The filter doesn't read the DHCP contents at all. It only looks at the UDP source port and the ingress port."
  - text: "pc1's port is trusted"
    why: "eth2, pc1's port, is untrusted too. It only blocks server messages, and pc1 sends client messages."
```

```quiz
question: "Why is eth1, the port toward gw, left without the filter?"
choices:
  - text: "gw is the real server, so its OFFERs and ACKs must be allowed in; that's what makes eth1 the trusted port"
    correct: true
    why: "DHCP snooping is a trust boundary. Server messages are only accepted where a real server is, and dropped everywhere else."
  - text: "Filters can only be added to two ports"
    why: "You could filter every port; you'd then block the real server too. The choice is about trust, not a limit."
  - text: "gw doesn't use port 67"
    why: "gw is a DHCP server like any other and sends from port 67. That's exactly why its port must not have the filter."
```

```quiz
question: "Real DHCP snooping records a binding for each ACK. What is that table for?"
choices:
  - text: "It's the list of which IP address belongs to which MAC on which port, which ARP inspection checks ARP replies against"
    correct: true
    why: "Snooping sees every real ACK, so it knows who was given which address. ARP inspection uses that to spot a host claiming an address that isn't its own."
  - text: "It replaces the MAC table"
    why: "The switch still forwards by its MAC table. The binding table is extra knowledge for the security features."
  - text: "It tells the DHCP server which addresses are free"
    why: "The server keeps its own leases. The switch's table is for checking hosts' claims, not for handing out addresses."
```

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-l2-security-dhcp-snooping
```

## Security lens

- A rogue DHCP server is often an accident (a home router plugged in backwards), and does the same
  damage as an attack: every PC that renews gets the wrong gateway.
- Notice it: `ip route show default` on a PC shows a gateway you don't own; on the server side,
  fewer renewals than expected.
- Stop it: DHCP snooping on every access switch, with only the uplinks towards the servers trusted.

## Further consideration

1. DHCP snooping trusts the uplink. What happens if the real server is two switches away and the
   middle switch doesn't run snooping?
2. IPv6 hosts usually learn their router from Router Advertisements, not DHCP. Which Layer 2 guard
   matches DHCP snooping there, and why does it need to look deeper into the packet?

## Reference

- [RFC 2131 §3, §3.1](https://www.rfc-editor.org/rfc/rfc2131#section-3.1): magic cookie, client choice among offers, server identifier in the REQUEST, declined offers
- [RFC 2132 §3.5, §9.2, §9.6, §9.7](https://www.rfc-editor.org/rfc/rfc2132): router, lease time, message type and server identifier options
- [RFC 2131 §3.1](https://www.rfc-editor.org/rfc/rfc2131#section-3.1): DISCOVER, OFFER, REQUEST,
  ACK, and how a client chooses between offers
- [RFC 7513](https://www.rfc-editor.org/rfc/rfc7513): Source Address Validation Improvement (SAVI)
  for DHCP, the standards version of the binding table
- [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html): matching on `ip_proto` and
  `src_port`
- [RFC 8415 §7.2](https://www.rfc-editor.org/rfc/rfc8415#section-7.2): DHCPv6 UDP ports 546 and 547 (Going deeper: the tc filter)
- [RFC 7610](https://www.rfc-editor.org/rfc/rfc7610): DHCPv6-Shield (Going deeper: the tc filter)
- [Cisco: Configuring DHCP Snooping (IOS 12.2SX)](https://cisco.com/en/US/docs/general/Test/dwerblo/broken_guide/snoodhcp.html): rate limits, `chaddr` check, RELEASE/DECLINE from the wrong port dropped (Going deeper: real DHCP snooping)
- [RFC 1542 §5.4](https://www.rfc-editor.org/rfc/rfc1542#section-5.4): replies to a relay agent go to port 67 (Going deeper: ports in DHCP)
- [RFC 2131 §3.1](https://www.rfc-editor.org/rfc/rfc2131#section-3.1): the client may wait for multiple offers (Going deeper: which offer)
- [BusyBox `udhcpc` source, `dhcpc.c` (GitHub mirror)](https://github.com/mirror/busybox/blob/master/networking/udhcp/dhcpc.c): requests the first DHCPOFFER received in INIT_SELECTING (Going deeper: which offer)
