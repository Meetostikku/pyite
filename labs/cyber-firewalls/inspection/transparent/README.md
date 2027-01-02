# Transparent firewalls: a bridge with no addresses

## Introduction

**What the problem is.** Putting a routed firewall in front of a server means new addresses, new
routes and a new gateway for everything behind it. A **transparent firewall** avoids that: it
forwards frames like a switch, with no address on the wire, and still filters the packets inside
them. It goes in by moving cables, and nobody can reach it by address.

**Where it came from.** `firewall-reading-inspection` says what a transparent firewall is for. Linux took two steps to get here. First came ebtables, a filter for frames, together with the
bridge-netfilter code, which let the ordinary Internet Protocol (IP) tools process bridged packets ([ebtables
project](https://ebtables.netfilter.org/)). It worked by passing Layer 2 traffic through a Layer 3
filter. Native connection tracking for the bridge followed in 2019: Pablo Neira Ayuso, thanking
Florian Westphal for an initial patchset, added tracking hooks to the bridge's own forwarding path
([kernel commit
3c171f496ef5](https://github.com/torvalds/linux/commit/3c171f496ef57774f8e5d509923372549734877f)).

**Where this lab fits.** This is the last lab of the `inspection` series. It turns `br1`, a plain
bridge since `firewall-inspection-asymmetry`, into a stateful filter, then adds Suricata on the
wire, as `firewall-inspection-ips` did on fw1. Stage 3 of the module, `firewall-reading-next-generation`
and the `site` series, comes next.

## Before you start

- `firewall-inspection-ips`: Suricata inline on fw1 with NFQUEUE.
- `firewall-reading-inspection`: what a transparent firewall is for.

## Scenario

srv1 sits behind `br1`, a plain Linux bridge acting as a switch: two ports, no addresses. fw1
already filters what reaches the servers' network, but the server team wants a second filter right
in front of srv1, one that nobody has to re-address or re-route for, and an Intrusion Prevention
System (IPS) on the same wire. You turn br1 into a transparent firewall, then put Suricata on the
wire itself.

| Node | Interface | Address | Role |
|---|---|---|---|
| `rb` | eth2 | `192.168.30.1/24` | the servers' router, the gateway srv1 uses |
| `br1` | eth1 (to rb), eth2 (to srv1) | none | bridge `br0`; becomes the transparent firewall |
| `srv1` | eth1 | `192.168.30.10/24` | the server: Secure Shell (SSH) 22, Hypertext Transfer Protocol (HTTP) 80, HTTP Secure (HTTPS) 443, a database on 5432 |
| `client`, `attacker` | eth1 | `192.168.10.10`, `192.168.11.10` | test from the users' side |

## Concepts for this lab

### A firewall that is a cable

A transparent (or bridging, or "bump in the wire") firewall forwards frames like a switch, so it
needs no address on the wire and no routing change: rb and srv1 still talk directly, at Layer 2.
It can still read the Internet Protocol (IP) and Transmission Control Protocol (TCP) headers inside
each frame and filter them. You insert it into a live
network by moving two cables, and nobody can reach it by address because it has none (you manage
br1 over its management interface, eth0).

The nftables `bridge` family filters frames crossing a Linux bridge. Its hooks are the same as the
`inet` family's (nft(8)); the `forward` hook sees frames going from one bridge port to another.
`ct state` works in it too: Linux 5.3 added native connection tracking for the bridge (the
`nf_conntrack_bridge` module). Before that, stateful filtering of bridged traffic needed the
`br_netfilter` emulation layer.

A bridge firewall is what you reach for when changing the network is the hard part: servers whose
addresses are written into a hundred configurations, or a segment nobody dares to renumber. The cost
is that the firewall can only judge what crosses it, and that people forget it is there. Write it on
the diagram, because traceroute won't show it.

<details class="deeper"><summary>Going deeper: staying invisible when packets arrive in pieces</summary>

Connection tracking needs whole packets, because only the first fragment carries the ports.

The 2019 code reassembles a packet before looking it up, remembers the largest fragment it saw, and
splits the packet again on the way out, leaving the original sizes as they were if possible. The commit doesn't say why it keeps them. The effect is that
what leaves the bridge has the shape of what entered.

If the largest fragment wouldn't fit the outgoing port's Maximum Transmission Unit (MTU), the packet is
dropped ([kernel commit
3c171f496ef5](https://github.com/torvalds/linux/commit/3c171f496ef57774f8e5d509923372549734877f)).
That is one more reason to keep the MTU the same on both sides of a bridge firewall.

</details>

```show
title: A frame crosses br1
text: Simulated. br1 decides on the frame's IP and TCP headers, without ever being their destination.
start:
  ports:
    br1:eth2: {text: "bridge filter", tone: info}
simulate:
  - caption: rb forwards client's request for srv1:80 onto the servers' LAN. The frame is addressed to srv1's MAC address; br1 is just in the way.
    send:
      - {path: [rb, br1], label: "TCP :80", color: "#1c7ed6"}
  - caption: The bridge family's forward chain sees it, conntrack calls it new, and the rule for TCP 22, 80, 443 accepts it.
    send:
      - {path: [br1, srv1], label: "TCP :80", color: "#2b8a3e"}
  - caption: A SYN to the database port 5432 matches no rule. The chain's policy drops it; srv1 never sees it.
    send:
      - {path: [rb, br1], label: "TCP :5432", color: "#c92a2a", drop: "policy drop"}
```

### Suricata on the wire: AF_PACKET in IPS mode

On fw1, the kernel queued packets to Suricata. On a bridge you can also take the wire apart: give
Suricata two interfaces and let it copy every frame it accepts from one to the other, the AF_PACKET
`copy-mode: ips` (Suricata 8.0.8, "AF_PACKET IPS mode"). A frame Suricata drops is simply not
copied. Suricata's documentation asks for two dedicated interfaces with the same MTU, the size of
the largest packet a link carries, and different `cluster-id`s.

It also warns that offloads can hand it packets larger than the wire carries, which it then drops. The
ones it names are Generic Receive Offload (GRO), Large Receive Offload (LRO) and TCP Segmentation
Offload (TSO).

br1 has only two ports, both in the bridge. So eth1 leaves the bridge, a virtual Ethernet (veth)
pair `ips0`–`ips1` is added, `ips1` takes eth1's place in br0, and Suricata copies between eth1 and
ips0. The bridge filter still runs between ips1 and eth2.

## Part 1 — Filter on the bridge

**Predict.** Run **client probes srv1** from **Tests**. Four ports are open on srv1 today. Which
should the servers' network show the users?

```show
title: Frames entering br1 from rb
text: Run client probes srv1 while this card is live.
live:
  link: br1:eth1
  filter: TCP
```

**Task 1.** Add a stateful filter to br0: SSH, HTTP and HTTPS to srv1, anything srv1 starts itself,
Address Resolution Protocol (ARP), and the useful Internet Control Message Protocol (ICMP) types; nothing else.

```bash on:br1
cat > /etc/br1.nft <<'NFT'
table bridge br1
delete table bridge br1
table bridge br1 {
  chain forward {
    type filter hook forward priority filter; policy drop;
    ether type arp accept
    ct state established,related accept
    ct state invalid counter drop
    ip daddr 192.168.30.10 tcp dport { 22, 80, 443 } ct state new accept
    ip saddr 192.168.30.10 ct state new accept
    icmp type { echo-request, destination-unreachable, time-exceeded } accept
    counter
  }
}
NFT
nft -f /etc/br1.nft
```

`ether type arp accept` comes first: without ARP, rb and srv1 can't find each other's Media
Access Control (MAC) addresses and nothing works. The last `counter` counts what falls through to the drop policy.

Run **client probes srv1** again, then **br1: bridge ports and filter**. Check the box has no
address on the wire:

```bash on:br1
ip -4 -o addr show
```

### What happened

Before the task all four ports answered. After it, the probe showed 22, 80 and 443 open and 5432
closed, and `ip -4 -o addr show` listed only `lo` and the management interface eth0. Nothing about
rb or srv1 changed: same addresses, same gateway, same routes.

The last rule's counter counted the
synchronize (SYN) segments to 5432 that fell through to the drop policy (6 packets in our run: two probes and their
retransmissions). The same rules on fw1 would have needed zones; on br1 they need only srv1's
address, because br1 has only one thing behind it.

```show
title: "What happened: br1's filter on the probe"
text: Step through client's probe of srv1's four open ports, with Task 1's rules on br1.
start:
  ports: {br1:eth1: {text: "no IP address", tone: muted}}
tables:
  "client probes srv1":
    columns: [port, before Task 1, after]
    rows:
      - [22, open, ""]
      - [80, open, ""]
      - [443, open, ""]
      - [5432, open, ""]
simulate:
  - caption: client's SYNs to 22, 80 and 443 reach br1 from rb. Each matches the rule for srv1's three services as a new connection, and br1 bridges it on.
    send: [{path: [client, ra, fw1, rb, br1, srv1], label: "SYN :22 :80 :443", color: "#1c7ed6"}]
  - caption: srv1's answers are established traffic, so br1 lets them back. The three ports show open.
    send: [{path: [srv1, br1, rb, fw1, ra, client], label: SYN-ACK, color: "#2b8a3e"}]
    tables: {"client probes srv1": {set: [[22, open, open], [80, open, open], [443, open, open]]}}
  - caption: The SYN to 5432 matches no accept rule. The last counter counts it and the drop policy drops it, 6 packets in our run with the retransmissions.
    send: [{path: [client, ra, fw1, rb, br1], label: "SYN :5432", color: "#1c7ed6", drop: policy drop}]
    tables: {"client probes srv1": {set: [[5432, open, closed]]}}
  - caption: rb and srv1 are unchanged, and br1 still has no address on the wire, only lo and its management interface eth0.
```

```quiz
question: "rb's interface address changes from 192.168.30.1 to 192.168.30.254. What must change on br1?"
choices:
  - text: "Nothing: br1's rules name srv1, and it has no routes or addresses of its own"
    correct: true
    why: "A transparent firewall cares about the hosts its rules name; the gateway's address isn't one of them."
  - text: "br1's default route"
    why: "br1 has no route on the wire; it bridges."
  - text: "The ARP rule, to allow the new address"
    why: "The rule accepts every ARP frame, whatever the addresses."
```

## Part 2 — An IPS on the wire

```show
title: Suricata between eth1 and the bridge
text: Simulated. Suricata is the wire between rb and the bridge; nothing crosses without it.
start:
  ports:
    br1:eth1: {text: "AF_PACKET ips", tone: info}
simulate:
  - caption: A frame arrives on eth1. Suricata reads it, parses the HTTP inside, finds no match and writes it to ips0. Its peer ips1 is in br0, so the bridge forwards it to srv1.
    send:
      - {path: [rb, br1, srv1], label: "GET /", color: "#2b8a3e"}
  - caption: The attacker's /../../etc/passwd arrives the same way. The drop rule matches and Suricata doesn't copy it. Nothing reaches the bridge.
    send:
      - {path: [rb, br1], label: "GET /../..", color: "#c92a2a", drop: "not copied"}
  - caption: "If Suricata stops, nothing copies frames between eth1 and ips0, so all traffic to srv1 stops: this design fails closed."
    ports: {br1:eth1: {text: "no copier", tone: bad}}
```

**Task 2.** Put Suricata inline between eth1 and the bridge. Build the veth pair and move the ports:

```bash on:br1
ip link add ips0 type veth peer name ips1
ip link set ips1 master br0
ip link set eth1 nomaster
for i in eth1 ips0 ips1; do ip link set $i up; done
for i in eth1 ips0; do ethtool -K $i gro off gso off tso off; ip link set $i promisc on; done
```

`ethtool -K … gro off gso off tso off` turns off the offloads Suricata's documentation warns about;
`promisc on` makes each interface accept frames for any MAC, which a wire must. Write the rule and
start Suricata with one AF_PACKET entry per direction:

```bash on:br1
mkdir -p /etc/suricata/rules
echo 'drop http any any -> 192.168.30.10 80 (msg:"BR1 path traversal to srv1"; flow:established,to_server; http.uri.raw; content:"../"; classtype:web-application-attack; sid:1000201; rev:1;)' > /etc/suricata/rules/br1.rules
suricata -c /etc/suricata/suricata.yaml --af-packet -S /etc/suricata/rules/br1.rules --runmode=workers -D \
  --set af-packet.0.interface=eth1 --set af-packet.0.copy-iface=ips0 --set af-packet.0.copy-mode=ips \
  --set af-packet.0.threads=1 --set af-packet.0.cluster-id=98 \
  --set af-packet.1.interface=ips0 --set af-packet.1.copy-iface=eth1 --set af-packet.1.copy-mode=ips \
  --set af-packet.1.threads=1 --set af-packet.1.cluster-id=97
```

`--set` overrides one `suricata.yaml` value: entry 0 reads eth1 and copies to ips0, entry 1 the
reverse. `--runmode=workers` gives each interface one thread that does everything. Watch
`/var/log/suricata/suricata.log` for "AF_PACKET IPS mode activated" and "Engine started".

Run **Test your defense: path traversal on srv1**, then **br1: Suricata alerts**, and **client fetches srv1**.

### What happened

`suricata.log` showed `AF_PACKET IPS mode activated eth1->ips0` and `ips0->eth1`, then "Engine
started". The attacker's traversal got `HTTP 000` and `fast.log` a `[Drop]` line for sid 1000201;
client's page still loaded, in 0.6–1.4 ms in our run. `bridge link show` now lists eth2 and ips1 as
br0's ports, and eth1 belongs to Suricata alone.

We then stopped Suricata: client's next request got
`HTTP 000`. That is fail closed, by construction. Suricata used about 106 megabytes (MB) of memory here, about
the same as on fw1.

```quiz
question: "Suricata on br1 crashes. What reaches srv1, compared with fw1's IPS in the last lab?"
choices:
  - text: "Nothing reaches srv1 until it restarts; fw1's DMZ queue with bypass would have let traffic through"
    correct: true
    why: "In copy mode, Suricata is the only path between eth1 and ips0. NFQUEUE's bypass is a kernel fallback this design doesn't have."
  - text: "The bridge forwards around it, so everything still reaches srv1"
    why: "eth1 left the bridge; only Suricata connects it to ips0."
  - text: "Only traffic matching br1's nftables rules"
    why: "The nftables rules run on the far side of Suricata, between ips1 and eth2."
```

## Security lens

- No address on the wire means nothing to attack on the wire: manage a transparent firewall out of
  band, as br1 is on eth0.
- A transparent firewall can be added without changing a single route or gateway, which also means
  a misplaced one can be added without anybody noticing. Inventory them.
- AF_PACKET copy mode fails closed by design. If the service must stay up through an IPS failure,
  a bypass needs hardware or a second path, and that decision belongs in the same file as fw1's.
- br1 filters only what crosses br0. Traffic between two servers on the same side of the bridge
  never reaches it.

## Summary

- A transparent firewall forwards frames like a switch and still reads the IP and TCP headers inside them. It needs no address on the wire and no routing change.
- You turned a plain bridge into a stateful filter. SSH and both web ports stayed reachable, the database port closed, and no address or route changed.
- The filter must allow address resolution first, or the router and the server can't find each other.
- You then put Suricata on the wire itself. It copies each frame it accepts from one interface to the other, and a dropped frame is not copied.
- That arrangement fails closed: when Suricata stopped, the server was unreachable.
- A bridge firewall judges only what crosses it, and traceroute won't show it. Write it on the diagram and manage it over a separate interface.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Transparent firewall | A firewall that forwards frames like a switch, with no address on the wire | A firewall that is a cable |
| Bridge family | The nftables tables that filter frames crossing a Linux bridge | A firewall that is a cable |
| Native connection tracking | Tracking connections in the bridge itself, without the older emulation layer | A firewall that is a cable |
| Copy mode | Suricata copies each frame it accepts from one interface to another; a dropped frame is not copied | Suricata on the wire: AF_PACKET in IPS mode |
| Virtual Ethernet pair | Two linked virtual interfaces, used here to join Suricata to the bridge | Suricata on the wire: AF_PACKET in IPS mode |
| Offload | A feature that can hand Suricata packets larger than the wire carries | Suricata on the wire: AF_PACKET in IPS mode |
| Fail closed | Nothing passes when the inspecting program stops | Part 2 — An IPS on the wire |
| Out of band | Managed over an interface that isn't on the data path | Security lens |

## Verify

```console
labctl check firewall-inspection-transparent
```

## Further consideration

1. Two inspection points now see client's traffic to srv1: fw1 and br1. Which checks would you keep
   on each, and which would you remove so a rule doesn't live in two places?
2. A second server joins srv1 on br1's srv1 side. What changes in br1's rules, and what in the
   wiring?

## Reference

- [nft(8) manual](https://www.netfilter.org/projects/nftables/manpage.html): the `bridge` family and its hooks, `ether type` (Concepts, Part 1)
- [Kernel Newbies, Linux 5.3, Networking](https://kernelnewbies.org/Linux_5.3#Networking): native connection tracking for the bridge, replacing the `br_netfilter` emulation (Concepts)
- [Suricata 8.0.8: Setting up IPS/inline for Linux, AF_PACKET IPS mode](https://docs.suricata.io/en/suricata-8.0.8/ips/setting-up-ipsinline-for-linux.html): `copy-mode: ips`, two dedicated interfaces, MTU, `cluster-id`, offloads (Concepts, Part 2)
- [Suricata 8.0.8: Command line options](https://docs.suricata.io/en/suricata-8.0.8/command-line-options.html): `--af-packet`, `--set`, `--runmode`, `-S`, `-D` (Part 2)
- [ethtool(8)](https://manpages.debian.org/bookworm/ethtool/ethtool.8.en.html): `-K` offload settings (Part 2)
- [ip-link(8)](https://manpages.debian.org/bookworm/iproute2/ip-link.8.en.html): veth pairs, `master`, `nomaster`, `promisc` (Part 2)
- [ebtables project page](https://ebtables.netfilter.org/): frame filtering and the bridge-netfilter code (Introduction)
- [Kernel commit 3c171f496ef5, "netfilter: bridge: add connection tracking system"](https://github.com/torvalds/linux/commit/3c171f496ef57774f8e5d509923372549734877f), Pablo Neira Ayuso, May 2019: native tracking, Florian Westphal's initial patches, reassembly and refragmentation (Concepts, Introduction)
