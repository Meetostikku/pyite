# A WireGuard point-to-point tunnel

## Introduction

**What WireGuard is.** WireGuard is a Virtual Private Network (VPN) tunnel that lives in the Linux kernel. It
does the job of Internet Protocol security (IPsec), joining two networks across the Internet with encryption,
but with one fixed set of algorithms and nothing to negotiate. A peer is simply its public key. Its author's
argument is that IPsec's many layers make it too hard to implement and deploy correctly, so WireGuard folds
them into one small interface
([WireGuard paper §1](https://www.wireguard.com/papers/wireguard.pdf)); "WireGuard's design in one paragraph"
below weighs what that buys and what it costs.

**Where it came from.** The module's first lesson, `wan-primer`, tells how VPNs came about, and the IPsec labs
showed the older road. WireGuard is the work of Jason A. Donenfeld. The design was presented at the Network and Distributed System Security Symposium (NDSS) in February 2017 ([NDSS 2017](https://www.ndss-symposium.org/ndss2017/ndss-2017-programme/wireguard-next-generation-kernel-network-tunnel/)). Three years later, in March 2020, Linux 5.6 became the first kernel release with WireGuard built in ([release announcement](https://lists.zx2c4.com/pipermail/wireguard/2020-March/005206.html)).

**Where it's used today.** Its project now lists versions for Windows, macOS, Berkeley Software Distribution (BSD), iOS and Android as well as
Linux ([WireGuard](https://www.wireguard.com/)).

**Where this lab fits.** This is the first of three labs in the WireGuard series of the Wide Area Network (WAN)
and VPNs module, on the same two offices as the IPsec labs. You join `hq` and `branch` with one tunnel. Next,
`hub-allowed-ips` adds a traveling laptop through `hq` as a hub, and `roaming` moves that laptop between
networks.

## Before you start

- `wan-ipsec-site-to-site`: what a site-to-site Virtual Private Network (VPN) does, and why the private networks behind the gateways can't reach each other over the Internet.
- From the same lab, four Internet Protocol Security (IPsec) ideas that this lesson compares WireGuard with: the key exchange, the encrypted packet, security associations and policies.
- Static routes, and how a router picks the longest matching prefix.

## Scenario

These are the same two offices as in the Internet Protocol Security (IPsec) labs. This time you join them with WireGuard, a much younger VPN protocol built into the Linux kernel. The headquarters (HQ) gateway `hq` and the `branch` gateway can reach each other's public addresses. The private Local Area Networks (LANs) behind them can't reach each other yet.

| Node | LAN | Public address | WireGuard (`wg0`) | Public key |
|---|---|---|---|---|
| `hq` | `10.1.0.0/24` | `198.51.100.2`, port 51820 | `10.99.0.1/24` | `HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0=` |
| `branch` | `10.2.0.0/24` | `203.0.113.2`, port 51820 | `10.99.0.2/24` | `j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ=` |

Each gateway's private key is already in `/etc/wireguard/private.key`. These are lab-only test keys, so this workbook can show every public key. `laptop` joins in the next lab.

## Concepts for this lab

### WireGuard's design in one paragraph

IPsec is a toolkit. It has many algorithms to negotiate, two protocols, policies, selectors and identities. The two main protocols are the Internet Key Exchange (IKE) and the Encapsulating Security Payload (ESP).

WireGuard deliberately has almost no choices. There is one set of algorithms, no negotiation, and one idea of identity: **a peer is its public key**. A tunnel is a network interface (`wg0`). Each peer on it has a public key, an optional endpoint (IP address and port) and a list of **AllowedIPs**, the addresses that belong to that peer (the section on cryptokey routing explains them). That is the whole configuration.

The problem WireGuard answers is complexity. Its author, Jason A. Donenfeld, calls IPsec's layered design correct and sound, but argues that the layers make a correct implementation and a correct deployment too hard in practice.

IPsec keeps key exchange and packet encryption apart, and policy apart from routing. WireGuard deliberately breaks that layering: key exchange, encryption and the virtual interface are one small thing. The paper counts fewer than 4,000 lines of code and says that makes it easily audited and verified ([WireGuard paper §1](https://www.wireguard.com/papers/wireguard.pdf)).

The missing algorithm choice has the same motive. The paper points at the many vulnerabilities in Secure Sockets Layer (SSL) and Transport Layer Security (TLS) and says that negotiating ciphers adds complexity. With one fixed set there is no weak option to pick, and no proposal mismatch to debug.

That choice has costs, and the author states them:

- If a hole is found in one of the algorithms, every endpoint has to be updated ([WireGuard paper §1](https://www.wireguard.com/papers/wireguard.pdf)). An IPsec gateway could move to another cipher in its configuration.
- It carries layer 3 (IP) packets only, so there is no Ethernet bridging through it.
- It runs over the User Datagram Protocol (UDP) only. The project declines a Transmission Control Protocol (TCP) mode because TCP inside TCP performs badly, and it doesn't try to hide that the traffic is WireGuard ([Known Limitations](https://www.wireguard.com/known-limitations/)). In practice this means a network that blocks UDP also blocks WireGuard.

### Keys and identity

Each node has a key pair on Curve25519, an elliptic curve. The 32-byte private key never leaves the node; the public key is derived from it (`wg pubkey`). You configure a peer by pasting its public key, the way you add someone's Secure Shell (SSH) key to `authorized_keys`. There are no certificates and no usernames. If you know a peer's public key and it knows yours, you can talk; otherwise WireGuard doesn't even answer.

The SSH comparison is the author's own. How the public keys get from one administrator to the other is left out on purpose: the paper calls key distribution the wrong layer for WireGuard to address. Keys are 32 bytes, or 44 characters of Base64 text, so they fit in a chat message or an email ([WireGuard paper §1](https://www.wireguard.com/papers/wireguard.pdf)).

Our own reasoning on the cost: with certificates, a gateway trusts one authority, and a new branch needs a new certificate but no change at headquarters. Here, every new peer is an edit on every node that should talk to it, and so is every removal. For two offices that is nothing. For thousands of peers, something outside WireGuard has to hand out and withdraw keys.

### The handshake: one round trip

WireGuard's handshake is built from the Noise protocol framework, using its pattern `IK`. In that pattern the initiator already knows the responder's static (long-term) public key.

Noise is a toolkit for building key exchanges; WireGuard uses one ready-made pattern from it. Each letter in the name says how one side's static key gets to the other. **I** means the initiator sends its key **immediately**, in the first message. **K** means the responder's key is already **known** ([Noise §7.5](https://noiseprotocol.org/noise.html)). Because both administrators pasted keys beforehand, there is nothing to look up, and one round trip is enough.

That round trip, two messages, sets up a session:

```mermaid
sequenceDiagram
  participant hq
  participant branch
  hq->>branch: Handshake Initiation (148 bytes): ephemeral key, encrypted static key, timestamp
  branch->>hq: Handshake Response (92 bytes): ephemeral key, empty encrypted payload
  Note over hq,branch: both derive the same pair of session keys
  hq->>branch: Transport Data (type 4): first real packet
```

- Both messages mix in fresh **ephemeral** (throwaway) keys, so every session has new keys. A stolen key can't decrypt old sessions: forward secrecy, like Perfect Forward Secrecy (PFS) in IPsec.
- The initiation carries an encrypted timestamp, so a replayed initiation is ignored.
- A node that doesn't recognize the static key in an initiation drops it silently. A port scan of UDP port 51820 sees nothing at all.

The silence is a design goal, under the paper's heading "Silence is a Virtue". A responder keeps no state for a sender, and sends it nothing, until the first message has proved who it is. So a stranger can't fill its memory with half-open sessions, and a scanner doesn't find it.

The price is that the first message has to prove everything by itself, with no challenge from the responder. A recorded copy would look just as good as the original, and that is why the timestamp is there ([WireGuard paper §5.1](https://www.wireguard.com/papers/wireguard.pdf)).

The timestamp only has to grow; the two clocks don't have to agree. But if a node's clock once ran far ahead and is then set back, its new initiations look old and are ignored until time catches up. The project lists this among its known limitations, so a node that suddenly can't open sessions is worth a look at its clock ([Known Limitations](https://www.wireguard.com/known-limitations/)).

Silence also has a cost for you. A wrong key, a wrong port and a dead host all look the same from the outside: no answer.

Sessions are short-lived by design. A new handshake runs after 120 seconds of use, and keys older than 180 seconds are never used. There is no "rekey" setting to choose; it's built in.

Our reasoning: short sessions limit what one leaked session key is worth, about three minutes of traffic. Rekeying normally falls to the side that started the session. If both ends watched the same 120-second clock, both would start a handshake at the same moment; the paper calls that a "thundering herd" ([WireGuard paper §6.2](https://www.wireguard.com/papers/wireguard.pdf)).

<details class="deeper"><summary>Going deeper: WireGuard's fixed timers and counters</summary>

The protocol's timers are constants, not settings, so there is nothing to negotiate or mismatch. The values below are the Linux driver's (`drivers/net/wireguard/messages.h`):

| Constant | Value | Effect |
|---|---|---|
| `REKEY_AFTER_TIME` | 120 s | the peer that started the session starts a new handshake once the session is this old |
| `REJECT_AFTER_TIME` | 180 s | a session older than this is not used |
| `REKEY_AFTER_MESSAGES` | 2^60 | new handshake after this many packets under one key |
| `REJECT_AFTER_MESSAGES` | 2^64 − 8,130 | hard stop just before the 64-bit counter could repeat a nonce |
| `REKEY_TIMEOUT` | 5 s | an unanswered initiation is retried after 5 s, plus up to a third of a second of random jitter |
| `MAX_TIMER_HANDSHAKES` | 90 / 5 = 18 | the retry limit; counting the first one, the driver sends 20 initiations before giving up |
| `KEEPALIVE_TIMEOUT` | 10 s | if a peer received a packet but sent none back within this time, it sends an empty packet so the other side knows the session works |

A session that is too old has no valid keys, so the next packet waits for a fresh handshake: one UDP round trip on the underlay, the network that the tunnel runs over. The 64-bit counter doubles as the nonce (a number used once) and as the anti-replay input. The Linux receiver keeps a sliding window of 8,128 counters (`COUNTER_WINDOW_SIZE`). Packets reordered by the network are still accepted, but a repeated counter is dropped.

Three behaviors follow from these timers ([WireGuard paper §6](https://www.wireguard.com/papers/wireguard.pdf)):

- **Waiting packets.** Packets that arrive while there is no session are held, and sent when the handshake completes. If about 90 seconds of retries bring no answer, the driver gives up and drops them. The next packet starts again.
- **Noticing a dead peer.** If a node sends data and hears nothing at all for 15 seconds (10 + 5), it starts a new handshake. This is why the peer's empty keepalive matters: silence after traffic always means trouble. On an idle tunnel, nobody notices a dead peer, because nobody is sending.
- **Forgetting keys.** After three times 180 seconds without a new session, all keys are erased from memory.

The retry interval is fixed, with only a little jitter. The paper names exponential backoff, where each wait is longer than the last, as future work.

</details>

### What a packet looks like

All WireGuard traffic is UDP. Each message starts with a type number; data packets are type 4:

```figure
type: header
title: WireGuard transport data message (type 4)
fields:
  - {name: Type, bits: 8, value: 4, about: "1 initiation, 2 response, 3 cookie, 4 data"}
  - {name: Reserved, bits: 24, value: 0}
  - {name: Receiver Index, bits: 32, highlight: true, about: "Which session on the receiver; chosen by the receiver in the handshake"}
  - {name: Counter, bits: 64, about: "Nonce for ChaCha20-Poly1305; also the replay window"}
  - {name: Encrypted packet, bits: var, about: "The inner IP packet, padded to a multiple of 16 bytes"}
  - {name: Poly1305 tag, bits: 128, about: "Authentication tag"}
```

```figure
type: stack
title: pc1's ping to pc2 between hq and branch
layers:
  - {name: Outer IPv4, bytes: 20, note: "198.51.100.2 → 203.0.113.2"}
  - {name: UDP, bytes: 8, note: "51820 → 51820"}
  - {name: WireGuard header, bytes: 16, note: "type 4, receiver index, counter", highlight: true}
  - {name: Inner IPv4 + ICMP, bytes: 84, note: "10.1.0.10 → 10.2.0.10", group: encrypted}
  - {name: Padding, bytes: 12, group: encrypted}
  - {name: Poly1305 tag, bytes: 16}
```

The receiver index plays the role of IPsec's Security Parameter Index (SPI): it tells the receiver which session's keys to use. The encryption is ChaCha20-Poly1305, an authenticated cipher: it hides the packet and proves nobody changed it. The proof is the 16-byte tag at the end.

The size of the header is chosen too. The 16 bytes in front of the encrypted packet let the receiver decrypt in place and still have the inner packet aligned in memory, which the paper says helps many processors and makes hardware versions easier ([WireGuard paper §5.4.6](https://www.wireguard.com/papers/wireguard.pdf)).

What you pay per packet is fixed: 20 + 8 + 16 + 16 = 60 bytes over IPv4, plus padding, and 80 over IPv6, whose header is 20 bytes longer.

That is why a new WireGuard interface has a Maximum Transmission Unit (MTU) of 1,420 bytes on Linux: 1,500 minus the 80 of the worse case ([Linux device.c](https://github.com/torvalds/linux/blob/v6.8/drivers/net/wireguard/device.c)). If the path between the gateways carries less than 1,500 bytes, that value is too large, and you have to lower it yourself.

<details class="deeper"><summary>Going deeper: inside the handshake messages</summary>

The full protocol name is `Noise_IKpsk2_25519_ChaChaPoly_BLAKE2s` (the CONSTRUCTION string on the WireGuard protocol page). Read it piece by piece:

- `IK`: the Noise pattern.
- `psk2`: an optional pre-shared key, mixed in while the response is built; all zeros when not used.
- `25519`: Curve25519 for Diffie-Hellman (DH), the key agreement.
- `ChaChaPoly`: ChaCha20-Poly1305 for encryption.
- `BLAKE2s`: the hash function.

| Message | Size | Fields |
|---|---|---|
| Initiation (type 1) | 148 bytes | type + reserved (4), sender index (4), unencrypted ephemeral public key (32), encrypted static public key (32 + 16 tag), encrypted timestamp (12 + 16 tag), `mac1` (16), `mac2` (16) |
| Response (type 2) | 92 bytes | type + reserved (4), sender index (4), receiver index (4), unencrypted ephemeral (32), encrypted empty payload (0 + 16 tag), `mac1` (16), `mac2` (16) |
| Cookie reply (type 3) | 64 bytes | type + reserved (4), receiver index (4), nonce (24), encrypted cookie (16 + 16 tag) |

Step by step for `hq` → `branch`:

1. `hq` makes a fresh ephemeral key pair and does DH between it and `branch`'s *static* public key. The result keys the encryption of `hq`'s own static public key, so an observer can't see who is calling.
2. A second DH, `hq`'s static key with `branch`'s static key, keys the encrypted **timestamp** (`TAI64N` format, 12 bytes). `branch` discards any timestamp less than or equal to the greatest it has seen from that peer, which stops replays.
3. `mac1` is a keyed hash of the message under a key derived from `branch`'s public key, and `branch` rejects a message whose `mac1` is wrong. Only a sender that already knows `branch`'s public key can make a valid one, so a scanner that doesn't gets no answer.
4. `branch` replies with its own ephemeral key; two more DH results (ephemeral–ephemeral and ephemeral–static) go into the chain, and both sides derive two transport keys, one per direction.
5. The responder may not send data until it has received the first data message, which confirms the initiator really has the keys. That's why `hq`, the initiator, sends the first type 4 packet.

`mac2` is zero normally. When `branch` is under load, it can answer an initiation with a cookie reply instead of doing the work. The cookie is a message authentication code over the sender's IP address and UDP port, under a secret that changes every two minutes. The next initiation must carry `mac2` computed with that cookie. That proves the sender can receive at that address.

The cookie exists because checking an initiation costs elliptic-curve math, and a flood of them could use up a processor ([WireGuard paper §5.3](https://www.wireguard.com/papers/wireguard.pdf)). The idea is older: Datagram Transport Layer Security (DTLS) and IKE version 2 have cookies too. The paper lists what it changed:

- A sender without a valid first keyed hash gets no answer even under load, so the silence holds against strangers.
- The cookie travels encrypted.
- The cookie is tied to the message that asked for it.

A cookie reply is also smaller than the message it answers, so a node can't be used to amplify a flood (§5.4.7).

**What the messages still reveal.** An observer can't read who is calling. But the caller's identity is encrypted to the responder's long-term key, so it lacks forward secrecy: whoever later steals that private key can learn from recorded handshakes which peers called. The data itself stays protected ([Known Limitations](https://www.wireguard.com/known-limitations/)).

**The pre-shared key** is there for a different threat: someone who records traffic today and hopes for a quantum computer later. Curve25519 alone would not hold then. A secret shared in advance, mixed into the handshake, would ([WireGuard paper §5.2](https://www.wireguard.com/papers/wireguard.pdf)).

The Noise framework, from which WireGuard takes its handshake pattern, was written by Trevor Perrin ([Noise](https://noiseprotocol.org/noise.html)).

</details>

### Cryptokey routing: AllowedIPs

AllowedIPs is the idea that makes WireGuard different. It is one list of prefixes per peer, used in two directions:

- **Sending**: to pick the peer for an outgoing packet, `wg0` looks up the packet's *destination* in all peers' AllowedIPs (longest match). The match decides which peer's key encrypts it.
- **Receiving**: after decrypting a packet from a peer, `wg0` checks that its *source* address is in *that* peer's AllowedIPs. If not, the packet is dropped.

```mermaid
flowchart TD
  O["packet routed into wg0<br/>dst 10.2.0.10"] --> L{"which peer's AllowedIPs<br/>contains the destination?"}
  L -->|branch| E["encrypt with branch's session,<br/>send to branch's endpoint"]
  L -->|none| D1["drop: no peer"]
  I["packet decrypted from branch<br/>src 10.2.0.10"] --> C{"source in branch's<br/>AllowedIPs?"}
  C -->|yes| A["deliver"]
  C -->|no| D2["drop"]
```

So AllowedIPs is two things at once: a routing table inside the tunnel, and an inbound source filter tied to a key. A packet from `10.2.0.10` is accepted only if the branch's key encrypted it. The kernel's normal routing table still decides which packets enter `wg0` at all.

What problem does this solve? In IPsec, the policy that says which addresses belong in a tunnel is separate from routing, and the two can disagree. WireGuard ties the address directly to the key. The paper calls this its fundamental principle, and draws a consequence: a firewall rule on the WireGuard interface can trust a packet's source address, because only one key can have sent it ([WireGuard paper §2](https://www.wireguard.com/papers/wireguard.pdf)).

Why one list, and not one for each direction? The receive check asks a single question: if I had to answer this source address, would I choose this same peer? If not, the packet is dropped. It works like reverse-path filtering on a router, and it guarantees that a reply goes back to the peer that asked ([WireGuard paper §3](https://www.wireguard.com/papers/wireguard.pdf)).

Our reasoning on the cost: it is flexibility. A peer can't be allowed to *send* from a prefix that you would not also route *to* it. Put another way, routes that are different in each direction, normal on the Internet, can't be expressed inside one WireGuard interface.

## Part 1: bring up the tunnel

In this Part you build the tunnel between `hq` and `branch` and watch its first handshake. Step through what happens on the first packet after Task 1:

```show
title: The first packet triggers the handshake
text: Simulated. WireGuard keeps no session until there is traffic; then one round trip sets it up.
simulate:
  - caption: hq pings 10.99.0.2. The route sends it into wg0; branch's AllowedIPs (10.99.0.2/32) match, but there is no session yet, so wg0 queues the packet.
    send:
      - {from: hq, to: isp, label: "hold ICMP", color: "#868e96"}
  - caption: hq sends a Handshake Initiation to branch's endpoint, 203.0.113.2:51820.
    send:
      - {path: [hq, isp, branch], label: "Initiation (148 B)", color: "#1c7ed6", pdu: {proto: "WireGuard Initiation", Type: "1", Size: "148 B", Dst port: "UDP 51820"}}
  - caption: branch recognizes hq's static key and the fresh timestamp, and answers.
    send:
      - {path: [branch, isp, hq], label: "Response (92 B)", color: "#1c7ed6", pdu: {proto: "WireGuard Response", Type: "2", Size: "92 B", Src port: "UDP 51820"}}
  - caption: Both sides now hold session keys. The queued ping goes out as a type 4 data message, and the reply comes back the same way.
    send:
      - {path: [hq, isp, branch], label: "Data (ICMP echo)", color: "#e8590c", pdu: {proto: "WireGuard data", Type: "4", Inner src: "10.99.0.1", Inner dst: "10.99.0.2", Inner: "ICMP echo"}}
      - {path: [branch, isp, hq], label: "Data (ICMP reply)", color: "#c2255c", at: 1.5, pdu: {proto: "WireGuard data", Type: "4", Inner src: "10.99.0.2", Inner dst: "10.99.0.1", Inner: "ICMP reply"}}
```

```show
title: The handshake as tcpdump timed it
text: hq's Internet link while hq sends its first ping to 10.99.0.2, from a throwaway run of this lab after Task 1.
simplifies: Sizes are tcpdump's UDP lengths (WireGuard's payload), shown as B; the second and third pings, which reuse the session, are left out.
scene:
  type: ladder
  parties: [{hq: hq 198.51.100.2}, {branch: branch 203.0.113.2}]
  from: "wan-wireguard-point-to-point, tcpdump -v on hq:eth2 and wg show on hq (Task 1)"
simulate:
  - caption: After Task 1, wg show lists branch's peer with an endpoint and allowed ips, but no "latest handshake" line. There is no session yet.
    mark: {hq: {text: no handshake yet, tone: warn}}
  - caption: The ping goes into wg0. WireGuard holds it and sends a 148-byte Handshake Initiation, UDP 51820 to 51820.
    send:
      - {from: hq, to: branch, label: "handshake start (Initiation), 148 B", time: "19:15:07.832626", pdu: {proto: WireGuard Initiation, UDP length: "148", Src: "198.51.100.2:51820", Dst: "203.0.113.2:51820"}}
  - caption: 1.7 ms later branch's 92-byte Handshake Response arrives. Both sides now hold session keys.
    send:
      - {from: branch, to: hq, label: "handshake reply (Response), 92 B", time: "+1.7 ms", pdu: {proto: WireGuard Response, UDP length: "92", Src: "203.0.113.2:51820"}}
  - caption: The held ping leaves at once as a 128-byte data message, and the reply comes back the same way. That first ping took 4.22 ms; the next two 0.58 and 0.22 ms.
    send:
      - {from: hq, to: branch, label: "encrypted ping (Data), 128 B", time: "+1.9 ms"}
      - {from: branch, to: hq, label: "encrypted reply (Data), 128 B", time: "+2.1 ms"}
    mark: {hq: {text: session keys ready, tone: ok}}
```

**Predict.** Before Task 1, `wg show` on either node prints nothing. In the task you run `wg show` once before a ping and once after. Which lines will appear only in the second output, and what will its `transfer` counters count?

**Task 1.** On `hq`, create `wg0` with its private key and listening port. Add `branch` as a peer: its public key, its endpoint, and the one tunnel address it may use. Then give `wg0` its address and bring it up:

```bash on:hq
ip link add wg0 type wireguard
wg set wg0 listen-port 51820 private-key /etc/wireguard/private.key \
  peer j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ= endpoint 203.0.113.2:51820 allowed-ips 10.99.0.2/32
ip addr add 10.99.0.1/24 dev wg0
ip link set wg0 up
```

On `branch`, the mirror image, with `hq` as the peer:

```bash on:branch
ip link add wg0 type wireguard
wg set wg0 listen-port 51820 private-key /etc/wireguard/private.key \
  peer HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0= endpoint 198.51.100.2:51820 allowed-ips 10.99.0.1/32
ip addr add 10.99.0.2/24 dev wg0
ip link set wg0 up
```

Open **Capture** on `hq:eth2` with the filter `udp port 51820`, then:

```bash on:hq
wg show
ping -c2 -W1 10.99.0.2
wg show
```

```text
interface: wg0
  public key: HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0=
  private key: (hidden)
  listening port: 51820

peer: j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ=
  endpoint: 203.0.113.2:51820
  allowed ips: 10.99.0.2/32
  latest handshake: 2 seconds ago
  transfer: 348 B received, 404 B sent
```

```show
title: WireGuard on hq's Internet link
text: Live. Real WireGuard packets on hq–isp once Task 1 is done; ping 10.99.0.2 from hq.
live: {link: "hq:eth2", filter: "udp port 51820", label: "WireGuard", color: "#2b8a3e"}
```

### What happened

Configuring a peer sends nothing: WireGuard is silent until it has a packet to deliver. So the first `wg show` had no `latest handshake` and no `transfer` line. The ping created a session: a 148-byte initiation, a 92-byte response, then data.

The capture shows them as UDP payloads of 148, 92 and then 128 bytes. Each 128 is the 84-byte ping padded to 96, plus a 16-byte header and a 16-byte tag. `transfer` counts the UDP payload bytes per peer, handshake included:

- received: 92 + 2 × 128 = 348;
- sent: 148 + 2 × 128 = 404.

```quiz
question: "Both ends of the tunnel are configured but no traffic has flowed. What has WireGuard sent so far?"
choices:
  - text: "Nothing: the handshake starts only when a packet needs to cross the tunnel"
    correct: true
    why: "WireGuard is silent until it has data; the first ping triggers the initiation."
  - text: "A handshake every 10 seconds, to keep the tunnel up"
    why: "No keepalives are sent unless persistent-keepalive is set, and there's no periodic handshake on an idle tunnel."
  - text: "A certificate exchange, so each side learns the other's key"
    why: "There are no certificates; each side was given the other's public key in its configuration."
```
```quiz
question: "An attacker scans UDP port 51820 on hq with random packets. What does hq answer?"
choices:
  - text: "An error saying the key is unknown"
    why: "WireGuard sends nothing to an unknown key; that silence is deliberate."
  - text: "Nothing at all"
    correct: true
    why: "Packets that don't come from a configured peer's key are dropped silently, so a scanner can't tell the port from a filtered one."
  - text: "A Handshake Response with its public key"
    why: "A response is only sent to a valid initiation from a configured peer."
```

## Part 2: carry the LANs

The tunnel works between `10.99.0.1` and `10.99.0.2`. Now `pc1` should reach `pc2`. That takes two things on each gateway:

- a route that sends the remote LAN into `wg0`;
- the remote LAN in that peer's AllowedIPs.

**Predict.** Suppose you add only the route on `hq` (`10.2.0.0/24 via 10.99.0.2`) and leave AllowedIPs alone. Where exactly is `pc1`'s first ping dropped?

**Task 2.** On `hq`, allow `branch` to carry its LAN and route the LAN to it. `wg set ... allowed-ips` replaces the whole list, so include the tunnel address again:

```bash on:hq
wg set wg0 peer j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ= allowed-ips 10.99.0.2/32,10.2.0.0/24
```

```on:hq
configure terminal
ip route 10.2.0.0/24 10.99.0.2
end
```

On `branch`, the same for HQ's LAN:

```bash on:branch
wg set wg0 peer HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0= allowed-ips 10.99.0.1/32,10.1.0.0/24
```

```on:branch
configure terminal
ip route 10.1.0.0/24 10.99.0.1
end
```

```bash on:pc1
ping -c3 -W1 10.2.0.10
```

```show
title: AllowedIPs on the way out and on the way in
text: Simulated. Cryptokey routing picks the peer for the outgoing packet and checks the source of the incoming one.
start:
  ports:
    hq:eth2: {text: "branch: 10.2.0.0/24", tone: info}
    branch:eth2: {text: "hq: 10.1.0.0/24", tone: info}
simulate:
  - caption: pc1's packet to 10.2.0.10 reaches hq; the static route sends it into wg0, where 10.2.0.0/24 is in branch's AllowedIPs, so branch's session encrypts it.
    send:
      - {path: [pc1, hq], label: "to 10.2.0.10", color: "#e8590c"}
      - {path: [hq, isp, branch], label: "Data to branch", color: "#2b8a3e", at: 0.8}
  - caption: branch decrypts it and checks the source, 10.1.0.10, against hq's AllowedIPs. It matches, so the packet goes on to pc2.
    send:
      - {path: [branch, pc2], label: "from 10.1.0.10", color: "#e8590c"}
  - caption: Without 10.1.0.0/24 in hq's AllowedIPs on branch, the same packet would be decrypted and then dropped by the source check.
    send:
      - {path: [hq, isp, branch], label: "Data from 10.1.0.10", color: "#2b8a3e", drop: "source not allowed"}
```

```show
title: Each side's AllowedIPs after Task 2
text: wg show wg0 allowed-ips on both gateways, followed for pc1's ping to pc2.
simplifies: The public keys are shortened to their first characters.
scene:
  type: table
  from: "wan-wireguard-point-to-point, wg show wg0 allowed-ips on hq and branch (Task 2)"
tables:
  "hq: AllowedIPs per peer":
    columns: [peer, addresses it may use]
    rows:
      - ["j1b1Cu35… (branch)", "10.99.0.2/32 10.2.0.0/24"]
  "branch: AllowedIPs per peer":
    columns: [peer, addresses it may use]
    rows:
      - ["HGz6pehb… (hq)", "10.99.0.1/32 10.1.0.0/24"]
simulate:
  - caption: Out of hq. AllowedIPs works as a routing table that picks the peer. pc1's packet for 10.2.0.10 is routed into wg0; 10.2.0.0/24 is in branch's list, so branch's session encrypts it.
    mark: {"hq: AllowedIPs per peer": {"j1b1Cu35… (branch)": ok}}
  - caption: Into branch. After decrypting, branch checks the inner source, 10.1.0.10, against the list of the peer it came from. 10.1.0.0/24 is there, so pc2 gets it.
    mark: {"hq: AllowedIPs per peer": {"j1b1Cu35… (branch)": null}, "branch: AllowedIPs per peer": {"HGz6pehb… (hq)": ok}}
  - caption: The reply runs the same two lookups the other way. pc1's ping to 10.2.0.10 got 2 of 2 replies.
    mark: {"hq: AllowedIPs per peer": {"j1b1Cu35… (branch)": ok}}
```

```on:hq
show ip route 10.2.0.0/24
```

```text
Routing entry for 10.2.0.0/24
  Known via "static", distance 1, metric 0, best
  * 10.99.0.2, via wg0, weight 1
```

### What happened

The answer to the Predict: with the route but without AllowedIPs, the packet enters `wg0` on `hq` and is dropped right there. No peer's AllowedIPs contained `10.2.0.10`. `pc1` gets an Internet Control Message Protocol (ICMP) "Destination Host Unreachable" from `hq`'s LAN address, `10.1.0.1`. A ping from `hq` itself gets the same error from `10.99.0.1`. It also prints `sendmsg: Required key not available`, the kernel's `ENOKEY` error.

With both in place, three steps line up. The routing table picks `wg0`. AllowedIPs pick the peer. On the far side, AllowedIPs check the source. Two lists must agree, on both ends; getting that symmetry wrong is an easy mistake to make.

The two failures look different, which helps you find them. On the sending side, the sender gets an error at once. On the receiving side, nothing comes back at all: the packet was decrypted, judged and dropped at the far end, and only the far end's error counter shows it. So an immediate error points at your own list, and a timeout makes the other end's list a suspect.

> **Think about it:** with only one peer on `wg0`, you could set its AllowedIPs to `0.0.0.0/0`. What would that mean for sending, and what would it mean for receiving?

```quiz
question: "On branch, hq's AllowedIPs are 10.99.0.1/32 and 10.1.0.0/24. A packet decrypted with hq's session has source 10.5.5.5. What happens?"
choices:
  - text: "It is delivered, because it was encrypted with hq's key"
    why: "Decryption proves who sent it; the source must also be one that peer is allowed to use."
  - text: "It is dropped, because 10.5.5.5 is not in hq's AllowedIPs"
    correct: true
    why: "Cryptokey routing checks the inner source against the sending peer's AllowedIPs on receive."
  - text: "It is sent back to hq"
    why: "Nothing is reflected; a failed source check is a drop."
```
```quiz
question: "Which two things on hq must agree for pc1 to reach 10.2.0.0/24?"
choices:
  - text: "A route that sends 10.2.0.0/24 into wg0, and 10.2.0.0/24 in branch's AllowedIPs"
    correct: true
    why: "The routing table picks wg0; AllowedIPs picks the peer inside wg0. Either one missing breaks it."
  - text: "The same listen port on both ends and the same private key"
    why: "Ports may differ, and each node has its own private key; peers share public keys only."
  - text: "An IKE connection and a pre-shared key"
    why: "That's IPsec. WireGuard has no IKE and needs no pre-shared key."
```

## Summary

- A WireGuard peer is its public key. The whole configuration is an interface and, for each peer, a public key, an optional endpoint and a list of AllowedIPs.
- There is one fixed set of algorithms and no negotiation. Nothing can mismatch, but a hole in one algorithm means updating every endpoint.
- One round trip sets up a session: an initiation of 148 bytes and a response of 92 bytes. Fresh ephemeral keys in both messages give forward secrecy.
- WireGuard sends nothing until it has a packet to deliver, and a wrong key, a wrong port and a dead host all look the same from the outside.
- Sessions are short. A new handshake runs after 120 seconds of use, and keys older than 180 seconds are never used.
- When sending, AllowedIPs pick the peer by destination address. When receiving, they check that the source address belongs to the peer whose key encrypted the packet.
- You built the tunnel, and your first ping triggered the handshake. Each 84-byte ping became a 128-byte data message.
- You then carried both LANs, which takes a route into the tunnel and a matching AllowedIPs entry on each gateway. An immediate error points at your own list, and a timeout makes the other end's list a suspect.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Peer | Another node on the tunnel, identified by its public key alone | WireGuard's design in one paragraph |
| Endpoint | The IP address and port to which a peer's encrypted packets are sent | WireGuard's design in one paragraph |
| Key pair | A private key that never leaves the node, and the public key derived from it | Keys and identity |
| Ephemeral key | A throwaway key made for one session | The handshake: one round trip |
| Forward secrecy | A stolen key can't decrypt old sessions | The handshake: one round trip |
| Encrypted timestamp | The value in an initiation that has to grow, so a replayed initiation is ignored | The handshake: one round trip |
| Receiver index | The number in a data message that tells the receiver which session's keys to use | What a packet looks like |
| Authenticated cipher | Encryption that hides a packet and also proves nobody changed it | What a packet looks like |
| Cookie reply | An answer sent under load that makes the sender prove its address first | What a packet looks like |
| AllowedIPs | One list of prefixes per peer, used to choose the peer and to check the source | Cryptokey routing: AllowedIPs |
| Cryptokey routing | Tying addresses inside the tunnel directly to keys | Cryptokey routing: AllowedIPs |

## Verify

```console
labctl check wan-wireguard-point-to-point
```

## Security lens

- The private key is the identity. Anyone who copies `/etc/wireguard/private.key` *is* `hq` to every peer; there is no revocation list, only removing that public key from every peer. For the same reason, never share one key between two machines: the paper warns that a packet recorded on its way to one could then be replayed to the other (§5.1).
- Unknown keys get no answer at all, so the port can't be fingerprinted by scanning. One exception needs the gateway's public key: under load, a sender that has it can get a cookie reply before its own key is checked ([Linux receive.c](https://github.com/torvalds/linux/blob/v6.8/drivers/net/wireguard/receive.c)). A public key isn't a secret, but there is no reason to publish it.
- When `hq` is under load, it can answer initiations with cookie replies (message type 3). They make the sender prove its address before `hq` spends work.
- AllowedIPs stops a peer from spoofing addresses it doesn't own, but within its own AllowedIPs a peer can send anything. Filtering what a peer may *reach* is a firewall's job (nftables on `wg0`).
- Notice it: `wg show` lists every peer and its last handshake; an unexpected peer or a stale handshake stands out.

## Further consideration

1. WireGuard has no equivalent of IKE's identities or Extensible Authentication Protocol (EAP). How would a company with 5,000 laptops manage keys?
2. Why does WireGuard pad the inner packet to a multiple of 16 bytes?

## Reference

- [WireGuard whitepaper §2, §5.4](https://www.wireguard.com/papers/wireguard.pdf): cryptokey routing, message formats, timers
- [wg(8)](https://git.zx2c4.com/wireguard-tools/about/src/man/wg.8): `wg set`, `wg show`, AllowedIPs semantics
- [WireGuard protocol](https://www.wireguard.com/protocol/): handshake and data message layout, Noise IK, message fields and sizes, Diffie-Hellman (DH) steps, `mac1`/`mac2`, cookie, timestamp rule, transport keys
- [Linux drivers/net/wireguard/messages.h](https://github.com/torvalds/linux/blob/v6.8/drivers/net/wireguard/messages.h): timer and counter constants, replay window size
- [The Noise Protocol Framework](https://noiseprotocol.org/noise.html): the `IK` handshake pattern
- [WireGuard paper](https://www.wireguard.com/papers/wireguard.pdf), Jason A. Donenfeld, draft revision of June 1, 2020: motives and costs (§1), the fundamental principle (§2), one list for both directions (§3), silence and timestamps (§5.1), pre-shared key (§5.2), cookies (§5.3), header alignment (§5.4.6), timers (§6)
- [WireGuard: Known Limitations](https://www.wireguard.com/known-limitations/): no TCP mode, no obfuscation, identity hiding without forward secrecy, clocks that jump
- [NDSS Symposium 2017: WireGuard](https://www.ndss-symposium.org/ndss2017/ndss-2017-programme/wireguard-next-generation-kernel-network-tunnel/): first conference publication, February 27, 2017 (Introduction)
- [WireGuard 1.0.0 for Linux 5.6 Released](https://lists.zx2c4.com/pipermail/wireguard/2020-March/005206.html): Donenfeld's announcement, March 30, 2020 (Introduction)
- [Linux drivers/net/wireguard/allowedips.c](https://github.com/torvalds/linux/blob/v6.8/drivers/net/wireguard/allowedips.c): the lookup returns the deepest matching prefix (longest match)
- [Linux drivers/net/wireguard/timers.c](https://github.com/torvalds/linux/blob/v6.8/drivers/net/wireguard/timers.c): retry limit, dead-peer timer, erasing keys
- [Linux drivers/net/wireguard/device.c](https://github.com/torvalds/linux/blob/v6.8/drivers/net/wireguard/device.c), [receive.c](https://github.com/torvalds/linux/blob/v6.8/drivers/net/wireguard/receive.c): default MTU; cookie replies under load
- [Request for Comments (RFC) 1122 §4.1.3.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-4.1.3.1): a host should answer a datagram to a closed UDP port with an ICMP Port Unreachable message (quiz)
- [WireGuard home page](https://www.wireguard.com/): versions for Windows, macOS, BSD, iOS and Android (Introduction)
