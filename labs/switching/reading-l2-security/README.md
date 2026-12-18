# Layer 2 attacks and switch defences

An out-of-the-box Ethernet switch was built for trust. It:

- believes every source Media Access Control (MAC) address that arrives on a port;
- floods every Dynamic Host Configuration Protocol (DHCP) answer it sees;
- forwards every Address Resolution Protocol (ARP) claim without checking its contents;
- copies every broadcast to the entire local area network (LAN).

On a visitor's desk or a compromised workstation, that trust turns the switch into an attacker's
tool. This lesson explains the four classic Layer 2 attacks, and the layered defences switches use
to stop them.

## Attack 1: MAC flooding — turning a switch into a hub

A switch's forwarding database (FDB) sits in fast hardware memory, typically Content Addressable
Memory (CAM) or Ternary Content Addressable Memory (TCAM). Its capacity is fixed and set by the
switch model; the data sheet gives the figure. In our example it is 64 entries.

In a **MAC flooding** attack, an attacker blasts thousands of frames per second, each with a
different random source MAC address. The switch faithfully learns every fake address until the
table is full. Once full, the switch cannot learn legitimate hosts (or evicts/ages them out). Every
frame destined for an unlearned host becomes **unknown unicast** and gets **flooded out of every
port**, including the attacker's. The switch has failed open into a hub. The attacker quietly
captures traffic between the gateway and other PCs, while pings still work normally.

### Defence: Port security

**Port security** restricts which and how many MAC addresses may appear on an access port:

- **Maximum MAC limit:** cap a desk port at 1 MAC (or 2–3 if an Internet Protocol (IP) phone sits
  in front of a PC). Once the cap is reached, the switch refuses to learn more.
- **Static or sticky pinning:** bind the port to specific authorised MAC addresses. Or lock the
  port so only static entries are forwarded, as a Linux bridge's `locked` + `learning off` flags
  do.
- **Violation modes:** when an unauthorised source MAC arrives, switches offer three responses:
  - **Protect:** silently drop the offending frames.
  - **Restrict:** drop the frames, increment a violation counter, and send a log/alert.
  - **Shutdown (err-disable):** disable the port completely until an administrator (or recovery
    timer) re-enables it.

Port security stops table exhaustion, but it has a limit: an attacker who copies a legitimate
device's MAC address still passes. Stronger access control uses **Institute of Electrical and
Electronics Engineers (IEEE) 802.1X**, which keeps a port locked until the host proves its identity
with credentials or a certificate.

One stage serves every attack in this lesson: sw1 with two PCs, the gateway and an attacker, mal.
First, a MAC flood, without and then with port security.

```show
title: MAC flooding fills the table, port security stops it
text: sw1's table holds 64 entries in this example. mal sits on an ordinary access port.
simplifies: The flood is drawn as one frame per step; a real one sends thousands per second, each with a new made-up source MAC.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host, label: ".11"}
    pc2: {at: [40, 230], kind: host, label: ".12"}
    sw1: {at: [260, 135], kind: switch}
    gw: {at: [480, 40], label: "gateway .1"}
    mal: {at: [480, 230], kind: host, label: attacker}
  links: [pc1-sw1, pc2-sw1, sw1-gw, sw1-mal]
tables:
  "sw1: MAC table (64 entries max)":
    columns: [MAC, port]
    rows:
      - [pc1, "facing pc1"]
      - [gw, "facing gw"]
simulate:
  - caption: mal sends frame after frame, each with a different made-up source MAC. sw1 believes every one and learns it.
    send: [{from: mal, to: sw1, label: "src random MACs", color: "#c92a2a"}]
    tables: {"sw1: MAC table (64 entries max)": {set: [["fake 1 … fake 62", "facing mal"]]}}
  - caption: The table is full. When gw's entry ages out, sw1 has no room to learn it again, so gw is unknown from now on.
    tables: {"sw1: MAC table (64 entries max)": {del: [gw]}}
  - caption: pc1 sends a frame to the gateway. Its destination is unknown unicast, so sw1 floods it out of every port, including mal's. sw1 has failed open into a hub, and mal reads the traffic while pc1's pings still work.
    send:
      - {from: pc1, to: sw1, label: "dst gw", color: "#e8590c"}
      - {from: sw1, to: gw, label: "flooded", color: "#e8590c", at: 0.7}
      - {from: sw1, to: mal, label: "flooded copy", color: "#c92a2a", at: 0.7}
      - {from: sw1, to: pc2, label: "flooded copy", color: "#e8590c", at: 0.7, drop: "not my MAC"}
  - caption: "With port security, mal's port may hold one MAC. The flood starts again: the first source is learned, every later one is a violation and is dropped (protect mode), so the table never fills."
    ports: {sw1:mal: {text: "max 1 MAC", tone: ok}}
    tables: {"sw1: MAC table (64 entries max)": {set: [[mal, "facing mal"]], del: ["fake 1 … fake 62"]}}
    send: [{from: mal, to: sw1, label: "src fake MAC", color: "#c92a2a", drop: "MAC limit"}]
```

```quiz
question: "During a MAC flood, why does pc1's traffic for the gateway reach mal's port?"
choices:
  - text: "The full table can't hold the gateway's MAC, so its frames are unknown unicast and get flooded out of every port"
    correct: true
    why: "The attack doesn't redirect anything directly. It fills the table so the switch stops knowing where real hosts are and floods their traffic like a hub."
  - text: "mal's fake MACs include the gateway's MAC"
    why: "That would be MAC spoofing of one address. A flood uses random addresses; it works by exhaustion, not impersonation."
  - text: "The switch sends unknown frames to the busiest port"
    why: "A switch floods unknown destinations out of every port in the VLAN except the ingress one. mal gets a copy like everyone else."
```

```quiz
question: "Port security limits mal's port to one MAC. Why doesn't that stop mal from copying pc2's MAC address?"
choices:
  - text: "A copied MAC is still just one MAC on mal's port; port security counts and pins addresses but can't tell who really owns one"
    correct: true
    why: "Port security stops table exhaustion. To prove a device's identity, a port needs 802.1X, which asks for credentials or a certificate."
  - text: "Port security only works on trunk ports"
    why: "Port security is meant for access ports like mal's. Its limit is what it checks, not where."
  - text: "Port security turns itself off after the first violation"
    why: "Violation modes protect, restrict or shut down; none of them turns the feature off."
```

## Attack 2: Rogue DHCP — hijacking the default gateway

When a laptop boots, it broadcasts a DHCP `DISCOVER` (from User Datagram Protocol (UDP) port 68 to
port 67). Every DHCP server on the LAN may reply with an `OFFER` (Request for Comments (RFC) 2131
§3.1). The offer carries an IP address, subnet mask, Domain Name System (DNS) server and **default
gateway (router option 3)**. The protocol has no authentication: clients simply accept the
**first** valid offer they receive.

An attacker running a **rogue DHCP server** on an access port races the real server. So does a user
who plugs a home Wi-Fi router into a wall jack backwards. If the rogue answers first, it hands the
victim a valid IP address, and lists **itself** as the default gateway and DNS server. The attacker
can then enable IP forwarding to the real gateway. The victim stays online, while every off-LAN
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

Crucially, DHCP snooping does a second job. As each `ACK` crosses a trusted port, the switch reads
the assigned IP address, client MAC address, Virtual LAN (VLAN), lease time and access port. It
writes them into the **DHCP snooping binding table**. RFC 7513 standardises this as Source Address
Validation Improvement (SAVI) for DHCP.

| MAC address | IP address | Lease | VLAN | Port | Source |
|---|---|---|---|---|---|
| `02:00:00:00:00:11` | `192.168.1.110` | 600 s | 1 | `eth2` | DHCP ACK |
| `02:00:00:00:00:66` | `192.168.1.66` | static | 1 | `eth3` | Static entry |

<details class="deeper"><summary>Going deeper: what a DHCP message carries, and option 82</summary>

A DHCP message (RFC 2131 §2) is a fixed 236-byte header followed by **options**. The header holds
the client's hardware address (`chaddr`), the address being offered (`yiaddr`) and the relay agent's
address (`giaddr`). Everything else is an option (RFC 2132), and a few matter for security:

| Option | Name | Why a defender cares |
|---|---|---|
| 53 | DHCP message type | 1 Discover, 2 Offer, 3 Request, 5 ACK, 6 NAK, 7 Release: what snooping classifies by |
| 54 | Server identifier | which server made the offer; a second, unknown value means a rogue |
| 51 | Lease time | how long the binding table keeps the entry |
| 3 | Router | the default gateway: the prize in a rogue-DHCP attack |
| 6 | DNS servers | the second prize: every name lookup |
| 82 | Relay agent information | added by the switch, see below |

**Option 82.** Many snooping switches insert option 82 into clients' requests, recording which
switch and port the request came from (the Circuit ID and Remote ID). The server can use it to hand
out addresses per port. It is also a classic outage. The switch inserts option 82 but, not being a
relay, leaves `giaddr` as zero, and some servers drop such requests as malformed. Cisco's
Internetwork Operating System (IOS) DHCP server, for one, drops them. Everything looks right except
that no client gets an address. Vendors have a knob to stop inserting the option, or to make the
next hop trust it.

**DHCP starvation.** Instead of answering, an attacker can *ask*. It sends thousands of Discovers,
each with a different made-up `chaddr`, until the real server's pool is empty. Then it runs a rogue
server for the clients the real one can't serve. Port security (one MAC per port) and a per-port
rate limit on DHCP messages stop it. Cisco's snooping can also check that `chaddr` matches the
frame's source MAC.

</details>

That binding table is the foundation for stopping the next attack.

Here is the same race on the stage: mal answers too, and DHCP snooping decides by port.

```show
title: The rogue Offer is dropped, the real one builds a binding
text: gw is the real DHCP server on a trusted port. mal runs a rogue server on an untrusted access port.
simplifies: The full Discover, Offer, Request and Acknowledgment exchange, slowed down. Lease times are left out.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host, label: "new laptop"}
    pc2: {at: [40, 230], kind: host, label: ".12"}
    sw1: {at: [260, 135], kind: switch}
    gw: {at: [480, 40], label: "gateway + DHCP"}
    mal: {at: [480, 230], kind: host, label: rogue server}
  links: [pc1-sw1, pc2-sw1, sw1-gw, sw1-mal]
start:
  ports:
    sw1:gw: {text: trusted, tone: ok}
    sw1:mal: untrusted
    sw1:pc1: untrusted
tables:
  "sw1: snooping bindings":
    columns: [MAC, IP address, port]
    rows: []
simulate:
  - caption: pc1 broadcasts a DISCOVER, UDP source port 68, destination port 67. Client messages are allowed on any port, so sw1 floods it and both gw and mal hear it.
    send:
      - {from: pc1, to: sw1, label: "DISCOVER 68→67", color: "#1c7ed6"}
      - {from: sw1, to: gw, label: DISCOVER, color: "#1c7ed6", at: 0.7}
      - {from: sw1, to: mal, label: DISCOVER, color: "#1c7ed6", at: 0.7}
  - caption: mal answers first with an OFFER naming itself as gateway and DNS server. It's a server message, source port 67, arriving on an untrusted port, so sw1 drops it. gw's OFFER arrives on the trusted port and passes.
    send:
      - {from: mal, to: sw1, label: "OFFER gw = mal", color: "#c92a2a", drop: "untrusted port"}
      - {from: gw, to: sw1, label: "OFFER .110", color: "#2b8a3e", at: 0.4}
      - {from: sw1, to: pc1, label: "OFFER .110", color: "#2b8a3e", at: 1.1}
  - caption: pc1 sends a REQUEST for 192.168.1.110, and gw confirms with an ACK on the trusted port.
    send:
      - {path: [pc1, sw1, gw], label: "REQUEST .110", color: "#1c7ed6"}
      - {path: [gw, sw1, pc1], label: "ACK .110", color: "#2b8a3e", at: 1.4}
  - caption: As the ACK crosses sw1, snooping reads it and writes a binding, pc1's MAC with 192.168.1.110 on pc1's port. The next attack is stopped with this table.
    tables: {"sw1: snooping bindings": {set: [["02:…:11", 192.168.1.110, "facing pc1"]]}}
```

```quiz
question: "DHCP has no authentication. How does DHCP snooping tell mal's OFFER from gw's?"
choices:
  - text: "By the port it arrives on: server messages are only allowed on trusted ports, and mal's port is untrusted"
    correct: true
    why: "Snooping doesn't judge the contents. Any DHCP server message (UDP source port 67) entering an untrusted port is dropped, whatever it says."
  - text: "By checking which OFFER arrives first"
    why: "Clients take the first OFFER, which is exactly why a fast rogue is dangerous. Snooping ignores timing and filters by port."
  - text: "By comparing the OFFER's gateway address with a list of real gateways"
    why: "Snooping keeps no list of good gateways. The trust boundary is the port."
```

```quiz
question: "Besides dropping rogue OFFERs, what does DHCP snooping build that later defences rely on?"
choices:
  - text: "A binding table of which MAC got which IP address on which port, read from real ACKs"
    correct: true
    why: "Every ACK crossing a trusted port is recorded. ARP inspection then checks ARP claims against this table."
  - text: "A list of every host's default gateway"
    why: "The gateway is in the OFFER and ACK, but the table records each client's own MAC, IP address and port."
  - text: "A copy of the switch's MAC table"
    why: "The MAC table has no IP addresses. The binding table adds the IP that DHCP gave each MAC."
```

## Attack 3: ARP spoofing — lying about who the gateway is

Even with port security and DHCP snooping active, an attacker using their *own* authorised MAC
address can still hijack traffic by exploiting ARP (RFC 826).

ARP maps an IPv4 address to a MAC address, and it is **stateless**: hosts do not verify whether
they ever sent a request before trusting a reply. RFC 826 has a merge rule. Under it, a host may
receive an unsolicited (**gratuitous**) ARP reply claiming "`192.168.1.1` is at
`02:00:00:00:00:66`". The host then overwrites its ARP cache entry for `192.168.1.1` with the
attacker's MAC.

To intercept traffic silently, the attacker sends forged ARP replies in *both* directions. It tells
`pc1` "I am the gateway `.1`" and tells `gw` "I am `pc1` `.11`". Both hosts send their frames to
the attacker, who forwards them on. Neither host notices. Port security doesn't complain either,
because the attacker's Ethernet source MAC is completely legitimate. Only the *payload* of the ARP
frame is a lie.

```figure
type: header
title: ARP packet, forged reply claiming to be 192.168.1.1
note: "Layout from RFC 826."
fields:
  - {name: Hardware Type, short: HTYPE, bits: 16, value: 1, about: "Link-layer type (1 = Ethernet)"}
  - {name: Protocol Type, short: PTYPE, bits: 16, value: "0x0800", about: "Network-layer protocol (0x0800 = IPv4)"}
  - {name: Hardware Address Length, short: HLEN, bits: 8, value: 6, about: "Length of a MAC address in bytes (6)"}
  - {name: Protocol Address Length, short: PLEN, bits: 8, value: 4, about: "Length of an IPv4 address in bytes (4)"}
  - {name: Operation, short: OPER, bits: 16, value: 2, about: "1 = ARP request, 2 = ARP reply"}
  - {name: Sender Hardware Address, short: SHA, bits: 48, value: "02:00:00:00:00:66", highlight: true, about: "Sender's MAC address (checked by ARP inspection against the binding table)"}
  - {name: Sender Protocol Address, short: SPA, bits: 32, value: "192.168.1.1", highlight: true, about: "IPv4 address the sender claims to own (checked by ARP inspection)"}
  - {name: Target Hardware Address, short: THA, bits: 48, about: "Receiver's MAC address (00:00:00:00:00:00 in requests)"}
  - {name: Target Protocol Address, short: TPA, bits: 32, about: "Receiver's IPv4 address"}
```

### Defence: Dynamic ARP Inspection (DAI)

**Dynamic ARP Inspection (DAI)** intercepts every ARP request and reply arriving on an **untrusted**
port. Before forwarding it, the switch inspects two inner fields: the **Sender Hardware Address
(SHA)**, the sender's MAC, and the **Sender Protocol Address (SPA)**, the sender's IP:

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

<details class="deeper"><summary>Going deeper: extra DAI checks, rate limits and IP Source Guard</summary>

**Optional validations.** Beyond the binding check, most switches can also verify three things:

- the ARP **Sender MAC** equals the Ethernet source MAC;
- the **Target MAC** of a reply equals the Ethernet destination;
- addresses such as `0.0.0.0`, broadcast or multicast never appear as a sender IP.

Each catches a different crafted frame that a binding check alone might pass.

**Rate limiting.** Inspecting ARP costs the switch's processor time, so DAI itself is a target: a flood of ARP
frames could overload it. Cisco switches therefore limit untrusted ports to 15 ARP packets per
second by default and shut the port (err-disable) above that.

**Hosts with fixed addresses.** Servers, printers and gateways don't use DHCP, so they have no
binding. They need a static binding or an ARP access list, or DAI drops all their ARP and cuts them
off. Rolling DAI out without first listing every static device is an easy way to cause an
outage.

**IP Source Guard.** DAI only checks ARP. IP Source Guard applies the same binding table to every
IP packet: a frame from an untrusted port whose source IP (and optionally MAC) isn't bound to that
port is dropped. Together they stop a host from claiming an address it wasn't given, at both the
ARP and the IP layer.

</details>

Here is that forged reply, first with nothing to stop it and then against Dynamic ARP Inspection.

```show
title: A forged ARP reply, without and with ARP inspection
text: mal's real MAC is …:66, allowed on its port. pc1 holds the binding 192.168.1.110 from the last card.
simplifies: Only the lie told to pc1 is drawn; a full man-in-the-middle also lies to gw the same way.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host, label: ".110"}
    pc2: {at: [40, 230], kind: host, label: ".12"}
    sw1: {at: [260, 135], kind: switch}
    gw: {at: [480, 40], label: "gateway .1"}
    mal: {at: [480, 230], kind: host, label: "attacker …:66"}
  links: [pc1-sw1, pc2-sw1, sw1-gw, sw1-mal]
tables:
  "pc1: ARP cache":
    columns: [IP address, MAC]
    rows: [[192.168.1.1, "gw's MAC"]]
simulate:
  - caption: mal sends an unsolicited ARP reply whose sender fields say 192.168.1.1 is at 02:00:00:00:00:66. The Ethernet source is mal's own allowed MAC, so port security sees nothing wrong.
    send: [{path: [mal, sw1, pc1], label: "ARP: .1 is at …:66", color: "#c92a2a"}]
  - caption: ARP is stateless, so pc1 overwrites its entry for the gateway with mal's MAC. pc1's traffic for anywhere off the LAN now goes to mal.
    tables: {"pc1: ARP cache": {set: [[192.168.1.1, "…:66 (mal)"]]}}
    send: [{path: [pc1, sw1, mal], label: "dst MAC …:66", color: "#c92a2a"}]
  - caption: Now turn on ARP inspection, with gw's port trusted. mal sends the same lie. sw1 reads its sender IP and MAC and looks for a binding; nothing says 192.168.1.1 belongs to …:66 on mal's port, so sw1 drops it.
    ports: {sw1:gw: {text: "trusted", tone: ok}, sw1:mal: {text: "DAI", tone: info}}
    tables: {"pc1: ARP cache": {set: [[192.168.1.1, "gw's MAC"]]}}
    send: [{from: mal, to: sw1, label: "ARP: .1 is at …:66", color: "#c92a2a", drop: "no binding"}]
  - caption: pc1's own ARP replies match its binding, 192.168.1.110 at its MAC on its port, so they pass. gw's replies arrive on a trusted port and aren't inspected at all.
    send:
      - {path: [pc1, sw1, gw], label: "ARP: .110 is at …:11", color: "#2b8a3e"}
      - {path: [gw, sw1, pc1], label: "ARP: .1 is at gw", color: "#2b8a3e", at: 0.4}
```

### The IPv6 parallel: Router Advertisement spoofing and RA-Guard

IPv6 replaces ARP with Neighbor Discovery (RFC 4861). Hosts typically learn their default gateway
from **Router Advertisements (RAs)** rather than DHCP. An RA is Internet Control Message Protocol
version 6 (ICMPv6) type **134**. An attacker on an access port can send forged RAs advertising
itself as the default router with high preference. That hijacks all IPv6 traffic on the LAN.

**Router Advertisement Guard (RA-Guard)** (RFC 6105) is the IPv6 counterpart to DHCP snooping. The
switch drops ICMPv6 type 134 messages arriving on untrusted access ports. It permits them only on
trusted router-facing ports. IPv6 allows chains of extension headers before the ICMPv6 header. So
robust RA-Guard implementations must parse past extension headers, or attackers can evade the
filter.

The IPv6 version of the same trust boundary, on the same stage.

```show
title: RA-Guard keeps Router Advertisements on the router's port
text: gw's port is trusted for Router Advertisements; every access port is not.
simplifies: One Router Advertisement each, slowed down. Real routers repeat them every few minutes.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host}
    pc2: {at: [40, 230], kind: host}
    sw1: {at: [260, 135], kind: switch}
    gw: {at: [480, 40], label: gateway}
    mal: {at: [480, 230], kind: host, label: attacker}
  links: [pc1-sw1, pc2-sw1, sw1-gw, sw1-mal]
start:
  ports:
    sw1:gw: {text: "RA trusted", tone: ok}
    sw1:mal: "RA-Guard"
simulate:
  - caption: gw sends a Router Advertisement, ICMPv6 type 134, to all nodes. It arrives on the trusted port, so sw1 floods it and both PCs learn gw as their IPv6 default router.
    send:
      - {from: gw, to: sw1, label: "RA type 134", color: "#2b8a3e"}
      - {from: sw1, to: pc1, label: RA, color: "#2b8a3e", at: 0.7}
      - {from: sw1, to: pc2, label: RA, color: "#2b8a3e", at: 0.7}
  - caption: mal sends its own RA with high router preference, hoping to become everyone's IPv6 gateway. RA-Guard drops type 134 on untrusted ports, even when extension headers sit in front of the ICMPv6 header.
    send: [{from: mal, to: sw1, label: "RA type 134, high pref", color: "#c92a2a", drop: "RA-Guard"}]
```

```quiz
question: "Why doesn't port security stop mal's forged ARP reply?"
choices:
  - text: "The Ethernet source is mal's own allowed MAC; the lie is inside the ARP payload, which port security never reads"
    correct: true
    why: "Port security checks the frame's source MAC. ARP inspection is needed to read the sender IP and MAC inside the ARP message and compare them with the bindings."
  - text: "Port security only checks broadcast frames"
    why: "Port security checks the source MAC of every frame. This frame's source MAC is simply legitimate."
  - text: "ARP frames bypass the switch"
    why: "ARP frames are ordinary Ethernet frames through sw1. The switch just needs a feature that reads their contents."
```

```quiz
question: "Why must gw's port be trusted for ARP inspection?"
choices:
  - text: "gw has a fixed address, not a DHCP lease, so there's no binding for it, and its genuine ARP replies would be dropped"
    correct: true
    why: "ARP inspection checks untrusted ports against bindings learned from DHCP. Router and uplink ports are trusted, or covered by static ARP entries, so real replies pass."
  - text: "Trusted ports make ARP inspection faster"
    why: "Speed isn't the point. Without trust or a static entry, the real gateway's replies have nothing to match."
  - text: "So gw can send DHCP Offers"
    why: "That's DHCP snooping's trust setting. ARP inspection has its own trust setting, for the same port here."
```

```quiz
question: "What is RA-Guard to IPv6 what DHCP snooping is to DHCP?"
choices:
  - text: "A trust boundary: Router Advertisements are accepted only on ports facing real routers"
    correct: true
    why: "IPv6 hosts learn their gateway from Router Advertisements. RA-Guard drops ICMPv6 type 134 on untrusted ports, just as snooping drops DHCP server messages there."
  - text: "A binding table for IPv6 addresses"
    why: "RA-Guard filters one message type by port; it builds no table. IPv6 source guard features do that job."
  - text: "Encryption of Router Advertisements"
    why: "Neither feature encrypts anything. Both decide which ports may send a message that hosts trust blindly."
```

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

Watch storm control's token bucket fill and empty as mal starts a broadcast flood.

```show
title: Storm control's token bucket on mal's port
text: mal's port allows 100 broadcasts per second with a burst of 20.
simplifies: Tokens are counted in round numbers and time is compressed into steps.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host}
    pc2: {at: [40, 230], kind: host}
    sw1: {at: [260, 135], kind: switch}
    gw: {at: [480, 40], label: gateway}
    mal: {at: [480, 230], kind: host, label: noisy host}
  links: [pc1-sw1, pc2-sw1, sw1-gw, sw1-mal]
start:
  ports:
    sw1:mal: "100 pps · burst 20"
tables:
  "sw1: broadcast bucket on mal's port":
    columns: [moment, tokens, broadcasts]
    rows: [[idle, "20 (full)", "-"]]
simulate:
  - caption: mal sends a normal burst of five ARP requests. Each spends one token, and all five are flooded as usual.
    send:
      - {from: mal, to: sw1, label: "5 ARP broadcasts", color: "#1c7ed6"}
      - {from: sw1, to: pc1, label: broadcast, color: "#1c7ed6", at: 0.7}
      - {from: sw1, to: pc2, label: broadcast, color: "#1c7ed6", at: 0.7}
    tables: {"sw1: broadcast bucket on mal's port": {set: [[normal burst, "15", "all 5 passed"]]}}
  - caption: mal's network card goes wild and sends 10,000 broadcasts a second. The first 15 use up the tokens; after that only 100 a second get a token as the bucket refills.
    send:
      - {from: mal, to: sw1, label: "10,000 pps", color: "#c92a2a"}
    tables: {"sw1: broadcast bucket on mal's port": {set: [[flood, "0", "100/s passed"]]}}
  - caption: Every broadcast without a token is dropped at mal's port, so the rest of the LAN sees at most 100 a second instead of 10,000. Some switches can shut the port instead.
    send: [{from: mal, to: sw1, label: "broadcast", color: "#c92a2a", drop: "over rate"}]
    ports: {sw1:mal: {text: "policing", tone: warn}}
```

```quiz
question: "Why does storm control use a token bucket with a burst, rather than a flat limit of 100 broadcasts every second?"
choices:
  - text: "So short, normal bursts like a few ARP requests at once pass untouched, while a sustained flood is cut to the rate"
    correct: true
    why: "The burst lets a quiet port spend saved-up tokens. Only traffic that keeps exceeding the refill rate runs the bucket dry and is dropped."
  - text: "So the attacker's broadcasts are delayed instead of dropped"
    why: "A policer drops what exceeds the rate; it doesn't queue it. The burst is about allowing normal spikes."
  - text: "Because broadcasts carry tokens in their headers"
    why: "The tokens are a counter inside the switch, not anything in the frame."
```

## Why these defences belong together

Each Layer 2 guard closes one specific lie. Turning on only one leaves the others wide open:

| Layer 2 threat | What the attacker forges | Switch defence | Trust model |
|---|---|---|---|
| **MAC flooding** | Thousands of fake Ethernet source MACs | **Port security** (MAC limit / locked port) | Limit or pin MACs per access port |
| **Rogue DHCP** | DHCP `OFFER`/`ACK` (UDP src port 67) | **DHCP snooping** | Allow server replies only on trusted uplinks; build binding table |
| **ARP spoofing** | ARP Sender IP ↔ Sender MAC | **Dynamic ARP Inspection (DAI)** | Validate untrusted ARP against snooping binding table + static entries |
| **Rogue IPv6 RA** | ICMPv6 type 134 Router Advertisement | **RA-Guard** (RFC 6105) | Allow RAs only on trusted router ports |
| **Broadcast flood** | High-rate `ff:ff:ff:ff:ff:ff` frames | **Storm control** | Police broadcast rate per access port |

```quiz
question: "A network has port security, DHCP snooping and RA-Guard, but no ARP inspection. Which attack still works from an access port?"
choices:
  - text: "ARP spoofing, because nothing checks the sender IP and MAC inside ARP replies"
    correct: true
    why: "Each defence closes one lie. Port security checks Ethernet sources, snooping checks DHCP server messages, RA-Guard checks Router Advertisements; only ARP inspection checks ARP contents."
  - text: "Rogue DHCP, because snooping needs ARP inspection to work"
    why: "Snooping works on its own. It's ARP inspection that needs snooping's binding table, not the other way round."
  - text: "MAC flooding, because port security needs ARP inspection"
    why: "Port security limits MACs per port by itself. MAC flooding is stopped."
```

## Seen in a running lab

In `switching-l2-security-port-security`, sw1 is a Linux bridge, and port security is built from
two port flags:

- `locked` drops frames (other than link-local control frames) unless their source MAC already has
  an entry on that port;
- `learning off` stops new entries being created.

In the lab the attacker is called `rogue`, on sw1's `eth3`. With that port pinned to one static
entry, the port's flags and the forwarding database show the lock:

```text
sw1# bridge -d link show dev eth3
38619: eth3@if38618: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
    hairpin off guard off root_block off fastleave off learning off flood on ... isolated off locked on mab off ...
sw1# bridge fdb show br br0 | grep eth3
02:00:00:00:00:66 dev eth3 vlan 1 master br0 static
02:00:00:00:00:66 dev eth3 master br0 static
aa:c1:ab:b1:ef:4b dev eth3 vlan 1 master br0 permanent
aa:c1:ab:b1:ef:4b dev eth3 master br0 permanent
01:00:5e:00:00:01 dev eth3 self permanent
```

The port line shows the two flags, `learning off` and `locked on`. In the table, the only host MAC on
`eth3` is rogue's own `02:00:00:00:00:66`, marked `static` because it was typed in; the `permanent`
lines are sw1's own port address and a multicast group, not hosts. Then rogue sent five frames from a
made-up source, `02:00:00:00:00:77`, and the table was read again: it was unchanged. The locked port
dropped those frames on arrival, and with learning off nothing new was added.

## Check your understanding

1. Why does locking a port to `rogue`'s real MAC address (port security) fail to stop a rogue DHCP
   server or ARP spoofing from that same laptop?

   <details class="deeper"><summary>Answer</summary>

   Port security only checks the Ethernet **source MAC address** of incoming frames. Both a rogue
   DHCP offer and a forged ARP reply can be sent using `rogue`'s own legitimate MAC address. The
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

## Reference

- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): the `locked` and `learning` port flags (Seen in a running lab)
- [RFC 2131 §2](https://www.rfc-editor.org/rfc/rfc2131#section-2): the DHCP message format (`chaddr`, `yiaddr`, `giaddr`) (Going deeper: DHCP)
- [RFC 2132 §3.5, §3.8, §9.2, §9.6, §9.7](https://www.rfc-editor.org/rfc/rfc2132): router, DNS, lease time, message type and server identifier options (Going deeper: DHCP)
- [RFC 3046](https://www.rfc-editor.org/rfc/rfc3046): option 82, Circuit ID and Remote ID (Going deeper: DHCP)
- [Cisco: DHCP Snooping Interactions with giaddr](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9600-series-switches/225929-dhcp-snooping-interactions-with-giaddr.html): option 82 with a zero `giaddr`, and the fixes (Going deeper: DHCP)
- [Cisco: Configuring DHCP Snooping (IOS 12.2SX)](https://cisco.com/en/US/docs/general/Test/dwerblo/broken_guide/snoodhcp.html): MAC verification against `chaddr`, rate limits (Going deeper: DHCP)
- [Cisco Catalyst 9300: Configuring Dynamic ARP Inspection](https://www.cisco.com/c/en/us/td/docs/Sanity_test/INC9625337/b_1710_sec_9300_cg1/m9_1710_sec_dynamic_arp_cg.html): 15 pps default and err-disable, `validate src-mac dst-mac ip`, ARP ACLs for static hosts (Going deeper: extra DAI checks)
