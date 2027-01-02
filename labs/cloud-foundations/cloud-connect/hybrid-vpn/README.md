# A site-to-site VPN with BGP

## Introduction

**What it is.** A site-to-site Virtual Private Network (VPN) joins a data center to the cloud over the
Internet: an Internet Protocol Security (IPsec) tunnel between two public addresses, with the Border Gateway
Protocol (BGP) on top so that routes come and go by themselves.

**The problem it solves.** A dedicated private circuit to a cloud region takes weeks or months to order. A
VPN over the Internet comes up in minutes, and trades dedicated bandwidth and predictable latency for speed
and low cost (Concepts).

**Where it came from.** The cloud primer, `platform-cloud-primer`, tells how the first Amazon Virtual
Private Cloud (VPC) was joined to the customer's own network by an IPsec VPN. It was specific about the
customer's end: the first Amazon VPC beta in August 2009 asked the customer's device for Internet Key Exchange (IKE) version 1 security associations with pre-shared keys (Request for Comments (RFC) 2409), IPsec in tunnel mode, BGP peering and IPsec dead peer detection ([Barr, 2009](https://aws.amazon.com/blogs/aws/introducing-amazon-virtual-private-cloud-vpc/)). How the key exchange itself changed since then is in a
fold in Concepts.

**Where this lab fits.** This is the last lab of the series `platform-cloud-connect` in the
`cloud-foundations` module. The VPN attaches to the transit gateway of `platform-cloud-connect-transit`.
After it, `platform-cloud-troubleshooting` closes the module.

## Before you start

- The previous lab of this series: the transit gateway, its two route tables, association and propagation.
- The IPsec lesson: what a tunnel protects and how two gateways agree on keys. The Concepts below repeat what you need.
- The first Border Gateway Protocol (BGP) lesson: an external session between two routers, autonomous system numbers, and advertising a prefix.

## Scenario

The company's own data center, `10.50.0.0/16`, must reach the cloud. The quickest link is a site-to-site Virtual Private Network (VPN) over the Internet, between two Internet Protocol (IP) addresses, attached to the transit gateway that joined the Virtual Private Clouds (VPCs) in the last lab. The Border Gateway Protocol (BGP) runs on top, so routes come and go by themselves. The cloud's end is built by the provider when you create the VPN connection; your end is the *customer gateway*, `onprem`, a router in the data center.

| Node | Outside address (the Internet) | Tunnel inside address | Autonomous system (AS) |
|---|---|---|---|
| `tgw` (cloud end) | `203.0.113.1` on `eth4` | `169.254.10.1/30` on `ipsec0`, in the Virtual Routing and Forwarding (VRF) table `rt-shared` | 64512 |
| `onprem` (customer gateway) | `203.0.113.2` on `eth1` | `169.254.10.2/30` on `ipsec0` | 65010 |
| `o1` | | | a server at `10.50.1.10` |

## Concepts for this lab

**What the cloud builds for you — and why inside addresses are link-local.** Ordering a dedicated private fiber circuit to a cloud region takes weeks or months, whereas a site-to-site VPN over the Internet comes up in minutes — trading dedicated bandwidth and predictable latency for speed and low cost. In Amazon Web Services (AWS), creating a site-to-site VPN connection gives you two tunnels: "Each Site-to-Site VPN connection has two tunnels, with each tunnel using a unique public IP address", on separate AWS endpoints, so maintenance on one doesn't cut you off.

Each tunnel has a pair of *inside* addresses from `169.254.0.0/16`, Request for Comments (RFC) 3927 link-local addresses that are only ever used inside the tunnel as BGP neighbor addresses. The provider documentation lists the range but does not say why it was chosen; RFC 3927 says routers must not forward packets with link-local addresses. Google Cloud's high availability (HA) VPN uses the same range: each BGP address "must belong to the same /30 subnet that fits within the 169.254.0.0/16 address range". You download a configuration file for your router and paste it. This lab builds one tunnel; the second is the same again.

**IP Security (IPsec) in one paragraph.** `wan-vpn` teaches it in depth; here is what you need. The two gateways run Internet Key Exchange (IKE) version 2 (IKEv2, User Datagram Protocol (UDP) ports 500 and 4500) to prove who they are (here with a pre-shared key (PSK)) and to agree keys.

The result is *security associations* (SAs), sets of agreed keys and algorithms: one IKE security association for the control channel, and a *child* security association for data. A child SA is really a pair, "with one SA in each direction" (Request for Comments (RFC) 7296 §1.4.1), and each direction is named by its own 32-bit Security Parameter Index (SPI), which the receiver uses to find the right keys.

Data then travels as Encapsulating Security Payload (ESP, IP protocol 50) in *tunnel mode*: the whole original packet is encrypted and wrapped in a new IP header between the two outside addresses.

**Two exchanges, four messages — why IKEv2 replaced IKEv1.** IKEv1 split setup into two separate phases with multiple modes (a 6-message Main Mode or an identity-leaking 3-message Aggressive Mode, followed by a 3-message Quick Mode), which RFC 7296 replaced. IKEv2 (RFC 7296 §1.2) uses two request/response exchanges, normally four messages in all, and carries peer authentication and the first child security association in the second exchange, whose messages are encrypted so the identities are hidden from eavesdroppers. Read the table below to see what each exchange achieves before you inspect the live handshake:

| Exchange | Initiator (`onprem`) sends | Responder (`tgw`) answers | What it achieves |
|---|---|---|---|
| `IKE_SA_INIT` | proposed algorithms (SAi1), a Diffie-Hellman public value (KEi), a random nonce (Ni) | its choice (SAr1), its own KEr and Nr | both derive the same keys without sending them; the rest is encrypted |
| `IKE_AUTH` | its identity (IDi), proof it knows the pre-shared key, the child SA proposal (SAi2) and traffic selectors (TSi, TSr) | the same from its side | identities checked, child SA pair installed |

*Traffic selectors* are the address ranges a child SA may carry; here both are `0.0.0.0/0`.

The first exchange uses UDP port 500. Both ends run strongSwan, an open-source IPsec-based VPN solution ([strongSwan](https://strongswan.org/)), and support MOBIKE (IKEv2 mobility and multihoming, on by default in strongSwan), and RFC 4555 §3.3 then requires them to move to port 4500 even with no Network Address Translation (NAT) between them, which is why the output below shows `[4500]`. ESP itself is not wrapped in UDP here, because no NAT was detected, so it crosses the Internet link as raw IP protocol 50.

```figure
type: stack
title: o1's ping to a1, inside the tunnel
layers:
  - {name: outer IPv4, bytes: 20, group: added by onprem}
  - {name: ESP header, bytes: 8, group: added by onprem, note: "SPI 4 bytes, sequence number 4 bytes"}
  - {name: IV, bytes: 16, group: added by onprem, note: "AES-CBC initialization vector, sent in clear"}
  - {name: inner IPv4, bytes: 20, group: encrypted}
  - {name: ICMP echo, bytes: 64, group: encrypted}
  - {name: ESP trailer, bytes: "2-17", group: encrypted, note: "0-15 bytes padding, pad length, next header 4 (IPv4)"}
  - {name: ICV, bytes: 16, note: "HMAC-SHA-256 truncated to 128 bits"}
hops:
  - {at: "o1 → onprem", values: {inner IPv4: "10.50.1.10 → 10.1.1.10", ICMP echo: "echo"}, drop: [outer IPv4, ESP header, IV, ESP trailer, ICV]}
  - {at: "onprem → tgw", values: {outer IPv4: "203.0.113.2 → .1", ESP header: "SPI, seq", inner IPv4: "(encrypted)", ICMP echo: "(encrypted)", ESP trailer: "(encrypted)"}}
```

<details class="deeper"><summary>Going deeper: counting the bytes of one encrypted ping</summary>

The tunnel here uses the Advanced Encryption Standard (AES) with a 256-bit key in Cipher Block Chaining mode for encryption, and a Hash-based Message Authentication Code (HMAC) built on SHA-256 for integrity, and every field in the figure follows from those choices:

- **ESP header, 8 bytes:** the 32-bit SPI and a 32-bit sequence number. The receiver keeps a sliding *anti-replay window* of sequence numbers and drops any packet it has already seen or that falls behind the window (RFC 4303 §3.4.3).
- **Initialization vector (IV), 16 bytes:** AES in Cipher Block Chaining mode carries an IV the size of one AES block in clear at the start of the payload (RFC 3602 §3).
- **Trailer, 2 to 17 bytes:** padding so that the encrypted part is a whole number of 16-byte AES blocks, then a 1-byte pad length and a 1-byte *next header*, 4 for an IPv4 packet inside (RFC 4303 §2.4–2.6).
- **Integrity Check Value (ICV), 16 bytes:** HMAC-SHA-256 truncated to its first 128 bits, the size RFC 4868 §2.3 specifies for ESP. It covers the ESP header, IV, payload and trailer, so a changed bit anywhere in them is detected.

Now add it up for `o1`'s ping. The inner packet is 84 bytes. With the 2 fixed trailer bytes that is 86, so 10 bytes of padding bring it to 96, six AES blocks. (RFC 4303 allows extra padding; the Linux kernel adds the least that works.)

Then 8 (ESP header) + 16 (IV) + 96 + 16 (ICV) = 136 bytes, exactly the `length 136` that `tcpdump` prints for each ESP packet in Part 1. With the 20-byte outer header, an 84-byte ping becomes a 156-byte packet on the Internet link. Other algorithms change the sums: AES-GCM, for example, covers encryption and integrity in one algorithm, with no separate HMAC.

</details>

<details class="deeper"><summary>Going deeper: where IKEv1 and IKEv2 came from</summary>

IKEv1 was specified in RFC 2409 by D. Harkins and D. Carrel of cisco Systems in November 1998.

IKEv2 was first published as RFC 4306 in December 2005, edited by C. Kaufman of Microsoft, and it obsoleted RFC 2407, 2408 and 2409; the current text, RFC 7296 (October 2014), is by C. Kaufman, P. Hoffman, Y. Nir, P. Eronen and T. Kivinen, and is an Internet Standard ([RFC 7296](https://www.rfc-editor.org/rfc/rfc7296.html), front matter).

</details>

**Route-based, with an XFRM interface — why clouds prefer it over policy-based VPNs.** Linux calls its IPsec engine XFRM (transform). A *policy-based* VPN encrypts whatever matches a static list of source/destination address pairs, so a new subnet means new selectors on both gateways. A *route-based* VPN, what the clouds use with BGP, encrypts whatever is *routed into a tunnel interface*.

Here that interface is `ipsec0`, an XFRM interface with `if_id 42`; strongSwan installs security associations that match everything (`0.0.0.0/0` both ways) but only for packets carrying `if_id 42`, so the routing table decides what is encrypted. BGP then fills that routing table, allowing automatic failover between two tunnels without touching IPsec policies.

The interface ID is part of the XFRM policy selector, like an address: a packet matches the policy only if it was routed through an interface with that ID. XFRM interfaces exist since Linux 4.19 and strongSwan 5.8.0; they are an alternative to the older Virtual Tunnel Interface (VTI) devices, which did the same job with packet marks.

<details class="deeper"><summary>Going deeper: the cloud's tunnel defaults against this lab's</summary>

AWS lets you set the tunnel options, and documents a default for most of them ([AWS, tunnel options](https://docs.aws.amazon.com/AWSEC2/latest/APIReference/API_VpnTunnelOptionsSpecification.html)). Set side by side with this lab's strongSwan settings:

| Option | AWS default | This lab |
|---|---|---|
| Inside addresses | a `/30` from `169.254.0.0/16`, except `169.254.0.0/30` to `169.254.5.0/30` and `169.254.169.252/30` | `169.254.10.0/30` |
| Who starts the tunnel (*startup action*) | `add`: the customer gateway must initiate | `onprem` has `start_action = start`; `tgw` has none, so it only answers |
| Liveness check | dead peer detection (DPD) times out after 30 s; action `clear` ends the session | `dpd_delay = 10s`, `dpd_action = restart` |
| IKE security association lifetime | 28,800 s (8 h) | rekeyed after 4 h, minus up to 10% at random |
| Child security association lifetime | 3,600 s, rekeyed at a random moment in the last 270 s (the *rekey margin*) before it ends | rekeyed after 1 h, minus up to 6 min; expires at 66 min |

Dead peer detection in IKEv2 is an encrypted INFORMATIONAL exchange that asks the peer to answer.

strongSwan sends such a check when nothing (no IKE and no ESP packet) has arrived from the peer for `dpd_delay`; if the peer stops answering after repeated IKE retransmissions, the peer is declared dead and `dpd_action` runs (strongSwan's `dpd_timeout` has no effect for IKEv2). RFC 7296 §2.4 notes this really detects live peers, not dead ones: an answer proves the peer is alive, silence proves only silence.

AWS also runs two tunnels per connection and chooses one as the primary egress path, a choice that "may change at times". It recommends that the customer gateway accept asymmetric routing, so traffic can arrive on either tunnel.

</details>

**Limits that come with the cloud's BGP.** AWS, Azure and Google Cloud enforce prefix limits on BGP sessions, and Azure and Google Cloud document that the session is dropped or reset when you exceed them. The limits differ by cloud, and the documentation cited here does not say why they exist:

| | AWS | Microsoft Azure VPN Gateway | Google Cloud Router |
|---|---|---|---|
| Prefixes you may advertise | 100 to a virtual private gateway, 1,000 to a transit gateway | 4,000; "the BGP session is dropped" above it | 5,000 per peer; "resets the BGP session" above it |
| Cloud's default AS | 64512 | 65515 | you choose: any private AS number you don't use elsewhere |
| AS numbers your side can't use | 7224 in every Region; 9059, 10124 and 17943 in one Region each | 65515, 65517–65520, 8074, 8075, 12076, and the numbers the Internet Assigned Numbers Authority reserves | not listed in the HA VPN guide |

This lab models the limit with `maximum-prefix 100` on the cloud's side.

## Part 1 — Bring up the tunnel

**Predict.** The tunnel is configured to protect `0.0.0.0/0` in both directions. Why doesn't `onprem` send *all* its traffic, its BGP and IKE packets included, into the tunnel?

```show
title: IKEv2, then ESP
text: onprem opens the tunnel to tgw. Two exchanges set up the keys, then the ping to 169.254.10.1 travels as ESP. The SPIs and algorithms are the ones onprem's swanctl listed in Task 1.
simplifies: The message payloads are the ones RFC 7296 names (see Concepts); the MOBIKE port switch, the NAT detection notifications and the second ping are left out.
scene:
  type: ladder
  parties: [{onprem: "onprem 203.0.113.2"}, {tgw: "tgw 203.0.113.1"}]
  from: "platform-cloud-connect-hybrid-vpn, swanctl --list-sas and ping on onprem (Task 1)"
simulate:
  - caption: onprem has start_action = start, so it is the initiator. It proposes its algorithms, sends a Diffie-Hellman public value and a random nonce, and picks its 8-byte IKE SPI.
    send:
      - {from: onprem, to: tgw, label: "agree keys: IKE_SA_INIT request", pdu: {proto: IKE_SA_INIT request, Payloads: "SAi1 KEi Ni", Proposal: aes256-sha256-modp2048, Initiator SPI: a3137eb774169239}}
  - caption: tgw picks the one proposal it was given and answers with its own value and nonce. Both now derive the same keys without sending them.
    send:
      - {from: tgw, to: onprem, label: "keys agreed: IKE_SA_INIT response", pdu: {proto: IKE_SA_INIT response, Payloads: "SAr1 KEr Nr", Responder SPI: aa637d499bf0960f}, new: [Responder SPI]}
    mark: {onprem: {text: "group MODP_2048", tone: info}, tgw: {text: "group MODP_2048", tone: info}}
  - caption: IKE_AUTH, encrypted. Each side gives its identity and proves it knows the pre-shared key, and onprem proposes the child SA, the keys for the traffic itself, for 0.0.0.0/0 both ways.
    send:
      - {from: onprem, to: tgw, label: "prove identity: IKE_AUTH request", pdu: {proto: IKE_AUTH request, Payloads: "IDi AUTH SAi2 TSi TSr", IDi: 203.0.113.2, TSi/TSr: 0.0.0.0/0}}
      - {from: tgw, to: onprem, label: "identity proven: IKE_AUTH response", at: 1.2, pdu: {proto: IKE_AUTH response, Payloads: "IDr AUTH SAr2 TSi TSr", IDr: 203.0.113.1}}
    mark: {onprem: {text: "ESTABLISHED", tone: ok}, tgw: {text: "ESTABLISHED", tone: ok}}
  - caption: The child SA tunnel1 is INSTALLED as a pair, one SPI per direction (onprem's out c63ec0dd, in c3ddd38e), both with interface ID 0x2a (42). Only packets routed into ipsec0 carry that ID.
    mark: {onprem: {text: "child SA installed", tone: ok}, tgw: {text: "if_id 42 on ipsec0", tone: ok}}
  - caption: onprem pings 169.254.10.1 through ipsec0. The echo leaves as ESP with onprem's out SPI; the reply comes back with its in SPI. 2 of 2 replies.
    send:
      - {from: onprem, to: tgw, label: "encrypted ping (ESP spi c63ec0dd)", pdu: {proto: ESP (tunnel mode), SPI: "0xc63ec0dd", Src address: 203.0.113.2, Dst address: 203.0.113.1}}
      - {from: tgw, to: onprem, label: "encrypted reply (ESP spi c3ddd38e)", at: 1.0}
```

**Task 1.** Build both halves of the tunnel. On `tgw`, the cloud's half: what AWS builds when you create the VPN connection. Create the XFRM interface in route table `rt-shared` (the VPN attachment is associated with it), write the strongSwan configuration and start strongSwan's IKE daemon, `charon`.

```bash on:tgw
ip link add ipsec0 type xfrm dev eth4 if_id 42
ip link set ipsec0 master rt-shared
ip addr add 169.254.10.1/30 dev ipsec0
ip link set ipsec0 up
mkdir -p /etc/swanctl/conf.d /etc/strongswan.d
printf 'charon {\n  install_routes = no\n}\n' > /etc/strongswan.d/pyite.conf
cat > /etc/swanctl/conf.d/vpn.conf <<'CFG'
connections {
  vpn-onprem {
    version = 2
    local_addrs = 203.0.113.1
    remote_addrs = 203.0.113.2
    proposals = aes256-sha256-modp2048
    local { auth = psk
            id = 203.0.113.1 }
    remote { auth = psk
             id = 203.0.113.2 }
    children {
      tunnel1 {
        local_ts = 0.0.0.0/0
        remote_ts = 0.0.0.0/0
        if_id_in = 42
        if_id_out = 42
        esp_proposals = aes256-sha256-modp2048
        dpd_action = restart
      }
    }
    dpd_delay = 10s
  }
}
secrets {
  ike-onprem {
    id-1 = 203.0.113.1
    id-2 = 203.0.113.2
    secret = "pyite-lab-test-key-not-a-secret"
  }
}
CFG
(/usr/lib/strongswan/charon </dev/null >/var/log/charon.log 2>&1 &)
sleep 1; swanctl --load-all
```

On `onprem`, your half is the mirror image, with the addresses swapped, `eth1` as the outside interface, no VRF, and `start_action = start` so that `onprem` opens the tunnel. The full script is in this lab's solution (`solution/task1/onprem.sh`); apply it with **Solve task 1**, or type the same commands with those changes. Then read the result:

```bash on:onprem
swanctl --list-sas
ping -c 2 169.254.10.1
```

```vendors
ios-xe:
  cmd: show crypto ikev2 sa detailed
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/security/s1/sec-s1-cr-book/sec-cr-s3.html
junos:
  cmd: show security ike security-associations
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-security-ike-security-associations.html
```

```text
vpn-cloud: #1, ESTABLISHED, IKEv2, a3137eb774169239_i* aa637d499bf0960f_r
  local  '203.0.113.2' @ 203.0.113.2[4500]
  remote '203.0.113.1' @ 203.0.113.1[4500]
  AES_CBC-256/HMAC_SHA2_256_128/PRF_HMAC_SHA2_256/MODP_2048
  established 195s ago, rekeying in 13992s
  tunnel1: #1, reqid 1, INSTALLED, TUNNEL, ESP:AES_CBC-256/HMAC_SHA2_256_128
    installed 195s ago, rekeying in 3208s, expires in 3765s
    in  c3ddd38e (-|0x0000002a),    168 bytes,     2 packets,   188s ago
    out c63ec0dd (-|0x0000002a),    168 bytes,     2 packets,   189s ago
    local  0.0.0.0/0
    remote 0.0.0.0/0
PING 169.254.10.1 (169.254.10.1) 56(84) bytes of data.
64 bytes from 169.254.10.1: icmp_seq=1 ttl=64 time=0.292 ms
64 bytes from 169.254.10.1: icmp_seq=2 ttl=64 time=0.166 ms

--- 169.254.10.1 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1038ms
rtt min/avg/max/mdev = 0.166/0.229/0.292/0.063 ms
```

Watch the encrypted packets cross the Internet link while you ping again:

```show
title: ESP on the Internet link
text: Live. Run the ping from o1 or onprem after Task 1 (and Task 2, for o1).
live:
  link: tgw:eth4
  filter: ip proto 50
  label: ESP
  color: "#e8590c"
```

```bash on:tgw
tcpdump -c 4 -nni eth4 ip proto 50
```

```text
tcpdump: verbose output suppressed, use -v[v]... for full protocol decode
listening on eth4, link-type EN10MB (Ethernet), snapshot length 262144 bytes
08:44:48.757742 IP 203.0.113.2 > 203.0.113.1: ESP(spi=0xc63ec0dd,seq=0x5), length 136
08:44:48.757817 IP 203.0.113.1 > 203.0.113.2: ESP(spi=0xc3ddd38e,seq=0x5), length 136
08:44:49.264114 IP 203.0.113.2 > 203.0.113.1: ESP(spi=0xc63ec0dd,seq=0x6), length 136
08:44:49.264177 IP 203.0.113.1 > 203.0.113.2: ESP(spi=0xc3ddd38e,seq=0x6), length 136
4 packets captured
6 packets received by filter
0 packets dropped by kernel
```

### What happened

`#1` is the number `charon` gave this IKE security association; it counts every IKE SA since `charon` started, so yours may read `#2` or higher. `ESTABLISHED` is the IKE security association; `INSTALLED` is the child security association, with an inbound and an outbound SPI. After each SPI, `(-|0x0000002a)` reads as mark, then interface ID: no mark (`-`), and interface ID `0x2a` (42).

Read the rest of the output top to bottom. `a3137eb774169239_i` and `aa637d499bf0960f_r` are the two 8-byte IKE SPIs, the initiator's and the responder's; `onprem` is the initiator because of its `start_action = start`. `[4500]` is the port after the MOBIKE switch. `AES_CBC-256/HMAC_SHA2_256_128/PRF_HMAC_SHA2_256/MODP_2048` is the proposal both sides accepted: encryption, integrity (HMAC-SHA-256 truncated to 128 bits), the pseudo-random function that derives keys (full 256-bit output), and a 2048-bit Diffie-Hellman group.

The timers are strongSwan's defaults: the IKE SA rekeys after 4 hours minus a random part (here 13,992 s were left, 195 s after it was established), the child SA after 1 hour minus up to 6 minutes (3,208 s left), and the child SA expires at 1.1 times its rekey time (3,765 s left) if rekeying fails. The counters and the SPIs are new on every run, so yours differ.

There are two child SPIs, `in` and `out`, because the child SA is a pair, one SA per direction. Each ESP packet on the wire carries the SPI of the SA it belongs to. The `tcpdump` above comes from the same run as the `swanctl` output: `onprem`'s packets carry its `out` SPI, `0xc63ec0dd`, and `tgw`'s replies its `in` SPI, `0xc3ddd38e`.

On the wire you see only the outside addresses, an SPI and a sequence number: the ping inside is invisible. The answer to the Predict: the security associations only apply to packets routed into `ipsec0` (they carry `if_id 42`). IKE and ESP themselves leave by `eth1`, and `install_routes = no` stops strongSwan from adding its own routes.

```quiz
question: "The child security association protects 0.0.0.0/0 both ways. Which packets does strongSwan actually encrypt?"
choices:
  - text: "Only packets routed into ipsec0, because the SAs match if_id 42 and only that interface sets it"
    correct: true
    why: "That's a route-based VPN: the routing table decides what enters the tunnel."
  - text: "Every packet onprem sends, IKE included"
    why: "IKE and ESP leave by eth1 without the interface ID, so the security associations don't apply to them."
  - text: "Only packets to 169.254.10.0/30"
    why: "The traffic selectors are 0.0.0.0/0; any destination routed into ipsec0 is encrypted, which is what BGP relies on."
```

## Part 2 — BGP over the tunnel

**Predict.** `tgw`'s BGP runs in `rt-shared`, where all three VPC ranges are. How many prefixes will `onprem` learn? And `a1` sits in a spoke, whose table `rt-spokes` has no BGP session at all: how does it learn `10.50.0.0/16`?

**Task 2.** On `tgw`, the cloud's half: BGP in `rt-shared` that advertises the VPC ranges (the static routes tagged 100) with a limit of 100 prefixes received, and a BGP instance in `rt-spokes` that imports only the on-premises range from `rt-shared`.

```on:tgw
configure terminal
ip prefix-list ONPREM seq 10 permit 10.50.0.0/16 le 24
route-map ONPREM-ONLY permit 10
 match ip address prefix-list ONPREM
exit
route-map VPC-RANGES permit 10
 match tag 100
exit
vrf rt-shared
 ip route 10.1.0.0/16 10.255.1.0 nexthop-vrf rt-spokes tag 100
 ip route 10.2.0.0/16 10.255.2.0 nexthop-vrf rt-spokes tag 100
 ip route 10.3.0.0/16 10.255.3.0 tag 100
exit-vrf
router bgp 64512 vrf rt-shared
 bgp router-id 169.254.10.1
 no bgp ebgp-requires-policy
 neighbor 169.254.10.2 remote-as 65010
 address-family ipv4 unicast
  redistribute static route-map VPC-RANGES
  neighbor 169.254.10.2 maximum-prefix 100
 exit-address-family
exit
router bgp 64512 vrf rt-spokes
 bgp router-id 10.255.1.1
 address-family ipv4 unicast
  import vrf route-map ONPREM-ONLY
  import vrf rt-shared
 exit-address-family
end
```

```vendors
ios-xe:
  cmd: neighbor 169.254.10.2 maximum-prefix 100
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/iproute_bgp/command/irg-cr-book/bgp-m1.html
```

On `onprem`, your half: a BGP session with the transit gateway, advertising the data center's range.

```on:onprem
configure terminal
router bgp 65010
 bgp router-id 169.254.10.2
 no bgp ebgp-requires-policy
 neighbor 169.254.10.1 remote-as 64512
 neighbor 169.254.10.1 description transit gateway VPN, tunnel 1
 address-family ipv4 unicast
  network 10.50.0.0/16
 exit-address-family
end
show bgp ipv4 unicast summary
show ip route bgp
```

```vendors
ios-xe:
  cmd: |
    router bgp 65010
     neighbor 169.254.10.1 remote-as 64512
     neighbor 169.254.10.1 description transit gateway VPN, tunnel 1
     network 10.50.0.0 mask 255.255.0.0
    show ip bgp summary
  doc: https://www.cisco.com/c/en/us/td/docs/switches/lan/catalyst9400/software/release/17-15/configuration_guide/rtng/b_1715_rtng_9400_cg/configuring_bgp.html
junos:
  cmd: |
    set routing-options autonomous-system 65010
    set protocols bgp group tgw type external
    set protocols bgp group tgw peer-as 64512
    set protocols bgp group tgw neighbor 169.254.10.1
    set policy-options policy-statement send-onprem term 1 from route-filter 10.50.0.0/16 exact
    set policy-options policy-statement send-onprem term 1 then accept
    set protocols bgp group tgw export send-onprem
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/bgp/topics/topic-map/basic-routing-policies.html
```

The session needs a few seconds to come up. If `State/PfxRcd` still shows `Idle` or `Active` and no `B` routes are listed, run the two `show` commands again.

```text
BGP router identifier 169.254.10.2, local AS number 65010 VRF default vrf-id 0
BGP table version 4
RIB entries 7, using 896 bytes of memory
Peers 1, using 17 KiB of memory

Neighbor        V         AS   MsgRcvd   MsgSent   TblVer  InQ OutQ  Up/Down State/PfxRcd   PfxSnt Desc
169.254.10.1    4      64512         7         6        4    0    0 00:00:19            3        4 transit gateway

Total number of neighbors 1
Codes: K - kernel route, C - connected, L - local, S - static,
       R - RIP, O - OSPF, I - IS-IS, B - BGP, E - EIGRP, N - NHRP,
       T - Table, v - VNC, V - VNC-Direct, A - Babel, F - PBR,
       f - OpenFabric, t - Table-Direct,
       > - selected route, * - FIB route, q - queued, r - rejected, b - backup
       t - trapped, o - offload failure

IPv4 unicast VRF default:
B>* 10.1.0.0/16 [20/0] via 169.254.10.1, ipsec0, weight 1, 00:00:25
B>* 10.2.0.0/16 [20/0] via 169.254.10.1, ipsec0, weight 1, 00:00:25
B>* 10.3.0.0/16 [20/0] via 169.254.10.1, ipsec0, weight 1, 00:00:25
```

```on:tgw
show ip route vrf rt-spokes
```

```text
Codes: K - kernel route, C - connected, L - local, S - static,
       R - RIP, O - OSPF, I - IS-IS, B - BGP, E - EIGRP, N - NHRP,
       T - Table, v - VNC, V - VNC-Direct, A - Babel, F - PBR,
       f - OpenFabric, t - Table-Direct,
       > - selected route, * - FIB route, q - queued, r - rejected, b - backup
       t - trapped, o - offload failure

IPv4 unicast VRF rt-spokes:
S>* 10.3.0.0/16 [1/0] via 10.255.3.0, eth3 (vrf rt-shared), weight 1, 00:09:05
B>* 10.50.0.0/16 [20/0] via 169.254.10.2, ipsec0 (vrf rt-shared), weight 1, 00:00:34
C>* 10.255.1.0/31 is directly connected, eth1, weight 1, 00:09:05
L>* 10.255.1.1/32 is directly connected, eth1, weight 1, 00:09:05
C>* 10.255.2.0/31 is directly connected, eth2, weight 1, 00:09:05
L>* 10.255.2.1/32 is directly connected, eth2, weight 1, 00:09:05
```

```bash on:o1
ping -c 1 10.1.1.10
ping -c 1 10.3.1.10
```

### What happened

Read the summary line first; the message counts and the `Up/Down` age depend on timing, so yours may differ by a message or two. `3` under `State/PfxRcd` is the number of prefixes received from `tgw` on an Established session (the check reads the same two values, state and count, from the JavaScript Object Notation (JSON) form of this command); `MsgRcvd` and `MsgSent` count BGP messages; `PfxSnt` counts prefixes sent.

In the routes, `B` is BGP and `[20/0]` is administrative distance 20, what FRR gives an external BGP (eBGP) route, with metric 0. `onprem` learned three prefixes over `ipsec0`, so the kernel routes the VPC ranges into the tunnel and XFRM encrypts them.

`PfxSnt 4` is `onprem` sending its own range plus the three it learned back toward AS 64512. FRR doesn't hold those back by default (its sender-side check, `neighbor … sender-as-path-loop-detection`, is off), so the receiver does the work: a route whose AS path already contains the receiver's own AS is a loop and is excluded from best-path selection (RFC 4271 §9.1.2). `no bgp ebgp-requires-policy` is there because under `frr defaults traditional` FRR follows RFC 8212 and, without it, accepts and announces nothing on an eBGP session that has no inbound and outbound policy.

In `rt-spokes`, `10.50.0.0/16` arrived by *import*, BGP's route leaking between VRFs. FRR implements `import vrf` through the VPN routing table of the default instance, deriving the route distinguisher and route targets itself, and `import vrf route-map ONPREM-ONLY` filters what crosses, so A and B's ranges (also in `rt-shared`'s BGP table, from `redistribute static`) don't leak in with it.

That models propagating only the VPN attachment into a second route table, as AWS does with BGP-learned routes; AWS itself offers no filter, an attachment propagates all of its routes or none. The spokes reach the data center; they still can't reach each other.

Step through the session, the routes each side learned, and the import into `rt-spokes`:

```show
title: BGP inside the tunnel, then a leak into the spokes' table
text: Step through the BGP messages over ipsec0, then o1's ping to a1 along the routes they built.
tables:
  "onprem: show ip route bgp":
    columns: [prefix, via]
    rows: []
  "tgw: rt-spokes, from BGP":
    columns: [prefix, via]
    rows: []
simulate:
  - caption: onprem and tgw open BGP between the tunnel's inside addresses, 169.254.10.2 and 169.254.10.1. Those addresses are on ipsec0, so every BGP message is encrypted and crosses the Internet link as ESP.
    send:
      - {from: onprem, to: tgw, label: "OPEN AS65010", color: "#1c7ed6", pdu: {proto: "BGP OPEN", Src address: "169.254.10.2", Dst address: "169.254.10.1", My AS: "65010", BGP Identifier: "169.254.10.2"}, tag: [My AS]}
      - {from: tgw, to: onprem, label: "OPEN AS64512", color: "#1c7ed6", at: 0.6, pdu: {proto: "BGP OPEN", Src address: "169.254.10.1", Dst address: "169.254.10.2", My AS: "64512", BGP Identifier: "169.254.10.1"}, tag: [My AS]}
    ports: {onprem:eth1: {text: "BGP in ipsec0", tone: info}}
  - caption: tgw's rt-shared instance redistributes the static routes tagged 100 (route map VPC-RANGES), so it advertises the three VPC ranges. onprem installs them via 169.254.10.1 on ipsec0, which is why traffic to the VPCs is encrypted.
    send:
      - {from: tgw, to: onprem, label: "UPDATE 3 VPC ranges", color: "#2b8a3e", pdu: {proto: "BGP UPDATE", NLRI: "10.1.0.0/16, 10.2.0.0/16, 10.3.0.0/16", Next hop: "169.254.10.1", AS path: "64512"}, tag: [NLRI]}
    tables: {"onprem: show ip route bgp": {set: [["10.1.0.0/16", "169.254.10.1, ipsec0"], ["10.2.0.0/16", "169.254.10.1, ipsec0"], ["10.3.0.0/16", "169.254.10.1, ipsec0"]]}}
  - caption: onprem advertises the data center's range, 10.50.0.0/16, from its network statement. tgw learns it in rt-shared, the only table with a BGP session.
    send:
      - {from: onprem, to: tgw, label: "UPDATE 10.50.0.0/16", color: "#2b8a3e", pdu: {proto: "BGP UPDATE", NLRI: "10.50.0.0/16", Next hop: "169.254.10.2", AS path: "65010"}, tag: [NLRI]}
    ports: {tgw:eth4: {text: "rt-shared", tone: ok}}
  - caption: Inside tgw, rt-spokes' BGP instance imports from rt-shared, and route map ONPREM-ONLY lets only 10.50.0.0/16 through. A and B's ranges stay out, so the spokes still can't reach each other.
    tables: {"tgw: rt-spokes, from BGP": {set: [["10.50.0.0/16", "169.254.10.2, ipsec0 (vrf rt-shared)"]]}}
    ports: {tgw:eth1: {text: "+ 10.50.0.0/16", tone: ok}}
  - caption: o1 pings a1. onprem's BGP route sends it into ipsec0, tgw decrypts it into rt-shared, which forwards 10.1.0.0/16 to VPC A's attachment, and vpca delivers it to a1. The reply goes back through VPC A's attachment, where rt-spokes' imported route sends it into the tunnel.
    send:
      - {path: [o1, onprem, tgw, vpca, a1], label: "echo request", color: "#e8590c", pdu: {proto: "ICMP echo request", Src address: "10.50.1.10", Dst address: "10.1.1.10"}}
      - {path: [a1, vpca, tgw, onprem, o1], label: "echo reply", color: "#c2255c", at: 3.2, pdu: {proto: "ICMP echo reply", Src address: "10.1.1.10", Dst address: "10.50.1.10"}}
```

### What if the data center advertises too much?

Someone redistributes 101 static routes on `onprem` (each `10.60.N.0/24`):

```bash on:onprem
for i in $(seq 0 100); do echo "ip route 10.60.$i.0/24 blackhole"; done > /tmp/many.conf
printf 'router bgp 65010\n address-family ipv4 unicast\n  redistribute static\n exit-address-family\n' >> /tmp/many.conf
vtysh -f /tmp/many.conf
```

```on:tgw
show bgp vrf rt-shared neighbors 169.254.10.2
```

Its output runs to about a hundred lines; these three, copied from the lab's run, are the ones that matter here:

```text
  BGP state = Idle
  Maximum prefixes allowed 100
  Last reset 00:00:23,  Notification sent (Cease/Maximum Number of Prefixes Reached/Hard Reset)
```

The cloud side tore the session down, and every route over the VPN went with it: the data center is cut off by its own mistake. FRR's documentation says it plainly: if the limit "is exceeded, the BGP session will be destroyed", and here it stays down (`Idle`) until someone clears it.

The NOTIFICATION message `tgw` sent names the reason in two layers. *Cease / Maximum Number of Prefixes Reached* is Cease subcode 1 (RFC 4486), which may carry the address family and the limit. Around it, *Hard Reset* is Cease subcode 9 (RFC 8538): a NOTIFICATION that wraps another one and "requests a full session restart instead of a Graceful Restart".

Between peers that support RFC 8538, an ordinary NOTIFICATION would let the receiver keep the old routes for a while under graceful restart; a Hard Reset doesn't. RFC 8538 suggests Hard Reset for exactly this subcode. Undo it, then reset the session from the cloud side:

```bash on:onprem
sed -e 's/^ip route/no ip route/' -e 's/^  redistribute static/  no redistribute static/' /tmp/many.conf > /tmp/undo.conf
vtysh -f /tmp/undo.conf
```

```on:tgw
clear bgp vrf rt-shared 169.254.10.2
```

```quiz
question: "rt-spokes has no BGP session. How did it get the route to 10.50.0.0/16?"
choices:
  - text: "Its BGP instance imports routes from rt-shared, filtered by a route map to the on-premises range only"
    correct: true
    why: "import vrf leaks the BGP route; the route map keeps A and B's ranges out, so the spokes stay isolated."
  - text: "onprem advertises it to every VRF on tgw"
    why: "onprem has one session, in rt-shared; it can't see tgw's VRFs."
  - text: "The XFRM interface puts it in every routing table"
    why: "ipsec0 is in rt-shared only; another table learns about it only through leaking."
```

## The real cloud against what we built

| | AWS Site-to-Site VPN | Azure VPN Gateway | Google Cloud HA VPN + Cloud Router | This lab |
|---|---|---|---|---|
| Tunnels per connection | 2, separate endpoints | active-standby or active-active | 2 interfaces per gateway | 1 |
| Key exchange | IKEv1 or IKEv2, PSK or certificate | IKEv1 or IKEv2 | IKEv2 (or IKEv1) | IKEv2, PSK, strongSwan |
| BGP inside addresses | `169.254.0.0/16`, a `/30` per tunnel | an address from the gateway's subnet, or a custom one in `169.254.21.0`–`169.254.22.255` when your side uses `169.254.x.x` | `169.254.0.0/16`, a `/30` | `169.254.10.0/30` |
| Cloud AS | 64512 by default | 65515 by default | your choice | 64512 |
| Prefix limit | 100 (virtual private gateway), 1,000 (transit gateway) | 4,000, session dropped | 5,000, session reset | `maximum-prefix 100` |
| Static preferred over BGP | yes, for identical routes | — | — | not modeled |

## Summary

- A site-to-site VPN connects a data center to the cloud over the Internet; the provider builds one end and you build the other, the customer gateway.
- IKEv2 proves who the two gateways are and agrees on keys. The data then travels as encrypted packets inside a new IP header between the two outside addresses.
- In a route-based VPN, whatever is routed into the tunnel interface is encrypted, so the routing table decides and BGP can fill it.
- You brought up the tunnel and saw only outside addresses, an index and a sequence number on the Internet link, never the ping inside.
- You ran BGP inside the tunnel. The data center learned the three VPC ranges, and the spokes' table got the data center's range by import, with no session of its own.
- Cloud BGP sessions have prefix limits. You advertised too many routes, and the session went down with every route over the VPN.
- A tunnel that is up while BGP is down passes no traffic, so watch both.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Customer gateway | your end of the VPN: a router in the data center | Scenario |
| Security association | a set of agreed keys and algorithms; the data ones come in pairs, one per direction | Concepts for this lab |
| Security Parameter Index | the 32-bit number that tells the receiver which keys to use | Concepts for this lab |
| Tunnel mode | the whole original packet is encrypted and wrapped in a new IP header | Concepts for this lab |
| Traffic selectors | the address ranges a child security association may carry | Concepts for this lab |
| Route-based VPN | encrypts whatever is routed into a tunnel interface | Concepts for this lab |
| Policy-based VPN | encrypts whatever matches a static list of address pairs | Concepts for this lab |
| Inside addresses | link-local addresses used only inside the tunnel, as BGP neighbor addresses | Concepts for this lab |
| Prefix limit | the number of prefixes a BGP peer may send before the session is dropped | Concepts for this lab |
| Dead peer detection | an encrypted message that asks the peer to answer, sent when nothing has arrived for a while | Concepts for this lab |

## Verify

```console
labctl check platform-cloud-connect-hybrid-vpn
```

This is the last lab of the series.

## Security lens

- The pre-shared key here is a test value written in a file. In production, keep it in a secret store, rotate it, and prefer certificates where the cloud allows them.
- BGP over the VPN means the data center can advertise *anything* to the cloud, including a more specific route that steals a VPC's traffic. Filter what you accept on the cloud side by prefix, and keep the prefix limit.
- Notice it: `swanctl --list-sas` and the BGP neighbor state here; tunnel state and "BGP status" metrics with alarms in a real cloud. A tunnel that is up with BGP down passes no traffic.

## Further consideration

1. The tunnel adds an outer IP header, an ESP header and a trailer to every packet, but `ipsec0` has a Maximum Transmission Unit (MTU) of 1,500. What happens to a full-size Transmission Control Protocol (TCP) segment from `o1`, and which fix do AWS's downloaded router configurations apply?
2. With two tunnels and BGP on both, how would you make on-premises prefer one tunnel and use the other only if it fails?

## Reference

- [AWS, *Tunnel options for your Site-to-Site VPN connection*](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPNTunnels.html): two tunnels, each with a unique public IP address
- [AWS, *VpnTunnelOptionsSpecification*](https://docs.aws.amazon.com/AWSEC2/latest/APIReference/API_VpnTunnelOptionsSpecification.html): tunnel option defaults (DPD 30 s and `clear`, startup action `add`, lifetimes 28,800 s and 3,600 s, rekey margin 270 s), reserved inside CIDRs
- [AWS, *Site-to-Site VPN routing options*](https://docs.aws.amazon.com/vpn/latest/s2svpn/VPNRoutingTypes.html) and [*Route tables and route priority*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-route-priority.html): static preferred over BGP, AS path and MED, one primary tunnel, asymmetric routing
- [AWS, *Site-to-Site VPN quotas*](https://docs.aws.amazon.com/vpn/latest/s2svpn/vpn-limits.html): 100 routes to a virtual private gateway, 1,000 to a transit gateway
- [AWS, *Customer gateway options*](https://docs.aws.amazon.com/vpn/latest/s2svpn/cgw-options.html): reserved customer ASNs (7224, 9059, 10124, 17943); [*TransitGatewayRequestOptions*](https://docs.aws.amazon.com/AWSEC2/latest/APIReference/API_TransitGatewayRequestOptions.html): Amazon side ASN 64512
- [AWS, *Best practices for a customer gateway device*](https://docs.aws.amazon.com/vpn/latest/s2svpn/cgw-best-practice.html): AES-GCM covers encryption and authentication (Going deeper: counting the bytes)
- [Microsoft Learn, *VPN Gateway FAQ*, BGP](https://learn.microsoft.com/en-us/azure/vpn-gateway/vpn-gateway-vpn-faq): reserved ASNs, default AS 65515, 4,000 prefixes and "The BGP session is dropped"
- [Microsoft Learn, *Configure BGP for Azure VPN Gateway*](https://learn.microsoft.com/en-us/azure/vpn-gateway/configure-bgp): custom APIPA BGP addresses `169.254.21.0`–`169.254.22.255`
- [Google Cloud, *Create an HA VPN gateway to a peer VPN gateway*](https://docs.cloud.google.com/network-connectivity/docs/vpn/how-to/creating-ha-vpn): `/30` from `169.254.0.0/16`, private ASNs, IKEv2 recommended; [*Cloud Router quotas*](https://docs.cloud.google.com/network-connectivity/docs/router/quotas): 5,000 prefixes per peer, session reset
- [strongSwan, *swanctl.conf*](https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html): `if_id_in`/`if_id_out`, `start_action`, `dpd_delay`, `dpd_action`, `mobike`, rekey and lifetime defaults; [*Route-based VPNs*](https://docs.strongswan.org/docs/latest/features/routeBasedVpn.html): XFRM interfaces (Linux 4.19, strongSwan 5.8.0), interface ID in the policy selector, `install_routes`
- [RFC 3927, *Dynamic Configuration of IPv4 Link-Local Addresses*](https://www.rfc-editor.org/rfc/rfc3927.html) (the 169.254.0.0/16 link-local prefix; routers must not forward it, §7); [RFC 2409](https://www.rfc-editor.org/rfc/rfc2409.html) (IKEv1 Main Mode 6 messages, Aggressive Mode 3, Quick Mode 3); Azure VPN Gateway FAQ and Google Cloud Router quotas (BGP session dropped or reset above the prefix limit)
- [RFC 7296](https://www.rfc-editor.org/rfc/rfc7296.html) (IKEv2): §1.2 initial exchanges (four messages in two exchanges, replacing IKEv1's separate phases), §1.4.1 SAs in pairs, §2.4 liveness; [RFC 4555 §3.3](https://www.rfc-editor.org/rfc/rfc4555.html#section-3.3): MOBIKE moves IKE to port 4500
- [RFC 4303](https://www.rfc-editor.org/rfc/rfc4303.html) (ESP): §2 packet format, §3.1.2 tunnel mode, §3.4.3 anti-replay; [RFC 3602](https://www.rfc-editor.org/rfc/rfc3602.html): AES-CBC 16-byte IV and block padding; [RFC 4868 §2.3](https://www.rfc-editor.org/rfc/rfc4868.html#section-2.3): HMAC-SHA-256-128
- [RFC 4271 §9.1.2](https://www.rfc-editor.org/rfc/rfc4271.html#section-9.1.2): routes with an AS loop are excluded; [RFC 4486](https://www.rfc-editor.org/rfc/rfc4486.html): Cease subcode 1; [RFC 8538](https://www.rfc-editor.org/rfc/rfc8538.html): Hard Reset, subcode 9
- [Linux `net/ipv4/esp4.c`, `esp_output()`](https://github.com/torvalds/linux/blob/master/net/ipv4/esp4.c): padding rounded up to the cipher block size, no more
- [strongSwan `src/swanctl/commands/list_sas.c`](https://github.com/strongswan/strongswan/blob/master/src/swanctl/commands/list_sas.c): the `(mark|if_id)` field after each child SPI, `-` when no mark is set
- [FRR `lib/frrdistance.h`](https://github.com/FRRouting/frr/blob/master/lib/frrdistance.h): default distances, eBGP 20, static 1
- [FRR documentation, *BGP*](https://docs.frrouting.org/en/latest/bgp.html): `maximum-prefix` ("the BGP session will be destroyed"), `sender-as-path-loop-detection` (off by default), `bgp ebgp-requires-policy` (on under traditional defaults), `import vrf` and `import vrf route-map`
- Front matter of [RFC 2409](https://www.rfc-editor.org/rfc/rfc2409.html) (D. Harkins and D. Carrel, cisco Systems, November 1998), [RFC 4306](https://www.rfc-editor.org/rfc/rfc4306.html) (C. Kaufman, Ed., Microsoft, December 2005; obsoletes RFC 2407, 2408 and 2409) and [RFC 7296](https://www.rfc-editor.org/rfc/rfc7296.html) (C. Kaufman, P. Hoffman, Y. Nir, P. Eronen, T. Kivinen, October 2014)
- Jeff Barr, [*Introducing Amazon Virtual Private Cloud (VPC)*](https://aws.amazon.com/blogs/aws/introducing-amazon-virtual-private-cloud-vpc/), AWS News Blog, 25 August 2009 (limited beta; IPsec VPN to the customer's network; internet-bound traffic sent across that VPN; no internet-facing addresses; security groups not supported at first; VPN requirements)
