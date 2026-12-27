# Hub and spoke: every branch tunnels to head office

## Before you start

- `wan-sd-wan-by-hand`: two sites, a WireGuard tunnel and an external Border Gateway Protocol (BGP) session over each transport.
- `wan-reading-overlay-scale`: why sites are joined as hub and spoke, as a mesh or by region.
- `wan-wireguard-roaming`, in `wan-vpn`: how a WireGuard peer learns an endpoint from the packets it receives.

## Scenario

The company's Wide Area Network (WAN) has grown from two sites to six. Head office runs `hq`, the hub. Three branches run `br1`, `br2`
and `br3`. `br4` and `hub2` wait for later labs, and `ctl` waits for the controller lab. Every site except
`br3` has a private line to the `mpls` provider and broadband to `inet`, "the Internet". `br3` is a small
branch on broadband only, behind a home router, `nat3`, that hides it behind one public address with
Network Address Translation (NAT).

`br1` is already joined to `hq`. In this lab you join `br2` the same way, then `br3`, which is the hard case.
Each site is its own BGP Autonomous System (AS) and has one Local Area Network (LAN).

| Site | Edge | AS | LAN | Private WAN | Internet |
|---|---|---|---|---|---|
| head office | `hq` (hub) | 65100 | `10.0.0.0/24` (`srv` .10) | `172.16.0.2` | `198.51.100.2` |
| branch 1 | `br1` | 65101 | `10.1.0.0/24` (`pc1` .10) | `172.16.1.2` | `203.0.113.2` |
| branch 2 | `br2` | 65102 | `10.2.0.0/24` (`pc2` .10) | `172.16.2.2` | `203.0.113.6` |
| branch 3 | `br3` | 65103 | `10.3.0.0/24` (`pc3` .10) | none | `192.168.3.2`, behind `nat3` (`203.0.113.10`) |

Public keys (lab-only test keys; each edge's private key is in `/etc/wireguard/private.key`):

| Edge | Public key |
|---|---|
| `hq` | `cVFRMmc4T+PnTKvN/9kyqrwVUdConwQoByYhtcKK6Bc=` |
| `br1` | `csRn5PEScfZw48Kbc088DSWb5KLSHMvoSOl1Op1iSws=` |
| `br2` | `I1Bpwsa+hrBuJXSuB+4iFBQQov6XKWudyEwthGl+T20=` |
| `br3` | `4rjA8gl3fyjDfppJ/pzET7HWUiEdEhyoUt3mzddFIWk=` |

## Concepts for this lab

### One tunnel per peer, per transport

In `wan-sd-wan-by-hand` each site had two WireGuard interfaces, one per transport, each with one peer. This
series keeps that rule as the overlay grows: **one interface per peer per transport**. Its name says which:
`wgm-hq` is a tunnel over the private WAN (`m`) to `hq`, `wgi-br2` a tunnel over the Internet (`i`) to `br2`.
Each tunnel has one peer, so its AllowedIPs can be `0.0.0.0/0`: the tunnel accepts any inner address and
leaves the choice of tunnel to the routing table, which BGP fills. WireGuard's AllowedIPs was the routing
table in `wan-wireguard-hub-allowed-ips`; here it steps aside.

The numbers come from each site's **index** (`hq` 0, `br1` 1, `br2` 2, `br3` 3, later `br4` 4 and `hub2` 20),
so nothing has to be looked up:

| What | Rule | `hq`–`br2` over the Internet |
|---|---|---|
| tunnel subnet | `10.20<t>.<lower index>.<2 × higher index>/31`, t = 1 private WAN, 2 Internet | `10.202.0.4/31` |
| addresses | the lower index takes the even one | `hq` `10.202.0.4`, `br2` `10.202.0.5` |
| listen port (User Datagram Protocol, UDP) | `5<t>000` + the peer's index | `hq` 52002, `br2` 52000 |

A /31 has exactly two addresses and no broadcast address (Request for Comments (RFC) 3021), which is all a point-to-point tunnel
needs. A tunnel takes four commands, which Task 1 types once by hand. After that the `wg-tunnel` helper on
every edge types the same four for you (`cat /usr/local/bin/wg-tunnel` shows them); its arguments:

| Argument | Example | Meaning |
|---|---|---|
| `NAME` | `wgi-hq` | the interface to create |
| `ADDRESS` | `10.202.0.5/31` | this end's tunnel address |
| `LISTEN-PORT` | `52000` | the UDP port this end listens on |
| `PEER-KEY` | `cVFR…6Bc=` | the peer's public key |
| `ENDPOINT` | `198.51.100.2:52002` | where to send: the peer's address and port; `-` or nothing if unknown |
| `KEEPALIVE` | `25` | seconds between keepalives; only for an end behind NAT |

### External BGP over every tunnel

Each site is its own AS and runs external BGP (eBGP) with the site at the other end of
each tunnel, as `wan-sd-wan-by-hand` did. Two facts of eBGP do the work in this series (RFC 4271 §5.1.2,
§5.1.3). A site adds its own AS number to the AS path of every route it passes on, and it sets itself as the
next hop. So when `hq` passes `br2`'s LAN to `br1`, the route arrives at `br1` with AS path `65100 65102` and
next hop `hq`'s tunnel address: traffic goes to `hq`, which knows the rest of the way. A site also drops any
route whose AS path already has its own AS in it, which stops loops. With two tunnels to the same peer,
`maximum-paths 4` lets both carry traffic (Equal-Cost Multipath, ECMP).

### The hub is a transit site

In hub and spoke, every branch has tunnels to the hub only. A packet from `pc1` to `pc2` goes up `br1`'s
tunnel to `hq`, is decrypted there, routed, encrypted again and sent down `hq`'s tunnel to `br2`. Few
tunnels, one place to apply policy, and every branch-to-branch packet crosses the hub twice.

### NAT decides who calls whom

`nat3` does source NAT: packets from `br3` leave with `nat3`'s public address `203.0.113.10`, and `nat3`
keeps a mapping so the replies find their way back. Nothing on the Internet can start a conversation with
`br3`: there is no mapping until `br3` sends first. So `hq` can't have an endpoint for `br3`. `br3` has to
start the tunnel, and `hq` learns the address and port from `br3`'s first authenticated packet, as it
learned the laptop's in `wan-wireguard-roaming`. A NAT forgets an idle UDP mapping after a while (RFC 4787
asks for at least two minutes), so `br3` also sends a keepalive every 25 seconds, the interval `wg(8)` suggests
for an interface behind NAT.

## Part 1: join br2 to the hub

`hq` already has `br2`'s side ready: interfaces `wgm-br2` and `wgi-br2` with `br2`'s key and endpoints, and
BGP neighbors for `br2`'s tunnel addresses. Hubs are usually set up first and wait for branches.

```show
title: br2's first packet over each transport
text: Step through br2 bringing up its two tunnels to hq.
simulate:
  - caption: br2 has a tunnel interface per transport, each with hq's key and hq's address on that transport.
    ports: {br2:eth2: {text: "wgm-hq", tone: info}, br2:eth3: {text: "wgi-hq", tone: info}}
  - caption: Traffic into wgm-hq starts a handshake to hq's private-WAN address, port 51002, over the mpls provider.
    send:
      - {path: [br2, mpls, hq], label: "Initiation", color: "#1c7ed6", pdu: {proto: "WireGuard Initiation", Dst address: "172.16.0.2", Dst port: "UDP 51002"}}
  - caption: hq answers. The tunnel over the private WAN is up.
    send:
      - {path: [hq, mpls, br2], label: "Response", color: "#1c7ed6"}
    ports: {br2:eth2: {text: "wgm-hq · up", tone: ok}}
  - caption: The same happens over the Internet, to 198.51.100.2 port 52002. Two tunnels, two paths, the same peer.
    send:
      - {path: [br2, inet, hq], label: "Initiation", color: "#1c7ed6"}
      - {path: [hq, inet, br2], label: "Response", color: "#1c7ed6", at: 1}
    ports: {br2:eth3: {text: "wgi-hq · up", tone: ok}}
```

**Predict.** `br2` has no route to `br1`'s LAN yet. After the tunnels are up, can `pc2` reach `pc1`?

**Task 1.** On `br2`, build the two tunnels to `hq`, one per transport. The first by hand:

```bash on:br2
ip link add wgm-hq type wireguard
wg set wgm-hq listen-port 51000 private-key /etc/wireguard/private.key peer cVFRMmc4T+PnTKvN/9kyqrwVUdConwQoByYhtcKK6Bc= allowed-ips 0.0.0.0/0 endpoint 172.16.0.2:51002
ip addr replace 10.201.0.5/31 dev wgm-hq
ip link set wgm-hq up
```

| Command and argument | What it does |
|---|---|
| `ip link add wgm-hq type wireguard` | creates the interface; a new WireGuard interface has no key, no peer and no address |
| `wg set wgm-hq` | configures that interface's WireGuard side: |
| `listen-port 51000` | the UDP port `br2` receives on for this tunnel (`51000` + `hq`'s index 0) |
| `private-key /etc/wireguard/private.key` | `br2`'s own private key, read from the file, so it never appears on the command line |
| `peer cVFR…6Bc=` | the peer, named by its public key: `hq`'s |
| `allowed-ips 0.0.0.0/0` | the inner addresses accepted from and sent to this peer: any, so routing decides |
| `endpoint 172.16.0.2:51002` | where to send: `hq`'s private-WAN address and the port `hq` listens on for `br2` |
| `ip addr replace 10.201.0.5/31 dev wgm-hq` | this end's tunnel address (`replace`: no error if it is there already) |
| `ip link set wgm-hq up` | brings the interface up, so the kernel routes into it |

The second with the helper, which runs the same four commands with its arguments in the order of the table
above (`NAME ADDRESS LISTEN-PORT PEER-KEY ENDPOINT`):

```bash on:br2
wg-tunnel wgi-hq 10.202.0.5/31 52000 cVFRMmc4T+PnTKvN/9kyqrwVUdConwQoByYhtcKK6Bc= 198.51.100.2:52002
```

Send a packet into each so they handshake, then look:

```bash on:br2
ping -c1 10.201.0.4; ping -c1 10.202.0.4
wg show wgi-hq
```

`wg show` lists `hq`'s key as the peer, the endpoint `198.51.100.2:52002`, a `latest handshake` a few
seconds ago and some bytes received. `ip route get 10.1.0.10` on `br2` still says `via 203.0.113.5 dev eth3`:
the default route to the Internet, where `inet` has no route for `10.1.0.0/24`.

### What happened

The tunnels are up and empty of routes. A tunnel only carries what the routing table sends into it, and
nothing has told `br2` that `10.1.0.0/24` is behind `hq`. That answers the Predict: no, not yet. In
`wan-wireguard-hub-allowed-ips` AllowedIPs listed every LAN by hand; here the tunnels accept anything, so
the routes must come from somewhere else. That is BGP's job.

```quiz
question: "br2's tunnels to hq have both had a handshake, but pc2 can't reach pc1. Why?"
choices:
  - text: "br2 has no route that sends 10.1.0.0/24 into a tunnel"
    correct: true
    why: "The tunnels accept any inner address, but traffic only goes into one when the routing table says so. BGP will add that route."
  - text: "AllowedIPs 0.0.0.0/0 blocks the LANs"
    why: "0.0.0.0/0 allows every inner address. It is the routing table that has no entry yet."
  - text: "hq drops traffic between branches"
    why: "hq forwards between its tunnels like any router; the packet never reaches hq, because br2 sends it to the Internet."
```

## Part 2: routes through the hub

```show
title: br2's LAN reaches br1 through hq
text: Step through br2's route being passed on, and where pc1's packet goes.
simulate:
  - caption: br2 announces 10.2.0.0/24 to hq over both tunnels, with AS path 65102.
    send:
      - {path: [br2, inet, hq], label: "UPDATE 10.2.0.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Prefix: "10.2.0.0/24", AS path: "65102"}}
  - caption: hq passes it on to br1. eBGP adds hq's AS and makes hq the next hop.
    send:
      - {path: [hq, mpls, br1], label: "UPDATE 10.2.0.0/24", color: "#2b8a3e", pdu: {proto: BGP UPDATE, Prefix: "10.2.0.0/24", AS path: "65100 65102", Next hop: "10.201.0.2"}, new: [AS path, Next hop]}
  - caption: pc1 sends to pc2. br1 sends it into its tunnel to hq; hq decrypts it, routes it and sends it into its tunnel to br2.
    send:
      - {path: [pc1, br1, mpls, hq, mpls, br2, pc2], label: "→ 10.2.0.10", color: "#e8590c"}
```

**Task 2.** On `br2`, run eBGP with `hq` over both tunnels and announce the LAN:

```on:br2
configure terminal
router bgp 65102
 bgp router-id 10.2.0.1
 no bgp ebgp-requires-policy
 neighbor 10.201.0.4 remote-as 65100
 neighbor 10.201.0.4 description hq via mpls
 neighbor 10.202.0.4 remote-as 65100
 neighbor 10.202.0.4 description hq via inet
 address-family ipv4 unicast
  network 10.2.0.0/24
  maximum-paths 4
 exit-address-family
end
show bgp summary
```

`no bgp ebgp-requires-policy` turns off FRR's default of sending and accepting no eBGP routes without a
policy (RFC 8212), as in the earlier labs. Both sessions should be `Established` within seconds. Now look
from `br1`:

```on:br1
show ip bgp 10.2.0.0/24
```

```text
  65100 65102
    10.201.0.2 from 10.201.0.2 (10.0.0.1)
      Origin IGP, valid, external, multipath, best (Older Path)
  65100 65102
    10.202.0.2 from 10.202.0.2 (10.0.0.1)
      Origin IGP, valid, external, multipath
```

Run the **Traceroute pc1 → pc2** test, or on `pc1`:

```bash on:pc1
traceroute -n 10.2.0.10
```

```text
 1  10.1.0.1  1.728 ms
 2  10.201.0.2  4.163 ms
 3  10.201.0.5  4.075 ms
 4  10.2.0.10  3.834 ms
```

### What happened

Two paths, both with AS path `65100 65102`: `br2`'s route came through `hq`, once per tunnel, and both are in
use (`multipath`). The traceroute shows the hub turning the packet around: hop 2 is `hq`'s end of
`br1`'s private-WAN tunnel, hop 3 is `br2`'s end of `hq`'s tunnel to `br2`. The packet crossed the
private WAN twice and was encrypted twice. Run it again and hop 2 may be `10.202.0.2`, the Internet tunnel:
ECMP picks per flow.

```quiz
question: "Why does the route to 10.2.0.0/24 on br1 have next hop 10.201.0.2, an address of hq, and not one of br2?"
choices:
  - text: "hq passed the route on over eBGP, which makes the sender the next hop"
    correct: true
    why: "eBGP rewrites the next hop to the sending router's own address on that session, so br1 sends to hq, which knows the rest of the way."
  - text: "br2 told hq to use hq as the next hop"
    why: "br2 announced itself (10.201.0.5) as the next hop to hq; it was hq that changed it when passing the route to br1."
  - text: "br1 has no tunnel to br2, so it chose hq instead"
    why: "BGP doesn't choose next hops by looking at tunnels. The next hop is set by whoever sends the route."
```

## Part 3: a branch behind NAT

`br3` sits behind `nat3`. `hq` has an interface `wgi-br3` with `br3`'s key, but no endpoint: there is no
address on the Internet where `br3` can be reached.

```show
title: Only br3 can open the tunnel
text: Step through hq and br3 trying to reach each other through nat3.
simulate:
  - caption: hq has br3's key but no endpoint. A packet for br3 has nowhere to go and stays on hq.
    send:
      - {from: hq, to: inet, label: "→ br3?", color: "#e8590c", drop: "no endpoint"}
  - caption: br3 sends a handshake to hq. nat3 rewrites the source to 203.0.113.10 and remembers the mapping.
    send:
      - {path: [br3, nat3, inet, hq], label: "Initiation", color: "#1c7ed6", pdu: {proto: "WireGuard Initiation", Src address: "203.0.113.10", Src port: "UDP 52000", Dst port: "UDP 52003"}, new: [Src address]}
    ports: {nat3:eth1: {text: "mapping open", tone: ok}}
  - caption: hq checks br3's key and records 203.0.113.10:52000 as br3's endpoint. Its answer finds the mapping and reaches br3.
    send:
      - {path: [hq, inet, nat3, br3], label: "Response", color: "#1c7ed6"}
  - caption: Every 25 seconds br3 sends a keepalive, so nat3 keeps the mapping even when nobody talks.
    send:
      - {path: [br3, nat3, inet, hq], label: "keepalive", color: "#1c7ed6"}
```

**Predict.** `br3` has a private address, `192.168.3.2`. Which address will `hq` show as `br3`'s endpoint?

**Task 3.** On `br3`, build the tunnel to `hq` with a keepalive, then run eBGP over it:

```bash on:br3
wg-tunnel wgi-hq 10.202.0.7/31 52000 cVFRMmc4T+PnTKvN/9kyqrwVUdConwQoByYhtcKK6Bc= 198.51.100.2:52003 25
```

```on:br3
configure terminal
router bgp 65103
 bgp router-id 10.3.0.1
 no bgp ebgp-requires-policy
 neighbor 10.202.0.6 remote-as 65100
 neighbor 10.202.0.6 description hq via inet
 address-family ipv4 unicast
  network 10.3.0.0/24
  maximum-paths 4
 exit-address-family
end
```

Now look on `hq`:

```bash on:hq
wg show wgi-br3 endpoints
```

```text
4rjA8gl3fyjDfppJ/pzET7HWUiEdEhyoUt3mzddFIWk=	203.0.113.10:52000
```

### What happened

`hq` shows `nat3`'s public address, not `br3`'s private one: the only address `hq` ever sees. `nat3` kept
`br3`'s source port, 52000, because it was free; a NAT may pick another one, and `hq` would learn that just
as well. `hq` never had to know it in advance, and it would learn a new one if `br3`'s provider changed it.
`pc3` now reaches `srv`, and `pc1` reaches `pc3` through `hq`.

```quiz
question: "br3's tunnel works. Someone removes the keepalive from it. What happens after the tunnel has been idle for a while?"
choices:
  - text: "nat3 may forget the mapping, and traffic from hq to br3 stops until br3 sends something"
    correct: true
    why: "Without traffic from inside, the NAT drops the idle mapping, and hq's packets to 203.0.113.10:52000 find nothing behind it."
  - text: "The tunnel goes down and br3's interface disappears"
    why: "A WireGuard interface has no link state to lose; it stays up whether or not packets get through."
  - text: "hq starts a new handshake to br3's private address"
    why: "hq never knew br3's private address. It only knows the last public endpoint it saw."
```

## Verify

```console
labctl check wan-overlay-mesh-hub-spoke
```

## Security lens

- Every branch-to-branch packet is decrypted at the hub, so a compromised hub sees all of it. Watch it like a
  firewall: `wg show` on `hq` lists every peer, and an unknown key there is an alarm.
- AllowedIPs `0.0.0.0/0` means a peer can send any inner source address. A rogue branch could pretend to be
  another site's LAN; reverse-path filtering (`sysctl net.ipv4.conf.all.rp_filter`) or a filter on the
  tunnel interface stops that.
- BGP believes what a branch announces. A branch announcing `10.0.0.0/24` would pull head office's traffic
  to itself; a prefix list per neighbor on `hq` (`show ip bgp neighbors 10.202.0.7 received-routes` to see
  what it sends) stops that.
- The private keys in this lab are test values in the lab's files. In service, a key is made on the edge
  and its private half never leaves it, which the controller lab does.

## Further consideration

1. Every branch pair talks through `hq`. What happens to branch-to-branch calls when `hq` loses power, and
   what would you add to the design?
2. `br3` has only broadband. What does the business lose compared with the other branches, and what could a
   second, cheap transport (a 4G router) give it?

## Reference

- [WireGuard protocol](https://www.wireguard.com/protocol/): handshake messages, endpoint learning from authenticated packets (Parts 1 and 3)
- [wg(8)](https://man7.org/linux/man-pages/man8/wg.8.html): `persistent-keepalive`, an interval of 25 seconds for an interface behind NAT (Part 3)
- [RFC 4271 §5.1.2, §5.1.3](https://www.rfc-editor.org/rfc/rfc4271#section-5.1.2): AS_PATH and NEXT_HOP on eBGP (Part 2)
- [RFC 8212](https://www.rfc-editor.org/rfc/rfc8212): eBGP needs an explicit policy (Part 2)
- [RFC 3021](https://www.rfc-editor.org/rfc/rfc3021): /31 prefixes on point-to-point links (Concepts)
- [RFC 4787 REQ-5](https://www.rfc-editor.org/rfc/rfc4787#section-4.3): NAT UDP mapping timeout of at least two minutes (Concepts, Part 3)
- [FRR BGP](https://docs.frrouting.org/en/latest/bgp.html): `maximum-paths`, `ebgp-requires-policy` (Part 2)
- Lab runs on Dec 23: the traceroute and `wg show` outputs above
