# Layer 2 attacks and switch defenses

## Introduction

An out-of-the-box Ethernet switch was built for trust. It:

- believes every source Media Access Control (MAC) address that arrives on a port;
- floods every Dynamic Host Configuration Protocol (DHCP) answer it sees;
- forwards every Address Resolution Protocol (ARP) claim without checking its contents;
- copies every broadcast to the entire local area network (LAN).

On a visitor's desk or a compromised workstation, that trust turns the switch into an attacker's
tool. This lesson explains the four classic Layer 2 attacks, and the layered defenses switches use
to stop them.

**Where it came from.** The switching primer, `switching-primer`, tells the module's story. Much of
the trust in this lesson goes back to the protocols themselves. Nothing in ARP makes a host check
whether it ever sent a request before it trusts a reply. David Plummer wrote ARP's
specification, Request for Comments (RFC) 826, in November 1982
([RFC 826](https://www.rfc-editor.org/rfc/rfc826.html)).

**Where this lesson fits.** This is the deep dive before the Layer 2 security labs,
`switching-l2-security-port-security`, `switching-l2-security-dhcp-snooping` and
`switching-l2-security-arp-inspection`. After them, `switching-troubleshooting` closes the module.

## Before you start

This lesson assumes you know:

- **How a switch forwards** (the Ethernet forwarding and VLANs lesson): it learns source addresses
  into a forwarding database, and floods unknown unicasts and broadcasts inside one Virtual LAN (VLAN).
- **Access ports and uplinks:** an access port leads to one host, and an uplink leads to another
  switch or a router.
- **DHCP and ARP** (the network basics module): how a new host gets its address and default gateway,
  and how it finds a neighbor's MAC address.

## Attack 1: MAC flooding — turning a switch into a hub

```play
show: MAC flooding fills the table, port security stops it
say: >-
  A switch keeps its forwarding database, the MAC address table, in hardware memory, on
  some switches a Content Addressable Memory table, CAM. Its capacity is fixed by
  the switch model, and the data sheet gives the figure. In our example, sw1's table holds 64 entries. One
  stage serves every attack in this lesson: sw1, with two PCs, the gateway, and an attacker, mal, on an
  ordinary access port. In a MAC flooding attack, the attacker blasts thousands of frames per second, each
  with a different random source MAC address. The switch faithfully learns every fake address, until the
  table is full. Once it's full, the switch can't learn legitimate hosts: when the gateway's entry ages
  out, there's no room to learn it again. Every frame for an unlearned host becomes unknown unicast, and
  gets flooded out of every port, including the attacker's. The switch has failed open into a hub. The
  attacker quietly captures traffic between the gateway and other PCs, while pings still work normally.
card: [0, ~, ~, ~, 1, ~, 2, 3, ~, ~]
mark: [sw1, ~, ["facing pc1", "facing gw"], [pc1, pc2, gw, mal], mal, sw1, gw, [gw, mal, pc2], sw1, mal]
```

A switch's forwarding database (FDB) sits in table memory of limited size. The capacity depends on
the switch model, and on some platforms on a resource template, so the data sheet gives the figure
([Cisco SDM templates](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9400/software/release/17-14/configuration_guide/sys_mgmt/b_1714_sys_mgmt_9400_cg/configuring_sdm_templates.html)).
In our example it is 64 entries.

In a **MAC flooding** attack, an attacker sends a stream of frames, each with a
different random source MAC address. The switch faithfully learns every fake address until the
table is full. Once full, the switch cannot learn legitimate hosts (or evicts/ages them out). Every
frame destined for an unlearned host becomes **unknown unicast** and gets **flooded out of every
port**, including the attacker's.

The switch has failed open into a hub: such
frames leave by every port. The attacker quietly
captures traffic between the gateway and other PCs, while pings still work normally.

The attack comes packaged as a ready-made tool. The macof
program in the dsniff toolkit floods a LAN with random MAC addresses, "causing some switches to
fail open in repeating mode, facilitating sniffing", in the words of its manual page
([macof(8)](https://manpages.debian.org/bookworm/dsniff/macof.8.en.html)).
"Fail open in repeating mode" is the hub behavior described above, in the tool author's own words.

<details class="deeper"><summary>Going deeper: where macof came from</summary>

The manual page names Dug Song as its author and calls it a C port of an earlier Perl macof
program by Ian Vitek ([macof(8)](https://manpages.debian.org/bookworm/dsniff/macof.8.en.html)).

</details>

### Defense: Port security

**Port security** restricts which and how many MAC addresses may appear on an access port:

- **Maximum MAC limit:** cap a desk port at 1 MAC (Cisco's default), or 2 if an Internet Protocol (IP)
  phone sits in front of a PC ([Cisco port security](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst2960l/software/15-2_7_e/configuration_guide/sec/b_1527e_security_2960l_cg/port_security.html)).
  Once the cap is reached, a frame from another address counts as a violation.
- **Static or sticky pinning:** bind the port to specific authorized MAC addresses. Or lock the
  port so only static entries are forwarded, as a Linux bridge's `locked` + `learning off` flags
  do.
- **Violation modes:** when an unauthorized source MAC arrives, Cisco switches offer three responses
  (shutdown is the default there):
  - **Protect:** silently drop the offending frames.
  - **Restrict:** drop the frames, increment a violation counter, and send a log/alert.
  - **Shutdown (err-disable):** disable the port completely until an administrator (or recovery
    timer) re-enables it.

```play
zoom: next
say: >-
  The defense is port security: it restricts which MAC addresses, and how many, may appear on an access
  port. The first tool is a maximum. Cap a desk port at one MAC, or two to three if an IP phone sits in
  front of a PC. Once the cap is reached, the switch refuses to learn more. The second tool is pinning:
  bind the port to specific authorized MAC addresses, static or sticky. Or lock the port so only static
  entries are forwarded, as a Linux bridge's locked and learning off flags do. When an unauthorized source
  MAC arrives, switches offer three responses, called violation modes. Protect silently drops the offending
  frames. Restrict drops them too, increments a violation counter, and sends a log or alert. Shutdown, also
  called err-disable, disables the port completely, until an administrator, or a recovery timer,
  re-enables it.
mark: ["Port security on an access port", "Maximum MAC limit: 1 MAC on a desk port, 2–3 with an IP phone", ~, ~, "Static or sticky pinning, or a locked port", ~, "Unauthorized source MAC arrives", "Protect: silently drop", "Restrict: drop, count, log or alert", "Shutdown (err-disable): port disabled"]
```

```mermaid
flowchart LR
  P["Port security on an access port"] --> L["Maximum MAC limit: 1 MAC on a desk port, 2–3 with an IP phone"]
  P --> S["Static or sticky pinning, or a locked port"]
  L --> V{"Unauthorized source MAC arrives"}
  S --> V
  V --> PR["Protect: silently drop"]
  V --> RE["Restrict: drop, count, log or alert"]
  V --> SH["Shutdown (err-disable): port disabled"]
```

Port security stops table exhaustion, but it has a limit: an attacker who copies a legitimate
device's MAC address still passes. Stronger access control uses **Institute of Electrical and
Electronics Engineers (IEEE) 802.1X**, port-based network access control, which requires peers to
authenticate before they exchange data through a controlled port ([IEEE 802.1X](https://1.ieee802.org/security/802-1x/)).

```play
show: MAC flooding fills the table, port security stops it
think: 4
wait: 1
say: >-
  Back on the stage, run the flood again with port security on: mal's port may hold one MAC. The first
  source is learned, and every later one is a violation, dropped in protect mode. So the table never fills.
  But port security counts and pins addresses. What if mal copies a legitimate device's MAC address
  instead?
card: [4, ~, ~, ~, ~]
mark: ["max 1 MAC", mal, sw1, (none), ~]
```

```play
zoom: next
say: >-
  It still passes. A copied MAC is still just one MAC on mal's port, and port security can't tell who
  really owns it. So port security stops table exhaustion, but that's its limit. Stronger access control
  uses IEEE 802.1X, which keeps a port locked until the host proves its identity, with credentials or a
  certificate.
mark: ["Port security: still passes", ~, ~, "IEEE 802.1X: port locked until the host proves its identity"]
```

```mermaid
flowchart LR
  C["Copied legitimate MAC"] --> PS["Port security: still passes"]
  C --> DX["IEEE 802.1X: port locked until the host proves its identity"]
```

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
gateway (router option 3)**. The protocol has no authentication: RFC 2131 §7 calls it "quite
insecure", and a client chooses among the offers it receives, so a rogue server that answers quickly
can win.

An attacker running a **rogue DHCP server** on an access port races the real server. If the rogue
answers first, it hands the
victim a valid IP address, and lists **itself** as the default gateway and DNS server.

The attacker
can then enable IP forwarding to the real gateway. The victim stays online, while every off-LAN
packet passes through the attacker's laptop (a **man-in-the-middle** position).

```play
zoom: next
say: >-
  When a laptop boots, it broadcasts a DHCP DISCOVER, from UDP port 68 to port 67. Every DHCP server on the
  LAN may reply with an OFFER. The offer carries an IP address, a subnet mask, a DNS server, and the
  default gateway, router option 3. The protocol has no authentication: a client may take the first
  valid offer it receives. An attacker running a rogue DHCP server on an access port races the real
  server, and so does a user who plugs a home Wi-Fi router into a wall jack backwards. If the rogue answers
  first, it hands the victim a valid IP address, and lists itself as the default gateway and DNS server.
  The attacker can then forward the victim's packets on to the real gateway. The victim stays online, while
  every off-LAN packet passes through the attacker's laptop: a man-in-the-middle position.
mark: ["DISCOVER (broadcast, UDP 68→67)", ["OFFER, sent first (gateway = rogue, DNS = rogue)", "OFFER, sent second (IP address, mask, DNS, gateway)"], "OFFER, sent second (IP address, mask, DNS, gateway)", takes the first valid offer here, rogue server, "OFFER, sent first (gateway = rogue, DNS = rogue)", forwarded to the real gateway, [every off-LAN packet, forwarded to the real gateway]]
```

```mermaid
sequenceDiagram
  participant pc as laptop
  participant rogue as rogue server
  participant gw as real gateway + DHCP
  pc->>rogue: DISCOVER (broadcast, UDP 68→67)
  pc->>gw: DISCOVER
  rogue->>pc: OFFER, sent first (gateway = rogue, DNS = rogue)
  gw->>pc: OFFER, sent second (IP address, mask, DNS, gateway)
  Note over pc: takes the first valid offer here
  pc->>rogue: every off-LAN packet
  rogue->>gw: forwarded to the real gateway
```

### Defense: DHCP snooping

**DHCP snooping** enforces a trust boundary on every switch port:

- **Trusted ports:** uplinks towards legitimate DHCP servers. Server messages (`OFFER`,
  acknowledgment (`ACK`), negative acknowledgment (`NAK`), sent from UDP source port **67**) are
  permitted here.
- **Untrusted ports:** every access port (the default when snooping is enabled). Any frame carrying
  a DHCP server message (UDP source port 67) entering an untrusted port is **dropped immediately**.
  Client messages (`DISCOVER`, `REQUEST`, `RELEASE`, UDP source port 68) are still allowed.

```play
zoom: next
say: >-
  The defense is DHCP snooping, which enforces a trust boundary on every switch port. Trusted ports are
  the uplinks toward legitimate DHCP servers: server messages, OFFER, ACK and NAK, sent from UDP source
  port 67, are permitted there. Every access port is untrusted, the default when snooping is enabled. Any
  DHCP server message entering an untrusted port is dropped immediately. Client messages, DISCOVER, REQUEST
  and RELEASE, from UDP source port 68, are still allowed. So the rogue's OFFER dies at the switch, the
  real OFFER passes, and the exchange finishes with a REQUEST and an ACK. As that ACK passes, the switch
  records a binding: the client's MAC, its IP address, and its port.
mark: ["sw1 (DHCP snooping)", "gw (trusted)", ["pc1 (untrusted)", "rogue (untrusted)"], "OFFER (UDP 67→68) — DROPPED", "DISCOVER (UDP 68→67)", ["OFFER .110 (UDP 67→68) — ALLOWED", "REQUEST .110", "ACK .110"], "Record binding:"]
```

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

DHCP snooping does a second job. As each `ACK` crosses a trusted port, the switch reads
the assigned IP address, client MAC address, Virtual LAN (VLAN), lease time and access port. It
writes them into the **DHCP snooping binding table**.

[RFC 7513](https://www.rfc-editor.org/rfc/rfc7513.html) specifies the creation of such a binding as the Source Address
Validation Improvement (SAVI) solution for DHCP.

```play
zoom: next
say: >-
  That record is snooping's second job. As each ACK crosses a trusted port, the switch reads the assigned
  IP address, the client's MAC address, the VLAN, the lease time and the access port. It writes them into
  the DHCP snooping binding table. RFC 7513 standardizes this as Source Address Validation Improvement,
  SAVI, for DHCP. This first row came from a DHCP ACK: 192.168.1.110, for 600 seconds, on VLAN 1, port
  eth2. The second row is a static entry, on eth3. That binding table is the foundation for stopping the
  next attack.
mark: [(none), ["02:00:00:00:00:11", "192.168.1.110", "600 s", eth2, DHCP ACK], ~, (none), [DHCP ACK, "192.168.1.110", "600 s", eth2], ["02:00:00:00:00:66", "192.168.1.66", static, eth3, Static entry], ["02:00:00:00:00:11", "192.168.1.110", "600 s", eth2, DHCP ACK, "02:00:00:00:00:66", "192.168.1.66", static, eth3, Static entry]]
```

| MAC address | IP address | Lease | VLAN | Port | Source |
|---|---|---|---|---|---|
| `02:00:00:00:00:11` | `192.168.1.110` | 600 s | 1 | `eth2` | DHCP ACK |
| `02:00:00:00:00:66` | `192.168.1.66` | static | 1 | `eth3` | Static entry |

<details class="deeper"><summary>Going deeper: what a DHCP message carries, and option 82</summary>

A DHCP message (RFC 2131 §2) is a fixed-format header followed by **options**. The header holds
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

**Option 82.** Snooping switches can insert option 82 into clients' requests, recording which
switch and port the request came from (the Circuit ID and Remote ID, [RFC 3046](https://www.rfc-editor.org/rfc/rfc3046.html)). The server can use it to hand
out addresses per port.

It can also cause an outage. The switch inserts option 82 but, not being a
relay, leaves `giaddr` as zero ([Cisco](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9600-series-switches/225929-dhcp-snooping-interactions-with-giaddr.html)).
Cisco's Internetwork Operating System (IOS) DHCP server drops such a message unless its interface is
configured as trusted for relay information ([Cisco](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipaddr_dhcp/configuration/15-s/dhcp-15-s-book/config-dhcp-server.html)).
Everything looks right except that no client gets an address.

The fix is to stop the switch
inserting the option, or to make the server's interface trust it.

**DHCP starvation.** Instead of answering, an attacker can *ask*. It sends many Discovers,
each with a different made-up `chaddr`, to empty the real server's pool. Cisco's snooping can limit
the rate of DHCP messages on an untrusted port and can check that `chaddr` matches the frame's
source MAC ([Cisco](https://cisco.com/en/US/docs/general/Test/dwerblo/broken_guide/snoodhcp.html)). A per-port MAC limit helps too when
the tool also varies its source MAC.

</details>

That binding table is the foundation for stopping the next attack.

Here is the same race on the stage: mal answers too, and DHCP snooping decides by port.

```play
show: next
say: >-
  Here's the same race on the stage. gw is the real DHCP server, on a trusted port, and mal runs a rogue
  server on an untrusted access port. pc1 broadcasts a DISCOVER. Client messages are allowed on any port,
  so sw1 floods it, and both gw and mal hear it. mal answers first, with an OFFER naming itself as the
  gateway and DNS server. It's a server message arriving on an untrusted port, so sw1 drops it. gw's OFFER
  arrives on the trusted port and passes. pc1 sends a REQUEST for 192.168.1.110, and gw confirms with an
  ACK. As the ACK crosses sw1, snooping reads it and writes a binding: pc1's MAC, with 192.168.1.110, on
  pc1's port. The next attack is stopped with this table.
card: [0, ~, 1, ~, 2, ~, ~, 3, 4, ~]
mark: [sw1, [gw, mal], pc1, [gw, mal], mal, sw1, [gw, trusted], pc1, sw1, ~]
```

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
    why: "A client may take the first OFFER it receives, which is why a fast rogue is dangerous. Snooping ignores timing and filters by port."
  - text: "By comparing the OFFER's gateway address with a list of real gateways"
    why: "Snooping keeps no list of good gateways. The trust boundary is the port."
```

```quiz
question: "Besides dropping rogue OFFERs, what does DHCP snooping build that later defenses rely on?"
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

```play
show: A forged ARP reply, without and with ARP inspection
say: >-
  Even with port security and DHCP snooping active, an attacker using their own authorized MAC address can
  still hijack traffic, by exploiting ARP. ARP maps an IPv4 address to a MAC address, and it's stateless:
  hosts don't verify whether they ever sent a request before trusting a reply. Here mal sends an
  unsolicited, gratuitous ARP reply, claiming that 192.168.1.1 is at mal's own MAC, ending six six. Under
  RFC 826's merge rule, pc1 overwrites its ARP cache entry for the gateway with mal's MAC. pc1's traffic
  for anywhere off the LAN now goes to mal. To intercept traffic silently, the attacker sends forged replies
  in both directions: it tells pc1 it's the gateway, and tells gw it's pc1. Both hosts send their frames to
  the attacker, who forwards them on, and neither host notices.
card: [0, ~, 1, 2, ~, ~, ~]
mark: [mal, "192.168.1.1", mal, "…:66 (mal)", mal, [pc1, gw], mal]
```

Even with port security and DHCP snooping active, an attacker using their *own* authorized MAC
address can still hijack traffic by exploiting ARP (RFC 826).

ARP maps an IPv4 address to a MAC address, and it is not authenticated: nothing in RFC 826 makes a host check whether it
ever sent a request before trusting a reply. RFC 826 has a merge rule. Under it, a host may
receive an unsolicited (**gratuitous**) ARP reply claiming "`192.168.1.1` is at
`02:00:00:00:00:66`". The host then overwrites its ARP cache entry for `192.168.1.1` with the
attacker's MAC.

To intercept traffic silently, the attacker sends forged ARP replies in *both* directions. It tells
`pc1` "I am the gateway `.1`" and tells `gw` "I am `pc1` `.11`". Both hosts send their frames to
the attacker, who forwards them on. Neither host notices. Port security doesn't complain either,
because the attacker's Ethernet source MAC is completely legitimate. Only the *payload* of the ARP
frame is a lie.

```play
zoom: next
say: >-
  Port security doesn't complain either, because the attacker's Ethernet source MAC is completely
  legitimate. Only the payload of the ARP frame is a lie. Here is that forged reply, laid out as RFC 826
  describes it. The operation is 2, a reply. The Sender Hardware Address is mal's own MAC. But the Sender
  Protocol Address claims 192.168.1.1, the gateway.
mark: [(none), [Sender Hardware Address, Sender Protocol Address], (none), Operation, Sender Hardware Address, Sender Protocol Address]
```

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

Why does a host believe a reply it never asked for? The answer is a deliberate choice in RFC 826, the
ARP standard. The addressing and ARP lesson covered why ARP exists;
this is about how its receiver treats what it hears.

The RFC makes the receiver generous on purpose. When an ARP packet arrives, a host that already has
an entry for the sender's protocol address (for IPv4, its IP address) overwrites it with the
sender's MAC address, before it checks whether it is the target and before it looks at whether the
packet is a request or a reply.

The reason, in the RFC's words: the assumption that communication is bidirectional, so if A has
reason to talk to B, then B will probably have reason to talk to A.

That was the decision: **learn from every ARP packet, and trust what it says.** It keeps ARP simple,
and RFC 826 contains no step that checks a claim. A forged reply uses exactly that rule. The hosts
can't tell a true claim from a false one, so the check has to move into the switch, and that is what
Dynamic ARP Inspection does.

```play
show: next
say: >-
  Why does a host believe a reply it never asked for? The answer is a deliberate choice in RFC 826, which
  David Plummer wrote in November 1982. Here pc1 wants pc2's MAC address, so it broadcasts a request that
  carries its own two addresses. pc2, the target, adds pc1 to its cache. pc3 isn't the target, but it already
  had an entry for pc1, so it refreshes it anyway. pc2 replies straight to pc1, and pc1 learns pc2's address.
  Plummer made the receiver generous on purpose: communication is bidirectional, so a host that someone
  wants to talk to will probably want to talk back. That was the decision: learn from every ARP packet, and
  trust what it says. But nothing checks a claim. When pc3 sends a reply saying that pc2's IP address is at
  pc3's MAC, pc1 simply overwrites its entry. The hosts can't tell a true claim from a false one, so the
  check has to move into the switch, and that is what Dynamic ARP Inspection does.
card: [{still: 0}, ~, 1, ~, ~, 2, ~, ~, ~, 3, ~]
mark: [(none), ~, [pc1, pc2, pc3], ["pc2: pc1's MAC", "learned: pc2 is the target"], ["pc3: pc1's MAC", "refreshed: pc3 isn't the target"], ["pc1: pc2's MAC", "learned from the reply"], ~, (none), ~, ["pc1: pc2's MAC", "overwritten: nobody checks", pc1, pc3], (none)]
```

```show
title: ARP learns from every packet and checks none
text: Three hosts on one Ethernet. Watch whose ARP cache changes, and why.
simplifies: Three hosts on one cable, slowed down, with names in place of real addresses. A real cache also ages its entries out.
stage:
  nodes:
    pc1: {at: [40, 60], kind: host}
    pc2: {at: [480, 60], kind: host}
    eth: {at: [260, 240], icon: "M2 12h20", label: Ethernet}
    pc3: {at: [260, 460], kind: host}
  links: [pc1-eth, pc2-eth, pc3-eth]
tables:
  "ARP caches":
    columns: [cache entry, what happened]
    rows:
      - ["pc2: pc1's MAC", "not known yet"]
      - ["pc3: pc1's MAC", "learned earlier"]
      - ["pc1: pc2's MAC", "not known yet"]
simulate:
  - caption: pc1 wants pc2's MAC address, so it broadcasts an ARP request carrying its own IP and MAC address. pc2, the target, adds pc1 to its cache. pc3 isn't the target, but it already had an entry for pc1, so it refreshes it anyway.
    send:
      - {path: [pc1, eth, pc2], label: "who has pc2?", color: "#1c7ed6"}
      - {path: [eth, pc3], color: "#1c7ed6", at: 1.0}
    tables: {"ARP caches": {set: [["pc2: pc1's MAC", "learned: pc2 is the target"], ["pc3: pc1's MAC", "refreshed: pc3 isn't the target"]]}}
  - caption: pc2 replies straight to pc1, and pc1 learns pc2's MAC address. pc2 already knows pc1's, so it can talk back without asking.
    send: [{path: [pc2, eth, pc1], label: "pc2 is at …:02", color: "#2b8a3e"}]
    tables: {"ARP caches": {set: [["pc1: pc2's MAC", "learned from the reply"]]}}
  - caption: pc3 sends pc1 a reply claiming pc2's IP address is at pc3's MAC. Nothing in RFC 826 checks it, so pc1 overwrites its entry, and its traffic for pc2 now goes to pc3.
    send: [{path: [pc3, eth, pc1], label: "pc2 is at …:03", color: "#c92a2a"}]
    tables: {"ARP caches": {set: [["pc1: pc2's MAC", "overwritten: nobody checks"]]}}
```

### Defense: Dynamic ARP Inspection (DAI)

**Dynamic ARP Inspection (DAI)** intercepts every ARP request and reply arriving on an **untrusted**
port. Before forwarding it, the switch inspects two inner fields: the **Sender Hardware Address
(SHA)**, the sender's MAC, and the **Sender Protocol Address (SPA)**, the sender's IP:

1. Look up the sender MAC and sender IP in the **DHCP snooping binding table**, which also records
   the VLAN and port (plus any static **ARP Access Control Lists (ACLs)** configured for servers with
   fixed IP addresses).
2. **If a binding matches:** forward the ARP frame normally.
3. **If no binding matches:** drop the ARP frame and log the violation.
4. **Trusted ports** (uplinks to other switches and routers) bypass inspection so the real gateway's
   ARP replies pass freely.

```play
zoom: next
say: >-
  The defense is Dynamic ARP Inspection, or DAI. It intercepts every ARP request and reply arriving on an
  untrusted port. Before forwarding it, the switch inspects two inner fields: the Sender Hardware Address,
  the sender's MAC, and the Sender Protocol Address, the sender's IP. It looks up the port, VLAN, sender MAC
  and sender IP in the DHCP snooping binding table, plus any static ARP access lists configured for servers
  with fixed IP addresses. If a binding matches, the switch forwards the ARP frame normally. If no binding
  matches, it drops the ARP frame and logs the violation. Trusted ports, the uplinks to other switches and
  routers, bypass inspection, so the real gateway's ARP replies pass freely.
mark: [(none), ARP frame arrives on untrusted port, "Read ARP Sender IP & Sender MAC", "Matches DHCP snooping binding or static ARP ACL?", Forward ARP frame, "Drop ARP frame & log violation", [ARP frame arrives on trusted port, no inspection]]
```

```mermaid
flowchart LR
  A["ARP frame arrives on untrusted port"] --> B["Read ARP Sender IP & Sender MAC"]
  B --> C{"Matches DHCP snooping binding or static ARP ACL?"}
  C -- yes --> D["Forward ARP frame"]
  C -- no --> E["Drop ARP frame &amp; log violation"]
  T["ARP frame arrives on trusted port"] -- "no inspection" --> D
```

<details class="deeper"><summary>Going deeper: extra DAI checks, rate limits and IP Source Guard</summary>

**Optional validations.** Beyond the binding check, Cisco switches can also verify three things:

- the ARP **Sender MAC** equals the Ethernet source MAC;
- the **Target MAC** of a reply equals the Ethernet destination;
- addresses such as `0.0.0.0`, broadcast or multicast never appear as a sender IP.

Each catches a different crafted frame that a binding check alone might pass.

**Rate limiting.** Cisco switches limit untrusted ports to 15 ARP packets per
second by default and put the port in the error-disabled state above that.

**Hosts with fixed addresses.** A host with a static address has no DHCP binding, so DAI drops its
ARP packets and it is isolated from the network. Cisco's workarounds are to trust the port, to add
an ARP access list entry, or to add a static binding
([Cisco](https://www.cisco.com/c/en/us/support/docs/switches/lan-switch-software/222274-troubleshoot-dynamic-arp-inspection-dai.html)).

**IP Source Guard.** DAI only checks ARP. IP Source Guard filters IP traffic on untrusted Layer 2 ports using the DHCP snooping binding
database and any static source bindings, so a packet whose source IP isn't bound is denied
([Cisco](https://www.cisco.com/c/en/us/support/docs/switches/lan-switch-software/222274-troubleshoot-dynamic-arp-inspection-dai.html)).

Together they stop a host from claiming an address it wasn't given, at both the
ARP and the IP layer.

</details>

Here is that forged reply, first with nothing to stop it and then against Dynamic ARP Inspection.

```play
show: next
say: >-
  Back on the stage, turn on ARP inspection, with gw's port trusted. mal sends the same lie. sw1 reads its
  sender IP and MAC, and looks for a binding. Nothing says 192.168.1.1 belongs to mal's MAC on mal's port,
  so sw1 drops it. pc1's own ARP replies match its binding, 192.168.1.110 at its MAC on its port, so they
  pass. gw's replies arrive on a trusted port, and aren't inspected at all.
card: [3, ~, ~, ~, 4, ~]
mark: [[trusted, DAI], mal, sw1, ~, pc1, gw]
```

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

IPv6 replaces ARP with Neighbor Discovery (RFC 4861). Hosts learn their default routers
from **Router Advertisements (RAs)**. An RA is Internet Control Message Protocol
version 6 (ICMPv6) type **134**. An attacker on an access port can send forged RAs advertising
itself as the default router. That can hijack IPv6 traffic on the LAN.

**Router Advertisement Guard (RA-Guard)** (RFC 6105) is the IPv6 counterpart to DHCP snooping. The
switch drops ICMPv6 type 134 messages arriving on untrusted access ports. It permits them only on
trusted router-facing ports. IPv6 allows chains of extension headers before the ICMPv6 header. So
robust RA-Guard implementations must parse past extension headers, or attackers can evade the
filter.

**Why a switch filter, when IPv6 has a cryptographic fix.** IPv6 already defines Secure Neighbor
Discovery (SEND), which RFC 6105 calls "the canonical solution" but also "non-trivial to deploy".
RA-Guard is "a light-weight alternative and
complement to SEND" for shared segments where not every device supports SEND ([RFC 6105, Abstract and
§1–2](https://www.rfc-editor.org/rfc/rfc6105.html)).

The threat it names isn't only attackers: rogue RAs
may come from routers that are unauthorized or simply "improperly configured". Its weak spot is the
extension headers above: some implementations could be circumvented with them, and RFC 7113 updated
RFC 6105 to close those holes ([RFC 7113, Abstract](https://www.rfc-editor.org/rfc/rfc7113.html)).

The IPv6 version of the same trust boundary, on the same stage.

```play
show: next
say: >-
  IPv6 replaces ARP with Neighbor Discovery, and hosts learn their default gateway from Router
  Advertisements, or RAs. An RA is ICMPv6 type 134. Here gw sends one on its trusted
  port, so sw1 floods it, and both PCs learn gw as their IPv6 default router. An attacker on an access port
  can send forged RAs, advertising itself as the default router, to hijack all IPv6
  traffic on the LAN. Router Advertisement Guard, or RA-Guard, from RFC 6105, is the IPv6 counterpart to
  DHCP snooping. The switch drops ICMPv6 type 134 messages arriving on untrusted access ports, and permits
  them only on trusted router-facing ports. IPv6 allows chains of extension headers before the ICMPv6
  header. So a robust RA-Guard must parse past them, or attackers can evade the filter.
card: [0, 1, ~, 2, ~, ~, ~, ~]
mark: [gw, gw, [pc1, pc2], mal, [RA-Guard, RA trusted], sw1, ~, ~]
```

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

<details class="deeper"><summary>Going deeper: how RA-Guard was written, and patched</summary>

RA-Guard was published in February 2011 by E. Levy-Abegnoli and G. Van de Velde of Cisco Systems,
C. Popoviciu of Technodyne and J. Mohacsi of NIIF/Hungarnet ([RFC 6105](https://www.rfc-editor.org/rfc/rfc6105.html)).
Its weak spot showed up three years later. In February 2014 Fernando Gont of Huawei Technologies published RFC 7113,
reporting that some RA-Guard implementations could be circumvented with IPv6 extension headers, and
formally updated RFC 6105 to close those holes ([RFC 7113, Abstract](https://www.rfc-editor.org/rfc/rfc7113.html)).

</details>

## Attack 4: Broadcast storms — shouting down the LAN

Even without a spanning tree loop, a single compromised host or broken network card can flood
broadcast (`ff:ff:ff:ff:ff:ff`), multicast or unknown-unicast frames. Because the switch floods
every broadcast to every port in the VLAN, one noisy port uses up bandwidth, and host processing
time, across the whole VLAN.

```play
zoom: next
say: >-
  Even without a spanning tree loop, a single compromised host, or a broken network card, can flood
  thousands of broadcast, multicast or unknown-unicast frames per second. Because the switch floods every
  broadcast to every port in the VLAN, one noisy port burns bandwidth and CPU interrupts on every host in
  the subnet.
mark: ["One noisy port: thousands of broadcasts per second", ["Switch floods every broadcast to every port in the VLAN", "Every host in the subnet: bandwidth and CPU interrupts burned"]]
```

```mermaid
flowchart LR
  N["One noisy port: thousands of broadcasts per second"] --> S["Switch floods every broadcast to every port in the VLAN"]
  S --> H["Every host in the subnet: bandwidth and CPU interrupts burned"]
```

### Defense: Storm control

**Storm control** places a per-port **rate limiter (policer)** on ingress broadcast (and optionally
multicast and unknown-unicast) traffic, measured either in **packets per second (pps)** or as a
percentage of link bandwidth. Cisco's implementation counts packets in one-second intervals against
a threshold ([Cisco](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst2960l/software/15-2_7_e/configuration_guide/sec/b_1527e_security_2960l_cg/storm_control.html)).

The labs model storm control as a **token bucket**: tokens fill at the configured rate up to
a small **burst** size. Each incoming broadcast spends one token.

Normal ARP and DHCP bursts pass
untouched; sustained floods empty the bucket, and every excess broadcast is **dropped** (on Cisco
switches the port can instead be shut down) until the rate subsides.

```play
zoom: next
say: >-
  The defense is storm control: a per-port rate limiter, a policer, on incoming broadcasts, and optionally
  multicast and unknown unicast. The rate is measured either in packets per second, or as a percentage of
  link bandwidth. Under the hood, storm control works as a token bucket: tokens fill at the configured
  rate, up to a small burst size. Each incoming broadcast spends one token. Normal ARP and DHCP bursts pass
  untouched. Sustained floods empty the bucket, and every excess broadcast is dropped, or the port is shut
  down, until the rate subsides.
mark: ["Storm control", "Tokens fill at the configured rate, in pps or % of bandwidth", ["Tokens fill at the configured rate, in pps or % of bandwidth", "Bucket, up to a small burst"], [Each incoming broadcast, spends one token], [normal ARP and DHCP bursts, passes untouched], [sustained flood empties it, "Dropped, or port shut down"]]
```

```mermaid
flowchart LR
  subgraph SC["Storm control"]
    R["Tokens fill at the configured rate, in pps or % of bandwidth"] --> B["Bucket, up to a small burst"]
    F["Each incoming broadcast"] -- "spends one token" --> B
    B -- "normal ARP and DHCP bursts" --> P["passes untouched"]
    B -- "sustained flood empties it" --> D["Dropped, or port shut down"]
  end
```

Watch storm control's token bucket fill and empty as mal starts a broadcast flood.

```play
show: next
say: >-
  Here is the course's storm-control rule, read from a real lab run: 5 broadcasts a second, with a burst of
  5, while a host on the port sends 100 broadcasts in 5 seconds, 20 a second. The burst starts, and 13
  arrive in the first second. The bucket's 5 saved tokens plus the refill let 8 of them through, and the
  other 5 had no token and were dropped. Now the bucket is empty, so only the refill counts: about 5 tokens
  a second. Roughly 18 arrive each second, 5 pass, and 13 are dropped. The sender stops after 100. In
  total, 32 broadcasts reached the rest of the LAN, and 68 were dropped at the port. A normal host sends far
  fewer than 5 broadcasts a second. So it never notices the rule.
card: [0, 1, ~, 2, ~, 3, ~, ~, ~]
mark: ["0 s", (none), "1 s", (none), "4 s", (none), "6 s", ~, ~]
```

```show
title: Storm control's token bucket on a noisy port
text: "The course's storm-control rule, 5 broadcasts a second with a burst of 5, while a host on the port sends 100 broadcasts in 5 seconds (20 a second)."
simplifies: "From a run of the switching-l2-security-arp-inspection lab: tc -s read once a second. Totals since the rule was added."
scene: {type: table, from: "switching-l2-security-arp-inspection: tc -s filter on sw1 eth3, police pkts_rate 5 pkts_burst 5"}
tables:
  "sw1 eth3: broadcasts seen by the rule":
    columns: [time, seen, dropped, passed]
    rows: [["0 s", "0", "0", "0"]]
simulate:
  - caption: "The burst starts. In its first second the bucket's 5 saved tokens plus the refill let 8 broadcasts through; the other 5 had no token and were dropped."
    tables: {"sw1 eth3: broadcasts seen by the rule": {set: [["1 s", "13", "5", "8"]]}}
  - caption: "Now the bucket is empty, so only the refill counts: about 5 tokens a second. Roughly 18 arrive each second, 5 pass and 13 are dropped."
    tables: {"sw1 eth3: broadcasts seen by the rule": {set: [["2 s", "31", "18", "13"], ["3 s", "50", "32", "18"], ["4 s", "68", "45", "23"]]}}
    mark: {"sw1 eth3: broadcasts seen by the rule": {"4 s": {dropped: warn}}}
  - caption: "The sender stops after 100. In total 32 broadcasts reached the rest of the LAN and 68 were dropped at the port. A normal host sends far fewer than 5 broadcasts a second, so it never notices the rule."
    tables: {"sw1 eth3: broadcasts seen by the rule": {set: [["5 s", "87", "59", "28"], ["6 s", "100", "68", "32"]]}}
    mark: {"sw1 eth3: broadcasts seen by the rule": {"6 s": {passed: ok, dropped: warn}}}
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

## Why these defenses belong together

Each Layer 2 guard closes one specific lie. Turning on only one leaves the others wide open:

```play
zoom: next
think: 4
wait: 1
say: >-
  Each Layer 2 guard closes one specific lie, and turning on only one leaves the others wide open. MAC
  flooding forges thousands of fake Ethernet source MACs, and port security limits or pins the MACs on each
  access port. Rogue DHCP forges server OFFERs and ACKs, from UDP source port 67. DHCP snooping allows
  server replies only on trusted uplinks, and builds the binding table. ARP spoofing forges the ARP sender
  IP and sender MAC, and Dynamic ARP Inspection validates untrusted ARP against that binding table, plus
  static entries. A rogue IPv6 Router Advertisement forges ICMPv6 type 134, and RA-Guard allows RAs only on
  trusted router ports. A broadcast flood sends high-rate broadcast frames, and storm control polices the
  broadcast rate on each access port. So, a network has port security, DHCP snooping and RA-Guard, but no
  ARP inspection. Which attack still works from an access port?
mark: [(none), [MAC flooding, "Thousands of fake Ethernet source MACs", "Port security (MAC limit / locked port)", "Limit or pin MACs per access port"], [Rogue DHCP, "DHCP OFFER/ACK (UDP src port 67)"], [DHCP snooping, "Allow server replies only on trusted uplinks; build binding table"], [ARP spoofing, "ARP Sender IP ↔ Sender MAC", "Dynamic ARP Inspection (DAI)", "Validate untrusted ARP against snooping binding table + static entries"], [Rogue IPv6 RA, "ICMPv6 type 134 Router Advertisement", "RA-Guard (RFC 6105)", "Allow RAs only on trusted router ports"], [Broadcast flood, "High-rate ff:ff:ff:ff:ff:ff frames", Storm control, "Police broadcast rate per access port"], ["Port security (MAC limit / locked port)", DHCP snooping, "RA-Guard (RFC 6105)"], ~]
```

| Layer 2 threat | What the attacker forges | Switch defense | Trust model |
|---|---|---|---|
| **MAC flooding** | Thousands of fake Ethernet source MACs | **Port security** (MAC limit / locked port) | Limit or pin MACs per access port |
| **Rogue DHCP** | DHCP `OFFER`/`ACK` (UDP src port 67) | **DHCP snooping** | Allow server replies only on trusted uplinks; build binding table |
| **ARP spoofing** | ARP Sender IP ↔ Sender MAC | **Dynamic ARP Inspection (DAI)** | Validate untrusted ARP against snooping binding table + static entries |
| **Rogue IPv6 RA** | ICMPv6 type 134 Router Advertisement | **RA-Guard** (RFC 6105) | Allow RAs only on trusted router ports |
| **Broadcast flood** | High-rate `ff:ff:ff:ff:ff:ff` frames | **Storm control** | Police broadcast rate per access port |

```play
zoom: prev
say: >-
  ARP spoofing, because nothing checks the sender IP and MAC inside ARP replies. Port security checks
  Ethernet sources, snooping checks DHCP server messages, and RA-Guard checks Router Advertisements. Only
  ARP inspection checks ARP contents. Each defense closes one lie, so they belong together.
mark: [[ARP spoofing, "ARP Sender IP ↔ Sender MAC"], ["Port security (MAC limit / locked port)", DHCP snooping, "RA-Guard (RFC 6105)"], "Dynamic ARP Inspection (DAI)", ["Port security (MAC limit / locked port)", DHCP snooping, "Dynamic ARP Inspection (DAI)", "RA-Guard (RFC 6105)", Storm control]]
```

```quiz
question: "A network has port security, DHCP snooping and RA-Guard, but no ARP inspection. Which attack still works from an access port?"
choices:
  - text: "ARP spoofing, because nothing checks the sender IP and MAC inside ARP replies"
    correct: true
    why: "Each defense closes one lie. Port security checks Ethernet sources, snooping checks DHCP server messages, RA-Guard checks Router Advertisements; only ARP inspection checks ARP contents."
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

```play
zoom: next
say: >-
  In the port security lab, sw1 is a Linux bridge, and port security is built from two port flags. Locked
  drops frames, other than link-local control frames, unless their source MAC already has an entry on that
  port. Learning off stops new entries being created. In the lab, the attacker is called rogue, on sw1's
  eth3, and that port is pinned to one static entry. The port line shows the two flags, learning off and
  locked on. In the forwarding table, the only host MAC on eth3 is rogue's own, ending six six, marked
  static because it was typed in. The permanent lines are sw1's own port address and a multicast group, not
  hosts. Then rogue sent five frames from a made-up source, ending seven seven, and the table was read
  again: it was unchanged. The locked port dropped those frames on arrival, and with learning off, nothing
  new was added.
mark: [(none), locked on, learning off, "bridge -d link show dev eth3", [learning off, locked on], ["02:00:00:00:00:66 dev eth3 vlan 1 master br0 static", "02:00:00:00:00:66 dev eth3 master br0 static"], permanent, "bridge fdb show br br0 | grep eth3", [locked on, learning off]]
```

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
lines are sw1's own port address and a multicast group, not hosts.

Then rogue sent five frames from a
made-up source, `02:00:00:00:00:77`, and the table was read again: it was unchanged. The locked port
dropped those frames on arrival, and with learning off nothing new was added.

## Summary

- An Ethernet switch trusts what arrives on its ports: source addresses, DHCP answers, ARP claims and broadcasts. Each classic Layer 2 attack abuses one of these.
- MAC flooding fills the forwarding database with fake addresses, so real hosts become unknown unicasts and their frames are flooded to the attacker. Port security limits or pins the addresses on a port.
- A rogue DHCP server offers itself as the default gateway and DNS server. DHCP snooping drops server messages that arrive on untrusted ports.
- DHCP snooping also records each assigned address in a binding table with the MAC address, VLAN and port.
- ARP spoofing works because a host accepts a claim it never asked for. Dynamic ARP Inspection checks the sender addresses inside each ARP message against the binding table.
- Hosts with fixed addresses have no DHCP binding, so they need a trusted port, an ARP access list entry or a static binding.
- In IPv6, forged Router Advertisements do the job of a rogue DHCP server, and RA-Guard accepts those messages only on router-facing ports.
- Storm control limits the rate of broadcasts from each port: short bursts pass, and a sustained flood is dropped. Each defense closes one gap, so they are used together.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| MAC flooding | filling a switch's table with random source addresses so it floods other hosts' frames | Attack 1: MAC flooding — turning a switch into a hub |
| Port security | a restriction on which and how many MAC addresses may appear on an access port | Defense: Port security |
| Rogue DHCP server | an unauthorized server that hands out itself as the default gateway and DNS server | Attack 2: Rogue DHCP — hijacking the default gateway |
| Man-in-the-middle | a position where the victim's traffic passes through the attacker | Attack 2: Rogue DHCP — hijacking the default gateway |
| Trusted port | a port where the switch accepts messages it would drop or check on other ports | Defense: DHCP snooping |
| DHCP snooping binding table | the record of which MAC address got which IP address, on which VLAN and port | Defense: DHCP snooping |
| Gratuitous ARP | an ARP message that nobody asked for | Attack 3: ARP spoofing — lying about who the gateway is |
| Dynamic ARP Inspection (DAI) | a check of each ARP message on untrusted ports against the binding table | Defense: Dynamic ARP Inspection (DAI) |
| RA-Guard | a filter that accepts IPv6 Router Advertisements only on router-facing ports | The IPv6 parallel: Router Advertisement spoofing and RA-Guard |
| Storm control | a per-port limit on the rate of incoming broadcasts | Defense: Storm control |
| Token bucket | a counter that fills at a set rate up to a burst size; each broadcast spends one token | Defense: Storm control |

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

- David C. Plummer, ["An Ethernet Address Resolution Protocol" (RFC 826)](https://www.rfc-editor.org/rfc/rfc826.html), RFC Editor 1982: the date and author, the merge into the table before the target and opcode checks, the two-way reasoning, and no step that verifies a claim (Attack 3: ARP spoofing; Introduction)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): the `locked` and `learning` port flags (Seen in a running lab)
- [RFC 2131 §2](https://www.rfc-editor.org/rfc/rfc2131.html#section-2): the DHCP message format (`chaddr`, `yiaddr`, `giaddr`) (Going deeper: DHCP)
- [RFC 2132 §3.5, §3.8, §9.2, §9.6, §9.7](https://www.rfc-editor.org/rfc/rfc2132.html): router, DNS, lease time, message type and server identifier options (Going deeper: DHCP)
- [RFC 3046](https://www.rfc-editor.org/rfc/rfc3046.html): option 82, Circuit ID and Remote ID (Going deeper: DHCP)
- [Cisco: DHCP Snooping Interactions with giaddr](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9600-series-switches/225929-dhcp-snooping-interactions-with-giaddr.html): option 82 with a zero `giaddr`, and the fixes (Going deeper: DHCP)
- [Cisco: Configuring DHCP Snooping (IOS 12.2SX)](https://cisco.com/en/US/docs/general/Test/dwerblo/broken_guide/snoodhcp.html): MAC verification against `chaddr`, rate limits (Going deeper: DHCP)
- [Cisco Catalyst 9300: Configuring Dynamic ARP Inspection](https://www.cisco.com/c/en/us/td/docs/Sanity_test/INC9625337/b_1710_sec_9300_cg1/m9_1710_sec_dynamic_arp_cg.html): 15 pps default and err-disable, `validate src-mac dst-mac ip`, ARP ACLs for static hosts (Going deeper: extra DAI checks)
- [macof(8)](https://manpages.debian.org/bookworm/dsniff/macof.8.en.html): floods with random MACs so some switches fail open; a C port of Ian Vitek's Perl macof; author Dug Song (Attack 1; Going deeper: where macof came from)
- E. Levy-Abegnoli, G. Van de Velde, C. Popoviciu, J. Mohacsi, ["IPv6 Router Advertisement Guard" (RFC 6105)](https://www.rfc-editor.org/rfc/rfc6105.html), February 2011: SEND as canonical but non-trivial to deploy, RA-Guard as a light-weight alternative and complement, rogue RAs from unauthorized or misconfigured routers (Abstract, §1–2) (The IPv6 parallel; Going deeper: how RA-Guard was written)
- F. Gont, ["Implementation Advice for IPv6 Router Advertisement Guard (RA-Guard)" (RFC 7113)](https://www.rfc-editor.org/rfc/rfc7113.html), February 2014: evasion with extension headers; updates RFC 6105 (Abstract) (The IPv6 parallel; Going deeper: how RA-Guard was written)
- [Cisco: Port Security (Catalyst 2960-L)](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst2960l/software/15-2_7_e/configuration_guide/sec/b_1527e_security_2960l_cg/port_security.html): one secure address by default, two with a voice VLAN, protect, restrict and shutdown modes, shutdown as the default (Defense: Port security)
- [Cisco: Storm Control (Catalyst 2960-L)](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst2960l/software/15-2_7_e/configuration_guide/sec/b_1527e_security_2960l_cg/storm_control.html): thresholds in percent or packets per second, one-second counting, drop or shutdown (Defense: Storm control)
- [Cisco: DHCP Snooping Interactions with giaddr](https://www.cisco.com/c/en/us/support/docs/switches/catalyst-9600-series-switches/225929-dhcp-snooping-interactions-with-giaddr.html) and [Cisco IOS DHCP server configuration guide](https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/ipaddr_dhcp/configuration/15-s/dhcp-15-s-book/config-dhcp-server.html): option 82 with giaddr zero; the server drops it unless the interface is trusted (Going deeper: DHCP)
- [Cisco: Troubleshoot DAI and IP Source Guard](https://www.cisco.com/c/en/us/support/docs/switches/lan-switch-software/222274-troubleshoot-dynamic-arp-inspection-dai.html): static hosts need a trusted port, ARP ACL or static binding; IP Source Guard definition (Going deeper: extra DAI checks)
- [Cisco Catalyst 9400 SDM templates](https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9400/software/release/17-14/configuration_guide/sys_mgmt/b_1714_sys_mgmt_9400_cg/configuring_sdm_templates.html): table capacity depends on a resource template (Attack 1)
- [IEEE 802.1X](https://1.ieee802.org/security/802-1x/): port-based network access control, mutual authentication through controlled ports (Defense: Port security)
- [RFC 2131 §7](https://www.rfc-editor.org/rfc/rfc2131.html#section-7): DHCP security considerations, "quite insecure" (Attack 2); [RFC 7513](https://www.rfc-editor.org/rfc/rfc7513.html): SAVI solution for DHCP (Defense: DHCP snooping)
