# 802.1X: a port that asks who you are

## Introduction

**What 802.1X is and the problem it solves.** Anyone who plugs a laptop into a wall socket is on
the network the socket belongs to: a switch forwards whatever arrives on the port. 802.1X is the
Institute of Electrical and Electronics Engineers (IEEE) standard for port-based network access
control. The port forwards nothing until the device proves who is using it, and the proof is checked
by a Remote Authentication Dial-In User Service (RADIUS) server, not by the switch.

**Where it came from.** Both halves began with dial-up access. RADIUS began in 1991: as more
dial-up customers used the National Science Foundation Network (NSFNET), Merit Network sent out a
request for proposal to consolidate its various proprietary login and accounting systems, and
Livingston Enterprises answered with an early RADIUS server
([Wikipedia: RADIUS](https://en.wikipedia.org/wiki/RADIUS#History)).

The standard, Request for Comments (RFC) 2865, credits Steve Willens of Livingston with the
original design, for the company's PortMaster line of Network Access Servers (NAS), the access servers dial-up users connected to
([RFC 2865 §11](https://www.rfc-editor.org/rfc/rfc2865.html#section-11)). It became
[RFC 2058](https://www.rfc-editor.org/rfc/rfc2058.html) in January 1997, by Carl Rigney and
colleagues from Livingston, Merit and Daydreamer.

The Extensible Authentication Protocol (EAP), too, began as a dial-up protocol: RFC 2284, by
Larry Blunk and John Vollbrecht of Merit in March 1998, was "PPP Extensible Authentication
Protocol", for the Point-to-Point Protocol (PPP)
([RFC 2284](https://www.rfc-editor.org/rfc/rfc2284.html)). 802.1X-2001 then carried EAP over wired
local area networks (LANs), and 802.1X-2004 extended that to wireless
([Wikipedia: IEEE 802.1X](https://en.wikipedia.org/wiki/IEEE_802.1X)).

**Where this lab fits.** The first of three labs in the access control series of the Network
security module, after `security-reading-authentication`. You lock pc1's port and log in through
it. `security-access-control-radius-policy` lets the server disable a user and end a live session,
and `security-access-control-macsec` encrypts the switch's uplink.

## Before you start

- `security-reading-threat-model`: who is on the port and what is on the wire, as threats and layers.
- `switching-reading-l2-security`: Layer 2 attacks and the switch defenses against them.

You should also know how a switch learns source addresses into its forwarding table, and that a
certificate proves a server's name. No knowledge of the Remote
Authentication Dial-In User Service (RADIUS) is assumed.

## Scenario

Anyone who walks into the office and plugs a laptop into a wall socket is on the staff network:
the switch forwards whatever arrives on the port. In this lab you make `sw1` ask first. pc1's port
forwards nothing until pc1 proves who is using it. A RADIUS server decides, not the switch.

| Node | Role in 802.1X | Interface | Address |
|---|---|---|---|
| `pc1` | supplicant (the device asking to get in), Media Access Control (MAC) address `02:00:00:00:00:10` | eth1 | `192.168.10.10/24` |
| `sw1` | authenticator (the switch port that asks) | eth2 to pc1, eth1 uplink; br0 | `192.168.10.2/24` on br0 |
| `r1` | router | eth1, eth2 | `192.168.10.1`, `192.168.20.1` |
| `radius` | authentication server (FreeRADIUS) | eth1 | `192.168.20.10/24` |

The user `alice` and her password, the RADIUS shared secret and the lab certificate authority are
test values that exist only in this lab's files.

## Concepts for this lab

### Three roles, two protocols

802.1X is the Institute of Electrical and Electronics Engineers (IEEE) standard for port-based
network access control. It has three roles:

- The **supplicant** is the software on the device.
- The **authenticator** is the switch port.
- The **authentication server** is a RADIUS server.

The switch never checks a password itself. It carries the conversation between the other two.

That split is deliberate, and the Extensible Authentication Protocol (EAP) specification, Request
for Comments (RFC) 3748, gives the reason. Rather than updating every authenticator each time a new
way to log in appears, EAP lets the authenticator pass the conversation through to a back-end server
that knows the methods ([RFC 3748 §1](https://www.rfc-editor.org/rfc/rfc3748.html#section-1)).

A switch bought today can carry a login method invented later, and the password database lives in
one place instead of on every switch. The cost is a dependency: if the RADIUS server is unreachable,
no one logs in, which is why real switches have the fallback options in the fold further down.

Both halves are older than the switch port: they began with dial-up access (Introduction). That is why
RADIUS still calls sw1 a Network Access Server (NAS).

Here is one login from start to end. The rest of Concepts explains the names in it.

```mermaid
sequenceDiagram
  participant P as pc1 (supplicant)
  participant S as sw1 (authenticator)
  participant R as radius (server)
  P->>S: EAPOL-Start
  S->>P: EAP-Request/Identity
  P->>S: EAP-Response/Identity "alice"
  S->>R: RADIUS Access-Request (EAP inside)
  R->>S: Access-Challenge (EAP inside)
  S->>P: EAP-Request (PEAP, TLS handshake)
  Note over P,R: several more rounds: TLS, then MSCHAPv2 inside it
  R->>S: Access-Accept (EAP-Success inside)
  S->>P: EAP-Success
  Note over S: port opens for pc1's MAC address
```

The conversation itself is the **Extensible Authentication Protocol (EAP)**, a framework of
requests and responses that can carry many methods. Two protocols carry EAP:

- Between pc1 and sw1, **EAP over LAN (EAPOL)**: EAP in Ethernet frames, EtherType `0x888E`, sent
  to the group address `01:80:C2:00:00:03`. It can't be the Internet Protocol (IP): pc1 has no IP
  address the switch would care about yet.
- Between sw1 and radius, **RADIUS** over the User Datagram Protocol (UDP) port 1812, with the EAP
  message in an EAP-Message attribute. A shared secret between sw1 and radius signs every packet.

```figure
type: header
title: An EAPOL frame carrying an EAP packet
note: "Layout from IEEE 802.1X-2010 §11.3 and RFC 3748 §4."
fields:
  - {name: Destination MAC, short: Dst, bits: 48, value: "01:80:C2:00:00:03", about: "The Port Access Entity (PAE) group address. Bridges don't forward it, so EAPOL stays on one link"}
  - {name: Source MAC, short: Src, bits: 48, value: "02:00:00:00:00:10", highlight: true, about: "pc1's MAC address: the one the port will open for"}
  - {name: EtherType, bits: 16, value: "0x888E", about: "802.1X PAE"}
  - {name: Protocol Version, short: Ver, bits: 8, value: "1 or 2", about: "EAPOL version"}
  - {name: Packet Type, short: Type, bits: 8, value: "0 = EAP", about: "0 EAP packet, 1 Start, 2 Logoff"}
  - {name: Packet Body Length, short: Len, bits: 16, about: "Length of the EAP packet that follows"}
  - {name: EAP Code, short: Code, bits: 8, highlight: true, about: "1 Request, 2 Response, 3 Success, 4 Failure"}
  - {name: EAP Identifier, short: Id, bits: 8, about: "Matches a response to its request"}
  - {name: EAP Length, bits: 16, about: "Length of the EAP packet"}
  - {name: EAP Type, short: Type, bits: 8, about: "1 Identity, 25 PEAP, 26 MSCHAPv2"}
```

<details class="deeper"><summary>Going deeper: inside a RADIUS packet, and why every one must be signed</summary>

A RADIUS packet is a 20-byte header (Code, Identifier, Length, and a 16-byte Authenticator) followed by
attributes, each a Type, a Length and a Value (Request for Comments (RFC) 2865). The codes this lab uses:

| Code | Name | Sent by |
|---|---|---|
| 1 | Access-Request | sw1 |
| 11 | Access-Challenge | radius: "here is the next EAP step" |
| 2 | Access-Accept | radius: the user is in |
| 3 | Access-Reject | radius: the user is not |

The attributes that matter here are User-Name (1) and State (24) from RFC 2865, and two from
RFC 3579: EAP-Message (79), which carries the EAP packet (several are concatenated for EAP packets
longer than 253 bytes), and Message-Authenticator (80), a Hash-based Message Authentication Code
(HMAC) using Message Digest 5 (MD5) over the whole packet, keyed with the shared secret. RFC 3579 §3.1 says it MUST
protect every Access-Request, Access-Challenge, Access-Accept and Access-Reject that carries
EAP-Message.

That attribute became urgent in 2024. The Blast-RADIUS attack (CVE-2024-3596) showed that an attacker
in the path between a RADIUS client and server, without knowing the shared secret, could use an MD5
chosen-prefix collision to turn an Access-Reject into an Access-Accept. EAP was largely protected
because its Message-Authenticator can't be forged; other methods were not. The researchers'
recommendation: require Message-Authenticator on all packets now, and move RADIUS inside Transport Layer Security (TLS) (RadSec,
RFC 6614) over time.
</details>

### PEAP: a password inside TLS

This lab's method is **Protected EAP (PEAP)**. It works in two steps:

1. pc1 builds a Transport Layer Security (TLS) tunnel to the RADIUS server, and checks the server's
   certificate.
2. Inside the tunnel, pc1 proves alice's password with the Microsoft Challenge Handshake
   Authentication Protocol version 2 (MSCHAPv2).

The certificate check is what stops a fake access point or a rogue switch from collecting password
proofs. pc1's configuration names the lab's certificate authority (CA), in `ca_cert`, and the
server's name, in `domain_match="radius.lab"`. A supplicant that skips the check will hand its proof
to anyone who asks.

Why wrap EAP in TLS at all? Because plain EAP was never built to protect itself. The PEAP version 2
draft lists what EAP lacked: protection for the user's identity, for the choice of method and for
the success and failure messages. Some methods also lacked mutual authentication and resistance to
dictionary attacks.

Running the whole EAP conversation inside a TLS channel is the draft's answer to those deficiencies
([draft-josefsson-pppext-eap-tls-eap-10 §1](https://datatracker.ietf.org/doc/html/draft-josefsson-pppext-eap-tls-eap-10#section-1)).

The trade-off is that PEAP protects a weak inner method rather than replacing it, so its strength
rests on the certificate check above.

```show
title: Why pc1 checks the server certificate
text: Simulated. A rogue switch tries to collect alice's password proof.
simulate:
  - caption: A rogue device on pc1's cable answers EAPOL itself and starts PEAP with its own certificate.
    send:
      - {from: sw1, to: pc1, label: "PEAP: rogue cert", color: "#c92a2a"}
  - caption: pc1 checks the certificate against the lab's certificate authority (CA) and the name radius.lab. It doesn't match, so pc1 stops before sending anything about alice's password.
    send:
      - {from: pc1, to: sw1, label: "TLS alert", color: "#2b8a3e", drop: "unknown CA: stop"}
  - caption: With the real server, the certificate checks out, the tunnel is built, and only then does MSCHAPv2 run inside it.
    send:
      - {path: [radius, r1, sw1, pc1], label: "PEAP: radius.lab cert", color: "#2b8a3e"}
      - {path: [pc1, sw1, r1, radius], label: "MSCHAPv2 in TLS", color: "#1c7ed6", at: 1.6}
```

<details class="deeper"><summary>Going deeper: how strong PEAP really is, and the alternatives</summary>

PEAP runs in two phases. Phase 1 is a TLS handshake in which the server shows a certificate. Phase 2
runs EAP-MSCHAPv2 inside the encrypted tunnel.

MSCHAPv2 on its own is weak. In August 2012 Microsoft's Security Advisory 2743314 noted that detailed
exploit code had been published for its known cryptographic weaknesses. An attacker who captures a
Microsoft Challenge Handshake Authentication Protocol version 2 (MS-CHAP v2) exchange can recover
the user's credentials. Microsoft's advice was to wrap it in PEAP.
That protection holds only if the supplicant checks the server's certificate; a supplicant that
accepts any certificate hands its MSCHAPv2 exchange to a rogue server, which is exactly the capture
the advisory describes.

Two stronger options exist:

- **EAP-TLS** (RFC 5216, updated for TLS 1.3 by RFC 9190) is certificate-based mutual
  authentication: the server presents a certificate and, when the server asks for one as it normally
  does, so does the device, so there is no password to steal, at the cost of issuing a certificate to every device.
- **TEAP** (Tunnel Extensible Authentication Protocol, RFC 9930, which replaced RFC 7170) builds a TLS tunnel and can run
  several inner methods in sequence, for example authenticating the machine and then the user, each
  bound to the tunnel.

**Who wrote PEAP.** The PEAP version 2 draft of October 2004 is by Ashwin Palekar and Dan Simon of
Microsoft, Joe Salowey, Hao Zhou and Glen Zorn of Cisco, and Simon Josefsson
([draft-josefsson-pppext-eap-tls-eap-10](https://datatracker.ietf.org/doc/html/draft-josefsson-pppext-eap-tls-eap-10)).
The version Windows XP Service Pack 1 implemented, PEAPv0, was documented by Vivek Kamath, Ashwin
Palekar and Mark Wodrich of Microsoft in October 2002
([draft-kamath-pppext-peapv0-00](https://datatracker.ietf.org/doc/html/draft-kamath-pppext-peapv0-00)).
</details>

### Opening a Linux bridge port

On a vendor switch, 802.1X is a port setting. On a Linux bridge, three pieces do the same job:

| Piece | Does |
|---|---|
| `bridge link set dev eth2 learning off locked on` | the port forwards only frames whose source MAC has a static entry on it; EAPOL still reaches the switch itself |
| `hostapd` with its wired driver | the authenticator: talks EAPOL on eth2 and RADIUS to the server |
| an action script run by `hostapd_cli -a` | on `AP-STA-CONNECTED` adds pc1's MAC as a static entry; on `AP-STA-DISCONNECTED` removes it |

hostapd was written for Wi-Fi access points, so it calls an authorized device a station, and labels
the port type "Wireless" in its RADIUS requests. That's cosmetic.

<details class="deeper"><summary>Going deeper: EAPOL and bridges in between</summary>

`01:80:C2:00:00:03` is one of the reserved addresses (`01:80:C2:00:00:00` to `0F`) that IEEE 802.1D
says a bridge must never forward. That keeps EAPOL on one link, between the device and its own
switch port. A Linux bridge drops it too, which breaks labs or virtual machines that put a bridge
between a supplicant and its authenticator. The bridge option `group_fwd_mask 8` (bit 3, for
`…:03`) lets that one address through. In this lab pc1 is wired straight to sw1's port, so nothing
needs it; with a Linux bridge between them, EAPOL fails without it and works with it.

</details>

<details class="deeper"><summary>Going deeper: timers and fallbacks on a real switch</summary>

An authenticator port waits, retries and gives up on fixed timers, and what happens after it gives up
is a design choice. Cisco's Wired 802.1X Deployment Guide documents one vendor's behavior:

- **Timers.** Catalyst switches resend the EAP identity request every `tx-period` (default 30 s) up
  to `max-reauth-req` (default 2) times, so a device with no supplicant is declared "timed out" only
  after about 90 s. After a failed login the port waits a `quiet-period` (default 60 s) before
  trying again. Re-authentication is set per port or per user with the RADIUS Session-Timeout
  attribute.
- **Fallbacks after a timeout.** MAC Authentication Bypass (MAB) sends the device's MAC address to
  RADIUS in place of a login, for printers and cameras with no supplicant; a guest Virtual LAN (VLAN)
  can be used instead.
- **After a failed login.** The port can be put in an optional Auth-Fail VLAN with restricted access.
- **When no RADIUS server answers.** By default 802.1X simply fails and devices are denied. With
  the optional critical-port feature, the port is put in a "critical" VLAN (as soon as the link
  comes up, if the switch already knows the server is down); if that feature has no VLAN set, the
  port fails open into the switch's data VLAN. Already-authenticated devices are not affected.

hostapd, used in this lab, has its own settings and defaults (see `hostapd.conf`). Every fallback
weakens the control a little, so the VLANs it lands devices in deserve their own zone policy.
</details>

## Part 1 — Lock the port

In this Part you lock `sw1`'s port for `pc1` so it forwards nothing until someone logs in. Step through what still gets through:

```show
title: A locked port
text: "A locked port forwards nothing from an unknown source MAC, but the switch itself still hears EAPOL. Run pc1 reaches the server network before and after Task 1 to watch pc1's real pings cross sw1's uplink, then stop."
live: {link: "sw1:eth1", filter: "ICMP", match: "request|reply", after: 0}   # after Task 1 the locked port drops them (Gitea #1513)
start:
  ports:
    sw1:eth2: {text: "open", tone: warn}
simulate:
  - caption: Before Task 1 the port learns any source MAC address. pc1's ping crosses sw1 and r1 to the server network, with nobody asked.
    send:
      - {path: [pc1, sw1, r1, radius], label: "ping", color: "#e8590c"}
  - caption: Task 1 locks eth2 and turns learning off. pc1's MAC address has no static entry, so sw1 drops its frames at the port.
    ports: {sw1:eth2: {text: "locked", tone: ok}}
    send:
      - {from: pc1, to: sw1, label: "ping", color: "#e8590c", drop: "locked: unknown source MAC"}
  - caption: EAPOL isn't forwarded anywhere; it's for sw1 itself. hostapd hears it and can start asking who's there.
    send:
      - {from: pc1, to: sw1, label: "EAPOL-Start", color: "#2b8a3e", pdu: {proto: EAPOL-Start, Source MAC: "02:00:00:00:00:10", Dest MAC: "01:80:c2:00:00:03", EtherType: "0x888E", Version: 1}}
```

**Predict.** Once eth2 is locked, which of pc1's frames still reach something: its ping, its
Address Resolution Protocol (ARP) request for r1, an EAPOL-Start?

**Task 1.** Lock pc1's port and start the authenticator, with the action script that opens and
closes the port:

```bash on:sw1
bridge link set dev eth2 learning off locked on
bridge fdb flush dev eth2 master dynamic
hostapd -d /etc/hostapd/sw1.conf > /var/log/hostapd.log 2>&1 &
sleep 1
hostapd_cli -B -i eth2 -a /etc/hostapd/port-auth.sh
bridge -d link show dev eth2
```

```vendors
junos:
  cmd: show dot1x interface brief
  doc: https://networkingdocs.hpe.com/documentation/en_US/junos9.6/topics/reference/command-summary/show-dot1x-802-1x-ex-series.html
ios-xe:
  cmd: |
    aaa new-model
    aaa authentication dot1x default group radius
    dot1x system-auth-control
    radius server lab-radius
     address ipv4 192.168.20.10
     key lab-radius-secret
    interface gigabitethernet 1/0/2
     switchport mode access
     authentication port-control auto
     dot1x pae authenticator
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9300/software/release/17-18/configuration_guide/sec/b_1718_sec_9300_cg/configuring_ieee_802_1x_port_based_authentication.html
```

`sleep 1` gives hostapd time to create its control socket. Without it, `hostapd_cli` can start
first and fail with `wpa_ctrl_open: No such file or directory`, and then nothing would open the port
after a login. Look at what hostapd was told in `/etc/hostapd/sw1.conf` and
`/etc/hostapd/port-auth.sh` on sw1. Then run **pc1 reaches the server network** in **Tests**.

```text
330: eth2@if329: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
    hairpin off guard off root_block off fastleave off learning off flood on mcast_flood on bcast_flood on mcast_router 1 mcast_to_unicast off neigh_suppress off neigh_vlan_suppress off vlan_tunnel off isolated off locked on mab off mcast_n_groups 0 mcast_max_groups 0
3 packets transmitted, 0 received, 100% packet loss, time 2025ms
```

### What happened

The port is still `state forwarding`: 802.1X doesn't block the port in spanning tree terms. What
changed is `locked on` and `learning off`. Every frame pc1 sends now needs a static entry for its
source MAC on eth2, and `bridge fdb show dev eth2` has none. So the ping and the ARP request die at
the port. Only the EAPOL frame gets through, and only to sw1 itself, where hostapd listens. The
answer to the Predict: only EAPOL.

That's also why `mab off` matters. MAC Authentication Bypass (MAB) is a fallback that opens a port
for a known MAC address without 802.1X, for printers and phones that can't run a supplicant.

```quiz
question: "pc1's port is locked and hostapd is running, but pc1 hasn't logged in. Why can pc1's EAPOL frames still reach hostapd?"
choices:
  - text: "EAPOL goes to sw1 itself, not through the bridge, so the lock on forwarding doesn't stop it"
    correct: true
    why: "The PAE group address is never forwarded by a bridge; the frame is delivered to the switch, where hostapd reads it."
  - text: "pc1's MAC address was learned before the port was locked"
    why: "Learning is off and the dynamic entries were flushed; nothing for pc1 is in the table."
  - text: "The lock only applies to IP packets"
    why: "The lock applies to every frame by source MAC; ARP is dropped too."
```

## Part 2 — Log in

In this Part `alice` logs in on the locked port. Step through the exchange between `pc1`, `sw1` and the RADIUS server:

```show
title: alice logs in
text: Watch the real EAPOL on pc1's link and the RADIUS on r1's server link when you run Task 2, or step through it here.
live: {link: "pc1:eth1", filter: "ether proto 0x888e", label: "EAPOL", color: "#2b8a3e"}
simulate:
  - caption: pc1's supplicant starts and announces itself with EAPOL-Start. sw1 answers with EAP-Request/Identity.
    send:
      - {from: pc1, to: sw1, label: "EAPOL-Start", color: "#2b8a3e", pdu: {proto: EAPOL-Start, Source MAC: "02:00:00:00:00:10", Dest MAC: "01:80:c2:00:00:03", EtherType: "0x888E", Version: 1}}
      - {from: sw1, to: pc1, label: "EAP-Req/Identity", color: "#1c7ed6", at: 0.8, pdu: {proto: EAP-Request/Identity, EAPOL version: 2, EAP Id: 1, Dest MAC: "01:80:c2:00:00:03"}}
  - caption: pc1 answers "alice". sw1 can't judge that, so it wraps the EAP message in a RADIUS Access-Request to the server.
    send:
      - {from: pc1, to: sw1, label: "EAP-Resp: alice", color: "#2b8a3e", pdu: {proto: EAP-Response/Identity, EAP Id: 1, Identity: alice, Source MAC: "02:00:00:00:00:10"}}
      - {path: [sw1, r1, radius], label: "Access-Request", color: "#e8590c", at: 0.8, pdu: {proto: RADIUS Access-Request, Source: "192.168.10.2:41218", Destination: "192.168.20.10:1812", Id: "0x00", User-Name: alice, Calling-Station: 02-00-00-00-00-10, NAS-Identifier: sw1, EAP-Message: Response/Identity}}
  - caption: Seven rounds of Access-Challenge and Access-Request carry the TLS handshake, the server's certificate, and the MSCHAPv2 proof inside the tunnel.
    send:
      - {path: [radius, r1, sw1, pc1], label: "Challenge: TLS", color: "#e8590c", pdu: {proto: RADIUS Access-Challenge, Id: "0x01", EAP-Message: "Request, PEAP (25)", State: set by the server}}
      - {path: [pc1, sw1, r1, radius], label: "Request: TLS", color: "#2b8a3e", at: 1.6}
  - caption: The server is satisfied. Access-Accept carries EAP-Success; sw1 passes it to pc1, and the action script adds pc1's MAC as a static entry.
    ports: {sw1:eth2: {text: "02:…:10 static", tone: ok}}
    send:
      - {path: [radius, r1, sw1], label: "Access-Accept", color: "#2b8a3e", pdu: {proto: RADIUS Access-Accept, Id: "0x07", User-Name: alice, EAP-Message: "Success, id 8", MS-MPPE keys: 2 vendor attributes}}
      - {from: sw1, to: pc1, label: "EAP-Success", color: "#2b8a3e", at: 1.4, pdu: {proto: EAP-Success, EAP Id: 8, Dest MAC: "01:80:c2:00:00:03"}}
  - caption: pc1's ping now matches a static entry on eth2 and crosses the switch.
    send:
      - {path: [pc1, sw1, r1, radius], label: "ping", color: "#e8590c"}
```

```show
title: alice's login, three parties
text: "Step through Task 2's captures: EAPOL between pc1 and sw1 on eth2, RADIUS between sw1 and the server."
simplifies: "r1, which routes the RADIUS packets, is left out. The seven middle rounds (the TLS handshake and the MSCHAPv2 proof inside it) are drawn as one exchange each way; the login took 18 EAPOL frames and 16 RADIUS packets in all."
scene:
  type: ladder
  from: "security-access-control-dot1x, Task 2 captures on sw1 eth2 and r1 eth2"
  parties: [{pc1: "pc1 · asks to join"}, {sw1: "sw1 · port guard"}, {radius: "radius · decides"}]
simulate:
  - caption: "pc1's login client (the supplicant) starts and announces itself to the 802.1X group address. sw1, the port guard (the authenticator), asks who is there: EAP-Request/Identity."
    send:
      - {from: pc1, to: sw1, label: "I want in (EAPOL-Start)", pdu: {proto: EAPOL-Start, Source MAC: "02:00:00:00:00:10", Dest MAC: "01:80:c2:00:00:03", Version: "1"}}
      - {from: sw1, to: pc1, label: "who are you? (EAP-Request/Identity)", at: 0.8}
  - caption: "pc1 answers alice. sw1 can't judge that, so it wraps the EAP message in a RADIUS Access-Request, id 0x00, with pc1's MAC as the Calling-Station-Id."
    send:
      - {from: pc1, to: sw1, label: "I am alice (EAP-Response/Identity)"}
      - from: sw1
        to: radius
        label: "is alice allowed? (Access-Request 0x00)"
        at: 0.8
        pdu: {proto: RADIUS Access-Request, Source: "192.168.10.2:41218", Destination: "192.168.20.10:1812", User-Name: alice, NAS-Identifier: sw1, Calling-Station: 02-00-00-00-00-10}
        new: [User-Name]
  - caption: "Seven rounds of Access-Challenge and Access-Request carry PEAP: the TLS handshake, with the server's certificate chain in one EAP packet of about 996 bytes, then the MSCHAPv2 proof inside the tunnel. sw1 only relays."
    send:
      - {from: radius, to: sw1, label: "prove it ×7 (Access-Challenge, TLS)"}
      - {from: sw1, to: pc1, label: "server asks (EAP-Request, PEAP)", at: 0.5}
      - {from: pc1, to: sw1, label: "pc1 answers (EAP-Response, PEAP)", at: 1.0}
      - {from: sw1, to: radius, label: "answer relayed ×7 (Access-Request)", at: 1.5}
  - caption: "The server is satisfied: Access-Accept, id 0x07, carries EAP-Success and two Microsoft key attributes. radius.log: Login OK: [alice]. sw1 passes EAP-Success on to pc1."
    send:
      - from: radius
        to: sw1
        label: "yes, let her in (Access-Accept 0x07)"
        pdu: {proto: RADIUS Access-Accept, User-Name: alice, Vendor-Specific: "Microsoft (311)", EAP-Message: "Success (3), id 8"}
      - {from: sw1, to: pc1, label: "you're in (EAP-Success)", at: 0.8}
  - caption: "sw1 logs CTRL-EVENT-EAP-SUCCESS2 and AP-STA-CONNECTED for 02:00:00:00:00:10. The action script adds pc1's MAC as a static entry on eth2, and pc1's supplicant says Authorized, EAP-PEAP, MSCHAPV2."
    mark: {sw1: "port open for 02:…:10", pc1: Authorized}
```

**Predict.** How many RADIUS packets will one PEAP login take: two (request, accept), or more?

**Task 2.** Start pc1's supplicant with its wired configuration (`/etc/wpa_supplicant/wired.conf`):

```bash on:pc1
wpa_supplicant -B -D wired -i eth1 -c /etc/wpa_supplicant/wired.conf
sleep 2
wpa_cli -i eth1 status
```

```text
Supplicant PAE state=AUTHENTICATED
suppPortStatus=Authorized
EAP state=SUCCESS
selectedMethod=25 (EAP-PEAP)
eap_tls_version=TLSv1.2
EAP TLS cipher=ECDHE-ECDSA-AES256-GCM-SHA384
EAP-PEAPv0 Phase2 method=MSCHAPV2
```

To see the frames yourself, start a capture on sw1 (`timeout 15 tcpdump -lni eth2 -e ether proto
0x888e`) and on r1 (`timeout 15 tcpdump -lni eth2 -v udp port 1812`) before you start the
supplicant. On eth2 of sw1, the first three frames, then the one carrying the server's certificate and the final EAP-Success:

```text
04:44:24.819719 02:00:00:00:00:10 > 01:80:c2:00:00:03, ethertype EAPOL (0x888e), length 18: EAPOL start (1) v1, len 0
04:44:24.819950 aa:c1:ab:78:59:3d > 01:80:c2:00:00:03, ethertype EAPOL (0x888e), length 23: EAP packet (0) v2, len 5
04:44:24.820033 02:00:00:00:00:10 > 01:80:c2:00:00:03, ethertype EAPOL (0x888e), length 28: EAP packet (0) v1, len 10
04:44:24.822267 aa:c1:ab:78:59:3d > 01:80:c2:00:00:03, ethertype EAPOL (0x888e), length 1014: EAP packet (0) v2, len 996
04:44:24.824546 aa:c1:ab:78:59:3d > 01:80:c2:00:00:03, ethertype EAPOL (0x888e), length 22: EAP packet (0) v2, len 4
```

The first and last RADIUS packets on r1:

```text
    192.168.10.2.41218 > 192.168.20.10.1812: RADIUS, length: 166
	Access-Request (1), id: 0x00, Authenticator: 65eccb040b3e8a4737cff83fa7bc939b
	  User-Name Attribute (1), length: 7, Value: alice
	  NAS-Identifier Attribute (32), length: 5, Value: sw1
	  Calling-Station-Id Attribute (31), length: 19, Value: 02-00-00-00-00-10
	  EAP-Message Attribute (79), length: 12, Value: Response (2), id 1, len 10
		 Type Identity (1), Identity: alice
    192.168.20.10.1812 > 192.168.10.2.41218: RADIUS, length: 173
	Access-Accept (2), id: 0x07, Authenticator: baf9555e7ca13ab671cc6d56c7eb7df8
	  User-Name Attribute (1), length: 7, Value: alice
	  Vendor-Specific Attribute (26), length: 58, Value: Vendor: Microsoft (311)
	  EAP-Message Attribute (79), length: 6, Value: Success (3), id 8, len 4
```

And the result on sw1 and radius:

```text
04:44:24 eth2 CTRL-EVENT-EAP-SUCCESS2 02:00:00:00:00:10
04:44:24 eth2 AP-STA-CONNECTED 02:00:00:00:00:10
02:00:00:00:00:10 master br0 static
Mon Dec  7 04:44:24 2026 : Auth: (7) Login OK: [alice] (from client sw1 port 0 cli 02-00-00-00-00-10)
```

### What happened

One login took 18 EAPOL frames and 16 RADIUS packets. The RADIUS ids run from `0x00` to `0x07`:
eight Access-Requests, answered by seven Access-Challenges and one Access-Accept. The answer to the
Predict: many more than two.

Most of the packets carry the TLS handshake. The EAP packet of about 996 bytes (a frame of about
1014) is the server's certificate chain. Its size varies by a byte or two between logins, because
the length of an Elliptic Curve Digital Signature Algorithm (ECDSA) signature varies.

Three details are worth a second look:

- **The Calling-Station-Id is pc1's MAC address.** That's what the server logs (`cli
  02-00-00-00-00-10`) and what the switch opens the port for.
- **The Access-Accept carries two Microsoft Vendor-Specific attributes.** They're the keys PEAP
  derived, encrypted with the shared secret (Microsoft's key attributes, Request for Comments (RFC)
  2548). Wi-Fi uses them to encrypt the radio link. A wired port has no use for them, unless it runs
  Media Access Control security (MACsec), the last lab of this series.
- **Nothing in the RADIUS packets shows alice's password**, and the switch never sees it either: it's
  inside TLS between pc1 and the server.

Then sw1 did what the server said: `AP-STA-CONNECTED` ran the action script, which added
`02:00:00:00:00:10` as a static entry on eth2, and pc1's ping now matches it.

```quiz
question: "Which device decides whether alice's password is right?"
choices:
  - text: "radius, the authentication server; sw1 only carries EAP between pc1 and it"
    correct: true
    why: "The authenticator relays EAP inside RADIUS and acts on the answer; it never sees the password."
  - text: "sw1, after the RADIUS server sends it the stored password"
    why: "RADIUS never sends a stored password to the switch; it sends Accept or Reject."
  - text: "pc1, by checking the server's certificate"
    why: "pc1 checks the server's identity with the certificate, which protects the password; the server checks alice."
```

```quiz
question: "After the Access-Accept, an attacker plugs a hub between pc1 and sw1 and sends frames with pc1's source MAC address. What happens?"
choices:
  - text: "They're forwarded: the port is open for that MAC address, whoever sends the frame"
    correct: true
    why: "802.1X authorizes a MAC address on a port, not each frame; MACsec is what ties each frame to the key."
  - text: "They're dropped, because the attacker didn't log in"
    why: "The switch has no way to tell the attacker's frames from pc1's: they carry the same source MAC."
  - text: "sw1 asks the attacker to log in again"
    why: "sw1 only sees an authorized source MAC; nothing triggers a new login."
```

## Summary

- 802.1X has three roles: the supplicant on the device, the authenticator on the switch port and the
  authentication server.
- The switch never checks a password. It passes the conversation through, so new login methods need no
  change on the switch. The cost is that nobody logs in when the server is unreachable.
- EAP is the conversation. EAPOL carries it on the access link and RADIUS carries it between the
  switch and the server.
- PEAP runs a weak password method inside a TLS tunnel. Its strength rests on the supplicant checking
  the server's certificate.
- You locked a bridge port so that only frames from a known source address pass. EAPOL still reached
  the switch, because it is addressed to the switch itself.
- You logged alice in and saw 18 EAPOL frames and 16 RADIUS packets, then the action script open the
  port for pc1's address.
- 802.1X authorizes a MAC address on a port, not each frame. Anyone who can copy the address on that
  port gets through.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Supplicant | the software on the device that asks to get in | Three roles, two protocols |
| Authenticator | the switch port that asks, and that opens or stays closed | Three roles, two protocols |
| Authentication server | the RADIUS server that decides | Three roles, two protocols |
| EAP | a framework of requests and responses that can carry many login methods | Three roles, two protocols |
| EAPOL | EAP in Ethernet frames, on the link between device and switch | Three roles, two protocols |
| RADIUS | the protocol that carries EAP between the switch and the server, signed with a shared secret | Three roles, two protocols |
| NAS | RADIUS's name for the device that asks on a user's behalf, here sw1 | Three roles, two protocols |
| PEAP | an EAP method that builds a TLS tunnel first and proves the password inside it | PEAP: a password inside TLS |
| MSCHAPv2 | the password proof that runs inside PEAP's tunnel | PEAP: a password inside TLS |
| Locked port | a bridge port that forwards only frames whose source address has a static entry on it | Opening a Linux bridge port |
| MAB | a fallback that opens a port for a known MAC address without 802.1X | Part 1 — Lock the port |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check security-access-control-dot1x
```

## Security lens

- 802.1X authorizes a MAC address on a port. Anyone who can sit between the device and the port
  (a hub, a small switch, a bridged laptop) can piggyback on the session. MACsec, keyed from the
  802.1X login, closes that gap.
- Supplicants that don't check the server certificate send their password proof to any
  authenticator. Push the certificate authority and the server name to every device.
- MAB for printers and phones opens a port for a MAC address anyone can copy.
  Put those devices in a zone of their own, with default deny.

## Further consideration

1. A meeting room has one wall socket and a small unmanaged switch with three laptops on it. What
   does 802.1X on the wall socket's switch port authorize, and what would you change?
2. The RADIUS server is unreachable for ten minutes. What should happen to ports that are already
   open, and to new logins? What do the vendor switches call that fallback?
3. A printer can't run a supplicant. Would you give its port MAB, a fixed port in a printer-only
   Virtual Local Area Network (VLAN), or both? What can an attacker who unplugs the printer do in each case?

## Reference

- [IEEE 802.1X-2020: Port-Based Network Access Control](https://standards.ieee.org/ieee/802.1X/7345/): roles, EAPOL, PAE group address (Concepts)
- [RFC 3748: Extensible Authentication Protocol (EAP)](https://www.rfc-editor.org/rfc/rfc3748.html): EAP packet format and codes (Concepts)
- [RFC 3579: RADIUS Support for EAP](https://www.rfc-editor.org/rfc/rfc3579.html): EAP-Message and Message-Authenticator attributes (Part 2)
- [RFC 3580: IEEE 802.1X RADIUS Usage Guidelines](https://www.rfc-editor.org/rfc/rfc3580.html): Calling-Station-Id, NAS-Port-Type (Part 2)
- [hostapd.conf](https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf): `driver=wired`, `ieee8021x`, `use_pae_group_addr` (Part 1)
- [bridge(8)](https://man7.org/linux/man-pages/man8/bridge.8.html): `locked`, `learning`, `mab` (Part 1)
- [RFC 2865 §3, §5](https://www.rfc-editor.org/rfc/rfc2865.html): RADIUS packet format, codes, User-Name and State (fold)
- [RFC 2865 §11, Acknowledgements](https://www.rfc-editor.org/rfc/rfc2865.html#section-11): Steve Willens and the PortMaster Network Access Servers (Introduction)
- [RFC 2058](https://www.rfc-editor.org/rfc/rfc2058.html), Rigney, Rubens, Simpson and Willens, January 1997: the first RADIUS RFC (Introduction)
- [Wikipedia: RADIUS](https://en.wikipedia.org/wiki/RADIUS#History), History: Merit Network's 1991 request for proposal and Livingston Enterprises (Introduction)
- [Wikipedia: IEEE 802.1X](https://en.wikipedia.org/wiki/IEEE_802.1X): 802.1X-2001 on wired LANs, 802.1X-2004 for 802.11 (Introduction)
- [RFC 3748 §1](https://www.rfc-editor.org/rfc/rfc3748.html#section-1): EAP's pass-through authenticator and back-end server (Concepts)
- [draft-josefsson-pppext-eap-tls-eap-10, Protected EAP Protocol (PEAP) Version 2](https://datatracker.ietf.org/doc/html/draft-josefsson-pppext-eap-tls-eap-10), Palekar, Simon, Salowey, Zhou, Zorn and Josefsson, October 2004: §1, EAP's weaknesses and what wrapping it in TLS buys (Concepts, fold)
- [draft-kamath-pppext-peapv0-00, Microsoft's PEAP version 0](https://datatracker.ietf.org/doc/html/draft-kamath-pppext-peapv0-00), Kamath, Palekar and Wodrich, October 2002: the Windows XP SP1 implementation (fold)
- [RFC 2284: PPP Extensible Authentication Protocol (EAP)](https://www.rfc-editor.org/rfc/rfc2284.html), Blunk and Vollbrecht, March 1998: EAP's first RFC, for PPP (Introduction)
- [Blast-RADIUS (CVE-2024-3596)](https://www.blastradius.fail/): forged Access-Accept without Message-Authenticator (fold)
- [RFC 6614](https://www.rfc-editor.org/rfc/rfc6614.html): RADIUS over TLS (fold)
- [Microsoft Security Advisory 2743314](https://learn.microsoft.com/en-us/security-updates/securityadvisories/2012/2743314): MS-CHAP v2 weaknesses, PEAP as mitigation (fold)
- [Cisco: Wired 802.1X Deployment Guide](https://www.cisco.com/c/en/us/td/docs/solutions/Enterprise/Security/TrustSec_1-99/Dot1X_Deployment/Dot1x_Dep_Guide.html): Catalyst timers, MAB, guest, Auth-Fail and critical VLANs (fold)
- [RFC 5216](https://www.rfc-editor.org/rfc/rfc5216.html), [RFC 9190](https://www.rfc-editor.org/rfc/rfc9190.html), [RFC 9930](https://www.rfc-editor.org/rfc/rfc9930.html): EAP-TLS, EAP-TLS 1.3, TEAP (obsoletes RFC 7170) (fold)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): bridge `group_fwd_mask` (Concepts)
