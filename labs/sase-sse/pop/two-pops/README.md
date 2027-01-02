# Two points of presence: what the detour costs

## Introduction

**The problem.** A security provider runs many points of presence (PoPs), and a branch uses one at a time. A
second PoP gives the branch somewhere to go when the first has trouble, but a PoP farther away costs time: every
connection pays the trip to the PoP before it pays the trip to the site, and pays it several times over, once
for each handshake a connection makes.

**Where it came from.** Spreading PoPs close to users has been part of the idea since it was named: the public
summary of Gartner's description of Secure Access Service Edge (SASE) has its functions delivered at dispersed points of presence, as close as
possible to users (`sse-primer`). The handshakes that multiply the distance each exist for a reason of their own,
which Concepts gives.

**Where this lab fits.** This is the sixth of the nine `sse-pop` labs, and the first of the two that measure what
the design costs. It gives branch 1, which since `sse-pop-fwaas` sends everything through `pop1`, a second tunnel
to a farther PoP, moves the branch there and measures the detour. The next lab, `sse-pop-pop-outage`, takes that
PoP away.

## Before you start

- `sse-pop-fwaas`: branch 1 sends everything down its tunnel to `pop1`, and `pop1` holds the firewall policy and
  intercepts the web. `sse-pop-protective-dns`, after it, changed only branch 2's Domain Name System (DNS) resolver.
- `sse-primer`: why a provider runs many points of presence (PoPs), and why the nearest one matters.

## Scenario

The security provider has a second point of presence, `pop2`, in another region. It runs the same service as
`pop1`: the web gateway, the malware scan, the per-site firewall and the interception, already set up. The provider
wants branch 1 to have a tunnel to it as well, so the branch can move there if `pop1` has trouble.

`pop2` is farther from branch 1 than `pop1` is. The lab makes that distance real with a delay on the tunnel's
packets only: 20 milliseconds (ms) on the way from branch 1 to `pop2` (on `inet`'s link to `pop2`), and 20 ms on the
way back (on `pop2` itself). `pop2`'s own traffic to the web sites isn't delayed: a PoP sits close to the sites, in
a large data center, and the distance that matters is the one between the branch and the PoP. `pop1` has no added
delay.

| | `pop1` (near) | `pop2` (far) |
|---|---|---|
| Public address | `198.51.100.2` | `198.51.100.6` |
| Its end of branch 1's tunnel | `wg-br1`, `10.250.0.2`, port 51821 | `wg-br1`, `10.250.1.2`, port 51821 |
| Branch 1's end | `wg-pop1`, `10.250.0.3`, port 51820 | `wg-pop2`, `10.250.1.3`, port 51830 |
| Public key | `k1PWz5RMatrvv8TULMS6ot2jRV6TI+vJsDPD/pgGP3E=` | `ht3+0VmHjV6nqLmMhWHskiu6L/+5atAHBrgR5e9Objc=` |

The keys are lab-only test values.

## Concepts for this lab

### Every request pays the round trip, several times

A web page over Hypertext Transfer Protocol Secure (HTTPS) is not one trip. Before the first byte of the page,
`pc1` has to:

1. look up the name: one Domain Name System (DNS) query and its answer, through the tunnel and the PoP to the DNS
   server and back;
2. open a Transmission Control Protocol (TCP) connection: a synchronize (SYN) segment, the SYN-ACK answer, then an acknowledgment (ACK);
3. run the Transport Layer Security (TLS) handshake: at least one more round trip with TLS 1.3 (Request for Comments (RFC) 8446 §2);
4. send the request and wait for the answer: one more round trip.

With interception (`sse-pop-fwaas` Part 3), `pc1`'s TCP and TLS end at the PoP's Squid, so each of those round
trips is a round trip to the PoP. A far PoP multiplies its distance by the number of round trips a page needs, and
a page that loads ten resources from new connections pays it again for each.

The handshakes aren't waste: each was put there to solve a problem, and the distance to the PoP is what makes their
price visible. TCP's handshake costs a round trip because, in the standard's words, "the principal
reason for the three-way handshake is to prevent old duplicate connection initiations from causing confusion"
([RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5)). TLS 1.3 kept its handshake to one round
trip and added a zero round-trip mode, which saves a round trip "at the cost of certain security properties"
([RFC 8446 §1.2](https://www.rfc-editor.org/rfc/rfc8446.html#section-1.2)). The distance to the PoP multiplies through
every round trip a connection still makes, which is what Part 2 measures.

`curl` can show where the time goes with `-w` (the `curl` manual, "write-out"):

| Variable | Time from the start until … |
|---|---|
| `time_connect` | the TCP connection is open: the curl manual counts it "from the start until the TCP connect … was completed", so it includes the name lookup |
| `time_appconnect` | the TLS handshake is done |
| `time_total` | the whole answer is in |

### A second tunnel is cheap; moving is one route

A WireGuard tunnel that carries no traffic costs almost nothing: a keepalive every 25 seconds if you set one.
That is by design: WireGuard "tries to be as silent as possible when not being used; it is not a chatty protocol"
([WireGuard: Quick Start](https://www.wireguard.com/quickstart/)). So a
branch can keep a tunnel to a second PoP up all the time, and moving to it is one route change: the default route
goes into the other interface. The new tunnel needs its own host route to `pop2`'s public address through the
broadband, for the same reason as in `sse-pop-fwaas`: its encrypted packets must not be routed into a tunnel.

In this lab you choose the PoP by hand, to see what the choice changes: `pop1` is placed near branch 1 and
`pop2` far from it, a design choice of the lab.

## Part 1: a second tunnel, standing by

```show
title: br1 builds a tunnel to pop2 and leaves it idle
text: Step through the second tunnel coming up while the traffic stays on pop1.
start:
  ports:
    br1:eth2: {text: "default → pop1", tone: ok}
simulate:
  - caption: br1 makes wg-pop2 with pop2's key and address, and a host route to 198.51.100.6 through the broadband.
    ports: {inet:eth4: {text: "+20 ms →", tone: warn}}
  - caption: Its first packet starts a handshake. The initiation waits 20 ms on inet's link to pop2, and the response waits 20 ms leaving pop2.
    send:
      - {path: [br1, inet, pop2], label: "Initiation", color: "#1c7ed6"}
      - {path: [pop2, inet, br1], label: "Response", color: "#1c7ed6", at: 1.2}
  - caption: The tunnel is up, and br1's default route still points at pop1. pc1's traffic doesn't move yet.
    send:
      - {path: [pc1, br1, inet, pop1, inet, web], label: "web request", color: "#e8590c"}
```

**Task 1.** On `br1`, make the second tunnel and its host route, and leave the default route as it is:

```bash on:br1
ip link add wg-pop2 type wireguard
wg set wg-pop2 private-key /etc/wireguard/private.key listen-port 51830 \
  peer ht3+0VmHjV6nqLmMhWHskiu6L/+5atAHBrgR5e9Objc= endpoint 198.51.100.6:51821 allowed-ips 0.0.0.0/0 persistent-keepalive 25
ip addr add 10.250.1.3/31 dev wg-pop2
ip link set wg-pop2 mtu 1420 up
ip route replace 198.51.100.6/32 via 203.0.113.1
```

The same private key serves both tunnels: a WireGuard interface is identified to its peers by its public key, and
`pop2` was given branch 1's. The listening port is new (51830), because `wg-pop1` already has 51820. Ping `pop2`'s
end and read the handshake time:

```bash on:br1
ping -c2 -W1 10.250.1.2 >/dev/null; wg show wg-pop2 latest-handshakes
```

```text
ht3+0VmHjV6nqLmMhWHskiu6L/+5atAHBrgR5e9Objc=	1798097375
```

### What happened

`latest-handshakes` prints each peer's key and the time of its last handshake in seconds since 1970 (`wg(8)`); `0`
would mean none yet. Both tunnels are up now, and `ip route` still says `default dev wg-pop1`: `pop2` waits.

Before you move, measure the near PoP. On `pc1`:

```bash on:pc1
for i in 1 2 3; do curl -s -m10 -o /dev/null -w "connect=%{time_connect} total=%{time_total}\n" https://www.news.example/; done
```

```text
connect=0.004230 total=0.024484
connect=0.001934 total=0.012649
connect=0.001228 total=0.019398
```

A whole HTTPS page through `pop1`, with its TLS inspection, took 12 to 24 ms in our run.

```quiz
question: "br1 now has two tunnels with allowed-ips 0.0.0.0/0. Which one carries pc1's traffic?"
choices:
  - text: "wg-pop1, because br1's default route points at it"
    correct: true
    why: "AllowedIPs says what a tunnel accepts; the routing table decides which interface a packet leaves by."
  - text: "Both, alternately"
    why: "Linux sends each packet by its route; one default route names one interface."
  - text: "wg-pop2, because it was made last"
    why: "Making an interface doesn't change the default route."
```

## Part 2: move the branch, and measure

```show
title: The same page through the far PoP
text: Step through one HTTPS page after branch 1 moves to pop2. Every step is a round trip to pop2.
start:
  ports:
    br1:eth2: {text: "default → pop2", tone: warn}
simulate:
  - caption: pc1 asks for the name www.news.example. The query and its answer cross the tunnel to pop2, which forwards them to the DNS server nearby.
    send:
      - {path: [pc1, br1, inet, pop2, inet, web], label: "DNS query", color: "#e8590c"}
      - {path: [web, inet, pop2, inet, br1, pc1], label: "DNS answer", color: "#c2255c", at: 1.8}
  - caption: pc1 opens TCP to the site's address. pop2 intercepts it, so the handshake is with pop2's Squid.
    send:
      - {path: [pc1, br1, inet, pop2], label: "SYN", color: "#e8590c"}
      - {path: [pop2, inet, br1, pc1], label: "SYN-ACK", color: "#c2255c", at: 1.5}
  - caption: The TLS handshake with pop2's Squid, which signs a certificate for the site with the company's inspection certificate authority (CA).
    send:
      - {path: [pc1, br1, inet, pop2], label: "ClientHello", color: "#e8590c"}
      - {path: [pop2, inet, br1, pc1], label: "ServerHello …", color: "#c2255c", at: 1.5}
  - caption: The request and the page. pop2 fetches the page from the site nearby, so that part adds almost nothing.
    send:
      - {path: [pc1, br1, inet, pop2], label: "GET /", color: "#e8590c"}
      - {path: [pop2, inet, web], label: "GET /", color: "#e8590c", at: 1.2}
      - {path: [web, inet, pop2, inet, br1, pc1], label: "200 OK", color: "#c2255c", at: 2}
```

**Predict.** The tunnel to `pop2` adds about 40 ms to every round trip. How long will the same HTTPS page take
from `pc1`, if it needs the four round trips of the Concepts?

**Task 2.** On `br1`, move the branch to `pop2`:

```bash on:br1
ip route replace default dev wg-pop2
```

Check where the web goes, and time it again. On `pc1`:

```bash on:pc1
curl -s -m5 -D - -o /dev/null http://www.news.example/ | grep Via
ping -c3 192.0.2.11 | tail -1
for i in 1 2 3; do curl -s -m10 -o /dev/null -w "connect=%{time_connect} tls=%{time_appconnect} total=%{time_total}\n" https://www.news.example/; done
```

```text
Via: 1.1 pop2 (squid/6.13)
rtt min/avg/max/mdev = 41.182/41.732/42.114/0.398 ms
connect=0.083663 tls=0.135744 total=0.179622
connect=0.084155 tls=0.135548 total=0.178200
connect=0.082361 tls=0.128696 total=0.171779
```

### What happened

The ping is one round trip through `pop2`: 41.7 ms, the 40 ms of distance plus the rest of the path. Now read the
page timing against it:

| Up to | Took (first run) | Round trips |
|---|---|---|
| the TCP connection open (`connect`), including the DNS lookup | 84 ms | 2: the DNS query, the TCP handshake |
| the TLS handshake done (`tls`) | 136 ms | about 1 more, plus `pop2` signing a certificate |
| the whole page (`total`) | 180 ms | 1 more: the request and the answer |

So the answer to the Predict: about four round trips, 172 to 180 ms in our runs, against 12 to 24 ms through
`pop1`. The distance didn't make anything inside `pop2` slower; it made every exchange wait. That is why, in
this lab, a branch sent to the far PoP feels slow even when nothing is broken.

```quiz
question: "A page needs 10 new HTTPS connections, each like the one above. Roughly how much longer does it take through pop2 than through pop1, if the connections run one after another?"
choices:
  - text: "About 10 × 160 ms, well over a second"
    correct: true
    why: "Each connection pays about four round trips of 40 ms extra. Browsers open connections in parallel and reuse them, which is why real pages fare better, but the cost per round trip stays."
  - text: "About 40 ms, once"
    why: "The distance is paid on every round trip, not once per page."
  - text: "Nothing, because pop2 fetches the page from nearby"
    why: "pop2's fetch is fast; the round trips between pc1 and pop2 are the slow part."
```

## Part 3: Explore: the distance as a lever

```show
title: Branch 1's tunnel packets on the far link
text: "After Task 2: every packet between pc1 and pop2 crosses inet's link to pop2 inside the tunnel. Press Live, then start a run on the Runs tab: each fetch is a burst of tunnel packets."
live: {link: "inet:eth4", filter: "udp port 51821", label: "tunnel", color: "#e8590c"}
```

The **Viewer**'s **Runs** tab has a lever for this lab:

| Lever | What it sets | The command it runs |
|---|---|---|
| **Branch to pop2, one way** | the delay on `inet`'s link to `pop2`, for the tunnel's packets only (0 to 60 ms) | `tc qdisc change dev eth4 parent 1:3 handle 30: netem delay 20ms` |

A run fetches `https://www.news.example/` from `pc1` once a second, ten times, and shows the average **One HTTPS
page** and **TCP connect** times, with a chart of every fetch. **Pin this run** keeps a run, and the next one is
drawn over it.

The lever changes one direction only, from branch 1 to `pop2`; the 20 ms on the way back stays. So a lever value of
0 leaves a 20 ms round trip, and 60 makes it 80 ms.

1. With branch 1 on `pop2` (after Task 2), leave the lever at 20, **▶ Run**, then **Pin this run**.
2. Set it to 0, **▶ Run**. Then 40, and 60.
3. Move the branch back to `pop1` (`ip route replace default dev wg-pop1` on `br1`) and **▶ Run** once more: the
   lever has no effect there.

Write down your numbers. Does the page time grow by about four times what you added to the round trip?
Put the lever back at 20 and the default route on `wg-pop2` before you check the lab.

## Verify

```console
labctl check sse-pop-two-pops
```

## Security lens

- A second tunnel to another PoP is a second place the branch's traffic can go, under the same key. Both PoPs must
  hold the same policy: if `pop2` lags behind `pop1`, moving a branch silently changes what it may reach. Keep the
  policy in one source and push it to every PoP.
- Users who find the far PoP slow look for a way around it (a personal hotspot, a phone). Latency is a security
  property too: a slow control gets bypassed.
- Moving traffic between PoPs also moves where it is logged. Make sure every PoP sends its logs to the same place,
  or an investigation will miss half of a branch's day.

## Further consideration

1. The lab moved the branch by hand. Which signal would you use to move it automatically, and how would you stop it
   from moving back and forth (the `paths` series in `sdwan-overlays` has the same problem)?
2. Some services send each user to the nearest PoP by DNS or anycast instead of a fixed tunnel. What does that
   change for a laptop that travels?
3. Interception makes `pc1`'s TCP and TLS end at the PoP. If the PoP spliced the connection instead (no
   decryption), would the far PoP cost more or fewer round trips? Why?

## Reference

- [wg(8)](https://man7.org/linux/man-pages/man8/wg.8.html): `latest-handshakes`, `listen-port`, `persistent-keepalive` (Part 1)
- [curl manual: write-out variables](https://curl.se/docs/manpage.html#-w): `time_connect`, `time_appconnect`, `time_total` (Concepts, Part 2)
- [RFC 8446 §2](https://www.rfc-editor.org/rfc/rfc8446.html#section-2): the TLS 1.3 handshake, one round trip; §1.2 the zero round-trip mode and its cost (Concepts)
- [RFC 9293 §3.5](https://www.rfc-editor.org/rfc/rfc9293.html#section-3.5): the TCP three-way handshake, and its principal reason (Concepts)
- [WireGuard: Quick Start](https://www.wireguard.com/quickstart/), NAT and Firewall Traversal Persistence: silent when not used (Concepts)
- [tc-netem(8)](https://man7.org/linux/man-pages/man8/tc-netem.8.html) and [tc-prio(8)](https://man7.org/linux/man-pages/man8/tc-prio.8.html): the lab's delay on the tunnel's packets only (Scenario, Part 3)
- Lab runs on Dec 24, 2026: every output above
