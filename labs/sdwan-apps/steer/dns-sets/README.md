# Steering by name: sets filled from DNS answers

## Introduction

**Where the series is.** `apps-primer` compared the ways an edge tells applications apart, and
`apps-steer-dscp` built the first one on `br1`: a mark that the phones set. Software as a Service (SaaS) apps
carry no such mark, and the lab's SaaS providers publish names, not addresses.

**What this lab does.** Every laptop at the branch looks names up through `br1`'s own resolver, so the edge
sees each Domain Name System (DNS) answer and can keep the addresses it holds in an nftables set, one that
forgets each address after a while. The hard part is the timing: an answer's time to live (TTL) and the set's
timeout are two clocks that nobody links.

**Where it came from.** The DNS was designed with local caching and with the source of the data deciding the
caching trade-off, which is why the provider sets the TTL (Request for Comments (RFC) 1034 §2.2, November
1987). `apps-primer`, in its section on addresses learned from DNS, tells that story.

**Where this lab fits.** It is the second of six labs in the `apps-steer` series of `sdwan-apps`, after
`apps-steer-dscp`. The class it builds is the one `apps-steer-sni` adds names to and `apps-steer-breakout`
sends out of the branch.

## Before you start

- `apps-steer-dscp`: the `steer` table on `br1`, its classify and restore chains, and a table per class.
- `apps-primer`, the section on addresses learned from the Domain Name System (DNS): how a resolver on the edge can learn a SaaS
  app's addresses, and the four ways it misses.
- `basics-dns`, in `basics`: what a DNS answer and its time to live (TTL) are.

## Scenario

Calls now stay on the private line. The next complaint is about the company's Software as a Service (SaaS)
apps: the video app `video.example` and the payroll app `payroll.example` are slow from the branch, because
every connection to them goes to head office first. The network team wants SaaS in its own class, so that it
can be sent another way (in `apps-steer-breakout`, straight out of the branch).

The SaaS providers don't publish a fixed list of addresses, only names. But every laptop at the branch asks
`br1` for names: `br1` runs dnsmasq, the branch's resolver, on `10.1.0.1`. So `br1` sees every answer, and
can remember which addresses belong to which names.

| Name | Address | What |
|---|---|---|
| `video.example` | `192.0.2.10` | SaaS: video calls and meetings |
| `payroll.example` | `192.0.2.18` | SaaS: payroll |
| `docs.example` | `192.0.2.26` | SaaS: documents |
| `news.example` | `192.0.2.53` | a news site: not SaaS, stays on the way through head office |

The lab's DNS server, `web` (`192.0.2.53`), answers for these names with a TTL of 300 seconds, as many SaaS
names are published. `pc1`'s user opens all four sites every few seconds.

## Concepts for this lab

### A set with a timeout

An nftables **set** is a named list of values a rule can match in one step: `ip daddr @saas_v4` is true if
the destination is any address in the set `saas_v4`. A set declared with the `timeout` flag keeps a timer per
element; `nft(8)` defines `timeout` as the "time an element stays in the set". When it runs out, the element
is gone and the rule stops matching that address.

Why expire anything? Because the addresses come from DNS answers, and DNS answers are only ever loans.

The manual is also candid about the bookkeeping: a timed-out element "stays around until it is removed by the
garbage collector", and with too large a garbage-collection interval a set can refuse new elements "even if
all elements timed out" ([nft(8)](https://www.netfilter.org/projects/nftables/manpage.html), "Sets").

A timeout
is the set's way of forgetting addresses a provider has stopped using, at the cost of sometimes forgetting
one that is still in use, which Part 3 shows.

| In the declaration | Meaning |
|---|---|
| `type ipv4_addr` | the elements are Internet Protocol (IP) version 4 addresses |
| `flags timeout` | elements can expire (implied by a default `timeout`) |
| `timeout 10m` | each element added without its own timeout stays 10 minutes |

### dnsmasq's `--nftset`, and this lab's stand-in

The dnsmasq manual describes `--nftset` as "similar to the --ipset option, but accepts one or more nftables
sets to add IP addresses into", and adds: "These sets must already exist." Its form is
`--nftset=/<domain>[/<domain>...]/[4|6]#<family>#<table>#<set>`. The `4#` keeps the line to IPv4 answers,
because a set holds one family. A domain matches itself and every name under it, as in dnsmasq's other
options, so `/video.example/` also catches `eu.video.example`.

The dnsmasq in this lab's router image is built without that option. `dnsmasq --version` lists what was
compiled in (`no-` marks a feature left out, such as DNS Security Extensions (DNSSEC)):

```text
Dnsmasq version 2.90  Copyright (c) 2000-2024 Simon Kelley
Compile time options: IPv6 GNU-getopt no-DBus no-UBus no-i18n no-IDN DHCP DHCPv6 no-Lua TFTP no-conntrack ipset no-nftset auth no-cryptohash no-DNSSEC loop-detect inotify dumpfile
```

`no-nftset`. So `br1` has a small helper, `dns-sets`, that does the same job from dnsmasq's query log
(`log-queries`, which the manual says will "log the results of DNS queries handled by dnsmasq"). It reads
lines in exactly the `--nftset` form from `/etc/dns-sets.conf`, and it behaves as dnsmasq's own option does
in a build that has it. A trial for this lab ran Debian 13's dnsmasq 2.91, built with `nftset`, and
recorded two facts the helper copies:

1. dnsmasq adds an address when the answer comes from the upstream server (its log says `reply`), and logs
   `nftset add 4 inet steer saas_v4 192.0.2.10 video.example`.
2. It adds nothing when it answers from its own cache (`cached`), however many times the name is asked for.

`cat /usr/local/bin/dns-sets` shows the whole helper; it is about 90 lines of Python.

### IPv4 only, and a laptop with IPv6

Every set in this series is IPv4 (`type ipv4_addr`, and `4#` in the line). The lab's network has no IPv6, so
nothing is missed here. On a branch with IPv6, a dual-stack laptop (one with both IPv4 and IPv6) asks for both an IPv6 address (an AAAA
record) and an IPv4 one (A). The method it uses is called Happy Eyeballs. The laptop sends the AAAA query first and
connects as soon as an answer allows. It starts the next attempt after a "Connection Attempt Delay", 250
milliseconds being "One recommended value", so IPv6 usually wins when it works (RFC 8305
§3 and §5).

That connection's destination is an IPv6 address no
IPv4 set holds: the flow is unclassified and takes the default way, and nothing reports it.

Steering by name on
such a branch needs a second line in the same form with `6#` and an `ipv6_addr` set, and a rule that matches
`ip6 daddr @saas_v6`.

### Two clocks: the TTL and the set's timeout

The TTL belongs to the provider by design: it says how long anyone may keep the answer, and the zone's
administrator assigns it (RFC 1034 §3.6). dnsmasq caches the answer for that long.

The set's timeout belongs to you. The dnsmasq manual doesn't tie one to the other, and the trial
showed they are independent: an element went after its set's 20 seconds while dnsmasq still answered from
its cache with a TTL of 278. From that moment the laptop gets the right address, the set doesn't have it,
and the flow is classified as default. Nothing logs an error. Part 3 shows it and fixes it.

## Part 1: a set filled from DNS answers

```show
title: A DNS answer becomes a set element
text: Step through pc1 looking up video.example and br1 remembering the answer.
simulate:
  - caption: pc1 asks its resolver, dnsmasq on br1, for video.example. dnsmasq has no answer in its cache and asks the lab's DNS server through head office.
    send:
      - {path: [pc1, br1, inet, web], label: "A? video.example", color: "#1971c2"}
  - caption: The answer, 192.0.2.10 with a TTL of 300, comes back. dnsmasq logs "reply video.example is 192.0.2.10", caches it and passes it to pc1.
    send:
      - {path: [web, inet, br1, pc1], label: "192.0.2.10 · TTL 300", color: "#1971c2"}
  - caption: dns-sets reads the reply line, finds video.example in its list, and adds 192.0.2.10 to saas_v4 for the set's 10 minutes.
    ports: {br1:eth1: {text: "saas_v4 += 192.0.2.10", tone: ok}}
```

**Predict.** `docs.example` is in the list too. Will its address appear in the set?

**Task 1.** On `br1`, make the set, tell `dns-sets` which names fill it, start it, and empty dnsmasq's cache
so that the next lookups go upstream:

```bash on:br1
nft add set inet steer saas_v4 '{ type ipv4_addr; flags timeout; timeout 10m; }'
echo 'nftset=/video.example/payroll.example/docs.example/4#inet#steer#saas_v4' > /etc/dns-sets.conf
dns-sets start
kill -HUP $(pidof dnsmasq)
```

| Command | Meaning |
|---|---|
| `nft add set inet steer saas_v4 '{ … }'` | a set named `saas_v4` in the `steer` table, IPv4 addresses, 10-minute timeout |
| `nftset=/…/4#inet#steer#saas_v4` | IPv4 answers for these three domains go into that set |
| `dns-sets start` | follow `/var/log/dnsmasq.log` from now on |
| `kill -HUP $(pidof dnsmasq)` | the manual: on SIGHUP dnsmasq "clears its cache" (it doesn't re-read its main configuration) |

Wait a few seconds for `pc1` to open its sites, then look:

```bash on:br1
nft list set inet steer saas_v4
cat /var/log/dns-sets.log
```

```text
table inet steer {
	set saas_v4 {
		type ipv4_addr
		timeout 10m
		elements = { 192.0.2.10 expires 9m53s139ms, 192.0.2.18 expires 9m53s345ms }
	}
}
07:11:48 started
07:11:52 nftset add 4 inet steer saas_v4 192.0.2.10 video.example
07:11:52 nftset add 4 inet steer saas_v4 192.0.2.18 payroll.example
```

### What happened

Two addresses, each with its own countdown. `docs.example` is missing, which answers the Predict: the set
learns only from lookups that `br1` answers, and `pc1`'s browser looks `docs.example` up with a DNS over
HTTPS (DoH) resolver of its own. DoH sends the question inside Hypertext Transfer Protocol Secure (HTTPS), so `br1`
never sees it. `apps-steer-sni` catches it another way. `news.example` is
missing on purpose: it isn't in the list.

```quiz
question: "A laptop at the branch uses DNS over HTTPS to a public resolver for every name. What does saas_v4 learn from its lookups?"
choices:
  - text: "Nothing: its lookups never reach dnsmasq on br1"
    correct: true
    why: "The set fills only from answers br1's resolver handles. A managed laptop's DNS settings are part of the steering design for that reason."
  - text: "The same addresses, because dns-sets reads every DNS packet"
    why: "dns-sets reads dnsmasq's log, and DoH is encrypted HTTPS to another server; br1 can't read its answers either way."
  - text: "Only the names that are in /etc/dns-sets.conf"
    why: "The list decides which answers are kept, but this laptop's answers never arrive to be checked."
```

## Part 2: a class for the set

```show
title: The first packet's destination names the class
text: Step through a new connection to video.example being classified by the set.
simulate:
  - caption: pc1 opens a connection to 192.0.2.10. The first packet's destination is in saas_v4, so the classify chain marks the new flow 0x20, the SaaS class.
    ports: {br1:eth1: {text: "ct mark 0x20", tone: ok}}
    send:
      - {from: pc1, to: br1, label: "SYN → 192.0.2.10", color: "#2b8a3e"}
  - caption: Mark 0x20 is looked up in table 200, which for now sends the class into wgi, the tunnel over the Internet. It still leaves through head office.
    send:
      - {path: [br1, inet, hq, inet, video], label: "SaaS · wgi", color: "#2b8a3e"}
  - caption: news.example isn't in the set. Its flows get no mark and follow the main table, through either tunnel.
    send:
      - {path: [pc1, br1, mpls, hq, inet, web], label: "news · default", color: "#868e96"}
```

**Task 2.** On `br1`, classify new flows from the staff Local Area Network (LAN) to an address in the set, and give the class its
table:

```bash on:br1
nft add rule inet steer classify iifname "eth1" ct state new ip daddr @saas_v4 ct mark set 0x20 counter
ip route replace default dev wgi table 200
ip rule add fwmark 0x20 table 200 priority 200
```

`ct state new` matches only the first packet of a flow. The decision is made once; the restore chain from
`apps-steer-dscp` copies it onto every later packet. After a few seconds:

```bash on:br1
conntrack -L -p tcp -d 192.0.2.10 --dport 443
ip route get 192.0.2.10 from 10.1.0.10 iif eth1 mark 0x20
```

```text
tcp      6 117 TIME_WAIT src=10.1.0.10 dst=192.0.2.10 sport=43280 dport=443 src=192.0.2.10 dst=10.1.0.10 sport=443 dport=43280 [ASSURED] mark=32 use=1
tcp      6 112 TIME_WAIT src=10.1.0.10 dst=192.0.2.10 sport=43250 dport=443 src=192.0.2.10 dst=10.1.0.10 sport=443 dport=43250 [ASSURED] mark=32 use=1
192.0.2.10 from 10.1.0.10 dev wgi table 200 mark 0x20
    cache iif eth1
```

### What happened

`mark=32` is `0x20`: the video app's connections are the SaaS class, and the class goes into `wgi`. The
entries from before the rule existed still say `mark=0`; they are the flows that were already open. Nothing
about the app changed: no port, no mark of its own. The edge recognized it by the address its own resolver
handed out a moment earlier.

```quiz
question: "Why does the SaaS rule say ct state new, when the DSCP rule in apps-steer-dscp didn't?"
choices:
  - text: "A set's contents change over time, so the flow is judged once, when it starts, and keeps that decision"
    correct: true
    why: "If the address left the set in the middle of a connection, a per-packet rule would drop the class and move the flow halfway. ct state new decides once; restore keeps it."
  - text: "nftables can only look up a set on the first packet"
    why: "A set lookup works on any packet. The choice is about when the decision should be made."
  - text: "So the rule doesn't match the replies"
    why: "The rule already matches only packets from eth1; replies come from the tunnels."
```

## Part 3: watch an entry time out

```show
title: The cache answers, the set forgets
text: Step through the gap between a set element expiring and dnsmasq asking upstream again.
simulate:
  - caption: The set's element for 192.0.2.10 runs out (here you remove it by hand to see it at once). dnsmasq still has the answer cached for up to 300 seconds.
    ports: {br1:eth1: {text: "saas_v4: no 192.0.2.10", tone: warn}}
  - caption: pc1 asks for video.example again. dnsmasq answers from its cache ("cached"), so dns-sets has nothing to add.
    send:
      - {path: [pc1, br1, pc1], label: "cached: 192.0.2.10", color: "#1971c2"}
  - caption: pc1 connects to the right address, but the address isn't in the set. The flow gets no mark and goes the default way.
    send:
      - {path: [pc1, br1, mpls, hq, inet, video], label: "video · default", color: "#c92a2a"}
```

**Predict.** You remove `192.0.2.10` from the set. `pc1` keeps opening the video app every few seconds.
When will the address be back?

Try it on `br1`:

```bash on:br1
nft delete element inet steer saas_v4 { 192.0.2.10 }
sleep 12
nft list set inet steer saas_v4
grep video.example /var/log/dnsmasq.log | tail -2
```

```text
table inet steer {
	set saas_v4 {
		type ipv4_addr
		timeout 10m
		elements = { 192.0.2.18 expires 9m31s566ms }
	}
}
Dec 24 07:12:18 dnsmasq[192]: query[A] video.example from 10.1.0.10
Dec 24 07:12:18 dnsmasq[192]: cached video.example is 192.0.2.10
```

The laptop was answered, from the cache, and the set stayed without the address. It comes back only when
dnsmasq's cached answer runs out and the next lookup goes upstream: up to the TTL, five minutes here, of
video traffic in the wrong class. The same gap opens without your help whenever a set's timeout is shorter
than the time dnsmasq may answer from its cache.

**Task 3.** Cap dnsmasq's cache at 60 seconds, so that for a name in use it asks upstream, and the set is
filled again, at least once a minute. Then restart dnsmasq: it doesn't re-read its configuration on SIGHUP.

```bash on:br1
echo 'max-cache-ttl=60' >> /etc/dnsmasq-br1.conf
pkill -x dnsmasq; for i in $(seq 50); do pgrep -x dnsmasq >/dev/null || break; sleep 0.2; done
dnsmasq --conf-file=/etc/dnsmasq-br1.conf
```

The `for` loop waits, for up to 10 seconds, until the old `dnsmasq` has exited, so the new one does not start while the old one still holds its port or socket.

The manual's line for it: `--max-cache-ttl` "set a maximum TTL value for entries in the cache". Look from
the laptop:

```bash on:pc1
dig +noall +answer video.example
```

```text
video.example.		51	IN	A	192.0.2.10
```

### What happened

A cached answer now carries at most 60: dnsmasq hands out the time left in its cache. Not every answer does.
A run of this lab emptied the cache with `kill -HUP` and asked `br1`'s dnsmasq twice: the first answer, fresh
from upstream, still said `300`; the one a second later, from the cache, said `59`.

`--max-cache-ttl` limits
how long dnsmasq itself keeps an answer. The TTL it passes to clients is limited by another option, the
manual's `--max-ttl`, "a maximum TTL value that will be handed out to clients".

So a laptop that keeps answers
itself may hold this address for the full 300 seconds without asking `br1` again, which is fine here: it
doesn't need the set to be filled, only the set to still have the address, and 10 minutes is longer than
both.

The rule to keep: **the set's timeout must be longer than the longest time the resolver, or a laptop, can answer from its
cache**: 10 minutes against 60 and 300 seconds here. A gap can still last up to 60 seconds after an element expires, which is
why the timeout is the longer of the two.

And the answer to the Predict: the address came back as soon as
dnsmasq asked upstream, here when you restarted it with an empty cache.

One more thing the trial showed: adding an address that is already in the set doesn't restart its timer. An
element expires 10 minutes after it was first added, however often it is seen in between; the next answer
from upstream after that puts it back. Part 4 closes that last gap.

```quiz
question: "A provider lowers its TTL from 300 to 30 seconds before moving its servers. With this lab's settings, how soon after the move does saas_v4 hold the new address?"
choices:
  - text: "As soon as a laptop's next lookup goes upstream: within about 30 seconds of the move"
    correct: true
    why: "dnsmasq keeps the answer for the shorter of the TTL (30 s) and max-cache-ttl (60 s), then asks upstream, and that reply adds the new address. The old one stays until its own timeout ends."
  - text: "After 10 minutes, when the old address expires"
    why: "The old element's timer doesn't block the new address; the new one is added at the next upstream reply. Both are in the set for a while."
  - text: "Never, until dns-sets is restarted"
    why: "dns-sets reacts to every reply line, whatever address it carries."
```

## Part 4: refresh the set from the traffic

Every 10 minutes, `192.0.2.10` expires while the video app is in use, and the app's new connections go the
default way until dnsmasq's cached answer runs out and the next upstream reply puts the address back: up to
60 seconds, every 10 minutes.

The set learns from DNS, but it could also learn from the traffic it
classifies. nftables can change a set from the packet path: `nft(8)`'s set statement, `update @set { … }`,
"is used to dynamically add or update elements in a set". A trial run of this lab (nftables 1.0.9) measured
what update does to an element that is already there: it starts its timer again.

A
packet to an address in the set is proof the address is still in use, so a rule that refreshes the
element on every such packet keeps it as long as anyone uses it.

First see the problem. On `br1`, the set twice, 15 seconds apart, while `pc1` uses both apps:

```bash on:br1
nft list set inet steer saas_v4; sleep 15; nft list set inet steer saas_v4
```

```text
table inet steer {
	set saas_v4 {
		type ipv4_addr
		timeout 10m
		elements = { 192.0.2.10 expires 6m39s373ms, 192.0.2.18 expires 6m39s378ms }
	}
}
table inet steer {
	set saas_v4 {
		type ipv4_addr
		timeout 10m
		elements = { 192.0.2.10 expires 6m24s364ms, 192.0.2.18 expires 6m24s369ms }
	}
}
```

The apps are in use, and both elements still count down: 15 seconds less.

```show
title: Traffic keeps the element alive
text: Step through a refresh rule restarting 192.0.2.10's timer.
simulate:
  - caption: pc1 opens the video app. Its packets to 192.0.2.10 pass the classify chain on br1.
    send:
      - {from: pc1, to: br1, label: "→ 192.0.2.10", color: "#2b8a3e"}
  - caption: The new rule matches an address that is in saas_v4 and starts its timer again, at the set's 10 minutes.
    ports: {br1:eth1: {text: "update @saas_v4", tone: ok}}
  - caption: While the app is in use, the element never runs out. When nobody has used it for 10 minutes, it expires, and the next upstream reply adds it again.
    ports: {br1:eth1: {text: "expires 9m5xs", tone: ok}}
```

**Predict.** Why match only addresses that are already in the set, instead of updating the set from every
packet that leaves for the Internet?

**Task 4.** On `br1`, refresh `saas_v4` from the staff LAN's traffic to addresses already in it:

```bash on:br1
nft add rule inet steer classify iifname "eth1" ip daddr @saas_v4 update @saas_v4 '{ ip daddr }'
```

| Part | Meaning |
|---|---|
| `iifname "eth1" ip daddr @saas_v4` | a packet from the staff LAN to an address the set already holds |
| `update @saas_v4 '{ ip daddr }'` | put that destination in the set again: its timer starts over at the set's `timeout 10m` |

After a few seconds:

```bash on:br1
nft list set inet steer saas_v4
```

```text
table inet steer {
	set saas_v4 {
		type ipv4_addr
		size 65535
		timeout 10m
		elements = { 192.0.2.10 expires 9m58s868ms, 192.0.2.18 expires 9m58s878ms }
	}
}
```

And 20 seconds later, with the new rule in the chain:

```bash on:br1
nft list chain inet steer classify
sleep 20; nft list set inet steer saas_v4
```

```text
table inet steer {
	chain classify {
		type filter hook prerouting priority mangle; policy accept;
		iifname { "eth1", "eth5" } ip dscp ef ct mark set 0x00000010 counter packets 13706 bytes 2578408
		iifname "eth1" ct state new ip daddr @saas_v4 ct mark set 0x00000020 counter packets 96 bytes 5760
		iifname "eth1" ip daddr @saas_v4 update @saas_v4 { ip daddr }
	}
}
table inet steer {
	set saas_v4 {
		type ipv4_addr
		size 65535
		timeout 10m
		elements = { 192.0.2.10 expires 9m55s451ms, 192.0.2.18 expires 9m55s462ms }
	}
}
```

### What happened

Both elements went back to almost 10 minutes and stay there: each packet `pc1` sends to an app restarts its
timer, so a few seconds after the last packet is all they ever lose while the app is in use. The set listing
gained `size 65535`: nft gave the set a maximum size when the rule that writes to it was added.

The update rule has no counter and changes no mark; it only keeps the set fresh. The classify rule above it
still marks only `ct state new`, so a connection keeps the class it started with.

The answer to the Predict: updating from every packet to the Internet would put any address in the set, and
the set is the SaaS class, a policy. Only an address that a DNS answer put there first is refreshed; the
traffic can keep a decision alive, never make one.

## Part 5 — Explore: two clocks, one lever each

Open the **Viewer** and its **Runs** tab. The levers are:

| Lever | What it sets | The command it runs |
|---|---|---|
| **dnsmasq's cache cap** | `max-cache-ttl=60`, or no cap (the names' own 300 s); dnsmasq restarts either way, with an empty cache | `echo 'max-cache-ttl=60' >> /etc/dnsmasq-br1.conf` and the restart from Task 3, on `br1` |
| **192.0.2.10's timeout in the set** | the video app's element, put back with a timeout of its own, 10 to 600 seconds | `nft add element inet steer saas_v4 '{ 192.0.2.10 timeout 30s }'` on `br1` |

**▶ Run** looks every 3 seconds for 90 seconds at whether `192.0.2.10` is in `saas_v4`, and at the newest
conntrack entry of `pc1`'s video connections: SaaS (`mark=32`) or default. **Reset** puts back the finished
design: the cap, and the set's 10 minutes.

```show
title: The two clocks on the Runs tab
text: Step through what each lever changes.
simulate:
  - caption: The timeout lever sets how long 192.0.2.10 stays in the set after it is put back. When it runs out, new video connections are default.
    ports: {br1:eth1: {text: "timeout lever", tone: warn}}
  - caption: The cache lever sets how long dnsmasq answers from its cache before it asks upstream, which is when dns-sets adds the address again.
    send:
      - {path: [br1, inet, web], label: "A? video.example", color: "#1971c2"}
```

**Predict, then run:** with a timeout of 20 s and the cap on, how long are new video connections in the
wrong class? With the cap off? Then think about Task 4's rule: with it in place, what should the timeout
lever change at all? Run it and see.

## Summary

- An nftables set with a timeout holds the addresses that belong to the SaaS names, and forgets each one when its time is up.
- You filled the set from the answers the branch's own resolver gets. A lookup that goes elsewhere, such as the browser's DNS over HTTPS lookup of the documents app, teaches it nothing.
- A new flow to an address in the set got the SaaS class on its first packet and kept it for the life of the connection.
- Two clocks run independently: the provider's TTL decides how long an answer may be cached, and the set's timeout decides how long the element stays.
- An answer from the cache adds nothing to the set, so an element can be missing while laptops still get the right address, and nothing logs an error.
- The rule that prevents most of it: keep the set's timeout longer than the longest time the resolver, or a laptop, can answer from its cache.
- Adding an address again doesn't restart its timer. An update rule in the packet path does, for addresses a DNS answer put there first.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Set | A named list of values that a rule can match in one step | A set with a timeout |
| Element | One value in a set, here one address | A set with a timeout |
| Set's timeout | How long an element stays in the set; you choose it | A set with a timeout |
| TTL (time to live) | How long anyone may keep a DNS answer; the zone's administrator assigns it | Two clocks: the TTL and the set's timeout |
| Cached answer | An answer dnsmasq gives from its own memory without asking upstream; it adds nothing to the set | dnsmasq's --nftset, and this lab's stand-in |
| Cache cap | The longest time dnsmasq may keep an entry in its own cache | Part 3: watch an entry time out |
| DNS over HTTPS (DoH) | DNS lookups sent inside HTTPS to another resolver, which the edge can't read | Part 1: a set filled from DNS answers |
| Update rule | A rule that restarts an element's timer when a packet to that address passes | Part 4: refresh the set from the traffic |

## Verify

```console
labctl check apps-steer-dns-sets
```

## Security lens

- The set believes the resolver. If anything can make `br1`'s dnsmasq accept a forged answer, it can put any
  address into the SaaS class. In service, the resolver validates answers (DNSSEC) where the names are signed,
  and asks only the servers it is configured to ask.
- `/var/log/dnsmasq.log` records every name every laptop looks up. That is a record of what each person
  visited. `apps-primer` covers data minimization: keep the query log only as long as steering and
  troubleshooting need it, or log only the names that are in a list.
- A shared address (a content delivery network) puts every site on it into the class. Steering is about
  paths, so the cost is a path, not access; but never use a DNS-learned set to allow traffic through a
  firewall that would otherwise block it.

## Further consideration

1. The set's addresses outlive the reason they were added. What would you have to keep, besides the
   address, to say later which name put it there?
2. Some apps look names up through their own resolver, built in. How would you find out, from `br1`, that a
   laptop's connections go to addresses it never asked `br1` for?

## Reference

- [dnsmasq(8)](https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html): `--nftset`, `--log-queries`, `--max-cache-ttl`, SIGHUP clears the cache (Concepts, Tasks 1 and 3)
- [nft(8)](https://www.netfilter.org/projects/nftables/manpage.html): sets, the `timeout` flag, garbage collection of timed-out elements, `ct state` (Concepts, Task 2)
- [nftables wiki: Element timeouts](https://wiki.nftables.org/wiki-nftables/index.php/Element_timeouts): sets whose elements expire (Concepts)
- [RFC 1035 §3.2.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-3.2.1): a resource record's TTL (Concepts)
- [RFC 1034](https://www.rfc-editor.org/rfc/rfc1034.html): Domain Concepts and Facilities (Mockapetris, November 1987), §2.2 (the source of the data controls the caching trade-off), §3.6 (the TTL set by the zone's administrator) (Introduction, Concepts)
- [RFC 8484](https://www.rfc-editor.org/rfc/rfc8484.html): DNS over HTTPS (Part 1)
- [RFC 8305 §3, §5](https://www.rfc-editor.org/rfc/rfc8305.html#section-3): Happy Eyeballs, the AAAA query first and the Connection Attempt Delay (Concepts)
- Trial T5, Dec 24: Debian 13's dnsmasq 2.91 with `nftset` adds on upstream replies only, never on cached answers; an element expired after its set's timeout while the cache still answered (Concepts)
- Lab runs on Dec 24: the set, log, conntrack and `dig` outputs above
