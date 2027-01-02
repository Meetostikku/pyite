# A hub for a traveling laptop: AllowedIPs as routing

## Introduction

**What this lab builds.** One WireGuard tunnel per pair of sites stops scaling once people travel. Here a
laptop gets a single tunnel, to the headquarters gateway `hq`, and `hq` relays its traffic on to the branch: a
**hub**. WireGuard's list of **AllowedIPs**, the addresses that belong to each peer, then does the routing on
the hub and the filtering on the branch.

**Where it came from.** `wan-wireguard-point-to-point` tells where WireGuard came from and why it has so few
choices; a peer there is a public key plus its AllowedIPs. The hub-and-spoke shape is much older than
WireGuard. When companies joined their sites with leased lines and carrier circuits, the networks were
generally not fully meshed: a small office connected to the nearest regional office, and the regional offices
to each other
([Request for Comments (RFC) 2764 §2.1](https://www.rfc-editor.org/rfc/rfc2764.html#section-2.1)).

**Where this lab fits.** This is the second of three labs in the WireGuard series of the Wide Area Network
(WAN) and Virtual Private Networks (VPNs) module. It keeps the `hq`–`branch` tunnel of `point-to-point` and
adds the laptop; `roaming` then moves the laptop between networks.

## Before you start

- `wan-wireguard-point-to-point`: WireGuard keys, the handshake and AllowedIPs. A peer is its public key, the first packet triggers the handshake, and AllowedIPs pick the peer when sending and check the source when receiving.
- Static routes, Internet Protocol (IP) forwarding and longest-prefix match on an ordinary router.

## Scenario

Headquarters (HQ) and the branch now share a WireGuard tunnel. A sales engineer's `laptop` needs to reach both offices from wherever it is. Rather than give the laptop a tunnel to every office, you make `hq` a **hub**. The laptop has one peer, `hq`, and `hq` relays its traffic to the branch. Along the way you'll see AllowedIPs act as a router on `hq` and as a firewall on `branch`.

| Node | Uplink | WireGuard (`wg0`) | Public key |
|---|---|---|---|
| `hq` | `198.51.100.2`, port 51820 | `10.99.0.1/24` | `HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0=` |
| `branch` | `203.0.113.2`, port 51820 | `10.99.0.2/24` | `j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ=` |
| `laptop` | home Wi-Fi `192.0.2.2` (`eth1`); a phone hotspot `192.0.2.6` (`eth2`) as backup | `10.99.0.3/24` | `hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=` |

## Concepts for this lab

### Hub and spoke with WireGuard

WireGuard has no notion of a "server" or "client". Every node runs the same code. What makes `hq` a hub is only its configuration: it has several peers, and IP forwarding moves packets between them. The nodes around it, which have only the hub as a peer, are its **spokes**.

Follow a packet from the laptop to the branch. It arrives on `wg0`. The routing table sends it back out of `wg0`. Cryptokey routing (AllowedIPs) then picks a different peer, `branch`, for the second leg.

Why a hub at all? The alternative is a full mesh, where every site has a tunnel to every other. With WireGuard that means every node holds every other node's key, and a new site is an edit everywhere.

With *n* sites a mesh needs n × (n − 1) / 2 tunnels: 3 for three sites, 45 for ten, 1,225 for fifty. With a hub, a new laptop is one peer on the hub and one on the laptop.

The hub charges for that. An Internet Engineering Task Force (IETF) problem statement on large Virtual Private Networks (VPNs) lists the costs of this star topology ([Request for Comments (RFC) 7018 §3.2](https://www.rfc-editor.org/rfc/rfc7018.html#section-3.2)):

- the hub's processor and its Internet link carry all the traffic between spokes;
- each packet is encrypted and decrypted more than once;
- two users in the same building still talk through their hubs, even though a direct path exists.

That text is about Internet Protocol Security (IPsec), but the shape of the network is the same here. Two more costs follow from how it works (the lesson's own reasoning, not from the RFC). If the hub is down, no spoke reaches any other. And the hub sees every relayed packet in the clear, because it decrypts one session before it encrypts the next.

```mermaid
flowchart TD
  L["laptop<br/>peer: hq, AllowedIPs 10.99.0.0/24, 10.1.0.0/24, 10.2.0.0/24"] -->|"Data, laptop's session"| H["hq (hub)<br/>peers: branch, laptop"]
  H -->|"Data, branch's session"| B["branch<br/>peer: hq"]
```

### The same list, three jobs

AllowedIPs is set per peer, and on each node it answers a different question:

| Node | Peer | AllowedIPs | Job |
|---|---|---|---|
| `laptop` | `hq` | `10.99.0.0/24, 10.1.0.0/24, 10.2.0.0/24` | "everything at the company goes to the hub" |
| `hq` | `laptop` | `10.99.0.3/32` | send `10.99.0.3` to the laptop; accept only source `10.99.0.3` from it |
| `hq` | `branch` | `10.99.0.2/32, 10.2.0.0/24` | send the branch Local Area Network (LAN) to the branch |
| `branch` | `hq` | `10.99.0.1/32, 10.1.0.0/24` (today) | accept only these sources from `hq` |

On a spoke, the hub's AllowedIPs are a summary of "everything behind the hub". On the hub, each spoke's AllowedIPs are exactly what lives behind that spoke.

The project's own description fits this table: when sending, the list behaves as a sort of routing table; when receiving, as a sort of access control list ([wireguard.com](https://www.wireguard.com/)).

The trust is lopsided, and the lesson's own reasoning is why. The hub knows which key owns each address, so it can hold every spoke to its own. A spoke has only the hub's key to go by. It can't tell which laptop a relayed packet came from, so it has to believe the hub's check.

The same prefix can't belong to two peers on one interface. If you add a prefix to one peer that another peer already has, it moves to the new peer. Prefixes of different lengths may overlap, and the longest match decides.

In practice this means that a typing mistake on a hub can cut off a site that worked. Give a new peer a prefix that belongs to an old one, and the old one loses it without an error message. So after adding a peer to a hub, list the AllowedIPs of all peers, not only the new one.

<details class="deeper"><summary>Going deeper: how the kernel stores and uses AllowedIPs</summary>

All the peers' AllowedIPs on one interface live in one table (`drivers/net/wireguard/allowedips.c`). It is a binary trie, a tree keyed on address bits. Each prefix is a node that points at one peer. Adding a prefix that already exists just repoints that node at the new peer. That is why one prefix can only have one owner.

**Longest match, worked on `hq`.** Suppose `hq` held `10.2.0.0/16` for one peer and `10.2.0.0/24` for `branch`. A packet for `10.2.0.10` matches both and goes to `branch`, the longer prefix; a packet for `10.2.5.1` matches only the `/16`. That is exactly how a routing table behaves, but the result is a *peer*, not a next hop.

**The hub's forwarding path**, for the laptop's ping to `pc2` after Task 2:

1. `hq` decrypts with the laptop's session. The source `10.99.0.3` is in the laptop's AllowedIPs (`10.99.0.3/32`), so the packet is accepted and appears as received on `wg0`.
2. The routing table, not WireGuard, decides what happens next. `10.2.0.0/24` is reachable through `wg0`, so the packet is forwarded back out of the same interface. IP forwarding must be on, and any firewall rule for `iifname wg0 oifname wg0` must allow it.
3. On the way out, `wg0` looks up `10.2.0.10` in the trie and finds `branch`, so it encrypts with `branch`'s session and sends to `203.0.113.2:51820`.
4. `branch` decrypts and checks the source `10.99.0.3` against `hq`'s AllowedIPs. Before Task 2 that fails and counts as a receive error.

**The 0.0.0.0/0 case.** A peer with `0.0.0.0/0` matches every destination no other peer's entry covers, and accepts any source. On a single-peer laptop that is the usual "send everything through the company" setting. On a hub with several peers, only one of them could hold it.

**What happens to a packet with no owner.** If no peer's list covers the destination, the sender gets an error at once, and an Internet Control Message Protocol (ICMP) message goes back to the host that sent it ([WireGuard paper §3](https://www.wireguard.com/papers/wireguard.pdf)). An ordinary router with no route behaves the same way. WireGuard never falls back to sending the packet unencrypted.

</details>

### No endpoint, no problem

`hq` doesn't know where the laptop will be: hotel Wi-Fi today, a hotspot tomorrow. So `hq`'s peer entry for the laptop has **no endpoint**. When the laptop's handshake arrives, `hq` records the source address and port it came from as the laptop's endpoint. Until then, `hq` simply can't send to the laptop: the laptop must speak first. The laptop also has no fixed listening port, so `wg` picks a random one.

Learning the address from traffic replaces two things you would otherwise need: a fixed address for every laptop, or a naming service that each laptop updates. It is safe to believe because only a packet that passed the cryptographic check counts. The paper makes the endpoint optional for exactly this case ([WireGuard paper §2.1](https://www.wireguard.com/papers/wireguard.pdf)).

WireGuard sends and listens on the same port. The paper gives simplicity and working through address translation as the reasons ([WireGuard paper §2.1](https://www.wireguard.com/papers/wireguard.pdf)). For the hub, this means the answer goes back to the very port the laptop sent from, which is the port that a translator or firewall in between has open.

The cost is that the hub is helpless until then. After the hub restarts with this configuration, it knows no laptop's address again. A server in the office that wants to push something to the laptop has to wait until the laptop sends a packet.

### Persistent keepalive

WireGuard sends nothing when idle. That's quiet and efficient, but it has a catch. A Network Address Translation (NAT) router or stateful firewall in front of the laptop keeps a User Datagram Protocol (UDP) mapping for it. After an idle timeout, the device forgets that mapping. Then `hq` can't reach the laptop until the laptop sends again.

The timeout depends on the device. Linux connection tracking, for example, keeps a UDP entry 30 s until replies are seen and 120 s after. `persistent-keepalive 25` makes the laptop send an empty, authenticated packet every 25 seconds of idleness to keep that mapping alive. Only the side behind the NAT needs it.

Why does the packet have to come from inside? The IETF's rules for NAT devices require that an *outgoing* packet refreshes a UDP mapping. Refreshing on incoming packets is optional, because a stranger could then hold a mapping open for ever ([RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.3)). So keepalives from the hub might not help.

The same section says a UDP mapping should last at least two minutes, and recommends five or more. But it also notes that real devices vary greatly. The WireGuard project picked 25 seconds as an interval that works with a wide variety of firewalls, and advises leaving the feature off if you don't need it ([Quick Start](https://www.wireguard.com/quickstart/)).

What does it cost? The bytes hardly matter. In the lesson's own reasoning, the price is that a phone or laptop has to wake its radio to send them, and that a node which would otherwise be silent now shows an observer that a tunnel is there.

<details class="deeper"><summary>Going deeper: the two kinds of keepalive</summary>

A WireGuard keepalive is a type 4 data message with an empty payload. It is 16 bytes of header and a 16-byte tag: 32 bytes of UDP payload (`MESSAGE_MINIMUM_LENGTH` in the Linux driver). There are two reasons to send one:

- **Passive keepalive** (part of the protocol): a peer received a packet but sent nothing back within `KEEPALIVE_TIMEOUT` (10 s in the Linux driver). It then sends an empty packet, so the sender knows the session still works. It only happens in reply to traffic.
- **Persistent keepalive** (off unless configured): sent after *N* seconds in which no authenticated packet was sent or received, purely to keep middlebox state alive. The Linux driver restarts this timer at every such packet, in either direction, so a busy tunnel sends none.

The interval has to be shorter than the shortest UDP idle timeout of any NAT or firewall on the path, which you usually can't know in advance. The `wg(8)` manual says a peer behind NAT that rarely sends but must be reachable "might benefit" from 25 seconds, and that most users won't need the setting at all. The cost is one 60-byte IPv4 packet per peer per interval (20 IP + 8 UDP + 32).

</details>

## Part 1: add the laptop

In this Part you add the laptop as `hq`'s second peer. The laptop moves around, so `hq` gets its key and its tunnel address but no endpoint. Step through what that means for traffic in each direction:

```show
title: A peer with no endpoint
text: Step through hq trying to reach the laptop before and after the laptop's first handshake.
simulate:
  - caption: After Task 1, hq knows the laptop's public key and its one address, 10.99.0.3, but not where on the Internet the laptop is.
    ports: {hq:eth2: {text: "laptop: no endpoint", tone: warn}}
  - caption: hq pings 10.99.0.3. AllowedIPs picks the laptop's peer, but there is no address to send the encrypted packet to, so it never leaves hq.
    send:
      - {from: hq, to: isp, label: "→ 10.99.0.3", color: "#e8590c", drop: "no endpoint"}
  - caption: The laptop pings 10.1.0.10. Its peer, hq, has an endpoint, so the laptop sends a Handshake Initiation to 198.51.100.2:51820.
    send:
      - {path: [laptop, isp, hq], label: "Initiation", color: "#1c7ed6", pdu: {proto: "WireGuard Initiation", Type: "1", Size: "148 B", Dst port: "UDP 51820"}}
  - caption: hq checks the laptop's key, answers, and records the source address and port of that packet as the laptop's endpoint.
    send:
      - {path: [hq, isp, laptop], label: "Response", color: "#1c7ed6", pdu: {proto: "WireGuard Response", Type: "2", Size: "92 B", Src port: "UDP 51820"}}
    ports: {hq:eth2: {text: "laptop: 192.0.2.2", tone: ok}}
  - caption: Now hq can reach 10.99.0.3 too. Traffic flows both ways, inside the tunnel.
    send:
      - {path: [laptop, isp, hq, pc1], label: "→ 10.1.0.10", color: "#e8590c"}
      - {path: [pc1, hq, isp, laptop], label: "reply", color: "#c2255c", at: 2.2}
```

```show
title: hq before and after the laptop's first packet
text: hq's view of the laptop peer, from a throwaway run of this lab, before and after the laptop brings up its tunnel.
simplifies: branch's peer is cut from the wg show output; the laptop's source port is random (this run got 35848).
scene: {type: terminal, host: "root@hq", prompt: "#", from: "wan-wireguard-hub-allowed-ips, wg show and ping on hq (Task 1)"}
simulate:
  - caption: hq has the laptop's public key and its one address, but no endpoint line.
    run:
      cmd: wg show
      out: |
        peer: hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=
          allowed ips: 10.99.0.3/32
      hl: {"allowed ips: 10.99.0.3/32": info}
  - caption: hq pings the laptop. AllowedIPs picks the peer, but there is nowhere to send the packet, so the kernel refuses it.
    run:
      cmd: ping -c1 -W1 10.99.0.3
      out: |
        ping: sendmsg: Destination address required
        From 10.99.0.1 icmp_seq=1 Destination Host Unreachable
        1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
      hl: {"Destination address required": bad}
  - caption: endpoints says the same in one word.
    run:
      cmd: wg show wg0 endpoints
      out: |
        j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ=	203.0.113.2:51820
        hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=	(none)
      hl: {"(none)": warn}
  - caption: The laptop brings up wg0 and sends to hq. hq records the address and port that packet came from as the laptop's endpoint.
    run:
      cmd: wg show wg0 endpoints
      out: |
        j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ=	203.0.113.2:51820
        hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=	192.0.2.2:35848
      hl: {"192.0.2.2:35848": ok}
  - caption: Now hq can start the conversation too.
    run:
      cmd: ping -c2 -W1 10.99.0.3
      out: |
        64 bytes from 10.99.0.3: icmp_seq=1 ttl=64 time=0.484 ms
        64 bytes from 10.99.0.3: icmp_seq=2 ttl=64 time=0.321 ms
        2 packets transmitted, 2 received, 0% packet loss, time 1030ms
      hl: {"0% packet loss": ok}
```

**Predict.** The card shows that `hq` can't reach the laptop until the laptop speaks. After the laptop's first ping, `wg show wg0 endpoints` on `hq` lists an address and port for the laptop. Which port will it be, given that the laptop sets no `listen-port`?

**Task 1.** On `hq`, add the laptop as a second peer: its public key and the one address it may use, with no endpoint:

```bash on:hq
wg set wg0 peer hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs= allowed-ips 10.99.0.3/32
```

On `laptop`, create `wg0` with `hq` as its only peer, for the whole overlay (the tunnel addresses that all the nodes share) and both office LANs, with a keepalive; then route the office LANs into the tunnel:

```bash on:laptop
ip link add wg0 type wireguard
wg set wg0 private-key /etc/wireguard/private.key \
  peer HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0= endpoint 198.51.100.2:51820 \
  allowed-ips 10.99.0.0/24,10.1.0.0/24,10.2.0.0/24 persistent-keepalive 25
ip addr add 10.99.0.3/24 dev wg0
ip link set wg0 up
```

```on:laptop
configure terminal
ip route 10.1.0.0/24 10.99.0.1
ip route 10.2.0.0/24 10.99.0.1
end
```

```bash on:laptop
ping -c3 -W1 -I 10.99.0.3 10.1.0.10
wg show
```

```text
peer: HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0=
  endpoint: 198.51.100.2:51820
  allowed ips: 10.99.0.0/24, 10.1.0.0/24, 10.2.0.0/24
  latest handshake: 7 seconds ago
  transfer: 476 B received, 564 B sent
  persistent keepalive: every 25 seconds
```

```bash on:hq
wg show wg0 endpoints
wg show wg0 allowed-ips
```

```text
j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ=	203.0.113.2:51820
hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=	192.0.2.2:33861
j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ=	10.99.0.2/32 10.2.0.0/24
hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=	10.99.0.3/32
```

### What happened

Before the laptop spoke, `hq` had a peer with no endpoint. A ping from `hq` to `10.99.0.3` found the right peer in AllowedIPs but had nowhere to send it. It failed with "Destination address required".

Compare that with Part 2 of the previous lab, where a packet with no matching peer failed with a missing key. The two errors tell you how far the packet got. A missing key means that no AllowedIPs entry matched. A missing destination address means that the peer was found, but not its place on the Internet.

The laptop's ping triggered a handshake to `198.51.100.2:51820`. `hq` learned the laptop's endpoint, `192.0.2.2:33861`, from the handshake's source. That answers the Predict: port 33861 is random, because the laptop has no `listen-port`. Yours will differ.

```quiz
question: "hq's peer entry for the laptop has no endpoint. How does hq find out where to send the laptop's packets?"
choices:
  - text: "From the source address and port of the laptop's authenticated handshake"
    correct: true
    why: "hq records where the laptop's packets come from; until the laptop speaks, hq can't send to it."
  - text: "From the Domain Name System (DNS), using the laptop's name"
    why: "WireGuard doesn't look peers up; an endpoint is learned or configured, never resolved on demand."
  - text: "It broadcasts to the whole Internet"
    why: "There is no broadcast; with no endpoint, sending fails with 'Destination address required'."
```

## Part 2: relay through the hub

In this Part the laptop reaches `branch`'s LAN through `hq`. Step through the two WireGuard legs, and the check at `branch` that drops the packet until Task 2:

```show
title: laptop to pc2, through the hub
text: Simulated. Two WireGuard legs; the second one is dropped by branch's source check until Task 2.
start:
  ports:
    branch:eth2: {text: "hq: 10.99.0.1, 10.1/24", tone: warn}
simulate:
  - caption: laptop sends to 10.2.0.10. Its route points at 10.99.0.1 on wg0, and hq's AllowedIPs on the laptop contain 10.2.0.0/24, so the laptop's session to hq encrypts it.
    send:
      - {path: [laptop, isp, hq], label: "Data (src 10.99.0.3)", color: "#2b8a3e"}
  - caption: hq decrypts it, checks the source 10.99.0.3 against the laptop's AllowedIPs (fine), then routes it back into wg0. 10.2.0.0/24 is in branch's AllowedIPs, so branch's session encrypts it.
    send:
      - {path: [hq, isp, branch], label: "Data (src 10.99.0.3)", color: "#2b8a3e"}
  - caption: branch decrypts it and checks the source against hq's AllowedIPs, 10.99.0.1/32 and 10.1.0.0/24. 10.99.0.3 isn't there, so the packet is dropped.
    send:
      - {path: [hq, isp, branch], label: "src 10.99.0.3", color: "#e8590c", drop: "source not allowed"}
    ports:
      branch:eth2: {text: "drop · RX error", tone: bad}
  - caption: After Task 2, hq's AllowedIPs on branch include 10.99.0.0/24, the packet is delivered to pc2, and the reply goes back the same way.
    send:
      - {path: [branch, pc2], label: "ICMP echo", color: "#e8590c"}
      - {path: [pc2, branch, isp, hq, isp, laptop], label: "ICMP reply", color: "#c2255c", at: 1}
    ports:
      branch:eth2: {text: "hq: 10.99/24, 10.1/24", tone: ok}
```

**Predict.** The card shows `branch` dropping the relayed packet. `laptop` sends three pings to `pc2`. By how much will the `errors` column of `branch`'s `wg0` grow? And which node's AllowedIPs must change to fix it: `laptop`'s, `hq`'s or `branch`'s?

Try it, and look at `branch`'s `wg0` counters before and after:

```bash on:laptop
ping -c3 -W1 -I 10.99.0.3 10.2.0.10
```

```bash on:branch
ip -s link show wg0
```

```text
    RX:  bytes packets errors dropped  missed   mcast
           616       6      3       0       0       0
```

**Task 2.** On `branch`, let `hq` send packets from anywhere in the overlay, not just from itself:

```bash on:branch
wg set wg0 peer HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0= allowed-ips 10.99.0.0/24,10.1.0.0/24
```

```bash on:laptop
ping -c3 -W1 -I 10.99.0.3 10.2.0.10
```

### What happened

The relayed echo requests reached `branch` encrypted by `hq`'s session, but with source `10.99.0.3`. Cryptokey routing on `branch` only accepted sources in `hq`'s AllowedIPs. So it dropped them and counted three receive `errors` on `wg0`, one per ping.

The `bytes` and `packets` columns count everything `wg0` has received since it came up in `wan-wireguard-point-to-point`. So yours depend on what you sent before (another test run showed `852` and `8`). Compare `errors` before and after the ping.

That is the security property doing its job: a packet's source address is only believed if the right key encrypted it. The fix was on `branch`. Widening `hq`'s AllowedIPs to the whole overlay told `branch` "`hq` speaks for everyone in `10.99.0.0/24`". The same entry made `branch` send its replies for `10.99.0.3` to `hq`, which relays them to the laptop.

Notice how the failure looked from the laptop: just silence. The laptop's own tunnel was healthy, with a fresh handshake. The hub had done its part. Only the third machine along the path knew that anything was wrong, and it told nobody except its own counter. With relayed WireGuard traffic, check every hop's counters, starting at the far end.

Naming the whole overlay is a trade. It saves you an edit on the branch for every new laptop. In return, the branch accepts traffic from any overlay address the hub lets through. Listing only the laptop's own address would be tighter, and it would be one more edit per laptop per branch.

> **Think about it:** if you also wanted the laptop and the branch to talk directly, without `hq` in the path, what would each need to know about the other? Why is that hard when the laptop's address keeps changing? (`wan-dmvpn-spoke-shortcuts` solves the same problem for IPsec.)

```quiz
question: "The laptop could reach pc1 but not pc2 before Task 2. Where were its packets to pc2 dropped?"
choices:
  - text: "On branch, because the source 10.99.0.3 wasn't in hq's AllowedIPs"
    correct: true
    why: "hq relayed them correctly, but branch's source check only allowed hq's own address and the HQ LAN; wg0 counted RX errors."
  - text: "On hq, because a hub can't forward between two peers on one interface"
    why: "hq forwards wg0 to wg0 like any router; the request reached branch, as its counters show."
  - text: "On the laptop, because its AllowedIPs lacked 10.2.0.0/24"
    why: "The laptop's AllowedIPs for hq include 10.2.0.0/24, so the packet went to hq."
```

## Summary

- WireGuard has no servers or clients. A hub is a node with several peers and IP forwarding, and it sends a relayed packet back out of the same interface.
- A hub saves tunnels and edits. In return it carries all the traffic between spokes, sees that traffic in the clear, and cuts every spoke off from the others when it is down.
- On a spoke, the hub's AllowedIPs summarize everything behind the hub. On the hub, each spoke's AllowedIPs are exactly what lives behind that spoke.
- One prefix belongs to one peer on an interface. Adding it to a second peer silently takes it from the first, so list all the peers after a change.
- A peer without an endpoint has to speak first. You saw the hub fail with "Destination address required" until the laptop's first packet showed where it was.
- Persistent keepalive sends an empty authenticated packet after a set idle time, so that a translator or firewall in front of the laptop keeps its mapping.
- You relayed the laptop's traffic through the hub. The branch dropped it, one receive error per ping, until its AllowedIPs for the hub covered the laptop's address.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Hub | A node with several peers that forwards packets between them | Hub and spoke with WireGuard |
| Spoke | A node that has only the hub as a peer | Hub and spoke with WireGuard |
| Full mesh | A tunnel between every pair of sites, n × (n − 1) / 2 in all | Hub and spoke with WireGuard |
| Prefix owner | The one peer on an interface that a given AllowedIPs prefix points to | The same list, three jobs |
| Learned endpoint | A peer's address and port, taken from its authenticated packets instead of the configuration | No endpoint, no problem |
| UDP mapping | The entry a translator or firewall keeps for a flow and forgets after an idle timeout | Persistent keepalive |
| Persistent keepalive | An empty authenticated packet sent after a configured idle time | Persistent keepalive |
| Passive keepalive | An empty packet sent when a peer received something but had nothing to send back | Persistent keepalive |
| Receive errors on the interface | The counter that grows when a source address isn't in the sending peer's AllowedIPs | Part 2: relay through the hub |

## Verify

```console
labctl check wan-wireguard-hub-allowed-ips
```

## Security lens

- On `branch`, `hq` now speaks for the whole overlay. If any spoke is compromised, the hub relays its traffic to the branch. Hubs can filter between peers with nftables on `wg0` (`iifname wg0 oifname wg0`), not with AllowedIPs alone.
- A lost laptop is a valid key. Removing it is `wg set wg0 peer <key> remove` on `hq`, which takes effect at once; there is no other revocation.
- Notice it: rising `RX errors` on `wg0` mean a peer is sending sources outside its AllowedIPs (a misconfiguration, or something worse).

## Further consideration

1. Put `0.0.0.0/0` in the laptop's AllowedIPs for `hq`. What happens to the laptop's Internet traffic, and what extra route must the laptop keep so that its own WireGuard packets to `198.51.100.2` don't try to go into the tunnel?
2. WireGuard won't let the same AllowedIPs prefix belong to two peers on one interface. Why would allowing that be dangerous?

## Reference

- [WireGuard whitepaper §2](https://www.wireguard.com/papers/wireguard.pdf): cryptokey routing on send and receive, endpoint updates
- [wg(8)](https://git.zx2c4.com/wireguard-tools/about/src/man/wg.8): `allowed-ips`, `persistent-keepalive`, `remove`
- [WireGuard protocol](https://www.wireguard.com/protocol/): passive keepalive
- [Linux drivers/net/wireguard/allowedips.c, messages.h](https://github.com/torvalds/linux/tree/v6.8/drivers/net/wireguard): the AllowedIPs trie, `KEEPALIVE_TIMEOUT`, `MESSAGE_MINIMUM_LENGTH`
- [Linux nf_conntrack sysctls](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): UDP timeouts
- [WireGuard: Quick start and NAT](https://www.wireguard.com/quickstart/): persistent keepalive
- [WireGuard home page](https://www.wireguard.com/): AllowedIPs as "a sort of routing table" and "a sort of access control list"
- [WireGuard paper](https://www.wireguard.com/papers/wireguard.pdf), Jason A. Donenfeld: optional endpoint and one port for both directions (§2.1), packets that match no peer (§3)
- [Linux drivers/net/wireguard/timers.c](https://github.com/torvalds/linux/blob/v6.8/drivers/net/wireguard/timers.c): what restarts the persistent keepalive timer
- [RFC 7018 §3.2](https://www.rfc-editor.org/rfc/rfc7018.html#section-3.2), Auto-Discovery VPN Problem Statement and Requirements (V. Manral, S. Hanna, September 2013): what a star topology costs
- [RFC 4787 §4.3](https://www.rfc-editor.org/rfc/rfc4787.html#section-4.3), Network Address Translation (NAT) Behavioral Requirements for Unicast UDP (F. Audet, C. Jennings, January 2007): mapping timers and which direction refreshes them
- B. Gleeson and others, [RFC 2764 §2.1](https://www.rfc-editor.org/rfc/rfc2764.html#section-2.1), "A Framework for IP Based Virtual Private Networks", February 2000: leased lines and carrier circuits, and networks that were generally not fully meshed (Introduction)
