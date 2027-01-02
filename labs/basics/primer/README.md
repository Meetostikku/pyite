# Network basics

## Introduction

**What this module is about.** The start-here lessons gave you the parts of a network, the layers, binary and subnets. This
module puts them to work: you'll watch real packets leave a host, cross a switch and a router, and
come back. This lesson comes first. It walks through the jobs a host does to send one packet, and
names each idea the labs then show you live. There's nothing to run.

Here is the whole module in one picture. A laptop has just joined a network and wants to load
`www.pyite.lab`. Each box is a job, and each job is a lab.

```mermaid
flowchart TD
  A["get an address,<br/>mask and gateway"] --> B["turn the name<br/>into an address"]
  B --> C{"near or far?"}
  C -- near --> D["find the host's<br/>MAC address"]
  C -- far --> E["find the gateway's<br/>MAC address"]
  D --> F["send the packet"]
  E --> F
```

**Where it came from.** The Advanced Research Projects Agency Network (ARPANET) was an early research network. Its own
host protocol, the Network Control Protocol (NCP), could not address networks or
machines beyond a destination Interface Message Processor, the ARPANET's packet switch ([Leiner et
al., Brief History of the Internet](https://arxiv.org/html/cs/9901011)).

Robert Kahn was newly arrived at the Defense Advanced Research Projects Agency when he made his
proposal in 1972: join such networks together without changing any of them inside. He began the detailed design with Vint Cerf in the spring of 1973, and they
published it in 1974 ([Leiner et al.](https://arxiv.org/html/cs/9901011); [RFC
2235](https://www.rfc-editor.org/rfc/rfc2235.html), which lists the 1974 Cerf and Kahn paper "A
Protocol for Packet Network Intercommunication").

Their design is the reason every address has a network part, and every packet for another network
goes to a gateway. The section "Near or far?" tells that decision and shows how a host still uses it.
Early Internet Protocol (IP) addresses were 32 bits: the first 8 named the network and the other 24 the host ([RFC
760](https://www.rfc-editor.org/rfc/rfc760.html), January 1980).

**Where it's used today.** The design is still the one in use. In December 2026 the Internet's
global routing table held about 1.1 million IP version 4 (IPv4) prefixes, each one a network that gateways forward
packets to ([CIDR Report](https://www.cidr-report.org/as2.0/)). And the International
Telecommunication Union (ITU) estimates that 6 billion people, 74 percent of the world's
population, were online in 2025 ([ITU, Facts and Figures
2025](https://www.itu.int/itu-d/reports/statistics/2025/10/15/ff25-internet-use/)).

**Where this lesson fits.** This reading opens the module "How networks move data". The Linux
series, starting with `basics-linux-network-commands`, gives you the command-line tools. Then each
box in the picture above gets its own reading and lab, from `basics-reading-headers-encapsulation`
and `basics-packets` to `basics-troubleshooting`, where you find faults with all of them.

## Before you start

This lesson assumes the ideas from the start-here lessons:

- **What a network is:** hosts, switches and routers, and what each one does.
- **Network layers:** data travels in packets, and packets travel inside frames.
- **Bits, binary and hex:** reading an 8-bit binary number as a decimal.
- **Subnetting by hand:** a prefix length splits an address into a network part and a host part.

## Near or far?

Every time a host sends a packet, it first asks one question: is the destination on my own
subnet, or somewhere else? The answer decides everything that follows.

The host compares the network part of its own Internet Protocol (IP) address with the same bits
of the destination. Its prefix length, or mask, says how many bits that is. If they match, the
destination is **near**: on the same local area network (LAN), reachable directly. If not, it's
**far**, and the packet goes to the **default gateway**, the router that leads off the LAN.

```play
zoom: next
say: >-
  Every time a host sends a packet, it first asks one question: is the destination on my own subnet, or
  somewhere else? The answer decides everything that follows. The host compares the network part of its
  own IP address with the same bits of the destination. Its prefix length, or mask, says how many bits that
  is. If they match, the destination is near: on the same local area network, the LAN, reachable directly.
  If not, it's far, and the packet goes to the default gateway, the router that leads off the LAN. Take a
  host at 192.168.10.11/24, so the first 24 bits count. To 192.168.10.12, the first 24 bits, 192.168.10,
  match, so it's near, and the host sends the packet straight there. To 192.168.20.10, 192.168.20 differs,
  so it's far, and the host hands the packet to its gateway, 192.168.10.1. And to 8.8.8.8, the first 24 bits
  differ too: far, and the gateway again.
mark: ["(none)", ~, ~, First 24 bits, "near: send it straight there",
  ["far: hand it to the gateway, 192.168.10.1", "far: the gateway again"], "The host is 192.168.10.11/24",
  ["to 192.168.10.12", "192.168.10 matches", "near: send it straight there"],
  ["to 192.168.20.10", "192.168.20 differs", "far: hand it to the gateway, 192.168.10.1"],
  ["to 8.8.8.8", "8.8.8 differs", "far: the gateway again"]]
```

| The host is `192.168.10.11/24` | First 24 bits | Verdict |
|---|---|---|
| to `192.168.10.12` | `192.168.10` matches | near: send it straight there |
| to `192.168.20.10` | `192.168.20` differs | far: hand it to the gateway, `192.168.10.1` |
| to `8.8.8.8` | `8.8.8` differs | far: the gateway again |

How does a computer "compare the first 24 bits"? It writes both addresses in binary and keeps
only the bits the mask covers. This operation is called a bitwise AND: a mask bit of 1 keeps the
address bit, a 0 clears it. A /24 mask is twenty-four 1s followed by eight 0s, written `255.255.255.0`.

```play
zoom: next
say: >-
  How does a computer compare the first 24 bits? It writes both addresses in binary, and keeps only the bits
  the mask covers. This is called a bitwise AND: a mask bit of 1 keeps the address bit, and a 0 clears it. A
  slash 24 mask is twenty-four ones followed by eight zeros, written 255.255.255.0. Here are pc1's address,
  192.168.10.11, and the mask, with their last two octets in binary. Keeping only the bits the mask covers
  gives pc1's network, 192.168.10.0. The destination, 192.168.20.10, under pc1's mask gives 192.168.20.0.
  Those two networks differ, so the destination is far. The first two octets, 192 and 168, are the same in
  both, and drop out of the comparison. That's why the table shows only the last two.
mark: ["(none)", Last two octets in binary, "mask /24", ~, [pc1, "mask /24"], "pc1's network",
  [destination, "its network under pc1's mask"], ["pc1's network", "its network under pc1's mask"],
  "(none)", Last two octets in binary]
```

| | Dotted | Last two octets in binary |
|---|---|---|
| pc1 | `192.168.10.11` | `00001010.00001011` |
| mask /24 | `255.255.255.0` | `11111111.00000000` |
| pc1's network | `192.168.10.0` | `00001010.00000000` |
| destination | `192.168.20.10` | `00010100.00001010` |
| its network under pc1's mask | `192.168.20.0` | `00010100.00000000` |

`192.168.10.0` and `192.168.20.0` differ, so the destination is far. The first two octets,
`192.168`, are the same in both and drop out of the comparison. That's why the table shows only
the last two.

The mask doesn't have to end on a dot. With a /23 mask (`255.255.254.0`), the last bit of the third
octet is cleared too. Then `192.168.10.11` and `192.168.11.5` both become `192.168.10.0`. So they
are near each other, though their third numbers differ. The near-or-far test always works on bits,
never on the dotted numbers you read.

```play
zoom: next
say: >-
  The mask doesn't have to end on a dot. With a slash 23 mask, 255.255.254.0, the last bit of the third
  octet is cleared too. Then 192.168.10.11 and 192.168.11.5 both become 192.168.10.0. So they're near each
  other, though their third numbers differ. The near-or-far test always works on bits, never on the dotted
  numbers you read.
mark: ["(none)", "Under a /23 mask (255.255.254.0)", ["192.168.10.11", "192.168.11.5", "192.168.10.0"], ~, "(none)"]
```

| Under a /23 mask (`255.255.254.0`) | Network part |
|---|---|
| `192.168.10.11` | `192.168.10.0` |
| `192.168.11.5` | `192.168.10.0` |

Think of an office building. A letter for a colleague on your floor, you walk over yourself. A
letter for anywhere else goes in the post room tray. A wrong mask is like a wrong idea of where
your floor ends. You try to walk to a desk that's in another city, or you post a letter to the
person next to you. Both fail in ways you'll see in `basics-ipv4-addressing`.

```play
show: next
say: >-
  Now watch pc1 decide, with its gateway r1 at 192.168.10.1. First it sends to its neighbor at
  192.168.10.12. Its first 24 bits match pc1's own, so it's near, and pc1 sends it straight across the LAN.
  Then it sends to the server at 192.168.20.10. This time 192.168.20 differs, so it's far. pc1 hands it to
  its default gateway, r1, and the routers carry it on. Think of an office building. A letter for a
  colleague on your floor, you walk over yourself. A letter for anywhere else goes in the post room tray. A
  wrong mask is like a wrong idea of where your floor ends. You try to walk to a desk that's in another
  city, or you post a letter to the person next to you. Both fail, in ways you'll see in the IPv4
  addressing lab.
card: [0, 1, ~, 2, ~, ~, ~, {still: 1}, {still: 2}, ~, ~, ~]
mark: [[pc1, r1], pc2, near, srv, far, "r1 (gateway)", "(none)", pc2, r1, "(none)", ~, ~]
```

```show
title: Near or far, decided before anything is sent
text: pc1 is 192.168.10.11/24 with gateway 192.168.10.1 (r1). It sends to a neighbor and to a server on another subnet.
simplifies: ARP is left out here (it's the next section), and the replies aren't shown.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host, label: 192.168.10.11}
    pc2: {at: [40, 240], kind: host, label: 192.168.10.12}
    sw1: {at: [200, 140], kind: switch}
    r1: {at: [380, 140], label: r1 .10.1}
    r2: {at: [380, 320]}
    srv: {at: [200, 320], kind: host, label: 192.168.20.10}
  links: [pc1-sw1, pc2-sw1, sw1-r1, r1-r2, r2-srv]
tables:
  "pc1: near or far":
    columns: [destination, first 24 bits, verdict, next hop]
    rows: []
simulate:
  - caption: Destination 192.168.10.12. Its first 24 bits, 192.168.10, match pc1's own, so it's near. pc1 sends it straight across the LAN.
    tables: {"pc1: near or far": {set: [[192.168.10.12, "192.168.10 (match)", near, pc2 itself]]}}
    send: [{path: [pc1, sw1, pc2], label: "dst .10.12", color: "#e8590c"}]
  - caption: Destination 192.168.20.10. 192.168.20 differs, so it's far. pc1 hands it to its default gateway r1, and the routers carry it on.
    tables: {"pc1: near or far": {set: [[192.168.20.10, "192.168.20 (differs)", far, r1 (gateway)]]}}
    send: [{path: [pc1, sw1, r1, r2, srv], label: "dst 192.168.20.10", color: "#e8590c"}]
```

Why does an address have a network part at all, and why does every far packet go to a gateway?
The answer goes back to the early 1970s. The Advanced Research Projects Agency Network (ARPANET), an early
research network, worked, and so
did packet radio and packet satellite networks, each designed its own way. A computer on one could
not reach a computer on another.

In 1972 Robert Kahn proposed joining such networks without changing any of them inside (the Introduction
has the full story). His ground rules ([Leiner et al., Brief History of the
Internet](https://arxiv.org/html/cs/9901011)):

- each network stands on its own;
- delivery is **best effort**, meaning the network tries but doesn't promise;
- "black boxes", later called gateways and routers, connect the networks;
- a gateway keeps no record of the flows of packets passing through it.

```play
zoom: next
say: >-
  Why does an address have a network part at all, and why does every far packet go to a gateway? The answer
  goes back to the early 1970s. The ARPANET, an early research network, worked, and so did packet radio and
  packet satellite networks, each designed its own way. A computer on one could not reach a computer on
  another. In 1972 Robert Kahn, newly arrived at the Defense Advanced Research Projects Agency,
  proposed joining such networks without changing any of them inside. He began the detailed design with
  Vint Cerf in the spring of 1973, and they published it in 1974. Black boxes, later called gateways and
  routers, would connect the networks. Delivery would be best effort, meaning the network tries, but
  doesn't promise. And a gateway would keep no record of the flows of packets passing through it.
mark: ["(none)", ~, ["a packet network, built its own way", "another network, built its own way"], ~,
  "no change inside any network", ~, "gateway: joins them", "best effort", "keeps no record of flows"]
```

```mermaid
flowchart LR
  A["a packet network, built its own way"] --- G["gateway: joins them"]
  G --- B["another network, built its own way"]
  G --> N["no change inside any network"]
  G --> E["best effort"]
  G --> R["keeps no record of flows"]
```

That is the decision this whole module rests on: **an address names a network as well as a host,
and anything off your own network goes to a gateway, which forwards each packet on its own.** In early IP addresses that split was fixed (Introduction). Today the mask
says where the network part ends, but the near-or-far test above is the same idea.

```play
show: next
say: >-
  Here are two networks, each built its own way, with nothing joining them. A host on network A tries to
  reach a host on network B, and the packet has nowhere to go. Kahn's plan adds a gateway between them, and
  neither network changes inside. The host sees the destination is on another network, so it hands the
  packet to the gateway, which forwards it on, best effort. The gateway keeps no record of that flow, so
  the next packet is forwarded on its own, just like the first. This became the Internet's basic rule.
  Early IP addresses were 32 bits: the first 8 named the network, and the other 24 the host. Today the mask
  says where the network part ends, but every host still asks near or far, and hands far packets to its
  gateway.
card: [{still: 0}, 1, 2, 3, 4, ~, ~, ~]
mark: [[network A, network B], host on A, gateway, [host on A, gateway], no flow state, "(none)", ~, ~]
```

```show
title: Two networks, joined by a gateway
text: Step through Kahn's idea, from two networks that can't talk to a gateway that forwards each packet on its own.
simplifies: Two small networks stand for the ARPANET and the radio and satellite networks; the reply and the gateway's own routing are left out.
stage:
  nodes:
    ha: {at: [40, 130], kind: host, label: host on A}
    na: {at: [220, 130], kind: switch, label: network A}
    gw: {at: [400, 130], label: gateway}
    nb: {at: [580, 130], kind: switch, label: network B}
    hb: {at: [760, 130], kind: host, label: host on B}
  links: [ha-na, na-gw, gw-nb, nb-hb]
start:
  links: {na:gw: none, gw:nb: none}
simulate:
  - caption: Two networks, each built its own way. A host on network A tries to reach a host on network B, and nothing joins them.
    send: [{path: [ha, na, gw], label: to host on B, color: "#e8590c", drop: no way across}]
  - caption: Kahn's plan (1972) adds a gateway between them. Neither network changes inside.
    links: {na:gw: up, gw:nb: up}
  - caption: The destination is on another network, so the host hands the packet to the gateway, which forwards it on, best effort.
    send: [{path: [ha, na, gw, nb, hb], label: packet 1, color: "#e8590c"}]
  - caption: The gateway keeps no record of the flow, so packet 2 is forwarded on its own too. This became the Internet's rule; early IP addresses were 32 bits, 8 for the network and 24 for the host.
    send: [{path: [ha, na, gw, nb, hb], label: packet 2, color: "#e8590c"}]
    ports: {gw:nb: {text: no flow state, tone: muted}}
```

```quiz
question: "pc1 is 192.168.10.11/24. Which destination does it hand to its gateway?"
choices:
  - text: "192.168.10.200"
    why: "Its first 24 bits are 192.168.10, the same as pc1's, so it's near and goes straight across the LAN."
  - text: "192.168.11.5"
    correct: true
    why: "192.168.11 differs from 192.168.10 in the first 24 bits, so it's far, and far destinations go to the default gateway."
  - text: "192.168.10.1"
    why: "That is the gateway itself, and it's on pc1's own subnet, so pc1 reaches it directly."
```

## Private and public addresses

Some address blocks are set aside for private use by Request for Comments (RFC) 1918, the document
that defines them: `10.0.0.0/8`, `172.16.0.0/12` and `192.168.0.0/16`. Anyone may use them inside
their own network, so your home and the office next door can both have a `192.168.1.10`. Routers on
the Internet don't carry them.

```play
zoom: next
say: >-
  Some blocks of addresses are set aside for private use. The document that defines them is a Request for
  Comments, RFC 1918. There are three blocks: 10.0.0.0/8, 172.16.0.0/12, and 192.168.0.0/16. Anyone may use
  them inside their own network, so your home and the office next door can both have a 192.168.1.10.
  Routers on the Internet don't carry them.
mark: ["(none)", "Private blocks (RFC 1918)", ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"], ~, ~]
```

| Private blocks (RFC 1918) |
|---|
| `10.0.0.0/8` |
| `172.16.0.0/12` |
| `192.168.0.0/16` |

Every other address is **public**: handed out by registries, unique in the world, and reachable
from anywhere. Your home router has one public address on its outside and shares it among every
device inside. How it shares it is Network Address Translation (NAT), in the IP services module.

```play
show: next
say: >-
  Every other address is public: handed out by registries, unique in the world, and reachable from
  anywhere. Here are two homes, and both have a laptop at 192.168.1.10 inside. That's fine, because private
  addresses only have to be unique inside one network. Your home router has one public address on its
  outside, and shares it among every device inside. Home A's router rewrites the private source to its own
  public address, so the Internet router can route the reply back. How it shares the address is Network
  Address Translation, or NAT, in the IP services module. Without that rewrite, an Internet router would
  get a packet with the source 192.168.1.10. It doesn't carry private addresses, and it couldn't tell the
  two homes apart anyway.
card: [0, 1, ~, 2, ~, ~, 3, ~]
mark: [Internet, [home A .1.10, home B .1.10], private, router A, NAT, ~, home B .1.10, Internet]
```

```show
title: A private address can't cross the Internet on its own
text: Two homes both use 192.168.1.10 inside. Only the routers' public addresses reach the Internet.
simplifies: The Internet is one router; the NAT step is one rewrite. services-nat shows how it works.
stage:
  nodes:
    a: {at: [40, 60], kind: host, label: home A .1.10}
    b: {at: [40, 220], kind: host, label: home B .1.10}
    ra: {at: [240, 60], label: router A}
    rb: {at: [240, 220], label: router B}
    net: {at: [460, 140], label: Internet}
  links: [a-ra, b-rb, {a: ra, b: net, a_if: pub}, {a: rb, b: net, a_if: pub}]
simulate:
  - caption: Both homes have a laptop at 192.168.1.10. That's fine; private addresses only have to be unique inside one network.
    ports: {ra:a: {text: private, tone: info}, rb:b: {text: private, tone: info}}
  - caption: Home A's router rewrites the private source to its own public address, so the Internet router can route the reply back.
    send: [{path: [a, ra, net], label: "src → public A", color: "#e8590c"}]
    ports: {ra:pub: {text: NAT, tone: ok}}
  - caption: Without that rewrite, an Internet router would get a packet with source 192.168.1.10. It doesn't carry private addresses, and it couldn't tell the two homes apart anyway.
    send: [{path: [b, rb, net], label: "src 192.168.1.10", color: "#e8590c", drop: private source}]
```

```quiz
question: "Why can your home and the office next door both use 192.168.1.10?"
choices:
  - text: "It's an RFC 1918 private address: it only has to be unique inside each network, and Internet routers never carry it"
    correct: true
    why: "RFC 1918 lets any organization use these blocks without coordinating with a registry. Each site's router shares its one public address among the devices inside."
  - text: "The two networks take turns using it"
    why: "Both use it at the same time. They never meet, because the private address never leaves either site."
  - text: "Internet routers keep a list of which home each 192.168.1.10 belongs to"
    why: "Internet routers don't carry private addresses at all; that's why NAT rewrites them to a public address."
```

## Finding the MAC address: ARP

Knowing "near" or "far" gives the host an IP address to deliver to next: the destination itself,
or the gateway. But an Ethernet frame is addressed to a Media Access Control (MAC) address, not an
IP address. The host needs to find the MAC that goes with that IP.

It asks the whole LAN. The Address Resolution Protocol (ARP) sends a **broadcast**, a frame to the
special address `ff:ff:ff:ff:ff:ff` that every host on the LAN reads: "who has `192.168.10.1`? Tell
`192.168.10.11`." Only the owner answers, with a **unicast** reply sent to the asker alone.

```play
zoom: next
say: >-
  Knowing near or far gives the host an IP address to deliver to next: the destination itself, or the
  gateway. But an Ethernet frame is addressed to a MAC address, a Media Access Control address, not an IP
  address. So the host has to find the MAC that goes with that IP. It asks the whole LAN. The Address
  Resolution Protocol, ARP, sends a broadcast: a frame to a special address that every host on the LAN
  reads. It asks: who has 192.168.10.1? Tell 192.168.10.11. Only the owner answers, with a unicast reply,
  sent to the asker alone. Now pc1 knows r1's MAC address, and sends the packet in a frame addressed to it.
mark: [["pc1 (192.168.10.11)", "r1 (192.168.10.1)"], "(none)", ~, everyone on the LAN,
  "broadcast: who has 192.168.10.1?", ~, ~, "unicast: 192.168.10.1 is at aa:c1:ab:00:01:01",
  "the packet, in a frame to aa:c1:ab:00:01:01"]
```

```mermaid
sequenceDiagram
  participant P as pc1 (192.168.10.11)
  participant L as everyone on the LAN
  participant R as r1 (192.168.10.1)
  P->>L: broadcast: who has 192.168.10.1?
  R->>P: unicast: 192.168.10.1 is at aa:c1:ab:00:01:01
  P->>R: the packet, in a frame to aa:c1:ab:00:01:01
```

```play
show: "ARP finds the gateway's MAC address"
say: >-
  Here is the same exchange on pc1's LAN, with its ARP cache still empty. pc1 broadcasts its question, and
  the switch floods it, so every host on the LAN reads it. pc2 isn't the owner, and stays silent. r1 owns
  192.168.10.1, so it answers with a unicast reply to pc1 alone. pc1 keeps the answer in its ARP cache for a
  limited time, so it doesn't ask before every packet. It's like shouting a question across an open-plan
  office once, then writing the answer on a sticky note. pc1 sends the packet in a frame addressed to r1's
  MAC, and the next packets skip the question. Notice that a host never ARPs for a far destination. It ARPs
  for the gateway, and the gateway does the rest.
card: [0, 1, ~, 2, ~, ~, 3, ~, ~]
mark: [pc1, sw1, pc2, r1, "192.168.10.1", ~, r1, "(none)", r1]
```

The host keeps the answer in its **ARP cache** for a limited time, so it doesn't ask before every
packet. It's like shouting a question across an open-plan office once, then writing the answer on a
sticky note. Notice that a host never ARPs for a far destination: it ARPs for the gateway, and the
gateway does the rest.

That gives every packet a curious property on its way across several networks. The IP addresses in
it, source pc1 and destination the server, stay the same from end to end. The Ethernet addresses
around it are replaced at every router: each link gets a new frame, from the router's own MAC to the
next hop's.

Each router also takes one off the Time to Live (TTL), a counter explained further down, in the
section on the Internet Control Message Protocol (ICMP).

Follow one packet from pc1 to the server:

```play
zoom: next
say: >-
  That gives every packet a curious property on its way across several networks. Follow one packet from
  pc1 to the server, hop by hop. The IP addresses in it, source pc1 and destination the server, stay the
  same from end to end. The Ethernet addresses around it are replaced at every router: each link gets a new
  frame, from the router's own MAC to the next hop's. And each router takes one off the Time to Live, the
  TTL, a counter the ICMP section explains: 64, then 63, then 62. The TCP ports stay the same too, from end
  to end. The rule of thumb: IP addresses say where the packet is going in the end; MAC addresses say where
  it is going next.
mark: ["(none)", ["pc1 → r1", "r1 → r2", "r2 → server"],
  [IPv4, "pc1 → server, TTL 64", "pc1 → server, TTL 63", "pc1 → server, TTL 62"],
  [Ethernet, "pc1 → r1 MAC", "r1 → r2 MAC", "r2 → server MAC"],
  ["pc1 → server, TTL 64", "pc1 → server, TTL 63", "pc1 → server, TTL 62"], [TCP, "51000 → 443"], [IPv4, Ethernet]]
```

```figure
type: stack
title: One packet from pc1 to the server, hop by hop
layers:
  - {name: Ethernet, bytes: 14, about: "source and destination MAC: one link only"}
  - {name: IPv4, bytes: 20, about: "source and destination IP: end to end"}
  - {name: TCP, bytes: 20, about: "source and destination port: end to end"}
hops:
  - {at: "pc1 → r1", values: {Ethernet: "pc1 → r1 MAC", IPv4: "pc1 → server, TTL 64", TCP: "51000 → 443"}}
  - {at: "r1 → r2", values: {Ethernet: "r1 → r2 MAC", IPv4: "pc1 → server, TTL 63", TCP: "51000 → 443"}}
  - {at: "r2 → server", values: {Ethernet: "r2 → server MAC", IPv4: "pc1 → server, TTL 62", TCP: "51000 → 443"}}
```

The rule of thumb: IP addresses say where the packet is going in the end; MAC addresses say where it
is going next.

```show
title: ARP finds the gateway's MAC address
text: pc1 has a packet for the far server, so it needs r1's MAC address. Its ARP cache is empty.
simplifies: MAC addresses are shortened; the cache entry's timer and the switch's learning are left out.
stage:
  nodes:
    pc1: {at: [40, 60], kind: host, label: 192.168.10.11}
    pc2: {at: [40, 220], kind: host, label: 192.168.10.12}
    sw1: {at: [220, 140], kind: switch}
    r1: {at: [420, 140], label: r1 .10.1}
  links: [pc1-sw1, pc2-sw1, sw1-r1]
tables:
  "pc1: ARP cache":
    columns: [IP address, MAC address]
    rows: []
simulate:
  - caption: "pc1 broadcasts: who has 192.168.10.1? The switch floods the broadcast, so every host on the LAN reads it. pc2 isn't the owner and stays silent."
    send:
      - {path: [pc1, sw1, r1], label: "who has .10.1?", color: "#1c7ed6"}
      - {path: [pc1, sw1, pc2], label: "who has .10.1?", color: "#1c7ed6", drop: not mine}
  - caption: r1 owns 192.168.10.1, so it answers with a unicast reply addressed to pc1 alone.
    send: [{path: [r1, sw1, pc1], label: ".10.1 is at aa:…:01", color: "#c2255c"}]
    tables: {"pc1: ARP cache": {set: [[192.168.10.1, "aa:…:01"]]}}
  - caption: pc1 writes the answer in its ARP cache and sends the packet in a frame addressed to r1's MAC. The next packets skip the question.
    send: [{path: [pc1, sw1, r1], label: "dst MAC aa:…:01", color: "#e8590c"}]
```

```quiz
question: "pc1 sends a packet to 192.168.20.10, which is far. Which IP address does it ARP for?"
choices:
  - text: "192.168.20.10, the server"
    why: "ARP only works on the local LAN, and the server isn't on it. A broadcast for it would never be answered."
  - text: "192.168.10.1, its gateway"
    correct: true
    why: "For a far destination the next hop is the gateway, so the frame needs the gateway's MAC. The gateway takes care of the rest."
  - text: "255.255.255.255, so everyone answers"
    why: "The ARP request is broadcast at the Ethernet level, but it still asks about one specific IP address."
```

## Ports, and two ways to send

IP gets a packet to the right computer. The next layer gets it to the right program, using
**ports**: numbers from 0 to 65535 in the transport header. A server listens on a well-known port.
A client picks a free high one for each conversation, called an **ephemeral** (temporary) port.

There are two transport protocols you'll meet everywhere. The Transmission Control Protocol (TCP)
sets up a connection first and makes sure every byte arrives, in order. The User Datagram Protocol
(UDP) just sends each message on its own, with no setup and no resending. UDP suits short questions
and answers, where asking again is cheaper than keeping a connection.

```play
zoom: next
say: >-
  IP gets a packet to the right computer. The next layer gets it to the right program, using ports:
  numbers from 0 to 65535 in the transport header. A server listens on a well-known port. A client picks a
  free high port for each conversation, called an ephemeral, or temporary, port. There are two transport
  protocols you'll meet everywhere. The Transmission Control Protocol, TCP, sets up a connection first, and
  makes sure every byte arrives, in order. The User Datagram Protocol, UDP, just sends each message on its
  own, with no setup and no resending. UDP suits short questions and answers, where asking again is cheaper
  than keeping a connection. Encrypted web pages use TCP port 443. Secure Shell, SSH, for remote login,
  uses TCP port 22. Name lookups use port 53: UDP, and TCP for big answers. Getting an address uses UDP:
  port 67 on the server, and 68 on the client.
mark: ["(none)", Port, ~, ~, Transport, TCP, [UDP, "UDP, TCP for big answers"], ~, ["web pages, encrypted", "443"],
  ["Secure Shell (SSH), remote login", "22"], [name lookups, "UDP, TCP for big answers", "53"],
  [getting an address, UDP, "67 (server), 68 (client)"]]
```

| Service | Transport | Port |
|---|---|---|
| web pages, encrypted | TCP | 443 |
| Secure Shell (SSH), remote login | TCP | 22 |
| name lookups | UDP, TCP for big answers | 53 |
| getting an address | UDP | 67 (server), 68 (client) |

Which high port does a client pick? The Internet Assigned Numbers Authority (IANA) sets aside
49152 to 65535 as the dynamic range, never assigned to any service (RFC 6335 §6). Operating
systems choose their own range: Linux uses 32768 to 60999 by default (`ip_local_port_range`).

```play
zoom: next
say: >-
  Which high port does a client pick? The Internet Assigned Numbers Authority, IANA, sets aside 49152 to
  65535 as the dynamic range, never assigned to any service. Operating systems choose their own range:
  Linux uses 32768 to 60999 by default.
mark: ["(none)", 49152 to 65535, 32768 to 60999]
```

| Who sets it | Range for client ports |
|---|---|
| IANA dynamic range (RFC 6335 §6) | 49152 to 65535 |
| Linux default (`ip_local_port_range`) | 32768 to 60999 |

Five values together name one conversation: the protocol, both addresses and both ports. Two
browser tabs open to the same web server differ only in their client ports, say 51000 and 51001.
That is enough for both machines to keep the two conversations apart.

TCP gets its own module later. For now, a phone call and a postcard: TCP calls first and checks the
other side heard every word; UDP posts a card and hopes.

```play
show: next
say: >-
  For a web page, TCP sets up a connection first. pc1 picks a free high port, 51000, for its side, and the
  server listens on 443. Only then does the request go, and TCP will resend anything that's lost. Five
  values together name one conversation: the protocol, both addresses, and both ports. Two browser tabs
  open to the same web server differ only in their client ports, say 51000 and 51001. That's enough for
  both machines to keep the two conversations apart. For a name lookup, UDP sends the question at once,
  with no setup. If it's lost, pc1 simply asks again. TCP gets its own module later. For now, think of a
  phone call and a postcard: TCP calls first, and checks the other side heard every word; UDP posts a card
  and hopes.
card: [1, ~, 2, ~, ~, ~, 3, ~, ~, ~]
mark: ["(none)", ["51000", "443"], ~, [pc1, srv, TCP, "51000", "443"], "51000", ~, name lookup, ~, "(none)",
  [web page, name lookup]]
```

```show
title: TCP calls first, UDP just sends
text: pc1 opens a web page on the server (TCP 443) and looks up a name (UDP 53).
simplifies: The connection setup is drawn as two messages and the routers are left out; the TCP module covers the real three-way handshake.
stage:
  nodes:
    pc1: {at: [40, 40], kind: host, label: 192.168.10.11}
    srv: {at: [340, 240], kind: host, label: 192.168.20.10}
  links: [pc1-srv]
tables:
  "pc1's conversations":
    columns: [service, transport, pc1 port, server port]
    rows: []
simulate:
  - caption: For the web page, TCP sets up a connection first. pc1 picks a free high port, 51000, for its side; the server listens on 443.
    send:
      - {from: pc1, to: srv, label: "TCP connect 443", color: "#1c7ed6"}
      - {from: srv, to: pc1, label: "TCP OK", color: "#1c7ed6", at: 0.8}
    tables: {"pc1's conversations": {set: [[web page, TCP, 51000, 443]]}}
  - caption: Only then does the request go, and TCP will resend anything that's lost.
    send: [{from: pc1, to: srv, label: GET page, color: "#e8590c"}]
  - caption: For a name lookup, UDP sends the question at once, with no setup. If it's lost, pc1 simply asks again.
    send: [{from: pc1, to: srv, label: "UDP 53: name?", color: "#e8590c"}]
    tables: {"pc1's conversations": {set: [[name lookup, UDP, 50123, 53]]}}
```

```quiz
question: "Why do name lookups normally use UDP rather than TCP?"
choices:
  - text: "A lookup is one short question and answer; asking again is cheaper than setting up a connection"
    correct: true
    why: "UDP has no setup and no resending, which suits tiny exchanges. DNS falls back to TCP for big answers."
  - text: "UDP is more reliable than TCP"
    why: "It's the other way round: TCP checks every byte arrives, UDP doesn't."
  - text: "TCP can't use port 53"
    why: "DNS does use TCP port 53 for big answers. The choice is about cost, not ports."
```

## How big can a packet be? The MTU

Every link has a largest packet it can carry in one frame, its **Maximum Transmission Unit (MTU)**.
On Ethernet it's 1,500 bytes, and that counts the IP header and everything inside it. Headers take
their share first, so the room left for data is smaller.

```play
zoom: next
think: 4
wait: 1
say: >-
  How big can a packet be? Every link has a largest packet it can carry in one frame, its Maximum
  Transmission Unit, or MTU. On Ethernet it's 1,500 bytes, and that counts the IP header and everything
  inside it. Headers take their share first, so the room left for data is smaller. With a 20-byte IP header
  and a 20-byte TCP header, how much room is left for data?
mark: ["(none)", ~, "IP header20 bytes", ["IP header20 bytes", "TCP header20 bytes"], ~]
```

```mermaid
block-beta
  columns 4
  IP["IP header<br/>20 bytes"] TCP["TCP header<br/>20 bytes"] D["data: up to 1,460 bytes"]:2
```

```play
zoom: same
say: >-
  Up to 1,460 bytes: 1,500, minus 20, minus 20.
mark: ["data: up to 1,460 bytes"]
```

A packet too big for the next link has to be cut into pieces or dropped. Like a truck and a low
bridge, it's often the bridge in the middle of the journey that's lowest, not the one at either end.
You'll measure this in `basics-packets`, and the routing module comes back to it.

```play
show: "The lowest bridge sets the limit"
say: >-
  A packet too big for the next link has to be cut into pieces, or dropped. Here pc1's link and the
  server's link both carry 1,500-byte packets, but the link in the middle, between r1 and r2, only carries
  1,400. A 1,400-byte packet fits every link. A full 1,500-byte packet leaves pc1 fine, because pc1's own
  link allows 1,500. At r1 the next link is too small, so it can't go on as it is. It's like a truck and a
  low bridge: it's often the bridge in the middle of the journey that's lowest, not the one at either end.
  You'll measure this in the packets lab, and the routing module comes back to it.
card: [0, ~, 1, 2, ~, ~, ~]
mark: ["(none)", [MTU 1500, MTU 1400], "(none)", pc1, MTU 1400, ~, "(none)"]
```

The MTU counts the IP packet only. On the cable, Ethernet wraps it in a 14-byte header (two MAC
addresses and a type) and a 4-byte frame check sequence (a checksum) at the end. So a full
1,500-byte packet travels as a 1,518-byte frame. When someone quotes an MTU, ask which of the two
numbers they mean: some equipment is configured with the frame size, some with the packet size.

```play
zoom: next
say: >-
  The MTU counts the IP packet only. On the cable, Ethernet wraps it in a 14-byte header, with two MAC
  addresses and a type, and adds a 4-byte frame check sequence, a checksum, at the end. So a full 1,500-byte
  packet travels as a 1,518-byte frame. When someone quotes an MTU, ask which of the two numbers they mean.
  Some equipment is configured with the frame size, some with the packet size.
mark: ["IP packet (the MTU)", ["Ethernet header: two MAC addresses and a type", "frame check sequence (a checksum)"],
  ["a full frame", "1,518"], ["IP packet (the MTU)", "a full frame"], ~]
```

| Part of the frame on the cable | Bytes |
|---|---|
| Ethernet header: two MAC addresses and a type | 14 |
| IP packet (the MTU) | up to 1,500 |
| frame check sequence (a checksum) | 4 |
| a full frame | 1,518 |

```show
title: The lowest bridge sets the limit
text: pc1's link and the server's link both carry 1,500-byte packets, but the r1–r2 link in the middle only carries 1,400.
simplifies: The packet is shown being dropped; a router may instead cut it into fragments, or tell the sender (both come later in the course).
stage:
  nodes:
    pc1: {at: [40, 40], kind: host}
    r1: {at: [340, 40]}
    r2: {at: [340, 240]}
    srv: {at: [40, 240], kind: host, label: server}
  links: [{pc1-r1: MTU 1500}, {r1-r2: MTU 1400}, {r2-srv: MTU 1500}]
simulate:
  - caption: "A 1,400-byte packet fits every link: 20 bytes of IP header, 20 of TCP header, and 1,360 of data."
    send: [{path: [pc1, r1, r2, srv], label: 1400 bytes, color: "#e8590c"}]
  - caption: A full 1,500-byte packet leaves pc1 fine, because pc1's own link allows 1,500. At r1 the next link is too small, so it can't go on as it is.
    send: [{path: [pc1, r1, r2], label: 1500 bytes, color: "#e8590c", drop: too big for 1400}]
    ports: {r1:r2: {text: MTU 1400, tone: warn}}
```

```quiz
question: "On a link with MTU 1,500, how much TCP data fits in one IPv4 packet with no options?"
choices:
  - text: "1,460 bytes"
    correct: true
    why: "The MTU counts the IP header and everything in it: 1,500 − 20 (IP) − 20 (TCP) = 1,460."
  - text: "1,500 bytes"
    why: "That's the whole packet, headers included. The headers take their share first."
  - text: "1,518 bytes"
    why: "1,518 is the whole Ethernet frame, with its own header and trailer, which sit outside the MTU."
```

## The network's messages: ICMP, ping and the TTL

When something goes wrong on the way, a router needs a way to say so. The Internet Control Message
Protocol (ICMP) carries those notes back to the sender: "destination unreachable", "no route",
"packet too big". It also carries the two messages behind `ping`: an **echo request** and its
**echo reply**. If the reply comes back, the path works in both directions.

Every IP packet also carries a **TTL**, a counter set by the sender (Linux starts it at 64).
Each router takes one off. A router that brings it to zero drops the packet and sends back an ICMP
**time exceeded**. That stops a packet caught in a loop from circling forever.

<details class="deeper"><summary>Going deeper: the ICMP messages you'll actually see</summary>

Every ICMP message starts with two small numbers: a **type** (what kind of message) and a **code**
(the detail). An error message also carries the first part of the packet that caused it: at least
its IP header and the first 8 bytes after it. That lets the sender tell which conversation it is
about (RFC 792; RFC 1812 §4.3.2.3 lets routers include more).

| Type | Code | Name | Who sends it, and when |
|---|---|---|---|
| 8 | 0 | echo request | `ping` |
| 0 | 0 | echo reply | the pinged host |
| 11 | 0 | time exceeded in transit | a router that took the TTL to zero (what traceroute listens for) |
| 3 | 0 / 1 | destination unreachable: network / host | a router with no route, or no answer to its ARP for the host |
| 3 | 3 | destination unreachable: port | the destination host, when nothing listens on a UDP port |
| 3 | 4 | fragmentation needed and Don't Fragment (DF) set | a router facing a smaller MTU (Path MTU Discovery) |
| 3 | 13 | communication administratively prohibited | a router or firewall that rejects rather than silently drops |
| 5 | 0 / 1 | redirect | a router telling a host about a better first hop on the same LAN |

Two rules keep ICMP from making things worse:

- Nobody sends an ICMP error about an ICMP error.
- Routers limit how many ICMP messages they generate per second (RFC 1812 §4.3.2.8).

The rate limit is why traceroute sometimes shows a `*` for a router that is perfectly healthy.

</details>

```play
show: next
say: >-
  When something goes wrong on the way, a router needs a way to say so. The Internet Control Message
  Protocol, ICMP, carries those notes back to the sender: destination unreachable, no route, packet too big.
  It also carries the two messages behind ping: an echo request, and its echo reply. Every IP packet also
  carries a TTL, a time to live: a counter set by the sender; Linux starts it at 64. Here pc1 sends an echo
  request to the server. Each router takes one off the TTL, so it arrives with 62 to spare. The server
  answers with an echo reply. If the reply comes back, the path works in both directions. A router that
  brings the TTL to zero drops the packet, and sends back an ICMP time exceeded. Here a packet with a TTL of
  1 reaches r1, which would bring it to 0. r1 drops it, and sends a time exceeded back to pc1. That stops a
  packet caught in a loop from circling forever.
card: [0, ~, ~, ~, 1, ~, 2, ~, ~, 3, ~, ~]
mark: ["(none)", ~, ~, ~, [pc1, server], [r1, r2], server, [pc1, server], "(none)", r1, pc1, "(none)"]
```

```show
title: Ping, and a TTL running out
text: pc1 pings the server, then sends a packet with a TTL too small to get there.
simplifies: The second packet starts at TTL 1 to make the point quickly; a looping packet starting at 64 would bounce 64 times.
stage:
  nodes:
    pc1: {at: [340, 40], kind: host}
    r1: {at: [40, 40]}
    r2: {at: [40, 240]}
    srv: {at: [340, 240], kind: host, label: server}
  links: [pc1-r1, r1-r2, r2-srv]
simulate:
  - caption: pc1 sends an ICMP echo request. Each router takes 1 off the TTL; it arrives with 62 to spare.
    send: [{path: [pc1, r1, r2, srv], label: echo request TTL 64, color: "#e8590c"}]
  - caption: The server answers with an echo reply. Because the reply came back, the path works in both directions.
    send: [{path: [srv, r2, r1, pc1], label: echo reply, color: "#c2255c"}]
  - caption: A packet with TTL 1 reaches r1, which would bring it to 0. r1 drops it and sends an ICMP time exceeded back to pc1.
    send:
      - {from: pc1, to: r1, label: TTL 1, color: "#e8590c", drop: TTL 0}
      - {from: r1, to: pc1, label: time exceeded, color: "#c92a2a", at: 0.8}
```

Traceroute turns that into a map. It sends packets with a TTL of 1, then 2, then 3, and each router
along the way gives itself away with a time exceeded:

```play
zoom: next
say: >-
  Traceroute turns that into a map. It sends packets with a TTL of 1, then 2, then 3. TTL 1 dies at r1,
  which sends back a time exceeded. TTL 2 gets one hop further and dies at r2, which gives itself away the
  same way. TTL 3 reaches the server itself, which answers.
mark: ["(none)", [TTL 1, TTL 2, TTL 3], [TTL 1, "time exceeded (from r1)"], [TTL 2, "time exceeded (from r2)"],
  [TTL 3, "reply (from the server)"]]
```

```mermaid
sequenceDiagram
  participant P as pc1
  participant R1 as r1
  participant R2 as r2
  participant S as server
  P->>R1: TTL 1
  R1->>P: time exceeded (from r1)
  P->>R2: TTL 2
  R2->>P: time exceeded (from r2)
  P->>S: TTL 3
  S->>P: reply (from the server)
```

```play
show: next
say: >-
  Now step through the same probes, and watch pc1's traceroute output fill in. TTL 1 dies at r1, and the
  time exceeded comes back with r1's own address as its source, so line 1 is r1. TTL 2 gets one hop further
  and dies at r2, so line 2 is r2. TTL 3 reaches the server itself, which answers. Line 3 is the server,
  and the path is mapped.
card: [0, 1, 2, 3, {still: 3}]
mark: ["(none)", r1, r2, server, server]
```

```show
title: Traceroute maps the path, one TTL at a time
text: pc1 sends probes with TTL 1, 2 and 3. Each router that drops one gives its address away.
simplifies: One probe per TTL; real traceroute sends three per TTL and times each one.
stage:
  nodes:
    pc1: {at: [340, 40], kind: host}
    r1: {at: [40, 40]}
    r2: {at: [40, 240]}
    srv: {at: [340, 240], kind: host, label: server}
  links: [pc1-r1, r1-r2, r2-srv]
tables:
  "pc1: traceroute output":
    columns: [line, answered by]
    rows: []
simulate:
  - caption: TTL 1 dies at r1, which sends back a time exceeded. Its source address is r1's, so that's line 1.
    send:
      - {from: pc1, to: r1, label: TTL 1, color: "#e8590c", drop: TTL 0}
      - {from: r1, to: pc1, label: time exceeded, color: "#c92a2a", at: 0.8}
    tables: {"pc1: traceroute output": {set: [[1, r1]]}}
  - caption: TTL 2 gets one hop further and dies at r2. Line 2 is r2.
    send:
      - {path: [pc1, r1, r2], label: TTL 2, color: "#e8590c", drop: TTL 0}
      - {path: [r2, r1, pc1], label: time exceeded, color: "#c92a2a", at: 1.4}
    tables: {"pc1: traceroute output": {set: [[2, r2]]}}
  - caption: TTL 3 reaches the server itself, which answers. The path is mapped.
    send:
      - {path: [pc1, r1, r2, srv], label: TTL 3, color: "#e8590c"}
      - {path: [srv, r2, r1, pc1], label: reply, color: "#c2255c", at: 2}
    tables: {"pc1: traceroute output": {set: [[3, server]]}}
```

```quiz
question: "A ping gets an echo reply. What does that prove?"
choices:
  - text: "The path works in both directions, at least for ICMP"
    correct: true
    why: "The request crossed every hop and the reply came all the way back. A firewall could still block other traffic, so it's a test of the path, not every service."
  - text: "The web server on that host is working"
    why: "Ping only tests IP reachability. The web program could be stopped and ping would still work."
  - text: "Only that the request arrived"
    why: "If only the request arrived you'd see no reply at all. A reply means the way back works too."
```

```quiz
question: "Why does each router on the path show up as one traceroute line?"
choices:
  - text: "Each probe's TTL runs out at the next router along, which drops it and sends back an ICMP time exceeded from its own address"
    correct: true
    why: "Raising the TTL by 1 each time moves the point where it hits 0 one hop further, so each router gives itself away in turn."
  - text: "Routers send their names to everyone who pings them"
    why: "Routers only answer because the TTL hit zero there. With a big TTL they forward silently."
  - text: "The server sends back a list of the routers"
    why: "The server only answers the last probe. Each other line comes from a router dropping an earlier probe."
```

## Getting an address

A host needs four settings before it can do any of the above: an address, a mask, a gateway and a
name server. Typing them into every laptop and phone would be slow and error-prone. The Dynamic
Host Configuration Protocol (DHCP) hands them out automatically.

A new host has no address yet, so it can only shout. It broadcasts a **Discover**; a DHCP server
answers with an **Offer**; the host **Requests** that offer; the server **Acknowledges**. Engineers
remember it as DORA (Discover, Offer, Request, Acknowledge).

```play
zoom: next
say: >-
  A host needs four settings before it can do any of this: an address, a mask, a gateway, and a name
  server. Typing them into every laptop and phone would be slow and error-prone. The Dynamic Host
  Configuration Protocol, DHCP, hands them out automatically. A new host has no address yet, so it can only
  shout. It broadcasts a Discover. A DHCP server answers with an Offer, here 192.168.10.50. The host
  Requests that offer. And the server Acknowledges, with a lease of one day, the gateway and the DNS server.
  Engineers remember it as Dora: Discover, Offer, Request, Acknowledge.
mark: ["(none)", ~, DHCP server, new laptop, "Discover (broadcast)", "Offer 192.168.10.50",
  "Request 192.168.10.50", "Acknowledge, lease 1 day, gateway, DNS",
  ["Discover (broadcast)", "Offer 192.168.10.50", "Request 192.168.10.50", "Acknowledge, lease 1 day, gateway, DNS"]]
```

```mermaid
sequenceDiagram
  participant H as new laptop
  participant D as DHCP server
  H->>D: Discover (broadcast)
  D->>H: Offer 192.168.10.50
  H->>D: Request 192.168.10.50
  D->>H: Acknowledge, lease 1 day, gateway, DNS
```

The address is a **lease**: lent for a while, and renewed halfway through if the host is still
there. Broadcasts don't cross routers. So a network with one central DHCP server needs a **relay**
on each router. The relay hears the broadcast on the LAN and forwards it to the server, like a
receptionist who takes your request and phones head office.

```play
show: next
say: >-
  The address is a lease: lent for a while, and renewed halfway through if the host is still there.
  Broadcasts don't cross routers. So a network with one central DHCP server needs a relay on each router.
  The relay hears the broadcast on the LAN and forwards it to the server, like a receptionist who takes your
  request and phones head office. Here a new laptop joins pc1's LAN, and the DHCP server is on another
  subnet, so r1 relays. The laptop has no address, so it broadcasts a Discover. r1 hears it, and forwards
  it to the DHCP server as an ordinary unicast. The server offers 192.168.10.50, back through the relay.
  The laptop Requests that offer. The server Acknowledges. Now the laptop has an address, mask, gateway and
  DNS server, on a lease it will renew halfway through.
card: [0, ~, ~, ~, ~, 1, ~, 2, 3, 4, ~]
mark: ["(none)", r1 (relay), ~, [r1 (relay), DHCP server], new laptop, new laptop, r1 (relay), DHCP server,
  new laptop, DHCP server, ["192.168.10.50/24", "192.168.10.1", set, 1 day]]
```

```show
title: DORA, and a relay across the router
text: A new laptop joins pc1's LAN. The DHCP server is on another subnet, so r1 relays.
simplifies: The four messages are slowed down and the relay's own fields are left out; basics-dhcp shows them live.
stage:
  nodes:
    laptop: {at: [340, 40], kind: host, label: new laptop}
    sw1: {at: [40, 40], kind: switch}
    r1: {at: [40, 240], label: r1 (relay)}
    dhcp: {at: [340, 240], kind: host, label: DHCP server}
  links: [laptop-sw1, sw1-r1, r1-dhcp]
tables:
  "laptop: settings":
    columns: [setting, value]
    rows: [[address, none yet]]
simulate:
  - caption: The laptop has no address, so it broadcasts a Discover. Broadcasts stop at the router, but r1 is a relay, so it forwards the Discover to the DHCP server as an ordinary unicast.
    send:
      - {path: [laptop, sw1, r1], label: Discover (broadcast), color: "#1c7ed6"}
      - {from: r1, to: dhcp, label: Discover (relayed), color: "#1c7ed6", at: 1.4}
  - caption: The server offers 192.168.10.50, back through the relay.
    send: [{path: [dhcp, r1, sw1, laptop], label: Offer .10.50, color: "#2b8a3e"}]
  - caption: The laptop Requests that offer.
    send: [{path: [laptop, sw1, r1, dhcp], label: Request .10.50, color: "#1c7ed6"}]
  - caption: The server Acknowledges. The laptop now has an address, mask, gateway and DNS server, on a lease it will renew halfway through.
    send: [{path: [dhcp, r1, sw1, laptop], label: Ack, color: "#2b8a3e"}]
    tables: {"laptop: settings": {set: [[address, 192.168.10.50/24], [gateway, 192.168.10.1], [DNS, set], [lease, 1 day]]}}
```

```quiz
question: "The DHCP server is on another subnet. Why does a new laptop's Discover still reach it?"
choices:
  - text: "r1 is a DHCP relay: it hears the broadcast on the LAN and forwards it to the server"
    correct: true
    why: "Broadcasts don't cross routers on their own. A relay on the router turns the broadcast into a message for the central server."
  - text: "DHCP broadcasts are allowed to cross routers"
    why: "No broadcast crosses a router. Without a relay the Discover dies at r1."
  - text: "The laptop already knows the server's address"
    why: "A brand-new host knows nothing yet, not even its own address. That's why it has to broadcast."
```

## Names to addresses

People remember names; packets need addresses. The Domain Name System (DNS) is the Internet's
phone book: give it `www.pyite.lab`, and it gives you `192.168.20.10`.

Three kinds of program share the work:

- The **stub resolver** in your laptop asks one question and waits.
- A **recursive resolver**, run by your network or provider, does the legwork: it asks
  around until it finds the answer.
- An **authoritative server** is the one that actually holds the records for a domain, and has the
  final say.

```play
zoom: next
say: >-
  People remember names; packets need addresses. The Domain Name System, DNS, is the Internet's phone book:
  give it www dot pyite dot lab, and it gives you 192.168.20.10. Three kinds of program share the work. The
  stub resolver in your laptop asks one question, and waits. A recursive resolver, usually run by your
  network or provider, does the legwork: it asks around until it finds the answer. Here it asks the servers
  for dot lab, then the server for pyite dot lab. An authoritative server is the one that actually holds the
  records for a domain, and has the final say. Its answer, 192.168.20.10, goes back through the recursive
  resolver to the laptop.
mark: ["(none)", ~, ["laptop's stub resolver", recursive resolver, authoritative serverfor pyite.lab],
  "laptop's stub resolver", recursive resolver, [servers for .lab, authoritative serverfor pyite.lab],
  authoritative serverfor pyite.lab, "192.168.20.10"]
```

```mermaid
flowchart LR
  L["laptop's stub resolver"] -->|"www.pyite.lab?"| R["recursive resolver"]
  R -->|"who holds .lab?"| T["servers for .lab"]
  R -->|"www.pyite.lab?"| A["authoritative server<br/>for pyite.lab"]
  A -->|"192.168.20.10"| R
  R -->|"192.168.20.10"| L
```

A domain's answers are kept as **records**, one line each:

```play
zoom: next
say: >-
  A domain's answers are kept as records, one line each. An A record gives a name's IPv4 address: www dot
  pyite dot lab is 192.168.20.10. An AAAA record gives a name's IPv6 address. A CNAME, a canonical name,
  says this name is another name: intranet is www. An MX record, for mail exchanger, says where a domain's
  mail goes. And a PTR, a pointer record, turns an address back into a name.
mark: [Record, [A, "www.pyite.lab → 192.168.20.10"], ["AAAA (IPv6 address)", "a name's IPv6 address"],
  ["CNAME (Canonical Name)", "intranet → www"], ["MX (Mail Exchanger)", "where a domain's mail goes"],
  ["PTR (Pointer)", "an address back into a name"]]
```

| Record | Answers | Example |
|---|---|---|
| A | a name's IPv4 address | `www.pyite.lab` → `192.168.20.10` |
| AAAA (IPv6 address) | a name's IPv6 address | `www.pyite.lab` → `2001:db8::10` |
| CNAME (Canonical Name) | "this name is another name" | `intranet` → `www` |
| MX (Mail Exchanger) | where a domain's mail goes | `pyite.lab` → `mail.pyite.lab` |
| PTR (Pointer) | an address back into a name | `192.168.20.10` → `www.pyite.lab` |

Every answer comes with its own TTL, here in seconds: how long a resolver may keep it in its cache
before asking again. Caching is why the second lookup of a name is so much faster than the first. It
is also why a changed record can take a while to be seen everywhere.

```play
show: next
say: >-
  Every answer comes with its own TTL, here in seconds: how long a resolver may keep it in its cache before
  asking again. Watch pc1 look up www dot pyite dot lab twice. Its stub resolver asks one question, and
  waits. The recursive resolver asks the servers for dot lab who holds pyite dot lab. Then it asks the
  authoritative server, which has the final say. It answers pc1, and caches the record for its TTL. A
  second lookup a minute later is answered straight from the cache, with no other server involved. Caching
  is why the second lookup of a name is so much faster than the first. It's also why a changed record can
  take a while to be seen everywhere.
card: [0, ~, 1, 2, 3, ~, 4, ~, ~]
mark: ["(none)", stub resolver, stub resolver, [recursive, servers for .lab], pyite.lab auth, 300 s, 240 s, ~,
  "(none)"]
```

```show
title: A recursive resolver does the legwork, then caches
text: pc1 looks up www.pyite.lab twice. Its stub resolver asks a recursive resolver.
simplifies: The root servers are left out, and the servers for .lab and pyite.lab are drawn next to each other. Real lookups take milliseconds.
stage:
  nodes:
    pc1: {at: [200, 300], kind: host, label: stub resolver}
    rec: {at: [200, 160], kind: host, label: recursive}
    tld: {at: [40, 40], kind: host, label: servers for .lab}
    auth: {at: [360, 40], kind: host, label: pyite.lab auth}
  links: [pc1-rec, rec-tld, rec-auth]
tables:
  "recursive resolver: cache":
    columns: [name, answer, TTL left]
    rows: []
simulate:
  - caption: pc1's stub resolver asks one question and waits.
    send: [{from: pc1, to: rec, label: "www.pyite.lab?", color: "#e8590c"}]
  - caption: The recursive resolver asks the servers for .lab who holds pyite.lab.
    send:
      - {from: rec, to: tld, label: "who holds pyite.lab?", color: "#e8590c"}
      - {from: tld, to: rec, label: "ask pyite.lab auth", color: "#c2255c", at: 0.8}
  - caption: It asks the authoritative server, which has the final say, then answers pc1 and caches the record for its TTL.
    send:
      - {from: rec, to: auth, label: "www.pyite.lab?", color: "#e8590c"}
      - {from: auth, to: rec, label: "A 192.168.20.10", color: "#c2255c", at: 0.8}
      - {from: rec, to: pc1, label: "192.168.20.10", color: "#c2255c", at: 1.6}
    tables: {"recursive resolver: cache": {set: [[www.pyite.lab, "A 192.168.20.10", 300 s]]}}
  - caption: A second lookup a minute later is answered straight from the cache, with no other server involved.
    send:
      - {from: pc1, to: rec, label: "www.pyite.lab?", color: "#e8590c"}
      - {from: rec, to: pc1, label: "192.168.20.10 (cached)", color: "#c2255c", at: 0.8}
    tables: {"recursive resolver: cache": {set: [[www.pyite.lab, "A 192.168.20.10", 240 s]]}}
```

```quiz
question: "Which server has the final say on www.pyite.lab's address?"
choices:
  - text: "The authoritative server for pyite.lab"
    correct: true
    why: "It holds the domain's records. Everyone else, the recursive resolver included, only passes on or caches its answer."
  - text: "The recursive resolver"
    why: "It does the legwork and caches answers, but it gets them from the authoritative server."
  - text: "The servers for .lab"
    why: "They only know which server holds pyite.lab, not the records inside it."
```

## When it breaks

Put the jobs in order and you have a checklist for "it doesn't work". No address? Look at DHCP.
Address but nothing beyond the LAN? The mask or the gateway. Addresses work but names don't? DNS.
The module ends with `basics-troubleshooting`, where you'll solve tickets by walking down this
list.

```play
zoom: next
think: 4
wait: 1
say: >-
  Put the jobs in order, and you have a checklist for when it doesn't work. No address? Look at DHCP. An
  address, but nothing beyond the LAN? The mask or the gateway. Addresses work, but names don't? DNS. Try
  it: a laptop can ping 192.168.20.10, but www dot pyite dot lab won't load by name. Which job is broken?
mark: ["(none)", "No address?", look at DHCP, "Address, but nothingbeyond the LAN?", the mask or the gateway,
  "Addresses work,but names don't?", DNS, "(none)", ~]
```

```mermaid
flowchart LR
  A["No address?"] --> D["look at DHCP"]
  B["Address, but nothing<br/>beyond the LAN?"] --> M["the mask or the gateway"]
  C["Addresses work,<br/>but names don't?"] --> N["DNS"]
```

```play
zoom: same
say: >-
  Turning the name into an address: DNS. Everything works by address, and only names fail, so the fault is
  in the name lookup. The module ends with the troubleshooting lab, where you'll solve tickets by walking
  down this list.
mark: [["Addresses work,but names don't?", DNS], ~, ["No address?", "Address, but nothingbeyond the LAN?",
  "Addresses work,but names don't?"]]
```

<details class="deeper"><summary>Going deeper: everything that happens before the first web packet</summary>

Put the jobs in the order a freshly connected laptop does them, and count the messages. Every arrow
is a round trip, so on a far-away network each one costs real time.

| Step | Messages | What it needs from before |
|---|---|---|
| 1. DHCP | Discover, Offer, Request, Acknowledge | nothing: it's broadcast |
| 2. Duplicate check | the host may ARP for its own new address and hope nobody answers | the offered address |
| 3. ARP for the gateway | one broadcast request, one unicast reply | the gateway from DHCP |
| 4. DNS lookup | one UDP question to the resolver, one answer (the resolver may do several lookups of its own) | the resolver address from DHCP, the gateway's MAC if the resolver is far |
| 5. TCP handshake | `SYN`, `SYN-ACK`, `ACK` | the server address from DNS |
| 6. Encryption setup | one or two more round trips for Transport Layer Security (TLS) | the TCP connection |
| 7. The request | the actual "please send me the page" | all of the above |

So a page that "loads in 100 milliseconds" on a network 20 ms away has spent most of that time
on setup, not on the page. That's why the caches matter:

- the ARP cache skips step 3;
- the DNS cache skips most of step 4;
- a browser reuses an open TCP and TLS connection to skip steps 5 and 6.

It also tells you where to look when only the *first* visit to a site is slow.

</details>

```quiz
question: "A laptop can ping 192.168.20.10 but `www.pyite.lab` won't load by name. Which job is broken?"
choices:
  - text: "Getting an address (DHCP)"
    why: "Without an address it couldn't ping anything beyond the LAN."
  - text: "The mask or the gateway"
    why: "Pinging a far address works, so near-or-far and the gateway are fine."
  - text: "Turning the name into an address (DNS)"
    correct: true
    why: "Everything works by address, only names fail, so the fault is in the name lookup."
```

## Seen in a running lab

In `basics-packets`, the client (`192.168.1.10/24`, gateway `192.168.1.1`) pings the web host at
`198.51.100.10` through r1 and r2. That is far, so the client's neighbor table ends up holding the
gateway's MAC address, not the web server's:

```play
zoom: next
say: >-
  Here is all of this in a running lab, the packets lab. The client, 192.168.1.10/24 with gateway
  192.168.1.1, pings the web host at 198.51.100.10, through r1 and r2. That's far, so the client's neighbor
  table ends up holding the gateway's MAC address, not the web server's. The table holds one line: the
  gateway, 192.168.1.1, with r1's MAC address after it. Its state is REACHABLE: an answer came back moments
  ago. There's no line for 198.51.100.10 at all. The reply's TTL of 62 also tells you the reply crossed two
  routers: the web host sent it with TTL 64. The web host's address appears only inside the packets, never
  in the neighbor table.
mark: ["(none)", "ping -c1 198.51.100.10", "ip neigh show dev eth1", "192.168.1.1 lladdr 1a:e5:01:ff:00:01", REACHABLE,
  "192.168.1.1 lladdr 1a:e5:01:ff:00:01 REACHABLE",
  "ttl=62", "64 bytes from 198.51.100.10"]
```

```text
client# ping -c1 198.51.100.10
64 bytes from 198.51.100.10: icmp_seq=1 ttl=62 time=1.66 ms
...
client# ip neigh show dev eth1
192.168.1.1 lladdr 1a:e5:01:ff:00:01 REACHABLE
```

The table holds one line: the gateway `192.168.1.1`, with r1's MAC address after `lladdr`. Its
state is `REACHABLE`: an answer came back moments ago. There is no line for `198.51.100.10` at all.
The reply's `ttl=62` also tells you the reply crossed two routers: the web host sent it with TTL 64.

The web host's address appears only inside the packets, never in the neighbor table.

## Summary

- A host compares the network part of its own address with the same bits of the destination. If
  they match, the destination is near; if not, it is far and the packet goes to the default
  gateway.
- An address names a network as well as a host, and a gateway forwards each packet on its own,
  with best-effort delivery.
- ARP finds the MAC address of the next hop by asking the whole LAN. A host never uses ARP for a
  far destination, only for its gateway.
- The IP addresses in a packet stay the same from end to end. The MAC addresses around it are
  replaced at every router.
- Ports get data to the right program. TCP sets up a connection and makes sure every byte arrives;
  UDP sends each message on its own.
- A link's MTU is the largest IP packet it can carry: 1,500 bytes on Ethernet, with the IP header
  counted.
- ICMP carries the network's own messages. Ping uses its echo messages, and traceroute uses the
  time exceeded messages sent when a TTL runs out.
- DHCP gives a host its address, mask, gateway and name server. DNS turns names into addresses,
  and caches each answer until its TTL runs out.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Default gateway | The router that leads off the LAN; far packets are handed to it | Near or far? |
| Private address | An address from the RFC 1918 blocks, which anyone may use inside their own network | Private and public addresses |
| ARP (Address Resolution Protocol) | Asks the whole LAN who has an IP address; the owner answers with its MAC address | Finding the MAC address: ARP |
| Port | A number from 0 to 65535 in the transport header that gets data to the right program | Ports, and two ways to send |
| Ephemeral port | The temporary high port a client picks for one conversation | Ports, and two ways to send |
| MTU (Maximum Transmission Unit) | The largest packet a link can carry in one frame | How big can a packet be? The MTU |
| ICMP (Internet Control Message Protocol) | Carries error notes back to the sender, and the echo messages behind ping | The network's messages: ICMP, ping and the TTL |
| TTL (Time to Live) | A counter in every IP packet; each router takes one off, and drops the packet at zero | The network's messages: ICMP, ping and the TTL |
| DHCP lease | An address lent to a host for a while, and renewed halfway through | Getting an address |
| DHCP relay | Hears a DHCP broadcast on a LAN and forwards it to a server on another network | Getting an address |
| Recursive resolver | The DNS program that asks around until it finds the answer | Names to addresses |
| Authoritative server | The DNS server that holds the records for a domain | Names to addresses |

## Check your understanding

1. A host is `10.1.1.20/24`. Is `10.1.2.5` near or far, and whose MAC address does the host ARP
   for?

   <details class="deeper"><summary>Answer</summary>

   Far: the first 24 bits are `10.1.1` against `10.1.2`. So the host sends it to its gateway, and
   ARPs for the gateway's MAC address, never for `10.1.2.5`'s.

   </details>

2. Why does a DHCP Discover have to be a broadcast?

   <details class="deeper"><summary>Answer</summary>

   The host has no address yet and doesn't know where any DHCP server is. A broadcast reaches
   everyone on the LAN, including the server or a relay that forwards it.

   </details>

3. Traceroute shows three lines and then the destination. How many routers are on the path?

   <details class="deeper"><summary>Answer</summary>

   Three: each line is a router that dropped a packet when its TTL reached zero and sent back a
   time exceeded. The destination answers last.

   </details>

4. You change a web server's address in DNS, and half your users still reach the old one for an
   hour. Why?

   <details class="deeper"><summary>Answer</summary>

   Their resolvers cached the old answer, and keep it until its TTL runs out. A lower TTL
   shortens that wait.

   </details>

## Where you'll see this

- `basics-reading-headers-encapsulation`: Ethernet, IPv4, TCP and UDP headers field by field, hop-by-hop forwarding, ports and Path MTU Discovery.
- `basics-packets`: layers in a real capture, ports, what a router changes, and the MTU.
- `basics-reading-addressing-arp`: Classless Inter-Domain Routing (CIDR) subnetting by hand, host routing, MAC anatomy, ARP message format and the neighbor state machine.
- `basics-ipv4-addressing`: prefixes, near or far, the gateway, private addresses and a wrong mask.
- `basics-ethernet-arp`: MAC addresses, broadcast and unicast, the ARP cache and a duplicate address.
- `basics-ping-traceroute`: ICMP echo, the TTL and traceroute line by line.
- `basics-reading-dhcp-dns`: DHCP DORA, leases and relays, plus DNS hierarchy, records, reverse lookups and caching.
- `basics-dhcp`: DORA, leases and a relay across a router.
- `basics-dns`: resolvers, records, caching and reverse lookups.
- `basics-linux-network-commands`: a Linux host's interfaces, addresses, routes, neighbors and listening ports with `ip` and `ss`.
- `basics-linux-tcpdump`: capturing packets with `tcpdump`, filtering them and saving a capture file.
- `basics-linux-socat`: TCP and UDP clients and listeners with `socat` and `nc`, and relaying a port to another host.
- `basics-linux-scripting`: a small shell script with variables, loops and exit codes.
- `basics-troubleshooting`: the module's final troubleshooting lab, where you find faults with these tools yourself.

## Reference

- [CIDR Report](https://www.cidr-report.org/as2.0/): daily measurement of the global IPv4 routing table, about 1.095 million prefixes on December 25–26, 2026 (Introduction).
- [ITU, Facts and Figures 2025: Internet use](https://www.itu.int/itu-d/reports/statistics/2025/10/15/ff25-internet-use/): 74 percent of the world's population, about 6 billion people, online in 2025 (Introduction).
- [RFC 1122 §3.3.1](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.3.1): how a host routes: local destination or gateway.
- Leiner, Cerf, Clark, Kahn, Kleinrock, Lynch, Postel, Roberts and Wolf, ["A Brief History of the Internet"](https://arxiv.org/html/cs/9901011), arXiv cs/9901011, 1999: NCP could not address networks or machines beyond a destination Interface Message Processor, Kahn's 1972 open-architecture networking, its ground rules (networks unchanged inside, best effort, gateways keep no per-flow information), Cerf joining in spring 1973, the May 1974 paper, the separate networks of the time, and the early 32-bit address with an 8-bit network part (section "The Initial Internetting Concepts"; Introduction, Near or far).
- [RFC 760](https://www.rfc-editor.org/rfc/rfc760.html): the early 8-bit network, 24-bit local address split (January 1980); [RFC 2235](https://www.rfc-editor.org/rfc/rfc2235.html): 1974 Cerf and Kahn paper (Introduction).
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html): private address blocks.
- [RFC 6335 §6](https://www.rfc-editor.org/rfc/rfc6335.html#section-6): port ranges, the dynamic range 49152–65535.
- [Linux ip-sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `ip_local_port_range`, default 32768–60999.
- [Linux include/uapi/linux/if_ether.h](https://github.com/torvalds/linux/blob/master/include/uapi/linux/if_ether.h): ETH_HLEN 14, ETH_DATA_LEN 1500, ETH_FCS_LEN 4, so a full frame is 1,518 bytes (MTU fold).
- [RFC 826](https://www.rfc-editor.org/rfc/rfc826.html): the Address Resolution Protocol.
- [RFC 792](https://www.rfc-editor.org/rfc/rfc792.html): ICMP types and codes; [RFC 1812 §4.3](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.3): ICMP from routers, rate limiting.
- [RFC 768](https://www.rfc-editor.org/rfc/rfc768.html) and [RFC 9293](https://www.rfc-editor.org/rfc/rfc9293.html): UDP and TCP.
- [RFC 2131](https://www.rfc-editor.org/rfc/rfc2131.html): DHCP, leases (§4.4.5 renewal at half the lease) and relays.
- [RFC 1034](https://www.rfc-editor.org/rfc/rfc1034.html) and [RFC 1035](https://www.rfc-editor.org/rfc/rfc1035.html): DNS concepts, records and caching TTLs.
- [RFC 8446 §2](https://www.rfc-editor.org/rfc/rfc8446.html#section-2): TLS 1.3 completes its handshake in one round trip; TLS 1.2 ([RFC 5246 §7.3](https://www.rfc-editor.org/rfc/rfc5246.html#section-7.3)) takes two (first-web-packet fold).
- [RFC 1812 §4.3.2.3](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.3.2.3) and [§4.3.2.8](https://www.rfc-editor.org/rfc/rfc1812.html#section-4.3.2.8): what an ICMP error quotes, and router rate limiting; [RFC 1122 §3.2.2](https://www.rfc-editor.org/rfc/rfc1122.html#section-3.2.2): no ICMP error about an ICMP error (ICMP fold).
