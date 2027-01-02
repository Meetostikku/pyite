# Local breakout: SaaS straight out of the branch

## Introduction

**Where the series is.** `apps-steer-dns-sets` and `apps-steer-sni` taught `br1` to recognize the company's
Software as a Service (SaaS) apps, but the class still leaves for the Internet through head office.
`apps-reading-breakout` compared that backhaul with sending such traffic straight out of the branch, and
listed what the branch then has to take over.

**What this lab does.** It builds local breakout: the SaaS class leaves by `br1`'s own broadband. Before
anything can leave there, the branch needs Network Address Translation (NAT) to its public address and a
firewall that drops what the Internet starts. It also gets an egress rule and a guest segment that only
breaks out, and a lever to compare the two exits.

**Where it came from.** Private addresses and NAT both answer the same worry. Request for Comments (RFC)
1918, published in February 1996 by Yakov Rekhter and colleagues, names "a concern within the community that
globally unique address space will be exhausted", and "a separate and far more pressing concern" that
routing overhead would outgrow what providers could carry
([RFC 1918 §2](https://www.rfc-editor.org/rfc/rfc1918.html#section-2)). NAT was proposed in May 1994 as
"another short-term solution, address reuse" for the same two problems
([RFC 1631](https://www.rfc-editor.org/rfc/rfc1631.html)); `apps-reading-breakout`, in its section on NAT,
tells that story.

**Where this lab fits.** It is the fourth of six labs in the `apps-steer` series of `sdwan-apps`.
`apps-steer-saas-paths` goes on from here and picks an exit per app, and `apps-steer-flows` reads which app
went which way.

## Before you start

- `apps-steer-dns-sets` and `apps-steer-sni`: the SaaS class (mark `0x20`), table 200, and the two sets
  that fill it.
- `apps-reading-breakout`: backhaul against local breakout, and what moves to the branch when traffic leaves
  there.
- `services-nat`, in `ip-services`: source Network Address Translation (NAT) and why replies find their
  way back.
- Stateful firewalls: a default-deny policy, and how connection tracking (conntrack) recognizes a reply. The security
  module's lesson on zones covers both.

## Scenario

`br1` now recognizes the company's three Software as a Service (SaaS) apps, but the class still goes to head
office, through the tunnel over the Internet, and leaves through `hq`'s broadband. Every SaaS request crosses
the Internet twice: branch to head office inside the tunnel, then head office to the app.

The network team
decides: **SaaS leaves the branch directly**, out of `br1`'s own broadband (local breakout). Everything else
that goes to the Internet, like the news site, keeps going through head office, where the company's web
filter is.

| Traffic | Today | After this lab |
|---|---|---|
| `video.example`, `payroll.example`, `docs.example` (mark `0x20`) | tunnel `wgi` → `hq` → Internet | `br1`'s broadband, with `br1`'s address `203.0.113.2` |
| `news.example` and any other site | a tunnel → `hq` → Internet | unchanged: through head office, with `hq`'s address `198.51.100.2` |
| voice (mark `0x10`) | tunnel `wgm` | unchanged |

Each site answers with the address it saw the request come from, so `pc1` can tell which way it went.

The branch has also just been given a guest segment on `br1`'s `eth6`, `10.1.2.0/24`, for visitors' laptops
such as `gst1`. Guests get the Internet and nothing of the company's: not head office, not the staff laptops. Today
the segment has no way out at all, because `hq` doesn't know its addresses and its replies go nowhere.

| Node | Segment | Address |
|---|---|---|
| `gst1` | guest, `br1` `eth6` (`10.1.2.1`) | `10.1.2.10/24`; asks the Internet's name server `192.0.2.53` directly |

## Concepts for this lab

### What moves to the branch

`apps-reading-breakout` lists what a branch takes over when traffic leaves there. This lab builds the two
that are needed before anything leaves:

1. **Source NAT.** The branch's Local Area Networks (LANs) use private addresses (`10.1.0.0/24`, RFC 1918). RFC 1918 §3 expects
   routers outside a private network to "reject (filter out)" routing information about private addresses,
   so nothing on the Internet can send a reply to `10.1.0.10`. `br1` must rewrite the source to its own public
   address, and conntrack remembers the rewrite so that the replies are sent back to the laptop. nftables does
   this with `masquerade`: source NAT to the address of the interface the packet leaves by.

   Private addresses and NAT both exist to save globally unique addresses (see the Introduction). The price, RFC 3022 says, is "increased state in the
   network": the translation state lives on the box that made it, which here is the branch router.
2. **Default deny inbound.** Until now, `br1`'s broadband carried only the encrypted tunnel to `hq`. Now it is
   an Internet connection for the branch, and anything on the Internet can try to open connections to
   `203.0.113.2`. The rule is the one every Internet edge uses: allow replies to what the branch started
   (conntrack's `established,related`), allow the tunnel from `hq`'s address, drop everything else that
   arrives on the broadband.

### Where in the packet's path

| Step | Hook | What happens to pc1's SaaS packet |
|---|---|---|
| 1 | prerouting, `steer` | classified (ct mark `0x20`), mark restored onto the packet |
| 2 | routing | `ip rule` fwmark `0x20` → table 200 → default via `203.0.113.1` dev `eth3` |
| 3 | postrouting, `srcnat` (priority 100) | source rewritten from `10.1.0.10` to `203.0.113.2` |
| reply | prerouting, conntrack | destination rewritten back to `10.1.0.10`, routed to the LAN |

Only the table's default route changes; the classification is the one you built in the earlier labs.

### Replies that come back another way

`br1`'s main table sends everything to head office: its default route is the one `hq` advertises over the
tunnels. A broken-out reply from `192.0.2.10` arrives on `eth3`, yet if `br1` looked up the way back to
`192.0.2.10` in its main table, the answer would be a tunnel. Linux can make exactly that check, the **reverse-path
check**, and drop what fails it.

The check exists for defense: denial-of-service attacks "frequently spoof other
systems' source addresses", and filtering those at the edge also lets attacks be traced back to their source
networks ([RFC 3704 §1](https://www.rfc-editor.org/rfc/rfc3704.html#section-1)). The same RFC, written by Fred Baker and Pekka Savola in March 2004, warns in its abstract that such ingress filtering "may create problems, e.g., with
multihoming" (a network with more than one connection out). A branch with two exits is a small multihomed network.

The kernel's `ip-sysctl` documentation defines `rp_filter`, the setting for the check:

| Value | Name | A packet passes if |
|---|---|---|
| `0` | no source validation | always |
| `1` | "Strict mode as defined in RFC3704" | it arrived on the interface the route back to its source would use |
| `2` | "Loose mode as defined in RFC3704" | its source is reachable through any interface at all |

Strict mode would drop every broken-out reply. So `br1`'s start script (`configs/edge-init.sh`) sets
`rp_filter=2` on `all` and on each interface; the kernel uses the larger of `all` and the interface's own
value.

The same documentation recommends loose mode "If using asymmetric routing or other complicated
routing", which local breakout is: requests and replies follow different tables. Loose mode still drops a
packet whose source `br1` has no route to at all.

`firewall-inspection-asymmetry` shows the stateful
firewall's side of the same problem, a firewall that sees only one direction of a connection.

## Part 1: send the SaaS class out of the broadband

```show
title: Backhaul, then breakout
text: Step through a SaaS request before and after table 200 points at the broadband.
simulate:
  - caption: Today pc1's request to video.example is marked 0x20 and table 200 sends it into wgi. hq decrypts it and sends it to the Internet with hq's address.
    send:
      - {path: [pc1, br1, inet, hq, inet, video], label: "via hq · 198.51.100.2", color: "#868e96"}
  - caption: Table 200's default route now points at br1's broadband. The request leaves eth3 directly.
    send:
      - {path: [pc1, br1, inet, video], label: "SaaS · direct", color: "#2b8a3e", pdu: {proto: "TCP SYN", Src address: "203.0.113.2", Dst address: "192.0.2.10"}, new: [Src address]}
    ports: {br1:eth3: {text: "masquerade", tone: ok}}
  - caption: The reply comes back to 203.0.113.2. conntrack rewrites it to 10.1.0.10 and br1 hands it to pc1.
    send:
      - {path: [video, inet, br1, pc1], label: "reply", color: "#2b8a3e"}
  - caption: news.example isn't in the SaaS class. It still goes to head office, and leaves there.
    send:
      - {path: [pc1, br1, mpls, hq, inet, web], label: "news · via hq", color: "#868e96"}
```

**Predict.** If you point table 200 at the broadband but forget the NAT rule, what does `pc1` see when it
opens `https://video.example/`?

**Task 1.** On `br1`, point the SaaS class's table at the broadband, and add source NAT for what leaves there:

```bash on:br1
ip route replace default via 203.0.113.1 dev eth3 table 200
nft add table ip breakout
nft add chain ip breakout post '{ type nat hook postrouting priority srcnat; }'
nft add rule ip breakout post oifname "eth3" ip saddr 10.1.0.0/16 counter masquerade
```

| Part | Meaning |
|---|---|
| `default via 203.0.113.1 dev eth3 table 200` | the SaaS class's way out: the broadband provider's router |
| `table ip breakout` | an IPv4 table for the branch's NAT |
| `type nat hook postrouting priority srcnat` | a NAT chain that sees packets as they leave, at priority 100 |
| `oifname "eth3" ip saddr 10.1.0.0/16` | packets from the branch's LANs leaving by the broadband (the tunnels' own packets come from `203.0.113.2`, not from a LAN) |
| `masquerade` | rewrite the source to `eth3`'s address |

Run the **pc1 opens the video app** and **pc1 opens the news site** tests, or on `pc1`:

```bash on:pc1
curl -sk https://video.example/; curl -sk https://news.example/
curl -sk --resolve docs.example:443:192.0.2.26 https://docs.example/
traceroute -n 192.0.2.10
```

```text
video.example: hello, seen from 203.0.113.2
news.example: hello, seen from 198.51.100.2
docs.example: hello, seen from 203.0.113.2
traceroute to 192.0.2.10 (192.0.2.10), 30 hops max, 60 byte packets
 1  10.1.0.1  0.137 ms
 2  203.0.113.1  0.156 ms
 3  192.0.2.10  0.168 ms
```

### What happened

The SaaS apps now see `br1`'s public address, the news site still sees head office's. The traceroute has
three hops where the way through head office had four: the broadband provider's router is the second. Two
classes, two exits, decided by the class's table alone.

The answer to the Predict: the request would leave `eth3` with the source `10.1.0.10`, and the reply would
never come back, because no router on the Internet has a route to a private address. `curl` would wait and
time out.

The reverse-path check from the Concepts is just as quiet. Try strict mode on `br1` for a moment, then put
loose mode back:

```bash on:br1
sysctl -qw net.ipv4.conf.all.rp_filter=1 net.ipv4.conf.eth3.rp_filter=1
```

```bash on:pc1
curl -sk -m 5 https://video.example/; echo "exit $?"
```

```text
exit 28
```

```bash on:br1
sysctl -qw net.ipv4.conf.all.rp_filter=2 net.ipv4.conf.eth3.rp_filter=2
nstat -az TcpExtIPReversePathFilter
```

```text
#kernel
TcpExtIPReversePathFilter       51                 0.0
```

With strict mode, every reply from `192.0.2.10` failed the check (its way back, in the main table, is a
tunnel), and the page timed out. The kernel counts those drops as `IPReversePathFilter`; `nstat -az` prints
the counter since boot, zero values included. Loose mode back, the page loads again.

```quiz
question: "Why does the NAT rule match ip saddr 10.1.0.0/16 and not every packet leaving eth3?"
choices:
  - text: "So it rewrites only the LANs' traffic; br1's own packets, such as the tunnel to hq, already have br1's public address"
    correct: true
    why: "The WireGuard packets to hq leave eth3 with source 203.0.113.2. Masquerading them would change nothing, but the narrower rule says what the NAT is for."
  - text: "Because masquerade can't handle public addresses"
    why: "masquerade works on any source; it rewrites it to the interface's address."
  - text: "So that the news site keeps hq's address"
    why: "news.example's packets don't leave br1's eth3 at all: they go into a tunnel. The rule's interface match is what keeps them out."
```

## Part 2: default deny inbound

```show
title: Only replies come in
text: Step through what br1's broadband lets in once the inbound policy is on.
simulate:
  - caption: A reply from video.example to a connection pc1 started is established in conntrack. It is let in.
    send:
      - {path: [video, inet, br1], label: "reply · established", color: "#2b8a3e"}
  - caption: hq's tunnel packets come from 198.51.100.2 to UDP port 51822. They are let in, so wgi stays up.
    send:
      - {path: [hq, inet, br1], label: "WireGuard", color: "#1c7ed6"}
  - caption: Someone on the Internet tries to open a connection to br1 (here BGP's port, 179). Nothing on the branch started it, so it is dropped.
    send:
      - {path: [video, inet, br1], label: "SYN → 203.0.113.2:179", color: "#c92a2a", drop: "default deny"}
```

**Predict.** `br1`'s Border Gateway Protocol (BGP) speaker listens on port 179 on every address, the broadband's too. Can a host on the
Internet open a connection to it now?

Try it from the video app's server, which is "somewhere on the Internet":

```bash on:video
timeout 3 bash -c '</dev/tcp/203.0.113.2/179' 2>/dev/null; echo "exit $?"
```

```text
exit 0
```

`bash` opens a Transmission Control Protocol (TCP) connection when it redirects from `/dev/tcp/<address>/<port>`, and `timeout 3` stops it
after 3 seconds. The exit status says what happened: `0`, the connection opened; `1`, it was refused (a TCP
reset came back); `143`, nothing came back at all and `timeout` stopped it (128 plus the number of SIGTERM,
15).

**Task 2.** On `br1`, add the inbound policy for the broadband, for traffic to `br1` itself (`input`) and
through it (`forward`):

```bash on:br1
nft -f - <<'EOF'
table inet edge {
  chain in {
    type filter hook input priority filter; policy accept;
    iifname "eth3" ct state established,related accept
    iifname "eth3" ip saddr 198.51.100.2 udp dport 51822 accept
    iifname "eth3" counter drop
  }
  chain through {
    type filter hook forward priority filter; policy accept;
    iifname "eth3" ct state established,related accept
    iifname "eth3" counter drop
  }
}
EOF
```

| Rule | Meaning |
|---|---|
| `policy accept` with a last rule `iifname "eth3" … drop` | everything that arrives on the broadband and isn't allowed above is dropped; the LANs and the private Wide Area Network (WAN) are left alone |
| `ct state established,related accept` | replies to connections the branch started, and errors about them (an Internet Control Message Protocol (ICMP) "unreachable" is *related*) |
| `ip saddr 198.51.100.2 udp dport 51822 accept` | `hq`'s tunnel over the Internet |
| `counter drop` | count what is turned away, so the log of an attack is a number you can read |

From the video server again, then on `br1`:

```bash on:video
timeout 3 bash -c '</dev/tcp/203.0.113.2/179' 2>/dev/null; echo "exit $?"
```

```text
Terminated
exit 143
```

```bash on:br1
nft list table inet edge | grep drop
ping -c2 -W1 10.202.0.2
```

```text
		iifname "eth3" counter packets 127 bytes 7620 drop
		iifname "eth3" counter packets 0 bytes 0 drop
…
2 packets transmitted, 2 received, 0% packet loss, time 1002ms
```

### What happened

The connection to port 179 now times out (`exit 143`), where a refusal would have been `exit 1`: a drop sends
nothing back, so the sender can't even tell a host is there. Its packets are in the `in` chain's drop
counter, with whatever else knocked on `eth3` since Task 2.

The tunnel to `hq` still answers its ping, and the SaaS apps still load, because their replies are
established.

The answer to the Predict: before Task 2, yes. BGP itself would have closed the session (it
talks only to the neighbors it knows), but every service that ever listens on `br1` was one typo away from the
Internet.

```quiz
question: "Why is the established,related rule needed in the forward chain as well as in input?"
choices:
  - text: "The SaaS replies are for pc1, so they pass through br1 (forward), not to br1 (input)"
    correct: true
    why: "After NAT reverses the address, a reply for 10.1.0.10 is forwarded to the LAN. Input only sees packets for br1 itself, such as the tunnel and br1's own probes."
  - text: "Because the forward chain runs first"
    why: "A packet goes through one or the other: input if it is for br1, forward if br1 routes it on."
  - text: "It isn't; input covers both"
    why: "Without it, the through chain's drop would drop every SaaS reply."
```

## Part 3: a guest segment that only breaks out

A guest is not the company. Its traffic has no business at head office, and head office's web filter is the
company's, so the design is the opposite of the staff LAN's: guests leave by the broadband, always, and the
company's addresses don't exist for them. Two pieces do it:

1. **A table of its own.** An `ip rule` that matches the incoming interface (`iif eth6`) sends every guest
   packet to table 210, before the main table is ever consulted. Table 210 has the broadband's default route
   and a `prohibit` route for `10.0.0.0/8`, every company address. `ip-route(8)`: a prohibit route makes
   the destination unreachable and generates an ICMP "communication administratively prohibited" error, so a
   guest's laptop is told at once instead of waiting.
2. **NAT.** The rule from Task 1 already covers it: `10.1.2.0/24` is inside `10.1.0.0/16`.

Nothing advertises `10.1.2.0/24` to head office (`br1.conf` has no `network` line for it), so the company can't
reach the guests either.

```show
title: The guest segment's own table
text: Step through a guest's packets once table 210 is in place.
simulate:
  - caption: gst1 opens news.example. ip rule matches iif eth6 first and sends the packet to table 210, whose default is the broadband.
    send:
      - {path: [gst1, br1, inet, web], label: "guest · direct", color: "#2b8a3e", pdu: {proto: "TCP SYN", Src address: "203.0.113.2", Dst address: "192.0.2.53"}, new: [Src address]}
    ports: {br1:eth6: {text: "table 210", tone: ok}}
  - caption: gst1 tries head office's server, 10.0.0.10. Table 210 says prohibit for 10.0.0.0/8, and br1 answers with an ICMP error.
    send:
      - {from: gst1, to: br1, label: "→ 10.0.0.10", color: "#c92a2a", drop: "prohibit"}
  - caption: The staff laptop's address is in 10.0.0.0/8 too. The guest can't reach pc1, although br1 is connected to both.
    send:
      - {from: gst1, to: br1, label: "→ 10.1.0.10", color: "#c92a2a", drop: "prohibit"}
```

**Predict.** Today a guest's request to head office's server leaves `br1` through a tunnel. Why does it get no
answer, and what does a guest's request to `pc1` do?

Try it from `gst1`:

```bash on:gst1
curl -sk -m 5 https://news.example/; echo "exit $?"
ping -c1 -W1 10.0.0.10; ping -c1 -W1 10.1.0.10
```

```text
exit 28
--- 10.0.0.10 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms
--- 10.1.0.10 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
```

The news site times out (`curl`'s exit 28), head office's server doesn't answer, and the staff laptop
does. The answer to the Predict: the request to `10.0.0.10` follows `br1`'s main table into a tunnel and
reaches `srv`, but `hq` has no route back to `10.1.2.0/24`, so the reply is lost there. `pc1` is on a
segment `br1` is connected to, so a guest reaches it directly, which is exactly what a guest segment must
not do.

**Task 3.** On `br1`, give the guest segment its own table, with a way out and no company addresses:

```bash on:br1
ip route replace default via 203.0.113.1 dev eth3 table 210
ip route replace prohibit 10.0.0.0/8 table 210
ip rule add iif eth6 table 210 priority 210
```

| Part | Meaning |
|---|---|
| `default via 203.0.113.1 dev eth3 table 210` | the guests' only way out: the broadband |
| `prohibit 10.0.0.0/8 table 210` | every company address is unreachable from the guest segment, with an ICMP error |
| `iif eth6` | the rule matches packets that arrived on the guest port, whatever their destination |
| `priority 210` | after the class rules (100, 200) and before the main table (32766) |

Then from `gst1` again, and on `br1`:

```bash on:gst1
curl -sk -m 5 https://news.example/; curl -sk -m 5 https://video.example/
ping -c1 -W1 10.0.0.10; ping -c1 -W1 10.1.0.10
```

```text
news.example: hello, seen from 203.0.113.2
video.example: hello, seen from 203.0.113.2
From 10.1.2.1 icmp_seq=1 Packet filtered
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
From 10.1.2.1 icmp_seq=1 Packet filtered
1 packets transmitted, 0 received, +1 errors, 100% packet loss, time 0ms
```

```bash on:br1
ip rule show
ip route get 192.0.2.53 from 10.1.2.10 iif eth6
conntrack -L -s 10.1.2.10 -p tcp --dport 443
```

```text
0:	from all lookup local
100:	from all fwmark 0x10 lookup 100
200:	from all fwmark 0x20 lookup 200
210:	from all iif eth6 lookup 210
32766:	from all lookup main
32767:	from all lookup default
192.0.2.53 from 10.1.2.10 via 203.0.113.1 dev eth3 table 210
    cache iif eth6
tcp      6 40 TIME_WAIT src=10.1.2.10 dst=192.0.2.53 sport=52984 dport=443 src=192.0.2.53 dst=203.0.113.2 sport=443 dport=52984 [ASSURED] mark=0 use=1
```

### What happened

Both sites now see `br1`'s public address: the guest's requests left by the broadband, the news site's too,
because for a guest there is no head office to go through. Its conntrack entry says the same thing in two
halves: the request from `10.1.2.10`, the reply expected at `203.0.113.2`, NAT's rewrite. `mark=0`: a guest's
flow has no class at all; it doesn't need one, because rule 210 picks its table by where it came in.

Both company addresses now answer `Packet filtered`, from `10.1.2.1`: the ICMP error the `prohibit` route
generates. The guest learns at once that the way is closed, instead of waiting for a timeout.

```quiz
question: "Why does the guest rule match the incoming interface and not the guests' source addresses?"
choices:
  - text: "A guest chooses its own address; the port it is cabled to is what br1 knows for sure"
    correct: true
    why: "A laptop on eth6 can set any source address, a staff address included. iif eth6 decides by where the packet came in."
  - text: "Because ip rule can't match source addresses"
    why: "ip rule can match from PREFIX too. The question is which of the two a guest can't change."
  - text: "So that replies from the Internet use table 210"
    why: "Replies arrive on eth3, not eth6, so the rule doesn't match them; after NAT they follow the main table's connected route to eth6."
```

## Part 4: an egress rule

Task 1 decided what *should* leave by the broadband: the SaaS class. Nothing yet says what *may*. A route
added by mistake, or by someone's quick fix, would send any other traffic out of `eth3` with NAT, past head
office's web filter, and every page would still load. `apps-reading-breakout` calls for the rule that closes
that: an **egress rule**, a filter on what leaves by the broadband.

| Rule, in the forward chain | Why |
|---|---|
| `iifname "eth6" oifname "eth3" accept` | guests may leave by the broadband |
| `iifname "eth6" counter drop` | and by nothing else |
| `oifname "eth3" ct mark 0x20 accept` | the SaaS class may leave by the broadband |
| `oifname "eth3" iifname { "eth1", "eth5" } counter drop` | nothing else from the company's LANs |

The rule reads the class from the flow's ct mark, the same decision table 200 acted on. So routing and
filtering agree by construction: a flow can leave by `eth3` only if it is in the class that was meant to.

```show
title: What may leave by the broadband
text: Step through the egress rule's decisions on br1's eth3.
simulate:
  - caption: A video flow is ct mark 0x20. The egress rule lets it out of eth3.
    send:
      - {path: [pc1, br1, inet, video], label: "SaaS · 0x20", color: "#2b8a3e"}
    ports: {br1:eth3: {text: "egress: accept", tone: ok}}
  - caption: A stray route sends news.example out of eth3. Its flow has no class, so the rule drops it and counts it.
    send:
      - {from: pc1, to: br1, label: "news · no class", color: "#c92a2a", drop: "egress drop"}
  - caption: A guest's packet arrives on eth6 and leaves by eth3. Guests may.
    send:
      - {path: [gst1, br1, inet, web], label: "guest", color: "#2b8a3e"}
```

**Predict.** Before the egress rule, add a stray route that sends the news site out of the broadband. What
does `pc1` see?

Try it, with the route a hurried "fix" might add, then take it out again:

```bash on:br1
ip route add 192.0.2.53/32 via 203.0.113.1 dev eth3
```

```bash on:pc1
curl -sk -m 5 https://news.example/; echo "exit $?"
```

```text
news.example: hello, seen from 203.0.113.2
exit 0
```

```bash on:br1
ip route del 192.0.2.53/32 via 203.0.113.1 dev eth3
```

The page loads, from `br1`'s address: the news site has left the branch past head office's web filter, NAT
rewrote it like any SaaS flow, and nothing anywhere reports a problem.

**Task 4.** On `br1`, add the egress rule, and the rule that keeps guests off `br1`'s own other addresses:

```bash on:br1
nft -f - <<'EOF'
table inet egress {
  chain out {
    type filter hook forward priority filter; policy accept;
    iifname "eth6" oifname "eth3" accept
    iifname "eth6" counter drop
    oifname "eth3" ct mark 0x20 accept
    oifname "eth3" iifname { "eth1", "eth5" } counter drop
  }
  chain guest_in {
    type filter hook input priority filter; policy accept;
    iifname "eth6" ip daddr != 10.1.2.1 counter drop
  }
}
EOF
```

| Part | Meaning |
|---|---|
| `table inet egress`, chain `out` on `hook forward` | a second forward chain; a packet must pass every base chain on the hook, so `edge`'s inbound policy still applies |
| `ct mark 0x20` | the flow's class, set by `steer` in prerouting |
| chain `guest_in` on `hook input` | packets to `br1` itself: the guests may reach `10.1.2.1`, their gateway, and none of `br1`'s other addresses (the `ip rule` doesn't cover those, because `br1`'s own addresses are found in its `local` table, before any rule) |

Now try the stray route again:

```bash on:br1
ip route add 192.0.2.53/32 via 203.0.113.1 dev eth3
```

```bash on:pc1
curl -sk -m 5 https://news.example/; echo "exit $?"
```

```text
exit 28
```

```bash on:br1
nft list table inet egress
ip route del 192.0.2.53/32 via 203.0.113.1 dev eth3
```

```text
table inet egress {
	chain out {
		type filter hook forward priority filter; policy accept;
		iifname "eth6" oifname "eth3" accept
		iifname "eth6" counter packets 0 bytes 0 drop
		oifname "eth3" ct mark 0x00000020 accept
		oifname "eth3" iifname { "eth1", "eth5" } counter packets 13 bytes 780 drop
	}

	chain guest_in {
		type filter hook input priority filter; policy accept;
		iifname "eth6" ip daddr != 10.1.2.1 counter packets 0 bytes 0 drop
	}
}
```

And with the stray route gone, from `pc1`:

```text
news.example: hello, seen from 198.51.100.2
video.example: hello, seen from 203.0.113.2
```

### What happened

The same mistake now fails: `curl` times out, and the egress rule's last counter holds the attempts (13
packets: the synchronize (SYN) packet and retries of `curl`, and of the news requests `pc1`'s user made meanwhile).

A failure that someone
notices is the point: an egress rule turns a silent bypass of the web filter into a broken page and a counter
you can watch. With the route gone, the news site goes through head office again and the SaaS app still
breaks out, because its flows carry `ct mark 0x20`.

In service, such a drop is also logged. Here it is only counted: the kernel's `nf_log_all_netns` setting is
off by default, and the kernel's netfilter sysctl documentation says that by default "only init_net namespace can log
packets into kernel log", which leaves out a container like `br1`.

```quiz
question: "Why does the egress rule test the ct mark instead of the destination addresses of the SaaS apps?"
choices:
  - text: "The ct mark is the class decision table 200 acted on, so the filter and the routing can't disagree about what is SaaS"
    correct: true
    why: "A second list of addresses in the filter would have to be kept in step with both sets by hand; the mark is already the answer."
  - text: "nftables can't match destination addresses in a forward chain"
    why: "It can (ip daddr). The point is to reuse one decision, not to make a second one."
  - text: "Because NAT has already changed the destination"
    why: "Source NAT changes the source, and only in postrouting, after the forward chain."
```

## Part 5 — Explore: breakout against backhaul

You built both exits. Now compare them under load you choose: open the **Viewer** and its **Runs** tab. The
levers are:

| Lever | What it sets | The command it runs |
|---|---|---|
| **Head office's extra delay** | delay on `hq`'s broadband, as if head office were far from the apps | `tc qdisc replace dev eth3 root netem delay 40ms` on `hq` |
| **Local breakout** | table 200's default: the broadband (on) or the tunnel to head office (off) | `ip route replace default via 203.0.113.1 dev eth3 table 200` on `br1` |

**▶ Run** opens `https://video.example/` (SaaS) and `https://news.example/` (not SaaS) from `pc1` once a
second for 8 seconds, and times each with `curl`. **Reset** puts back the finished design: no extra delay,
breakout on.

```show
title: Two exits, one delay
text: Step through what the head office delay lever touches.
simulate:
  - caption: With breakout on, the SaaS request never passes hq, so hq's delay doesn't touch it.
    send:
      - {path: [pc1, br1, inet, video], label: "SaaS", color: "#2b8a3e"}
  - caption: The news site's request leaves through hq, so it waits on hq's broadband on the way out.
    ports: {hq:eth3: {text: "+ delay", tone: warn}}
    send:
      - {path: [pc1, br1, mpls, hq, inet, web], label: "news", color: "#868e96"}
  - caption: With breakout off, the SaaS request goes through hq too, and waits the same way.
    send:
      - {path: [pc1, br1, inet, hq, inet, video], label: "SaaS · off", color: "#e8590c"}
```

**Predict, then run:** with 40 ms of extra delay at head office, which of the two sites gets slower, and by
how much? Then turn breakout off and run again. Pin the first run to compare.

A Transport Layer Security (TLS) connection over TCP needs several round trips before the first byte of the page (the TCP handshake, the
TLS handshake, the request), and each one through head office waits for its delay. Watch how the SaaS time
behaves with breakout on: it doesn't move with the lever at all.

## Summary

- Local breakout changed one thing in the steering: the default route of the SaaS class's table. The classification stayed as it was.
- Traffic that leaves at the branch needs source NAT there, because nothing on the Internet can send a reply to a private address.
- The branch's main table still points at head office, so a broken-out reply fails a strict reverse-path check. Loose mode lets it in.
- Once the broadband is an Internet connection, it needs a default-deny inbound policy: replies to what the branch started, the tunnel from head office, and nothing else.
- The guest segment has a table of its own, chosen by the port the packet came in on. It holds a way out by the broadband and a prohibit route for every company address.
- Routing says what should leave by the broadband. The egress rule says what may, so a stray route becomes a broken page and a counter instead of a silent way around the web filter.
- The egress rule reads the same connection mark that the routing used, so the two can't disagree about what is SaaS.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Local breakout | Sending chosen traffic straight out of the branch's own broadband | Scenario |
| Source NAT (masquerade) | Rewriting a packet's source to the address of the interface it leaves by | What moves to the branch |
| Default deny inbound | Dropping everything that arrives on the broadband except what a rule allows | What moves to the branch |
| Reverse-path check | Asking, for each arriving packet, whether the route back to its source uses the interface it came in on | Replies that come back another way |
| Strict mode | The packet passes only if it arrived on the interface the route back would use | Replies that come back another way |
| Loose mode | The packet passes if its source is reachable through any interface | Replies that come back another way |
| Prohibit route | A route that makes a destination unreachable and answers with an ICMP error | Part 3: a guest segment that only breaks out |
| Egress rule | A filter on what may leave by the broadband | Part 4: an egress rule |

## Verify

```console
labctl check apps-steer-breakout
```

## Security lens

- Breakout moves part of the company's Internet edge to the branch. The branch now needs what head office had:
  an inbound policy (Task 2), an egress rule (Task 4), and the logging that `apps-reading-breakout` lists. Without
  them, local breakout is a hole, not a shortcut.
- The SaaS class now skips head office's web filter. That is the design only for traffic you chose because you
  trust where it goes. The class is filled from Domain Name System (DNS) answers and server names, so every
  name list that fills it is part of the security policy and is reviewed like one. `sase-sse` puts inspection
  back on the breakout path, in a security point of presence.
- The drop counter on `eth3` is the branch's view of the Internet knocking. Watch it; a sudden jump is worth a
  look.

## Further consideration

1. `br1`'s broadband fails. The SaaS class's table points at a dead link, and the tunnel over the Internet is
   down too. What should the class do, and what would you add to table 200 to make it happen?
2. The payroll provider allows logins only from the company's registered addresses (`hq`'s `198.51.100.2`).
   What happens to payroll after breakout, and what are the two ways to fix it?

## Reference

- [RFC 1918](https://www.rfc-editor.org/rfc/rfc1918.html#section-2): Address Allocation for Private Internets (Rekhter et al., February 1996), §2 (address exhaustion and routing overhead), §3 (private addresses aren't routed on the Internet) (Introduction, Concepts)
- [RFC 1631](https://www.rfc-editor.org/rfc/rfc1631.html): The IP Network Address Translator (Egevang and Francis, May 1994), address reuse as a short-term solution (Introduction)
- [RFC 3022 §1](https://www.rfc-editor.org/rfc/rfc3022.html#section-1): traditional NAT, end-to-end significance traded for state in the network (Concepts)
- [RFC 3704 §1](https://www.rfc-editor.org/rfc/rfc3704.html#section-1): Ingress Filtering for Multihomed Networks (Baker and Savola, March 2004), why filter spoofed sources, problems with multihoming (Concepts)
- [nftables wiki: Performing Network Address Translation](https://wiki.nftables.org/wiki-nftables/index.php/Performing_Network_Address_Translation_%28NAT%29): `masquerade` in a postrouting NAT chain (Task 1)
- [nftables wiki: Matching connection tracking stateful metainformation](https://wiki.nftables.org/wiki-nftables/index.php/Matching_connection_tracking_stateful_metainformation): `ct state established,related` (Task 2)
- [nftables wiki: Netfilter hooks](https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks): input, forward, postrouting, `srcnat` priority 100 (Concepts)
- [NIST SP 800-41 Rev. 1](https://csrc.nist.gov/pubs/sp/800/41/r1/final): firewall policies that deny by default (Task 2)
- [ip-route(8)](https://man7.org/linux/man-pages/man8/ip-route.8.html): routes in a numbered table, `prohibit` routes (Tasks 1 and 3)
- [ip-rule(8)](https://man7.org/linux/man-pages/man8/ip-rule.8.html): `iif`, rule priorities, the `local` table first (Tasks 3 and 4)
- [Linux kernel: ip-sysctl, `rp_filter`](https://docs.kernel.org/networking/ip-sysctl.html): strict and loose reverse-path filtering, RFC 3704 (Concepts)
- [Linux kernel: netfilter sysctl, `nf_log_all_netns`](https://docs.kernel.org/networking/netfilter-sysctl.html): logging from other network namespaces (Part 4)
- Lab runs on Dec 24: the Part 1 `curl` and traceroute outputs; on Dec 25: the port tests, counters, guest segment and egress rule outputs above
