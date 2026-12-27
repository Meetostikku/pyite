# A hub for a traveling laptop: AllowedIPs as routing

## Before you start

- `wan-wireguard-point-to-point`: WireGuard keys, the handshake and AllowedIPs.

## Scenario

Headquarters (HQ) and the branch now share a WireGuard tunnel. A sales engineer's `laptop` needs to reach both offices from wherever it is. Rather than give the laptop a tunnel to every office, you make `hq` a **hub**. The laptop has one peer, `hq`, and `hq` relays its traffic to the branch. Along the way you'll see AllowedIPs act as a router on `hq` and as a firewall on `branch`.

| Node | Uplink | WireGuard (`wg0`) | Public key |
|---|---|---|---|
| `hq` | `198.51.100.2`, port 51820 | `10.99.0.1/24` | `HGz6pehbeETfOL8V2WgvZXuZZ6VGkI9qO3PlqCkmfT0=` |
| `branch` | `203.0.113.2`, port 51820 | `10.99.0.2/24` | `j1b1Cu35XG5i4vdmGWmnK64vi1zebub/EOH0pXyn9wQ=` |
| `laptop` | home Wi-Fi `192.0.2.2` (`eth1`); a phone hotspot `192.0.2.6` (`eth2`) as backup | `10.99.0.3/24` | `hynCkkGLZcvoaUH2UqkXlSB7ubNAgoqnLwB2YjrM6xs=` |

## Concepts for this lab

### Hub and spoke with WireGuard

WireGuard has no notion of a "server" or "client". Every node runs the same code. What makes `hq` a hub is only its configuration: it has several peers, and Internet Protocol (IP) forwarding moves packets between them.

Follow a packet from the laptop to the branch. It arrives on `wg0`. The routing table sends it back out of `wg0`. Cryptokey routing (AllowedIPs) then picks a different peer, `branch`, for the second leg.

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

The same prefix can't belong to two peers on one interface. If you add a prefix to one peer that another peer already has, it moves to the new peer. Prefixes of different lengths may overlap, and the longest match decides.

<details class="deeper"><summary>Going deeper: how the kernel stores and uses AllowedIPs</summary>

All the peers' AllowedIPs on one interface live in one table (`drivers/net/wireguard/allowedips.c`). It is a binary trie, a tree keyed on address bits. Each prefix is a node that points at one peer. Adding a prefix that already exists just repoints that node at the new peer. That is why one prefix can only have one owner.

**Longest match, worked on `hq`.** Suppose `hq` held `10.2.0.0/16` for one peer and `10.2.0.0/24` for `branch`. A packet for `10.2.0.10` matches both and goes to `branch`, the longer prefix; a packet for `10.2.5.1` matches only the `/16`. That is exactly how a routing table behaves, but the result is a *peer*, not a next hop.

**The hub's forwarding path**, for the laptop's ping to `pc2` after Task 2:

1. `hq` decrypts with the laptop's session. The source `10.99.0.3` is in the laptop's AllowedIPs (`10.99.0.3/32`), so the packet is accepted and appears as received on `wg0`.
2. The routing table, not WireGuard, decides what happens next. `10.2.0.0/24` is reachable through `wg0`, so the packet is forwarded back out of the same interface. IP forwarding must be on, and any firewall rule for `iifname wg0 oifname wg0` must allow it.
3. On the way out, `wg0` looks up `10.2.0.10` in the trie and finds `branch`, so it encrypts with `branch`'s session and sends to `203.0.113.2:51820`.
4. `branch` decrypts and checks the source `10.99.0.3` against `hq`'s AllowedIPs. Before Task 2 that fails and counts as a receive error.

**The 0.0.0.0/0 case.** A peer with `0.0.0.0/0` matches every destination no other peer's entry covers, and accepts any source. On a single-peer laptop that is the usual "send everything through the company" setting. On a hub with several peers, only one of them could hold it.

</details>

### No endpoint, no problem

`hq` doesn't know where the laptop will be: hotel Wi-Fi today, a hotspot tomorrow. So `hq`'s peer entry for the laptop has **no endpoint**. When the laptop's handshake arrives, `hq` records the source address and port it came from as the laptop's endpoint. Until then, `hq` simply can't send to the laptop: the laptop must speak first. The laptop also has no fixed listening port, so `wg` picks a random one.

### Persistent keepalive

WireGuard sends nothing when idle. That's quiet and efficient, but it has a catch. A Network Address Translation (NAT) router or stateful firewall in front of the laptop keeps a User Datagram Protocol (UDP) mapping for it. After an idle timeout, the device forgets that mapping. Then `hq` can't reach the laptop until the laptop sends again.

The timeout depends on the device. Linux connection tracking, for example, keeps a UDP entry 30 s until replies are seen and 120 s after. `persistent-keepalive 25` makes the laptop send an empty, authenticated packet every 25 seconds of idleness to keep that mapping alive. Only the side behind the NAT needs it.

<details class="deeper"><summary>Going deeper: the two kinds of keepalive</summary>

A WireGuard keepalive is a type 4 data message with an empty payload. It is 16 bytes of header and a 16-byte tag: 32 bytes of UDP payload (`MESSAGE_MINIMUM_LENGTH` in the Linux driver). There are two reasons to send one:

- **Passive keepalive** (part of the protocol): a peer received a packet but sent nothing back within `KEEPALIVE_TIMEOUT` (10 s in the Linux driver). It then sends an empty packet, so the sender knows the session still works. It only happens in reply to traffic.
- **Persistent keepalive** (off unless configured): sent every *N* seconds of outbound silence, whether or not there is traffic, purely to keep middlebox state alive.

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

On `laptop`, create `wg0` with `hq` as its only peer, for the whole overlay and both office LANs, with a keepalive; then route the office LANs into the tunnel:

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

## Verify

```console
labctl check wan-wireguard-hub-allowed-ips
```

## Security lens

- On `branch`, `hq` now speaks for the whole overlay. If any spoke is compromised, the hub relays its traffic to the branch. Real hubs filter between peers with nftables on `wg0` (`iifname wg0 oifname wg0`), not with AllowedIPs alone.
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
