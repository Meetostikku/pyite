# WAN and VPN troubleshooting

## Introduction

**What this lab is.** This is the troubleshooting lab of the Wide Area Network (WAN) and Virtual Private
Networks (VPNs) module. Nothing new is taught here. Tickets arrive from users, and you find and fix each fault
yourself with the tools the earlier labs used.

**Where it came from.** The module's first lesson, `wan-primer`, tells how VPNs came about, and why running
your own tunnels over the Internet makes fault-finding your job rather than the carrier's. The same lesson gives the order to look in: the network
underneath first, then the tunnel, then the routing inside it.

**Where this lab fits.** It is the last lesson of the module. Its tickets draw on three earlier series:
`wan-ipsec-site-to-site` and `wan-ipsec-route-based-bgp` for Internet Protocol security (IPsec), and
`wan-wireguard-hub-allowed-ips` for WireGuard.

## Before you start

Every fault here comes from a topic you've met in this module:

- Internet Protocol Security (IPsec) with Internet Key Exchange version 2 (IKEv2):
  `wan-ipsec-site-to-site`. You should know the two exchanges that build a tunnel, the difference
  between an IKE and a child security association, and where strongSwan keeps its settings and its log;
- route-based tunnels with Border Gateway Protocol (BGP) inside: `wan-ipsec-route-based-bgp`. You should
  know how a route sends traffic into a tunnel interface, and how to check a BGP session;
- WireGuard: `wan-wireguard-hub-allowed-ips`. You should know what a peer is, what the handshake does,
  and how one server serves several remote workers.

## Scenario

You look after the Virtual Private Networks (VPNs) of a company with one branch and a head office,
its headquarters (HQ). `hq` and `branch` are the VPN gateways:

- An IPsec tunnel joins them. Its keys are agreed with IKEv2, run by strongSwan.
- External BGP (eBGP) runs inside the tunnel. It carries each site's Local Area Network (LAN) to
  the other.
- `hq` is also the WireGuard server for staff working from home.

Yesterday evening someone made "a few small changes" to the VPN gateways and the home worker's
laptop. This morning three tickets are waiting:

1. **Ticket 1, the network monitor:** "VPN `site` on hq: no security association since 18:40."
2. **Ticket 2, `pc2` (branch):** "I can't open anything on the HQ file server."
3. **Ticket 3, the home worker:** "The VPN app says I'm connected, but I can't reach the file
   server."

You may not see a ticket clearly until another one is fixed. That's normal: one fault often hides
another.

| Node | Role | Addresses |
|---|---|---|
| `pc1` | HQ file server | `10.1.0.10/24`, gateway `10.1.0.1` |
| `hq` | HQ VPN gateway | LAN `10.1.0.1`, Internet `198.51.100.2`, IPsec tunnel `ipsec0` `169.254.12.1/30`, WireGuard `wg0` `10.99.0.1/24` |
| `isp` | the Internet | routes the public addresses only |
| `branch` | branch VPN gateway | LAN `10.2.0.1`, Internet `203.0.113.2`, `ipsec0` `169.254.12.2/30` |
| `pc2` | branch PC | `10.2.0.10/24`, gateway `10.2.0.1` |
| `laptop` | home worker | broadband `192.0.2.2`, WireGuard `wg0` `10.99.0.3/24` |

The company's VPN design, from the change records:

- **hq–branch:** route-based IPsec.
  - Each gateway has an XFRM (transform) interface `ipsec0` with interface ID 42.
  - The connection `site` is in `/etc/swanctl/conf.d/vpn.conf`. It is IKEv2 with a pre-shared key
    (PSK) and the proposal `aes256gcm16-prfsha256-ecp256`. Its traffic selectors are 0.0.0.0/0,
    and its child security association (SA) is bound to interface ID 42.
  - eBGP runs between Autonomous System (AS) 65001 (`hq`) and AS 65002 (`branch`), over
    `169.254.12.0/30`.
- **Home workers:** WireGuard to `hq` on User Datagram Protocol (UDP) port 51820. Each laptop sends
  `10.99.0.0/24` and the HQ LAN `10.1.0.0/24` through the tunnel.

## Concepts for this lab

A VPN fails in one of three layers, and each has its own evidence. Work up from the bottom. A
problem in a lower layer makes every layer above it look broken too.

A tunnel makes this harder than ordinary routing, because it hides things on purpose. Seen from
inside, the whole Internet between the gateways is one hop. So a test through the tunnel tells you
*that* something is wrong, but not in which layer. You need a separate test for each one.

It also helps to know that two different programs are at work. Internet Key Exchange (IKE) was made
because setting up the shared state of a tunnel by hand doesn't scale
([Request for Comments (RFC) 7296 §1](https://www.rfc-editor.org/rfc/rfc7296.html#section-1)). On
these gateways strongSwan does that negotiation, and the Linux kernel encrypts the packets. By this
lesson's own reasoning, that split has a cost: each half can look healthy while the other isn't.

### 1. The underlay

The gateways' public addresses must reach each other, and the tunnel's ports must get through:

- UDP 500 and 4500 for IKE;
- IP protocol 50 for Encapsulating Security Payload (ESP), the encrypted data, or UDP 4500 when
  ESP is wrapped in UDP;
- UDP 51820 for this WireGuard server.

Test with `ping` between the public addresses. Then look at a capture on the Internet-facing
interface: do packets leave, and do answers come back?

Read the result carefully. A ping that works shows that the two addresses reach each other. It
doesn't show that the tunnel's own ports and protocol get through, because a firewall can treat
them differently. That is why the capture is the second step, not an optional extra.

<details class="deeper"><summary>Going deeper: why a healthy IKE SA shows port 4500</summary>

IKE starts on UDP 500. The healthy output below shows both gateways on port 4500 even though there
is no Network Address Translation (NAT) between them. Two rules lead there:

- **Request for Comments (RFC) 7296 §2.23.** When the NAT detection payloads in IKE_SA_INIT show a
  NAT, the peers move to UDP 4500 and wrap ESP in UDP.
- **RFC 4555 §3.3, IKEv2 Mobility and Multihoming (MOBIKE).** When both peers support MOBIKE and
  NAT traversal, the initiator moves to port 4500 for IKE_AUTH, even without a NAT. Then a later
  address change behind a NAT doesn't need a port change. strongSwan enables MOBIKE by default
  (`mobike = yes` in swanctl.conf).

So a firewall between the gateways must let through UDP 500 *and* UDP 4500. It must also pass IP
protocol 50 when there is no NAT and ESP isn't wrapped. A capture filtered on `udp port 500` alone
will show the first exchange and then appear to go silent.

</details>

### 2. The control plane: has the tunnel been negotiated?

For IPsec this is IKE. Two exchanges have to succeed:

1. **IKE_SA_INIT:** the peers agree a proposal (a set of algorithms) and run Diffie-Hellman to
   make shared keys.
2. **IKE_AUTH:** they prove who they are, and agree the child SA with its traffic selectors.

Each failure has its own message in strongSwan's log (`/var/log/charon.log` in this lab). The
*responder's* log is usually the clearer one, because it says why it refused. The initiator often
learns only that it was refused.

Why is the refusal so short? Partly it is caution. Before the IKE SA is protected by keys, anyone
could have forged the message that caused an error. The IKEv2 standard describes the choice as a
trade-off: answering helps an honest peer to find its mistake, but answering everything could make
the gateway part of a flood attack based on forged messages
([RFC 7296 §2.21.1](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.21.1)).

Later in the negotiation, an invalid secret, an invalid identity and an expired certificate should all produce the same
notification, that authentication failed
([RFC 7296 §2.21.2](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.21.2)). In strongSwan, the detail stays in
the log of the side that refused.

The same section of the standard explains a result that surprises people. The first child SA is agreed in the same
exchange as the authentication, but it can fail on its own. Then the IKE SA stays up with no child SA
under it, and no user traffic can pass. So always look for both.

Some lines you may meet, in no particular order:

| Log line | Whose log | Means |
|---|---|---|
| `looking for peer configs matching ...` followed by `no matching peer config found` | responder | the identity or addresses don't match any connection |
| `retransmit 1 of request` ... and nothing back | initiator | the underlay or a firewall: the other side never answered |
| `traffic selectors ... unacceptable` | responder | the traffic selectors don't overlap; the initiator sees `received TS_UNACCEPTABLE notify, no CHILD_SA built` |
| `received proposals: ...` then `configured proposals: ...` and `NO_PROPOSAL_CHOSEN` | responder | the two sides have no algorithm set in common |
| `received AUTHENTICATION_FAILED notify error` | initiator | the responder refused to authenticate it: read the responder's log for why |
| `tried 1 shared key for ... but MAC mismatched` | responder | the PSKs differ |

`swanctl --list-sas` shows what was agreed; `swanctl --list-conns` shows what is configured.
`swanctl --initiate --ike <name>` tries again now and prints the log of the attempt.

For WireGuard the control plane is the handshake. `wg show` prints `latest handshake` once it has
worked. No handshake means a problem with the keys, the endpoint or the underlay.

Don't wait for WireGuard to report a refusal. By design, it sends no answer to a sender that it can't
authenticate, so that strangers can't find it or make it store anything
([WireGuard paper §5.1](https://www.wireguard.com/papers/wireguard.pdf)). In practice this means that a
wrong key and a dead line look the same from the outside, and you compare the settings of both ends.

### 3. The data plane: does a packet go in, and come out the other side?

A tunnel can be up and still carry nothing. Negotiation proves that two gateways agree. It says
nothing about whether a user's packet finds its way in, or what happens to it at the far end.

The way to find out is to follow one packet and ask at each step whether it got that far. Counters
make this possible without opening the encryption: they say on which side of a step the packet was last
seen. An SA protects traffic one way only, so a tunnel needs a pair of them
([RFC 4301 §4.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.1)). That is why the commands below
show an in and an out counter.

Questions to ask, in order, on each gateway:

- **Is there a route into the tunnel?** Run `ip route get <destination>`. With a route-based
  tunnel, that route usually comes from BGP running inside the tunnel. So if BGP is down, there is
  no route.
- **Do the counters move?** There are three places to look:
  - `swanctl --list-sas` counts bytes in and out per child SA. Packets that go out on one gateway but
    never come in on the other point at the path between them. Packets that never go out point at the
    sending gateway.
  - `ip -s link show ipsec0` counts errors and drops on the interface.
  - `cat /proc/net/xfrm_stat` counts the drops of XFRM, the kernel's IPsec framework, by reason
    (`XfrmOutNoStates`, `XfrmOutPolBlock` and so on).
- **Do the traffic selectors cover the packet?** An SA carries only the addresses its selectors
  name. `ip xfrm policy` shows each policy's source and destination.
- **Does the tunnel interface hand the packet to the right SA?** An XFRM interface and an SA are
  tied together by the interface ID. `ip -d link show ipsec0` shows the interface's `if_id`, and
  `ip xfrm state` and `ip xfrm policy` show `if_id` on every SA and policy. Traffic routed into an
  interface finds only policies with the same ID.
- **Do small packets work but big ones fail?** ESP adds its own headers and trailer to every
  packet (RFC 4303 §2). So a packet that fits the link may not fit the tunnel, whose Maximum
  Transmission Unit (MTU) is smaller. Compare a small ping with a large one.
- **Is there a way back?** The far gateway needs a route for the reply into the tunnel too. Ask
  the same questions on the other end.
- **For WireGuard: is the destination in the peer's AllowedIPs?** On the *sending* side,
  AllowedIPs picks which peer gets a packet. A destination in no peer's list is refused before it
  is encrypted, and `ping` says so. On the *receiving* side, the packet's inner source address must
  be in that peer's AllowedIPs, or it is dropped. `wg show <interface> allowed-ips` lists both.

<details class="deeper"><summary>Going deeper: what the XFRM counters mean</summary>

The Linux kernel documentation (`xfrm_proc`) defines each counter in `/proc/net/xfrm_stat`. The
counters only ever grow, so read them twice, before and after a test, and look at what changed.
A selection:

| Counter | Kernel documentation's meaning |
|---|---|
| `XfrmInNoStates` | no state found for an inbound packet: Security Parameter Index (SPI), address or IPsec protocol wrong |
| `XfrmInStateProtoError` | protocol-specific error, for example a wrong key |
| `XfrmInStateSeqError` | sequence number out of the replay window |
| `XfrmInTmplMismatch` | the inbound SA is fine but no policy template matches it |
| `XfrmInNoPols` | the inbound SA is fine but no policy was found |
| `XfrmOutNoStates` | no state found for an outbound packet |
| `XfrmOutPolBlock` | an outbound policy discarded the packet |
| `XfrmAcquireError` | a state was used before it was fully negotiated |

The inbound counters belong to the receiving gateway and the outbound ones to the sender, so run
the command on both ends.

</details>

## How to work a ticket

```mermaid
flowchart TD
  A["Do the public addresses<br/>reach each other?"] -->|no| A1["underlay"]
  A -->|yes| B["Is the IKE SA / handshake up?"]
  B -->|no| B1["control plane: read the<br/>responder's log"]
  B -->|yes| C["Is there a route into<br/>the tunnel?"]
  C -->|no| C1["routing over the tunnel"]
  C -->|yes| D["Do packets go out on one side<br/>and come in on the other?"]
  D -->|no| D1["data plane: selectors, SA binding,<br/>MTU, return path, AllowedIPs"]
```

| Question | Where | Command |
|---|---|---|
| Do the gateways reach each other? | `hq`, `branch` | `ping -c2 203.0.113.2` |
| What did IKE say? | `hq`, `branch` | `tail -40 /var/log/charon.log` |
| What is configured, what is up? | `hq`, `branch` | `swanctl --list-conns`, `swanctl --list-sas` |
| Try again, and watch | `hq`, `branch` | `swanctl --initiate --ike site` |
| Is BGP up inside the tunnel? | `hq`, `branch` (vtysh) | `show bgp summary` |
| Which way does a packet go? | gateways | `ip route get 10.1.0.10` |
| What ties the interface to the SAs? | gateways | `ip -d link show ipsec0`, `ip xfrm state`, `ip xfrm policy` |
| What does the XFRM framework drop? | gateways | `cat /proc/net/xfrm_stat` |
| WireGuard: handshake, endpoint, AllowedIPs | `hq`, `laptop` | `wg show` |

### What healthy output looks like

You can only spot a bad answer if you know a good one. Here is `hq` once every ticket in this lab
is closed: the same design, working. This is real output, a few seconds after a ping from `pc2`:

```text
$ swanctl --list-sas
site: #4, ESTABLISHED, IKEv2, d10c1bfa6b7968e5_i 47f335923e09daae_r*   ← IKE SA up
  local  'hq.example.net' @ 198.51.100.2[4500]
  remote 'branch.example.net' @ 203.0.113.2[4500]
  AES_GCM_16-256/PRF_HMAC_SHA2_256/ECP_256         ← the algorithms in use
  established 29s ago, rekeying in 13157s
  any: #2, reqid 1, INSTALLED, TUNNEL, ESP:AES_GCM_16-256
    installed 29s ago, rekeying in 3283s, expires in 3931s
    in  caa84f13 (-|0x0000002a),   1484 bytes,    18 packets,     2s ago   ← (-|0x2a): the SA's interface ID
    out c75acb75 (-|0x0000002a),   1532 bytes,    19 packets,     2s ago   ← counters move both ways
    local  0.0.0.0/0
    remote 0.0.0.0/0

$ ip -d link show ipsec0 | grep -o "xfrm if_id [0-9a-fx]*"
xfrm if_id 0x2a                                    ← 0x2a is 42 in decimal
```

And a healthy WireGuard client, from `wan-wireguard-hub-allowed-ips`:

```text
peer: HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0=
  endpoint: 198.51.100.2:51820
  allowed ips: 10.99.0.0/24, 10.1.0.0/24, 10.2.0.0/24
  latest handshake: 7 seconds ago
  transfer: 476 B received, 564 B sent
  persistent keepalive: every 25 seconds
```

Change one thing at a time, then test again from the user's side. Fix the cause, not the
symptom. A static route around a broken tunnel isn't a fix.

## Part 1 — Ticket 1: the monitor

The monitor watches `swanctl --list-sas` on `hq`. Start there, then try a new attempt and read
the logs on both gateways.

```bash on:hq
swanctl --list-sas
swanctl --initiate --ike site
```

```vendors
ios-xe:
  cmd: show crypto ikev2 sa detailed
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/security/s1/sec-s1-cr-book/sec-cr-s3.html
junos:
  cmd: show security ike security-associations detail
  doc: https://networkingdocs.hpe.com/documentation/us/en/software/junos/cli-reference/topics/ref/command/show-security-ike-security-associations.html
```

```bash on:branch
tail -40 /var/log/charon.log
```

```show
title: "Initiator or responder: whose log to read"
text: Step through one IKE attempt and the two ways it can fail.
simulate:
  - caption: hq starts IKE_SA_INIT towards branch's public address on UDP port 500.
    send:
      - {path: [hq, isp, branch], label: "IKE_SA_INIT", color: "#1c7ed6"}
  - caption: If the underlay loses the packet, branch never sees it. hq's log shows only retransmits, and branch's log shows nothing at all.
    send:
      - {path: [hq, isp, branch], label: "retransmit", color: "#1c7ed6", drop: "lost"}
    ports: {hq:eth2: {text: "retransmit 1…", tone: warn}}
  - caption: If the packet arrives but branch refuses it, branch answers with an error notification. hq only learns that it was refused; branch's log says why.
    send:
      - {path: [branch, isp, hq], label: "error notify", color: "#c92a2a"}
    ports: {hq:eth2: null, branch:eth2: {text: "reason in log", tone: info}}
  - caption: So read both logs. Silence on the responder points at the path, a refusal points at the configuration, and the responder says which part.
```

```show
title: A healthy attempt in both logs
text: The baseline to compare against. One IKE attempt that worked, in charon.log on each end, from a throwaway run of wan-ipsec-site-to-site, the same pair of gateways.
simplifies: The date and thread columns and charon's [NET] packet lines are cut, and long payload lists end in "…". The run is of the healthy site-to-site lab, not of this lab's tickets.
scene:
  - {type: terminal, id: hq, host: "root@hq (initiator)", prompt: "#", from: "throwaway run of wan-ipsec-site-to-site, strongSwan 5.9.13 charon.log on hq"}
  - {type: terminal, id: br, host: "root@branch (responder)", prompt: "#", from: "throwaway run of wan-ipsec-site-to-site, strongSwan 5.9.13 charon.log on branch"}
simulate:
  - caption: The initiator's log starts with why it is initiating, here a packet that needed keys, and names the peer it is initiating to.
    run:
      hq:
        cmd: grep -E "acquire|initiat|IKE_SA_INIT" /var/log/charon.log
        out: |
          09:48:39 [KNL] creating acquire job for policy 10.1.0.10/32[icmp/8] === 10.2.0.10/32[icmp/8] …
          09:48:39 [IKE] initiating IKE_SA branch[1] to 203.0.113.2
          09:48:39 [ENC] generating IKE_SA_INIT request 0 [ SA KE No N(NATD_S_IP) N(NATD_D_IP) … ]
        hl: {"initiating IKE_SA branch[1] to 203.0.113.2": info}
  - caption: The responder's log names the initiator in its own words. A responder that logs nothing at all never received the packet.
    run:
      br:
        cmd: grep -E "initiat|IKE_SA_INIT" /var/log/charon.log
        out: |
          09:48:39 [ENC] parsed IKE_SA_INIT request 0 [ SA KE No N(NATD_S_IP) N(NATD_D_IP) … ]
          09:48:39 [IKE] 198.51.100.2 is initiating an IKE_SA
          09:48:39 [ENC] generating IKE_SA_INIT response 0 [ SA KE No N(NATD_S_IP) N(NATD_D_IP) … ]
        hl: {"198.51.100.2 is initiating an IKE_SA": info}
  - caption: Back on the initiator, the answer arrived and both sides chose the same proposal.
    run:
      hq:
        cmd: ""
        out: |
          09:48:39 [ENC] parsed IKE_SA_INIT response 0 [ SA KE No N(NATD_S_IP) N(NATD_D_IP) … ]
          09:48:39 [CFG] selected proposal: IKE:AES_GCM_16_256/PRF_HMAC_SHA2_256/ECP_256
        hl: {"selected proposal": ok}
  - caption: The responder checks the initiator's identity and key, and picks the peer config that matches. When a responder refuses, these lines are where it says why.
    run:
      br:
        cmd: grep -E "selected peer|authentication|established" /var/log/charon.log
        out: |
          09:48:39 [CFG] selected peer config 'hq'
          09:48:39 [IKE] authentication of 'hq.example.net' with pre-shared key successful
          09:48:39 [IKE] IKE_SA hq[1] established between 203.0.113.2[branch.example.net]...198.51.100.2[…
        hl: {"selected peer config 'hq'": ok, "with pre-shared key successful": ok}
  - caption: Both ends end with the child SA and its SPIs, each listing the other's in SPI as its out SPI.
    run:
      hq:
        cmd: grep -E "authentication of 'branch|CHILD_SA" /var/log/charon.log
        out: |
          09:48:39 [IKE] authentication of 'branch.example.net' with pre-shared key successful
          09:48:39 [IKE] CHILD_SA lans{2} established with SPIs c5249195_i c6d821c8_o and TS 10.1.0.0/24 === …
        hl: {"c5249195_i c6d821c8_o": ok}
      br:
        cmd: grep CHILD_SA /var/log/charon.log
        out: |
          09:48:39 [IKE] CHILD_SA lans{2} established with SPIs c6d821c8_i c5249195_o and TS 10.2.0.0/24 === …
        hl: {"c6d821c8_i c5249195_o": ok}
```

**Predict:** if the problem were in the underlay, what would the initiator's log show, and what
would the responder's log show?

**Task 1.** Get the IKE SA and its child SA between `hq` and `branch` up.

## Part 2 — Ticket 2: `pc2`

With the tunnel negotiated, follow `pc2`'s packet to `10.1.0.10` through `branch`, the tunnel and
`hq`.

```bash on:pc2
ping -c3 -W1 10.1.0.10
```

```bash on:branch
vtysh -c "show bgp summary"
ip route get 10.1.0.10
swanctl --list-sas
```

```show
title: Counters tell you where a packet stopped
text: Step through a healthy ping from pc2 to pc1 and the counters it moves.
simulate:
  - caption: pc2 sends to 10.1.0.10 through its gateway, branch.
    send:
      - {from: pc2, to: branch, label: "→ 10.1.0.10", color: "#e8590c"}
  - caption: branch's route points into ipsec0. The packet is encrypted with the outbound SA and leaves as ESP between the public addresses. branch's out counter goes up.
    send:
      - {path: [branch, isp, hq], label: "ESP", color: "#2b8a3e"}
    ports: {branch:eth2: {text: "out +1", tone: ok}}
  - caption: hq matches the packet's Security Parameter Index (SPI) to its inbound SA, decrypts, and forwards the original packet to pc1. hq's in counter goes up.
    send:
      - {from: hq, to: pc1, label: "→ 10.1.0.10", color: "#e8590c"}
    ports: {hq:eth2: {text: "in +1", tone: ok}}
  - caption: The reply does the same in the other direction. Out without a matching in on the far side means the packet was lost between them; no out at all means it never left.
    send:
      - {path: [pc1, hq, isp, branch, pc2], label: "reply", color: "#c2255c"}
```

**Predict:** suppose the IKE SA is ESTABLISHED and the child SA INSTALLED, but a ping fails.
Which counters in `swanctl --list-sas` would show that a packet left one gateway? How would they
look different if it was lost on the way, rather than never sent?

**Task 2.** Make `pc2` reach the HQ file server.

## Part 3 — Ticket 3: the home worker

The laptop says it is connected. Check that claim first, then follow a ping.

```bash on:laptop
wg show
ping -c3 -W1 10.1.0.10
```

```bash on:hq
wg show
```

```show
title: What "connected" means to WireGuard
text: Step through a WireGuard client's handshake and its first data packet.
simulate:
  - caption: The client sends a Handshake Initiation to its server's endpoint, here hq's 198.51.100.2:51820.
    send:
      - {path: [laptop, isp, hq], label: "Initiation", color: "#1c7ed6", pdu: {proto: "WireGuard Initiation", Type: "1", Size: "148 B", Dst port: "UDP 51820"}}
  - caption: The server checks the client's public key and answers. Both sides now have session keys; this is all a "connected" icon means.
    send:
      - {path: [hq, isp, laptop], label: "Response", color: "#1c7ed6", pdu: {proto: "WireGuard Response", Type: "2", Size: "92 B", Src port: "UDP 51820"}}
    ports: {laptop:eth1: {text: handshake ok, tone: ok}}
  - caption: Each data packet is then checked on both sides. The sender picks a peer by the destination address; the receiver checks the inner source address against that peer's allowed list.
    send:
      - {path: [laptop, isp, hq, pc1], label: "→ 10.1.0.10", color: "#e8590c"}
  - caption: A handshake proves the keys and the path. Whether a given network is reachable is decided per packet, by AllowedIPs and routes on both sides.
```

**Predict:** the handshake works, but a ping to `10.1.0.10` fails. How would `hq`'s transfer
counters in `wg show` tell you whether the packet never left the laptop, or reached `hq` and was
dropped there?

**Task 3.** Make the laptop reach the HQ file server.

**Close the tickets:** for each one, write a sentence for the user and a sentence for IT. Say what
was wrong, on which device, and what would have caught it before a user did.

## Implementation notes

- The gateways' IPsec settings are in `/etc/swanctl/conf.d/vpn.conf`. After editing it, run
  `swanctl --load-all`. A changed connection is replaced, so run `swanctl --initiate --ike site`
  (or wait for `start_action`) to bring it up again.
- WireGuard is set with `wg set` on the running interface. A change is lost if the lab restarts.
  That's fine here, because the checks look at the running state.
- BGP runs in FRRouting (FRR), configured with vtysh. Once the tunnel carries packets, give the
  session a few seconds to reach Established before you test from `pc2`.
- `isp` is not yours: it routes and does nothing else.

## Summary

- A VPN fails in one of three layers: the underlay, the control plane or the data plane. Work up from the bottom, because a problem in a lower layer makes every layer above it look broken.
- A tunnel hides the network under it. A test through the tunnel shows that something is wrong, but not in which layer, so each layer needs its own test.
- One program negotiates the tunnel and the kernel encrypts the packets. Either half can look healthy while the other isn't.
- When a negotiation is refused, the responder's log usually says why. The initiator often learns only that it was refused, and silence points at the path.
- An established tunnel proves that two gateways agree. It doesn't prove that a user's packet gets through.
- To find where a packet stops, follow it step by step and compare the counters on both ends, before and after a test.
- WireGuard sends no answer to a peer it can't authenticate, so compare the settings of both ends instead of waiting for an error.
- Change one thing at a time, fix the cause and not the symptom, and test again from the user's side.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Underlay | The network between the gateways' public addresses | 1. The underlay |
| Control plane | The negotiation that sets a tunnel up: IKE, or the WireGuard handshake | 2. The control plane: has the tunnel been negotiated? |
| Initiator | The gateway that starts a negotiation | 2. The control plane: has the tunnel been negotiated? |
| Responder | The gateway that answers it, and whose log usually says why it refused | 2. The control plane: has the tunnel been negotiated? |
| IKE security association (SA) and child SA | The protected conversation between the gateways, and the pair of keys for user traffic under it | 2. The control plane: has the tunnel been negotiated? |
| Data plane | The path of a user's packet into the tunnel and out at the far end | 3. The data plane: does a packet go in, and come out the other side? |
| In and out counters | What each gateway has received and sent on an SA, one direction each | 3. The data plane: does a packet go in, and come out the other side? |
| XFRM counters | The Linux kernel's count of dropped IPsec packets by reason; they only grow | 3. The data plane: does a packet go in, and come out the other side? |

## Verify

From the **Checks** panel, or in a terminal:

```console
labctl check wan-troubleshooting
```

## Further consideration

1. All three faults came from one evening's changes. What would a short checklist for VPN changes
   contain, run on both ends of every tunnel touched?
2. The monitor caught one fault and missed the others. What should it check on each tunnel besides
   "is an SA installed"?
3. A home worker's "connected" icon reflects the handshake. Which test would tell them, and the
   help desk, whether the networks they need are actually reachable?
4. Write the six commands you'd run, in order, for any "the VPN is up but nothing works" ticket.

## Reference

- [RFC 7296](https://www.rfc-editor.org/rfc/rfc7296.html): Internet Key Exchange Protocol Version 2 (IKEv2); [§2.23](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.23): NAT detection and the move to UDP 4500 (Going deeper)
- [RFC 7296 §1](https://www.rfc-editor.org/rfc/rfc7296.html#section-1), [§2.21.1](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.21.1) and [§2.21.2](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.21.2): why IKE exists, how much a refusal should say, and a child SA that fails while the IKE SA stays up (Concepts, control plane)
- S. Kent and K. Seo, [RFC 4301 §4.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.1), "Security Architecture for the Internet Protocol", December 2005: an SA protects one direction only (Concepts, data plane)
- Jason A. Donenfeld, [WireGuard: Next Generation Kernel Network Tunnel](https://www.wireguard.com/papers/wireguard.pdf), §5.1: no answer to unauthenticated packets (Concepts, control plane)
- [RFC 4303](https://www.rfc-editor.org/rfc/rfc4303.html): IP Encapsulating Security Payload (ESP); §2, the headers and trailer ESP adds (Concepts, data plane)
- [strongSwan: swanctl.conf](https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html):
  every connection and child option
- [strongSwan: route-based VPNs](https://docs.strongswan.org/docs/latest/features/routeBasedVpn.html):
  XFRM interfaces and interface IDs
- [WireGuard](https://www.wireguard.com/): cryptokey routing and AllowedIPs
- [RFC 4555 §3.3](https://www.rfc-editor.org/rfc/rfc4555.html#section-3.3): MOBIKE moves IKE to port 4500 when both peers support it and NAT traversal (Going deeper)
- [Linux kernel documentation, XFRM proc](https://docs.kernel.org/networking/xfrm/xfrm_proc.html): the `/proc/net/xfrm_stat` counters (Going deeper)
- [strongSwan source, ike_auth.c](https://github.com/strongswan/strongswan/blob/master/src/libcharon/sa/ikev2/tasks/ike_auth.c): the log lines `looking for peer configs matching` and `no matching peer config found`; [proposal.c](https://github.com/strongswan/strongswan/blob/master/src/libstrongswan/crypto/proposal/proposal.c) for `received proposals` and `configured proposals`; [psk_authenticator.c](https://github.com/strongswan/strongswan/blob/master/src/libcharon/sa/ikev2/authenticators/psk_authenticator.c) for `MAC mismatched`; `ike_auth.c` also logs `received %N notify error` on the initiator; [task_manager_v2.c](https://github.com/strongswan/strongswan/blob/master/src/libcharon/sa/ikev2/task_manager_v2.c) for the retransmit log line; [child_create.c](https://github.com/strongswan/strongswan/blob/master/src/libcharon/sa/ikev2/tasks/child_create.c) for `traffic selectors ... unacceptable` and `received %N notify, no CHILD_SA built` (Concepts table)
