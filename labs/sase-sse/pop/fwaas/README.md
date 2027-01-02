# A firewall as a service: the branch keeps none of its own

## Introduction

**The problem.** A company with many branches used to put a firewall in each one, and keep a copy of its policy
in each. Firewall as a Service (FWaaS), one of the parts often sold with a security service edge (`sse-primer`),
moves that firewall to the provider's point of presence (PoP): every branch sends its traffic down a tunnel to
the PoP, one policy per site is kept there, in one place, and the branch router holds no policy at all.

**Where the parts came from.** The firewall is nftables, the successor to iptables in the Linux kernel. It was first presented at the Netfilter
Workshop in 2008 and merged in Linux 3.13 on 19 January 2014; the motive was that iptables' protocol-specific code
had been replicated for IPv4, IPv6, the Address Resolution Protocol (ARP) and Ethernet bridging (the code "has had to be replicated four times", in J. Corbet's words)
([Wikipedia: nftables](https://en.wikipedia.org/wiki/Nftables)). The tunnel is WireGuard, whose design the
per-site policy relies on; Concepts tells why it was built that way.

**Where this lab fits.** This is the fourth of the nine `sse-pop` labs. The web gateway from `sse-pop-web-gateway`,
`sse-pop-categories-tls` and `sse-pop-malware-scan` stays as it is; this lab moves branch 1 onto a tunnel and
gives the PoP a firewall for every site. `sse-pop-protective-dns` comes next, and `sse-pop-two-pops` and
`sse-pop-pop-outage` then measure what the design costs: the branch depends on the PoP for every packet.

## Before you start

- `sse-pop-web-gateway`, `sse-pop-categories-tls` and `sse-pop-malware-scan`: the web gateway on `pop1`, which
  this lab keeps as it is.
- `sse-primer`: what a point of presence (PoP) is, and how branches reach it.
- `wan-wireguard-hub-allowed-ips`, in `wan-vpn`: WireGuard interfaces, keys and AllowedIPs.
- `cyber-firewalls`: nftables chains, `ct state`, a default deny.

## Scenario

Until now, branch 1 used the PoP only for the web: `pc1` sent its web requests to `pop1`'s explicit proxy, and
everything else left straight from `br1`'s broadband, behind `br1`'s own source Network Address Translation (NAT).
Branch 2 already sends everything down a WireGuard tunnel to `pop1`.

The company wants one firewall policy for every branch, kept in one place, and small branch routers that hold no
policy at all: Firewall as a Service (FWaaS), one of the parts of Security Service Edge (SSE) in `sse-primer`. In
this lab branch 1 moves onto a tunnel too, `pop1` gets a firewall policy per site, and the PoP catches the web
from every branch tunnel, so no laptop needs a proxy setting.

| Site | Edge | Local area network (LAN) | Broadband | Tunnel to `pop1` |
|---|---|---|---|---|
| branch 1 (office) | `br1` | `10.1.0.0/24` (`pc1` .10) | `203.0.113.2` | `wg-pop1`, `10.250.0.3/31`, to `198.51.100.2:51821` |
| branch 2 (shop) | `br2` | `10.2.0.0/24` (`pc2` .10) | `203.0.113.6` | `wg-pop1`, `10.250.0.5/31`, to `198.51.100.2:51822` |
| PoP | `pop1` | — | `198.51.100.2` | `wg-br1` `10.250.0.2`, `wg-br2` `10.250.0.4` |

Public keys (lab-only test values): `br1` `ImZ65Lx0sC0b51w5sMJKvjtMsqHmFOrD3tf5aYAwllg=`, `pop1`
`k1PWz5RMatrvv8TULMS6ot2jRV6TI+vJsDPD/pgGP3E=`. Each node's private key is in `/etc/wireguard/private.key`.

## Concepts for this lab

### The branch's way out is a tunnel

A branch that sends all its Internet traffic to a PoP needs two routes. One sends the tunnel's own packets, the
encrypted User Datagram Protocol (UDP) datagrams to `198.51.100.2`, out of the broadband as before: a host route
to the PoP's public address. The other, the default route, sends everything else into the tunnel. Without the host
route, the tunnel's packets would be sent into the tunnel itself, and nothing would leave.

The tunnel accepts any inner address (AllowedIPs `0.0.0.0/0` on the branch): which packets go into it is the
routing table's choice. On the PoP the same interface allows only the branch's LAN and the branch's end of the
tunnel, so a branch can't send traffic with another site's addresses (WireGuard drops a packet whose inner source
the peer isn't allowed, the "cryptokey routing" of the WireGuard paper).

That one list doing two jobs is a deliberate choice. Jason A. Donenfeld's paper, published at the Network and
Distributed System Security Symposium in 2017, takes as the fundamental principle of a secure virtual private network (VPN) an
association between each peer's key and the addresses it may use as sources. It notes the allowed addresses could
have been two lists, one for sending and one for checking, but keeping them as one "allows for something similar
to reverse-path filtering" ([Donenfeld, WireGuard paper, §2 and §3](https://www.wireguard.com/papers/wireguard.pdf)).
The PoP gets anti-spoofing from the same line that routes.

The PoP does the NAT now: what it forwards to the Internet leaves with its own address. So the branch's own NAT
table goes: the branch keeps no NAT and no firewall. That is the point of FWaaS, and also its cost, which two
later labs measure: the branch depends on the PoP for every packet.

### Why the tunnel's MTU is 1420

WireGuard wraps each packet in a new Internet Protocol (IP) header, a UDP header and its own header and
authentication tag.

Adding up the sizes: WireGuard's data message header is 16 bytes (type 1, reserved 3, receiver
index 4, counter 8) and its tag 16 (`AEAD_LEN` = length + 16, WireGuard protocol page); UDP's header is 8 bytes
(Request for Comments (RFC) 768); IPv4's is 20 without options (RFC 791) and IPv6's 40 (RFC 8200). That is 60 bytes over IPv4 and 80
over IPv6.

A 1500-byte packet from `pc1` doesn't fit in a 1500-byte broadband link once wrapped, so
the tunnel's Maximum Transmission Unit (MTU) is 1420, `wg-quick`'s default, which leaves room for the IPv6 case.
Larger packets are refused at the tunnel with an Internet Control Message Protocol (ICMP) "fragmentation needed"
message, and the sender's Transmission Control Protocol (TCP) sends smaller segments (path MTU discovery). A firewall that drops those ICMP messages
breaks large transfers in a way that looks like a hang; RFC 4459 describes the problem. The policy below lets them
through as `related` traffic.

### A policy per site, keyed by the tunnel

At the PoP every branch arrives in its own WireGuard interface, and only that branch has the key for it. So the
interface a packet came in by says which site sent it, with no address lists to keep in step: `iifname "wg-br1"` is
branch 1. That is the design WireGuard set out to give: the paper contrasts it with IPsec, whose packets need
"a completely separate set of firewalling semantics", and promises that firewall rules can use "the ordinary
infrastructure for firewalling interfaces, with the guarantee that packets coming from a WireGuard interface will
be authenticated and encrypted" ([Donenfeld, WireGuard paper, §1](https://www.wireguard.com/papers/wireguard.pdf)).

The firewall is nftables (Introduction). One table here covers both address families: the
inet family is, in nft(8)'s words, "used to create hybrid IPv4/IPv6 tables"
([nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html)).

The policy is one nftables table, `inet fwaas`:

| Part | What it does |
|---|---|
| `chain forward` (hook `forward`) | sees every packet the PoP routes between interfaces; `ct state established,related accept` passes replies and related ICMP; then each tunnel jumps to its site's chain |
| `chain site_br1`, `chain site_br2` | one site's rules; the last rule of each drops, so each site is default deny; branch 2 may send Domain Name System (DNS) queries and web requests, nothing else |
| `counter br1_allowed { }` … | named counters: a rule says `counter name br1_allowed`, and `nft list counters` reads all of them in one place |

Traffic the PoP intercepts for its own proxy (port 80 and 443, below) doesn't pass `forward`: nftables redirects
it to Squid on the PoP itself, so it arrives at the `input` hook.

### Intercept from every tunnel

`sse-pop-web-gateway` redirected port 80 from `wg-br2` to Squid's intercept port, and `sse-pop-categories-tls` added
443. An nftables rule can match a set of interfaces, `iifname { "wg-br1", "wg-br2" }`, so one rule covers both
branches. Then `pc1` needs no proxy setting either: whatever it sends to port 80 or 443 meets Squid.

## Part 1: branch 1 tunnels to the PoP

`pop1` has branch 1's side ready: interface `wg-br1` with `br1`'s key, listening on 51821.

```show
title: br1 moves its Internet traffic into a tunnel
text: Step through br1 building its tunnel and pc1's first packet through it.
simulate:
  - caption: br1 makes wg-pop1 with pop1's key and pop1's public address, port 51821, and a host route to that address over the broadband.
    ports: {br1:eth2: {text: "wg-pop1", tone: info}}
  - caption: The first packet into the tunnel starts a handshake with pop1. pop1 knows br1's key and answers.
    send:
      - {path: [br1, inet, pop1], label: "Initiation", color: "#1c7ed6"}
      - {path: [pop1, inet, br1], label: "Response", color: "#1c7ed6", at: 1}
    ports: {br1:eth2: {text: "wg-pop1 · up", tone: ok}}
  - caption: br1's default route now points into the tunnel. pc1's packet to a web site goes to pop1 inside it, and pop1 sends it on with its own address.
    send:
      - {path: [pc1, br1, inet, pop1, inet, web], label: "→ 192.0.2.11", color: "#e8590c"}
  - caption: br1 has no NAT any more. The web site sees pop1's address, 198.51.100.2.
    ports: {pop1:eth1: {text: "NAT here", tone: info}}
```

**Predict.** `br1` still has its NAT table, and the default route now goes into the tunnel. Which source address
would `pop1` see on `pc1`'s packets if the NAT stayed?

**Task 1.** On `br1`, build the tunnel, point the default route into it, and remove the branch's own NAT:

```bash on:br1
ip link add wg-pop1 type wireguard
wg set wg-pop1 private-key /etc/wireguard/private.key listen-port 51820 \
  peer k1PWz5RMatrvv8TULMS6ot2jRV6TI+vJsDPD/pgGP3E= endpoint 198.51.100.2:51821 allowed-ips 0.0.0.0/0 persistent-keepalive 25
ip addr add 10.250.0.3/31 dev wg-pop1
ip link set wg-pop1 mtu 1420 up
ip route replace 198.51.100.2/32 via 203.0.113.1
ip route replace default dev wg-pop1
nft delete table ip branch
```

| Command | Meaning |
|---|---|
| `wg set wg-pop1 … peer KEY endpoint ADDR:PORT` | the PoP's public key, and where to send to it |
| `allowed-ips 0.0.0.0/0` | the tunnel accepts any inner address; the routes decide what goes in |
| `persistent-keepalive 25` | a keepalive every 25 seconds, so the tunnel stays known to the PoP when the branch is quiet |

The keepalive is the one setting here that makes WireGuard talk when it has nothing to say. By design "it is not
a chatty protocol", so a quiet branch sends nothing, and a NAT or stateful firewall on the broadband path may
forget the mapping that lets the PoP's packets back in. The keepalive is off by default, and WireGuard's own
guidance gives 25 seconds as "a sensible interval that works with a wide variety of firewalls"
([WireGuard: Quick Start, NAT and Firewall Traversal Persistence](https://www.wireguard.com/quickstart/)).
| `ip route replace 198.51.100.2/32 via 203.0.113.1` | the tunnel's own packets go out of the broadband |
| `ip route replace default dev wg-pop1` | everything else goes into the tunnel |
| `nft delete table ip branch` | the branch's NAT goes; the PoP NATs now |

Look at the tunnel and the routes:

```bash on:br1
wg show wg-pop1
ip route
```

```text
interface: wg-pop1
  public key: ImZ65Lx0sC0b51w5sMJKvjtMsqHmFOrD3tf5aYAwllg=
  private key: (hidden)
  listening port: 51820

peer: k1PWz5RMatrvv8TULMS6ot2jRV6TI+vJsDPD/pgGP3E=
  endpoint: 198.51.100.2:51821
  allowed ips: 0.0.0.0/0
  latest handshake: 3 seconds ago
  transfer: 92 B received, 180 B sent
  persistent keepalive: every 25 seconds
default dev wg-pop1 scope link
10.1.0.0/24 dev eth1 proto kernel scope link src 10.1.0.1
10.250.0.2/31 dev wg-pop1 proto kernel scope link src 10.250.0.3
198.51.100.2 via 203.0.113.1 dev eth2
203.0.113.0/30 dev eth2 proto kernel scope link src 203.0.113.2
```

(`ip route` also lists the management network on `eth0`, which the lab doesn't use.) Run the **Traceroute pc1 →
web** test, or on `pc1`:

```bash on:pc1
traceroute -I -n 192.0.2.11
```

```text
 1  10.1.0.1  0.060 ms
 2  10.250.0.2  0.907 ms
 3  198.51.100.1  1.057 ms
 4  192.0.2.11  1.250 ms
```

### What happened

Hop 2 is `pop1`'s end of the tunnel: the branch's traffic now reaches the Internet only through the PoP. `-I`
sends ICMP echo requests instead of UDP, because the firewall of Part 2 lets branch 1's pings through but not
traceroute's UDP probes. The answer to the Predict: with its NAT still on, `br1` would have rewritten `pc1`'s
address to `203.0.113.2` before the packet entered the tunnel, and the PoP could no longer tell the laptops of the
branch apart. Without it, the PoP sees `10.1.0.10`.

```quiz
question: "br1's default route points into wg-pop1. Why does br1 also need a route to 198.51.100.2 through 203.0.113.1?"
choices:
  - text: "So the tunnel's own encrypted packets go out of the broadband instead of back into the tunnel"
    correct: true
    why: "Without the host route, the packets to the PoP's public address would match the default route and loop into the tunnel itself."
  - text: "So the PoP can reach pc1"
    why: "The PoP reaches pc1 through the tunnel; the host route is for the tunnel's outer packets."
  - text: "Because WireGuard needs a static route for every endpoint"
    why: "WireGuard sends to its endpoint by the normal routing table; it needs a route that doesn't point into itself, whatever it is."
```

## Part 2: one firewall policy per site, at the PoP

```show
title: The PoP's firewall, one chain per tunnel
text: Step through a packet from each branch meeting pop1's forward chain.
simulate:
  - caption: pc1 pings a web server. The packet arrives in wg-br1, so the forward chain jumps to site_br1, which allows ping.
    send:
      - {path: [pc1, br1, inet, pop1, inet, web], label: "echo request", color: "#e8590c"}
    ports: {pop1:eth1: {text: "br1_allowed +1", tone: ok}}
  - caption: pc2 pings the same server. It arrives in wg-br2; site_br2 allows DNS and the web only, so its last rule counts and drops it.
    send:
      - {path: [pc2, br2, inet, pop1], label: "echo request", color: "#e8590c", drop: "site_br2"}
    ports: {pop1:eth1: {text: "br2_denied +1", tone: bad}}
  - caption: pc2's DNS query to 192.0.2.53 is allowed and counted. Its answer comes back as established traffic.
    send:
      - {path: [pc2, br2, inet, pop1, inet, web], label: "DNS query", color: "#e8590c"}
      - {path: [web, inet, pop1, inet, br2, pc2], label: "DNS answer", color: "#c2255c", at: 1.5}
```

**Predict.** Branch 2 is a shop: its tills need the web and nothing else. After the policy is in, what does `pc2`
get from `ping 192.0.2.10`?

**Task 2.** On `pop1`, write the per-site policy:

```bash on:pop1
nft -f - <<'NFT'
table inet fwaas {
  counter br1_allowed { }
  counter br1_denied { }
  counter br2_allowed { }
  counter br2_denied { }
  chain forward {
    type filter hook forward priority filter; policy accept;
    ct state established,related accept
    iifname "wg-br1" jump site_br1
    iifname "wg-br2" jump site_br2
  }
  # branch 1, the office: DNS, the web, and ping
  chain site_br1 {
    ip daddr 192.0.2.53 udp dport 53 counter name br1_allowed accept
    tcp dport { 80, 443 } counter name br1_allowed accept
    icmp type echo-request counter name br1_allowed accept
    counter name br1_denied drop
  }
  # branch 2, the shop: DNS and the web only
  chain site_br2 {
    ip daddr 192.0.2.53 udp dport 53 counter name br2_allowed accept
    tcp dport { 80, 443 } counter name br2_allowed accept
    counter name br2_denied drop
  }
}
NFT
```

The base chain's own policy is `accept`, so traffic that isn't from a branch tunnel (the PoP's own packets, for
instance) is not this table's business; each site chain ends in its own drop. Now send something from each branch:

```bash on:pc1
ping -c2 -W1 192.0.2.10
```

```text
2 packets transmitted, 2 received, 0% packet loss, time 1002ms
```

```bash on:pc2
curl -s -m5 -o /dev/null http://www.news.example/; ping -c2 -W1 192.0.2.10
```

```text
2 packets transmitted, 0 received, 100% packet loss, time 1050ms
```

Read the counters on `pop1`:

```bash on:pop1
nft list counters table inet fwaas
```

```text
table inet fwaas {
	counter br1_allowed {
		packets 1 bytes 84
	}
	counter br1_denied {
		packets 0 bytes 0
	}
	counter br2_allowed {
		packets 2 bytes 170
	}
	counter br2_denied {
		packets 2 bytes 168
	}
}
```

### What happened

`pc2`'s two pings are the two packets of `br2_denied` (84 bytes each). Its two allowed packets are the DNS queries
`curl` sent to find `www.news.example`; the web request itself went to Squid, which is the PoP's own business and
not counted here. `br1_allowed` counted one packet, the first ping: the second belongs to the same connection
tracking entry and was passed by `ct state established`, before any site rule. So the answer to the Predict:
nothing, `100% packet loss`, and the PoP counts it. Per-site counters are the PoP's evidence for a site's ticket
("the tills can't reach the card terminal service"): one command, every site.

```quiz
question: "Why does pop1 tell the two branches apart by iifname and not by source address?"
choices:
  - text: "Each tunnel interface has one peer, and only that branch has the key for it, so the interface proves the site"
    correct: true
    why: "WireGuard accepts a packet on wg-br2 only if br2's key encrypted it and its source is in br2's AllowedIPs."
  - text: "nftables can't match source addresses in the forward chain"
    why: "It can (ip saddr); the interface is simply the stronger and simpler fact here."
  - text: "Because the branches use the same addresses"
    why: "They don't in this lab, but even if they did, the interface would still tell them apart."
```

## Part 3: the web from every tunnel

```show
title: pc1 without a proxy setting
text: Step through pc1's web request after the interception rule covers wg-br1.
simulate:
  - caption: pc1 sends its request to the web site's own address, port 80, with no proxy setting. br1 sends it into the tunnel.
    send:
      - {path: [pc1, br1, inet, pop1], label: "GET → :80", color: "#e8590c"}
  - caption: pop1's nftables rule redirects port 80 from wg-br1 to Squid's intercept port 3129. Squid fetches the page.
    send:
      - {path: [pop1, inet, web], label: "GET (Squid)", color: "#e8590c"}
    ports: {pop1:eth1: {text: "redirect :3129", tone: info}}
  - caption: The answer goes back to pc1 with Squid's Via header.
    send:
      - {path: [web, inet, pop1, inet, br1, pc1], label: "200 + Via", color: "#c2255c"}
```

**Task 3.** On `pop1`, intercept port 80 and 443 from both branch tunnels:

```bash on:pop1
nft -f - <<'NFT'
table ip pop_intercept
delete table ip pop_intercept
table ip pop_intercept {
  chain prerouting {
    type nat hook prerouting priority dstnat; policy accept;
    iifname { "wg-br1", "wg-br2" } tcp dport 80 redirect to :3129
    iifname { "wg-br1", "wg-br2" } tcp dport 443 redirect to :3130
  }
}
NFT
```

The first two lines make sure the table exists and then delete it, so the block replaces the table whether or not
an earlier lab made it. Now from `pc1`, with no proxy setting:

```bash on:pc1
curl -s -D - -o /dev/null http://www.news.example/ | grep Via
openssl s_client -connect www.news.example:443 -servername www.news.example </dev/null 2>/dev/null | grep issuer=
```

```text
Via: 1.1 pop1 (squid/6.13)
issuer=O=Harbor Freight Lines, CN=Harbor PoP Inspection CA
```

`tail -3 /var/log/squid/access.log` on `pop1` shows both branches' laptops by their own addresses:

```text
1798097208.920 10.2.0.10 TCP_MISS/200 GET http://www.news.example/ sni=- tls=-
1798097214.140 10.1.0.10 TCP_MISS/200 GET http://www.news.example/ sni=- tls=-
1798097214.169 10.1.0.10 NONE_NONE/000 CONNECT 192.0.2.11:443 sni=www.news.example tls=bump
```

### What happened

`pc1` reached the web through `pop1`'s proxy without knowing it, and its HTTPS (Hypertext Transfer Protocol Secure) was decrypted under the company's
inspection certificate authority (CA), as the policy of `sse-pop-categories-tls` says. The `CONNECT 192.0.2.11:443` line is how Squid logs
an intercepted Transport Layer Security (TLS) connection: it has only the address the laptop connected to until it reads the server name from
the client's hello (`sni=`). Because the branch keeps no NAT, the log names the laptop, `10.1.0.10`, not the branch.

```quiz
question: "After Task 3, pc1 sends a request to an SSH server on the Internet, TCP port 22. What happens at pop1?"
choices:
  - text: "site_br1 has no rule for port 22, so the last rule counts it in br1_denied and drops it"
    correct: true
    why: "Interception only catches 80 and 443; everything else meets the site's policy in the forward chain."
  - text: "Squid intercepts it and refuses it"
    why: "Only ports 80 and 443 are redirected to Squid."
  - text: "It leaves from br1's own broadband"
    why: "br1's default route points into the tunnel, and its NAT is gone; there is no other way out."
```

## Verify

```console
labctl check sse-pop-fwaas
```

## Security lens

- The branch is now as safe as the PoP's policy and the tunnel's key. The key is the branch's identity at the PoP:
  a stolen `private.key` lets another box pose as branch 1, with branch 1's rights. In service, keys are made on
  the device and never copied.
- AllowedIPs on the PoP side is an anti-spoofing filter for free: `wg-br1` accepts only `10.1.0.0/24` and
  `10.250.0.3`, so branch 1 can't send as branch 2.
- One policy for every site is easier to review than a firewall at each branch, and it is also one place where a
  mistake reaches every site at once. Changes to it deserve the review and staged rollout a core router's get.
- A firewall that drops all ICMP breaks path MTU discovery through the tunnel; let `related` ICMP through, as this
  policy does.

## Further consideration

1. The shop's tills now depend on the PoP for every packet. What would you want written into the PoP provider's
   contract, and what does a later lab (`sse-pop-pop-outage`) suggest about the branch's own fallback?
2. The policy uses the tunnel as the site's identity. How would you keep the policy per user instead (a laptop
   that moves between branches and home)? Look ahead to `sse-pop-ztna`.
3. Branch 1 lost its own NAT. Which traffic, if any, should still leave from the branch directly, and who would
   inspect it?

## Reference

- [WireGuard protocol](https://www.wireguard.com/protocol/) (the data message `packet_data` and `AEAD_LEN`: the MTU arithmetic in Concepts),
  [RFC 768](https://www.rfc-editor.org/rfc/rfc768.html), [RFC 791](https://www.rfc-editor.org/rfc/rfc791.html), [RFC 8200](https://www.rfc-editor.org/rfc/rfc8200.html) (the UDP, IPv4 and IPv6 header sizes), and [paper](https://www.wireguard.com/papers/wireguard.pdf): cryptokey routing, a packet accepted only from its peer's AllowedIPs (Concepts, Security lens)
- [wg(8)](https://man7.org/linux/man-pages/man8/wg.8.html): `allowed-ips`, `endpoint`, `persistent-keepalive` (Part 1)
- J. A. Donenfeld, [*WireGuard: Next Generation Kernel Network Tunnel*](https://www.wireguard.com/papers/wireguard.pdf) (Network and Distributed System Security Symposium, 2017; draft revision of June 1, 2020): §1 the interface firewalled like any other, against IPsec's separate semantics; §2 the key-to-source-address principle; §3 one list for sending and checking, like reverse-path filtering (Concepts)
- [WireGuard: Quick Start](https://www.wireguard.com/quickstart/), NAT and Firewall Traversal Persistence: not a chatty protocol, keepalive off by default, 25 seconds (Part 1)
- [nft(8)](https://manpages.debian.org/trixie/nftables/nft.8.en.html), Tables: the inet family for hybrid IPv4/IPv6 tables (Concepts)
- [nftables (Wikipedia)](https://en.wikipedia.org/wiki/Nftables), citing the Netfilter Workshop 2008 programme, kernelnewbies.org on Linux 3.13 and J. Corbet, "The return of nftables" (LWN.net, August 2013): first presented in 2008, merged on 19 January 2014, iptables' code replicated per protocol (Introduction)
- [wg-quick(8)](https://man7.org/linux/man-pages/man8/wg-quick.8.html): the default MTU of 1420 (Concepts)
- [RFC 4459](https://www.rfc-editor.org/rfc/rfc4459.html): MTU and fragmentation issues with tunnels (Concepts)
- [nftables wiki: counters](https://wiki.nftables.org/wiki-nftables/index.php/Counters) and [jumping to chains](https://wiki.nftables.org/wiki-nftables/index.php/Jumping_to_chain): named counters, `jump` (Part 2)
- [nftables wiki: performing NAT](https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_(NAT)): `redirect` (Part 3)
- [MEF 117.1 SASE Service Attributes](https://www.mplify.net/resources/mplify-117-1-sase-service-attributes-and-service-framework-revision/): firewall as a security function of the service (Scenario)
- Lab runs on Dec 24, 2026: every output above
