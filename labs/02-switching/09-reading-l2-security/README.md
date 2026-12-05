# Layer 2 attacks and switch defences

An out-of-the-box Ethernet switch was built for trust. It believes every source Media Access
Control (MAC) address that arrives on a port, floods every Dynamic Host Configuration Protocol
(DHCP) answer it sees, forwards every Address Resolution Protocol (ARP) claim without checking its
contents, and copies every broadcast to the entire local area network (LAN). On a visitor's desk or
a compromised workstation, that trust turns the switch into an attacker's tool. This lesson
explains the four classic Layer 2 attacks — and the layered defences switches use to stop them.

## Attack 1: MAC flooding — turning a switch into a hub

A switch's forwarding database (FDB) sits in fast hardware memory — typically Content Addressable
Memory (CAM) or Ternary Content Addressable Memory (TCAM) — with a fixed capacity (a few thousand
entries on an access switch, or 64 in our lab).

In a **MAC flooding** attack, an attacker blasts thousands of frames per second, each with a
different random source MAC address. The switch faithfully learns every fake address until the
table is full. Once full, the switch cannot learn legitimate hosts (or evicts/ages them out). Every
frame destined for an unlearned host becomes **unknown unicast** and gets **flooded out of every
port** — including the attacker's. The switch has failed open into a hub, and the attacker quietly
captures traffic between the gateway and other PCs while pings still work normally.

### Defence: Port security

**Port security** restricts which and how many MAC addresses may appear on an access port:

- **Maximum MAC limit:** cap a desk port at 1 MAC (or 2–3 if an Internet Protocol (IP) phone sits
  in front of a PC). Once the cap is reached, the switch refuses to learn more.
- **Static or sticky pinning:** bind the port to specific authorised MAC addresses (or lock the
  port so only static entries are forwarded, as a Linux bridge's `locked` + `learning off` flags
  do).
- **Violation modes:** when an unauthorised source MAC arrives, switches offer three responses:
  - **Protect:** silently drop the offending frames.
  - **Restrict:** drop the frames, increment a violation counter, and send a log/alert.
  - **Shutdown (err-disable):** disable the port completely until an administrator (or recovery
    timer) re-enables it.

Port security stops table exhaustion, but it has a limit: an attacker who copies a legitimate
device's MAC address still passes. Stronger access control uses **Institute of Electrical and
Electronics Engineers (IEEE) 802.1X**, which keeps a port locked until the host proves its identity
with credentials or a certificate.

## Attack 2: Rogue DHCP — hijacking the default gateway

When a laptop boots, it broadcasts a DHCP `DISCOVER` (from User Datagram Protocol (UDP) port 68 to
port 67). Every DHCP server on the LAN may reply with an `OFFER` carrying an IP address, subnet
mask, Domain Name System (DNS) server and **default gateway (router option 3)** (Request for
Comments (RFC) 2131 §3.1). The protocol has no authentication: clients simply accept the **first**
valid offer they receive.

An attacker running a **rogue DHCP server** on an access port (or a user who plugs a home Wi-Fi
router into a wall jack backwards) races the real server. If the rogue answers first, it hands the
victim a valid IP address — and lists **itself** as the default gateway and DNS server. If the
attacker enables IP forwarding to the real gateway, the victim stays online while every off-LAN
packet passes through the attacker's laptop (a **man-in-the-middle** position).

### Defence: DHCP snooping

**DHCP snooping** enforces a trust boundary on every switch port:

- **Trusted ports:** uplinks towards legitimate DHCP servers. Server messages (`OFFER`,
  acknowledgement (`ACK`), negative acknowledgement (`NAK`), sent from UDP source port **67**) are
  permitted here.
- **Untrusted ports:** every access port (the default when snooping is enabled). Any frame carrying
  a DHCP server message (UDP source port 67) entering an untrusted port is **dropped immediately**.
  Client messages (`DISCOVER`, `REQUEST`, `RELEASE`, UDP source port 68) are still allowed.

```mermaid
sequenceDiagram
  participant pc1 as pc1 (untrusted)
  participant sw1 as sw1 (DHCP snooping)
  participant rogue as rogue (untrusted)
  participant gw as gw (trusted)
  pc1->>sw1: DISCOVER (UDP 68→67)
  sw1->>gw: DISCOVER
  sw1->>rogue: DISCOVER
  rogue-xsw1: OFFER (UDP 67→68) — DROPPED
  gw->>sw1: OFFER .110 (UDP 67→68) — ALLOWED
  sw1->>pc1: OFFER .110
  pc1->>sw1: REQUEST .110
  sw1->>gw: REQUEST .110
  gw->>sw1: ACK .110
  Note over sw1: Record binding:<br/>MAC …:11 ↔ IP .110 on eth2
  sw1->>pc1: ACK .110
```

Crucially, DHCP snooping does a second job: as each `ACK` crosses a trusted port, the switch reads
the assigned IP address, client MAC address, Virtual LAN (VLAN), lease time and access port, and
writes them into the **DHCP snooping binding table** (standardised as Source Address Validation
Improvement (SAVI) for DHCP in RFC 7513):

| MAC address | IP address | Lease | VLAN | Port | Source |
|---|---|---|---|---|---|
| `02:00:00:00:00:11` | `192.168.1.110` | 600 s | 1 | `eth2` | DHCP ACK |
| `02:00:00:00:00:66` | `192.168.1.66` | static | 1 | `eth3` | Static entry |

That binding table is the foundation for stopping the next attack.

## Attack 3: ARP spoofing — lying about who the gateway is

Even with port security and DHCP snooping active, an attacker using their *own* authorised MAC
address can still hijack traffic by exploiting ARP (RFC 826).

ARP maps an IPv4 address to a MAC address, and it is **stateless**: hosts do not verify whether
they ever sent a request before trusting a reply. Under RFC 826's merge rule, when a host receives
an unsolicited (**gratuitous**) ARP reply claiming "`192.168.1.1` is at `02:00:00:00:00:66`", it
overwrites its ARP cache entry for `192.168.1.1` with the attacker's MAC.

To intercept traffic silently, the attacker sends forged ARP replies in *both* directions: telling
`pc1` "I am the gateway `.1`" and telling `gw` "I am `pc1` `.11`". Both hosts send their frames to
the attacker, who forwards them on. Neither host notices, and port security doesn't complain
because the attacker's Ethernet source MAC is completely legitimate — only the *payload* of the ARP
frame is a lie.

```figure
type: header
title: ARP packet (RFC 826), forged reply claiming to be 192.168.1.1
fields:
  - {name: Hardware Type, short: HTYPE, bits: 16, value: 1, about: "Link-layer type (1 = Ethernet)"}
  - {name: Protocol Type, short: PTYPE, bits: 16, value: "0x0800", about: "Network-layer protocol (0x0800 = IPv4)"}
  - {name: Hardware Address Length, short: HLEN, bits: 8, value: 6, about: "Length of a MAC address in bytes (6)"}
  - {name: Protocol Address Length, short: PLEN, bits: 8, value: 4, about: "Length of an IPv4 address in bytes (4)"}
  - {name: Operation, short: OPER, bits: 16, value: 2, about: "1 = ARP request, 2 = ARP reply"}
  - {name: Sender Hardware Address, short: SHA, bits: 48, value: "02:00:00:00:00:66", highlight: true, about: "Sender's MAC address (checked by DAI against the binding table)"}
  - {name: Sender Protocol Address, short: SPA, bits: 32, value: "192.168.1.1", highlight: true, about: "IPv4 address the sender claims to own (checked by DAI)"}
  - {name: Target Hardware Address, short: THA, bits: 48, about: "Receiver's MAC address (00:00:00:00:00:00 in requests)"}
  - {name: Target Protocol Address, short: TPA, bits: 32, about: "Receiver's IPv4 address"}
```

### Defence: Dynamic ARP Inspection (DAI)

**Dynamic ARP Inspection (DAI)** intercepts every ARP request and reply arriving on an **untrusted**
port and inspects its inner **Sender Hardware Address (MAC)** and **Sender Protocol Address (SPA)**
fields before forwarding it:

1. Look up the port, VLAN, sender MAC and sender IP in the **DHCP snooping binding table** (plus
   any static **ARP Access Control Lists (ACLs)** configured for servers with fixed IP addresses).
2. **If a binding matches:** forward the ARP frame normally.
3. **If no binding matches:** drop the ARP frame and log the violation.
4. **Trusted ports** (uplinks to other switches and routers) bypass inspection so the real gateway's
   ARP replies pass freely.

```mermaid
flowchart TD
  A["ARP frame arrives on untrusted port"] --> B["Read ARP Sender IP & Sender MAC"]
  B --> C{"Matches DHCP snooping<br/>binding or static ARP ACL?"}
  C -- yes --> D["Forward ARP frame"]
  C -- no --> E["Drop ARP frame &amp; log violation"]
```

### The IPv6 parallel: Router Advertisement spoofing and RA-Guard

IPv6 replaces ARP with Neighbor Discovery (RFC 4861), and hosts typically learn their default
gateway from **Router Advertisements (RAs)** — Internet Control Message Protocol version 6
(ICMPv6) type **134** — rather than DHCP. An attacker on an access port can send forged RAs
advertising themselves as the default router with high preference, hijacking all IPv6 traffic on
the LAN.

**RA-Guard** (RFC 6105) is the IPv6 counterpart to DHCP snooping: the switch drops ICMPv6 type 134
messages arriving on untrusted access ports and permits them only on trusted router-facing ports.
(Because IPv6 allows extension header chains before the ICMPv6 header, robust RA-Guard
implementations must parse past extension headers so attackers cannot evade the filter.)

## Attack 4: Broadcast storms — shouting down the LAN

Even without a spanning tree loop, a single compromised host or broken network card can flood
thousands of broadcast (`ff:ff:ff:ff:ff:ff`), multicast or unknown-unicast frames per second.
Because the switch floods every broadcast to every port in the VLAN, one noisy port burns
bandwidth and central processing unit (CPU) interrupts on every host in the subnet.

### Defence: Storm control

**Storm control** places a per-port **rate limiter (policer)** on ingress broadcast (and optionally
multicast and unknown-unicast) traffic, measured either in **packets per second (pps)** or as a
percentage of link bandwidth.

Under the hood, storm control works as a **token bucket**: tokens fill at the configured rate up to
a small **burst** size. Each incoming broadcast spends one token. Normal ARP and DHCP bursts pass
untouched; sustained floods empty the bucket, and every excess broadcast is **dropped** (or the
port is shut down) until the rate subsides.

## Why these defences belong together

Each Layer 2 guard closes one specific lie. Turning on only one leaves the others wide open:

| Layer 2 threat | What the attacker forges | Switch defence | Trust model |
|---|---|---|---|
| **MAC flooding** | Thousands of fake Ethernet source MACs | **Port security** (MAC limit / locked port) | Limit or pin MACs per access port |
| **Rogue DHCP** | DHCP `OFFER`/`ACK` (UDP src port 67) | **DHCP snooping** | Allow server replies only on trusted uplinks; build binding table |
| **ARP spoofing** | ARP Sender IP ↔ Sender MAC | **Dynamic ARP Inspection (DAI)** | Validate untrusted ARP against snooping binding table + static entries |
| **Rogue IPv6 RA** | ICMPv6 type 134 Router Advertisement | **RA-Guard** (RFC 6105) | Allow RAs only on trusted router ports |
| **Broadcast flood** | High-rate `ff:ff:ff:ff:ff:ff` frames | **Storm control** | Police broadcast rate per access port |

## Check your understanding

1. Why does locking a port to `rogue`'s real MAC address (port security) fail to stop a rogue DHCP
   server or ARP spoofing from that same laptop?

   <details class="deeper"><summary>Answer</summary>

   Port security only checks the Ethernet **source MAC address** of incoming frames. Both a rogue
   DHCP offer and a forged ARP reply can be sent using `rogue`'s own legitimate MAC address — the
   lie is inside the DHCP or ARP payload, not in the Ethernet header.

   </details>

2. What two things does DHCP snooping do on a real switch, and why does Dynamic ARP Inspection
   depend on the second one?

   <details class="deeper"><summary>Answer</summary>

   First, it drops DHCP server messages (UDP source port 67) arriving on untrusted ports. Second, it
   inspects valid `ACK` messages from trusted ports to build the **DHCP snooping binding table**
   (MAC ↔ IP ↔ port ↔ VLAN). DAI needs that binding table to know which IP-to-MAC mapping is legal
   on each untrusted port.

   </details>

3. A printer on an office LAN has a statically configured IP address and never uses DHCP. What
   happens to the printer if you enable Dynamic ARP Inspection without extra configuration, and how
   do you fix it?

   <details class="deeper"><summary>Answer</summary>

   Because the printer never obtained a DHCP lease, it has no entry in the DHCP snooping binding
   table. DAI will drop all of the printer's ARP messages, cutting it off from the network. The fix
   is to add a **static ARP ACL / static binding** mapping the printer's IP and MAC on its port.

   </details>

4. An attacker sends 100 broadcast frames over 5 seconds into a port whose storm-control policer
   allows 5 packets per second with a burst of 5 packets. Roughly how many broadcasts get through?

   <details class="deeper"><summary>Answer</summary>

   About **30 frames**: the initial burst of 5 packets plus 5 packets per second for 5 seconds
   (5 + 25 = 30). The remaining ~70 frames are dropped by the policer.

   </details>

## Where you'll see this

- `switching-l2-security-port-security`: overflowing a 64-entry MAC table from a visitor's desk to
  sniff another PC's pings, then locking the port to one static MAC.
- `switching-l2-security-dhcp-snooping`: running a rogue `dnsmasq` server to become `pc1`'s
  gateway, then blocking UDP source port 67 on untrusted ports and stepping through binding-table
  creation.
- `switching-l2-security-arp-inspection`: poisoning `pc1`'s ARP cache with Scapy, enforcing DAI
  with `tc` flower rules, and capping broadcast floods with a token-bucket policer.
