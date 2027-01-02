# IPsec through NAT

## Introduction

**What this lab builds.** Staff who work from home sit behind a Network Address Translation (NAT) router, which
shares one public address among every device in the house. Internet Protocol security (IPsec) packets don't
survive that rewrite unaided: the Encapsulating Security Payload (ESP) has no port numbers for the router to
translate ("Why plain ESP breaks behind a NAT" below explains). In this lab a home office connects to the head
office through such a router, and you watch the Internet Key Exchange version 2 (IKEv2) notice the NAT and
change how it carries the encrypted packets.

**Where it came from.** The module's first lesson, `wan-primer`, and the reading `wan-reading-ipsec-ike` tell
how Virtual Private Networks (VPNs) and IPsec came about. IPsec's trouble with NAT was written down before it was fixed. In March 2004 B. Aboba and W. Dixon of Microsoft called it "a major barrier" to deploying IPsec and listed what goes wrong ([Request for Comments (RFC) 3715 abstract](https://www.rfc-editor.org/rfc/rfc3715.html)). RFC 3948, the User Datagram Protocol (UDP) encapsulation this lab uses, followed in January 2005, written by authors from F-Secure, Microsoft, Cisco and Nortel ([RFC 3948](https://www.rfc-editor.org/rfc/rfc3948.html)).

**Where it's used today.** NAT traversal is a standard feature of cloud VPNs: Amazon Web Services (AWS) lists
it among the features of its Site-to-Site VPN ([AWS](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPC_VPN.html)).

**Where this lab fits.** This is the third of four labs in the IPsec series of the Wide Area Network (WAN) and
VPNs module. The `hq`–`branch` tunnel of `site-to-site` and `route-based-bgp` stays up beside the new one, and
`rekey-dpd` comes next.

## Before you start

- `wan-ipsec-route-based-bgp`: the Internet Key Exchange version 2 (IKEv2) configuration this lab builds on, and the tunnel that stays up beside the new one.
- The first lab of this series, the policy-based tunnel: the two IKEv2 exchanges, child security associations, traffic selectors and pre-shared keys. This lab's new tunnel is policy-based again.
- `services-nat`: source Network Address Translation (NAT), port translation, and the connection tracking table.

## Scenario

An engineer works from home. Their home-office gateway `home` sits behind `nat`, an ordinary broadband router that does NAT. Every device at home shares the one public address `192.0.2.2`. In this lab you connect `home` to the head office (`hq`) with Internet Protocol Security (IPsec). You watch IKEv2 notice the NAT and change how it carries the encrypted packets.

| Node | Role | Addresses |
|---|---|---|
| `home` | home-office Virtual Private Network (VPN) gateway | `eth1` `192.168.1.2/24` (private), home Local Area Network (LAN) `lan0` `10.3.0.1/24` |
| `nat` | home broadband router | `eth1` `192.168.1.1/24`, `eth2` `192.0.2.2/30` (public), masquerades everything leaving `eth2` (rewrites its source to the router's own address) |
| `hq` | head-office VPN gateway | `198.51.100.2` (public), headquarters (HQ) LAN `10.1.0.0/24` |

The `hq`–`branch` tunnel from the earlier labs stays up; this lab adds a second, independent tunnel.

## Concepts for this lab

### What a NAT router does to a packet

When `home` sends a packet with source `192.168.1.2`, `nat` rewrites the source address to `192.0.2.2`. It remembers the mapping in its connection tracking table, so it can rewrite replies on the way back. For the Transmission Control Protocol (TCP) and the User Datagram Protocol (UDP), it keys that table on the **ports** too. That is how many devices share one address: if two of them use the same source port, `nat` changes one of them (port translation).

### Why plain ESP breaks behind a NAT

The Encapsulating Security Payload (ESP) is IP protocol 50. It has no ports, only a Security Parameter Index (SPI), so:

- a NAT router that translates ports has nothing to translate. With two home devices talking to the same gateway, it can't tell their replies apart;
- some routers drop protocol 50, or translate only its addresses ([Request for Comments (RFC) 3715 §2.2](https://www.rfc-editor.org/rfc/rfc3715.html#section-2.2)).

This hurt, because remote access was one of IPsec's main uses, and homes and hotels were full of NAT routers. The two points above are both on the list of known incompatibilities ([Request for Comments (RFC) 3715 §2](https://www.rfc-editor.org/rfc/rfc3715.html#section-2)).

The fix is **NAT traversal (NAT-T)**, defined in Request for Comments (RFC) 3948: wrap each ESP packet in a UDP header, port 4500 to port 4500. Now it looks like any other UDP flow, and every NAT knows how to handle that.

Why this fix, and not better NAT routers? The requirements ruled that out. A solution had to work with the NAT routers already installed and change only the hosts. Waiting for every router to be upgraded would have taken about as long as moving to IPv6, which would remove the need for NAT anyway. It also had to let a firewall administrator write one simple, fixed rule ([RFC 3715 §3](https://www.rfc-editor.org/rfc/rfc3715.html#section-3)).

UDP encapsulation meets all of that. The price, in the lesson's own summary, is 8 more bytes in every packet, regular keepalives, and a workaround that has to stay in the protocol for as long as NAT does. The authors of IKEv2 call the encoding slightly less efficient, but easier for NATs to process ([RFC 7296 §2.23](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.23)).

```figure
type: stack
title: A ping from 10.3.0.1 to pc1, as it leaves nat (ESP in UDP)
layers:
  - {name: Outer IPv4, bytes: 20, note: "192.0.2.2 → 198.51.100.2, after NAT"}
  - {name: UDP, bytes: 8, note: "port 4500 → 4500", highlight: true}
  - {name: ESP header, bytes: 8, note: "SPI, sequence number"}
  - {name: Encrypted inner packet, bytes: var, note: "10.3.0.1 → 10.1.0.10", group: "encrypted"}
  - {name: ICV, bytes: 16}
```

```figure
type: header
title: UDP-encapsulated ESP
note: "Layout from RFC 3948 section 2.1."
fields:
  - {name: Source Port, bits: 16, value: 4500, about: "Port the NAT can translate"}
  - {name: Destination Port, bits: 16, value: 4500, highlight: true, about: "IKE and ESP share port 4500"}
  - {name: Length, bits: 16}
  - {name: Checksum, bits: 16, value: 0, about: "Zero: ESP has its own integrity check"}
  - {name: Security Parameter Index, short: SPI, bits: 32, about: "Never zero, so it can't be mistaken for an IKE packet"}
  - {name: Sequence Number, bits: 32}
```

IKE itself moves to port 4500 as well. To share the port, IKE packets on 4500 start with four zero bytes, the "non-ESP marker". An SPI is never zero, so the receiver can tell the two apart.

Why share one port instead of giving ESP its own? RFC 3948 names three gains: one mapping in the NAT to keep alive instead of two, one port to open in firewalls, and an easier implementation ([RFC 3948 §1](https://www.rfc-editor.org/rfc/rfc3948.html#section-1)).

And why leave port 500? Some NAT routers tried to help IPsec. They recognized port 500 and left it untranslated, or looked inside the IKE messages to guess which device a reply was for.

That help broke as soon as a second device wanted the same gateway, or when keys were renewed ([RFC 3715 §2.3](https://www.rfc-editor.org/rfc/rfc3715.html#section-2.3)). So the designers moved IKE away from port 500 as soon as possible, to avoid any special treatment by such NATs ([RFC 3947 §4](https://www.rfc-editor.org/rfc/rfc3947.html#section-4)).

### How IKEv2 detects a NAT

In IKE_SA_INIT each side sends two notifications: `NAT_DETECTION_SOURCE_IP` and `NAT_DETECTION_DESTINATION_IP`. Each holds a Secure Hash Algorithm 1 (SHA-1) hash of the SPIs, the IP address and the port, **as the sender sees them**. The receiver hashes what actually arrived. If the hash of the source doesn't match, someone rewrote the source on the way: the peer is behind a NAT.

Why ask at all, instead of always wrapping? The lesson's own reasoning: wrapping costs bytes, and a tunnel without a NAT doesn't need it. The comparison also shows *which* side the NAT is on. That matters because the keepalives have to come from the side behind it ([RFC 3947 §3.2](https://www.rfc-editor.org/rfc/rfc3947.html#section-3.2)). The NAT itself needs to know nothing about any of this.

```mermaid
sequenceDiagram
  participant home
  participant nat
  participant hq
  home->>nat: IKE_SA_INIT from 192.168.1.2:500, NATD_S = hash(192.168.1.2:500)
  nat->>hq: same packet, now from 192.0.2.2:500
  Note over hq: hash(192.0.2.2:500) ≠ NATD_S → peer behind NAT
  hq->>home: IKE_SA_INIT response (via nat)
  home->>hq: IKE_AUTH on port 4500, ESP will be UDP-wrapped
```

<details class="deeper"><summary>Going deeper: the NAT detection hashes, and what each side does with them</summary>

Each notification carries a 20-byte SHA-1 digest of four values glued together (RFC 7296 §2.23):

`SHA-1( initiator IKE SPI | responder IKE SPI | IP address | port )`

In the very first request the responder's SPI is still all zeros. So for the source, `home` hashes `c00c6517fc9f94dc`, eight zero bytes, `192.168.1.2` and `500`. For the destination it hashes the same SPIs with `198.51.100.2` and `500`. Including the SPIs makes each hash different in every negotiation. The original IKEv1 version of this check gives the reason: nobody can compute a table of hashes for likely addresses in advance ([RFC 3947 §3.2](https://www.rfc-editor.org/rfc/rfc3947.html#section-3.2)).

The receiver compares two things, and each mismatch means something different:

| Mismatch | Conclusion | Effect |
|---|---|---|
| `NAT_DETECTION_SOURCE_IP` ≠ hash of the source it saw | the *peer* is behind a NAT | `hq` logs "remote host is behind NAT" and should allow the peer's address to change (RFC 7296 §2.23) |
| `NAT_DETECTION_DESTINATION_IP` ≠ hash of its own address | *this* side is behind a NAT | `home` should start sending NAT keepalives (RFC 7296 §2.23) |

Once a NAT is detected, both sides must use UDP encapsulation for ESP and send from port 4500 (RFC 7296 §2.23). The side behind the NAT is the one that must keep the mapping open, which is why `home` sends keepalives. `hq` knows the peer is behind a NAT, so it may update the peer's address from later authenticated packets. That is how a tunnel can survive a NAT rebinding, when the NAT gives the same flow a new address or port.

**Three kinds of packet on port 4500, told apart by their first bytes** (RFC 3948 §2):

| First bytes | Packet |
|---|---|
| a single byte `0xFF`, nothing else | NAT-keepalive; the receiver should ignore it (§2.3) |
| four zero bytes (the non-ESP marker), then the IKE header | IKE message |
| any non-zero 4 bytes | ESP: those bytes are the SPI, which must never be zero (§2.1) |

On Linux the kernel does the ESP-in-UDP work. In Part 2, `ip xfrm state` shows `encap type espinudp`: the encapsulation type the kernel defines as `UDP_ENCAP_ESPINUDP` (`include/uapi/linux/udp.h`).

</details>

### Keepalives

A NAT forgets a UDP mapping after an idle time set by the device. Linux connection tracking, for example, uses 30 s, or 120 s once it has detected a stream. If the tunnel is quiet for longer, `hq`'s next packet arrives at `nat` with no mapping and is dropped. So the side behind the NAT sends a tiny **NAT-T keepalive**, a single byte `0xFF` on port 4500. strongSwan sends one every 20 seconds by default, just to keep the mapping alive.

Twenty seconds is also the default that RFC 3948 suggests, and only when nothing else has been sent to the peer in that time ([RFC 3948 §4](https://www.rfc-editor.org/rfc/rfc3948.html#section-4)). The rules for NAT routers say a UDP mapping must live for at least two minutes, and recommend five ([RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.3)). Linux's 30 seconds for a mapping without a detected stream shows why VPN software doesn't count on it.

The cost is small on a wired line. On a phone, one way to see it is a device that must wake up three times a minute to say nothing.

A keepalive says nothing about the *peer*. The receiver ignores it and sends no answer, and RFC 3948 forbids using it to decide whether the connection is alive. That job belongs to dead peer detection, which the next lab turns on.

<details class="deeper"><summary>Going deeper: NAT-T in production</summary>

- **Overhead and Maximum Transmission Unit (MTU).** The UDP header adds 8 bytes to every ESP packet, on top of ESP's own overhead. Packets that just fitted without a NAT may no longer fit when a user moves behind one.
- **Checksum.** The IPv4 UDP checksum should be sent as zero (RFC 3948 §2.1); ESP's integrity check protects the payload. In tunnel mode the inner packet is untouched by the NAT. Transport mode is harder. The NAT changed addresses that the inner TCP or UDP checksum covers. So the receiver has to correct the checksum, compute it again, or skip the check, since ESP has already verified the packet (RFC 3948 §3.1.2).
- **Mapping timeouts.** Linux connection tracking's defaults are `nf_conntrack_udp_timeout` = 30 s and `nf_conntrack_udp_timeout_stream` = 120 s (the values this lab's virtual machine runs with). Other NAT devices use their own values. The keepalive interval must be shorter than the shortest timeout on the path. strongSwan's `charon.keep_alive` (default 20 s) sets it.
- **Forcing it.** Some networks pass UDP but drop protocol 50 even with no NAT in sight. strongSwan's `encap = yes` enforces UDP encapsulation by manipulating the NAT detection payloads, so both sides use UDP 4500 anyway.
- **When UDP is blocked too.** Some public hotspots let only web-like traffic out. For them, RFC 9329 defines IKE and ESP inside a TCP connection. It is meant for when the direct and UDP forms are unavailable, because it performs worse than they do ([RFC 9329 §1](https://www.rfc-editor.org/rfc/rfc9329.html#section-1)).
- **Two homes with the same addresses.** Private ranges repeat, so two engineers may both use the same home subnet. The gateway then has two tunnels that lead to one address and can't tell which is meant. RFC 3948 recommends giving each remote user a unique inside address ([RFC 3948 §5.1](https://www.rfc-editor.org/rfc/rfc3948.html#section-5.1)). This lab avoids it by giving the home office a LAN range of its own.

</details>

### Who can start the tunnel

`hq` can't send the first packet to `home`. It doesn't know which public address `home` will appear behind, and `nat` would drop an unsolicited packet anyway. So `home` is the **initiator** and `hq` the **responder**. The responder accepts a peer from any address (`remote_addrs = %any`) and recognizes it by its identity, `home.example.net`.

Giving up the address as proof of identity is more than a convenience. With an address as the identity, the NAT would change the packet's address but not the name inside it, and the two would no longer match. RFC 3715 therefore points to names, such as a user or host name ([RFC 3715 §2.1](https://www.rfc-editor.org/rfc/rfc3715.html#section-2.1)). The cost is that the gateway must answer strangers, at least for the first exchange. The Security lens comes back to that.

## Part 1: hq waits for the home office

The home office has no fixed public address, so `hq` must accept it from wherever it appears, and still keep strangers out:

```show
title: A responder that accepts any address
text: Step through what hq will do with the home office once Task 1 is loaded.
simulate:
  - caption: hq loads the home connection and waits. With remote_addrs = %any it does not know, or care, which address the home office will come from.
    ports: {hq:eth2: {text: "home: %any", tone: info}}
  - caption: home's IKE_SA_INIT leaves with source address 192.168.1.2. nat rewrites it to its own public address, 192.0.2.2, on the way out.
    send:
      - {path: [home, nat, isp, hq], label: "IKE_SA_INIT", color: "#1c7ed6"}
  - caption: hq answers. Any address may get this far; nothing secret has been shown yet.
    send:
      - {path: [hq, isp, nat, home], label: "IKE_SA_INIT resp", color: "#1c7ed6"}
  - caption: In IKE_AUTH the home office claims the identity home.example.net and proves it knows that identity's pre-shared key (PSK). A peer that proves it with any other key is refused here.
    send:
      - {path: [home, nat, isp, hq], label: "IKE_AUTH (wrong key)", color: "#c92a2a", drop: "AUTH failed"}
  - caption: With the right key, hq accepts and installs the child SA. The identity and key, not the address, decided.
    send:
      - {path: [home, nat, isp, hq], label: "IKE_AUTH", color: "#1c7ed6", pdu: {proto: "IKE_AUTH request", IDi: "home.example.net", Auth: "PSK", TSi: "10.3.0.0/24", TSr: "10.1.0.0/24"}}
    ports: {hq:eth2: {text: "home: up", tone: ok}}
```

**Predict.** The card shows what keeps strangers out once the home office calls. After you load the connection, will `hq` build a tunnel to `home` straight away, or wait?

**Task 1.** On `hq`, add a responder connection for the home office: any remote address, a policy-based child Security Association (SA) for `10.1.0.0/24` to `10.3.0.0/24`, and its own pre-shared key (a `secrets` section in a second file is merged with the first).

```bash on:hq
cat > /etc/swanctl/conf.d/home.conf <<'CONF'
connections {
  home {
    version = 2
    local_addrs = 198.51.100.2
    remote_addrs = %any
    proposals = aes256gcm16-prfsha256-ecp256
    local {
      auth = psk
      id = hq.example.net
    }
    remote {
      auth = psk
      id = home.example.net
    }
    children {
      home-lan {
        local_ts = 10.1.0.0/24
        remote_ts = 10.3.0.0/24
        esp_proposals = aes256gcm16-ecp256
      }
    }
  }
}
secrets {
  ike-home {
    id-1 = hq.example.net
    id-2 = home.example.net
    secret = "lab-only-psk-hq-home"
  }
}
CONF
swanctl --load-all
swanctl --list-conns
```

```text
branch-vti: IKEv2, no reauthentication, rekeying every 14400s
  local:  198.51.100.2
  remote: 203.0.113.2
  local pre-shared key authentication:
    id: hq.example.net
  remote pre-shared key authentication:
    id: branch.example.net
  any: TUNNEL, rekeying every 3600s
    local:  0.0.0.0/0
    remote: 0.0.0.0/0
home: IKEv2, no reauthentication, rekeying every 14400s
  local:  198.51.100.2
  remote: %any
  local pre-shared key authentication:
    id: hq.example.net
  remote pre-shared key authentication:
    id: home.example.net
  home-lan: TUNNEL, rekeying every 3600s
    local:  10.1.0.0/24
    remote: 10.3.0.0/24
```

### What happened

`branch-vti` from the last lab is still there; `home` is new. It is loaded but idle: with no `start_action`, `hq` only answers.

What keeps strangers out is the identity and the key. Anyone can send IKE_SA_INIT. But only a peer that proves it knows `lab-only-psk-hq-home`, while claiming `home.example.net`, gets through IKE_AUTH. That makes the key's strength the whole defense. So remote-access designs usually move to certificates, or to Extensible Authentication Protocol (EAP) logins per user.

```quiz
question: "hq accepts the home office from any address. What keeps a stranger from completing a tunnel?"
choices:
  - text: "Nothing: %any means anyone gets in"
    why: "%any only means the address isn't checked; IKE_AUTH still demands proof of the identity's key."
  - text: "The stranger can't prove it knows the pre-shared key for home.example.net in IKE_AUTH"
    correct: true
    why: "Authentication is by identity and key, not address, so the key's secrecy is the defense."
  - text: "The NAT router blocks strangers"
    why: "nat only sits in front of home; a stranger elsewhere on the Internet never passes through it."
```

## Part 2: home starts the tunnel through the NAT

In this Part `home` starts the tunnel, and every packet it sends passes `nat` first. Step through how IKEv2 finds that out and moves to UDP:

```show
title: IKEv2 notices the NAT
text: Simulated. nat rewrites the source of every packet; the NAT_DETECTION hashes give it away.
start:
  ports:
    nat:eth2: {text: "masquerade", tone: warn}
simulate:
  - caption: home sends IKE_SA_INIT from 192.168.1.2 port 500, with a hash of that address and port inside.
    send:
      - {path: [home, nat], label: "IKE_SA_INIT 192.168.1.2:500", color: "#1c7ed6", pdu: {proto: "IKE_SA_INIT request", Src address: "192.168.1.2", Src port: "500", Dst address: "198.51.100.2", Dst port: "500", Payloads: "SA, KE, Nonce, NAT-D"}}
  - caption: nat rewrites the source to 192.0.2.2 and records the mapping in its connection tracking table.
    send:
      - {path: [nat, isp, hq], label: "IKE_SA_INIT 192.0.2.2:500", color: "#1c7ed6", pdu: {proto: "IKE_SA_INIT request", Src address: "192.0.2.2", Dst address: "198.51.100.2", Dst port: "500", NAT D: "source hash no longer matches"}}
    ports:
      nat:eth2: {text: "map 500 ↔ 500", tone: info}
  - caption: hq hashes the address it actually sees. It doesn't match, so hq knows the peer is behind a NAT and says so in its reply.
    send:
      - {path: [hq, isp, nat, home], label: "IKE_SA_INIT resp", color: "#1c7ed6"}
    ports:
      hq:eth2: {text: "peer behind NAT", tone: warn}
  - caption: home floats to port 4500 for IKE_AUTH. From now on, ESP is wrapped in UDP 4500 in both directions.
    send:
      - {path: [home, nat, isp, hq], label: "IKE_AUTH :4500", color: "#1c7ed6", pdu: {proto: "IKE_AUTH request", Dst port: "4500", Non ESP marker: "0x00000000", IDi: "home.example.net", Auth: "PSK"}}
      - {path: [hq, isp, nat, home], label: "IKE_AUTH resp :4500", color: "#1c7ed6", at: 2.6, pdu: {proto: "IKE_AUTH response", Src port: "4500", Non ESP marker: "0x00000000", IDr: "hq.example.net", Auth: "PSK"}}
    ports:
      nat:eth2: {text: "map 4500 ↔ 4500", tone: info}
  - caption: Every 20 s of silence, home sends a one-byte keepalive so nat keeps the mapping.
    send:
      - {path: [home, nat, isp, hq], label: "keepalive 0xFF", color: "#868e96", pdu: {proto: "NAT-T keepalive", Dst port: "4500", Payload: "0xFF (1 byte)", Interval: "20 s"}}
```

```show
title: What each side saw
text: The same exchange as Task 2's outputs record it on home, nat and hq.
simplifies: Only the addresses and ports; the IKE payloads, the keepalives and the ESP sequence numbers are left out.
scene:
  type: ladder
  parties: [{home: home}, {nat: nat}, {hq: hq}]
  from: "wan-ipsec-nat-traversal, swanctl and charon.log on home and hq, conntrack -L on nat"
simulate:
  - caption: home sends IKE_SA_INIT from the only address it knows, 192.168.1.2, port 500.
    send:
      - {from: home, to: nat, label: "start (IKE_SA_INIT) from 192.168.1.2:500", pdu: {proto: IKE_SA_INIT request, Src: "192.168.1.2:500", Dst: "198.51.100.2:500"}}
  - caption: nat rewrites the source and records the mapping. hq receives the packet from 192.0.2.2.
    send:
      - {from: nat, to: hq, label: "start (IKE_SA_INIT) from 192.0.2.2:500", pdu: {proto: IKE_SA_INIT request, Src: "192.0.2.2:500", Dst: "198.51.100.2:500"}, new: [Src]}
    mark: {nat: {text: "500 → 192.0.2.2:500", tone: info}}
  - caption: The NAT detection hash inside (NAT_DETECTION_SOURCE_IP) was made from 192.168.1.2:500, not what hq sees. hq logs "remote host is behind NAT" and answers.
    send:
      - {from: hq, to: nat, label: "reply (IKE_SA_INIT response)"}
      - {from: nat, to: home, label: "reply (IKE_SA_INIT response)", at: 0.8}
    mark: {hq: {text: "peer behind NAT", tone: warn}}
  - caption: Both move to port 4500 for IKE_AUTH and everything after. nat makes a second mapping, which conntrack marks ASSURED (seen both ways).
    send:
      - {from: home, to: nat, label: "prove identity (IKE_AUTH) on :4500"}
      - {from: nat, to: hq, label: "IKE_AUTH from 192.0.2.2:4500", at: 0.8}
    mark: {nat: {text: "4500 → 192.0.2.2:4500", tone: ok}}
  - caption: The child SA, the tunnel's keys, is TUNNEL-in-UDP, meaning ESP wrapped in UDP so nat can map it. hq's kernel state sends ESP to 192.0.2.2 wrapped in UDP 4500, and nat maps it back to home. hq's swanctl lists home at 192.0.2.2[4500].
    send:
      - {from: hq, to: nat, label: "data: ESP spi 0xcdc68155 in UDP 4500", pdu: {proto: ESP in UDP, SPI: "0xcdc68155", Src: "198.51.100.2:4500", Dst: "192.0.2.2:4500", encap: espinudp}}
      - {from: nat, to: home, label: "data: ESP in UDP to 192.168.1.2:4500", at: 0.8}
    mark: {home: {text: "ESP inside UDP", tone: ok}, hq: {text: "at 192.0.2.2", tone: ok}}
```

**Predict.** `home` only knows its private address. In `swanctl --list-sas`, which address will `home` show for itself, and which will `hq` show for `home`?

**Task 2.** On `home`, write the initiator side: `hq`'s public address, the mirror-image selectors and the same key, with `start_action = start`.

```bash on:home
cat > /etc/swanctl/conf.d/hq.conf <<'CONF'
connections {
  hq {
    version = 2
    remote_addrs = 198.51.100.2
    proposals = aes256gcm16-prfsha256-ecp256
    local {
      auth = psk
      id = home.example.net
    }
    remote {
      auth = psk
      id = hq.example.net
    }
    children {
      home-lan {
        local_ts = 10.3.0.0/24
        remote_ts = 10.1.0.0/24
        esp_proposals = aes256gcm16-ecp256
        start_action = start
      }
    }
  }
}
secrets {
  ike-hq {
    id-1 = home.example.net
    id-2 = hq.example.net
    secret = "lab-only-psk-hq-home"
  }
}
CONF
swanctl --load-all
```

Open **Capture** on `isp:eth3` (the link to `nat`) with the filter `udp port 500 or udp port 4500 or esp`, then send traffic from the home LAN:

```bash on:home
ping -c3 -W1 -I 10.3.0.1 10.1.0.10
swanctl --list-sas
```

```vendors
ios-xe:
  cmd: show crypto ikev2 sa detailed
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/security/s1/sec-s1-cr-book/sec-cr-s3.html
junos:
  cmd: show security ike security-associations detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-security-ike-security-associations.html
```

```text
hq: #1, ESTABLISHED, IKEv2, c00c6517fc9f94dc_i* 764ea48e41ad9c71_r
  local  'home.example.net' @ 192.168.1.2[4500]
  remote 'hq.example.net' @ 198.51.100.2[4500]
  AES_GCM_16-256/PRF_HMAC_SHA2_256/ECP_256
  home-lan: #1, reqid 1, INSTALLED, TUNNEL-in-UDP, ESP:AES_GCM_16-256
    local  10.3.0.0/24
    remote 10.1.0.0/24
```

```show
title: ESP in UDP on the home link
text: Live. Shows real packets on isp–nat once Task 2 is done; ping from home's LAN address.
live: {link: "isp:eth3", filter: "udp port 4500", label: "UDP 4500", color: "#2b8a3e"}
```

Look at the same tunnel from `hq`'s side, and at `nat`'s mapping:

```bash on:hq
grep "behind NAT" /var/log/charon.log
swanctl --list-sas --ike home | head -3
ip xfrm state | grep -E "^src|proto esp|encap" | head -3
```

```vendors
ios-xe:
  cmd: show crypto ipsec sa
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/security/s1/sec-s1-cr-book/sec-cr-s3.html
junos:
  cmd: show security ipsec security-associations detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-security-ipsec-security-associations.html
```

```text
[IKE] remote host is behind NAT
home: #4, ESTABLISHED, IKEv2, c00c6517fc9f94dc_i 764ea48e41ad9c71_r*
  local  'hq.example.net' @ 198.51.100.2[4500]
  remote 'home.example.net' @ 192.0.2.2[4500]
src 198.51.100.2 dst 192.0.2.2
	proto esp spi 0xcdc68155 reqid 2 mode tunnel
	encap type espinudp sport 4500 dport 4500 addr 0.0.0.0
```

```bash on:nat
conntrack -L -p udp
```

```text
udp      17 22 src=192.168.1.2 dst=198.51.100.2 sport=500 dport=500 src=198.51.100.2 dst=192.0.2.2 sport=500 dport=500 mark=0 use=1
udp      17 118 src=192.168.1.2 dst=198.51.100.2 sport=4500 dport=4500 src=198.51.100.2 dst=192.0.2.2 sport=4500 dport=4500 [ASSURED] mark=0 use=1
```

### What happened

`home` thinks it is `192.168.1.2`; `hq` sees it as `192.0.2.2`. The `NAT_DETECTION` hashes exposed that difference in the very first exchange. So `hq` logged "remote host is behind NAT", and both sides switched the child SA to `TUNNEL-in-UDP`. In the kernel, the SA carries `encap type espinudp sport 4500 dport 4500`: the kernel adds and strips the UDP header itself.

On `isp` there is no protocol 50 for this tunnel, only UDP 4500. `nat` kept the source port 4500 because no other device was using it. With two home-office devices, the second would leave on a different source port. `hq` would simply reply to whatever port it saw, which is the point of NAT-T.

The connection tracking entry has a timeout (`118` seconds left above). The keepalives and the tunnel traffic keep refreshing it.

> **Think about it:** if `nat` rebooted and handed out a new mapping, `home`'s packets would arrive from a new address or port. Which IKEv2 feature lets `hq` follow without rebuilding the tunnel? (Look at what the IKE_AUTH messages in `wan-ipsec-site-to-site` advertised.)

<details class="deeper"><summary>Going deeper: how a tunnel follows a mapping that changed</summary>

Plain IKEv2 lets the side without a NAT adopt a new address from any packet that passes the integrity check. The side behind the NAT shouldn't do the same, because an attacker could then break the connection with a single packet. The update must also come from a new packet, not a replayed one ([RFC 7296 §2.23](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.23)).

IKEv2 Mobility and Multihoming (MOBIKE), which both gateways here support, makes the change explicit. The initiator can put the NAT detection hashes into its liveness checks and compare the answer with the last one. If the answer changed, so did the mapping, and the initiator tells the other side to update its addresses.

For IKE messages, the side without the NAT then no longer adopts addresses on its own, so a probe sent to test a path can't move the tunnel by accident ([RFC 4555 §3.8](https://www.rfc-editor.org/rfc/rfc4555.html#section-3.8)).

</details>

```quiz
question: "How did hq learn that home sits behind a NAT?"
choices:
  - text: "home's IKE_SA_INIT carried a hash of its own address and port that didn't match what arrived"
    correct: true
    why: "NAT_DETECTION_SOURCE_IP hashes 192.168.1.2:500, but the packet arrived from 192.0.2.2:500."
  - text: "The source address 192.0.2.2 is a known NAT range"
    why: "192.0.2.0/24 is just a documentation range; IKE has no list of NAT addresses."
  - text: "The packet arrived on UDP port 4500"
    why: "IKE_SA_INIT goes to port 500; the move to 4500 happens after the NAT is detected."
```
```quiz
question: "Why must ESP be wrapped in UDP to cross nat?"
choices:
  - text: "ESP has no ports, so a port-translating NAT can't map replies back to the right inside host"
    correct: true
    why: "Connection tracking keys on ports; UDP 4500 gives it something to track and translate."
  - text: "UDP is faster than ESP"
    why: "The encrypted payload is the same; UDP adds 8 bytes and nothing else."
  - text: "NAT routers can't change the IP header of ESP packets"
    why: "They can rewrite the outer address; the problem is the missing ports, not the address."
```

## Summary

- ESP has no ports, so a NAT router that translates ports can't tell apart the replies to two devices behind it. Some routers drop protocol 50 altogether.
- NAT traversal wraps each ESP packet in a UDP header on port 4500, which every NAT can handle. The price is 8 more bytes per packet and regular keepalives.
- IKEv2 finds a NAT by comparing hashes. Each side sends a hash of the addresses and ports as it sees them, and the receiver compares it with what arrived.
- A source hash that doesn't match means the peer is behind a NAT. A destination hash that doesn't match means this side is.
- IKE and ESP share port 4500. IKE messages there start with four zero bytes, and an SPI is never zero, so the receiver can tell them apart.
- The side behind the NAT sends a one-byte keepalive so that the router doesn't forget the mapping. It says nothing about whether the peer is alive.
- You set up hq as a responder that accepts any address and recognizes the home office by identity and key. The side behind the NAT has to start the tunnel.
- You saw home list itself as 192.168.1.2 while hq lists it as 192.0.2.2, and you found the UDP encapsulation in the SA and the mapping on the NAT router.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Port translation | A NAT changes source ports as well, so that many devices can share one address | What a NAT router does to a packet |
| Connection tracking table | Where the NAT router remembers each mapping, so that it can rewrite the replies | What a NAT router does to a packet |
| NAT traversal (NAT-T) | Wrapping each ESP packet in UDP, port 4500 to port 4500 | Why plain ESP breaks behind a NAT |
| Non-ESP marker | Four zero bytes at the start of an IKE message on port 4500 | Why plain ESP breaks behind a NAT |
| NAT detection hash | A SHA-1 hash of the SPIs, address and port as the sender sees them | How IKEv2 detects a NAT |
| NAT-T keepalive | A single byte 0xFF on port 4500 that keeps the NAT's mapping alive | Keepalives |
| Initiator | The side that starts the tunnel, here the one behind the NAT | Who can start the tunnel |
| Responder | The side that waits for the peer and recognizes it by its identity | Who can start the tunnel |
| TUNNEL-in-UDP | How strongSwan lists a child SA whose ESP packets are wrapped in UDP | Part 2: home starts the tunnel through the NAT |

## Verify

```console
labctl check wan-ipsec-nat-traversal
```

## Security lens

- A responder with `remote_addrs = %any` is open to the whole Internet. Every IKE_SA_INIT costs it a Diffie-Hellman computation, so floods of them are a classic denial of service.
  - IKEv2 answers with `COOKIE` challenges (RFC 7296 §2.6) once half-open SAs, exchanges that were started but not finished, pile up.
  - The caller must send the cookie back before the gateway spends effort or memory on it, which a sender using forged addresses can't do.
  - A flood costs legitimate callers one extra round trip. `swanctl --stats` shows the half-open count.
- One pre-shared key for many home users means one leaked laptop compromises them all. Per-user identities with certificates or EAP let you revoke one user.
- NAT-T makes the VPN look like ordinary UDP. That helps it through networks, and it also means a firewall that "blocks IPsec" by blocking protocol 50 doesn't.

## Further consideration

1. Both ends could be behind NATs (a home office and a branch on a carrier-grade NAT). What does that do to who can initiate, and what do mesh designs such as `wan-dmvpn` do about it?
2. Why can't the Authentication Header (AH) work through a NAT at all, even with UDP encapsulation?
3. Linux connection tracking forgets an idle UDP mapping after 30 s, but other NAT devices use their own values. How would you choose a keepalive interval for home users behind routers you don't control?

## Reference

- [RFC 3948 §2](https://www.rfc-editor.org/rfc/rfc3948.html#section-2): UDP encapsulation of ESP; zero checksum, non-zero SPI, non-ESP marker and the NAT-keepalive packet (§2.1–2.3); checksum fix-ups in transport mode (§3.1.2)
- [RFC 7296 §2.23](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.23): NAT traversal in IKEv2: the NAT_DETECTION notifications and their hash inputs, keepalives, port 4500, dynamic address update; COOKIE challenges against IKE_SA_INIT floods (§2.6)
- [Linux nf_conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): UDP timeouts
- [strongSwan NAT traversal](https://docs.strongswan.org/docs/latest/features/natTraversal.html): keepalive interval and `encap`
- [strongSwan strongswan.conf](https://docs.strongswan.org/docs/latest/config/strongswanConf.html): `charon.keep_alive` default 20 s
- [strongSwan swanctl.conf](https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html): `encap`
- [Linux include/uapi/linux/udp.h](https://github.com/torvalds/linux/blob/v6.8/include/uapi/linux/udp.h): `UDP_ENCAP_ESPINUDP`
- B. Aboba and W. Dixon, [RFC 3715 §1 to §3](https://www.rfc-editor.org/rfc/rfc3715.html#section-2), "IPsec-Network Address Translation (NAT) Compatibility Requirements", March 2004: what breaks, NAT helpers that get in the way (§2.3), names as identities (§2.1), and the requirement to work with existing NAT routers
- T. Kivinen and others, [RFC 3947 §3.2 and §4](https://www.rfc-editor.org/rfc/rfc3947.html#section-3.2), January 2005: the IKEv1 form of NAT detection, why the hash includes the cookies, why the NAT's location matters, and why IKE leaves port 500
- A. Huttunen and others, [RFC 3948 §1, §4 and §5.1](https://www.rfc-editor.org/rfc/rfc3948.html#section-1), January 2005: why IKE and ESP share a port, the 20-second keepalive default, and overlapping private addresses
- [RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.3): how long a NAT should keep a UDP mapping
- [RFC 4555 §3.8](https://www.rfc-editor.org/rfc/rfc4555.html#section-3.8): how MOBIKE notices a changed NAT mapping
- [RFC 9329 §1](https://www.rfc-editor.org/rfc/rfc9329.html#section-1): IKE and ESP over TCP, for networks that block UDP
- Amazon Web Services, [What is AWS Site-to-Site VPN?](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPC_VPN.html): NAT traversal among the features (Introduction)
