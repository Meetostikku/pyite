# Asymmetric routing through a stateful firewall

## Introduction

**What the problem is.** A stateful firewall remembers each connection from the packets it sees in
both directions. When the reply to a connection takes a different path from the request, the
firewall sees only half of it, and what it can't place it calls invalid. This lab is about that
clash between routing, which picks each direction on its own, and a firewall, which needs both.

**Where it came from.** `firewall-reading-inspection` tells what a stateful firewall checks, and
`firewall-inspection-state` showed conntrack's checks under "established". The clash comes from the
trade a stateful firewall makes:

Split paths are ordinary, not broken. Between Internet providers they are the normal case: each
provider hands traffic to the next at the point that suits it, which Request for Comments (RFC) 3704
calls asymmetrical "hot potato" routing ([RFC 3704
§2.2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.2)). Plain routers don't mind, because each
one judges a packet by its destination alone and remembers nothing.

A stateful firewall made the opposite trade. By remembering each connection it can tell a reply from
an attack, and the price is that it must see both halves. So a second path that is a harmless
improvement to a router can be an outage to a firewall.

**Where this lab fits.** This is the second lab of the `inspection` series. It keeps the topology of
`firewall-inspection-state`, and fw1's invalid counter from that lab is where the search starts.
The next lab, `firewall-inspection-synproxy`, protects the same path against a flood of connection
requests.

## Before you start

- `firewall-inspection-state`: fw1's invalid counter (`fw1_sanity`) and reading conntrack entries.
- `tshoot-reading-ecmp-and-asymmetry`: why paths split, for example by Equal-Cost Multi-Path (ECMP)
  routing, and what that does to stateful devices.
  This lab is the firewall's side of that story; it doesn't repeat it.

## Scenario

Since the last lab, the staff can no longer reach srv1's web page over the Hypertext Transfer
Protocol (HTTP). Pings work. The server team says srv1 is fine; the network team says nothing changed, except that fw1 now drops invalid packets.
Someone suggests turning on `nf_conntrack_tcp_be_liberal`. You find the real cause.

| Node | Interface | Address | Role |
|---|---|---|---|
| `client` | eth1 | `192.168.10.10/24` | a staff PC |
| `ra` | eth3 / eth4 | `10.0.1.0/31` to fw1, `10.0.3.0/31` to rb | users' router |
| `fw1` | eth1 / eth3 | `10.0.1.1/31`, `10.0.2.0/31` | the firewall |
| `rb` | eth1 / eth3 / eth2 | `10.0.2.1/31`, `10.0.3.1/31`, `192.168.30.1/24` | the servers' router (FRRouting, FRR) |
| `br1` | eth1, eth2 | none | a plain bridge for now (the last lab of the series filters on it) |
| `srv1` | eth1 | `192.168.30.10/24` | the server: HTTP 80, HTTP Secure (HTTPS) 443, Secure Shell (SSH) 22, a database on 5432 |

`ra` and `rb` have a direct link, `10.0.3.0/31`: a backup path someone added for when fw1 is down.

## Concepts for this lab

### Two directions, one entry

conntrack follows a Transmission Control Protocol (TCP) connection by watching both directions: the
synchronize (SYN) segment goes out, the SYN-ACK comes back, and only then does the entry become
established.

If the reply takes another path, fw1 sees only half the conversation. This is **asymmetric routing**:
the two directions of a connection use different paths. To fw1 the next packet from client, an
acknowledgment (ACK) for a SYN-ACK it never saw, fits no state: the TCP state table in `nf_conntrack_proto_tcp.c` marks an ACK in `SYN_SENT` invalid
("we haven't seen a SYN/ACK yet").

The routes, not the firewall, decide the return path. Each router chooses the next hop for a
destination by its own table, so the path from srv1 to client is chosen by rb, and nothing makes
it match the path from client to srv1.

That is why redundant links around a
firewall need planning: either the routes keep both directions on one firewall, or the firewalls
share their tables. Sharing is the harder choice: the conntrack-tools manual warns that races can
occur between state synchronization and packet forwarding, and its fallback for the asymmetric case
is stateless filtering ([conntrack-tools manual](https://conntrack-tools.netfilter.org/manual.html)).

```show
title: The reply takes the backup link
text: Simulated. fw1 sees the SYN and client's ACK, never the SYN-ACK between them.
start:
  ports:
    fw1:eth3: {text: "SYN_SENT", tone: warn}
simulate:
  - caption: client's SYN goes ra → fw1 → rb → srv1. fw1 creates an entry in SYN_SENT and waits for the reply.
    send:
      - {path: [client, ra, fw1, rb, br1, srv1], label: "SYN", color: "#1c7ed6"}
  - caption: srv1 answers. rb's route to 192.168.10.0/23 points at ra over the backup link, so the SYN-ACK goes around fw1.
    send:
      - {path: [srv1, br1, rb, ra, client], label: "SYN-ACK", color: "#e8590c"}
  - caption: client sends its ACK and then its request, through fw1. The entry is still in SYN_SENT, so conntrack calls them invalid and fw1_sanity drops them.
    send:
      - {path: [client, ra, fw1], label: "ACK, GET", color: "#c92a2a", drop: "invalid"}
    ports: {fw1:eth3: {text: "invalid +2", tone: bad}}
```

### Why the first ping works

A ping is one Internet Control Message Protocol (ICMP) request and one reply. fw1 sees the echo request and creates an entry; the reply
returns via ra and the entry just times out unanswered after 30 seconds (the ICMP timer). Nothing
in the conversation needs fw1 to have seen the reply, so ping can't find this fault.

## Part 1 — Find the half that's missing

Run **client fetches srv1** from **Tests**. It hangs for 4 seconds and gives up.

```show
title: Where client's packets to srv1 go
text: Run client fetches srv1 while this card is live, then look at both links.
live:
  link: fw1:eth3
  filter: TCP
```

Look at fw1's entry:

```bash on:fw1
conntrack -L -d 192.168.30.10
```

```text
tcp      6 112 SYN_SENT src=192.168.10.10 dst=192.168.30.10 sport=34580 dport=80 [UNREPLIED] src=192.168.30.10 dst=192.168.10.10 sport=80 dport=34580 mark=0 use=1
```

`SYN_SENT` and `[UNREPLIED]`: fw1 forwarded the SYN and never saw an answer. Its invalid counter
(`nft list table inet fw1_sanity`) rose by 12 during the one failed request in our run: client's
ACK, its request and their retransmissions.

**Predict.** srv1 answered, or client wouldn't have sent an ACK. Which way did the SYN-ACK go?

Capture both sides of fw1 at once:

```bash on:fw1
timeout 6 tcpdump -lni eth3 'tcp port 80'
```

```bash on:rb
timeout 6 tcpdump -lni eth3 'tcp port 80'
```

Run the fetch again. In our run fw1's eth3 showed only client's SYN. rb's eth3, the backup link,
showed srv1's SYN-ACK three times: srv1 retransmitting because the ACK never arrived.

```text
06:07:51.932042 IP 192.168.30.10.80 > 192.168.10.10.34580: Flags [S.], seq 719563508, ack 4064746204, win 56688, options [mss 9460,sackOK,TS val 754107888 ecr 3766381690,nop,wscale 7], length 0
```

Now ask rb why:

```bash on:rb
vtysh -c 'show ip route 192.168.10.0/23'
```

```text
Routing entry for 192.168.10.0/23
  Known via "static", distance 1, metric 0, best
  * 10.0.3.0, via eth3, weight 1
```

A static route sends the users' networks out over the backup link. A traceroute from srv1 shows only
its first hop, then stars: the routers' "time exceeded" replies and client's echo replies come back
through fw1, which has no matching entry for them, so they are invalid too.

```show
title: "What happened: the SYN through fw1, the SYN-ACK around it"
text: Step through the failed fetch the way the two captures saw it.
tables:
  "fw1: conntrack entry for client → srv1:80":
    columns: [connection, state]
    rows: []
simulate:
  - caption: client's SYN goes through ra and fw1 to rb and on to srv1. fw1 records a new entry, SYN_SENT and unreplied.
    send: [{path: [client, ra, fw1, rb, br1, srv1], label: SYN :80, color: "#1c7ed6"}]
    tables: {"fw1: conntrack entry for client → srv1:80": {set: [[client → srv1, "SYN_SENT, [UNREPLIED]"]]}}
  - caption: srv1 answers. rb's static route for 192.168.10.0/23 points out eth3, the backup link, so the SYN-ACK goes straight to ra and never crosses fw1.
    send: [{path: [srv1, br1, rb, ra, client], label: SYN-ACK, color: "#2b8a3e"}]
    ports: {rb:eth3: {text: "to 10.0.3.0", tone: warn}}
  - caption: client's ACK and its request take the path through fw1. fw1 never saw the SYN-ACK, so they don't fit its entry; its invalid counter drops them.
    send: [{path: [client, ra, fw1, rb], label: ACK + GET, color: "#1c7ed6", drop: ct state invalid}]
  - caption: srv1 never gets the ACK and sends its SYN-ACK again over the backup link, three times in our run. client gives up after 4 seconds.
    send: [{path: [srv1, br1, rb, ra, client], label: SYN-ACK again, color: "#2b8a3e"}]
    tables: {"fw1: conntrack entry for client → srv1:80": {set: [[client → srv1, "SYN_SENT, [UNREPLIED]"]]}}
```

```quiz
question: "Before the last lab, client reached srv1 with this same route in place. Why?"
choices:
  - text: "The rule for client to srv1 port 80 doesn't ask about state, so it accepted the invalid ACK and request"
    correct: true
    why: "Without fw1_sanity, invalid packets fall through to the port rule and are forwarded; the session worked by accident."
  - text: "conntrack learned the SYN-ACK from rb"
    why: "fw1 never sees that packet; conntrack only knows what crosses fw1."
  - text: "The route on rb was added after the last lab"
    why: "It was there from the start; the stricter firewall made it visible."
```

## Part 2 — Fix the path, not the firewall

### The tempting fix

`nf_conntrack_tcp_be_liberal=1` would not help here: the ACK is invalid because of the state, not
the window. `nf_conntrack_tcp_loose=1` (the default) lets conntrack pick up a flow mid-stream only
when it has no entry; here it has one, in `SYN_SENT`. And `ct state invalid accept` would turn the
firewall into a router for every half-seen flow, including the blind segments of the last lab.

### The real fix

Send the replies back the way the requests came. Here that's one route on rb. Your fix must leave
fw1's sysctls at their defaults (`nf_conntrack_tcp_be_liberal` 0, `nf_conntrack_tcp_loose` 1):

```show
title: Both directions through fw1
text: Simulated. After the route change on rb, the SYN-ACK comes back the way the SYN went.
start:
  ports:
    fw1:eth3: {text: "SYN_SENT", tone: warn}
simulate:
  - caption: client's SYN goes through fw1 as before, and fw1 creates the entry.
    send:
      - {path: [client, ra, fw1, rb, br1, srv1], label: "SYN", color: "#1c7ed6"}
  - caption: rb's route to 192.168.10.0/23 now points at fw1, so srv1's SYN-ACK crosses fw1 and the entry moves on.
    send:
      - {path: [srv1, br1, rb, fw1, ra, client], label: "SYN-ACK", color: "#2b8a3e"}
    ports: {fw1:eth3: {text: "ESTABLISHED", tone: ok}}
  - caption: client's ACK and request now fit the state, and the page comes back.
    send:
      - {path: [client, ra, fw1, rb, br1, srv1], label: "ACK, GET", color: "#2b8a3e"}
```

**Task 1.** Route the users' networks back through fw1:

```bash on:rb
vtysh -c 'conf t' -c 'no ip route 192.168.10.0/23 10.0.3.0' -c 'ip route 192.168.10.0/23 10.0.2.0'
```

`no ip route` removes the static route over the backup link; the new one points at fw1's eth3
address, `10.0.2.0`. Run **client fetches srv1** and both traceroutes again:

```bash on:srv1
traceroute -I -n -q1 -w1 -m 6 192.168.10.10
```

```text
 1  192.168.30.1  0.535 ms
 2  10.0.2.0  0.147 ms
 3  10.0.1.0  0.188 ms
 4  192.168.10.10  0.291 ms
```

`-I` uses ICMP echo, which fw1's policy allows, instead of User Datagram Protocol (UDP) probes;
`-n` skips name lookups, `-q1` sends one probe per hop and `-w1` waits one second for each. Hop 2
is fw1 now.

### What happened

Both directions now cross fw1, the entry reaches `ESTABLISHED` and the page loads. The backup link
still exists, but nothing routes users' traffic over it. If the backup is ever needed for real, it
needs its own stateful filtering, or the whole flow must move to it, both directions.

```quiz
question: "Two firewalls, fw1 and fw2, share traffic between the same two routers by ECMP. What must be true for stateful filtering to work?"
choices:
  - text: "Each flow takes the same firewall both ways, or the two firewalls share conntrack state"
    correct: true
    why: "Symmetric hashing, or state sync (conntrackd, for Linux), gives each firewall the whole conversation."
  - text: "Both firewalls must have identical rule sets"
    why: "Needed for consistency, but identical rules still see half a flow each."
  - text: "Nothing; conntrack handles it"
    why: "conntrack sees only packets that cross its own host."
```

How ECMP hashes flows onto paths is covered in `tshoot-reading-ecmp-and-asymmetry`.

## Security lens

- An asymmetric path is also a way around the firewall: here srv1's replies, and anything srv1
  sends to the users' networks, skip fw1 completely. Check backup links for routes that bypass
  your firewalls.
- Turning on liberal tracking or accepting invalid packets to "fix" asymmetry removes the check
  that stopped the blind injections in the last lab.
- An entry stuck in `SYN_SENT` with `[UNREPLIED]` while the server shows the connection, is the
  signature of a reply taking another path. A rising invalid counter is the other half.

## Summary

- Conntrack has to see both directions of a connection. When replies take another path, the firewall sees the opening segment and never the answer.
- The next segment from the client then fits no state, so it is invalid, and the rule that drops invalid packets ends the connection.
- You found the fault with captures on both paths. The replies crossed the backup link, sent there by a static route on the servers' router.
- Ping can't find this fault, because nothing in one request and one reply needs the firewall to see both.
- Liberal mode doesn't help: the segment is invalid because of its state, not its window. Accepting invalid packets would remove a check that stops attacks.
- The fix was in the routing. You sent the replies back through the firewall and left its settings at their defaults.
- A second path around a firewall needs a plan: both directions stay on one firewall, or the firewalls share their tables.

### Key terms

| Term | Meaning | Taught in |
|---|---|---|
| Asymmetric routing | The two directions of a connection use different paths | Two directions, one entry |
| Hot potato routing | Each provider hands traffic to the next at the point that suits it, so split paths are normal between providers | Two directions, one entry |
| State synchronization | Firewalls sharing their connection tables with each other | Two directions, one entry |
| Unreplied entry | A conntrack entry for which the firewall never saw an answer | Part 1 — Find the half that's missing |
| Backup link | The second path between the routers, which carried the replies around the firewall | Part 1 — Find the half that's missing |
| Mid-stream pickup | Starting an entry from a segment in the middle of a connection, only when no entry exists | Part 2 — Fix the path, not the firewall |

## Verify

```console
labctl check firewall-inspection-asymmetry
```

## Further consideration

1. The backup link exists so users reach srv1 when fw1 fails. Design that failover so it stays
   stateful: what would you put on the backup path, and how do the two firewalls learn each other's
   connections?
2. Some firewalls offer a "TCP state bypass" for known asymmetric flows. What does it give up, and
   where would you allow it?

## Reference

- [Linux v6.8 `net/netfilter/nf_conntrack_proto_tcp.c`](https://github.com/torvalds/linux/blob/v6.8/net/netfilter/nf_conntrack_proto_tcp.c): the TCP state table, ACK in `SYN_SENT` is invalid (Concepts)
- [Linux kernel: Netfilter conntrack sysctl variables](https://docs.kernel.org/networking/nf_conntrack-sysctl.html): `nf_conntrack_tcp_be_liberal`, `nf_conntrack_tcp_loose`, `nf_conntrack_icmp_timeout` (Concepts, Part 2)
- [conntrack(8)](https://manpages.debian.org/bookworm/conntrack/conntrack.8.en.html): `-L` and the `[UNREPLIED]` flag (Part 1)
- [FRR static routes](https://docs.frrouting.org/en/latest/static.html): `ip route` and `no ip route` (Part 2)
- [traceroute(1)](https://manpages.debian.org/bookworm/traceroute/traceroute.1.en.html): `-I`, `-n`, `-q`, `-w`, `-m` (Part 2)
- [conntrackd](https://conntrack-tools.netfilter.org/manual.html): conntrack state sync between firewalls (Part 2 quiz)
- [RFC 3704 §2.2](https://www.rfc-editor.org/rfc/rfc3704.html#section-2.2): asymmetrical "hot potato" routing between providers (Introduction)
