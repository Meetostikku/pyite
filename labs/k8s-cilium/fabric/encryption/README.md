# WireGuard between the nodes

## Introduction

**What this lab is about.** `cilium-primer` tells Cilium's story: an open-source network plugin for Kubernetes that writes its rules for a pod's identity and does its work in small extended Berkeley Packet Filter (eBPF) programs in the Linux kernel. `cilium-fabric-hubble` showed what its datapath does with each packet. This lab is about what a listener between the racks can read of those packets.

**The problem.** With native routing, pod traffic crosses the fabric with pod addresses and in clear text, so any device on the path can read it. *Transparent encryption* encrypts it on the node instead, on the way out, and decrypts it on the way in, so no application has to change. Cilium can do it with WireGuard, a tunnel in the Linux kernel.

**Where it came from.** Jason Donenfeld presented WireGuard in 2017 ([Donenfeld, 2017](https://www.wireguard.com/papers/wireguard.pdf)). It has been part of the Linux kernel since version 5.6, released in March 2020 ([Kernel Newbies: Linux 5.6](https://kernelnewbies.org/Linux_5.6)).

**Encryption in Cilium.** Cilium encrypted with IPsec first and added WireGuard in 1.10 (May 2021); `cilium-primer`, "Going deeper: WireGuard on top", says who wrote it and why.

**Where this lab fits.** This is the fifth of the seven labs of the `cilium-fabric` series, in the Cilium module, and it starts from `cilium-fabric-hubble` solved. Next, `cilium-fabric-egress` follows pod traffic that leaves the cluster.

## Before you start

- `cilium-fabric-hubble`: this step starts from it solved. Pods are natively routed: their packets cross the fabric without a tunnel, and the leaves learn the pod ranges over the Border Gateway Protocol (BGP). Pods a (w1) and b (w2) exist.
- `cilium-primer`, Going deeper "WireGuard", explains transparent encryption in plain words.

This lab explains again everything it uses.

## Scenario

Since the routing step, pod traffic crosses the fabric with pod addresses and in the clear. The
audit says: traffic between workloads that leaves a server must be encrypted, without changing the
applications. Cilium can do it on its own, with WireGuard between the nodes. In this lab you
capture what a device between the racks can read today, turn WireGuard on with Helm, read each
node's keys and peers, capture the same traffic again, and measure what it costs in packet size.

| Piece | Value |
|---|---|
| WireGuard device on each node | `cilium_wg0` |
| WireGuard port | User Datagram Protocol (UDP) 51871, on each node's address |
| Where each node's public key is published | the annotation `network.cilium.io/wg-pub-key` on its `CiliumNode` |
| Traffic encrypted by default | pod to a pod on another node |

## Concepts for this lab

**Transparent encryption.** The applications keep sending plain packets; the node encrypts them on
the way out and decrypts them on the way in. Nothing in the pods changes, and no certificate is
handed to them.

**What doing it in the network changes.** Each application could encrypt for itself, but then every team has to do it, and an auditor has to check every team. Encrypting on the node covers all of them at once, including programs nobody can change; that is the effect, not a motive the authors state. Cilium's 1.10 release post describes the aim as running Kubernetes in untrusted networks ([Cilium 1.10 release post](https://cilium.io/blog/2021/05/20/cilium-110/)).

Be clear about what it does not cover: the node itself still sees everything in plain form, so this protects against a listener on the wire, not against someone who controls a node.

**WireGuard.** WireGuard is a tunnel in the Linux kernel: each peer has a key pair, and the
interface knows, for each peer's public key, its endpoint (address and port) and its *allowed IPs* (Internet Protocol (IP) addresses),
the addresses it may send from and that are sent to it. A packet to an allowed IP is encrypted and
sent inside UDP to that peer's endpoint.

**Why WireGuard is so small.** WireGuard's author, Jason Donenfeld, presented it as a replacement for IPsec in most uses. He called IPsec's layering correct and sound, but said that it lacks usability and that a verifiably safe implementation is very difficult to achieve. WireGuard drops the layers and simply gives you a network interface.

It also offers no choice of ciphers, on purpose: he says that cipher agility increases complexity, and points to the continuing run of vulnerabilities in the Secure Sockets Layer and Transport Layer Security protocols. The price is stated just as openly: if a flaw is found in one of its ciphers, every endpoint has to be updated ([Donenfeld, 2017, §1](https://www.wireguard.com/papers/wireguard.pdf)).

**Allowed IPs do two jobs.** On the way out, the list picks the peer: the packet's destination decides whose key is used. On the way in, it is a check: a decrypted packet is accepted only if its source address belongs to the peer whose key it came with. The paper calls this cryptokey routing ([Donenfeld, 2017, §2](https://www.wireguard.com/papers/wireguard.pdf)). So an address missing from a peer's list isn't sent in clear by WireGuard; it has no peer to go to.

**What Cilium adds.** Each agent makes its own key pair, publishes the public key on its
`CiliumNode`, reads every other node's, and configures `cilium_wg0` with one peer per other node.
Each peer's allowed IPs are that node's own address, its pod range and each of its pods' addresses
(Part 2 shows them). Cilium's datapath then sends pod packets for another node into `cilium_wg0`
instead of straight out of eth1.

**Why Cilium added it.** Cilium could already encrypt with IPsec. Its developers gave these reasons for adding WireGuard: there are no key sizes or ciphers to tune, each node's keys are made by Cilium and rotated by the kernel module, and a tunnel that looks like an ordinary interface fits Cilium's datapath, which only has to send the right packets to it ([Cilium 1.10 release post](https://cilium.io/blog/2021/05/20/cilium-110/)). WireGuard itself deliberately leaves open how peers learn each other's public keys. Here Kubernetes does it, through an annotation each node writes.

**What is and isn't encrypted.**

| Traffic | Encrypted by default? |
|---|---|
| a pod to a pod on another node | yes |
| a pod to a pod on the same node | no: it never leaves the node |
| node to node, pod to node | no (a beta option, `encryption.nodeEncryption`, adds it) |
| a NodePort request a node passes on to another node in Direct Server Return mode (the backend answers the client directly; the datapath options lab tries it), except with Geneve dispatch | no (a limitation the documentation lists) |

**Why these gaps exist.** Traffic inside one node is left alone because encrypting it would gain nothing: anyone who can listen there can see the plain packets anyway.

Node-to-node traffic is harder. If a restarted node has a new key, it must tell the Kubernetes Application Programming Interface (API) server; were that very connection encrypted with the old key, the node would be locked out. So even with the option on, Cilium leaves out nodes of the control plane ([Cilium: WireGuard encryption](https://docs.cilium.io/en/v1.20/security/network/encryption-wireguard/)).

For an audit, state the coverage as the table does, "pod to pod between nodes", and never as "everything".

**Wrapped twice in tunnel mode.** In tunnel mode a pod packet would get the Virtual Extensible LAN (VXLAN) or Geneve header
first, then WireGuard. Here, natively routed, it gets WireGuard only.

**The packet-size cost.** Each encrypted packet carries an outer IP header, a UDP header,
WireGuard's own header and authentication tag, and up to 15 bytes of padding, so the largest inner
packet that fits the node's link is smaller. Cilium reserves a fixed 95 bytes for it
(`WireguardOverhead` in its source). Each device has a Maximum Transmission Unit (MTU), the largest packet it sends
whole. You will compare the MTU of the node's link, of `cilium_wg0` and of the pods' devices.

**How a wrong size shows itself.** The documentation does not describe this symptom, so read it as the general effect of packets that are too big for a link: small packets pass and large ones don't. A ping answers and a connection opens, then the first big response hangs. Its WireGuard guide does warn that when Cilium is chained behind another network plugin, without the right packet size, encrypted pod traffic might get fragmented ([Cilium: WireGuard encryption](https://docs.cilium.io/en/v1.20/security/network/encryption-wireguard/)).

If you see the pattern after turning encryption on, compare sizes along the whole path before you suspect keys.

## Part 1 — What the fabric sees today

**Why.** Before you encrypt, see what there is to protect.

```show
title: Plain pod traffic between the racks
text: Pod a on w1 pings pod b on w2, natively routed.
simulate:
  - caption: "The echo request leaves w1 with a's and b's own addresses. Every hop on the way can read it."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "ICMP a → b, plain", color: "#e03131"}
    ports:
      spine1:eth1: {text: "readable", tone: warn}
  - caption: "b's echo reply comes back the same way, as plain: the spine sees a's and b's addresses and the whole payload in both directions."
    send:
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "ICMP b → a, plain", color: "#e03131"}
```

**Predict.** What will tcpdump on spine1 show as the source and destination?

**Task 1.** Ping from a to b, and capture on spine1.

```bash on:cp
kubectl exec a -- ping -c 20 $(kubectl get pod b -o jsonpath='{.status.podIP}') >/dev/null &
```

```bash on:spine1
tcpdump -ni eth1 -c 4 -w /root/plain.pcap icmp
tcpdump -nr /root/plain.pcap
```

```text
reading from file /root/plain.pcap, link-type EN10MB (Ethernet), snapshot length 262144
07:25:08.650427 IP 10.42.1.154 > 10.42.2.114: ICMP echo request, id 523, seq 0, length 64
07:25:08.650570 IP 10.42.2.114 > 10.42.1.154: ICMP echo reply, id 523, seq 0, length 64
07:25:09.650771 IP 10.42.1.154 > 10.42.2.114: ICMP echo request, id 523, seq 1, length 64
07:25:09.650821 IP 10.42.2.114 > 10.42.1.154: ICMP echo reply, id 523, seq 1, length 64
```

### What happened

Four Internet Control Message Protocol (ICMP) packets between a's and b's own addresses: anyone on
the fabric could read any pod protocol the same way, and could also inject a packet with a forged
pod source.

```quiz
question: "Which traffic would still be plain on the fabric after WireGuard is on, with the default settings?"
choices:
  - text: "Traffic from a node's own address to another node, such as the agents' health checks"
    correct: true
    why: "Only pod to remote pod is encrypted by default; node traffic needs nodeEncryption."
  - text: "Traffic from a to b"
    why: "That is pod to remote pod: encrypted."
  - text: "Nothing at all"
    why: "Node-to-node traffic stays plain unless you turn on node encryption."
```

## Part 2 — Turn WireGuard on

**Why.** One Helm values file; each agent does the rest.

```show
title: Keys, peers and a device per node
text: Each agent makes its keys and learns the others'.
simulate:
  - caption: "helm upgrade adds wireguard.yaml; the agents restart. Each one makes a key pair and creates cilium_wg0 listening on UDP 51871."
    ports:
      w1:eth1: {text: "cilium_wg0 :51871", tone: info}
      w2:eth1: {text: "cilium_wg0 :51871", tone: info}
      cp:eth1: {text: "cilium_wg0 :51871", tone: info}
  - caption: "Each agent publishes its public key on its CiliumNode; the API server spreads them to the others."
    send:
      - {path: [w2, leaf2, spine1, leaf1, cp], label: "wg-pub-key", color: "#1c7ed6"}
  - caption: "Each node now has two peers, one per other node, with the other node's pods as allowed IPs."
    ports:
      w1:eth1: {text: "2 peers", tone: ok}
```

**Predict.** How many peers will w1's `cilium_wg0` have?

**Task 2.** Upgrade, then read the state.

```bash on:cp
cat /opt/pyite/cilium/wireguard.yaml
helm upgrade cilium /opt/pyite/charts/cilium-1.20.6.tgz -n kube-system -f /opt/pyite/cilium-values.yaml \
  -f /opt/pyite/cilium/maglev.yaml -f /opt/pyite/cilium/geneve.yaml -f /opt/pyite/cilium/native.yaml \
  -f /root/k8s/hubble-metrics.yaml -f /opt/pyite/cilium/wireguard.yaml
kubectl -n kube-system rollout status ds/cilium --timeout=600s
kubectl get ciliumnode -o custom-columns='NODE:.metadata.name,KEY:.metadata.annotations.network\.cilium\.io/wg-pub-key'
```

The column expression reads one annotation; the dots inside its name are escaped with `\.`.

```text
NODE   KEY
cp     khqaj2v+BXriUmUkZDwYqlOG+kOhFw1T/MXEl8zMLyU=
w1     U0QQRRrqfU3el26F8qLrYae7A5nJ/j5l/6YJTTNVCjI=
w2     wcy3SkAUf8Kb8b9s0ExrHVNuG9ImExcm4TWjbX8fUTk=
```

```bash on:w1
cilium-dbg status | grep Encryption
cilium-dbg debuginfo --output json | jq .encryption
ip -d link show cilium_wg0
```

`cilium-dbg debuginfo --output json` prints everything the agent knows as JSON (JavaScript Object
Notation); `jq .encryption` keeps the encryption part: peers, their public keys, allowed IPs and
the last handshake. `ip -d link show` shows the device with its details, the MTU among them.

```text
Encryption:              Wireguard       [NodeEncryption: Disabled, cilium_wg0 (Pubkey: U0QQRRrqfU3el26F8qLrYae7A5nJ/j5l/6YJTTNVCjI=, Port: 51871, Peers: 2)]
```

```text
{
  "wireguard": {
    "interfaces": [
      {
        "listen-port": 51871,
        "name": "cilium_wg0",
        "peer-count": 2,
        "peers": [
          {
            "allowed-ips": [
              "10.42.2.223/32",
              "192.168.2.12/32",
              "10.42.2.111/32",
              "10.42.2.233/32",
              "10.42.2.0/24",
              "10.42.2.114/32",
              "10.42.2.166/32"
            ],
            "endpoint": "192.168.2.12:51871",
            "last-handshake-time": "2026-12-25T07:31:22.419Z",
            "public-key": "wcy3SkAUf8Kb8b9s0ExrHVNuG9ImExcm4TWjbX8fUTk=",
            "transfer-rx": 21704,
            "transfer-tx": 20888
          },
          {
            "allowed-ips": [
              "10.42.0.204/32",
              "10.42.0.195/32",
              "192.168.1.10/32",
              "10.42.0.140/32",
              "10.42.0.113/32",
              "10.42.0.0/24",
              "10.42.0.72/32"
            ],
            "endpoint": "192.168.1.10:51871",
            "last-handshake-time": "2026-12-25T07:31:36.444Z",
            "public-key": "khqaj2v+BXriUmUkZDwYqlOG+kOhFw1T/MXEl8zMLyU=",
            "transfer-rx": 44088,
            "transfer-tx": 25416
          }
        ],
        "public-key": "U0QQRRrqfU3el26F8qLrYae7A5nJ/j5l/6YJTTNVCjI="
      }
    ],
    "node-encrypt-opt-out-labels": "node-role.kubernetes.io/control-plane",
    "node-encryption": "Disabled"
  }
}
```

```text
23: cilium_wg0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 9405 qdisc noqueue state UNKNOWN mode DEFAULT group default 
    link/none  promiscuity 0 allmulti 0 minmtu 0 maxmtu 2147483552 
    wireguard addrgenmode none numtxqueues 1 numrxqueues 1 gso_max_size 65536 gso_max_segs 65535 tso_max_size 65536 tso_max_segs 65535 gro_max_size 65536 gso_ipv4_max_size 65536 gro_ipv4_max_size 65536 
```

### What happened

Each node has its own public key on its `CiliumNode`. w1's `Encryption` line names WireGuard,
`cilium_wg0`, port 51871 and two peers. The debug output shows each peer's allowed IPs: the other
node's own address, its pod range and each of its pod addresses.

```quiz
question: "Where does w1 learn w2's WireGuard public key?"
choices:
  - text: "From the wg-pub-key annotation on w2's CiliumNode, through the API server"
    correct: true
    why: "Kubernetes is the key directory; private keys never leave their node."
  - text: "From a WireGuard handshake on port 51871"
    why: "The handshake uses the keys; it doesn't distribute them."
  - text: "From the Helm values file"
    why: "The file only turns encryption on; each agent makes its own keys."
```

## Part 3 — What the fabric sees now

**Why.** Prove it from the wire, not from a status line.

```show
title: The same ping, encrypted
text: Only WireGuard between node addresses.
simulate:
  - caption: "a's echo request goes into cilium_wg0 on w1 and leaves eth1 as UDP from 192.168.1.11 to 192.168.2.12 port 51871."
    send:
      - {path: [w1, leaf1, spine1, leaf2, w2], label: "WireGuard UDP 51871", color: "#2f9e44"}
    ports:
      spine1:eth1: {text: "encrypted", tone: ok}
  - caption: "w2's cilium_wg0 decrypts it, checks the source is one of w1's allowed IPs, and Cilium delivers it to b."
    ports:
      w2:eth1: {text: "decrypt → b", tone: ok}
live: {link: "spine1:eth1", filter: "udp port 51871"}
```

**Predict.** Will the capture show any packet with a pod address?

**Task 3.** Ping again and capture WireGuard or ICMP.

The capture can also catch some plain ICMP with a node address at one end. Each Cilium agent's
health checker pings the other nodes and each node's health endpoint, which has an address in the
pod range. With node encryption off, WireGuard encrypts only traffic between pods, so those pings
stay plain. They're expected. What must not show up is ICMP between two pod addresses.

```bash on:cp
kubectl exec a -- ping -c 20 $(kubectl get pod b -o jsonpath='{.status.podIP}') >/dev/null &
```

```bash on:spine1
tcpdump -ni eth1 -c 4 -w /root/wg.pcap 'udp port 51871 or icmp'
tcpdump -nr /root/wg.pcap
```

```text
reading from file /root/wg.pcap, link-type EN10MB (Ethernet), snapshot length 262144
07:33:05.191959 IP 192.168.1.11.51871 > 192.168.2.12.51871: UDP, length 128
07:33:05.192987 IP 192.168.2.12.51871 > 192.168.1.11.51871: UDP, length 128
07:33:06.037053 IP 192.168.2.12 > 192.168.1.10: ICMP echo request, id 37318, seq 0, length 32
07:33:06.037119 IP 192.168.1.10 > 192.168.2.12: ICMP echo reply, id 37318, seq 0, length 32
```

Then compare the sizes: the node's link and the WireGuard device on w1, pod a's device, and the
device of a pod created now, after the change:

```bash on:w1
ip link show eth1
ip link show cilium_wg0
```

```text
458: eth1@if459: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9500 qdisc noqueue state UP mode DEFAULT group default 
    link/ether aa:c1:ab:5f:7d:40 brd ff:ff:ff:ff:ff:ff link-netnsid 1
    altname clab-o-bed4b79510f537e8
23: cilium_wg0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 9405 qdisc noqueue state UNKNOWN mode DEFAULT group default 
    link/none 
```

```bash on:cp
kubectl exec a -- ip link show eth0
kubectl run mtu-check --image=busybox:1.36.1 --restart=Never --overrides='{"spec":{"nodeName":"w1"}}' -- sleep 3600
kubectl wait --for=condition=Ready pod/mtu-check --timeout=120s
kubectl exec mtu-check -- ip link show eth0
```

`--overrides` puts the new pod on w1, next to a. When you have read it, remove it with `kubectl delete
pod mtu-check`.

Then read the routes: pod a's, and its route to b; and w1's own route to the pod ranges, and any
route on w1 that carries an `mtu`:

```bash on:cp
kubectl exec a -- ip route
kubectl exec a -- ip route get $(kubectl get pod b -o jsonpath='{.status.podIP}')
```

```bash on:w1
ip route show 10.42.0.0/16
ip route | grep mtu
```

`ip route get <address>` prints the one route the kernel would use toward that address, with any
`mtu` it carries.

```text
7: eth0@if8: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 9500 qdisc noqueue 
    link/ether a2:a2:d2:34:c8:f5 brd ff:ff:ff:ff:ff:ff
```

```text
pod/mtu-check created
pod/mtu-check condition met
26: eth0@if27: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 9500 qdisc noqueue 
    link/ether 02:19:70:0e:c1:07 brd ff:ff:ff:ff:ff:ff
```

```text
default via 10.42.2.21 dev eth0
10.42.2.21 dev eth0 scope link

10.42.1.21 via 10.42.2.21 dev eth0  src 10.42.2.199
```

```text
10.42.0.0/16 via 192.168.1.1 dev eth1


26: cilium_wg0: <POINTOPOINT,NOARP,UP,LOWER_UP> mtu 9405 qdisc noqueue state UNKNOWN mode DEFAULT group default
    link/none
18500: eth1@if18501: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 9500 qdisc noqueue state UP mode DEFAULT group default
```

Last, ask Hubble which of a's flows it marks as encrypted, and which not:

```bash on:cp
kubectl exec a -- ping -c 3 $(kubectl get pod b -o jsonpath='{.status.podIP}') >/dev/null
timeout 30 hubble observe --pod default/a --last 6 --encrypted
echo ---
timeout 30 hubble observe --pod default/a --last 6 --unencrypted
```

```text
---
Dec 26 00:10:30.837: default/a (ID:17816) -> default/b (ID:63677) to-network FORWARDED (ICMPv4 EchoRequest)
Dec 26 00:10:30.837: default/a (ID:17816) -> default/b (ID:63677) to-endpoint FORWARDED (ICMPv4 EchoRequest)
Dec 26 00:10:30.837: default/a (ID:17816) <- default/b (ID:63677) to-network FORWARDED (ICMPv4 EchoReply)
Dec 26 00:10:30.837: default/a (ID:17816) <- default/b (ID:63677) to-endpoint FORWARDED (ICMPv4 EchoReply)
…
```

### What happened

The pings between a and b cross spine1 only as UDP to port 51871 between w1's and w2's addresses:
tcpdump can't see a pod address or the ICMP inside. The ICMP in the capture is between two node
addresses, w2's and cp's: node-to-node traffic stays plain (`NodeEncryption: Disabled`).

`cilium_wg0` has an MTU of 9405, 95 bytes below eth1's 9500. The 95 bytes are Cilium's constant
`WireguardOverhead`, and its source lists what they are for: WireGuard's own message header and
authentication tag (32 bytes), an outer IP header (40 bytes, room for IPv6's), a UDP header
(8 bytes) and up to 15 bytes of padding, since WireGuard pads each message to a multiple of 16
bytes.

Pod a's eth0 and the new pod's eth0 both show 9500, the MTU they had before: on this cluster
the pods' devices kept the link's MTU when WireGuard came on. And no route carries a smaller one:
pod a's route to b has no `mtu`, and `ip route | grep mtu` on w1 prints nothing. In this setup
(native routing, no tunnel) the 95 bytes appear only as cilium_wg0's MTU.

Hubble's `--encrypted` filter returned no flow, and `--unencrypted` returned a's pings to b, the
ones that crossed spine1 inside WireGuard. Cilium's documentation says the filter tells encrypted
flows "via WireGuard or IPsec" from the rest; in this run, the flows Hubble recorded for a and b, at
`to-network` and `to-endpoint`, carried no encryption mark. Whatever the reason, the lesson for an
audit holds: a flow list isn't the proof that traffic was encrypted. `cilium-dbg encrypt status`
and a capture on the fabric, as here, are.

```quiz
question: "Why is cilium_wg0's MTU 95 bytes below eth1's?"
choices:
  - text: "Each encrypted packet gets an outer IP header, a UDP header and WireGuard's header and tag; the wrapped packet must still fit eth1"
    correct: true
    why: "The inner packet gets what is left of eth1's MTU after the room for the wrapping."
  - text: "WireGuard can't carry packets over 9405 bytes"
    why: "The limit comes from the link's MTU and the headers, not a WireGuard maximum."
  - text: "To make encryption faster"
    why: "It's about fitting the link, not speed."
```

## Part 4 — Runs: WireGuard off and on, compared

**Why.** Parts 1 to 3 showed one capture each way. A run measures the same traffic both ways, with
numbers you can compare side by side: what it costs on the wire, what an observer can read, and
the device that makes room for the wrapping.

**How.** The **Viewer**'s **Experiments** tab of this lab has one lever, **WireGuard between the nodes**, off or on.
Each run:

1. upgrades the release with every state file of this series so far, with or without
   `wireguard.yaml`, and waits until the agents on w1 and w2 report the lever's state;
2. captures on spine1's eth1 while pod a fetches web's 1 MiB file `/big` five times from a web pod
   on w2;
3. reads the MTU of `cilium_wg0` on w1, if w1 has that device;
4. puts the release back as it was before the run.

| Tile | From |
|---|---|
| **Payload fetched** | the bytes pod a received, counted with `wc -c` |
| **On spine1's link** | the frame bytes captured on spine1's eth1 that were pod Transmission Control Protocol (TCP) traffic in the clear, or WireGuard |
| **Wire bytes per payload byte** | the second divided by the first |
| **Plain pod packets**, **WireGuard packets** | packets with two readable pod addresses, and packets to or from UDP port 51871 |
| **w1's cilium_wg0 MTU** | the `mtu` of `ip link show cilium_wg0` on w1 |

```show
title: One run each way
text: The same five fetches, with WireGuard off and on, as spine1 sees them.
simulate:
  - caption: "Off: the web pod's TCP segments cross spine1 as they are, pod address to pod address."
    send:
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "TCP, readable", color: "#e03131"}
    ports:
      spine1:eth1: {text: "plain", tone: warn}
  - caption: "On: the same segments go into cilium_wg0 on w2 and cross as UDP 51871 between the node addresses, a little bigger each."
    send:
      - {path: [w2, leaf2, spine1, leaf1, w1], label: "WireGuard UDP 51871", color: "#2f9e44"}
    ports:
      spine1:eth1: {text: "encrypted", tone: ok}
```

**Predict.** Which tiles will change between the two runs, and which will stay the same?

**Do.** Open the **Viewer** and its **Experiments** tab. Set **WireGuard between the nodes** to
*Off* and press **▶ Run**; when it is done, pin that run. Set the lever to *On* and run again. The pinned run stays beside the new one, tile by tile. A run takes a
few minutes, most of it the agents restarting; the lab is back in its earlier state afterwards.

### Reading the two runs

Read the pinned run and the new one tile by tile:

- **Payload fetched** should be the same both times, five times 1 MiB. If it isn't, open the fetch
  probe, since a fetch that timed out makes the other tiles meaningless.
- **Plain pod packets** and **WireGuard packets** say what an observer between the racks could read.
  Parts 1 and 3 showed one each way, and the run counts every packet of the window.
- **Wire bytes per payload byte** is the cost. Compare it between the runs, and remember what each
  WireGuard packet adds (Part 3's 95 bytes are the most it may need, not what every packet carries).
- **w1's cilium_wg0 MTU** should show Part 3's 9405 with WireGuard on. With it off, it is empty if w1
  has no `cilium_wg0`.

If you change something else in between, the comparison no longer tells you what WireGuard did:
one lever, two runs.

```quiz
question: "With WireGuard on, the wire bytes per payload byte go up a little. Where do the extra bytes come from?"
choices:
  - text: "Every packet between the nodes gets an outer IP header, a UDP header and WireGuard's header and tag, and some padding"
    correct: true
    why: "That is the wrapping Cilium reserves 95 bytes per packet for; the payload itself is the same."
  - text: "WireGuard compresses the data, so more packets are needed"
    why: "WireGuard doesn't compress; it encrypts and wraps each packet."
  - text: "The pods send each segment twice"
    why: "The pods send the same; only the nodes wrap the packets."
```

## Summary

- Without encryption, anyone on a link between the racks can read pod traffic. Your first capture showed both pod addresses.
- Cilium encrypts on the node, so the applications change nothing. The node itself still sees everything in plain form.
- Each agent makes its own key pair and publishes the public key through Kubernetes. Every other node becomes a WireGuard peer.
- A peer's allowed IPs decide which key a packet is encrypted with, and which source addresses are accepted after decryption.
- By default only traffic from a pod to a pod on another node is encrypted. Traffic within a node and between nodes' own addresses is not.
- Wrapping takes room, so the WireGuard device's packet size is 95 bytes below the link's.
- Prove encryption from a capture and the agent's encryption state. In this lab's run, a list of flows did not show it.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Transparent encryption | Encryption done by the node, without any change to the applications | Concepts for this lab |
| Peer | Another node, known by its public key, its endpoint and its allowed IPs | Concepts for this lab |
| Allowed IPs | The addresses that are sent to a peer and accepted from it | Concepts for this lab |
| Cryptokey routing | WireGuard's use of allowed IPs to pick the key and check the source | Concepts for this lab |
| Node encryption | A beta option that also covers traffic of the nodes themselves | Concepts for this lab |
| Maximum Transmission Unit (MTU) | The largest packet a device sends whole | Concepts for this lab |
| Overhead | The bytes that headers, tag and padding add to each encrypted packet | Concepts for this lab |
| Wire bytes per payload byte | What crossed the link divided by what the pod received | Part 4 — Runs: WireGuard off and on, compared |

## Verify

```console
labctl check cilium-fabric-encryption
```

## Security lens

- Keys are published on `CiliumNode` objects. Notice it: who can write `CiliumNode`s can publish a
  key for a node. Stop it: only Cilium's own service accounts may change `ciliumnodes`.
- Node-to-node traffic is still plain. Notice it: capture on spine1 without the WireGuard filter.
  Stop it: `encryption.nodeEncryption` (beta), and keep the API server's own Transport Layer
  Security (TLS) in any case.

## Further consideration

1. A pod on w1 talks to a pod on w1. Is it encrypted, and should it be?
2. During a node restart, packets may be dropped while the WireGuard device is configured. Which
   applications would notice?

## Reference

- [Cilium 1.20: WireGuard transparent encryption](https://docs.cilium.io/en/v1.20/security/network/encryption-wireguard/): key pairs and the `network.cilium.io/wg-pub-key` annotation, UDP 51871, `cilium_wg0`, `encryption.enabled` and `encryption.type`, `cilium-dbg status | grep Encryption` with peers equal to nodes minus one, `cilium-dbg debuginfo --output json | jq .encryption`, pod-to-remote-pod by default, `nodeEncryption` beta, double encapsulation in tunnel mode, DSR traffic not encrypted outside Geneve dispatch, drops while the device is configured (Scenario, Concepts, Parts 2–3, Further consideration)
- [WireGuard](https://www.wireguard.com/): peers, public keys, endpoints and allowed IPs (Concepts)
- [Cilium v1.20.6 source: `pkg/mtu/mtu.go`](https://github.com/cilium/cilium/blob/v1.20.6/pkg/mtu/mtu.go): `WireguardOverhead` = 95 and what it holds, message header and tag 32, outer IP header 40, UDP 8, padding up to 15 (Concepts, Part 3)
- [Cilium 1.20: inspecting network flows with the CLI](https://docs.cilium.io/en/v1.20/observability/hubble/hubble-cli/): filtering encrypted traffic, `--encrypted`, `--unencrypted` (Part 3)
- [ip-link(8)](https://man7.org/linux/man-pages/man8/ip-link.8.html): `ip link show`, `mtu` (Part 3)
- [Cilium 1.20: troubleshooting, checking cluster connectivity health](https://docs.cilium.io/en/v1.20/operations/troubleshooting/): `cilium-health` sends ICMP and HTTP to each node and its health endpoint (Part 3)
- [Cilium 1.20: system requirements](https://docs.cilium.io/en/v1.20/operations/system_requirements/): port 51871 (Scenario)
- Jason A. Donenfeld, [WireGuard: Next Generation Kernel Network Tunnel](https://www.wireguard.com/papers/wireguard.pdf), Network and Distributed System Security Symposium (NDSS), 2017 (draft revision of June 1, 2020): the case against layering and cipher choice (section 1), cryptokey routing (section 2) (Introduction, Concepts)
- [Kernel Newbies: Linux 5.6](https://kernelnewbies.org/Linux_5.6): WireGuard in the kernel, released March 29, 2020 (Introduction)
- [Cilium blog: Cilium 1.10](https://cilium.io/blog/2021/05/20/cilium-110/), May 20, 2021: IPsec since 1.4, the reasons for adding WireGuard (Concepts)
