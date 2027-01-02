# Encrypting the overlay with IPsec

## Introduction

**What this lab builds.** The Dynamic Multipoint Virtual Private Network (DMVPN) overlay of
`wan-dmvpn-mgre-nhrp` carries every packet in plain view, because Generic Routing Encapsulation (GRE) wraps
packets but doesn't encrypt them. This lab protects the whole overlay with Internet Protocol security (IPsec):
each GRE packet between two routers is encrypted as it leaves, and each pair of routers that talk gets its own
keys, agreed on demand.

**Where it came from.** `wan-dmvpn-mgre-nhrp` tells where the Next Hop Resolution Protocol (NHRP) and DMVPN
came from. Encryption was part of the design from its first phase: Cisco's documentation describes DMVPN Phase 1,
in release 12.2(13)T of its router software, as GRE tunnels, IPsec encryption and NHRP combined
([Cisco, DMVPN feature information](https://www.cisco.com/en/US/docs/ios-xml/ios/sec_conn_dmvpn/configuration/15-2mt/sec-conn-dmvpn-dmvpn.html)).

**Where this lab fits.** This is the second of three labs in the DMVPN series of the Wide Area Network (WAN)
and VPNs module. It encrypts the overlay that `mgre-nhrp` built; `spoke-shortcuts` then lets two spokes build
a direct tunnel. The IPsec ideas come from `wan-ipsec-site-to-site`.

## Before you start

- `wan-dmvpn-mgre-nhrp`: the overlay this lab protects. It has one multipoint Generic Routing Encapsulation (GRE) interface per router, spokes that register with the hub, and a routing protocol on top.
- `wan-ipsec-site-to-site`: Internet Key Exchange (IKE) version 2 (IKEv2), security associations (SAs) and the Encapsulating Security Payload (ESP). You should know that an IKE SA carries child SAs, what traffic selectors do, and how tunnel mode wraps a packet.

## Scenario

The hub and the two spokes now share a multipoint Generic Routing Encapsulation (GRE) overlay, with Next Hop Resolution Protocol (NHRP) registration and Border Gateway Protocol (BGP) on top. Every packet still crosses the Internet in plain view. In this lab you protect the whole overlay with Internet Protocol Security (IPsec). Each pair of routers that talk gets one IKEv2 SA, created on demand.

| Node | Internet address | Overlay `gre1` |
|---|---|---|
| `hub` | `198.51.100.2` | `10.255.0.1` |
| `spoke1` | `203.0.113.2` | `10.255.0.2` |
| `spoke2` | `192.0.2.2` | `10.255.0.3` |

strongSwan's `charon`, the IKE daemon, is running on all three, with no connections loaded.

## Concepts for this lab

### Why GRE plus IPsec, and not just IPsec

The IPsec labs used a route-based tunnel per peer. By our reasoning, that gets harder to manage as branches multiply and their addresses change. Every new branch means another tunnel, interface and policy on each router it talks to. Dynamic Multipoint Virtual Private Network (DMVPN) style designs split the jobs instead:

| Layer | Does | Protocol |
|---|---|---|
| Overlay | one interface for every peer, carries any protocol and multicast | multipoint GRE |
| Address resolution | which Internet address belongs to which overlay address | NHRP |
| Protection | encrypt and authenticate everything between two routers | IPsec |
| Routing | which Local Area Networks (LANs) live behind which overlay address | BGP |

IPsec here only has to protect one thing: GRE packets between two routers' Internet addresses. That has two results:

- Each SA's traffic selectors (the rule for which packets it protects) are tiny: "GRE from my address to your address" (`dynamic[gre]`).
- IPsec runs in **transport mode**. The GRE packet already has an outer IP header between the two routers, so ESP doesn't need to add another one.

Why wrap in GRE first and encrypt second? The DMVPN draft, the expired Internet-Draft that describes the design, gives one reason: to support layer 2 based protocols efficiently, all packets and frames are encapsulated in GRE first, and it lists non-IP protocols such as plain Ethernet among those supported natively ([DMVPN draft §1](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-1)).

It also points out a saving: GRE over IPsec needs a single pair of IPsec SAs between two nodes, with less negotiation and less reprogramming when more networks appear between them ([DMVPN draft §3](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-3)).

The split has a price, and the IPsec architecture states it. When a gateway uses transport mode to protect a tunnel, IPsec sees only the outer addresses and "GRE". Its access control is then significantly limited, because it can't check the addresses of the packets inside. The architecture allows the setup, and says to evaluate it carefully ([Request for Comments (RFC) 4301 §4.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.1)).

Our reading of that limit: a partner's router with a valid key can send any inner source and destination into your overlay. If you want rules about that, you need a firewall on the GRE interface.

```figure
type: stack
title: pc2's ping to pc1 on the Internet, GRE inside ESP transport mode
layers:
  - {name: Outer IPv4, bytes: 20, note: "203.0.113.2 → 198.51.100.2, protocol 50"}
  - {name: ESP header, bytes: 8, note: "SPI, sequence number", highlight: true}
  - {name: IV, bytes: 8}
  - {name: GRE, bytes: 8, note: "key 42", group: encrypted}
  - {name: Inner IPv4, bytes: 20, note: "10.2.0.10 → 10.1.0.10", group: encrypted}
  - {name: ICMP echo, bytes: 64, group: encrypted}
  - {name: ESP trailer, bytes: 4, group: encrypted}
  - {name: ICV, bytes: 16}
```

Compare tunnel mode from `wan-ipsec-site-to-site`: there ESP added a second IP header. Here the outer header is the GRE packet's own, and the encapsulation is 20 bytes shorter. The table after Task 1 spells out the abbreviations in the figure and adds up the bytes.

### nhrpd asks, charon delivers

Who decides when to build an SA? `nhrpd`. It knows the moment it needs to talk to a new peer: when it registers with the hub, or answers a spoke. `gre1` carries `tunnel protection vici profile dmvpn`. So `nhrpd` asks `charon` over strongSwan's Versatile IKE Control Interface (VICI) socket: "start connection `dmvpn` to this Non-Broadcast Multi-Access (NBMA) address".

`charon` runs IKEv2 using the `dmvpn` profile. The profile has no remote address of its own; `nhrpd` supplies it each time.

Our reasoning on why this order works: neither program could do the job alone. The IKE daemon knows how to build an SA, but not which router is needed next. The NHRP daemon knows the router, but does no cryptography. In a design with static tunnels, a person writes down that link in a configuration file, once per peer.

The cost, by our reasoning, is one more thing that has to work. FRR's documentation says that this interplay needs a strongSwan with extra patches ([FRR NHRP documentation](https://docs.frrouting.org/en/latest/nhrpd.html)). An outage can now sit in the NHRP daemon, in the IKE daemon, or on the socket between them. So check from the bottom up: is there an SA, is there a cache entry, is there a route?

The source of FRRouting (FRR) (`nhrpd/nhrp_peer.c`) shows the safety rule. On an interface with a protection profile, a peer only counts as online once its IPsec SA exists. So NHRP waits for the SA before it sends its own messages to that peer.

The rule works in the other direction too. NHRP messages from a peer without an SA are dropped. And when an SA goes away, the mappings learned over it go at once, instead of waiting for the holding time ([FRR nhrp_peer.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_peer.c), [FRR nhrp_cache.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_cache.c)). So with IPsec, the two-hour hold time from the last lab is no longer how long the hub believes in a dead spoke. Once the SA is gone, the mappings go with it.

When several spokes need SAs at once, FRR spreads the load. A request that isn't for a registration waits a random time of up to one second first ([FRR nhrp_peer.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_peer.c)). It is worth remembering when you wonder why a direct path isn't there immediately.

```mermaid
sequenceDiagram
  participant N as nhrpd (spoke1)
  participant C as charon (spoke1)
  participant H as hub
  N->>C: VICI: initiate dmvpn to 198.51.100.2
  C->>H: IKE_SA_INIT
  H->>C: IKE_SA_INIT
  C->>H: IKE_AUTH (child SA: GRE only, transport)
  H->>C: IKE_AUTH
  C->>N: SA up
  N->>H: NHRP Registration, now inside ESP
```

### The profile

The connection `dmvpn` is the same on every router:

- IKEv2 with a pre-shared key;
- no `remote_addrs`;
- `local_ts = dynamic[gre]` and `remote_ts = dynamic[gre]` ("my address and yours, protocol GRE");
- `mode = transport`;
- `unique = replace`: when a new connection for the same identity is established, the existing one is deleted. A spoke that reboots and reconnects replaces its old SA.

Without that last line, a rebooted spoke could leave the hub with two SAs for one identity: a new one that works, and an old one whose keys the spoke has lost. Note what counts as "the same": the identity, not the address.

One key for the whole overlay is the simplest possible setup. Per-router certificates would give each router its own identity.

The DMVPN draft recommends X.509 certificates, because the system is "extremely distributed". The names inside them can also be used to filter who may connect to whom ([DMVPN draft §4.10](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-4.10)). By our reasoning, with one shared key, losing a single router means changing the key on all of them at the same time. With certificates, you revoke one.

<details class="deeper"><summary>Going deeper: what each line of the profile does</summary>

- **`local_ts = dynamic[gre]`.** strongSwan replaces `dynamic` with the tunnel's outer address, and the part in square brackets is a protocol selector, here GRE (IP protocol 47). That's why `swanctl --list-sas` shows `remote 203.0.113.2/32[gre]`: one host address, one protocol.
- **`mode = transport`.** The mode is negotiated: if the peer doesn't accept transport mode, strongSwan falls back to tunnel mode. `TRANSPORT` in the SA list confirms both sides agreed. In transport mode the ESP header goes straight after the existing IP header (RFC 4303 §3.1.1).
- **No `remote_addrs`.** The profile accepts any peer that proves the key; `nhrpd` passes the peer's address to `charon` each time it asks for an SA through VICI.
- **`dpd_delay = 15`.** This turns on Dead Peer Detection (DPD). After 15 seconds without traffic from a peer, `charon` sends an empty INFORMATIONAL request as a liveness check (RFC 7296 §2.4).
- **`dpd_timeout = 30`.** This line has no effect here. strongSwan's documentation says it applies only to IKEv1; for IKEv2, `charon` uses its normal retransmission timeouts instead (`wan-ipsec-rekey-dpd` works through that timing).

**Behind a translator.** Transport mode and Network Address Translation (NAT) don't mix easily, because the outer addresses that ESP relies on are changed on the way. IKEv2 has rules for exactly this combination, and the draft builds on them for spokes behind NAT ([DMVPN draft §9.3](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-9.3)).

</details>

## Part 1: protect the overlay

In this Part you encrypt the overlay. The overlay from the last lab crosses the Internet unencrypted. Step through what changes when Task 1 turns IPsec protection on:

```show
title: From GRE in the clear to GRE inside ESP
text: Simulated. After Task 1, nhrpd asks charon for an SA before talking to each peer.
start:
  ports:
    spoke1:eth2: {text: "GRE · clear", tone: warn}
    spoke2:eth2: {text: "GRE · clear", tone: warn}
simulate:
  - caption: Before Task 1, spoke1's packets cross isp as plain GRE; anyone on the path reads them.
    send:
      - {path: [spoke1, isp, hub], label: "GRE (readable)", color: "#c92a2a", pdu: {proto: "GRE", Key: "42", Src address: "203.0.113.2", Dst address: "198.51.100.2", Payload: "readable"}}
  - caption: With protection on, spoke1's nhrpd asks charon for the dmvpn profile to 198.51.100.2, and charon runs IKE_SA_INIT and IKE_AUTH with the hub.
    send:
      - {path: [spoke1, isp, hub], label: "IKE_SA_INIT", color: "#1c7ed6"}
      - {path: [hub, isp, spoke1], label: "IKE_SA_INIT", color: "#1c7ed6", at: 1.2}
      - {path: [spoke1, isp, hub], label: "IKE_AUTH", color: "#1c7ed6", at: 2.4}
      - {path: [hub, isp, spoke1], label: "IKE_AUTH", color: "#1c7ed6", at: 3.6}
    ports:
      spoke1:eth2: {text: "SA to hub", tone: ok}
  - caption: spoke2 does the same. From now on every GRE packet, NHRP and BGP included, crosses isp as ESP.
    send:
      - {path: [spoke2, isp, hub], label: "IKE (SA to hub)", color: "#1c7ed6"}
      - {path: [spoke1, isp, hub], label: "ESP", color: "#2b8a3e", at: 1.4, pdu: {proto: "ESP (transport mode)", Src address: "203.0.113.2", Dst address: "198.51.100.2", Protects: "GRE (47)"}}
    ports:
      spoke2:eth2: {text: "SA to hub", tone: ok}
```

**Predict.** The card shows each spoke building an SA to the hub. Will the two spokes also build one with each other? And for each SA on the hub, which side will be the IKE initiator, the hub or the spoke?

**Task 1.** On every router, load the `dmvpn` profile into strongSwan and point `gre1` at it. On the `hub`:

```bash on:hub
cat > /etc/swanctl/conf.d/dmvpn.conf <<'CONF'
connections {
  dmvpn {
    version = 2
    pull = no
    mobike = no
    dpd_delay = 15
    dpd_timeout = 30
    unique = replace
    proposals = aes256gcm16-prfsha256-ecp256
    local {
      auth = psk
    }
    remote {
      auth = psk
    }
    children {
      dmvpn {
        esp_proposals = aes256gcm16-ecp256
        local_ts = dynamic[gre]
        remote_ts = dynamic[gre]
        mode = transport
      }
    }
  }
}
secrets {
  ike-dmvpn {
    secret = "lab-only-psk-dmvpn"
  }
}
CONF
swanctl --load-all
```

```on:hub
configure terminal
interface gre1
 tunnel protection vici profile dmvpn
end
```

```vendors
ios-xe:
  cmd: |
    interface Tunnel0
     tunnel protection ipsec profile cisco-ipsec-ikev2
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/sec_conn_ike2vpn/configuration/xe-16-9/sec-flex-vpn-xe-16-9-book/sec-apx-ikev2-legacy.html
```

Then the same two blocks on `spoke1` and on `spoke2` (the file is identical on every router).

```on:hub
show ip nhrp cache
```

```vendors
ios-xe:
  cmd: show dmvpn detail
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/security/s1/sec-s1-cr-book/sec-cr-s4.html
```

```bash on:hub
swanctl --list-sas
```

```vendors
ios-xe:
  cmd: show crypto ikev2 sa detailed
  doc: https://www.cisco.com/c/en/us/td/docs/ios-xml/ios/security/s1/sec-s1-cr-book/sec-cr-s3.html
```

```text
Iface    Type     Protocol                 NBMA                     Claimed NBMA             Flags  Identity
gre1     local    10.255.0.1               198.51.100.2             198.51.100.2                    -
gre1     dynamic  10.255.0.3               192.0.2.2                192.0.2.2                 T     192.0.2.2
gre1     dynamic  10.255.0.2               203.0.113.2              203.0.113.2               T     203.0.113.2
dmvpn: #2, ESTABLISHED, IKEv2, 1e38b3e3c2fb415d_i 75bfc0f94ed8b72d_r*
  remote '192.0.2.2' @ 192.0.2.2[500]
  dmvpn: #2, reqid 2, INSTALLED, TRANSPORT, ESP:AES_GCM_16-256
    remote 192.0.2.2/32[gre]
dmvpn: #1, ESTABLISHED, IKEv2, d58ebd5d35a8b6c8_i f11d0958cd9d121a_r*
  remote '203.0.113.2' @ 203.0.113.2[500]
  dmvpn: #1, reqid 1, INSTALLED, TRANSPORT, ESP:AES_GCM_16-256
    remote 203.0.113.2/32[gre]
```

Open **Capture** on `hub:eth2` with the filter `proto gre or esp` and ping from `pc2`:

```bash on:pc2
ping -c2 -W1 10.1.0.10
```

```text
IP 203.0.113.2 > 198.51.100.2: ESP(spi=0xc6c151f5,seq=0x2), length 128
IP 198.51.100.2 > 203.0.113.2: ESP(spi=0xc5953ab5,seq=0x2), length 128
```

```show
title: The overlay, encrypted
text: Live. ESP on hub–isp once Task 1 is done; no plain GRE is left.
live: {link: "hub:eth2", filter: "proto gre or esp", label: "GRE / ESP", color: "#2b8a3e"}
```

### What happened

The hub has two IKE SAs, one per spoke. Each has one transport-mode child SA whose selectors are `[gre]` between two Internet addresses. The spokes only talk to the hub so far, so they have none with each other. SAs follow NHRP's need to talk, not a full mesh configured in advance.

Compare the numbers. In a full mesh of 200 sites, each router would hold 199 SAs and refresh the keys of all of them, most for sites it never talks to. Here a spoke starts with one.

The NHRP cache gained an `Identity` column: each peer's IKE identity. Here it is the peer's address, because the profile sets no `id`.

The hub is the responder: the `*` after `_r` marks the local side. So the spokes started the SAs. That matters when a spoke sits behind a Network Address Translation (NAT) router, where the hub couldn't reach the spoke first.

The capture shows ESP, protocol 50, between the routers' Internet addresses, and nothing readable inside. The `spi` is the Security Parameter Index (SPI): it tells the receiver which SA to use. The length tcpdump prints, 128, adds up:

| Part | Bytes |
|---|---|
| ESP header (SPI and sequence number) | 8 |
| initialization vector (IV) | 8 |
| GRE packet: 8 bytes of GRE around the 84-byte ping | 92 |
| padding and trailer | 4 |
| integrity check value (ICV) | 16 |
| **total** | **128** |

```quiz
question: "Why does this IPsec profile use transport mode instead of tunnel mode?"
choices:
  - text: "GRE already provides an outer IP header between the two routers, so ESP only needs to protect what follows it"
    correct: true
    why: "Transport mode encrypts the GRE packet's payload and keeps its header; tunnel mode would add a second, identical outer header."
  - text: "Transport mode is stronger encryption"
    why: "Both modes use the same ciphers; they differ only in what gets encapsulated."
  - text: "nhrpd can't work with tunnel mode"
    why: "The choice is about overhead and selectors (GRE between two addresses), not a limitation of nhrpd."
```

```quiz
question: "After Task 1, spoke1 and spoke2 have no SA with each other. Why?"
choices:
  - text: "SAs are created on demand when nhrpd needs to talk to a peer, and so far the spokes only talk to the hub"
    correct: true
    why: "nhrpd asks charon for an SA per NBMA peer it uses; spoke-to-spoke traffic still turns at the hub."
  - text: "The dmvpn profile only allows the hub as a peer"
    why: "The profile has no remote address at all; any peer that knows the key is allowed."
  - text: "Spokes behind different Internet service providers (ISPs) can't build IPsec SAs"
    why: "They can reach each other's public addresses; the next lab builds exactly such an SA."
```

> **Think about it:** BGP and NHRP both run inside the encrypted GRE now. What would an attacker on `isp` still learn by watching the hub's link?

## Summary

- The design gives each layer one job: GRE carries the traffic, NHRP finds the addresses, IPsec protects the packets and BGP routes the LANs.
- IPsec only has to protect GRE between two Internet addresses. The GRE packet already has an outer IP header, so transport mode is enough and saves 20 bytes over tunnel mode.
- The price is that IPsec can't check the addresses inside the GRE packets. Rules about those need a firewall on the GRE interface.
- The NHRP daemon knows which peer is needed, and the IKE daemon builds the SA. With protection on, no NHRP message passes between two routers until their SA is up.
- When an SA goes away, the mappings learned over it go at once instead of waiting for the holding time.
- One shared key is the simplest setup, but losing one router means changing the key on all of them. Per-router certificates avoid that.
- You protected the whole overlay with one profile. The hub ended up with one IKE SA and one transport-mode child SA per spoke, and the spokes had none with each other.
- The capture on the hub's link showed only ESP. An observer still sees which addresses talk, when and how much.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Transport mode | ESP placed after the packet's existing IP header, without a second one | Why GRE plus IPsec, and not just IPsec |
| Traffic selector | The rule for which packets an SA protects, here GRE between two addresses | Why GRE plus IPsec, and not just IPsec |
| Tunnel protection | The setting that ties the GRE interface to an IPsec profile | nhrpd asks, charon delivers |
| VICI | The strongSwan control interface over which the NHRP daemon asks for an SA | nhrpd asks, charon delivers |
| Online peer | A peer that counts as reachable, which on a protected interface requires an SA | nhrpd asks, charon delivers |
| Profile | The connection definition that every router shares; it names no remote address | The profile |
| Pre-shared key | The one secret with which every router proves that it belongs to the overlay | The profile |
| Dead Peer Detection (DPD) | An empty request sent after a quiet period to check that the peer is alive | The profile |
| Security Parameter Index (SPI) | The number in an ESP packet that tells the receiver which SA to use | What happened |
| Integrity check value (ICV) | The 16 bytes at the end of the ESP packet in the size table | What happened |

## Verify

```console
labctl check wan-dmvpn-ipsec-protection
```

## Security lens

- Every router now proves it knows the key before NHRP or BGP will talk to it. That closes the registration hijack from the previous lab, as long as the key stays secret.
- The proof has a limit: it shows that a router holds the key, not which overlay address it may use. By default, FRR's daemon accepts any binding from an authenticated peer; an external program can be attached to approve or refuse each one ([FRR nhrp_event.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_event.c)). So an insider can still claim a neighbor's overlay address. Certificates plus such a check close that gap.
- Encrypting what you send isn't the same as refusing what arrives unencrypted. The DMVPN draft expects plain GRE to be discarded on the Internet side ([DMVPN draft §9.1](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-9.1)). In practice, say so explicitly with a firewall rule that accepts GRE only when it arrived inside IPsec.
- With one shared key, any stolen spoke can impersonate any other; per-router certificates fix that.
- An observer still sees which Internet addresses talk to the hub, when, and how much: the overlay hides content, not the existence of branches.
- Notice it: `swanctl --list-sas` on the hub lists every peer; one you don't recognize, or a `CONNECTING` state that never settles, is worth a look.

## Further consideration

1. The profile sets `dpd_delay = 15`. With dozens of spokes, why might the hub want Dead Peer Detection (DPD), and what does it do to NHRP when a spoke disappears?
2. What would change if a spoke sat behind a NAT? (Look back at `wan-ipsec-nat-traversal`.)

## Reference

- [FRR NHRP documentation](https://docs.frrouting.org/en/latest/nhrpd.html): `tunnel protection vici profile`, the strongSwan integration and its example `swanctl.conf`
- [strongSwan VICI](https://docs.strongswan.org/docs/latest/plugins/vici.html): the control interface nhrpd uses
- [RFC 4301 §4.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.1): transport mode and tunnel mode
- [FRR source, nhrpd/nhrp_peer.c (stable/10.4)](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_peer.c): a peer is online only when the interface has no IPsec profile or the SA is up (nhrpd asks, charon delivers)
- [strongSwan swanctl.conf](https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html): `dynamic[gre]` traffic selectors, `mode = transport`, `unique` values, `local_ts` `dynamic` and protocol selectors, mode negotiation, `dpd_timeout` IKEv1 only (Going deeper)
- [RFC 4303 §3.1.1](https://www.rfc-editor.org/rfc/rfc4303.html#section-3.1.1): ESP header placement in transport mode (Going deeper)
- [RFC 7296 §2.4](https://www.rfc-editor.org/rfc/rfc7296.html#section-2.4): liveness checks with empty INFORMATIONAL messages (Going deeper)
- [RFC 2890 §2, §2.1](https://www.rfc-editor.org/rfc/rfc2890.html#section-2): the 4-byte GRE key field, 8-byte GRE header in the figure
- [RFC 4106 §3.1, §6](https://www.rfc-editor.org/rfc/rfc4106.html#section-3.1): 8-byte IV (§3.1) and the 16-byte ICV (§6; `aes256gcm16` selects it) for AES-GCM ESP
- [DMVPN draft §1](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-1), [§3](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-3), [§4.10](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-4.10), [§9.1](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-9.1), [§9.3](https://datatracker.ietf.org/doc/html/draft-detienne-dmvpn#section-9.3) (F. Detienne, M. Kumar, M. Sullenberger, all Cisco; expired Internet-Draft, December 2013): GRE first and IPsec second, certificates, plain GRE discarded, NAT
- [RFC 4301 §4.1](https://www.rfc-editor.org/rfc/rfc4301.html#section-4.1) (S. Kent, K. Seo, December 2005): what transport mode between gateways gives up
- [FRR nhrp_cache.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_cache.c), [nhrp_event.c](https://github.com/FRRouting/frr/blob/stable/10.4/nhrpd/nhrp_event.c) (stable/10.4): mappings removed when a peer goes down, accepting a binding by default
- Cisco Systems, [Dynamic Multipoint VPN](https://www.cisco.com/en/US/docs/ios-xml/ios/sec_conn_dmvpn/configuration/15-2mt/sec-conn-dmvpn-dmvpn.html), IOS 15.2M&T configuration guide, "Feature Information": DMVPN Phase 1 in 12.2(13)T, combining GRE, IPsec and NHRP (Introduction)
