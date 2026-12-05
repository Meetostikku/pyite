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

- **Clients** always transmit from User Datagram Protocol (UDP) port **68** to port **67**.
- **Servers** always transmit from UDP port **67** to port **68**.

Because DHCP has no built-in server authentication, a client broadcasts `DISCOVER` to the entire
LAN and accepts the **first** `OFFER` that arrives. An attacker on an access port (or an employee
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

`pc1` now sends everything that leaves the office to you. Forward it on to `gw` and nobody notices,
while you read or change it on the way. The locked port didn't help: your laptop used its own,
allowed address.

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

Put `pc1` back on its fixed address and stop the fake server:

```bash on:pc1
ip addr flush dev eth1
ip addr add 192.168.1.11/24 dev eth1
ip route replace default via 192.168.1.1
```

```bash on:rogue
kill $(cat /tmp/rogue.pid)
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

- [RFC 2131 §3.1](https://www.rfc-editor.org/rfc/rfc2131#section-3.1): DISCOVER, OFFER, REQUEST,
  ACK, and how a client chooses between offers
- [RFC 7513](https://www.rfc-editor.org/rfc/rfc7513): Source Address Validation Improvement (SAVI)
  for DHCP, the standards version of the binding table
- [tc-flower(8)](https://man7.org/linux/man-pages/man8/tc-flower.8.html): matching on `ip_proto` and
  `src_port`
