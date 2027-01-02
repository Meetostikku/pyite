# Roaming: the laptop changes networks

## Introduction

**What this lab is about.** A laptop changes networks all day: office, home Wi-Fi, a phone hotspot. Each change
gives it a new address on the Internet. **Roaming** is a tunnel surviving that change without a reconnect. With
WireGuard it needs no extra message and no setting, because a peer is known by its key, not by its address.

**Where it came from.** `wan-wireguard-point-to-point` tells where WireGuard came from. The problem of a moving
laptop is older. Internet Protocol security (IPsec) binds its tunnels to a pair of addresses, and needed a
separate extension for the change: IKEv2 Mobility and Multihoming (MOBIKE), published in June 2006
([Request for Comments (RFC) 4555](https://www.rfc-editor.org/rfc/rfc4555.html)). "A peer is a key, not an
address" below compares the two designs.

**Where this lab fits.** This is the last of three labs in the WireGuard series of the Wide Area Network (WAN)
and Virtual Private Networks (VPNs) module. It takes the laptop of `hub-allowed-ips`, with its tunnel to the hub
`hq`, and moves it from home Wi-Fi to a phone hotspot. After this series come the Dynamic Multipoint VPN
(DMVPN) labs, starting with `wan-dmvpn-mgre-nhrp`.

## Before you start

- `wan-wireguard-hub-allowed-ips`: the laptop's tunnel to the hub. The hub has no endpoint configured for the laptop and learns it from the laptop's packets, and the laptop sends a persistent keepalive.
- Default routes and administrative distance: of two routes to the same prefix, the router uses the one with the smaller distance.

## Scenario

The `laptop` is connected to headquarters (HQ) through its WireGuard tunnel to the hub `hq`. It uses home Wi-Fi (`eth1`, `192.0.2.2`). Then the Wi-Fi drops, and the laptop falls back to a phone hotspot (`eth2`, `192.0.2.6`). With many Virtual Private Network (VPN) protocols this means a reconnect, a new login and broken sessions. In this lab you watch WireGuard carry on as if nothing happened.

| Node | Uplink before | Uplink after | `wg0` |
|---|---|---|---|
| `laptop` | Wi-Fi `eth1` `192.0.2.2` (default route, distance 1) | hotspot `eth2` `192.0.2.6` (floating default route, distance 200) | `10.99.0.3` |
| `hq` | `198.51.100.2:51820` | unchanged | `10.99.0.1` |

A floating route is a backup: its distance is larger, so it is used only when the better route is gone.

## Concepts for this lab

### A peer is a key, not an address

In Internet Protocol Security (IPsec), an Internet Key Exchange (IKE) security association (SA) is bound to a pair of addresses. When one address changes, the tunnel breaks. The exception is when both sides support IKEv2 Mobility and Multihoming (MOBIKE), Request for Comments (RFC) 4555, and signal the change.

The people who wrote MOBIKE describe the same scene as this lab: a user leaves the office Ethernet for a wireless network, and later for a mobile network. Without help, the tunnel has to be built again each time. That costs several round trips and expensive calculations, and it may ask the user to log in once more, for example with a token card ([RFC 4555 §1.1](https://www.rfc-editor.org/rfc/rfc4555.html#section-1.1)).

WireGuard sidesteps the question. A session belongs to a public key. The endpoint is just "where the last authenticated packet from this key came from":

- Every time `hq` receives a packet that decrypts and authenticates correctly with the laptop's session, it sets the laptop's endpoint to that packet's outer source address and port.
- Forged packets can't move the endpoint: they don't authenticate, so they are dropped before the endpoint is touched.

This is called **roaming**, and it works in both directions: if `hq` moved, the laptop would follow it too, as long as one side can still reach the other.

The paper compares it with Mosh, a remote shell that survives changing networks in the same way ([WireGuard paper §2.1](https://www.wireguard.com/papers/wireguard.pdf)). What it buys is speed and simplicity: no extra message, no extra state, no setting. The first ordinary packet from the new place is also the announcement.

It has a cost, and the project publishes it under the name "Roaming Mischief". The *inside* of a packet is authenticated, but its outer source address is not: a Network Address Translation (NAT) router has to be able to change it.

So an attacker who sits **on the path** can rewrite the outer address of a genuine packet, and the hub will then send its replies there. The attacker gains a position to relay or drop traffic, not to read it, because the packets stay encrypted. An attacker who isn't on the path can't do this ([Known Limitations](https://www.wireguard.com/known-limitations/)). The paper's answer is that such an attacker could already drop every packet ([WireGuard paper §2.1](https://www.wireguard.com/papers/wireguard.pdf)).

```mermaid
stateDiagram-v2
  [*] --> WiFi: handshake from 192.0.2.2:33861
  WiFi --> Hotspot: authenticated packet from 192.0.2.6:33861
  Hotspot --> WiFi: authenticated packet from 192.0.2.2:33861
  note right of WiFi: hq sends to the endpoint it saw last
```

### What the laptop does on its side

Nothing WireGuard-specific. The laptop's routing table decides which uplink the outer User Datagram Protocol (UDP) packets leave on. The kernel picks the source address of that uplink. When the Wi-Fi route goes away, the floating route via the hotspot takes over. The next WireGuard packet simply leaves from `192.0.2.6`. The session keys don't change, so there is no new handshake.

One way to see why this works: the inner and outer addresses have separate jobs. Programs on the laptop talk from the tunnel address, which stays the same. Only the outer address, which programs never see, follows the uplink.

So what decides how fast the laptop recovers is not WireGuard but how fast its routing table notices that the Wi-Fi is gone. A link that goes down is noticed at once. A Wi-Fi that stays associated but carries nothing is not, and WireGuard would keep sending into it.

<details class="deeper"><summary>Going deeper: roaming, step by step in the Linux implementation</summary>

**On the receiving side (`hq`).** For every incoming type 4 message the Linux driver (`drivers/net/wireguard/receive.c`) does, in order:

1. find the session from the receiver index;
2. decrypt and check the Poly1305 tag;
3. check the counter against the anti-replay window;
4. only then copy the packet's outer source address and port into the peer's endpoint;
5. check the inner source against the peer's AllowedIPs and deliver.

Step 4 coming after steps 2 and 3 is what keeps outsiders away. A forged packet fails the tag. A captured packet replayed from a new address fails the counter check, as long as the original has already arrived. So neither can move the endpoint. What these checks don't cover is the outer address of a genuine packet, changed on its way by someone on the path.

Step 5 comes after step 4. So a packet with a forbidden inner source is dropped, but it has already updated the endpoint: it did come from the right key.

Handshake messages also update the endpoint once they are verified.

**On the sending side (the laptop).** WireGuard remembers, per peer, the source address and egress interface it last used. That way it doesn't redo source selection for every packet. The routing table may later return a different interface (here `eth2` instead of `eth1`). Then WireGuard throws the cached source away and lets the kernel choose the address of the new egress interface, `192.0.2.6`. The UDP port belongs to `wg0`'s socket, not to an interface, so it stays 33861.

**Compared with IPsec MOBIKE.** MOBIKE (RFC 4555) does the same job with explicit signaling. The IKE initiator decides the addresses. From its new address it sends an INFORMATIONAL request with an `UPDATE_SA_ADDRESSES` notification. That authenticated exchange updates the security associations' (SAs') addresses (RFC 4555 §3.5, §4.2.4). WireGuard needs no signaling because every data packet is already authenticated and carries the information.

The explicit exchange buys something that WireGuard gives up. Before it moves the traffic, a MOBIKE peer should by default check that the other side really answers at the new address ([RFC 4555 §3.7](https://www.rfc-editor.org/rfc/rfc4555.html#section-3.7)). The stated reason is to limit "third party bombing", where a peer points a stream of traffic at a victim's address ([RFC 4555 §5.3](https://www.rfc-editor.org/rfc/rfc4555.html#section-5.3)).

WireGuard has no such round trip: it switches on the first packet. MOBIKE also covers tunnel mode only ([RFC 4555 §1.2](https://www.rfc-editor.org/rfc/rfc4555.html#section-1.2)).

</details>

### Who has to speak first

`hq` can only learn the new endpoint when the laptop sends something. If the laptop is idle at the moment it moves, `hq`'s traffic goes to the old address and is lost.

That is the second job of **persistent keepalive**. With `persistent-keepalive 25`, the laptop sends an authenticated keepalive once 25 seconds have passed without a packet in either direction. After a move nothing more arrives from the hub, which still sends to the old address. So `hq` learns the new address within about 25 seconds, even if no user traffic flows.

Up to 25 seconds of lost traffic is the worst case, and it hits only traffic that starts at the office side: a call coming in, or a server pushing data. If the person at the laptop does anything at all, the gap closes with the first packet. A shorter interval narrows the gap and sends more packets; WireGuard leaves that choice to you.

This only works while one end stays put. If both ends move at once, each sends to where the other used to be, and WireGuard has no meeting point to ask. MOBIKE has the same limit: it lets both sides move, but leaves simultaneous movement, which would need a "rendezvous" mechanism, out of scope ([RFC 4555 §1.2](https://www.rfc-editor.org/rfc/rfc4555.html#section-1.2)). The hub's fixed public address is what makes the laptop's freedom possible.

## Part 1: move the laptop

In this Part the laptop's Wi-Fi fails and it falls back to a phone hotspot with a new public address. Step through how `hq` follows it without a new handshake:

```show
title: Roaming from Wi-Fi to the hotspot
text: Simulated. No handshake, no reconnect; hq follows the authenticated packets.
start:
  ports:
    hq:eth2: {text: "laptop @ 192.0.2.2", tone: info}
simulate:
  - caption: The laptop's traffic leaves on Wi-Fi from 192.0.2.2:33861; hq sends replies there.
    send:
      - {path: [laptop, isp, hq], label: "Data from .2", color: "#2b8a3e", pdu: {proto: "WireGuard data", Type: "4", Src address: "192.0.2.2", Dst address: "198.51.100.2", Dst port: "51820"}}
      - {path: [hq, isp, laptop], label: "Data to .2", color: "#2b8a3e", at: 1.4}
  - caption: The Wi-Fi link fails. The laptop's floating default route via the hotspot takes over.
    links: {isp:eth3: down}
  - caption: The next packet, a ping or a keepalive, leaves from 192.0.2.6:33861 with the same session keys.
    send:
      - {path: [laptop, isp, hq], label: "Data from .6", color: "#2b8a3e", pdu: {proto: "WireGuard data", Type: "4", Src address: "192.0.2.6", Dst address: "198.51.100.2", Dst port: "51820"}}
  - caption: It authenticates, so hq updates the laptop's endpoint and replies to the hotspot address.
    send:
      - {path: [hq, isp, laptop], label: "Data to .6", color: "#2b8a3e"}
    ports:
      hq:eth2: {text: "laptop @ 192.0.2.6", tone: ok}
```

```show
title: The endpoint moves, the handshake doesn't
text: hq's view of the laptop before and after the Wi-Fi cable is pulled, from a throwaway run of this lab.
simplifies: branch's lines are cut from the outputs; the port (35848 in this run) is random.
scene: {type: terminal, host: "root@hq", prompt: "#", from: "wan-wireguard-roaming, wg show and tcpdump on hq (Task 1)"}
simulate:
  - caption: On Wi-Fi, the laptop's endpoint is 192.0.2.2. latest-handshakes is seconds since 1970.
    run:
      cmd: wg show wg0 endpoints; wg show wg0 latest-handshakes
      out: |
        hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=	192.0.2.2:35848
        hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=	1797707767
      hl: {"192.0.2.2:35848": info, "1797707767": info}
  - caption: The cable is pulled and the laptop pings over the hotspot. Its data packets now arrive from 192.0.2.6, same port, and hq answers there.
    run:
      cmd: tcpdump -lnni eth2 udp port 51820
      out: |
        19:17:11.222952 IP 192.0.2.6.35848 > 198.51.100.2.51820: UDP, length 128
        19:17:11.223343 IP 198.51.100.2.51820 > 192.0.2.6.35848: UDP, length 128
      hl: {"192.0.2.6.35848": ok}
  - caption: The endpoint has moved. The handshake time has not; no new handshake was needed.
    run:
      cmd: wg show wg0 endpoints; wg show wg0 latest-handshakes
      out: |
        hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=	192.0.2.6:35848
        hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=	1797707767
      hl: {"192.0.2.6:35848": ok, "1797707767": info}
```

**Predict.** The card shows `hq` following the laptop without a handshake. On `hq`, `wg show wg0 latest-handshakes` prints a timestamp per peer. Will the laptop's timestamp still change during this lab, and if so, why? And would the laptop's port stay the same if a Network Address Translation (NAT) router sat in front of the hotspot?

**Task 1.** Take the laptop off its Wi-Fi. Do one of these two: in a terminal, pull the `isp`–`laptop` Wi-Fi cable; or, on the laptop itself, turn `eth1` off:

```console
labctl link wan-wireguard-roaming isp:eth3 down
```

```bash on:laptop
ip link set eth1 down
```

Watch the routing table choose the hotspot, then send traffic:

```on:laptop
show ip route 0.0.0.0/0
```

```text
Routing entry for 0.0.0.0/0
  Known via "static", distance 1, metric 0
    192.0.2.1 inactive, weight 1

Routing entry for 0.0.0.0/0
  Known via "static", distance 200, metric 0, best
  * 192.0.2.5, via eth2, weight 1
```

```bash on:laptop
ping -c3 -W1 -I 10.99.0.3 10.1.0.10
```

```bash on:hq
wg show wg0 endpoints
wg show wg0 latest-handshakes
```

```text
j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ=	203.0.113.2:51820
hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=	192.0.2.6:33861
j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ=	1796617039
hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=	1796617033
```

```show
title: The laptop's tunnel on its new uplink
text: Live. WireGuard packets on isp–laptop's hotspot link after the move.
live: {link: "isp:eth4", filter: "udp port 51820", label: "WireGuard", color: "#2b8a3e"}
```

### What happened

The first authenticated packet from `192.0.2.6:33861` moved the laptop's endpoint on `hq`. No handshake was needed, so the move itself didn't change `latest-handshakes` (seconds since 1970). The port stayed 33861 because the laptop's `wg0` socket keeps its port (yours is random). Only the address changed, because routing picked a different egress interface. The pings never failed.

Had there been a NAT router in front of the hotspot, the port `hq` saw could have changed too. `hq` would have followed that just the same.

That case is common in real networks, because a new network usually brings its own address translator. The endpoint is therefore an address *and* a port, and WireGuard updates both together.

The timestamp still moves on its own. The laptop's keepalives keep the session in use, so the session renews its keys about every two minutes (`REKEY_AFTER_TIME`, 120 s). Each keepalive is an empty data packet, and sending one runs the Linux driver's `keep_key_fresh()` check. In a test run the timestamp advanced every 125 to 135 seconds. If yours changed, check whether that happened at the moment of the move or on the two-minute rhythm.

Leave the laptop on the hotspot until you have run the checks under **Verify**: they look for it there. Then bring the Wi-Fi back: `labctl link wan-wireguard-roaming isp:eth3 up`, or `ip link set eth1 up` on the laptop. Within one keepalive interval, `hq` shows the endpoint back at `192.0.2.2:33861`.

> **Think about it:** roaming needs at least one side with a stable, reachable address. What happens if *both* peers move at the same moment?

```quiz
question: "The laptop moved to the hotspot. What did hq need in order to follow it?"
choices:
  - text: "One authenticated packet from the laptop's new address"
    correct: true
    why: "WireGuard updates a peer's endpoint from the source of each packet that authenticates."
  - text: "A new handshake with a new key"
    why: "The move caused no handshake: the session continued with the same keys, and only the regular two-minute rekey changes latest-handshakes."
  - text: "A configuration change on hq with the new endpoint"
    why: "Nothing changed on hq; roaming is automatic."
```
```quiz
question: "Why does the laptop, and not hq, use persistent keepalive?"
choices:
  - text: "The laptop is the side that moves and may sit behind NAT; its keepalives refresh mappings and tell hq where it is"
    correct: true
    why: "Only the side whose address can change or that is behind a NAT needs to keep speaking."
  - text: "hq has no way to send keepalives"
    why: "Either side can be configured with persistent-keepalive; it's not useful on hq here."
  - text: "Keepalives renew the session keys"
    why: "Keys are renewed by handshakes every two minutes of use; keepalives are empty data packets."
```

## Summary

- A WireGuard session belongs to a public key and not to an address. The endpoint is only where the last authenticated packet from that key came from.
- When a peer's packet authenticates, the receiver takes over its outer source address and port. No extra message, setting or new handshake is involved.
- The driver updates the endpoint only after the authentication tag and the replay counter have been checked, so an outsider's forged packet can't move it.
- An attacker on the path can rewrite the outer address of a genuine packet. That can redirect or stop the traffic, but not decrypt it.
- The moving side has to speak first. Persistent keepalive limits the gap to about 25 seconds when the laptop is otherwise idle.
- One end has to stay reachable. If both move at once, each sends to where the other used to be.
- You took the laptop off its Wi-Fi. The hub's endpoint for it changed to the hotspot address, the port stayed the same, and the pings never failed.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Roaming | A peer's endpoint follows the source of its authenticated packets | A peer is a key, not an address |
| MOBIKE | The IKEv2 extension that signals an address change in a separate exchange | A peer is a key, not an address |
| Roaming Mischief | The project's name for an on-path attacker rewriting the outer address of a genuine packet | A peer is a key, not an address |
| Inner address | The laptop's tunnel address, which programs use and which stays the same | What the laptop does on its side |
| Outer address | The address of the current uplink, which programs never see | What the laptop does on its side |
| Third party bombing | A peer pointing a stream of traffic at a victim's address | What the laptop does on its side |
| Persistent keepalive | An empty authenticated packet that also tells the hub where the laptop is now | Who has to speak first |
| Simultaneous movement | Both ends changing address at once, which WireGuard and MOBIKE don't solve | Who has to speak first |

## Verify

```console
labctl check wan-wireguard-roaming
```

## Security lens

- Only authenticated packets move the endpoint, so an attacker elsewhere on the Internet can't move it by spoofing the laptop's address. An attacker on the path can, by rewriting the outer address of a genuine packet. That can redirect or stop the traffic, but not decrypt it. If a peer never moves, a firewall rule that allows only its known address removes this possibility ([Known Limitations](https://www.wireguard.com/known-limitations/)).
- A captured packet replayed from another address fails the counter (replay) check, which runs before the endpoint is updated. The check protects you once the original packet has arrived.
- The hub reveals nothing about where its peers are to outsiders, but `wg show` on the hub is a live location log of every user. Treat hub access as sensitive.

## Further consideration

1. A long-running Transmission Control Protocol (TCP) session from the laptop to `pc1` survived the move. Why? Which addresses does that TCP session use?
2. Could the same roaming work for a site-to-site tunnel between two offices with dynamic addresses? What does each side need to keep doing?

## Reference

- [WireGuard whitepaper §2.1](https://www.wireguard.com/papers/wireguard.pdf): built-in roaming and endpoint updates
- [Linux drivers/net/wireguard/send.c](https://github.com/torvalds/linux/blob/v6.8/drivers/net/wireguard/send.c): `wg_packet_send_keepalive()` and `keep_key_fresh()`, the rekey check every sent data packet, keepalives included, passes through
- [WireGuard: Quick start](https://www.wireguard.com/quickstart/): persistent keepalive and NAT
- [Linux WireGuard source: drivers/net/wireguard/receive.c, socket.c](https://github.com/torvalds/linux/tree/v6.8/drivers/net/wireguard): order of checks before the endpoint update, source caching
- [RFC 4555](https://www.rfc-editor.org/rfc/rfc4555.html): MOBIKE, IPsec's way of handling the same problem
- [wg(8)](https://git.zx2c4.com/wireguard-tools/about/src/man/wg.8): the endpoint follows "the most recent source IP address and port of correctly authenticated packets"
- [WireGuard: Known Limitations](https://www.wireguard.com/known-limitations/): "Roaming Mischief", what an attacker on the path can and can't do
- [Linux drivers/net/wireguard/timers.c](https://github.com/torvalds/linux/blob/v6.8/drivers/net/wireguard/timers.c): the persistent keepalive timer restarts at every authenticated packet
- [RFC 4555 §1.1](https://www.rfc-editor.org/rfc/rfc4555.html#section-1.1), [§1.2](https://www.rfc-editor.org/rfc/rfc4555.html#section-1.2), [§3.7](https://www.rfc-editor.org/rfc/rfc4555.html#section-3.7), [§5.3](https://www.rfc-editor.org/rfc/rfc4555.html#section-5.3) (P. Eronen, June 2006): why MOBIKE exists, what it leaves out, the address check
- P. Eronen, [RFC 4555](https://www.rfc-editor.org/rfc/rfc4555.html), "IKEv2 Mobility and Multihoming Protocol (MOBIKE)", June 2006 (Introduction)
