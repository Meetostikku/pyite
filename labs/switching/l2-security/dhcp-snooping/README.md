# Rogue DHCP and DHCP snooping

## Introduction

**The problem.** A PC gets its address and its **gateway** from the Dynamic Host Configuration
Protocol (DHCP), specified in Request for Comments (RFC) 2131, by asking the whole local area
network (LAN) and taking an answer.

**Why it's a race.** DHCP has no built-in way to prove who the server is. A client broadcasts its
`DISCOVER` to the whole LAN and can't tell a real `OFFER` from a fake one. RFC 2131 §3.1 says it may
wait for several offers and choose. But a client may just as well take the **first** that arrives,
as this lab's `udhcpc` does.

So whoever answers fastest wins. That could be an attacker on an access
port, or any unauthorized or misconfigured DHCP server on the LAN. The winner hands out **router option
3**, which can point to the attacker's own Internet Protocol (IP) address. The attacker becomes the
victim's default gateway and receives all its off-LAN traffic.

**Where it came from.** `switching-reading-l2-security` tells the story of these attacks and
defenses. The risk is written into DHCP's own specification: the security section of
RFC 2131, from March 1997, warns that unauthorized DHCP servers may be easily
set up and can send clients incorrect routing information
([RFC 2131 §7](https://www.rfc-editor.org/rfc/rfc2131.html#section-7)). DHCP snooping is the
switch's defense, and RFC 7513, from May 2015, is the standards version of its binding table, Source
Address Validation Improvement (SAVI) for DHCP.

**Where this lab fits.** This is the second of three Layer 2 security labs, after
`switching-l2-security-port-security`. You make the switch accept DHCP answers only from the port
where the real server is. `switching-l2-security-arp-inspection` then uses the same idea of trusted
and untrusted ports against forged Address Resolution Protocol (ARP) messages.

## Before you start

- `basics-dhcp`: the four messages `DISCOVER`, `OFFER`, `REQUEST`, `ACK`, by which a host gets its address and
  gateway from a server.
- `switching-l2-security-port-security`: the visitor's port accepts frames from one source address only.

## Scenario

The visitor's port is locked to one address now, but the laptop on it still talks. A PC gets its
address and its **gateway** from Dynamic Host Configuration Protocol (DHCP). What if the visitor's
laptop answers first? In this lab a one-click defense test starts a fake DHCP server on `rogue`, and
you see it become `pc1`'s gateway. Then you make `sw1` accept DHCP answers only from the port where
the real server is.

| Node | Role | Address | sw1 port |
|---|---|---|---|
| `gw` | router and the real DHCP server (pool `.100`–`.150`, answers after 2 s) | `192.168.1.1` | eth1, trusted |
| `pc1` | office PC | `192.168.1.11` (you'll make it ask DHCP) | eth2 |
| `rogue` | the visitor's desk, where the defense tests run | `192.168.1.66` | eth3 |

## Concepts for this lab

In `switching-l2-security-port-security` you locked `eth3` to `rogue`'s own Media Access Control
(MAC) address, so it can no longer flood the switch's forwarding database. This lab shows how
`rogue` can still hijack `pc1`'s traffic with its *own*, allowed MAC: by racing the real DHCP
server. Then **DHCP snooping** stops it. For the full set of Layer 2 attacks and defenses, see
`switching-reading-l2-security`.

**Four messages.** A host joining a local area network
(LAN) gets its address in four messages: `DISCOVER`, `OFFER`, `REQUEST` and acknowledgment
(`ACK`) (Request for Comments (RFC) 2131 §3.1). Together they are called Discover, Offer, Request, Acknowledge (DORA). Each side uses a
fixed User Datagram Protocol (UDP) port (RFC 2131 §4.1):

- **Clients** send from UDP port **68** to port **67**.
- **Servers** on the same LAN send from UDP port **67** to port **68**. (Replies to a relay agent, which
  forwards DHCP between subnets, go to port 67 instead.)

**DHCP snooping: trusted and untrusted ports.** A switch running **DHCP snooping** puts each port in
one of two classes:

- **Trusted ports** are uplinks towards authorized DHCP servers, here `eth1` → `gw`. DHCP server
  messages (UDP source port **67**) are allowed.
- **Untrusted ports** are all user access ports, here `eth2` and `eth3`. Any DHCP server message
  (UDP source port **67**) arriving there is **dropped at ingress**. Client messages (`DISCOVER`,
  `REQUEST`, from UDP source port 68) pass normally.

**The binding table.** A hardware switch does more than drop rogue offers. On Cisco switches, for
example, DHCP snooping builds a binding database from the `ACK` messages it sees, with the MAC
address, leased IP address, lease time, Virtual LAN (VLAN) and port of each entry.

This is the **DHCP snooping binding table**: it says which IP address legally belongs
to each access port. RFC 7513 is the
standards version of the idea, Source Address Validation Improvement (SAVI) for DHCP.

Dynamic Address Resolution Protocol (ARP) Inspection uses exactly this data in
the next lab.

**Here, on Linux.** Linux bridges have no DHCP snooping. So you enforce the drop rule with a `tc`
(`flower`) ingress filter that matches `ip_proto udp src_port 67`.

## The first offer wins

A client that wants an address broadcasts a `DISCOVER` to everyone on the LAN. Every DHCP server that hears it may `OFFER`,
and this lab's client (udhcpc) takes the first offer it gets. Nothing in
the protocol proves which server is the right one. The offer carries the client's address and, more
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

Here `gw` answers after 2 seconds, as if it were slow, so the visitor's laptop wins the race
every time.

### What if a visitor runs a DHCP server?

Run **Test your defense: a DHCP server on the visitor's desk** in **Tests**. It starts a small DHCP
server on `rogue` that hands out `.200`–`.210` with `rogue` itself as the router.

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

Read those three lines:

- `server 192.168.1.66`: `pc1` selected `rogue`'s offer, `192.168.1.210` from `.200`–`.210`.
- `lease time 600`: 600 seconds, or 10 minutes.
- `default via 192.168.1.66`: `rogue` installed itself as `pc1`'s default gateway.

Everything that made `pc1` obey sits in the options area at the end of `rogue`'s `OFFER`. DHCP
options follow a 4-byte "magic cookie" and are each a code byte, a length byte and a value (RFC 2131
§4.1, RFC 2132). The ones that matter here, with the values this lab's `rogue` sent (a server may put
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
one.

Its next message, the `REQUEST`, is broadcast and carries option 54 set to `192.168.1.66`. That
is the `broadcasting select ... server 192.168.1.66` line above. It is also how `gw` learns it
lost. A server not named in the `REQUEST` takes it as notice that the client declined its offer
(RFC 2131 §3.1, step 4).

`pc1` now sends everything that leaves the office to the visitor's laptop. If the laptop forwards it on to `gw`, nobody
notices, while it reads or changes the traffic on the way. The locked port didn't help: the laptop used its own,
allowed address.

Step through the race the laptop just won, and what pc1's traffic does afterwards.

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
  - caption: rogue's OFFER, 192.168.1.210 with router 192.168.1.66, arrives first. Nothing stops a server message on eth3, and nothing in a plain DHCP offer shows whether its server is real.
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
  - text: "rogue's offer arrived first, and pc1's DHCP client takes the first valid offer it hears"
    correct: true
    why: "Nothing in the offer proves which server is the real one, and this client doesn't wait to compare. Speed alone wins the race."
  - text: "rogue's offer had a better lease time"
    why: "This client doesn't compare offers; it takes the first. rogue's 10-minute lease played no part."
  - text: "pc1 always prefers servers on the same switch"
    why: "Both servers were reachable through sw1. The client can't tell where a server is, only that its offer came first."
```

```quiz
question: "Port security had locked rogue's port to rogue's own MAC. Why didn't that stop the rogue server?"
choices:
  - text: "rogue's DHCP messages came from its own allowed MAC; port security checks the sender's address, not what the frame says"
    correct: true
    why: "The lie is in the DHCP contents (router .66), not in the Ethernet source. Each layer 2 defense stops one kind of lie."
  - text: "Port security doesn't apply to broadcasts"
    why: "Port security checks the source of every frame, broadcast or not. rogue's source was simply legitimate."
  - text: "The lock was removed when rogue started dnsmasq"
    why: "The lock is switch configuration; nothing rogue runs can change it. It just doesn't look at DHCP."
```

## DHCP snooping: only the server port may answer

Clients send DHCP from UDP port 68, servers from port 67. A switch that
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

Real DHCP snooping does one more thing. It reads every `ACK` from the trusted port and writes down
*which address was given to which MAC address on which port*. That **binding table** is what
Dynamic ARP Inspection uses in the next lab.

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
matches `ip_proto udp src_port 67` is dropped there, and its counter goes up. (In the kernel's receive path the ingress hook runs before the bridge's receive handler; net/core/dev.c.)

**What it misses.** The rule is a fair copy of snooping's first job, but only of that job:

- It matches IPv4 only. DHCPv6 servers send from UDP port 547 to clients on port 546; a rogue
  DHCPv6 server or a rogue Router Advertisement passes untouched. (RFC 7610, DHCPv6-Shield, is the
  IPv6 version of this rule.)
- It matches untagged IP. On a trunk port, a server message inside an 802.1Q tag would need a rule
  that looks past the tag.
- It keeps no state. It doesn't build a binding table, so it can't feed ARP inspection, and it
  can't notice that a client's `chaddr` (the MAC inside the DHCP message) differs from the frame's
  source MAC.

**What a snooping switch also does.** On Cisco switches, for example, it rate-limits traffic from
untrusted sources, can insert option 82 data, and drops a client's `RELEASE` or `DECLINE` that arrives on
a different interface than the one in the binding table.

**Ports in DHCP.** Clients use UDP port 68 and servers port 67 on a LAN. A **relay agent**, which
forwards DHCP between subnets, sends to the server's port 67, and the server replies to the relay's
port 67 (RFC 1542 §5.4). That's why a snooping switch trusts the uplink towards the relay or
server, and doesn't just filter on port numbers alone.

**Which offer does a client take?** RFC 2131 §3.1 lets a client wait and compare several offers;
`udhcpc`, the client here, takes the first one that arrives. That's the race `rogue` won.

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

## Summary

- A host gets its address and gateway in four messages, and nothing in them proves which server is the real one.
- A client may wait and compare offers, but this lab's client takes the first that arrives, so the fastest server wins.
- A rogue server names itself in the router option and becomes the victim's default gateway. In the defense test the PC took the visitor's desk as its gateway.
- Port security does not stop this, because the rogue server uses its own, allowed MAC address.
- DHCP snooping makes the port toward the real server trusted and all user ports untrusted, and drops server messages that arrive on an untrusted port.
- You built the dropping part with a filter on UDP source port 67. Client messages come from port 68, so they still pass.
- Real DHCP snooping also reads each acknowledgment and records a binding table, which ARP inspection uses in the next lab.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| DORA | Discover, Offer, Request, Acknowledge: the four messages of a DHCP lease | Concepts for this lab |
| Rogue DHCP server | an unauthorized server that answers clients, by attack or by accident | The first offer wins |
| Router option (option 3) | the part of an offer that sets the client's default gateway | Concepts for this lab |
| Server identifier (option 54) | the address that says which server made the offer; the sender can put anything in it | The first offer wins |
| DHCP snooping | accepting DHCP server messages only from trusted ports | Concepts for this lab |
| Trusted port | an uplink toward an authorized DHCP server | Concepts for this lab |
| Untrusted port | a user access port, where server messages are dropped | Concepts for this lab |
| Binding table | the record of which IP address was given to which MAC address on which port | Concepts for this lab |
| Relay agent | a device that forwards DHCP between subnets | DHCP snooping: only the server port may answer |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check switching-l2-security-dhcp-snooping
```

## Security lens

- A rogue DHCP server may be an accident rather than an attack, and does the same
  damage: every PC that renews and takes its offer gets the wrong gateway.
- Notice it: `ip route show default` on a PC shows a gateway you don't own; on the server side,
  fewer renewals than expected.
- Stop it: DHCP snooping on every access switch, with only the uplinks towards the servers trusted.

## Further consideration

1. DHCP snooping trusts the uplink. What happens if the real server is two switches away and the
   middle switch doesn't run snooping?
2. IPv6 hosts learn their router from Router Advertisements (RFC 4861), not DHCP. Which Layer 2 guard
   matches DHCP snooping there, and why does it need to look deeper into the packet?

## Reference

- [RFC 2131 §7](https://www.rfc-editor.org/rfc/rfc2131.html#section-7): the March 1997 DHCP specification's security considerations; unauthorized servers may be easily set up and send incorrect routing information (Introduction)
- [RFC 7513](https://www.rfc-editor.org/rfc/rfc7513.html): published May 2015 (Introduction)
- [RFC 2131 §3.1, §4.1](https://www.rfc-editor.org/rfc/rfc2131.html#section-3.1): DISCOVER, OFFER, REQUEST, ACK; magic cookie and UDP ports 67 and 68 (§4.1); the client may wait for multiple offers and choose between them (also Going deeper: which offer); server identifier in the REQUEST; declined offers
- [RFC 2132 §3.5, §9.2, §9.6, §9.7](https://www.rfc-editor.org/rfc/rfc2132.html#section-3.5): router, lease time, message type and server identifier options
- [RFC 7513](https://www.rfc-editor.org/rfc/rfc7513.html): Source Address Validation Improvement (SAVI)
  for DHCP, the standards version of the binding table (binding entry, binding anchor)
- [RFC 4861](https://www.rfc-editor.org/rfc/rfc4861.html): IPv6 hosts and Router Advertisements (Further consideration)
- [Linux kernel net/core/dev.c](https://github.com/torvalds/linux/blob/master/net/core/dev.c): __netif_receive_skb_core runs the tc ingress hook before the receive handler a bridge port registers (Going deeper: where the filter runs)
- [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html): matching on `ip_proto` and
  `src_port`
- [RFC 8415 §7.2](https://www.rfc-editor.org/rfc/rfc8415.html#section-7.2): DHCPv6 UDP ports 546 and 547 (Going deeper: the tc filter)
- [RFC 7610](https://www.rfc-editor.org/rfc/rfc7610.html): DHCPv6-Shield, the IPv6 counterpart of DHCP snooping (Going deeper: the tc filter)
- [Cisco: Configuring DHCP Snooping (IOS 12.2SX)](https://cisco.com/en/US/docs/general/Test/dwerblo/broken_guide/snoodhcp.html): binding database fields, rate limits of untrusted sources, option 82, source MAC versus client hardware address (`chaddr`) check, RELEASE/DECLINE from the wrong interface dropped (Going deeper: real DHCP snooping)
- [RFC 1542 §5.4](https://www.rfc-editor.org/rfc/rfc1542.html#section-5.4): replies to a relay agent go to port 67 (Going deeper: ports in DHCP)
- [BusyBox `udhcpc` source, `dhcpc.c` (GitHub mirror)](https://github.com/mirror/busybox/blob/master/networking/udhcp/dhcpc.c): requests the first DHCPOFFER received in INIT_SELECTING (Going deeper: which offer)
