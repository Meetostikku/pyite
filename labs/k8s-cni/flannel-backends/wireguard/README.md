# wireguard-native: an encrypted tunnel, and the three compared

## Introduction

**What this lab adds.** flannel's backend decides how pod packets travel between a cluster's nodes (`cni-flannel-backends-vxlan` tells flannel's story). On the `vxlan` and `host-gw` backends of the last two labs, anyone on the networks between the nodes can read the pods' traffic. The `wireguard-native` backend wraps every pod packet in an encrypted WireGuard tunnel between the nodes, using the WireGuard built into the Linux kernel.

**Who made WireGuard.** WireGuard is the work of Jason A. Donenfeld, who described the protocol in the technical whitepaper "WireGuard: Next Generation Kernel Network Tunnel" ([Donenfeld, whitepaper](https://www.wireguard.com/papers/wireguard.pdf)).

**Why it is so small.** WireGuard's stated aim is to be faster, simpler and leaner than IPsec, and small enough to be "comprehensively reviewable by single individuals", where auditing the code of IPsec stacks or OpenVPN is "an overwhelming task even for large teams" ([WireGuard](https://www.wireguard.com/)). It builds on a short list of modern primitives, among them the Noise protocol framework, Curve25519, ChaCha20 and Poly1305, choices the project calls conservative and says cryptographers have reviewed.

**Where you meet it.** k3s's own documentation gives this backend as the way to encrypt flannel's traffic: "To enable encryption, use the wireguard-native backend" ([k3s: Basic network options](https://docs.k3s.io/networking/basic-network-options)).

**Where this lab fits.** This is the third of four labs in the `cni-flannel-backends` series of the Container Network Interface (CNI) module. It takes the cluster from `cni-flannel-backends-host-gw`, switches it to wireguard-native, and then compares all three backends in runs. `cni-flannel-backends-whereabouts` ends the series.

## Before you start

- `cni-flannel-backends-host-gw`: the cluster runs host-gw, and r1 has a static route to each node's pod subnet. You know the order of a backend switch and why the old backend's routes must go.
- Public and private keys: what one side encrypts for a public key, only the holder of the private key can read.

## Scenario

A security review of the branch cluster asks one question: can anyone on the Local Area Networks (LANs) read the pods' traffic? On vxlan and on host-gw the answer is yes. flannel's third backend, `wireguard-native`, wraps every pod's Internet Protocol (IP) packet in an encrypted WireGuard tunnel between the nodes, with the kernel's own WireGuard. In this lab you switch to it, check on the wire that nothing readable is left, measure what it costs in Maximum Transmission Unit (MTU), and then compare all three backends side by side in **Runs**.

| Node | Role | Address | Pods |
|---|---|---|---|
| `r1` | router, running FRRouting (FRR), static routes to the pod /24s | `br0` `192.168.10.1/24` (n1, n2); eth3 `192.168.20.1/24` (n3) | — |
| `n1` | k3s server; `kubectl` | eth1 `192.168.10.10/24` | `10.42.0.0/24` |
| `n2` | k3s agent, n1's LAN | eth1 `192.168.10.11/24` | `10.42.1.0/24` |
| `n3` | k3s agent, across r1 | eth1 `192.168.20.13/24` | `10.42.2.0/24` |

## Concepts for this lab

### WireGuard in one page

WireGuard is a tunnel protocol that is part of the Linux kernel from version 5.6 (the installation page speaks of "kernels < 5.6" needing a separate module). Each end has a key pair. A **peer** is the other end: its public key, the address to send to (its **endpoint**), and its **allowed IPs**, the inner addresses that may come from it and that are sent to it.

Packets routed into a WireGuard device are encrypted for the peer whose allowed IPs contain the destination, and sent as User Datagram Protocol (UDP) to that peer's endpoint. On arrival they are decrypted, and only kept if their inner source is in that peer's allowed IPs.

Before the first data packet, the two ends make a short handshake to agree session keys, and they make a new one every 120 seconds (Rekey-After-Time in the whitepaper's constants table) while packets keep flowing.

A comparison that holds up to a point: an armored van between two branches. Anyone on the road sees a van going from one branch to the other, how big it is and when, but not what is inside; and the receiving branch only unloads vans from branches it knows.

**What it leaves to you: the keys.** WireGuard deliberately does not distribute keys. Its overview says key distribution and pushed configuration are out of scope, "issues much better left for other layers, lest we end up with the bloat of IKE or OpenVPN", IKE being the Internet Key Exchange that IPsec uses ([WireGuard, Conceptual overview](https://www.wireguard.com/#conceptual-overview)). Both ends simply need each other's public keys, as with Secure Shell (SSH). In a cluster, that other layer is flannel, which publishes each node's public key through the Kubernetes application programming interface (API).

### The wireguard-native backend

With `flannel-backend: wireguard-native`, k3s's flannel:

1. makes a key pair on each node and publishes the public key in the node's `backend-data` annotation, next to its `public-ip`;
2. makes one WireGuard device, `flannel-wg`, listening on UDP port 51820 (flannel's documented default), and a route for the whole cluster range, `10.42.0.0/16`, into it;
3. adds every other node as a peer: its public key, its endpoint (its public IP address and port 51820) and its pod `/24` as allowed IPs.

So, like vxlan, every other node is behind one device, near or far; unlike vxlan, what crosses the wire is encrypted, and a packet that claims to come from a pod subnet but arrives from the wrong peer is dropped. The outer packets are node to node, so r1 routes them as it routed vxlan's: the static routes from the last lab are not needed for this backend, though they do no harm.

**What it costs.** WireGuard's own header on each data packet is 16 bytes (a type, a receiver index and a counter), and the encryption adds a 16-byte authentication tag (WireGuard's protocol page describes both). With the outer UDP (8) and IPv4 (20) headers that is 60 bytes per packet; over IPv6 the outer header is 40, so 80. flannel takes the larger figure off the interface's MTU, so the answer holds whichever kind of outer header is used.

**When to pay it.** flannel's documentation draws the line: its vxlan, host-gw, udp and ipip backends assume the network between the nodes is trusted and neither authenticate nor encrypt, so where traffic crosses the public internet or a network shared with other tenants, it points to the wireguard or ipsec backend ([flannel: backends](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md)).

### Leftovers again, and a helper

host-gw left routes behind: `10.42.1.0/24 via 192.168.10.11 dev eth1` on n1 is more specific than the WireGuard device's `10.42.0.0/16`, so if it stayed, traffic to n2's pods would skip the tunnel and cross the LAN in the clear. A backend switch has to remove what the old backend made.

`flannel-backend <name>` on each node does the steps you typed in the last lab, plus this one: on n1 it writes the server's setting; on every node it restarts k3s and then deletes what the other backends made (`flannel.1`, `flannel-wg`, host-gw's routes through eth1). Read it before you use it:

```bash on:n1
cat /usr/local/bin/flannel-backend
```

## Part 1 — Switch to wireguard-native

**Why.** Encryption between nodes is only worth it if nothing goes around it: every pod packet that leaves a node for another must go through the tunnel.

**How.** Switch with the helper, n1 first, then n2 and n3, then make the hop pods again for the new MTU. Then check that every route to another node's pods points into `flannel-wg`.

```show
title: A pod on n1 pings a pod on n2, over WireGuard
text: Step through what n1 does with the packet, now that n2 is a WireGuard peer.
start:
  ports:
    n1:eth1: {text: "flannel-wg · 51820", tone: info}
    n2:eth1: {text: "flannel-wg · 51820", tone: info}
simulate:
  - caption: "n1's hop pod sends to n2's pod. n1's only route for it is 10.42.0.0/16 dev flannel-wg; host-gw's /24 via eth1 was removed in the switch."
  - caption: "The first time, n1 and n2 make a handshake on UDP 51820 to agree session keys, using the public keys each published on its node."
    send:
      - {path: [n1, r1, n2], label: "handshake", color: "#1c7ed6"}
      - {path: [n2, r1, n1], label: "handshake reply", color: "#1c7ed6", at: 1.6}
  - caption: "flannel-wg picks the peer whose allowed IPs hold 10.42.1.x (n2's /24), encrypts the whole pod packet, and sends it as UDP from 192.168.10.10 to n2's endpoint 192.168.10.11:51820."
    send:
      - {path: [n1, r1, n2], label: "UDP 51820 · encrypted", color: "#e8590c"}
  - caption: "n2 decrypts it, checks that its inner source 10.42.0.x is in n1's allowed IPs, and routes it to its pod. A capture on the LAN shows only node addresses and ciphertext."
    send:
      - {path: [n2, r1, n1], label: "reply, encrypted", color: "#c2255c"}
```

**Predict.** Which pod MTU will the new hop pods get on a 1500-byte link?

**Task 1.** Switch the cluster to `wireguard-native` and make the hop pods again. On n1, then on n2 and n3:

```bash on:n1
flannel-backend wireguard-native
until kubectl get nodes >/dev/null 2>&1; do sleep 2; done
```

```bash on:n2
flannel-backend wireguard-native
```

```bash on:n3
flannel-backend wireguard-native
```

Then on n1, once `kubectl get nodes` shows all three `Ready`:

```bash on:n1
kubectl rollout restart ds/hop && kubectl rollout status ds/hop --timeout=120s
```

**Observe.** The backend, the device and the pod MTU, from one run:

```text
NODE   BACKEND     DATA
n1     wireguard   {"PublicKey":"snXgYanwYFE7XOaNfhouoRbYH90uMywE2utq+1IFzTk=","Port":51820}
n2     wireguard   {"PublicKey":"ezFy4dtN50pBKBOB1tt7lXuWiqtoMKRBvO6ZCe4GhWc=","Port":51820}
n3     wireguard   {"PublicKey":"iT0+aurPtrAyvGY+/lk8UFDMdaxYfv0Ca05ENzOX4jA=","Port":51820}
```

```text
10: flannel-wg: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 1420 qdisc noqueue state UNKNOWN mode DEFAULT group default 
    link/none  promiscuity 0 allmulti 0 minmtu 0 maxmtu 2147483552 
    wireguard addrgenmode none numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 65536 tso_max_segs 65535 gro_max_size 65536 …
10.42.0.0/24 dev cni0 proto kernel scope link src 10.42.0.1 
10.42.0.0/16 dev flannel-wg scope link 
FLANNEL_NETWORK=10.42.0.0/16
FLANNEL_SUBNET=10.42.0.1/24
FLANNEL_MTU=1420
FLANNEL_IPMASQ=true
2: eth0@if11: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1420 qdisc noqueue state UP mode DEFAULT group default qlen 1000\    link/ether 9e:24:1a:e4:c0:7a brd …
```

`ip -d link` shows the device's kind, `wireguard`, and its MTU, 1420: the 1500 of eth1 less the 80 bytes from Concepts. Note that the annotation says `wireguard`, the name of flannel's own backend type; `wireguard-native` is k3s's name for it. The node image has no `wg` tool to list the peers, so the annotations are where you read the keys: each node's `backend-data` holds its public key, and every other node's flannel made a peer from it.

```text
10.42.1.6 dev flannel-wg src 10.42.0.0 uid 0 
    cache 
10.42.2.6 dev flannel-wg src 10.42.0.0 uid 0 
    cache 
```

**What happened.** Every other node's pods are now behind `flannel-wg`, n2 included, and the pods' MTU dropped by flannel's 80 bytes. The switch removed host-gw's routes on purpose: one forgotten `/24` route would have been more specific than the tunnel's `/16`, and the kernel always prefers the most specific route, so the traffic it covered would have gone around the encryption with nothing to show it.

```quiz
question: "After the switch, someone adds `10.42.1.0/24 via 192.168.10.11 dev eth1` back on n1 by hand. What happens to traffic from n1's pods to n2's?"
choices:
  - text: "It still goes through flannel-wg, because flannel owns the pod routes"
    why: "The kernel picks the most specific route, whoever added it; a /24 beats the tunnel's /16."
  - text: "It crosses the LAN unencrypted, because the /24 is more specific than flannel-wg's /16"
    correct: true
    why: "Longest prefix wins, so the packets go straight to n2 in the clear, and n2 accepts them on eth1."
  - text: "It is dropped, because n2 only accepts WireGuard"
    why: "n2 still routes plain packets arriving on eth1 to its pods; only flannel-wg checks peers and allowed IPs."
```

## Part 2 — What the wire sees now

**Why.** "Encrypted" is a claim; a capture is the evidence. You want to see that a ping between pods leaves no readable trace on the LAN, and what it looks like instead.

**How.** Capture everything between n1 and n2 except their Transmission Control Protocol (TCP) traffic (the agent's own connection to the application programming interface (API) server), while n1's hop pod pings n2's. If any pod packet escaped the tunnel, the Internet Control Message Protocol (ICMP) would show.

```show
title: What one WireGuard data packet carries
text: Step through the headers around one pod packet as flannel-wg sends it from n1 to n2.
simplifies: Header sizes over IPv4 only; the handshake packets and the padding WireGuard may add to round a packet up are left out.
tables:
  "One packet on n1's eth1":
    columns: [part, bytes, "readable on the wire?"]
    rows:
      - [pod packet (IP header and all), "up to the pod MTU", "no: encrypted"]
simulate:
  - caption: "The whole pod packet, its own IP header with the pod addresses included, becomes the encrypted payload."
  - caption: "In front of it WireGuard puts its data header: a message type, the receiver's index and a counter, 16 bytes. Behind it, a 16-byte tag that proves nobody changed it."
    tables: {"One packet on n1's eth1": {set: [[WireGuard header, 16, "yes, but says only which session"], [authentication tag, 16, "no"]]}}
  - caption: "Then a UDP header to port 51820 and an outer IP header from 192.168.10.10 to 192.168.10.11: node addresses only."
    tables: {"One packet on n1's eth1": {set: [[UDP, 8, "yes"], [outer IP, 20, "yes"]]}}
    send:
      - {path: [n1, r1, n2], label: "UDP 51820", color: "#e8590c"}
```

**Task 2.** Capture a ping from n1's hop pod to n2's into `/root/wg.pcap` on n1.

```bash on:n1
timeout 20 tcpdump -ni eth1 -c 4 -w /root/wg.pcap host 192.168.10.11 and not tcp &
sleep 1
nsenter --net=$(podns hop) ping -c 2 -W 2 $(hop-ip n2)
wait
tcpdump -enr /root/wg.pcap
tcpdump -nr /root/wg.pcap icmp
```

The filter `host 192.168.10.11 and not tcp` keeps every packet to or from n2 that isn't TCP. The last line reads the file again keeping only ICMP.

**Observe.** From one run:

```text
reading from file /root/wg.pcap, link-type EN10MB (Ethernet), snapshot length 262144
01:29:00.753300 aa:c1:ab:22:02:a2 > aa:c1:ab:fd:ae:6a, ethertype IPv4 (0x0800), length 170: 192.168.10.10.51820 > 192.168.10.11.51820: UDP, length 128
01:29:00.754123 aa:c1:ab:fd:ae:6a > aa:c1:ab:22:02:a2, ethertype IPv4 (0x0800), length 170: 192.168.10.11.51820 > 192.168.10.10.51820: UDP, length 128
01:29:01.754772 aa:c1:ab:22:02:a2 > aa:c1:ab:fd:ae:6a, ethertype IPv4 (0x0800), length 170: 192.168.10.10.51820 > 192.168.10.11.51820: UDP, length 128
01:29:01.758512 aa:c1:ab:fd:ae:6a > aa:c1:ab:22:02:a2, ethertype IPv4 (0x0800), length 170: 192.168.10.11.51820 > 192.168.10.10.51820: UDP, length 128
icmp lines: 0
```

Only UDP between the nodes' addresses on port 51820, and no ICMP at all: the pings are inside, encrypted. Each UDP payload is 128 bytes: the 84-byte ping packet (20 of IP, 8 of ICMP, 56 of data), padded with zeros to 96, a multiple of 16 as WireGuard's protocol asks, plus the 16-byte data header and the 16-byte tag.

No handshake shows up here: n1 and n2 made theirs when the tunnel came up, and k3s's flannel keeps it alive (its `net-conf.json` sets `PersistentKeepaliveInterval` to 25 seconds). The capture still shows who talks to whom, when and how much; WireGuard hides the content, not the fact of the conversation.

```quiz
question: "On wireguard-native, what can someone capturing on r1's bridge learn about the hop pods' ping?"
choices:
  - text: "Nothing at all"
    why: "The outer headers are in the clear: node addresses, port 51820, packet sizes and timing are all visible."
  - text: "The pods' addresses, but not the payload"
    why: "The whole pod packet, its IP header included, is encrypted; only the node addresses are outside."
  - text: "That n1 and n2 exchange UDP packets of a certain size and rate, but not the pod addresses or content"
    correct: true
    why: "WireGuard encrypts the inner packet; the outer IP and UDP headers it rides in are readable by design."
```

## Part 3 — The three backends, compared in runs

**Why.** You have seen each backend once, by hand. A fair comparison runs the same workload on each, measures the same numbers and puts them side by side.

**How.** The **Runs** tab for this lab has one lever, **flannel backend**. A run does what you did by hand: it switches the cluster to the chosen backend (the helper on every node, then waits until every node reports it and the hop pods are remade), sends 5 megabytes (MB) from n1's hop pod to n3's with `iperf3`, captures on r1's link to n3 while it runs, and reads the hop pod's MTU. Afterwards it puts the cluster back on wireguard-native. Each run shows:

| Tile | What it is |
|---|---|
| Payload sent | the bytes iperf3 sent, from its own report |
| On r1's link to n3 | the bytes of every frame the capture saw: payload, all headers, and the acknowledgments coming back |
| Wire bytes per payload byte | the second divided by the first |
| Pod MTU | the hop pod's `eth0` MTU on that backend |

```show
title: One run, step by step
text: Step through what a run in the Runs tab does with the lever you chose.
simplifies: The switch is shown once; in a run it is the helper on n1, then on n2 and n3, then the pods remade, each waited for.
start:
  ports:
    r1:eth3: {text: "capture", tone: info}
simulate:
  - caption: "Setup: the run switches every node to the backend you chose and waits until all three report it and the hop pods are remade."
  - caption: "The window opens: a capture starts on r1's eth3, and n1's hop pod sends 5 MB to n3's with iperf3."
    send:
      - {path: [n1, r1, n3], label: "iperf3 · 5 MB", color: "#e8590c"}
      - {path: [n3, r1, n1], label: "acknowledgments", color: "#c2255c", at: 1.6}
  - caption: "The window closes: the run reads iperf3's report (the payload), the capture's bytes (what crossed r1's link) and the hop pod's MTU, and divides wire bytes by payload."
  - caption: "Restore: the run puts the cluster back on wireguard-native, so this lab's checks still hold."
```

Run it once per backend: choose **vxlan**, **Run**, and when it is done **Pin** it; then **host-gw** and **wireguard-native**, comparing each with the pinned run. A switch restarts k3s on all three nodes, so a run takes a few minutes.

**Observe.** Compare the overhead tile across the three, and the MTU tile. host-gw's run works across r1 only because r1 has the pod routes from the last lab.

**What happened.** The numbers put prices on what you saw by hand. host-gw sends the fewest bytes per payload byte and the biggest packets, and needs either one LAN or routers that know every pod subnet. vxlan works over any IP network for 50 bytes a packet.

wireguard-native also works over any IP network, and encrypts, for 80 bytes of MTU and the central processing unit (CPU) time of encryption, which this lab doesn't measure: it shares one machine's processors with every other lab, so a throughput number here would say more about the machine than the backend.

```quiz
question: "A cluster spans two data centers over a provider's routed network you don't control, and pod traffic must not be readable in transit. Which backend fits?"
choices:
  - text: "host-gw, for the lowest overhead"
    why: "host-gw needs the nodes on one LAN or routers that carry pod routes, and sends pod packets in the clear."
  - text: "vxlan, because it works over any routed network"
    why: "It does cross routers, but VXLAN has no encryption: anyone on the path reads the pod traffic."
  - text: "wireguard-native"
    correct: true
    why: "It needs only node-to-node UDP across the routed network, and encrypts every pod packet between nodes."
```

## Summary

- WireGuard knows each other node as a peer: a public key, an address to send to, and the inner addresses that belong to it.
- flannel hands out the keys. Each node publishes its public key on its own Kubernetes object, and the others make a peer from it.
- Every other node's pods are behind one device, near or far, so the router between the LANs needs no pod routes.
- The kernel prefers the most specific route. One route left over from the old backend would take traffic around the encryption, with nothing to show it.
- A capture between the nodes shows node addresses, packet sizes and timing. The pods' addresses and content are encrypted.
- flannel takes 80 bytes off the MTU, which covers an outer IPv4 or IPv6 header, so on a 1500-byte link the pods get 1420.
- Of the three backends, host-gw costs the least per packet but asks the most of the network, vxlan crosses any IP network, and wireguard-native also encrypts.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Peer | The other end of a WireGuard tunnel | WireGuard in one page |
| Endpoint | The address and port to which a peer's encrypted packets are sent | WireGuard in one page |
| Allowed IPs | The inner addresses that may come from a peer and that are sent to it | WireGuard in one page |
| Handshake | The exchange in which two ends agree session keys | WireGuard in one page |
| Key distribution | Getting each public key to the other ends; WireGuard leaves it out, and flannel does it | WireGuard in one page |
| Authentication tag | The 16 bytes on each data packet that prove nobody changed it | The wireguard-native backend |
| Trusted underlay | A network between the nodes that a backend without encryption has to rely on | The wireguard-native backend |
| Overhead | Wire bytes per payload byte, as the runs measure it | Part 3 — The three backends, compared in runs |

## Verify

```console
$ labctl check cni-flannel-backends-wireguard
```

## Security lens

- WireGuard trusts the public keys in the node annotations. Whoever can update node objects can publish a key and become a peer: keep `update` on nodes to the nodes themselves (`kubectl auth can-i update nodes --as=<user>`), and watch for changes to `flannel.alpha.coreos.com/backend-data`.
- Each node's private key is in its flannel state on disk: a node that is lost or decommissioned should be removed from the cluster, so the others drop it as a peer.
- UDP 51820 must reach every node from every other node, and from nothing else: allow it between node addresses only, and check with `iptables -S INPUT` and a capture on the node LAN.
- Encryption in transit between nodes doesn't cover traffic between two pods on one node, nor traffic leaving the cluster: those still need their own protection.

## Further consideration

1. The nodes' traffic is now opaque to the network team's tools. What would you give them instead, so they can still troubleshoot pod-to-pod problems between sites?
2. Cilium and Calico can also encrypt between nodes with WireGuard. When would you choose to encrypt in the pod network, and when at the application, with Transport Layer Security (TLS) between the pods?

## Reference

- [flannel: backends](https://github.com/flannel-io/flannel/blob/master/Documentation/backends.md): the wireguard backend, its port 51820 and its modes; vxlan and host-gw for the comparison (Concepts, Part 3); the backends that assume a trusted underlay, and wireguard or ipsec where it isn't (Concepts).
- [k3s: Basic network options](https://docs.k3s.io/networking/basic-network-options): wireguard-native as the way to enable encryption (Introduction); `--flannel-backend=wireguard-native` and its kernel module requirement (Concepts).
- [WireGuard: protocol and cryptography](https://www.wireguard.com/protocol/): the handshake, the data message format and its 16-byte tag (Concepts).
- [WireGuard: Conceptual overview](https://www.wireguard.com/#conceptual-overview): peers, endpoints and allowed IPs, cryptokey routing (Concepts); key distribution "better left for other layers", the SSH-like model (Concepts).
- Jason A. Donenfeld, ["WireGuard: Next Generation Kernel Network Tunnel"](https://www.wireguard.com/papers/wireguard.pdf), technical whitepaper: the title and author; the handshake, the 16-byte-multiple padding, the 120-second Rekey-After-Time (Introduction, Concepts, Part 2).
- [WireGuard: installation](https://www.wireguard.com/install/): kernels older than 5.6 need a separate module (Concepts).
- [WireGuard home page](https://www.wireguard.com/): the aims against IPsec and OpenVPN, a code base reviewable by one person, the fixed set of primitives (Noise, Curve25519, ChaCha20, Poly1305 and others) (Introduction).
- flannel source, [wireguard backend](https://github.com/flannel-io/flannel/blob/master/pkg/backend/wireguard/wireguard.go) and [Kubernetes subnet manager](https://github.com/flannel-io/flannel/blob/master/pkg/subnet/kube/kube.go): each node's WireGuard public key kept in the lease attributes, which the Kubernetes manager writes as node annotations (Concepts).
- [flannel: wireguard backend source](https://github.com/flannel-io/flannel/tree/master/pkg/backend/wireguard): the device `flannel-wg`, one route for the cluster range, a peer per node (Concepts).
- [iperf3](https://software.es.net/iperf/invoking.html): `-n` (bytes to send) and `-J` (JSON report) (Part 3).
- [Kubernetes: kubectl rollout](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_rollout/): restarting and watching a DaemonSet's rollout (Part 1).
