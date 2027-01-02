# When the point of presence fails: closed or open

## Introduction

**The problem.** Since `sse-pop-fwaas`, the branch keeps no firewall of its own and depends on the point of
presence (PoP) for every packet. When the PoP goes away, each kind of traffic does one of two things, and the
choice has to be made ahead of time: it **fails closed**, and stops until the PoP is back, or it **fails open**,
and leaves by the branch's own broadband, without the PoP's inspection.

**Where it came from.** This is the cost that `sse-primer`'s candid part puts as "their outage is your outage".
The tool the branch uses to fail open for one class of traffic, Linux policy routing, was made for a problem of
its own, which Concepts gives.

**Where this lab fits.** This is the seventh of the nine `sse-pop` labs, and the second of the two that measure
the design's costs. It starts where `sse-pop-two-pops` ended, with branch 1 sending everything through `pop2`,
and fails that PoP. The next lab, `sse-pop-ztna`, turns from the branches to a user working from home.

## Before you start

- `sse-pop-two-pops`: branch 1's default route goes into its tunnel to `pop2`, and the tunnel to `pop1` is up too.
- `sse-pop-fwaas`: the branch keeps no firewall and no network address translation (NAT) of its own; the point of
  presence (PoP) does both.
- `cyber-firewalls`: nftables sets and `meta mark`.

## Scenario

Branch 1 sends everything through `pop2`. If `pop2` goes away, the branch has a choice to make, ahead of time, for
each kind of traffic:

- **fail closed**: the traffic stops until the PoP is back. Nothing leaves uninspected.
- **fail open**: the traffic leaves by the branch's own broadband, straight to the Internet. Work goes on, without
  the PoP's inspection, logging or firewall.

The office's staff use one Software as a Service (SaaS) application all day, the project tracker at
`saas.example` (`192.0.2.16`). Head office decides: the project tracker fails open; everything else fails closed.
In this lab you build that, fail `pop2`, and watch both happen.

| Address | What it is |
|---|---|
| `192.0.2.16` | `saas.example`, the project tracker |
| `192.0.2.53` | the Domain Name System (DNS) server the branch uses to find it |
| `10.250.1.2` | `pop2`'s end of branch 1's tunnel, the address the branch watches |
| `203.0.113.1` | the broadband provider's router, the branch's own way out |

## Concepts for this lab

### Failing closed is what you get for free

Since `sse-pop-fwaas`, `br1`'s only way out is its default route into a tunnel. If the PoP at the other end is gone,
packets still go into the tunnel and are lost. Nothing else happens: no alarm on the branch, and no traffic leaves
any other way. That is failing closed. It is the safe default for security, and it is what users notice: "the
Internet is down" for the whole office.

### Failing open for one class: mark, then route by the mark

Ordinary routing can't express "this application leaves by the broadband": it looks only at where a packet is
going. Linux's answer is policy routing. Its manual puts the problem plainly: classic routing makes decisions
"based only on the destination address", but sometimes "we want to route packets differently depending not only
on destination addresses but also on other packet fields", so the single routing table is replaced with a
"routing policy database" of rules ([ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html)). The cost
is a second place to look: a route that seems wrong in the main table may be overridden by a rule above it.

Linux can choose a route by more than the destination. Two pieces work together:

| Piece | What it does |
|---|---|
| a **mark** | a number nftables attaches to a packet in the kernel (`meta mark set 0x10`); it never leaves the box |
| an **`ip rule`** | "packets with mark `0x10` look up routing table 10" (`ip rule add fwmark 0x10 lookup 10`) |

Table 10 holds one route, the default route through the broadband. While no rule points at it, it does nothing.
When the rule is there, marked packets leave by the broadband, and every other packet still uses the main table,
the tunnel. Rules are checked in order of their priority number, lowest first (`ip-rule(8)`), so a rule at 100
comes before the main table at 32766.

The traffic class is an nftables **set** of addresses, `fail_open`: the project tracker and the DNS server. The DNS
server must be in it: a laptop that can't look up `saas.example` can't reach it, whatever the route to its address.
Traffic that fails open also needs the branch's NAT again, because the broadband provider won't route the office's
private addresses (Request for Comments (RFC) 1918); so the branch keeps a `masquerade` rule for its broadband interface, which does
nothing while the traffic is in the tunnel. RFC 1918 gives the reason those addresses can't travel: any enterprise
may use them "without any coordination", so they are "only unique within the enterprise", and an enterprise
asking for addresses for its Internet links "will never be assigned" them
([RFC 1918 §3](https://www.rfc-editor.org/rfc/rfc1918.html#section-3)).

### Who decides that the PoP is gone

A WireGuard tunnel has no "down" state you can route on: to the user WireGuard appears stateless (the WireGuard
white paper, §6, on its timers and "stateless" user experience), and its interface stays up whether or not the peer answers. The paper explains why silence proves nothing: WireGuard
sends a keepalive only when it has received data and has nothing to send back, so "when neither side is exchanging
transport data messages, the network link will be silent" ([Donenfeld, WireGuard paper, §6.5](https://www.wireguard.com/papers/wireguard.pdf)).
The paper says only that an idle link is silent; the lesson's own conclusion is that a quiet tunnel and a dead PoP look the same from the interface. So the branch has to watch for itself. The lab gives
`br1` a small watcher, `pop-watch`:

- every second it pings `pop2`'s end of the tunnel;
- after 3 missed answers in a row it adds the `ip rule`: the class fails open, and it logs the moment;
- after 3 answers in a row it deletes the rule: the class is back in the tunnel.

Commercial branch connectors do the same with their own probes; the three-in-a-row rule is the lab's own choice,
so one lost ping doesn't move traffic.

## Part 1: the class that fails open

```show
title: Marking the SaaS class, with the PoP still up
text: Step through br1 marking the project tracker's packets while pop2 is healthy. The mark changes nothing yet.
start:
  ports:
    br1:eth2: {text: "default → pop2", tone: ok}
simulate:
  - caption: pop-watch pings pop2's end of the tunnel every second, and pop2 answers.
    send:
      - {path: [br1, inet, pop2], label: "ping 10.250.1.2", color: "#1c7ed6"}
      - {path: [pop2, inet, br1], label: "reply", color: "#1c7ed6", at: 1.2}
  - caption: pc1 asks for saas.example. br1's prerouting chain sees 192.0.2.16 in the fail_open set and marks the packet 0x10.
    send:
      - {path: [pc1, br1], label: "→ 192.0.2.16", color: "#e8590c"}
    ports: {br1:eth1: {text: "mark 0x10", tone: info}}
  - caption: No rule points marks at table 10 yet, so the packet follows the main table, into the tunnel to pop2.
    send:
      - {path: [br1, inet, pop2, inet, web], label: "→ saas", color: "#e8590c"}
```

**Predict.** After Task 1, which way does `pc1`'s request to `saas.example` leave, while `pop2` is up?

**Task 1.** On `br1`, mark the class, give it its own way out, and start watching `pop2`:

```bash on:br1
nft -f - <<'NFT'
table ip branch
delete table ip branch
table ip branch {
  # the class that fails open: the SaaS application, and the DNS server the branch needs to find it
  set fail_open { type ipv4_addr; elements = { 192.0.2.16, 192.0.2.53 } }
  chain prerouting {
    type filter hook prerouting priority mangle; policy accept;
    iifname "eth1" ip daddr @fail_open meta mark set 0x10
  }
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname "eth2" ip saddr 10.1.0.0/24 masquerade
  }
}
NFT
ip route replace default via 203.0.113.1 table 10
setsid pop-watch 10.250.1.2 0x10 10 </dev/null >/var/log/pop-watch.log 2>&1 &
```

| Line | Meaning |
|---|---|
| `set fail_open { … }` | the class, as destination addresses |
| `iifname "eth1" ip daddr @fail_open meta mark set 0x10` | packets from the office's local area network (LAN) to the class get mark `0x10` |
| `priority mangle` | the chain runs before the routing decision, so the mark is there when the route is chosen |
| `oifname "eth2" … masquerade` | what leaves by the broadband gets the branch's public address |
| `ip route replace default via 203.0.113.1 table 10` | table 10: the branch's own way out |
| `pop-watch 10.250.1.2 0x10 10` | watch `pop2`; when it is gone, send mark `0x10` to table 10 |

`setsid … &` starts the watcher in the background, apart from your shell, so it keeps running when you close the
terminal. Look at what you have:

```bash on:br1
cat /var/log/pop-watch.log; ip rule
```

```text
07:34:44 watching 10.250.1.2: mark 0x10 fails open to table 10
0:	from all lookup local
32766:	from all lookup main
32767:	from all lookup default
```

### What happened

The watcher is running, and there is no rule for the mark: `pop2` answers. So the answer to the Predict: through the
tunnel, as before. The mark is a label, not a route; only an `ip rule` makes it matter.

```quiz
question: "Why is 192.0.2.53 in the fail_open set, when nobody browses to it?"
choices:
  - text: "pc1 must look up saas.example first; without DNS through the broadband, the name can't be found when the PoP is gone"
    correct: true
    why: "The DNS query is a packet like any other. Unmarked, it would go into the dead tunnel."
  - text: "The DNS server is the PoP's"
    why: "It is a server on the Internet side; the PoP only forwards to it."
  - text: "nftables sets need at least two elements"
    why: "A set can hold one element, or none."
```

## Part 2: the PoP goes away

```show
title: "pop2 is lost: one class fails open, the rest fails closed"
text: Step through what br1 does when pop2's provider loses its link.
start:
  ports:
    br1:eth2: {text: "default → pop2", tone: ok}
simulate:
  - caption: pop2's link goes down. Its tunnel looks the same to br1, but nothing comes back.
    links: {inet:eth4: down}
    ports: {inet:eth4: {text: down, tone: bad}}
  - caption: pop-watch's pings go unanswered. After the third miss it adds the rule fwmark 0x10 lookup 10.
    send:
      - {path: [br1, inet, pop2], label: "ping", color: "#1c7ed6", drop: "link down"}
    ports: {br1:eth2: {text: "0x10 → broadband", tone: warn}}
  - caption: pc1's request to the project tracker is marked, follows table 10 out of the broadband, and gets the branch's public address.
    send:
      - {path: [pc1, br1, inet, web], label: "→ saas", color: "#e8590c"}
      - {path: [web, inet, br1, pc1], label: "200 OK", color: "#c2255c", at: 1.5}
  - caption: pc1's request to the news site is not in the class. It goes into the tunnel, and is lost.
    send:
      - {path: [pc1, br1, inet, pop2], label: "→ news", color: "#e8590c", drop: "link down"}
```

**Predict.** When `pop2` goes away, what will `pc1` get from `saas.example`, and from `www.news.example`? Who will
see the project tracker's request?

**Task 2.** On `inet`, stand in for `pop2`'s provider losing its link:

```on:inet
configure terminal
interface eth4
 shutdown
end
```

Wait about five seconds, then look at the watcher on `br1`:

```bash on:br1
cat /var/log/pop-watch.log; ip rule
```

```text
07:34:44 watching 10.250.1.2: mark 0x10 fails open to table 10
07:34:49 10.250.1.2 missed 3 probes: mark 0x10 fails open (local breakout)
0:	from all lookup local
100:	from all fwmark 0x10 lookup 10
32766:	from all lookup main
32767:	from all lookup default
```

Try both sites from `pc1`:

```bash on:pc1
curl -s -m5 -w ' saas=%{http_code}' http://saas.example/; echo
curl -s -m5 -o /dev/null -w ' news=%{http_code}' http://www.news.example/; echo
```

```text
saas.example: the team's project tracker
 saas=200
 news=000
```

And on `web`, the site's own log (`tail -1 /var/log/nginx/sites.log`):

```text
203.0.113.2 saas.example "GET / HTTP/1.1" 200 41
```

### What happened

Five seconds after the watcher started missing answers, the rule appeared at priority 100, and the class failed
open: the project tracker answered (`saas=200`), and the news site didn't (`news=000`, `curl`'s code for "no answer
at all"). The answer to the Predict's last question is in the web server's log: the request came from
`203.0.113.2`, branch 1's own broadband address. Until now the site saw `pop2`'s address. Nobody inspected,
logged or filtered that request on the way. That is the cost of failing open, and why the class is small and
chosen ahead of time.

```quiz
question: "pop2 has been gone for a minute. A user at branch 1 opens a bank's web site. What happens?"
choices:
  - text: "Nothing loads: the bank isn't in the fail_open class, so its packets still go into the dead tunnel"
    correct: true
    why: "Only marked packets use table 10. Everything else follows the main table's default route, the tunnel."
  - text: "It loads through the broadband, uninspected"
    why: "Only the fail_open class leaves by the broadband."
  - text: "br1 moves everything to pop1"
    why: "Nothing in this lab moves the default route; pop-watch only adds the rule for the mark. Moving to the other PoP is Further consideration 1."
```

## Part 3: Explore: the PoP comes back

```show
title: pop2 answers again, and the class goes back in the tunnel
text: Step through br1 noticing pop2 is back.
start:
  links: {inet:eth4: down}
  ports:
    br1:eth2: {text: "0x10 → broadband", tone: warn}
simulate:
  - caption: pop2's link comes back up.
    links: {inet:eth4: up}
    ports: {inet:eth4: null}
  - caption: pop-watch's pings are answered. After three answers in a row it deletes the rule.
    send:
      - {path: [br1, inet, pop2], label: "ping", color: "#1c7ed6"}
      - {path: [pop2, inet, br1], label: "reply", color: "#1c7ed6", at: 1.2}
    ports: {br1:eth2: {text: "default → pop2", tone: ok}}
  - caption: The project tracker's packets are still marked, but no rule sends them to table 10. They go through pop2 again.
    send:
      - {path: [pc1, br1, inet, pop2, inet, web], label: "→ saas", color: "#e8590c"}
```

Bring `pop2` back on `inet`:

```on:inet
configure terminal
interface eth4
 no shutdown
end
```

After a few seconds, on `br1` and then `pc1`:

```bash on:br1
cat /var/log/pop-watch.log; ip rule
```

```text
07:34:44 watching 10.250.1.2: mark 0x10 fails open to table 10
07:34:49 10.250.1.2 missed 3 probes: mark 0x10 fails open (local breakout)
07:35:03 10.250.1.2 answers again: mark 0x10 back in the tunnel
0:	from all lookup local
32766:	from all lookup main
32767:	from all lookup default
```

```bash on:pc1
curl -s -m5 -D - -o /dev/null http://www.news.example/ | grep Via
```

```text
Via: 1.1 pop2 (squid/6.13)
```

`web`'s log shows the project tracker's next request from `pop2` again:

```text
198.51.100.6 saas.example "GET / HTTP/1.1" 200 41
```

Everything is back through the PoP, without anyone touching `br1`. The lab's checks look for the failure itself,
so run them with `pop2` down: shut `eth4` on `inet` again before you check.

## Verify

```console
labctl check sse-pop-pop-outage
```

## Security lens

- Failing open is a hole you make on purpose. Keep the class small, write it down, and have the branch raise an
  alarm when it happens: the log line in this lab would go to the company's log collector, not a file on the
  router.
- While the class is open, the branch's own NAT and broadband face the Internet directly. A branch that will ever
  fail open needs at least a stateful firewall of its own for that path; this lab's branch has none.
- An attacker who can block the branch's pings to the PoP (on the broadband path) can push the class out of
  inspection. A watcher that probes through the tunnel, as this one does, at least needs the tunnel itself to fail.
- Choose fail-open classes by harm, not by noise: a till that can't take card payments costs money every minute;
  an uninspected download can cost much more.

## Further consideration

1. Branch 1 still has a healthy tunnel to `pop1`. Change `pop-watch`'s idea: instead of failing open, what would
   moving the default route to `wg-pop1` take, and which classes would you still let fail open if both PoPs were
   gone?
2. The class is a list of addresses. A SaaS application often uses many addresses that change. What would you use
   instead, and who would keep it current?
3. Should a branch fail open for voice calls? For card payments? For the security cameras' uploads? Give a reason
   for each.

## Reference

- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): why policy routing exists and the routing policy database; rules, `fwmark`, priorities and the default rules 0, 32766 and 32767 (Concepts, Part 1)
- [nftables wiki: sets](https://wiki.nftables.org/wiki-nftables/index.php/Sets) and [setting packet metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Setting_packet_metainformation): `meta mark set` (Task 1)
- [nftables wiki: netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): `prerouting` and the `mangle` priority run before routing (Task 1)
- J. A. Donenfeld, [*WireGuard: Next Generation Kernel Network Tunnel*](https://www.wireguard.com/papers/wireguard.pdf) (Network and Distributed System Security Symposium, 2017; draft revision of June 1, 2020), §6, timers and the stateless user experience: WireGuard appears stateless to the user, so the interface has no "down"; §6.5 passive keepalive, a silent link when neither side sends (Concepts)
- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html): private addresses aren't routed on the Internet, so the broadband path needs NAT; §3 why they are unique only within an enterprise (Concepts)
- [curl manual: `http_code`](https://curl.se/docs/manpage.html#-w): `000` when no response was received (Part 2)
- [FRR: interface `shutdown`](https://docs.frrouting.org/en/latest/zebra.html#interface-commands) (Task 2)
- Lab runs on Dec 24, 2026: every output above
