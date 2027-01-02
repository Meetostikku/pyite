# SYN floods and the firewall's SYN proxy

## Introduction

**What the problem is.** Every connection starts with a synchronize (SYN) segment, and a server, or
a stateful firewall in front of it, has to remember each one until the handshake ends. A flood of
SYNs from forged addresses fills that memory with connections that will never finish, and real
clients are turned away. A **SYN proxy** moves the handshake to the firewall: it answers each SYN
itself, remembers nothing, and only connects to the server once a real client has answered.

**Where it came from.** `firewall-reading-inspection` tells the story of the 1996 flood and of the
SYN cookie that answered it. The cookie idea is Daniel J. Bernstein's, worked out with Eric Schenk
([Bernstein, "SYN cookies"](https://cr.yp.to/syncookies.html)). Patrick McHardy wrote the original version of the SYN proxy for Linux, in August 2013
([kernel commit 48b1de4c110a](https://github.com/torvalds/linux/commit/48b1de4c110a7afa4b85862f6c75af817db26fad)).

**Where this lab fits.** This is the third lab of the `inspection` series. It needs the return path
that `firewall-inspection-asymmetry` fixed, because the proxy has to see both directions. The next
lab, `firewall-inspection-ips`, puts an intrusion prevention system in the same path.

## Before you start

- `firewall-inspection-state`: conntrack's states and timers, and `nf_conntrack_max`.
- `firewall-inspection-asymmetry`: both directions to srv1 now cross fw1, which this lab's proxy needs.

## Scenario

srv1's web page is the staff's time-sheet system. A guest machine starts sending it Transmission
Control Protocol (TCP) synchronize (SYN) segments from made-up addresses, hundreds a second. Nobody
ever answers srv1's replies. You measure what the flood costs fw1, then let fw1 answer the handshakes itself so
only real clients reach srv1 or fw1's table.

| Node | Interface | Address | Role |
|---|---|---|---|
| `client` | eth1 | `192.168.10.10/24` | a staff PC |
| `attacker` | eth1 | `192.168.11.10/24` | sends the flood, from addresses in `198.51.100.0/24` |
| `fw1` | eth1 / eth3 | `10.0.1.1/31`, `10.0.2.0/31` | the firewall |
| `srv1` | eth1 | `192.168.30.10/24` | the server, Hypertext Transfer Protocol (HTTP) on 80 |

`198.51.100.0/24` is a documentation range (Request for Comments, RFC, 5737): no real host has those
addresses, so the SYN-ACKs go nowhere.

## Concepts for this lab

### What a SYN flood exhausts

A SYN asks the server to remember a half-open connection until the handshake finishes or times out.
RFC 4987 §2: the attack exhausts the server's backlog of half-open connections, and new clients are
refused. A stateful firewall in front of the server has the same weakness one step earlier: every
SYN it forwards becomes a conntrack entry: `SYN_SENT` for 120 seconds
(`nf_conntrack_tcp_timeout_syn_sent`), or `SYN_RECV` for 60 once fw1 sees the server's reply
(`nf_conntrack_tcp_timeout_syn_recv`). All of them count against the table's `nf_conntrack_max`.

Modern Linux servers defend themselves with SYN cookies (`net.ipv4.tcp_syncookies=1`, srv1's
setting): when the backlog fills, the server stops remembering and encodes the connection in the
sequence number of its SYN-ACK instead (RFC 4987 §3.6). That protects the server, not the firewall
in front of it.

The strength of the idea is that there is nothing left to fill up. Its author notes that large SYN
queues make the flood more expensive without solving it, while a server that keeps no list has nothing
to fill ([Bernstein, "SYN cookies"](https://cr.yp.to/syncookies.html)).

So why not use cookies for every connection? Linux treats them as a fallback, sent only when the
backlog overflows, and its documentation warns that they don't allow TCP extensions and can
seriously degrade some services ([Linux kernel
documentation](https://docs.kernel.org/networking/ip-sysctl.html)). Remembering is the better
service. Forgetting is the better defense.

### A SYN proxy

RFC 4987 §3.8 lists firewalls and proxies among the mitigations: something in front of the server
finishes the handshake first. The nftables `synproxy` statement does that with SYN cookies of its
own. fw1 answers the client's SYN, and only when a valid acknowledgment (ACK) comes
back does it open a connection to the server and join the two.

The cost: a cookie has room for little of what the client asked for. RFC 4987 §3.6 says cookies
lose TCP options; the `synproxy` statement therefore states them itself (`mss`, `wscale`,
`timestamp`, `sack-perm`), and they must match what the server would have said.

When fw1 answers the client, it doesn't yet know whether srv1 will accept. So its
SYN-ACK announces a window of zero, and once the proxy has connected to the server, it sends the client a window update
with the size the server announced ([kernel
commit 48b1de4c110a](https://github.com/torvalds/linux/commit/48b1de4c110a7afa4b85862f6c75af817db26fad)).
The commit gives the mechanism, not a reason. The effect is that the client completes the handshake but has no
room to send data until fw1 has reached srv1.

There is a price for standing in the middle. RFC 4987 notes that a proxy moves the problem from the
server to the firewall, and may cause others by changing TCP's end-to-end meaning ([RFC 4987
§3.8](https://www.rfc-editor.org/rfc/rfc4987.html#section-3.8)). A consequence of fw1 answering for the
server: a client can complete a handshake while srv1 is down, until fw1's own connection to srv1
fails.

## Part 1 — Measure the flood

**Predict.** The flood sends 2000 SYNs in about 12 seconds. How many conntrack entries will fw1 hold
for srv1's port 80 afterwards?

```show
title: The flood at fw1's servers side
text: "Run ‘Test your defense: SYN flood on srv1's HTTP’ from Tests while this card is live."
live:
  link: fw1:eth3
  filter: TCP
```

Run **Test your defense: SYN flood on srv1's HTTP** from **Tests**, then **fw1: half-open entries for srv1**:

```bash on:fw1
conntrack -L -p tcp --dport 80 -d 192.168.30.10 | awk '{print $4}' | sort | uniq -c
```

`-p tcp --dport 80 -d 192.168.30.10` keeps srv1's HTTP entries; `awk '{print $4}'` takes the state
column. Look at one entry:

```text
tcp      6 108 SYN_SENT src=198.51.100.254 dst=192.168.30.10 sport=53918 dport=80 [UNREPLIED] src=192.168.30.10 dst=198.51.100.254 sport=80 dport=53918 mark=0 use=1
```

`SYN_SENT` and `[UNREPLIED]`: fw1 forwarded the SYN and saw no answer. 108 seconds remain of
`nf_conntrack_tcp_timeout_syn_sent`'s 120. srv1 did answer, but rb has no route to
`198.51.100.0/24`, so the SYN-ACKs died at rb. On srv1, `nstat TcpExtSyncookiesSent` shows srv1's own
defense at work.

### What happened

In our run fw1 held 2,000 `SYN_SENT` entries for srv1's port 80 after the flood, one per spoofed
SYN, each for two minutes. srv1 sent 1,991 SYN cookies, so its own backlog never filled, and
**client fetches srv1** during the flood still returned 200 in 8 ms. Nothing broke yet: 2,000 entries
is far from fw1's `nf_conntrack_max` of 262,144. But the attacker chose that number. A flood a hundred
times longer, or from many attackers, fills fw1's table, and then every new connection through fw1
fails, not only srv1's.

```show
title: "What happened: 2,000 SYNs, 2,000 entries"
text: Step through the flood the way our run counted it.
tables:
  "after the flood":
    columns: [where, what, count]
    rows: []
simulate:
  - caption: The attacker sends SYNs from spoofed addresses in 198.51.100.0/24. fw1 forwards each one to srv1 and keeps an entry for it, SYN_SENT and unreplied.
    send: [{path: [attacker, ra, fw1, rb, br1, srv1], label: "SYN ×2000", color: "#c92a2a"}]
    tables: {"after the flood": {set: [[fw1, SYN_SENT entries, "2,000"]]}}
  - caption: srv1 answers with SYN cookies, so its own backlog never fills. The SYN-ACKs die at rb, which has no route back to 198.51.100.0/24.
    send: [{path: [srv1, br1, rb], label: SYN-ACK (cookie), color: "#2b8a3e", drop: no route}]
    tables: {"after the flood": {set: [[srv1, SYN cookies sent, "1,991"]]}}
  - caption: During the flood, client's own fetch still gets a 200 in 8 ms. Each of fw1's 2,000 entries stays for the 120-second SYN_SENT timeout.
    send:
      - {path: [client, ra, fw1, rb, br1, srv1], label: GET /, color: "#1c7ed6"}
      - {path: [srv1, br1, rb, fw1, ra, client], label: 200 OK, color: "#2b8a3e", at: 3}
  - caption: "2,000 is far below fw1's nf_conntrack_max of 262,144. A flood long enough to fill the table makes every new connection through fw1 fail."
    tables: {"after the flood": {set: [[fw1, nf_conntrack_max, "262,144"]]}}
```

```quiz
question: "srv1 answered every SYN, yet fw1's entries say SYN_SENT. Why?"
choices:
  - text: "srv1's SYN-ACKs never crossed fw1: rb has no route to 198.51.100.0/24 and dropped them"
    correct: true
    why: "conntrack only knows what crosses fw1. SYN_RECV would mean fw1 had seen the reply."
  - text: "srv1's SYN cookies aren't real SYN-ACKs"
    why: "A cookie is only a choice of sequence number; the segment is a normal SYN-ACK."
  - text: "conntrack skips SYN_RECV for spoofed addresses"
    why: "conntrack can't tell a spoofed address from a real one."
```

## Part 2 — Put fw1 in front of the handshake

Three pieces, each needed:

| Piece | Why |
|---|---|
| `notrack` on the SYN, in a `raw` priority chain | so the SYN makes no entry; synproxy works on untracked SYNs |
| `ct state invalid,untracked … synproxy mss 1460 wscale 7 timestamp sack-perm` | answer the untracked SYN and the client's ACK (which conntrack calls invalid: it has no entry) |
| `nf_conntrack_tcp_loose=0` | otherwise conntrack would pick the client's ACK up as a new mid-stream flow and never pass it to synproxy |

The nft(8) manual's synproxy example uses the same three. The options state what srv1 would have
said, or less: a Maximum Segment Size (MSS) of 1460, the value for a standard 1500-byte Ethernet
link (srv1 itself offers 9460 on the lab's 9500-byte links, so 1460 is safe), window scale 7 and
timestamps as in srv1's own SYN-ACK, and selective acknowledgment (SACK) permitted.

```show
title: fw1 finishes the handshake before srv1 hears of it
text: Simulated. A spoofed SYN gets an answer that goes nowhere, and costs fw1 nothing.
start:
  ports:
    fw1:eth3: {text: "synproxy", tone: info}
simulate:
  - caption: The attacker sends a SYN from 198.51.100.7. The raw-table rule marks it notrack, so conntrack makes no entry.
    send:
      - {path: [attacker, ra, fw1], label: "SYN from 198.51.100.7", color: "#c92a2a"}
  - caption: fw1's synproxy answers with a SYN-ACK whose sequence number is a cookie. It goes toward 198.51.100.7, which doesn't exist. fw1 remembers nothing.
    send:
      - {path: [fw1, ra], label: "SYN-ACK cookie", color: "#868e96", drop: "no such host"}
  - caption: client sends a SYN, gets the cookie SYN-ACK, and answers with an ACK that carries it. fw1 checks the cookie.
    send:
      - {path: [client, ra, fw1], label: "SYN · ACK", color: "#1c7ed6"}
  - caption: The cookie is valid, so fw1 opens its own handshake with srv1, then joins the two halves. Only now is there a conntrack entry.
    send:
      - {path: [fw1, rb, br1, srv1], label: "SYN", color: "#2b8a3e"}
    ports: {fw1:eth3: {text: "ESTABLISHED", tone: ok}}
```

```show
title: "Two handshakes, captured on both sides of fw1"
text: "After Task 1: one spoofed SYN from attacker, then client's page fetch, with tcpdump on fw1's eth1 (toward client) and eth3 (toward srv1)."
simplifies: "Sequence numbers in full, other options cut; the page itself and the closing segments are left out."
scene:
  type: ladder
  parties: [{atk: "attacker, spoofing"}, {cli: client}, {fw1: fw1 (synproxy)}, {srv1: srv1}]
  from: "throwaway run of firewall-inspection-synproxy, Task 1: tcpdump on fw1 eth1 and eth3, conntrack -L"
simulate:
  - caption: "A spoofed SYN arrives on eth1. The raw-table rule marks it untracked and the synproxy rule takes it. Nothing about it ever appears on eth3, and conntrack has no entry for it."
    send:
      - {from: atk, to: fw1, label: "SYN from 198.51.100.7", color: "#c92a2a", pdu: {proto: TCP SYN, source: "198.51.100.7:40007", Sequence: "1000"}}
    mark: {fw1: {text: no entry kept, tone: ok}, srv1: {text: never hears of it, tone: muted}}
  - caption: "client sends its SYN, offering an MSS of 9460. fw1 answers itself: the SYN-ACK's sequence number is the cookie, with window 0 and exactly the rule's options."
    send:
      - {from: cli, to: fw1, label: "SYN, seq 1569217447, mss 9460"}
      - {from: fw1, to: cli, label: "SYN-ACK, cookie 2086752500", at: 0.8, pdu: {proto: TCP SYN-ACK, Sequence: "2086752500", Window: "0", Options: "mss 1460, sackOK, TS, wscale 7"}}
    mark: {fw1: {text: answers for srv1, tone: info}}
  - caption: "client's ACK returns the cookie plus one, 2086752501. fw1 checks it: valid, so this client really is at its address."
    send:
      - {from: cli, to: fw1, label: "ACK 2086752501 (the cookie + 1)"}
    mark: {fw1: {text: cookie valid, tone: ok}}
  - caption: "Only now does fw1 open its own handshake with srv1, with client's sequence number and MSS 1460. srv1 answers with its own number, 3511116364, and offers 9460."
    send:
      - {from: fw1, to: srv1, label: "SYN, seq 1569217447, mss 1460"}
      - {from: srv1, to: fw1, label: "SYN-ACK, seq 3511116364", at: 0.6}
      - {from: fw1, to: srv1, label: "ACK", at: 1.0}
  - caption: "The two halves are joined. srv1's answer leaves as sequence 3511116365 on eth3 and arrives at client as 2086752501: fw1 translates the numbers for the life of the connection."
    send:
      - {from: cli, to: srv1, label: "GET / HTTP/1.1"}
      - {from: srv1, to: cli, label: "HTTP/1.0 200 OK", at: 0.8, pdu: {proto: TCP, "seq on eth3": "3511116365", "seq on eth1": "2086752501"}}
    mark: {fw1: {text: joined, tone: ok}}
```

**Task 1.** Protect srv1's port 80:

```bash on:fw1
sysctl -w net.netfilter.nf_conntrack_tcp_loose=0
cat > /etc/fw1/synproxy.nft <<'NFT'
table inet fw1_synproxy
delete table inet fw1_synproxy
table inet fw1_synproxy {
  chain raw_prerouting {
    type filter hook prerouting priority raw; policy accept;
    iifname "eth1" ip daddr 192.168.30.10 tcp dport 80 tcp flags syn notrack
  }
  chain forward {
    type filter hook forward priority filter - 20; policy accept;
    iifname "eth1" ip daddr 192.168.30.10 tcp dport 80 ct state invalid,untracked counter synproxy mss 1460 wscale 7 timestamp sack-perm
  }
}
NFT
nft -f /etc/fw1/synproxy.nft
```

`tcp flags syn` matches segments with only SYN set. The forward chain runs at `filter - 20`, before
`fw1_sanity` drops invalid packets at `filter - 10`. The proxy only stops new half-open entries;
clear the ones the first flood left (`conntrack -D -p tcp --dport 80 -d 192.168.30.10 --state
SYN_SENT`), then run the flood again and count.

Run **client's handshake, as client sees it**:

```text
… 192.168.30.10.80 > 192.168.10.10.57478: Flags [S.], seq 654741224, ack 2992569903, win 0, options [mss 1460,sackOK,TS val 627096151 ecr 2282228840,nop,wscale 7], length 0
```

The SYN-ACK came from fw1, not srv1: window 0 and exactly the options the rule states, MSS 1460
where srv1 itself would have offered 9460.

### What happened

After the second flood, `conntrack -C` on fw1 printed 3: the whole table, flood included. The
synproxy rule's counter read 4,002 packets, the 4,000 spoofed SYNs of both floods and client's own
SYN and ACK, and srv1's `TcpExtSyncookiesSent` didn't move: srv1 never heard of the second flood.
fw1 answered every spoofed SYN with a cookie and forgot it at once. Only client's handshake, which
returned a valid cookie, became a connection to srv1.

```quiz
question: "You forget `nf_conntrack_tcp_loose=0`. What happens to client's connections?"
choices:
  - text: "conntrack picks up client's ACK as a new flow, synproxy never sees it, and the connection never reaches srv1"
    correct: true
    why: "With loose on, the ACK gets an entry and is no longer invalid or untracked, so the synproxy rule doesn't match it."
  - text: "Nothing; tcp_loose only matters after a reboot"
    why: "It matters for every segment with no entry, which is what synproxy's ACK is."
  - text: "srv1 refuses the connection"
    why: "srv1 never hears of it."
```

## Security lens

- A SYN proxy turns a flood into work fw1 does with no memory per SYN. It doesn't help against a
  flood of complete handshakes from real addresses; that needs per-source limits, as in
  `firewall-inspection-state`.
- The proxy's options must match the server's. Wrong `mss` or `wscale` values break large transfers
  quietly, long after the change.
- Spoofed floods work because networks forward packets with source addresses that can't be theirs.
  RFC 2827 (Best Current Practice, BCP, 38) ingress filtering on `ra` would stop the attacker's
  `198.51.100.x` packets at the first hop.
- Keep `nf_conntrack_tcp_loose=0` in mind: from now on fw1 picks up no flow mid-stream, so after a
  restart of fw1 every open connection must start again.

## Summary

- A SYN flood makes a server remember connections that will never open. A stateful firewall in front of it has the same weakness, because every SYN it forwards becomes an entry.
- You measured it: 2,000 forged SYNs left 2,000 entries on the firewall, each for two minutes. The server's own SYN cookies protected only the server.
- A SYN proxy answers the handshake with a cookie, keeps nothing, and connects to the server only when a real client's acknowledgment brings the cookie back.
- It needs three pieces: the SYN must stay untracked, a rule must answer untracked and invalid segments, and conntrack must not pick up connections mid-stream.
- After the change the whole table held 3 entries, second flood included, and the server never heard of that flood.
- The proxy has a price. It must state the TCP options itself and they must match the server's, and a client can finish a handshake while the server is down.
- It doesn't help against complete handshakes from real addresses; those need a limit per source.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| SYN flood | A stream of opening segments whose senders never finish the handshake | What a SYN flood exhausts |
| Half-open connection | A connection the server remembers until the handshake finishes or times out | What a SYN flood exhausts |
| Backlog | The server's list of half-open connections | What a SYN flood exhausts |
| SYN cookie | The connection encoded in the SYN-ACK's sequence number, so the server remembers nothing | What a SYN flood exhausts |
| SYN proxy | Something in front of the server that finishes the handshake first, then connects to the server | A SYN proxy |
| Zero window | A SYN-ACK that lets the client finish the handshake but send no data yet | A SYN proxy |
| Window update | The message that lets the client send, once the proxy has reached the server | A SYN proxy |
| Untracked | A packet conntrack was told not to make an entry for | Part 2 — Put fw1 in front of the handshake |

## Verify

```console
labctl check firewall-inspection-synproxy
```

## Further consideration

1. Protecting every port on every server with synproxy costs processor time per SYN. How would you decide which
   services get it, and what would you watch to know it's working?
2. Many attackers, real addresses, full handshakes, then nothing: which of this series' tools
   helps, and what's left for the server?

## Reference

- [RFC 4987](https://www.rfc-editor.org/rfc/rfc4987.html): TCP SYN flooding attacks and common mitigations, §2, §3.6 SYN cookies, §3.8 firewalls and proxies (Concepts)
- [nft(8) manual](https://www.netfilter.org/projects/nftables/manpage.html): `synproxy` statement, its options, the example with `notrack` and `tcp_loose` (Part 2)
- [Linux kernel: Netfilter conntrack sysctl variables](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_tcp_loose`, `nf_conntrack_tcp_timeout_syn_recv` (Concepts, Part 2)
- [Linux kernel: IP sysctl](https://docs.kernel.org/networking/ip-sysctl.html): `tcp_syncookies` (Concepts)
- [conntrack(8)](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html): `-L` and `-D` with filters (Parts 1–2)
- [RFC 5737](https://www.rfc-editor.org/rfc/rfc5737.html): documentation address ranges (Scenario)
- [RFC 2827](https://www.rfc-editor.org/rfc/rfc2827.html): network ingress filtering against spoofed sources (Security lens)
- D. J. Bernstein, ["SYN cookies"](https://cr.yp.to/syncookies.html): the 1996 Panix flood, the idea and its authors (Concepts, Introduction)
- [Kernel commit 48b1de4c110a, "netfilter: add SYNPROXY core/target"](https://github.com/torvalds/linux/commit/48b1de4c110a7afa4b85862f6c75af817db26fad), Patrick McHardy, August 2013: the zero window, the window update, options set by hand (Concepts); its author and date (Introduction)
